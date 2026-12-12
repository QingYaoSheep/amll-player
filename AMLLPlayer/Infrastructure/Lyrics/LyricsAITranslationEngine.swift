import CryptoKit
import Foundation

private struct CachedAITranslationRecord: Codable, Sendable {
    var version = 1
    var savedAt: Date
    var overlay: AITranslationOverlay
}

actor LyricsAITranslationEngine {
    static let shared = LyricsAITranslationEngine()
    private static let maximumCacheBytes: Int64 = 50 * 1024 * 1024

    private let client: AITranslationClient
    private let customCacheDirectory: URL?

    init(client: AITranslationClient = AITranslationClient(), cacheDirectory: URL? = nil) {
        self.client = client
        self.customCacheDirectory = cacheDirectory
    }

    func cachedOverlay(
        for document: LyricsDocument,
        track: TrackIdentity?,
        settings: AITranslationSettings,
        mode: AITranslationMode
    ) -> AITranslationOverlay? {
        let lines = AITranslationLyricMapper.extract(from: document)
        guard !lines.isEmpty else { return nil }
        let key = cacheKey(for: lines, document: document, track: track, settings: settings, mode: mode)
        guard let record = readRecord(forKey: key) else { return nil }
        var overlay = record.overlay
        overlay.fromCache = true
        return overlay
    }

    func translate(
        document: LyricsDocument,
        track: TrackIdentity?,
        settings: AITranslationSettings,
        apiKey: String,
        mode: AITranslationMode,
        forceRefresh: Bool = false
    ) async throws -> AITranslationOverlay {
        let lines = AITranslationLyricMapper.extract(from: document)
        guard !lines.isEmpty else { throw AITranslationError.emptyResponse }

        let cleanSettings = settings.validated()
        let key = cacheKey(for: lines, document: document, track: track, settings: cleanSettings, mode: mode)
        if !forceRefresh, let cached = readRecord(forKey: key) {
            var overlay = cached.overlay
            overlay.fromCache = true
            return overlay
        }

        let chunks = AITranslationLyricMapper.chunks(from: lines)
        let systemPrompt = cleanSettings.resolvedSystemPrompt(for: mode)
        let searchQueryHint = Self.buildSearchQueryHint(track: track, candidate: document.candidate)

        var merged: [Int: String] = [:]
        var priorContext: [(source: String, translated: String)] = []
        var usedWebSearch = false

        for (chunkIndex, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let userPrompt = AITranslationLyricMapper.buildUserPrompt(
                track: track,
                candidate: document.candidate,
                lines: chunk,
                targetLanguage: cleanSettings.targetLanguage,
                mode: mode,
                priorContext: priorContext,
                chunkInfo: chunks.count > 1 ? (chunkIndex + 1, chunks.count) : nil
            )
            let result = try await client.complete(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                settings: cleanSettings,
                apiKey: apiKey,
                mode: mode,
                searchQueryHint: chunkIndex == 0 ? searchQueryHint : nil
            )
            if result.usedWebSearch {
                usedWebSearch = true
            }
            let expected = Set(chunk.map(\.index))
            let parsed = AITranslationLyricMapper.parseTranslations(from: result.rawText, expectedIndexes: expected)
            for (idx, text) in parsed {
                merged[idx] = text
            }
            priorContext = chunk.compactMap { line in
                guard let translated = parsed[line.index], !translated.isEmpty else { return nil }
                return (line.text, translated)
            }.suffix(8).map { $0 }
        }

        // Single recovery pass for any skipped lines (up to 25% of total lines).
        let missing = lines.filter { merged[$0.index] == nil }
        if !missing.isEmpty && Double(missing.count) <= Double(lines.count) * 0.25 {
            try Task.checkCancellation()
            let recoveryPrompt = AITranslationLyricMapper.buildUserPrompt(
                track: track,
                candidate: document.candidate,
                lines: missing,
                targetLanguage: cleanSettings.targetLanguage,
                mode: .direct,
                priorContext: priorContext
            )
            if let recoveryResult = try? await client.complete(
                systemPrompt: cleanSettings.resolvedSystemPrompt(for: .direct),
                userPrompt: recoveryPrompt,
                settings: cleanSettings,
                apiKey: apiKey,
                mode: .direct,
                searchQueryHint: nil
            ) {
                let recovered = AITranslationLyricMapper.parseTranslations(
                    from: recoveryResult.rawText,
                    expectedIndexes: Set(missing.map(\.index))
                )
                for (idx, text) in recovered {
                    merged[idx] = text
                }
            }
        }

        guard !merged.isEmpty, merged.values.contains(where: { !$0.isEmpty }) else {
            throw AITranslationError.malformedResponse
        }

        let overlay = AITranslationOverlay(
            mode: mode,
            targetLanguageCode: cleanSettings.targetLanguage.resolvedBCP47,
            providerName: cleanSettings.provider.shortName,
            modelName: cleanSettings.model(for: mode),
            usedWebSearch: usedWebSearch,
            fromCache: false,
            translations: merged
        )
        writeRecord(CachedAITranslationRecord(savedAt: Date(), overlay: overlay), forKey: key)
        return overlay
    }

    func cacheByteCount() -> Int64 {
        guard let dir = try? resolveCacheDirectory(create: false),
              let urls = try? FileManager.default.contentsOfDirectory(
                  at: dir,
                  includingPropertiesForKeys: [.fileSizeKey],
                  options: [.skipsHiddenFiles]
              )
        else { return 0 }
        return urls.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    func clearCache() throws {
        guard let dir = try? resolveCacheDirectory(create: false),
              FileManager.default.fileExists(atPath: dir.path)
        else { return }
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        for url in urls {
            try FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Helpers

    private static func buildSearchQueryHint(track: TrackIdentity?, candidate: LyricCandidate) -> String {
        let title = (track?.title.isEmpty == false ? track?.title : nil) ?? candidate.title
        let artist = ((track?.artists.isEmpty == false ? track?.artists : nil) ?? candidate.artists).first ?? ""
        let album = (track?.album.isEmpty == false ? track?.album : nil) ?? candidate.album
        return [title, artist, album, "lyrics meaning album concept"]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func cacheKey(
        for lines: [IndexedSourceLine],
        document: LyricsDocument,
        track: TrackIdentity?,
        settings: AITranslationSettings,
        mode: AITranslationMode
    ) -> String {
        let contentHash = AITranslationLyricMapper.contentHash(lines: lines, track: track, candidate: document.candidate)
        let targetCode = settings.targetLanguage.resolvedBCP47
        let fingerprint = settings.promptFingerprint(for: mode)
        let raw = "\(contentHash)|\(mode.rawValue)|\(targetCode)|\(fingerprint)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func resolveCacheDirectory(create: Bool) throws -> URL {
        let dir: URL
        if let customCacheDirectory {
            dir = customCacheDirectory
        } else {
            guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                throw CocoaError(.fileNoSuchFile)
            }
            dir = appSupport.appendingPathComponent("AITranslationCache", isDirectory: true)
        }
        if create && !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableDir = dir
            try? mutableDir.setResourceValues(values)
        }
        return dir
    }

    private func readRecord(forKey key: String) -> CachedAITranslationRecord? {
        guard let dir = try? resolveCacheDirectory(create: false) else { return nil }
        let fileURL = dir.appendingPathComponent("\(key).json")
        guard let data = try? Data(contentsOf: fileURL),
              let record = try? JSONDecoder().decode(CachedAITranslationRecord.self, from: data),
              record.version == 1
        else { return nil }
        return record
    }

    private func writeRecord(_ record: CachedAITranslationRecord, forKey key: String) {
        guard let dir = try? resolveCacheDirectory(create: true),
              let data = try? JSONEncoder().encode(record)
        else { return }
        let fileURL = dir.appendingPathComponent("\(key).json")
        try? data.write(to: fileURL, options: .atomic)
        pruneIfNeeded(in: dir)
    }

    private func pruneIfNeeded(in dir: URL) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        struct Entry { let url: URL; let size: Int64; let date: Date }
        var entries: [Entry] = []
        var totalSize: Int64 = 0
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            let date = values?.contentModificationDate ?? .distantPast
            entries.append(Entry(url: url, size: size, date: date))
            totalSize += size
        }
        guard totalSize > Self.maximumCacheBytes else { return }
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            guard totalSize > Self.maximumCacheBytes else { break }
            if (try? FileManager.default.removeItem(at: entry.url)) != nil {
                totalSize -= entry.size
            }
        }
    }
}
