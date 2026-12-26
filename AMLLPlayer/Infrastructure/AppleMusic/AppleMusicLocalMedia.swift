import Foundation
import MediaPlayer
import UIKit

/// Zero-MusicKit authorization adapter backed by `MPMediaLibrary`.
/// Works with free Apple ID signing and sideloaded installs as long as
/// `NSAppleMusicUsageDescription` is declared in Info.plist.
@MainActor
struct AppleMusicMediaLibraryAccount: AppleMusicAccountChecking {
    var authorization: MusicAuthorizationState {
        switch MPMediaLibrary.authorizationStatus() {
        case .authorized: .authorized
        case .denied: .denied
        case .restricted: .restricted
        case .notDetermined: .notDetermined
        @unknown default: .restricted
        }
    }

    func requestAuthorization() async {
        _ = await MPMediaLibrary.requestAuthorization()
    }

    func subscription() async throws -> MusicServiceCapabilities {
        MusicServiceCapabilities(canBrowse: true, canPlayCatalog: true, usesSystemRoutes: true)
    }

    var subscriptionUpdates: AsyncStream<MusicServiceCapabilities> {
        AsyncStream { $0.finish() }
    }
}

/// Read-only `MPMediaQuery` backing store for local and downloaded libraries,
/// offline browsing, local search, and `MPMediaItem` playback resolution.
@MainActor
final class AppleMusicLocalLibraryStore {
    nonisolated static let localIDPrefix = "mp."
    static let pageSize = 25

    nonisolated static func persistentID(from rawID: String) -> MPMediaEntityPersistentID? {
        guard rawID.hasPrefix(localIDPrefix) else { return nil }
        let value = rawID.dropFirst(localIDPrefix.count)
        guard !value.isEmpty else { return nil }
        return MPMediaEntityPersistentID(value)
    }

    nonisolated static func validStoreID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "0" else { return nil }
        return trimmed
    }

    nonisolated static func localID(for persistentID: MPMediaEntityPersistentID) -> String {
        localIDPrefix + String(persistentID)
    }

    func page(
        section: MusicLibrarySection,
        ascending: Bool,
        next: URL?,
        context: UUID,
        editableIDs: Set<String> = []
    ) throws -> MusicPage<MusicCatalogRow> {
        let offset = try parseCursor(next, context: context, prefix: [section.rawValue, String(ascending)])
        let items: [MusicCatalogItem]
        switch section {
        case .savedTracks:
            items = loadSongs(downloadedOnly: false, ascending: ascending)
        case .downloaded:
            items = loadSongs(downloadedOnly: true, ascending: ascending)
        case .savedAlbums:
            items = loadAlbums(ascending: ascending)
        case .followedArtists:
            items = loadArtists(ascending: ascending)
        case .playlists:
            items = loadPlaylists(ascending: ascending, editableIDs: editableIDs)
        default:
            throw MusicCatalogError.unavailable
        }
        return slice(items, offset: offset, context: context, prefix: [section.rawValue, String(ascending)])
    }

    func search(
        term: String,
        kind: MusicCatalogKind,
        next: URL?,
        context: UUID
    ) throws -> MusicPage<MusicCatalogRow> {
        let offset = try parseCursor(next, context: context, prefix: ["search-\(kind.rawValue)"])
        let needle = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return MusicPage(items: [], next: nil, total: 0)
        }
        func matches(_ candidate: String?) -> Bool {
            guard let candidate, !candidate.isEmpty else { return false }
            return candidate.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        let filtered: [MusicCatalogItem]
        switch kind {
        case .track:
            filtered = loadSongs(downloadedOnly: false, ascending: true)
                .filter { matches($0.name) || matches($0.subtitle) || matches($0.albumName) }
        case .album:
            filtered = loadAlbums(ascending: true)
                .filter { matches($0.name) || matches($0.subtitle) }
        case .artist:
            filtered = loadArtists(ascending: true)
                .filter { matches($0.name) }
        case .playlist:
            filtered = loadPlaylists(ascending: true, editableIDs: [])
                .filter { matches($0.name) || matches($0.subtitle) }
        case .station, .musicVideo:
            filtered = []
        }
        return slice(filtered, offset: offset, context: context, prefix: ["search-\(kind.rawValue)"])
    }

    func detail(resource: MusicResourceID) -> MusicCatalogDetail? {
        guard let persistentID = Self.persistentID(from: resource.rawValue) else { return nil }
        switch resource.kind {
        case .track:
            guard let song = findSong(persistentID: persistentID) else { return nil }
            let item = catalogItem(for: song)
            return MusicCatalogDetail(item: item, children: nil, availability: item.availability)
        case .album:
            guard let collection = findCollection(kind: .album, persistentID: persistentID) else { return nil }
            let item = catalogItem(forAlbum: collection)
            return MusicCatalogDetail(
                item: item,
                children: .resourceChildren(resource),
                availability: item.availability
            )
        case .artist:
            guard let collection = findCollection(kind: .artist, persistentID: persistentID) else { return nil }
            let item = catalogItem(forArtist: collection)
            return MusicCatalogDetail(
                item: item,
                children: .resourceChildren(resource),
                availability: item.availability
            )
        case .playlist:
            guard let collection = findCollection(kind: .playlist, persistentID: persistentID) else { return nil }
            let item = catalogItem(forPlaylist: collection, editableIDs: [])
            return MusicCatalogDetail(
                item: item,
                children: .resourceChildren(resource),
                availability: item.availability
            )
        case .station, .musicVideo:
            return nil
        }
    }

    func children(
        resource: MusicResourceID,
        next: URL?,
        context: UUID
    ) throws -> MusicPage<MusicCatalogRow> {
        guard let persistentID = Self.persistentID(from: resource.rawValue) else {
            throw MusicCatalogError.unavailable
        }
        let cursorPrefix = ["children", resource.kind.rawValue, resource.rawValue]
        let offset = try parseCursor(next, context: context, prefix: cursorPrefix)
        let items: [MusicCatalogItem]
        switch resource.kind {
        case .album, .playlist:
            guard let collection = findCollection(kind: resource.kind, persistentID: persistentID) else {
                throw MusicCatalogError.unavailable
            }
            items = collection.items.map(catalogItem(for:))
        case .artist:
            let query = MPMediaQuery.albums()
            query.addFilterPredicate(
                MPMediaPropertyPredicate(value: NSNumber(value: persistentID), forProperty: MPMediaItemPropertyArtistPersistentID)
            )
            items = (query.collections ?? []).map(catalogItem(forAlbum:)).sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        default:
            throw MusicCatalogError.unavailable
        }
        return slice(items, offset: offset, context: context, prefix: cursorPrefix, preservePositions: resource.kind != .artist)
    }

    func findSong(persistentID: MPMediaEntityPersistentID) -> MPMediaItem? {
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(
            MPMediaPropertyPredicate(value: NSNumber(value: persistentID), forProperty: MPMediaItemPropertyPersistentID)
        )
        return query.items?.first
    }

    func findSong(catalogID: String) -> MPMediaItem? {
        guard let storeID = Self.validStoreID(catalogID) else { return nil }
        let query = MPMediaQuery.songs()
        return query.items?.first { Self.validStoreID($0.playbackStoreID) == storeID }
    }

    func findSong(title: String, artist: String) -> MPMediaItem? {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTitle.isEmpty else { return nil }
        let normalizedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(
            MPMediaPropertyPredicate(value: normalizedTitle, forProperty: MPMediaItemPropertyTitle, comparisonType: .equalTo)
        )
        let candidates = query.items ?? []
        if !normalizedArtist.isEmpty,
           let exact = candidates.first(where: {
               ($0.artist ?? "").localizedCaseInsensitiveCompare(normalizedArtist) == .orderedSame
           })
        {
            return exact
        }
        return candidates.first
    }

    func findCollection(kind: MusicCatalogKind, persistentID: MPMediaEntityPersistentID) -> MPMediaItemCollection? {
        switch kind {
        case .album:
            let query = MPMediaQuery.albums()
            query.addFilterPredicate(
                MPMediaPropertyPredicate(value: NSNumber(value: persistentID), forProperty: MPMediaItemPropertyAlbumPersistentID)
            )
            return query.collections?.first
        case .playlist:
            let query = MPMediaQuery.playlists()
            query.addFilterPredicate(
                MPMediaPropertyPredicate(value: NSNumber(value: persistentID), forProperty: MPMediaPlaylistPropertyPersistentID)
            )
            return query.collections?.first
        case .artist:
            let query = MPMediaQuery.artists()
            query.addFilterPredicate(
                MPMediaPropertyPredicate(value: NSNumber(value: persistentID), forProperty: MPMediaItemPropertyArtistPersistentID)
            )
            return query.collections?.first
        default:
            return nil
        }
    }

    func findCollection(kind: MusicCatalogKind, name: String, subtitle: String) -> MPMediaItemCollection? {
        let targetName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetName.isEmpty else { return nil }
        let targetSubtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .album:
            let query = MPMediaQuery.albums()
            let matches = (query.collections ?? []).filter {
                ($0.representativeItem?.albumTitle ?? "").localizedCaseInsensitiveCompare(targetName) == .orderedSame
            }
            if !targetSubtitle.isEmpty,
               let exact = matches.first(where: {
                   let rep = $0.representativeItem
                   let artist = rep?.albumArtist ?? rep?.artist ?? ""
                   return artist.localizedCaseInsensitiveCompare(targetSubtitle) == .orderedSame
               })
            {
                return exact
            }
            return matches.first
        case .playlist:
            let query = MPMediaQuery.playlists()
            return (query.collections ?? []).first { collection in
                guard let playlist = collection as? MPMediaPlaylist else { return false }
                return (playlist.name ?? "").localizedCaseInsensitiveCompare(targetName) == .orderedSame
            }
        default:
            return nil
        }
    }

    private func loadSongs(downloadedOnly: Bool, ascending: Bool) -> [MusicCatalogItem] {
        let query = MPMediaQuery.songs()
        if downloadedOnly {
            query.addFilterPredicate(
                MPMediaPropertyPredicate(value: false, forProperty: MPMediaItemPropertyIsCloudItem)
            )
        }
        let items = (query.items ?? []).map(catalogItem(for:))
        return sort(items, ascending: ascending)
    }

    private func loadAlbums(ascending: Bool) -> [MusicCatalogItem] {
        let items = (MPMediaQuery.albums().collections ?? []).map(catalogItem(forAlbum:))
        return sort(items, ascending: ascending)
    }

    private func loadArtists(ascending: Bool) -> [MusicCatalogItem] {
        let items = (MPMediaQuery.artists().collections ?? []).map(catalogItem(forArtist:))
        return sort(items, ascending: ascending)
    }

    private func loadPlaylists(ascending: Bool, editableIDs: Set<String>) -> [MusicCatalogItem] {
        let items = (MPMediaQuery.playlists().collections ?? []).map {
            catalogItem(forPlaylist: $0, editableIDs: editableIDs)
        }
        return sort(items, ascending: ascending)
    }

    private func sort(_ items: [MusicCatalogItem], ascending: Bool) -> [MusicCatalogItem] {
        items.sorted { lhs, rhs in
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if order == .orderedSame {
                return ascending ? lhs.spotifyID < rhs.spotifyID : lhs.spotifyID > rhs.spotifyID
            }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    private func catalogItem(for item: MPMediaItem) -> MusicCatalogItem {
        let id = Self.localID(for: item.persistentID)
        let title = item.title ?? String(localized: "未知歌曲")
        let artist = item.artist ?? item.albumArtist ?? ""
        let storeID = Self.validStoreID(item.playbackStoreID)
        let durationMS = item.playbackDuration.isFinite && item.playbackDuration > 0
            ? Int((item.playbackDuration * 1000).rounded())
            : 0
        return MusicCatalogItem(
            spotifyID: id,
            kind: .track,
            name: title,
            subtitle: artist,
            artworkURL: nil,
            availability: .available,
            track: MusicTrack(
                durationMS: durationMS,
                artists: [MusicArtist(id: "", name: artist)],
                album: nil,
                isrc: nil
            ),
            service: .appleMusic,
            scope: .library,
            publicURL: nil,
            catalogID: storeID,
            albumName: item.albumTitle
        )
    }

    private func catalogItem(forAlbum collection: MPMediaItemCollection) -> MusicCatalogItem {
        let rep = collection.representativeItem
        let id = Self.localID(for: rep?.albumPersistentID ?? collection.persistentID)
        let title = rep?.albumTitle ?? String(localized: "未知专辑")
        let artist = rep?.albumArtist ?? rep?.artist ?? ""
        return MusicCatalogItem(
            spotifyID: id,
            kind: .album,
            name: title,
            subtitle: artist,
            artworkURL: nil,
            availability: .available,
            service: .appleMusic,
            scope: .library,
            albumTrackCount: collection.count
        )
    }

    private func catalogItem(forArtist collection: MPMediaItemCollection) -> MusicCatalogItem {
        let rep = collection.representativeItem
        let id = Self.localID(for: rep?.artistPersistentID ?? collection.persistentID)
        let name = rep?.artist ?? rep?.albumArtist ?? String(localized: "未知歌手")
        return MusicCatalogItem(
            spotifyID: id,
            kind: .artist,
            name: name,
            subtitle: "",
            artworkURL: nil,
            availability: .metadataOnly,
            service: .appleMusic,
            scope: .library
        )
    }

    private func catalogItem(forPlaylist collection: MPMediaItemCollection, editableIDs: Set<String>) -> MusicCatalogItem {
        let playlist = collection as? MPMediaPlaylist
        let id = Self.localID(for: playlist?.persistentID ?? collection.persistentID)
        let name = playlist?.name ?? String(localized: "未命名歌单")
        let author = playlist?.authorDisplayName ?? ""
        let description = playlist?.descriptionText
        return MusicCatalogItem(
            spotifyID: id,
            kind: .playlist,
            name: name,
            subtitle: author,
            artworkURL: nil,
            availability: .available,
            playlist: MusicPlaylist(ownerName: author.isEmpty ? nil : author, description: description, total: collection.count),
            service: .appleMusic,
            scope: .library,
            editablePlaylist: editableIDs.contains(id)
        )
    }

    private func parseCursor(_ next: URL?, context: UUID, prefix: [String]) throws -> Int {
        guard let next else { return 0 }
        let parts = next.path.split(separator: "/").map(String.init)
        guard next.scheme == "amll-library",
              next.host == context.uuidString.lowercased(),
              parts.count == prefix.count + 1,
              Array(parts.dropLast()) == prefix,
              let offset = Int(parts.last ?? ""),
              offset >= 0
        else {
            throw MusicCatalogError.invalidResponse
        }
        return offset
    }

    private func slice(
        _ items: [MusicCatalogItem],
        offset: Int,
        context: UUID,
        prefix: [String],
        preservePositions: Bool = false
    ) -> MusicPage<MusicCatalogRow> {
        guard offset < items.count else {
            return MusicPage(items: [], next: nil, total: items.count)
        }
        let end = min(items.count, offset + Self.pageSize)
        let rows = items[offset ..< end].enumerated().map { idx, item in
            let pos = preservePositions ? offset + idx : nil
            let rowID = pos.map { "\(item.id):\($0)" } ?? item.id
            return MusicCatalogRow(id: rowID, item: item, position: pos)
        }
        let nextURL: URL?
        if end < items.count {
            let path = (prefix + [String(end)]).joined(separator: "/")
            nextURL = URL(string: "amll-library://\(context.uuidString.lowercased())/\(path)")
        } else {
            nextURL = nil
        }
        return MusicPage(items: rows, next: nextURL, total: items.count)
    }
}
