import Foundation

enum NetEaseQueueStore {
    static func read(_ account: String, defaults: UserDefaults, includeFile: Bool)
        -> (queue: NetEaseQueueState, radio: NetEaseRadioState?) {
        let decoder = JSONDecoder()
        if let data = defaults.data(forKey: "netease.radio.v1." + account),
           let radio = try? decoder.decode(NetEaseRadioState.self, from: data), radio.isValid {
            return (radio.radio, radio)
        }
        func decode(_ data: Data?) -> NetEaseQueueState? {
            guard let data, let state = try? decoder.decode(NetEaseQueueState.self, from: data),
                  state.entries.count <= 10_000 else { return nil }
            return state
        }
        if includeFile, let url = queueFileURL(account: account),
           let saved = decode(try? Data(contentsOf: url)) { return (saved, nil) }
        return (decode(defaults.data(forKey: "netease.queue.v1." + account)) ?? .init(), nil)
    }

    static func write(_ data: Data, to url: URL) -> Bool {
        var dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
            try Task.checkCancellation()
            try data.write(to: url, options: .atomic)
            return true
        } catch { return false }
    }

    static func queueFileURL(account: String) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let sanitized = account.replacingOccurrences(of: "/", with: "_")
        return base.appendingPathComponent("NetEaseQueue", isDirectory: true)
            .appendingPathComponent("\(sanitized).json")
    }
}
