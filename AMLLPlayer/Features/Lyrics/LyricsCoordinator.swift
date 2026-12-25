import Foundation
import Observation

struct CandidateLyricFeatures: Equatable, Sendable {
    let hasWordTiming: Bool
    let hasTranslation: Bool
    let isInstrumental: Bool
}

enum CandidateProbeState: Equatable, Sendable {
    case idle
    case probing
    case ready(CandidateLyricFeatures)
    case unavailable
}

@MainActor
@Observable
final class LyricsCoordinator {
    enum Status: String { case idle, disabled, loading, ready, cached, stale, instrumental, notFound, failed }
    private(set) var track: TrackIdentity?
    private(set) var document: LyricsDocument? {
        didSet {
            documentRevision &+= 1
            onDisplayStateChanged?()
        }
    }
    /// Covers track changes, provider replacements, edits and generated TTML.
    /// The canvas uses this instead of comparing every lyric on each SwiftUI update.
    private(set) var documentRevision = 0
    private(set) var status: Status = .idle {
        didSet {
            if status != oldValue {
                onDisplayStateChanged?()
            }
        }
    }
    private(set) var settings: LyricsSettings {
        didSet {
            if settings != oldValue {
                onDisplayStateChanged?()
            }
        }
    }
    private(set) var selection = LyricsSelection() {
        didSet {
            if selection.offset != oldValue.offset || selection.candidate != oldValue.candidate {
                onDisplayStateChanged?()
            }
        }
    }
    private(set) var errors: [LyricsSource: String] = [:]
    private(set) var cacheWarning: String?
    private(set) var savedAt: Date?
    private(set) var isLoading = false
    private(set) var romanizationStatus = ""
    private(set) var candidates: [LyricsSource: [LyricCandidate]] = [:]
    private(set) var candidateProbes: [String: CandidateProbeState] = [:]
    private(set) var searchErrors: [LyricsSource: String] = [:]
    private(set) var searching: Set<LyricsSource> = []
    private(set) var isAppleLyricsConfigured = false
    private(set) var preview: LyricsDocument?
    private(set) var previewError: String?
    private(set) var isPreviewing = false
    private(set) var appleStatus = ""
    private(set) var isTestingApple = false
    private(set) var aiTranslationSettings: AITranslationSettings
    private(set) var aiTranslationState: AITranslationRunState = .idle
    private(set) var activeAITranslation: AITranslationOverlay?

    var activeSources: [LyricsSource] {
        settings.priority.filter { $0 != .apple || isAppleLyricsConfigured }
    }

    var isAITranslating: Bool {
        if case .translating = aiTranslationState { return true }
        return false
    }

    var isAITranslationActive: Bool {
        activeAITranslation != nil
    }

    var hasProviderTranslation: Bool {
        (baseDocument?.translationCoverage ?? 0) >= 0.01
    }

    var hasConfiguredAIKey: Bool {
        aiCredentials.hasKey(for: aiTranslationSettings.provider)
    }

    let apple: AppleLyricsProvider?
    let aiCredentials: AITranslationCredentials
    @ObservationIgnored var onDisplayStateChanged: (@MainActor () -> Void)?
    @ObservationIgnored var onAppleCredentialsChanged: (@MainActor () -> Void)?
    @ObservationIgnored private let providers: [any LyricsProvider]
    @ObservationIgnored private let cache: any LyricsCacheProviding
    @ObservationIgnored private let settingsStore: LyricsSettingsStore
    @ObservationIgnored private let aiTranslationSettingsStore: AITranslationSettingsStore
    @ObservationIgnored private let aiTranslationEngine: LyricsAITranslationEngine
    @ObservationIgnored private var baseDocument: LyricsDocument?
    @ObservationIgnored private var romanizationTrack: RomanizationTTMLTrack?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var romanizationTask: Task<Void, Never>?
    @ObservationIgnored private var romanizationEpoch = UUID()
    @ObservationIgnored private var aiTranslationTask: Task<Void, Never>?
    @ObservationIgnored private var aiTranslationEpoch = UUID()
    @ObservationIgnored private var searchTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var probeQueue: [LyricCandidate] = []
    @ObservationIgnored private var queuedProbeIDs: Set<String> = []
    @ObservationIgnored private var activeProbeTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var probedPayloads: [String: (payload: LyricsAssetBundle, document: LyricsDocument)] = [:]
    @ObservationIgnored private let maxConcurrentProbes = 4
    @ObservationIgnored private let initialProbeCountPerSource = 6
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var epoch = UUID()
    @ObservationIgnored private var searchEpoch = UUID()
    @ObservationIgnored private var previewEpoch = UUID()
    @ObservationIgnored private var previewPayload: LyricsAssetBundle?
    @ObservationIgnored private var previewTrackID: String?
    @ObservationIgnored private var foreground = true
    @ObservationIgnored private var backgroundAudioLoading = false
    @ObservationIgnored private var backgroundRomanization = false
    private var canLoadLyrics: Bool { foreground || backgroundAudioLoading }

    init(
        providers: [any LyricsProvider],
        cache: any LyricsCacheProviding,
        settingsStore: LyricsSettingsStore = LyricsSettingsStore(),
        apple: AppleLyricsProvider? = nil,
        aiTranslationSettingsStore: AITranslationSettingsStore = AITranslationSettingsStore(),
        aiCredentials: AITranslationCredentials = AITranslationCredentials(),
        aiTranslationEngine: LyricsAITranslationEngine = .shared
    ) {
        self.providers = providers
        self.cache = cache
        self.settingsStore = settingsStore
        self.apple = apple
        self.aiTranslationSettingsStore = aiTranslationSettingsStore
        self.aiCredentials = aiCredentials
        self.aiTranslationEngine = aiTranslationEngine
        settings = settingsStore.load()
        aiTranslationSettings = aiTranslationSettingsStore.load()
        refreshAppleConfigurationState()
    }

    private func refreshAppleConfigurationState() {
        isAppleLyricsConfigured = apple.map { $0.credentials.hasMediaToken } ?? true
    }

    static func live() -> LyricsCoordinator {
        let http = LyricsHTTP(), credentials = AppleLyricsCredentials()
        let apple = AppleLyricsProvider(http: http, credentials: credentials)
        let cache: any LyricsCacheProviding
        var failed = false
        if let opened = try? SwiftDataLyricsCache() {
            cache = opened
        } else {
            SwiftDataLyricsCache.removeCorruptStoreFiles()
            if let recovered = try? SwiftDataLyricsCache() {
                cache = recovered
            } else {
                cache = MemoryLyricsCache()
                failed = true
            }
        }
        let coordinator = LyricsCoordinator(providers: [apple, QQLyricsProvider(http: http), NetEaseLyricsProvider(http: http)], cache: cache, apple: apple)
        if failed {
            coordinator.cacheWarning = LyricsError.cache.localizedDescription
        }
        return coordinator
    }

    deinit {
        loadTask?.cancel()
        romanizationTask?.cancel()
        aiTranslationTask?.cancel()
        searchTasks.forEach { $0.cancel() }
        activeProbeTasks.values.forEach { $0.cancel() }
        previewTask?.cancel()
    }

    func update(track next: TrackIdentity?) {
        if track?.spotifyID == next?.spotifyID {
            // App Remote may omit ISRC after a Web API sample. Preserve known metadata.
            let enriched = track?.isrc == nil && next?.isrc != nil
            if var next {
                next.isrc = next.isrc ?? track?.isrc; track = next
            }
            if enriched, selection.candidate == nil, isLoading {
                reload(force: true)
            }
            return
        }
        cancelLoad(); cancelSearch(); track = next
        baseDocument = nil; romanizationTrack = nil
        document = nil; savedAt = nil; errors = [:]; selection = LyricsSelection(); status = .idle
        guard let next else { return }
        do { selection = try cache.selection(for: next.spotifyID) }
        catch { cacheWarning = LyricsError.cache.localizedDescription }
        reload()
    }

    func setForeground(_ value: Bool) {
        guard foreground != value else { return }
        foreground = value
        if value {
            reload()
        } else {
            cancelSearch()
            if !canLoadLyrics { cancelLoad(); apple?.invalidateDiscovery() }
        }
    }

    func setBackgroundAudioLoading(_ value: Bool, romanization: Bool = false) {
        let generate = value && romanization
        guard backgroundAudioLoading != value || backgroundRomanization != generate else { return }
        let startGenerating = generate && !backgroundRomanization
        backgroundAudioLoading = value
        backgroundRomanization = generate
        guard !foreground else { return }
        if value {
            if document == nil {
                if !isLoading { reload() }
            } else if startGenerating, let document, let track, document.romanizationTTMLTrack == nil {
                startRomanization(for: document, trackID: track.spotifyID)
            }
        } else {
            cancelLoad()
            apple?.invalidateDiscovery()
        }
    }

    func savedSelections() throws -> [String: LyricsSelection] { try cache.savedSelections() }

    func restoreSelections(_ selections: [String: LyricsSelection]) throws {
        for (trackID, value) in selections {
            try cache.saveSelection(value.validated(), for: trackID)
            if track?.spotifyID == trackID {
                selection = value.validated()
            }
        }
        reload()
    }

    func updateSettings(_ value: LyricsSettings) {
        let value = value.validated()
        guard value != settings else { return }
        let reordered = settings.priority != value.priority
        do { try settingsStore.save(value); settings = value; cancelSearch(); reload(force: reordered) }
        catch { cacheWarning = LyricsError.cache.localizedDescription }
    }

    private func cancelLoad() {
        epoch = UUID(); loadTask?.cancel(); loadTask = nil; isLoading = false
        romanizationEpoch = UUID(); romanizationTask?.cancel(); romanizationTask = nil
        romanizationStatus = ""
        aiTranslationEpoch = UUID(); aiTranslationTask?.cancel(); aiTranslationTask = nil
        activeAITranslation = nil
        aiTranslationState = .idle
    }

    func reload(force: Bool = false) {
        cancelLoad()
        guard let track else { return }
        guard settings.enabled else { status = .disabled; baseDocument = nil; romanizationTrack = nil; document = nil; return }
        let config = settings, ticket = epoch, manual = selection.candidate
        let order = manual.map { [$0.source] } ?? activeSources
        if config.cacheEnabled {
            for source in order {
                do {
                    if let entry = try cache.read(track: track, source: source, settings: config),
                       manual == nil || entry.document.candidate.id == manual?.id
                    {
                        baseDocument = entry.document
                        romanizationTrack = entry.document.romanizationTTMLTrack
                        activeAITranslation = nil
                        aiTranslationState = .idle
                        rebuildDisplayedDocument()
                        savedAt = entry.savedAt
                        startRomanization(for: entry.document, trackID: track.spotifyID)
                        evaluateAutoAITranslation(for: entry.document, track: track)
                        let fresh = entry.isFresh(days: config.refreshDays)
                        status = fresh || manual != nil ? .cached : .stale
                        if !force, fresh || manual != nil {
                            return
                        }
                        break
                    }
                } catch { cacheWarning = LyricsError.cache.localizedDescription }
            }
        }
        guard canLoadLyrics else { return }
        isLoading = true; errors = [:]
        if document == nil {
            status = .loading
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if epoch == ticket {
                    isLoading = false
                }
            }
            var allNotFound = true
            for source in order {
                guard let provider = providers.first(where: { $0.source == source }) else { continue }
                do {
                    try Task.checkCancellation()
                    let matches: [LyricCandidate] = if let manual {
                        [manual]
                    } else {
                        try await provider.search(track: track, query: "", settings: config).filter { $0.score >= 35 }
                    }
                    guard !matches.isEmpty else { throw LyricsError.notFound }
                    var failure: Error = LyricsError.notFound
                    var best: (payload: LyricsAssetBundle, document: LyricsDocument, quality: Int)?
                    for candidate in matches.prefix(3) {
                        do {
                            let payload = try await provider.lyrics(candidate: candidate, settings: config)
                            let parsed = try await Self.parse(payload, candidate: candidate, duration: track.duration)
                            let quality = Int(parsed.wordTimedLineRatio * 1_000_000_000) +
                                Int(parsed.translationCoverage * 1_000_000) +
                                Int(parsed.romanizationCoverage * 1000) + candidate.score
                            if best == nil || quality > best!.quality {
                                best = (payload, parsed, quality)
                            }
                        } catch is CancellationError { return }
                        catch { failure = error }
                    }
                    if let best {
                        guard epoch == ticket, canLoadLyrics, !Task.isCancelled else { return }
                        install(best.payload, document: best.document, track: track, settings: config)
                        return
                    }
                    throw failure
                } catch is CancellationError { return }
                catch {
                    guard epoch == ticket, !Task.isCancelled else { return }
                    errors[source] = Self.safeError(error)
                    if error as? LyricsError != .notFound {
                        allNotFound = false
                    }
                }
            }
            guard epoch == ticket else { return }
            status = document != nil ? .stale : allNotFound ? .notFound : .failed
        }
    }

    private static func parse(_ payload: LyricsAssetBundle, candidate: LyricCandidate, duration: Double) async throws -> LyricsDocument {
        let task = Task.detached(priority: .userInitiated) { try payload.parse(candidate: candidate, duration: duration) }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func install(_ payload: LyricsAssetBundle, document: LyricsDocument, track: TrackIdentity, settings: LyricsSettings) {
        baseDocument = document
        romanizationTrack = document.romanizationTTMLTrack
        activeAITranslation = nil
        aiTranslationState = .idle
        rebuildDisplayedDocument()
        status = document.isInstrumental ? .instrumental : .ready; savedAt = Date()
        if settings.cacheEnabled {
            do { try cache.save(LyricsCacheEntry(track: track, payload: payload, document: document, savedAt: savedAt ?? Date()), settings: settings) }
            catch { cacheWarning = LyricsError.cache.localizedDescription }
        }
        startRomanization(for: document, trackID: track.spotifyID)
        evaluateAutoAITranslation(for: document, track: track)
    }

    private func rebuildDisplayedDocument() {
        guard var composed = baseDocument else {
            document = nil
            return
        }
        composed.romanizationTTMLTrack = romanizationTrack
        if let overlay = activeAITranslation {
            composed = AITranslationLyricMapper.apply(overlay.translations, to: composed)
        }
        document = composed
    }

    private func startRomanization(for base: LyricsDocument, trackID: String, force: Bool = false) {
        guard foreground || backgroundRomanization else { return }
        romanizationTask?.cancel()
        romanizationEpoch = UUID()
        let ticket = romanizationEpoch
        guard !base.isInstrumental, !base.lines.isEmpty else { romanizationStatus = ""; return }
        romanizationStatus = String(localized: "正在生成日语／韩语音译")
        romanizationTask = Task { [weak self] in
            let result = await LyricsRomanizationEngine.shared.generateCached(document: base, force: force)
            guard !Task.isCancelled else { return }
            let withRomanization = await Task.detached(priority: .userInitiated) {
                result.applying(to: base)
            }.value
            guard let self, !Task.isCancelled, romanizationEpoch == ticket,
                  track?.spotifyID == trackID else { return }
            romanizationTrack = withRomanization.romanizationTTMLTrack
            rebuildDisplayedDocument()
            romanizationStatus = withRomanization.romanizationTTMLTrack == nil
                ? String(localized: "无可生成的日语／韩语音译") : String(localized: "已生成独立罗马音 TTML 时间轴")
        }
    }

    func regenerateRomanization() {
        guard var base = baseDocument, let track else { return }
        base.romanizationTTMLTrack = nil
        for index in base.lines.indices {
            base.lines[index].generatedRomanization = nil
            base.lines[index].generatedRomanizationLanguage = nil
        }
        baseDocument = base
        romanizationTrack = nil
        rebuildDisplayedDocument()
        startRomanization(for: base, trackID: track.spotifyID, force: true)
    }

    // MARK: - AI Translation

    func updateAITranslationSettings(_ value: AITranslationSettings) {
        let validated = value.validated()
        guard validated != aiTranslationSettings else { return }
        do {
            try aiTranslationSettingsStore.save(validated)
            aiTranslationSettings = validated
            if let base = baseDocument, let track {
                evaluateAutoAITranslation(for: base, track: track)
            }
        } catch {
            cacheWarning = LyricsError.cache.localizedDescription
        }
    }

    func aiCredentialsChanged() {
        guard let base = baseDocument, let track else { return }
        switch aiTranslationState {
        case .idle, .failed:
            evaluateAutoAITranslation(for: base, track: track)
        case .translating, .applied, .skippedSameLanguage:
            break
        }
    }

    func translateCurrentLyrics(mode: AITranslationMode, forceRefresh: Bool = false) {
        guard let base = baseDocument, let track, !base.isInstrumental, !base.lines.isEmpty else { return }
        selection.aiTranslationOverride = (mode == .direct) ? .direct : .deep
        persistSelection()
        guard let key = aiCredentials.apiKey(for: aiTranslationSettings.provider) else {
            aiTranslationTask?.cancel()
            aiTranslationEpoch = UUID()
            aiTranslationState = .failed(AITranslationError.missingAPIKey.localizedDescription)
            return
        }
        launchAITranslation(base: base, track: track, mode: mode, apiKey: key, forceRefresh: forceRefresh)
    }

    func restoreOriginalTranslation() {
        aiTranslationEpoch = UUID()
        aiTranslationTask?.cancel()
        aiTranslationTask = nil
        activeAITranslation = nil
        aiTranslationState = .idle
        selection.aiTranslationOverride = .original
        persistSelection()
        rebuildDisplayedDocument()
    }

    func cancelAITranslation() {
        aiTranslationEpoch = UUID()
        aiTranslationTask?.cancel()
        aiTranslationTask = nil
        if let active = activeAITranslation {
            aiTranslationState = .applied(active)
        } else {
            aiTranslationState = .idle
        }
    }

    func clearAITranslationCache() async throws {
        try await aiTranslationEngine.clearCache()
    }

    func aiTranslationCacheByteCount() async -> Int64 {
        await aiTranslationEngine.cacheByteCount()
    }

    private func evaluateAutoAITranslation(for base: LyricsDocument, track: TrackIdentity) {
        aiTranslationEpoch = UUID()
        aiTranslationTask?.cancel()
        aiTranslationTask = nil

        guard !base.isInstrumental, !base.lines.isEmpty else {
            activeAITranslation = nil
            aiTranslationState = .idle
            rebuildDisplayedDocument()
            return
        }

        if let override = selection.aiTranslationOverride {
            switch override {
            case .original:
                activeAITranslation = nil
                aiTranslationState = .idle
                rebuildDisplayedDocument()
                return
            case .direct, .deep:
                let mode: AITranslationMode = (override == .direct) ? .direct : .deep
                guard let key = aiCredentials.apiKey(for: aiTranslationSettings.provider) else {
                    // Allow disk cache playback even if key was temporarily cleared; otherwise stay idle in auto evaluation.
                    Task { [weak self] in
                        guard let self else { return }
                        if let cached = await aiTranslationEngine.cachedOverlay(for: base, track: track, settings: aiTranslationSettings, mode: mode),
                           self.track?.spotifyID == track.spotifyID, self.baseDocument?.candidate.id == base.candidate.id {
                            self.activeAITranslation = cached
                            self.aiTranslationState = .applied(cached)
                            self.rebuildDisplayedDocument()
                        }
                    }
                    return
                }
                launchAITranslation(base: base, track: track, mode: mode, apiKey: key, forceRefresh: false)
                return
            }
        }

        switch aiTranslationSettings.policy {
        case .off:
            activeAITranslation = nil
            aiTranslationState = .idle
            rebuildDisplayedDocument()
            return
        case .whenMissing:
            if AITranslationLyricMapper.hasProviderTranslation(in: base, matching: aiTranslationSettings.targetLanguage) {
                activeAITranslation = nil
                aiTranslationState = .idle
                rebuildDisplayedDocument()
                return
            }
        case .alwaysReplace:
            break
        }

        let sourceLines = AITranslationLyricMapper.extract(from: base)
        guard !sourceLines.isEmpty else { return }
        if AITranslationLyricMapper.isPredominantlyTargetLanguage(lines: sourceLines, targetLanguage: aiTranslationSettings.targetLanguage) {
            activeAITranslation = nil
            aiTranslationState = .skippedSameLanguage
            rebuildDisplayedDocument()
            return
        }

        let targetMode = aiTranslationSettings.defaultMode
        guard let key = aiCredentials.apiKey(for: aiTranslationSettings.provider) else {
            activeAITranslation = nil
            aiTranslationState = .idle
            rebuildDisplayedDocument()
            return
        }
        launchAITranslation(base: base, track: track, mode: targetMode, apiKey: key, forceRefresh: false)
    }

    private func launchAITranslation(
        base: LyricsDocument,
        track: TrackIdentity,
        mode: AITranslationMode,
        apiKey: String,
        forceRefresh: Bool
    ) {
        guard canLoadLyrics else { return }
        aiTranslationTask?.cancel()
        aiTranslationEpoch = UUID()
        let ticket = aiTranslationEpoch
        let config = aiTranslationSettings.validated()
        aiTranslationState = .translating(mode)

        aiTranslationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let overlay = try await aiTranslationEngine.translate(
                    document: base,
                    track: track,
                    settings: config,
                    apiKey: apiKey,
                    mode: mode,
                    forceRefresh: forceRefresh
                )
                guard !Task.isCancelled,
                      self.aiTranslationEpoch == ticket,
                      self.track?.spotifyID == track.spotifyID,
                      self.baseDocument?.candidate.id == base.candidate.id
                else { return }
                self.activeAITranslation = overlay
                self.aiTranslationState = .applied(overlay)
                self.rebuildDisplayedDocument()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      self.aiTranslationEpoch == ticket,
                      self.track?.spotifyID == track.spotifyID
                else { return }
                self.aiTranslationState = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    func search(_ query: String) {
        cancelSearch()
        guard let track, foreground, settings.enabled else { return }
        let ticket = searchEpoch, config = settings
        let query = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        for source in activeSources {
            guard let provider = providers.first(where: { $0.source == source }) else { continue }
            searching.insert(source)
            searchTasks.append(Task { [weak self] in
                guard let self else { return }
                do {
                    let results = try await provider.search(track: track, query: query, settings: config)
                    guard searchEpoch == ticket, !Task.isCancelled else { return }
                    candidates[source] = results
                    enqueueProbes(for: Array(results.prefix(initialProbeCountPerSource)), ticket: ticket)
                } catch {
                    guard searchEpoch == ticket, !Task.isCancelled else { return }
                    searchErrors[source] = Self.safeError(error)
                }
                if searchEpoch == ticket {
                    searching.remove(source)
                }
            })
        }
    }

    func probeCandidateIfNeeded(_ candidate: LyricCandidate) {
        guard track != nil, foreground, settings.enabled else { return }
        if case .ready = candidateProbes[candidate.id] { return }
        if candidateProbes[candidate.id] == .unavailable || candidateProbes[candidate.id] == .probing { return }
        guard !queuedProbeIDs.contains(candidate.id), activeProbeTasks[candidate.id] == nil else { return }
        enqueueProbes(for: [candidate], ticket: searchEpoch)
    }

    private func enqueueProbes(for items: [LyricCandidate], ticket: UUID) {
        guard searchEpoch == ticket, !items.isEmpty else { return }
        for item in items {
            let id = item.id
            if case .ready = candidateProbes[id] { continue }
            if candidateProbes[id] == .unavailable || candidateProbes[id] == .probing { continue }
            if queuedProbeIDs.contains(id) || activeProbeTasks[id] != nil { continue }
            guard providers.contains(where: { $0.source == item.source }) else { continue }
            queuedProbeIDs.insert(id)
            probeQueue.append(item)
        }
        pumpProbeQueue(ticket: ticket)
    }

    private func pumpProbeQueue(ticket: UUID) {
        guard searchEpoch == ticket, let track, foreground else { return }
        let config = settings
        while activeProbeTasks.count < maxConcurrentProbes, !probeQueue.isEmpty {
            let candidate = probeQueue.removeFirst()
            let id = candidate.id
            queuedProbeIDs.remove(id)
            guard let provider = providers.first(where: { $0.source == candidate.source }) else { continue }
            candidateProbes[id] = .probing
            let task = Task { [weak self] in
                guard let self else { return }
                defer {
                    if self.searchEpoch == ticket {
                        self.activeProbeTasks.removeValue(forKey: id)
                        self.pumpProbeQueue(ticket: ticket)
                    }
                }
                do {
                    let payload = try await provider.lyrics(candidate: candidate, settings: config)
                    let parsed = try await Self.parse(payload, candidate: candidate, duration: track.duration)
                    guard self.searchEpoch == ticket, self.track?.spotifyID == track.spotifyID, !Task.isCancelled else { return }
                    self.probedPayloads[id] = (payload, parsed)
                    self.candidateProbes[id] = .ready(Self.features(for: parsed))
                } catch is CancellationError {
                    return
                } catch {
                    guard self.searchEpoch == ticket, !Task.isCancelled else { return }
                    self.candidateProbes[id] = .unavailable
                }
            }
            activeProbeTasks[id] = task
        }
    }

    private static func features(for document: LyricsDocument) -> CandidateLyricFeatures {
        let isInstrumental = document.isInstrumental
        let hasWordTiming = !isInstrumental && document.precision == .word && document.wordTimedLineRatio > 0
        let hasTranslation = !isInstrumental && document.translationCoverage > 0
        return CandidateLyricFeatures(
            hasWordTiming: hasWordTiming,
            hasTranslation: hasTranslation,
            isInstrumental: isInstrumental
        )
    }

    func cancelSearch() {
        searchEpoch = UUID()
        searchTasks.forEach { $0.cancel() }
        searchTasks = []
        activeProbeTasks.values.forEach { $0.cancel() }
        activeProbeTasks = [:]
        probeQueue = []
        queuedProbeIDs = []
        searching = []
        candidates = [:]
        candidateProbes = [:]
        probedPayloads = [:]
        searchErrors = [:]
        cancelPreview()
    }

    func cancelPreview() {
        previewEpoch = UUID(); previewTask?.cancel(); previewTask = nil
        preview = nil; previewPayload = nil; previewTrackID = nil; previewError = nil; isPreviewing = false
    }

    func preview(_ candidate: LyricCandidate) {
        cancelPreview()
        guard let track, foreground, let provider = providers.first(where: { $0.source == candidate.source }) else { return }
        if let cached = probedPayloads[candidate.id] {
            preview = cached.document
            previewPayload = cached.payload
            previewTrackID = track.spotifyID
            isPreviewing = false
            return
        }
        let ticket = previewEpoch, config = settings
        let searchTicket = searchEpoch
        isPreviewing = true
        previewTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if previewEpoch == ticket {
                    isPreviewing = false
                }
            }
            do {
                let payload = try await provider.lyrics(candidate: candidate, settings: config)
                let parsed = try await Self.parse(payload, candidate: candidate, duration: track.duration)
                guard previewEpoch == ticket, self.track?.spotifyID == track.spotifyID, !Task.isCancelled else { return }
                if self.searchEpoch == searchTicket {
                    self.probedPayloads[candidate.id] = (payload, parsed)
                    self.candidateProbes[candidate.id] = .ready(Self.features(for: parsed))
                }
                preview = parsed; previewPayload = payload; previewTrackID = track.spotifyID
            } catch {
                if previewEpoch == ticket, !Task.isCancelled {
                    previewError = Self.safeError(error)
                }
            }
        }
    }

    func applyPreview() {
        guard let track, track.spotifyID == previewTrackID, let preview, let payload = previewPayload, !isPreviewing else { return }
        cancelLoad()
        selection.candidate = preview.candidate
        persistSelection()
        install(payload, document: preview, track: track, settings: settings)
        cancelSearch()
    }

    func restoreAutomatic() {
        selection.candidate = nil; persistSelection(); cancelSearch(); reload(force: true)
    }

    func setOffset(_ value: Double) {
        guard value.isFinite else { return }
        selection.offset = max(-10, min(10, value)); persistSelection()
    }

    var globalDelay: Double { settings.validatedGlobalDelay }
    var effectiveOffset: Double { selection.offset + globalDelay }

    /// Timing-only changes must not reload lyrics, regenerate TTML or seek audio.
    func setGlobalDelay(_ value: Double) {
        guard value.isFinite else { return }
        var updated = settings
        updated.globalDelay = max(-10, min(10, value))
        guard updated != settings else { return }
        do { try settingsStore.save(updated); settings = updated }
        catch { cacheWarning = LyricsError.cache.localizedDescription }
    }

    private func persistSelection() {
        guard let track else { return }
        do { try cache.saveSelection(selection, for: track.spotifyID) }
        catch { cacheWarning = LyricsError.cache.localizedDescription }
    }

    var cachedByteCount: Int64? { cache.cachedByteCount }

    func clearCache() {
        cancelLoad()
        do { try cache.clearLyrics(); savedAt = nil }
        catch { cacheWarning = LyricsError.cache.localizedDescription }
    }

    func resetMatches() {
        cancelLoad(); cancelSearch()
        do { try cache.resetSelections(); selection.candidate = nil; reload(force: true) }
        catch { cacheWarning = LyricsError.cache.localizedDescription }
    }

    func credentialsChanged() {
        refreshAppleConfigurationState()
        apple?.invalidateDiscovery(); cancelSearch(); reload(force: true)
        onAppleCredentialsChanged?()
    }

    func testApple(account: Bool) async {
        guard let apple, !isTestingApple else { return }
        let generation = apple.credentials.generation
        isTestingApple = true
        defer { isTestingApple = false }
        do {
            if account {
                try await apple.probeAccount()
            } else {
                try await apple.probeCatalog()
            }
            guard generation == apple.credentials.generation else { return }
            appleStatus = NSLocalizedString(account ? "lyrics.apple.accountOK" : "lyrics.apple.catalogOK", comment: "")
        } catch {
            if generation == apple.credentials.generation {
                appleStatus = Self.safeError(error)
            }
        }
    }

    static func safeError(_ error: Error) -> String {
        (error as? LyricsError ?? .transport).localizedDescription
    }
}
