import SwiftUI

/// Both ordinary iPad pages use the same control surface and keep their own
/// lyric view mounted while the window changes size or lyrics are hidden.
struct TabletLyricsPlayer<Cover: View, Canvas: View>: View {
    let model: AppModel
    let snapshot: PlaybackSnapshot
    let item: PlaybackItem
    let layout: TabletLyricsLayout
    let size: CGSize
    let topInset: CGFloat
    let bottomInset: CGFloat
    let configuration: LyricsRenderConfiguration
    let showsLyrics: Bool
    let quickSettings: LyricsQuickSettingsPresentation
    let onDevices: () -> Void
    let onSearch: () -> Void
    var immersivePortraitLayout: ImmersiveLyricsLayout? = nil
    @ViewBuilder var cover: () -> Cover
    @ViewBuilder var canvas: (LyricsRenderConfiguration) -> Canvas
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize

    private var showsPortraitImmersiveContent: Bool {
        layout.isPortraitImmersive && showsLyrics && immersivePortraitLayout != nil
    }

    private var dualImmersiveAppearance: ImmersiveLyricsHeaderAppearance {
        ImmersiveLyricsHeaderAppearance.resolve(
            overlaysArtwork: layout.isDualImmersive,
            hdrEnabled: configuration.hdr?.enabled == true,
            reduceTransparency: reduceTransparency
        )
    }

    private var controlsVisible: Bool {
        configuration.showControls
            && (layout.mode != .mini || !configuration.showLyrics)
            && !showsPortraitImmersiveContent
    }

    private var usesNativePadMetrics: Bool {
        layout.pageKind == .regular || layout.pageKind == .regularExtended
    }

    private var showsFloatingLyricActions: Bool {
        layout.mode == .wide || layout.pageKind == .regular
            || (layout.mode == .narrow && size.width - layout.lyrics.maxX >= 56)
    }

    var body: some View {
        let activeLyricsRect = showsPortraitImmersiveContent ? immersivePortraitLayout!.lyrics : layout.lyrics
        let activeRenderConfiguration: LyricsRenderConfiguration = {
            if showsPortraitImmersiveContent, let portraitLayout = immersivePortraitLayout {
                return portraitLayout.lyricConfiguration(configuration, page: size)
            }
            return layout.typography.configuration(configuration, in: layout.lyrics.size)
        }()
        let floatingTop = showsPortraitImmersiveContent
            ? max(topInset + 12, layout.grabber.maxY + 12)
            : layout.floatingActionsTop

        ZStack(alignment: .topLeading) {
            LyricsPageViewport(rect: activeLyricsRect, reduceMotion: reduceMotion) {
                canvas(activeRenderConfiguration)
            }
            .opacity(showsLyrics ? 1 : 0)
            .allowsHitTesting(configuration.showLyrics)
            .accessibilityHidden(!configuration.showLyrics)

            if !layout.isDualImmersive && !showsPortraitImmersiveContent {
                place(layout.cover, alignment: .center, content: cover)
                    .accessibilityHidden(true)
            }

            if showsPortraitImmersiveContent, let portraitLayout = immersivePortraitLayout {
                ImmersiveLyricsHeader(
                    model: model,
                    snapshot: snapshot,
                    item: item,
                    presentation: quickSettings,
                    additive: portraitLayout.overlaysArtwork
                )
                .environment(\.lyricsPageControlsEnabled, configuration.showLyrics)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: ImmersiveInformationHeightKey.self, value: proxy.size.height)
                    }
                }
                .frame(width: portraitLayout.information.width, height: portraitLayout.information.height, alignment: .topLeading)
                .offset(x: portraitLayout.information.minX, y: portraitLayout.information.minY)
                .animation(reduceMotion ? nil : LyricsPageMotion.geometry, value: portraitLayout.information)
            }

            Group {
                if !showsPortraitImmersiveContent {
                    place(layout.metadata, alignment: .leading) { metadata }
                        .opacity(layout.mode != .mini || !showsLyrics ? 1 : 0)
                        .environment(\.lyricsPageControlsEnabled, layout.mode != .mini || !configuration.showLyrics)
                        .allowsHitTesting(layout.mode != .mini || !configuration.showLyrics)
                        .accessibilityHidden(layout.mode == .mini && configuration.showLyrics)
                }

                place(layout.progress, alignment: .top) {
                    LyricsProgressControl(model: model, snapshot: snapshot, tabletTrackThickness: layout.progressTrackThickness)
                        .offset(y: usesNativePadMetrics ? -8.5 : (layout.progress.height - 44) / 2)
                }
                .environment(\.lyricsPageControlsEnabled, controlsVisible)
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(controlsVisible)
                .accessibilityHidden(!controlsVisible)

                transport.opacity(controlsVisible ? 1 : 0)
                    .allowsHitTesting(controlsVisible).accessibilityHidden(!controlsVisible)

                if let volume = layout.volume, controlsVisible, configuration.showVolume {
                    volumeControl(at: volume)
                }
            }
            .animation(reduceMotion ? nil : LyricsPageMotion.content, value: controlsVisible)

            if showsFloatingLyricActions {
                floatingLyricActions(top: floatingTop)
            }

            bottomBar
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(reduceMotion ? nil : LyricsPageMotion.geometry, value: configuration.showLyrics)
        .animation(reduceMotion ? nil : LyricsPageMotion.content, value: showsLyrics)
    }

    private func foregroundInk(opacity: Double) -> Color {
        let appearance = dualImmersiveAppearance
        if #available(iOS 26.0, *), appearance.usesHDR {
            let brightness = appearance.hdrBrightness
            return Color(.sRGBLinear, red: brightness, green: brightness, blue: brightness, opacity: opacity)
                .headroom(brightness)
        }
        return Color.white.opacity(opacity)
    }

    private var metadata: some View {
        let appearance = dualImmersiveAppearance
        let primaryColor = foregroundInk(opacity: 1)
        let secondaryColor = foregroundInk(opacity: 0.72)
        let tertiaryColor = foregroundInk(opacity: 0.62)
        let actionColor = foregroundInk(opacity: 0.92)
        return HStack(alignment: .center, spacing: 4) {
            LyricsTrackTransition(item: item) { displayed in
                VStack(alignment: .leading, spacing: 2) {
                    if configuration.showTitle, typeSize.isAccessibilitySize {
                        Text(displayed.title).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(primaryColor)
                    } else if configuration.showTitle {
                        AMLLMetadataText(text: displayed.title, size: max(15, 22 * layout.scale), bold: true, enabled: configuration.marquee)
                            .foregroundStyle(primaryColor)
                    }
                    if configuration.showArtist, typeSize.isAccessibilitySize {
                        Text(displayed.artistLine).font(.subheadline).lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(secondaryColor)
                    } else if configuration.showArtist {
                        AMLLMetadataText(text: displayed.artistLine, size: max(13, 19 * layout.scale), enabled: configuration.marquee)
                            .foregroundStyle(secondaryColor)
                    }
                    if configuration.showAlbum, let album = displayed.albumTitle, !typeSize.isAccessibilitySize {
                        Text(album).font(.caption).foregroundStyle(tertiaryColor).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }

            if layout.mode != .mini {
                HStack(spacing: 4) {
                    if model.selectedMusicService == .appleMusic {
                        AppleMusicCurrentFavorite(model: model)
                            .foregroundStyle(actionColor)
                            .frame(minWidth: 44, minHeight: 44)
                    } else if model.selectedMusicService == .netease {
                        NetEaseCurrentFavorite(model: model)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(actionColor)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    LyricsQuickSettingsButton(presentation: quickSettings, systemImage: "ellipsis")
                        .foregroundStyle(actionColor)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("tabletLyricsSettings")
                }
                .buttonStyle(.plain)
                .padding(.trailing, -6)
            }
        }
        .padding(.leading, layout.pageKind == .regular && showsLyrics ? 14 : 0)
        .blendMode(appearance.usesPlusLighter ? .plusLighter : .normal)
    }

    @ViewBuilder private var transport: some View {
        if usesNativePadMetrics {
            let playSide = max(44, layout.play.width)
            let glyph: CGFloat = typeSize.isAccessibilitySize ? 32 : 26
            let fitsOuter = model.selectedMusicService != .spotify
                && layout.shuffle != nil && layout.repeatButton != nil
                && layout.progress.width >= (layout.repeatButton!.maxX - layout.shuffle!.minX)
            ZStack(alignment: .topLeading) {
                placeAtCenter(layout.previous.midX, layout.previous.midY, size: playSide) {
                    transportButton("player.previous", image: "backward.fill", side: playSide, glyph: glyph,
                                    available: snapshot.restrictions.canSkipPrevious) {
                        await model.skipPrevious()
                    }
                }
                placeAtCenter(layout.play.midX, layout.play.midY, size: playSide) {
                    transportButton(snapshot.isPlaying ? "player.pause" : "player.play",
                                    image: snapshot.isPlaying ? "pause.fill" : "play.fill",
                                    side: playSide, glyph: glyph,
                                    available: snapshot.isPlaying ? snapshot.restrictions.canPause : snapshot.restrictions.canResume) {
                        await model.togglePlayPause()
                    }
                }
                placeAtCenter(layout.next.midX, layout.next.midY, size: playSide) {
                    transportButton("player.next", image: "forward.fill", side: playSide, glyph: glyph,
                                    available: snapshot.restrictions.canSkipNext) {
                        await model.skipNext()
                    }
                }
                if model.selectedMusicService != .spotify, let shuffleRect = layout.shuffle, let repeatRect = layout.repeatButton {
                    let minX = max(8, layout.progress.minX + 16)
                    let maxX = min(size.width - 8, layout.progress.maxX - 16)
                    let shuffleX = fitsOuter ? shuffleRect.midX : max(minX, layout.previous.midX - 58)
                    let repeatX = fitsOuter ? repeatRect.midX : min(maxX, layout.next.midX + 58)
                    if shuffleX + 22 <= layout.previous.minX + 8 && repeatX - 22 >= layout.next.maxX - 8 {
                        placeAtCenter(shuffleX, shuffleRect.midY, size: 44) {
                            shuffleButton
                        }
                        placeAtCenter(repeatX, repeatRect.midY, size: 44) {
                            repeatMenuButton
                        }
                    }
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        } else {
            let side = min(layout.buttonSize, max(44, (layout.transportWidth - 8) / 3))
            let step = max(side, min(layout.transportSpacing, (layout.transportWidth - side) / 2))
            let outerOffset = min(layout.transportWidth / 2 - 22, max(step + side / 2 + 24, step * 1.72))
            ZStack {
                transportButton("player.previous", image: "backward.fill", side: side, glyph: max(18, min(side * 0.68, layout.glyphSize)),
                                available: snapshot.restrictions.canSkipPrevious) {
                    await model.skipPrevious()
                }.offset(x: -step)
                transportButton(snapshot.isPlaying ? "player.pause" : "player.play",
                                image: snapshot.isPlaying ? "pause.fill" : "play.fill",
                                side: side, glyph: max(18, min(side * 0.68, layout.glyphSize)),
                                available: snapshot.isPlaying ? snapshot.restrictions.canPause : snapshot.restrictions.canResume) {
                    await model.togglePlayPause()
                }
                transportButton("player.next", image: "forward.fill", side: side, glyph: max(18, min(side * 0.68, layout.glyphSize)),
                                available: snapshot.restrictions.canSkipNext) {
                    await model.skipNext()
                }.offset(x: step)
                if model.selectedMusicService != .spotify, layout.mode != .narrow, layout.transportWidth >= 2 * step + side + 96 {
                    shuffleButton.offset(x: -outerOffset)
                    repeatMenuButton.offset(x: outerOffset)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .frame(width: layout.transportWidth, height: side)
            .offset(x: layout.transportCenter.x - layout.transportWidth / 2, y: layout.transportCenter.y - side / 2)
        }
    }

    private var shuffleButton: some View {
        Button {
            Task { await model.setShuffle(!snapshot.shuffleEnabled) }
        } label: {
            Label("quickSettings.shuffle", systemImage: "shuffle")
                .font(.system(size: 17, weight: .semibold))
                .modifier(TabletLyricsActionTarget())
        }
        .foregroundStyle(snapshot.shuffleEnabled ? .white : .white.opacity(0.55))
        .accessibilityAddTraits(snapshot.shuffleEnabled ? .isSelected : [])
        .disabled(queueModeDisabled)
    }

    private var repeatMenuButton: some View {
        Menu {
            ForEach(MusicRepeatMode.allCases, id: \.self) { mode in
                Button {
                    Task { await model.setRepeat(mode) }
                } label: {
                    if mode == snapshot.repeatMode { Label(mode.title, systemImage: "checkmark") }
                    else { Text(mode.title) }
                }
            }
        } label: {
            Label("quickSettings.repeat", systemImage: snapshot.repeatMode == .one ? "repeat.1" : "repeat")
                .font(.system(size: 17, weight: .semibold))
                .modifier(TabletLyricsActionTarget())
        }
        .foregroundStyle(snapshot.repeatMode == .off ? .white.opacity(0.55) : .white)
        .accessibilityValue(snapshot.repeatMode.title)
        .disabled(queueModeDisabled)
    }

    private func transportButton(_ label: LocalizedStringKey, image: String, side: CGFloat, glyph: CGFloat, available: Bool,
                                 action: @escaping @MainActor () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Label(label, systemImage: image)
                .font(.system(size: glyph, weight: .semibold))
                .modifier(PlayPauseSymbolTransition())
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .buttonStyle(MusicContentButtonStyle())
        .disabled(!available || model.isPerformingAction)
    }

    private var queueModeDisabled: Bool {
        model.isPerformingAction || (model.selectedMusicService == .netease && !model.netEasePlayback.canEditPersonalQueue)
    }

    @ViewBuilder private var bottomBar: some View {
        if layout.mode == .mini {
            let barY = max(0, size.height - bottomInset - 48)
            let leftColumn = size.width / 2
            let actionWidth = min(leftColumn, 248)
            HStack(spacing: 4) {
                lyricsToggleButton
                Button(action: onDevices) {
                    Label("player.devices", systemImage: "airplayaudio").modifier(TabletLyricsActionTarget())
                }
                .accessibilityIdentifier("tabletLyricsDevices")
                Button(action: onSearch) {
                    Label("lyrics.find", systemImage: "magnifyingglass").modifier(TabletLyricsActionTarget())
                }
                .accessibilityIdentifier("tabletLyricsSearch")
                LyricsQuickSettingsButton(presentation: quickSettings, systemImage: "ellipsis")
                    .modifier(TabletLyricsActionTarget())
                    .accessibilityIdentifier("tabletLyricsSettings")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: actionWidth, height: 44)
            .offset(x: leftColumn / 2 - actionWidth / 2, y: barY)
            .zIndex(1)
        } else {
            ZStack(alignment: .topLeading) {
                placeAtCenter(layout.route.midX, layout.route.midY, size: 44) {
                    Button(action: onDevices) {
                        Label("player.devices", systemImage: "airplayaudio")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                            .frame(width: 38, height: 38)
                            .modifier(TabletLyricsActionTarget())
                    }
                    .accessibilityIdentifier("tabletLyricsDevices")
                }

                placeAtCenter(layout.lyricsButton.midX, layout.lyricsButton.midY, size: 44) {
                    lyricsToggleButton
                }

                if model.selectedMusicService != .spotify {
                    placeAtCenter(layout.queueButton.midX, layout.queueButton.midY, size: 44) {
                        Button { quickSettings.openQueue(reduceMotion: reduceMotion) } label: {
                            Label("quickSettings.queue", systemImage: "list.bullet")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.82))
                                .frame(width: 38, height: 38)
                                .modifier(TabletLyricsActionTarget())
                        }
                        .accessibilityIdentifier("tabletLyricsQueue")
                    }
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .zIndex(1)
        }
    }

    private var lyricsToggleButton: some View {
        Button {
            model.renderPreferences.configuration.showLyrics.toggle()
        } label: {
            Label(configuration.showLyrics ? "render.hideLyrics" : "render.showLyrics",
                  systemImage: configuration.showLyrics ? "quote.bubble.fill" : "quote.bubble")
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(configuration.showLyrics ? Color.black.opacity(0.84) : .white.opacity(0.78))
                .frame(width: 38, height: 38)
                .background(
                    Circle()
                        .fill(configuration.showLyrics ? Color.white.opacity(0.88) : Color.clear)
                )
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tabletLyricsToggle")
    }

    private func floatingLyricActions(top: CGFloat) -> some View {
        let auxActive = configuration.translation || configuration.romanization
        return VStack(spacing: 8) {
            Button(action: onSearch) {
                Label("lyrics.find", systemImage: "magnifyingglass")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 36, height: 36)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(0.18))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                    )
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tabletLyricsSearch")

            Menu {
                Button {
                    model.renderPreferences.configuration.translation.toggle()
                } label: {
                    if configuration.translation {
                        Label("render.translation", systemImage: "checkmark")
                    } else {
                        Text("render.translation")
                    }
                }
                Button {
                    model.renderPreferences.configuration.romanization.toggle()
                } label: {
                    if configuration.romanization {
                        Label("render.romanization", systemImage: "checkmark")
                    } else {
                        Text("render.romanization")
                    }
                }
                Button {
                    model.renderPreferences.configuration.romanizationFirst.toggle()
                } label: {
                    if configuration.romanizationFirst {
                        Label("render.romanizationFirst", systemImage: "checkmark")
                    } else {
                        Text("render.romanizationFirst")
                    }
                }
            } label: {
                Label("render.translation", systemImage: auxActive ? "character.bubble.fill" : "character.bubble")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(auxActive ? Color.black.opacity(0.84) : .white.opacity(0.92))
                    .frame(width: 36, height: 36)
                    .background(
                        Circle()
                            .fill(auxActive ? Color.white.opacity(0.88) : Color.white.opacity(0.18))
                            .overlay(
                                Circle().strokeBorder(Color.white.opacity(auxActive ? 0 : 0.16), lineWidth: 0.5)
                            )
                    )
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tabletLyricsTranslationMenu")
        }
        .opacity(showsLyrics ? 1 : 0)
        .allowsHitTesting(configuration.showLyrics)
        .accessibilityHidden(!configuration.showLyrics)
        .offset(x: max(0, size.width - layout.floatingActionsTrailing - 44), y: top)
        .zIndex(1)
    }

    @ViewBuilder private func volumeControl(at track: CGRect) -> some View {
        let device = snapshot.device
        if model.selectedMusicService != .spotify || (device?.supportsVolume == true && device?.volumePercent != nil) {
            place(track, alignment: .center) {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 16)
                        .accessibilityHidden(true)
                    if model.selectedMusicService == .spotify, let device, let volume = device.volumePercent {
                        LyricsVolumeControl(model: model, device: device, volume: volume,
                                            tabletTrackThickness: layout.progressTrackThickness, showsIcons: false)
                    } else {
                        LyricsSystemVolumeControl(tabletTrackThickness: layout.progressTrackThickness)
                    }
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 20)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func place<V: View>(_ rect: CGRect, alignment: Alignment, @ViewBuilder content: () -> V) -> some View {
        content().frame(width: rect.width, height: rect.height, alignment: alignment)
            .offset(x: rect.minX, y: rect.minY)
    }

    private func placeAtCenter<V: View>(_ x: CGFloat, _ y: CGFloat, size: CGFloat, @ViewBuilder content: () -> V) -> some View {
        content().frame(width: size, height: size, alignment: .center)
            .offset(x: x - size / 2, y: y - size / 2)
    }
}

struct TabletLyricsActionTarget: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }
}
