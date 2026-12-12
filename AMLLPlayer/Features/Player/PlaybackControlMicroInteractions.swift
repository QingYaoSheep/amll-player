import SwiftUI

struct PlayPauseSymbolTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content.contentTransition(.opacity)
        } else {
            content.contentTransition(.symbolEffect(.replace))
        }
    }
}

/// Floating Liquid Glass playback capsule & progress bar shown while browsing lyrics manually.
struct LyricsBrowsingControlsOverlay: View {
    @Bindable var model: AppModel
    let snapshot: PlaybackSnapshot
    let visible: Bool

    @State private var draft = 0.0
    @State private var editing = false
    @State private var editingTrackURI: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let canSeek = snapshot.restrictions.canSeek && !model.isPerformingAction
        TimelineView(.animation(minimumInterval: 0.25, paused: !visible || !snapshot.isPlaying || scenePhase != .active)) { _ in
            let maximum = max(1, snapshot.duration)
            let position = min(maximum, max(0, editing ? draft : model.progress()))
            VStack(alignment: .trailing, spacing: 10) {
                transportCapsule

                VStack(spacing: 2) {
                    browsingSlider(value: position, maximum: maximum, canSeek: canSeek)
                    HStack {
                        Button {
                            AppHaptics.shared.play(.controlTap)
                            model.renderPreferences.configuration.remainingTime.toggle()
                        } label: {
                            let showRemaining = model.renderPreferences.configuration.remainingTime
                            Text(showRemaining ? "−" + formattedTime(maximum - position) : formattedTime(position))
                                .frame(minWidth: 44, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(model.renderPreferences.configuration.remainingTime ? "render.remainingTime" : "render.elapsedTime"))
                        .accessibilityHint(Text("render.toggleTime"))

                        Spacer(minLength: 8)

                        Text("−" + formattedTime(maximum - position))
                            .accessibilityLabel(Text("render.remainingTime"))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
                }
            }
            .padding(.horizontal, 20)
        }
        .scaleEffect(visible || reduceMotion ? 1 : 0.96, anchor: .bottom)
        .offset(y: visible || reduceMotion ? 0 : 12)
        .opacity(visible ? 1 : 0)
        .animation(reduceMotion ? .easeOut(duration: 0.16) : MusicProductMotion.change, value: visible)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .onChange(of: snapshot.item?.uri) { resetDraft() }
        .onChange(of: visible) { _, isVisible in if !isVisible { resetDraft() } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { resetDraft() } }
        .onDisappear { resetDraft() }
    }

    private var transportCapsule: some View {
        HStack(spacing: 4) {
            transportButton(
                title: "player.previous",
                symbol: "backward.fill",
                id: "lyricsBrowsingPrevious",
                disabled: !snapshot.restrictions.canSkipPrevious
            ) {
                await model.skipPrevious()
            }
            transportButton(
                title: snapshot.isPlaying ? "player.pause" : "player.play",
                symbol: snapshot.isPlaying ? "pause.fill" : "play.fill",
                id: "lyricsBrowsingPlayPause",
                disabled: snapshot.isPlaying ? !snapshot.restrictions.canPause : !snapshot.restrictions.canResume
            ) {
                await model.togglePlayPause()
            }
            transportButton(
                title: "player.next",
                symbol: "forward.fill",
                id: "lyricsBrowsingNext",
                disabled: !snapshot.restrictions.canSkipNext
            ) {
                await model.skipNext()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .modifier(LyricsBrowsingGlassSurface(shape: Capsule(), reduceTransparency: reduceTransparency, reduceMotion: reduceMotion))
    }

    private func transportButton(title: LocalizedStringKey, symbol: String, id: String,
                                 disabled: Bool, action: @escaping @MainActor () async -> Void) -> some View {
        Button {
            AppHaptics.shared.play(.controlTap)
            Task { await action() }
        } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .modifier(PlayPauseSymbolTransition())
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(MusicContentButtonStyle())
        .disabled(disabled || model.isPerformingAction)
        .accessibilityIdentifier(id)
    }

    private func browsingSlider(value: Double, maximum: Double, canSeek: Bool) -> some View {
        let fraction = CGFloat(min(1, max(0, value / max(1, maximum))))
        return GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let thickness: CGFloat = editing && !reduceMotion ? 16 : 12
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.clear)
                    .modifier(LyricsBrowsingGlassSurface(shape: Capsule(), reduceTransparency: reduceTransparency, reduceMotion: reduceMotion))
                Rectangle()
                    .fill(.white.opacity(0.92))
                    .frame(width: width * fraction)
                    .clipShape(Capsule())
            }
            .clipShape(Capsule())
            .frame(height: thickness)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : MusicProductMotion.feedback, value: editing)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { event in
                        guard canSeek else { return }
                        if !editing {
                            editing = true
                            editingTrackURI = snapshot.item?.uri
                            AppHaptics.shared.play(.selection)
                        }
                        let next = min(maximum, max(0, Double(event.location.x / width) * maximum))
                        draft = next
                        model.previewLyricsProgress(next, track: editingTrackURI)
                    }
                    .onEnded { _ in
                        guard editing else { return }
                        let track = editingTrackURI
                        let target = draft
                        resetDraft()
                        guard let track, track == snapshot.item?.uri else { return }
                        Task { await model.seek(to: target, entry: .progress, trackURI: track) }
                    }
            )
        }
        .frame(height: 44)
        .opacity(canSeek ? 1 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("render.progress"))
        .accessibilityValue(Text(formattedTime(value)))
        .accessibilityIdentifier("lyricsBrowsingProgress")
        .accessibilityAdjustableAction { direction in
            guard canSeek else { return }
            let step = maximum / 20
            let next = min(maximum, max(0, value + (direction == .increment ? step : -step)))
            AppHaptics.shared.play(.selection)
            Task { await model.seek(to: next, entry: .progress, trackURI: snapshot.item?.uri) }
        }
    }

    private func resetDraft() {
        editing = false
        editingTrackURI = nil
        draft = 0
        model.previewLyricsProgress(nil, track: nil)
    }

    private func formattedTime(_ seconds: Double) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        return String(format: "%d:%02d", Int(clamped) / 60, Int(clamped) % 60)
    }
}

private struct LyricsBrowsingGlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let reduceTransparency: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(white: 0.16), in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.75) }
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(!reduceMotion), in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.75) }
        }
    }
}

/// Non-interactive floating Liquid Glass capsule shown briefly while AI translation runs.
struct AITranslationStatusPill: View {
    let state: AITranslationRunState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var translatingMode: AITranslationMode? {
        if case let .translating(mode) = state { return mode }
        return nil
    }

    var body: some View {
        let visible = translatingMode != nil
        Group {
            if let mode = translatingMode {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                    Text(LocalizedStringKey(mode == .deep ? "aiTranslation.status.translatingDeep" : "aiTranslation.status.translatingDirect"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.94))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .modifier(LyricsBrowsingGlassSurface(shape: Capsule(), reduceTransparency: reduceTransparency, reduceMotion: true))
                .accessibilityIdentifier("aiTranslationStatusPill")
            }
        }
        .opacity(visible ? 1 : 0)
        .scaleEffect(visible || reduceMotion ? 1 : 0.94, anchor: .top)
        .animation(reduceMotion ? .easeOut(duration: 0.16) : MusicProductMotion.change, value: visible)
        .allowsHitTesting(false)
        .accessibilityHidden(!visible)
    }
}
