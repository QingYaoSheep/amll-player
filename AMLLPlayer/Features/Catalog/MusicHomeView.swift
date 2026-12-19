import SwiftUI

struct MusicHomeAccountMenu: View {
    @Bindable var model: AppModel
    let profile: MusicProfile?
    let devices: () -> Void
    @State private var showingAccounts = false
    @State private var showingSettings = false

    var body: some View {
        Menu {
            Text(model.selectedMusicService.title + " · " + model.connectionSummary(model.selectedMusicService))
            ForEach(MusicServiceID.allCases) { service in
                Button { model.selectMusicService(service) } label: {
                    Label(service.title + " · " + model.connectionSummary(service),
                          systemImage: service == model.selectedMusicService ? "checkmark" : "music.note")
                }
            }
            Divider()
            Button { showingAccounts = true } label: {
                Label("管理音乐来源", systemImage: "person.crop.circle")
            }
            Button { showingSettings = true } label: {
                Label("settings.open", systemImage: "gearshape")
            }
            .accessibilityIdentifier("openSettings")
            if model.currentServiceConnected { Button("player.devices", systemImage: "airplayaudio", action: devices) }
        } label: {
            Group {
                if let url = profile?.avatarURL {
                    CatalogArtwork(url: url, size: 36, isArtist: true)
                        .overlay {
                            Circle().strokeBorder(.white.opacity(0.32), lineWidth: 0.75)
                        }
                } else {
                    ZStack {
                        Circle()
                            .fill(MusicProductStyle.accent.opacity(0.16))
                        Image(systemName: "person.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(MusicProductStyle.accent)
                    }
                    .frame(width: 36, height: 36)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .accessibilityLabel(Text("账户与音乐来源，\(model.selectedMusicService.title)"))
        .accessibilityIdentifier("musicSourceMenu")
        .navigationDestination(isPresented: $showingAccounts) {
            MusicAccountsView(model: model)
                .toolbar(.visible, for: .navigationBar)
        }
        .navigationDestination(isPresented: $showingSettings) {
            SettingsView(model: model)
                .toolbar(.visible, for: .navigationBar)
        }
    }
}

struct CatalogHomeView: View {
    @Bindable var model: AppModel
    @Bindable var store: MusicCatalogStore
    let openPlayer: () -> Void
    var onOpenSearch: (String?) -> Void = { _ in }
    var onOpenDevices: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var focusedFeaturedID: String?
    @State private var heroThemes: [String: MusicArtworkTheme] = [:]
    @State private var fmFailure: String?

    private var context: String { "\(store.identity):\(model.currentServiceConnected):\(model.canBrowseCurrentService)" }

    private var activeTheme: MusicArtworkTheme {
        if let focusedFeaturedID, let matched = heroThemes[focusedFeaturedID] {
            return matched
        }
        if let first = store.home.featured.first?.0.item.id, let matched = heroThemes[first] {
            return matched
        }
        return .defaultTheme
    }

    private var quickPickRows: [MusicCatalogRow] {
        var seen = Set<String>()
        var result: [MusicCatalogRow] = []
        let queries: [MusicHomeQuery] = [
            .catalog(.collection(.dailySongs)),
            .catalog(.collection(.topTracks)),
            .catalog(.collection(.recent)),
            .catalog(.collection(.savedTracks)),
        ]
        for query in queries {
            for row in store.home.state(query).rows where row.item.kind == .track && row.item.canPlay {
                if seen.insert(row.item.id).inserted {
                    result.append(row)
                }
                if result.count >= 8 { return result }
            }
        }
        return result
    }

    var body: some View {
        GeometryReader { geometry in
            let ambientAccent = activeTheme.accentGlow(for: colorScheme)
            ZStack {
                MusicAmbientCanvas(theme: activeTheme, height: 640, intensity: 1.0)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 28) {
                            borderlessHeader
                            if !model.currentServiceConnected || !model.canBrowseCurrentService {
                                MusicConnectionCard(model: model).padding(.horizontal, 20)
                            }
                            if model.currentServiceConnected && !model.canBrowseCurrentService, let item = model.playbackSnapshot?.item {
                                Button(action: openPlayer) {
                                    Label("打开 \(item.title) 的歌词", systemImage: "quote.bubble")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 16)
                                        .frame(minHeight: 44)
                                }
                                .buttonStyle(MusicTactilePressStyle())
                                .musicLiquidGlass(in: Capsule(), interactive: true)
                                .padding(.horizontal, 20)
                            }
                            if model.canBrowseCurrentService {
                                discoveryHeader(accentColor: ambientAccent, proxy: proxy)
                                featured(width: MusicHomeLayout.featuredWidth(in: geometry.size.width, largeText: typeSize.isAccessibilitySize))
                                if !quickPickRows.isEmpty {
                                    MusicHomeQuickPicksShelf(model: model, rows: quickPickRows, width: geometry.size.width)
                                        .musicScrollBlurReveal()
                                }
                                ForEach(store.home.sections) { section in
                                    MusicHomeShelf(
                                        model: model,
                                        home: store.home,
                                        section: section,
                                        state: store.home.state(section.query),
                                        width: MusicHomeLayout.coverWidth(in: geometry.size.width, largeText: typeSize.isAccessibilitySize),
                                        viewportWidth: geometry.size.width,
                                        accentColor: ambientAccent
                                    )
                                    .musicScrollBlurReveal()
                                    .id(section.id)
                                }
                            }
                        }
                        .frame(maxWidth: MusicCatalogLayout.maximumWidth, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                        .padding(.bottom, 36)
                    }
                    .scrollIndicators(.hidden)
                    .musicHideTopScrollEdge()
                    .refreshable {
                        await store.home.refresh()
                        if model.currentServiceConnected { await store.loadProfile(force: true) }
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier("catalogHome")
        .task(id: context) {
            store.home.configure(connected: model.currentServiceConnected, browsing: model.canBrowseCurrentService)
            async let featured: Void = store.home.prime()
            if model.currentServiceConnected && model.canBrowseCurrentService { await store.loadProfile() }
            await featured
        }
        .onChange(of: focusedFeaturedID) { old, new in
            if old != nil, new != nil, old != new {
                AppHaptics.shared.play(.selection)
            }
        }
        .alert("私人 FM 暂不可用", isPresented: Binding(get: { fmFailure != nil }, set: { if !$0 { fmFailure = nil } })) {
            Button("好", role: .cancel) { fmFailure = nil }
        } message: { Text(fmFailure ?? "") }
    }

    private var borderlessHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(MusicHomeGreeting.text())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            MusicLiquidGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    if model.selectedMusicService == .netease {
                        NetEaseFriendsButton(model: model)
                            .musicLiquidGlass(in: Circle(), interactive: true)
                    }
                    MusicHomeAccountMenu(model: model, profile: store.profile, devices: onOpenDevices)
                        .musicLiquidGlass(in: Circle(), interactive: true)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 2)
    }

    @ViewBuilder
    private func discoveryHeader(accentColor: Color, proxy: ScrollViewProxy) -> some View {
        let pills = MusicHomeMoodPillsStrip.make(
            service: model.selectedMusicService,
            sections: store.home.sections,
            connected: model.currentServiceConnected
        )
        VStack(alignment: .leading, spacing: 12) {
            MusicHomeDiscoveryBar(
                serviceTitle: model.selectedMusicService.title,
                accentColor: accentColor
            ) {
                onOpenSearch(nil)
            }
            .padding(.horizontal, 20)

            if !pills.isEmpty {
                MusicHomeMoodPillsStrip(pills: pills, accentColor: accentColor) { pill in
                    if pill.startsPersonalFM {
                        startPersonalFM()
                    } else if let targetID = pill.targetSectionID {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.88)) {
                            proxy.scrollTo(targetID, anchor: .top)
                        }
                    } else if let prefill = pill.searchPrefill {
                        onOpenSearch(prefill)
                    }
                }
            }
        }
    }

    private func startPersonalFM() {
        if model.netEasePlayback.isPersonalFM, model.playbackSnapshot?.isPlaying == true {
            openPlayer()
            return
        }
        let contextID = model.catalog.identity
        Task {
            do {
                try await model.netEasePlayback.startPersonalFM()
                if model.selectedMusicService == .netease, contextID == model.catalog.identity { openPlayer() }
            } catch is CancellationError {} catch { fmFailure = error.localizedDescription }
        }
    }

    @ViewBuilder
    private func featured(width: CGFloat) -> some View {
        let cards = store.home.featured
        let fm = model.selectedMusicService == .netease && model.currentServiceConnected
        let motionDisabled = reduceMotion
        if !cards.isEmpty || fm {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.home.hasRecentFeaturedTracks ? "最近播放" : "为你精选")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    if let name = store.profile?.displayName {
                        Text("为 \(name) 精选")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)

                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(cards.prefix(1), id: \.0.id) { row, category in
                            featuredCard(row: row, category: category, width: width, motionDisabled: motionDisabled)
                                .id(row.item.id)
                        }
                        if fm {
                            MusicHomeFMCard(model: model, width: width, openPlayer: openPlayer)
                                .id("personal-fm")
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    let distance = min(1.0, abs(phase.value))
                                    return content
                                        .blur(radius: motionDisabled ? 0 : distance * 6.5)
                                        .scaleEffect(motionDisabled ? 1.0 : 1.0 - distance * 0.075)
                                        .opacity(1.0 - distance * 0.22)
                                        .offset(y: motionDisabled ? 0 : distance * 12)
                                        .rotation3DEffect(
                                            .degrees(motionDisabled ? 0 : phase.value * -7.0),
                                            axis: (x: 0, y: 1, z: 0),
                                            perspective: 0.55
                                        )
                                }
                        }
                        ForEach(cards.dropFirst(), id: \.0.id) { row, category in
                            featuredCard(row: row, category: category, width: width, motionDisabled: motionDisabled)
                                .id(row.item.id)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, 12)
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $focusedFeaturedID)
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .accessibilityIdentifier("musicHomeFeatured")
            }
        }
    }

    private func featuredCard(row: MusicCatalogRow, category: String, width: CGFloat, motionDisabled: Bool) -> some View {
        MusicHomeCard(
            model: model,
            row: row,
            width: width,
            category: category,
            onThemeExtracted: { extracted in
                heroThemes[row.item.id] = extracted
            }
        )
        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
            let distance = min(1.0, abs(phase.value))
            return content
                .blur(radius: motionDisabled ? 0 : distance * 6.5)
                .scaleEffect(motionDisabled ? 1.0 : 1.0 - distance * 0.075)
                .opacity(1.0 - distance * 0.22)
                .offset(y: motionDisabled ? 0 : distance * 12)
                .rotation3DEffect(
                    .degrees(motionDisabled ? 0 : phase.value * -7.0),
                    axis: (x: 0, y: 1, z: 0),
                    perspective: 0.55
                )
        }
    }
}

private struct MusicHomeShelf: View {
    @Bindable var model: AppModel
    let home: MusicHomeStore
    let section: MusicHomeSection
    @Bindable var state: MusicHomeSectionState
    let width: CGFloat
    let viewportWidth: CGFloat
    let accentColor: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if section.query == .recommendations {
                ForEach(state.groups) { group in
                    AnyView(MusicHomeShelf(
                        model: model,
                        home: home,
                        section: group,
                        state: home.state(group.query),
                        width: width,
                        viewportWidth: viewportWidth,
                        accentColor: accentColor
                    ))
                }
                if state.next != nil {
                    Button {
                        Task { await home.load(section.query, more: true) }
                    } label: {
                        Label("更多推荐栏目", systemImage: "plus.circle")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .frame(minHeight: 42)
                    }
                    .buttonStyle(MusicTactilePressStyle())
                    .musicLiquidGlass(in: Capsule(), interactive: true)
                    .padding(.horizontal, 20)
                }
            } else if let replay = state.replay {
                replayHeroCard(replay)
            } else if !state.rows.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    NavigationLink(value: CatalogRoute.home(section)) {
                        HStack(spacing: 8) {
                            Text(section.title)
                                .font(.title2.bold())
                                .foregroundStyle(.primary)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                                .background(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06), in: Circle())
                        }
                        .frame(minHeight: 44, alignment: .leading)
                    }
                    .padding(.horizontal, 20)
                    .accessibilityAddTraits(.isHeader)

                    if let subtitle = section.subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 20)
                    }

                    let pureTracks = state.rows.allSatisfy { $0.item.kind == .track }
                    if pureTracks && state.rows.count >= 3 {
                        MusicHomeSongColumnsShelf(model: model, rows: state.rows, viewportWidth: viewportWidth)
                    } else {
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(Array(state.rows.prefix(12))) { row in
                                    MusicHomeCard(model: model, row: row, width: width)
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .contentMargins(.horizontal, 20, for: .scrollContent)
                        .scrollTargetBehavior(.viewAligned)
                        .scrollPosition(id: $state.scrollAnchor)
                        .scrollIndicators(.hidden)
                        .scrollClipDisabled()
                    }
                }
            }
            if state.loadedAt == nil && state.error == nil { MusicSkeleton().padding(.horizontal, 20) }
            if let error = state.error {
                VStack(alignment: .leading) {
                    Text(section.title).font(.headline)
                    CatalogErrorView(error: error) { await home.load(section.query, force: true) }
                }.padding(.horizontal, 20)
            }
        }
        .task { await home.load(section.query) }
        .animation(reduceMotion ? nil : MusicProductMotion.change, value: state.rows.isEmpty)
    }

    private func replayHeroCard(_ replay: MusicReplaySummary) -> some View {
        NavigationLink(value: CatalogRoute.replay) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    ZStack {
                        Circle().fill(.white.opacity(0.22))
                        Image(systemName: "sparkles")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 44, height: 44)
                    Spacer()
                    Text("REPLAY")
                        .font(.caption2.weight(.heavy))
                        .tracking(1.6)
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.16), in: Capsule())
                }

                Spacer(minLength: 16)

                Text("\(replay.year) 年度回顾")
                    .font(.system(size: 32, weight: .heavy).width(.expanded))
                    .tracking(-0.6)
                    .minimumScaleFactor(0.7)
                Text("重温你听过的歌曲、专辑与歌手")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.88))

                Label("查看回顾", systemImage: "arrow.right")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.white.opacity(0.22), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 0.5) }
            }
            .foregroundStyle(.white)
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: 230, alignment: .leading)
            .background {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        SIMD2(0, 0), SIMD2(0.5, 0), SIMD2(1, 0),
                        SIMD2(0, 0.5), SIMD2(0.6, 0.4), SIMD2(1, 0.5),
                        SIMD2(0, 1), SIMD2(0.5, 1), SIMD2(1, 1),
                    ],
                    colors: [
                        Color(red: 0.96, green: 0.24, blue: 0.36),
                        Color(red: 0.72, green: 0.14, blue: 0.46),
                        Color(red: 0.28, green: 0.18, blue: 0.72),
                        Color(red: 0.85, green: 0.12, blue: 0.28),
                        Color(red: 0.52, green: 0.08, blue: 0.32),
                        Color(red: 0.18, green: 0.12, blue: 0.42),
                        Color(red: 0.26, green: 0.04, blue: 0.12),
                        Color(red: 0.14, green: 0.03, blue: 0.12),
                        Color(red: 0.08, green: 0.06, blue: 0.22),
                    ],
                    smoothsColors: true
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 0.75
                    )
            }
            .shadow(color: MusicProductStyle.filledAccent.opacity(0.32), radius: 18, y: 8)
        }
        .buttonStyle(MusicTactilePressStyle(pressedScale: 0.98))
        .padding(.horizontal, 20)
    }
}

struct MusicHomeCard: View {
    @Bindable var model: AppModel
    let row: MusicCatalogRow
    let width: CGFloat
    var category: String?
    var onThemeExtracted: ((MusicArtworkTheme) -> Void)? = nil
    @State private var failure: String?
    @State private var login = false
    @State private var choosing: MusicCatalogItem?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if row.item.kind == .track || row.item.kind == .station {
                Button { play() } label: { content }
            } else if let resource = row.item.resource {
                NavigationLink(value: CatalogRoute.resource(resource)) { content }
            } else { content }
        }
        .buttonStyle(MusicTactilePressStyle(pressedScale: category != nil ? 0.975 : 0.96))
        .accessibilityIdentifier("homeCard:" + row.item.id)
        .contextMenu {
            if row.item.canPlay {
                Button("播放", systemImage: "play.fill") { play() }
                if row.item.kind == .playlist || row.item.kind == .album {
                    Button("随机播放", systemImage: "shuffle") { play(shuffled: true) }
                }
            }
            if row.item.kind == .track {
                TrackContextMenuContent(
                    model: model,
                    item: row.item,
                    onChoosePlaylist: { choosing = $0 },
                    onRequireLogin: { login = true },
                    onFailure: { failure = $0 }
                )
            } else {
                if row.item.service == .netease {
                    NetEaseItemActions(model: model, item: row.item, onChoosePlaylist: { choosing = $0 }, onFailure: { failure = $0 })
                } else if row.item.service == .appleMusic {
                    AppleMusicItemActions(model: model, item: row.item, onChoosePlaylist: { choosing = $0 }, onFailure: { failure = $0 })
                }
                if let url = row.item.externalURL {
                    ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
                }
                CatalogExternalLink(item: row.item)
            }
        }
        .sheet(isPresented: $login) { MusicLoginSheet(model: model, service: row.item.service) }
        .sheet(item: $choosing) { item in
            if item.service == .netease { NetEasePlaylistChooser(model: model, item: item) }
            else { AppleMusicPlaylistChooser(model: model, item: item) }
        }
        .alert("操作未完成", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let category {
                MusicHomePoster(
                    item: row.item,
                    category: category,
                    width: width,
                    onThemeExtracted: onThemeExtracted
                )
            } else {
                let isArtist = row.item.kind == .artist
                let corner: CGFloat = isArtist ? width / 2 : 16
                CatalogArtwork(url: row.item.artworkURL, size: width, isArtist: isArtist)
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: colorScheme == .dark
                                        ? [.white.opacity(0.22), .white.opacity(0.05)]
                                        : [.white.opacity(0.65), .black.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.6
                            )
                    }
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.12), radius: isArtist ? 12 : 10, y: 5)
                Text(row.item.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(isArtist ? .center : .leading)
                    .frame(maxWidth: .infinity, alignment: isArtist ? .center : .leading)
                if !row.item.subtitle.isEmpty {
                    Text(row.item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(isArtist ? .center : .leading)
                        .frame(maxWidth: .infinity, alignment: isArtist ? .center : .leading)
                }
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func play(shuffled: Bool = false) {
        guard model.isConnected(to: row.item.service) else { login = true; return }
        guard row.item.canPlay else { failure = String(localized: "暂时无法播放。可以试试在官方 App 中打开。"); return }
        AppHaptics.shared.play(.controlTap)
        Task {
            do { try await model.playCatalog(row.item, shuffled: shuffled) }
            catch is CancellationError {} catch { failure = error.localizedDescription }
        }
    }
}

private struct MusicHomePoster: View {
    let item: MusicCatalogItem
    let category: String
    let width: CGFloat
    var onThemeExtracted: ((MusicArtworkTheme) -> Void)? = nil

    @Environment(\.displayScale) private var scale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var theme: MusicArtworkTheme = .defaultTheme
    @State private var loadedURL: URL?

    var body: some View {
        let motionDisabled = reduceMotion
        let posterHeight = MusicHomeLayout.featuredHeight(for: width)
        let bleedColor = (loadedURL == item.artworkURL ? theme : .defaultTheme).bottomBleedColor(for: .dark)
        let glowColor = (loadedURL == item.artworkURL ? theme : .defaultTheme).accentGlow(for: .dark)

        ZStack(alignment: .bottomLeading) {
            // Full-bleed artwork with progressive bottom blur melting seamlessly into bottom edge color.
            SeamlessArtworkBleed(
                image: loadedURL == item.artworkURL ? image : nil,
                placeholderSymbol: item.kind?.symbol ?? "music.note",
                theme: loadedURL == item.artworkURL ? theme : .defaultTheme,
                bleedColor: bleedColor,
                blurStart: 0.44,
                blurRadius: 24
            )
            .visualEffect { content, proxy in
                let minX = proxy.frame(in: .scrollView(axis: .horizontal)).minX
                let clamped = max(-24.0, min(24.0, -minX * 0.08))
                return content
                    .scaleEffect(motionDisabled ? 1.0 : 1.06)
                    .offset(x: motionDisabled ? 0 : clamped)
            }

            // Editorial scrim only where large text sits so contrast stays crisp under Dynamic Type.
            VStack(alignment: .leading, spacing: 6) {
                Text(category)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.5) }
                    .environment(\.colorScheme, .dark)

                Text(item.name)
                    .font(.system(size: typeSize.isAccessibilitySize ? 32 : 30, weight: .heavy).width(.expanded))
                    .tracking(-0.6)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    .minimumScaleFactor(0.75)
                    .shadow(color: .black.opacity(0.22), radius: 8, y: 3)

                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(.white)
            .padding(.horizontal, 22)
            .padding(.top, 36)
            .padding(.bottom, 24)
            .frame(width: width, alignment: .leading)
            .background {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black.opacity(0.35), location: 0.48),
                        .init(color: .black.opacity(0.68), location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .frame(width: width, height: posterHeight, alignment: .bottomLeading)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.34), .white.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
        }
        .shadow(color: glowColor.opacity(0.36), radius: 22, y: 12)
        .shadow(color: .black.opacity(0.20), radius: 8, y: 4)
        .accessibilityElement(children: .combine)
        .task(id: "\(item.artworkURL?.absoluteString ?? ""):\(Int(width * scale))") {
            guard let url = item.artworkURL else {
                image = nil
                theme = .defaultTheme
                loadedURL = nil
                return
            }
            let pixels = Int(max(width, posterHeight) * scale)
            let artwork = await CatalogImageCache.shared.image(url, pixels: pixels)
            guard !Task.isCancelled else { return }
            let extracted = await MusicArtworkThemeCache.shared.theme(for: url, image: artwork)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
                loadedURL = url
                image = artwork
                theme = extracted
            }
            onThemeExtracted?(extracted)
        }
    }
}

struct MusicHomeCollectionView: View {
    @Bindable var model: AppModel
    let home: MusicHomeStore
    let section: MusicHomeSection
    var body: some View {
        let state = home.state(section.query)
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(state.rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Rectangle()
                            .fill(Color.primary.opacity(0.09))
                            .frame(height: 0.5)
                            .padding(.leading, 56)
                    }
                    CatalogRowView(model: model, row: row, tapToPlay: true, compact: true)
                }
                if state.next != nil {
                    Button("加载更多") { Task { await home.load(section.query, more: true) } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MusicProductStyle.accent)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 44)
                        .musicLiquidGlass(in: Capsule(), interactive: true)
                        .padding(.top, 18)
                        .disabled(state.isLoading)
                }
                if state.isLoading { ProgressView().padding(.top, 18) }
                if let error = state.error {
                    CatalogErrorView(error: error) { await home.load(section.query, more: state.next != nil, force: true) }
                        .padding(.top, 12)
                }
                if state.loadedAt != nil && state.rows.isEmpty && state.error == nil {
                    Text("暂无内容").foregroundStyle(.secondary).padding(.top, 36)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: MusicCatalogLayout.maximumWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background { MusicAmbientCanvas(theme: .defaultTheme, height: 520, intensity: 0.65) }
        .navigationTitle(section.title)
        .toolbar(.visible, for: .navigationBar)
        .task { await home.load(section.query) }
        .refreshable { await home.load(section.query, force: true) }
    }
}

struct MusicReplayView: View {
    @Bindable var model: AppModel
    let home: MusicHomeStore
    var body: some View {
        let state = home.state(.replay)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if let summary = state.replay {
                    ForEach(summary.sections) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(section.title)
                                    .font(.title2.bold())
                                    .accessibilityAddTraits(.isHeader)
                                Spacer()
                                if let query = section.query, section.next != nil {
                                    NavigationLink("查看全部", value: CatalogRoute.home(.init(id: section.id, title: section.title, query: query)))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(MusicProductStyle.accent)
                                }
                            }
                            VStack(spacing: 0) {
                                ForEach(Array(section.items.enumerated()), id: \.element.id) { index, row in
                                    if index > 0 {
                                        Rectangle()
                                            .fill(Color.primary.opacity(0.09))
                                            .frame(height: 0.5)
                                            .padding(.leading, 56)
                                    }
                                    CatalogRowView(model: model, row: row, tapToPlay: true, compact: true)
                                }
                            }
                        }
                    }
                }
                if state.isLoading { ProgressView().frame(maxWidth: .infinity).padding(.top, 24) }
                if let error = state.error { CatalogErrorView(error: error) { await home.load(.replay, force: true) } }
                if state.loadedAt != nil && state.replay == nil && !state.isLoading && state.error == nil {
                    ContentUnavailableView("home.replayEmpty", systemImage: "music.note.list")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 36)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: MusicCatalogLayout.maximumWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background { MusicAmbientCanvas(theme: .defaultTheme, height: 520, intensity: 0.65) }
        .navigationTitle(state.replay.map { String(localized: "\($0.year) 年度回顾") } ?? String(localized: "年度回顾"))
        .toolbar(.visible, for: .navigationBar)
        .task { await home.load(.replay) }
        .refreshable { await home.load(.replay, force: true) }
    }
}
