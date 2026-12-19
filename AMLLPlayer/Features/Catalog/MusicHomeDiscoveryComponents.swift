import SwiftUI

/// Time-aware editorial greeting paired with a compact Liquid Glass badge.
enum MusicHomeGreeting {
    static func text(for date: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5 ..< 12: return String(localized: "早安 · 开启今日旋律")
        case 12 ..< 18: return String(localized: "午后 · 听点舒心好歌")
        case 18 ..< 23: return String(localized: "傍晚 · 沉浸专属氛围")
        default: return String(localized: "深夜 · 与好音乐同行")
        }
    }
}

/// Floating Liquid Glass discovery search bar on Home that smoothly jumps to and focuses the Search tab.
struct MusicHomeDiscoveryBar: View {
    let serviceTitle: String
    let accentColor: Color
    let onTap: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            AppHaptics.shared.play(.selection)
            onTap()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(colorScheme == .dark ? 0.28 : 0.14))
                        .frame(width: 32, height: 32)
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(colorScheme == .dark ? .white : accentColor)
                }

                Text("搜索 \(serviceTitle) 歌曲、歌手、氛围…")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                    Text("新发现")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(colorScheme == .dark ? .white : accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    accentColor.opacity(colorScheme == .dark ? 0.26 : 0.12),
                    in: Capsule()
                )
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .frame(minHeight: 50)
            .contentShape(Capsule())
        }
        .buttonStyle(MusicTactilePressStyle(pressedScale: 0.985))
        .musicLiquidGlass(in: Capsule(), interactive: true)
        .shadow(color: accentColor.opacity(colorScheme == .dark ? 0.22 : 0.08), radius: 14, y: 6)
        .accessibilityIdentifier("homeDiscoverySearchBar")
    }
}

/// Quick taste & mood pills tailored to the active music provider.
struct MusicHomeMoodPill: Identifiable, Equatable {
    let id: String
    let title: String
    let symbol: String
    let targetSectionID: String?
    let searchPrefill: String?
    let startsPersonalFM: Bool
}

struct MusicHomeMoodPillsStrip: View {
    let pills: [MusicHomeMoodPill]
    let accentColor: Color
    let onSelect: (MusicHomeMoodPill) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            MusicLiquidGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(pills) { pill in
                        Button {
                            AppHaptics.shared.play(.controlTap)
                            onSelect(pill)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: pill.symbol)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(pill.startsPersonalFM ? accentColor : .primary.opacity(0.85))
                                Text(pill.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(MusicTactilePressStyle(pressedScale: 0.95))
                        .musicLiquidGlass(in: Capsule(), interactive: true, tint: pill.startsPersonalFM ? accentColor.opacity(0.18) : nil)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    static func make(service: MusicServiceID, sections: [MusicHomeSection], connected: Bool) -> [MusicHomeMoodPill] {
        var result: [MusicHomeMoodPill] = []
        if service == .netease && connected {
            result.append(.init(id: "fm", title: String(localized: "私人 FM"), symbol: "dot.radiowaves.left.and.right", targetSectionID: nil, searchPrefill: nil, startsPersonalFM: true))
        }
        for section in sections {
            switch section.query {
            case .catalog(.collection(.dailySongs)):
                result.append(.init(id: section.id, title: String(localized: "每日推荐"), symbol: "sun.max.fill", targetSectionID: section.id, searchPrefill: nil, startsPersonalFM: false))
            case .recommendations, .catalog(.collection(.recommendations)):
                result.append(.init(id: section.id, title: String(localized: "为你推荐"), symbol: "sparkles", targetSectionID: section.id, searchPrefill: nil, startsPersonalFM: false))
            case .catalog(.collection(.recent)):
                result.append(.init(id: section.id, title: String(localized: "最近播放"), symbol: "clock.fill", targetSectionID: section.id, searchPrefill: nil, startsPersonalFM: false))
            case let .mood(category):
                let icon = category == "放松" ? "leaf.fill" : (category == "快乐" ? "face.smiling.fill" : "cloud.rain.fill")
                result.append(.init(id: section.id, title: category, symbol: icon, targetSectionID: section.id, searchPrefill: nil, startsPersonalFM: false))
            case .catalog(.collection(.charts)):
                result.append(.init(id: section.id, title: String(localized: "排行榜"), symbol: "chart.bar.fill", targetSectionID: section.id, searchPrefill: nil, startsPersonalFM: false))
            case .replay:
                result.append(.init(id: section.id, title: String(localized: "年度回顾"), symbol: "star.circle.fill", targetSectionID: section.id, searchPrefill: nil, startsPersonalFM: false))
            case .personalStation:
                result.append(.init(id: section.id, title: String(localized: "专属电台"), symbol: "radio.fill", targetSectionID: section.id, searchPrefill: nil, startsPersonalFM: false))
            default:
                break
            }
            if result.count >= 6 { break }
        }
        return result
    }
}

/// Compact 2-row horizontal quick-picks strip aggregating playable tracks for instant listening.
struct MusicHomeQuickPicksShelf: View {
    @Bindable var model: AppModel
    let rows: [MusicCatalogRow]
    let width: CGFloat
    @State private var failure: String?
    @State private var login = false
    @State private var choosing: MusicCatalogItem?

    var body: some View {
        let displayed = Array(rows.prefix(8))
        if !displayed.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("你的偏好 · 即点即听")
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                }
                .padding(.horizontal, 20)

                let columns = stride(from: 0, to: displayed.count, by: 2).map { start in
                    Array(displayed[start ..< min(displayed.count, start + 2)])
                }
                let columnWidth = min(310, max(230, width * 0.72))

                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { _, pair in
                            VStack(spacing: 10) {
                                ForEach(pair) { row in
                                    quickTile(row)
                                }
                            }
                            .frame(width: columnWidth)
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
            .sheet(isPresented: $login) { MusicLoginSheet(model: model, service: model.selectedMusicService) }
            .sheet(item: $choosing) { item in
                if item.service == .netease { NetEasePlaylistChooser(model: model, item: item) }
                else { AppleMusicPlaylistChooser(model: model, item: item) }
            }
            .alert("播放未完成", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好", role: .cancel) { failure = nil }
            } message: { Text(failure ?? "") }
        }
    }

    private func quickTile(_ row: MusicCatalogRow) -> some View {
        let isPlaying = MusicTrackNowPlayingMatcher.isPlaying(row.item, snapshot: model.playbackSnapshot)
        return HStack(spacing: 4) {
            Button {
                AppHaptics.shared.play(.controlTap)
                guard model.isConnected(to: row.item.service) else { login = true; return }
                Task {
                    do { try await model.playCatalog(row.item) }
                    catch is CancellationError {} catch { failure = error.localizedDescription }
                }
            } label: {
                HStack(spacing: 12) {
                    CatalogArtwork(url: row.item.artworkURL, size: 48, isArtist: false)
                        .shadow(color: .black.opacity(0.14), radius: 6, y: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(row.item.name)
                                .font(.subheadline.weight(isPlaying ? .bold : .semibold))
                                .foregroundStyle(isPlaying ? MusicProductStyle.accent : .primary)
                                .lineLimit(1)
                            if row.item.isExplicit { MusicExplicitBadge() }
                        }
                        if !row.item.subtitle.isEmpty {
                            Text(row.item.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(MusicTactilePressStyle(pressedScale: 0.975))

            if row.item.canPlay {
                Button {
                    AppHaptics.shared.play(.controlTap)
                    guard model.isConnected(to: row.item.service) else { login = true; return }
                    Task {
                        do { try await model.playCatalog(row.item) }
                        catch is CancellationError {} catch { failure = error.localizedDescription }
                    }
                } label: {
                    Image(systemName: isPlaying ? "waveform" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(MusicProductStyle.accent)
                        .frame(width: 28, height: 28)
                        .background(MusicProductStyle.accent.opacity(0.12), in: Circle())
                        .frame(width: 34, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MusicTactilePressStyle(pressedScale: 0.90))
                .accessibilityLabel(Text("player.play") + Text(" " + row.item.name))
            }

            if row.item.kind == .track {
                TrackMoreMenuButton(model: model, item: row.item, compactHeight: 44)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .musicLiquidGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
        .contextMenu {
            if row.item.kind == .track {
                TrackContextMenuContent(
                    model: model,
                    item: row.item,
                    onChoosePlaylist: { choosing = $0 },
                    onRequireLogin: { login = true },
                    onFailure: { failure = $0 }
                )
            } else {
                CatalogExternalLink(item: row.item)
            }
        }
    }
}

/// Apple Music style 3-row horizontal paged song columns shelf.
struct MusicHomeSongColumnsShelf: View {
    @Bindable var model: AppModel
    let rows: [MusicCatalogRow]
    let viewportWidth: CGFloat
    @State private var failure: String?
    @State private var login = false
    @State private var choosing: MusicCatalogItem?

    var body: some View {
        let displayed = Array(rows.prefix(12))
        let groups = stride(from: 0, to: displayed.count, by: 3).map { start in
            Array(displayed[start ..< min(displayed.count, start + 3)])
        }
        let columnWidth = min(340, max(256, viewportWidth - 52))

        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                    VStack(spacing: 0) {
                        ForEach(Array(group.enumerated()), id: \.element.id) { index, row in
                            if index > 0 {
                                Rectangle()
                                    .fill(Color.primary.opacity(0.09))
                                    .frame(height: 0.5)
                                    .padding(.leading, 60)
                            }
                            trackRow(row)
                        }
                    }
                    .frame(width: columnWidth)
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .sheet(isPresented: $login) { MusicLoginSheet(model: model, service: model.selectedMusicService) }
        .sheet(item: $choosing) { item in
            if item.service == .netease { NetEasePlaylistChooser(model: model, item: item) }
            else { AppleMusicPlaylistChooser(model: model, item: item) }
        }
        .alert("操作未完成", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private func trackRow(_ row: MusicCatalogRow) -> some View {
        let isPlaying = MusicTrackNowPlayingMatcher.isPlaying(row.item, snapshot: model.playbackSnapshot)
        return HStack(spacing: 4) {
            Button {
                AppHaptics.shared.play(.controlTap)
                guard model.isConnected(to: row.item.service) else { login = true; return }
                guard row.item.canPlay else { return }
                Task {
                    do { try await model.playCatalog(row.item) }
                    catch is CancellationError {} catch { failure = error.localizedDescription }
                }
            } label: {
                HStack(spacing: 12) {
                    CatalogArtwork(url: row.item.artworkURL, size: 48, isArtist: false)
                        .shadow(color: .black.opacity(0.10), radius: 4, y: 2)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(row.item.name)
                                .font(.body.weight(isPlaying ? .semibold : .medium))
                                .foregroundStyle(isPlaying ? MusicProductStyle.accent : .primary)
                                .lineLimit(1)
                            if row.item.isExplicit { MusicExplicitBadge() }
                        }
                        if !row.item.subtitle.isEmpty {
                            Text(row.item.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(MusicTactilePressStyle(pressedScale: 0.985))

            if row.item.canPlay {
                Button {
                    AppHaptics.shared.play(.controlTap)
                    guard model.isConnected(to: row.item.service) else { login = true; return }
                    Task {
                        do { try await model.playCatalog(row.item) }
                        catch is CancellationError {} catch { failure = error.localizedDescription }
                    }
                } label: {
                    Image(systemName: isPlaying ? "waveform" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(MusicProductStyle.accent)
                        .frame(width: 28, height: 28)
                        .background(MusicProductStyle.accent.opacity(0.12), in: Circle())
                        .frame(width: 34, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MusicTactilePressStyle(pressedScale: 0.90))
                .accessibilityLabel(Text("player.play") + Text(" " + row.item.name))
            }

            if row.item.kind == .track {
                TrackMoreMenuButton(model: model, item: row.item, compactHeight: 44)
            }
        }
        .contextMenu {
            if row.item.kind == .track {
                TrackContextMenuContent(
                    model: model,
                    item: row.item,
                    onChoosePlaylist: { choosing = $0 },
                    onRequireLogin: { login = true },
                    onFailure: { failure = $0 }
                )
            } else {
                if row.item.canPlay {
                    Button("播放", systemImage: "play.fill") {
                        Task {
                            do { try await model.playCatalog(row.item) }
                            catch is CancellationError {} catch { failure = error.localizedDescription }
                        }
                    }
                }
                CatalogExternalLink(item: row.item)
            }
        }
    }
}
