import SwiftUI

struct PlayerZoomTransition: ViewModifier {
    let namespace: Namespace.ID
    var enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.navigationTransition(.zoom(sourceID: "nowPlaying", in: namespace))
        } else {
            content
        }
    }
}

/// The tab bar supplies its own glass and animates between stacked and inline
/// placement. Do not put a second glass container inside the accessory.
@available(iOS 26.0, *)
struct TabMusicAccessory: View {
    @Bindable var model: AppModel
    let snapshot: PlaybackSnapshot
    let namespace: Namespace.ID
    var openPlayer: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        HStack(spacing: 8) {
            Button(action: openPlayer) {
                HStack(spacing: 8) {
                    PlaybackArtworkImage(url: snapshot.item?.artworkURL) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.secondary.opacity(0.2)
                            .overlay { Image(systemName: "music.note") }
                            .accessibilityHidden(true)
                    }
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(snapshot.item?.title ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(snapshot.item?.artistLine ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .trackSwipeToSkip(
                enabled: !model.isPerformingAction,
                canSkipNext: snapshot.restrictions.canSkipNext,
                canSkipPrevious: snapshot.restrictions.canSkipPrevious,
                onSkipNext: { Task { await model.skipNext() } },
                onSkipPrevious: { Task { await model.skipPrevious() } }
            )
            .accessibilityIdentifier("openNowPlaying")
            Button { Task { await model.togglePlayPause() } } label: {
                Label(snapshot.isPlaying ? "player.pause" : "player.play", systemImage: snapshot.isPlaying ? "pause.fill" : "play.fill")
                    .labelStyle(.iconOnly)
                    .modifier(PlayPauseSymbolTransition())
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(MusicContentButtonStyle())
            .disabled(model.isPerformingAction || (snapshot.isPlaying ? !snapshot.restrictions.canPause : !snapshot.restrictions.canResume))
            if placement != .inline {
                Button { Task { await model.skipNext() } } label: {
                    Label("player.next", systemImage: "forward.fill").labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
                .buttonStyle(MusicContentButtonStyle())
                .disabled(model.isPerformingAction || !snapshot.restrictions.canSkipNext)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
        .accessibilityValue(snapshot.isPlaying ? String(localized: "player.state.playing") : String(localized: "player.state.paused"))
        .matchedTransitionSource(id: "nowPlaying", in: namespace)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("miniPlayerBar")
    }
}

struct MiniPlayerBar: View {
    @Bindable var model: AppModel
    let snapshot: PlaybackSnapshot
    var openPlayer: () -> Void = {}

    var body: some View {
        TimelineView(
            .animation(minimumInterval: 1 / 30, paused: !snapshot.isPlaying)
        ) { _ in
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button(action: openPlayer) {
                        HStack(spacing: 8) {
                            artwork
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snapshot.item?.title ?? String(localized: "player.noPlayback"))
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(snapshot.item?.artistLine ?? "")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .trackSwipeToSkip(
                        enabled: !model.isPerformingAction,
                        canSkipNext: snapshot.restrictions.canSkipNext,
                        canSkipPrevious: snapshot.restrictions.canSkipPrevious,
                        onSkipNext: { Task { await model.skipNext() } },
                        onSkipPrevious: { Task { await model.skipPrevious() } }
                    )
                    .accessibilityIdentifier("openNowPlaying")

                    controlButton(
                        title: "player.previous",
                        systemImage: "backward.fill",
                        disabled: model.isPerformingAction
                            || !snapshot.restrictions.canSkipPrevious
                    ) {
                        await model.skipPrevious()
                    }

                    controlButton(
                        title: snapshot.isPlaying ? "player.pause" : "player.play",
                        systemImage: snapshot.isPlaying ? "pause.fill" : "play.fill",
                        disabled: model.isPerformingAction
                            || (snapshot.isPlaying ? !snapshot.restrictions.canPause : !snapshot.restrictions.canResume)
                    ) {
                        await model.togglePlayPause()
                    }

                    controlButton(
                        title: "player.next",
                        systemImage: "forward.fill",
                        disabled: model.isPerformingAction
                            || !snapshot.restrictions.canSkipNext
                    ) {
                        await model.skipNext()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)

                GeometryReader { proxy in
                    Capsule()
                        .fill(.quaternary)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [MusicProductStyle.filledAccent, MusicProductStyle.accent],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: proxy.size.width * CGFloat(progress))
                                .shadow(color: MusicProductStyle.accent.opacity(0.35), radius: 3)
                        }
                }
                .frame(height: 2.5)
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
                .accessibilityHidden(true)
            }
        }
        .modifier(MiniPlayerGlassSurface())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("miniPlayerBar")
    }

    @ViewBuilder
    private var artwork: some View {
        if let url = snapshot.item?.artworkURL {
            PlaybackArtworkImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                artworkPlaceholder
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            }
        } else {
            artworkPlaceholder
                .frame(width: 48, height: 48)
        }
    }

    private var artworkPlaceholder: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(.quaternary)
            .overlay {
                Image(systemName: "music.note")
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
    }

    private var progress: Double {
        guard snapshot.duration > 0 else {
            return 0
        }
        return min(max(model.progress() / snapshot.duration, 0), 1)
    }

    private func controlButton(
        title: LocalizedStringKey,
        systemImage: String,
        disabled: Bool,
        action: @escaping () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .modifier(PlayPauseSymbolTransition())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(MusicContentButtonStyle())
        .disabled(disabled)
    }
}

private struct MiniPlayerGlassSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(uiColor: .secondarySystemBackground), in: shape)
                .overlay { contrastBorder }
        } else if #available(iOS 26.0, *) {
            // One system glass surface; do not stack material or glass button backgrounds.
            content
                .glassEffect(.regular.interactive(!reduceMotion), in: shape)
                .overlay { contrastBorder }
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay { contrastBorder }
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        }
    }

    @ViewBuilder
    private var contrastBorder: some View {
        if contrast == .increased {
            shape.strokeBorder(.primary.opacity(0.6), lineWidth: 1)
        }
    }
}
