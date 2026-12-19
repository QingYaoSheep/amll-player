import SwiftUI

struct AppleBackgroundSettings: View {
    let model: AppModel
    var embedded = false
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var full = false
    @State private var status = "仅流动"
    @State private var visible = false

    private var values: Binding<AppleMusicBackgroundConfiguration> {
        Binding(get: { model.renderPreferences.configuration.appleBackdrop },
                set: { model.renderPreferences.configuration.appleBackdrop = $0 })
    }

    private func preview(expanded: Bool) -> some View {
        let config = model.renderPreferences.configuration
        let artwork = model.playbackSnapshot?.item?.artworkURL
        return ZStack {
            AppleMusicBackground(url: artwork, active: scene == .active && (expanded || (visible && !full)),
                settings: values.wrappedValue, lyrics: config.showLyrics,
                playing: model.playbackSnapshot?.isPlaying == true,
                netEase: model.selectedMusicService == .netease,
                status: { status = $0 })
            if artwork == nil {
                Label("暂无封面",systemImage: "music.note").foregroundStyle(.white)
            }
            if !expanded {
                HStack {
                    Label(opaque ? "静态背景" : status, systemImage: "waveform")
                        .font(.caption.bold()).padding(.horizontal,12).padding(.vertical,8)
                        .background(.black.opacity(0.32),in: Capsule())
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .padding(10).background(.black.opacity(0.32),in: Circle())
                }
                .foregroundStyle(.white)
                .padding(14)
                .frame(maxHeight: .infinity,alignment: .bottom)
            }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 12) {
                Button {
                    AppHaptics.shared.play(.controlTap)
                    full = true
                } label: {
                    preview(expanded: false)
                        .frame(height: min(220,max(78,geometry.size.height*0.26)))
                        .clipShape(RoundedRectangle(cornerRadius: 30,style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("全屏预览背景")
                .padding(.horizontal,16)
                ScrollView {
                    VStack(spacing: 24) {
                        SettingsGroup {
                            Toggle("启用微调后版本", isOn: values.usesRefinedColors.hapticSelection())
                                .padding(.horizontal, 18).padding(.vertical, 12)
                                .accessibilityIdentifier("appleBackgroundRefined")
                        }
                        SettingsSection("背景流动") {
                            SettingsGroup {
                                slider("旋转速度",\.rotation,0...3)
                                slider("网格流动速度",\.flow,0...3)
                                slider("液态扭曲强度",\.distortion,0...1.5)
                            }
                        }
                        SettingsSection("色彩与模糊") {
                            SettingsGroup {
                                slider("背景亮度",\.brightness,0...2)
                                slider("模糊程度",\.blur,0...2)
                                slider("饱和度",\.saturation,0...2)
                                slider("对比度",\.contrast,0.5...1.5)
                            }
                        }
                        SettingsSection("音乐律动") {
                            SettingsGroup {
                                Toggle("跟随音乐律动",isOn: values.enabled.hapticSelection())
                                    .padding(.horizontal,18).padding(.vertical,12)
                                slider("律动强度",\.strength,0...1,rhythm: true)
                                slider("低频响应",\.low,0...2,rhythm: true)
                                slider("中频响应",\.mid,0...2,rhythm: true)
                                slider("高频响应",\.high,0...2,rhythm: true)
                            }
                        }
                        SettingsSection("柔和呼吸") {
                            SettingsGroup {
                                slider("呼吸周期",\.period,2...10,step: 0.5,rhythm: true)
                                slider("呼吸幅度",\.amplitude,0...0.1,step: 0.005,rhythm: true)
                            }
                        }
                        SettingsSection("封面切换") {
                            SettingsGroup { slider("切换速度",\.transition,0.25...3) }
                        }
                        SettingsTextButton(title: "恢复原版参数",icon: "arrow.counterclockwise",
                                           iconColor: MusicProductStyle.accent, inGroup: false) {
                            values.wrappedValue = .init()
                            AppHaptics.shared.play(.success)
                        }
                    }
                    .padding(16).padding(.bottom,32)
                }
            }
            .frame(maxWidth: 740).frame(maxWidth: .infinity)
        }
        .background(embedded ? Color.clear : Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Apple Music 背景（复刻）")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .fullScreenCover(isPresented: $full) {
            ZStack(alignment: .topTrailing) {
                preview(expanded: true).ignoresSafeArea()
                Button { full = false } label: {
                    Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                        .frame(width: 46,height: 46).background(.black.opacity(0.4),in: Circle())
                }
                .padding(18).accessibilityLabel("关闭预览")
            }
        }
    }

    private func slider(_ title: LocalizedStringKey, _ key: WritableKeyPath<AppleMusicBackgroundConfiguration,Double>,
                        _ range: ClosedRange<Double>, step: Double = 0.05, rhythm: Bool = false) -> some View {
        let binding = values[dynamicMember: key]
        let x = binding.wrappedValue
        let value = key == \.period ? String(format: "%.1f 秒",x)
            : String(format: key == \.amplitude ? "%.1f%%" : "%.0f%%",x*100)
        let disabled = rhythm && !values.wrappedValue.enabled
        func reset() {
            binding.wrappedValue = AppleMusicBackgroundConfiguration()[keyPath: key]
            AppHaptics.shared.play(.selection)
        }
        return SettingsSliderRow(title,valueText: value,value: binding,in: range,step: step,disabled: disabled)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12),value: value)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture(count: 2).onEnded { reset() })
            .accessibilityAction(named: "恢复默认值") { reset() }
            .disabled(disabled)
    }
}
