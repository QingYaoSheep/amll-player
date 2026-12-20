import SwiftUI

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
