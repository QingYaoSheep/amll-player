import SwiftUI

/// Programmatic route pusher injected by each tab's `NavigationStack(path:)`
/// so menus and context menus inside rows can push albums or artist profiles.
struct CatalogNavigateAction: Sendable {
    let perform: @MainActor (CatalogRoute) -> Void

    @MainActor
    func callAsFunction(_ route: CatalogRoute) {
        perform(route)
    }
}

private struct CatalogNavigateEnvironmentKey: EnvironmentKey {
    static let defaultValue: CatalogNavigateAction? = nil
}

extension EnvironmentValues {
    var catalogNavigate: CatalogNavigateAction? {
        get { self[CatalogNavigateEnvironmentKey.self] }
        set { self[CatalogNavigateEnvironmentKey.self] = newValue }
    }
}

/// Lightweight floating Liquid Glass feedback toast for quick track/artist mutations.
@MainActor
@Observable
final class MusicActionToastCenter {
    static let shared = MusicActionToastCenter()

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let symbol: String
    }

    private(set) var current: Toast?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    private init() {}

    func show(_ message: String, symbol: String = "checkmark.circle.fill") {
        dismissTask?.cancel()
        current = Toast(message: message, symbol: symbol)
        dismissTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(1800))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.current = nil
        }
    }
}

struct MusicActionToastOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let center = MusicActionToastCenter.shared

    var body: some View {
        Group {
            if let toast = center.current {
                HStack(spacing: 8) {
                    Image(systemName: toast.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MusicProductStyle.accent)
                    Text(toast.message)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .musicLiquidGlass(in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                .padding(.top, 12)
                .padding(.horizontal, 24)
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84), value: center.current)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

/// Pure matcher identifying whether a catalog track matches the active playback snapshot.
enum MusicTrackNowPlayingMatcher {
    static func isPlaying(_ item: MusicCatalogItem, snapshot: PlaybackSnapshot?) -> Bool {
        guard item.kind == .track, let current = snapshot?.item else { return false }
        guard current.service == item.service else { return false }
        if let itemURI = item.uri, itemURI == current.uri {
            return true
        }
        if let currentID = current.id, !currentID.isEmpty, currentID == item.spotifyID {
            return true
        }
        if let catalogID = item.catalogID, !catalogID.isEmpty,
           let currentCatalogID = current.catalogID, !currentCatalogID.isEmpty,
           catalogID == currentCatalogID
        {
            return true
        }
        return false
    }
}

/// Pure compact explicit badge matching Apple Music's rounded `E` mark.
struct MusicExplicitBadge: View {
    var body: some View {
        Text("E")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.secondary)
            .frame(width: 14, height: 14)
            .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
            .accessibilityLabel("儿童不宜内容")
    }
}

/// Resolves artist and album IDs for track-row actions, caching results in a bounded LRU.
/// Apple Music list rows often omit relationship IDs; this fetches track detail on demand.
@MainActor
final class MusicTrackActionResolver {
    static let shared = MusicTrackActionResolver()

    struct ResolvedRelations: Equatable, Sendable {
        let artists: [MusicArtist]
        let album: MusicAlbum?
    }

    private var cache: [String: ResolvedRelations] = [:]
    private var order: [String] = []
    private let capacity = 64

    init() {}

    func embeddedRelations(for item: MusicCatalogItem) -> ResolvedRelations {
        var artists: [MusicArtist] = []
        var seen = Set<String>()
        for candidate in item.artists + (item.track?.artists ?? []) {
            let id = candidate.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            artists.append(candidate)
        }
        let album: MusicAlbum?
        if let rawAlbum = item.track?.album, !rawAlbum.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            album = rawAlbum
        } else {
            album = nil
        }
        return ResolvedRelations(artists: artists, album: album)
    }

    func resolve(item: MusicCatalogItem, provider: any MusicCatalogProviding) async -> ResolvedRelations {
        let embedded = embeddedRelations(for: item)
        if !embedded.artists.isEmpty && embedded.album != nil {
            return embedded
        }
        if item.service != .appleMusic && (!embedded.artists.isEmpty || embedded.album != nil) {
            return embedded
        }
        if let hit = cache[item.id] {
            order.removeAll { $0 == item.id }
            order.append(item.id)
            return hit
        }

        var mergedArtists = embedded.artists
        var mergedAlbum = embedded.album
        var discoveredCatalogID = item.catalogID

        if let resource = item.resource, resource.kind == .track, resource.service == provider.service {
            if let detail = try? await provider.detail(resource: resource) {
                let fromDetail = embeddedRelations(for: detail.item)
                if mergedArtists.isEmpty { mergedArtists = fromDetail.artists }
                if mergedAlbum == nil { mergedAlbum = fromDetail.album }
                if discoveredCatalogID == nil || discoveredCatalogID?.isEmpty == true {
                    discoveredCatalogID = detail.item.catalogID
                }
            }
        }

        if item.service == .appleMusic,
           item.scope == .library,
           (mergedArtists.isEmpty || mergedAlbum == nil),
           let catalogID = discoveredCatalogID, !catalogID.isEmpty
        {
            let catalogResource = MusicResourceID(service: .appleMusic, kind: .track, scope: .catalog, rawValue: catalogID)
            if let detail = try? await provider.detail(resource: catalogResource) {
                let fromCatalog = embeddedRelations(for: detail.item)
                if mergedArtists.isEmpty { mergedArtists = fromCatalog.artists }
                if mergedAlbum == nil { mergedAlbum = fromCatalog.album }
            }
        }

        let result = ResolvedRelations(artists: mergedArtists, album: mergedAlbum)
        if !result.artists.isEmpty || result.album != nil {
            cache[item.id] = result
            order.removeAll { $0 == item.id }
            order.append(item.id)
            while order.count > capacity {
                let evicted = order.removeFirst()
                cache.removeValue(forKey: evicted)
            }
        }
        return result
    }
}

/// Shared four-section menu items used by both `TrackMoreMenuButton` and `.contextMenu`.
struct TrackContextMenuContent: View {
    @Bindable var model: AppModel
    let item: MusicCatalogItem
    var parentPlaylist: MusicCatalogItem? = nil
    let onChoosePlaylist: (MusicCatalogItem) -> Void
    let onRequireLogin: () -> Void
    let onFailure: (String) -> Void

    @Environment(\.catalogNavigate) private var catalogNavigate

    private var embedded: MusicTrackActionResolver.ResolvedRelations {
        MusicTrackActionResolver.shared.embeddedRelations(for: item)
    }

    private var displayArtistName: String {
        if let first = embedded.artists.first?.name, !first.isEmpty { return first }
        if let first = item.track?.artists.first?.name, !first.isEmpty { return first }
        let trimmed = item.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed
    }

    private var displayAlbumName: String? {
        if let name = embedded.album?.name, !name.isEmpty { return name }
        if let name = item.albumName, !name.isEmpty { return name }
        return nil
    }

    private var netEaseCachedLiked: Bool? {
        guard item.service == .netease else { return nil }
        return model.netEaseLibrary.cachedTrackFavoriteState(item) ?? item.inFavorites
    }

    var body: some View {
        // Section 1: Queue & Playlists
        Section {
            if item.canPlay {
                if item.service == .spotify {
                    Button {
                        performQueue(next: false, message: String(localized: "已加入播放队列"))
                    } label: {
                        Label("加入播放队列", systemImage: "text.append")
                    }
                } else {
                    Button {
                        performQueue(next: true, message: String(localized: "已设为接下来播放"))
                    } label: {
                        Label("插播（接下来播放）", systemImage: "text.insert")
                    }
                    Button {
                        performQueue(next: false, message: String(localized: "已加入待播列表"))
                    } label: {
                        Label("加入待播（最后播放）", systemImage: "text.append")
                    }
                }
            }

            if item.kind == .track {
                if (item.service == .appleMusic && model.appleMusicState.capabilities.canModifyLibrary)
                    || item.service == .netease
                {
                    Button {
                        guard model.isConnected(to: item.service) else { onRequireLogin(); return }
                        onChoosePlaylist(item)
                    } label: {
                        Label("添加到歌单", systemImage: "text.badge.plus")
                    }
                }
                if let parentPlaylist, item.service == .netease, parentPlaylist.libraryWritable, parentPlaylist.kind == .playlist {
                    Button(role: .destructive) {
                        Task {
                            do {
                                try await model.mutateNetEase { try await $0.remove(item, from: parentPlaylist) }
                                MusicActionToastCenter.shared.show(String(localized: "已从歌单移除"), symbol: "trash")
                            } catch is CancellationError {}
                            catch { onFailure(error.localizedDescription) }
                        }
                    } label: {
                        Label("从歌单移除此歌曲", systemImage: "trash")
                    }
                }
            }
        }

        // Section 2: Favorite Track, Favorite Artist & Add to Library
        Section {
            if item.service == .appleMusic {
                if [.track, .album, .playlist].contains(item.kind), model.appleMusicState.capabilities.canFavorite {
                    if item.inFavorites == true {
                        Label("已喜爱歌曲", systemImage: "star.fill")
                    } else {
                        Button {
                            favoriteAppleItem(item, message: String(localized: "已喜爱这首歌"))
                        } label: {
                            Label("喜爱这首歌", systemImage: "star")
                        }
                    }
                }
                if model.appleMusicState.capabilities.canFavorite, item.kind == .track {
                    favoriteArtistControl
                }
                if item.scope == .catalog, model.appleMusicState.capabilities.canModifyLibrary,
                   [.track, .album, .playlist, .musicVideo].contains(item.kind)
                {
                    Button {
                        guard model.isConnected(to: .appleMusic) else { onRequireLogin(); return }
                        Task {
                            do {
                                try await model.mutateAppleLibrary { try await $0.addToLibrary(item) }
                                MusicActionToastCenter.shared.show(String(localized: "已加入资料库"), symbol: "checkmark.circle.fill")
                            } catch is CancellationError {}
                            catch { onFailure(error.localizedDescription) }
                        }
                    } label: {
                        Label("加入资料库", systemImage: "plus")
                    }
                }
            } else if item.service == .netease {
                if [.track, .playlist].contains(item.kind) {
                    let liked = netEaseCachedLiked == true
                    Button {
                        toggleNetEaseTrackFavorite(currentlyLiked: liked)
                    } label: {
                        Label(liked ? String(localized: "取消喜爱歌曲") : String(localized: "喜爱这首歌"),
                              systemImage: liked ? "heart.fill" : "heart")
                    }
                }
                if item.kind == .track {
                    favoriteArtistControl
                }
            }
        }

        // Section 3: Go to Album / Go to Artist
        if catalogNavigate != nil, item.kind == .track {
            let showAlbum = embedded.album != nil || item.service == .appleMusic
            let showArtist = !embedded.artists.isEmpty || (item.service == .appleMusic && !displayArtistName.isEmpty)
            if showAlbum || showArtist {
                Section {
                    if showAlbum {
                        Button {
                            navigateToAlbum()
                        } label: {
                            let label = displayAlbumName.map { String(localized: "前往专辑 · \($0)") } ?? String(localized: "前往专辑")
                            Label(label, systemImage: "opticaldisc")
                        }
                    }
                    if showArtist {
                        if embedded.artists.count > 1 {
                            Menu {
                                ForEach(embedded.artists, id: \.id) { artist in
                                    Button(artist.name) {
                                        pushArtist(artist.id)
                                    }
                                }
                            } label: {
                                Label("前往歌手", systemImage: "person.crop.circle")
                            }
                        } else {
                            Button {
                                navigateToArtist()
                            } label: {
                                let label = displayArtistName.isEmpty ? String(localized: "前往歌手") : String(localized: "前往歌手 · \(displayArtistName)")
                                Label(label, systemImage: "person.crop.circle")
                            }
                        }
                    }
                }
            }
        }

        // Section 4: Share & External Open
        Section {
            if let url = item.externalURL {
                ShareLink(item: url) {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
            }
            CatalogExternalLink(item: item)
        }
    }

    @ViewBuilder
    private var favoriteArtistControl: some View {
        if embedded.artists.count > 1 {
            Menu {
                ForEach(embedded.artists, id: \.id) { artist in
                    Button(artist.name) {
                        favoriteArtist(known: artist)
                    }
                }
            } label: {
                Label("喜爱歌手", systemImage: "star.circle")
            }
        } else if !embedded.artists.isEmpty || (item.service == .appleMusic && !displayArtistName.isEmpty) {
            Button {
                favoriteArtist(known: embedded.artists.first)
            } label: {
                let label = displayArtistName.isEmpty ? String(localized: "喜爱该歌手") : String(localized: "喜爱歌手 · \(displayArtistName)")
                Label(label, systemImage: "star.circle")
            }
        }
    }

    private func performQueue(next: Bool, message: String) {
        guard model.isConnected(to: item.service) else { onRequireLogin(); return }
        AppHaptics.shared.play(.controlTap)
        Task {
            await model.enqueue(item, next: next)
            if model.presentedError == nil {
                MusicActionToastCenter.shared.show(message, symbol: next ? "text.insert" : "text.append")
            }
        }
    }

    private func favoriteAppleItem(_ target: MusicCatalogItem, message: String) {
        guard model.isConnected(to: .appleMusic) else { onRequireLogin(); return }
        Task {
            do {
                try await model.mutateAppleLibrary { try await $0.favorite(target) }
                MusicActionToastCenter.shared.show(message, symbol: "star.fill")
            } catch is CancellationError {}
            catch { onFailure(error.localizedDescription) }
        }
    }

    private func toggleNetEaseTrackFavorite(currentlyLiked: Bool) {
        guard model.isConnected(to: .netease) else { onRequireLogin(); return }
        Task {
            do {
                let targetState: Bool
                if let cached = model.netEaseLibrary.cachedTrackFavoriteState(item) {
                    targetState = !cached
                } else {
                    let current = (try? await model.netEaseLibrary.favoriteState(item)) ?? currentlyLiked
                    targetState = !current
                }
                try await model.mutateNetEase { try await $0.setFavorite(item, enabled: targetState) }
                MusicActionToastCenter.shared.show(
                    targetState ? String(localized: "已喜爱这首歌") : String(localized: "已取消喜爱"),
                    symbol: targetState ? "heart.fill" : "heart.slash"
                )
            } catch is CancellationError {}
            catch { onFailure(error.localizedDescription) }
        }
    }

    private func favoriteArtist(known: MusicArtist?) {
        guard model.isConnected(to: item.service) else { onRequireLogin(); return }
        Task {
            let resolvedArtist: MusicArtist?
            if let known, !known.id.isEmpty {
                resolvedArtist = known
            } else {
                resolvedArtist = await MusicTrackActionResolver.shared.resolve(item: item, provider: model.catalog.provider).artists.first
            }
            guard let artist = resolvedArtist, !artist.id.isEmpty else {
                MusicActionToastCenter.shared.show(String(localized: "未找到歌手信息"), symbol: "exclamationmark.circle")
                return
            }
            let artistItem = MusicCatalogItem(
                spotifyID: artist.id,
                kind: .artist,
                name: artist.name,
                subtitle: "",
                artworkURL: nil,
                availability: .metadataOnly,
                service: item.service,
                scope: .catalog,
                catalogID: artist.id
            )
            do {
                if item.service == .appleMusic {
                    try await model.mutateAppleLibrary { try await $0.favorite(artistItem) }
                } else if item.service == .netease {
                    try await model.mutateNetEase { try await $0.setFavorite(artistItem, enabled: true) }
                }
                MusicActionToastCenter.shared.show(String(localized: "已喜爱歌手 \(artist.name)"), symbol: "star.fill")
            } catch is CancellationError {}
            catch { onFailure(error.localizedDescription) }
        }
    }

    private func navigateToAlbum() {
        guard let navigate = catalogNavigate else { return }
        if let album = embedded.album, !album.id.isEmpty {
            let scope: MusicResourceScope = album.id.hasPrefix("l.") ? .library : .catalog
            navigate(.resource(.init(service: item.service, kind: .album, scope: scope, rawValue: album.id)))
            return
        }
        Task {
            let resolved = await MusicTrackActionResolver.shared.resolve(item: item, provider: model.catalog.provider)
            guard let album = resolved.album, !album.id.isEmpty else {
                MusicActionToastCenter.shared.show(String(localized: "未找到所属专辑"), symbol: "exclamationmark.circle")
                return
            }
            let scope: MusicResourceScope = album.id.hasPrefix("l.") ? .library : .catalog
            navigate(.resource(.init(service: item.service, kind: .album, scope: scope, rawValue: album.id)))
        }
    }

    private func navigateToArtist() {
        if let artist = embedded.artists.first, !artist.id.isEmpty {
            pushArtist(artist.id)
            return
        }
        Task {
            let resolved = await MusicTrackActionResolver.shared.resolve(item: item, provider: model.catalog.provider)
            guard let artist = resolved.artists.first, !artist.id.isEmpty else {
                MusicActionToastCenter.shared.show(String(localized: "未找到歌手主页"), symbol: "exclamationmark.circle")
                return
            }
            pushArtist(artist.id)
        }
    }

    private func pushArtist(_ id: String) {
        guard let navigate = catalogNavigate, !id.isEmpty else { return }
        let scope: MusicResourceScope = id.hasPrefix("r.") ? .library : .catalog
        navigate(.resource(.init(service: item.service, kind: .artist, scope: scope, rawValue: id)))
    }
}

/// Compact universal trailing `•••` button placed immediately to the right of every track's play button.
struct TrackMoreMenuButton: View {
    @Bindable var model: AppModel
    let item: MusicCatalogItem
    var parentPlaylist: MusicCatalogItem? = nil
    var tint: Color = .secondary
    var compactHeight: CGFloat = 44

    @State private var choosingPlaylist: MusicCatalogItem?
    @State private var showingLogin = false
    @State private var failure: String?

    var body: some View {
        Menu {
            TrackContextMenuContent(
                model: model,
                item: item,
                parentPlaylist: parentPlaylist,
                onChoosePlaylist: { choosingPlaylist = $0 },
                onRequireLogin: { showingLogin = true },
                onFailure: { failure = $0 }
            )
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: compactHeight)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("更多操作 \(item.name)"))
        .accessibilityIdentifier("trackMore-\(item.id)")
        .sheet(isPresented: $showingLogin) {
            MusicLoginSheet(model: model, service: item.service)
        }
        .sheet(item: $choosingPlaylist) { target in
            if target.service == .netease {
                NetEasePlaylistChooser(model: model, item: target)
            } else {
                AppleMusicPlaylistChooser(model: model, item: target)
            }
        }
        .alert("操作未完成", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("common.ok", role: .cancel) { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }
}
