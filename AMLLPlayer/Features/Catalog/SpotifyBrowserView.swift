import SwiftUI

enum MusicBrowserTab: Hashable {
    case home
    case library
    case search
}

/// Shared shell for all three music providers.
struct MusicBrowserView: View {
    @Bindable var model: AppModel
    @State private var showingDevices = false
    @State private var selectedTab: MusicBrowserTab = .home
    @State private var searchFocusToken = 0
    @State private var pendingSearchQuery: String? = nil
    let playerNamespace: Namespace.ID
    var openPlayer: () -> Void
    private var usesLegacyPlayerForTesting: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("--legacy-mini-player-ui-testing")
        #else
        return false
        #endif
    }
    private var usesTabAccessory: Bool {
        if #available(iOS 26.1, *) { return !usesLegacyPlayerForTesting }
        return false
    }
    var body: some View {
        Group {
            if #available(iOS 26.1, *), !usesLegacyPlayerForTesting {
                tabs.tabBarMinimizeBehavior(.onScrollDown)
                    .tabViewBottomAccessory(isEnabled: model.playbackSnapshot?.item != nil && model.currentServiceConnected) { accessory }
            } else if #available(iOS 26.0, *), !usesLegacyPlayerForTesting {
                tabs.tabBarMinimizeBehavior(.onScrollDown)
            } else { tabs }
        }
        .tint(MusicProductStyle.accent)
        .overlay(alignment: .top) { MusicActionToastOverlay() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in CatalogImageCache.shared.clear() }
        .sheet(isPresented: $showingDevices) { DevicePickerView(model: model) }
        .onChange(of: model.catalog.identity) {
            pendingSearchQuery = nil
        }
    }
    @available(iOS 26.0, *)
    @ViewBuilder private var accessory: some View {
        if let snapshot = model.playbackSnapshot, snapshot.item != nil, model.currentServiceConnected {
            TabMusicAccessory(model: model, snapshot: snapshot, namespace: playerNamespace, openPlayer: openPlayer)
        }
    }
    private var tabs: some View {
        let openDevices: () -> Void = {
            showingDevices = true
            Task { await model.loadDevices() }
        }
        return TabView(selection: $selectedTab) {
            Tab("catalog.home", systemImage: "house", value: MusicBrowserTab.home) {
                navigation {
                    CatalogHomeView(
                        model: model,
                        store: model.catalog,
                        openPlayer: openPlayer,
                        onOpenSearch: { prefill in
                            pendingSearchQuery = prefill
                            selectedTab = .search
                            searchFocusToken += 1
                        },
                        onOpenDevices: openDevices
                    )
                }
            }
            Tab("catalog.library", systemImage: "square.stack", value: MusicBrowserTab.library) {
                navigation {
                    MusicLibraryView(model: model, store: model.catalog, onOpenDevices: openDevices)
                }
            }
            Tab("catalog.search", systemImage: "magnifyingglass", value: MusicBrowserTab.search) {
                navigation {
                    CatalogSearchView(
                        model: model,
                        store: model.catalog,
                        searchFocusToken: searchFocusToken,
                        pendingSearchQuery: $pendingSearchQuery,
                        onOpenDevices: openDevices
                    )
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
    private func navigation<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        MusicTabNavigationStack(
            model: model,
            usesTabAccessory: usesTabAccessory,
            playerNamespace: playerNamespace,
            openPlayer: openPlayer,
            content: content
        )
        .id(model.catalog.identity)
    }
}

private struct MusicTabNavigationStack<Content: View>: View {
    @Bindable var model: AppModel
    let usesTabAccessory: Bool
    let playerNamespace: Namespace.ID
    let openPlayer: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            content()
                .navigationDestination(for: CatalogRoute.self) { route in
                    switch route {
                    case let .home(section):
                        MusicHomeCollectionView(model: model, home: model.catalog.home, section: section)
                    case .replay:
                        MusicReplayView(model: model, home: model.catalog.home)
                    case let .collection(section):
                        CatalogCollectionView(model: model, store: model.catalog, section: section)
                    case let .detail(kind, id):
                        CatalogDetailView(model: model, store: model.catalog, kind: kind, spotifyID: id)
                    case let .resource(resource):
                        CatalogDetailView(model: model, store: model.catalog, kind: resource.kind, spotifyID: resource.rawValue, scope: resource.scope)
                    case let .artistTopSongs(artistName, rows):
                        ArtistTopSongsView(model: model, artistName: artistName, rows: rows)
                    case let .artistAlbums(artistName, query):
                        ArtistAllAlbumsView(model: model, store: model.catalog, artistName: artistName, query: query)
                    }
                }
        }
        .environment(\.catalogNavigate, CatalogNavigateAction { route in
            path.append(route)
        })
        // Reserve space within the selected tab, above the system tab bar.
        // An inset around TabView itself does not protect its native controls.
        .safeAreaInset(edge: .bottom, spacing: usesTabAccessory ? 0 : 8) {
            if !usesTabAccessory, let snapshot = model.playbackSnapshot,
               snapshot.item != nil, model.currentServiceConnected {
                MiniPlayerBar(model: model, snapshot: snapshot, openPlayer: openPlayer)
                    .matchedTransitionSource(id: "nowPlaying", in: playerNamespace)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
            }
        }
    }
}

struct MusicLibraryView: View {
    @Bindable var model: AppModel
    @Bindable var store: MusicCatalogStore
    var onOpenDevices: () -> Void = {}
    @State private var selection: MusicLibrarySection = .playlists
    @AppStorage("music.library.viewStyle.v1") private var uses3DShelf = true
    @State private var libraryTheme: MusicArtworkTheme = .defaultTheme
    @Namespace private var categorySelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var sections: [MusicLibrarySection] { MusicHomePresentation.librarySections(supported: store.provider.librarySections) }
    private var current: MusicLibrarySection { sections.contains(selection) ? selection : sections.first ?? .playlists }
    private var supports3DShelf: Bool { current == .playlists || current == .savedAlbums }

    var body: some View {
        Group {
            if !model.currentServiceConnected || !model.canBrowseCurrentService {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        libraryHeader
                        MusicConnectionCard(model: model)
                    }
                    .padding(20)
                }
                .musicHideTopScrollEdge()
            } else {
                VStack(spacing: 0) {
                    libraryHeader
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                        .padding(.bottom, 6)

                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(sections, id: \.self) { section in
                                MusicFilterPill(title: section.title, symbol: section.symbol,
                                    selected: current == section, selectionNamespace: categorySelection) { selection = section }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 6)
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                    .animation(reduceMotion ? nil : MusicProductMotion.change, value: current)
                    .accessibilityIdentifier("catalogLibraryCategories")

                    AppleMusicWebUpgradeBanner(model: model)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 6)

                    CatalogCollectionView(
                        model: model,
                        store: store,
                        section: current,
                        showsTitle: false,
                        libraryPresentation: true,
                        uses3DShelf: uses3DShelf && supports3DShelf,
                        onFocusedThemeChange: { extracted in
                            libraryTheme = extracted
                        }
                    )
                    .id(current)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            MusicAmbientCanvas(theme: libraryTheme, height: 620, intensity: 0.90)
                .ignoresSafeArea(.keyboard)
        }
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier("catalogLibrary")
    }

    private var libraryHeader: some View {
        HStack(spacing: 12) {
            Text(model.selectedMusicService.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .musicLiquidGlass(in: Capsule())
            Spacer(minLength: 8)
            MusicLiquidGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    if supports3DShelf {
                        Button {
                            AppHaptics.shared.play(.controlTap)
                            withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                                uses3DShelf.toggle()
                            }
                        } label: {
                            Image(systemName: uses3DShelf ? "square.grid.2x2" : "square.stack.3d.up")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .buttonStyle(MusicTactilePressStyle(pressedScale: 0.92))
                        .musicLiquidGlass(in: Circle(), interactive: true)
                        .accessibilityLabel(uses3DShelf ? String(localized: "切换为网格视图") : String(localized: "切换为 3D 歌单架"))
                        .accessibilityIdentifier("libraryViewStyleToggle")
                    }
                    if model.currentServiceConnected {
                        if model.selectedMusicService == .netease {
                            NetEasePlaylistEditorButton(model: model)
                                .labelStyle(.iconOnly)
                                .font(.system(size: 16, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .musicLiquidGlass(in: Circle(), interactive: true)
                        }
                        if model.selectedMusicService == .appleMusic, model.appleMusicState.capabilities.canModifyLibrary {
                            AppleMusicCreatePlaylistButton(model: model)
                                .labelStyle(.iconOnly)
                                .font(.system(size: 16, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .musicLiquidGlass(in: Circle(), interactive: true)
                        }
                    }
                    MusicHomeAccountMenu(model: model, profile: store.profile, devices: onOpenDevices)
                        .musicLiquidGlass(in: Circle(), interactive: true)
                }
            }
        }
    }
}

struct CatalogCollectionView: View {
    @Bindable var model: AppModel
    let store: SpotifyCatalogStore
    let section: SpotifyLibrarySection
    var showsTitle = true
    var libraryPresentation = false
    var uses3DShelf = false
    var onFocusedThemeChange: (MusicArtworkTheme) -> Void = { _ in }
    @State private var alphabetical = true

    private var usesLibrarySort: Bool {
        store.provider.service == .appleMusic && MusicLibrarySection.library.contains(section)
    }

    private var query: MusicCatalogQuery {
        usesLibrarySort ? .libraryItems(section, ascending: alphabetical) : .collection(section)
    }

    var body: some View {
        CatalogPagedList(
            model: model,
            store: store,
            query: query,
            state: store.page(query),
            compact: libraryPresentation,
            libraryShelf: libraryPresentation && (section == .playlists || section == .savedAlbums),
            uses3DShelf: uses3DShelf,
            onFocusedThemeChange: onFocusedThemeChange
        )
        .navigationTitle(showsTitle ? section.title : String(localized: "catalog.library"))
        .toolbar(showsTitle ? .visible : .hidden, for: .navigationBar)
        .safeAreaInset(edge: .top) {
            if usesLibrarySort {
                Picker("名称排序", selection: $alphabetical) { Text("名称 A–Z").tag(true); Text("名称 Z–A").tag(false) }
                    .pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 8)
            }
        }
    }
}

struct CatalogPagedList: View {
    @Bindable var model: AppModel
    let store: SpotifyCatalogStore
    let query: SpotifyCatalogQuery
    @Bindable var state: SpotifyCatalogPageState
    var compact = false
    var libraryShelf = false
    var uses3DShelf = false
    var onFocusedThemeChange: (MusicArtworkTheme) -> Void = { _ in }

    var body: some View {
        CatalogRowsScrollView(
            model: model,
            state: state,
            compact: compact,
            libraryShelf: libraryShelf,
            uses3DShelf: uses3DShelf,
            onFocusedThemeChange: onFocusedThemeChange,
            load: load
        )
        .task(id: query) { await load(false, false) }
        .refreshable { await load(false, true) }
    }

    private func load(_ more: Bool, _ force: Bool) async {
        await state.load(query: query, provider: store.provider, more: more, force: force)
    }
}


struct CatalogSearchView: View {
    @Bindable var model: AppModel
    @Bindable var store: MusicCatalogStore
    var searchFocusToken = 0
    @Binding var pendingSearchQuery: String?
    var onOpenDevices: () -> Void = {}

    @State private var displayedRequest: MusicSearchRequest?
    @State private var searchPresented = false
    @State private var handledFocusToken = 0
    @State private var searchTheme: MusicArtworkTheme = .defaultTheme
    @Namespace private var filterSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        model: AppModel,
        store: MusicCatalogStore,
        searchFocusToken: Int = 0,
        pendingSearchQuery: Binding<String?> = .constant(nil),
        onOpenDevices: @escaping () -> Void = {}
    ) {
        self.model = model
        self.store = store
        self.searchFocusToken = searchFocusToken
        self._pendingSearchQuery = pendingSearchQuery
        self.onOpenDevices = onOpenDevices
    }

    private var request: MusicSearchRequest {
        .init(term: store.searchText.trimmingCharacters(in: .whitespacesAndNewlines),
              library: store.searchLibrary, kind: store.searchFilter)
    }
    var body: some View {
        VStack(spacing: 0) {
            borderlessSearchHeader
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 8)

                if searchPresented, !store.suggestions.isEmpty, !store.searchLibrary {
                    suggestionsCard
                        .padding(.horizontal, 20)
                        .padding(.bottom, 8)
                }

                if model.canBrowseCurrentService {
                    if store.provider.service == .appleMusic {
                        Picker("搜索范围", selection: $store.searchLibrary) {
                            Text("Apple Music 全库").tag(false); Text("我的资料库").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 8)
                        .onChange(of: store.searchLibrary) { _, library in
                            if library, store.searchFilter == .station || store.searchFilter == .musicVideo { store.searchFilter = nil }
                        }
                    }
                    if request.term.isEmpty {
                        MusicSearchDiscoveryLanding(
                            model: model,
                            store: store,
                            onSelectQuery: { query in
                                store.searchText = query
                                store.rememberSearch(query)
                            },
                            onSelectKind: { kind in
                                store.searchFilter = kind
                                searchPresented = true
                            }
                        )
                    } else {
                        filters
                        if displayedRequest == request {
                            let queries = request.queries(supported: store.provider.searchKinds)
                            let allEmpty = store.searchFilter == nil && !queries.isEmpty && queries.allSatisfy { q in
                                let state = store.page(q)
                                return !state.isLoading && state.error == nil && state.loadedAt != nil && state.rows.isEmpty
                            }
                            let topHit = store.searchFilter == nil ? currentTopHit(queries: queries) : nil
                            ScrollView {
                                if allEmpty {
                                    ContentUnavailableView.search(text: request.term)
                                        .frame(maxWidth: .infinity)
                                        .padding(.top, 48)
                                } else {
                                    LazyVStack(alignment: .leading, spacing: 26) {
                                        if let topHit {
                                            MusicSearchTopHitCard(
                                                model: model,
                                                row: topHit,
                                                onSelect: { store.rememberSearch(request.term) },
                                                onThemeExtracted: { extracted in
                                                    searchTheme = extracted
                                                }
                                            )
                                        }
                                        ForEach(queries, id: \.self) { query in
                                            MusicSearchGroup(
                                                model: model,
                                                store: store,
                                                query: query,
                                                state: store.page(query),
                                                preview: store.searchFilter == nil,
                                                onSelect: { store.rememberSearch(request.term) },
                                                seeAll: { kind in store.rememberSearch(request.term); store.searchFilter = kind }
                                            )
                                        }
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 12)
                                    .frame(maxWidth: MusicCatalogLayout.maximumWidth)
                                    .frame(maxWidth: .infinity)
                                }
                            }
                            .scrollDismissesKeyboard(.interactively)
                            .musicHideTopScrollEdge()
                            .refreshable {
                                let tasks = queries.map { query in
                                    Task { await store.page(query).load(query: query, provider: store.provider, force: true) }
                                }
                                for task in tasks { await task.value }
                            }
                        } else {
                            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                .padding(.top, 16)
                        }
                    }
            } else {
                ScrollView { MusicConnectionCard(model: model).padding(20) }
                    .musicHideTopScrollEdge()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            MusicAmbientCanvas(
                theme: request.term.isEmpty ? .defaultTheme : searchTheme,
                height: 620,
                intensity: request.term.isEmpty ? 0.65 : 0.90
            )
            .ignoresSafeArea(.keyboard)
        }
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier("catalogSearch")
        .onChange(of: searchFocusToken, initial: true) { _, token in
            guard token > handledFocusToken else { return }
            handledFocusToken = token
            if let query = pendingSearchQuery, !query.isEmpty {
                store.searchText = query
                store.rememberSearch(query)
                pendingSearchQuery = nil
            } else {
                searchPresented = true
            }
        }
        .task(id: request) {
            store.suggestions = []
            guard model.canBrowseCurrentService, !request.term.isEmpty else {
                store.cancelSearch()
                displayedRequest = nil
                searchTheme = .defaultTheme
                return
            }
            let current = request
            if displayedRequest != current {
                // Text changes are debounced. Switching category keeps the
                // keyboard and can immediately reuse the matching result page.
                if displayedRequest?.term != current.term || displayedRequest?.library != current.library {
                    store.cancelSearch()
                    do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                }
            }
            guard !Task.isCancelled else { return }
            displayedRequest = current
            await store.loadSearch(current)
        }
        .task(id: MusicSearchRequest(term: request.term, library: request.library, kind: nil)) {
            let term = request.term
            guard model.canBrowseCurrentService, !term.isEmpty, !store.searchLibrary else { return }
            do {
                try await Task.sleep(for: .milliseconds(300))
                let suggestions = try await store.provider.suggestions(term)
                guard !Task.isCancelled, term == request.term, !store.searchLibrary else { return }
                store.suggestions = suggestions
            } catch {}
        }
    }

    private var borderlessSearchHeader: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12)

                MusicLiquidGlassSearchField(
                    text: $store.searchText,
                    isFocused: $searchPresented,
                    prompt: String(localized: "catalog.searchPrompt"),
                    onSubmit: { store.rememberSearch(request.term) }
                )
                .frame(height: 38)
                .padding(.trailing, 8)
            }
            .musicLiquidGlass(in: Capsule(), interactive: true)

            if searchPresented || !store.searchText.isEmpty {
                Button("取消") {
                    AppHaptics.shared.play(.selection)
                    store.searchText = ""
                    searchPresented = false
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MusicProductStyle.accent)
                .frame(minHeight: 38)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                MusicHomeAccountMenu(model: model, profile: store.profile, devices: onOpenDevices)
                    .scaleEffect(0.92)
                    .frame(width: 40, height: 40)
                    .musicLiquidGlass(in: Circle(), interactive: true)
            }
        }
        .animation(reduceMotion ? nil : MusicProductMotion.change, value: searchPresented || !store.searchText.isEmpty)
    }

    private var suggestionsCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.suggestions.prefix(6).enumerated()), id: \.offset) { index, term in
                if index > 0 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 0.5)
                        .padding(.leading, 40)
                }
                Button {
                    AppHaptics.shared.play(.selection)
                    store.searchText = term
                    store.rememberSearch(term)
                    searchPresented = false
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        Text(term)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MusicTactilePressStyle(pressedScale: 0.99))
            }
        }
        .musicLiquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func currentTopHit(queries: [MusicCatalogQuery]) -> MusicCatalogRow? {
        var map: [MusicCatalogKind: [MusicCatalogRow]] = [:]
        for query in queries {
            let kind: MusicCatalogKind
            switch query {
            case let .search(_, k), let .librarySearch(_, k): kind = k
            default: continue
            }
            let rows = store.page(query).rows
            if !rows.isEmpty { map[kind] = rows }
        }
        return MusicSearchTopHitSelector.pick(term: request.term, rowsByKind: map)
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                filter(String(localized: "综合"), kind: nil)
                ForEach(store.searchLibrary ? [.track, .album, .artist, .playlist] : store.provider.searchKinds, id: \.self) { kind in
                    filter(kind.title, kind: kind)
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .padding(.vertical, 8)
        .animation(reduceMotion ? nil : MusicProductMotion.change, value: store.searchFilter)
    }
    private func filter(_ title: String, kind: MusicCatalogKind?) -> some View {
        MusicFilterPill(title: title, selected: store.searchFilter == kind, selectionNamespace: filterSelection) { store.searchFilter = kind }
    }
}

private struct MusicSearchGroup: View {
    @Bindable var model: AppModel
    let store: MusicCatalogStore
    let query: MusicCatalogQuery
    @Bindable var state: MusicCatalogPageState
    let preview: Bool
    var onSelect: () -> Void
    var seeAll: (MusicCatalogKind) -> Void
    @Environment(\.colorScheme) private var colorScheme
    private var kind: MusicCatalogKind {
        switch query { case let .search(_, kind), let .librarySearch(_, kind): kind; default: .track }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(kind.title).font(.title2.bold())
                Spacer()
                if preview, !state.rows.isEmpty {
                    Button("查看全部") { seeAll(kind) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MusicProductStyle.accent)
                        .frame(minHeight: 44)
                }
            }
            if preview, kind == .artist, !state.rows.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(Array(state.rows.prefix(8))) { row in
                            if let resource = row.item.resource {
                                NavigationLink(value: CatalogRoute.resource(resource)) {
                                    VStack(spacing: 8) {
                                        CatalogArtwork(url: row.item.artworkURL, size: 92, isArtist: true)
                                            .overlay {
                                                Circle().strokeBorder(.white.opacity(colorScheme == .dark ? 0.34 : 0.72), lineWidth: 0.75)
                                            }
                                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.34 : 0.12), radius: 10, y: 5)
                                        Text(row.item.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.center)
                                            .frame(width: 96)
                                    }
                                }
                                .buttonStyle(MusicTactilePressStyle())
                                .simultaneousGesture(TapGesture().onEnded { onSelect() })
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            } else if preview, [.album, .playlist].contains(kind), !state.rows.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(state.rows.prefix(8))) { row in
                            MusicCatalogCard(model: model, row: row, width: 152, onSelect: onSelect)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            } else if [.artist, .album, .playlist].contains(kind), !state.rows.isEmpty {
                MusicCatalogGrid(model: model, rows: state.rows, onSelect: onSelect)
            } else if !state.rows.isEmpty {
                let displayed = Array(state.rows.prefix(preview ? 4 : state.rows.count))
                LazyVStack(spacing: 0) {
                    ForEach(Array(displayed.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            Rectangle()
                                .fill(Color.primary.opacity(0.08))
                                .frame(height: 0.5)
                                .padding(.leading, 56)
                        }
                        CatalogRowView(model: model, row: row, tapToPlay: true, onSelect: onSelect, compact: true)
                    }
                }
            }
            if let error = state.error {
                CatalogErrorView(error: error) { await state.load(query: query, provider: store.provider, force: true) }
            } else if state.isLoading || state.loadedAt == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 44)
            } else if state.rows.isEmpty {
                Text("没有找到相关\(kind.title)，试试其他关键词。").font(.subheadline).foregroundStyle(.secondary)
            } else if !preview, state.next != nil {
                CatalogPageFooter(state: state) { more, force in
                    await state.load(query: query, provider: store.provider, more: more, force: force)
                }
            }
        }
    }
}

struct CatalogRowsScrollView: View {
    @Bindable var model: AppModel
    @Bindable var state: MusicCatalogPageState
    var compact = false
    var libraryShelf = false
    var uses3DShelf = false
    var onFocusedThemeChange: (MusicArtworkTheme) -> Void = { _ in }
    let load: (Bool, Bool) async -> Void
    var body: some View {
        ScrollView {
            Group {
                if uses3DShelf, !state.rows.isEmpty {
                    Library3DPlaylistShelf(
                        model: model,
                        rows: state.rows,
                        onFocusedThemeChange: onFocusedThemeChange
                    )
                } else if libraryShelf || (!state.rows.isEmpty && state.rows.allSatisfy({ [.album, .playlist, .artist].contains($0.item.kind) })) {
                    MusicCatalogGrid(model: model, rows: state.rows, libraryShelf: libraryShelf)
                        .padding(.horizontal, 20)
                } else if !state.rows.isEmpty {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(state.rows.enumerated()), id: \.element.id) { index, row in
                            VStack(spacing: 0) {
                                if index > 0 {
                                    Rectangle()
                                        .fill(Color.primary.opacity(0.08))
                                        .frame(height: 0.5)
                                        .padding(.leading, compact ? 56 : 60)
                                }
                                CatalogRowView(model: model, row: row, tapToPlay: true, compact: compact)
                            }.id(row.id)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .scrollTargetLayout()
            .padding(.top, 8)
            .frame(maxWidth: MusicCatalogLayout.maximumWidth).frame(maxWidth: .infinity)
            CatalogPageFooter(state: state, load: load).padding(20)
        }
        .scrollPosition(id: $state.scrollAnchor, anchor: .top)
        .scrollIndicators(.hidden)
        .musicHideTopScrollEdge()
    }
}
