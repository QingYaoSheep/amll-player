import Foundation
import MusicKit

@MainActor
final class AppleMusicLibrary: MusicLibraryMutating {
    private let session: AppleMusicSession
    private let playback: AppleMusicPlayback
    private let catalog: AppleMusicCatalog

    init(session: AppleMusicSession, playback: AppleMusicPlayback, catalog: AppleMusicCatalog) {
        self.session = session; self.playback = playback; self.catalog = catalog
    }

    func favorite(_ item: MusicCatalogItem) async throws {
        try requireLibrary()
        guard item.service == .appleMusic, session.currentState.capabilities.canFavorite, let kind = item.kind,
              [.track, .album, .playlist, .artist].contains(kind) else { throw MusicServiceError.unsupportedOperation }
        let context = session.connectionID
        let targetScope: MusicResourceScope = (kind == .artist && item.scope == .library && item.catalogID != nil) ? .catalog : item.scope
        let targetID = (kind == .artist && item.scope == .library) ? (item.catalogID ?? item.spotifyID) : item.spotifyID
        let type = (targetScope == .library ? "library-" : "") + kind.appleType
        _ = try await session.api.send(AppleMusicAPI.request("/v1/me/favorites", parameters: [
            .init(name: "ids[\(type)]", value: targetID),
        ], method: "POST"))
        try check(context)
        // Do not fabricate inFavorites from an accepted response. The UI reloads
        // official state; library propagation may not be immediate.
    }

    func addToLibrary(_ item: MusicCatalogItem) async throws {
        try requireLibrary()
        guard item.service == .appleMusic, let kind = item.kind, item.scope == .catalog,
              [.track, .album, .playlist, .musicVideo].contains(kind) else { throw MusicServiceError.unsupportedOperation }
        let context = session.connectionID
        _ = try await session.api.send(AppleMusicAPI.request("/v1/me/library", parameters: [
            .init(name: "ids[\(kind.appleType)]", value: item.spotifyID),
        ], method: "POST"))
        try check(context)
    }

    func createPlaylist(name: String, description: String) async throws -> MusicCatalogItem {
        try requireLibrary()
        let context = session.connectionID
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw MusicCatalogError.invalidResponse }
        if session.mode == .webAlternative {
            var attributes: [String: Any] = ["name": trimmedName]
            let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedDescription.isEmpty {
                attributes["description"] = trimmedDescription
            }
            let body = try JSONSerialization.data(withJSONObject: ["attributes": attributes])
            let request = try AppleMusicAPI.request("/v1/me/library/playlists", method: "POST", body: body)
            let data = try await session.api.send(request)
            try check(context)
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let rows = root?["data"] as? [[String: Any]],
                  let first = rows.first,
                  let id = first["id"] as? String,
                  !id.isEmpty
            else {
                throw MusicCatalogError.invalidResponse
            }
            catalog.registerCreatedPlaylist(id)
            if var decoded = AppleMusicCatalogDecoder.item(first, editableIDs: [id]) {
                decoded.libraryWritable = true
                decoded.editablePlaylist = false
                return decoded
            }
            return .init(
                spotifyID: id,
                kind: .playlist,
                name: trimmedName,
                subtitle: "",
                artworkURL: nil,
                availability: .available,
                playlist: MusicPlaylist(ownerName: nil, description: trimmedDescription.isEmpty ? nil : trimmedDescription, total: 0),
                service: .appleMusic,
                scope: .library,
                editablePlaylist: false,
                libraryWritable: true
            )
        }
        let playlist = try await MusicLibrary.shared.createPlaylist(name: name, description: description)
        try check(context)
        catalog.registerCreatedPlaylist(playlist.id.rawValue)
        return .init(spotifyID: playlist.id.rawValue, kind: .playlist, name: playlist.name,
                     subtitle: playlist.curatorName ?? "", artworkURL: playlist.artwork?.url(width: 1000, height: 1000),
                     availability: .available, service: .appleMusic, scope: .library,
                     publicURL: playlist.url, editablePlaylist: true, libraryWritable: true)
    }

    func append(_ item: MusicCatalogItem, to playlist: MusicCatalogItem) async throws {
        try requireLibrary()
        guard playlist.libraryWritable || playlist.editablePlaylist,
              let target = playlist.resource, target.scope == .library, target.kind == .playlist,
              let resource = item.resource, resource.kind == .track else { throw MusicServiceError.unsupportedOperation }
        let context = session.connectionID
        if session.mode == .webAlternative {
            let entry: [String: String]
            if let catalogID = AppleMusicLocalLibraryStore.validStoreID(
                item.catalogID ?? (resource.scope == .catalog ? resource.rawValue : nil)
            ) {
                entry = ["id": catalogID, "type": "songs"]
            } else if resource.scope == .library,
                      !resource.rawValue.hasPrefix(AppleMusicLocalLibraryStore.localIDPrefix)
            {
                entry = ["id": resource.rawValue, "type": "library-songs"]
            } else {
                throw MusicServiceError.unsupportedOperation
            }
            let storefront = session.currentState.storefront ?? "us"
            let path = try AppleMusicAPI.resourcePath(target, storefront: storefront) + "/tracks"
            let body = try JSONSerialization.data(withJSONObject: ["data": [entry]])
            let request = try AppleMusicAPI.request(path, method: "POST", body: body)
            _ = try await session.api.send(request)
            try check(context)
            return
        }
        let song = try await playback.resolveSong(resource)
        let list = try await playback.resolvePlaylist(target)
        try check(context)
        _ = try await MusicLibrary.shared.add(song, to: list)
        try check(context)
    }

    func editPlaylist(_ playlist: MusicCatalogItem, name: String, description: String, entries: [MusicCatalogItem]?) async throws {
        try requireLibrary()
        if session.mode == .webAlternative {
            throw MusicServiceError.musicFailure(
                String(localized: "免会员模式暂不支持编辑已有歌单内的曲目顺序或删除条目，请切换至官方 MusicKit 模式或在系统“音乐”App 中编辑。")
            )
        }
        guard playlist.editablePlaylist, catalog.isCreatedPlaylist(playlist.spotifyID),
              let resource = playlist.resource, resource.scope == .library else { throw MusicServiceError.unsupportedOperation }
        let context = session.connectionID
        let list = try await playback.resolvePlaylist(resource)
        if let entries {
            var songs: [Song] = []
            for entry in entries {
                guard let resource = entry.resource, resource.kind == .track else { throw MusicServiceError.unsupportedOperation }
                try await songs.append(playback.resolveSong(resource))
                try check(context)
            }
            _ = try await MusicLibrary.shared.edit(list, name: name, description: description, items: songs)
        } else {
            try check(context)
            _ = try await MusicLibrary.shared.edit(list, name: name, description: description)
        }
        try check(context)
    }

    private func requireLibrary() throws {
        try session.requireCatalog()
        guard session.currentState.capabilities.canModifyLibrary else { throw MusicServiceError.cloudLibraryRequired }
    }

    private func check(_ context: UUID) throws {
        try Task.checkCancellation()
        guard context == session.connectionID, session.currentState.connected, session.currentState.capabilities.canModifyLibrary else { throw CancellationError() }
    }
}
