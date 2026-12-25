import Observation
import SwiftUI
import UIKit

/// Owns both levels of the docked panel, including its dismissal transition.
@MainActor @Observable
final class LyricsQuickSettingsPresentation {
    static let motionAnimation = Animation.spring(response: 0.28, dampingFraction: 0.92)
    enum Destination: String, Identifiable {
        case devices, queue, listeningRoom, lyricsSearch, appleBackground, aiTranslation
        var id: String { rawValue }
    }

    private(set) var isPresented = false
    private(set) var destination: Destination?
    private(set) var returnsToSettings = false
    private(set) var focusRevision = 0
    private(set) var roomFocusRevision = 0
    @ObservationIgnored private var revision = 0

    var suspendsPage: Bool {
        isPresented && (destination == .devices || destination == .lyricsSearch || destination == .appleBackground || destination == .aiTranslation)
    }

    func open(reduceMotion: Bool) {
        guard !isPresented else { return }
        present(nil, reduceMotion: reduceMotion)
    }

    func show(_ target: Destination, reduceMotion: Bool) {
        guard isPresented, destination == nil else { return }
        revision += 1
        returnsToSettings = true
        withAnimation(reduceMotion ? MusicProductMotion.change : Self.motionAnimation) {
            destination = target
        }
    }

    func back(reduceMotion: Bool) {
        guard isPresented, destination != nil, returnsToSettings else { return }
        revision += 1
        withAnimation(reduceMotion ? MusicProductMotion.change : Self.motionAnimation) {
            destination = nil
        }
    }

    func openRoom(reduceMotion: Bool) {
        guard !isPresented else { return }
        present(.listeningRoom, reduceMotion: reduceMotion)
    }

    func openQueue(reduceMotion: Bool) {
        guard !isPresented else { return }
        present(.queue, reduceMotion: reduceMotion)
    }

    private func present(_ target: Destination?, reduceMotion: Bool) {
        revision += 1
        returnsToSettings = false
        withAnimation(reduceMotion ? MusicProductMotion.change : Self.motionAnimation) {
            destination = target
            isPresented = true
        }
    }

    func close(reduceMotion: Bool) {
        guard isPresented else { return }
        revision += 1
        let transaction = revision
        let openedFromRoom = destination == .listeningRoom && !returnsToSettings
        withAnimation(reduceMotion ? MusicProductMotion.change : Self.motionAnimation, completionCriteria: .removed) {
            isPresented = false
        } completion: { [weak self] in
            guard let self, self.revision == transaction else { return }
            self.destination = nil
            self.returnsToSettings = false
            if openedFromRoom { self.roomFocusRevision += 1 }
            else { self.focusRevision += 1 }
        }
    }

    func reset() {
        revision += 1
        isPresented = false
        destination = nil
        returnsToSettings = false
    }

    func navigation(reduceMotion: Bool) -> LyricsQuickSettingsNavigation {
        let transaction = revision
        return LyricsQuickSettingsNavigation(
            back: returnsToSettings ? { [weak self] in self?.back(reduceMotion: reduceMotion) } : nil,
            close: { [weak self] in
                guard let self, self.revision == transaction else { return }
                self.close(reduceMotion: reduceMotion)
            }
        )
    }
}

struct LyricsQuickSettingsButton: View {
    let presentation: LyricsQuickSettingsPresentation
    var systemImage = "ellipsis"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lyricsPageControlsEnabled) private var controlsEnabled
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        if controlsEnabled {
            Button {
                AppHaptics.shared.play(.controlTap)
                presentation.open(reduceMotion: reduceMotion)
            } label: {
                Label("render.options", systemImage: systemImage)
                    .labelStyle(.iconOnly)
                    .font(.system(size: 22, weight: .bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(MusicContentButtonStyle())
            .accessibilityIdentifier("lyricsDisplayOptions")
            .accessibilityFocused($focused)
            .onChange(of: presentation.focusRevision) { focused = true }
        }
    }
}

/// Overlay rather than a layout inset: the lyric viewport and its renderer keep
/// their original size and identity while controls are opened or closed.
struct LyricsQuickSettingsPresenter: ViewModifier {
    @Bindable var model: AppModel
    @Bindable var presentation: LyricsQuickSettingsPresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var measuredContentHeight: CGFloat = 0
    private var floatingPanel: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func body(content: Content) -> some View {
        ZStack {
            content.ignoresSafeArea(.keyboard)
                .accessibilityHidden(presentation.isPresented)
                .allowsHitTesting(!presentation.isPresented)
            // The modal hit plane is a sibling of the live page. Disabling
            // hit testing on the page before attaching an overlay can also
            // disable SwiftUI controls installed by that overlay.
            Group {
                GeometryReader { geometry in
                    // Keep the transition's parent mounted. Otherwise the
                    // conditional container can remove the panel before its
                    // own insertion/removal transition gets to run.
                    ZStack(alignment: .bottom) {
                        if presentation.isPresented {
                            let insets = geometry.safeAreaInsets
                            let available = max(0, geometry.size.height - insets.top - insets.bottom)
                            let isDestination = presentation.destination != nil
                            let basePrimaryHeight = available * 0.6
                            let proposedHeight = isDestination ? available * 0.8 : basePrimaryHeight
                            let panelBottomPadding: CGFloat = floatingPanel ? insets.bottom + 12 : 0
                            let activeHeight: CGFloat = {
                                guard !isDestination, measuredContentHeight > 0 else {
                                    return proposedHeight
                                }
                                return min(proposedHeight, measuredContentHeight)
                            }()
                            let bottomBleed = insets.bottom
                            let availableAbove = max(
                                0,
                                geometry.size.height + insets.top - activeHeight - panelBottomPadding
                            )
                            let backdropGeometry = QuickSettingsBackdropBlurGeometry(
                                width: geometry.size.width,
                                panelHeight: activeHeight + panelBottomPadding + bottomBleed,
                                availableAbove: availableAbove
                            )
                            let containerHeight = isDestination
                                ? proposedHeight
                                : backdropGeometry.totalHeight
                            let containerBottomPadding = isDestination
                                ? panelBottomPadding
                                : (floatingPanel ? 0 : -bottomBleed)
                            let bottomSafePadding = isDestination
                                ? 0
                                : (floatingPanel ? insets.bottom + 12 : insets.bottom)

                            Color.clear
                                .ignoresSafeArea()
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    AppHaptics.shared.play(.controlTap)
                                    presentation.close(reduceMotion: reduceMotion)
                                }
                                .accessibilityHidden(true)
                                .accessibilityIdentifier("lyricsQuickSettingsOutside")

                            QuickSettingsControlCenterBackdrop(geometry: backdropGeometry)
                                .padding(.bottom, -bottomBleed)
                                .animation(
                                    reduceMotion ? nil : LyricsQuickSettingsPresentation.motionAnimation,
                                    value: presentation.destination
                                )
                                .transition(.opacity)

                            LyricsQuickSettingsPanel(
                                model: model,
                                presentation: presentation,
                                floating: floatingPanel,
                                screenInsets: insets,
                                primaryHeight: basePrimaryHeight,
                                topFadeHeight: backdropGeometry.controlsTopFadeHeight,
                                bottomSafeInset: bottomSafePadding,
                                measuredContentHeight: $measuredContentHeight
                            )
                            .frame(width: floatingPanel ? min(560, max(0, geometry.size.width - 40)) : geometry.size.width)
                            // GeometryReader needs a concrete proposal. A maxHeight
                            // alone can collapse to the scroll view's intrinsic height,
                            // leaving the scroll viewport with zero height.
                            .frame(height: containerHeight)
                            .animation(reduceMotion ? nil : LyricsQuickSettingsPresentation.motionAnimation,
                                       value: presentation.destination)
                            .padding(.bottom, containerBottomPadding)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .opacity.combined(with: .scale(scale: 0.97, anchor: .bottom))
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        // Keep the presentation independent from the full-screen player's
        // interactive zoom dismissal underneath it.
        .interactiveDismissDisabled(presentation.isPresented)
        .onChange(of: presentation.isPresented) { _, presented in
            if !presented {
                measuredContentHeight = 0
            }
        }
        .onChange(of: model.selectedMusicService) { presentation.reset() }
        .onDisappear { presentation.reset() }
    }
}

struct LyricsQuickSettingsPanel: View {
    @Bindable var model: AppModel
    let presentation: LyricsQuickSettingsPresentation
    let floating: Bool
    let screenInsets: EdgeInsets
    let primaryHeight: CGFloat
    let topFadeHeight: CGFloat
    let bottomSafeInset: CGFloat
    @Binding var measuredContentHeight: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var contentHeight: CGFloat = 0
    @State private var sleepTimerExpanded = false
    @AccessibilityFocusState private var focusedRoute: LyricsQuickSettingsPresentation.Destination?

    private var configuration: LyricsRenderConfiguration { model.renderPreferences.configuration }
    private var canManageLyrics: Bool { model.lyrics.track != nil && model.lyrics.settings.enabled }
    private var horizontalSafeInsets: EdgeInsets {
        floating ? EdgeInsets() : EdgeInsets(top: 0, leading: screenInsets.leading, bottom: 0, trailing: screenInsets.trailing)
    }

    var body: some View {
        GeometryReader { _ in
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    primaryContent(height: primaryHeight)
                        .scaleEffect(presentation.destination == nil || reduceMotion ? 1 : 0.97, anchor: .center)
                        .opacity(presentation.destination == nil ? 1 : 0)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("lyricsQuickSettingsPanel")
                        .accessibilityHidden(presentation.destination != nil)
                        .allowsHitTesting(presentation.destination == nil)
                    if let target = presentation.destination {
                        destination(target)
                            .environment(\.lyricsQuickSettingsNavigation, presentation.navigation(reduceMotion: reduceMotion))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .bottom)))
                            .zIndex(1)
                    }
                }
                .padding(horizontalSafeInsets)
                .animation(reduceMotion ? nil : MusicProductMotion.change, value: presentation.destination)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .modifier(QuickSettingsSDR())
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onChange(of: presentation.isPresented) { _, presented in
            if !presented { sleepTimerExpanded = false }
        }
        .onChange(of: presentation.destination) { old, new in
            if new == nil, presentation.isPresented { focusedRoute = old }
            else { focusedRoute = nil }
        }
        .accessibilityAction(.escape) { presentation.close(reduceMotion: reduceMotion) }
    }

    private func primaryContent(height _: CGFloat) -> some View {
        let spacerHeight = max(0, topFadeHeight - 10)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if spacerHeight > 0 {
                    Color.clear
                        .frame(height: spacerHeight)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            AppHaptics.shared.play(.controlTap)
                            presentation.close(reduceMotion: reduceMotion)
                        }
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 20) {
                    appearance
                        .modifier(QuickSettingsScrollBlurFade(fadeHeight: topFadeHeight))
                    typography
                        .modifier(QuickSettingsScrollBlurFade(fadeHeight: topFadeHeight))
                    playback
                        .modifier(QuickSettingsScrollBlurFade(fadeHeight: topFadeHeight))
                    lyricDelay
                        .modifier(QuickSettingsScrollBlurFade(fadeHeight: topFadeHeight))
                    lyricActions
                        .modifier(QuickSettingsScrollBlurFade(fadeHeight: topFadeHeight))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, bottomSafeInset + 22)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { measuredContentHeight = $0 }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
        }
        .coordinateSpace(name: "quickSettingsScroll")
        .scrollIndicators(.hidden)
        .modifier(ImmersiveLyricsScrollEdge(active: true))
        .modifier(QuickSettingsTopFadeMask(fadeHeight: max(44, topFadeHeight)))
        .accessibilityIdentifier("lyricsQuickSettingsScroll")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    @ViewBuilder private func destination(_ target: LyricsQuickSettingsPresentation.Destination) -> some View {
        switch target {
        case .devices:
            DevicePickerView(model: model).task { await model.loadDevices() }
        case .queue:
            if model.selectedMusicService == .netease { NetEaseQueueView(model: model) }
            else { AppleMusicQueueView(model: model) }
        case .listeningRoom:
            NetEaseRoomView(model: model)
        case .lyricsSearch:
            LyricsSearchView(coordinator: model.lyrics)
        case .appleBackground:
            AppleBackgroundSettings(model: model, embedded: true)
                .lyricsQuickSettingsDestination("Apple Music 背景（复刻）")
        case .aiTranslation:
            AITranslationSettingsView(coordinator: model.lyrics)
        }
    }

    private var appearance: some View {
        controlTiles {
            appearanceButton("render.showLyrics", symbol: "text.quote", id: "toggleLyricsVisibility",
                             value: setting(\.showLyrics))
            appearanceButton("render.displayMode.fullScreen", symbol: "text.viewfinder", id: "quickSettingsFullScreenLyrics",
                             value: Binding(
                                 get: { configuration.fullScreenLyrics == true },
                                 set: { model.renderPreferences.configuration.fullScreenLyrics = $0 }
                             ))
            appearanceButton("render.translation", symbol: "character.bubble", id: "quickSettingsTranslation",
                             value: setting(\.translation))
            appearanceButton("render.romanization", symbol: "abc", id: "quickSettingsRomanization",
                             value: setting(\.romanization))
            appearanceButton("quickSettings.hdr", symbol: "sun.max.fill", id: "quickSettingsHDR",
                             value: Binding(
                                 get: { configuration.hdr?.enabled ?? false },
                                 set: { model.renderPreferences.configuration.hdr = .init(enabled: $0) }
                             ))
            if model.desktopLyrics.isSupported {
                desktopLyricsButton
            }
            appearanceButton("quickSettings.immersiveLyrics", symbol: "rectangle.topthird.inset.filled",
                             id: "quickSettingsImmersiveLyrics", accent: MusicProductStyle.accent,
                             value: Binding(
                                 get: { configuration.immersiveLyrics == true },
                                 set: { model.renderPreferences.configuration.immersiveLyrics = $0 }
                             ))
        }
    }

    private var desktopLyricsButton: some View {
        let pip = model.desktopLyrics
        return Button {
            AppHaptics.shared.play(.controlTap)
            pip.toggle()
        } label: {
            QuickSettingsControlTile(
                title: "desktopLyrics.title",
                symbol: pip.isOpen ? "pip.exit" : "pip.enter",
                selected: pip.isOpen,
                accent: MusicProductStyle.accent
            )
        }
        .buttonStyle(QuickSettingsTileButtonStyle())
        .disabled(pip.isBusy || model.playbackSnapshot?.item == nil)
        .accessibilityLabel(Text("desktopLyrics.title"))
        .accessibilityValue(Text(LocalizedStringKey(pip.isOpen ? "quickSettings.on" : "quickSettings.off")))
        .accessibilityAddTraits(pip.isOpen ? .isSelected : [])
        .accessibilityIdentifier("quickSettingsDesktopLyrics")
        .alert("desktopLyrics.unavailable", isPresented: Binding(get: { pip.showsStartError },
                                                                  set: { pip.showsStartError = $0 })) {
            Button("common.ok", role: .cancel) {}
        }
    }

    private func appearanceButton(_ title: LocalizedStringKey, symbol: String, id: String,
                                  accent: Color = MusicProductStyle.accent, value: Binding<Bool>,
                                  playsHaptic: Bool = true) -> some View
    {
        Button {
            let control = playsHaptic ? value.hapticControlTap() : value
            control.wrappedValue.toggle()
        } label: {
            QuickSettingsControlTile(
                title: title,
                symbol: symbol,
                selected: value.wrappedValue,
                accent: accent
            )
        }
        .buttonStyle(QuickSettingsTileButtonStyle())
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(LocalizedStringKey(value.wrappedValue ? "quickSettings.on" : "quickSettings.off")))
        .accessibilityAddTraits(value.wrappedValue ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private var typography: some View {
        let currentFontSize = min(
            52,
            max(
                24,
                (configuration.sizePreset != nil
                    ? configuration.resolvedFontSize(width: 393, height: 852)
                    : configuration.fontSize).rounded()
            )
        )
        let formattedFontSize = String(format: "%.0f pt", currentFontSize)
        return section("quickSettings.appearance") {
            QuickSettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        QuickSettingsIconTile(symbol: "textformat.size", accent: MusicProductStyle.accent)
                        Text("render.fontSize")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                        Spacer(minLength: 8)
                        Text(formattedFontSize)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .modifier(QuickSettingsLiquidGlass(shape: Capsule()))
                    }

                    QuickSettingsControlSlider(
                        value: Binding(
                            get: { currentFontSize },
                            set: { next in
                                model.renderPreferences.configuration.sizePreset = nil
                                model.renderPreferences.configuration.fontSize = min(52, max(24, next.rounded()))
                            }
                        ),
                        range: 24 ... 52,
                        step: 1,
                        label: "render.fontSize",
                        formattedValue: formattedFontSize
                    )
                    .accessibilityIdentifier("quickSettingsFontSize")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                QuickSettingsDivider(inset: 58)

                Picker("quickSettings.background", selection: Binding(get: { configuration.backgroundMode ?? .mesh }, set: {
                    if model.renderPreferences.configuration.backgroundMode != $0 {
                        AppHaptics.shared.play(.selection)
                    }
                    model.renderPreferences.configuration.backgroundMode = $0
                })) {
                    Text("Mesh 网格").tag(LyricsRenderConfiguration.BackgroundMode.mesh)
                    Text("Mesh网格（取色模式2）").tag(LyricsRenderConfiguration.BackgroundMode.meshColorMode2)
                    Text("Pixi 流动封面").tag(LyricsRenderConfiguration.BackgroundMode.pixi)
                    Text("原版 Apple Music 背景").tag(LyricsRenderConfiguration.BackgroundMode.appleMusicNative)
                    Text("Apple Music 背景（复刻）").tag(LyricsRenderConfiguration.BackgroundMode.flowing)
                    Text("纯色").tag(LyricsRenderConfiguration.BackgroundMode.solid)
                    Text("双色渐变").tag(LyricsRenderConfiguration.BackgroundMode.gradient)
                }
                .modifier(QuickSettingsCardPickerRow(title: "quickSettings.background", symbol: "paintbrush", accent: MusicProductStyle.accent))
                .accessibilityIdentifier("quickSettingsBackground")
                .accessibilityValue(Text(backgroundTitle))

                if configuration.backgroundMode == .appleMusicNative {
                    quickNativeBackground
                } else if configuration.backgroundMode == .flowing {
                    quickBackground
                }
            }
        }
    }

    private var quickNativeBackground: some View {
        VStack(spacing: 0) {
            QuickSettingsDivider(inset: 58)
            Toggle(isOn: Binding(
                get: { model.renderPreferences.configuration.nativeAppleBackdrop.audioReactive },
                set: { next in
                    if model.renderPreferences.configuration.nativeAppleBackdrop.audioReactive != next {
                        AppHaptics.shared.play(.selection)
                    }
                    model.renderPreferences.configuration.nativeAppleBackdrop.audioReactive = next
                }
            )) {
                HStack(spacing: 14) {
                    Image(systemName: "waveform")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MusicProductStyle.accent)
                        .frame(width: 28, height: 28)
                    Text("跟随音乐律动")
                        .font(.body)
                        .foregroundStyle(.white)
                }
            }
            .tint(MusicProductStyle.accent)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .accessibilityIdentifier("quickSettingsNativeAppleAudioReactive")
        }
    }

    private var quickBackground: some View {
        VStack(spacing: 0) {
            QuickSettingsDivider(inset: 58)
            Button {
                AppHaptics.shared.play(.controlTap)
                presentation.show(.appleBackground, reduceMotion: reduceMotion)
            } label: {
                QuickSettingsCardRow(
                    title: "更多背景设置",
                    symbol: "slider.horizontal.3",
                    accent: MusicProductStyle.accent,
                    indicator: "chevron.forward"
                )
            }
            .buttonStyle(QuickSettingsRowButtonStyle())
            .accessibilityIdentifier("quickSettingsAppleBackgroundMore")
        }
    }

    private var playback: some View {
        section("quickSettings.playback") {
            VStack(spacing: 12) {
                if model.selectedMusicService == .netease {
                    controlTiles {
                        routeTile("AirPlay", symbol: "airplayaudio", to: .devices)
                        routeTile(
                            "quickSettings.tile.listeningRoom",
                            accessibilityLabel: model.netEasePlayback.isListeningTogether ? "一起听房间" : "与好友一起听",
                            symbol: "person.2",
                            selected: model.netEasePlayback.isListeningTogether,
                            to: .listeningRoom
                        )
                        .accessibilityIdentifier("quickSettingsNetEaseListeningRoom")
                        if let snapshot = model.playbackSnapshot {
                            let busy = model.isPerformingAction || !model.netEasePlayback.canEditPersonalQueue
                            routeTile("quickSettings.queue", symbol: "list.bullet", to: .queue)
                            appearanceButton("quickSettings.shuffle", symbol: "shuffle", id: "quickSettingsShuffle",
                                             value: Binding(get: { snapshot.shuffleEnabled }, set: { enabled in
                                                 AppHaptics.shared.play(.controlTap)
                                                 Task { await model.setShuffle(enabled, feedback: nil) }
                                             }), playsHaptic: false).disabled(busy)
                            QuickSettingsRepeatMenu(owner: ObjectIdentifier(model), service: model.selectedMusicService,
                                                    mode: snapshot.repeatMode, busy: busy) { mode in
                                AppHaptics.shared.play(.controlTap)
                                Task { await model.setRepeat(mode, feedback: nil) }
                            }.equatable()
                        }
                        sleepTimerButton
                    }
                } else if model.selectedMusicService != .spotify, let snapshot = model.playbackSnapshot {
                    let busy = model.isPerformingAction
                    controlTiles {
                        routeTile("AirPlay", symbol: "airplayaudio", to: .devices)
                        routeTile("quickSettings.queue", symbol: "list.bullet", to: .queue)
                        appearanceButton("quickSettings.shuffle", symbol: "shuffle", id: "quickSettingsShuffle",
                                         value: Binding(get: { snapshot.shuffleEnabled }, set: { enabled in
                                             AppHaptics.shared.play(.controlTap)
                                             Task { await model.setShuffle(enabled, feedback: nil) }
                                         }), playsHaptic: false).disabled(busy)
                        QuickSettingsRepeatMenu(owner: ObjectIdentifier(model), service: model.selectedMusicService,
                                                mode: snapshot.repeatMode, busy: busy) { mode in
                            AppHaptics.shared.play(.controlTap)
                            Task { await model.setRepeat(mode, feedback: nil) }
                        }.equatable()
                        sleepTimerButton
                    }
                } else {
                    controlTiles {
                        routeTile(model.selectedMusicService == .spotify ? "player.devices" : "AirPlay",
                                  symbol: "airplayaudio", to: .devices)
                        sleepTimerButton
                    }
                }
                if sleepTimerExpanded {
                    sleepTimerCard
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }
            }
            if model.selectedMusicService == .netease, model.netEasePlayback.isPersonalFM {
                Text("私人 FM 自动续播，退出后可使用随机与循环。")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.60))
                    .padding(.horizontal, 4)
            }
        }
    }

    @ViewBuilder private var sleepTimerButton: some View {
        switch model.sleepTimer.mode {
        case .until:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = model.sleepTimer.remainingSeconds(at: context.date) ?? 0
                sleepTimerTileButton(detail: SleepTimerController.formattedDuration(remaining))
            }
        case .endOfTrack:
            sleepTimerTileButton(detail: String(localized: "sleepTimer.endOfTrackShort"))
        case .off:
            sleepTimerTileButton(detail: nil)
        }
    }

    private func sleepTimerTileButton(detail: String?) -> some View {
        let active = model.sleepTimer.isActive || sleepTimerExpanded
        return Button {
            AppHaptics.shared.play(.controlTap)
            withAnimation(reduceMotion ? nil : MusicProductMotion.change) {
                sleepTimerExpanded.toggle()
            }
        } label: {
            QuickSettingsControlTile(
                title: "sleepTimer.title",
                symbol: "moon.zzz.fill",
                detail: detail,
                selected: active,
                accent: MusicProductStyle.accent
            )
        }
        .buttonStyle(QuickSettingsTileButtonStyle())
        .accessibilityLabel(Text("sleepTimer.title"))
        .accessibilityValue(Text(detail ?? String(localized: "sleepTimer.off")))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("quickSettingsSleepTimerButton")
    }

    private var sleepTimerCard: some View {
        QuickSettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    QuickSettingsIconTile(
                        symbol: "moon.zzz.fill",
                        accent: MusicProductStyle.accent,
                        selected: model.sleepTimer.isActive,
                        unselectedFill: MusicProductStyle.accent.opacity(0.20)
                    )
                    Text("sleepTimer.title")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    sleepTimerStatusBadge
                }

                switch model.sleepTimer.mode {
                case .off:
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { sleepTimerPresetButtons }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                            sleepTimerPresetButtons
                        }
                    }
                    sleepTimerActionButton("sleepTimer.endOfTrack", id: "quickSettingsSleepTimerEndOfTrack") {
                        AppHaptics.shared.play(.controlTap)
                        withAnimation(reduceMotion ? nil : MusicProductMotion.change) {
                            model.sleepTimer.startEndOfTrack(currentTrackURI: model.playbackSnapshot?.item?.uri)
                        }
                    }
                    .disabled(model.playbackSnapshot?.item?.uri == nil)
                case .until:
                    HStack(spacing: 8) {
                        sleepTimerActionButton("sleepTimer.extend5m", id: "quickSettingsSleepTimerExtend", emphasized: true) {
                            AppHaptics.shared.play(.controlTap)
                            withAnimation(reduceMotion ? nil : MusicProductMotion.change) {
                                model.sleepTimer.extend(minutes: 5)
                            }
                        }
                        sleepTimerActionButton("sleepTimer.cancel", id: "quickSettingsSleepTimerCancel") {
                            AppHaptics.shared.play(.controlTap)
                            withAnimation(reduceMotion ? nil : MusicProductMotion.change) {
                                model.sleepTimer.cancel()
                            }
                        }
                    }
                case .endOfTrack:
                    sleepTimerActionButton("sleepTimer.cancel", id: "quickSettingsSleepTimerCancel") {
                        AppHaptics.shared.play(.controlTap)
                        withAnimation(reduceMotion ? nil : MusicProductMotion.change) {
                            model.sleepTimer.cancel()
                        }
                    }
                }
            }
            .padding(16)
        }
        .accessibilityIdentifier("quickSettingsSleepTimer")
    }

    @ViewBuilder private var sleepTimerStatusBadge: some View {
        switch model.sleepTimer.mode {
        case .off:
            Text("sleepTimer.off")
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.60))
        case .until:
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = model.sleepTimer.remainingSeconds(at: context.date) ?? 0
                Text(SleepTimerController.formattedDuration(remaining))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .opacity : .numericText())
                    .foregroundStyle(MusicProductStyle.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .modifier(QuickSettingsLiquidGlass(shape: Capsule(), active: true))
            }
        case .endOfTrack:
            Text("sleepTimer.endOfTrackShort")
                .font(.caption.weight(.semibold))
                .foregroundStyle(MusicProductStyle.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .modifier(QuickSettingsLiquidGlass(shape: Capsule(), active: true))
        }
    }

    @ViewBuilder private var sleepTimerPresetButtons: some View {
        ForEach([
            SleepTimerPreset.fifteenMinutes,
            .thirtyMinutes,
            .fortyFiveMinutes,
            .sixtyMinutes,
        ]) { preset in
            sleepTimerActionButton(
                LocalizedStringKey(preset.titleKey),
                id: "quickSettingsSleepTimer\(preset.minutes ?? 0)"
            ) {
                guard let minutes = preset.minutes else { return }
                AppHaptics.shared.play(.controlTap)
                withAnimation(reduceMotion ? nil : MusicProductMotion.change) {
                    model.sleepTimer.start(minutes: minutes)
                }
            }
        }
    }

    private func sleepTimerActionButton(_ title: LocalizedStringKey, id: String, emphasized: Bool = false,
                                        perform: @escaping () -> Void) -> some View
    {
        timingButton(title, id: id, emphasized: emphasized, perform: perform)
    }

    private var lyricDelay: some View {
        section("quickSettings.lyricDelay") {
            QuickSettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text("quickSettings.globalDelayShort")
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 8)
                        Text(String(format: "%+.1f s", model.lyrics.globalDelay))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .modifier(QuickSettingsLiquidGlass(shape: Capsule()))
                            .accessibilityIdentifier("quickSettingsGlobalDelayValue")
                        compactResetButton(
                            id: "quickSettingsGlobalDelayReset",
                            disabled: abs(model.lyrics.globalDelay) < 0.05
                        ) {
                            AppHaptics.shared.play(.controlTap)
                            model.lyrics.setGlobalDelay(0)
                        }
                    }
                    QuickSettingsControlSlider(
                        value: Binding(get: { model.lyrics.globalDelay }, set: { model.lyrics.setGlobalDelay($0) }),
                        range: -10 ... 10,
                        step: 0.1,
                        label: "quickSettings.globalDelay",
                        formattedValue: String(format: "%+.1f s", model.lyrics.globalDelay)
                    )
                    .accessibilityIdentifier("quickSettingsGlobalDelay")
                }
                .padding(16)

                QuickSettingsDivider(inset: 16)

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text("quickSettings.currentLyricDelay")
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 8)
                        Text(String(format: "%+.1f s", model.lyrics.selection.offset))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .modifier(QuickSettingsLiquidGlass(shape: Capsule()))
                            .accessibilityIdentifier("quickSettingsOffset")
                            .accessibilityValue(Text(String(format: "%+.1f s", model.lyrics.selection.offset)))
                        compactResetButton(
                            id: "quickSettingsOffsetReset",
                            disabled: abs(model.lyrics.selection.offset) < 0.05
                        ) {
                            AppHaptics.shared.play(.controlTap)
                            model.lyrics.setOffset(0)
                        }
                    }
                    QuickSettingsControlSlider(
                        value: Binding(get: { model.lyrics.selection.offset }, set: { model.lyrics.setOffset($0) }),
                        range: -10 ... 10,
                        step: 0.1,
                        label: "quickSettings.offset",
                        formattedValue: String(format: "%+.1f s", model.lyrics.selection.offset)
                    )
                    .accessibilityIdentifier("quickSettingsOffsetSlider")
                }
                .padding(16)
                .disabled(!canManageLyrics)
                .opacity(canManageLyrics ? 1 : 0.45)
            }
            Text("quickSettings.globalDelayHelp")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.62))
                .padding(.horizontal, 4)
        }
    }

    private func compactResetButton(id: String, disabled: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text("lyrics.offset.zero")
                .font(.caption.weight(.semibold))
                .foregroundStyle(disabled ? .white.opacity(0.45) : MusicProductStyle.accent)
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .modifier(QuickSettingsLiquidGlass(shape: Capsule(), active: !disabled, interactive: true))
                .contentShape(Capsule())
        }
        .buttonStyle(QuickSettingsTileButtonStyle())
        .disabled(disabled)
        .accessibilityIdentifier(id)
    }

    private var lyricActions: some View {
        section("quickSettings.lyrics") {
            VStack(alignment: .leading, spacing: 10) {
                controlTiles {
                    routeTile(
                        "quickSettings.tile.findLyrics",
                        accessibilityLabel: "lyrics.find",
                        symbol: "magnifyingglass",
                        to: .lyricsSearch
                    )
                    .accessibilityIdentifier("quickSettingsRoute.lyricsSearch")

                    actionTile(
                        "quickSettings.tile.refreshLyrics",
                        accessibilityLabel: "lyrics.refresh",
                        symbol: "arrow.clockwise"
                    ) {
                        AppHaptics.shared.play(.controlTap)
                        model.lyrics.reload(force: true)
                    }

                    actionTile(
                        "quickSettings.tile.autoLyrics",
                        accessibilityLabel: "lyrics.automatic",
                        symbol: "arrow.uturn.backward"
                    ) {
                        AppHaptics.shared.play(.controlTap)
                        model.lyrics.restoreAutomatic()
                    }

                    let model = self.model
                    let presentation = self.presentation
                    let reduceMotion = self.reduceMotion
                    QuickSettingsAITranslationMenu(
                        owner: ObjectIdentifier(model.lyrics),
                        state: model.lyrics.aiTranslationState,
                        hasConfiguredKey: model.lyrics.hasConfiguredAIKey,
                        hasProviderTranslation: model.lyrics.hasProviderTranslation,
                        disabled: !canManageLyrics,
                        translateDirect: {
                            AppHaptics.shared.play(.controlTap)
                            model.renderPreferences.configuration.translation = true
                            model.lyrics.translateCurrentLyrics(mode: .direct)
                        },
                        translateDeep: {
                            AppHaptics.shared.play(.controlTap)
                            model.renderPreferences.configuration.translation = true
                            model.lyrics.translateCurrentLyrics(mode: .deep)
                        },
                        retranslate: { mode in
                            AppHaptics.shared.play(.controlTap)
                            model.renderPreferences.configuration.translation = true
                            model.lyrics.translateCurrentLyrics(mode: mode, forceRefresh: true)
                        },
                        restoreOriginal: {
                            AppHaptics.shared.play(.controlTap)
                            model.lyrics.restoreOriginalTranslation()
                        },
                        cancel: {
                            AppHaptics.shared.play(.controlTap)
                            model.lyrics.cancelAITranslation()
                        },
                        openSettings: {
                            AppHaptics.shared.play(.controlTap)
                            presentation.show(.aiTranslation, reduceMotion: reduceMotion)
                        }
                    ).equatable()
                }

                aiTranslationStatusBanner
            }
        }
        .disabled(!canManageLyrics)
        .opacity(canManageLyrics ? 1 : 0.45)
    }

    @ViewBuilder private var aiTranslationStatusBanner: some View {
        switch model.lyrics.aiTranslationState {
        case .translating(let mode):
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.mini)
                    .tint(.white)
                Text(LocalizedStringKey(mode == .deep ? "aiTranslation.status.translatingDeep" : "aiTranslation.status.translatingDirect"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer(minLength: 8)
                Button {
                    AppHaptics.shared.play(.controlTap)
                    model.lyrics.cancelAITranslation()
                } label: {
                    Text("common.cancel")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MusicProductStyle.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .modifier(QuickSettingsLiquidGlass(shape: Capsule(), active: true, interactive: true))
                }
                .buttonStyle(QuickSettingsTileButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .modifier(QuickSettingsLiquidGlass(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        case .failed(let message):
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button {
                    AppHaptics.shared.play(.controlTap)
                    presentation.show(.aiTranslation, reduceMotion: reduceMotion)
                } label: {
                    Text("aiTranslation.action.settingsShort")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MusicProductStyle.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .modifier(QuickSettingsLiquidGlass(shape: Capsule(), active: true, interactive: true))
                }
                .buttonStyle(QuickSettingsTileButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .modifier(QuickSettingsLiquidGlass(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        case .skippedSameLanguage:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.70))
                Text("aiTranslation.status.skippedSameLanguage")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(QuickSettingsLiquidGlass(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        case .idle, .applied:
            EmptyView()
        }
    }

    private func setting(_ key: WritableKeyPath<LyricsRenderConfiguration, Bool>) -> Binding<Bool> {
        Binding(get: { model.renderPreferences.configuration[keyPath: key] }, set: { model.renderPreferences.configuration[keyPath: key] = $0 })
    }

    private var backgroundTitle: String {
        switch configuration.backgroundMode ?? .mesh {
        case .mesh: String(localized: "Mesh 网格")
        case .meshColorMode2: String(localized: "Mesh网格（取色模式2）")
        case .pixi: String(localized: "Pixi 流动封面")
        case .appleMusicNative: String(localized: "原版 Apple Music 背景")
        case .flowing: String(localized: "Apple Music 背景（复刻）")
        case .solid: String(localized: "纯色")
        case .gradient: String(localized: "双色渐变")
        }
    }

    private func routeTile(_ title: LocalizedStringKey, accessibilityLabel: LocalizedStringKey? = nil,
                           symbol: String, selected: Bool = false, accent: Color = MusicProductStyle.accent,
                           to target: LyricsQuickSettingsPresentation.Destination) -> some View
    {
        actionTile(title, accessibilityLabel: accessibilityLabel, symbol: symbol, selected: selected, accent: accent) {
            AppHaptics.shared.play(.controlTap)
            presentation.show(target, reduceMotion: reduceMotion)
        }
        .accessibilityFocused($focusedRoute, equals: target)
        .accessibilityIdentifier("quickSettingsRoute." + target.rawValue)
    }

    private func actionTile(_ title: LocalizedStringKey, accessibilityLabel: LocalizedStringKey? = nil,
                            symbol: String, selected: Bool = false, accent: Color = MusicProductStyle.accent,
                            perform: @escaping () -> Void) -> some View
    {
        Button(action: perform) {
            QuickSettingsControlTile(title: title, symbol: symbol, selected: selected, accent: accent)
        }
        .buttonStyle(QuickSettingsTileButtonStyle())
        .accessibilityLabel(Text(accessibilityLabel ?? title))
    }

    private func timingButton(_ title: LocalizedStringKey, id: String, emphasized: Bool = false,
                              perform: @escaping () -> Void) -> some View
    {
        Button(action: perform) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(emphasized ? MusicProductStyle.accent : .white)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .modifier(QuickSettingsLiquidGlass(shape: Capsule(), active: emphasized, interactive: true))
                .contentShape(Capsule())
        }
        .buttonStyle(QuickSettingsTileButtonStyle())
        .accessibilityIdentifier(id)
    }

    private func controlTiles<Content: View>(columns: Int? = nil, @ViewBuilder content: () -> Content) -> some View {
        let columnCount = columns ?? (typeSize.isAccessibilitySize ? 2 : 4)
        return QuickSettingsGlassGroup {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: columnCount),
                spacing: 14,
                content: content
            )
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .font(.subheadline)
        .buttonStyle(.plain)
        .tint(MusicProductStyle.accent)
    }
}

/// Navigation chrome applied only to the root of an embedded destination.
/// Pushed views keep their own back button and toolbar.
struct LyricsQuickSettingsNavigation {
    let back: (() -> Void)?
    let close: () -> Void
    var backLabel: LocalizedStringKey = "quickSettings.back"
    var backIdentifier = "backLyricsQuickSettingsDestination"

    func child(back: @escaping () -> Void) -> Self {
        Self(back: back, close: close, backLabel: "quickSettings.backOneLevel",
             backIdentifier: "backLyricsQuickSettingsChild")
    }
}

extension EnvironmentValues {
    @Entry var lyricsQuickSettingsNavigation: LyricsQuickSettingsNavigation? = nil
}

extension View {
    func lyricsQuickSettingsDestination(_ title: LocalizedStringKey, showsEditButton: Bool = false) -> some View {
        modifier(LyricsQuickSettingsDestinationChrome(title: title, showsEditButton: showsEditButton))
    }
}

private struct QuickSettingsCircleButton: View {
    let label: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button {
            AppHaptics.shared.play(.controlTap)
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white.opacity(0.95))
                .frame(width: 34, height: 34)
                .modifier(QuickSettingsLiquidGlass(shape: Circle(), interactive: true))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuickSettingsTileButtonStyle())
        .accessibilityLabel(Text(label))
    }
}

private struct LyricsQuickSettingsDestinationChrome: ViewModifier {
    let title: LocalizedStringKey
    let showsEditButton: Bool
    @Environment(\.lyricsQuickSettingsNavigation) private var navigation
    @AccessibilityFocusState private var titleFocused: Bool

    func body(content: Content) -> some View {
        if let navigation {
            VStack(spacing: 0) {
                header(navigation)
                content
                    .scrollContentBackground(.hidden)
                    .modifier(ImmersiveLyricsScrollEdge(active: true))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // Keep the title outside the scroll viewport. The shared blurred
            // backdrop supplies the only background, even when scrolled.
            .toolbar(.hidden, for: .navigationBar)
            .tint(MusicProductStyle.accent)
        } else {
            content
        }
    }

    private func header(_ navigation: LyricsQuickSettingsNavigation) -> some View {
        HStack(spacing: 8) {
            if let back = navigation.back {
                QuickSettingsCircleButton(label: navigation.backLabel, symbol: "chevron.backward", action: back)
                    .accessibilityIdentifier(navigation.backIdentifier)
            } else {
                Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            }
            Text(title)
                .font(.title3.bold())
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("lyricsQuickSettingsDestinationTitle")
                .accessibilityFocused($titleFocused)
                .onAppear { titleFocused = true }
            if showsEditButton {
                EditButton()
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(minWidth: 44, minHeight: 34)
                    .modifier(QuickSettingsLiquidGlass(shape: Capsule(), interactive: true))
                    .frame(minHeight: 44)
                    .buttonStyle(QuickSettingsTileButtonStyle())
            }
            QuickSettingsCircleButton(label: "common.done", symbol: "xmark", action: navigation.close)
                .accessibilityIdentifier("closeLyricsQuickSettingsDestination")
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }
}

private struct QuickSettingsTopFadeMask: ViewModifier {
    let fadeHeight: CGFloat

    func body(content: Content) -> some View {
        let clamped = max(24, fadeHeight)
        content.mask {
            VStack(spacing: 0) {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black.opacity(0.10), location: 0.25),
                        .init(color: .black.opacity(0.45), location: 0.50),
                        .init(color: .black.opacity(0.86), location: 0.78),
                        .init(color: .black, location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: clamped)
                Color.black
            }
        }
    }
}

private struct QuickSettingsScrollBlurFade: ViewModifier {
    let fadeHeight: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if fadeHeight > 1 {
            let allowBlur = !reduceMotion
            let fadeSpan = fadeHeight
            content.visualEffect { view, proxy in
                let frame = proxy.frame(in: .named("quickSettingsScroll"))
                let anchorY = min(frame.minY + min(frame.height * 0.35, 36), frame.maxY)
                let progress = min(1, max(0, anchorY / fadeSpan))
                let smooth = progress * progress * (3 - 2 * progress)
                return view
                    .blur(radius: allowBlur ? (1 - smooth) * 12 : 0)
                    .opacity(smooth)
            }
        } else {
            content
        }
    }
}

// Progress snapshots update while this native menu is open. Only control state
// changes may rebuild its binding and presentation, not the advancing clock.
private struct QuickSettingsRepeatMenu: View, Equatable {
    let owner: ObjectIdentifier
    let service: MusicServiceID
    let mode: MusicRepeatMode
    let busy: Bool
    let select: @MainActor @Sendable (MusicRepeatMode) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.owner == rhs.owner && lhs.service == rhs.service && lhs.mode == rhs.mode && lhs.busy == rhs.busy
    }

    var body: some View {
        Menu {
            ForEach(MusicRepeatMode.allCases, id: \.self) { option in
                Button { select(option) } label: {
                    if mode == option { Label(option.title, systemImage: "checkmark") }
                    else { Text(option.title) }
                }
                .accessibilityIdentifier("quickSettingsRepeatOption." + option.rawValue)
            }
        } label: {
            QuickSettingsControlTile(
                title: "quickSettings.repeat",
                symbol: mode == .one ? "repeat.1" : "repeat",
                detail: mode == .off ? nil : mode.title,
                selected: mode != .off,
                accent: MusicProductStyle.accent
            )
        }
        .menuStyle(.button)
        .buttonStyle(QuickSettingsTileButtonStyle())
        .menuIndicator(.hidden)
        .disabled(busy)
        .accessibilityLabel(Text("quickSettings.repeat"))
        .accessibilityIdentifier("quickSettingsRepeat")
        .accessibilityValue(Text(mode.title))
    }
}

private struct QuickSettingsAITranslationMenu: View, Equatable {
    let owner: ObjectIdentifier
    let state: AITranslationRunState
    let hasConfiguredKey: Bool
    let hasProviderTranslation: Bool
    let disabled: Bool
    let translateDirect: @MainActor @Sendable () -> Void
    let translateDeep: @MainActor @Sendable () -> Void
    let retranslate: @MainActor @Sendable (AITranslationMode) -> Void
    let restoreOriginal: @MainActor @Sendable () -> Void
    let cancel: @MainActor @Sendable () -> Void
    let openSettings: @MainActor @Sendable () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.owner == rhs.owner
            && lhs.state == rhs.state
            && lhs.hasConfiguredKey == rhs.hasConfiguredKey
            && lhs.hasProviderTranslation == rhs.hasProviderTranslation
            && lhs.disabled == rhs.disabled
    }

    private var activeOverlay: AITranslationOverlay? {
        if case let .applied(overlay) = state { return overlay }
        return nil
    }

    private var isTranslating: Bool {
        if case .translating = state { return true }
        return false
    }

    private var detailText: String? {
        if isTranslating {
            return String(localized: "quickSettings.aiTranslate.translatingShort")
        }
        if let overlay = activeOverlay {
            return overlay.mode.shortTitle
        }
        return nil
    }

    var body: some View {
        Menu {
            Button(action: translateDirect) {
                if activeOverlay?.mode == .direct {
                    Label("aiTranslation.mode.direct", systemImage: "checkmark")
                } else {
                    Label("aiTranslation.mode.direct", systemImage: "bolt")
                }
            }
            .accessibilityIdentifier("quickSettingsAITranslateDirect")

            Button(action: translateDeep) {
                if activeOverlay?.mode == .deep {
                    Label("aiTranslation.mode.deep", systemImage: "checkmark")
                } else {
                    Label("aiTranslation.mode.deep", systemImage: "globe")
                }
            }
            .accessibilityIdentifier("quickSettingsAITranslateDeep")

            if let overlay = activeOverlay {
                Divider()
                Button {
                    retranslate(overlay.mode)
                } label: {
                    Label("aiTranslation.action.retranslate", systemImage: "arrow.clockwise")
                }
                .accessibilityIdentifier("quickSettingsAITranslateRetry")

                Button(action: restoreOriginal) {
                    Label(
                        hasProviderTranslation ? "aiTranslation.action.restoreOriginal" : "aiTranslation.action.clearAI",
                        systemImage: "arrow.uturn.backward"
                    )
                }
                .accessibilityIdentifier("quickSettingsAITranslateRestore")
            }

            if isTranslating {
                Divider()
                Button(role: .destructive, action: cancel) {
                    Label("common.cancel", systemImage: "xmark.circle")
                }
                .accessibilityIdentifier("quickSettingsAITranslateCancel")
            }

            Divider()
            Button(action: openSettings) {
                Label(
                    hasConfiguredKey ? "aiTranslation.action.settings" : "aiTranslation.action.configureKey",
                    systemImage: "gearshape"
                )
            }
            .accessibilityIdentifier("quickSettingsAITranslateSettings")
        } label: {
            QuickSettingsControlTile(
                title: "quickSettings.tile.aiTranslate",
                symbol: "sparkles",
                detail: detailText,
                selected: activeOverlay != nil || isTranslating,
                accent: MusicProductStyle.accent
            )
        }
        .menuStyle(.button)
        .buttonStyle(QuickSettingsTileButtonStyle())
        .menuIndicator(.hidden)
        .disabled(disabled)
        .accessibilityLabel(Text("quickSettings.tile.aiTranslate"))
        .accessibilityIdentifier("quickSettingsAITranslate")
        .accessibilityValue(Text(detailText ?? String(localized: "quickSettings.off")))
    }
}

struct QuickSettingsControlLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    var detail: String? = nil
    var indicator: String? = nil
    var selected = false
    var accentColor: Color = MusicProductStyle.accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        HStack(spacing: 10) {
            QuickSettingsIconTile(
                symbol: symbol,
                accent: accentColor,
                selected: selected,
                size: 32,
                cornerRadius: 10
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? Color.black.opacity(0.88) : .white)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(selected ? Color.black.opacity(0.62) : .white.opacity(0.68))
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            if let indicator {
                Image(systemName: indicator)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selected ? accentColor : .white.opacity(0.55))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .modifier(QuickSettingsLiquidGlass(shape: shape, active: selected, interactive: true))
        .contentShape(shape)
        .opacity(isEnabled ? 1 : 0.48)
        .animation(reduceMotion ? nil : MusicProductMotion.change, value: selected)
    }
}

private struct QuickSettingsControlTile: View {
    let title: LocalizedStringKey
    let symbol: String
    var detail: String? = nil
    var selected = false
    var accent: Color = MusicProductStyle.accent
    var circleSize: CGFloat = 58
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(selected ? accent : .white)
                    .modifier(PlayPauseSymbolTransition())
            }
            .frame(width: circleSize, height: circleSize)
            .modifier(QuickSettingsLiquidGlass(shape: Circle(), active: selected, interactive: true))

            VStack(spacing: 1) {
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(selected ? 0.96 : 0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .top)
        .contentShape(Rectangle())
        .opacity(isEnabled ? 1 : 0.45)
        .animation(reduceMotion ? nil : MusicProductMotion.change, value: selected)
    }
}

private struct QuickSettingsControlSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: LocalizedStringKey
    let formattedValue: String

    @State private var dragStartValue: Double?
    @State private var dragging = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var normalizedFraction: CGFloat {
        let span = max(0.0001, range.upperBound - range.lowerBound)
        return CGFloat(min(1, max(0, (value - range.lowerBound) / span)))
    }

    private func quantized(_ raw: Double) -> Double {
        let clamped = min(range.upperBound, max(range.lowerBound, raw))
        let snapped = (clamped / step).rounded() * step
        return min(range.upperBound, max(range.lowerBound, snapped))
    }

    private func commit(_ next: Double) {
        let target = quantized(next)
        if abs(target - value) > 0.0001 {
            value = target
            AppHaptics.shared.play(.selection)
        }
    }

    var body: some View {
        let trackHeight: CGFloat = 36
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let fillWidth = max(0, min(width, width * normalizedFraction))
            let shape = Capsule()

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(reduceTransparency ? Color.white : Color.white.opacity(0.92))
                    .frame(width: fillWidth)

                if range.lowerBound < 0, range.upperBound > 0 {
                    let zeroFraction = CGFloat((0 - range.lowerBound) / (range.upperBound - range.lowerBound))
                    Rectangle()
                        .fill(normalizedFraction >= zeroFraction ? Color.black.opacity(0.22) : Color.white.opacity(0.28))
                        .frame(width: 1.5, height: 14)
                        .offset(x: width * zeroFraction - 0.75)
                        .allowsHitTesting(false)
                }

                HStack {
                    Image(systemName: "minus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(fillWidth > 22 ? Color.black.opacity(0.68) : .white.opacity(0.75))
                    Spacer(minLength: 0)
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(fillWidth > width - 22 ? Color.black.opacity(0.68) : .white.opacity(0.75))
                }
                .padding(.horizontal, 12)
                .allowsHitTesting(false)
            }
            .clipShape(shape)
            .background {
                Color.clear
                    .modifier(QuickSettingsLiquidGlass(shape: shape, active: false, interactive: true))
            }
            .contentShape(shape)
            .scaleEffect(dragging && !reduceMotion ? 1.015 : 1)
            .animation(reduceMotion ? nil : MusicProductMotion.feedback, value: dragging)
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { tap in
                        guard isEnabled else { return }
                        let fraction = Double(min(1, max(0, tap.location.x / width)))
                        let next = range.lowerBound + fraction * (range.upperBound - range.lowerBound)
                        commit(next)
                    }
            )
            .gesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { event in
                        guard isEnabled else { return }
                        if !dragging {
                            guard abs(event.translation.width) >= abs(event.translation.height) else { return }
                            dragging = true
                            dragStartValue = value
                        }
                        let base = dragStartValue ?? value
                        let delta = Double(event.translation.width / width) * (range.upperBound - range.lowerBound)
                        commit(base + delta)
                    }
                    .onEnded { _ in
                        dragging = false
                        dragStartValue = nil
                    }
            )
        }
        .frame(height: trackHeight)
        .frame(minHeight: 44)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(formattedValue))
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            switch direction {
            case .increment: commit(value + step)
            case .decrement: commit(value - step)
            @unknown default: break
            }
        }
    }
}

private struct QuickSettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(shape)
        .modifier(QuickSettingsLiquidGlass(shape: shape, active: false, interactive: false))
        .contentShape(shape)
    }
}

private struct QuickSettingsDivider: View {
    var inset: CGFloat = 58

    var body: some View {
        Rectangle()
            .fill(.white.opacity(0.11))
            .frame(height: 0.5)
            .padding(.leading, inset)
            .accessibilityHidden(true)
    }
}

private struct QuickSettingsRowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? .white.opacity(0.10) : .clear)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : MusicProductMotion.feedback, value: configuration.isPressed)
    }
}

private struct QuickSettingsTileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .animation(reduceMotion ? nil : MusicProductMotion.feedback, value: configuration.isPressed)
    }
}

private struct QuickSettingsIconTile: View {
    let symbol: String
    let accent: Color
    var selected = false
    var unselectedFill: Color? = nil
    var size: CGFloat = 30
    var cornerRadius: CGFloat = 9

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(selected ? .white.opacity(0.94) : (unselectedFill ?? .white.opacity(0.14)))
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(selected ? accent : .white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct QuickSettingsCardRow: View {
    let title: LocalizedStringKey
    let symbol: String
    var accent: Color = MusicProductStyle.accent
    var indicator: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            QuickSettingsIconTile(symbol: symbol, accent: accent)

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let indicator {
                Image(systemName: indicator)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct QuickSettingsCardPickerRow: ViewModifier {
    let title: LocalizedStringKey
    let symbol: String
    let accent: Color
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        HStack(spacing: 12) {
            QuickSettingsIconTile(symbol: symbol, accent: accent)

            layout {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                content.labelsHidden()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 50)
    }
}

private struct QuickSettingsGlassGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 14) {
                content
            }
        } else {
            content
        }
    }
}

private struct QuickSettingsLiquidGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var active = false
    var interactive = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        Group {
            if reduceTransparency {
                content
                    .background(active ? Color.white : Color(uiColor: .secondarySystemBackground), in: shape)
                    .overlay {
                        shape.strokeBorder(
                            active ? .white.opacity(0.6) : .white.opacity(contrast == .increased ? 0.45 : 0.16),
                            lineWidth: contrast == .increased ? 1 : 0.75
                        )
                    }
            } else if #available(iOS 26.0, *) {
                if active {
                    content
                        .background(Color.white.opacity(0.88), in: shape)
                        .glassEffect(.regular.tint(.white.opacity(0.85)).interactive(interactive && !reduceMotion), in: shape)
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                } else {
                    content
                        .glassEffect(.regular.interactive(interactive && !reduceMotion), in: shape)
                        .overlay {
                            if contrast == .increased {
                                shape.strokeBorder(.white.opacity(0.55), lineWidth: 1)
                            }
                        }
                }
            } else {
                content
                    .background(active ? AnyShapeStyle(Color.white.opacity(0.92)) : AnyShapeStyle(.ultraThinMaterial), in: shape)
                    .overlay {
                        shape.strokeBorder(
                            active ? .white.opacity(0.45) : .white.opacity(contrast == .increased ? 0.5 : 0.18),
                            lineWidth: contrast == .increased ? 1 : 0.75
                        )
                    }
                    .shadow(color: active ? .black.opacity(0.18) : .clear, radius: 8, y: 3)
            }
        }
    }
}

private struct QuickSettingsSDR: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.allowedDynamicRange(.standard) }
        else { content }
    }
}
