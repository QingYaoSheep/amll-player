import CryptoKit
import Foundation
import SwiftData

enum TrackAITranslationOverride: String, Codable, Equatable, Sendable {
    case original
    case direct
    case deep
}

struct LyricsSelection: Codable, Equatable, Sendable {
    var candidate: LyricCandidate? = nil
    var offset: Double = 0
    var aiTranslationOverride: TrackAITranslationOverride? = nil

    func validated() -> Self {
        var value = self
        value.offset = offset.isFinite ? max(-10, min(10, offset)) : 0
        return value
    }
}

struct LyricsCacheEntry: Codable, Sendable {
    var track: TrackIdentity
    var payload: LyricsAssetBundle
    var document: LyricsDocument
    var savedAt: Date
    var parserVersion: Int = LyricsDocument.parserVersion
    func isFresh(days: Int, now: Date = Date()) -> Bool {
        days == 0 || now.timeIntervalSince(savedAt) < Double(days) * 86400
    }
}

@MainActor
protocol LyricsCacheProviding {
    func read(track: TrackIdentity, source: LyricsSource, settings: LyricsSettings) throws -> LyricsCacheEntry?
    func save(_ entry: LyricsCacheEntry, settings: LyricsSettings) throws
    func selection(for trackID: String) throws -> LyricsSelection
    func savedSelections() throws -> [String: LyricsSelection]
    func saveSelection(_ value: LyricsSelection, for trackID: String) throws
    var cachedByteCount: Int64? { get }
    func clearLyrics() throws
    func resetSelections() throws
}

extension LyricsCacheProviding { var cachedByteCount: Int64? { nil } }

@Model
final class StoredLyrics {
    @Attribute(.unique) var key: String
    var scope: String
    var data: Data
    init(key: String, scope: String, data: Data) {
        self.key = key; self.scope = scope; self.data = data
    }
}

@Model
final class StoredLyricsSelection {
    @Attribute(.unique) var trackID: String
    var data: Data
    init(trackID: String, data: Data) {
        self.trackID = trackID; self.data = data
    }
}

@MainActor
final class SwiftDataLyricsCache: LyricsCacheProviding {
    private let container: ModelContainer
    private let inMemory: Bool
    private static let maximumStoredEntries = 2_000
    private var context: ModelContext {
        container.mainContext
    }

    init(inMemory: Bool = false) throws {
        self.inMemory = inMemory
        if !inMemory, let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try FileManager.default.createDirectory(at: applicationSupport, withIntermediateDirectories: true)
        }
        let schema = Schema([StoredLyrics.self, StoredLyricsSelection.self])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration("Lyrics-v1", schema: schema, isStoredInMemoryOnly: inMemory)])
        context.autosaveEnabled = false
        if !inMemory {
            Self.excludeStoreFromBackup()
        }
    }

    static func removeCorruptStoreFiles() {
        guard let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        for suffix in ["", ".store", ".sqlite", ".sqlite-wal", ".sqlite-shm", ".store-wal", ".store-shm"] {
            let url = applicationSupport.appendingPathComponent("Lyrics-v1" + suffix)
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func excludeStoreFromBackup() {
        guard let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        for url in (try? FileManager.default.contentsOfDirectory(at: applicationSupport, includingPropertiesForKeys: nil)) ?? []
        where url.lastPathComponent.hasPrefix("Lyrics-v1") {
            var mutable = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? mutable.setResourceValues(values)
        }
    }

    private func scope(_ track: TrackIdentity, _ source: LyricsSource, _ settings: LyricsSettings) -> String {
        let components = [track.spotifyID, source.rawValue, settings.storefront, settings.language]
        let bytes = (try? JSONEncoder().encode(components)) ?? Data()
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    func read(track: TrackIdentity, source: LyricsSource, settings: LyricsSettings) throws -> LyricsCacheEntry? {
        let scope = scope(track, source, settings)
        let rows = try context.fetch(FetchDescriptor<StoredLyrics>(predicate: #Predicate { $0.scope == scope }))
        guard let stored = rows.first else { return nil }
        guard var entry = try? JSONDecoder().decode(LyricsCacheEntry.self, from: stored.data), entry.track.spotifyID == track.spotifyID,
              entry.document.candidate.source == source else { throw LyricsError.cache }
        if entry.parserVersion != LyricsDocument.parserVersion {
            entry.document = try entry.payload.parse(candidate: entry.document.candidate, duration: track.duration)
            entry.parserVersion = LyricsDocument.parserVersion
            try save(entry, settings: settings)
        }
        return entry
    }

    func save(_ entry: LyricsCacheEntry, settings: LyricsSettings) throws {
        let scope = scope(entry.track, entry.document.candidate.source, settings)
        let data = try JSONEncoder().encode(entry)
        do {
            for old in try context.fetch(FetchDescriptor<StoredLyrics>(predicate: #Predicate { $0.scope == scope })) {
                context.delete(old)
            }
            context.insert(StoredLyrics(key: scope + ":\(LyricsDocument.parserVersion)", scope: scope, data: data))
            let total = (try? context.fetchCount(FetchDescriptor<StoredLyrics>())) ?? 0
            if total > Self.maximumStoredEntries {
                let overflow = total - Self.maximumStoredEntries
                if let all = try? context.fetch(FetchDescriptor<StoredLyrics>()) {
                    for row in all.prefix(overflow) {
                        context.delete(row)
                    }
                }
            }
            try context.save()
            if !inMemory {
                Self.excludeStoreFromBackup()
            }
        } catch { context.rollback(); throw LyricsError.cache }
    }

    func selection(for trackID: String) throws -> LyricsSelection {
        guard let stored = try context.fetch(FetchDescriptor<StoredLyricsSelection>(predicate: #Predicate { $0.trackID == trackID })).first else { return LyricsSelection() }
        return try decodeSelection(stored)
    }

    func savedSelections() throws -> [String: LyricsSelection] {
        let rows = try context.fetch(FetchDescriptor<StoredLyricsSelection>())
        return try rows.reduce(into: [:]) { result, stored in
            result[stored.trackID] = try decodeSelection(stored)
        }
    }

    private func decodeSelection(_ stored: StoredLyricsSelection) throws -> LyricsSelection {
        guard let value = try? JSONDecoder().decode(LyricsSelection.self, from: stored.data) else { throw LyricsError.cache }
        return value.validated()
    }

    func saveSelection(_ value: LyricsSelection, for trackID: String) throws {
        let data = try JSONEncoder().encode(value)
        do {
            if let stored = try context.fetch(FetchDescriptor<StoredLyricsSelection>(predicate: #Predicate { $0.trackID == trackID })).first {
                stored.data = data
            } else {
                context.insert(StoredLyricsSelection(trackID: trackID, data: data))
            }
            try context.save()
        } catch { context.rollback(); throw LyricsError.cache }
    }

    var cachedByteCount: Int64? {
        if inMemory {
            guard let values = try? context.fetch(FetchDescriptor<StoredLyrics>()) else { return nil }
            return values.reduce(0) { $0 + Int64($1.data.count) }
        }
        guard let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let files = try? FileManager.default.contentsOfDirectory(at: applicationSupport,
                                                                       includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return nil }
        return files.filter { $0.lastPathComponent.hasPrefix("Lyrics-v1") }.reduce(0) { sum, url in
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { return sum }
            return sum + Int64(values.fileSize ?? 0)
        }
    }

    func clearLyrics() throws {
        do { try context.delete(model: StoredLyrics.self); try context.save() }
        catch { context.rollback(); throw LyricsError.cache }
    }

    func resetSelections() throws {
        // Keep offsets; this operation only resets manually chosen matches.
        do {
            for stored in try context.fetch(FetchDescriptor<StoredLyricsSelection>()) {
                var selection = (try? JSONDecoder().decode(LyricsSelection.self, from: stored.data)) ?? LyricsSelection()
                selection.candidate = nil; stored.data = try JSONEncoder().encode(selection)
            }
            try context.save()
        } catch { context.rollback(); throw LyricsError.cache }
    }
}

/// Nonfatal fallback if the on-disk SwiftData store cannot be opened; never deletes it.
@MainActor
final class MemoryLyricsCache: LyricsCacheProviding {
    var entries: [String: LyricsCacheEntry] = [:]
    var selections: [String: LyricsSelection] = [:]
    private func key(_ id: String, _ source: LyricsSource, _ settings: LyricsSettings) -> String {
        [id, source.rawValue, settings.storefront, settings.language].joined(separator: "\u{1f}")
    }

    func read(track: TrackIdentity, source: LyricsSource, settings: LyricsSettings) throws -> LyricsCacheEntry? {
        let cacheKey = key(track.spotifyID, source, settings)
        guard var entry = entries[cacheKey] else { return nil }
        guard entry.track.spotifyID == track.spotifyID,
              entry.document.candidate.source == source else { throw LyricsError.cache }
        if entry.parserVersion != LyricsDocument.parserVersion {
            entry.document = try entry.payload.parse(candidate: entry.document.candidate, duration: track.duration)
            entry.parserVersion = LyricsDocument.parserVersion
            entries[cacheKey] = entry
        }
        return entry
    }

    func save(_ entry: LyricsCacheEntry, settings: LyricsSettings) throws {
        entries[key(entry.track.spotifyID, entry.document.candidate.source, settings)] = entry
    }

    func selection(for trackID: String) throws -> LyricsSelection {
        selections[trackID] ?? LyricsSelection()
    }

    func savedSelections() throws -> [String: LyricsSelection] {
        selections.mapValues { $0.validated() }
    }

    func saveSelection(_ value: LyricsSelection, for trackID: String) throws {
        selections[trackID] = value
    }

    func clearLyrics() throws {
        entries.removeAll()
    }

    func resetSelections() throws {
        for key in Array(selections.keys) {
            selections[key]?.candidate = nil
        }
    }
}
