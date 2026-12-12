import Foundation

enum AITranslationError: Error, LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case invalidAPIKeyFormat
    case invalidBaseURL
    case missingModel
    case unauthorized
    case rateLimited
    case modelNotFound(String)
    case http(Int, String?)
    case network(String)
    case emptyResponse
    case malformedResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            String(localized: "aiTranslation.error.missingKey")
        case .invalidAPIKeyFormat:
            String(localized: "aiTranslation.error.invalidKey")
        case .invalidBaseURL:
            String(localized: "aiTranslation.error.invalidURL")
        case .missingModel:
            String(localized: "aiTranslation.error.missingModel")
        case .unauthorized:
            String(localized: "aiTranslation.error.unauthorized")
        case .rateLimited:
            String(localized: "aiTranslation.error.rateLimited")
        case let .modelNotFound(model):
            String(format: String(localized: "aiTranslation.error.modelNotFound"), model)
        case let .http(code, detail):
            if let detail, !detail.isEmpty {
                "HTTP \(code): \(detail)"
            } else {
                "HTTP \(code)"
            }
        case let .network(detail):
            detail
        case .emptyResponse:
            String(localized: "aiTranslation.error.emptyResponse")
        case .malformedResponse:
            String(localized: "aiTranslation.error.malformedResponse")
        }
    }
}

protocol AITranslationHTTPProviding: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

private final class AITranslationNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Never forward Authorization / API-Key headers across HTTP redirects.
        completionHandler(nil)
    }
}

actor AITranslationHTTP: AITranslationHTTPProviding {
    private let session: URLSession
    private let delegate = AITranslationNoRedirectDelegate()

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 120
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        session = URLSession(configuration: config)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, Self.isPermittedEndpoint(url) else {
            throw AITranslationError.invalidBaseURL
        }
        do {
            let (data, response) = try await session.data(for: request, delegate: delegate)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw AITranslationError.network(String(localized: "aiTranslation.error.transport"))
            }
            guard data.count <= 8_000_000 else {
                throw AITranslationError.malformedResponse
            }
            return (data, httpResponse)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AITranslationError {
            throw error
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            throw AITranslationError.network(error.localizedDescription)
        }
    }

    static func isPermittedEndpoint(_ url: URL) -> Bool {
        guard url.user == nil, url.password == nil, let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        switch url.scheme?.lowercased() {
        case "https":
            return true
        case "http":
            return host == "localhost" || host == "127.0.0.1" || host == "::1"
        default:
            return false
        }
    }
}

struct AITranslationCallResult: Equatable, Sendable {
    let rawText: String
    let usedWebSearch: Bool
}

struct AITranslationConnectionTestResult: Equatable, Sendable {
    let latencyMs: Int
    let model: String
}

actor AITranslationClient {
    private let http: any AITranslationHTTPProviding

    init(http: any AITranslationHTTPProviding = AITranslationHTTP()) {
        self.http = http
    }

    func complete(
        systemPrompt: String,
        userPrompt: String,
        settings: AITranslationSettings,
        apiKey: String,
        mode: AITranslationMode,
        searchQueryHint: String? = nil
    ) async throws -> AITranslationCallResult {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AITranslationError.missingAPIKey }
        let cleanSettings = settings.validated()
        let model = cleanSettings.model(for: mode).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw AITranslationError.missingModel }

        switch cleanSettings.provider {
        case .openai:
            return try await callOpenAI(
                baseURL: cleanSettings.effectiveBaseURL,
                model: model,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                apiKey: key,
                deep: mode == .deep
            )
        case .deepseek:
            return try await callDeepSeek(
                baseURL: cleanSettings.effectiveBaseURL,
                model: model,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                apiKey: key,
                deep: mode == .deep,
                searchQueryHint: searchQueryHint
            )
        case .gemini:
            return try await callGemini(
                baseURL: cleanSettings.effectiveBaseURL,
                model: model,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                apiKey: key,
                deep: mode == .deep
            )
        case .claude:
            return try await callClaude(
                baseURL: cleanSettings.effectiveBaseURL,
                model: model,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                apiKey: key,
                deep: mode == .deep
            )
        case .openrouter:
            return try await callOpenRouter(
                baseURL: cleanSettings.effectiveBaseURL,
                model: model,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                apiKey: key,
                deep: mode == .deep
            )
        case .custom:
            return try await callCustom(
                baseURL: cleanSettings.effectiveBaseURL,
                model: model,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                apiKey: key,
                deep: mode == .deep,
                enableWebSearch: cleanSettings.customEnablesWebSearch
            )
        }
    }

    func testConnection(settings: AITranslationSettings, apiKey: String) async throws -> AITranslationConnectionTestResult {
        let cleanSettings = settings.validated()
        let model = cleanSettings.model(for: .direct).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw AITranslationError.missingModel }
        let start = DispatchTime.now().uptimeNanoseconds
        _ = try await complete(
            systemPrompt: "Return valid JSON object {\"ok\":true}.",
            userPrompt: "Reply with {\"ok\":true}.",
            settings: cleanSettings,
            apiKey: apiKey,
            mode: .direct,
            searchQueryHint: nil
        )
        let elapsedNs = DispatchTime.now().uptimeNanoseconds - start
        return AITranslationConnectionTestResult(
            latencyMs: max(1, Int(elapsedNs / 1_000_000)),
            model: model
        )
    }

    func fetchModels(settings: AITranslationSettings, apiKey: String) async throws -> [String] {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AITranslationError.missingAPIKey }
        let cleanSettings = settings.validated()
        let base = cleanSettings.effectiveBaseURL
        guard !base.isEmpty else { throw AITranslationError.invalidBaseURL }

        switch cleanSettings.provider {
        case .gemini:
            let url = try endpointURL(base: base, appending: "models")
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            let data = try await execute(request, model: "")
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = object["models"] as? [[String: Any]]
            else { throw AITranslationError.malformedResponse }
            let ids = models.compactMap { item -> String? in
                guard let name = item["name"] as? String else { return nil }
                if let methods = item["supportedGenerationMethods"] as? [String],
                   !methods.contains("generateContent") {
                    return nil
                }
                return name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
            }
            return Array(Set(ids)).sorted()

        case .claude:
            let url = try endpointURL(base: base, appending: "models")
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let data = try await execute(request, model: "")
            return try parseOpenAIModelIDs(from: data)

        case .deepseek:
            let url = try openAICompatibleURL(base: base, endpointPath: "models", v1Default: true)
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let data = try await execute(request, model: "")
            return try parseOpenAIModelIDs(from: data)

        case .openai, .openrouter, .custom:
            let url = try openAICompatibleModelsURL(base: base)
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            if cleanSettings.provider == .openrouter {
                request.setValue("https://github.com/QingYaoSheep/amll-player", forHTTPHeaderField: "HTTP-Referer")
                request.setValue("AMLL Player", forHTTPHeaderField: "X-Title")
            }
            let data = try await execute(request, model: "")
            return try parseOpenAIModelIDs(from: data)
        }
    }

    // MARK: - Provider Call Implementations

    private func callOpenAI(
        baseURL: String,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        apiKey: String,
        deep: Bool
    ) async throws -> AITranslationCallResult {
        if deep {
            do {
                let responsesURL = try openAICompatibleURL(base: baseURL, endpointPath: "responses", v1Default: false)
                let body: [String: Any] = [
                    "model": model,
                    "instructions": systemPrompt,
                    "input": userPrompt,
                    "tools": [["type": "web_search"]],
                ]
                return try await sendResponsesAPI(url: responsesURL, body: body, apiKey: apiKey, model: model)
            } catch let error as AITranslationError where isRecoverableToolOrEndpointError(error) {
                // Smooth fallback to standard chat completions when the selected model/proxy rejects /responses.
            }
        }
        let chatURL = try openAICompatibleURL(base: baseURL, endpointPath: "chat/completions", v1Default: false)
        return try await sendChatCompletions(
            url: chatURL,
            model: model,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            apiKey: apiKey,
            temperature: deep ? 0.5 : 0.3,
            jsonMode: !deep,
            extraFields: [:]
        )
    }

    private func callDeepSeek(
        baseURL: String,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        apiKey: String,
        deep: Bool,
        searchQueryHint: String?
    ) async throws -> AITranslationCallResult {
        if !deep {
            let chatURL = try openAICompatibleURL(base: baseURL, endpointPath: "chat/completions", v1Default: true)
            do {
                return try await sendChatCompletions(
                    url: chatURL,
                    model: model,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    apiKey: apiKey,
                    temperature: 0.3,
                    jsonMode: true,
                    extraFields: ["thinking": ["type": "disabled"]]
                )
            } catch let error as AITranslationError where isRecoverableToolOrEndpointError(error) {
                return try await sendChatCompletions(
                    url: chatURL,
                    model: model,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    apiKey: apiKey,
                    temperature: 0.3,
                    jsonMode: true,
                    extraFields: [:]
                )
            }
        }

        // Deep mode primary: DeepSeek server-side web_search via /v1/responses
        do {
            let responsesURL = try openAICompatibleURL(base: baseURL, endpointPath: "responses", v1Default: true)
            let body: [String: Any] = [
                "model": model,
                "instructions": systemPrompt,
                "input": userPrompt,
                "tools": [["type": "web_search"]],
            ]
            return try await sendResponsesAPI(url: responsesURL, body: body, apiKey: apiKey, model: model)
        } catch let error as AITranslationError where isRecoverableToolOrEndpointError(error) {
            // Fallback: Standalone Search API (/v1/tools/search) -> inject snippets -> /v1/chat/completions with thinking enabled
        }

        let searchSnippets = await fetchDeepSeekSearchContext(baseURL: baseURL, query: searchQueryHint, apiKey: apiKey)
        let enrichedPrompt: String
        let searched: Bool
        if let searchSnippets, !searchSnippets.isEmpty {
            enrichedPrompt = "已检索到的歌曲与专辑背景参考：\n\(searchSnippets)\n\n\(userPrompt)"
            searched = true
        } else {
            enrichedPrompt = userPrompt
            searched = false
        }

        let chatURL = try openAICompatibleURL(base: baseURL, endpointPath: "chat/completions", v1Default: true)
        do {
            let result = try await sendChatCompletions(
                url: chatURL,
                model: model,
                systemPrompt: systemPrompt,
                userPrompt: enrichedPrompt,
                apiKey: apiKey,
                temperature: 0.5,
                jsonMode: false,
                extraFields: ["thinking": ["type": "enabled"]]
            )
            return AITranslationCallResult(rawText: result.rawText, usedWebSearch: searched)
        } catch let error as AITranslationError where isRecoverableToolOrEndpointError(error) {
            let result = try await sendChatCompletions(
                url: chatURL,
                model: model,
                systemPrompt: systemPrompt,
                userPrompt: enrichedPrompt,
                apiKey: apiKey,
                temperature: 0.5,
                jsonMode: false,
                extraFields: [:]
            )
            return AITranslationCallResult(rawText: result.rawText, usedWebSearch: searched)
        }
    }

    private func fetchDeepSeekSearchContext(baseURL: String, query: String?, apiKey: String) async -> String? {
        guard let rawQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines), !rawQuery.isEmpty else {
            return nil
        }
        let clippedQuery = String(rawQuery.prefix(128))
        guard let url = try? openAICompatibleURL(base: baseURL, endpointPath: "tools/search", v1Default: true) else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "query": clippedQuery,
            "count": 5,
            "need_content": true,
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        guard let data = try? await execute(request, model: ""),
              let json = try? JSONSerialization.jsonObject(with: data)
        else { return nil }

        var snippets: [String] = []
        let items: [[String: Any]]?
        if let dict = json as? [String: Any] {
            items = (dict["results"] as? [[String: Any]]) ?? (dict["data"] as? [[String: Any]])
        } else {
            items = json as? [[String: Any]]
        }
        for item in (items ?? []).prefix(5) {
            let title = (item["title"] as? String) ?? ""
            let summary = (item["content"] as? String) ?? (item["snippet"] as? String) ?? ""
            let trimmedSummary = String(summary.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
            if !trimmedSummary.isEmpty {
                snippets.append(title.isEmpty ? trimmedSummary : "[\(title)] \(trimmedSummary)")
            }
        }
        return snippets.isEmpty ? nil : snippets.joined(separator: "\n")
    }

    private func callGemini(
        baseURL: String,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        apiKey: String,
        deep: Bool
    ) async throws -> AITranslationCallResult {
        let normalizedModel = model.hasPrefix("models/") ? String(model.dropFirst(7)) : model
        guard let encodedModel = normalizedModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw AITranslationError.missingModel
        }
        let url = try endpointURL(base: baseURL, appending: "models/\(encodedModel):generateContent")
        var body: [String: Any] = [
            "systemInstruction": ["parts": [["text": systemPrompt]]],
            "contents": [["role": "user", "parts": [["text": userPrompt]]]],
        ]
        if deep {
            // Gemini API rejects responseSchema/JSON controlled generation together with google_search.
            body["tools"] = [["google_search": [String: Any]()]]
            body["generationConfig"] = ["temperature": 0.5]
        } else {
            body["generationConfig"] = [
                "temperature": 0.3,
                "responseMimeType": "application/json",
            ]
        }

        do {
            return try await sendGeminiRequest(url: url, body: body, apiKey: apiKey, model: model, requestedSearch: deep)
        } catch let error as AITranslationError where deep && isRecoverableToolOrEndpointError(error) {
            body.removeValue(forKey: "tools")
            return try await sendGeminiRequest(url: url, body: body, apiKey: apiKey, model: model, requestedSearch: false)
        }
    }

    private func sendGeminiRequest(
        url: URL,
        body: [String: Any],
        apiKey: String,
        model: String,
        requestedSearch: Bool
    ) async throws -> AITranslationCallResult {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data = try await execute(request, model: model)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]]
        else { throw AITranslationError.malformedResponse }

        let text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AITranslationError.emptyResponse }
        let grounded = requestedSearch && (first["groundingMetadata"] != nil)
        return AITranslationCallResult(rawText: text, usedWebSearch: grounded || requestedSearch)
    }

    private func callClaude(
        baseURL: String,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        apiKey: String,
        deep: Bool
    ) async throws -> AITranslationCallResult {
        let url = try endpointURL(base: baseURL, appending: "messages")
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 8192,
            "system": systemPrompt,
            "messages": [["role": "user", "content": userPrompt]],
        ]
        if deep {
            body["tools"] = [[
                "type": "web_search_20250305",
                "name": "web_search",
                "max_uses": 5,
            ]]
        }

        do {
            return try await sendClaudeRequest(url: url, body: body, apiKey: apiKey, model: model, requestedSearch: deep)
        } catch let error as AITranslationError where deep && isRecoverableToolOrEndpointError(error) {
            body.removeValue(forKey: "tools")
            return try await sendClaudeRequest(url: url, body: body, apiKey: apiKey, model: model, requestedSearch: false)
        }
    }

    private func sendClaudeRequest(
        url: URL,
        body: [String: Any],
        apiKey: String,
        model: String,
        requestedSearch: Bool
    ) async throws -> AITranslationCallResult {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data = try await execute(request, model: model)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = root["content"] as? [[String: Any]]
        else { throw AITranslationError.malformedResponse }

        let text = content.compactMap { block -> String? in
            guard (block["type"] as? String) == "text" else { return nil }
            return block["text"] as? String
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AITranslationError.emptyResponse }

        let sawSearchUse = content.contains { ($0["type"] as? String)?.contains("web_search") == true }
        return AITranslationCallResult(rawText: text, usedWebSearch: sawSearchUse || requestedSearch)
    }

    private func callOpenRouter(
        baseURL: String,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        apiKey: String,
        deep: Bool
    ) async throws -> AITranslationCallResult {
        let chatURL = try openAICompatibleURL(base: baseURL, endpointPath: "chat/completions", v1Default: false)
        let extraHeaders = [
            "HTTP-Referer": "https://github.com/QingYaoSheep/amll-player",
            "X-Title": "AMLL Player",
        ]
        if deep {
            do {
                let result = try await sendChatCompletions(
                    url: chatURL,
                    model: model,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    apiKey: apiKey,
                    temperature: 0.5,
                    jsonMode: false,
                    extraHeaders: extraHeaders,
                    extraFields: ["plugins": [["id": "web"]]]
                )
                return AITranslationCallResult(rawText: result.rawText, usedWebSearch: true)
            } catch let error as AITranslationError where isRecoverableToolOrEndpointError(error) {
                // Fallback without web plugin
            }
        }
        return try await sendChatCompletions(
            url: chatURL,
            model: model,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            apiKey: apiKey,
            temperature: deep ? 0.5 : 0.3,
            jsonMode: !deep,
            extraHeaders: extraHeaders,
            extraFields: [:]
        )
    }

    private func callCustom(
        baseURL: String,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        apiKey: String,
        deep: Bool,
        enableWebSearch: Bool
    ) async throws -> AITranslationCallResult {
        guard !baseURL.isEmpty else { throw AITranslationError.invalidBaseURL }
        if deep && enableWebSearch && !baseURL.lowercased().hasSuffix("/chat/completions") {
            do {
                let responsesURL = try customEndpointURL(base: baseURL, targetEndpoint: "responses")
                let body: [String: Any] = [
                    "model": model,
                    "instructions": systemPrompt,
                    "input": userPrompt,
                    "tools": [["type": "web_search"]],
                ]
                return try await sendResponsesAPI(url: responsesURL, body: body, apiKey: apiKey, model: model)
            } catch let error as AITranslationError where isRecoverableToolOrEndpointError(error) {
                // Smooth fallback to standard /chat/completions
            }
        }
        let chatURL = try customEndpointURL(base: baseURL, targetEndpoint: "chat/completions")
        return try await sendChatCompletions(
            url: chatURL,
            model: model,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            apiKey: apiKey,
            temperature: deep ? 0.5 : 0.3,
            jsonMode: false,
            extraFields: [:]
        )
    }

    // MARK: - Shared Protocol Helpers

    private func sendChatCompletions(
        url: URL,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        apiKey: String,
        temperature: Double,
        jsonMode: Bool,
        extraHeaders: [String: String] = [:],
        extraFields: [String: Any]
    ) async throws -> AITranslationCallResult {
        var body: [String: Any] = [
            "model": model,
            "temperature": temperature,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt],
            ],
        ]
        if jsonMode {
            body["response_format"] = ["type": "json_object"]
        }
        for (key, value) in extraFields {
            body[key] = value
        }

        do {
            return try await performChatCompletionsRequest(url: url, body: body, apiKey: apiKey, model: model, extraHeaders: extraHeaders)
        } catch let error as AITranslationError where jsonMode && isRecoverableToolOrEndpointError(error) {
            body.removeValue(forKey: "response_format")
            return try await performChatCompletionsRequest(url: url, body: body, apiKey: apiKey, model: model, extraHeaders: extraHeaders)
        }
    }

    private func performChatCompletionsRequest(
        url: URL,
        body: [String: Any],
        apiKey: String,
        model: String,
        extraHeaders: [String: String]
    ) async throws -> AITranslationCallResult {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (header, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: header)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data = try await execute(request, model: model)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any]
        else { throw AITranslationError.malformedResponse }

        let text: String
        if let stringContent = message["content"] as? String {
            text = stringContent
        } else if let parts = message["content"] as? [[String: Any]] {
            text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        } else {
            text = ""
        }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw AITranslationError.emptyResponse }
        return AITranslationCallResult(rawText: clean, usedWebSearch: false)
    }

    private func sendResponsesAPI(
        url: URL,
        body: [String: Any],
        apiKey: String,
        model: String
    ) async throws -> AITranslationCallResult {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data = try await execute(request, model: model)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AITranslationError.malformedResponse
        }

        var usedWebSearch = false
        var chunks: [String] = []
        if let outputs = root["output"] as? [[String: Any]] {
            for item in outputs {
                if (item["type"] as? String)?.contains("web_search") == true {
                    usedWebSearch = true
                }
                if let contents = item["content"] as? [[String: Any]] {
                    for part in contents {
                        if let type = part["type"] as? String,
                           type == "output_text" || type == "text",
                           let partText = part["text"] as? String {
                            chunks.append(partText)
                        }
                    }
                }
            }
        }
        let text = ((root["output_text"] as? String) ?? chunks.joined(separator: "\n"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AITranslationError.emptyResponse }
        return AITranslationCallResult(rawText: text, usedWebSearch: usedWebSearch || (body["tools"] != nil))
    }

    private func execute(_ request: URLRequest, model: String) async throws -> Data {
        let (data, response) = try await http.send(request)
        let code = response.statusCode
        guard (200 ..< 300).contains(code) else {
            let detail = extractErrorMessage(from: data)
            switch code {
            case 401, 403:
                throw AITranslationError.unauthorized
            case 429:
                throw AITranslationError.rateLimited
            case 404 where !model.isEmpty && (detail?.lowercased().contains("model") ?? false):
                throw AITranslationError.modelNotFound(model)
            default:
                throw AITranslationError.http(code, detail)
            }
        }
        return data
    }

    private func isRecoverableToolOrEndpointError(_ error: AITranslationError) -> Bool {
        switch error {
        case .http(let code, _) where [400, 404, 405, 422].contains(code):
            return true
        case .modelNotFound:
            return false
        default:
            return false
        }
    }

    private func extractErrorMessage(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data.prefix(240), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let err = object["error"] as? [String: Any], let message = err["message"] as? String {
            return String(message.prefix(240))
        }
        if let message = object["message"] as? String {
            return String(message.prefix(240))
        }
        return nil
    }

    private func parseOpenAIModelIDs(from data: Data) throws -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]]
        else { throw AITranslationError.malformedResponse }
        return Array(Set(list.compactMap { $0["id"] as? String })).sorted()
    }

    // MARK: - URL Builders

    private func endpointURL(base: String, appending path: String) throws -> URL {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: trimmed) else {
            throw AITranslationError.invalidBaseURL
        }
        let cleanPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = "/" + [basePath, cleanPath].filter { !$0.isEmpty }.joined(separator: "/")
        guard let url = components.url, AITranslationHTTP.isPermittedEndpoint(url) else {
            throw AITranslationError.invalidBaseURL
        }
        return url
    }

    private func openAICompatibleURL(base: String, endpointPath: String, v1Default: Bool) throws -> URL {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: trimmed) else {
            throw AITranslationError.invalidBaseURL
        }
        let cleanPath = endpointPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if v1Default && basePath.isEmpty {
            basePath = "v1"
        }
        components.path = "/" + [basePath, cleanPath].filter { !$0.isEmpty }.joined(separator: "/")
        guard let url = components.url, AITranslationHTTP.isPermittedEndpoint(url) else {
            throw AITranslationError.invalidBaseURL
        }
        return url
    }

    private func openAICompatibleModelsURL(base: String) throws -> URL {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        for suffix in ["/chat/completions", "/responses"] {
            if trimmed.lowercased().hasSuffix(suffix) {
                let root = String(trimmed.dropLast(suffix.count))
                return try endpointURL(base: root, appending: "models")
            }
        }
        return try endpointURL(base: trimmed, appending: "models")
    }

    private func customEndpointURL(base: String, targetEndpoint: String) throws -> URL {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let lower = trimmed.lowercased()
        if lower.hasSuffix("/chat/completions") || lower.hasSuffix("/responses") {
            guard let url = URL(string: trimmed), AITranslationHTTP.isPermittedEndpoint(url) else {
                throw AITranslationError.invalidBaseURL
            }
            return url
        }
        return try endpointURL(base: trimmed, appending: targetEndpoint)
    }
}
