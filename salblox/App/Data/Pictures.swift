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

    /// The shelf asks for ~40 links at once. Firing 40 downloads and 40 texture uploads in the same
    /// instant stalls the main thread long enough that even the UI-test snapshot times out, and it
    /// is what gets an old phone (or rbxcdn) to answer 429 — six at a time paints the same shelf.
    private static let laneCount = 6
    private var lanes = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    private func takeLane() async {
        if lanes < Self.laneCount { lanes += 1; return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in waiting.append(c) }
        lanes += 1
    }

    private func freeLane() {
        lanes -= 1
        if lanes < Self.laneCount, !waiting.isEmpty { waiting.removeFirst().resume() }
    }

    /// Roblox's image host is not reachable from this phone's network — the same link answers 200
    /// from the service box — so every rbxcdn/thumbnails link is fetched through our own server
    /// (`GET /img?u=<link>`). Anything else, our own `/file/…` renders included, is asked for
    /// exactly as it came; the server rejects hosts that are not Roblox's, so no link is guessed.
    static func routed(_ link: String) -> String {
        guard let host = URL(string: link)?.host?.lowercased(),
              host == "tr.rbxcdn.com" || host.hasSuffix(".rbxcdn.com") || host == "thumbnails.roblox.com",
              !Roblox.service.isEmpty,
              var parts = URLComponents(string: Roblox.service + "/img") else { return link }
        parts.queryItems = [URLQueryItem(name: "u", value: link)]
        return parts.url?.absoluteString ?? link
    }

    func image(_ link: String) async -> UIImage? {
        if let have = Self.kept.object(forKey: link as NSString) { return have }
        if let running = loading[link] { return (await running.value).image }
        let via = Self.routed(link)
        await takeLane()
        let task = Task<(image: UIImage?, why: String), Never> {
            // The proxy first (that is the path that works from a phone that cannot see rbxcdn),
            // then the link itself — belt and braces if the service is down.
            var targets = [via]
            if via != link { targets.append(link) }
            var why = "no attempt answered"
            for target in targets {
                guard let url = URL(string: target) else { why = "the link is not a URL"; continue }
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
            }
            return (nil, via == link ? why : "\(why) via /img")
        }
        loading[link] = task
        let (image, why) = await task.value
        loading[link] = nil
        freeLane()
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
