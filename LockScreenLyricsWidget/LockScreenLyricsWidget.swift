import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

@main
struct LockScreenLyricsWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LockScreenLyricsAttributes.self) { context in
            LockScreenLyricsCard(state: context.state, stale: context.isStale)
                .widgetURL(LockScreenLyricsAttributes.playerURL)
        } dynamicIsland: { context in
            let alignment = context.state.alignment
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { lyricsIcon }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: alignment.horizontalAlignment, spacing: 3) {
                        Text(context.state.current?.text ?? context.state.next?.text ?? context.state.title)
                            .font(.headline.weight(.bold))
                            .lineLimit(2)
                            .multilineTextAlignment(alignment.textAlignment)
                            .contentTransition(.identity)
                        LockScreenLyricsSupplementaryText(state: context.state, alignment: alignment)
                    }
                    .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
                    .animation(.spring(response: 0.42, dampingFraction: 0.86), value: context.state.current?.id)
                }
            } compactLeading: {
                lyricsIcon
            } compactTrailing: {
                islandStatus(context.isStale ? .outOfSync : context.state.status)
            } minimal: {
                lyricsIcon
            }
            .widgetURL(LockScreenLyricsAttributes.playerURL)
        }
    }

    private var lyricsIcon: some View {
        Image(systemName: "music.note.list")
            .accessibilityLabel(Text("lockScreenLyrics.title"))
    }

    private func islandStatus(_ status: LockScreenLyricsAttributes.Status) -> some View {
        let (icon, label): (String, LocalizedStringKey) = switch status {
        case .playing: ("waveform", "lockScreenLyrics.playing")
        case .paused: ("pause.fill", "lockScreenLyrics.paused")
        case .outOfSync: ("pause.circle", "lockScreenLyrics.outOfSync")
        case .loading: ("ellipsis", "lockScreenLyrics.loading")
        case .unavailable: ("music.note", "lockScreenLyrics.unavailable")
        }
        return Image(systemName: icon).accessibilityLabel(Text(label))
    }
}

private struct LockScreenLyricsSupplementaryText: View {
    var state: LockScreenLyricsAttributes.ContentState
    var alignment: LockScreenLyricsAttributes.TextAlignment = .center

    var body: some View {
        if state.current != nil, state.romanization != nil || state.translation != nil {
            VStack(alignment: alignment.horizontalAlignment, spacing: 1.5) {
                if let romanization = state.romanization {
                    Text(romanization)
                        .accessibilityLabel(Text("lockScreenLyrics.romanizationAccess \(romanization)"))
                }
                if let translation = state.translation {
                    Text(translation)
                        .accessibilityLabel(Text("lockScreenLyrics.translationAccess \(translation)"))
                }
            }
            .font(.footnote.weight(.medium))
            .multilineTextAlignment(alignment.textAlignment)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .opacity(0.84)
            .contentTransition(.identity)
            .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
        }
    }
}

private struct LockScreenLyricsCard: View {
    typealias State = LockScreenLyricsAttributes.ContentState

    private struct LyricAnimationKey: Equatable {
        let rows: [LockScreenLyricsAttributes.Row]
        let currentID: Int?
        let translation: String?
        let romanization: String?
    }

    var state: State
    var stale: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isLuminanceReduced) private var luminanceReduced

    var body: some View {
        if #available(iOS 26, *) {
            content
                .shadow(
                    color: (!luminanceReduced && !reduceTransparency) ? .black.opacity(0.22) : .clear,
                    radius: 3,
                    y: 1
                )
                .background {
                    if reduceTransparency {
                        Color(uiColor: .systemBackground).opacity(0.76)
                    }
                }
                .activityBackgroundTint(.clear)
                .activitySystemActionForegroundColor(.primary)
        } else {
            content
                .foregroundStyle(.primary)
                .shadow(
                    color: (!luminanceReduced && !reduceTransparency) ? .black.opacity(0.18) : .clear,
                    radius: 2,
                    y: 1
                )
                .background { iOS18GlassBackdrop }
                .activityBackgroundTint(.clear)
                .activitySystemActionForegroundColor(.primary)
        }
    }

    private var showsHeader: Bool {
        status != nil || state.rows.isEmpty
    }

    private var content: some View {
        let alignment = state.alignment
        return VStack(alignment: alignment.horizontalAlignment, spacing: showsHeader ? 6 : 0) {
            if showsHeader {
                headerBar(alignment: alignment)
                    .transition(.opacity)
            }

            if !state.rows.isEmpty {
                lyricsStack(state.rows, alignment: alignment)
                    .id(state.track)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .clipped()
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
        .padding(.horizontal, 18)
        .padding(.vertical, showsHeader ? 10 : 12)
        .frame(height: state.rows.isEmpty ? 72 : (showsHeader ? 158 : 152))
    }

    @ViewBuilder
    private func headerBar(alignment: LockScreenLyricsAttributes.TextAlignment) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "music.note.list")
                .accessibilityHidden(true)
            Text(state.title)
                .lineLimit(1)
                .contentTransition(.identity)
            if let status {
                if alignment == .leading {
                    Spacer(minLength: 8)
                } else {
                    Text(verbatim: "·")
                        .accessibilityHidden(true)
                }
                Text(status)
                    .lineLimit(1)
            }
        }
        .font(.caption.weight(.semibold))
        .opacity(0.76)
        .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
    }

    private var status: LocalizedStringKey? {
        if stale || state.status == .outOfSync { return "lockScreenLyrics.outOfSync" }
        switch state.status {
        case .paused: return "lockScreenLyrics.paused"
        case .loading: return "lockScreenLyrics.loading"
        case .unavailable: return "lockScreenLyrics.unavailable"
        case .playing, .outOfSync: return nil
        }
    }

    private func lyricsStack(
        _ rows: [LockScreenLyricsAttributes.Row],
        alignment: LockScreenLyricsAttributes.TextAlignment
    ) -> some View {
        let hasBothAux = state.translation != nil && state.romanization != nil
        let currentLineLimit = hasBothAux ? 1 : 2
        let animKey = LyricAnimationKey(
            rows: rows,
            currentID: state.current?.id,
            translation: state.translation,
            romanization: state.romanization
        )

        return VStack(alignment: alignment.horizontalAlignment, spacing: 6) {
            ForEach(rows) { row in
                let focused = row.id == state.current?.id
                VStack(alignment: alignment.horizontalAlignment, spacing: 3) {
                    Text(row.text)
                        .font(.system(size: 19, weight: .bold))
                        .lineLimit(focused ? currentLineLimit : 1)
                        .minimumScaleFactor(focused ? 0.76 : 0.78)
                        .multilineTextAlignment(alignment.textAlignment)
                        .contentTransition(.identity)
                        .accessibilityAddTraits(focused ? .isSelected : [])
                    if focused {
                        LockScreenLyricsSupplementaryText(state: state, alignment: alignment)
                            .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: alignment.scaleAnchor)))
                    }
                }
                .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
                .scaleEffect(focused ? 1.0 : 0.84, anchor: alignment.scaleAnchor)
                .opacity(focused ? 1.0 : (luminanceReduced ? 0.50 : 0.44))
                .transition(rowTransition(anchor: alignment.scaleAnchor))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .animation(animation, value: animKey)
    }

    private var animation: Animation? {
        guard !luminanceReduced else { return nil }
        if state.direction == .none {
            return reduceMotion ? nil : .easeOut(duration: 0.16)
        }
        if reduceMotion {
            return .easeInOut(duration: 0.18)
        }
        return .spring(response: 0.46, dampingFraction: 0.84)
    }

    private func rowTransition(anchor: UnitPoint) -> AnyTransition {
        guard !luminanceReduced else { return .identity }
        guard !reduceMotion else { return .opacity }
        switch state.direction {
        case .forward:
            return .asymmetric(
                insertion: .move(edge: .bottom)
                    .combined(with: .opacity)
                    .combined(with: .scale(scale: 0.88, anchor: anchor)),
                removal: .move(edge: .top)
                    .combined(with: .opacity)
                    .combined(with: .scale(scale: 0.88, anchor: anchor))
            )
        case .backward:
            return .asymmetric(
                insertion: .move(edge: .top)
                    .combined(with: .opacity)
                    .combined(with: .scale(scale: 0.88, anchor: anchor)),
                removal: .move(edge: .bottom)
                    .combined(with: .opacity)
                    .combined(with: .scale(scale: 0.88, anchor: anchor))
            )
        case .none:
            return .opacity
        }
    }

    @ViewBuilder
    private var iOS18GlassBackdrop: some View {
        if !luminanceReduced {
            ZStack {
                if reduceTransparency {
                    Color(uiColor: .systemBackground).opacity(0.84)
                } else {
                    Rectangle().fill(.ultraThinMaterial)
                    LinearGradient(
                        colors: [Color.white.opacity(0.18), Color.white.opacity(0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .accessibilityHidden(true)
        }
    }
}

private extension LockScreenLyricsAttributes.TextAlignment {
    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .center: .center
        case .leading: .leading
        }
    }

    var textAlignment: SwiftUI.TextAlignment {
        switch self {
        case .center: .center
        case .leading: .leading
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .center: .center
        case .leading: .leading
        }
    }

    var scaleAnchor: UnitPoint {
        switch self {
        case .center: .center
        case .leading: .leading
        }
    }
}
