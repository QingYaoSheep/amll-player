import SwiftUI

/// Pure 3D geometry curve helpers for the Library 3D Cover Flow stage and shelf tilt parallax.
enum Library3DShelfCurve {
    struct StageTransform: Equatable, Sendable {
        let rotationDegrees: Double
        let blurRadius: Double
        let scale: Double
        let opacity: Double
        let vinylRevealOffset: Double
    }

    static func stageTransform(phase: Double, reduceMotion: Bool) -> StageTransform {
        let clampedPhase = max(-1.5, min(1.5, phase))
        let distance = min(1.0, abs(clampedPhase))
        if reduceMotion {
            return StageTransform(
                rotationDegrees: 0,
                blurRadius: 0,
                scale: 1.0,
                opacity: 1.0 - distance * 0.25,
                vinylRevealOffset: 0
            )
        }
        return StageTransform(
            rotationDegrees: max(-28.0, min(28.0, clampedPhase * -26.0)),
            blurRadius: distance * 4.0,
            scale: 1.0 - distance * 0.18,
            opacity: 1.0 - distance * 0.34,
            vinylRevealOffset: max(0.0, (1.0 - distance * 1.45) * 34.0)
        )
    }

    static func shelfPitchDegrees(normalizedY: Double, reduceMotion: Bool) -> Double {
        guard !reduceMotion else { return 0 }
        let centered = max(-1.0, min(1.0, (normalizedY - 0.5) * 2.0))
        return centered * 3.5
    }
}

/// Combined Library experience: Top 3D Cover Flow Vinyl Stage + Multi-tier 3D Liquid Glass Shelves.
struct Library3DPlaylistShelf: View {
    @Bindable var model: AppModel
    let rows: [MusicCatalogRow]
    var onFocusedThemeChange: (MusicArtworkTheme) -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @State private var focusedID: String?
    @State private var width: CGFloat = 390
    @State private var themes: [String: MusicArtworkTheme] = [:]
    @State private var vinylSpinning = false

    private var stageRows: [MusicCatalogRow] {
        Array(rows.prefix(10))
    }

    private var showsStage: Bool {
        !typeSize.isAccessibilitySize && !stageRows.isEmpty
    }

    private var focusedRow: MusicCatalogRow? {
        if let focusedID, let matched = stageRows.first(where: { $0.id == focusedID }) {
            return matched
        }
        return stageRows.first
    }

    private var shelfColumns: Int {
        if typeSize.isAccessibilitySize { return 1 }
        if width >= 920 { return 4 }
        if width >= 640 { return 3 }
        return 2
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if showsStage {
                coverFlowStage
            }
            glassShelfTiers
                .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { measured in
            if measured > 0, abs(width - measured) > 0.5 { width = measured }
        }
        .onChange(of: focusedID) { old, new in
            if old != nil, new != nil, old != new {
                AppHaptics.shared.play(.selection)
            }
            if let row = focusedRow, let theme = themes[row.item.id] {
                onFocusedThemeChange(theme)
            }
        }
        .task(id: focusedRow?.item.artworkURL?.absoluteString ?? "") {
            guard let row = focusedRow else { return }
            let extracted = await MusicArtworkThemeCache.shared.theme(for: row.item.artworkURL)
            guard !Task.isCancelled else { return }
            themes[row.item.id] = extracted
            onFocusedThemeChange(extracted)
        }
        .onAppear {
            if !reduceMotion { vinylSpinning = true }
            if focusedID == nil { focusedID = stageRows.first?.id }
        }
    }

    // MARK: - Top 3D Cover Flow Vinyl Stage

    private var coverFlowStage: some View {
        let motionDisabled = reduceMotion
        let cardSize: CGFloat = min(206, max(168, width * 0.48))
        let stagePadding = max(20, (width - cardSize - 24) / 2)
        let activeAccent = (focusedRow.flatMap { themes[$0.item.id] } ?? .defaultTheme).accentGlow(for: colorScheme)

        return VStack(spacing: 10) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 18) {
                    ForEach(stageRows) { row in
                        let isFocused = focusedRow?.id == row.id
                        stageSleeveItem(row: row, size: cardSize, isFocused: isFocused, accent: activeAccent)
                            .id(row.id)
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                let t = Library3DShelfCurve.stageTransform(phase: phase.value, reduceMotion: motionDisabled)
                                return content
                                    .blur(radius: t.blurRadius)
                                    .scaleEffect(t.scale)
                                    .opacity(t.opacity)
                                    .rotation3DEffect(
                                        .degrees(t.rotationDegrees),
                                        axis: (x: 0, y: 1, z: 0),
                                        perspective: 0.46
                                    )
                            }
                    }
                }
                .scrollTargetLayout()
                .padding(.top, 22)
                .padding(.bottom, 28)
            }
            .contentMargins(.horizontal, stagePadding, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $focusedID)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()

            if let current = focusedRow {
                stageFocusPill(row: current, accent: activeAccent)
                    .padding(.horizontal, 24)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library3DStage")
    }

    private func stageSleeveItem(row: MusicCatalogRow, size: CGFloat, isFocused: Bool, accent: Color) -> some View {
        let revealX: CGFloat = (isFocused && !reduceMotion) ? 30 : 0
        return ZStack(alignment: .center) {
            // Subtle vinyl disc peeking out behind the centered sleeve.
            LibraryVinylDiscView(size: size * 0.88, spinning: isFocused && vinylSpinning && !reduceMotion)
                .offset(x: revealX)
                .opacity(isFocused ? 1 : 0)
                .animation(reduceMotion ? nil : .spring(response: 0.56, dampingFraction: 0.82), value: isFocused)

            if let resource = row.item.resource {
                NavigationLink(value: CatalogRoute.resource(resource)) {
                    stageCoverVisual(row: row, size: size, isFocused: isFocused, accent: accent)
                }
                .buttonStyle(MusicTactilePressStyle(pressedScale: 0.96))
            } else {
                stageCoverVisual(row: row, size: size, isFocused: isFocused, accent: accent)
            }
        }
        .frame(width: size + 24, height: size + 16)
    }

    private func stageCoverVisual(row: MusicCatalogRow, size: CGFloat, isFocused: Bool, accent: Color) -> some View {
        ZStack(alignment: .bottom) {
            // Grounded mirror reflection beneath the floating sleeve.
            CatalogArtwork(url: row.item.artworkURL, size: size, isArtist: false)
                .scaleEffect(y: -0.26, anchor: .bottom)
                .opacity(isFocused ? (colorScheme == .dark ? 0.28 : 0.16) : 0.08)
                .blur(radius: 6)
                .mask {
                    LinearGradient(
                        colors: [.white, .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .offset(y: size * 0.16)
                .allowsHitTesting(false)

            // Main sleeve with 3D left spine bevel and diagonal sheen.
            ZStack(alignment: .leading) {
                CatalogArtwork(url: row.item.artworkURL, size: size, isArtist: false)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(alignment: .leading) {
                        LinearGradient(
                            colors: [.white.opacity(0.32), .black.opacity(0.28), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 7)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.45), .white.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.75
                            )
                    }
            }
            .shadow(color: (isFocused ? accent : .black).opacity(colorScheme == .dark ? 0.52 : 0.26), radius: isFocused ? 22 : 12, y: 12)
        }
        .frame(width: size, height: size)
    }

    private func stageFocusPill(row: MusicCatalogRow, accent: Color) -> some View {
        HStack(spacing: 12) {
            Group {
                if let resource = row.item.resource {
                    NavigationLink(value: CatalogRoute.resource(resource)) {
                        stagePillText(row)
                    }
                    .buttonStyle(MusicTactilePressStyle(pressedScale: 0.98))
                } else {
                    stagePillText(row)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if row.item.canPlay {
                // Focused stage card holds the unique `catalogPlay-<id>` identifier above the fold.
                CatalogPlayButton(model: model, item: row.item, compact: true)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(
                        LinearGradient(
                            colors: [accent, MusicProductStyle.filledAccent],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: Circle()
                    )
                    .overlay { Circle().strokeBorder(.white.opacity(0.32), lineWidth: 0.6) }
                    .shadow(color: accent.opacity(0.40), radius: 10, y: 4)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .musicLiquidGlass(in: Capsule(), interactive: true, tint: accent.opacity(0.10))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.08), radius: 14, y: 6)
    }

    private func stagePillText(_ row: MusicCatalogRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.item.name)
                .font(.headline.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            let sub = row.item.playlist?.ownerName ?? row.item.subtitle
            if !sub.isEmpty {
                Text(sub)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: - Multi-Tier 3D Liquid Glass Shelves

    private var glassShelfTiers: some View {
        let count = shelfColumns
        let tiers = stride(from: 0, to: rows.count, by: count).map { start in
            Array(rows[start ..< min(rows.count, start + count)])
        }
        let spacing: CGFloat = 16
        let innerWidth = max(1, width - 40)
        let sleeveWidth = max(1, (innerWidth - CGFloat(count - 1) * spacing - 16) / CGFloat(count))
        let motionDisabled = reduceMotion
        let activeStageID = showsStage ? focusedRow?.id : nil

        return LazyVStack(spacing: 26) {
            ForEach(Array(tiers.enumerated()), id: \.offset) { tierIndex, tier in
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: spacing) {
                        ForEach(tier) { row in
                            Library3DSleeveCard(
                                model: model,
                                row: row,
                                width: sleeveWidth,
                                useAlternatePlayIdentifier: row.id == activeStageID
                            )
                        }
                        if tier.count < count {
                            ForEach(0 ..< (count - tier.count), id: \.self) { _ in
                                Spacer(minLength: 0).frame(maxWidth: sleeveWidth)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .zIndex(1)

                    GlassShelfLedge()
                        .offset(y: -4)
                        .zIndex(0)
                }
                .visualEffect { content, proxy in
                    let boundsHeight = max(1.0, proxy.bounds(of: .scrollView)?.height ?? 800.0)
                    let midY = proxy.frame(in: .scrollView).midY
                    let normalized = Double(midY / boundsHeight)
                    let pitch = Library3DShelfCurve.shelfPitchDegrees(normalizedY: normalized, reduceMotion: motionDisabled)
                    return content.rotation3DEffect(
                        .degrees(pitch),
                        axis: (x: 1, y: 0, z: 0),
                        perspective: 0.72
                    )
                }
                .musicScrollBlurReveal()
                .id("shelf-tier-\(tierIndex)")
            }
        }
    }
}

/// Sculpted translucent Liquid Glass shelf plank with refractive top edge and grounded shadow.
private struct GlassShelfLedge: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack(alignment: .top) {
            // Soft cast shadow underneath the glass plank.
            Ellipse()
                .fill(Color.black.opacity(colorScheme == .dark ? 0.44 : 0.16))
                .frame(height: 16)
                .blur(radius: 10)
                .offset(y: 10)

            // Main sculpted translucent glass slab.
            UnevenRoundedRectangle(
                topLeadingRadius: 4,
                bottomLeadingRadius: 12,
                bottomTrailingRadius: 12,
                topTrailingRadius: 4,
                style: .continuous
            )
            .fill(
                reduceTransparency
                    ? AnyShapeStyle(Color(uiColor: .secondarySystemFill))
                    : AnyShapeStyle(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [.white.opacity(0.18), .white.opacity(0.06)]
                                : [.white.opacity(0.88), .white.opacity(0.45)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .frame(height: 13)
            .overlay(alignment: .top) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.15), .white.opacity(colorScheme == .dark ? 0.55 : 0.95), .white.opacity(0.15)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 1.4)
                    .padding(.horizontal, 6)
            }
            .overlay {
                UnevenRoundedRectangle(
                    topLeadingRadius: 4,
                    bottomLeadingRadius: 12,
                    bottomTrailingRadius: 12,
                    topTrailingRadius: 4,
                    style: .continuous
                )
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.10), lineWidth: 0.5)
            }
            .rotation3DEffect(.degrees(22), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        }
        .frame(height: 22)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Physical-feeling 3D vinyl/CD sleeve resting on a glass shelf with left spine bevel and pull-out press response.
private struct Library3DSleeveCard: View {
    @Bindable var model: AppModel
    let row: MusicCatalogRow
    let width: CGFloat
    var useAlternatePlayIdentifier = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var failure: String?
    @State private var showingLogin = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let resource = row.item.resource {
                    NavigationLink(value: CatalogRoute.resource(resource)) {
                        sleeveLabel
                    }
                    .buttonStyle(SleevePullOutButtonStyle())
                } else {
                    sleeveLabel
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if row.item.canPlay {
                shelfPlayButton
                    .padding(8)
                    .offset(y: max(0, width - 60))
            }
        }
        .frame(width: width, alignment: .bottomLeading)
        .sheet(isPresented: $showingLogin) { MusicLoginSheet(model: model, service: row.item.service) }
        .alert("播放未完成", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private var sleeveLabel: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .leading) {
                CatalogArtwork(url: row.item.artworkURL, size: width, isArtist: false)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .leading) {
                        // Left-edge 3D cardboard/jewel-case spine.
                        LinearGradient(
                            colors: [.white.opacity(0.32), .black.opacity(0.30), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 6)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .overlay {
                        // Subtle diagonal laminated sheen.
                        LinearGradient(
                            colors: [.white.opacity(0.18), .clear, .clear],
                            startPoint: .topLeading,
                            endPoint: .center
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(colorScheme == .dark ? 0.30 : 0.72), .black.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.6
                            )
                    }
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.18), radius: 10, y: 6)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.item.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                let sub = row.item.playlist?.ownerName ?? row.item.subtitle
                if !sub.isEmpty {
                    Text(sub)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.bottom, 8)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var shelfPlayButton: some View {
        if useAlternatePlayIdentifier {
            Button {
                AppHaptics.shared.play(.controlTap)
                guard model.isConnected(to: row.item.service) else { showingLogin = true; return }
                Task {
                    do { try await model.playCatalog(row.item) }
                    catch is CancellationError {} catch { failure = error.localizedDescription }
                }
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(MusicTactilePressStyle(pressedScale: 0.92))
            .modifier(MusicArtworkPlaySurface())
            .accessibilityLabel(Text("player.play") + Text(" " + row.item.name))
            .accessibilityIdentifier("shelfPlay-\(row.item.id)")
        } else {
            CatalogPlayButton(model: model, item: row.item, compact: true)
                .modifier(MusicArtworkPlaySurface())
        }
    }
}

private struct SleevePullOutButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 1.03 : 1.0)
            .offset(y: configuration.isPressed && !reduceMotion ? -6 : 0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

/// Decorative spinning vinyl record peeking behind the focused 3D stage sleeve.
private struct LibraryVinylDiscView: View {
    let size: CGFloat
    let spinning: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(white: 0.14),
                            Color(white: 0.05),
                            Color(white: 0.12),
                            Color(white: 0.04),
                        ],
                        center: .center,
                        startRadius: size * 0.12,
                        endRadius: size * 0.5
                    )
                )

            // Conic iridescent vinyl groove sheen.
            Circle()
                .strokeBorder(
                    AngularGradient(
                        colors: [.white.opacity(0.02), .white.opacity(0.22), .white.opacity(0.02), .white.opacity(0.18), .white.opacity(0.02)],
                        center: .center
                    ),
                    lineWidth: size * 0.16
                )
                .padding(size * 0.12)

            Circle()
                .fill(MusicProductStyle.filledAccent.opacity(0.85))
                .frame(width: size * 0.30, height: size * 0.30)
                .overlay {
                    Circle()
                        .fill(Color(white: 0.08))
                        .frame(width: size * 0.06, height: size * 0.06)
                }
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(spinning ? 360 : 0))
        .animation(spinning ? .linear(duration: 14).repeatForever(autoreverses: false) : .default, value: spinning)
        .shadow(color: .black.opacity(0.40), radius: 14, y: 8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
