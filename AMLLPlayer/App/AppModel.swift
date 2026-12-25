import Foundation
import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class AppModel {
    private(set) var selectedMusicService: MusicServiceID
    private(set) var appleMusicState = MusicConnectionState()
    private(set) var netEaseState = MusicConnectionState()
    @ObservationIgnored let netEaseSession: NetEaseSession
    @ObservationIgnored let netEaseCatalog: NetEaseCatalog
    @ObservationIgnored let netEaseLibrary: NetEaseLibrary
    @ObservationIgnored let netEasePlayback: NetEasePlayback
    @ObservationIgnored private var netEaseStore: SpotifyCatalogStore
    @ObservationIgnored private var netEaseSessionTask: Task<Void, Never>?
    @ObservationIgnored private var netEasePlaybackTask: Task<Void, Never>?
    @ObservationIgnored let appleSession: any MusicSessionProviding
    @ObservationIgnored private let nativeAppleSession: AppleMusicSession?
    @ObservationIgnored private let appleModePreferences: AppleMusicModePreferences
    @ObservationIgnored private var suppressLyricsCredentialsHook = false
    @ObservationIgnored private let applePlayback: any MusicPlaybackProviding
    @ObservationIgnored let appleCatalog: any MusicCatalogProviding
    @ObservationIgnored let appleLibrary: any MusicLibraryMutating
    @ObservationIgnored private let musicPreferences: MusicSourcePreferences
    @ObservationIgnored private var spotifyCatalog: SpotifyCatalogStore
    @ObservationIgnored private var appleStore: SpotifyCatalogStore
    @ObservationIgnored private var appleSessionTask: Task<Void, Never>?
    @ObservationIgnored private var applePlaybackTask: Task<Void, Never>?
    @ObservationIgnored private var sourceGeneration = UUID()

    var currentServiceConnected: Bool {
        switch selectedMusicService {
        case .spotify: sessionState.isAuthenticated
        case .appleMusic: appleMusicState.connected
        case .netease: netEaseState.connected
        }
    }

    private var currentPlayback: any MusicPlaybackProviding {
        switch selectedMusicService {
        case .spotify: environment.spotifyPlayback
        case .appleMusic: applePlayback
        case .netease: netEasePlayback
        }
    }

    private(set) var sessionState: SpotifySessionState
    private(set) var playbackSnapshot: PlaybackSnapshot?
    /// Monotonic lyric-time anchor revision. Renderer input uses this instead
    /// of guessing a seek from a normal playback snapshot correction.
    @ObservationIgnored private var lyricsProgressDraft: (track: String, time: Double)?
    func previewLyricsProgress(_ time: Double?, track: String?) {
        guard let time, time.isFinite, let track, track == playbackSnapshot?.item?.uri else {
            lyricsProgressDraft = nil; return
        }
        lyricsProgressDraft = (track, max(0, time))
    }

    private(set) var lyricsSeekRevision = 0
    /// Requested Spotify position, kept separate from the asynchronously reported progress.
    private(set) var lyricsSeekPosition: TimeInterval?
    @ObservationIgnored private var confirmedLyricSeekLine: (revision: Int, id: String)?
    private(set) var pendingLyricsSeek: PlaybackSeekRequest?
    @ObservationIgnored private var frozenSeekPosition: Double?
    @ObservationIgnored private var seekActionID: UUID?
    @ObservationIgnored private var lastLyricsSeekConfirmation: PlaybackSeekConfirmation?
    private(set) var devicesState: LoadableState<[PlaybackDevice]> = .idle
    private(set) var isPerformingAction = false
    var presentedError: SpotifyServiceError?

    private(set) var environment: AppEnvironment
    private(set) var catalog: SpotifyCatalogStore
    let lyrics: LyricsCoordinator
    let renderPreferences: LyricsRenderPreferences
    let desktopLyrics = DesktopLyricsController()
    let desktopLyricsPreferences: DesktopLyricsPreferences
    let sleepTimer: SleepTimerController
    @ObservationIgnored private var desktopLyricsRunning = false
    @ObservationIgnored private var lyricsPageVisibleCount = 0
    @ObservationIgnored private var appliedIdleTimerDisabled: Bool?
    @ObservationIgnored private let idleTimerSink: @MainActor (Bool) -> Void
    @ObservationIgnored private let lockScreenLyrics = LockScreenLyricsController()
    @ObservationIgnored private let lockScreenKeepAlive = LockScreenBackgroundKeepAlive()
    var lyricsKeepScreenAwake = UserDefaults.standard.bool(forKey: LyricsIdleTimerPolicy.preferenceKey) {
        didSet {
            guard lyricsKeepScreenAwake != oldValue else { return }
            UserDefaults.standard.set(lyricsKeepScreenAwake, forKey: LyricsIdleTimerPolicy.preferenceKey)
            syncIdleTimer()
        }
    }
    var lockScreenLyricsEnabled = UserDefaults.standard.bool(forKey: LockScreenLyricsController.preferenceKey) {
        didSet {
            guard lockScreenLyricsEnabled != oldValue else { return }
            UserDefaults.standard.set(lockScreenLyricsEnabled, forKey: LockScreenLyricsController.preferenceKey)
            lockScreenLyrics.synchronize(self)
            refreshBackgroundLyricsRuntime()
        }
    }
    var lockScreenLyricsShowsTranslation = UserDefaults.standard.object(forKey: LockScreenLyricsController.translationKey) as? Bool ?? true {
        didSet {
            guard lockScreenLyricsShowsTranslation != oldValue else { return }
            UserDefaults.standard.set(lockScreenLyricsShowsTranslation, forKey: LockScreenLyricsController.translationKey)
            lockScreenLyrics.synchronize(self)
        }
    }
    var lockScreenLyricsShowsRomanization = UserDefaults.standard.object(forKey: LockScreenLyricsController.romanizationKey) as? Bool ?? true {
        didSet {
            guard lockScreenLyricsShowsRomanization != oldValue else { return }
            UserDefaults.standard.set(lockScreenLyricsShowsRomanization, forKey: LockScreenLyricsController.romanizationKey)
            refreshLockScreenLyricsLoading()
            lockScreenLyrics.synchronize(self)
        }
    }
    var lockScreenLyricsKeepAliveEnabled = (
        UserDefaults.standard.object(forKey: LockScreenLyricsController.keepAliveKey) as? Bool
        ?? AMLLBuildCapabilities.supportsSilentBackgroundKeepAlive
    ) {
        didSet {
            guard lockScreenLyricsKeepAliveEnabled != oldValue else { return }
            UserDefaults.standard.set(lockScreenLyricsKeepAliveEnabled, forKey: LockScreenLyricsController.keepAliveKey)
            refreshBackgroundLyricsRuntime()
            lockScreenLyrics.synchronize(self)
        }
    }
    var lockScreenLyricsKeepAliveIdleTimeout: LockScreenKeepAliveIdleTimeout = (
        LockScreenKeepAliveIdleTimeout(
            rawValue: UserDefaults.standard.integer(forKey: LockScreenLyricsController.keepAliveIdleMinutesKey)
        ) ?? .default
    ) {
        didSet {
            guard lockScreenLyricsKeepAliveIdleTimeout != oldValue else { return }
            UserDefaults.standard.set(
                lockScreenLyricsKeepAliveIdleTimeout.rawValue,
                forKey: LockScreenLyricsController.keepAliveIdleMinutesKey
            )
            lockScreenKeepAlive.updateIdleTimeout(lockScreenLyricsKeepAliveIdleTimeout.duration)
        }
    }
    var lockScreenLyricsAlignment: LockScreenLyricsAttributes.TextAlignment = (
        UserDefaults.standard.string(forKey: LockScreenLyricsController.alignmentKey)
            .flatMap(LockScreenLyricsAttributes.TextAlignment.init(rawValue:)) ?? .center
    ) {
        didSet {
            guard lockScreenLyricsAlignment != oldValue else { return }
            UserDefaults.standard.set(lockScreenLyricsAlignment.rawValue, forKey: LockScreenLyricsController.alignmentKey)
            lockScreenLyrics.synchronize(self)
        }
    }
    private(set) var selectedDeviceID: String?
    private(set) var isBrowserLoginInProgress = false

    var isSpotifyLoginBusy: Bool {
        if isBrowserLoginInProgress {
            return true
        }
        switch sessionState {
        case .authorizing, .refreshing:
            return true
        default:
            return false
        }
    }

    @ObservationIgnored private var sessionTask: Task<Void, Never>?
    @ObservationIgnored private var playbackTask: Task<Void, Never>?
    @ObservationIgnored private var lyricsMetadataTask: Task<Void, Never>?
    @ObservationIgnored private var spotifyMetadataClient: SpotifyCatalogClient?
    @ObservationIgnored private var clock = PlayerClock()
    @ObservationIgnored private var prepared = false
    @ObservationIgnored private var isForeground = false
    @ObservationIgnored private var scenePhase: ScenePhase = .inactive
    @ObservationIgnored private let clientIDStore: SpotifyClientIDStore
    @ObservationIgnored private let environmentFactory: @MainActor (AppConfiguration) -> AppEnvironment

    init(
        environment: AppEnvironment,
        clientIDStore: SpotifyClientIDStore = SpotifyClientIDStore(),
        catalogProvider: (any SpotifyCatalogProviding)? = nil,
        lyrics: LyricsCoordinator? = nil,
        renderPreferences: LyricsRenderPreferences? = nil,
        desktopLyricsPreferences: DesktopLyricsPreferences? = nil,
        appleSession: (any MusicSessionProviding)? = nil,
        applePlayback: (any MusicPlaybackProviding)? = nil,
        appleCatalog: (any MusicCatalogProviding)? = nil,
        appleLibrary: (any MusicLibraryMutating)? = nil,
        netEaseSession: NetEaseSession? = nil,
        netEasePlayback: NetEasePlayback? = nil,
        musicPreferences: MusicSourcePreferences = MusicSourcePreferences(),
        idleTimerSink: (@MainActor (Bool) -> Void)? = nil,
        environmentFactory: @escaping @MainActor (AppConfiguration) -> AppEnvironment = {
            AppEnvironment.make(configuration: $0)
        }
    ) {
        let resolvedLyrics = lyrics ?? .live()
        let modePreferences = AppleMusicModePreferences()
        let localLibrary = AppleMusicLocalLibraryStore()
        let webAPI: any AppleMusicRequesting
        if let appleProvider = resolvedLyrics.apple {
            webAPI = AppleMusicWebAPI(lyricsProvider: appleProvider)
        } else {
            webAPI = AppleMusicAPI()
        }
        let nativeSession = AppleMusicSession(
            modePreferences: modePreferences,
            webAPI: webAPI,
            musicKitAPI: AppleMusicAPI(),
            webAccount: AppleMusicMediaLibraryAccount(),
            musicKitAccount: AppleMusicAccount(),
            webCredentials: resolvedLyrics.apple?.credentials,
            lyricsStorefront: { [weak resolvedLyrics] in resolvedLyrics?.settings.storefront }
        )
        let nativePlayback = AppleMusicPlayback(session: nativeSession, localLibrary: localLibrary)
        let nativeCatalog = AppleMusicCatalog(session: nativeSession, localLibrary: localLibrary)
        let resolvedSession = appleSession ?? nativeSession
        let resolvedCatalog = appleCatalog ?? nativeCatalog
        let nSession = netEaseSession ?? NetEaseSession()
        let nCatalog = NetEaseCatalog(session: nSession)
        self.netEaseSession = nSession
        self.netEaseCatalog = nCatalog
        self.netEaseLibrary = NetEaseLibrary(session: nSession, catalog: nCatalog)
        self.netEasePlayback = netEasePlayback ?? NetEasePlayback(session: nSession, catalog: nCatalog)
        self.netEaseStore = SpotifyCatalogStore(provider: nCatalog)
        self.netEaseState = nSession.currentState
        let selectedService = musicPreferences.selected
        let spotifyStore = SpotifyCatalogStore(provider: catalogProvider ?? SpotifyCatalogClient(session: environment.spotifySession))
        let appleStore = SpotifyCatalogStore(provider: resolvedCatalog)
        self.appleSession = resolvedSession
        self.nativeAppleSession = appleSession == nil ? nativeSession : nil
        self.appleModePreferences = modePreferences
        self.applePlayback = applePlayback ?? nativePlayback
        self.appleCatalog = appleCatalog ?? nativeCatalog
        self.appleLibrary = appleLibrary ?? AppleMusicLibrary(session: nativeSession, playback: nativePlayback, catalog: nativeCatalog)
        self.musicPreferences = musicPreferences
        selectedMusicService = selectedService
        appleMusicState = resolvedSession.currentState
        self.environment = environment
        self.lyrics = resolvedLyrics
        self.renderPreferences = renderPreferences ?? LyricsRenderPreferences()
        self.desktopLyricsPreferences = desktopLyricsPreferences ?? DesktopLyricsPreferences()
        self.sleepTimer = SleepTimerController()
        self.idleTimerSink = idleTimerSink ?? { UIApplication.shared.isIdleTimerDisabled = $0 }
        self.clientIDStore = clientIDStore
        self.environmentFactory = environmentFactory
        sessionState = environment.spotifySession.currentState
        spotifyCatalog = spotifyStore
        self.appleStore = appleStore
        switch selectedService {
        case .spotify: catalog = spotifyStore
        case .appleMusic: catalog = appleStore
        case .netease: catalog = self.netEaseStore
        }
        if sessionState.isAuthenticated {
            spotifyCatalog.activate()
        }
        if appleMusicState.connected {
            appleStore.activate()
        }
        sleepTimer.onTriggerPause = { [weak self] in
            await self?.pauseForSleepTimer()
        }
        lockScreenKeepAlive.updateIdleTimeout(lockScreenLyricsKeepAliveIdleTimeout.duration)
        lockScreenKeepAlive.onIdleSleep = { [weak self] in
            self?.handleLockScreenKeepAliveIdleSleep()
        }
        self.lyrics.onDisplayStateChanged = { [weak self] in
            guard let self, self.lockScreenLyricsEnabled else { return }
            self.lockScreenLyrics.synchronize(self)
        }
        self.lyrics.onAppleCredentialsChanged = { [weak self] in
            guard let self, !self.suppressLyricsCredentialsHook,
                  self.appleMusicState.mode == .webAlternative,
                  self.appleMusicState.connected else { return }
            Task { await self.refreshAppleMusic() }
        }
        self.netEasePlayback.animatedArtworkResolver = { [weak self] item in
            await self?.resolveLockScreenAnimatedArtwork(for: item)
        }
    }

    deinit {
        sessionTask?.cancel()
        playbackTask?.cancel()
        appleSessionTask?.cancel()
        applePlaybackTask?.cancel()
        netEaseSessionTask?.cancel()
        netEasePlaybackTask?.cancel()
        lyricsMetadataTask?.cancel()
    }

    func prepare() {
        guard !prepared else {
            return
        }
        prepared = true
        ArtworkMediaDownload.recoverAbandonedTransfers()
        environment.spotifyPlayback.start()
        prepareAppleMusic()
        prepareNetEase()

        sessionTask = Task { [weak self] in
            guard let self else {
                return
            }
            for await state in environment.spotifySession.sessionStates {
                guard !Task.isCancelled else {
                    return
                }
                sessionState = state
                switch state {
                case .authenticated: spotifyCatalog.activate()
                case .signedOut, .authorizing, .failed:
                    if spotifyCatalog.active {
                        spotifyCatalog.reset()
                    }
                    if selectedMusicService == .spotify {
                        lyrics.update(track: nil)
                    }
                case .refreshing: break
                }
                if case let .failed(error) = state, error != .notConfigured {
                    presentedError = error
                }
            }
        }

        playbackTask = Task { [weak self] in
            guard let self else {
                return
            }
            for await snapshot in environment.spotifyPlayback.playbackSnapshots {
                guard !Task.isCancelled else {
                    return
                }
                guard selectedMusicService == .spotify else { continue }
                receive(snapshot)
            }
        }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        scenePhase = phase
        switch phase {
        case .active:
            isForeground = true
            lockScreenKeepAlive.stop()
            lyrics.setForeground(true)
            sleepTimer.reconcileOnForeground()
            refreshBackgroundLyricsRuntime()
            currentPlayback.enterForeground()
            Task { await appleSession.refresh(); await netEaseSession.refresh() }
        case .inactive:
            refreshBackgroundLyricsRuntime()
        case .background:
            let wasForeground = isForeground
            isForeground = false
            let transitionLease = (lockScreenLyricsEnabled && lockScreenLyrics.needsBackgroundLyrics)
                ? BackgroundTaskLease.acquire(named: "AMLL.LockScreenBackgroundTransition")
                : nil
            refreshBackgroundLyricsRuntime()
            let keepsExternalAlive = lockScreenKeepAlive.isRunning || desktopLyricsRunning
            if wasForeground && !keepsExternalAlive { lockScreenLyrics.requireNewExternalSample() }
            suspendForegroundPlayback()
            if let transitionLease {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    transitionLease.end()
                }
            }
        @unknown default:
            let wasForeground = isForeground
            isForeground = false
            refreshBackgroundLyricsRuntime()
            let keepsExternalAlive = lockScreenKeepAlive.isRunning || desktopLyricsRunning
            if wasForeground && !keepsExternalAlive { lockScreenLyrics.requireNewExternalSample() }
            suspendForegroundPlayback()
        }
        syncIdleTimer()
        lockScreenLyrics.synchronize(self)
        if !lockScreenLyrics.needsBackgroundLyrics {
            refreshBackgroundLyricsRuntime()
        }
    }

    func beginLyricsPageVisibility() {
        lyricsPageVisibleCount += 1
        syncIdleTimer()
    }

    func endLyricsPageVisibility() {
        lyricsPageVisibleCount = max(0, lyricsPageVisibleCount - 1)
        syncIdleTimer()
    }

    private func syncIdleTimer() {
        let shouldKeepAwake = LyricsIdleTimerPolicy.shouldKeepAwake(
            enabled: lyricsKeepScreenAwake,
            lyricsPageVisible: lyricsPageVisibleCount > 0,
            isForeground: isForeground,
            isPlaying: playbackSnapshot?.isPlaying == true
        )
        guard appliedIdleTimerDisabled != shouldKeepAwake else { return }
        appliedIdleTimerDisabled = shouldKeepAwake
        idleTimerSink(shouldKeepAwake)
    }

    var lockScreenLyricsInForeground: Bool { isForeground }

    func refreshLockScreenLyricsLoading() {
        let hasBackgroundRuntime = (selectedMusicService == .netease && playbackSnapshot?.source == .nativeAudio && MusicAudioSession.ownsPlayback)
            || (selectedMusicService != .netease && (lockScreenKeepAlive.isRunning || desktopLyricsRunning))
        let canLoad = !isForeground && lockScreenLyricsEnabled && lockScreenLyrics.needsBackgroundLyrics
            && playbackSnapshot?.isPlaying == true && hasBackgroundRuntime
        lyrics.setBackgroundAudioLoading(canLoad, romanization: lockScreenLyricsShowsRomanization)
    }

    func handleLockScreenLyricsEnded() {
        lockScreenKeepAlive.stop()
        refreshBackgroundLyricsRuntime()
    }

    private func lockScreenKeepAliveContext() -> LockScreenKeepAliveContext {
        LockScreenKeepAliveContext(
            lockScreenEnabled: lockScreenLyricsEnabled,
            keepAliveEnabled: lockScreenLyricsKeepAliveEnabled,
            hasActiveActivity: lockScreenLyrics.needsBackgroundLyrics,
            isForeground: isForeground,
            isTransitioningOut: scenePhase == .inactive,
            service: selectedMusicService,
            isPlaying: playbackSnapshot?.isPlaying == true
        )
    }

    private func refreshBackgroundLyricsRuntime() {
        lockScreenKeepAlive.synchronize(lockScreenKeepAliveContext())
        let externalBackgroundNeeded = desktopLyricsRunning || lockScreenKeepAlive.isRunning
        applePlayback.setBackgroundLyricsEnabled(selectedMusicService == .appleMusic && externalBackgroundNeeded)
        environment.spotifyPlayback.setBackgroundLyricsEnabled(selectedMusicService == .spotify && externalBackgroundNeeded)
        if !isForeground {
            lyrics.setForeground(desktopLyricsRunning)
            refreshLockScreenLyricsLoading()
        } else {
            refreshLockScreenLyricsLoading()
        }
    }

    private func handleLockScreenKeepAliveIdleSleep() {
        refreshBackgroundLyricsRuntime()
        guard !isForeground, !desktopLyricsRunning else { return }
        lockScreenLyrics.requireNewExternalSample()
        suspendForegroundPlayback()
        lockScreenLyrics.synchronize(self)
    }

    private func suspendForegroundPlayback() {
        let keepsExternalAlive = desktopLyricsRunning || lockScreenKeepAlive.isRunning
        if !keepsExternalAlive { lyricsMetadataTask?.cancel() }
        refreshLockScreenLyricsLoading()
        lyrics.setForeground(desktopLyricsRunning)
        currentPlayback.enterBackground()
    }

    func setDesktopLyricsRunning(_ running: Bool) {
        guard desktopLyricsRunning != running else { return }
        desktopLyricsRunning = running
        refreshBackgroundLyricsRuntime()
        if !isForeground && !running && !lockScreenKeepAlive.isRunning {
            suspendForegroundPlayback()
        }
    }

    func setDesktopLyricsPlayback(playing: Bool) async {
        guard let snapshot = playbackSnapshot, snapshot.isPlaying != playing else { return }
        guard playing ? snapshot.restrictions.canResume : snapshot.restrictions.canPause else { return }
        await togglePlayPause()
    }

    func handleOpenURL(_ url: URL) {
        _ = environment.spotifySession.handleRedirectURL(url)
    }

    func authorize() {
        do {
            try environment.spotifySession.authorize()
        } catch {
            present(error)
        }
    }

    func authorizeInBrowser(clientID: String? = nil) async {
        guard !isSpotifyLoginBusy, !isPerformingAction else {
            return
        }
        isBrowserLoginInProgress = true
        defer { isBrowserLoginInProgress = false }

        do {
            if let clientID {
                try configureSpotify(clientID: clientID)
            }
            try await environment.spotifySession.authorizeInBrowser()
        } catch is CancellationError {
            return
        } catch {
            present(error)
        }
    }

    func logout() {
        spotifyCatalog.reset()
        spotifyMetadataClient?.invalidate()
        spotifyMetadataClient = nil
        selectedDeviceID = nil
        environment.spotifySession.logout()
        sessionState = .signedOut
        if selectedMusicService == .spotify {
            clearPlayback()
        }
    }

    func configureSpotify(clientID value: String) throws {
        guard let clientID = SpotifyClientIDStore.normalized(value) else {
            throw SpotifyServiceError.notConfigured
        }
        let configuration = environment.configuration.overridingSpotifyClientID(clientID)
        if let error = configuration.spotifyConfigurationError {
            throw error
        }
        try clientIDStore.save(clientID)
        guard clientID != environment.configuration.spotifyClientID else {
            return
        }

        sessionTask?.cancel()
        playbackTask?.cancel()
        lyricsMetadataTask?.cancel()
        if selectedMusicService == .spotify {
            clearPlayback()
        }
        spotifyCatalog.reset()
        spotifyMetadataClient?.invalidate()
        spotifyMetadataClient = nil
        selectedDeviceID = nil
        environment.spotifyPlayback.stop()
        environment.spotifySession.logout()
        environment = environmentFactory(configuration)
        spotifyCatalog = SpotifyCatalogStore(provider: SpotifyCatalogClient(session: environment.spotifySession))
        if selectedMusicService == .spotify {
            catalog = spotifyCatalog
        }
        sessionState = environment.spotifySession.currentState
        if selectedMusicService == .spotify {
            clearPlayback()
        }
        presentedError = nil
        prepared = false
        prepare()
        if isForeground, selectedMusicService == .spotify {
            environment.spotifyPlayback.enterForeground()
        }
    }

    func refreshPlayback() async {
        await perform {
            try await currentPlayback.refresh()
        }
    }

    func togglePlayPause() async {
        if pendingLyricsSeek != nil, selectedMusicService == .netease {
            seekActionID = nil; pendingLyricsSeek = nil; frozenSeekPosition = nil; isPerformingAction = false
            await perform(feedback: .selection) { try await netEasePlayback.pause() }
            return
        }
        await perform(feedback: .selection) {
            if playbackSnapshot?.isPlaying == true {
                try await currentPlayback.pause()
            } else {
                try await currentPlayback.play()
            }
        }
    }

    func skipNext() async {
        await perform(feedback: .selection) { try await currentPlayback.skipNext() }
    }

    func skipPrevious() async {
        await perform(feedback: .selection) { try await currentPlayback.skipPrevious() }
    }

    func pauseForSleepTimer() async {
        guard playbackSnapshot?.isPlaying == true else { return }
        await perform(feedback: isForeground ? .success : nil) {
            try await currentPlayback.pause()
        }
    }

    func seek(to position: TimeInterval, entry: PlaybackSeekEntry = .unspecified, trackURI: String? = nil,
              lyricTime: Double? = nil, offset: Double? = nil, lyricLineID: String? = nil) async {
        guard position.isFinite, position >= 0, !isPerformingAction || seekActionID != nil,
              let uri = playbackSnapshot?.item?.uri, trackURI == nil || trackURI == uri else { return }
        let epoch = sourceGeneration
        let request = PlaybackSeekRequest(id: UUID(), service: selectedMusicService, sourceGeneration: epoch,
                                          trackURI: uri, target: position, entry: entry,
                                          requestedAt: ProcessInfo.processInfo.systemUptime, lyricTime: lyricTime, offset: offset,
                                          lyricLineID: lyricLineID)
        PlaybackSeekDiagnostics.shared.begin(request)
        if selectedMusicService != .netease {
            lyricsSeekPosition = position; lyricsSeekRevision &+= 1
            let revision = lyricsSeekRevision
            confirmedLyricSeekLine = lyricLineID.map { (revision, $0) }
            await perform {
                do { try await currentPlayback.seek(to: position) }
                catch {
                    if epoch == sourceGeneration, revision == lyricsSeekRevision {
                        lyricsSeekPosition = nil
                        confirmedLyricSeekLine = nil
                    }
                    throw error
                }
            }
            return
        }
        // Freeze the last trustworthy clock immediately, before any actor suspension.
        frozenSeekPosition = progress(); pendingLyricsSeek = request; seekActionID = request.id
        isPerformingAction = true
        defer {
            if seekActionID == request.id {
                seekActionID = nil; pendingLyricsSeek = nil; frozenSeekPosition = nil
                lyricsSeekPosition = nil; isPerformingAction = false
            }
        }
        do {
            let result = try await netEasePlayback.seek(request)
            guard epoch == sourceGeneration, seekActionID == request.id,
                  playbackSnapshot?.item?.uri == uri, result.confirmation.requestID == request.id else { return }
            // Commit directly as well as through the stream. The durable receipt
            // makes either ordering idempotent, including while the canvas is absent.
            receive(result.snapshot)
        } catch {
            guard epoch == sourceGeneration, seekActionID == request.id else { return }
            pendingLyricsSeek = nil; frozenSeekPosition = nil; lyricsSeekPosition = nil
            try? await netEasePlayback.refresh()
            if let actual = netEasePlayback.latestSnapshot { receive(actual) }
            lyricsSeekRevision &+= 1 // Re-anchor recovery even without a success receipt.
            if error is CancellationError { present(PlaybackSeekError.interrupted) } else { present(error) }
        }
    }
    func setVolume(percent: Int, deviceID: String?) async {
        await perform {
            try await currentPlayback.setVolume(
                percent: percent,
                on: deviceID
            )
        }
    }

    func loadDevices() async {
        let epoch = sourceGeneration
        let playback = currentPlayback
        devicesState = .loading
        do {
            let devices = try await playback.devices()
            guard epoch == sourceGeneration else { return }
            devicesState = .loaded(devices)
        } catch {
            guard epoch == sourceGeneration else { return }
            let appError = mapped(error)
            devicesState = .failed(.unavailable(appError.localizedDescription))
            presentedError = appError
        }
    }

    func transferPlayback(to deviceID: String) async {
        let epoch = sourceGeneration
        let playback = currentPlayback
        await perform {
            try await playback.transferPlayback(to: deviceID)
            guard epoch == sourceGeneration else { return }
            selectedDeviceID = deviceID
            await loadDevices()
        }
    }

    func playCatalog(_ item: SpotifyCatalogItem, contextURI: String? = nil, position: Int? = nil, shuffled: Bool = false) async throws {
        guard catalog.active, item.canPlay, let uri = item.uri else { throw SpotifyCatalogError.unavailable }
        guard !isPerformingAction else { return }
        isPerformingAction = true
        defer { isPerformingAction = false }
        let epoch = catalog.identity
        if selectedMusicService == .netease {
            guard netEaseSession.currentState.connected else { throw NetEaseError.expired }
            guard item.service == .netease else { throw MusicCatalogError.unavailable }
            let context = contextURI.flatMap { raw -> MusicResourceID? in
                let parts = raw.split(separator: ":")
                guard parts.count == 3, parts[0] == "netease", let kind = MusicCatalogKind(rawValue: String(parts[1])) else { return nil }
                return .init(service: .netease, kind: kind, scope: .catalog, rawValue: String(parts[2]))
            }
            if shuffled { try await netEasePlayback.playShuffled(item) }
            else { try await netEasePlayback.play(item: item, context: context, position: position) }
            guard catalog.identity == epoch else { throw CancellationError() }
            return
        }
        if selectedMusicService == .appleMusic {
            guard item.service == .appleMusic else { throw MusicCatalogError.unavailable }
            let context = contextURI.flatMap(MusicResourceID.init(appleURI:))
            if shuffled {
                try await applePlayback.playShuffled(item)
            } else {
                try await applePlayback.play(item: item, context: context, position: position)
            }
            guard catalog.identity == epoch else { throw CancellationError() }
            try? await applePlayback.refresh()
            return
        }
        guard item.service == .spotify else { throw MusicCatalogError.unavailable }
        let playback = environment.spotifyPlayback
        let deviceID = selectedDeviceID ?? playbackSnapshot?.device?.id
        if let contextURI, let position {
            try await playback.play(contextURI: contextURI, position: position, on: deviceID)
        } else {
            try await playback.play(uri: uri, on: deviceID)
        }
        guard catalog.active, catalog.identity == epoch else { throw CancellationError() }
        // A successful command must not be reported as failed just because its follow-up poll failed.
        try? await playback.refresh()
    }

    func progress(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        frozenSeekPosition ?? clock.position(at: uptime)
    }

    func lyricsPlaybackFrame(at uptime: Double = ProcessInfo.processInfo.systemUptime) -> LyricsPlaybackFrame {
        LyricsPlaybackFrame(snapshot: playbackSnapshot, position: progress(at: uptime),
                            playing: pendingLyricsSeek == nil && playbackSnapshot?.isPlaying == true,
                            seekRevision: lyricsSeekRevision, pending: pendingLyricsSeek ?? playbackSnapshot?.seekRequest,
                            confirmation: pendingLyricsSeek == nil ? lastLyricsSeekConfirmation : nil, legacySeekPosition: lyricsSeekPosition,
                            progressDraft: lyricsProgressDraft?.track == playbackSnapshot?.item?.uri ? lyricsProgressDraft?.time : nil,
                            lyricSeekLineID: confirmedLyricSeekLine?.revision == lyricsSeekRevision ? confirmedLyricSeekLine?.id : nil)
    }

    func selectMusicService(_ service: MusicServiceID) {
        guard service != selectedMusicService else { return }
        AppHaptics.shared.play(.selection)
        desktopLyrics.stop()
        setDesktopLyricsRunning(false)
        lockScreenKeepAlive.stop()
        sourceGeneration = UUID()
        currentPlayback.enterBackground()
        if selectedMusicService == .netease { netEasePlayback.deselect() }
        if selectedMusicService == .appleMusic {
            applePlayback.stop()
        }
        catalog.reset()
        clearPlayback()
        selectedMusicService = service
        musicPreferences.selected = service
        switch service {
        case .spotify: catalog = spotifyCatalog
        case .appleMusic: catalog = appleStore
        case .netease: catalog = netEaseStore
        }
        if currentServiceConnected || service == .netease {
            catalog.activate()
        }
        if service == .appleMusic { applePlayback.start() }
        if service == .netease { netEasePlayback.start() }
        if isForeground {
            currentPlayback.enterForeground()
        }
        Task { [weak self] in
            guard let self, currentServiceConnected else { return }
            try? await currentPlayback.refresh()
        }
    }

    var appleMusicMode: AppleMusicConnectionMode {
        nativeAppleSession?.mode ?? appleMusicState.mode
    }

    var appleMusicWebStorefrontOverride: String {
        appleModePreferences.webStorefront ?? ""
    }

    var hasAppleMusicWebToken: Bool {
        lyrics.apple?.credentials.hasMediaToken ?? false
    }

    func setAppleMusicMode(_ mode: AppleMusicConnectionMode) async {
        appleModePreferences.mode = mode
        guard let nativeAppleSession else { return }
        await nativeAppleSession.setMode(mode)
    }

    func setAppleMusicWebStorefront(_ storefront: String?) async {
        let normalized = storefront.flatMap(AppleMusicModePreferences.normalizedStorefront)
        appleModePreferences.webStorefront = normalized
        if let nativeAppleSession {
            await nativeAppleSession.setWebStorefront(normalized)
        }
    }

    func saveAndVerifyAppleMusicWebToken(_ rawToken: String) async throws {
        guard let appleProvider = lyrics.apple else {
            throw MusicServiceError.musicFailure(String(localized: "Apple 歌词服务未初始化，请重启应用后重试。"))
        }
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LyricsError.credentials
        }
        let previousToken = try? appleProvider.credentials.optionalMediaToken()
        suppressLyricsCredentialsHook = true
        defer { suppressLyricsCredentialsHook = false }
        try appleProvider.credentials.saveMedia(trimmed)
        do {
            try await appleProvider.probeAccount()
        } catch {
            try? appleProvider.credentials.saveMedia(previousToken ?? "")
            if error is CancellationError { throw CancellationError() }
            throw MusicServiceError.musicFailure(LyricsCoordinator.safeError(error))
        }
        lyrics.credentialsChanged()
        await refreshAppleMusic()
    }

    func clearAppleMusicWebToken() async throws {
        guard let appleProvider = lyrics.apple else { return }
        suppressLyricsCredentialsHook = true
        defer { suppressLyricsCredentialsHook = false }
        try appleProvider.credentials.saveMedia("")
        lyrics.credentialsChanged()
        await refreshAppleMusic()
    }

    func connectAppleMusic() async {
        await appleSession.connect()
    }

    func refreshAppleMusic() async {
        await appleSession.refresh()
    }

    func disconnectAppleMusic() {
        applePlayback.stop()
        appleSession.disconnect()
        appleMusicState = appleSession.currentState
        appleStore.reset()
        if selectedMusicService == .appleMusic {
            clearPlayback()
        }
    }

    func setShuffle(_ enabled: Bool, feedback: AppHaptics.Event? = .selection) async {
        await perform(feedback: playbackSnapshot?.shuffleEnabled != enabled ? feedback : nil) {
            try await currentPlayback.setShuffle(enabled)
        }
    }

    func setRepeat(_ mode: MusicRepeatMode, feedback: AppHaptics.Event? = .selection) async {
        await perform(feedback: playbackSnapshot?.repeatMode != mode ? feedback : nil) {
            try await currentPlayback.setRepeat(mode)
        }
    }

    func enqueue(_ item: MusicCatalogItem, next: Bool) async {
        await perform {
            let roomHandlesFeedback = selectedMusicService == .netease && netEasePlayback.isListeningTogether
            let epoch = sourceGeneration
            try await currentPlayback.enqueue(item, next: next)
            if !roomHandlesFeedback, !Task.isCancelled, epoch == sourceGeneration {
                AppHaptics.shared.play(.success)
            }
        }
    }

    func mutateAppleLibrary(_ action: @MainActor (any MusicLibraryMutating) async throws -> Void) async throws {
        guard selectedMusicService == .appleMusic, currentServiceConnected else { throw MusicCatalogError.signInRequired }
        let epoch = sourceGeneration
        do { try await action(appleLibrary) } catch {
            guard epoch == sourceGeneration else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard epoch == sourceGeneration else { throw CancellationError() }
        AppHaptics.shared.play(.success)
        // Force all private pages to reload from the service; never guess favorites.
        await appleStore.refreshContent()
    }

    func disconnectNetEase() {
        netEasePlayback.clearAccount()
        netEaseSession.disconnect()
        netEaseState = netEaseSession.currentState
        netEaseStore.reset(); netEaseStore.activate()
        if selectedMusicService == .netease { clearPlayback() }
    }

    func mutateNetEase(_ action: @MainActor (NetEaseLibrary) async throws -> Void) async throws {
        guard selectedMusicService == .netease, currentServiceConnected else { throw NetEaseError.expired }
        let epoch = sourceGeneration
        let context = netEaseSession.currentState.contextID
        try await action(netEaseLibrary)
        guard epoch == sourceGeneration, context == netEaseSession.currentState.contextID else { throw CancellationError() }
        if !Task.isCancelled { AppHaptics.shared.play(.success) }
        netEaseCatalog.invalidate()
        await netEaseStore.refreshContent()
    }

    private func prepareNetEase() {
        netEaseStore.activate()
        guard netEaseSessionTask == nil else { return }
        netEaseSessionTask = Task { [weak self] in
            guard let self else { return }
            for await state in netEaseSession.connectionStates {
                guard !Task.isCancelled else { return }
                let changed = state.contextID != netEaseState.contextID || state.connected != netEaseState.connected
                netEaseState = state
                if changed {
                    netEaseStore.reset()
                    netEasePlayback.accountChanged()
                    if selectedMusicService == .netease { clearPlayback() }
                }
                if state.connected {
                    netEaseStore.activate()
                    if selectedMusicService == .netease { netEasePlayback.start() }
                } else {
                    netEasePlayback.stop()
                    if selectedMusicService == .netease { clearPlayback() }
                    netEaseStore.activate()
                }
            }
        }
        netEasePlaybackTask = Task { [weak self] in
            guard let self else { return }
            for await snapshot in netEasePlayback.playbackSnapshots {
                guard !Task.isCancelled else { return }
                if selectedMusicService == .netease { receive(snapshot) }
            }
        }
        Task { await netEaseSession.refresh() }
    }

    private func resolveLockScreenAnimatedArtwork(for item: PlaybackItem) async -> LockScreenAnimatedArtworkSet? {
        guard #available(iOS 26.0, *) else { return nil }
        let settings = renderPreferences.configuration.validated().animatedArtwork ?? .init()
        guard settings.enabled,
              !UIAccessibility.isReduceMotionEnabled,
              ArtworkNetworkPolicy.shared.permits(allowCellular: settings.allowCellular),
              let track = TrackIdentity(item),
              let provider = lyrics.apple
        else {
            return nil
        }

        let lyricsSettings = lyrics.settings
        let candidate = (lyrics.track?.spotifyID == track.spotifyID) ? lyrics.selection.candidate : nil
        do {
            let songID: String
            if let candidate, candidate.source == .apple {
                songID = candidate.sourceID
            } else {
                let matches = try await provider.search(track: track, query: "", settings: lyricsSettings)
                guard !Task.isCancelled, let match = matches.first(where: { $0.score >= 70 }) else {
                    return nil
                }
                songID = match.sourceID
            }
            try Task.checkCancellation()
            let assets = try await provider.animatedArtwork(songID: songID, settings: lyricsSettings)
            try Task.checkCancellation()
            guard !assets.isEmpty else { return nil }
            return await LockScreenAnimatedArtworkStore.shared.prepareSet(
                assets: assets,
                allowCellular: settings.allowCellular,
                cachedSourceLookup: { url in
                    ArtworkMediaCache.shared.cached(url)
                }
            )
        } catch {
            return nil
        }
    }

    private func clearPlayback() {
        if case .endOfTrack = sleepTimer.mode {
            sleepTimer.cancel()
        }
        desktopLyrics.stop()
        setDesktopLyricsRunning(false)
        lockScreenLyrics.stopSession()
        lockScreenKeepAlive.stop()
        refreshBackgroundLyricsRuntime()
        lyricsMetadataTask?.cancel()
        lyrics.update(track: nil)
        playbackSnapshot = nil
        syncIdleTimer()
        lyricsSeekPosition = nil
        pendingLyricsSeek = nil; frozenSeekPosition = nil; lastLyricsSeekConfirmation = nil
        confirmedLyricSeekLine = nil
        if seekActionID != nil { seekActionID = nil; isPerformingAction = false }
        lyricsSeekRevision &+= 1
        devicesState = .idle
        clock = PlayerClock()
    }

    private func receive(_ snapshot: PlaybackSnapshot) {
        guard currentServiceConnected else { return }
        if let previous = playbackSnapshot, previous.item?.uri == snapshot.item?.uri,
           snapshot.sampledAtUptime < previous.sampledAtUptime { return }
        let previousURI = playbackSnapshot?.item?.uri
        if playbackSnapshot?.item?.uri != snapshot.item?.uri {
            lyricsSeekPosition = nil; lastLyricsSeekConfirmation = nil
            confirmedLyricSeekLine = nil
            if pendingLyricsSeek?.trackURI != snapshot.item?.uri { pendingLyricsSeek = nil; frozenSeekPosition = nil }
        } else if let confirmation = snapshot.seekConfirmation {
            if let pending = pendingLyricsSeek,
               confirmation.requestID != pending.id || confirmation.sourceGeneration != sourceGeneration { return }
            if confirmation.requestID != lastLyricsSeekConfirmation?.requestID {
                lastLyricsSeekConfirmation = confirmation
                lyricsSeekPosition = nil; lyricsSeekRevision &+= 1
                confirmedLyricSeekLine = pendingLyricsSeek?.lyricLineID.map { (lyricsSeekRevision, $0) }
                pendingLyricsSeek = nil; frozenSeekPosition = nil
                PlaybackSeekDiagnostics.shared.record("model-confirmed", actual: snapshot.position,
                                                      resource: confirmation.resourceGeneration, revision: snapshot.positionRevision)
            }
        } else if let previous = playbackSnapshot, snapshot.positionRevision != previous.positionRevision {
            // The provider published a new clock anchor. Passing its sampled
            // position as a request would make the interpolated display clock
            // wait to cross the sample in the wrong direction.
            let lineID = confirmedLyricSeekLine?.revision == lyricsSeekRevision
                && lyricsSeekPosition.map { abs(snapshot.position - $0) <= 0.25 } == true ? confirmedLyricSeekLine?.id : nil
            lyricsSeekPosition = nil
            lyricsSeekRevision &+= 1
            confirmedLyricSeekLine = lineID.map { (lyricsSeekRevision, $0) }
        }
        playbackSnapshot = snapshot
        clock = PlayerClock(anchor: snapshot)
        sleepTimer.handleTrackChange(previousURI: previousURI, currentURI: snapshot.item?.uri, isPlaying: snapshot.isPlaying)
        syncIdleTimer()
        updateLyricsMetadata(snapshot.item)
        desktopLyrics.playbackChanged()
        if lockScreenLyricsEnabled { lockScreenLyrics.synchronize(self) }
        refreshBackgroundLyricsRuntime()
    }

    private func prepareAppleMusic() {
        guard appleSessionTask == nil else { return }
        appleSessionTask = Task { [weak self] in
            guard let self else { return }
            for await state in appleSession.connectionStates {
                guard !Task.isCancelled else { return }
                let modeChanged = appleMusicState.mode != state.mode
                let changed = appleMusicState.storefront != state.storefront
                    || appleMusicState.contextID != state.contextID
                    || appleMusicState.capabilities.canModifyLibrary != state.capabilities.canModifyLibrary
                    || appleMusicState.connected != state.connected
                    || appleMusicState.capabilities.canBrowse != state.capabilities.canBrowse
                    || appleMusicState.webAccountAuthenticated != state.webAccountAuthenticated
                    || modeChanged
                appleMusicState = state
                if changed {
                    appleStore.reset()
                }
                if state.connected {
                    appleStore.activate()
                    if selectedMusicService == .appleMusic {
                        if modeChanged {
                            applePlayback.stop()
                        }
                        applePlayback.start()
                        if isForeground {
                            applePlayback.enterForeground()
                        }
                    }
                } else {
                    applePlayback.stop()
                    if selectedMusicService == .appleMusic {
                        clearPlayback()
                    }
                }
            }
        }
        applePlaybackTask = Task { [weak self] in
            guard let self else { return }
            for await snapshot in applePlayback.playbackSnapshots {
                guard !Task.isCancelled else { return }
                guard selectedMusicService == .appleMusic else { continue }
                receive(snapshot)
            }
        }
        Task { await appleSession.refresh() }
    }

    private func updateLyricsMetadata(_ item: PlaybackItem?) {
        let identity = TrackIdentity(item)
        let changed = lyrics.track?.spotifyID != identity?.spotifyID
        lyrics.update(track: identity)
        guard changed else { return }
        lyricsMetadataTask?.cancel()
        guard item?.service == .spotify, var identity, identity.isrc == nil, SpotifyCatalogDecoder.validID(identity.spotifyID) else { return }
        let client: SpotifyCatalogClient
        if let existing = spotifyMetadataClient {
            client = existing
        } else {
            let created = SpotifyCatalogClient(session: environment.spotifySession)
            spotifyMetadataClient = created
            client = created
        }
        lyricsMetadataTask = Task { [weak self] in
            guard let detail = try? await client.detail(kind: .track, id: identity.spotifyID),
                  !Task.isCancelled, let self, sessionState.isAuthenticated,
                  lyrics.track?.spotifyID == identity.spotifyID else { return }
            identity.isrc = detail.item.track?.isrc
            if identity.isrc != nil {
                lyrics.update(track: identity)
            }
        }
    }

    private func perform(feedback: AppHaptics.Event? = nil, _ operation: () async throws -> Void) async {
        guard !isPerformingAction else {
            return
        }
        isPerformingAction = true
        defer { isPerformingAction = false }
        let epoch = sourceGeneration
        if let feedback { AppHaptics.shared.play(feedback) }

        do {
            try await operation()
        } catch is CancellationError {
        } catch {
            if epoch == sourceGeneration {
                present(error)
            }
        }
    }

    private func present(_ error: Error) {
        presentedError = mapped(error)
    }

    private func mapped(_ error: Error) -> SpotifyServiceError {
        error as? SpotifyServiceError ?? (selectedMusicService != .spotify ? .musicFailure(error.localizedDescription) : .transport)
    }
}
