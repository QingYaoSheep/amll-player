import SwiftUI

struct LyricsAppearanceView: View {
    private func backgroundColorBinding(_ key: WritableKeyPath<LyricsRenderConfiguration, LyricsRenderConfiguration.BackgroundColor?>) -> Binding<Color> {
        Binding(get: { (preferences.configuration[keyPath: key] ?? .sourceDefault).swiftUIColor }, set: { color in
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return }
            preferences.configuration[keyPath: key] = .init(red: Double(red), green: Double(green), blue: Double(blue))
        })
    }

    @Bindable var preferences: LyricsRenderPreferences
    var coordinator: LyricsCoordinator? = nil
    let model: AppModel
    @State private var confirmReset = false
    @State private var confirmClearArtwork = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func adjustment(_ title: LocalizedStringKey, key: WritableKeyPath<LyricsRenderConfiguration, Double?>,
                            fallback: Double, range: ClosedRange<Double>, step: Double = 1) -> some View {
        let binding = Binding(get: { preferences.configuration[keyPath: key] ?? fallback },
                              set: { preferences.configuration[keyPath: key] = $0 })
        return SettingsSliderRow(
            title,
            valueText: String(format: "%.2g", binding.wrappedValue),
            value: binding,
            in: range,
            step: step
        )
    }

    var body: some View {
        SettingsPage {
            SettingsSection("render.displayMode") {
                SettingsGroup {
                    Picker("render.displayMode", selection: Binding(
                        get: { preferences.configuration.fullScreenLyrics == true },
                        set: { preferences.configuration.fullScreenLyrics = $0 }
                    ).hapticSelection()) {
                        Text("render.displayMode.scrolling").tag(false)
                        Text("render.displayMode.fullScreen").tag(true)
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("lyricsDisplayMode")
                    .settingsPickerRow("render.displayMode", icon: "text.viewfinder", iconColor: MusicProductStyle.accent)
                }
            }

            SettingsSection("render.typography") {
                SettingsGroup {
                    Toggle("render.bold", isOn: $preferences.configuration.bold.hapticSelection())
                }
            }

            SettingsSection("render.motion") {
                SettingsGroup {
                    Toggle("render.blurInactive", isOn: $preferences.configuration.blurInactive.hapticSelection())
                    SettingsDivider(inset: 16)
                    Toggle("render.emphasizeWords", isOn: $preferences.configuration.emphasizeWords.hapticSelection())
                    SettingsDivider(inset: 16)
                    Toggle("render.spring", isOn: $preferences.configuration.enableSpring.hapticSelection())
                    SettingsDivider(inset: 16)
                    Toggle("render.scale", isOn: $preferences.configuration.enableScale.hapticSelection())
                    SettingsDivider(inset: 16)
                    NavigationLink {
                        LyricsAnimationSettingsView(preferences: preferences)
                            .toolbar(.visible, for: .navigationBar)
                    } label: {
                        SettingsRowLabel(
                            title: "精细动画调整",
                            icon: "waveform.path",
                            iconColor: MusicProductStyle.accent,
                            navigates: true
                        )
                    }
                    .buttonStyle(SettingsRowButtonStyle())
                    .accessibilityIdentifier("lyricsAnimationSettings")
                }
            }

            SettingsSection("render.background") {
                SettingsGroup {
                    Picker("背景模式", selection: Binding(
                        get: { preferences.configuration.backgroundMode ?? .mesh },
                        set: { preferences.configuration.backgroundMode = $0 }
                    )) {
                        Text("Mesh 网格").tag(LyricsRenderConfiguration.BackgroundMode.mesh)
                        Text("Mesh网格（取色模式2）").tag(LyricsRenderConfiguration.BackgroundMode.meshColorMode2)
                        Text("Pixi 流动封面").tag(LyricsRenderConfiguration.BackgroundMode.pixi)
                        Text("原版 Apple Music 背景").tag(LyricsRenderConfiguration.BackgroundMode.appleMusicNative)
                        Text("Apple Music 背景（复刻）").tag(LyricsRenderConfiguration.BackgroundMode.flowing)
                        Text("纯色").tag(LyricsRenderConfiguration.BackgroundMode.solid)
                        Text("双色渐变").tag(LyricsRenderConfiguration.BackgroundMode.gradient)
                    }
                    .settingsPickerRow("背景模式", icon: "paintbrush", iconColor: MusicProductStyle.accent)

                    if preferences.configuration.backgroundMode?.isAppleBackdrop != true {
                        SettingsDivider(inset: 16)
                        adjustment("appearance.dimming", key: \.backgroundDimming, fallback: 0.16, range: 0 ... 0.8, step: 0.04)
                    }

                    if (preferences.configuration.backgroundMode ?? .mesh).isMesh {
                        SettingsDivider(inset: 16)
                        SettingsSliderRow(
                            "render.backgroundBlur",
                            valueText: String(format: "%.0f pt", preferences.configuration.backgroundBlur),
                            value: $preferences.configuration.backgroundBlur,
                            in: 0 ... 80,
                            step: 5
                        )
                    } else if preferences.configuration.backgroundMode == .appleMusicNative {
                        SettingsDivider(inset: 16)
                        Toggle("跟随音乐律动", isOn: $preferences.configuration.nativeAppleBackdrop.audioReactive.hapticSelection())
                    } else if preferences.configuration.backgroundMode == .flowing {
                        SettingsDivider(inset: 16)
                        NavigationLink {
                            AppleBackgroundSettings(model: model)
                                .toolbar(.visible, for: .navigationBar)
                        } label: {
                            SettingsRowLabel(title: "调节 Apple Music 背景（复刻）", icon: "slider.horizontal.3",
                                             iconColor: MusicProductStyle.accent, navigates: true)
                        }
                        .buttonStyle(SettingsRowButtonStyle())
                    } else if preferences.configuration.backgroundMode != .pixi {
                        SettingsDivider(inset: 16)
                        ColorPicker("背景颜色", selection: backgroundColorBinding(\.backgroundColor), supportsOpacity: false)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .frame(minHeight: 48)
                        if preferences.configuration.backgroundMode == .gradient {
                            SettingsDivider(inset: 16)
                            ColorPicker("底部颜色", selection: backgroundColorBinding(\.backgroundGradientEnd), supportsOpacity: false)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .frame(minHeight: 48)
                        }
                    }
                }
            }

            SettingsSection("高级视觉") {
                SettingsGroup {
                    SettingsDisclosureRow(title: "歌词内容遮罩", icon: "eye.slash", iconColor: MusicProductStyle.accent) {
                        Picker("标记词显示", selection: Binding(
                            get: { preferences.configuration.obsceneWordMask?.mode ?? .disabled },
                            set: { mode in
                                var value = preferences.configuration.obsceneWordMask ?? .init()
                                value.mode = mode
                                preferences.configuration.obsceneWordMask = value
                            }
                        )) {
                            Text("原文").tag(AMLLObsceneWordMask.Mode.disabled)
                            Text("保留首尾").tag(AMLLObsceneWordMask.Mode.partial)
                            Text("全部遮罩").tag(AMLLObsceneWordMask.Mode.full)
                        }
                        .settingsPickerRow("标记词显示")
                    }

                    SettingsDivider()

                    SettingsDisclosureRow(title: "歌词高光", icon: "sun.max.fill", iconColor: MusicProductStyle.accent) {
                        Toggle("当前句 HDR 高光", isOn: Binding(
                            get: { preferences.configuration.hdr?.enabled ?? false },
                            set: { preferences.configuration.hdr = .init(enabled: $0) }
                        ).hapticSelection())
                        SettingsDivider(inset: 16)
                        LyricsHDRStatusView()
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                    }

                    SettingsDivider()

                    SettingsDisclosureRow(title: "动态专辑封面", icon: "sparkles.rectangle.stack", iconColor: MusicProductStyle.accent) {
                        Toggle("启用动态封面", isOn: Binding(
                            get: { preferences.configuration.animatedArtwork?.enabled ?? false },
                            set: { value in
                                var settings = preferences.configuration.animatedArtwork ?? .init()
                                settings.enabled = value
                                preferences.configuration.animatedArtwork = settings
                                model.netEasePlayback.refreshLockScreenAnimatedArtwork()
                            }
                        ).hapticSelection())
                        SettingsDivider(inset: 16)
                        Toggle("允许蜂窝网络加载", isOn: Binding(
                            get: { preferences.configuration.animatedArtwork?.allowCellular ?? false },
                            set: { value in
                                var settings = preferences.configuration.animatedArtwork ?? .init()
                                settings.allowCellular = value
                                preferences.configuration.animatedArtwork = settings
                                model.netEasePlayback.refreshLockScreenAnimatedArtwork()
                            }
                        ).hapticSelection())
                        SettingsDivider(inset: 16)
                        Picker("封面布局", selection: Binding(
                            get: { preferences.configuration.animatedArtwork?.presentation ?? .square },
                            set: { value in
                                var settings = preferences.configuration.animatedArtwork ?? .init()
                                settings.presentation = value
                                preferences.configuration.animatedArtwork = settings
                            }
                        )) {
                            Text("方形封面").tag(AnimatedArtworkConfiguration.Presentation.square)
                            Text("竖屏沉浸封面").tag(AnimatedArtworkConfiguration.Presentation.immersive)
                        }
                        .settingsPickerRow("封面布局")
                        SettingsDivider()
                        SettingsTextButton(title: "清理动态封面缓存", icon: "trash", role: .destructive, inGroup: true) {
                            confirmClearArtwork = true
                        }
                    }
                }
            }

            SettingsTextButton(title: "render.reset", icon: "arrow.counterclockwise", role: .destructive) {
                confirmReset = true
            }
        }
        .animation(reduceMotion ? nil : SettingsMotion.change, value: preferences.configuration.backgroundMode)
        .navigationTitle("render.settings")
        .navigationBarTitleDisplayMode(.inline)
        .lyricsQuickSettingsDestination("render.settings")
        .confirmationDialog("清理动态封面缓存？", isPresented: $confirmClearArtwork, titleVisibility: .visible) {
            Button("清理缓存", role: .destructive) {
                ArtworkMediaCache.shared.clear()
                model.netEasePlayback.refreshLockScreenAnimatedArtwork()
            }
        }
        .confirmationDialog("appearance.resetHelp", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("render.reset", role: .destructive) { preferences.restoreAMLLDefaults() }
        }
    }
}
