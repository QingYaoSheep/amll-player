import SwiftUI

/// Pure ranking selector that promotes the strongest search result into the "Top Hit" hero card.
enum MusicSearchTopHitSelector {
    static func pick(term: String, rowsByKind: [MusicCatalogKind: [MusicCatalogRow]]) -> MusicCatalogRow? {
        let needle = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return nil }

        let kindPriority: [MusicCatalogKind] = [.artist, .track, .album, .playlist, .station, .musicVideo]
        var bestRow: MusicCatalogRow?
        var bestScore = Int.min

        for (kindIndex, kind) in kindPriority.enumerated() {
            guard let first = rowsByKind[kind]?.first else { continue }
            let name = first.item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let matchScore: Int
            if name == needle {
                matchScore = 300
            } else if name.hasPrefix(needle) {
                matchScore = 200
            } else if name.contains(needle) {
                matchScore = 100
            } else {
                matchScore = 20
            }
            let totalScore = matchScore + (kindPriority.count - kindIndex) * 10
            if totalScore > bestScore {
                bestScore = totalScore
                bestRow = first
            }
        }
        return bestRow
    }
}

/// Curated visual mood/genre discovery tiles for the Search landing canvas.
struct SearchMoodCategory: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let query: String
    let symbol: String
    let colors: [Color]

    static let defaults: [SearchMoodCategory] = [
        .init(
            id: "mandopop",
            title: String(localized: "华语流行"),
            query: "华语流行",
            symbol: "music.mic",
            colors: [Color(red: 0.96, green: 0.28, blue: 0.38), Color(red: 0.78, green: 0.14, blue: 0.44), Color(red: 0.46, green: 0.10, blue: 0.36)]
        ),
        .init(
            id: "midnight",
            title: String(localized: "深夜情绪"),
            query: "深夜",
            symbol: "moon.stars.fill",
            colors: [Color(red: 0.22, green: 0.20, blue: 0.68), Color(red: 0.12, green: 0.12, blue: 0.42), Color(red: 0.36, green: 0.16, blue: 0.56)]
        ),
        .init(
            id: "indie",
            title: String(localized: "独立摇滚"),
            query: "Indie Rock",
            symbol: "guitars.fill",
            colors: [Color(red: 0.95, green: 0.48, blue: 0.16), Color(red: 0.78, green: 0.22, blue: 0.20), Color(red: 0.48, green: 0.14, blue: 0.22)]
        ),
        .init(
            id: "jazz",
            title: String(localized: "爵士轻音"),
            query: "Jazz",
            symbol: "music.quarternote.3",
            colors: [Color(red: 0.14, green: 0.58, blue: 0.62), Color(red: 0.08, green: 0.32, blue: 0.46), Color(red: 0.18, green: 0.22, blue: 0.38)]
        ),
        .init(
            id: "rnb",
            title: String(localized: "R&B 灵魂"),
            query: "R&B",
            symbol: "waveform.path.ecg",
            colors: [Color(red: 0.62, green: 0.24, blue: 0.86), Color(red: 0.38, green: 0.14, blue: 0.64), Color(red: 0.82, green: 0.24, blue: 0.52)]
        ),
        .init(
            id: "electronic",
            title: String(localized: "电子律动"),
            query: "Electronic",
            symbol: "bolt.horizontal.fill",
            colors: [Color(red: 0.10, green: 0.70, blue: 0.88), Color(red: 0.16, green: 0.38, blue: 0.82), Color(red: 0.10, green: 0.18, blue: 0.48)]
        ),
        .init(
            id: "anime",
            title: String(localized: "动漫原声"),
            query: "Anime",
            symbol: "sparkles",
            colors: [Color(red: 0.98, green: 0.36, blue: 0.62), Color(red: 0.82, green: 0.26, blue: 0.74), Color(red: 0.48, green: 0.28, blue: 0.86)]
        ),
        .init(
            id: "classical",
            title: String(localized: "古典器乐"),
            query: "Classical",
            symbol: "pianokeys",
            colors: [Color(red: 0.26, green: 0.48, blue: 0.44), Color(red: 0.16, green: 0.30, blue: 0.34), Color(red: 0.34, green: 0.36, blue: 0.26)]
        ),
    ]
}

/// Clean wrapping horizontal flow layout for Liquid Glass recent search history chips.
struct FlowChipLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                usedWidth = max(usedWidth, x - spacing)
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        usedWidth = max(usedWidth, max(0, x - spacing))
        return CGSize(width: maxWidth.isFinite ? maxWidth : usedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Redesigned Search landing canvas: Liquid Glass history chips, fluid MeshGradient mood/genre tiles,
/// quick kind filters, and live trending picks from the active music service.
struct MusicSearchDiscoveryLanding: View {
    @Bindable var model: AppModel
    @Bindable var store: MusicCatalogStore
    let onSelectQuery: (String) -> Void
    let onSelectKind: (MusicCatalogKind) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    @State private var width: CGFloat = 390

    private var discoveryRows: [MusicCatalogRow] {
        var seen = Set<String>()
        var result: [MusicCatalogRow] = []
        let queries: [MusicHomeQuery] = [
            .catalog(.collection(.charts)),
            .catalog(.collection(.recommendations)),
            .catalog(.collection(.recent)),
            .catalog(.collection(.topTracks)),
        ]
        for q in queries {
            for row in store.home.state(q).rows where row.item.resource != nil {
                if seen.insert(row.item.id).inserted {
                    result.append(row)
                }
                if result.count >= 10 { return result }
            }
        }
        return result
    }

    private var moodColumns: [GridItem] {
        if typeSize.isAccessibilitySize {
            return [GridItem(.flexible())]
        }
        let count = width >= 720 ? 4 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                // Recent Searches — Liquid Glass flowing chips.
                if !store.searchHistory.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("最近搜索")
                                .font(.title3.bold())
                                .accessibilityAddTraits(.isHeader)
                            Spacer()
                            Button("清除") {
                                AppHaptics.shared.play(.selection)
                                store.clearSearchHistory()
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(MusicProductStyle.accent)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("clearMusicSearchHistory")
                        }

                        FlowChipLayout(spacing: 8, lineSpacing: 10) {
                            ForEach(store.searchHistory, id: \.self) { term in
                                historyChip(term)
                            }
                        }
                    }
                }

                // Live discovery strip pulled from already available charts/recommendations.
                if !discoveryRows.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("当下热门发现")
                            .font(.title3.bold())
                            .accessibilityAddTraits(.isHeader)
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(discoveryRows) { row in
                                    MusicHomeCard(model: model, row: row, width: 138)
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                        .scrollClipDisabled()
                    }
                    .musicScrollBlurReveal()
                }

                // Curated visual mood & genre tiles.
                VStack(alignment: .leading, spacing: 12) {
                    Text("探索流派与氛围")
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)

                    LazyVGrid(columns: moodColumns, spacing: 12) {
                        ForEach(SearchMoodCategory.defaults) { category in
                            moodTile(category)
                                .musicScrollBlurReveal()
                        }
                    }
                }

                // Quick kind browse tiles.
                VStack(alignment: .leading, spacing: 12) {
                    Text("按类型搜索 \(model.selectedMusicService.title)")
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    searchKindTiles
                }
            }
            .padding(20)
            .frame(maxWidth: MusicCatalogLayout.maximumWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .musicHideTopScrollEdge()
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { measured in
            if measured > 0 { width = measured }
        }
    }

    private func historyChip(_ term: String) -> some View {
        HStack(spacing: 0) {
            Button {
                AppHaptics.shared.play(.selection)
                onSelectQuery(term)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(term)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.leading, 13)
                .padding(.trailing, 6)
                .frame(minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(MusicTactilePressStyle(pressedScale: 0.96))

            Button {
                AppHaptics.shared.play(.selection)
                store.removeSearch(term)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("删除搜索记录 \(term)"))
        }
        .musicLiquidGlass(in: Capsule(), interactive: true)
    }

    private func moodTile(_ category: SearchMoodCategory) -> some View {
        Button {
            AppHaptics.shared.play(.controlTap)
            onSelectQuery(category.query)
        } label: {
            ZStack(alignment: .bottomLeading) {
                MeshGradient(
                    width: 2,
                    height: 2,
                    points: [
                        SIMD2(0, 0), SIMD2(1, 0),
                        SIMD2(0, 1), SIMD2(1, 1),
                    ],
                    colors: [
                        category.colors[0],
                        category.colors[1],
                        category.colors[1].opacity(0.95),
                        category.colors[2],
                    ],
                    smoothsColors: true
                )

                Image(systemName: category.symbol)
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(.white.opacity(0.24))
                    .rotationEffect(.degrees(-14))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 10)
                    .padding(.trailing, 10)
                    .accessibilityHidden(true)

                Text(category.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .bottomLeading)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.36), .white.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.7
                    )
            }
            .shadow(color: category.colors[0].opacity(colorScheme == .dark ? 0.34 : 0.22), radius: 12, y: 6)
        }
        .buttonStyle(MusicTactilePressStyle(pressedScale: 0.96))
    }

    private var searchKindTiles: some View {
        let kinds = store.searchLibrary ? [MusicCatalogKind.track, .album, .artist, .playlist] : store.provider.searchKinds
        let columns = typeSize.isAccessibilitySize
            ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 140, maximum: 265), spacing: 10)]

        return LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(kinds, id: \.self) { kind in
                let selected = kind == store.searchFilter
                Button {
                    AppHaptics.shared.play(.selection)
                    onSelectKind(kind)
                } label: {
                    HStack(spacing: 10) {
                        SettingsIconBadge(systemImage: kind.symbol, color: MusicProductStyle.accent)
                        Text(kind.title)
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                    .foregroundStyle(.primary)
                    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(MusicTactilePressStyle(pressedScale: 0.97))
                .musicLiquidGlass(
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                    interactive: true,
                    tint: selected ? MusicProductStyle.accent.opacity(0.20) : nil
                )
                .accessibilityAddTraits(selected ? .isSelected : [])
                .musicScrollBlurReveal()
            }
        }
    }
}

/// Full-width artwork-melting "Top Hit" Hero card displayed at the top of comprehensive search results.
struct MusicSearchTopHitCard: View {
    @Bindable var model: AppModel
    let row: MusicCatalogRow
    var onSelect: () -> Void
    var onThemeExtracted: ((MusicArtworkTheme) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var theme: MusicArtworkTheme = .defaultTheme
    @State private var failure: String?
    @State private var showingLogin = false
    @State private var choosingPlaylist: MusicCatalogItem?

    var body: some View {
        let isArtist = row.item.kind == .artist
        let accentGlow = theme.accentGlow(for: colorScheme)
        let primaryContent = HStack(spacing: 16) {
            CatalogArtwork(url: row.item.artworkURL, size: 88, isArtist: isArtist)
                .shadow(color: accentGlow.opacity(0.38), radius: 14, y: 6)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .bold))
                    Text("最佳匹配")
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(accentGlow)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(accentGlow.opacity(colorScheme == .dark ? 0.24 : 0.14), in: Capsule())

                HStack(spacing: 5) {
                    Text(row.item.name)
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    if row.item.isExplicit { MusicExplicitBadge() }
                }

                Text([row.item.kind?.title, row.item.subtitle].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())

        return ZStack(alignment: .bottomLeading) {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 34)
                    .scaleEffect(1.18)
                    .opacity(colorScheme == .dark ? 0.34 : 0.18)
                    .clipped()
            }

            HStack(spacing: 8) {
                Group {
                    if row.item.kind == .track, row.item.canPlay {
                        Button {
                            AppHaptics.shared.play(.controlTap)
                            onSelect()
                            guard model.isConnected(to: row.item.service) else { showingLogin = true; return }
                            Task {
                                do { try await model.playCatalog(row.item) }
                                catch is CancellationError {} catch { failure = error.localizedDescription }
                            }
                        } label: { primaryContent }
                        .buttonStyle(MusicTactilePressStyle(pressedScale: 0.985))
                    } else if let resource = row.item.resource {
                        NavigationLink(value: CatalogRoute.resource(resource)) { primaryContent }
                            .buttonStyle(MusicTactilePressStyle(pressedScale: 0.985))
                            .simultaneousGesture(TapGesture().onEnded { onSelect() })
                    } else {
                        primaryContent
                    }
                }

                HStack(spacing: 2) {
                    if row.item.canPlay {
                        Button {
                            AppHaptics.shared.play(.controlTap)
                            onSelect()
                            guard model.isConnected(to: row.item.service) else { showingLogin = true; return }
                            Task {
                                do { try await model.playCatalog(row.item) }
                                catch is CancellationError {} catch { failure = error.localizedDescription }
                            }
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 42, height: 42)
                                .background(
                                    LinearGradient(
                                        colors: [accentGlow, MusicProductStyle.filledAccent],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    in: Circle()
                                )
                                .shadow(color: accentGlow.opacity(0.42), radius: 10, y: 4)
                        }
                        .buttonStyle(MusicTactilePressStyle(pressedScale: 0.92))
                        .accessibilityLabel(Text("player.play") + Text(" " + row.item.name))
                    } else {
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }

                    if row.item.kind == .track {
                        TrackMoreMenuButton(model: model, item: row.item, compactHeight: 44)
                    }
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .musicLiquidGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: true, tint: accentGlow.opacity(0.14))
        .shadow(color: accentGlow.opacity(colorScheme == .dark ? 0.24 : 0.12), radius: 16, y: 8)
        .contextMenu {
            if row.item.kind == .track {
                TrackContextMenuContent(
                    model: model,
                    item: row.item,
                    onChoosePlaylist: { choosingPlaylist = $0 },
                    onRequireLogin: { showingLogin = true },
                    onFailure: { failure = $0 }
                )
            } else {
                if let url = row.item.externalURL {
                    ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
                }
                CatalogExternalLink(item: row.item)
            }
        }
        .sheet(isPresented: $showingLogin) { MusicLoginSheet(model: model, service: row.item.service) }
        .sheet(item: $choosingPlaylist) { item in
            if item.service == .netease { NetEasePlaylistChooser(model: model, item: item) }
            else { AppleMusicPlaylistChooser(model: model, item: item) }
        }
        .alert("播放未完成", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
        .task(id: row.item.artworkURL?.absoluteString ?? "") {
            guard let url = row.item.artworkURL else {
                image = nil
                theme = .defaultTheme
                onThemeExtracted?(.defaultTheme)
                return
            }
            let loaded = await CatalogImageCache.shared.image(url, pixels: 256)
            guard !Task.isCancelled else { return }
            let extracted = await MusicArtworkThemeCache.shared.theme(for: url, image: loaded)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
                image = loaded
                theme = extracted
            }
            onThemeExtracted?(extracted)
        }
    }
}
