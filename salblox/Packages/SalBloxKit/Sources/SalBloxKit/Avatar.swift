import Foundation

public struct Look: Equatable, Sendable {
    public var definition: String
    public var image: String?
    public var obj: String
    public var mtl: String
    public var textures: [String]
    public var drawingsLeft: Int?
    public var resetIn: Int
    /// The avatar's own animation package, by locomotion slot ("Idle", "Walk", …) → asset id.
    /// Roblox reports these as ordinary worn assets (types 48…55); the service pulls the idle out
    /// so a copied skin keeps the animation it was wearing instead of silently losing it.
    public var animations: [String: Int64]
}

/// One animation, exactly as the service reads it out of Roblox's asset: a key per bone, each
/// `[time, x, y, z, qx, qy, qz, qw]` in studs and seconds, local to the bone's parent.
public struct AnimationClip: Codable, Sendable, Equatable {
    public struct Bone: Codable, Sendable, Equatable {
        public var name: String
        public var keys: [[Float]]
    }
    public var name: String?
    public var duration: Float
    public var loop: Bool
    public var bones: [Bone]
    public var assetId: Int64?

    public var isPlayable: Bool { duration > 0 && bones.contains { $0.keys.count > 1 } }
    /// Every bone the clip poses, so the view can tell an R15 clip from an R6 one before binding it.
    public var boneNames: Set<String> { Set(bones.map(\.name)) }
}

extension Parse {
    public static func look(_ data: Data) -> Look? {
        guard let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let body = d["definition"], JSONSerialization.isValidJSONObject(body),
              let definition = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]),
              let model = d["model"] as? [String: Any],
              let obj = model["obj"] as? String, let mtl = model["mtl"] as? String,
              let textures = model["textures"] as? [String] else { return nil }
        let budget = d["budget"] as? [String: Any]
        return Look(definition: String(decoding: definition, as: UTF8.self), image: d["image"] as? String,
                    obj: obj, mtl: mtl, textures: textures,
                    drawingsLeft: (budget?["left"] as? Int).map { $0 / 2 }, resetIn: budget?["resetIn"] as? Int ?? 0,
                    animations: animations(in: body) ?? animations(in: d) ?? [:])
    }

    /// `{"animations": {"Idle": 2510235063}}` — inside the definition (an outfit carries it on) or
    /// beside it (a live avatar answer). Anything else is ignored, never guessed.
    public static func animations(in object: Any) -> [String: Int64]? {
        let source = (object as? [String: Any])?["animations"] ?? object
        guard let rows = source as? [String: Any] else { return nil }
        var out: [String: Int64] = [:]
        for (slot, value) in rows {
            if let n = (value as? NSNumber)?.int64Value, n > 0 { out[slot] = n }
        }
        return out.isEmpty ? nil : out
    }

    public static func lookError(_ data: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
    }

    /// `GET /anim` answers either the clip itself or `{"assetId":…, "name":…, "clip":{…}}`.
    public static func clip(_ data: Data) -> AnimationClip? {
        struct Wrapper: Decodable {
            let assetId: Int64?
            let name: String?
            let clip: AnimationClip?
        }
        if let w = try? JSONDecoder().decode(Wrapper.self, from: data), let clip = w.clip, clip.isPlayable {
            return clip
        }
        if let clip = try? JSONDecoder().decode(AnimationClip.self, from: data), clip.isPlayable {
            return clip
        }
        return nil
    }
}

public func lookRequest(user: String) -> Data {
    (try? JSONSerialization.data(withJSONObject: ["user": user])) ?? Data()
}

public func lookRequest(definition: String?, wear items: [Item]) -> Data {
    let base = definition.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } ?? NSNull()
    // The on-disk look cache is keyed by these exact bytes. Sorted keys and a sorted wear list mean
    // the same outfit always hashes the same — an unsorted dictionary order is how a cache that
    // exists stops hitting between launches.
    let wear = items.map { ["id": $0.id, "bundle": $0.bundle] as [String: Any] }
        .sorted { (($0["id"] as? Int64) ?? 0) < (($1["id"] as? Int64) ?? 0) }
    return (try? JSONSerialization.data(withJSONObject: ["base": base, "wear": wear], options: [.sortedKeys])) ?? Data()
}

public enum Build {
    public static let ranges: [(key: String, name: String, min: Double, max: Double)] = [
        ("height", "Height", 0.9, 1.05), ("width", "Width", 0.7, 1.0), ("head", "Head", 0.95, 1.0),
        ("proportion", "Proportions", 0, 1), ("bodyType", "Body Type", 0, 1),
    ]
    public static let skins = ["#5A4C42", "#7C5C46", "#AF9483", "#CC8E69", "#EAB892", "#564236", "#694028", "#BC9B5D", "#C7AC78", "#D7C59A",
                               "#957977", "#A34B4B", "#DA867A", "#FFC9C9", "#FF98DC", "#74869D", "#527CAE", "#80BBDC", "#B1A7FF", "#A75E9B",
                               "#008F9C", "#5B9A4C", "#7C9C6B", "#A1C48C", "#E29B40", "#F5CD30", "#F8D96D", "#635F62", "#CDCDCD", "#F8F8F8"]
    static let parts = ["headColor", "torsoColor", "rightArmColor", "leftArmColor", "rightLegColor", "leftLegColor"]

    private static func object(_ definition: String?) -> [String: Any] {
        definition.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
    }

    public static func scale(_ key: String, in definition: String?) -> Double {
        let r = ranges.first { $0.key == key }
        let v = (object(definition)["scales"] as? [String: Any])?[key] as? Double ?? (key == "proportion" || key == "bodyType" ? 0 : 1)
        return min(max(v, r?.min ?? v), r?.max ?? v)
    }

    public static func skin(in definition: String?) -> String? {
        ((object(definition)["bodyColors"] as? [String: Any])?["headColor"] as? String)?.uppercased()
    }

    public static func setting(_ key: String, to value: Double, in definition: String?) -> String {
        guard let r = ranges.first(where: { $0.key == key }) else { return definition ?? "{}" }
        var o = object(definition), scales = o["scales"] as? [String: Any] ?? [:]
        scales[key] = (min(max(value, r.min), r.max) * 100).rounded() / 100
        o["scales"] = scales
        return text(o)
    }

    public static func painting(_ hex: String, in definition: String?) -> String {
        var o = object(definition), colors = o["bodyColors"] as? [String: Any] ?? [:]
        for p in parts { colors[p] = hex.uppercased() }
        o["bodyColors"] = colors
        return text(o)
    }

    public static func key(_ definition: String?) -> String {
        let o = object(definition)
        let colors = (o["bodyColors"] as? [String: Any] ?? [:]).map { "\($0.key)=\(String(describing: $0.value).uppercased())" }
        let scales = (o["scales"] as? [String: Any] ?? [:]).map { "\($0.key)=\(((($0.value as? Double) ?? 0) * 100).rounded() / 100)" }
        return (colors + scales).sorted().joined(separator: ";")
    }

    private static func text(_ o: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

public func drawSignature(_ items: [Item], _ definition: String?) -> String {
    wearSignature(items) + "|" + Build.key(definition)
}

public func wearSignature(_ items: [Item]) -> String {
    items.filter { $0.wearing && !$0.isBackground }.map { ($0.bundle ? "b" : "") + "\($0.id)" }.sorted().joined(separator: ",")
}
