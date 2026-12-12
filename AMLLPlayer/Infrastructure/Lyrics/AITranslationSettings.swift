import CryptoKit
import Foundation
import SwiftUI

enum AITranslationProvider: String, CaseIterable, Codable, Identifiable, Sendable {
    case deepseek, openai, gemini, claude, openrouter, custom

    var id: String { rawValue }

    var displayName: LocalizedStringKey {
        switch self {
        case .deepseek: "DeepSeek"
        case .openai: "OpenAI (ChatGPT)"
        case .gemini: "Google Gemini"
        case .claude: "Anthropic Claude"
        case .openrouter: "OpenRouter"
        case .custom: "aiTranslation.provider.custom"
        }
    }

    var shortName: String {
        switch self {
        case .deepseek: "DeepSeek"
        case .openai: "OpenAI"
        case .gemini: "Gemini"
        case .claude: "Claude"
        case .openrouter: "OpenRouter"
        case .custom: String(localized: "aiTranslation.provider.customShort")
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .deepseek: "https://api.deepseek.com"
        case .openai: "https://api.openai.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        case .claude: "https://api.anthropic.com/v1"
        case .openrouter: "https://openrouter.ai/api/v1"
        case .custom: ""
        }
    }

    var defaultModel: String {
        switch self {
        case .deepseek: "deepseek-flash"
        case .openai: "gpt-6.2-sol"
        case .gemini: "gemini-4-hydrogen"
        case .claude: "claude-sonnet-5-5"
        case .openrouter: "openai/gpt-6.2-sol"
        case .custom: ""
        }
    }

    var suggestedDeepModel: String {
        switch self {
        case .deepseek: "deepseek-v4-pro"
        case .openai: "gpt-6.2-sol"
        case .gemini: "gemini-4-neon"
        case .claude: "claude-sonnet-5-5"
        case .openrouter: "openai/gpt-6.2-sol"
        case .custom: ""
        }
    }

    var supportsNativeWebSearch: Bool {
        self != .custom
    }
}

enum AITranslationMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case direct, deep

    var id: String { rawValue }

    var titleKey: LocalizedStringKey {
        switch self {
        case .direct: "aiTranslation.mode.direct"
        case .deep: "aiTranslation.mode.deep"
        }
    }

    var shortTitle: String {
        switch self {
        case .direct: String(localized: "aiTranslation.mode.directShort")
        case .deep: String(localized: "aiTranslation.mode.deepShort")
        }
    }
}

enum AITranslationPolicy: String, CaseIterable, Codable, Identifiable, Sendable {
    case off
    case whenMissing
    case alwaysReplace

    var id: String { rawValue }

    var titleKey: LocalizedStringKey {
        switch self {
        case .off: "aiTranslation.policy.off"
        case .whenMissing: "aiTranslation.policy.whenMissing"
        case .alwaysReplace: "aiTranslation.policy.alwaysReplace"
        }
    }

    var shortTitle: String {
        switch self {
        case .off: String(localized: "aiTranslation.policy.offShort")
        case .whenMissing: String(localized: "aiTranslation.policy.whenMissingShort")
        case .alwaysReplace: String(localized: "aiTranslation.policy.alwaysReplaceShort")
        }
    }
}

enum AITranslationTargetLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case simplifiedChinese
    case traditionalChinese
    case english
    case japanese
    case korean
    case system

    var id: String { rawValue }

    var titleKey: LocalizedStringKey {
        switch self {
        case .simplifiedChinese: "aiTranslation.language.zhHans"
        case .traditionalChinese: "aiTranslation.language.zhHant"
        case .english: "aiTranslation.language.en"
        case .japanese: "aiTranslation.language.ja"
        case .korean: "aiTranslation.language.ko"
        case .system: "aiTranslation.language.system"
        }
    }

    var resolvedBCP47: String {
        switch self {
        case .simplifiedChinese: return "zh-Hans"
        case .traditionalChinese: return "zh-Hant"
        case .english: return "en"
        case .japanese: return "ja"
        case .korean: return "ko"
        case .system:
            let preferred = (Locale.preferredLanguages.first ?? "zh-Hans").lowercased()
            if preferred.contains("hant") || preferred.hasPrefix("zh-tw") || preferred.hasPrefix("zh-hk") || preferred.hasPrefix("zh-mo") {
                return "zh-Hant"
            }
            if preferred.hasPrefix("zh") {
                return "zh-Hans"
            }
            if let base = preferred.split(separator: "-").first, !base.isEmpty {
                return String(base)
            }
            return "zh-Hans"
        }
    }

    var promptDisplayName: String {
        switch resolvedBCP47 {
        case "zh-Hans": return "简体中文"
        case "zh-Hant": return "繁體中文"
        case "en": return "English"
        case "ja": return "日本語"
        case "ko": return "한국어"
        case let code:
            return Locale(identifier: "zh-Hans").localizedString(forLanguageCode: code) ?? code
        }
    }
}

enum AITranslationPrompts {
    static let defaultDirectTemplate = """
    你是一位专业歌词译者。请将用户提供的带行号原文歌词直接翻译为「{targetLanguage}」。
    要求：
    1. 忠实原意、自然通顺、契合歌词口吻与节奏，不要生硬机翻。
    2. 译文必须简短精炼，单行长度尽量接近原文，严禁过长，严禁添加括号注释、解释说明或多余标点。
    3. 标点排版：歌词译文尽量不要出现逗号和句号，句中原本需要逗号停顿的地方请用单个空格代替，句末不加句号（可酌情保留问号或感叹号）。
    4. 语气词与重复精炼：联系上下文，当整句仅为无实质语义的语气词或拟声词（如 "Yeah Yeah Yeah"、"Oh oh oh"）时，可选择不翻译该行，在 JSON 中保留该行号并将译文设为空字符串 ""；当单句包含连续重复的相同短语（如 "It's true, it's true"）时，可精炼只翻译出一句（如「这是真的」），不必机械重复为「这是真的 这是真的」。
    5. 保持全曲人称、语气以及重复副歌译法前后一致；带有 [BG] 标记的背景人声行同样需简短翻译（输出译文中不要保留 [BG] 标记）。
    6. 严禁修改、合并、拆分、遗漏或新增行号，严禁输出任何时间轴。
    7. 最终仅输出合法 JSON，格式严格为：{"translations":[{"i":0,"t":"译文"}]}，不要包含 JSON 之外的多余内容。
    """

    static let defaultDeepTemplate = """
    你是一位资深音乐文学译者与乐评研究者。请将用户提供的歌曲歌词深度翻译为「{targetLanguage}」。
    要求：
    1. 先检索背景：请先利用联网搜索工具检索该歌曲的歌名、歌手名与专辑名，了解该歌曲乃至整张专辑的核心概念、创作背景、文化典故、隐喻意象与叙事视角，并将理解自然融入译文，避免字面误读。
    2. 信达雅且凝练：译文须兼顾「信、达、雅」——准确传达原意与典故（信）、流畅自然贴合语境（达）、具有诗意与乐感（雅）；同时不可过长，单行须克制精炼以适配播放界面同步显示，严禁在译文中夹带注释、括号解析或背景说明。
    3. 标点排版：歌词译文尽量不要出现逗号和句号，句中原本需要逗号停顿的地方请用单个空格代替，句末不加句号（可酌情保留问号或感叹号）。
    4. 语气词与重复精炼：联系上下文，当整句仅为无实质语义的语气词或拟声词（如 "Yeah Yeah Yeah"、"Oh oh oh"）时，可选择不翻译该行，在 JSON 中保留该行号并将译文设为空字符串 ""；当单句包含连续重复的相同短语（如 "It's true, it's true"）时，可结合语境精炼只翻译出一句（如「这是真的」），不必机械重复为「这是真的 这是真的」。
    5. 全曲统一：保持全曲意象体系、情感张力、人称视角及重复副歌译法高度一致；带有 [BG] 标记的背景和声行需与主唱行语境呼应且简短贴切（输出译文中不要保留 [BG] 标记）。
    6. 严格对齐：严禁修改、合并、拆分、遗漏或新增行号，严禁输出任何时间轴。
    7. 完成检索与构思后，最终仅输出合法 JSON，格式严格为：{"translations":[{"i":0,"t":"译文"}]}，不要在 JSON 外输出长篇赏析。
    """

    static func resolvedPrompt(template: String, targetLanguage: AITranslationTargetLanguage) -> String {
        let name = targetLanguage.promptDisplayName
        return template
            .replacingOccurrences(of: "{targetLanguage}", with: name)
            .replacingOccurrences(of: "{目标语言}", with: name)
    }
}

struct AITranslationSettings: Codable, Equatable, Sendable {
    var version = 1
    var policy: AITranslationPolicy = .off
    var defaultMode: AITranslationMode = .direct
    var targetLanguage: AITranslationTargetLanguage = .simplifiedChinese
    var provider: AITranslationProvider = .deepseek
    var modelsByProvider: [String: String] = [:]
    var deepModelsByProvider: [String: String] = [:]
    var customBaseURL = ""
    var customEnablesWebSearch = false
    var customDirectPrompt: String? = nil
    var customDeepPrompt: String? = nil

    var effectiveBaseURL: String {
        switch provider {
        case .custom:
            return customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            return provider.defaultBaseURL
        }
    }

    func model(for mode: AITranslationMode) -> String {
        if mode == .deep {
            let deep = (deepModelsByProvider[provider.rawValue] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !deep.isEmpty {
                return deep
            }
        }
        let primary = (modelsByProvider[provider.rawValue] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty {
            return primary
        }
        return provider.defaultModel
    }

    mutating func setPrimaryModel(_ model: String, for provider: AITranslationProvider) {
        let trimmed = String(model.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        if trimmed.isEmpty {
            modelsByProvider.removeValue(forKey: provider.rawValue)
        } else {
            modelsByProvider[provider.rawValue] = trimmed
        }
    }

    mutating func setDeepModel(_ model: String, for provider: AITranslationProvider) {
        let trimmed = String(model.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        if trimmed.isEmpty {
            deepModelsByProvider.removeValue(forKey: provider.rawValue)
        } else {
            deepModelsByProvider[provider.rawValue] = trimmed
        }
    }

    func promptTemplate(for mode: AITranslationMode) -> String {
        switch mode {
        case .direct:
            return customDirectPrompt ?? AITranslationPrompts.defaultDirectTemplate
        case .deep:
            return customDeepPrompt ?? AITranslationPrompts.defaultDeepTemplate
        }
    }

    func resolvedSystemPrompt(for mode: AITranslationMode) -> String {
        AITranslationPrompts.resolvedPrompt(template: promptTemplate(for: mode), targetLanguage: targetLanguage)
    }

    func promptFingerprint(for mode: AITranslationMode) -> String {
        let resolved = resolvedSystemPrompt(for: mode)
        let digest = SHA256.hash(data: Data(resolved.utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(12).description
    }

    func validated() -> AITranslationSettings {
        var copy = self
        copy.version = 1
        copy.customBaseURL = String(customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).prefix(512))
        var cleanPrimary: [String: String] = [:]
        for (key, value) in modelsByProvider {
            let trimmed = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            if !trimmed.isEmpty, AITranslationProvider(rawValue: key) != nil {
                cleanPrimary[key] = trimmed
            }
        }
        copy.modelsByProvider = cleanPrimary
        var cleanDeep: [String: String] = [:]
        for (key, value) in deepModelsByProvider {
            let trimmed = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            if !trimmed.isEmpty, AITranslationProvider(rawValue: key) != nil {
                cleanDeep[key] = trimmed
            }
        }
        copy.deepModelsByProvider = cleanDeep
        copy.customDirectPrompt = Self.normalizedPrompt(customDirectPrompt, defaultTemplate: AITranslationPrompts.defaultDirectTemplate)
        copy.customDeepPrompt = Self.normalizedPrompt(customDeepPrompt, defaultTemplate: AITranslationPrompts.defaultDeepTemplate)
        return copy
    }

    private static func normalizedPrompt(_ raw: String?, defaultTemplate: String) -> String? {
        guard let raw else { return nil }
        let trimmed = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8_000))
        if trimmed.isEmpty || trimmed == defaultTemplate.trimmingCharacters(in: .whitespacesAndNewlines) {
            return nil
        }
        return trimmed
    }
}

struct AITranslationOverlay: Codable, Equatable, Sendable {
    var mode: AITranslationMode
    var targetLanguageCode: String
    var providerName: String
    var modelName: String
    var usedWebSearch: Bool
    var fromCache: Bool
    var translations: [Int: String]
}

enum AITranslationRunState: Equatable, Sendable {
    case idle
    case translating(AITranslationMode)
    case applied(AITranslationOverlay)
    case skippedSameLanguage
    case failed(String)
}

@MainActor
final class AITranslationSettingsStore {
    static let storageKey = "lyrics.aiTranslation.settings.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> AITranslationSettings {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode(AITranslationSettings.self, from: data)
        else { return AITranslationSettings() }
        return decoded.validated()
    }

    func save(_ value: AITranslationSettings) throws {
        let data = try JSONEncoder().encode(value.validated())
        defaults.set(data, forKey: Self.storageKey)
    }
}

@MainActor
final class AITranslationCredentials {
    private let stores: [AITranslationProvider: any SpotifySessionDataStoring]
    private(set) var revision = 0

    init(storeFactory: @Sendable (AITranslationProvider) -> any SpotifySessionDataStoring = { provider in
        KeychainSpotifySessionStore(service: "net.stevexmh.amllplayer.ai-translation", account: "apikey-\(provider.rawValue)")
    }) {
        var mapped: [AITranslationProvider: any SpotifySessionDataStoring] = [:]
        for provider in AITranslationProvider.allCases {
            mapped[provider] = storeFactory(provider)
        }
        stores = mapped
    }

    func apiKey(for provider: AITranslationProvider) -> String? {
        guard let data = try? stores[provider]?.load(),
              let raw = String(data: data, encoding: .utf8)
        else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func hasKey(for provider: AITranslationProvider) -> Bool {
        apiKey(for: provider) != nil
    }

    func save(_ rawKey: String, for provider: AITranslationProvider) throws {
        guard let store = stores[provider] else { return }
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try store.remove()
            revision &+= 1
            return
        }
        guard trimmed.utf8.count <= 4096,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else {
            throw AITranslationError.invalidAPIKeyFormat
        }
        try store.save(Data(trimmed.utf8))
        revision &+= 1
    }

    func clear(for provider: AITranslationProvider) throws {
        try stores[provider]?.remove()
        revision &+= 1
    }

    func clearAll() throws {
        var failed = false
        for provider in AITranslationProvider.allCases {
            do { try stores[provider]?.remove() }
            catch { failed = true }
        }
        revision &+= 1
        if failed {
            throw AITranslationError.invalidAPIKeyFormat
        }
    }
}
