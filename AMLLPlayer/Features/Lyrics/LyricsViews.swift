import SwiftUI

struct LyricsQuickMenu: View {
    @Bindable var coordinator: LyricsCoordinator
    var showSearch: () -> Void

    var body: some View {
        Menu {
            Button("lyrics.find", systemImage: "magnifyingglass", action: showSearch)
            Button("lyrics.refresh", systemImage: "arrow.clockwise") { coordinator.reload(force: true) }
            Button("lyrics.automatic", systemImage: "arrow.uturn.backward") { coordinator.restoreAutomatic() }
            Divider()
            Button("lyrics.offset.minus") { coordinator.setOffset(coordinator.selection.offset - 0.1) }
            Button("lyrics.offset.plus") { coordinator.setOffset(coordinator.selection.offset + 0.1) }
            Button("lyrics.offset.zero") { coordinator.setOffset(0) }
        } label: {
            Label("lyrics.actions", systemImage: "quote.bubble")
        }
        .accessibilityIdentifier("lyricsActions")
        .disabled(coordinator.track == nil || !coordinator.settings.enabled)
    }
}

private struct LyricDiagnosticRow: View {
    let line: LyricLine
    var active = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                if line.isBackground {
                    Text("lyrics.background").font(.caption2)
                }
                if line.isDuet {
                    Image(systemName: "person.2")
                }
                Text(line.text).fontWeight(active ? .bold : .regular)
                    .environment(\.layoutDirection, line.isRTL ? .rightToLeft : .leftToRight)
            }.foregroundStyle(active ? Color.accentColor : Color.primary)
            if !line.translation.isEmpty {
                Text(line.translation).font(.subheadline).foregroundStyle(.secondary)
            }
            if !line.romanization.isEmpty {
                Text(line.romanization).font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup(String(format: "%.3f – %.3f s", line.start, line.end)) {
                ForEach(Array(line.words.enumerated()), id: \.offset) { _, word in
                    Text(String(format: "%.3f–%.3f  ", word.start, word.end) + word.text + (word.romanWord.map { " · " + $0 } ?? ""))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct LyricsSearchBlurBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if reduceTransparency {
                Color(uiColor: .systemBackground)
            } else {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    LinearGradient(
                        colors: [.black.opacity(0.26), .black.opacity(0.46)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct LyricsCandidateBadge: View {
    let text: String
    let systemImage: String?
    let tint: Color
    let background: Color

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(background, in: Capsule())
        .overlay {
            Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.5)
        }
    }
}

private struct LyricsCandidateBadgesView: View {
    let score: Int
    let probeState: CandidateProbeState
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var similarityTint: Color {
        if score >= 80 { return Color(red: 0.45, green: 0.90, blue: 0.62) }
        if score >= 50 { return .white.opacity(0.92) }
        return .white.opacity(0.65)
    }

    private var similarityBackground: Color {
        if reduceTransparency { return Color.primary.opacity(0.12) }
        if score >= 80 { return Color(red: 0.25, green: 0.72, blue: 0.44).opacity(0.24) }
        return .white.opacity(0.11)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { badges }
            FlowBadgeRow(spacing: 6) { badges }
        }
    }

    @ViewBuilder private var badges: some View {
        let matchFormat = String(localized: "lyrics.search.matchScore")
        LyricsCandidateBadge(
            text: String(format: matchFormat, score),
            systemImage: "sparkles",
            tint: similarityTint,
            background: similarityBackground
        )

        switch probeState {
        case .idle, .probing:
            LyricsCandidateBadge(
                text: String(localized: "lyrics.search.probing"),
                systemImage: "ellipsis",
                tint: .white.opacity(0.58),
                background: .white.opacity(0.08)
            )
        case .unavailable:
            LyricsCandidateBadge(
                text: String(localized: "lyrics.search.unavailable"),
                systemImage: "exclamationmark.circle",
                tint: .white.opacity(0.52),
                background: .white.opacity(0.08)
            )
        case let .ready(features):
            if features.isInstrumental {
                LyricsCandidateBadge(
                    text: String(localized: "lyrics.search.instrumental"),
                    systemImage: "music.note",
                    tint: .white.opacity(0.82),
                    background: .white.opacity(0.12)
                )
            } else {
                LyricsCandidateBadge(
                    text: features.hasWordTiming
                        ? String(localized: "lyrics.search.wordTimed")
                        : String(localized: "lyrics.search.lineTimed"),
                    systemImage: features.hasWordTiming ? "waveform" : "text.alignleft",
                    tint: features.hasWordTiming ? .white : .white.opacity(0.76),
                    background: features.hasWordTiming ? MusicProductStyle.accent.opacity(0.38) : .white.opacity(0.10)
                )
                LyricsCandidateBadge(
                    text: features.hasTranslation
                        ? String(localized: "lyrics.search.hasTranslation")
                        : String(localized: "lyrics.search.noTranslation"),
                    systemImage: features.hasTranslation ? "character.bubble.fill" : "character.bubble",
                    tint: features.hasTranslation ? Color(red: 0.56, green: 0.86, blue: 1.0) : .white.opacity(0.56),
                    background: features.hasTranslation ? Color(red: 0.25, green: 0.62, blue: 0.90).opacity(0.24) : .white.opacity(0.08)
                )
            }
        }
    }
}

private struct FlowBadgeRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            totalWidth = max(totalWidth, x + size.width)
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: min(maxWidth, totalWidth), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

private struct LyricsCandidateCardStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct LyricsSearchView: View {
    @Bindable var coordinator: LyricsCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.lyricsQuickSettingsNavigation) private var quickSettingsNavigation
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var query = ""
    @State private var selected: LyricCandidate?

    private var cardFill: Color {
        reduceTransparency ? Color(uiColor: .secondarySystemBackground) : .white.opacity(0.09)
    }

    private var cardBorder: Color {
        reduceTransparency ? Color.primary.opacity(0.14) : .white.opacity(0.14)
    }

    var body: some View {
        Group {
            if quickSettingsNavigation != nil {
                searchBody
                    .lyricsQuickSettingsDestination("lyrics.find")
            } else {
                NavigationStack {
                    searchBody
                        .navigationTitle("lyrics.find")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbarBackground(.hidden, for: .navigationBar)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("common.done", action: close)
                                    .keyboardShortcut(.cancelAction)
                            }
                        }
                }
                .presentationBackground { LyricsSearchBlurBackdrop() }
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .task(id: query) {
            coordinator.cancelSearch()
            do {
                try await Task.sleep(for: .milliseconds(350))
                try Task.checkCancellation()
                coordinator.search(query)
            } catch {}
        }
        .sheet(item: $selected) { candidate in
            LyricsPreviewView(coordinator: coordinator, candidate: candidate, onApply: close)
        }
        .onDisappear { coordinator.cancelSearch() }
        .onChange(of: coordinator.track?.spotifyID) { _, _ in close() }
    }

    private var searchBody: some View {
        VStack(spacing: 0) {
            searchInputBar
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if let track = coordinator.track {
                        HStack(spacing: 8) {
                            Image(systemName: "music.note")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.68))
                                .accessibilityHidden(true)
                            Text(track.query)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(cardBorder, lineWidth: 0.5)
                        }
                    }

                    if !coordinator.searchErrors.isEmpty, coordinator.searching.isEmpty {
                        Button {
                            AppHaptics.shared.play(.controlTap)
                            coordinator.search(query)
                        } label: {
                            Label("player.tryAgain", systemImage: "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(cardBorder, lineWidth: 0.5)
                                }
                        }
                        .buttonStyle(LyricsCandidateCardStyle())
                    }

                    ForEach(coordinator.activeSources) { source in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text(source.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.76))
                                    .accessibilityAddTraits(.isHeader)
                                if coordinator.searching.contains(source) {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(.white)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 4)

                            if let items = coordinator.candidates[source], !items.isEmpty {
                                LazyVStack(spacing: 10) {
                                    ForEach(items) { candidate in
                                        candidateCard(candidate)
                                            .onAppear {
                                                coordinator.probeCandidateIfNeeded(candidate)
                                            }
                                    }
                                }
                            } else if let error = coordinator.searchErrors[source] {
                                statusCard(error, icon: "exclamationmark.triangle")
                            } else if !coordinator.searching.contains(source), coordinator.candidates[source]?.isEmpty == true {
                                statusCard(String(localized: "lyrics.error.notFound"), icon: "magnifyingglass")
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var searchInputBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.white.opacity(0.72))
                .accessibilityHidden(true)
            TextField("lyrics.search.prompt", text: $query)
                .submitLabel(.search)
                .foregroundStyle(.white)
                .tint(MusicProductStyle.accent)
                .accessibilityIdentifier("quickSettingsLyricsSearchField")
            if !query.isEmpty {
                Button("lyrics.clearSearch", systemImage: "xmark.circle.fill") {
                    AppHaptics.shared.play(.controlTap)
                    query = ""
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 36, height: 36)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .modifier(LyricsSearchGlassFieldSurface())
    }

    private func candidateCard(_ candidate: LyricCandidate) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let subtitleParts = [candidate.artists.joined(separator: ", "), candidate.album]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let probeState = coordinator.candidateProbes[candidate.id] ?? .idle

        return Button {
            AppHaptics.shared.play(.controlTap)
            selected = candidate
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(candidate.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !subtitleParts.isEmpty {
                    Text(subtitleParts.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }

                LyricsCandidateBadgesView(score: candidate.score, probeState: probeState)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(cardFill, in: shape)
            .overlay {
                shape.strokeBorder(cardBorder, lineWidth: 0.5)
            }
            .contentShape(shape)
        }
        .buttonStyle(LyricsCandidateCardStyle())
    }

    private func statusCard(_ text: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.58))
                .accessibilityHidden(true)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.72))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 0.5)
        }
    }

    private func close() {
        if let quickSettingsNavigation { quickSettingsNavigation.close() }
        else { dismiss() }
    }
}

private struct LyricsSearchGlassFieldSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if reduceTransparency {
            content
                .background(Color(uiColor: .secondarySystemBackground), in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5) }
        } else if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.5) }
        }
    }
}

private struct LyricsPreviewView: View {
    @Bindable var coordinator: LyricsCoordinator
    let candidate: LyricCandidate
    var onApply: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var previewProbeState: CandidateProbeState {
        if let preview = coordinator.preview, preview.candidate.id == candidate.id {
            let isInstrumental = preview.isInstrumental
            return .ready(
                CandidateLyricFeatures(
                    hasWordTiming: !isInstrumental && preview.precision == .word && preview.wordTimedLineRatio > 0,
                    hasTranslation: !isInstrumental && preview.translationCoverage > 0,
                    isInstrumental: isInstrumental
                )
            )
        }
        return coordinator.candidateProbes[candidate.id] ?? (coordinator.isPreviewing ? .probing : .idle)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(candidate.title)
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text(candidate.source.name + " · " + candidate.artists.joined(separator: ", "))
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.72))
                        LyricsCandidateBadgesView(score: candidate.score, probeState: previewProbeState)
                            .padding(.top, 2)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(reduceTransparency ? Color(uiColor: .secondarySystemBackground) : .white.opacity(0.09))
                }
                if coordinator.isPreviewing {
                    ProgressView("lyrics.preview.loading")
                        .tint(.white)
                        .listRowBackground(Color.clear)
                }
                if let error = coordinator.previewError {
                    Text(error)
                        .foregroundStyle(.white.opacity(0.8))
                        .listRowBackground(reduceTransparency ? Color(uiColor: .secondarySystemBackground) : .white.opacity(0.09))
                }
                if let preview = coordinator.preview, preview.candidate.id == candidate.id {
                    if preview.isInstrumental {
                        Text("lyrics.status.instrumental")
                            .foregroundStyle(.white.opacity(0.84))
                            .listRowBackground(reduceTransparency ? Color(uiColor: .secondarySystemBackground) : .white.opacity(0.09))
                    }
                    ForEach(preview.lines) { line in
                        Group {
                            if AppDiagnosticsVisibility.shared.isUnlocked {
                                LyricDiagnosticRow(line: line)
                            } else {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(line.text)
                                        .foregroundStyle(.white)
                                    if !line.translation.isEmpty {
                                        Text(line.translation)
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.68))
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .listRowBackground(reduceTransparency ? Color(uiColor: .secondarySystemBackground) : .white.opacity(0.06))
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .navigationTitle("lyrics.preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.done") { dismiss() }.keyboardShortcut(.cancelAction) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("lyrics.apply") { coordinator.applyPreview(); dismiss(); onApply() }
                        .disabled(coordinator.preview?.candidate.id != candidate.id || coordinator.isPreviewing)
                        .accessibilityIdentifier("lyricsApply")
                }
            }
            .task { coordinator.preview(candidate) }
            .onDisappear { coordinator.cancelPreview() }
            .onChange(of: coordinator.track?.spotifyID) { _, _ in dismiss() }
        }
        .presentationBackground { LyricsSearchBlurBackdrop() }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }
}

struct LyricsSettingsView: View {
    @Bindable var coordinator: LyricsCoordinator
    @Environment(\.lyricsQuickSettingsNavigation) private var quickSettingsNavigation
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var draft = LyricsSettings()
    @State private var editMode: EditMode = .inactive
    @State private var confirm: DestructiveAction?
    private enum DestructiveAction { case cache, matches }

    var body: some View {
        List {
            Section {
                Toggle(isOn: $draft.enabled.hapticSelection()) {
                    SettingsIconToggleLabel(title: "lyrics.enabled", icon: "quote.bubble", color: MusicProductStyle.accent)
                }
                .modifier(LyricsListRowStyle(background: rowCardFill))

                NavigationLink {
                    AppleLyricsSettingsView(coordinator: coordinator)
                        .toolbar(.visible, for: .navigationBar)
                } label: {
                    HStack(spacing: 12) {
                        SettingsIconBadge(systemImage: "music.note", color: MusicServiceID.appleMusic.brandColor)
                        Text("lyrics.apple.settings")
                            .font(.body)
                    }
                }
                .modifier(LyricsListRowStyle(background: rowCardFill))
            }

            Section {
                ForEach(draft.priority) { source in
                    Text(source.name)
                        .font(.body)
                        .frame(minHeight: 44, alignment: .leading)
                        .modifier(LyricsListRowStyle(background: rowCardFill))
                }
                .onMove { from, to in draft.priority.move(fromOffsets: from, toOffset: to) }
            } header: { sectionTitle("lyrics.priority") }

            Section {
                Toggle("lyrics.cache.enabled", isOn: $draft.cacheEnabled.hapticSelection())
                    .modifier(LyricsListRowStyle(background: rowCardFill))
                Stepper(value: $draft.refreshDays, in: 0 ... 3650) {
                    LabeledContent("lyrics.cache.days", value: draft.refreshDays.formatted())
                        .monospacedDigit()
                }
                .modifier(LyricsListRowStyle(background: rowCardFill))
            } header: { sectionTitle("lyrics.cache") }
            .accessibilityIdentifier("lyricsSettingsCacheControls")

            if coordinator.track != nil {
                Section {
                    trackOffsetCard
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(rowCardFill)
                }
            }

            Section {
                Button(role: .destructive) { confirm = .cache } label: {
                    HStack(spacing: 12) {
                        SettingsIconBadge(systemImage: "trash", color: .red)
                        Text("lyrics.cache.clear")
                            .foregroundStyle(.red)
                    }
                }
                .modifier(LyricsListRowStyle(background: rowCardFill))

                Button(role: .destructive) { confirm = .matches } label: {
                    HStack(spacing: 12) {
                        SettingsIconBadge(systemImage: "arrow.counterclockwise", color: .red)
                        Text("lyrics.matches.reset")
                            .foregroundStyle(.red)
                    }
                }
                .modifier(LyricsListRowStyle(background: rowCardFill))
            } header: { sectionTitle("lyrics.maintenance") }

            if let warning = coordinator.cacheWarning {
                Section {
                    Text(warning)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .modifier(LyricsListRowStyle(background: rowCardFill))
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(18)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
        .background {
            if quickSettingsNavigation == nil { Color(uiColor: .systemGroupedBackground).ignoresSafeArea() }
        }
        .accessibilityIdentifier("lyricsSettingsList")
        .navigationTitle("lyrics.settings")
        .lyricsQuickSettingsDestination("lyrics.settings", showsEditButton: true)
        .toolbar { if quickSettingsNavigation == nil { EditButton() } }
        .environment(\.editMode, $editMode)
        .onAppear { draft = coordinator.settings }
        .onChange(of: draft) { _, value in coordinator.updateSettings(value) }
        .confirmationDialog("lyrics.confirm", isPresented: Binding(get: { confirm != nil }, set: {
            if !$0 {
                confirm = nil
            }
        })) {
            if confirm == .cache {
                Button("lyrics.cache.clear", role: .destructive) { coordinator.clearCache(); confirm = nil }
            }
            if confirm == .matches {
                Button("lyrics.matches.reset", role: .destructive) { coordinator.resetMatches(); confirm = nil }
            }
        } message: { Text(LocalizedStringKey(confirm == .cache ? "lyrics.cache.clear.help" : "lyrics.matches.reset.help")) }
    }

    private var rowCardFill: Color {
        if quickSettingsNavigation != nil {
            return reduceTransparency ? Color(uiColor: .secondarySystemBackground) : .white.opacity(0.09)
        }
        return Color(uiColor: .secondarySystemGroupedBackground)
    }

    private var trackOffsetCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("lyrics.offset")
                    .font(.body)
                Spacer(minLength: 8)
                Text(String(format: "%+.1f s", coordinator.selection.offset))
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .accessibilityIdentifier("lyricsSettingsOffsetReadout")
            }

            Slider(
                value: Binding(get: { coordinator.selection.offset }, set: { coordinator.setOffset($0) }),
                in: -10 ... 10, step: 0.1
            )
            .accessibilityLabel(Text("lyrics.offset"))
            .accessibilityIdentifier("lyricsSettingsOffsetSlider")

            HStack(spacing: 8) {
                offsetStepButton("−0.1 s", delta: -0.1)
                    .accessibilityLabel(Text("lyrics.offset.minus"))
                offsetStepButton("+0.1 s", delta: 0.1)
                    .accessibilityLabel(Text("lyrics.offset.plus"))
                Spacer(minLength: 4)
                Button {
                    coordinator.setOffset(0)
                } label: {
                    Label("lyrics.offset.zero", systemImage: "arrow.counterclockwise")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(MusicProductStyle.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(MusicProductStyle.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityIdentifier("lyricsSettingsOffsetReset")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func offsetStepButton(_ title: String, delta: Double) -> some View {
        Button {
            coordinator.setOffset(coordinator.selection.offset + delta)
        } label: {
            Text(title)
                .font(.footnote.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct LyricsListRowStyle: ViewModifier {
    let background: Color

    func body(content: Content) -> some View {
        content
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowSeparatorTint(Color.primary.opacity(0.09))
            .listRowBackground(background)
    }
}

private struct AppleLyricsSettingsView: View {
    @Bindable var coordinator: LyricsCoordinator
    @State private var storefront = ""
    @State private var language = ""
    @State private var media = ""
    @State private var manual = ""
    @State private var feedback = ""
    @State private var automatic = ""
    @State private var hasMedia = false
    @State private var hasManual = false
    @State private var busy = false
    @State private var deleting: String?

    var body: some View {
        SettingsPage {
            SettingsSection("lyrics.apple.region") {
                SettingsGroup {
                    TextField("lyrics.apple.storefront", text: $storefront)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                    SettingsDivider(inset: 16)
                    TextField("lyrics.apple.language", text: $language)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                    SettingsDivider()
                    SettingsTextButton(title: "lyrics.save", icon: "checkmark", iconColor: MusicProductStyle.accent, inGroup: true) {
                        var settings = coordinator.settings; settings.storefront = storefront; settings.language = language
                        coordinator.updateSettings(settings); storefront = coordinator.settings.storefront; language = coordinator.settings.language
                    }
                }
            }

            SettingsSection("lyrics.apple.account") {
                SettingsGroup {
                    SecureField("media-user-token", text: $media)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                    SettingsDivider(inset: 16)
                    SettingsInfoRow(
                        title: "media-user-token",
                        value: String(localized: hasMedia ? "lyrics.credential.saved" : "lyrics.credential.empty"),
                        valueColor: hasMedia ? MusicProductStyle.accent : .secondary
                    )
                    SettingsDivider()
                    SettingsTextButton(title: "lyrics.credential.saveMedia", icon: "checkmark", iconColor: MusicProductStyle.accent, inGroup: true) {
                        perform { try coordinator.apple?.credentials.saveMedia(media); media = "" }
                    }
                    .disabled(media.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    SettingsDivider()
                    SettingsTextButton(title: "lyrics.credential.deleteMedia", icon: "trash", role: .destructive, inGroup: true) {
                        deleting = "media"
                    }
                }
            }

            SettingsSection("lyrics.apple.bearer") {
                SettingsGroup {
                    Text(automatic)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    SettingsDivider()
                    SettingsTextButton(title: "lyrics.apple.discover", icon: "arrow.clockwise", iconColor: MusicProductStyle.accent, inGroup: true) {
                        busy = true
                        Task {
                            defer { busy = false; refreshStatus() }
                            do { _ = try await coordinator.apple?.bearer(force: true); feedback = NSLocalizedString("lyrics.apple.discovered", comment: "") }
                            catch { feedback = LyricsCoordinator.safeError(error) }
                        }
                    }
                    .disabled(busy)
                    SettingsDivider()
                    SettingsTextButton(title: "lyrics.apple.clearAutomatic", icon: "trash", role: .destructive, inGroup: true) {
                        deleting = "automatic"
                    }
                    SettingsDivider(inset: 16)
                    SecureField("Authorization Bearer", text: $manual)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                    SettingsDivider(inset: 16)
                    SettingsInfoRow(
                        title: "Authorization Bearer",
                        value: String(localized: hasManual ? "lyrics.credential.saved" : "lyrics.credential.empty"),
                        valueColor: hasManual ? MusicProductStyle.accent : .secondary
                    )
                    SettingsDivider()
                    SettingsTextButton(title: "lyrics.credential.saveManual", icon: "checkmark", iconColor: MusicProductStyle.accent, inGroup: true) {
                        perform { try coordinator.apple?.credentials.saveManual(manual); manual = "" }
                    }
                    .disabled(manual.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    SettingsDivider()
                    SettingsTextButton(title: "lyrics.credential.deleteManual", icon: "trash", role: .destructive, inGroup: true) {
                        deleting = "manual"
                    }
                }
            }

            SettingsSection("lyrics.apple.diagnostics") {
                SettingsGroup {
                    SettingsTextButton(title: "lyrics.apple.testCatalog", icon: "stethoscope", iconColor: MusicProductStyle.accent, inGroup: true) {
                        Task { await coordinator.testApple(account: false) }
                    }
                    SettingsDivider()
                    SettingsTextButton(title: "lyrics.apple.testAccount", icon: "person.crop.circle.badge.checkmark", iconColor: MusicServiceID.appleMusic.brandColor, inGroup: true) {
                        Task { await coordinator.testApple(account: true) }
                    }
                    if coordinator.isTestingApple {
                        SettingsDivider(inset: 16)
                        HStack {
                            ProgressView()
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    SettingsDivider(inset: 16)
                    Text(coordinator.appleStatus)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    if !feedback.isEmpty {
                        SettingsDivider(inset: 16)
                        Text(feedback)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                    }
                    SettingsDivider()
                    SettingsTextButton(title: "lyrics.credential.deleteAll", icon: "trash", role: .destructive, inGroup: true) {
                        deleting = "all"
                    }
                }
            }
            .disabled(coordinator.isTestingApple || busy)
        }
        .navigationTitle("lyrics.apple.settings")
        .onAppear { storefront = coordinator.settings.storefront; language = coordinator.settings.language; refreshStatus() }
        .onDisappear { media = ""; manual = "" }
        .confirmationDialog("lyrics.confirm", isPresented: Binding(get: { deleting != nil }, set: {
            if !$0 {
                deleting = nil
            }
        })) {
            Button("lyrics.delete", role: .destructive) {
                perform {
                    switch deleting {
                    case "media": try coordinator.apple?.credentials.saveMedia("")
                    case "manual": try coordinator.apple?.credentials.saveManual("")
                    case "automatic": try coordinator.apple?.credentials.clearAutomatic()
                    default: try coordinator.apple?.credentials.clearAll()
                    }
                }
                deleting = nil
            }
        } message: { Text("lyrics.credential.delete.help") }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action(); feedback = NSLocalizedString("lyrics.saved", comment: "") }
        catch { feedback = LyricsCoordinator.safeError(error) }
        coordinator.credentialsChanged(); refreshStatus()
    }

    private func refreshStatus() {
        hasMedia = (try? coordinator.apple?.credentials.mediaToken()) != nil
        hasManual = (try? coordinator.apple?.credentials.manualToken()) != nil
        if let info = try? coordinator.apple?.credentials.cachedBearer() {
            automatic = NSLocalizedString("lyrics.apple.expires", comment: "") + " " + info.expiration.formatted()
        } else {
            automatic = NSLocalizedString("lyrics.apple.noAutomatic", comment: "")
        }
    }
}
