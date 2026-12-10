import SwiftUI
import SalBloxKit

/// Every picture on screen — item art, headshots, backdrops — comes through here.
///
/// `URLSession` + `UIImage`, not `AsyncImage`: the shelf asks for 40+ links at once and the same
/// tile comes back after a scroll, so the cache has to be shared and the download has to survive
/// being cancelled. `URLCache.shared` is already 200 MB on disk (SalBloxApp), which is what makes a
/// second launch paint without the network.
///
/// A dead link is not silent any more: the first three failures write their own line to
/// `Documents/probe.log`, and a whole shelf of them rolls up into one line every 20 — so a screen
/// full of placeholders can be explained from the phone (`Files → SalBlox → probe.log`) instead of
/// guessed at.
actor Pictures {
    static let shared = Pictures()
    static let kept: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()
    private var loading: [String: Task<(image: UIImage?, why: String), Never>] = [:]
    private var failures = 0
    private var told: Set<String> = []

    func image(_ link: String) async -> UIImage? {
        if let have = Self.kept.object(forKey: link as NSString) { return have }
        if let running = loading[link] { return (await running.value).image }
        let task = Task<(image: UIImage?, why: String), Never> {
            guard let url = URL(string: link) else { return (nil, "the link is not a URL") }
            var why = "no attempt answered"
            for attempt in 0..<2 {
                if attempt > 0 { try? await Task.sleep(for: .seconds(1.5)) }
                do {
                    let (data, reply) = try await URLSession.shared.data(from: url)
                    let code = (reply as? HTTPURLResponse)?.statusCode ?? -1
                    if code == 200, let image = UIImage(data: data) { return (image, "") }
                    why = code == 200 ? "\(data.count) bytes are not an image" : "HTTP \(code)"
                } catch {
                    why = error.localizedDescription
                }
            }
            return (nil, why)
        }
        loading[link] = task
        let (image, why) = await task.value
        loading[link] = nil
        if let image { Self.kept.setObject(image, forKey: link as NSString) } else { note(link, why) }
        return image
    }

    /// The first three dead links are the ones worth reading; the rest is one line per twenty.
    private func note(_ link: String, _ why: String) {
        failures += 1
        if !told.contains(link), told.count < 3 {
            told.insert(link)
            Probe.say("picture: FAILED \(link) — \(why)")
        } else if failures % 20 == 0 {
            Probe.say("picture: \(failures) loads failed so far (last: \(why))")
        }
    }
}
