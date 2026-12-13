import SwiftUI

/// Shared shell for all three music providers.
struct MusicBrowserView: View {
    @Bindable var model: AppModel
    @State private var showingDevices = false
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
                    .tabViewBottomAccessory(isEnabled: model.playbackItem != nil && model.currentServiceConnected) { accessory }
            } else if #available(iOS 26.0, *), !usesLegacyPlayerForTesting {
                tabs.tabBarMinimizeBehavior(.onScrollDown)
            } else { tabs }
        }
        .tint(MusicProductStyle.accent)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in CatalogImageCache.shared.clear() }
        .sheet(isPresented: $showingDevices) { DevicePickerView(model: model) }
    }
    @available(iOS 26.0, *)
    @ViewBuilder private var accessory: some View {
        if let snapshot = model.playbackSnapshot, snapshot.item != nil, model.currentServiceConnected {
            TabMusicAccessory(model: model, snapshot: snapshot, namespace: playerNamespace, openPlayer: openPlayer)
        }
    }
    private var tabs: some View {
        TabView {
            Tab("catalog.home", systemImage: "house") {
                navigation(home: true) { CatalogHomeView(model: model, store: model.catalog, openPlayer: openPlayer) }
            }
            Tab("catalog.library", systemImage: "square.stack") {
                navigation { MusicLibraryView(model: model, store: model.catalog) }
            }
            Tab("catalog.search", systemImage: "magnifyingglass") {
                navigation { CatalogSearchView(model: model, store: model.catalog) }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
    private func navigation(home: Bool = false, @ViewBuilder content: () -> some View) -> some View {
        NavigationStack {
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
                    }
                }
                .toolbar {
                    if home, model.selectedMusicService == .netease {
                        ToolbarItem(placement: .topBarTrailing) {
                            NetEaseFriendsButton(model: model)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        MusicHomeAccountMenu(model: model, profile: model.catalog.profile) {
                            showingDevices = true
                            Task { await model.loadDevices() }
                        }
                    }
                }
        }
        .id(model.catalog.identity)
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
    @State private var selection: MusicLibrarySection = .playlists
    @Namespace private var categorySelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var sections: [MusicLibrarySection] { MusicHomePresentation.librarySections(supported: store.provider.librarySections) }
    private var current: MusicLibrarySection { sections.contains(selection) ? selection : sections.first ?? .playlists }
    var body: some View {
        Group {
            if !model.currentServiceConnected || !model.canBrowseCurrentService {
                ScrollView { MusicConnectionCard(model: model).padding(20) }
            } else {
                VStack(spacing: 0) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(sections, id: \.self) { section in
                                MusicFilterPill(title: section.title, symbol: section.symbol,
                                    selected: current == section, selectionNamespace: categorySelection) { selection = section }
                            }
                        }.padding(.horizontal, 20)
                    }.scrollIndicators(.hidden).padding(.vertical, 10)
                        .animation(reduceMotion ? nil : MusicProductMotion.change, value: current)
                        .accessibilityIdentifier("catalogLibraryCategories")
                    CatalogCollectionView(model: model, store: store, section: current, showsTitle: false, libraryPresentation: true)
                        .id(current)
                }
            }
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle("catalog.library").navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if model.currentServiceConnected {
                    if model.selectedMusicService == .netease { NetEasePlaylistEditorButton(model: model) }
                    if model.selectedMusicService == .appleMusic, model.appleMusicState.capabilities.canModifyLibrary {
                        AppleMusicCreatePlaylistButton(model: model)
                    }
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
    @State private var alphabetical = true

    private var usesLibrarySort: Bool {
        store.provider.service == .appleMusic && MusicLibrarySection.library.contains(section)
    }

    private var query: MusicCatalogQuery {
        usesLibrarySort ? .libraryItems(section, ascending: alphabetical) : .collection(section)
    }

    var body: some View {
        CatalogPagedList(model: model, store: store, query: query, state: store.page(query),
            compact: libraryPresentation, libraryShelf: libraryPresentation && (section == .playlists || section == .savedAlbums))
            .navigationTitle(showsTitle ? section.title : String(localized: "catalog.library"))
            .safeAreaInset(edge: .top) {
                if usesLibrarySort {
                    Picker("名称排序", selection: $alphabetical) { Text("名称 A–Z").tag(true); Text("名称 Z–A").tag(false) }
                        .pickerStyle(.segmented).padding()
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

    var body: some View {
        CatalogRowsScrollView(model: model, state: state, compact: compact, libraryShelf: libraryShelf, load: load)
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
    @State private var displayedRequest: MusicSearchRequest?
    @State private var searchPresented = false
    @Namespace private var filterSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private var searchPlacement: SearchFieldPlacement {
        return .navigationBarDrawer(displayMode: .always)
    }
    private var request: MusicSearchRequest {
        .init(term: store.searchText.trimmingCharacters(in: .whitespacesAndNewlines),
              library: store.searchLibrary, kind: store.searchFilter)
    }
    var body: some View {
        VStack(spacing: 0) {
            if model.canBrowseCurrentService {
                if store.provider.service == .appleMusic {
                    Picker("搜索范围", selection: $store.searchLibrary) {
                        Text("Apple Music 全库").tag(false); Text("我的资料库").tag(true)
                    }.pickerStyle(.segmented).padding(.horizontal, 20).padding(.bottom, 8)
                        .onChange(of: store.searchLibrary) { _, library in
                            if library, store.searchFilter == .station || store.searchFilter == .musicVideo { store.searchFilter = nil }
                        }
                }
                if request.term.isEmpty { history }
                else {
                    filters
                    if displayedRequest == request {
                        let queries = request.queries(supported: store.provider.searchKinds)
                        let allEmpty = store.searchFilter == nil && !queries.isEmpty && queries.allSatisfy { q in
                            let state = store.page(q)
                            return !state.isLoading && state.error == nil && state.loadedAt != nil && state.rows.isEmpty
                        }
                        ScrollView {
                            if allEmpty {
                                ContentUnavailableView.search(text: request.term)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 48)
                            } else {
                                LazyVStack(alignment: .leading, spacing: 28) {
                                    ForEach(queries, id: \.self) { query in
                                        MusicSearchGroup(model: model, store: store, query: query,
                                            state: store.page(query), preview: store.searchFilter == nil,
                                            onSelect: { store.rememberSearch(request.term) },
                                            seeAll: { kind in store.rememberSearch(request.term); store.searchFilter = kind })
                                    }
                                }.padding(.horizontal, 20).padding(.vertical, 12)
                                    .frame(maxWidth: MusicCatalogLayout.maximumWidth).frame(maxWidth: .infinity)
                            }
                        }
                        .scrollDismissesKeyboard(.interactively)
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
            }
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle("catalog.search").navigationBarTitleDisplayMode(.large)
        // Keep the input visible on the landing page without relying on search-tab activation.
        .searchable(text: $store.searchText, isPresented: $searchPresented, placement: searchPlacement, prompt: "catalog.searchPrompt")
        .onSubmit(of: .search) { store.rememberSearch(request.term) }
        .searchSuggestions {
            ForEach(store.suggestions, id: \.self) { term in
                Button { store.searchText = term; store.rememberSearch(term) } label: { Label(term, systemImage: "magnifyingglass") }
                    .searchCompletion(term)
            }
        }
        .task(id: request) {
            guard !Task.isCancelled else { return }
            guard model.canBrowseCurrentService, !request.term.isEmpty else {
                store.cancelSearch(); displayedRequest = nil; return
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
            guard !Task.isCancelled else { return }
            store.suggestions = []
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
    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                filter(String(localized: "综合"), kind: nil)
                ForEach(store.searchLibrary ? [.track, .album, .artist, .playlist] : store.provider.searchKinds, id: \.self) { kind in
                    filter(kind.title, kind: kind)
                }
            }.padding(.horizontal, 20)
        }.scrollIndicators(.hidden).padding(.vertical, 8)
            .animation(reduceMotion ? nil : MusicProductMotion.change, value: store.searchFilter)
    }
    private func filter(_ title: String, kind: MusicCatalogKind?) -> some View {
        MusicFilterPill(title: title, selected: store.searchFilter == kind, selectionNamespace: filterSelection) { store.searchFilter = kind }
    }
    private var history: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("搜索 \(model.selectedMusicService.title)").font(.title3.weight(.semibold))
                searchCategories
                HStack {
                    Text("最近搜索").font(.title2.bold())
                    Spacer()
                    if !store.searchHistory.isEmpty {
                        Button("清除") { store.clearSearchHistory() }.frame(minHeight: 44)
                            .accessibilityIdentifier("clearMusicSearchHistory")
                    }
                }
                if store.searchHistory.isEmpty {
                    Text("暂无搜索记录").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    SettingsGroup(radius: 24) {
                        ForEach(Array(store.searchHistory.enumerated()), id: \.element) { index, term in
                            if index > 0 { SettingsDivider(inset: 44) }
                            HStack(spacing: 0) {
                                Button { store.searchText = term; store.rememberSearch(term) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "clock")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 24)
                                            .accessibilityHidden(true)
                                        Text(term).foregroundStyle(.primary)
                                    }
                                    .padding(.leading, 14)
                                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(SettingsRowButtonStyle())

                                Button { store.removeSearch(term) } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 44, height: 48)
                                }
                                .buttonStyle(MusicContentButtonStyle())
                                .accessibilityLabel(Text("删除搜索记录 \(term)"))
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.padding(20).frame(maxWidth: MusicCatalogLayout.maximumWidth).frame(maxWidth: .infinity)
        }
    }

    private var searchCategories: some View {
        let kinds = store.searchLibrary ? [MusicCatalogKind.track, .album, .artist, .playlist] : store.provider.searchKinds
        let columns = typeSize.isAccessibilitySize
            ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 136, maximum: 265), spacing: 10)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(kinds, id: \.self) { kind in
                let selected = kind == store.searchFilter
                Button {
                    store.searchFilter = kind
                    searchPresented = true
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
                    .background(
                        selected ? MusicProductStyle.accent.opacity(0.12) : Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(selected ? MusicProductStyle.accent.opacity(0.35) : Color.primary.opacity(0.07), lineWidth: 0.5)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(MusicContentButtonStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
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
    private var kind: MusicCatalogKind {
        switch query { case let .search(_, kind), let .librarySearch(_, kind): kind; default: .track }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(kind.title).font(.title2.bold())
                Spacer()
                if preview, !state.rows.isEmpty {
                    Button("查看全部") { seeAll(kind) }.frame(minHeight: 44)
                }
            }
            if [.artist, .album, .playlist].contains(kind), !state.rows.isEmpty {
                MusicCatalogGrid(model: model, rows: Array(state.rows.prefix(preview ? 4 : state.rows.count)), onSelect: onSelect)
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
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .settingsCardSurface(radius: SettingsCorners.card)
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
    let load: (Bool, Bool) async -> Void
    var body: some View {
            ScrollView {
                Group {
                    if libraryShelf || (!state.rows.isEmpty && state.rows.allSatisfy({ [.album, .playlist, .artist].contains($0.item.kind) })) {
                        MusicCatalogGrid(model: model, rows: state.rows, libraryShelf: libraryShelf)
                    } else if !state.rows.isEmpty {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(state.rows.enumerated()), id: \.element.id) { index, row in
                                VStack(spacing: 0) {
                                    if index > 0 {
                                        Rectangle()
                                            .fill(Color.primary.opacity(0.08))
                                            .frame(height: 0.5)
                                            .padding(.leading, compact ? 56 : 64)
                                    }
                                    CatalogRowView(model: model, row: row, tapToPlay: true, compact: compact)
                                }.id(row.id)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .settingsCardSurface(radius: SettingsCorners.card)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20).padding(.top, 12)
                .frame(maxWidth: MusicCatalogLayout.maximumWidth).frame(maxWidth: .infinity)
                CatalogPageFooter(state: state, load: load).padding(20)
            }.scrollPosition(id: $state.scrollAnchor, anchor: .top)
    }
}
