import SwiftUI

/// Full-bleed immersive Artist profile page with stretchy edge-to-edge hero portrait,
/// progressive bottom blur + sampled color melt, Apple Music style Expanded Heavy typography,
/// staggered entrance & shimmer sweep, floating compact glass header, and rich modular sections.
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

    private var heroURL: URL? {
        detail.heroArtworkURL ?? detail.item.artworkURL
    }

    private var isWide: Bool {
        width >= 700 && !typeSize.isAccessibilitySize
    }

    private var baseHeroHeight: CGFloat {
        if isWide { return min(470, max(380, width * 0.44)) }
        return min(520, max(390, width * 1.12))
    }

    private var compactHeaderOpacity: Double {
        let threshold = baseHeroHeight * 0.68
        guard threshold > 0 else { return 0 }
        return min(1, max(0, Double((scrollY - threshold) / 64.0)))
    }

    var body: some View {
        let heroFloor = theme.heroFloorColor(for: colorScheme)
        let accentGlow = theme.accentGlow(for: colorScheme)
        let meltColor = colorScheme == .dark ? heroFloor : theme.bottomBleedColor(for: .dark)

        ZStack(alignment: .top) {
            MusicAmbientCanvas(theme: theme, height: max(620, baseHeroHeight + 240), intensity: 1.0)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    heroHeader(meltColor: meltColor, heroFloor: heroFloor, accentGlow: accentGlow)

                    VStack(alignment: .leading, spacing: 28) {
                        if let latest = detail.latestRelease {
                            latestReleaseCard(latest, accentGlow: accentGlow)
                                .musicScrollBlurReveal()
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

                        if let about = MusicCatalogText.description(detail.about) {
                            aboutArtistSection(about, accentGlow: accentGlow)
                                .musicScrollBlurReveal()
                        }

                        if !detail.relatedArtists.isEmpty {
                            relatedArtistsSection
                                .musicScrollBlurReveal()
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 36)
                    .frame(maxWidth: MusicCatalogLayout.maximumWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, next in
                scrollY = next
            }
            .ignoresSafeArea(edges: .top)

            // Floating compact Liquid Glass header that materializes once the hero scrolls past.
            if compactHeaderOpacity > 0.02 {
                floatingCompactHeader(accentGlow: accentGlow)
                    .opacity(compactHeaderOpacity)
                    .offset(y: reduceMotion ? 0 : (1.0 - compactHeaderOpacity) * -10)
                    .allowsHitTesting(compactHeaderOpacity > 0.5)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
            }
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

    private func heroHeader(meltColor: Color, heroFloor: Color, accentGlow: Color) -> some View {
        let stretch = max(0, -scrollY)
        let parallax = scrollY > 0 && !reduceMotion ? scrollY * 0.38 : 0
        let totalHeight = baseHeroHeight + stretch

        return ZStack(alignment: .bottomLeading) {
            // Stretchy full-bleed portrait with seamless progressive bottom blur & sampled color melt.
            SeamlessArtworkBleed(
                image: loadedHeroURL == heroURL ? heroImage : nil,
                placeholderSymbol: "person.fill",
                theme: theme,
                bleedColor: colorScheme == .dark ? heroFloor : meltColor,
                blurStart: 0.42,
                blurRadius: 30,
                alignment: .top
            )
            .frame(width: width, height: totalHeight)
            .offset(y: -stretch + parallax)
            .clipped()

            // Seamless atmospheric wash connecting bottom of hero into page canvas.
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: (colorScheme == .dark ? heroFloor : meltColor).opacity(0.32), location: 0.45),
                    .init(color: (colorScheme == .dark ? heroFloor : meltColor).opacity(0.86), location: 0.85),
                    .init(color: colorScheme == .dark ? heroFloor : meltColor, location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 220)
            .allowsHitTesting(false)

            // Display title, genre pills & floating Liquid Glass action controls.
            VStack(alignment: isWide ? .leading : .center, spacing: 14) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                    Text("认证艺人")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.white.opacity(0.16), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.5) }

                ArtistDisplayNameView(
                    name: detail.item.name,
                    baseSize: isWide ? 54 : 42,
                    alignment: isWide ? .leading : .center,
                    foreground: .white
                )

                if !detail.genres.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(detail.genres, id: \.self) { genre in
                                Text(genre)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(.white.opacity(0.15), in: Capsule())
                                    .overlay { Capsule().strokeBorder(.white.opacity(0.26), lineWidth: 0.5) }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .frame(maxWidth: isWide ? nil : .infinity, alignment: isWide ? .leading : .center)
                }

                heroActions(accentGlow: accentGlow)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 26)
            .frame(maxWidth: MusicCatalogLayout.maximumWidth, alignment: isWide ? .leading : .center)
            .frame(maxWidth: .infinity, alignment: isWide ? .leading : .center)
        }
        .frame(width: width, height: baseHeroHeight, alignment: .bottom)
        .overlay(alignment: .bottom) {
            // Subtle feather fading light-mode hero floor into the light page canvas underneath.
            if colorScheme == .light {
                LinearGradient(
                    colors: [meltColor.opacity(0.0), heroFloor.opacity(0.25)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 18)
                .offset(y: 18)
                .allowsHitTesting(false)
            }
        }
    }

    private func heroActions(accentGlow: Color) -> some View {
        let primaryPlayItem = detail.highlights.first(where: { $0.item.canPlay })?.item
        return MusicLiquidGlassGroup(spacing: 12) {
            HStack(spacing: 12) {
                if let primaryPlayItem {
                    Button {
                        AppHaptics.shared.play(.controlTap)
                        Task {
                            do { try await model.playCatalog(primaryPlayItem) }
                            catch is CancellationError {} catch { onFailure(error.localizedDescription) }
                        }
                    } label: {
                        Label("播放热门歌曲", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .frame(minHeight: 46)
                            .background(
                                LinearGradient(
                                    colors: [accentGlow, MusicProductStyle.filledAccent],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: Capsule()
                            )
                            .overlay { Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 0.6) }
                            .shadow(color: accentGlow.opacity(0.42), radius: 14, y: 6)
                    }
                    .buttonStyle(MusicTactilePressStyle())
                }

                if let url = detail.item.externalURL {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .contentShape(Circle())
                    }
                    .buttonStyle(MusicTactilePressStyle())
                    .background(.white.opacity(0.18), in: Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(0.30), lineWidth: 0.6) }
                    .accessibilityLabel("分享")
                }

                if detail.item.externalURL != nil {
                    Button {
                        if let webURL = detail.item.externalURL {
                            UIApplication.shared.open(webURL)
                        }
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .contentShape(Circle())
                    }
                    .buttonStyle(MusicTactilePressStyle())
                    .background(.white.opacity(0.18), in: Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(0.30), lineWidth: 0.6) }
                    .accessibilityLabel(Text("在 \(detail.item.service.title) 打开"))
                }
            }
        }
    }

    private func floatingCompactHeader(accentGlow: Color) -> some View {
        HStack(spacing: 10) {
            CatalogArtwork(url: detail.item.artworkURL, size: 32, isArtist: true)
            Text(detail.item.name)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let firstSong = detail.highlights.first(where: { $0.item.canPlay })?.item {
                Button {
                    AppHaptics.shared.play(.controlTap)
                    Task {
                        do { try await model.playCatalog(firstSong) }
                        catch is CancellationError {} catch { onFailure(error.localizedDescription) }
                    }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(accentGlow, in: Circle())
                }
                .buttonStyle(MusicTactilePressStyle())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .musicLiquidGlass(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.10), radius: 12, y: 4)
        .frame(maxWidth: 460)
    }

    private func latestReleaseCard(_ row: MusicCatalogRow, accentGlow: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("最新发行")
                .font(.title2.bold())
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)

            let cardContent = HStack(spacing: 16) {
                CatalogArtwork(url: row.item.artworkURL, size: 92, isArtist: false)
                    .shadow(color: accentGlow.opacity(0.32), radius: 14, y: 6)

                VStack(alignment: .leading, spacing: 5) {
                    Text(row.item.releaseDate ?? String(localized: "最新发布"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(accentGlow)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(accentGlow.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())

                    Text(row.item.name)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    if !row.item.subtitle.isEmpty {
                        Text(row.item.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))

            Group {
                if let resource = row.item.resource {
                    NavigationLink(value: CatalogRoute.resource(resource)) {
                        cardContent
                    }
                    .buttonStyle(MusicTactilePressStyle(pressedScale: 0.985))
                } else {
                    cardContent
                }
            }
            .musicLiquidGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: true, tint: accentGlow.opacity(0.14))
        }
    }

    private var topSongsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("热门歌曲")
                .font(.title2.bold())
                .padding(.horizontal, 4)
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

    private var featuredCollectionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("精选歌单")
                .font(.title2.bold())
                .padding(.horizontal, 4)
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
        }
    }

    private func aboutArtistSection(_ about: String, accentGlow: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("关于这位歌手")
                .font(.title2.bold())
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)

            ZStack(alignment: .topLeading) {
                if let heroImage {
                    Image(uiImage: heroImage)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 36)
                        .opacity(colorScheme == .dark ? 0.30 : 0.16)
                        .clipped()
                }

                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "quote.opening")
                        .font(.title.weight(.bold))
                        .foregroundStyle(accentGlow.opacity(0.75))
                        .accessibilityHidden(true)

                    MusicDetailDescription(text: about)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .clipShape(RoundedRectangle(cornerRadius: SettingsCorners.card, style: .continuous))
            .musicLiquidGlass(in: RoundedRectangle(cornerRadius: SettingsCorners.card, style: .continuous))
        }
    }

    private var relatedArtistsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("相似艺人")
                .font(.title2.bold())
                .padding(.horizontal, 4)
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
        }
    }
}
