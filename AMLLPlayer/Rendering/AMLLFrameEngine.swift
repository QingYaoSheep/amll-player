import Foundation

struct AMLLSafeArea: Codable, Equatable, Sendable {
    var top = 0.0
    var leading = 0.0
    var bottom = 0.0
    var trailing = 0.0
}

struct AMLLRenderEnvironment: Codable, Equatable, Sendable {
    enum Anchor: String, Codable, Sendable { case top, center, bottom }
    var width: Double
    var height: Double
    var screenWidth: Double
    var fontSize: Double
    var safeArea = AMLLSafeArea()
    var displayScale = 1.0
    var recordBlossomDiagnostics: Bool? = nil
    var maximumFPS = 60
    var localeIdentifier = ""
    var layoutDirection = "ltr"
    var alignPosition = 0.1
    var alignAnchor = Anchor.top
    var reduceMotion = false
    var snapLinePresentation: Bool?
    var reduceTransparency = false
    var boldText = false
    var dynamicTypeScale = 1.0
    var voiceOver = false
    var enableSpring = true
    var enableScale = true
    /// Absent in older replay inputs means the pinned AMLL motion path.
    var animationStyle: LyricsAnimationStyle?
    var appleMusicAnimation: LyricsBlossomAnimationOptions?
    var increasedContrast: Bool? = nil
    var documentLanguage: String? = nil
    var enableBlur = true
    /// Absent in older engine replays, whose blur targets capped at 5 pt.
    var lyricBlurMaximum: Double?
    var tabletTypography: TabletLyricTypography?
    var pageAnchorMode: LyricsPageAnchorMode? = nil
    var primaryFontAscent: Double? = nil
    var hidePassedLines = false
    var alwaysPostpositionBackground = false
    var advance = 0.3
    var dotHeight = 16.0
}

enum AMLLPlaybackEvent: Sendable, Equatable {
    case snapshot
    case seek(revision: Int)
    case trackChanged
    case paused
    case resumed
}

struct AMLLPlayerInput: Sendable {
    var position: Double
    var offset: Double = 0
    var playing: Bool
    /// Explicit event revision; ordinary clock corrections must not be inferred to be seeks.
    var seekRevision = 0
    /// The requested position can precede the authoritative Spotify clock update.
    var seekPosition: Double?
    var progressDraft: Double? = nil
    var lyricSeekLineID: String? = nil
    var seeking = false
    var awaitingSeekConfirmation = false
    var document: LyricsDocument?
    var playbackSnapshot: PlaybackSnapshot?
    var artworkURL: URL?
    var configuration: LyricsRenderConfiguration?
    var event: AMLLPlaybackEvent?

    init(position: Double, offset: Double = 0, playing: Bool, seekRevision: Int = 0, seekPosition: Double? = nil,
         seeking: Bool = false, awaitingSeekConfirmation: Bool = false, document: LyricsDocument? = nil,
         playbackSnapshot: PlaybackSnapshot? = nil, artworkURL: URL? = nil,
         configuration: LyricsRenderConfiguration? = nil, event: AMLLPlaybackEvent? = nil)
    {
        self.position = position
        self.offset = offset
        self.playing = playing
        self.seekRevision = seekRevision
        self.seekPosition = seekPosition
        self.seeking = seeking; self.awaitingSeekConfirmation = awaitingSeekConfirmation
        self.document = document
        self.playbackSnapshot = playbackSnapshot
        self.artworkURL = artworkURL
        self.configuration = configuration
        self.event = event
    }
}

enum AMLLInteraction: Sendable {
    case beginBrowsing
    case browseBy(Double)
    case endBrowsing(velocity: Double)
    case resumeFollowing
    case seek(lineID: String)
    case playPause
    case previous
    case next
    case volume(Double)
    case beginDismissal
    case cancelDismissal
    case finishDismissal
}

struct AMLLFrameState: Codable, Sendable {
    struct Row: Codable, Equatable, Sendable {
        struct BlossomInk: Codable, Equatable, Sendable {
            var base: Double
            var front: Double
        }
        enum VisualFocus: String, Codable, Equatable, Sendable {
            case waiting, preparing, current, holding, passed
        }

        var lineIndex: Int
        var groupIndex: Int
        var y: Double
        var scale: Double
        var brightAlpha: Double
        var darkAlpha: Double
        var wordClock: AMLLWordAnimationClock
        var opacity: Double
        var blur: Double
        var active: Bool
        var hidden: Bool
        var visualFocus: VisualFocus
        var fillComplete: Bool
        var hdrHold: Bool
        struct Retirement: Codable, Equatable, Sendable {
            var startedAt: Double
            var progress: Double
            var hdrWeight: Double
        }

        struct WordExit: Codable, Equatable, Sendable {
            var clock: AMLLWordAnimationClock
            var weight: Double
            var elapsed: Double?
            var emphasisClock: LyricsBlossomEmphasisClock? = nil
        }
        var blossomWordExit: WordExit?
        var retirement: Retirement?
        var positionMotion: AMLLScheduledSpring.Schedule?
        var blossomInk: BlossomInk? = nil

        private enum CodingKeys: String, CodingKey {
            case lineIndex, groupIndex, y, scale, brightAlpha, darkAlpha, wordClock, opacity, blur, active, hidden
            case visualFocus, fillComplete, hdrHold, retirement, positionMotion, blossomWordExit, blossomInk
        }

        init(lineIndex: Int, groupIndex: Int, y: Double, scale: Double, brightAlpha: Double, darkAlpha: Double,
             wordClock: AMLLWordAnimationClock, opacity: Double = 1, blur: Double = 0,
             active: Bool = false, hidden: Bool = false, visualFocus: VisualFocus = .waiting,
             fillComplete: Bool = false, hdrHold: Bool = false,
             positionMotion: AMLLScheduledSpring.Schedule? = nil, retirement: Retirement? = nil,
             blossomWordExit: WordExit? = nil, blossomInk: BlossomInk? = nil)
        {
            self.lineIndex = lineIndex; self.groupIndex = groupIndex; self.y = y; self.scale = scale
            self.brightAlpha = brightAlpha; self.darkAlpha = darkAlpha; self.wordClock = wordClock
            self.opacity = opacity; self.blur = blur; self.active = active; self.hidden = hidden
            self.visualFocus = visualFocus; self.fillComplete = fillComplete; self.hdrHold = hdrHold
            self.positionMotion = positionMotion; self.retirement = retirement
            self.blossomWordExit = blossomWordExit
            self.blossomInk = blossomInk
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            lineIndex = try values.decode(Int.self, forKey: .lineIndex)
            groupIndex = try values.decode(Int.self, forKey: .groupIndex)
            y = try values.decode(Double.self, forKey: .y)
            scale = try values.decode(Double.self, forKey: .scale)
            brightAlpha = try values.decode(Double.self, forKey: .brightAlpha)
            darkAlpha = try values.decode(Double.self, forKey: .darkAlpha)
            wordClock = try values.decode(AMLLWordAnimationClock.self, forKey: .wordClock)
            opacity = try values.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
            blur = try values.decodeIfPresent(Double.self, forKey: .blur) ?? 0
            active = try values.decodeIfPresent(Bool.self, forKey: .active) ?? false
            hidden = try values.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
            visualFocus = try values.decodeIfPresent(VisualFocus.self, forKey: .visualFocus) ?? .waiting
            fillComplete = try values.decodeIfPresent(Bool.self, forKey: .fillComplete) ?? false
            hdrHold = try values.decodeIfPresent(Bool.self, forKey: .hdrHold) ?? false
            retirement = try values.decodeIfPresent(Retirement.self, forKey: .retirement)
            positionMotion = try values.decodeIfPresent(AMLLScheduledSpring.Schedule.self, forKey: .positionMotion)
            blossomWordExit = try values.decodeIfPresent(WordExit.self, forKey: .blossomWordExit)
            blossomInk = try values.decodeIfPresent(BlossomInk.self, forKey: .blossomInk)
        }
    }

    struct Interlude: Codable, Equatable, Sendable {
        var start: Double
        var end: Double
        var anchor: Int
        var duet: Bool
        var y: Double
    }

    struct Background: Codable, Equatable, Sendable {
        var artworkURL: URL?
        var blur: Double
        var progress: Double
        var seed: UInt64

        private enum CodingKeys: String, CodingKey { case artworkURL, blur, progress, seed }

        init(artworkURL: URL? = nil, blur: Double = 0, progress: Double = 0, seed: UInt64 = 0) {
            self.artworkURL = artworkURL
            self.blur = blur
            self.progress = progress
            self.seed = seed
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            artworkURL = try values.decodeIfPresent(URL.self, forKey: .artworkURL)
            blur = try values.decodeIfPresent(Double.self, forKey: .blur) ?? 0
            progress = try values.decodeIfPresent(Double.self, forKey: .progress) ?? 0
            seed = try values.decodeIfPresent(UInt64.self, forKey: .seed) ?? 0
        }
    }

    struct Controls: Codable, Equatable, Sendable {
        var visible: Bool
        var progress: Double
        var enabled: Bool

        private enum CodingKeys: String, CodingKey { case visible, progress, enabled }

        init(visible: Bool = false, progress: Double = 0, enabled: Bool = false) {
            self.visible = visible
            self.progress = progress
            self.enabled = enabled
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            visible = try values.decodeIfPresent(Bool.self, forKey: .visible) ?? false
            progress = try values.decodeIfPresent(Double.self, forKey: .progress) ?? 0
            enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        }
    }

    var lyricTime: Double
    var animationTime: Double
    var focusGroup: Int
    var rows: [Row]
    var interlude: Interlude?
    var browsing: Bool
    var settled: Bool
    var background = Background()
    var controls = Controls()
    var blossomDiagnostics: String? = nil
    var transitionProgress = 1.0

    private enum CodingKeys: String, CodingKey {
        case lyricTime, animationTime, focusGroup, rows, interlude, browsing, settled, background, controls, blossomDiagnostics, transitionProgress
    }

    init(lyricTime: Double, animationTime: Double, focusGroup: Int, rows: [Row], interlude: Interlude?, browsing: Bool,
         settled: Bool, background: Background = .init(), controls: Controls = .init(), blossomDiagnostics: String? = nil, transitionProgress: Double = 1)
    {
        self.lyricTime = lyricTime; self.animationTime = animationTime; self.focusGroup = focusGroup
        self.rows = rows; self.interlude = interlude; self.browsing = browsing; self.settled = settled
        self.blossomDiagnostics = blossomDiagnostics
        self.background = background; self.controls = controls; self.transitionProgress = transitionProgress
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        lyricTime = try values.decode(Double.self, forKey: .lyricTime)
        animationTime = try values.decode(Double.self, forKey: .animationTime)
        focusGroup = try values.decode(Int.self, forKey: .focusGroup)
        rows = try values.decode([Row].self, forKey: .rows)
        interlude = try values.decodeIfPresent(Interlude.self, forKey: .interlude)
        browsing = try values.decode(Bool.self, forKey: .browsing)
        settled = try values.decode(Bool.self, forKey: .settled)
        background = try values.decodeIfPresent(Background.self, forKey: .background) ?? .init()
        controls = try values.decodeIfPresent(Controls.self, forKey: .controls) ?? .init()
        blossomDiagnostics = try values.decodeIfPresent(String.self, forKey: .blossomDiagnostics)
        transitionProgress = try values.decodeIfPresent(Double.self, forKey: .transitionProgress) ?? 1
    }
}

/// Deterministic native host for the pinned timeline/group/layout/scroll algorithms.
/// It owns one spring per group/transform, independent of visibility and view recycling.
struct AMLLFrameEngine {
    let runStore = LyricsBlossomRunStore()
    let nativeMaskStore = LyricsXNativeMaskStore()
    private let blossomRecords: [LyricsBlossomSelectionSchedule.Record]
    private let blossomOrdinaryRecords: [LyricsBlossomSelectionSchedule.Record]
    private let blossomTimedRows: Set<Int>
    private let blossomHasTimedLyrics: Bool
    private struct BackgroundVoice {
        var offset = AMLLScheduledSpring()
        var linearOffset = AMLLSourceTransition()
        var clock = AMLLWordAnimationClock()
        var alpha = LyricsBlossomBackgroundAlpha()
        var release: GroupMotion.WordRelease?
    }
    private var voiceStates: [Int: BackgroundVoice] = [:]
    private var blossomSelector = LyricsBlossomSelectionSchedule()
    private var nativeSelection = LyricsXNativeSelection()
    private var nativeRemovedRows: Set<Int> = []
    private var nativeLineBlur = LyricsXNativeLineBlur.State()
    private var lastNativeBlurMaximum: Double?
    private var tapFreezeUntil = -Double.infinity
    private var lastClickedSeek = false
    private var browsingEndedAt: Double?
    private var blossomNeedsRebase = true
    private(set) var blossomSchedule: LyricsBlossomSelectionSchedule.Output?

    private struct GroupMotion {
        struct WordRelease {
            let start: Double
            let clock: AMLLWordAnimationClock
            let emphasisClock: LyricsBlossomEmphasisClock

            func presentation(at time: Double, easesOut: Bool) -> AMLLFrameState.Row.WordExit {
                let elapsed = min(3, max(0, time - start))
                return .init(clock: clock, weight: easesOut ? LyricsBlossomWordEmphasis.releaseWeight(elapsed: elapsed) : 0,
                             elapsed: elapsed, emphasisClock: emphasisClock)
            }
        }

        var mainWordRelease: WordRelease?
        var backgroundWordRelease: WordRelease?
        var y = AMLLScheduledSpring()
        var slide = AMLLScheduledSpring(-80)
        var mainScale = LyricsAnimationSpring(100)
        var mainScaleParameters = AMLLSpringParameters.scale
        var backgroundScale = LyricsAnimationSpring(100)
        var mainScaleWait: LyricsBlossomScaleWait?
        var backgroundScaleWait: LyricsBlossomScaleWait?
        var yTransition = AMLLSourceTransition()
        var slideTransition = AMLLSourceTransition(-80)
        var mainScaleTransition = AMLLSourceTransition(100)
        var backgroundScaleTransition = AMLLSourceTransition(100)
        var opacityTransition = AMLLSourceTransition(1)
        var blurTransition = AMLLSourceTransition()
        var blossomBackgroundBlur = AMLLSourceTransition()
        var mainAlpha = AMLLMaskAlpha()
        var backgroundAlpha = AMLLMaskAlpha()
        var mainLightUp = LyricsBlossomFocusAlpha()
        var backgroundLightUp = LyricsBlossomFocusAlpha()
        var blossomBackgroundAlpha = LyricsBlossomBackgroundAlpha()
        var mainWords = AMLLWordAnimationClock()
        var backgroundWords = AMLLWordAnimationClock()
        var active = false
        var opacity = 1.0
        var blur = 0.0
        var mainCompleted = false
        var visualActive = false
        var backgroundVisualActive = false
        var mainSinging = false
        var backgroundSinging = false
        var mainFocusRetained = false
        var backgroundCompleted = false
        var backgroundFocusRetained = false
        var completedReleaseAt: Double?
        var mainRetirement: AMLLFocusRetirement?
        var backgroundRetirement: AMLLFocusRetirement?
        var blossomCommands: [LyricsBlossomSelectionSchedule.Channel: Int] = [:]
        var blossomScale = AMLLScheduledSpring(100)
        var blossomBackgroundScale = AMLLScheduledSpring(100)
        var textAlpha = AMLLScheduledSpring(Double(Float(0.175)))
        var blossomBase = AMLLScheduledSpring(0.175)
        var blossomFront = AMLLScheduledSpring(0.175)

        mutating func configureSelectionCompletion(_ enabled: Bool) {
            y.requireAccelerationAtRest = enabled
            mainScale.requireAccelerationAtRest = enabled
            backgroundScale.requireAccelerationAtRest = enabled
            mainLightUp.requireAccelerationAtRest = enabled
            backgroundLightUp.requireAccelerationAtRest = enabled
            yTransition.requiresDuration = enabled
            mainScaleTransition.requiresDuration = enabled
            backgroundScaleTransition.requiresDuration = enabled
            opacityTransition.requiresDuration = enabled
        }

        mutating func advanceScales(delta: Double, endingAt end: Double) {
            LyricsBlossomScaleWait.advance(&mainScale, pending: &mainScaleWait, delta: delta, endingAt: end)
            LyricsBlossomScaleWait.advance(&backgroundScale, pending: &backgroundScaleWait, delta: delta, endingAt: end)
        }

        mutating func switchProgressDrag(_ dragging: Bool, at time: Double) {
            if dragging {
                yTransition.setPosition(y.position)
                slideTransition.setPosition(slide.position)
                mainScaleTransition.setPosition(mainScale.position)
                backgroundScaleTransition.setPosition(backgroundScale.position)
            } else {
                y.resume(position: yTransition.value, velocity: yTransition.velocity, at: time)
                slide.resume(position: slideTransition.value, velocity: slideTransition.velocity, at: time)
                mainScale.resume(position: mainScaleTransition.value, velocity: mainScaleTransition.velocity, target: mainScale.target)
                backgroundScale.resume(position: backgroundScaleTransition.value, velocity: backgroundScaleTransition.velocity,
                                       target: backgroundScale.target)
            }
        }

        mutating func targetScales(main: Double, background: Double, at time: Double, delay: Double) {
            LyricsBlossomScaleWait.retarget(&mainScale, pending: &mainScaleWait, target: main, at: time, delay: delay)
            LyricsBlossomScaleWait.retarget(&backgroundScale, pending: &backgroundScaleWait, target: background, at: time, delay: delay)
        }
    }

    let document: AMLLDisplayDocument
    private var environment: AMLLRenderEnvironment
    private var heights: [Double]
    private var motions: [GroupMotion]
    private var timeline = AMLLSourceTimeline()
    private var singingTimeline = AMLLSourceTimeline()
    private var animationTime = 0.0
    private var scrollOffset = 0.0
    private var previousPreceding = 0.0
    private var scrollVelocity = 0.0
    private var scrollMinimum = 0.0
    private var scrollMaximum = 0.0
    private var lastInteraction = 0.0
    // Keep the selector's motion tickets even when presentation doesn't scroll.
    func retainsFocus(_ group: Int) -> Bool {
        motions.indices.contains(group) && (motions[group].mainFocusRetained || visualFocus == group)
    }

    private var browsing = false
    private var touching = false
    private var resumeAtLineStart: Double?
    private var dirty = true
    private var firstFrame = true
    private var previousInput: AMLLPlayerInput?
    private var pendingSeek: (target: Double, origin: Double, requestedAt: Double)?
    /// Advances when the actual lyric clock is reanchored, including delayed seek delivery.
    private(set) var timeAnchorRevision = 0
    private var interlude: AMLLFrameState.Interlude?
    private var visualFocus: Int?
    private var pendingVisualFocus: (index: Int, startTime: Double)?
    private var positionRevision = 0
    private var positionReset = false
    private var blossomHardPosition = false
    private var blossomProgressDragging = false
    private var previousBlossomFamily: Int?
    private var blossomReturnsFromBrowsing = false
    private var usesBlossomRowCommands: Bool {
        environment.animationStyle == .appleMusic164
            && LyricsBlossomSelectionSchedule.supported((environment.appleMusicAnimation ?? .init()).selectionFamily)
    }
    private var blossomBlurBypass = 0.0
    private var usesSpringGeometry: Bool { environment.enableSpring && !blossomProgressDragging && !environment.reduceMotion }
    private var releasedForInterlude = false
    private var previousSongEnded = false

    private static func backgroundSeed(for artworkURL: URL?) -> UInt64 {
        guard let value = artworkURL?.absoluteString, !value.isEmpty else { return 0 }
        // FNV-1a keeps the background deterministic across launches and
        // devices while avoiding Swift's process-randomized Hasher seed.
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }

    private static func selectionRecords(_ document: AMLLDisplayDocument, associatedStarts: Bool)
        -> [LyricsBlossomSelectionSchedule.Record] {
        var records: [LyricsBlossomSelectionSchedule.Record] = []
        var previousEnd = 0.0
        let ordered = document.groups.indices.sorted {
            let a = document.groups[$0].main
            let b = document.groups[$1].main
            return (document.lines[a].ttmlParagraph ?? a) < (document.lines[b].ttmlParagraph ?? b)
        }
        for index in ordered {
            let main = document.groups[index].main
            guard !document.sourceBackgroundFlags[main], !document.lines[main].isCredits else { continue }
            let start = Double(Float(min(document.sourceLineStarts[main], document.actualLineStarts[main]))), end = Double(Float(document.sourceLineEnds[main]))
            guard start.isFinite, end.isFinite else { continue }
            if Float(start) - Float(previousEnd) > 7 {
                records.append(.init(index: document.groups.count + index,
                    start: Double(Float(previousEnd + 0.5)), end: start, lastWordEnd: start, interlude: true))
            }
            var effectiveStart = start
            if associatedStarts {
                for background in document.voices[index] {
                    let line = document.lines[background]
                    let firstTimed = line.precision == .word ? line.words.lazy.map(\.start).filter(\.isFinite).min() : nil
                    let paragraphStart = document.sourceLineStarts[background]
                    effectiveStart = min(effectiveStart, paragraphStart.isFinite ? paragraphStart : start, firstTimed ?? start)
                }
            }
            records.append(.init(index: index, start: Double(Float(effectiveStart)),
                end: end, lastWordEnd: Double(Float(document.lines[main].words.last?.end ?? end)), sourceStart: start))
            if !document.lines[main].words.isEmpty || !document.lines[main].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                previousEnd = end
            }
        }
        return records
    }

    private func blossomGroup(for key: Int) -> Int {
        document.groups.indices.contains(key) ? key : max(0, key - document.groups.count - 1)
    }

    private func blossomRows(_ keys: [Int]) -> Set<Int> {
        Set(keys.flatMap { key -> [Int] in
            guard document.groups.indices.contains(key) else { return [] }
            let group = document.groups[key]
            return [group.main] + document.voices[key]
        })
    }

    private func pendingBlossomTickets() -> Set<LyricsBlossomSelectionSchedule.Ticket> {
        var pending: Set<LyricsBlossomSelectionSchedule.Ticket> = []
        guard !environment.reduceMotion, !browsing else { return pending }
        for (index, motion) in motions.enumerated() {
            for (channel, generation) in motion.blossomCommands {
                let running = switch channel {
                case .position: environment.enableSpring && motion.y.commandGeneration == generation && !motion.y.arrived
                case .scale: motion.blossomScale.commandGeneration == generation && !motion.blossomScale.arrived
                case .baseAlpha: motion.blossomBase.commandGeneration == generation && !motion.blossomBase.arrived
                case .foregroundAlpha: motion.blossomFront.commandGeneration == generation && !motion.blossomFront.arrived
                }
                if running { pending.insert(.init(row: index, channel: channel, generation: generation)) }
            }
        }
        return pending
    }

    init(document: AMLLDisplayDocument, environment: AMLLRenderEnvironment, heights: [Double]) {
        let document = environment.animationStyle == .appleMusic164 && !document.blossomGrouping
            && document.sourceBackgroundFlags.contains(true) ? AMLLDisplayDocument(lines: document.source, blossom: true, credits: document.credits) : document
        self.document = document
        blossomRecords = Self.selectionRecords(document, associatedStarts: true)
        blossomOrdinaryRecords = Self.selectionRecords(document, associatedStarts: false)
        blossomTimedRows = Set(document.lines.indices.filter { index in
            let line = document.lines[index]
            guard line.precision == .word, let first = line.words.first else { return false }
            return !first.text.isEmpty && first.start.isFinite && first.end.isFinite && first.end > first.start
        })
        // Source renderer +0x474 is song-wide. The selector pre-roll and
        // selection spring both read it, including in the older families.
        blossomHasTimedLyrics = document.groups.contains { group in
            let line = document.lines[group.main]
            return line.precision == .word && line.words.contains {
                !$0.text.isEmpty && $0.start.isFinite && $0.end.isFinite && $0.end > $0.start
            }
        }
        let nativeRows: [LyricsXNativeSelection.Row] = blossomRecords.map { record in
            let kind: LyricsXNativeSelection.Row.Kind = record.interlude ? .instrumental : .text
            var end = record.end
            if !record.interlude, document.voices.indices.contains(record.index) {
                for child in document.voices[record.index] {
                    end = max(end, document.actualLineEnds[child])
                }
            }
            return .init(index: record.index, start: record.start, end: end,
                         primaryEnd: record.interlude ? nil : record.lastWordEnd, kind: kind)
        }
        nativeSelection = LyricsXNativeSelection(lines: nativeRows, timedWords: blossomHasTimedLyrics)
        self.environment = environment
        self.heights = heights
        motions = document.groups.map { group in
            var motion = GroupMotion()
            let style = environment.animationStyle ?? .amll
            motion.configureSelectionCompletion(style == .appleMusic164
                && LyricsBlossomSelectionSchedule.supported((environment.appleMusicAnimation ?? .init()).selectionFamily))
            motion.y.selectStyle(style); motion.slide.selectStyle(style)
            motion.mainScale.selectStyle(style); motion.backgroundScale.selectStyle(style)
            motion.y.setPosition(environment.height * 2)
            if style == .appleMusic164 {
                motion.slide.setPosition(0)
                motion.slideTransition.setPosition(0)
            } else if group.backgroundFirst {
                motion.slide.setPosition(80)
            }
            let motionStyle = LyricsAnimationMotion(style: environment.animationStyle ?? .amll)
            motion.y.updateParameters(motionStyle.initialVertical.sourceParameters)
            motion.slide.updateParameters(motionStyle.initialVertical.sourceParameters)
            motion.mainScale.updateParameters(motionStyle.mainScale.sourceParameters)
            motion.mainScaleParameters = motionStyle.mainScale
            motion.backgroundScale.updateParameters(motionStyle.backgroundScale.sourceParameters)
            return motion
        }
    }

    mutating func resize(environment: AMLLRenderEnvironment, heights: [Double]) {
        guard self.environment != environment || self.heights != heights else { return }
        if self.environment.animationStyle != environment.animationStyle
            || self.environment.appleMusicAnimation != environment.appleMusicAnimation {
            runStore.reset()
            nativeMaskStore.reset()
            nativeRemovedRows.removeAll()
            nativeLineBlur = LyricsXNativeLineBlur.State()
            lastNativeBlurMaximum = nil
            voiceStates.removeAll()
            blossomNeedsRebase = true
            for index in motions.indices {
                motions[index].mainWordRelease = nil
                motions[index].backgroundWordRelease = nil
            }
        }
        if self.environment.enableSpring != environment.enableSpring
            || self.environment.reduceMotion != environment.reduceMotion {
            blossomSelector.invalidateTickets()
        }
        if self.environment.enableSpring != environment.enableSpring,
           !self.environment.reduceMotion, !environment.reduceMotion {
            for index in motions.indices {
                if environment.enableSpring && !self.environment.enableSpring {
                    motions[index].blossomScale.setPosition(motions[index].mainScaleTransition.value, at: animationTime)
                    motions[index].blossomBackgroundScale.setPosition(motions[index].backgroundScaleTransition.value, at: animationTime)
                }
                if environment.enableSpring {
                    let y = motions[index].yTransition, slide = motions[index].slideTransition
                    let main = motions[index].mainScaleTransition, background = motions[index].backgroundScaleTransition
                    let mainTarget = motions[index].mainScale.target, backgroundTarget = motions[index].backgroundScale.target
                    motions[index].y.resume(position: y.value, velocity: y.velocity, at: animationTime)
                    motions[index].slide.resume(position: slide.value, velocity: slide.velocity, at: animationTime)
                    motions[index].mainScale.resume(position: main.value, velocity: main.velocity, target: mainTarget)
                    motions[index].backgroundScale.resume(position: background.value, velocity: background.velocity, target: backgroundTarget)
                } else {
                    let y = motions[index].y, slide = motions[index].slide
                    let main = motions[index].mainScale, background = motions[index].backgroundScale
                    motions[index].yTransition.setPosition(y.position)
                    motions[index].yTransition.setTarget(y.target, initialVelocity: y.velocity)
                    motions[index].slideTransition.setPosition(slide.position)
                    motions[index].slideTransition.setTarget(slide.target, initialVelocity: slide.velocity)
                    motions[index].mainScaleTransition.setPosition(usesBlossomRowCommands ? motions[index].blossomScale.position : main.position)
                    motions[index].mainScaleTransition.setTarget(main.target, initialVelocity: main.velocity)
                    motions[index].backgroundScaleTransition.setPosition(usesBlossomRowCommands ? motions[index].blossomBackgroundScale.position : background.position)
                    motions[index].backgroundScaleTransition.setTarget(background.target, initialVelocity: background.velocity)
                }
            }
        }
        if (self.environment.animationStyle ?? .amll) != (environment.animationStyle ?? .amll)
            || self.environment.appleMusicAnimation != environment.appleMusicAnimation {
            let policy = LyricsAnimationMotion(style: environment.animationStyle ?? .amll, options: environment.appleMusicAnimation)
            let interval = timeline.focus > 0 && timeline.focus < document.timings.count
                ? (document.timings[timeline.focus].startTime - document.timings[timeline.focus - 1].startTime) / 1000 : nil
            let vertical = policy.vertical(lineInterval: interval, gap: sourceGap(at: timeline.focus), seeking: false, interlude: interlude != nil)
            for index in motions.indices {
                // Parameter changes retain the solver's presented position, velocity,
                // queued position deadline, lyric clocks and focus/retirement events.
                let style = environment.animationStyle ?? .amll
                motions[index].configureSelectionCompletion(style == .appleMusic164
                    && LyricsBlossomSelectionSchedule.supported((environment.appleMusicAnimation ?? .init()).selectionFamily))
                motions[index].mainScaleWait = nil
                motions[index].backgroundScaleWait = nil
                if (self.environment.animationStyle ?? .amll) != style {
                    let slide = style == .appleMusic164 ? 0.0 : (document.groups[index].backgroundFirst ? 80.0 : -80.0)
                    motions[index].slide.setPosition(slide, at: animationTime)
                    motions[index].slideTransition.setPosition(slide)
                    if style == .appleMusic164 {
                        motions[index].blossomScale.setPosition(motions[index].mainScale.position, at: animationTime)
                        motions[index].blossomBackgroundScale.setPosition(motions[index].backgroundScale.position, at: animationTime)
                        motions[index].mainLightUp.resume(bright: motions[index].mainAlpha.bright, dark: motions[index].mainAlpha.dark)
                        motions[index].backgroundLightUp.resume(bright: motions[index].backgroundAlpha.bright, dark: motions[index].backgroundAlpha.dark)
                    } else {
                        let mainScale = motions[index].blossomScale.position, bgScale = motions[index].blossomBackgroundScale.position
                        if usesBlossomRowCommands {
                            motions[index].mainScale.setPosition(mainScale)
                            motions[index].backgroundScale.setPosition(bgScale)
                        }
                        let main = motions[index].mainLightUp.value, background = motions[index].backgroundLightUp.value
                        motions[index].mainAlpha.resume(bright: main.bright, dark: main.dark)
                        motions[index].backgroundAlpha.resume(bright: background.bright, dark: background.dark)
                    }
                }
                motions[index].y.selectStyle(style); motions[index].slide.selectStyle(style)
                motions[index].mainScale.selectStyle(style); motions[index].backgroundScale.selectStyle(style)
                motions[index].backgroundScale.updateParameters(policy.backgroundScale.sourceParameters)
                motions[index].y.updateParameters(vertical.sourceParameters)
                motions[index].slide.updateParameters(vertical.sourceParameters)
                let scale = policy.mainScale(focused: motions[index].visualActive)
                if motions[index].mainScaleParameters != scale {
                    motions[index].mainScale.updateParameters(scale.sourceParameters)
                    motions[index].mainScaleParameters = scale
                }
            }
        }
        positionReset = self.environment.width != environment.width || self.environment.height != environment.height
            || self.heights != heights
        if positionReset { blossomNeedsRebase = true }
        self.environment = environment; self.heights = heights; dirty = true
    }

    mutating func handle(_ interaction: AMLLInteraction) {
        switch interaction {
        case .beginBrowsing:
            touching = true; browsing = true; scrollVelocity = 0
            blossomSelector.invalidateTickets()
            resumeAtLineStart = nil
            browsingEndedAt = nil
        case let .browseBy(delta):
            guard delta.isFinite else { return }
            scrollOffset = min(scrollMaximum, max(scrollMinimum, scrollOffset + delta))
        case let .endBrowsing(velocity):
            touching = false
            // Standard iOS UIScrollView deceleration rate (0.998 / ms -> tau ~= 0.50 s).
            // Units are points/ms; the decay below integrates independently of display refresh.
            scrollVelocity = velocity.isFinite ? min(4.5, max(-4.5, velocity / 1000)) : 0
            let releasedTime = (previousInput?.position ?? 0) - (previousInput?.offset ?? 0)
            resumeAtLineStart = document.groups.compactMap { group in
                document.lines[group.main].isCredits ? nil : document.actualLineStarts[group.main]
            }
            .filter { $0 > releasedTime }.min()
            browsingEndedAt = animationTime
        case .resumeFollowing:
            blossomReturnsFromBrowsing = usesBlossomRowCommands && browsing
            touching = false; browsing = false; scrollOffset = 0; scrollVelocity = 0
            resumeAtLineStart = nil
            browsingEndedAt = nil
            pendingVisualFocus = nil
            visualFocus = nil
        default: return
        }
        lastInteraction = animationTime; dirty = true
    }

    mutating func render(_ input: AMLLPlayerInput, delta: Double) -> AMLLFrameState {
        let elapsed = delta.isFinite ? max(0, delta) : 0
        // Keep the exact committed boundary. Reconstructing it as (time + dt)
        // - dt can round backwards and make a scheduled spring reject the frame.
        var frameStart = animationTime
        animationTime += elapsed
        let rawTime = ((input.position.isFinite ? input.position : 0) - (input.offset.isFinite ? input.offset : 0)) * 1000
        // DomLyricPlayer.setCurrentTime uses Math.round (ties toward +infinity).
        let time = floor(rawTime + 0.5)
        let songEnded = (input.playbackSnapshot?.duration ?? 0) > 0
            && input.position >= (input.playbackSnapshot?.duration ?? 0)
        if songEnded != previousSongEnded {
            dirty = true
            previousSongEnded = songEnded
        }
        let eventRequiresSeek = switch input.event {
        case .seek, .trackChanged: true
        default: false
        }
        let revisionChanged = previousInput.map { $0.seekRevision != input.seekRevision } ?? false
        let seekRequested = input.seeking || eventRequiresSeek || revisionChanged
        if seekRequested {
            if let target = input.seekPosition, target.isFinite, abs(target - input.position) > 0.001 {
                // A revision can arrive with the same request just after its
                // audio read-back. Compare against the pre-seek presentation,
                // not an already interpolated sample at the destination.
                if pendingSeek?.target != target {
                    pendingSeek = (target, previousInput?.position ?? input.position, animationTime)
                }
            } else {
                pendingSeek = nil
            }
        }
        if input.seekPosition == nil {
            pendingSeek = nil
        }
        var seekArrived = false
        if let pending = pendingSeek {
            // Accept only movement toward this explicit request. Do not infer
            // a seek from ordinary snapshot corrections or rewrite song time.
            let moved = pending.target < pending.origin
                ? input.position <= (pending.origin + pending.target) / 2
                : input.position >= pending.target - 0.001
            let tolerance = 0.25 + (input.playing ? animationTime - pending.requestedAt : 0)
            if moved, abs(input.position - pending.target) <= tolerance {
                seekArrived = true
                pendingSeek = nil
            }
        }
        // A request can precede the player's new clock. Preserve the browsed
        // presentation until confirmation, then reset time once and animate
        // the position independently. Never first return to the old focus.
        let seeking = firstFrame || (!input.awaitingSeekConfirmation && ((seekRequested && pendingSeek == nil) || seekArrived))
        if seeking {
            timeAnchorRevision &+= 1
            handle(.resumeFollowing)
            resumeAtLineStart = nil
            pendingVisualFocus = nil
            visualFocus = nil
            releasedForInterlude = false
            for index in motions.indices {
                motions[index].mainFocusRetained = false
                motions[index].backgroundFocusRetained = false
                motions[index].completedReleaseAt = nil
                motions[index].mainRetirement = nil
                motions[index].backgroundRetirement = nil
            }
        }
        if browsing, !touching, abs(scrollVelocity) > 0.005, elapsed > 0 {
            let decay = exp(-elapsed / 0.50)
            let distance = scrollVelocity * 500 * (1 - decay)
            let nextOffset = min(scrollMaximum, max(scrollMinimum, scrollOffset - distance))
            scrollVelocity = nextOffset == scrollOffset ? 0 : scrollVelocity * decay
            scrollOffset = nextOffset
            dirty = true
        }
        let oldFocus = timeline.focus
        let appleStyle = environment.animationStyle == .appleMusic164
        let options = environment.appleMusicAnimation ?? .init()
        let family = options.selectionFamily
        let nativeAutoResume = appleStyle && options.usesNative273Selection
        if browsing, !touching, input.playing, pendingSeek == nil, !input.awaitingSeekConfirmation {
            if nativeAutoResume {
                if let endedAt = browsingEndedAt,
                   animationTime - endedAt >= LyricsXNativeDefaults.scrollTimer {
                    handle(.resumeFollowing)
                }
            } else if let start = resumeAtLineStart, time / 1000 >= start {
                handle(.resumeFollowing)
            }
        }
        let usesBlossomSelector = appleStyle && LyricsBlossomSelectionSchedule.supported(family)
        blossomHardPosition = false
        let progressDragging = appleStyle && input.progressDraft != nil
        if blossomProgressDragging != progressDragging {
            if appleStyle, environment.enableSpring, !environment.reduceMotion {
                for index in motions.indices {
                    motions[index].switchProgressDrag(progressDragging, at: frameStart)
                    if progressDragging, usesBlossomSelector {
                        motions[index].mainScaleTransition.setPosition(motions[index].blossomScale.position)
                        motions[index].backgroundScaleTransition.setPosition(motions[index].blossomBackgroundScale.position)
                    } else if usesBlossomSelector {
                        motions[index].blossomScale.setPosition(motions[index].mainScaleTransition.value, at: frameStart)
                        motions[index].blossomBackgroundScale.setPosition(motions[index].backgroundScaleTransition.value, at: frameStart)
                    }
                }
            }
            blossomProgressDragging = progressDragging
            dirty = true
        }
        let blurBypassTarget = blossomProgressDragging ? 1.0 : 0.0
        if appleStyle {
            blossomBlurBypass += (blurBypassTarget - blossomBlurBypass) * min(1, 14 * elapsed)
            if abs(blurBypassTarget - blossomBlurBypass) < 0.002 { blossomBlurBypass = blurBypassTarget }
        } else {
            blossomBlurBypass = 0
        }
        var layout = timeline.update(time: time + (appleStyle ? 0 : environment.advance * 1000),
                                     groups: appleStyle ? document.singingTimings : document.timings,
                                     seeking: seeking, hasBottomContent: false)
        if usesBlossomSelector {
            // Consume old channel motion before checking its tickets. A newly
            // installed transition starts at this frame's boundary.
            if !input.playing, previousInput?.playing == true {
                for index in motions.indices {
                    motions[index].y.clearPendingDelay(at: frameStart)
                    motions[index].slide.clearPendingDelay(at: frameStart)
                    motions[index].blossomScale.clearPendingDelay(at: frameStart)
                    motions[index].blossomBackgroundScale.clearPendingDelay(at: frameStart)
                    motions[index].blossomBase.clearPendingDelay(at: frameStart)
                    motions[index].blossomFront.clearPendingDelay(at: frameStart)
                }
            }
            advanceAppearance(delta: elapsed, forceAlpha: false, endingAt: animationTime)
            for index in motions.indices {
                motions[index].y.advance(to: animationTime)
                motions[index].slide.advance(to: animationTime)
            }
            frameStart = animationTime
            let lyricTime = rawTime / 1000
            let clockRebased = seeking || previousInput?.offset != input.offset
                || (previousInput?.progressDraft != nil && input.progressDraft == nil)
            let rebased = clockRebased || blossomNeedsRebase
            let running = input.playing && !songEnded && !input.awaitingSeekConfirmation && !blossomProgressDragging
            let records = family == 2 || family == 3 ? blossomRecords : blossomOrdinaryRecords
            let capacity = options.maximumLines
            if rebased {
                let clicked = (revisionChanged || seekArrived) && seeking ? input.lyricSeekLineID.flatMap { id in
                    document.groups.indices.first { key in
                        document.lines[document.groups[key].main].id == id || document.voices[key].contains { document.lines[$0].id == id }
                    }
                } : nil
                let selectedKeys: [Int]
                let anchorKey: Int?
                if family == 4 {
                    if !(!clockRebased && positionReset && previousBlossomFamily == family) {
                        nativeSelection.bind(
                            at: lyricTime,
                            targetIndex: clicked,
                            restoreOverlapping: firstFrame && input.progressDraft == nil && !input.awaitingSeekConfirmation
                        )
                    }
                    nativeRemovedRows.removeAll()
                    if clicked != nil {
                        tapFreezeUntil = animationTime + LyricsXNativeDefaults.lineTapProgressFreezeDuration
                        lastClickedSeek = true
                    } else {
                        lastClickedSeek = false
                    }
                    selectedKeys = nativeSelection.active.map(\.index)
                    let pendingKey = nativeSelection.lines.indices.contains(nativeSelection.next)
                        ? nativeSelection.lines[nativeSelection.next].index : nil
                    anchorKey = selectedKeys.first ?? pendingKey
                } else {
                    blossomSelector.rebase(records: records, now: lyricTime, bypassClock: seeking && !firstFrame,
                        target: clicked, preserveSelection: !clockRebased && positionReset && previousBlossomFamily == family,
                        opening: firstFrame && input.progressDraft == nil && !input.awaitingSeekConfirmation
                            ? (family, capacity) : nil)
                    selectedKeys = blossomSelector.state.selected
                    anchorKey = blossomSelector.state.anchor
                }
                let target = anchorKey.map(blossomGroup(for:)) ?? timeline.focus
                let visible = motions.indices.contains(target) && motions[target].y.position < environment.height
                    && motions[target].y.position + height(document.groups[target].main) > 0
                // A confirmed relocation outside the renderable viewport has
                // no meaningful visible origin. Taps on visible lines keep the spring.
                blossomHardPosition = seeking && !visible && !blossomProgressDragging
                if clockRebased {
                    for index in motions.indices {
                        motions[index].mainWordRelease = nil
                        motions[index].backgroundWordRelease = nil
                    }
                }
                pendingVisualFocus = nil
                for index in motions.indices { motions[index].completedReleaseAt = nil }
                for key in selectedKeys where document.groups.indices.contains(key) {
                    motions[key].mainRetirement = nil
                    motions[key].backgroundRetirement = nil
                    motions[key].mainWordRelease = nil
                    motions[key].backgroundWordRelease = nil
                }
                blossomNeedsRebase = false
                dirty = true
            }
            let currentSelectedKeys = family == 4 ? nativeSelection.active.map(\.index) : blossomSelector.state.selected
            let refreshClock = !input.awaitingSeekConfirmation && (
                family == 4
                || (family != 2 && family != 3) || (rebased && family != 3)
                || blossomSelector.willPulse(family: family, wall: animationTime, running: running,
                                             rebased: rebased, hasRecords: !records.isEmpty))
            runStore.beginFrame(.init(time: lyricTime, delta: elapsed,
                playing: input.playing && !input.awaitingSeekConfirmation,
                revision: timeAnchorRevision, family: family == 4 ? 2 : family, offset: input.offset,
                draftTime: input.progressDraft.map { $0 - input.offset },
                selectedRows: blossomRows(currentSelectedKeys), rebase: clockRebased,
                refreshClock: refreshClock, selectionRebased: rebased))
            let schedule: LyricsBlossomSelectionSchedule.Output
            if family == 4 {
                if let draft = input.progressDraft {
                    let prior = nativeSelection.active.map(\.index)
                    nativeSelection.bind(at: draft - input.offset)
                    let after = nativeSelection.active.map(\.index)
                    let pendingKey = nativeSelection.lines.indices.contains(nativeSelection.next)
                        ? nativeSelection.lines[nativeSelection.next].index : nil
                    schedule = .init(
                        selected: after, active: after, pending: pendingKey,
                        anchor: after.first ?? pendingKey,
                        entered: after.filter { !prior.contains($0) },
                        left: prior.filter { !after.contains($0) }
                    )
                } else if running && !rebased {
                    let step = nativeSelection.update(at: lyricTime)
                    let after = nativeSelection.active.map(\.index)
                    let pendingKey = nativeSelection.lines.indices.contains(nativeSelection.next)
                        ? nativeSelection.lines[nativeSelection.next].index : nil
                    let kind: LyricsBlossomSelectionSchedule.Kind = if step.events.contains(where: {
                        if case .replace = $0 { return true }; return false
                    }) {
                        .replace
                    } else if step.events.contains(where: {
                        if case .append = $0 { return true }; return false
                    }) {
                        .append
                    } else {
                        .none
                    }
                    if let removed = step.removed { nativeRemovedRows.insert(removed) }
                    for entered in step.entered { nativeRemovedRows.remove(entered) }
                    schedule = .init(
                        selected: after, active: after, pending: pendingKey,
                        kind: kind, catchUp: step.catchUp, removed: step.removed,
                        enterIndex: step.entered.last, anchor: after.first ?? pendingKey,
                        leadGap: step.gap, replacementGap: step.replacementGap,
                        diagnostic: "family=4 native273 events=\(step.events) active=\(after) next=\(String(describing: pendingKey))",
                        entered: step.entered, left: step.left
                    )
                } else {
                    let current = nativeSelection.active.map(\.index)
                    let pendingKey = nativeSelection.lines.indices.contains(nativeSelection.next)
                        ? nativeSelection.lines[nativeSelection.next].index : nil
                    schedule = .init(
                        selected: current, active: current, pending: pendingKey,
                        anchor: current.first ?? pendingKey,
                        diagnostic: "family=4 native273 idle active=\(current)"
                    )
                }
            } else {
                // Snapshot pending commands before mutating the scheduler so the
                // completion query cannot overlap an inout access to this engine.
                let pendingTickets = pendingBlossomTickets()
                let dragSelection = input.progressDraft.map {
                    blossomSelector.drag(records: records, now: $0 - input.offset, family: family)
                }
                schedule = dragSelection ?? blossomSelector.update(family: family, now: lyricTime, wall: animationTime,
                    records: records, capacity: capacity, running: running,
                    rebased: rebased, browsing: browsing, adaptive: blossomHasTimedLyrics, isPending: pendingTickets.contains)
            }
            if schedule.takeover != blossomSchedule?.takeover || schedule.kind != .none
                || !schedule.left.isEmpty || !schedule.entered.isEmpty { dirty = true }
            blossomSchedule = schedule
            previousBlossomFamily = family
            let catchUp = Set(schedule.catchUp.compactMap { key in
                document.groups.indices.contains(key) ? document.groups[key].main : nil
            }).intersection(blossomTimedRows)
            runStore.applySelection(entered: blossomRows(schedule.entered), left: blossomRows(schedule.left), catchUp: catchUp)
            if options.usesNative273Word {
                nativeMaskStore.beginFrame(.init(
                    time: lyricTime,
                    wall: animationTime,
                    delta: elapsed,
                    playing: input.playing && !input.awaitingSeekConfirmation,
                    revision: timeAnchorRevision,
                    offset: input.offset,
                    draftTime: input.progressDraft.map { $0 - input.offset },
                    rebase: clockRebased,
                    frozen: animationTime < tapFreezeUntil,
                    catchUpRows: catchUp
                ))
            }
            if let key = schedule.selected.first(where: { document.groups.indices.contains($0) }) ?? schedule.anchor {
                let focus = blossomGroup(for: key)
                layout = timeline.selectFocus(focus) || layout
            }
        } else {
            blossomSchedule = nil
            previousBlossomFamily = nil
        }
        let singingLayout = singingTimeline.update(time: time, groups: document.singingTimings,
                                                   seeking: seeking, hasBottomContent: false)
        for index in motions.indices {
            motions[index].mainWords.advance(elapsed, playing: previousInput?.playing ?? false)
            motions[index].backgroundWords.advance(elapsed, playing: previousInput?.playing ?? false)
            let group = document.groups[index]
            if appleStyle, runStore.rewindRows.contains(group.main) {
                motions[index].mainWords = .init()
                motions[index].mainWordRelease = nil
            }
            let mainStart = document.actualLineStarts[group.main]
            let mainEnd = document.actualLineEnds[group.main]
            let isCreditsLine = document.lines[group.main].isCredits
            let mainSinging = !isCreditsLine && mainStart <= time / 1000 && time / 1000 < mainEnd
            let beganSinging = mainSinging && !motions[index].mainSinging
            if mainSinging != motions[index].mainSinging {
                dirty = true
            }
            motions[index].mainSinging = mainSinging
            if beganSinging, !seeking, !usesBlossomSelector || browsing, browsing || visualFocus == timeline.focus {
                releaseCompletedFocus(except: index, at: frameStart)
            }
            if mainSinging, motions[index].mainRetirement == nil, !usesBlossomSelector || browsing {
                motions[index].mainFocusRetained = true
            }
            let mainCompleted = !isCreditsLine && time / 1000 >= mainEnd && time / 1000 >= mainStart
            if mainCompleted != motions[index].mainCompleted {
                dirty = true
                if !mainCompleted {
                    motions[index].mainFocusRetained = mainSinging
                    motions[index].mainRetirement = nil
                    motions[index].mainWords = AMLLWordAnimationClock()
                    motions[index].completedReleaseAt = nil
                }
            }
            motions[index].mainCompleted = mainCompleted
            if mainSinging, seeking || !motions[index].mainWords.enabled {
                motions[index].mainWords.enable(at: time / 1000 - document.lines[group.main].start)
            } else if seeking {
                motions[index].mainWords = AMLLWordAnimationClock()
            } else if !mainSinging, motions[index].mainWords.enabled {
                motions[index].mainWords.disable()
            }
            if let background = group.background {
                if appleStyle, runStore.rewindRows.contains(background) {
                    motions[index].backgroundWords = .init()
                    motions[index].backgroundWordRelease = nil
                }
                let backgroundStart = document.actualLineStarts[background]
                let backgroundSinging = backgroundStart <= time / 1000 && time / 1000 < document.actualLineEnds[background]
                if backgroundSinging != motions[index].backgroundSinging {
                    dirty = true
                }
                let beganBackground = backgroundSinging && !motions[index].backgroundSinging
                motions[index].backgroundSinging = backgroundSinging
                if beganBackground, !seeking, !usesBlossomSelector || browsing, browsing || visualFocus == timeline.focus {
                    releaseCompletedFocus(except: index, at: frameStart)
                }
                if backgroundSinging, motions[index].backgroundRetirement == nil {
                    motions[index].backgroundFocusRetained = true
                }
                let backgroundCompleted = time / 1000 >= document.actualLineEnds[background]
                if backgroundCompleted != motions[index].backgroundCompleted {
                    dirty = true
                    if !backgroundCompleted {
                        motions[index].backgroundFocusRetained = backgroundSinging
                        motions[index].backgroundRetirement = nil
                        motions[index].backgroundWords = AMLLWordAnimationClock()
                        motions[index].completedReleaseAt = nil
                    }
                }
                motions[index].backgroundCompleted = backgroundCompleted
                if backgroundSinging, seeking || !motions[index].backgroundWords.enabled {
                    motions[index].backgroundWords.enable(at: time / 1000 - document.lines[background].start)
                } else if seeking {
                    motions[index].backgroundWords = AMLLWordAnimationClock()
                } else if !backgroundSinging, motions[index].backgroundWords.enabled {
                    motions[index].backgroundWords.disable()
                }
            }
        }
        let candidate = currentInterlude(time: time)
        let changedInterlude = candidate?.anchor != interlude?.anchor
        if changedInterlude {
            interlude = candidate
        }
        if usesBlossomSelector, !browsing, !blossomProgressDragging, let schedule = blossomSchedule {
            for key in schedule.left where document.groups.indices.contains(key) {
                // The departing words have already consumed this frame.
                // The first release delta belongs to the next display frame.
                if motions[key].mainWordRelease == nil {
                    let clock = runStore.emphasisClock
                    motions[key].mainWordRelease = .init(start: animationTime, clock: motions[key].mainWords, emphasisClock: clock)
                    motions[key].backgroundWordRelease = .init(start: animationTime, clock: motions[key].backgroundWords, emphasisClock: clock)
                }
            }
            for key in schedule.entered where document.groups.indices.contains(key) {
                motions[key].mainWordRelease = nil
                motions[key].backgroundWordRelease = nil
            }
        }
        if songEnded {
            visualFocus = nil
            pendingVisualFocus = nil
        } else if interlude != nil {
            visualFocus = nil
            pendingVisualFocus = nil
            releasedForInterlude = true
            for index in motions.indices {
                motions[index].mainFocusRetained = false
                motions[index].backgroundFocusRetained = false
            }
        } else if usesBlossomSelector && !browsing {
            if let schedule = blossomSchedule {
                for key in schedule.left where !blossomProgressDragging && document.groups.indices.contains(key) {
                    releaseVisualFocus(in: key, at: frameStart, selectionExit: true)
                }
                for key in schedule.entered where document.groups.indices.contains(key) {
                    motions[key].mainRetirement = nil
                    motions[key].backgroundRetirement = nil
                }
                let selected = Set(schedule.selected)
                for index in motions.indices {
                    motions[index].mainFocusRetained = selected.contains(index)
                    motions[index].backgroundFocusRetained = selected.contains(index) && motions[index].backgroundSinging
                }
                visualFocus = schedule.selected.first { document.groups.indices.contains($0) }
            }
        } else if (visualFocus == nil && !releasedForInterlude) || seeking || (releasedForInterlude && changedInterlude) {
            selectVisualFocus(document.groups.indices.contains(timeline.focus) ? timeline.focus : nil, at: frameStart)
            releasedForInterlude = false
        }
        if songEnded {
            for index in motions.indices {
                motions[index].mainFocusRetained = false
                motions[index].backgroundFocusRetained = false
            }
        }
        if browsing {
            pendingVisualFocus = nil
            if let current = motions.indices.first(where: { motions[$0].mainSinging }) {
                visualFocus = current
            }
        }
        if environment.snapLinePresentation == true { pendingVisualFocus = nil }
        if !usesBlossomSelector, !songEnded, !browsing, interlude == nil, pendingVisualFocus == nil,
           visualFocus != timeline.focus, environment.reduceMotion || environment.snapLinePresentation == true || !input.playing
        {
            selectVisualFocus(document.groups.indices.contains(timeline.focus) ? timeline.focus : nil, at: frameStart)
        }
        let pendingScale = environment.animationStyle == .appleMusic164
            && motions.contains { $0.mainScaleWait != nil || $0.backgroundScaleWait != nil }
        if dirty || layout || singingLayout || changedInterlude || previousInput?.playing != input.playing || pendingScale {
            let blossomSelectionChanged = usesBlossomSelector
                && (blossomSchedule.map { !$0.entered.isEmpty || !$0.left.isEmpty } ?? false)
            if (!usesBlossomSelector || seeking || browsing),
               oldFocus != timeline.focus || changedInterlude || blossomSelectionChanged {
                let interval = timeline.focus > 0 && timeline.focus < document.timings.count
                    ? (document.timings[timeline.focus].startTime - document.timings[timeline.focus - 1].startTime) / 1000 : nil
                if seeking || interlude != nil || interval != nil || blossomSelectionChanged {
                    let p = LyricsAnimationMotion(style: environment.animationStyle ?? .amll)
                        .vertical(lineInterval: interval, gap: sourceGap(at: timeline.focus), seeking: seeking, interlude: interlude != nil)
                    for index in motions.indices {
                        motions[index].y.updateParameters(.init(mass: p.mass, damping: p.damping, stiffness: p.stiffness))
                        motions[index].slide.updateParameters(.init(mass: p.mass, damping: p.damping, stiffness: p.stiffness))
                    }
                }
            }
            layoutGroups(playing: input.playing, seeking: seeking, frameStart: frameStart,
                         sourcePosition: input.position, lyricTime: appleStyle ? rawTime / 1000 : time / 1000)
            dirty = false
        }
        let forceAlpha = seeking || firstFrame || environment.reduceMotion || environment.snapLinePresentation == true
        var appearanceTime = frameStart
        while !browsing {
            var nextEvent = pendingVisualFocus?.startTime
            for motion in motions {
                if let deadline = motion.completedReleaseAt, deadline < (nextEvent ?? .infinity) {
                    nextEvent = deadline
                }
            }
            guard let nextEvent, nextEvent <= animationTime else { break }
            let boundary = max(appearanceTime, nextEvent)
            advanceAppearance(delta: boundary - appearanceTime, forceAlpha: forceAlpha, endingAt: boundary)
            for index in motions.indices {
                if let deadline = motions[index].completedReleaseAt, deadline <= boundary {
                    releaseVisualFocus(in: index, at: boundary, allowEarly: true)
                }
            }
            if let pending = pendingVisualFocus, pending.startTime <= boundary {
                selectVisualFocus(pending.index, at: boundary)
                pendingVisualFocus = nil
            }
            layoutGroups(playing: input.playing, seeking: false, frameStart: boundary,
                         sourcePosition: input.position, lyricTime: time / 1000)
            dirty = false
            appearanceTime = boundary
        }
        advanceAppearance(delta: animationTime - appearanceTime, forceAlpha: forceAlpha, endingAt: animationTime)
        for index in motions.indices {
            motions[index].y.advance(to: animationTime)
            motions[index].slide.advance(to: animationTime)
        }
        var rows: [AMLLFrameState.Row] = []
        rows.reserveCapacity(document.groups.count * 2)
        var allSettled = !appleStyle || blossomBlurBypass == blurBypassTarget
        for index in motions.indices {
            let yPosition = usesSpringGeometry
                ? motions[index].y.position : motions[index].yTransition.value
            let slidePosition = usesSpringGeometry
                ? motions[index].slide.position : motions[index].slideTransition.value
            let mainScalePosition = usesSpringGeometry
                ? (usesBlossomSelector ? motions[index].blossomScale.position : motions[index].mainScale.position)
                : motions[index].mainScaleTransition.value
            let backgroundScalePosition = usesSpringGeometry
                ? (usesBlossomSelector ? motions[index].blossomBackgroundScale.position : motions[index].backgroundScale.position)
                : motions[index].backgroundScaleTransition.value
            let motion = motions[index]
            let blurMaximum = environment.lyricBlurMaximum
                ?? (appleStyle ? (options.usesNative273Scale ? LyricsXNativeDefaults.blurMax : 6) : 5)
            let nativePalette = LyricsXNativeColors.palette(increasedContrast: environment.increasedContrast == true)
            let mainExit = motion.mainRetirement?.presentation(opacity: motion.opacityTransition.value, blurMaximum: blurMaximum)
            let backgroundExit = motion.backgroundRetirement?.presentation(opacity: motion.opacityTransition.value, blurMaximum: blurMaximum)
            let group = document.groups[index]
            let isCreditsLine = document.lines[group.main].isCredits
            let actualStart = document.actualLineStarts[group.main]
            let visualState: AMLLFrameState.Row.VisualFocus = if isCreditsLine {
                .waiting
            } else if motion.mainRetirement != nil {
                .passed
            } else if motion.mainSinging {
                .current
            } else if motion.mainFocusRetained && motion.mainCompleted && !songEnded && interlude == nil {
                .holding
            } else if visualFocus == index && time / 1000 < actualStart && !browsing {
                .preparing
            } else if motion.mainCompleted || index < (visualFocus ?? timeline.focus) {
                .passed
            } else {
                .waiting
            }
            let holdHDR = !isCreditsLine && visualState == .holding && !songEnded && interlude == nil
            let plain = usesBlossomSelector && !browsing && (!blossomTimedRows.contains(group.main) || options.word == 2)
            let creditsAlpha = environment.increasedContrast == true ? 0.85 : 0.55
            let mainAlpha: (Double, Double)
            if appleStyle && options.usesNative273Word {
                if browsing {
                    let focused = motion.visualActive
                    mainAlpha = (focused ? nativePalette.selected.alpha : nativePalette.scroll.alpha,
                                 nativePalette.scroll.alpha)
                } else {
                    mainAlpha = motion.mainLightUp.value
                }
            } else if environment.animationStyle == .appleMusic164 {
                mainAlpha = motion.mainLightUp.value
            } else {
                mainAlpha = (motion.mainAlpha.bright, motion.mainAlpha.dark)
            }
            let ink: AMLLFrameState.Row.BlossomInk? = if usesBlossomSelector, !browsing, options.word != 2,
                blossomTimedRows.contains(group.main) {
                .init(base: min(1, max(0, motion.blossomBase.position)),
                      front: min(1, max(0, motion.blossomFront.position)))
            } else { nil }
            let backgroundAlpha: (Double, Double) = if appleStyle && options.usesNative273Background {
                (nativePalette.secondary.alpha, nativePalette.secondaryUpcoming.alpha)
            } else if environment.animationStyle == .appleMusic164 {
                motion.backgroundLightUp.value
            } else {
                (motion.backgroundAlpha.bright, motion.backgroundAlpha.dark)
            }
            let padding = environment.fontSize * 0.4
            let progress = min(1, max(0, 1 - abs(slidePosition) / 80))
            let bgFirst = group.backgroundFirst && !environment.alwaysPostpositionBackground
            let bgHeight = group.background.map(height) ?? 0
            let backgroundVisible = motion.active || !input.playing || !(motion.backgroundRetirement?.arrived ?? true)
            let bgAdvance = bgFirst && !appleStyle ? bgHeight * progress : 0
            let rawBlur = mainExit?.blur ?? min(blurMaximum, motion.blurTransition.value)
            let blur = appleStyle ? rawBlur * (1 - blossomBlurBypass) : rawBlur
            let y = (yPosition * 10).rounded() / 10
            if isCreditsLine {
                rows.append(.init(lineIndex: group.main, groupIndex: index, y: y + padding,
                                  scale: 1, brightAlpha: creditsAlpha, darkAlpha: creditsAlpha,
                                  wordClock: .init(), opacity: 1, blur: blur,
                                  active: false, hidden: false, visualFocus: .waiting,
                                  fillComplete: false, hdrHold: false,
                                  positionMotion: motion.y.schedule, retirement: nil,
                                  blossomWordExit: nil, blossomInk: nil))
            } else {
                rows.append(.init(lineIndex: group.main, groupIndex: index, y: y + padding + bgAdvance,
                                  scale: mainScalePosition / 100, brightAlpha: plain ? motion.textAlpha.position : mainExit?.bright ?? mainAlpha.0,
                                  darkAlpha: plain ? motion.textAlpha.position : appleStyle && options.scale != 1 && motion.mainWordRelease != nil
                                    ? mainAlpha.1 : mainExit?.dark ?? mainAlpha.1, wordClock: motion.mainWords,
                                  opacity: plain ? 1 : motion.opacityTransition.value,
                                  blur: blur,
                                  active: motion.mainSinging,
                                  hidden: false,
                                  visualFocus: visualState, fillComplete: motion.mainCompleted, hdrHold: holdHDR,
                                  positionMotion: motion.y.schedule, retirement: mainExit?.state,
                                  blossomWordExit: usesBlossomSelector ? motion.mainWordRelease?.presentation(
                                    at: animationTime, easesOut: options.emphasis != 0 && !environment.reduceMotion) : nil,
                                  blossomInk: ink))
            }
            if usesBlossomSelector {
                for child in document.voices[index] {
                    guard var voice = voiceStates[child] else { continue }
                    let start = document.actualLineStarts[child]
                    let done = time / 1000 >= document.actualLineEnds[child]
                    let singing = start <= time / 1000 && !done
                    if seeking || runStore.rewindRows.contains(child) {
                        voice.clock = .init()
                        voice.release = nil
                    }
                    voice.clock.advance(elapsed, playing: previousInput?.playing ?? false)
                    if singing && !voice.clock.enabled {
                        voice.clock.enable(at: time / 1000 - start)
                    } else if !singing && voice.clock.enabled {
                        voice.clock.disable()
                    }
                    if blossomSchedule?.entered.contains(index) == true { voice.release = nil }
                    if blossomSchedule?.left.contains(index) == true && !blossomProgressDragging {
                        voice.release = .init(start: animationTime, clock: voice.clock, emphasisClock: runStore.emphasisClock)
                    }
                    voice.alpha.update(visible: motion.backgroundVisualActive, delta: 0, immediately: forceAlpha,
                                       visibleTarget: options.usesNative273Background ? 1.0 : 0.30)
                    let offset = usesSpringGeometry ? voice.offset.position : voice.linearOffset.value
                    let childScale = backgroundScalePosition / 100
                    let hidden = voice.alpha.value < LyricsBlossomRowAppearance.backgroundVisibilityThreshold || childScale < 0.01
                    let childState: AMLLFrameState.Row.VisualFocus = singing ? .current
                        : done ? (motion.backgroundVisualActive ? .holding : .passed)
                        : motion.backgroundVisualActive ? .preparing : .waiting
                    rows.append(.init(lineIndex: child, groupIndex: index,
                        y: y + padding + offset - height(child) * (1 - childScale) / 2, scale: childScale,
                        brightAlpha: backgroundAlpha.0, darkAlpha: backgroundAlpha.1, wordClock: voice.clock,
                        opacity: voice.alpha.value, blur: motion.blossomBackgroundBlur.value * (1 - blossomBlurBypass),
                        active: singing, hidden: hidden, visualFocus: childState, fillComplete: done,
                        hdrHold: childState == .holding && !songEnded, positionMotion: motion.y.schedule,
                        blossomWordExit: voice.release?.presentation(at: animationTime,
                            easesOut: options.emphasis != 0 && !environment.reduceMotion)))
                    allSettled = allSettled && voice.alpha.arrived
                        && (usesSpringGeometry ? voice.offset.arrived : voice.linearOffset.arrived)
                    voiceStates[child] = voice
                }
            } else if let background = group.background {
                let backgroundState: AMLLFrameState.Row.VisualFocus = motion.backgroundRetirement != nil ? .passed
                    : motion.backgroundSinging ? .current
                    : motion.backgroundFocusRetained && motion.backgroundCompleted ? .holding
                    : motion.backgroundCompleted ? .passed
                    : motion.backgroundVisualActive && !browsing ? .preparing : .waiting
                let top = bgFirst ? y + padding - bgHeight * (1 - progress) : y + padding + height(group.main)
                let bgY = appleStyle ? y + padding + slidePosition : top + bgHeight * slidePosition / 100
                let bgScale = backgroundScalePosition / 100 * (appleStyle ? 1 : 0.8 + progress * 0.2)
                let bgAlpha = motion.blossomBackgroundAlpha.value
                let bgHidden = appleStyle
                    ? bgAlpha < LyricsBlossomRowAppearance.backgroundVisibilityThreshold || bgScale < 0.01
                    : !motion.active && progress == 0 && (motion.backgroundRetirement?.arrived ?? true)
                let bgBlur = motion.blossomBackgroundBlur.value * (1 - blossomBlurBypass)
                rows.append(.init(lineIndex: background, groupIndex: index, y: bgY,
                                  scale: bgScale,
                                  brightAlpha: appleStyle ? backgroundAlpha.0 : backgroundExit?.bright ?? backgroundAlpha.0,
                                  darkAlpha: appleStyle ? backgroundAlpha.1 : backgroundExit?.dark ?? backgroundAlpha.1,
                                  wordClock: motion.backgroundWords,
                                  opacity: appleStyle ? bgAlpha : motion.opacityTransition.value * (backgroundVisible ? 1 : 0),
                                  blur: appleStyle ? bgBlur : backgroundExit?.blur ?? blur,
                                  active: motion.backgroundSinging, hidden: bgHidden,
                                  visualFocus: backgroundState, fillComplete: motion.backgroundCompleted,
                                  hdrHold: backgroundState == .holding && !songEnded && interlude == nil,
                                  positionMotion: motion.y.schedule, retirement: backgroundExit?.state,
                                  blossomWordExit: usesBlossomSelector ? motion.backgroundWordRelease?.presentation(
                                    at: animationTime, easesOut: options.emphasis != 0 && !environment.reduceMotion) : nil))
            }
            if environment.animationStyle == .appleMusic164 {
                allSettled = allSettled && motion.mainLightUp.arrived && motion.backgroundLightUp.arrived
                    && motion.blossomBackgroundAlpha.arrived && motion.blossomBackgroundBlur.arrived
                    && motion.mainScaleWait == nil && motion.backgroundScaleWait == nil
                if usesBlossomSelector {
                    allSettled = allSettled && motion.blossomScale.arrived && motion.blossomBackgroundScale.arrived
                        && motion.textAlpha.arrived && motion.blossomBase.arrived && motion.blossomFront.arrived
                }
            }
            if usesBlossomSelector, !environment.reduceMotion,
               let release = motion.mainWordRelease ?? motion.backgroundWordRelease,
               animationTime - release.start < 3 {
                allSettled = false
            }
            allSettled = allSettled && (motion.mainRetirement?.arrived ?? true) && (motion.backgroundRetirement?.arrived ?? true)
            if usesSpringGeometry || environment.reduceMotion {
                allSettled = allSettled && motion.y.arrived && motion.slide.arrived
                    && motion.mainScale.arrived && motion.backgroundScale.arrived
                    && motion.opacityTransition.arrived && motion.blurTransition.arrived
            } else {
                allSettled = allSettled && motion.yTransition.arrived && motion.slideTransition.arrived
                    && motion.mainScaleTransition.arrived && motion.backgroundScaleTransition.arrived
                    && motion.opacityTransition.arrived && motion.blurTransition.arrived
            }
        }
        if appleStyle && !usesBlossomSelector {
            runStore.beginFrame(.init(time: time / 1000, delta: elapsed,
                playing: input.playing && !input.awaitingSeekConfirmation,
                revision: timeAnchorRevision, family: options.selectionFamily, offset: input.offset,
                draftTime: input.progressDraft.map { $0 - input.offset }))
        } else if !appleStyle, previousInput?.configuration?.animationStyle == .appleMusic164 {
            runStore.reset()
            nativeMaskStore.reset()
        }
        firstFrame = false; previousInput = input
        let duration = input.playbackSnapshot?.duration ?? 0
        let progress = duration > 0 ? min(1, max(0, input.position / duration)) : 0
        let awaitingNativeScrollResume = browsing && nativeAutoResume && !touching && input.playing && browsingEndedAt != nil
        return .init(
            lyricTime: time / 1000,
            animationTime: animationTime,
            focusGroup: timeline.focus,
            rows: rows,
            interlude: interlude,
            browsing: browsing,
            settled: allSettled && !awaitingNativeScrollResume
                && !(input.playing && (runStore.active || (options.usesNative273Word && nativeMaskStore.active))),
            background: .init(artworkURL: input.artworkURL,
                              blur: input.configuration?.backgroundBlur ?? 0,
                              progress: progress,
                              seed: Self.backgroundSeed(for: input.artworkURL)),
            controls: .init(visible: input.configuration?.showControls ?? false,
                            progress: progress,
                            enabled: input.playbackSnapshot?.restrictions.canSeek ?? false),
            blossomDiagnostics: appleStyle ? blossomSchedule.map {
                "\($0.diagnostic); selected=\($0.selected); pending=\(String(describing: $0.pending)); takeover=\($0.takeover); dispatches=\(runStore.dispatchCount); armed=\(runStore.armCount); \(environment.recordBlossomDiagnostics == true ? runStore.diagnostic : "cursor recording off")"
            } ?? "family=\(family) native compatibility" : nil,
            transitionProgress: 1
        )
    }

    var desktopSingleLineHandoff: DesktopLyricsSingleLineHandoff? {
        guard let schedule = blossomSchedule else { return nil }
        return Self.desktopSingleLineHandoff(schedule, groups: document.groups)
    }

    static func desktopSingleLineHandoff(_ schedule: LyricsBlossomSelectionSchedule.Output,
                                         groups: [AMLLDisplayDocument.Group]) -> DesktopLyricsSingleLineHandoff? {
        guard !schedule.catchUp.isEmpty || !schedule.left.isEmpty else { return nil }
        func sourceIndex(_ key: Int) -> Int? {
            groups.indices.contains(key) ? groups[key].main : nil
        }
        let entered = schedule.enterIndex.flatMap(sourceIndex)
        return .init(catching: schedule.catchUp.compactMap(sourceIndex),
                     leaving: schedule.left.compactMap(sourceIndex),
                     upcoming: (schedule.enterIndex ?? schedule.pending).flatMap(sourceIndex),
                     selected: entered ?? schedule.selected.reversed().lazy.compactMap(sourceIndex).first)
    }

    private func height(_ index: Int) -> Double {
        heights.indices.contains(index) ? heights[index] : environment.height / 5
    }

    private func currentInterlude(time: Double) -> AMLLFrameState.Interlude? {
        for anchor in [timeline.focus - 1, timeline.focus, timeline.focus + 1] {
            guard anchor >= -1, anchor < document.timings.count - 1 else { continue }
            guard !document.lines[document.groups[anchor + 1].main].isCredits else { continue }
            let start = anchor == -1 ? 0 : document.timings[anchor].endTime
            let end = max(start, document.timings[anchor + 1].startTime - 250)
            if end - start >= 4000, start < time + 20, time + 20 < end {
                return .init(start: max(start, time + 20) / 1000, end: end / 1000, anchor: anchor,
                             duet: document.lines[document.groups[anchor + 1].main].isDuet, y: 0)
            }
        }
        return nil
    }

    /// Source timings are separate from advance-adjusted scroll scheduling.
    private func sourceGap(at index: Int) -> Double? {
        guard index > 0, document.groups.indices.contains(index) else { return nil }
        let line = document.groups[index].main, previous = document.groups[index - 1].main
        if environment.animationStyle == .appleMusic164, line > 0 {
            return Double(Float(document.sourceLineStarts[line])) - Double(Float(document.sourceLineStarts[line - 1]))
        }
        return document.actualLineStarts[line] - document.actualLineEnds[previous]
    }

    private mutating func advanceAppearance(delta elapsed: Double, forceAlpha: Bool, endingAt end: Double) {
        guard elapsed > 0 || forceAlpha else { return }
        let nativeBgAlphaTarget = environment.animationStyle == .appleMusic164
            && (environment.appleMusicAnimation ?? .init()).usesNative273Background ? 1.0 : 0.30
        for index in motions.indices {
            if usesBlossomRowCommands {
                motions[index].blossomScale.advance(to: end)
                motions[index].blossomBackgroundScale.advance(to: end)
                for child in document.voices[index] {
                    guard var voice = voiceStates[child] else { continue }
                    voice.offset.advance(to: end)
                    voice.linearOffset.update(elapsed)
                    voice.alpha.update(visible: motions[index].backgroundVisualActive, delta: elapsed,
                                       immediately: forceAlpha, visibleTarget: nativeBgAlphaTarget)
                    voiceStates[child] = voice
                }
                motions[index].textAlpha.advance(to: end)
                motions[index].blossomBase.advance(to: end)
                motions[index].blossomFront.advance(to: end)
            }
            if usesSpringGeometry {
                motions[index].advanceScales(delta: elapsed, endingAt: end)
            } else if !environment.reduceMotion {
                motions[index].yTransition.update(elapsed)
                motions[index].slideTransition.update(elapsed)
                motions[index].mainScaleTransition.update(elapsed)
                motions[index].backgroundScaleTransition.update(elapsed)
            }
            if !environment.reduceMotion {
                motions[index].opacityTransition.update(elapsed)
                motions[index].blurTransition.update(elapsed)
                motions[index].blossomBackgroundBlur.update(elapsed)
            }
            motions[index].mainRetirement?.advance(elapsed, immediately: forceAlpha)
            motions[index].backgroundRetirement?.advance(elapsed, immediately: forceAlpha)
            let mainAppearanceScale = environment.enableScale ? (environment.enableSpring ? motions[index].mainScale.position : motions[index].mainScaleTransition.value) / 100
                : (motions[index].visualActive ? 1 : 0.97)
            let backgroundAppearanceScale = environment.enableScale ? (environment.enableSpring ? motions[index].backgroundScale.position : motions[index].backgroundScaleTransition.value) / 100
                : (motions[index].backgroundVisualActive ? 1 : 0.97)
            if environment.animationStyle == .appleMusic164 {
                let group = document.groups[index]
                let variant = (environment.appleMusicAnimation ?? .init()).scale
                motions[index].mainLightUp.update(focused: motions[index].visualActive, delta: elapsed, force: forceAlpha,
                    variant: variant, timed: blossomTimedRows.contains(group.main))
                motions[index].backgroundLightUp.update(focused: motions[index].backgroundVisualActive, delta: elapsed, force: forceAlpha)
                if document.groups[index].background != nil {
                    motions[index].blossomBackgroundAlpha.update(visible: motions[index].backgroundVisualActive,
                                                                 delta: elapsed, immediately: forceAlpha,
                                                                 visibleTarget: nativeBgAlphaTarget)
                }
            }
            motions[index].mainAlpha.update(scale: motions[index].mainCompleted && !motions[index].visualActive ? 0.97 : mainAppearanceScale,
                                            gradient: motions[index].visualActive, delta: elapsed, force: forceAlpha)
            motions[index].backgroundAlpha.update(scale: motions[index].backgroundCompleted && !motions[index].backgroundVisualActive ? 0.97 : backgroundAppearanceScale,
                                                  gradient: motions[index].backgroundVisualActive, delta: elapsed, force: forceAlpha)
        }
    }

    /// Scroll-ahead may transfer appearance before the outgoing word ends.
    /// Genuine source-time overlap keeps each singing voice focused.
    private func canReleaseBeforeWordEnd(in index: Int, line: Int) -> Bool {
        !browsing && index < timeline.focus && document.singingTimings.indices.contains(timeline.focus)
            && document.actualLineEnds[line] * 1000 <= document.singingTimings[timeline.focus].startTime
    }

    private mutating func releaseVisualFocus(in index: Int, at time: Double, allowEarly: Bool = false,
                                             selectionExit: Bool = false) {
        motions[index].completedReleaseAt = nil
        let group = document.groups[index]
        let releaseMainAhead = selectionExit || (allowEarly && canReleaseBeforeWordEnd(in: index, line: group.main))
        let releaseBackgroundAhead = selectionExit
            || (allowEarly && (group.background.map { canReleaseBeforeWordEnd(in: index, line: $0) } ?? false))
        if !motions[index].mainSinging || releaseMainAhead, motions[index].mainFocusRetained {
            motions[index].mainFocusRetained = false
            if motions[index].mainCompleted || releaseMainAhead, motions[index].mainRetirement == nil {
                motions[index].mainRetirement = .init(at: time,
                    bright: environment.animationStyle == .appleMusic164 ? motions[index].mainLightUp.value.bright : motions[index].mainAlpha.bright,
                    dark: environment.animationStyle == .appleMusic164 ? motions[index].mainLightUp.value.dark : motions[index].mainAlpha.dark,
                    opacity: motions[index].opacityTransition.value, blur: motions[index].blurTransition.value,
                    sourceAppearance: environment.animationStyle == .appleMusic164)
            }
            dirty = true
        }
        if !motions[index].backgroundSinging || releaseBackgroundAhead, motions[index].backgroundFocusRetained {
            motions[index].backgroundFocusRetained = false
            if motions[index].backgroundCompleted || releaseBackgroundAhead, motions[index].backgroundRetirement == nil {
                motions[index].backgroundRetirement = .init(at: time,
                    bright: environment.animationStyle == .appleMusic164 ? motions[index].backgroundLightUp.value.bright : motions[index].backgroundAlpha.bright,
                    dark: environment.animationStyle == .appleMusic164 ? motions[index].backgroundLightUp.value.dark : motions[index].backgroundAlpha.dark,
                    opacity: motions[index].opacityTransition.value, blur: motions[index].blurTransition.value,
                    sourceAppearance: environment.animationStyle == .appleMusic164)
            }
            dirty = true
        }
    }

    private mutating func releaseCompletedFocus(except incoming: Int?, at time: Double) {
        for index in motions.indices where index != incoming {
            // A later incoming focus event cannot release a row before its own
            // queued movement starts, or restart one that is already fading.
            if let deadline = motions[index].completedReleaseAt, deadline > time { continue }
            releaseVisualFocus(in: index, at: time)
        }
    }

    private mutating func selectVisualFocus(_ index: Int?, at time: Double) {
        releaseCompletedFocus(except: index, at: time)
        visualFocus = index
        if let index, !motions[index].mainCompleted || motions[index].mainRetirement == nil {
            motions[index].mainFocusRetained = true
        }
    }

    private mutating func layoutGroups(playing: Bool, seeking: Bool, frameStart: Double, sourcePosition: Double, lyricTime: Double) {
        let blossom = environment.animationStyle == .appleMusic164 ? (environment.appleMusicAnimation ?? .init()) : nil
        let nativeBg = blossom?.usesNative273Background == true
        let nativeScale = blossom?.usesNative273Scale == true
        let nativeWord = blossom?.usesNative273Word == true
        let nativePalette = LyricsXNativeColors.palette(increasedContrast: environment.increasedContrast == true)
        let blurMaximum = environment.lyricBlurMaximum ?? (blossom == nil ? 5 : (nativeScale ? LyricsXNativeDefaults.blurMax : 6))
        let compactBlur = environment.screenWidth <= 1024
        let sourceSelection = blossomSchedule.map { Set($0.selected) }
        for index in motions.indices {
            if blossom != nil {
                let parentSelected = sourceSelection?.contains(index) ?? (visualFocus == index)
                motions[index].backgroundVisualActive = document.groups[index].background != nil
                    && (browsing || (parentSelected && interlude == nil && motions[index].mainRetirement == nil))
                continue
            }
            let preparesBackground = document.groups[index].background != nil && visualFocus == index
                && !browsing && !motions[index].backgroundCompleted && motions[index].backgroundRetirement == nil
            motions[index].backgroundVisualActive = (motions[index].backgroundSinging && motions[index].backgroundRetirement == nil)
                || motions[index].backgroundFocusRetained || preparesBackground
        }
        let active = motions.map { ($0.mainSinging && $0.mainRetirement == nil)
            || ($0.backgroundVisualActive && (blossom == nil || !browsing)) }
        let selectedSinging: Set<Int>? = if let blossom, blossom.limitsSelection {
            Set(motions.indices.filter { motions[$0].mainSinging }.prefix(blossom.maximumLines))
        } else { nil }
        let spacing = environment.tabletTypography?.paragraphGap ?? environment.fontSize * 0.8
        var voiceOffsets: [Int: Double] = [:]
        var pitches = Array(repeating: 0.0, count: motions.count)
        var preHeights = pitches
        if let blossom, usesBlossomRowCommands {
            let bgSpacing = nativeBg ? LyricsXNativeDefaults.backgroundVocalsTopSpacing : spacing
            for (index, group) in document.groups.enumerated() {
                let selected = sourceSelection?.contains(index) == true && interlude == nil
                let parentScale = environment.enableScale
                    ? LyricsBlossomRowAppearance.scale(special: false, selected: selected, wordVersion: blossom.word) : 1
                let pitch = (height(group.main) + spacing) * parentScale
                pitches[index] = pitch
                let visible = motions[index].backgroundVisualActive
                let childScale: Double = if environment.enableScale {
                    nativeBg || nativeScale
                        ? (visible ? 1.0 : LyricsXNativeDefaults.backgroundVocalsDeselectedScale)
                        : (visible ? 0.70 : 0.63)
                } else { 1 }
                let factor = visible ? 1.0 : (blossom.background == 1 ? 0.50 : 0.85)
                let children = document.voices[index]
                var before = 0.0
                var after = nativeBg ? height(group.main) * parentScale + bgSpacing : pitch
                for child in children.reversed() where !environment.alwaysPostpositionBackground
                    && document.actualLineStarts[child] < document.actualLineStarts[group.main] {
                    before += (height(child) + bgSpacing) * childScale
                    voiceOffsets[child] = -before * factor
                }
                for child in children where voiceOffsets[child] == nil {
                    voiceOffsets[child] = after * factor
                    after += (height(child) + bgSpacing) * childScale
                }
                if visible {
                    preHeights[index] = before
                    pitches[index] = before + after
                }
            }
        }
        let backgroundInsets = document.groups.enumerated().map { index, group -> Double in
            if usesBlossomRowCommands { return preHeights[index] }
            guard blossom != nil, group.backgroundFirst, !environment.alwaysPostpositionBackground,
                  active[index] || !playing, let background = group.background else { return 0 }
            return height(background)
        }
        let groupHeights = document.groups.enumerated().map { index, group -> Double in
            if usesBlossomRowCommands { return pitches[index] }
            return height(group.main) + spacing
                + (active[index] || !playing ? group.background.map { height($0) } ?? 0 : 0)
        }
        let preceding = groupHeights.prefix(timeline.focus).reduce(0, +)
        if browsing {
            // Automatic focus can advance while the user is reading. Keep
            // the browsed content stationary until the release boundary.
            scrollOffset += previousPreceding - preceding
        }
        previousPreceding = preceding
        scrollMinimum = -preceding
        var y: Double
        if let anchorMode = environment.pageAnchorMode {
            let ascent = environment.primaryFontAscent ?? (environment.fontSize * 0.92)
            let baselineAnchor = environment.tabletTypography?.anchor ?? LyricsRenderConfiguration().anchor
            let anchorDelta = environment.alignPosition - baselineAnchor
            let rowTop: Double
            switch anchorMode {
            case let .compact(topInset):
                let effectiveHeight = max(1, environment.height - topInset)
                rowTop = topInset + max(0, effectiveHeight * 0.12 - ascent) + effectiveHeight * anchorDelta
            case .regular:
                rowTop = max(0, environment.height * 0.20 - ascent) + environment.height * anchorDelta
            case let .artworkCenter(localMidY):
                let focusRowHeight = groupHeights.indices.contains(timeline.focus)
                    ? height(document.groups[timeline.focus].main) : 0
                rowTop = max(0, localMidY - focusRowHeight / 2) + environment.height * anchorDelta
            }
            y = -scrollOffset - preceding + rowTop
            if let interlude, interlude.anchor != -1 {
                y -= environment.dotHeight + spacing
            }
            if groupHeights.indices.contains(timeline.focus), !usesBlossomRowCommands {
                y -= backgroundInsets[timeline.focus]
            }
        } else {
            y = -scrollOffset - preceding + environment.height * environment.alignPosition
            if let interlude, interlude.anchor != -1 {
                y -= environment.dotHeight + spacing
            }
            if groupHeights.indices.contains(timeline.focus) {
                if !usesBlossomRowCommands { y -= backgroundInsets[timeline.focus] }
                if let typography = environment.tabletTypography {
                    y -= typography.focusOffset(contentHeight: height(document.groups[timeline.focus].main))
                }
                switch environment.alignAnchor {
                case .top: break
                case .center: y -= groupHeights[timeline.focus] / 2
                case .bottom: y -= groupHeights[timeline.focus]
                }
            }
        }
        let clearsPositionDelay = blossom != nil && !playing
        let hasIndependentExit = (blossom?.selectionFamily == 2 || blossom?.selectionFamily == 4) && blossomSchedule?.removed != nil
            && blossomSchedule?.enterIndex == nil && !blossomProgressDragging && !browsing
        let hardPosition = blossom != nil && !blossomProgressDragging && (blossomHardPosition || positionReset)
        if hardPosition { blossomSelector.invalidateTickets() }
        var delay = 0.0
        var baseDelay = touching || clearsPositionDelay || hasIndependentExit ? 0 : LyricsBlossomLineSchedule.step
        let selected = blossomSchedule?.selected.filter { document.groups.indices.contains($0) }
            ?? motions.indices.filter { motions[$0].mainSinging && selectedSinging?.contains($0) != false }
        let eligibleScaleRows = blossom.map { _ in
            LyricsBlossomLineSchedule(rows: document.groups.map {
                .init(time18: document.sourceLineEnds[$0.main], flag1B2: document.sourceBackgroundFlags[$0.main])
            })
        }
        let sourceFocus = selected.isEmpty ? [timeline.focus] : selected
        let firstSelected = selected.first
        let schedule = blossomSchedule
        let takeover = schedule?.takeover == true
        let familyThree = blossom?.selectionFamily == 3
        let entering = schedule?.enterIndex
        let descriptorKey = selected.last ?? timeline.focus
        let sourceRows = usesBlossomRowCommands && !browsing
        let sourcePositionCommands = sourceRows && !blossomReturnsFromBrowsing
        let selectedEvent = schedule.map { $0.kind != .none || !$0.left.isEmpty } ?? false
        let inViewAppend = schedule?.kind == .append && entering.map { index in
            motions.indices.contains(index) && motions[index].y.position >= 0
                && motions[index].y.position + (height(document.groups[index].main) + spacing) * motions[index].blossomScale.position / 100 <= environment.height
        } == true
        let family = blossom?.selectionFamily ?? 0
        let timed = family != 0
        let records = family == 0 ? blossomOrdinaryRecords : blossomRecords
        let reference = records.firstIndex { $0.index == descriptorKey }
        let eventEnd = reference.map { records[$0].end } ?? lyricTime
        let remaining = eventEnd - 0.5 - Double(Float(lyricTime))
        let defaultGap = reference.map { i in
            guard let previous = records[..<i].last(where: { !$0.interlude }) else { return 0.0 }
            return Double(Float(records[i].start - previous.end))
        } ?? 0
        let fixed = hasIndependentExit || (schedule?.kind == .append && (familyThree || (family == 2 && inViewAppend)))
        let overrideGap = familyThree ? schedule?.leadGap : schedule?.replacementGap
        let motionGap = timed && entering != nil ? (overrideGap ?? 0) : defaultGap
        let kind: LyricsBlossomSelectionSchedule.Kind = timed ? schedule?.kind ?? .none : .none
        var descriptor = if nativeScale && lastClickedSeek {
            LyricsXNativeSpring.tap.amllParameters
        } else {
            LyricsAnimationMotion.selectionSpring(gap: blossomHasTimedLyrics ? motionGap : nil,
                kind: kind, inViewAppend: fixed, exitOnly: hasIndependentExit, heavy: blossomHardPosition)
        }
        if family == 0, sourceRows {
            descriptor = LyricsAnimationMotion.ordinaryRetime(descriptor, remaining: remaining, takeover: takeover)
        }
        let horizon: Double? = if family == 4 {
            if !fixed, !lastClickedSeek, !blossomHardPosition, reference != nil, remaining > 0 {
                remaining < LyricsXNativeSpring(descriptor.mass, descriptor.stiffness, descriptor.damping).settlingDuration
                    ? remaining : nil
            } else { nil }
        } else if timed && !fixed && !blossomHardPosition && reference != nil {
            AMLLBlossomRowCommand.limitedDuration(parameters: descriptor, remaining: remaining)
        } else { nil }
        var visibleRanks: [Int: Int] = [:]
        var sweepStart = timeline.focus
        if sourceRows, !seeking, !blossomProgressDragging {
            var candidateY = y
            for index in motions.indices {
                if interlude?.anchor == index - 1 { candidateY += environment.dotHeight + environment.fontSize * 0.8 }
                let target = candidateY + backgroundInsets[index]
                let current = motions[index].y.position
                if min(current, target) <= environment.height && max(current, target) + groupHeights[index] >= 0 {
                    if visibleRanks.isEmpty { sweepStart = index }
                    visibleRanks[index] = visibleRanks.count
                }
                candidateY += groupHeights[index]
            }
        }
        let nonDynamic = !document.lines.contains { $0.precision == .word && !$0.isCredits }
        let immediate = firstFrame || environment.reduceMotion || environment.snapLinePresentation == true
        let blurs = environment.enableBlur && !environment.reduceMotion && !browsing
            && (blossom == nil || !blossomProgressDragging)
        if nativeScale {
            var scanY = y
            var nativeBlurRows: [LyricsXNativeLineBlur.Row] = []
            nativeBlurRows.reserveCapacity(motions.count)
            for index in motions.indices {
                if interlude?.anchor == index - 1 {
                    scanY += environment.fontSize * 0.4 + environment.dotHeight + environment.fontSize * 0.4
                }
                let isCreditsLine = document.lines[document.groups[index].main].isCredits
                let allowsSingingFocus = !motions[index].mainSinging || selectedSinging?.contains(index) != false
                let rowFocused = if isCreditsLine {
                    false
                } else if let sourceSelection, !browsing {
                    sourceSelection.contains(index) && interlude == nil && motions[index].mainRetirement == nil
                } else {
                    allowsSingingFocus && ((motions[index].mainSinging && motions[index].mainRetirement == nil)
                        || motions[index].mainFocusRetained || (visualFocus == index && !browsing
                            && !motions[index].mainCompleted && motions[index].mainRetirement == nil))
                }
                let rowMainScale = if isCreditsLine {
                    100.0
                } else if let blossom, environment.enableScale {
                    100 * LyricsBlossomRowAppearance.scale(special: false, selected: rowFocused, wordVersion: blossom.word)
                } else {
                    100.0
                }
                let rowY = scanY + backgroundInsets[index] - (sourceRows ? height(document.groups[index].main) * (1 - rowMainScale / 100) / 2 : 0)
                nativeBlurRows.append(.init(
                    index: index,
                    frame: CGRect(x: 0, y: rowY, width: max(1, environment.width), height: max(1, height(document.groups[index].main))),
                    songwriters: index == document.creditsGroupIndex
                ))
                scanY += groupHeights[index]
            }
            let orderedSelected = (interlude != nil || browsing) ? [] : selected.filter { $0 != document.creditsGroupIndex }
            let canBlur = blurs && environment.increasedContrast != true
            var blurWrites: [LyricsXNativeLineBlur.Write] = []
            if let schedule = blossomSchedule {
                if let removed = schedule.removed, removed != document.creditsGroupIndex,
                   let w = nativeLineBlur.selectionEvent(index: removed, removed: true, canBlur: canBlur) {
                    blurWrites.append(w)
                }
                for entered in schedule.entered where entered != document.creditsGroupIndex {
                    if let w = nativeLineBlur.selectionEvent(index: entered, removed: false, canBlur: canBlur) {
                        blurWrites.append(w)
                    }
                }
            }
            blurWrites += nativeLineBlur.update(
                rows: nativeBlurRows,
                viewport: CGRect(x: 0, y: 0, width: max(1, environment.width), height: max(1, environment.height)),
                selected: orderedSelected,
                hasDelegate: true,
                enabled: blurs,
                increasedContrast: environment.increasedContrast == true,
                mode: blossomProgressDragging ? 1 : 0
            )
            let blurMaxChanged = lastNativeBlurMaximum != blurMaximum
            lastNativeBlurMaximum = blurMaximum
            if blurMaxChanged {
                for index in motions.indices {
                    let scaled = nativeLineBlur.blurred[index].map {
                        LyricsAnimationBlur.native273Scaled($0, maximum: blurMaximum)
                    } ?? 0
                    if immediate || hardPosition || !blurs || environment.increasedContrast == true {
                        motions[index].blurTransition.setPosition(scaled)
                    } else {
                        motions[index].blurTransition.setTarget(scaled, duration: LyricsXNativeDefaults.blurDuration,
                                                                usesTabletBlurCurve: true, targetThreshold: 0.001)
                    }
                }
            }
            for write in blurWrites {
                let scaled = LyricsAnimationBlur.native273Scaled(write.radius, maximum: blurMaximum)
                if !write.animated || immediate || hardPosition {
                    motions[write.index].blurTransition.setPosition(scaled)
                } else {
                    motions[write.index].blurTransition.setTarget(scaled, duration: write.duration,
                                                                    usesTabletBlurCurve: true, targetThreshold: 0.001)
                }
            }
        }
        var revisedPositions = false
        for index in motions.indices {
            let oldVisual = motions[index].visualActive
            var installed: [(LyricsBlossomSelectionSchedule.Channel, Int)] = []
            if clearsPositionDelay {
                if motions[index].y.clearPendingDelay(at: frameStart) {
                    if pendingVisualFocus?.index == index { pendingVisualFocus?.startTime = frameStart }
                    if motions[index].completedReleaseAt != nil { motions[index].completedReleaseAt = frameStart }
                }
                motions[index].slide.clearPendingDelay(at: frameStart)
            }
            if interlude?.anchor == index - 1 {
                y += environment.fontSize * 0.4
                interlude?.y = y
                y += environment.dotHeight + environment.fontSize * 0.4
            }
            let group = document.groups[index]
            let isCreditsLine = document.lines[group.main].isCredits
            let allowsSingingFocus = !motions[index].mainSinging || selectedSinging?.contains(index) != false
            let focused = if isCreditsLine {
                false
            } else if let sourceSelection, !browsing {
                sourceSelection.contains(index) && interlude == nil && motions[index].mainRetirement == nil
            } else {
                allowsSingingFocus && ((motions[index].mainSinging && motions[index].mainRetirement == nil)
                    || motions[index].mainFocusRetained || (visualFocus == index && !browsing
                        && !motions[index].mainCompleted && motions[index].mainRetirement == nil))
            }
            let appearanceFocus = motions[index].mainCompleted && !motions[index].mainFocusRetained
                ? max(visualFocus ?? singingTimeline.focus, timeline.focus) : visualFocus ?? singingTimeline.focus
            motions[index].visualActive = focused
            motions[index].active = isCreditsLine ? false : active[index]
            motions[index].opacity = isCreditsLine ? 1 : (environment.hidePassedLines && playing && !active[index] && !focused
                && !motions[index].mainSinging && !motions[index].backgroundSinging
                && index < (interlude.map { $0.anchor + 1 } ?? appearanceFocus)
                ? 0.0001 : (active[index] || focused ? 0.85 : (nonDynamic ? 0.2 : 1)))
            let distance = index - appearanceFocus
            let distanceBlur = if nativeScale {
                LyricsAnimationBlur.native273Scaled(nativeLineBlur.blurred[index] ?? 0, maximum: blurMaximum)
            } else if blossom != nil {
                LyricsAnimationBlur.blossom(distance: (sourceFocus.lazy.map { abs($0 - index) }.min() ?? 0) + 1
                    + ((firstSelected.map { index < $0 } ?? true) ? 1 : 0), maximum: blurMaximum)
            } else if environment.tabletTypography != nil {
                TabletLyricTypography.blur(distance: distance, maximum: blurMaximum)
            } else if environment.lyricBlurMaximum == nil {
                // Retain the raw transition endpoints of recorded legacy environments.
                Double(distance < 0 ? 2 - distance : distance) * (compactBlur ? 0.8 : 1)
            } else {
                LyricsAnimationBlur.radius(distance: distance, compact: compactBlur,
                                            calibrated: false, maximum: blurMaximum)
            }
            let blur = nativeScale
                ? distanceBlur
                : (blurs && !active[index] && !focused && (blossom == nil || index != appearanceFocus) ? distanceBlur : 0)
            let bgBlur = if nativeScale {
                blurs && environment.increasedContrast != true && !motions[index].backgroundVisualActive
                    ? LyricsAnimationBlur.native273Scaled(
                        nativeLineBlur.blurred[index] ?? LyricsXNativeDefaults.blurMax,
                        maximum: blurMaximum
                    ) : 0
            } else {
                blurs && !motions[index].backgroundVisualActive
                    ? LyricsAnimationBlur.blossom(distance: 0, special: true, maximum: blurMaximum) : 0
            }
            let retiredBlur = blurs
                ? (distance == 0 && blossom == nil ? (compactBlur ? 1.6 : 2) * blurMaximum / 5 : distanceBlur) : 0
            motions[index].mainRetirement?.setBlur(retiredBlur, immediately: browsing || environment.reduceMotion)
            motions[index].backgroundRetirement?.setBlur(retiredBlur, immediately: browsing || environment.reduceMotion)
            let targetOpacity = motions[index].opacity
            motions[index].mainRetirement?.targetOpacity = targetOpacity
            motions[index].backgroundRetirement?.targetOpacity = targetOpacity
            motions[index].blur = blur
            let hiddenSlide = group.backgroundFirst && !environment.alwaysPostpositionBackground ? 80.0 : -80.0
            let mainScale = if isCreditsLine {
                100.0
            } else if let blossom, environment.enableScale {
                100 * LyricsBlossomRowAppearance.scale(special: false, selected: focused, wordVersion: blossom.word)
            } else {
                !focused && environment.enableScale && (playing || visualFocus != nil) ? 97.0 : 100
            }
            let bgFocused = motions[index].backgroundVisualActive
            let bgScale = if let blossom, environment.enableScale {
                nativeBg || nativeScale
                    ? 100 * (bgFocused ? 1.0 : LyricsXNativeDefaults.backgroundVocalsDeselectedScale)
                    : 100 * LyricsBlossomRowAppearance.scale(special: true, selected: bgFocused, wordVersion: blossom.word)
            } else {
                !bgFocused && playing && environment.enableScale ? 75.0 : 100
            }
            let slide: Double = if let blossom, let background = group.background {
                LyricsBlossomRowAppearance.backgroundOffset(version: blossom.background, selected: bgFocused,
                    beforeParent: group.backgroundFirst && !environment.alwaysPostpositionBackground,
                    parentAdvance: height(group.main) + spacing, parentScale: mainScale / 100,
                    childAdvance: height(background) + spacing, childScale: bgScale / 100)
            } else if blossom != nil || active[index] || !playing { 0 } else { hiddenSlide }
            // Reduce Motion is a source-defined accessibility variant: it
            // keeps the AMLL geometry but resolves every transition in the
            // same frame instead of leaving opacity/blur on a stale value.
            // Seeking invalidates lyric clocks and masks, but the spatial handoff
            // follows the same spring as Return to Current. Only initial layout
            // and the existing accessibility variant position immediately.
            let rankedDelay = ((familyThree || family == 4) ? visibleRanks[index] : nil).map(LyricsBlossomLineSchedule.multiLineDelay(rank:))
                ?? eligibleScaleRows?.delay(after: sweepStart, through: index) ?? 0
            let rowDelay = sourceRows && playing && !seeking && !touching && !fixed && !takeover && !blossomProgressDragging ? rankedDelay : 0
            let scaleDelay: Double = if let blossom, !seeking, !browsing, !hasIndependentExit, !blossomProgressDragging,
                !LyricsBlossomLineSchedule.clearsDelay(wordVersion: blossom.word, paused: !playing,
                    hidden: false, advanceSatisfied: takeover) {
                sourceRows ? rowDelay : rankedDelay
            } else { 0 }
            if environment.animationStyle == .appleMusic164 {
                let parameters = LyricsAnimationMotion(style: .appleMusic164, options: blossom).mainScale(focused: focused)
                if motions[index].mainScaleParameters != parameters {
                    motions[index].mainScale.updateParameters(parameters.sourceParameters)
                    motions[index].mainScaleParameters = parameters
                }
            }
            let immediatePosition = immediate || browsing || hardPosition || (blossom == nil && positionReset)
            if usesBlossomRowCommands {
                for child in document.voices[index] {
                    guard let offset = voiceOffsets[child] else { continue }
                    var voice = voiceStates[child] ?? BackgroundVoice()
                    if immediatePosition || seeking || voiceStates[child] == nil {
                        voice.offset.setPosition(offset, at: frameStart)
                        voice.linearOffset.setPosition(offset)
                    } else if usesSpringGeometry {
                        if fixed || !playing || takeover { voice.offset.clearPendingDelay(at: frameStart) }
                        voice.offset.installBlossom(.init(target: offset, wait: rowDelay, parameters: descriptor,
                            duration: horizon, timed: timed), at: frameStart, revision: positionRevision, tolerance: 0.1)
                        voice.linearOffset.setPosition(voice.offset.position)
                    } else {
                        voice.linearOffset.setTarget(offset, duration: blossomProgressDragging ? 0.25 : 0.32,
                                                     linear: blossomProgressDragging)
                        voice.offset.setPosition(voice.linearOffset.value, at: frameStart)
                    }
                    voiceStates[child] = voice
                }
            }
            let rowY = y + backgroundInsets[index] - (sourceRows ? height(group.main) * (1 - mainScale / 100) / 2 : 0)
            let positionTargetChanged = motions[index].y.target != rowY
            let presentedY = usesSpringGeometry
                ? motions[index].y.position : motions[index].yTransition.value
            if positionTargetChanged || motions[index].slide.target != slide {
                if !revisedPositions {
                    positionRevision &+= 1; revisedPositions = true
                }
            }
            if immediatePosition {
                motions[index].y.setPosition(rowY, at: frameStart)
                motions[index].slide.setPosition(slide, at: frameStart)
                motions[index].yTransition.setPosition(rowY)
                motions[index].slideTransition.setPosition(slide)
            } else if let blossom, group.background != nil,
                      LyricsBlossomRowAppearance.anchorsHiddenBackground(version: blossom.background, selected: bgFocused,
                          snap: false, dragging: blossomProgressDragging, target: motions[index].blossomBackgroundAlpha.target,
                          alpha: motions[index].blossomBackgroundAlpha.value) {
                motions[index].slide.setPosition(slide, at: frameStart)
                motions[index].slideTransition.setPosition(slide)
            }
            let usesSourceBlur = blossom != nil || environment.tabletTypography != nil
            let blurDuration = usesSourceBlur ? 0.12 : 0.4
            let blurThreshold = blossom == nil ? 0.001 : 0.01
            if blossom != nil, group.background != nil {
                if immediate || hardPosition {
                    motions[index].blossomBackgroundBlur.setPosition(bgBlur)
                } else {
                    motions[index].blossomBackgroundBlur.setTarget(bgBlur, duration: 0.12,
                                                                   usesTabletBlurCurve: true, targetThreshold: 0.01)
                }
            }
            if immediate || hardPosition {
                if usesBlossomRowCommands {
                    motions[index].blossomScale.setPosition(mainScale, at: frameStart)
                    motions[index].blossomBackgroundScale.setPosition(bgScale, at: frameStart)
                }
                motions[index].mainScaleWait = nil
                motions[index].backgroundScaleWait = nil
                motions[index].mainScale.setPosition(mainScale)
                motions[index].backgroundScale.setPosition(bgScale)
                motions[index].mainScaleTransition.setPosition(mainScale)
                motions[index].backgroundScaleTransition.setPosition(bgScale)
                motions[index].opacityTransition.setPosition(motions[index].opacity)
                if !nativeScale {
                    motions[index].blurTransition.setPosition(blur)
                }
            } else if !usesSpringGeometry {
                motions[index].mainScaleWait = nil
                motions[index].backgroundScaleWait = nil
                let duration = blossomProgressDragging ? 0.25 : 0.32
                if !immediatePosition {
                    motions[index].yTransition.setTarget(rowY, duration: duration, linear: blossomProgressDragging)
                    motions[index].slideTransition.setTarget(slide, duration: duration, linear: blossomProgressDragging)
                }
                motions[index].mainScaleTransition.setTarget(mainScale, duration: duration, linear: blossomProgressDragging)
                motions[index].backgroundScaleTransition.setTarget(bgScale, duration: duration, linear: blossomProgressDragging)
                if !immediatePosition {
                    motions[index].y.setPosition(rowY, at: frameStart)
                    motions[index].slide.setPosition(slide, at: frameStart)
                }
                motions[index].mainScale.setPosition(mainScale)
                motions[index].backgroundScale.setPosition(bgScale)
                motions[index].opacityTransition.setTarget(motions[index].opacity, duration: 0.4)
                if !nativeScale {
                    motions[index].blurTransition.setTarget(blur, duration: blurDuration,
                        usesTabletBlurCurve: usesSourceBlur, targetThreshold: blurThreshold)
                }
            } else {
                if !immediatePosition {
                    if sourcePositionCommands && !seeking {
                        if takeover || fixed { motions[index].y.clearPendingDelay(at: frameStart) }
                        let forcePosition = familyThree && entering == index && selectedEvent && schedule?.kind != .append
                        if let generation = motions[index].y.installBlossom(.init(target: rowY, wait: rowDelay,
                            parameters: descriptor, duration: horizon, force: forcePosition, timed: timed),
                            at: frameStart, revision: positionRevision, tolerance: 0.1) {
                            installed.append((.position, generation))
                        }
                    } else {
                        motions[index].y.setTarget(rowY, startTime: frameStart + delay, at: frameStart, revision: positionRevision)
                    }
                    motions[index].slide.setTarget(slide, startTime: frameStart, at: frameStart, revision: positionRevision)
                }
                if usesBlossomRowCommands {
                    if takeover { motions[index].blossomScale.clearPendingDelay(at: frameStart) }
                    if let generation = motions[index].blossomScale.installBlossom(.init(target: mainScale, wait: scaleDelay,
                        parameters: descriptor, duration: horizon, timed: timed), at: frameStart, revision: positionRevision, tolerance: 1) {
                        installed.append((.scale, generation))
                    }
                    motions[index].blossomBackgroundScale.installBlossom(.init(target: bgScale, wait: rowDelay,
                        parameters: descriptor, duration: horizon, timed: timed), at: frameStart, revision: positionRevision, tolerance: 1)
                } else {
                    motions[index].targetScales(main: mainScale, background: bgScale, at: frameStart, delay: scaleDelay)
                }
                motions[index].yTransition.setPosition(rowY)
                motions[index].slideTransition.setPosition(slide)
                motions[index].mainScaleTransition.setPosition(mainScale)
                motions[index].backgroundScaleTransition.setPosition(bgScale)
                motions[index].opacityTransition.setTarget(motions[index].opacity, duration: 0.4)
                if !nativeScale {
                    motions[index].blurTransition.setTarget(blur, duration: blurDuration,
                        usesTabletBlurCurve: usesSourceBlur, targetThreshold: blurThreshold)
                }
            }
            if browsing {
                motions[index].blurTransition.setPosition(0)
            }
            if let blossom, let schedule {
                if oldVisual != focused {
                    motions[index].mainLightUp.setFocused(focused, immediately: immediate || hardPosition,
                        variant: blossom.scale, timed: blossomTimedRows.contains(group.main))
                }
                if sourceRows {
                    let textTarget: Double
                    if nativeWord {
                        textTarget = motions[index].opacity <= 0.001 ? 0
                            : (focused ? nativePalette.selected.alpha : nativePalette.deselected.alpha)
                    } else {
                        textTarget = motions[index].opacity <= 0.001 ? 0 : Double(Float(focused ? 0.85 : 0.175))
                    }
                    if immediate || hardPosition || seeking {
                        motions[index].textAlpha.setPosition(textTarget, at: frameStart)
                    } else {
                        motions[index].textAlpha.installBlossom(.init(target: textTarget,
                            parameters: LyricsBlossomRowAppearance.criticalSpring(response: 0.25), timed: false),
                            at: frameStart, revision: positionRevision, tolerance: 0.0002)
                    }
                }
                if sourceRows, blossomTimedRows.contains(group.main) {
                    let visible = motions[index].opacity > 0.001
                    let base: Double
                    let front: Double
                    if nativeWord {
                        base = !visible ? 0 : (focused ? nativePalette.upcoming.alpha : nativePalette.deselected.alpha)
                        front = !visible ? 0 : (focused ? nativePalette.selected.alpha : nativePalette.deselected.alpha)
                    } else {
                        base = !visible ? 0 : (focused ? 0.30 : 0.175)
                        front = !visible ? 0 : (focused ? 0.85 : (blossom.cutsForegroundOnDeparture ? 0 : 0.175))
                    }
                    if immediate || hardPosition || seeking {
                        motions[index].blossomBase.setPosition(base, at: frameStart)
                        motions[index].blossomFront.setPosition(front, at: frameStart)
                    } else {
                        if takeover {
                            motions[index].blossomBase.clearPendingDelay(at: frameStart)
                            motions[index].blossomFront.clearPendingDelay(at: frameStart)
                        }
                        if let generation = motions[index].blossomBase.installBlossom(.init(target: base, wait: rowDelay,
                            parameters: descriptor, duration: horizon, timed: timed), at: frameStart, revision: positionRevision, tolerance: 0.0002) {
                            installed.append((.baseAlpha, generation))
                        }
                        if blossom.cutsForegroundOnDeparture, !blossomProgressDragging, schedule.left.contains(index) {
                            motions[index].blossomFront.setPosition(0, at: frameStart)
                        } else if let generation = motions[index].blossomFront.installBlossom(.init(target: front, wait: rowDelay,
                            parameters: descriptor, duration: horizon, timed: timed), at: frameStart, revision: positionRevision, tolerance: 0.0002) {
                            installed.append((.foregroundAlpha, generation))
                        }
                    }
                }
                let ticketRow = familyThree ? entering == index && schedule.kind != .append
                    : family == 2 ? entering != nil && visibleRanks[index] != nil
                    : selectedEvent && schedule.selected.contains(index)
                if ticketRow, !immediatePosition, !seeking, !blossomProgressDragging, playing,
                   !document.sourceBackgroundFlags[group.main] {
                    for (channel, generation) in installed {
                        if family == 2 && channel == .foregroundAlpha && blossom.scale == 1 { continue }
                        motions[index].blossomCommands[channel] = generation
                        blossomSelector.installed(.init(row: index, channel: channel, generation: generation),
                            family: blossom.selectionFamily, kind: schedule.kind)
                    }
                }
            }
            // A source-clock correction can restore a singing row while its
            // previous upward motion is already running. Do not consume that
            // old motion's appearance event again on an unrelated layout.
            let startsUpwardMotion = (previousInput.map { $0.position <= sourcePosition } ?? true)
                && (positionTargetChanged || (environment.enableSpring && motions[index].y.schedule.startedAt == nil))
            if sourceSelection != nil || seeking || browsing || positionReset {
                motions[index].completedReleaseAt = nil
            } else if index < timeline.focus, y < presentedY,
                      (motions[index].mainFocusRetained && (motions[index].mainCompleted || (startsUpwardMotion && canReleaseBeforeWordEnd(in: index, line: group.main))))
                      || (motions[index].backgroundFocusRetained && group.background.map { motions[index].backgroundCompleted || (startsUpwardMotion && canReleaseBeforeWordEnd(in: index, line: $0)) } == true),
                      motions[index].completedReleaseAt == nil
            {
                // Retire the outgoing row when its OWN upward motion starts,
                // independently of the incoming row's staggered spring deadline.
                motions[index].completedReleaseAt = environment.enableSpring
                    ? max(frameStart, motions[index].y.schedule.scheduledAt ?? frameStart) : frameStart
            }
            if sourceSelection == nil, !seeking, !browsing, playing, !environment.reduceMotion,
               environment.snapLinePresentation != true,
               visualFocus != nil, index == timeline.focus, visualFocus != index
            {
                pendingVisualFocus = (index: index, startTime: environment.enableSpring
                    ? (motions[index].y.schedule.scheduledAt ?? frameStart) : frameStart)
            }
            y += groupHeights[index]
            // Animated seeks use the same row stagger as Return to Current.
            // Immediate initial/accessibility layouts ignore these deadlines.
            if y >= 0 {
                delay += baseDelay
                if index >= timeline.focus {
                    if environment.animationStyle != .appleMusic164 { baseDelay /= 1.05 }
                }
            }
        }
        scrollMaximum = max(scrollMinimum, y + scrollOffset - environment.height / 2)
        positionReset = false
        blossomReturnsFromBrowsing = false
        lastClickedSeek = false
    }
}
