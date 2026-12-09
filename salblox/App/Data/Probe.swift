import Foundation

/// A few lines on disk so a simulator run can say WHAT happened without a debugger attached.
///
/// The app's stdout never reaches the CI log, and the shots lane has nobody to ask: when the avatar
/// does not appear, the only useful question is "did firstRun call /me/wardrobe, and what came
/// back". The workflow copies `Documents/probe.log` out of the simulator's app container.
enum Probe {
    static func say(_ text: String) {
        #if DEBUG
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
        #endif
    }
}
