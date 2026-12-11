import Foundation
import SalBloxKit

/// Every animation the app has played, kept by asset id.
///
/// The service does the reading — an Animation asset is only a stub pointing at the KeyframeSequence,
/// and some of those are not public, so it uses the account cookie the phone does not have. It hands
/// back the clip as JSON; this keeps it on disk so the same skin costs no network next launch, and
/// keeps one request in flight per id so a shelf tapped twice does not fetch it twice.
actor AnimationLibrary {
    static let shared = AnimationLibrary()
    static let dir = Store.dir.appendingPathComponent("anims", isDirectory: true)

    private var kept: [String: AnimationClip] = [:]
    private var running: [String: Task<AnimationClip?, Never>] = [:]

    private static func file(_ key: String) -> URL {
        dir.appendingPathComponent(key.replacingOccurrences(of: "/", with: "-") + ".json")
    }

    private func stored(_ key: String) -> AnimationClip? {
        guard let data = try? Data(contentsOf: Self.file(key)),
              let clip = try? JSONDecoder().decode(AnimationClip.self, from: data), clip.isPlayable else { return nil }
        return clip
    }

    private func keep(_ key: String, _ clip: AnimationClip) {
        kept[key] = clip
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(clip) { try? data.write(to: Self.file(key), options: .atomic) }
    }

    /// A clip by the animation asset id the avatar was wearing.
    func clip(id: Int64) async -> AnimationClip? { await clip(key: "id/\(id)", path: "/anim?id=\(id)") }

    /// The idle of an animation package — what the Animations shelf lists is bundles, not assets.
    func clip(bundle: Int64) async -> AnimationClip? { await clip(key: "bundle/\(bundle)", path: "/anim?bundle=\(bundle)") }

    private func clip(key: String, path: String) async -> AnimationClip? {
        if let have = kept[key] { return have }
        if let have = stored(key) { kept[key] = have; return have }
        if let already = running[key] { return await already.value }
        let work = Task<AnimationClip?, Never> {
            guard let data = await Roblox.serviceGet(path, timeout: 40) else { return nil }
            return Parse.clip(data)
        }
        running[key] = work
        let clip = await work.value
        running[key] = nil
        if let clip { keep(key, clip) }
        return clip
    }
}
