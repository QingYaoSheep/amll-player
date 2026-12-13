import ActivityKit
import Foundation

struct LockScreenLyricsAttributes: ActivityAttributes {
    struct Row: Codable, Hashable, Identifiable, Sendable {
        let id: Int
        var text: String
    }

    enum Status: String, Codable, Hashable, Sendable {
        case playing, paused, outOfSync, loading, unavailable
    }

    enum TextAlignment: String, Codable, Hashable, Sendable, CaseIterable {
        case center, leading
    }

    enum ScrollDirection: String, Codable, Hashable, Sendable {
        case none, forward, backward
    }

    struct ContentState: Codable, Hashable, Sendable {
        var track: Int
        var title: String
        var previous: Row?
        var current: Row?
        var next: Row?
        var status: Status
        var direction: ScrollDirection = .none
        var alignment: TextAlignment = .center
        var translation: String?
        var romanization: String?

        var rows: [Row] { [previous, current, next].compactMap { $0 } }
    }

    static let playerURL = URL(string: "amllplayer://lock-screen-lyrics")
}
