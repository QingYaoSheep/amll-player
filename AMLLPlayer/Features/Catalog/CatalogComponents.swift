import SwiftUI
import ImageIO

enum CatalogRoute: Hashable {
    case home(MusicHomeSection)
    case replay
    case collection(SpotifyLibrarySection)
    case detail(SpotifyCatalogKind, String)
    case resource(MusicResourceID)
    case artistTopSongs(artistName: String, rows: [MusicCatalogRow])
    case artistAlbums(artistName: String, query: MusicCatalogQuery)
}

struct CatalogArtwork: View {
    let url: URL?
    var size: CGFloat = 52
    var isArtist = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var loadedURL: URL?

    var body: some View {
        let corner = isArtist ? size / 2 : min(16, size / 6)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            shape.fill(.quaternary)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .transition(.opacity)
            } else {
                Image(systemName: isArtist ? "person.crop.circle.fill" : "music.note").foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
        .task(id: "\(url?.absoluteString ?? ""):\(Int(size * displayScale))") {
            if loadedURL != url { image = nil; loadedURL = url }
            guard let url else { return }
            let loaded = await CatalogImageCache.shared.image(url, pixels: Int(size * displayScale))
            if !Task.isCancelled {
                withAnimation(reduceMotion ? nil : MusicProductMotion.change) { image = loaded }
            }
        }
    }
}

@MainActor
final class CatalogImageCache {
    static let shared = CatalogImageCache()
    private var cache: [String: UIImage] = [:]
    private var costs: [String: Int] = [:]
    private var order: [String] = []
    private var tasks: [URL: Task<Data?, Never>] = [:]
    private var subscribers: [URL: Set<UUID>] = [:]

    private init() {}

    private(set) var byteCount = 0
    func clear() { cache.removeAll(); costs.removeAll(); order.removeAll(); byteCount = 0 }
    func image(_ url: URL, pixels: Int = 600) async -> UIImage? {
        guard url.isFileURL || url.scheme == "https" else { return nil }
        let edge = min(1400, max(64, ((pixels + 63) / 64) * 64))
        let key = url.absoluteString + ":" + String(edge)
        if let image = cache[key] {
            order.removeAll { $0 == key }; order.append(key)
            return image
        }
        let id = UUID()
        subscribers[url, default: []].insert(id)
        let task: Task<Data?, Never>
        if let existing = tasks[url] {
            task = existing
        } else {
            task = Task {
                if url.isFileURL {
                    return await Task.detached(priority: .utility) { () -> Data? in
                        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                              values.isRegularFile == true, let size = values.fileSize, size <= 5 * 1024 * 1024,
                              !Task.isCancelled else { return nil }
                        return try? Data(contentsOf: url, options: .mappedIfSafe)
                    }.value
                }
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                do {
                    let (data, response) = try await URLSession.shared.data(for: request)
                    guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode),
                          data.count <= 5 * 1024 * 1024 else { return nil }
                    return data
                } catch { return nil }
            }
            tasks[url] = task
        }
        let data = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor in self.release(url, id: id) }
        }
        defer { release(url, id: id) }
        guard !Task.isCancelled, let data else { return nil }
        let thumbnail = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: edge,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                  ] as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }.value
        guard !Task.isCancelled, let thumbnail else { return nil }
        let cost = thumbnail.cgImage.map { $0.bytesPerRow * $0.height } ?? Int(thumbnail.size.width * thumbnail.size.height * 4)
        byteCount -= costs[key] ?? 0
        cache[key] = thumbnail; costs[key] = cost; byteCount += cost
        order.removeAll { $0 == key }; order.append(key)
        while byteCount > 32 * 1024 * 1024, let oldest = order.first {
            order.removeFirst(); cache.removeValue(forKey: oldest)
            byteCount -= costs.removeValue(forKey: oldest) ?? 0
        }
        return thumbnail
    }

    private func release(_ url: URL, id: UUID) {
        guard subscribers[url]?.remove(id) != nil else { return }
        if subscribers[url]?.isEmpty == true {
            tasks.removeValue(forKey: url)?.cancel()
            subscribers[url] = nil
        }
    }
}

struct CatalogExternalLink: View {
    let item: SpotifyCatalogItem

    var body: some View {
        if let webURL = item.externalURL {
            Button {
                guard item.service == .spotify, let uri = item.uri, let nativeURL = URL(string: uri) else {
                    UIApplication.shared.open(webURL)
                    return
                }
                UIApplication.shared.open(nativeURL) { opened in
                    if !opened {
                        Task { @MainActor in UIApplication.shared.open(webURL) }
                    }
                }
            } label: {
                Label(item.service == .spotify ? String(localized: "catalog.openSpotify") : String(localized: "在 \(item.service.title) 打开"), systemImage: "arrow.up.right.square")
            }
        }
    }
}

struct CatalogErrorView: View {
    let error: MusicCatalogError
    let retry: () async -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(MusicProductStyle.accent)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if case .rateLimited = error {
                TimelineView(.periodic(from: .now, by: 1)) { _ in retryButton }
            } else { retryButton }
            if AppDiagnosticsVisibility.shared.isUnlocked {
                DisclosureGroup("查看技术详情") {
                    Text(error.localizedDescription).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }.font(.caption)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        }
        .accessibilityIdentifier("catalogError")
    }
    @ViewBuilder private var retryButton: some View {
        if error.allowsRetry {
            Button("player.tryAgain") { Task { await retry() } }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MusicProductStyle.accent)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(MusicProductStyle.accent.opacity(0.12), in: Capsule())
        }
    }
    private var message: String {
        switch error {
        case .offline: String(localized: "网络暂时不可用。检查网络后重试，已加载的内容会保留。")
        case .signInRequired: String(localized: "请先连接当前音乐服务，再查看个人内容。")
        case .forbidden: String(localized: "当前账号暂时看不了这项内容。请检查账号在该服务中的权限。")
        case .unavailable: String(localized: "这项内容暂时打不开。可以返回继续浏览音乐。")
        case .quotaExceeded, .rateLimited: String(localized: "请求较频繁，请稍后重试。")
        case let .service(_, retry): retry ? String(localized: "内容暂时未能加载，请检查连接后重试。") : String(localized: "当前服务权限或配置未就绪，请前往音乐来源检查连接。")
        case .invalidResponse: String(localized: "服务返回异常，请稍后重试。")
        }
    }
}

struct CatalogPlayButton: View {
    @Bindable var model: AppModel
    let item: SpotifyCatalogItem
    var contextURI: String?
    var position: Int?
    var compact = true
    var tintedPill = false
    var minimal = false
    @State private var failure: String?
    @State private var showingLogin = false

    var body: some View {
        Button {
            guard model.isConnected(to: item.service) else { showingLogin = true; return }
            Task {
                do { try await model.playCatalog(item, contextURI: contextURI, position: position) }
                catch is CancellationError {}
                catch { failure = error.localizedDescription }
            }
        } label: {
            if compact {
                Group {
                    if minimal {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(MusicProductStyle.accent)
                            .frame(width: 28, height: 28)
                            .background(MusicProductStyle.accent.opacity(0.12), in: Circle())
                    } else if tintedPill {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MusicProductStyle.accent)
                            .frame(width: 32, height: 32)
                            .background(MusicProductStyle.accent.opacity(0.11), in: Circle())
                    } else {
                        Image(systemName: "play.fill")
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            } else {
                Label("player.play", systemImage: "play.fill").frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(MusicContentButtonStyle())
        .disabled(!item.canPlay || model.isPerformingAction)
        .accessibilityLabel(Text("player.play") + Text(" " + item.name))
        .accessibilityIdentifier("catalogPlay-\(item.id)")
        .alert("error.title", isPresented: Binding(get: { failure != nil }, set: {
            if !$0 {
                failure = nil
            }
        })) {
            if let url = item.externalURL {
                Button(item.service == .spotify ? String(localized: "catalog.openSpotify") : String(localized: "在 \(item.service.title) 打开")) { UIApplication.shared.open(url) }
            }
            Button("common.ok", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
        .sheet(isPresented: $showingLogin) { MusicLoginSheet(model: model, service: item.service) }
        .contextMenu { CatalogExternalLink(item: item) }
    }
}

enum CatalogRowSubtitleStyle {
    case standard
    case artistTopSong
}

struct CatalogRowView: View {
    @Bindable var model: AppModel
    let row: SpotifyCatalogRow
    var contextURI: String?
    var tapToPlay = false
    var onSelect: (() -> Void)? = nil
    var parentPlaylist: MusicCatalogItem?
    var showsPosition = false
    var compact = false
    var subtitleStyle: CatalogRowSubtitleStyle = .standard
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showingLogin = false
    @State private var netEasePlaylistItem: MusicCatalogItem?
    @State private var playlistItem: MusicCatalogItem?
    @State private var failure: String?

    private var isPlaying: Bool {
        MusicTrackNowPlayingMatcher.isPlaying(row.item, snapshot: model.playbackSnapshot)
    }

    private var subtitleText: String {
        if subtitleStyle == .artistTopSong {
            let parts = [row.item.albumName, ArtistReleaseDateFormatter.year(row.item.releaseDate)]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !parts.isEmpty {
                return parts.joined(separator: " · ")
            }
        }
        return row.item.subtitle
    }

    var body: some View {
        HStack(spacing: 0) {
            if tapToPlay, row.item.kind == .track, row.item.canPlay {
                Button {
                    onSelect?()
                    guard model.isConnected(to: row.item.service) else { showingLogin = true; return }
                    Task {
                        do { try await model.playCatalog(row.item, contextURI: contextURI, position: row.position) }
                        catch is CancellationError {} catch { failure = error.localizedDescription }
                    }
                } label: { label }.buttonStyle(MusicContentButtonStyle())
            } else if let kind = row.item.kind, row.item.availability != .unsupported {
                NavigationLink(value: row.item.service != .spotify
                    ? CatalogRoute.resource(row.item.resource!) : CatalogRoute.detail(kind, row.item.spotifyID)) { label }
                    .buttonStyle(MusicContentButtonStyle())
                    .simultaneousGesture(TapGesture().onEnded { onSelect?() })
            } else {
                label
            }
            if row.item.canPlay || row.item.kind == .track {
                HStack(spacing: 0) {
                    if row.item.canPlay {
                        CatalogPlayButton(model: model, item: row.item, contextURI: contextURI, position: row.position, minimal: true)
                    }
                    if row.item.kind == .track {
                        TrackMoreMenuButton(model: model, item: row.item, parentPlaylist: parentPlaylist, compactHeight: 44)
                    }
                }
            }
        }
        .contextMenu {
            if row.item.kind == .track {
                TrackContextMenuContent(
                    model: model,
                    item: row.item,
                    parentPlaylist: parentPlaylist,
                    onChoosePlaylist: { item in
                        if item.service == .netease { netEasePlaylistItem = item }
                        else { playlistItem = item }
                    },
                    onRequireLogin: { showingLogin = true },
                    onFailure: { failure = $0 }
                )
            } else {
                if row.item.service == .netease {
                    NetEaseItemActions(model: model, item: row.item, onChoosePlaylist: { netEasePlaylistItem = $0 }, onFailure: { failure = $0 })
                }
                if let url = row.item.externalURL {
                    ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
                }
                CatalogExternalLink(item: row.item)
                if row.item.service == .appleMusic {
                    AppleMusicItemActions(model: model, item: row.item,
                                          onChoosePlaylist: { playlistItem = $0 }, onFailure: { failure = $0 })
                }
            }
        }
        .sheet(isPresented: $showingLogin) { MusicLoginSheet(model: model, service: row.item.service) }
        .sheet(item: $netEasePlaylistItem) { NetEasePlaylistChooser(model: model, item: $0) }
        .sheet(item: $playlistItem) { AppleMusicPlaylistChooser(model: model, item: $0) }
        .alert("操作未完成", isPresented: Binding(get: { failure != nil }, set: {
            if !$0 {
                failure = nil
            }
        })) {
            Button("common.ok", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private var label: some View {
        HStack(spacing: 12) {
            if showsPosition, let position = row.position {
                if isPlaying {
                    Image(systemName: "waveform")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MusicProductStyle.accent)
                        .frame(minWidth: 22)
                } else {
                    Text(position + 1, format: .number)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 22)
                }
            }
            CatalogArtwork(url: row.item.artworkURL, size: compact ? 44 : 48, isArtist: row.item.kind == .artist)
                .overlay {
                    if isPlaying && !showsPosition {
                        RoundedRectangle(cornerRadius: min(16, (compact ? 44 : 48) / 6), style: .continuous)
                            .fill(.black.opacity(0.38))
                        Image(systemName: "waveform")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(row.item.name)
                        .font(.body.weight(isPlaying ? .semibold : .medium))
                        .foregroundStyle(isPlaying ? MusicProductStyle.accent : .primary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : (compact ? 1 : 2))
                    if row.item.isExplicit && !typeSize.isAccessibilitySize {
                        MusicExplicitBadge()
                    }
                }
                if !subtitleText.isEmpty {
                    Text(subtitleText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                }
                if !compact || typeSize.isAccessibilitySize {
                    duration
                }
                if row.item.availability == .unsupported {
                    Text("catalog.unsupported").font(.caption).foregroundStyle(.secondary)
                } else if row.item.availability == .restricted {
                    Text("catalog.restricted").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if compact && !typeSize.isAccessibilitySize && row.item.kind != .track {
                duration.fixedSize()
            }
        }
        .padding(.vertical, compact ? 4 : 6)
        .frame(minHeight: compact ? 52 : 60)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var duration: some View {
        if let track = row.item.track, track.durationMS > 0 {
            Text(String(format: "%d:%02d", track.durationMS / 60000, track.durationMS / 1000 % 60))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

struct CatalogPageFooter: View {
    @Bindable var state: SpotifyCatalogPageState
    let load: (Bool, Bool) async -> Void

    var body: some View {
        if state.isLoading {
            ProgressView().frame(maxWidth: .infinity).accessibilityIdentifier("catalogLoading")
        } else if let error = state.error {
            CatalogErrorView(error: error) { await load(state.next != nil && !state.rows.isEmpty, true) }
        } else if state.rows.isEmpty, state.loadedAt != nil {
            ContentUnavailableView("catalog.empty", systemImage: "music.note.list")
        } else if state.next != nil {
            Button("catalog.loadMore") { Task { await load(true, false) } }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MusicProductStyle.accent)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .background(MusicProductStyle.accent.opacity(0.12), in: Capsule())
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("catalogLoadMore")
        }
    }
}
