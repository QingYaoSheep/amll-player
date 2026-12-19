import SwiftUI

/// Pure date formatter helper converting ISO `yyyy-MM-dd` strings into concise localized display dates and years.
enum ArtistReleaseDateFormatter {
    static func display(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "-")
        if parts.count >= 3,
           let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2])
        {
            var comps = DateComponents()
            comps.calendar = Calendar(identifier: .gregorian)
            comps.year = y
            comps.month = m
            comps.day = d
            if let date = comps.date {
                let formatter = DateFormatter()
                formatter.locale = .current
                formatter.dateStyle = .medium
                formatter.timeStyle = .none
                return formatter.string(from: date)
            }
        }
        return trimmed
    }

    static func year(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return nil }
        let prefix = String(trimmed.prefix(4))
        return prefix.allSatisfy(\.isNumber) ? prefix : nil
    }
}

/// 1:1 Apple Music (iOS 26/27) style Artist Detail page:
/// - Full-bleed stretchy portrait softly blurred into a deep sampled ambient canvas
/// - Centered display name + 3-button hero bar (`i` info sheet · large white `▶` · `★` favorite/follow)
/// - Inline frosted Latest Release card with cover, date, title, track count, and `+` library button
/// - Borderless `热门歌曲 >` (top 5, tapping header opens full list)
/// - Horizontal `专辑 >`, `精选歌单`, and `相似艺人`
struct ArtistHeroDetailView<Children: View>: View {
    @Bindable var model: AppModel
    let store: MusicCatalogStore
    let detail: MusicCatalogDetail
    let scope: MusicResourceScope
    let theme: MusicArtworkTheme
    let width: CGFloat
    let onFailure: (String) -> Void
    @ViewBuilder let childrenContent: () -> Children

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var scale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var heroImage: UIImage?
    @State private var loadedHeroURL: URL?
    @State private var scrollY: CGFloat = 0
    @State private var showingAboutSheet = false
    @State private var showingLogin = false
    @State private var isFavorited: Bool?
    @State private var isUpdatingFavorite = false
    @State private var latestAdded = false
    @State private var isAddingLatest = false

    private var heroURL: URL? {
        detail.heroArtworkURL ?? detail.item.artworkURL
    }

    private var isWide: Bool {
        width >= 700 && !typeSize.isAccessibilitySize
    }

    private var baseHeroHeight: CGFloat {
        if isWide { return min(480, max(380, width * 0.45)) }
        return min(540, max(430, width * 1.18))
    }

    private var compactHeaderOpacity: Double {
        let threshold = baseHeroHeight * 0.72
        guard threshold > 0 else { return 0 }
        return min(1, max(0, Double((scrollY - threshold) / 64.0)))
    }

    private var supportsArtistFavorite: Bool {
        if detail.item.service == .appleMusic {
            return model.appleMusicState.capabilities.canFavorite
        }
        if detail.item.service == .netease {
            return true
        }
        return false
    }

    var body: some View {
        let accentGlow = theme.accentGlow(for: colorScheme)

        ZStack(alignment: .top) {
            MusicAmbientCanvas(theme: theme, height: max(820, baseHeroHeight + 380), intensity: 1.0)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    heroHeader(accentGlow: accentGlow)

                    VStack(alignment: .leading, spacing: 28) {
                        if let latest = detail.latestRelease {
                            latestReleaseCard(latest, accentGlow: accentGlow)
                        }

                        if !detail.highlights.isEmpty {
                            topSongsSection
                                .musicScrollBlurReveal()
                        }

                        childrenContent()
                            .musicScrollBlurReveal()

                        if !detail.featuredCollections.isEmpty {
                            featuredCollectionsSection
                                .musicScrollBlurReveal()
                        }

                        if !detail.relatedArtists.isEmpty {
                            relatedArtistsSection
                                .musicScrollBlurReveal()
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 40)
                    .frame(maxWidth: MusicCatalogLayout.maximumWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
            .scrollIndicators(.hidden)
            .musicHideTopScrollEdge()
            .contentMargins(.top, 0, for: .scrollContent)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, next in
                scrollY = next
            }
            .ignoresSafeArea(edges: .top)

            if compactHeaderOpacity > 0.02 {
                floatingCompactHeader(accentGlow: accentGlow)
                    .opacity(compactHeaderOpacity)
                    .offset(y: reduceMotion ? 0 : (1.0 - compactHeaderOpacity) * -10)
                    .allowsHitTesting(compactHeaderOpacity > 0.5)
                    .padding(.horizontal, detail.item.externalURL != nil ? 112 : 74)
                    .padding(.top, 8)
            }
        }
        .sheet(isPresented: $showingAboutSheet) {
            ArtistAboutSheet(detail: detail, heroImage: loadedHeroURL == heroURL ? heroImage : nil, theme: theme)
        }
        .sheet(isPresented: $showingLogin) {
            MusicLoginSheet(model: model, service: detail.item.service)
        }
        .task(id: detail.item.id) {
            isFavorited = detail.item.inFavorites
            latestAdded = detail.latestRelease?.item.inFavorites == true
        }
        .task(id: "\(heroURL?.absoluteString ?? ""):\(Int(width * scale))") {
            guard let url = heroURL else {
                heroImage = nil
                loadedHeroURL = nil
                return
            }
            let targetPixels = Int(max(width, baseHeroHeight) * scale)
            let loaded = await CatalogImageCache.shared.image(url, pixels: min(1400, max(600, targetPixels)))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
                loadedHeroURL = url
                heroImage = loaded
            }
        }
    }

    private func heroHeader(accentGlow: Color) -> some View {
        let stretch = max(0, -scrollY)
        let parallax = scrollY > 0 && !reduceMotion ? scrollY * 0.36 : 0
        let totalHeight = baseHeroHeight + stretch

        return ZStack(alignment: .bottom) {
            // Full-bleed stretchy portrait dissolving seamlessly into the deep sampled canvas.
            SeamlessArtworkBleed(
                image: loadedHeroURL == heroURL ? heroImage : nil,
                placeholderSymbol: "person.fill",
                theme: theme,
                bleedColor: .clear,
                blurStart: 0.52,
                blurRadius: 30,
                alignment: .top,
                dissolvesToClear: true
            )
            .frame(width: width, height: totalHeight)
            .offset(y: -stretch + parallax)
            .clipped()

            // Dual-clear soft scrim keeping white display text crisp with zero horizontal band.
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.24), location: 0.46),
                    .init(color: .black.opacity(colorScheme == .dark ? 0.20 : 0.14), location: 0.78),
                    .init(color: .clear, location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 240)
            .allowsHitTesting(false)

            // Centered artist name + Apple Music 3-button hero bar (`i` / large white `▶` / `★`).
            VStack(alignment: .center, spacing: 18) {
                ArtistDisplayNameView(
                    name: detail.item.name,
                    baseSize: isWide ? 52 : 40,
                    alignment: .center,
                    foreground: .white
                )
                .accessibilityIdentifier("catalogDetailTitle")

                heroActions(accentGlow: accentGlow)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 18)
            .frame(maxWidth: MusicCatalogLayout.maximumWidth, alignment: .center)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(width: width, height: baseHeroHeight, alignment: .bottom)
    }

    private func heroActions(accentGlow: Color) -> some View {
        let primaryPlayItem = detail.highlights.first(where: { $0.item.canPlay })?.item
        let starred = isFavorited == true

        return MusicLiquidGlassGroup(spacing: 20) {
            HStack(spacing: 22) {
                // Left: Info (`i`) opens frosted artist biography sheet.
                Button {
                    AppHaptics.shared.play(.selection)
                    showingAboutSheet = true
                } label: {
                    Image(systemName: "info")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                }
                .buttonStyle(MusicTactilePressStyle(pressedScale: 0.92))
                .musicLiquidGlass(in: Circle(), interactive: true, tint: .white.opacity(0.08))
                .accessibilityLabel("关于歌手")
                .accessibilityIdentifier("artistInfoButton")

                // Center: Large solid white Play button.
                Button {
                    guard let primaryPlayItem else { return }
                    guard model.isConnected(to: primaryPlayItem.service) else { showingLogin = true; return }
                    AppHaptics.shared.play(.controlTap)
                    Task {
                        do { try await model.playCatalog(primaryPlayItem) }
                        catch is CancellationError {} catch { onFailure(error.localizedDescription) }
                    }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Color(red: 0.10, green: 0.12, blue: 0.20))
                        .offset(x: 2)
                        .frame(width: 62, height: 62)
                        .background(.white, in: Circle())
                        .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
                }
                .buttonStyle(MusicTactilePressStyle(pressedScale: 0.92))
                .disabled(primaryPlayItem == nil || model.isPerformingAction)
                .opacity(primaryPlayItem == nil ? 0.5 : 1.0)
                .accessibilityLabel("播放热门歌曲")
                .accessibilityIdentifier("artistHeroPlay")

                // Right: Favorite / Follow artist (`★`).
                if supportsArtistFavorite {
                    Button {
                        toggleArtistFavorite()
                    } label: {
                        Group {
                            if isUpdatingFavorite {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: starred ? "star.fill" : "star")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(starred ? Color.yellow : .white)
                            }
                        }
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                    }
                    .buttonStyle(MusicTactilePressStyle(pressedScale: 0.92))
                    .musicLiquidGlass(in: Circle(), interactive: true, tint: starred ? accentGlow.opacity(0.24) : .white.opacity(0.08))
                    .disabled(isUpdatingFavorite)
                    .accessibilityLabel(starred ? String(localized: "已喜爱歌手") : String(localized: "喜爱歌手"))
                    .accessibilityIdentifier("artistFavoriteButton")
                } else {
                    Color.clear
                        .frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func toggleArtistFavorite() {
        guard model.isConnected(to: detail.item.service) else { showingLogin = true; return }
        if detail.item.service == .appleMusic, isFavorited == true {
            MusicActionToastCenter.shared.show(String(localized: "已喜爱歌手 \(detail.item.name)"), symbol: "star.fill")
            return
        }
        AppHaptics.shared.play(.controlTap)
        isUpdatingFavorite = true
        Task {
            defer { isUpdatingFavorite = false }
            do {
                if detail.item.service == .appleMusic {
                    try await model.mutateAppleLibrary { try await $0.favorite(detail.item) }
                    isFavorited = true
                    MusicActionToastCenter.shared.show(String(localized: "已喜爱歌手 \(detail.item.name)"), symbol: "star.fill")
                } else if detail.item.service == .netease {
                    let next = !(isFavorited ?? false)
                    try await model.mutateNetEase { try await $0.setFavorite(detail.item, enabled: next) }
                    isFavorited = next
                    MusicActionToastCenter.shared.show(
                        next ? String(localized: "已关注歌手 \(detail.item.name)") : String(localized: "已取消关注"),
                        symbol: next ? "star.fill" : "star"
                    )
                }
            } catch is CancellationError {}
            catch { onFailure(error.localizedDescription) }
        }
    }

    private func floatingCompactHeader(accentGlow: Color) -> some View {
        HStack(spacing: 10) {
            CatalogArtwork(url: detail.item.artworkURL, size: 30, isArtist: true)
            Text(detail.item.name)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 6)
            if let firstSong = detail.highlights.first(where: { $0.item.canPlay })?.item {
                Button {
                    AppHaptics.shared.play(.controlTap)
                    Task {
                        do { try await model.playCatalog(firstSong) }
                        catch is CancellationError {} catch { onFailure(error.localizedDescription) }
                    }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(accentGlow, in: Circle())
                }
                .buttonStyle(MusicTactilePressStyle())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .musicLiquidGlass(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.10), radius: 12, y: 4)
        .frame(maxWidth: 420)
    }

    private func latestReleaseCard(_ row: MusicCatalogRow, accentGlow: Color) -> some View {
        let canAddRelease: Bool = {
            if row.item.service == .appleMusic {
                return model.appleMusicState.capabilities.canModifyLibrary && row.item.scope == .catalog
            }
            if row.item.service == .netease {
                return row.item.kind == .album || row.item.kind == .playlist
            }
            return false
        }()

        let releaseBody = HStack(spacing: 14) {
            CatalogArtwork(url: row.item.artworkURL, size: 96, isArtist: false)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(.white.opacity(colorScheme == .dark ? 0.22 : 0.50), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.34 : 0.14), radius: 12, y: 6)

            VStack(alignment: .leading, spacing: 4) {
                if let dateText = ArtistReleaseDateFormatter.display(row.item.releaseDate) {
                    Text(dateText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text(row.item.name)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                if let count = row.item.albumTrackCount, count > 0 {
                    Text("\(count.formatted()) 首歌曲")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if !row.item.subtitle.isEmpty {
                    Text(row.item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())

        return HStack(spacing: 12) {
            if let resource = row.item.resource {
                NavigationLink(value: CatalogRoute.resource(resource)) {
                    releaseBody
                }
                .buttonStyle(MusicTactilePressStyle(pressedScale: 0.985))
            } else {
                releaseBody
            }

            if canAddRelease {
                Button {
                    addLatestRelease(row.item)
                } label: {
                    Group {
                        if isAddingLatest {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: latestAdded ? "checkmark" : "plus")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(latestAdded ? accentGlow : .primary)
                        }
                    }
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
                }
                .buttonStyle(MusicTactilePressStyle(pressedScale: 0.90))
                .musicLiquidGlass(in: Circle(), interactive: true, tint: latestAdded ? accentGlow.opacity(0.18) : nil)
                .disabled(isAddingLatest || latestAdded)
                .accessibilityLabel(latestAdded ? String(localized: "已加入资料库") : String(localized: "加入资料库"))
            }
        }
        .padding(14)
        .musicLiquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: false, tint: colorScheme == .dark ? .white.opacity(0.04) : nil)
    }

    private func addLatestRelease(_ item: MusicCatalogItem) {
        guard model.isConnected(to: item.service) else { showingLogin = true; return }
        AppHaptics.shared.play(.controlTap)
        isAddingLatest = true
        Task {
            defer { isAddingLatest = false }
            do {
                if item.service == .appleMusic {
                    try await model.mutateAppleLibrary { try await $0.addToLibrary(item) }
                    latestAdded = true
                    MusicActionToastCenter.shared.show(String(localized: "已加入资料库"), symbol: "checkmark.circle.fill")
                } else if item.service == .netease {
                    try await model.mutateNetEase { try await $0.setFavorite(item, enabled: true) }
                    latestAdded = true
                    MusicActionToastCenter.shared.show(String(localized: "已收藏专辑"), symbol: "checkmark.circle.fill")
                }
            } catch is CancellationError {}
            catch { onFailure(error.localizedDescription) }
        }
    }

    private var topSongsSection: some View {
        let displayed = Array(detail.highlights.prefix(5))
        return VStack(alignment: .leading, spacing: 8) {
            Group {
                if detail.highlights.count > 5 {
                    NavigationLink(value: CatalogRoute.artistTopSongs(artistName: detail.item.name, rows: detail.highlights)) {
                        HStack(spacing: 6) {
                            Text("热门歌曲")
                                .font(.title2.bold())
                                .foregroundStyle(.primary)
                            Image(systemName: "chevron.right")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 40, alignment: .leading)
                    }
                    .buttonStyle(MusicContentButtonStyle())
                } else {
                    Text("热门歌曲")
                        .font(.title2.bold())
                }
            }
            .accessibilityAddTraits(.isHeader)

            // Native Apple Music borderless track list sitting directly over the ambient canvas.
            VStack(spacing: 0) {
                ForEach(Array(displayed.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Rectangle()
                            .fill(Color.primary.opacity(0.09))
                            .frame(height: 0.5)
                            .padding(.leading, 56)
                    }
                    CatalogRowView(
                        model: model,
                        row: row,
                        tapToPlay: true,
                        compact: true,
                        subtitleStyle: .artistTopSong
                    )
                }
            }
        }
    }

    private var featuredCollectionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("精选歌单")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(detail.featuredCollections) { row in
                        MusicCatalogCard(model: model, row: row, width: 152)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    private var relatedArtistsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("相似艺人")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(detail.relatedArtists) { row in
                        if let resource = row.item.resource {
                            NavigationLink(value: CatalogRoute.resource(resource)) {
                                VStack(spacing: 8) {
                                    CatalogArtwork(url: row.item.artworkURL, size: 96, isArtist: true)
                                        .overlay {
                                            Circle()
                                                .strokeBorder(
                                                    LinearGradient(
                                                        colors: [.white.opacity(0.45), .white.opacity(0.08)],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    ),
                                                    lineWidth: 0.75
                                                )
                                        }
                                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.34 : 0.12), radius: 12, y: 6)
                                    Text(row.item.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                        .frame(width: 100)
                                }
                            }
                            .buttonStyle(MusicTactilePressStyle())
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }
}

/// Frosted modal biography sheet opened by the `i` button on the Apple Music Artist hero bar.
struct ArtistAboutSheet: View {
    let detail: MusicCatalogDetail
    let heroImage: UIImage?
    let theme: MusicArtworkTheme

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let accentGlow = theme.accentGlow(for: colorScheme)

        NavigationStack {
            ZStack(alignment: .top) {
                MusicAmbientCanvas(theme: theme, height: 520, intensity: 0.95)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(spacing: 16) {
                            CatalogArtwork(url: detail.item.artworkURL, size: 72, isArtist: true)
                                .shadow(color: accentGlow.opacity(0.35), radius: 12, y: 5)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(detail.item.name)
                                    .font(.title2.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                Text("关于歌手")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        if !detail.genres.isEmpty {
                            FlowChipLayout(spacing: 8, lineSpacing: 8) {
                                ForEach(detail.genres, id: \.self) { genre in
                                    Text(genre)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(accentGlow)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 5)
                                        .background(accentGlow.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())
                                }
                            }
                        }

                        if let about = MusicCatalogText.description(detail.about) {
                            Text(about)
                                .font(.body)
                                .lineSpacing(6)
                                .foregroundStyle(.primary.opacity(0.92))
                                .textSelection(.enabled)
                        } else {
                            ContentUnavailableView(
                                "暂无歌手简介",
                                systemImage: "person.text.rectangle",
                                description: Text("当前音乐服务未提供 \(detail.item.name) 的详细简介。")
                            )
                            .padding(.top, 12)
                        }

                        if detail.item.externalURL != nil {
                            HStack(spacing: 12) {
                                if let url = detail.item.externalURL {
                                    ShareLink(item: url) {
                                        Label("分享", systemImage: "square.and.arrow.up")
                                            .font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 16)
                                            .frame(minHeight: 42)
                                    }
                                    .musicLiquidGlass(in: Capsule(), interactive: true)
                                }
                                CatalogExternalLink(item: detail.item)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 42)
                                    .musicLiquidGlass(in: Capsule(), interactive: true)
                            }
                            .padding(.top, 6)
                        }
                    }
                    .padding(22)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("关于 \(detail.item.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Borderless full list of an artist's top songs pushed from `热门歌曲 >`.
struct ArtistTopSongsView: View {
    @Bindable var model: AppModel
    let artistName: String
    let rows: [MusicCatalogRow]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .top) {
            MusicAmbientCanvas(theme: .defaultTheme, height: 520, intensity: 0.72)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(artistName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("热门歌曲")
                            .font(.largeTitle.bold())
                    }
                    .padding(.top, 56)

                    LazyVStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 {
                                Rectangle()
                                    .fill(Color.primary.opacity(0.09))
                                    .frame(height: 0.5)
                                    .padding(.leading, 56)
                            }
                            CatalogRowView(
                                model: model,
                                row: row,
                                tapToPlay: true,
                                compact: true,
                                subtitleStyle: .artistTopSong
                            )
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 36)
                .frame(maxWidth: MusicCatalogLayout.maximumWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .musicHideTopScrollEdge()

            HStack {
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
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .background { MusicInteractivePopEnabler() }
        .musicBorderlessNavigation()
    }
}

/// Paginated full album grid pushed from `专辑 >` on the artist page.
struct ArtistAllAlbumsView: View {
    @Bindable var model: AppModel
    let store: MusicCatalogStore
    let artistName: String
    let query: MusicCatalogQuery

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let state = store.page(query)
        ZStack(alignment: .top) {
            MusicAmbientCanvas(theme: .defaultTheme, height: 520, intensity: 0.72)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(artistName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("catalog.albums")
                            .font(.largeTitle.bold())
                    }
                    .padding(.top, 56)

                    MusicCatalogGrid(model: model, rows: state.rows)

                    CatalogPageFooter(state: state) { more, force in
                        await state.load(query: query, provider: store.provider, more: more, force: force)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 36)
                .frame(maxWidth: MusicCatalogLayout.maximumWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .musicHideTopScrollEdge()

            HStack {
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
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .background { MusicInteractivePopEnabler() }
        .musicBorderlessNavigation()
        .task(id: query) {
            await state.load(query: query, provider: store.provider)
        }
    }
}
