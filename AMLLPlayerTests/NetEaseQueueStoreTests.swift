import Foundation
import XCTest
@testable import AMLLPlayer

final class NetEaseQueueStoreTests: XCTestCase {
    func testRestoresLegacyQueueAndRejectsCorruptData() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "netease.queue.v1.test"
        var state = NetEaseQueueState()
        state.position = 12.75
        defaults.set(try JSONEncoder().encode(state), forKey: key)
        XCTAssertEqual(NetEaseQueueStore.read("test", defaults: defaults, includeFile: false).queue.position, 12.75)
        XCTAssertEqual(NetEaseQueueStore.read("other", defaults: defaults, includeFile: false).queue.position, 0)
        defaults.set(Data([1, 2]), forKey: key)
        XCTAssertEqual(NetEaseQueueStore.read("test", defaults: defaults, includeFile: false).queue.position, 0)
    }
}
