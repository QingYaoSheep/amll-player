@testable import AMLLPlayer
import XCTest

@MainActor
final class AITranslationClientAndEngineTests: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ai-trans-test-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        tempDirs.append(url)
        return url
    }

    private func makeDocument(lines: [(String, String)] = [("Hello world", "你好世界"), ("Fly high", "飞向高空"), ("Keep going", "")]) -> LyricsDocument {
        let candidate = LyricCandidate(source: .qq, sourceID: "c1", title: "Hello", artists: ["Tester"], album: "Test Album")
        let lyricLines = lines.enumerated().map { index, pair in
            LyricLine(
                id: "line-\(index)",
                text: pair.0,
                start: Double(index) * 3.0 + 1.0,
                end: Double(index) * 3.0 + 3.5,
                words: [LyricWord(text: pair.0, start: Double(index) * 3.0 + 1.0, end: Double(index) * 3.0 + 3.5)],
                translation: pair.1,
                precision: .word
            )
        }
        return LyricsDocument(candidate: candidate, lines: lyricLines, language: "en", selectionReason: "test")
    }

    func testDeepSeekDirectAndDeepResponsesAndToolsSearchFallback() async throws {
        let http = MockAITranslationHTTP()
        http.enqueue { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/v1/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ds-key")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
            XCTAssertEqual((body["thinking"] as? [String: String])?["type"], "disabled")
            return (200, Data(#"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":0,\"t\":\"你好世界\"}]}"}}]}"#.utf8))
        }

        let client = AITranslationClient(http: http)
        var settings = AITranslationSettings()
        settings.provider = .deepseek
        let direct = try await client.complete(
            systemPrompt: "sys",
            userPrompt: "usr",
            settings: settings,
            apiKey: "ds-key",
            mode: .direct
        )
        XCTAssertFalse(direct.usedWebSearch)
        XCTAssertTrue(direct.rawText.contains("你好世界"))

        // Deep mode primary /v1/responses fails 404 -> falls back to /v1/tools/search + /v1/chat/completions
        http.enqueue { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/v1/responses")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
            let tools = try XCTUnwrap(body["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.first?["type"] as? String, "web_search")
            return (404, Data(#"{"error":{"message":"Endpoint unsupported"}}"#.utf8))
        }
        http.enqueue { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/v1/tools/search")
            return (200, Data(#"{"results":[{"title":"Album Story","content":"Concept about hope"}]}"#.utf8))
        }
        http.enqueue { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/v1/chat/completions")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
            XCTAssertEqual((body["thinking"] as? [String: String])?["type"], "enabled")
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            let userContent = messages.last?["content"] as? String ?? ""
            XCTAssertTrue(userContent.contains("Concept about hope"))
            return (200, Data(#"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":0,\"t\":\"怀抱希望的你好\"}]}"}}]}"#.utf8))
        }

        let deep = try await client.complete(
            systemPrompt: "sys",
            userPrompt: "usr",
            settings: settings,
            apiKey: "ds-key",
            mode: .deep,
            searchQueryHint: "Hello Tester Album"
        )
        XCTAssertTrue(deep.usedWebSearch)
        XCTAssertTrue(deep.rawText.contains("怀抱希望的你好"))
    }

    func testGeminiClaudeOpenAIAndOpenRouterPayloads() async throws {
        let http = MockAITranslationHTTP()
        let client = AITranslationClient(http: http)

        // Gemini deep: must pass google_search tool and MUST NOT pass responseMimeType / responseSchema
        http.enqueue { request in
            XCTAssertTrue(request.url?.absoluteString.contains("/models/gemini-4-neon:generateContent") == true)
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "gem-key")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
            let tools = try XCTUnwrap(body["tools"] as? [[String: Any]])
            XCTAssertNotNil(tools.first?["google_search"])
            let genConfig = try XCTUnwrap(body["generationConfig"] as? [String: Any])
            XCTAssertNil(genConfig["responseMimeType"])
            XCTAssertNil(genConfig["responseSchema"])
            return (200, Data(#"{"candidates":[{"content":{"parts":[{"text":"{\"translations\":[{\"i\":0,\"t\":\"吉米尼译\"}]}"}]},"groundingMetadata":{}}]}"#.utf8))
        }
        var geminiSettings = AITranslationSettings()
        geminiSettings.provider = .gemini
        geminiSettings.setDeepModel("gemini-4-neon", for: .gemini)
        let geminiResult = try await client.complete(systemPrompt: "s", userPrompt: "u", settings: geminiSettings, apiKey: "gem-key", mode: .deep)
        XCTAssertTrue(geminiResult.usedWebSearch)

        // Claude deep: web_search_20250305 + anthropic-version
        http.enqueue { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "cld-key")
            XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
            let tools = try XCTUnwrap(body["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.first?["type"] as? String, "web_search_20250305")
            return (200, Data(#"{"content":[{"type":"text","text":"{\"translations\":[{\"i\":0,\"t\":\"克劳德译\"}]}"}]}"#.utf8))
        }
        var claudeSettings = AITranslationSettings()
        claudeSettings.provider = .claude
        let claudeResult = try await client.complete(systemPrompt: "s", userPrompt: "u", settings: claudeSettings, apiKey: "cld-key", mode: .deep)
        XCTAssertTrue(claudeResult.usedWebSearch)

        // OpenRouter deep: plugins: [{"id": "web"}]
        http.enqueue { request in
            XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
            let plugins = try XCTUnwrap(body["plugins"] as? [[String: Any]])
            XCTAssertEqual(plugins.first?["id"] as? String, "web")
            return (200, Data(#"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":0,\"t\":\"路由译\"}]}"}}]}"#.utf8))
        }
        var orSettings = AITranslationSettings()
        orSettings.provider = .openrouter
        let orResult = try await client.complete(systemPrompt: "s", userPrompt: "u", settings: orSettings, apiKey: "or-key", mode: .deep)
        XCTAssertTrue(orResult.usedWebSearch)
    }

    func testEngineRecoveryAndSeparateModeCachesAndPromptInvalidation() async throws {
        let http = MockAITranslationHTTP()
        let cacheDir = try makeTempDir()
        let engine = LyricsAITranslationEngine(client: AITranslationClient(http: http), cacheDirectory: cacheDir)
        let doc = makeDocument(lines: [
            ("Line zero", ""), ("Line one", ""), ("Line two", ""), ("Line three", ""), ("Line four", ""),
        ])
        var settings = AITranslationSettings()
        settings.provider = .openai

        // Pass 1 omits index 4 (20% <= 25%) -> triggers one recovery pass for index 4 only
        http.enqueue { _ in
            (200, Data(#"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":0,\"t\":\"零\"},{\"i\":1,\"t\":\"一\"},{\"i\":2,\"t\":\"二\"},{\"i\":3,\"t\":\"三\"}]}"}}]}"#.utf8))
        }
        http.enqueue { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            XCTAssertTrue((messages.last?["content"] as? String ?? "").contains("4: Line four"))
            return (200, Data(#"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":4,\"t\":\"四\"}]}"}}]}"#.utf8))
        }

        let first = try await engine.translate(document: doc, track: nil, settings: settings, apiKey: "oa-key", mode: .direct)
        XCTAssertFalse(first.fromCache)
        XCTAssertEqual(first.translations, [0: "零", 1: "一", 2: "二", 3: "三", 4: "四"])

        // Same mode hits disk cache without HTTP calls
        let second = try await engine.translate(document: doc, track: nil, settings: settings, apiKey: "oa-key", mode: .direct)
        XCTAssertTrue(second.fromCache)
        XCTAssertEqual(http.callCount, 2)

        // Deep mode uses a separate cache key and calls API cleanly
        http.enqueue { _ in
            (200, Data(#"{"output_text":"{\"translations\":[{\"i\":0,\"t\":\"深度零\"},{\"i\":1,\"t\":\"深度一\"},{\"i\":2,\"t\":\"深度二\"},{\"i\":3,\"t\":\"深度三\"},{\"i\":4,\"t\":\"深度四\"}]}"}"#.utf8))
        }
        let deep = try await engine.translate(document: doc, track: nil, settings: settings, apiKey: "oa-key", mode: .deep)
        XCTAssertFalse(deep.fromCache)
        XCTAssertEqual(deep.translations[0], "深度零")

        // Changing prompt invalidates direct cache
        settings.customDirectPrompt = "Custom prompt for {targetLanguage}"
        http.enqueue { _ in
            (200, Data(#"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":0,\"t\":\"新提示零\"},{\"i\":1,\"t\":\"一\"},{\"i\":2,\"t\":\"二\"},{\"i\":3,\"t\":\"三\"},{\"i\":4,\"t\":\"四\"}]}"}}]}"#.utf8))
        }
        let invalidated = try await engine.translate(document: doc, track: nil, settings: settings, apiKey: "oa-key", mode: .direct)
        XCTAssertFalse(invalidated.fromCache)
        XCTAssertEqual(invalidated.translations[0], "新提示零")
    }

    func testCoordinatorPoliciesManualOverrideAndRestoreOriginalTranslation() async throws {
        let suite = "ai-coord-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let lyricsStore = LyricsSettingsStore(defaults: defaults)
        let aiStore = AITranslationSettingsStore(defaults: defaults)
        var initialAI = AITranslationSettings()
        initialAI.provider = .openai
        initialAI.policy = .whenMissing
        try aiStore.save(initialAI)

        let memoryKeys = InMemoryKeyMap()
        let credentials = AITranslationCredentials(storeFactory: { memoryKeys.store(for: $0) })
        try credentials.save("test-key", for: .openai)

        let http = MockAITranslationHTTP()
        let cacheDir = try makeTempDir()
        let engine = LyricsAITranslationEngine(client: AITranslationClient(http: http), cacheDirectory: cacheDir)
        let provider = MockTranslationLyricsProvider()

        let coordinator = LyricsCoordinator(
            providers: [provider],
            cache: MemoryLyricsCache(),
            settingsStore: lyricsStore,
            aiTranslationSettingsStore: aiStore,
            aiCredentials: credentials,
            aiTranslationEngine: engine
        )

        // 1. Track WITH provider translation -> `.whenMissing` does NOT auto translate
        provider.nextOriginal = "[00:01]Hello world\n[00:05]Second line"
        provider.nextTranslation = "[00:01]原本的翻译\n[00:05]第二句原译"
        let trackWithTrans = TrackIdentity(spotifyID: "track-with-trans", title: "Hello", artists: ["A"], duration: 20)
        coordinator.update(track: trackWithTrans)
        await waitUntil { !coordinator.isLoading && coordinator.document != nil }
        XCTAssertEqual(http.callCount, 0)
        XCTAssertFalse(coordinator.isAITranslationActive)
        XCTAssertEqual(coordinator.document?.lines.first?.translation, "原本的翻译")

        // 2. Manual deep translate replaces existing translation while keeping ability to restore original
        http.enqueue { _ in
            (200, Data(#"{"output_text":"{\"translations\":[{\"i\":0,\"t\":\"AI深度第一行\"},{\"i\":1,\"t\":\"AI深度第二行\"}]}"}"#.utf8))
        }
        coordinator.translateCurrentLyrics(mode: .deep)
        await waitUntil { coordinator.isAITranslationActive }
        XCTAssertEqual(coordinator.document?.lines[0].translation, "AI深度第一行")
        XCTAssertEqual(coordinator.document?.lines[1].translation, "AI深度第二行")

        // Restore original translation losslessly
        coordinator.restoreOriginalTranslation()
        XCTAssertFalse(coordinator.isAITranslationActive)
        XCTAssertEqual(coordinator.document?.lines[0].translation, "原本的翻译")
        XCTAssertEqual(coordinator.document?.lines[1].translation, "第二句原译")

        // 3. Track WITHOUT provider translation -> `.whenMissing` auto-translates
        http.enqueue { _ in
            (200, Data(#"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":0,\"t\":\"自动补全译文\"}]}"}}]}"#.utf8))
        }
        provider.nextOriginal = "[00:02]Untranslated English lyric"
        provider.nextTranslation = ""
        let trackMissing = TrackIdentity(spotifyID: "track-missing-trans", title: "Missing", artists: ["B"], duration: 20)
        coordinator.update(track: trackMissing)
        await waitUntil { coordinator.isAITranslationActive }
        XCTAssertEqual(coordinator.document?.lines.first?.translation, "自动补全译文")
    }

    func testIntentionalBlankAdlibLineDoesNotTriggerRecoveryAndWhenMissingChecksTargetLanguage() async throws {
        let http = MockAITranslationHTTP()
        let cacheDir = try makeTempDir()
        let engine = LyricsAITranslationEngine(client: AITranslationClient(http: http), cacheDirectory: cacheDir)
        let doc = makeDocument(lines: [
            ("It's true, it's true", ""),
            ("Yeah Yeah Yeah", "旧语气词译文"),
        ])
        var settings = AITranslationSettings()
        settings.provider = .openai
        http.enqueue { _ in
            (200, Data(#"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":0,\"t\":\"这是真的\"},{\"i\":1,\"t\":\"\"}]}"}}]}"#.utf8))
        }
        let overlay = try await engine.translate(document: doc, track: nil, settings: settings, apiKey: "oa-key", mode: .direct)
        XCTAssertEqual(http.callCount, 1)
        XCTAssertEqual(overlay.translations, [0: "这是真的", 1: ""])
        let applied = AITranslationLyricMapper.apply(overlay.translations, to: doc)
        XCTAssertEqual(applied.lines[0].translation, "这是真的")
        XCTAssertEqual(applied.lines[1].translation, "")

        // Coordinator `.whenMissing` + `.simplifiedChinese` triggers when source only has Traditional Chinese or English translations
        let suite = "ai-coord-lang-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let aiStore = AITranslationSettingsStore(defaults: defaults)
        var aiConfig = AITranslationSettings()
        aiConfig.provider = .openai
        aiConfig.policy = .whenMissing
        aiConfig.targetLanguage = .simplifiedChinese
        try aiStore.save(aiConfig)

        let memoryKeys = InMemoryKeyMap()
        let credentials = AITranslationCredentials(storeFactory: { memoryKeys.store(for: $0) })
        try credentials.save("oa-key", for: .openai)

        let provider = MockTranslationLyricsProvider()
        let coordinator = LyricsCoordinator(
            providers: [provider],
            cache: MemoryLyricsCache(),
            settingsStore: LyricsSettingsStore(defaults: defaults),
            aiTranslationSettingsStore: aiStore,
            aiCredentials: credentials,
            aiTranslationEngine: engine
        )

        // Traditional Chinese translation triggers Simplified AI translation
        http.enqueue { _ in
            (200, Data(#"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":0,\"t\":\"这是一个关于梦想与自由的故事\"}]}"}}]}"#.utf8))
        }
        provider.nextOriginal = "[00:01]This is a story about dreams and freedom"
        provider.nextTranslation = "[00:01]這是一個關於夢想與自由的故事"
        coordinator.update(track: TrackIdentity(spotifyID: "trad-track", title: "Dreams", artists: ["A"], duration: 20))
        await waitUntil { coordinator.isAITranslationActive }
        XCTAssertEqual(coordinator.document?.lines.first?.translation, "这是一个关于梦想与自由的故事")

        // Foreign (English) translation also triggers Simplified AI translation
        http.enqueue { _ in
            (200, Data(#"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":0,\"t\":\"今晚让我们一起奔跑\"}]}"}}]}"#.utf8))
        }
        provider.nextOriginal = "[00:01]今夜僕らは走り出す"
        provider.nextTranslation = "[00:01]Tonight we start running together"
        coordinator.update(track: TrackIdentity(spotifyID: "en-trans-track", title: "Run", artists: ["B"], duration: 20))
        await waitUntil { coordinator.isAITranslationActive }
        XCTAssertEqual(coordinator.document?.lines.first?.translation, "今晚让我们一起奔跑")

        // Simplified Chinese translation does NOT trigger AI translation
        let callsBefore = http.callCount
        provider.nextOriginal = "[00:01]Let's keep moving forward"
        provider.nextTranslation = "[00:01]让我们继续向前迈进"
        coordinator.update(track: TrackIdentity(spotifyID: "hans-track", title: "Move", artists: ["C"], duration: 20))
        await waitUntil { !coordinator.isLoading && coordinator.document?.lines.first?.translation == "让我们继续向前迈进" }
        XCTAssertEqual(http.callCount, callsBefore)
        XCTAssertFalse(coordinator.isAITranslationActive)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0 ..< 1000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("Timed out waiting for condition")
    }
}

private final class MockAITranslationHTTP: AITranslationHTTPProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var handlers: [@Sendable (URLRequest) throws -> (Int, Data)] = []
    private(set) var callCount = 0

    func enqueue(_ handler: @escaping @Sendable (URLRequest) throws -> (Int, Data)) {
        lock.withLock {
            handlers.append(handler)
        }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let handler: (@Sendable (URLRequest) throws -> (Int, Data))? = lock.withLock {
            callCount += 1
            return handlers.isEmpty ? nil : handlers.removeFirst()
        }
        guard let handler else {
            throw AITranslationError.network("Unexpected extra HTTP call")
        }
        let (status, data) = try handler(request)
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.com")!,
            statusCode: status,
            httpVersion: nil,
            headerFields: nil
        )!
        return (data, response)
    }
}

private final class InMemoryKeyStore: SpotifySessionDataStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?

    func load() throws -> Data? { lock.withLock { data } }
    func save(_ value: Data) throws { lock.withLock { data = value } }
    func remove() throws { lock.withLock { data = nil } }
}

private final class InMemoryKeyMap: @unchecked Sendable {
    private let lock = NSLock()
    private var stores: [AITranslationProvider: InMemoryKeyStore] = [:]

    func store(for provider: AITranslationProvider) -> InMemoryKeyStore {
        lock.withLock {
            if let existing = stores[provider] { return existing }
            let created = InMemoryKeyStore()
            stores[provider] = created
            return created
        }
    }
}

@MainActor
private final class MockTranslationLyricsProvider: LyricsProvider {
    let source = LyricsSource.qq
    var nextOriginal = "[00:01]Line"
    var nextTranslation = ""

    func search(track: TrackIdentity, query _: String, settings _: LyricsSettings) async throws -> [LyricCandidate] {
        [LyricCandidate(source: .qq, sourceID: track.spotifyID, title: track.title, artists: track.artists, score: 98)]
    }

    func lyrics(candidate _: LyricCandidate, settings _: LyricsSettings) async throws -> LyricsAssetBundle {
        LyricsAssetBundle(format: .lrc, original: nextOriginal, translation: nextTranslation)
    }
}
