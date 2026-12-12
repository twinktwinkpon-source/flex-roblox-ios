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
}
