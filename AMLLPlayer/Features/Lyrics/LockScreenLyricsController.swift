@preconcurrency import ActivityKit
import Foundation

@MainActor final class LockScreenLyricsController {
    static let preferenceKey = "lockScreenLyrics.enabled"
    static let translationKey = "lockScreenLyrics.translation"
    static let romanizationKey = "lockScreenLyrics.romanization"
    static let keepAliveKey = "lockScreenLyrics.keepAlive"
    static let keepAliveIdleMinutesKey = "lockScreenLyrics.keepAliveIdleMinutes"
    static let alignmentKey = "lockScreenLyrics.alignment"

    private typealias Attributes = LockScreenLyricsAttributes
    private typealias State = Attributes.ContentState
    private typealias LyricsActivity = Activity<Attributes>

    private var activity: LyricsActivity?
    private var activityObserver: Task<Void, Never>?
    private var wakeupTask: Task<Void, Never>?
    private var writeTask: Task<Void, Never>?
    private var endingTask: Task<Void, Never>?
    private var pending: ActivityContent<State>?
    private var sent: State?
    private var lastCandidate: State?
    private var session = LockScreenLyricsSession()
    private var trackID: String?
    private var trackNumber = 0
    private var documentRevision: Int?
    private var timeline: LockScreenLyricsTimeline?
    private var lastSeekRevision: Int?
    private var lastOffset: Double?
    private var retryAfter = 0.0
    private var checkedRestoredActivities = false
    private var externalSampleAfter: Double?

    deinit {
        activityObserver?.cancel()
        wakeupTask?.cancel()
        writeTask?.cancel()
    }

    func synchronize(_ model: AppModel) {
        if !checkedRestoredActivities {
            checkedRestoredActivities = true
            let restored = LyricsActivity.activities
            if !restored.isEmpty {
                endingTask = Task { [weak self, weak model] in
                    for activity in restored { await activity.end(nil, dismissalPolicy: .immediate) }
                    self?.endingTask = nil
                    if let self, let model, model.lockScreenLyricsEnabled {
                        self.synchronize(model)
                    }
                }
            }
        }
        wakeupTask?.cancel()
        wakeupTask = nil
        guard model.lockScreenLyricsEnabled else {
            stopSession()
            return
        }
        guard let delay = refresh(model), needsWakeup(model) else { return }
        wakeupTask = Task { [weak self, weak model] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, let model, !Task.isCancelled else { return }
            self.wakeupTask = nil
            self.synchronize(model)
        }
    }

    private func needsWakeup(_ model: AppModel) -> Bool {
        activity != nil || (model.lockScreenLyricsInForeground && model.playbackSnapshot?.isPlaying == true && !session.dismissed)
    }

    func stopSession() {
        wakeupTask?.cancel()
        wakeupTask = nil
        session.ended()
        resetTrack(nil)
        endActivity()
    }

    func requireNewExternalSample() {
        externalSampleAfter = ProcessInfo.processInfo.systemUptime
    }

    private func resetTrack(_ id: String?) {
        guard trackID != id else { return }
        trackID = id
        trackNumber &+= 1
        documentRevision = nil
        timeline = nil
        lastSeekRevision = nil
        lastOffset = nil
        retryAfter = 0
    }

    @discardableResult
    private func refresh(_ model: AppModel) -> Duration? {
        let uptime = ProcessInfo.processInfo.systemUptime
        let frame = model.lyricsPlaybackFrame(at: uptime)
        guard let snapshot = frame.snapshot, let item = snapshot.item, let identity = TrackIdentity(item) else {
            stopSession()
            return nil
        }
        guard model.lyrics.settings.enabled, ActivityAuthorizationInfo().areActivitiesEnabled else {
            endActivity()
            return nil
        }
        resetTrack(identity.spotifyID)
        let foreground = model.lockScreenLyricsInForeground
        let trusted = LockScreenLyricsState.canFollow(snapshot, externalSampleAfter: externalSampleAfter, uptime: uptime)
        let coordinator = model.lyrics
        let document = coordinator.track?.spotifyID == identity.spotifyID ? coordinator.document : nil
        let revision = document == nil ? nil : coordinator.documentRevision
        let documentChanged = documentRevision != revision
        if documentChanged {
            documentRevision = revision
            timeline = document.map(LockScreenLyricsTimeline.init(document:))
        }

        if activity == nil {
            guard session.canStart(foreground: foreground, playing: snapshot.isPlaying, synchronized: trusted) else {
                return nil
            }
            if endingTask != nil || frame.pending != nil {
                return .milliseconds(200)
            }
            if uptime < retryAfter {
                let remaining = max(0.2, retryAfter - uptime)
                return .milliseconds(Int((remaining * 1000).rounded()))
            }
        }

        let displayed = lastCandidate
        let lyricsUnavailable = timeline?.isEmpty == true
            || (document == nil && [.instrumental, .notFound, .failed].contains(coordinator.status))
        var state = State(
            track: trackNumber,
            title: item.title,
            status: lyricsUnavailable ? .unavailable : .loading,
            alignment: model.lockScreenLyricsAlignment
        )
        let offset = coordinator.effectiveOffset
        let holdingSeek = frame.pending?.trackURI == item.uri && displayed?.track == trackNumber
        let readyTimeline = lyricsUnavailable ? nil : timeline
        let reanchored = trusted && !holdingSeek && readyTimeline != nil
            && (lastSeekRevision != frame.seekRevision || lastOffset != offset)
        let nextCue: Double?
        if holdingSeek, trusted, let displayed {
            state = displayed
            state.alignment = model.lockScreenLyricsAlignment
            readyTimeline?.updateFrozenAuxiliary(&state)
            nextCue = nil
        } else {
            nextCue = LockScreenLyricsState.project(
                &state,
                timeline: readyTimeline,
                position: frame.position,
                offset: offset,
                playing: snapshot.isPlaying,
                trusted: trusted,
                previous: displayed
            )
        }
        LockScreenLyricsState.applyAuxiliaryPreferences(
            &state,
            translation: model.lockScreenLyricsShowsTranslation,
            romanization: model.lockScreenLyricsShowsRomanization
        )
        if trusted && !holdingSeek && readyTimeline != nil {
            lastSeekRevision = frame.seekRevision
            lastOffset = offset
        }

        let wakeupDelay = LockScreenLyricsState.nextWakeupDelay(
            position: frame.position,
            nextCue: nextCue,
            duration: snapshot.duration,
            playbackRate: snapshot.playbackRate,
            status: state.status,
            inForeground: foreground
        )

        guard state != lastCandidate || reanchored else { return wakeupDelay }
        lastCandidate = state
        state.direction = LockScreenLyricsState.scrollDirection(
            from: sent,
            to: state,
            discontinuity: documentChanged
        )
        let fitted = LockScreenLyricsState.fitted(state)
        // Keep an honest snapshot if the app is suspended before the next expected cue.
        let boundary = nextCue ?? (snapshot.duration > frame.position ? snapshot.duration : frame.position + 15)
        let staleDate: Date? = if state.status == .playing || state.status == .loading || state.status == .unavailable {
            Date().addingTimeInterval(
                state.status == .loading
                    ? 20
                    : max(8, max(0, boundary - frame.position) / max(0.25, snapshot.playbackRate) + 4)
            )
        } else {
            nil
        }
        let content = ActivityContent(state: fitted, staleDate: staleDate)
        if let activity {
            submit(content, to: activity)
        } else {
            do {
                let live = try LyricsActivity.request(attributes: Attributes(), content: content)
                activity = live
                sent = content.state
                observe(live, model: model)
            } catch {
                lastCandidate = nil
                retryAfter = uptime + 10
                return .seconds(10)
            }
        }
        return wakeupDelay
    }

    private func observe(_ live: LyricsActivity, model: AppModel) {
        activityObserver = Task { [weak self, weak model] in
            for await state in live.activityStateUpdates {
                guard let self, activity?.id == live.id else { return }
                if state == .dismissed || state == .ended {
                    session.dismiss()
                    endActivity()
                    if let model { model.handleLockScreenLyricsEnded() }
                    return
                }
            }
        }
    }

    private func submit(_ content: ActivityContent<State>, to live: LyricsActivity) {
        pending = content
        guard writeTask == nil else { return }
        writeTask = Task { [weak self] in
            guard let self else { return }
            let lease = BackgroundTaskLease.acquire(named: "AMLL.LockScreenLyricsUpdate")
            defer {
                lease.end()
                self.writeTask = nil
            }
            while !Task.isCancelled, activity?.id == live.id, let content = pending {
                pending = nil
                sent = content.state
                await live.update(content)
            }
        }
    }

    private func endActivity() {
        guard let live = activity else { return }
        activity = nil
        activityObserver?.cancel()
        activityObserver = nil
        pending = nil
        sent = nil
        lastCandidate = nil
        let lastWrite = writeTask
        lastWrite?.cancel()
        endingTask = Task { [weak self] in
            let lease = BackgroundTaskLease.acquire(named: "AMLL.LockScreenLyricsEnd")
            defer {
                lease.end()
                self?.endingTask = nil
            }
            await lastWrite?.value
            await live.end(nil, dismissalPolicy: .immediate)
        }
    }

    var needsBackgroundLyrics: Bool { activity != nil }
}
