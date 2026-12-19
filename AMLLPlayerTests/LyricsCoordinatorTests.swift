@testable import AMLLPlayer
import XCTest

@MainActor
final class LyricsCoordinatorTests: XCTestCase {
    private let track = TrackIdentity(spotifyID: "a", title: "Title", artists: ["Artist"], duration: 10)
    private func store() -> LyricsSettingsStore {
        LyricsSettingsStore(defaults: UserDefaults(suiteName: "lyrics-tests-" + UUID().uuidString)!)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0 ..< 1000 {
            if condition() {
                return
            }; try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("Timed out waiting for coordinator")
    }

    func testGlobalDelayPersistsAcrossTracksWithoutReloadingOrChangingSongOffsets() async throws {
        let provider = TestLyricsProvider(.qq), cache = MemoryLyricsCache(), settings = store()
        let coordinator = LyricsCoordinator(providers: [provider], cache: cache, settingsStore: settings)
        XCTAssertEqual(coordinator.globalDelay, 0)
        coordinator.update(track: track)
        await waitUntil { !coordinator.isLoading }
        coordinator.setOffset(0.2)
        let document = coordinator.document, revision = coordinator.documentRevision, calls = provider.searchCalls
        coordinator.setGlobalDelay(0.6)
        XCTAssertEqual(coordinator.effectiveOffset, 0.8, accuracy: 0.0001)
        XCTAssertEqual(coordinator.document, document)
        XCTAssertEqual(coordinator.documentRevision, revision)
        XCTAssertEqual(provider.searchCalls, calls)
        XCTAssertEqual(settings.load().validatedGlobalDelay, 0.6)
        XCTAssertEqual(try cache.selection(for: track.spotifyID).offset, 0.2)
        coordinator.update(track: TrackIdentity(spotifyID: "netease:b", title: "Other", artists: [], duration: 30))
        XCTAssertEqual(coordinator.globalDelay, 0.6)
        XCTAssertEqual(coordinator.selection.offset, 0)
        coordinator.setOffset(-0.1)
        XCTAssertEqual(coordinator.effectiveOffset, 0.5, accuracy: 0.0001)
        coordinator.setGlobalDelay(0)
        XCTAssertEqual(coordinator.selection.offset, -0.1)
        XCTAssertEqual(settings.load().validatedGlobalDelay, 0)
        coordinator.setGlobalDelay(100)
        XCTAssertEqual(coordinator.globalDelay, 10)
        coordinator.setGlobalDelay(.nan)
        XCTAssertEqual(coordinator.globalDelay, 10)
    }

    func testOldLyricsSettingsDecodeWithoutA_GlobalDelay() throws {
        let data = try JSONEncoder().encode(LyricsSettings())
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old.removeValue(forKey: "globalDelay")
        let decoded = try JSONDecoder().decode(LyricsSettings.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(decoded.validatedGlobalDelay, 0)
        XCTAssertEqual(decoded.priority, LyricsSettings().priority)
        var invalid = decoded
        invalid.globalDelay = .infinity
        XCTAssertEqual(invalid.validated().validatedGlobalDelay, 0)
    }

    func testFailuresFallThroughInPriorityOrder() async {
        let apple = TestLyricsProvider(.apple), qq = TestLyricsProvider(.qq), netease = TestLyricsProvider(.netease)
        apple.failure = .credentials; qq.failure = .transport
        let coordinator = LyricsCoordinator(providers: [apple, qq, netease], cache: MemoryLyricsCache(), settingsStore: store())
        coordinator.update(track: track)
        await waitUntil { !coordinator.isLoading }
        XCTAssertEqual(coordinator.document?.candidate.source, .netease)
        XCTAssertEqual(coordinator.errors.count, 2); XCTAssertEqual(netease.searchCalls, 1)
    }

    func testLockScreenBackgroundAudioLoadsUncachedLyricsAndRejectsResultsAfterPlaybackStops() async {
        let provider = TestLyricsProvider(.qq)
        provider.suspended = true
        let coordinator = LyricsCoordinator(providers: [provider], cache: MemoryLyricsCache(), settingsStore: store())
        coordinator.setForeground(false)
        coordinator.update(track: track)
        XCTAssertEqual(provider.searchCalls, 0)

        coordinator.setBackgroundAudioLoading(true)
        await waitUntil { provider.waiters.count == 1 }
        coordinator.setBackgroundAudioLoading(false)
        provider.resume(0, text: "Stale")
        XCTAssertNil(coordinator.document)

        coordinator.setBackgroundAudioLoading(true)
        await waitUntil { provider.waiters.count == 2 }
        provider.resume(1, text: "Current")
        await waitUntil { !coordinator.isLoading }
        XCTAssertEqual(coordinator.document?.lines.first?.text, "Current")
    }

    func testSameSourcePrefersRealWordTimingOverFirstLineCandidate() async {
        let provider = QualityLyricsProvider()
        let coordinator = LyricsCoordinator(providers: [provider], cache: MemoryLyricsCache(), settingsStore: store())
        coordinator.update(track: track)
        await waitUntil { !coordinator.isLoading }
        XCTAssertEqual(coordinator.document?.candidate.sourceID, "word")
        XCTAssertEqual(coordinator.document?.precision, .word)
        XCTAssertEqual(provider.lyricCalls, ["line", "word"])
    }

    func testStaleCacheVisibleBeforeFailedRefreshAndOfflineReload() async throws {
        let provider = TestLyricsProvider(.qq), cache = MemoryLyricsCache(), settings = store()
        provider.failure = .transport
        let candidate = provider.candidate
        let payload = LyricsPayload(format: .lrc, original: "[00:01]Cached")
        try cache.save(LyricsCacheEntry(track: track, payload: payload, document: payload.parse(candidate: candidate, duration: 10), savedAt: Date(timeIntervalSinceNow: -40 * 86400)), settings: settings.load())
        let coordinator = LyricsCoordinator(providers: [provider], cache: cache, settingsStore: settings)
        coordinator.update(track: track)
        XCTAssertEqual(coordinator.document?.lines.first?.text, "Cached")
        await waitUntil { !coordinator.isLoading }
        XCTAssertEqual(coordinator.status, .stale); XCTAssertEqual(coordinator.document?.lines.first?.text, "Cached")
        coordinator.setForeground(false)
        coordinator.update(track: nil); coordinator.update(track: track)
        XCTAssertEqual(coordinator.document?.lines.first?.text, "Cached"); XCTAssertFalse(coordinator.isLoading)
    }

    func testLateTrackResponseCannotReplaceNewTrack() async {
        let provider = TestLyricsProvider(.qq); provider.suspended = true
        let coordinator = LyricsCoordinator(providers: [provider], cache: MemoryLyricsCache(), settingsStore: store())
        coordinator.update(track: track)
        await waitUntil { provider.waiters.count == 1 }
        coordinator.update(track: TrackIdentity(spotifyID: "b", title: "New", artists: [], duration: 10))
        await waitUntil { provider.waiters.count == 2 }
        provider.resume(1, text: "New lyrics")
        await waitUntil { coordinator.document != nil }
        provider.resume(0, text: "Old lyrics")
        await Task.yield()
        XCTAssertEqual(coordinator.document?.lines.first?.text, "New lyrics"); XCTAssertEqual(coordinator.track?.spotifyID, "b")
    }

    func testManualPreviewDoesNotMutateUntilApplyAndLocksAgainstRefresh() async throws {
        let provider = TestLyricsProvider(.qq), cache = MemoryLyricsCache()
        let coordinator = LyricsCoordinator(providers: [provider], cache: cache, settingsStore: store())
        coordinator.update(track: track)
        await waitUntil { !coordinator.isLoading }
        let before = coordinator.document
        var manual = provider.candidate; manual.sourceID = "manual"
        coordinator.preview(manual)
        await waitUntil { !coordinator.isPreviewing }
        XCTAssertEqual(coordinator.document, before)
        coordinator.applyPreview()
        XCTAssertEqual(coordinator.selection.candidate?.sourceID, "manual")
        XCTAssertEqual(try cache.selection(for: "a").candidate?.sourceID, "manual")
        let calls = provider.searchCalls
        coordinator.reload(force: true)
        await waitUntil { !coordinator.isLoading }
        XCTAssertEqual(provider.searchCalls, calls); XCTAssertEqual(coordinator.document?.candidate.sourceID, "manual")
        coordinator.restoreAutomatic()
        await waitUntil { !coordinator.isLoading }
        XCTAssertNil(coordinator.selection.candidate); XCTAssertGreaterThan(provider.searchCalls, calls)
    }

    func testRapidPreviewSelectionAndDismissDiscardLateResults() async {
        let provider = TestLyricsProvider(.qq), coordinator = LyricsCoordinator(providers: [], cache: MemoryLyricsCache(), settingsStore: store())
        coordinator.update(track: track)
        let active = LyricsCoordinator(providers: [provider], cache: MemoryLyricsCache(), settingsStore: store())
        active.update(track: track)
        await waitUntil { !active.isLoading }
        provider.suspended = true
        active.preview(provider.candidate)
        await waitUntil { provider.waiters.count == 1 }
        var second = provider.candidate; second.sourceID = "second"
        active.preview(second)
        await waitUntil { provider.waiters.count == 2 }
        provider.resume(1, text: "second")
        await waitUntil { !active.isPreviewing }
        provider.resume(0, text: "first")
        await Task.yield()
        XCTAssertEqual(active.preview?.candidate.sourceID, "second")
        active.cancelSearch(); active.applyPreview()
        XCTAssertNil(active.selection.candidate)
    }

    func testApplyingManualResultInvalidatesInFlightAutomaticResult() async {
        let provider = TestLyricsProvider(.qq); provider.suspended = true
        let coordinator = LyricsCoordinator(providers: [provider], cache: MemoryLyricsCache(), settingsStore: store())
        coordinator.update(track: track)
        await waitUntil { provider.waiters.count == 1 }
        var manual = provider.candidate; manual.sourceID = "manual"
        coordinator.preview(manual)
        await waitUntil { provider.waiters.count == 2 }
        provider.resume(1, text: "Manual")
        await waitUntil { !coordinator.isPreviewing }
        coordinator.applyPreview()
        provider.resume(0, text: "Late auto")
        await Task.yield()
        XCTAssertEqual(coordinator.document?.lines.first?.text, "Manual")
        XCTAssertEqual(coordinator.selection.candidate?.sourceID, "manual")
    }

    func testOldSearchCannotPublishAfterQueryChanges() async {
        let provider = TestLyricsProvider(.qq)
        let coordinator = LyricsCoordinator(providers: [provider], cache: MemoryLyricsCache(), settingsStore: store())
        coordinator.update(track: track); await waitUntil { !coordinator.isLoading }
        provider.searchSuspended = true
        coordinator.search("old"); await waitUntil { provider.searchWaiters.count == 1 }
        coordinator.search("new"); await waitUntil { provider.searchWaiters.count == 2 }
        provider.resumeSearch(1, title: "New")
        await waitUntil { coordinator.searching.isEmpty }
        provider.resumeSearch(0, title: "Old")
        await Task.yield()
        XCTAssertEqual(coordinator.candidates[.qq]?.first?.title, "New")
    }

    func testManualLockSurvivesClearAndOffsetsPersistWithoutCaching() async throws {
        let cache = MemoryLyricsCache(), settings = store(), provider = TestLyricsProvider(.qq)
        let coordinator = LyricsCoordinator(providers: [provider], cache: cache, settingsStore: settings)
        coordinator.update(track: track); await waitUntil { !coordinator.isLoading }
        coordinator.preview(provider.candidate); await waitUntil { !coordinator.isPreviewing }; coordinator.applyPreview()
        coordinator.setOffset(11); XCTAssertEqual(coordinator.selection.offset, 10)
        coordinator.clearCache()
        XCTAssertTrue(cache.entries.isEmpty); XCTAssertNotNil(try cache.selection(for: "a").candidate)
        var config = coordinator.settings; config.cacheEnabled = false
        coordinator.updateSettings(config); await waitUntil { !coordinator.isLoading }
        XCTAssertTrue(cache.entries.isEmpty)
        coordinator.setOffset(-11); XCTAssertEqual(try cache.selection(for: "a").offset, -10)
        coordinator.resetMatches(); await waitUntil { !coordinator.isLoading }
        XCTAssertNil(try cache.selection(for: "a").candidate); XCTAssertEqual(try cache.selection(for: "a").offset, -10)
    }

    func testCacheFailureDoesNotPreventCurrentLyrics() async {
        let coordinator = LyricsCoordinator(providers: [TestLyricsProvider(.qq)], cache: FailingLyricsCache(), settingsStore: store())
        coordinator.update(track: track); await waitUntil { !coordinator.isLoading }
        XCTAssertNotNil(coordinator.document); XCTAssertNotNil(coordinator.cacheWarning)
    }

    func testFreshnessZeroMeansNeverExpire() throws {
        let candidate = TestLyricsProvider(.qq).candidate, payload = LyricsPayload(format: .lrc, original: "[00:01]x")
        let entry = try LyricsCacheEntry(track: track, payload: payload, document: payload.parse(candidate: candidate, duration: 10), savedAt: .distantPast)
        XCTAssertTrue(entry.isFresh(days: 0)); XCTAssertFalse(entry.isFresh(days: 30))
    }

    func testSettingsValidationAndPersistence() throws {
        let settings = store()
        var value = LyricsSettings(); value.priority = [.qq, .qq]; value.storefront = "../us"; value.language = ""; value.refreshDays = -1
        try settings.save(value)
        let restored = settings.load()
        XCTAssertEqual(restored.priority, [.qq, .apple, .netease]); XCTAssertEqual(restored.storefront, "us")
        XCTAssertEqual(restored.language, "zh-Hans-CN"); XCTAssertEqual(restored.refreshDays, 0)
    }

    func testUnconfiguredAppleLyricsIsSkippedInSearchAndAutoLoadUntilMediaTokenSaved() async throws {
        let manual = CoordinatorMemoryStore()
        let media = CoordinatorMemoryStore()
        let automatic = CoordinatorMemoryStore()
        let credentials = AppleLyricsCredentials(manual: manual, media: media, automatic: automatic)
        let http = CoordinatorCountingHTTP()
        let apple = AppleLyricsProvider(http: http, credentials: credentials)
        let qq = TestLyricsProvider(.qq)
        let coordinator = LyricsCoordinator(providers: [apple, qq], cache: MemoryLyricsCache(), settingsStore: store(), apple: apple)

        XCTAssertFalse(coordinator.isAppleLyricsConfigured)
        XCTAssertEqual(coordinator.activeSources, [.qq, .netease])

        coordinator.update(track: track)
        await waitUntil { !coordinator.isLoading }
        XCTAssertEqual(http.requestCount, 0)
        XCTAssertEqual(qq.searchCalls, 1)
        XCTAssertEqual(coordinator.document?.candidate.source, .qq)

        coordinator.search("test")
        await waitUntil { coordinator.searching.isEmpty }
        XCTAssertEqual(http.requestCount, 0)
        XCTAssertNil(coordinator.candidates[.apple])
        XCTAssertNil(coordinator.searchErrors[.apple])

        try credentials.saveMedia("fixture-media-user-token")
        coordinator.credentialsChanged()
        XCTAssertTrue(coordinator.isAppleLyricsConfigured)
        XCTAssertEqual(coordinator.activeSources, [.apple, .qq, .netease])
    }

    func testSearchProbesWordTimingAndTranslationAndPreviewReusesCachedPayload() async throws {
        let provider = ProbingLyricsProvider()
        let coordinator = LyricsCoordinator(providers: [provider], cache: MemoryLyricsCache(), settingsStore: store())
        coordinator.update(track: track)
        await waitUntil { !coordinator.isLoading }
        provider.lyricCalls = []

        coordinator.search("query")
        await waitUntil {
            coordinator.searching.isEmpty &&
                (0 ..< 6).allSatisfy { index in
                    if case .ready = coordinator.candidateProbes["qq:item-\(index)"] { return true }
                    return false
                }
        }

        XCTAssertEqual(
            coordinator.candidateProbes["qq:item-0"],
            .ready(.init(hasWordTiming: true, hasTranslation: true, isInstrumental: false))
        )
        XCTAssertEqual(
            coordinator.candidateProbes["qq:item-1"],
            .ready(.init(hasWordTiming: false, hasTranslation: false, isInstrumental: false))
        )
        XCTAssertEqual(
            coordinator.candidateProbes["qq:item-2"],
            .ready(.init(hasWordTiming: false, hasTranslation: false, isInstrumental: true))
        )
        XCTAssertNil(coordinator.candidateProbes["qq:item-7"])

        let cachedCandidate = try XCTUnwrap(coordinator.candidates[.qq]?.first)
        let callsBeforePreview = provider.lyricCalls.count
        coordinator.preview(cachedCandidate)
        XCTAssertFalse(coordinator.isPreviewing)
        XCTAssertEqual(coordinator.preview?.candidate.id, cachedCandidate.id)
        XCTAssertEqual(provider.lyricCalls.count, callsBeforePreview)

        let laterCandidate = try XCTUnwrap(coordinator.candidates[.qq]?[7])
        coordinator.probeCandidateIfNeeded(laterCandidate)
        await waitUntil {
            if case .ready = coordinator.candidateProbes[laterCandidate.id] { return true }
            return false
        }
        XCTAssertEqual(
            coordinator.candidateProbes[laterCandidate.id],
            .ready(.init(hasWordTiming: false, hasTranslation: false, isInstrumental: false))
        )
    }
}

@MainActor
private final class TestLyricsProvider: LyricsProvider {
    let source: LyricsSource
    var failure: LyricsError?
    var suspended = false
    var searchSuspended = false
    var searchCalls = 0
    var waiters: [CheckedContinuation<LyricsPayload, Error>?] = []
    var searchWaiters: [CheckedContinuation<[LyricCandidate], Never>?] = []
    var candidate: LyricCandidate {
        LyricCandidate(source: source, sourceID: "1", title: "Title", artists: ["Artist"], score: 99)
    }

    init(_ source: LyricsSource) {
        self.source = source
    }

    func search(track _: TrackIdentity, query _: String, settings _: LyricsSettings) async throws -> [LyricCandidate] {
        searchCalls += 1; if let failure {
            throw failure
        }
        if searchSuspended {
            return await withCheckedContinuation { searchWaiters.append($0) }
        }
        return [candidate]
    }

    func lyrics(candidate: LyricCandidate, settings _: LyricsSettings) async throws -> LyricsPayload {
        if let failure {
            throw failure
        }
        if suspended {
            return try await withCheckedThrowingContinuation { waiters.append($0) }
        }
        return LyricsPayload(format: .lrc, original: "[00:01]" + candidate.title)
    }

    func resume(_ index: Int, text: String) {
        waiters[index]?.resume(returning: LyricsPayload(format: .lrc, original: "[00:01]" + text)); waiters[index] = nil
    }

    func resumeSearch(_ index: Int, title: String) {
        var result = candidate; result.title = title
        searchWaiters[index]?.resume(returning: [result]); searchWaiters[index] = nil
    }
}

@MainActor
private final class QualityLyricsProvider: LyricsProvider {
    let source = LyricsSource.qq
    var lyricCalls: [String] = []

    func search(track _: TrackIdentity, query _: String, settings _: LyricsSettings) async throws -> [LyricCandidate] {
        [
            LyricCandidate(source: .qq, sourceID: "line", title: "Title", artists: ["Artist"], score: 100),
            LyricCandidate(source: .qq, sourceID: "word", title: "Title", artists: ["Artist"], score: 80),
        ]
    }

    func lyrics(candidate: LyricCandidate, settings _: LyricsSettings) async throws -> LyricsAssetBundle {
        lyricCalls.append(candidate.sourceID)
        if candidate.sourceID == "word" {
            return LyricsAssetBundle(primary: LyricsAsset(format: .yrc, text: "[1000,1000](1000,1000,0)Word"))
        }
        return LyricsAssetBundle(format: .lrc, original: "[00:01]Line")
    }
}

@MainActor
private final class FailingLyricsCache: LyricsCacheProviding {
    func read(track _: TrackIdentity, source _: LyricsSource, settings _: LyricsSettings) throws -> LyricsCacheEntry? {
        throw LyricsError.cache
    }

    func save(_: LyricsCacheEntry, settings _: LyricsSettings) throws {
        throw LyricsError.cache
    }

    func selection(for _: String) throws -> LyricsSelection {
        throw LyricsError.cache
    }

    func savedSelections() throws -> [String: LyricsSelection] { throw LyricsError.cache }

    func saveSelection(_: LyricsSelection, for _: String) throws {
        throw LyricsError.cache
    }

    func clearLyrics() throws {
        throw LyricsError.cache
    }

    func resetSelections() throws {
        throw LyricsError.cache
    }
}

private final class CoordinatorMemoryStore: SpotifySessionDataStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?

    func load() throws -> Data? { lock.withLock { data } }
    func save(_ data: Data) throws { lock.withLock { self.data = data } }
    func remove() throws { lock.withLock { data = nil } }
}

private final class CoordinatorCountingHTTP: LyricsHTTPProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var requestCount: Int { lock.withLock { count } }

    func data(for _: URLRequest) async throws -> Data {
        lock.withLock { count += 1 }
        throw LyricsError.transport
    }
}

@MainActor
private final class ProbingLyricsProvider: LyricsProvider {
    let source = LyricsSource.qq
    var lyricCalls: [String] = []

    func search(track _: TrackIdentity, query _: String, settings _: LyricsSettings) async throws -> [LyricCandidate] {
        (0 ..< 8).map { index in
            LyricCandidate(source: .qq, sourceID: "item-\(index)", title: "Song \(index)", artists: ["Artist"], score: 100 - index * 5)
        }
    }

    func lyrics(candidate: LyricCandidate, settings _: LyricsSettings) async throws -> LyricsAssetBundle {
        lyricCalls.append(candidate.sourceID)
        switch candidate.sourceID {
        case "item-0":
            return LyricsAssetBundle(
                primary: LyricsAsset(format: .yrc, text: "[1000,1000](1000,1000,0)Word"),
                translationAssets: [LyricsAsset(format: .lrc, text: "[00:01]翻译")]
            )
        case "item-2":
            return LyricsAssetBundle(
                primary: LyricsAsset(format: .lrc, text: ""),
                isInstrumental: true
            )
        default:
            return LyricsAssetBundle(format: .lrc, original: "[00:01]Line")
        }
    }
}
