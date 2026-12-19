import SwiftUI

struct CatalogDetailView: View {
    @Bindable var model: AppModel
    let store: MusicCatalogStore
    let kind: MusicCatalogKind
    let spotifyID: String
    var scope: MusicResourceScope = .catalog
    var body: some View {
        CatalogDetailContent(model: model, store: store, kind: kind, spotifyID: spotifyID, scope: scope,
                             state: store.detail(kind: kind, id: spotifyID, scope: scope))
    }
}

private struct CatalogDetailContent: View {
    @Bindable var model: AppModel
    let store: MusicCatalogStore
    let kind: MusicCatalogKind
    let spotifyID: String
    let scope: MusicResourceScope
    @Bindable var state: MusicCatalogDetailState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var playlistChoice: MusicCatalogItem?
    @State private var editingPlaylist: MusicCatalogItem?
    @State private var failure: String?
    @State private var width: CGFloat = 390
    @State private var heroTheme: MusicArtworkTheme = .defaultTheme

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                if kind == .artist, let detail = state.value {
                    ArtistHeroDetailView(
                        model: model,
                        store: store,
                        detail: detail,
                        scope: scope,
                        theme: heroTheme,
                        width: width,
                        onFailure: { failure = $0 }
                    ) {
                        if let query = detail.children {
                            CatalogDetailChildren(model: model, store: store, query: query, state: store.page(query), parent: detail.item)
                        }
                    }
                    .refreshable {
                        await load(force: true)
                        if let query = state.value?.children {
                            await store.page(query).load(query: query, provider: store.provider, force: true)
                        }
                    }
                } else {
                    collectionDetailScrollView
                }
            }

            // Borderless floating Liquid Glass top navigation controls (zero SwiftUI nav bar).
            HStack(spacing: 12) {
                Button {
                    AppHaptics.shared.play(.selection)
                    dismiss()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(MusicTactilePressStyle(pressedScale: 0.92))
                .musicLiquidGlass(in: Circle(), interactive: true)
                .accessibilityLabel("返回")
                .accessibilityIdentifier("catalogDetailBack")

                Spacer(minLength: 8)

                if let detail = state.value {
                    Menu {
                        if let url = detail.item.externalURL { ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") } }
                        CatalogExternalLink(item: detail.item)
                        if detail.item.service == .netease {
                            NetEaseItemActions(model: model, item: detail.item,
                                onChoosePlaylist: { playlistChoice = $0 }, onFailure: { failure = $0 })
                        } else if detail.item.service == .appleMusic {
                            AppleMusicItemActions(model: model, item: detail.item,
                                onChoosePlaylist: { playlistChoice = $0 }, onFailure: { failure = $0 })
                        }
                        if detail.item.editablePlaylist { Button("编辑歌单", systemImage: "pencil") { editingPlaylist = detail.item } }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .musicLiquidGlass(in: Circle(), interactive: true)
                    .accessibilityLabel("更多操作")
                    .accessibilityIdentifier("catalogDetailActions")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .background { MusicInteractivePopEnabler() }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { measured in
            if measured > 0 { width = measured }
        }
        .task(id: (state.value?.heroArtworkURL ?? state.value?.item.artworkURL)?.absoluteString ?? "") {
            let url = state.value?.heroArtworkURL ?? state.value?.item.artworkURL
            guard let url else { heroTheme = .defaultTheme; return }
            let extracted = await MusicArtworkThemeCache.shared.theme(for: url)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.55)) {
                heroTheme = extracted
            }
        }
        .musicBorderlessNavigation()
        .accessibilityIdentifier("catalogDetail")
        .animation(reduceMotion ? nil : MusicProductMotion.change, value: state.value == nil)
        .sheet(item: $editingPlaylist) { item in
            if item.service == .netease { NetEasePlaylistEditor(model: model, playlist: item) }
            else { AppleMusicPlaylistEditor(model: model, playlist: item) }
        }
        .sheet(item: $playlistChoice) { item in
            if item.service == .netease { NetEasePlaylistChooser(model: model, item: item) }
            else { AppleMusicPlaylistChooser(model: model, item: item) }
        }
        .alert("操作未完成", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
        .task(id: "\(scope.rawValue):\(kind.rawValue):\(spotifyID)") { await load(force: false) }
    }

    private var collectionDetailScrollView: some View {
        let accentGlow = heroTheme.accentGlow(for: colorScheme)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if let detail = state.value {
                    hero(detail, accentGlow: accentGlow).id(detail.item.id)
                    if !detail.highlights.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("热门歌曲")
                                .font(.title2.bold())
                                .padding(.horizontal, 6)
                                .accessibilityAddTraits(.isHeader)
                            VStack(spacing: 0) {
                                ForEach(Array(detail.highlights.enumerated()), id: \.element.id) { index, row in
                                    if index > 0 {
                                        Rectangle()
                                            .fill(Color.primary.opacity(0.08))
                                            .frame(height: 0.5)
                                            .padding(.leading, 56)
                                    }
                                    CatalogRowView(model: model, row: row, tapToPlay: true, compact: true)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .musicLiquidGlass(in: RoundedRectangle(cornerRadius: SettingsCorners.card, style: .continuous))
                        }
                    }
                    if let query = detail.children {
                        CatalogDetailChildren(model: model, store: store, query: query, state: store.page(query), parent: detail.item)
                    }
                    if let about = MusicCatalogText.description(detail.about) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("关于这位歌手")
                                .font(.title2.bold())
                                .padding(.horizontal, 6)
                                .accessibilityAddTraits(.isHeader)
                            MusicDetailDescription(text: about)
                                .padding(18)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .musicLiquidGlass(in: RoundedRectangle(cornerRadius: SettingsCorners.card, style: .continuous))
                        }
                    }
                    relatedResources(detail)
                }
                if state.isLoading, state.value == nil { MusicSkeleton().padding(.top, 24) }
                if let error = state.error {
                    CatalogErrorView(error: error) { await load(force: true) }
                    if let item = state.value?.item { CatalogExternalLink(item: item) }
                    else if store.provider.service == .spotify,
                            let url = URL(string: "https://open.spotify.com/\(kind.rawValue)/\(spotifyID)") {
                        Link("catalog.openSpotify", destination: url).frame(minHeight: 44)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 60)
            .padding(.bottom, 28)
            .frame(maxWidth: MusicCatalogLayout.maximumWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .musicHideTopScrollEdge()
        .background {
            MusicAmbientCanvas(theme: heroTheme, height: 640, intensity: 1.0)
        }
        .refreshable {
            await load(force: true)
            if let query = state.value?.children { await store.page(query).load(query: query, provider: store.provider, force: true) }
        }
    }

    @ViewBuilder private func hero(_ detail: MusicCatalogDetail, accentGlow: Color) -> some View {
        if width >= 700, !typeSize.isAccessibilitySize {
            HStack(alignment: .center, spacing: 36) {
                cover(detail, size: min(300, width * 0.30), accentGlow: accentGlow)
                information(detail, centered: false, accentGlow: accentGlow)
            }.padding(.vertical, 12)
        } else {
            VStack(alignment: .center, spacing: 20) {
                cover(detail, size: min(max(1, width - 84), kind == .artist ? 220 : 264), accentGlow: accentGlow)
                    .frame(maxWidth: .infinity)
                information(detail, centered: !typeSize.isAccessibilitySize, accentGlow: accentGlow)
            }.padding(.top, 12)
        }
    }

    private func cover(_ detail: MusicCatalogDetail, size: CGFloat, accentGlow: Color) -> some View {
        let corner: CGFloat = kind == .artist ? size / 2 : min(24, size / 10)
        return CatalogArtwork(url: detail.item.artworkURL, size: size, isArtist: kind == .artist)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(colorScheme == .dark ? 0.34 : 0.72), .white.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
            }
            .shadow(color: accentGlow.opacity(colorScheme == .dark ? 0.52 : 0.28), radius: 28, y: 14)
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    private func information(_ detail: MusicCatalogDetail, centered: Bool, accentGlow: Color) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: 10) {
            Text(kind.title)
                .font(.caption.weight(.bold))
                .foregroundStyle(accentGlow)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .musicLiquidGlass(in: Capsule(), tint: accentGlow.opacity(0.12))

            Text(detail.item.name)
                .font(.system(size: typeSize.isAccessibilitySize ? 32 : 30, weight: .heavy).width(.expanded))
                .tracking(-0.5)
                .multilineTextAlignment(centered ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("catalogDetailTitle")

            if kind != .artist, let artist = detail.item.artists.first {
                NavigationLink(artist.name, value: related(.artist, artist.id))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(accentGlow)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("catalogPrimaryArtist")
            } else if !detail.item.subtitle.isEmpty {
                Text(detail.item.subtitle)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(centered ? .center : .leading)
            }

            metadata(detail.item)
                .multilineTextAlignment(centered ? .center : .leading)

            if let description = MusicCatalogText.description(detail.item.playlist?.description) {
                MusicDetailDescription(text: description)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .musicLiquidGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }

            if detail.item.canPlay, detail.availability == .available {
                MusicLiquidGlassGroup(spacing: 12) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { playback(detail.item, accentGlow: accentGlow) }
                        VStack(alignment: centered ? .center : .leading, spacing: 12) { playback(detail.item, accentGlow: accentGlow) }
                    }
                }
                .padding(.top, 6)
            } else if detail.availability == .metadataOnly || detail.availability == .restricted {
                Label(LocalizedStringKey(detail.availability == .metadataOnly ? "catalog.metadataOnly" : "catalog.restricted"),
                      systemImage: "info.circle").font(.subheadline).foregroundStyle(.secondary)
                CatalogExternalLink(item: detail.item).frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }

    @ViewBuilder private func metadata(_ item: MusicCatalogItem) -> some View {
        HStack(spacing: 10) {
            if let date = item.releaseDate { Text(date).font(.subheadline).foregroundStyle(.secondary) }
            if let count = item.playlist?.total { Text("\(count.formatted()) 首歌曲").font(.subheadline).foregroundStyle(.secondary) }
            if let track = item.track, track.durationMS > 0 {
                Text(String(format: "%d:%02d", track.durationMS / 60000, track.durationMS / 1000 % 60))
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func playback(_ item: MusicCatalogItem, accentGlow: Color) -> some View {
        CatalogPlayButton(model: model, item: item, compact: false)
            .font(.body.weight(.semibold))
            .frame(minWidth: 132, minHeight: 48)
            .padding(.horizontal, 18)
            .foregroundStyle(.white)
            .background(
                LinearGradient(
                    colors: [accentGlow, MusicProductStyle.filledAccent],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Capsule()
            )
            .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.6) }
            .shadow(color: accentGlow.opacity(0.38), radius: 12, y: 5)
        if [.appleMusic, .netease].contains(item.service), [.album, .playlist].contains(item.kind) {
            Button {
                AppHaptics.shared.play(.controlTap)
                Task {
                    do { try await model.playCatalog(item, shuffled: true) }
                    catch is CancellationError {} catch { failure = error.localizedDescription }
                }
            } label: {
                Label("随机播放", systemImage: "shuffle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(accentGlow)
                    .frame(minWidth: 132, minHeight: 48)
                    .padding(.horizontal, 18)
            }
            .buttonStyle(MusicTactilePressStyle())
            .disabled(model.isPerformingAction)
            .musicLiquidGlass(in: Capsule(), interactive: true, tint: accentGlow.opacity(0.14))
            .accessibilityIdentifier("catalogShuffleCollection")
        }
    }

    @ViewBuilder private func relatedResources(_ detail: MusicCatalogDetail) -> some View {
        if let album = detail.item.track?.album {
            VStack(alignment: .leading, spacing: 10) {
                Text("收录专辑").font(.headline).padding(.horizontal, 6).accessibilityAddTraits(.isHeader)
                SettingsGroup {
                    NavigationLink(value: related(.album, album.id)) {
                        HStack(spacing: 12) {
                            SettingsIconBadge(systemImage: "opticaldisc", color: MusicProductStyle.accent)
                            Text(album.name).font(.body).foregroundStyle(.primary).lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsRowButtonStyle())
                }
            }
        }
        if !detail.item.artists.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("catalog.artists").font(.headline).padding(.horizontal, 6).accessibilityAddTraits(.isHeader)
                SettingsGroup {
                    ForEach(Array(detail.item.artists.enumerated()), id: \.element.id) { index, artist in
                        if index > 0 { SettingsDivider() }
                        NavigationLink(value: related(.artist, artist.id)) {
                            HStack(spacing: 12) {
                                SettingsIconBadge(systemImage: "person.fill", color: MusicProductStyle.accent)
                                Text(artist.name).font(.body).foregroundStyle(.primary).lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 54)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(SettingsRowButtonStyle())
                    }
                }
            }
        }
    }

    private func load(force: Bool) async {
        await state.load(kind: kind, id: spotifyID, scope: scope, provider: store.provider, force: force)
    }
    private func related(_ kind: MusicCatalogKind, _ id: String) -> CatalogRoute {
        .resource(.init(service: store.provider.service, kind: kind, scope: scope, rawValue: id))
    }
}

private struct CatalogDetailChildren: View {
    @Bindable var model: AppModel
    let store: MusicCatalogStore
    let query: MusicCatalogQuery
    @Bindable var state: MusicCatalogPageState
    let parent: MusicCatalogItem
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(parent.kind == .artist ? String(localized: "catalog.albums") : String(localized: "catalog.tracks"))
                    .font(.title2.bold())
                    .padding(.horizontal, 6)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if state.next != nil, let total = state.total {
                    Text("已加载 \(state.rows.count) / \(total)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .musicLiquidGlass(in: Capsule())
                }
            }
            if parent.kind == .artist {
                MusicCatalogGrid(model: model, rows: state.rows)
            } else {
                // Keep exact 52pt vertical row pitch required by repeated-entries UI tests.
                LazyVStack(spacing: 0) {
                    ForEach(Array(state.rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            Rectangle()
                                .fill(Color.primary.opacity(0.08))
                                .frame(height: 0.5)
                                .padding(.leading, 76)
                        }
                        CatalogRowView(model: model, row: row, contextURI: query.preservesPositions ? parent.uri : nil,
                            tapToPlay: true, parentPlaylist: parent.service == .netease ? parent : nil,
                            showsPosition: true, compact: true)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .musicLiquidGlass(in: RoundedRectangle(cornerRadius: SettingsCorners.card, style: .continuous))
            }
            if state.error == .forbidden || state.error == .unavailable {
                Text("catalog.metadataOnly").foregroundStyle(.secondary)
                CatalogExternalLink(item: parent)
            } else {
                CatalogPageFooter(state: state) { more, force in
                    await state.load(query: query, provider: store.provider, more: more, force: force)
                }
            }
        }.task(id: query) { await state.load(query: query, provider: store.provider) }
    }
}
