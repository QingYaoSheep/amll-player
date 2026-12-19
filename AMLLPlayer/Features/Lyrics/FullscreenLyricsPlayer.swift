import SwiftUI

struct AlbumArtworkBackground: View {
    let url: URL?
    let blur: Double
    var previewImage: Image?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(white: 0.08)
                if !reduceTransparency {
                    if let previewImage {
                        filled(previewImage, size: geometry.size)
                    } else {
                        PlaybackArtworkImage(url: url) { image in filled(image, size: geometry.size) }
                            placeholder: { Color(white: 0.08) }
                            .id(url)
                    }
                    Color.black.opacity(0.48)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func filled(_ image: Image, size: CGSize) -> some View {
        image.resizable().scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped().blur(radius: blur, opaque: true)
    }
}

struct FullscreenLyricsPlayer: View {
    @Bindable var model: AppModel
    var usesSystemZoom = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var search = false
    @State private var devices = false
    @State private var quickSettings = LyricsQuickSettingsPresentation()
    @State private var browsing = false
    @State private var resumeToken = 0
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.32, dampingFraction: 0.9))) private var drag: CGFloat = 0
    @State private var pageVisible = false
    @State private var immersiveArtworkSource = ImmersiveLyricsArtworkSource.placeholder
    @State private var immersiveInformationHeight: CGFloat = 64
    @State private var immersiveInformationTextBottom: CGFloat?
    @State private var immersiveViewport = false
    @State private var presentation = LyricsPagePresentationCoordinator()
    @State private var phoneControlsHeight: CGFloat = 0
    private var configuration: LyricsRenderConfiguration {
        model.renderPreferences.configuration.validated()
    }

    init(model: AppModel, usesSystemZoom: Bool = false) {
        self.model = model
        self.usesSystemZoom = usesSystemZoom
        _presentation = State(initialValue: LyricsPagePresentationCoordinator(showsLyrics: model.renderPreferences.configuration.showLyrics))
    }

    var body: some View {
        GeometryReader { safeArea in
            playerPage(roomSafeTop: max(safeArea.safeAreaInsets.top, safeArea.frame(in: .global).minY))
        }
    }

    private func playerPage(roomSafeTop: CGFloat) -> some View {
        NavigationStack {
            GeometryReader { geometry in
                let room = model.selectedMusicService == .netease ? model.netEasePlayback.listeningRoom : nil
                let roomTopPadding: CGFloat = room != nil && UIDevice.current.userInterfaceIdiom == .phone
                    && geometry.size.height > geometry.size.width
                    ? max(NetEaseRoomCapsule.safeAreaSpacing,
                          max(56, roomSafeTop) + NetEaseRoomCapsule.safeAreaSpacing - geometry.frame(in: .global).minY)
                    : 0
                let source = immersiveArtworkSource.forTrack(model.playbackSnapshot?.item?.uri)
                let layout = ImmersiveLyricsLayout.isEnabled(configuration, isPhone: UIDevice.current.userInterfaceIdiom == .phone,
                    viewport: geometry.size) ? ImmersiveLyricsLayout.resolve(viewport: geometry.size,
                        artwork: source.size, informationHeight: immersiveInformationHeight,
                        bottomInset: geometry.safeAreaInsets.bottom, isVideo: source.isVideo,
                        informationTextBottom: immersiveInformationTextBottom,
                        artworkAdjustment: ImmersiveArtworkComposition.calibratedDefault[.video]) : nil
                ZStack {
                    if configuration.backgroundMode == .appleMusicNative {
                        if layout == nil {
                            NativeAppleMusicBackground(url: model.playbackSnapshot?.item?.artworkURL,
                                active: pageVisible && scenePhase == .active && !search && !devices && !quickSettings.suspendsPage,
                                settings: configuration.nativeAppleBackdrop, lyrics: configuration.showLyrics,
                                playing: model.playbackSnapshot?.isPlaying == true, netEase: model.selectedMusicService == .netease,
                                allowsForegroundBlending: configuration.showLyrics)
                                .allowsHitTesting(false)
                        }
                    } else if configuration.backgroundMode == .flowing {
                        if layout == nil {
                            AppleMusicBackground(url: model.playbackSnapshot?.item?.artworkURL,
                                active: pageVisible && scenePhase == .active && !search && !devices && !quickSettings.suspendsPage,
                                settings: configuration.appleBackdrop, lyrics: configuration.showLyrics,
                                playing: model.playbackSnapshot?.isPlaying == true, netEase: model.selectedMusicService == .netease,
                                allowsForegroundBlending: configuration.showLyrics)
                                .allowsHitTesting(false)
                        }
                    } else {
                        AlbumArtworkBackground(url: model.playbackSnapshot?.item?.artworkURL,
                                               blur: configuration.backgroundBlur)
                            .opacity(layout == nil ? 1 : 0)
                    }
                    if let item = model.playbackSnapshot?.item {
                        ImmersiveLyricsArtworkBackdrop(model: model, item: item, layout: layout, viewport: geometry.size,
                            active: pageVisible && scenePhase == .active && !search && !devices && !quickSettings.suspendsPage,
                            artworkSource: { source in
                                if source.trackID == model.playbackSnapshot?.item?.uri { immersiveArtworkSource = source }
                            })
                    }
                    if let snapshot = model.playbackSnapshot, let item = snapshot.item,
                       UIDevice.current.userInterfaceIdiom == .pad {
                        let tabletTopInset = max(44, geometry.safeAreaInsets.top)
                        let tabletLayout = TabletLyricsLayout(size: geometry.size, showsLyrics: configuration.showLyrics,
                            showsControls: configuration.showControls, topInset: tabletTopInset,
                            bottomInset: geometry.safeAreaInsets.bottom)
                        TabletLyricsPlayer(model: model, snapshot: snapshot, item: item, layout: tabletLayout,
                                           size: geometry.size, topInset: tabletTopInset, bottomInset: geometry.safeAreaInsets.bottom,
                                           configuration: configuration, showsLyrics: presentation.mode.showsLyrics,
                                           quickSettings: quickSettings,
                                           onDevices: { devices = true; Task { await model.loadDevices() } },
                                           onSearch: { search = true }) {
                            LyricsTrackTransition(item: item) { displayed in
                                PlaybackArtworkImage(url: displayed.artworkURL) { image in image.resizable().scaledToFit() }
                                    placeholder: { Color.white.opacity(0.1).overlay { Image(systemName: "music.note").font(.largeTitle) } }
                                    .frame(width: tabletLayout.cover.width, height: tabletLayout.cover.height)
                                    .clipShape(RoundedRectangle(cornerRadius: configuration.artworkCornerRadius ?? 14))
                            }
                        } canvas: { renderConfiguration in
                            lyricContent(snapshot, tabletConfiguration: renderConfiguration)
                        }
                        .offset(y: reduceMotion ? 0 : drag)
                        .overlay(alignment: .top) { dismissalHandle(room: room) }
                    } else if let snapshot = model.playbackSnapshot, let item = snapshot.item {
                        let columns = geometry.size.width >= 700 || (geometry.size.width > geometry.size.height && geometry.size.width >= 550)
                        VStack(spacing: layout == nil ? 8 : 0) {
                            dismissalHandle(room: room).padding(.top, roomTopPadding)
                            if columns {
                                HStack(spacing: 24) {
                                    ScrollView {
                                        metadata(item, wide: true)
                                        if configuration.showControls {
                                            controls(snapshot).padding(.top, 16)
                                        }
                                    }
                                    .frame(width: min(360, geometry.size.width * 0.42))
                                    lyricContent(snapshot)
                                }
                                .padding(.horizontal, 24)
                            } else {
                                phoneLyrics(snapshot: snapshot, item: item, size: geometry.size, layout: layout,
                                            headerInset: 44 + roomTopPadding)
                            }
                        }
                        .padding(.bottom, configuration.showControls && !columns && layout == nil ? phoneControlsHeight + 8 : 0)
                        .overlay(alignment: .bottom) {
                            if configuration.showControls, !columns {
                                controls(snapshot).padding(.horizontal, 24).padding(.bottom, 8)
                                    .environment(\.lyricsPageControlsEnabled, layout == nil)
                                    .background { GeometryReader { proxy in
                                        Color.clear.preference(key: LyricsPageControlsHeightKey.self, value: proxy.size.height)
                                    } }
                                    .offset(y: reduceMotion || layout == nil ? 0 : phoneControlsHeight + 8)
                                    .animation(reduceMotion ? nil : LyricsPageMotion.geometry, value: layout != nil)
                                    .opacity(layout == nil ? 1 : 0)
                                    .animation(reduceMotion ? nil : LyricsPageMotion.content, value: layout != nil)
                                    .allowsHitTesting(layout == nil).accessibilityHidden(layout != nil)
                            }
                        }
                        .offset(y: reduceMotion ? 0 : drag)
                    } else {
                        ContentUnavailableView("player.noPlayback", systemImage: "music.note",
                                               description: Text("player.noPlaybackSubtitle"))
                    }
                }
                .modifier(LyricsPageCompositing())
                .modifier(LyricsPageDynamicRange())
                .overlay(alignment: .top) {
                    if configuration.showLyrics {
                        AITranslationStatusPill(state: model.lyrics.aiTranslationState)
                            .padding(.top, roomTopPadding > 0 ? roomTopPadding + 42 : max(roomSafeTop, geometry.safeAreaInsets.top) + 10)
                    }
                }
                .onChange(of: layout != nil, initial: true) { _, enabled in immersiveViewport = enabled }
                .onChange(of: LyricsPagePresentationCoordinator.Mode(showsLyrics: configuration.showLyrics,
                    immersive: layout != nil), initial: true) { _, mode in
                    presentation.update(mode, reduceMotion: reduceMotion)
                }
                .onPreferenceChange(ImmersiveInformationHeightKey.self) { height in
                    if height > 0, abs(immersiveInformationHeight - height) > 0.5 { immersiveInformationHeight = height }
                }
                .onPreferenceChange(LyricsPageControlsHeightKey.self) { height in
                    if height > 0, abs(phoneControlsHeight - height) > 0.5 { phoneControlsHeight = height }
                }
                .onPreferenceChange(ImmersiveInformationTextBottomKey.self) { bottom in
                    if let bottom, abs((immersiveInformationTextBottom ?? -1) - bottom) > 0.5 { immersiveInformationTextBottom = bottom }
                }
            }
            .ignoresSafeArea(.container, edges: immersiveViewport ? .all : [])
            .onAppear {
                pageVisible = true
                model.beginLyricsPageVisibility()
            }
            .onDisappear {
                pageVisible = false
                model.endLyricsPageVisibility()
            }
            .foregroundStyle(.white)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(immersiveViewport ? .hidden : .visible, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("common.done", systemImage: "chevron.down") { dismiss() }
                        .accessibilityIdentifier("closeLyricsPlayer")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    LyricsQuickMenu(coordinator: model.lyrics) { search = true }
                    LyricsQuickSettingsButton(presentation: quickSettings, systemImage: "ellipsis.circle")
                    NavigationLink { SettingsView(model: model) } label: { Label("settings.open", systemImage: "gearshape") }
                        .accessibilityIdentifier("openSettings")
                }
            }
            .sheet(isPresented: $search) { LyricsSearchView(coordinator: model.lyrics) }
            .sheet(isPresented: $devices) { DevicePickerView(model: model) }
        }
        .preferredColorScheme(.dark)
        .modifier(LyricsQuickSettingsPresenter(model: model, presentation: quickSettings))
        .onChange(of: model.playbackSnapshot?.item?.uri) { browsing = false }
        .alert("error.title", isPresented: Binding(get: { model.presentedError != nil }, set: {
            if !$0 {
                model.presentedError = nil
            }
        })) {
            Button("common.ok", role: .cancel) { model.presentedError = nil }
        } message: { Text(model.presentedError?.localizedDescription ?? "") }
    }

    private func phoneLyrics(snapshot: PlaybackSnapshot, item: PlaybackItem, size: CGSize,
                             layout: ImmersiveLyricsLayout?, headerInset: CGFloat) -> some View {
        GeometryReader { available in
            let headerHeight = min(size.height * 0.38, configuration.coverLayout == .normal ? 290 : 180)
            let viewport = layout.map { CGRect(x: $0.lyrics.minX, y: max(0, $0.lyrics.minY - headerInset),
                width: $0.lyrics.width, height: $0.lyrics.height) }
                ?? CGRect(x: 0, y: headerHeight + 8, width: available.size.width,
                    height: max(1, available.size.height - headerHeight - 8))
            ScrollView(.vertical) {
                ZStack(alignment: .topLeading) {
                    LyricsPageViewport(rect: viewport, reduceMotion: reduceMotion) {
                        lyricContent(snapshot, immersiveLayout: layout)
                    }
                    ZStack(alignment: .topLeading) {
                        ScrollView { metadata(item, wide: false) }
                            .environment(\.lyricsPageControlsEnabled, layout == nil)
                            .frame(height: headerHeight)
                            .opacity(layout == nil ? 1 : 0)
                            .allowsHitTesting(layout == nil).accessibilityHidden(layout != nil)
                        ImmersiveLyricsHeader(model: model, snapshot: snapshot, item: item, presentation: quickSettings,
                            additive: layout?.overlaysArtwork ?? false)
                            .environment(\.lyricsPageControlsEnabled, layout != nil && configuration.showLyrics)
                            .background { GeometryReader { proxy in
                                Color.clear.preference(key: ImmersiveInformationHeightKey.self, value: proxy.size.height)
                            } }
                            .opacity(layout == nil ? 0 : 1)
                            .allowsHitTesting(layout != nil).accessibilityHidden(layout == nil)
                    }
                    .frame(width: layout?.information.width ?? available.size.width)
                    .frame(height: layout?.information.height ?? headerHeight, alignment: .topLeading)
                    .offset(x: layout?.information.minX ?? 0, y: max(0, (layout?.information.minY ?? headerInset) - headerInset))
                    .animation(reduceMotion ? nil : LyricsPageMotion.geometry, value: layout?.information)
                    .animation(reduceMotion ? nil : LyricsPageMotion.content, value: layout != nil)
                }
                .frame(width: available.size.width, height: max(available.size.height, viewport.maxY), alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollClipDisabled(layout != nil)
            .scrollIndicators(.hidden)
            .modifier(ImmersiveLyricsScrollEdge(active: configuration.showLyrics && layout != nil))
        }
    }

    private func dismissalHandle(room: NetEaseListeningRoom?) -> some View {
        Group {
            if let room {
                NetEaseRoomCapsule(room: room, activity: model.netEasePlayback.roomActivity,
                                   focusRevision: quickSettings.roomFocusRevision,
                                   closePlayer: { dismiss() }) {
                    quickSettings.openRoom(reduceMotion: reduceMotion)
                }
            } else {
                Capsule().fill(.white.opacity(0.4)).frame(width: 36, height: 5)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .accessibilityIdentifier(immersiveViewport ? "closeLyricsPlayer" : "lyricsDismissHandle")
                    .accessibilityLabel(Text("common.done"))
                    .onTapGesture { if immersiveViewport { dismiss() } }
                    .accessibilityHidden(!immersiveViewport)
                    .accessibilityAddTraits(immersiveViewport ? .isButton : [])
            }
        }
            .frame(maxWidth: .infinity).frame(height: 44)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 8)
                .updating($drag) { value, state, _ in
                    if value.translation.height > abs(value.translation.width) {
                        state = max(0, value.translation.height)
                    }
                }
                .onEnded { value in
                    if value.translation.height > abs(value.translation.width),
                       value.translation.height > 90 || value.predictedEndTranslation.height > 180
                    {
                        dismiss()
                    }
            }, including: usesSystemZoom ? .none : .all)
            .accessibilityAction(.escape) { dismiss() }
    }

    @ViewBuilder private func metadata(_ item: PlaybackItem, wide: Bool) -> some View {
        let showLarge = !configuration.showLyrics || wide || configuration.coverLayout == .normal
        VStack(spacing: 10) {
            if configuration.coverLayout != .immersive || !configuration.showLyrics {
                LyricsTrackTransition(item: item) { displayed in
                  PlaybackArtworkImage(url: displayed.artworkURL) { image in image.resizable().scaledToFit() }
                    placeholder: { RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.1)).overlay { Image(systemName: "music.note").font(.largeTitle) } }
                    .frame(width: showLarge ? (wide ? 260 : 160) : 48, height: showLarge ? (wide ? 260 : 160) : 48)
                    .clipShape(RoundedRectangle(cornerRadius: showLarge ? 16 : 8))
                    .animation(reduceMotion ? nil : LyricsPageMotion.geometry, value: showLarge)
                    .accessibilityHidden(true)
                }
            }
            if configuration.showTitle {
                LyricsTrackTransition(item: item) { displayed in
                  MarqueeText(text: displayed.title, fontSize: 22, enabled: configuration.marquee && scenePhase == .active && pageVisible && !search && !devices && !quickSettings.suspendsPage && !reduceMotion)
                    .frame(height: typeSize.isAccessibilitySize ? 80 : 32)
                }
            }
            if configuration.showArtist {
                LyricsTrackTransition(item: item) { displayed in
                  MarqueeText(text: displayed.artistLine, fontSize: 16, enabled: configuration.marquee && scenePhase == .active && pageVisible && !search && !devices && !quickSettings.suspendsPage && !reduceMotion)
                    .frame(height: typeSize.isAccessibilitySize ? 64 : 26).opacity(0.75)
                }
            }
            if configuration.showAlbum, let album = item.albumTitle {
                Text(album).font(.caption).lineLimit(2)
            }
            if model.lyrics.selection.candidate != nil {
                Text("lyrics.match.manual").font(.caption).accessibilityIdentifier("lyricsManualLock")
            }
            if !configuration.showLyrics {
                credits
            }
        }
        .padding(.horizontal, 24)
    }

    @ViewBuilder private func lyricContent(_ snapshot: PlaybackSnapshot, immersiveLayout: ImmersiveLyricsLayout? = nil,
                                           tabletConfiguration: LyricsRenderConfiguration? = nil) -> some View {
        let renderConfiguration = tabletConfiguration ?? compatibilityConfiguration(layout: immersiveLayout)
        if let document = model.lyrics.document, !document.lines.isEmpty {
            VStack(spacing: 0) {
                NativeLyricsView(document: document, configuration: renderConfiguration, offset: model.lyrics.effectiveOffset,
                                 duration: snapshot.duration, playing: snapshot.isPlaying, active: presentation.rendersLyrics && pageVisible && scenePhase == .active && !search && !devices && !quickSettings.suspendsPage,
                                 canSeek: snapshot.restrictions.canSeek && !model.isPerformingAction,
                                 position: { model.progress() }, seek: { target in Task { await model.seek(to: target) } },
                                 resumeToken: resumeToken, browsing: { browsing = $0 },
                                 playbackFrame: { model.lyricsPlaybackFrame() },
                                 fadeTop: immersiveLayout != nil ? 0 : nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if immersiveLayout == nil && tabletConfiguration == nil {
                    if configuration.showControls {
                        LyricsBrowsingControlsOverlay(model: model, snapshot: snapshot, visible: browsing)
                            .padding(.bottom, 16)
                    }
                    credits
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if tabletConfiguration != nil {
                    credits
                        .padding(.bottom, 18)
                } else if immersiveLayout != nil, configuration.showControls {
                    LyricsBrowsingControlsOverlay(model: model, snapshot: snapshot, visible: browsing)
                        .padding(.bottom, 20)
                }
            }
            .opacity(presentation.mode.showsLyrics ? 1 : 0)
            .allowsHitTesting(configuration.showLyrics).accessibilityHidden(!configuration.showLyrics)
            .overlay {
                if tabletConfiguration == nil, !configuration.showLyrics {
                    Button("render.showLyrics") { model.renderPreferences.configuration.showLyrics = true }
                }
            }
        } else {
            VStack(spacing: 16) {
                Spacer()
                if model.lyrics.isLoading {
                    ProgressView()
                }
                Image(systemName: model.lyrics.document?.isInstrumental == true ? "pianokeys" : "text.quote").font(.largeTitle)
                Text(LocalizedStringKey("lyrics.status." + model.lyrics.status.rawValue)).multilineTextAlignment(.center)
                HStack(spacing: 16) {
                    if model.lyrics.status == .failed || model.lyrics.status == .notFound {
                        Button("player.tryAgain") { model.lyrics.reload(force: true) }
                            .buttonStyle(.bordered)
                    }
                    Button("lyrics.find") { search = true }
                }
                Spacer()
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func compatibilityConfiguration(layout: ImmersiveLyricsLayout?) -> LyricsRenderConfiguration {
        if let layout { return layout.lyricConfiguration(configuration) }
        var value = configuration
        value.immersiveLyrics = false
        return value
    }

    @ViewBuilder private var credits: some View {
        if let document = model.lyrics.document, let content = configuration.credits.content(in: document) {
            Text(String(localized: String.LocalizationValue("render.creditLabel." + content.kind.rawValue)) + ": " + content.names.joined(separator: " · "))
                .font(.caption2).foregroundStyle(.white.opacity(0.7)).lineLimit(3)
        }
    }

    private func controls(_ snapshot: PlaybackSnapshot) -> some View {
        VStack(spacing: 8) {
            LyricsProgressControl(model: model, snapshot: snapshot)
            HStack(spacing: 40) {
                Button { Task { await model.skipPrevious() } } label: {
                    Label("player.previous", systemImage: "backward.fill").frame(minWidth: 44, minHeight: 44)
                }
                .disabled(!snapshot.restrictions.canSkipPrevious || model.isPerformingAction)
                Button {
                    Task { await model.togglePlayPause() }
                } label: {
                    Label(snapshot.isPlaying ? "player.pause" : "player.play", systemImage: snapshot.isPlaying ? "pause.fill" : "play.fill")
                        .modifier(PlayPauseSymbolTransition())
                        .frame(minWidth: 44, minHeight: 44)
                }.font(.largeTitle)
                    .disabled(model.isPerformingAction || (snapshot.isPlaying ? !snapshot.restrictions.canPause : !snapshot.restrictions.canResume))
                Button { Task { await model.skipNext() } } label: {
                    Label("player.next", systemImage: "forward.fill").frame(minWidth: 44, minHeight: 44)
                }
                .disabled(!snapshot.restrictions.canSkipNext || model.isPerformingAction)
            }.labelStyle(.iconOnly).font(.title2).buttonStyle(MusicContentButtonStyle()).frame(height: 48)
            if configuration.showVolume, configuration.showLyrics, model.selectedMusicService != .spotify {
                SystemMusicVolumeView().frame(height: 44)
            }
            if configuration.showVolume, configuration.showLyrics || model.selectedMusicService == .spotify,
               let device = snapshot.device, device.supportsVolume, let volume = device.volumePercent {
                LyricsVolumeControl(model: model, device: device, volume: volume)
            }
        }
    }
}

struct LyricsProgressControl: View {
    @Bindable var model: AppModel
    let snapshot: PlaybackSnapshot
    var tabletTrackThickness: CGFloat? = nil
    @State private var draft = 0.0
    @State private var editing = false
    @State private var editingTrackURI: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.lyricsPageControlsEnabled) private var controlsEnabled
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !controlsEnabled || !snapshot.isPlaying || scenePhase != .active)) { _ in
            VStack(spacing: 0) {
                LyricsCapsuleSlider(value: Binding(get: { editing ? draft : model.progress() }, set: { draft = $0; if editing { model.previewLyricsProgress($0, track: editingTrackURI) } }), maximum: max(1, snapshot.duration), trackThickness: tabletTrackThickness) { value in
                    if value {
                        draft = model.progress(); editingTrackURI = snapshot.item?.uri; editing = true
                        model.previewLyricsProgress(draft, track: editingTrackURI)
                    } else {
                        guard editing, let track = editingTrackURI, track == snapshot.item?.uri else {
                            editing = false; editingTrackURI = nil; model.previewLyricsProgress(nil, track: nil); return
                        }
                        let target = draft
                        model.previewLyricsProgress(nil, track: nil)
                        editing = false; editingTrackURI = nil
                        Task { await model.seek(to: target, entry: .progress, trackURI: track) }
                    }
                }.disabled(!snapshot.restrictions.canSeek || model.isPerformingAction).accessibilityLabel(Text("render.progress"))
                HStack {
                    Button {
                        model.renderPreferences.configuration.remainingTime.toggle()
                    } label: {
                        let position = editing ? draft : model.progress()
                        Text(model.renderPreferences.configuration.remainingTime ? "−" + time(snapshot.duration - position) : time(position))
                            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(model.renderPreferences.configuration.remainingTime ? "render.remainingTime" : "render.elapsedTime"))
                    .accessibilityHint(Text("render.toggleTime"))
                    Spacer()
                    Text("−" + time(snapshot.duration - (editing ? draft : model.progress())))
                        .accessibilityLabel(Text("render.remainingTime"))
                }
                .font(.caption.monospacedDigit()).opacity(0.7)
            }
        }
        .onChange(of: snapshot.item?.uri) { editing = false; editingTrackURI = nil; draft = 0; model.previewLyricsProgress(nil, track: nil) }
        .onDisappear { model.previewLyricsProgress(nil, track: nil) }
        .onChange(of: controlsEnabled) { _, enabled in
            if !enabled, editing { editing = false; editingTrackURI = nil; model.previewLyricsProgress(nil, track: nil) }
        }
        .onChange(of: scenePhase) { if scenePhase != .active { editing = false; editingTrackURI = nil; model.previewLyricsProgress(nil, track: nil) } }
    }

    private func time(_ seconds: Double) -> String {
        String(format: "%d:%02d", Int(max(0, seconds)) / 60, Int(max(0, seconds)) % 60)
    }
}

struct LyricsVolumeControl: View {
    @Bindable var model: AppModel
    let device: PlaybackDevice
    let volume: Int
    var tabletTrackThickness: CGFloat? = nil
    var showsIcons = true
    @State private var editing = false
    @State private var draft = 0.0
    var body: some View {
        HStack {
            if showsIcons { Image(systemName: "speaker.fill").accessibilityHidden(true) }
            LyricsCapsuleSlider(value: Binding(get: { editing ? draft : Double(volume) }, set: { draft = $0 }), maximum: 100, trackThickness: tabletTrackThickness) { value in
                if value {
                    draft = Double(volume); editing = true
                } else {
                    editing = false; Task { await model.setVolume(percent: Int(draft), deviceID: device.id) }
                }
            }.accessibilityLabel(Text("render.volume")).disabled(device.isRestricted || model.isPerformingAction)
            if showsIcons { Image(systemName: "speaker.wave.3.fill").accessibilityHidden(true) }
        }.font(.caption)
    }
}

/// A capsule track without a resting thumb, with a larger accessible hit area.
struct LyricsCapsuleSlider: View {
    @Binding var value: Double
    var maximum: Double
    var trackThickness: CGFloat? = nil
    var editingChanged: (Bool) -> Void
    @State private var dragging = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        GeometryReader { geometry in
            let fraction = min(1, max(0, value / max(1, maximum)))
            Capsule().fill(.white.opacity(0.25))
                .overlay(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.55)).frame(width: geometry.size.width * fraction)
                }
                .clipShape(Capsule())
                .frame(height: dragging ? max(10, (trackThickness ?? 7) * 1.35) : trackThickness ?? 7)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { event in
                        guard enabled else { return }
                        if !dragging {
                            dragging = true; editingChanged(true)
                        }
                        value = min(maximum, max(0, event.location.x / max(1, geometry.size.width) * maximum))
                    }
                    .onEnded { _ in
                        guard dragging else { return }
                        dragging = false; editingChanged(false)
                    })
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityValue(Text("\(Int(min(100, max(0, value / max(1, maximum) * 100))))%"))
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            editingChanged(true)
            value = min(maximum, max(0, value + (direction == .increment ? 1 : -1) * maximum / 20))
            editingChanged(false)
        }
    }
}
