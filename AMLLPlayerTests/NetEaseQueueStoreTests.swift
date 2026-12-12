import Foundation
import XCTest
@testable import AMLLPlayer

final class NetEaseQueueStoreTests: XCTestCase {
    func testFileRoundTripAndLegacyFallback() throws {
        let account = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: account))
        let url = try XCTUnwrap(NetEaseQueueStore.queueFileURL(account: account))
        defer {
            try? FileManager.default.removeItem(at: url)
            defaults.removePersistentDomain(forName: account)
        }
        var state = NetEaseQueueState()
        state.position = 5
        defaults.set(try JSONEncoder().encode(state), forKey: "netease.queue.v1." + account)
        state.position = 9
        XCTAssertTrue(NetEaseQueueStore.write(try JSONEncoder().encode(state), to: url))
        XCTAssertEqual(NetEaseQueueStore.read(account, defaults: defaults, includeFile: true).queue.position, 9)
        try Data([0]).write(to: url)
        XCTAssertEqual(NetEaseQueueStore.read(account, defaults: defaults, includeFile: true).queue.position, 5)
    }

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
