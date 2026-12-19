import SwiftUI

struct MusicHomeFMCard: View {
    @Bindable var model: AppModel
    let width: CGFloat
    let openPlayer: () -> Void
    @State private var failure: String?
    @State private var pulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let posterHeight = MusicHomeLayout.featuredHeight(for: width)
        Button {
            AppHaptics.shared.play(.controlTap)
            if model.netEasePlayback.isPersonalFM, model.playbackSnapshot?.isPlaying == true { openPlayer(); return }
            let context = model.catalog.identity
            Task {
                do {
                    try await model.netEasePlayback.startPersonalFM()
                    if model.selectedMusicService == .netease, context == model.catalog.identity { openPlayer() }
                } catch is CancellationError {} catch { failure = error.localizedDescription }
            }
        } label: {
            ZStack(alignment: .bottomLeading) {
                // Dynamic aurora MeshGradient backdrop.
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        SIMD2(0, 0), SIMD2(0.5, 0), SIMD2(1, 0),
                        SIMD2(0, 0.48), SIMD2(0.56, 0.42), SIMD2(1, 0.52),
                        SIMD2(0, 1), SIMD2(0.5, 1), SIMD2(1, 1),
                    ],
                    colors: [
                        Color(red: 0.96, green: 0.25, blue: 0.39),
                        Color(red: 0.78, green: 0.12, blue: 0.36),
                        Color(red: 0.44, green: 0.14, blue: 0.58),
                        Color(red: 0.68, green: 0.09, blue: 0.24),
                        Color(red: 0.40, green: 0.06, blue: 0.22),
                        Color(red: 0.24, green: 0.08, blue: 0.36),
                        Color(red: 0.16, green: 0.03, blue: 0.08),
                        Color(red: 0.11, green: 0.02, blue: 0.06),
                        Color(red: 0.08, green: 0.03, blue: 0.14),
                    ],
                    smoothsColors: true
                )

                // Layered breathing acoustic rings centered in upper stage.
                ZStack {
                    ForEach(0 ..< 3, id: \.self) { index in
                        Circle()
                            .strokeBorder(.white.opacity(0.18 - Double(index) * 0.04), lineWidth: 1.2)
                            .frame(width: 96 + CGFloat(index) * 58, height: 96 + CGFloat(index) * 58)
                            .scaleEffect(pulsing && !reduceMotion ? 1.08 + CGFloat(index) * 0.03 : 0.94)
                            .opacity(pulsing && !reduceMotion ? 0.55 : 0.95)
                            .animation(
                                reduceMotion ? nil : .easeInOut(duration: 2.6 + Double(index) * 0.4).repeatForever(autoreverses: true),
                                value: pulsing
                            )
                    }
                    Circle()
                        .fill(.white.opacity(0.18))
                        .frame(width: 92, height: 92)
                        .overlay { Circle().strokeBorder(.white.opacity(0.32), lineWidth: 0.75) }
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, max(44, posterHeight * 0.14))
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 10) {
                    Text("专属电台")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.95))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.5) }
                        .environment(\.colorScheme, .dark)

                    Text("私人 FM")
                        .font(.system(size: 32, weight: .heavy).width(.expanded))
                        .tracking(-0.6)

                    Text(model.netEasePlayback.isStartingRadio ? "正在准备音乐…" : model.netEasePlayback.isPersonalFM ? "继续收听，为你自动续播" : "从一首喜欢的歌，听见更多惊喜")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.86))

                    Label(model.netEasePlayback.isPersonalFM ? "继续收听" : "开始收听", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(.white.opacity(0.22), in: Capsule())
                        .overlay { Capsule().strokeBorder(.white.opacity(0.34), lineWidth: 0.6) }
                        .padding(.top, 2)
                }
                .foregroundStyle(.white)
                .padding(22)
                .frame(width: width, alignment: .leading)
                .background {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.45), .black.opacity(0.72)],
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
                        LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 0.75
                    )
            }
            .shadow(color: MusicProductStyle.filledAccent.opacity(0.36), radius: 22, y: 12)
        }
        .buttonStyle(MusicTactilePressStyle(pressedScale: 0.975))
        .disabled(model.netEasePlayback.isStartingRadio)
        .accessibilityIdentifier("homePersonalFM")
        .onAppear {
            if !reduceMotion { pulsing = true }
        }
        .contextMenu {
            if model.netEasePlayback.isPersonalFM {
                Button("退出 FM，恢复普通队列") { model.netEasePlayback.exitPersonalFM() }
            }
        }
        .alert("私人 FM 暂不可用", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好", role: .cancel) { failure = nil }
            if model.netEasePlayback.isPersonalFM { Button("恢复普通队列") { model.netEasePlayback.exitPersonalFM() } }
        } message: { Text(failure ?? "") }
    }
}
