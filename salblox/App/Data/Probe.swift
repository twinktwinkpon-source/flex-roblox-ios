import Foundation

/// A few lines on disk so a run can say WHAT happened without a debugger attached.
///
/// This used to be DEBUG-only, and the shots lane was the only reader. The device is the only
/// place the cache and the download time can be measured — build 24's owner could not tell a
/// 15 s wear from a 2 s one because the shipping binary wrote nothing. It writes now: a handful
/// of short lines per install, in Documents/probe.log, which is also visible in Files.
enum Probe {
    /// Fire-and-forget upload to the avatar service: the owner's PC can read the phone's log
    /// without iTunes, and a build that misbehaves on the device still leaves the trail here.
    private static let remote = URL(string: "http://94.156.114.31:8099/probe")

    private static func ship(_ line: String) {
        guard let remote, !line.isEmpty else { return }
        var request = URLRequest(url: remote)
        request.httpMethod = "POST"
        request.httpBody = Data(line.utf8)
        request.timeoutInterval = 5
        URLSession.shared.dataTask(with: request).resume()
    }

    static func say(_ text: String) {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("probe.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = Data((stamp + " " + text + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: url)
        }
        ship(stamp + " " + text)
    }

    /// "1 234 ms" — the number the wear is judged by.
    static func ms(_ since: Date) -> String {
        "\(Int(Date().timeIntervalSince(since) * 1000)) ms"
    }

    /// The shots lane cannot ASK the app anything while its main thread is inside a 5 MB OBJ parse —
    /// a UI query fired then dies with "main thread busy for 30.0 s" (run 43 lost both tests that
    /// way, the parse taking over two minutes on a starved runner). So the app TELLS the lane when a
    /// figure has been built: one POST per dress to `<service>/stage`, `-uitest` only, fire-and-forget
    /// like `ship`. The lane's fixture counts them and the test waits for the builds to stop before it
    /// touches the accessibility tree at all — a fixed sleep cannot be right for a 3 s parse and a
    /// 120 s one at the same time.
    static func stage(_ version: Int) { beacon(version, tick: false) }

    /// …and one when the figure has actually been DRAWN again. The display link lives on the main run
    /// loop, so a rendered frame after a build is the only honest proof the app is idle — run 44's
    /// beacons stopped at 18:31:29 and the app did not tick again until 18:32:23, a minute in which
    /// every query the lane made would have timed out.
    static func tick(_ version: Int) { beacon(version, tick: true) }

    private static func beacon(_ version: Int, tick: Bool) {
        guard ProcessInfo.processInfo.arguments.contains("-uitest"),
              let url = URL(string: Roblox.service + "/stage") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data("{\"v\":\(version),\"tick\":\(tick)}".utf8)
        request.timeoutInterval = 5
        URLSession.shared.dataTask(with: request).resume()
    }
}
