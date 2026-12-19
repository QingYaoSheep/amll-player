import Foundation

enum MusicHomeQuery: Hashable, Sendable {
    case catalog(MusicCatalogQuery)
    case recommendations, recommendation(String)
    case personalStation, liveStations, replay, newAlbums, mood(String), recentTracks
    case replayView(String, String)
}

struct MusicHomeSection: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    var subtitle: String?
    let query: MusicHomeQuery
}

struct MusicReplaySummary: Hashable, Sendable {
    let year: String
    let sections: [MusicReplaySection]
}

struct MusicReplaySection: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let items: [MusicCatalogRow]
    var query: MusicHomeQuery?
    var next: URL?
}

struct MusicHomePage: Sendable {
    var items: [MusicCatalogRow] = []
    var next: URL?
    var total: Int?
    var groups: [MusicHomeSection] = []
    var groupPages: [String: MusicHomePage] = [:]
    var replay: MusicReplaySummary?

    init(_ page: MusicPage<MusicCatalogRow>) {
        items = page.items; next = page.next; total = page.total
    }
    init(items: [MusicCatalogRow] = [], next: URL? = nil, total: Int? = nil,
         groups: [MusicHomeSection] = [], groupPages: [String: MusicHomePage] = [:], replay: MusicReplaySummary? = nil) {
        self.items = items; self.next = next; self.total = total
        self.groups = groups; self.groupPages = groupPages; self.replay = replay
    }
}

@MainActor protocol MusicHomeProviding: MusicCatalogProviding {
    func homePage(_ query: MusicHomeQuery, next: URL?) async throws -> MusicHomePage
}

enum MusicHomeLayout {
    static func coverWidth(in width: CGFloat, largeText: Bool) -> CGFloat {
        if largeText { return min(260, max(180, width * 0.6)) }
        return min(200, max(132, (min(1120, width) - 64) / 2.25))
    }
    static func featuredWidth(in width: CGFloat, largeText: Bool) -> CGFloat {
        let nextPosterPeek: CGFloat = largeText ? 24 : 34
        return min(520, max(1, width - 20 - 12 - nextPosterPeek))
    }
    static func featuredHeight(for width: CGFloat) -> CGFloat {
        min(560, width * 1.18)
    }
}
