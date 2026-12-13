import SwiftUI
import Foundation
import SalBloxKit
import SceneKit
import UIKit
import CryptoKit
import simd

/// The avatar model, kept on disk per outfit.
///
/// The service draws a model per worn set and names its files after the content, so the app can
/// keep one folder per outfit and never ask again for a look it already has. "The same outfit" is
/// the fingerprint below: the sorted asset ids plus the body the person has. Two different looks
/// that happen to share an item list cannot collide.
enum ModelFiles {
    static let root = Store.dir.appendingPathComponent("models", isDirectory: true)
    private static let keyFile = Store.dir.appendingPathComponent("model.key")

    static var key: String? {
        guard let text = try? String(contentsOf: keyFile, encoding: .utf8) else { return nil }
        let k = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return k.isEmpty ? nil : k
    }

    static var dir: URL { root.appendingPathComponent(key ?? "none", isDirectory: true) }
    static var obj: URL { dir.appendingPathComponent("a.obj") }
    static var exists: Bool {
        FileManager.default.fileExists(atPath: obj.path)
            && FileManager.default.fileExists(atPath: dir.appendingPathComponent("done").path)
    }

    /// Sorted asset ids + body + the service's own content-addressed URLs.
    static func fingerprint(_ look: Look) -> String {
        var parts: [String] = []
        if let d = (try? JSONSerialization.jsonObject(with: Data(look.definition.utf8))) as? [String: Any] {
            let ids = (d["assets"] as? [[String: Any]] ?? [])
                .compactMap { ($0["id"] as? NSNumber)?.int64Value }.sorted()
            parts.append(ids.map(String.init).joined(separator: ","))
            for k in ["bodyColors", "scales", "playerAvatarType"] {
                if let v = d[k], let data = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys]) {
                    parts.append(String(decoding: data, as: UTF8.self))
                }
            }
        }
        parts.append(look.obj)
        parts.append(look.mtl)
        let digest = SHA256.hash(data: Data(parts.joined(separator: "|").utf8))
            .map { String(format: "%02x", $0) }.joined()
        return String(digest.prefix(24))
    }

    /// Install the model for this look. A look already on disk costs no network at all; a new one is
    /// downloaded into a `.part` folder and moved into place only when every piece is there.
    /// Returns true when the model actually changed (an identical outfit re-installed is a no-op).
    /// `t0` is when the wear was asked for, so the three lines this writes name the slow stage:
    /// `t1 files` = the OBJ is on disk (a hit costs ~0 ms), `t2 scene` = the mesh is parsed and the
    /// geometry built — everything between t2 and the store's `t3` is out of our hands.
    @discardableResult
    static func install(_ look: Look, since t0: Date) async throws -> Bool {
        let files = FileManager.default
        let started = Date()
        let stamp = fingerprint(look)
        // The head the look asks for, written down: the service names it (17 classic / 79 DynamicHead)
        // and the build either finds head parts in the model or stands a block in — probe.log has to
        // say which, and whether the look even carried one.
        if let d = (try? JSONSerialization.jsonObject(with: Data(look.definition.utf8))) as? [String: Any] {
            if let h = d["head"] as? [String: Any], let id = (h["id"] as? NSNumber)?.int64Value {
                Probe.say("look: the definition carries head \(id) (type \(h["type"] as? Int ?? 0)," +
                          " \(h["kind"] as? String ?? "head"))")
            } else {
                Probe.say("look: the definition names no head asset — the model must still draw one")
            }
        }
        let kept = root.appendingPathComponent(stamp, isDirectory: true)
        let ready = kept.appendingPathComponent("done")
        let unchanged = key == stamp && files.fileExists(atPath: ready.path)
        if !files.fileExists(atPath: ready.path) {
            Probe.say("model: \(stamp.prefix(10)) downloading (no folder for this outfit)")
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            let fresh = root.appendingPathComponent("\(stamp).part-\(UUID().uuidString)", isDirectory: true)
            defer { try? files.removeItem(at: fresh) }
            try files.createDirectory(at: fresh, withIntermediateDirectories: true)
            // a.obj/a.mtl are the character; a texture that will not come is a flat-colour part, not a
            // missing avatar — one dead link must never cost the whole screen.
            //
            // Six at a time, not one after the other: a layered outfit names a dozen textures and the
            // service is a round trip away, so the serial loop was most of the wait between tapping a
            // skin and seeing it. The first two (the body itself) are still fatal; a texture is not.
            var seen = Set<String>()
            let targets: [(n: Int, url: URL)] = try ([look.obj, look.mtl] + look.textures).enumerated().map { n, link in
                guard let url = URL(string: link) else {
                    throw BloxError.said("The avatar service sent a model the app can't read.")
                }
                return (n, url)
            }.filter { seen.insert($0.url.lastPathComponent).inserted }
            let lane = 6
            for start in stride(from: 0, to: targets.count, by: lane) {
                let batch = Array(targets[start..<min(start + lane, targets.count)])
                var failure: Error?
                var got: [(name: String, html: Data)] = []
                await withTaskGroup(of: (Int, String, Data?).self) { group in
                    for t in batch {
                        group.addTask {
                            (t.n, t.url.lastPathComponent, try? await Roblox.fetch(t.url))
                        }
                    }
                    for await (n, name, data) in group {
                        if let data { got.append((name, data)) }
                        else if n < 2 { failure = BloxError.said("The avatar service sent a model the app can't read.") }
                    }
                }
                if let failure { throw failure }
                for file in got {
                    try file.html.write(to: fresh.appendingPathComponent(file.name))
                }
            }
            files.createFile(atPath: fresh.appendingPathComponent("done").path, contents: Data())
            try? files.removeItem(at: kept)
            try files.moveItem(at: fresh, to: kept)
            prune(keeping: stamp)
            Probe.say("model: \(stamp.prefix(10)) fetched in \(Probe.ms(started))")
        }
        try? Data(stamp.utf8).write(to: keyFile, options: .atomic)
        Probe.say("wear t1 files \(Probe.ms(t0)) key=\(stamp.prefix(10)) cache=\(unchanged)")
        let parse = Date()
        guard let model = await AvatarScene.read(kept) else {
            throw BloxError.said("The avatar service sent a model the app can't read.")
        }
        await AvatarScene.use(model)
        Probe.say("wear t2 scene \(Probe.ms(t0)) parse=\(Probe.ms(parse))")
        return !unchanged
    }

    /// A shelf of try-ons is what a phone does: keeping the last ten outfits on disk means flipping
    /// between the skins you just compared costs no network at all, where three sent the fourth tap
    /// back to the renderer. The service sweeps its own copies after two days either way.
    private static func prune(keeping newest: String) {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: root.path) else { return }
        let folders = names.filter { !$0.contains(".part-") && $0 != newest }
            .compactMap { name -> (String, Date)? in
                let path = root.appendingPathComponent(name)
                guard let when = (try? files.attributesOfItem(atPath: path.path))?[.modificationDate] as? Date else { return nil }
                return (name, when)
            }
            .sorted { $0.1 > $1.1 }
        for (name, _) in folders.dropFirst(9) {
            try? files.removeItem(at: root.appendingPathComponent(name))
        }
    }

    static func wipe() {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: keyFile)
    }
}

// MARK: - the parts of a character

/// One `g` group of the OBJ: a body part (the service names them `Player1…Player15`) or a held
/// item (`Handle1`). `parseObj` in SalBloxKit merges groups that share a material — which is right
/// for a single painted mesh and wrong for a rig: the head and both arms share `Player1Mtl`, so a
/// material split cannot tell a shoulder from an elbow. Splitting on `g` gives the real parts.
struct ObjGroup {
    let name: String
    var material: String = ""
    var positions: [Float] = []
    var normals: [Float] = []
    var uvs: [Float] = []
    var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
    var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)

    var corners: Int { positions.count / 3 }
    var centre: SIMD3<Float> { (lo + hi) / 2 }
    var size: SIMD3<Float> { hi - lo }
    var isBody: Bool { name.hasPrefix("Player") }

    mutating func add(_ p: SIMD3<Float>, _ uv: SIMD2<Float>, _ n: SIMD3<Float>) {
        positions += [p.x, p.y, p.z]
        uvs += [uv.x, uv.y]
        normals += [n.x, n.y, n.z]
        lo = simd_min(lo, p)
        hi = simd_max(hi, p)
    }
}

/// Split an OBJ into its `g` groups, keeping the file's own uvs and normals. Triangles only, the
/// way the service writes them; a file with quads is fanned.
func splitObj(_ text: String) -> [ObjGroup] {
    var v: [Float] = [], vt: [Float] = [], vn: [Float] = []
    var groups: [ObjGroup] = []

    func number(_ fields: [Substring], _ n: Int) -> [Float]? {
        let got = fields.prefix(n).compactMap { Float($0) }
        return got.count == n ? got : nil
    }

    for line in text.split(whereSeparator: \.isNewline) {
        let f = line.split(separator: " ", omittingEmptySubsequences: true)
        guard let kind = f.first else { continue }
        switch kind {
        case "v":
            if let n = number(Array(f.dropFirst()), 3) { v += n }
        case "vt":
            if let n = number(Array(f.dropFirst()), 2) { vt += n }
        case "vn":
            if let n = number(Array(f.dropFirst()), 3) { vn += n }
        case "g":
            let name = f.dropFirst().joined(separator: " ")
            if groups.last?.name != name || groups.isEmpty { groups.append(ObjGroup(name: name.isEmpty ? "Part" : name)) }
        case "usemtl":
            if groups.isEmpty { groups.append(ObjGroup(name: "Part")) }
            groups[groups.count - 1].material = f.dropFirst().joined(separator: " ")
        case "f":
            if groups.isEmpty { groups.append(ObjGroup(name: "Part")) }
            let ids: [(Int, Int?, Int?)] = f.dropFirst().compactMap { token in
                let bits = token.split(separator: "/", omittingEmptySubsequences: false)
                guard let p = Int(bits[0]) else { return nil }
                let uv = bits.count > 1 ? Int(bits[1]) : nil
                let n = bits.count > 2 ? Int(bits[2]) : nil
                return (p, uv, n)
            }
            guard ids.count >= 3 else { continue }
            let last = groups.count - 1
            for k in 1..<(ids.count - 1) {
                for (id, uvId, nId) in [ids[0], ids[k], ids[k + 1]] {
                    let p = (id > 0 ? id - 1 : v.count / 3 + id) * 3
                    guard p >= 0, p + 2 < v.count else { continue }
                    let point = SIMD3<Float>(v[p], v[p + 1], v[p + 2])
                    var uv = SIMD2<Float>(0, 0)
                    if let uvId {
                        let at = (uvId > 0 ? uvId - 1 : vt.count / 2 + uvId) * 2
                        if at >= 0, at + 1 < vt.count { uv = SIMD2<Float>(vt[at], 1 - vt[at + 1]) }
                    }
                    var normal = SIMD3<Float>(0, 1, 0)
                    if let nId {
                        let at = (nId > 0 ? nId - 1 : vn.count / 3 + nId) * 3
                        if at >= 0, at + 2 < vn.count { normal = SIMD3<Float>(vn[at], vn[at + 1], vn[at + 2]) }
                    }
                    groups[last].add(point, uv, normal)
                }
            }
        default:
            break
        }
    }
    return groups.filter { $0.corners >= 3 }
}

struct AvatarModel: @unchecked Sendable {
    let parts: [ObjGroup]
    let materials: [String: MeshMaterial]
    let pictures: [String: UIImage]
    let lo: SIMD3<Float>
    let hi: SIMD3<Float>
}

/// The parse, on disk.
///
/// `splitObj` walks the whole 5 MB OBJ — on an Intel simulator it is the slowest thing this screen
/// does, and on a phone it is the difference between a skin appearing and a beat of nothing. The
/// outfit folder is content-addressed (its name is a hash of the worn asset ids plus the model's own
/// URLs), so the parse of a folder can never go stale: written once beside `a.obj`, it is read back
/// as one flat block of floats. That is the per-assetId parse cache the picker was missing; a folder
/// without a readable `p.bin` is parsed the old way and cached for next launch.
enum ModelBinary {
    static let name = "p.bin"
    private static let magic = Array("SBMC1".utf8)

    static func write(_ model: AvatarModel, to folder: URL) {
        var head = magic
        var floats: [Float] = []
        func u32(_ n: Int) { var v = UInt32(truncatingIfNeeded: n).littleEndian; withUnsafeBytes(of: &v) { head += $0 } }
        func text(_ s: String) { let t = Array(s.utf8); u32(t.count); head += t }
        u32(model.parts.count)
        for p in model.parts {
            text(p.name); text(p.material); u32(p.corners)
            floats += p.positions; floats += p.normals; floats += p.uvs
            for i in 0..<3 { floats.append(p.lo[i]) }
            for i in 0..<3 { floats.append(p.hi[i]) }
        }
        let mats = model.materials.sorted { $0.key < $1.key }
        u32(mats.count)
        for (key, m) in mats {
            text(key); text(m.texture ?? ""); u32(m.texture == nil ? 0 : 1)
            for i in 0..<3 { floats.append(i < m.colour.count ? m.colour[i] : 1) }
        }
        var data = Data(head)
        floats.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            data.append(UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self), count: buf.count * 4)
        }
        try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    /// Defensive on purpose: any inconsistency answers nil and the caller parses the OBJ instead. A
    /// cache that is wrong must never cost a character.
    static func read(_ folder: URL) -> AvatarModel? {
        guard let raw = try? Data(contentsOf: folder.appendingPathComponent(name)), raw.count > 9 else { return nil }
        let bytes = [UInt8](raw)
        guard bytes.count > 5, Array(bytes[0..<5]) == magic else { return nil }
        var at = 5
        func u32() -> Int? {
            guard at + 4 <= bytes.count else { return nil }
            let v = UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
            at += 4
            return Int(v)
        }
        func text() -> String? {
            guard let n = u32(), n >= 0, at + n <= bytes.count else { return nil }
            defer { at += n }
            return String(bytes: bytes[at..<at + n], encoding: .utf8)
        }
        guard let count = u32(), count >= 0, count <= 512 else { return nil }
        var names: [(name: String, material: String, corners: Int)] = []
        for _ in 0..<count {
            guard let n = text(), let m = text(), let c = u32(), c >= 3, c <= 4_000_000 else { return nil }
            names.append((n, m, c))
        }
        guard let matCount = u32(), matCount >= 0, matCount <= 512 else { return nil }
        var matHeads: [(key: String, texture: String?, hasTexture: Bool)] = []
        for _ in 0..<matCount {
            guard let key = text(), let tex = text(), let has = u32() else { return nil }
            matHeads.append((key, tex.isEmpty ? nil : tex, has == 1))
        }
        guard at <= bytes.count, (bytes.count - at) % 4 == 0 else { return nil }
        var floats = [Float](repeating: 0, count: (bytes.count - at) / 4)
        floats.withUnsafeMutableBytes { dst in
            guard let to = dst.baseAddress else { return }
            bytes.withUnsafeBytes { src in
                if let from = src.baseAddress?.advanced(by: at) { to.copyMemory(from: from, byteCount: dst.count) }
            }
        }
        var cursor = 0
        func take(_ n: Int) -> [Float]? {
            guard n >= 0, cursor + n <= floats.count else { return nil }
            defer { cursor += n }
            return Array(floats[cursor..<cursor + n])
        }
        var parts: [ObjGroup] = []
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for head in names {
            let c = head.corners
            guard let pos = take(c * 3), let norm = take(c * 3), let uv = take(c * 2),
                  let low = take(3), let high = take(3) else { return nil }
            var part = ObjGroup(name: head.name)
            part.material = head.material
            part.positions = pos
            part.normals = norm
            part.uvs = uv
            part.lo = SIMD3<Float>(low[0], low[1], low[2])
            part.hi = SIMD3<Float>(high[0], high[1], high[2])
            lo = simd_min(lo, part.lo)
            hi = simd_max(hi, part.hi)
            parts.append(part)
        }
        var materials: [String: MeshMaterial] = [:]
        for head in matHeads {
            guard let colour = take(3) else { return nil }
            materials[head.key] = MeshMaterial(texture: head.hasTexture ? head.texture : nil,
                                               colour: colour)
        }
        guard !parts.isEmpty else { return nil }
        return AvatarModel(parts: parts, materials: materials, pictures: [:], lo: lo, hi: hi)
    }
}

// MARK: - the rig

/// The R15 skeleton and the keyframes, both taken from Roblox itself (`assetdelivery`).
///
/// `AvatarRig.json` is built by `rigwork/export.js` out of two downloads:
///   * the R15 body parts of the "2018 Rthro Man" bundle — fourteen MeshParts whose
///     `*RigAttachment` children carry the joint CFrames, which is where the bone centres and
///     sizes come from;
///   * `Locomotion_Rthro_Idle` (the idle of the official "Rthro Animation Package", bundle 356) —
///     a KeyframeSequence: 241 keyframes of 10 s, a `Pose` per bone, each with a CFrame.
/// Nothing in the file is invented here; the poses are the ones Roblox ships.
///
/// The R15 names below are the only ones this app drives. The exporter writes Roblox's part names
/// verbatim, but a rig out of a different bundle can say `Torso`, `LeftLeg`, `LeftArm` or
/// `Left Upper Arm`. Mapping every spelling onto the canonical name before anything is bound is what
/// stops a track from silently animating nothing — a missed name is not an error anywhere, it just
/// never moves — and checking it is the first thing the owner asked for when the figure swung.
enum R15 {
    static let bones = ["HumanoidRootPart", "LowerTorso", "UpperTorso", "Head",
                        "LeftUpperArm", "LeftLowerArm", "LeftHand", "RightUpperArm", "RightLowerArm", "RightHand",
                        "LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "RightUpperLeg", "RightLowerLeg", "RightFoot"]

    static let aliases: [String: String] = [
        "Torso": "UpperTorso", "Root": "HumanoidRootPart", "RootPart": "HumanoidRootPart",
        "LeftLeg": "LeftUpperLeg", "RightLeg": "RightUpperLeg",
        "LeftArm": "LeftUpperArm", "RightArm": "RightUpperArm",
        "LeftKnee": "LeftLowerLeg", "RightKnee": "RightLowerLeg",
        "LeftElbow": "LeftLowerArm", "RightElbow": "RightLowerArm",
    ]

    /// "Left Arm", "left_arm" and "LeftArm" are one bone. R6 clips — and the R6 packs the Animations
    /// shelf itself lists — name the limbs `Left Arm` / `Right Leg`, while an R15 rig says
    /// `LeftUpperArm` / `RightUpperLeg`; a name that only matched with its spaces left in animated
    /// nothing at all, silently, which is exactly the "copied skin has no animation" symptom.
    static let bySquashed: [String: String] = {
        var out: [String: String] = [:]
        for name in bones { out[squash(name)] = name }
        for (alias, name) in aliases { out[squash(alias)] = name }
        return out
    }()

    static func squash(_ raw: String) -> String {
        raw.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .lowercased()
    }

    static func canonical(_ raw: String) -> String {
        let name = raw.trimmingCharacters(in: .whitespaces)
        if bones.contains(name) { return name }
        return bySquashed[squash(name)] ?? name
    }
}

enum AvatarRig {
    struct Bone: Decodable {
        let name: String
        let parent: String?
        let center: [Float]
        let size: [Float]
        /// False for the humanoid's root: it is a bone in the animation but there is no visible
        /// part to hang off it, and letting it win a part in the nearest-bone match puts the chest
        /// on the hips.
        let hasPart: Bool?
    }
    struct Track: Decodable { let name: String; let parent: String?; let keys: [[Float]] }
    struct Clip: Decodable { let name: String; let duration: Float; let loop: Bool; let bones: [Track] }
    struct Rig: Decodable { let rig: [Bone]; let clips: [Clip] }

    static let shared: Rig? = read()

    private static func read() -> Rig? {
        let began = Date()
        guard let url = Bundle.main.url(forResource: "AvatarRig", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(Rig.self, from: data),
              let clip = file.clips.first, !clip.bones.isEmpty else {
            Probe.say("rig: no AvatarRig.json in the bundle — the avatar falls back to node motion")
            return nil
        }
        // Every bone and every track name goes through the R15 table once, here, so the binder, the
        // pivots and the keyframes all speak the same names.
        var renamed = 0
        let rig = file.rig.map { bone -> Bone in
            let canonical = R15.canonical(bone.name)
            if canonical != bone.name { renamed += 1 }
            return Bone(name: canonical, parent: bone.parent.map(R15.canonical),
                        center: bone.center, size: bone.size, hasPart: bone.hasPart)
        }
        let unknown = Set(rig.map(\.name).filter { !R15.bones.contains($0) })
        let clips = file.clips.map { clip -> Clip in
            Clip(name: clip.name, duration: clip.duration, loop: clip.loop,
                 bones: clip.bones.map { Track(name: R15.canonical($0.name), parent: $0.parent.map(R15.canonical), keys: $0.keys) })
        }
        let first = clips[0]
        let missing = R15.bones.filter { name in !first.bones.contains { $0.name == name } }
        let keys = first.bones.map { $0.keys.count }.max() ?? 0
        let unknownList = unknown.sorted().joined(separator: ",")
        let missingList = missing.joined(separator: ",")
        let alien = unknownList.isEmpty ? "" : ", unknown \(unknownList)"
        let holes = missingList.isEmpty ? "" : " (missing \(missingList))"
        Probe.say("rig: \(rig.count) bones (\(R15.bones.count - unknown.count)/\(R15.bones.count) R15 names\(alien), \(renamed) aliased), clip \"\(first.name)\" \(first.duration)s loop=\(first.loop), \(first.bones.count) tracks\(holes), up to \(keys) keys per bone (decoded in \(Probe.ms(began)))")
        return Rig(rig: rig, clips: clips)
    }
}

/// Which part of the character follows which bone.
///
/// The parts come in the OBJ's own numbers, the bones in the R15 rig's studs, so the skeleton is
/// scaled onto the character first (per axis — a blocky body is wider and shorter than the Rthro
/// rig it is being matched to). Every part then takes the bone whose fitted centre is nearest; the
/// leftover part (a hat, a held item) goes to the bone nearest to it, which is what makes a hat
/// ride the head. Pivots are the midpoint between the two boxes a joint separates, so a shoulder
/// turns where the arm actually meets the torso.
struct RigBinding {
    var parts: [String: [ObjGroup]] = [:]
    var boxes: [String: (lo: SIMD3<Float>, hi: SIMD3<Float>)] = [:]
    var pivot: [String: SIMD3<Float>] = [:]
    var matched = 0
}

enum RigBinder {
    static func bind(_ parts: [ObjGroup], rig: [AvatarRig.Bone]) -> RigBinding? {
        guard parts.count >= 6, rig.count >= 10 else { return nil }
        let centres = rig.map { v($0.center) }
        let sizes = rig.map { v($0.size) }
        // The skeleton is fitted to the BODY, never to everything in the OBJ. A hat with a wide brim
        // or a sword across the back inflates the model's bounding box, and with it every fitted
        // bone: measured on six real avatars, fitting all nineteen parts put the arm bones 1.7 units
        // out and a whole unit up, at which point the hats were the nearest thing to the arms and
        // won them — that is the figure the owner watched come apart. `Player*` are the body parts
        // (`ObjGroup.isBody`); a model that names none of them that way is fitted whole.
        let bodyIdx = parts.indices.filter { parts[$0].isBody }
        let pool = bodyIdx.count >= 4 ? bodyIdx : Array(parts.indices)
        let avLo = pool.reduce(SIMD3<Float>(repeating: .greatestFiniteMagnitude)) { simd_min($0, parts[$1].lo) }
        let avHi = pool.reduce(SIMD3<Float>(repeating: -.greatestFiniteMagnitude)) { simd_max($0, parts[$1].hi) }
        let avMid = (avLo + avHi) / 2
        var rLo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), rHi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for i in rig.indices {
            rLo = simd_min(rLo, centres[i] - sizes[i] / 2)
            rHi = simd_max(rHi, centres[i] + sizes[i] / 2)
        }
        let rMid = (rLo + rHi) / 2
        let scale = (avHi - avLo) / simd_max(rHi - rLo, SIMD3<Float>(repeating: 0.001))
        let fitted = centres.map { ($0 - rMid) * scale + avMid }

        // ONE part, ONE bone.
        //
        // The owner's rule, and the geometry behind it: a limb is a box lying on a box, so the bone
        // a part belongs to is the one whose fitted box it overlaps most; the distance between
        // centres only breaks ties and decides for a part that overlaps nothing at all (a hand past
        // the end of its arm, a hat above the head). Two passes, because they answer two questions:
        //
        //   * body parts first, one part per bone. Without the one-per-bone rule a "biggest overlap
        //     wins" sweep handed the hand's mesh to the forearm and left the hand bone empty —
        //     measured on a real avatar, and a hand that hangs off an elbow is a tear.
        //   * the leftovers (a hat, a held item) then ride the bone they overlap most, or the nearest.
        //     They are allowed to share a bone with a body part, which is what makes a hat turn with
        //     the head instead of claiming it.
        let visible = Set(rig.indices.filter { rig[$0].hasPart ?? true })
        func boneBox(_ b: Int) -> (lo: SIMD3<Float>, hi: SIMD3<Float>) {
            let half = simd_abs(sizes[b] * scale) / 2
            return (fitted[b] - half, fitted[b] + half)
        }
        func overlap(_ part: ObjGroup, _ b: Int) -> Float {
            let box = boneBox(b)
            let d = simd_min(part.hi, box.hi) - simd_max(part.lo, box.lo)
            guard d.x > 0, d.y > 0, d.z > 0 else { return 0 }
            return d.x * d.y * d.z
        }
        var pairs: [(Float, Float, Int, Int)] = []        // -overlap, distance, part, bone
        for g in pool {
            for b in visible.sorted() {
                pairs.append((-overlap(parts[g], b), simd_length(parts[g].centre - fitted[b]), g, b))
            }
        }
        pairs.sort { ($0.0, $0.1) < ($1.0, $1.1) }
        var tookPart = Set<Int>(), tookBone = Set<Int>()
        var owned: [Int: [Int]] = [:]                     // bone index -> part indices (primary first)
        for (_, _, g, b) in pairs where !tookPart.contains(g) && !tookBone.contains(b) {
            tookPart.insert(g); tookBone.insert(b); owned[b] = [g]
        }
        for g in parts.indices where !tookPart.contains(g) {
            var best = (Float(0), Float.greatestFiniteMagnitude, 0)   // -overlap, distance, bone
            for b in visible.sorted() {
                let key = (-overlap(parts[g], b), simd_length(parts[g].centre - fitted[b]))
                if (key.0, key.1) < (best.0, best.1) { best = (key.0, key.1, b) }
            }
            owned[best.2, default: []].append(g)
        }

        var binding = RigBinding()
        for (b, list) in owned {
            let bone = rig[b].name
            // the pivot is measured on the body part the bone owns, never on a hat hung off it:
            // a hat can be the cheapest match (it sits right on the head) and it is the wrong box
            guard let primary = list.first(where: { parts[$0].isBody }) ?? list.first else { continue }
            binding.parts[bone] = list.map { parts[$0] }
            binding.boxes[bone] = (parts[primary].lo, parts[primary].hi)
        }
        binding.matched = owned.count

        // A binding is only worth building if it is RIGHT. A body part that lands a fifth of the
        // figure's height away from its bone is a limb hanging off the wrong joint, and no care in
        // the node tree can hold that together. Measured on six real avatars: this fit keeps every
        // body part within 9.3 % of the height, the old all-parts fit put four of the six over 17 %
        // and one at 32.8 %. Past 15 % there is no figure to animate, and the caller draws one
        // static mesh instead of a rig that flies apart.
        let figure = max(avHi.y - avLo.y, 0.001)
        var far: (Float, String) = (0, "")
        for (b, list) in owned {
            for g in list where parts[g].isBody {
                let d = simd_length(parts[g].centre - fitted[b]) / figure
                if d > far.0 { far = (d, parts[g].name + " on " + rig[b].name) }
            }
        }
        let farText = String(format: "%.1f", far.0 * 100)
        let countText = String(far.1)
        Probe.say("rig: fitted on \(pool.count) body parts of \(parts.count) — every body part within "
                  + farText + " % of the height of its bone (worst " + countText + ")")
        if far.0 > 0.15 {
            Probe.say("rig: the skeleton does not fit this body (" + farText + " % is a limb on the wrong"
                      + " joint) — no rig, one static figure")
            return nil
        }

        // A bone the model gave no mesh for still gets a place: the service's render can come back
        // without a head — a DynamicHead asset it could not hand back, or a definition that arrived
        // headless — and then the Head bone had no box, no pivot and nothing for the build to hang
        // a stand-in on, so the figure was drawn without a head at all. The box is the bone's own
        // rig size, mapped into the model's units with the same fit the matching used.
        for b in rig.indices where visible.contains(b) && binding.boxes[rig[b].name] == nil {
            let centre = fitted[b]
            let half = simd_abs(sizes[b] * scale) / 2
            binding.boxes[rig[b].name] = (centre - half, centre + half)
        }

        // pivots: the midpoint of the closest points of the boxes the joint sits between
        for bone in rig {
            guard let box = binding.boxes[bone.name] else { continue }
            guard let parentName = bone.parent, let parentBox = binding.boxes[parentName] else {
                binding.pivot[bone.name] = (box.lo + box.hi) / 2
                continue
            }
            let child = (box.lo + box.hi) / 2
            let parent = (parentBox.lo + parentBox.hi) / 2
            let onParent = simd_clamp(child, parentBox.lo, parentBox.hi)
            let onChild = simd_clamp(parent, box.lo, box.hi)
            binding.pivot[bone.name] = (onParent + onChild) / 2
        }
        // The root has no visible part: it sits at the waist, which is where LowerTorso turns.
        if let lower = binding.boxes["LowerTorso"] {
            for bone in rig where bone.parent == nil {
                binding.pivot[bone.name] = (lower.lo + lower.hi) / 2
            }
        }
        let heads = String(binding.parts["Head"]?.count ?? 0)
        let torsos = String(binding.parts["UpperTorso"]?.count ?? 0)
        Probe.say("rig: bound \(binding.matched)/\(rig.count) bones to \(parts.count) parts" +
                  " (head parts " + heads + ", torso " + torsos + ")")
        return binding
    }

    private static func v(_ a: [Float]) -> SIMD3<Float> {
        SIMD3<Float>(a.count > 0 ? a[0] : 0, a.count > 1 ? a[1] : 0, a.count > 2 ? a[2] : 0)
    }
}

/// One bone's keys, ready to be sampled. Times are seconds from the clip's start.
///
/// The keys are the pose Roblox stored for that bone: a CFrame relative to its parent, in studs. The
/// mesh the service drew is already standing in the avatar's rest pose, so what the node must apply
/// is the *difference* from the clip's own first key — the pose's constant part is already in the
/// geometry. Applying the absolute keys instead (which is what this did) rotates every limb by its
/// own rest angle a second time and adds the whole chain up: that is the sideways swing the owner
/// saw. Here the first key is the baseline, the rest is the bone's rest offset in model units, and
/// `gain` converts the clip's studs into those units.
struct BoneTrack {
    let times: [Float]
    let move: [SIMD3<Float>]
    let turn: [simd_quatf]
    let rest: SIMD3<Float>
    let baseMove: SIMD3<Float>
    let baseTurn: simd_quatf
    let gain: Float
    /// How much of the clip this bone is allowed to show. The stance (the idle this build ships) is
    /// 0.1–0.3 of the pose — a breath, not a dance; an animation the owner picked is 1.
    let weight: Float
    /// True when the figure has to keep its feet on the floor: the clip's vertical translation is
    /// dropped and its keys are eased. A copied skin's idle is exactly the case the owner called
    /// "он прыгает как ниндзя": Roblox's player grounds the humanoid, a preview that applies the
    /// root's own up-and-down lifts the whole character off the shadow instead.
    let grounded: Bool
    let name: String

    init?(_ track: AvatarRig.Track, rest: SIMD3<Float>, gain: Float, weight: Float = 1,
          grounded: Bool = false) {
        var t: [Float] = [], m: [SIMD3<Float>] = [], q: [simd_quatf] = []
        for key in track.keys where key.count >= 8 {
            t.append(key[0])
            m.append(SIMD3<Float>(key[1], key[2], key[3]))
            q.append(simd_quatf(ix: key[4], iy: key[5], iz: key[6], r: key[7]))
        }
        guard t.count >= 2 else { return nil }
        self.name = track.name
        self.rest = rest
        self.gain = gain > 0 ? gain : 1
        self.times = t
        self.move = m
        self.turn = q
        self.baseMove = m[0]
        self.baseTurn = q[0]
        self.weight = min(max(weight, 0), 1)
        self.grounded = grounded
    }

    /// Linear on the way, slerp on the turn — the same thing Roblox's own player does between keys —
    /// then the delta from the clip's first key, expressed **in the bone's own local space**.
    ///
    /// Two rules are enforced here rather than in the caller:
    ///   * the delta rotation is applied to the bone node's own orientation (`node.simdOrientation`,
    ///     local to the parent bone), never to the parent's — that is what "rotate in bone space"
    ///     means, and applying an absolute pose instead is what swung the old figure sideways;
    ///   * sideways translation is weighted down with the pose: a stance stands where it stands, so
    ///     the breath can lift the chest without sliding the character across the floor, while a
    ///     clip the owner picked keeps its own steps.
    func sample(_ now: Float) -> (SIMD3<Float>, simd_quatf) {
        let (place, turn) = raw(now)
        var delta = (place - baseMove) * gain
        // Sideways and forward translation is scaled by the same weight as the rotation: a stance
        // stands where it stands (0 → not a single stud of slide), while a clip the owner picked is
        // shown in full (1 → untouched) so its steps still land where the animation puts them.
        delta.x *= weight
        delta.z *= weight
        // A grounded figure does not levitate: the clip's own up/down is what made the copied Ninja
        // idle hop off its shadow. Roblox grounds the humanoid; so does this. The root's sideways
        // travel is held back as well when the clip is shown whole (a carried walk would otherwise
        // walk the character off the stand): limbs keep their authored translation, the body stays
        // over the shadow.
        if grounded { delta.y = 0 }
        if grounded, name == "HumanoidRootPart" {
            delta.x *= 0.35
            delta.z *= 0.35
        }
        let change = simd_mul(baseTurn.inverse, turn)
        let turned = weight >= 0.999 ? change
            : simd_slerp(simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), change, weight)
        return (rest + delta, turned)
    }

    private func raw(_ now: Float) -> (SIMD3<Float>, simd_quatf) {
        if now <= times[0] { return (move[0], turn[0]) }
        if now >= times[times.count - 1] { return (move[move.count - 1], turn[turn.count - 1]) }
        var lo = 0, hi = times.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if times[mid] <= now { lo = mid } else { hi = mid }
        }
        let span = times[hi] - times[lo]
        var u = span > 0.0001 ? (now - times[lo]) / span : 0
        // Roblox's own KeyframeSequence default is a cubic ease, not a straight line between keys.
        // Linear keys are what the owner read as "топорно": the pose turns a corner at every key.
        // A picked clip keeps linear so a dance authored with hard hits still hits.
        if grounded { u = u * u * (3 - 2 * u) }
        return (move[lo] + (move[hi] - move[lo]) * u, simd_slerp(turn[lo], turn[hi], u))
    }
}

/// The built scene: the turntable (yaw), the body (either one mesh, or one node per bone), a soft
/// floor shadow and the camera, so a new look can replace the character without throwing the
/// camera away.
final class AvatarStage3D {
    let scene: SCNScene
    let turntable: SCNNode
    let body: SCNNode
    let shadow: SCNNode
    let eye: SCNNode
    var tracks: [(node: SCNNode, track: BoneTrack)] = []
    /// Where the bone tree's own origin ended up in the OBJ's coordinates: the chain of pivots
    /// re-centres the character on the root bone, so `fit` has to undo exactly that much and no more.
    var ground = SIMD3<Float>(repeating: 0)
    /// The parts the bone tree placed, each with the position it must still have at t=0. The drift
    /// and tear checks read these; a figure that fails either is replaced by one static mesh.
    var parts: [(node: SCNNode, rest: SIMD3<Float>)] = []
    /// How far the worst part sits from its rest position, as a share of the figure's height.
    var drift: Float = 0
    var duration: Float = 0
    var clipName = ""
    var rigged = false
    var zoom: Float = 1
    var height: Float = 1
    var width: Float = 1
    var distance: Float = 1

    init(scene: SCNScene, turntable: SCNNode, body: SCNNode, shadow: SCNNode, eye: SCNNode) {
        self.scene = scene
        self.turntable = turntable
        self.body = body
        self.shadow = shadow
        self.eye = eye
    }
}

/// The soft pool of shade under the feet. Not a podium: it is a 1×1 plane with a radial fade drawn
/// into a texture, laid flat a hair above the soles and never writes depth, so the figure stands on
/// it instead of being cut by it. The gradient is painted once.
enum AvatarShadow {
    static let texture: UIImage = {
        let size = CGSize(width: 256, height: 256)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.saveGState()
            cg.addEllipse(in: CGRect(origin: .zero, size: size))
            cg.clip()
            let space = CGColorSpaceCreateDeviceRGB()
            let colours = [UIColor(white: 0, alpha: 0.55).cgColor,
                           UIColor(white: 0, alpha: 0.30).cgColor,
                           UIColor(white: 0, alpha: 0.0).cgColor] as CFArray
            guard let grad = CGGradient(colorsSpace: space, colors: colours, locations: [0, 0.45, 1]) else {
                cg.restoreGState(); return
            }
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            cg.drawRadialGradient(grad, startCenter: centre, startRadius: 0,
                                  endCenter: centre, endRadius: size.width / 2, options: [])
            cg.restoreGState()
        }
    }()
}


@MainActor
enum AvatarScene {
    private static var model: AvatarModel?
    /// The animation the character plays, chosen by the store (the skin's own, or one picked in the
    /// Animations shelf). nil = the clip this build ships with.
    private static var chosen: AnimationClip?
    /// False for a stance that came with a skin, true for a clip a person tapped on the shelf. A
    /// stance has to stand on the floor; a chosen animation is allowed to leave it (a dance jumps).
    private static var picked = false
    /// True for the animation a skin carried (a copy, a wear, the saved profile). It used to be played
    /// as authored on the stand; since build 62 a carried clip is KEPT on the profile and never bound
    /// by the store (`keep`), so this mode is only reachable if a future path decides to show one. It
    /// still means "full amplitude, pose as the creator made it, feet planted".
    private static var carried = false

    static func setClip(_ clip: AnimationClip?, picked: Bool = false, carried: Bool = false) {
        chosen = clip
        self.picked = clip != nil && picked
        self.carried = clip != nil && carried && !picked
    }
    static var clip: AnimationClip? { chosen }
    static var clipIsPicked: Bool { picked }
    static var clipIsCarried: Bool { carried }

    /// The head colour from the look's own definition. A model whose head never came back gets a
    /// stand-in block (`build`), and a grey cube on a dark-skinned avatar is not a fix — it is a
    /// different bug. The stage hands this in from the definition it is drawing.
    static var headSkin: UIColor?
    static func setHeadSkin(_ hex: String?) {
        let digits = (hex ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased()
        guard digits.count == 6, let v = UInt32(digits, radix: 16) else { headSkin = nil; return }
        headSkin = UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                           blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// Parsed models, by folder + its OBJ's modification date. Switching between two looks used to
    /// parse a 5 MB OBJ again on every swap — the parse is the slowest thing this screen does and it
    /// is pure waste for a folder that has not changed. Eight is a shelf of try-ons plus the outfit
    /// being worn; the cache is bounded so a long session cannot grow without limit.
    private static var parsed: [String: AvatarModel] = [:]
    private static var parsedOrder: [String] = []
    private static var parsing: [String: Task<AvatarModel?, Never>] = [:]

    private static func key(_ folder: URL) -> String {
        let obj = folder.appendingPathComponent("a.obj")
        let when = (try? FileManager.default.attributesOfItem(atPath: obj.path))?[.modificationDate] as? Date
        return folder.lastPathComponent + ":" + String(Int(when?.timeIntervalSince1970 ?? 0))
    }

    static func read(_ folder: URL) async -> AvatarModel? {
        let id = key(folder)
        if let have = parsed[id] {
            parsedOrder.removeAll { $0 == id }
            parsedOrder.append(id)
            Probe.say("model: \(id.prefix(18)) parsed cache hit (\(parsedOrder.count) kept)")
            return have
        }
        if let running = parsing[id] { return await running.value }
        let began = Date()
        let work = Task.detached(priority: .userInitiated) { () -> AvatarModel? in parse(folder) }
        parsing[id] = work
        let fresh = await work.value
        parsing[id] = nil
        guard let fresh else { return nil }
        parsed[id] = fresh
        parsedOrder.append(id)
        while parsedOrder.count > 8 {
            let old = parsedOrder.removeFirst()
            parsed.removeValue(forKey: old)
        }
        Probe.say("model: \(id.prefix(18)) parsed in \(Probe.ms(began)) (\(fresh.parts.count) parts, \(parsedOrder.count) kept)")
        return fresh
    }

    /// The whole parse, off the main thread: the OBJ text, its groups, the MTL and the textures.
    private nonisolated static func parse(_ folder: URL) -> AvatarModel? {
        // A folder that has already been parsed costs a read of `p.bin`, not another walk over the
        // OBJ. Textures stay as files beside the model; they are small and are read either way.
        if let kept = ModelBinary.read(folder) {
            Probe.say("model: \(folder.lastPathComponent.prefix(18)) parse from p.bin (\(kept.parts.count) parts)")
            return AvatarModel(parts: kept.parts, materials: kept.materials,
                               pictures: pictures(folder, kept.materials), lo: kept.lo, hi: kept.hi)
        }
        guard let obj = try? String(contentsOf: folder.appendingPathComponent("a.obj"), encoding: .utf8) else { return nil }
        let groups = splitObj(obj)
        guard !groups.isEmpty else { return nil }
        let materials = (try? String(contentsOf: folder.appendingPathComponent("a.mtl"), encoding: .utf8)).map(parseMtl) ?? [:]
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for g in groups { lo = simd_min(lo, g.lo); hi = simd_max(hi, g.hi) }
        let model = AvatarModel(parts: groups, materials: materials, pictures: pictures(folder, materials), lo: lo, hi: hi)
        ModelBinary.write(model, to: folder)          // next launch (or a re-copy) reads it back
        return model
    }

    /// The pictures the model's materials name, off the main thread.
    private nonisolated static func pictures(_ folder: URL, _ materials: [String: MeshMaterial]) -> [String: UIImage] {
        var out: [String: UIImage] = [:]
        for file in Set(materials.values.compactMap(\.texture)) {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(file)) { out[file] = UIImage(data: data) }
        }
        return out
    }

    static func prepare() async -> Bool {
        guard let model = await read(ModelFiles.dir) else { return false }
        use(model)
        return true
    }

    static func forget() { model = nil }

    static func use(_ fresh: AvatarModel) {
        model = fresh
    }

    // The original's Avatar page, copied rather than re-invented (roblox-larp-src, Avatar3D.make):
    //   * `scene.background.contents = UIColor.clear` — the 3D block is transparent and the page's
    //     own backdrop shows through. The hand-drawn gradient that used to live here was the black
    //     box the owner saw around the character.
    //   * the bbox CENTRE goes on the origin on all three axes, and the eye sits 3% of the height
    //     above it, looking at that centre, `1.1 ×` the tight fit away, fov 30.
    //   * no podium: a podium is a lit cylinder with visible edges, which reads as a cube under a
    //     standing figure. What the original does have is a soft shadow where the soles meet the
    //     floor, so the figure is not floating — that is `AvatarShadow`, a flat gradient with no
    //     geometry you can see the edges of.
    static func make() -> AvatarStage3D? {
        guard let model else { return nil }
        let scene = SCNScene()
        scene.background.contents = UIColor.clear

        let body = SCNNode()
        let turntable = SCNNode()
        turntable.addChildNode(body)
        scene.rootNode.addChildNode(turntable)

        let plane = SCNPlane(width: 1, height: 1)
        let shade = SCNMaterial()
        shade.lightingModel = .constant
        shade.diffuse.contents = AvatarShadow.texture
        shade.isDoubleSided = true
        shade.blendMode = .alpha
        shade.writesToDepthBuffer = false          // it is a stain on the floor, not an object
        shade.locksAmbientWithDiffuse = true
        plane.materials = [shade]
        let shadow = SCNNode(geometry: plane)
        shadow.eulerAngles.x = -Float.pi / 2       // flat, facing up
        shadow.renderingOrder = -10                // under everything the figure draws
        scene.rootNode.addChildNode(shadow)

        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.zNear = 0.1
        camera.zFar = 1000
        let eye = SCNNode()
        eye.camera = camera
        scene.rootNode.addChildNode(eye)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 700
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 350
        key.eulerAngles = SCNVector3(-0.5, Float.pi + 0.5, 0)
        scene.rootNode.addChildNode(key)

        let stage = AvatarStage3D(scene: scene, turntable: turntable, body: body, shadow: shadow, eye: eye)
        dress(stage, with: model)
        return stage
    }

    /// Put this model into an existing stage. The camera, the yaw and the clock survive, so putting
    /// on a hat does not throw the view back to frame zero or restart the idle.
    @discardableResult
    static func refresh(into stage: AvatarStage3D) -> Bool {
        guard let model else { return false }
        dress(stage, with: model)
        return true
    }

    /// Build the character: a bone tree driven by keyframes when the rig is in the bundle, one static
    /// mesh when it is not. The clip is the chosen animation when the store has one that poses this
    /// rig, and the Rthro idle this build ships with otherwise.
    private static func dress(_ stage: AvatarStage3D, with model: AvatarModel) {
        for child in stage.body.childNodes { child.removeFromParentNode() }
        stage.tracks = []
        stage.duration = 0
        stage.clipName = ""
        stage.rigged = false
        stage.ground = .zero

        let file = AvatarRig.shared
        let names = Set(file?.rig.map(\.name) ?? [])
        var tracks: [AvatarRig.Track] = []
        var seconds: Float = 0
        var label = ""
        var chosenClip = false
        // A picked clip is played when enough of its tracks land on this rig — four bones is a pose
        // you can see (an R6 idle poses six), and demanding ten silently dropped every R6 pack and
        // every clip that names a few bones differently, leaving the owner's pick on screen as the
        // stance it was supposed to replace.
        let posed: [AvatarRig.Track] = AvatarScene.clip.map { clip in
            clip.isPlayable && !names.isEmpty
                ? clip.bones.compactMap { track -> AvatarRig.Track? in
                    let name = R15.canonical(track.name)
                    guard names.contains(name), track.keys.count > 1 else { return nil }
                    return AvatarRig.Track(name: name, parent: nil, keys: track.keys)
                }
                : []
        } ?? []
        if let chosen = AvatarScene.clip, posed.count >= 4 {
            tracks = posed
            seconds = chosen.duration
            label = chosen.name ?? "chosen animation"
            chosenClip = true
        } else if let first = file?.clips.first {
            tracks = first.bones
            seconds = first.duration
            label = first.name
            if let chosen = AvatarScene.clip {
                Probe.say("anim: \"\(chosen.name ?? "?")\" does not pose this rig (\(chosen.bones.count) bones) — keeping \"\(first.name)\"")
            }
        }

        if let rig = file, let binding = RigBinder.bind(model.parts, rig: rig.rig), !tracks.isEmpty {
            // A clip a person tapped may jump, step and spin — it is the animation they asked to see.
            // A clip a SKIN carried is played as authored too (the copy has to look like the
            // original: a Ninja idle in a damped 35 % is a statue), but it keeps its feet on the
            // floor — vertical translation dropped, keys eased. Only what is left is a stance: the
            // idle this build ships, shown at 0.35–0.65 per bone so the figure breathes instead of
            // posing. Read from what is actually bound, not from "a clip came in": a picked clip that
            // could not pose this rig falls back to the stance below and must not be rendered at a
            // dance's amplitude.
            let picked = chosenClip && AvatarScene.clipIsPicked
            let carried = chosenClip && AvatarScene.clipIsCarried && !picked
            let stanceClip = !picked && !carried
            let nodes = build(binding: binding, rig: rig.rig, model: model, tracks: tracks,
                              stance: stanceClip, grounded: stanceClip || carried, into: stage)
            stage.duration = seconds
            let figure = max(model.hi.y - model.lo.y, 0.001)
            // The tear check runs on a STANCE only. A stance is what the editor shows and what the
            // owner judged: a breath and a weight shift, where two parts that touch must stay
            // touching. A clip a person picked is a dance — a bent knee opens the gap between the
            // shin and the thigh on purpose, and measuring that as a tear would throw away a rig
            // that is perfectly correct. The drift check still runs for both.
            let torn = stanceClip ? tear(stage, figure: figure) : 0
            if !stanceClip {
                Probe.say("rig: tear not measured — a played animation bends its joints on purpose," +
                          " so only the t=0 drift applies")
            }
            // Two measured numbers decide what the owner sees: the parts at t=0 (drift) and the parts
            // in motion (tear). Both are shares of the height, both are written to probe.log whether
            // they pass or fail, and a failure is never hidden behind a "no animation" line — it says
            // what it measured and then draws a whole figure. "Лучше простое и целое, чем рваное."
            if stage.tracks.isEmpty || stage.drift > 0.01 || torn > 0.02 {
                let driftText = String(format: "%.2f", stage.drift * 100)
                let tearText = String(format: "%.2f", torn * 100)
                Probe.say("rig: the bone tree does not hold — drift " + driftText + " %, tear " + tearText
                          + " % of the height (the lines are 1 % and 2 %): one static figure instead")
                staticFigure(stage, model: model, binding: binding)
            } else {
                stage.rigged = true
                stage.clipName = label
                let motion = stanceClip ? "stance amplitude, feet planted (no vertical translation)"
                    : (carried ? "authored amplitude, feet planted (no vertical translation)"
                               : "authored amplitude, as authored")
                Probe.say("rig: figure built — \(nodes) bone nodes, \(stage.tracks.count) animated by \"\(label)\"," +
                          " \(seconds)s, \(motion)")
            }
        } else {
            staticFigure(stage, model: model, binding: nil)
        }
        fit(stage, lo: model.lo, hi: model.hi)
        measureStance(stage)
    }

    /// How much of the clip a bone is allowed to show while the character is just standing there.
    ///
    /// The owner's rule for the stance is "alive, but standing". It used to be a 0.10–0.30 share with
    /// the root, legs and feet at ZERO, and the shipped Rthro idle is so quiet that 30 % of it came
    /// out as 0.002 of a unit on a 5.6-unit figure — measured, and invisible to the eye. The stance
    /// now shows 0.35–0.65 of the clip, which is a breath and a weight shift you can see, and the
    /// picked clip is still shown whole (`guard stance else { return 1 }`): picking an animation
    /// means playing it, not a shadow of it.
    private static func stanceWeight(_ bone: String, stance: Bool) -> Float {
        guard stance else { return 1 }
        switch bone {
        case "LowerTorso": return 0.55
        case "UpperTorso": return 0.65
        case "Head": return 0.60
        case "LeftUpperArm", "RightUpperArm": return 0.60
        case "LeftLowerArm", "RightLowerArm": return 0.55
        case "LeftHand", "RightHand": return 0.50
        case "LeftUpperLeg", "RightUpperLeg": return 0.45
        case "LeftLowerLeg", "RightLowerLeg": return 0.40
        case "LeftFoot", "RightFoot": return 0.35
        default: return 0.30
        }
    }

    /// Measure what the stance actually does, on the built node tree, and write it down in the unit
    /// the owner can check with his own eyes: percent of the figure's height.
    ///
    /// Two sources, two numbers. `clip` is what the keyframes move — already weighted by
    /// `stanceWeight` — and `idle` is what the render tick adds on top (the breath and the weight
    /// shift, measured here by running the same three formulas the tick runs, not by arithmetic on
    /// paper). The old line reported only the first, in model units, and 0.002 on a 5.6-unit figure
    /// read as "still" while the owner was looking at a statue: this one says 0.04 % and 2.1 % of the
    /// height and marks anything under half a percent BLIND.
    static func measureStance(_ stage: AvatarStage3D) {
        guard stage.rigged, stage.duration > 0, stage.height > 0.001 else { return }
        let wanted = ["Head", "LeftHand", "RightHand"]
        let watched = stage.tracks.compactMap { track -> (String, SCNNode)? in
            guard let name = track.node.name, wanted.contains(name) else { return nil }
            return (name, track.node)
        }
        guard let head = watched.first(where: { $0.0 == "Head" })?.1 else { return }
        let feet = stage.tracks.compactMap { track -> (String, SCNNode)? in
            guard let name = track.node.name, name == "LeftFoot" || name == "RightFoot" else { return nil }
            return (name, track.node)
        }
        let saved = stage.tracks.map { ($0.node.simdPosition, $0.node.simdOrientation) }

        var lo = [String: SIMD3<Float>](), hi = [String: SIMD3<Float>]()
        for (name, _) in watched {
            lo[name] = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            hi[name] = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        }
        // The soles, measured in the same sweep: "feet planted" is a claim about these numbers.
        var soleLo = Float.greatestFiniteMagnitude, soleHi = -Float.greatestFiniteMagnitude
        let steps = 48
        for i in 0...steps {
            let t = stage.duration * Float(i) / Float(steps)
            for track in stage.tracks {
                let (place, turn) = track.track.sample(t)
                track.node.simdPosition = place
                track.node.simdOrientation = turn
            }
            for (_, node) in feet {
                let y = node.simdWorldPosition.y
                soleLo = min(soleLo, y)
                soleHi = max(soleHi, y)
            }
            for (name, node) in watched {
                let w = node.simdWorldPosition
                lo[name] = simd_min(lo[name] ?? w, w)
                hi[name] = simd_max(hi[name] ?? w, w)
            }
        }
        for (i, track) in stage.tracks.enumerated() {
            track.node.simdPosition = saved[i].0
            track.node.simdOrientation = saved[i].1
        }
        func pct(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
            let d = b - a
            return max(d.x, max(d.y, d.z)) / stage.height * 100
        }
        let height = stage.height
        let travel = hi["Head"]! - (lo["Head"] ?? .zero)
        let lean = atan(max(travel.x, travel.z) / height) * 180 / Float.pi
        let clipHead = pct(lo["Head"] ?? .zero, hi["Head"] ?? .zero)
        // The soles: how far the feet are allowed to leave the shadow. This is the number behind
        // "он прыгает как ниндзя" — a copied idle used to lift them off the floor by its own root
        // translation plus half a breath. Both are gone, and this line says so per build.
        if soleHi > soleLo {
            let sole = (soleHi - soleLo) / max(height, 0.001) * 100
            Probe.say("stance: soles — the feet travel \(String(format: "%.2f", sole)) % of the height" +
                      " (\(stage.tracks.first?.track.grounded == true ? "grounded" : "as authored"))")
        }

        // The idle layer: the same breath and weight shift the render tick applies, sampled on the
        // node tree the figure is actually drawn from.
        //
        // The sweep is 24 CLOCK SECONDS, not 2π of the clock: the breath runs at 1.6 rad/s and the sway
        // at 0.55 rad/s, so a sweep of one 2π cycle finished the breath and only 0.34 of the sway — it
        // reported 4.47 % for a stance whose head really travels 7 % on the screen, which is how a
        // build that was already visible went out with a number that said it was not.
        let keepScale = stage.turntable.simdScale, keepPos = stage.turntable.simdPosition
        let keepRoll = stage.turntable.eulerAngles.z
        // The bone layer adds to whatever the clip sampled, so each step puts the clip's own
        // orientation back before articulating — otherwise the deltas would stack step after step.
        let keepBones = stage.tracks.map { $0.node.simdOrientation }
        var iLo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), iHi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        let sweep: Float = 24
        for i in 0...96 {
            let clock = Float(i) / 96 * sweep
            for (j, track) in stage.tracks.enumerated() { track.node.simdOrientation = keepBones[j] }
            Idle.pose(stage, clock: clock)
            Idle.articulate(stage, clock: clock)
            let w = head.simdWorldPosition
            iLo = simd_min(iLo, w)
            iHi = simd_max(iHi, w)
        }
        for (j, track) in stage.tracks.enumerated() { track.node.simdOrientation = keepBones[j] }
        stage.turntable.simdScale = keepScale
        stage.turntable.simdPosition = keepPos
        stage.turntable.eulerAngles.z = keepRoll
        let idleHead = pct(iLo, iHi)
        let idleSpread = iHi - iLo
        // A re-dress in flight has no figure to measure: the model is being swapped, `stage.height`
        // can read a fraction of a unit for one tick, and the same travel then comes out as hundreds
        // of percent. Build 38's log has exactly that line — `OVER the 6–8 % band by 290.77` — a
        // moment before the honest `6.94 % … inside`. Say nothing rather than something absurd.
        guard height >= 1, idleHead <= Idle.ceiling * 4 else { return }

        Probe.say("stance: clip — head x \(String(format: "%.3f", travel.x)) z \(String(format: "%.3f", travel.z))" +
                  " y \(String(format: "%.3f", travel.y)) over \(String(format: "%.1f", stage.duration)) s" +
                  " = \(String(format: "%.2f", clipHead)) % of a \(String(format: "%.1f", height))-unit figure," +
                  " lean \(String(format: "%.2f", lean))°")
        // The owner's unit, and his band: 6–8 % of the height is a stance a phone reads as alive,
        // 15 % is a dance. A build used to answer "VISIBLE" from 0.5 %, which is how a 3.16 % statue
        // shipped as a fix; the line now says where the number sits against the band itself.
        // The band is about the STANCE, so it is judged on the idle sweep alone: `max(clipHead,
        // idleHead)` mixed in a clip that was not playing and could read anything on a half-dressed
        // figure.
        let reach = idleHead
        let band = Idle.band
        let verdict: String
        if reach < band.lowerBound {
            verdict = String(format: "UNDER the %.0f–%.0f %% band by %.2f — that is the «стоит вкопанным» a phone shows",
                             band.lowerBound, band.upperBound, band.lowerBound - reach)
        } else if reach > band.upperBound {
            verdict = String(format: "OVER the %.0f–%.0f %% band by %.2f (a stance, not a dance — %.0f %% is the ceiling)",
                             band.lowerBound, band.upperBound, reach - band.upperBound, Idle.ceiling)
        } else {
            verdict = String(format: "inside the %.0f–%.0f %% band the owner asked for, %.0f %% under the dance ceiling",
                             band.lowerBound, band.upperBound, Idle.ceiling - reach)
        }
        Probe.say("stance: idle — head moves \(String(format: "%.2f", idleHead)) % of the height" +
                  " (x \(String(format: "%.2f", idleSpread.x / height * 100))," +
                  " y \(String(format: "%.2f", idleSpread.y / height * 100))," +
                  " z \(String(format: "%.2f", idleSpread.z / height * 100));" +
                  " breath ±\(String(format: "%.1f", Idle.breath * 100)) %, a lean of ±" +
                  "\(String(format: "%.1f", Idle.swayDeg))° at the soles, the chest counter-rolling" +
                  " ±\(String(format: "%.1f", Idle.twistDeg))°, shoulders ±\(String(format: "%.1f", Idle.swingDeg))°" +
                  " and the head ±\(String(format: "%.1f", Idle.nodDeg))° with the breath, weight shift ±" +
                  "\(String(format: "%.1f", Idle.swayOfWidth * 100)) % of the width, over 24 s of clock) → " + verdict)
    }

    private static func build(binding: RigBinding, rig: [AvatarRig.Bone], model: AvatarModel,
                              tracks: [AvatarRig.Track], stance: Bool, grounded: Bool = false,
                              into stage: AvatarStage3D) -> Int {
        var nodes: [String: SCNNode] = [:]
        var placed: [(node: SCNNode, rest: SIMD3<Float>)] = []
        var made = 0
        // studs → the model's own units: the clip's breathing is real millimetres of the character,
        // not a number invented here.
        var rigLo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var rigHi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for bone in rig {
            let c = SIMD3<Float>(bone.center.count > 2 ? bone.center[0] : 0, bone.center.count > 2 ? bone.center[1] : 0,
                                 bone.center.count > 2 ? bone.center[2] : 0)
            let s = SIMD3<Float>(bone.size.count > 2 ? bone.size[0] : 0, bone.size.count > 2 ? bone.size[1] : 0,
                                 bone.size.count > 2 ? bone.size[2] : 0)
            rigLo = simd_min(rigLo, c - s / 2)
            rigHi = simd_max(rigHi, c + s / 2)
        }
        let rigHeight = rigHi.y - rigLo.y
        let gain: Float = rigHeight > 0.01 ? (model.hi.y - model.lo.y) / rigHeight : 1

        // Every bone node is created first and put in the tree second: a rig array that is not
        // parent-first used to attach a node straight to the body while its parts were still pushed
        // back by a pivot nothing cancelled, and that limb hung a whole body away from its socket.
        for bone in rig {
            let node = SCNNode()
            node.name = bone.name
            nodes[bone.name] = node
        }
        for bone in rig {
            guard let node = nodes[bone.name] else { continue }
            let pivot = binding.pivot[bone.name] ?? SIMD3<Float>(repeating: 0)
            let anchor = bone.parent.flatMap { binding.pivot[$0] } ?? pivot
            node.simdPosition = pivot - anchor
            if let parent = bone.parent, let up = nodes[parent] {
                up.addChildNode(node)
            } else {
                stage.body.addChildNode(node)
            }
        }

        // The parts, exactly one bone each. The part's own centre is its node's origin (the geometry
        // is written around that centre), so all the bone has to carry is the offset from its pivot:
        // at rest the mesh sits precisely where the service drew it, and a turned joint turns it
        // about that joint — nothing is left at a service coordinate that the animation then drags
        // away. This is the -pivot-of-the-whole-model bug, written the other way round.
        for bone in rig {
            guard let node = nodes[bone.name] else { continue }
            let pivot = binding.pivot[bone.name] ?? SIMD3<Float>(repeating: 0)
            for part in binding.parts[bone.name] ?? [] {
                let mesh = SCNNode(geometry: geometry(part, model, at: part.centre))
                mesh.name = part.name
                mesh.simdPosition = part.centre - pivot
                node.addChildNode(mesh)
                placed.append((mesh, part.centre))
            }
            // The head is the one part a figure cannot do without. When the model came back with no
            // mesh for it — a DynamicHead asset the renderer did not hand back — a block of the rig's
            // own Head size stands at the neck, in the look's own skin colour, so the avatar is never
            // headless. Everything else (an arm, a foot) is reported instead of invented.
            if bone.name == "Head", (binding.parts["Head"] ?? []).isEmpty, let box = binding.boxes["Head"],
               let stand = standInHead(box, at: (box.lo + box.hi) / 2 - pivot) {
                node.addChildNode(stand)
            } else if bone.name != "Head", bone.hasPart != false, (binding.parts[bone.name] ?? []).isEmpty {
                Probe.say("rig: no mesh for \(bone.name) in this model — the bone is there, nothing hangs on it")
            }
            made += 1
        }

        // The check the owner asked for, on the tree that was just built: at t=0 every part is still
        // where the service drew it, within 1 % of the figure's height. Everything below is that
        // number in the unit he can check: percent of the height.
        let ground = rig.first(where: { $0.parent == nil }).flatMap { binding.pivot[$0.name] } ?? .zero
        stage.ground = ground
        var worst: Float = 0
        for p in placed {
            let want = stage.body.convertPosition(SCNVector3(p.rest.x - ground.x, p.rest.y - ground.y,
                                                            p.rest.z - ground.z), to: nil)
            let got = p.node.worldPosition
            let d = simd_length(SIMD3<Float>(got.x - want.x, got.y - want.y, got.z - want.z))
            if d > worst { worst = d }
        }
        let figure = max(model.hi.y - model.lo.y, 0.001)
        stage.parts = placed
        stage.drift = worst / figure
        let driftText = String(format: "%.3f", worst)
        let shareText = String(format: "%.2f", worst / figure * 100)
        let partsText = String(placed.count)
        Probe.say("rig: part drift at t=0 — worst " + driftText + " units = " + shareText
                  + " % of the height over " + partsText + " parts")
        for track in tracks {
            guard let node = nodes[track.name] else { continue }
            guard let playing = BoneTrack(track, rest: node.simdPosition, gain: gain,
                                          weight: stanceWeight(track.name, stance: stance),
                                          grounded: grounded) else { continue }
            stage.tracks.append((node, playing))
        }
        return made
    }

    /// How far the parts that touch at rest are pulled apart by the clip, as a share of the height.
    ///
    /// This is the number behind "руки ноги и голова рвутся в разные стороны". A part bound to the
    /// wrong bone does not move rigidly with its neighbours — it orbits a joint on the other side of
    /// the body — and the gap that opens is exactly what the eye reads as a torn figure. Measured on
    /// six real avatars a correct binding keeps it under 1 % of the height; the old mapping opened
    /// 1.3–3.6 % and moved whole arms with a leg.
    private static func tear(_ stage: AvatarStage3D, figure: Float) -> Float {
        guard stage.parts.count > 1, !stage.tracks.isEmpty, stage.duration > 0.01, figure > 0.01 else { return 0 }
        // In the body's own space, never in the world: the turntable under it carries the breath and
        // the yaw the render tick applies, and a 2.5 % scale on a 3-unit gap is 0.07 of a unit —
        // enough to read as a tear in a measurement that was supposed to be about the rig.
        func place(_ node: SCNNode) -> SIMD3<Float> {
            let p = stage.body.convertPosition(node.worldPosition, from: nil)
            return SIMD3<Float>(p.x, p.y, p.z)
        }
        let n = stage.parts.count
        let rest = stage.parts.map { place($0.node) }
        var pairs: [(Int, Int, Float)] = []               // part, part, the gap at rest
        for i in 0..<n {
            for j in (i + 1)..<n {
                let d = simd_length(rest[i] - rest[j])
                if d < figure * 0.25 { pairs.append((i, j, d)) }
            }
        }
        guard !pairs.isEmpty else { return 0 }
        let saved = stage.tracks.map { ($0.node.simdPosition, $0.node.simdOrientation) }
        var worst: Float = 0, when: Float = 0
        let steps = 12
        for step in 0...steps {
            let at = stage.duration * Float(step) / Float(steps)
            for track in stage.tracks {
                let (place, turn) = track.track.sample(at)
                track.node.simdPosition = place
                track.node.simdOrientation = turn
            }
            for (i, j, gapAtRest) in pairs {
                let gap = simd_length(place(stage.parts[i].node) - place(stage.parts[j].node))
                if abs(gap - gapAtRest) > worst { worst = abs(gap - gapAtRest); when = at }
            }
        }
        for (i, track) in stage.tracks.enumerated() {
            track.node.simdPosition = saved[i].0
            track.node.simdOrientation = saved[i].1
        }
        let shareText = String(format: "%.2f", worst / figure * 100)
        let whenText = String(format: "%.1f", when)
        let pairsText = String(pairs.count)
        Probe.say("rig: parts in motion — the widest gap opens " + shareText + " % of the height over "
                  + pairsText + " touching pairs (t=" + whenText + " s)")
        return worst / figure
    }

    /// The figure as one piece of geometry, no bone tree — what the editor shows when the rig cannot
    /// be guaranteed to hold the parts together. It cannot tear: nothing is bound, and the only
    /// motion is `Idle.pose` on the root (the 4.0 % breath and the 3.8° lean at the soles). The owner's
    /// rule for this: "лучше простое и целое, чем рваное".
    private static func staticFigure(_ stage: AvatarStage3D, model: AvatarModel, binding: RigBinding?) {
        for child in stage.body.childNodes { child.removeFromParentNode() }
        stage.tracks = []
        stage.parts = []
        stage.drift = 0
        stage.rigged = false
        stage.duration = 0
        stage.clipName = ""
        stage.ground = .zero
        for part in model.parts {
            let node = SCNNode(geometry: geometry(part, model))
            node.name = part.name
            stage.body.addChildNode(node)
        }
        if let box = binding?.boxes["Head"], (binding?.parts["Head"] ?? []).isEmpty,
           let stand = standInHead(box, at: (box.lo + box.hi) / 2) {
            stage.body.addChildNode(stand)
        }
        Probe.say("rig: one static mesh — \(model.parts.count) parts, nothing moves but the root's sway")
    }

    /// A block of the rig's own Head size, in the look's own skin colour: the one part a figure
    /// cannot do without. `at` is its centre in the frame it is being added to (the bone's own space
    /// under the rig, the model's space in the static figure).
    private static func standInHead(_ box: (lo: SIMD3<Float>, hi: SIMD3<Float>),
                                    at place: SIMD3<Float>) -> SCNNode? {
        let size = box.hi - box.lo
        guard size.y > 0.01 else { return nil }
        let block = SCNBox(width: CGFloat(max(size.x, 0.2)), height: CGFloat(max(size.y, 0.2)),
                           length: CGFloat(max(size.z, 0.2)),
                           chamferRadius: CGFloat(max(simd_reduce_min(size), 0.1) * 0.12))
        let skin = SCNMaterial()
        skin.diffuse.contents = AvatarScene.headSkin ?? UIColor(white: 0.64, alpha: 1)
        skin.lightingModel = .physicallyBased
        skin.roughness.contents = 0.9
        block.materials = [skin]
        let stand = SCNNode(geometry: block)
        stand.name = "HeadStandIn"
        stand.simdPosition = place
        let heightText = String(format: "%.2f", size.y)
        let skinText = AvatarScene.headSkin == nil ? "default grey" : "from the look"
        Probe.say("head: the model has none — a " + heightText + "-unit stand-in stands at the neck, skin " + skinText)
        return stand
    }

    /// One part as geometry. Vertex colours are not in the OBJ; the material names the MTL entry,
    /// which names either a texture or a flat colour.
    ///
    /// `centre` is where the vertices are written around: a part hung on a bone has its own bbox
    /// centre as its node's origin, so the node's position is the part's offset from the joint and
    /// the rest pose is exact to the vertex. The static figure passes zero and keeps the service's
    /// own coordinates.
    private static func geometry(_ part: ObjGroup, _ model: AvatarModel,
                                at centre: SIMD3<Float> = SIMD3<Float>(repeating: 0)) -> SCNGeometry {
        func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic, _ width: Int) -> SCNGeometrySource {
            let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
            return SCNGeometrySource(data: data, semantic: semantic, vectorCount: values.count / width, usesFloatComponents: true,
                                     componentsPerVector: width, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                     dataStride: MemoryLayout<Float>.size * width)
        }
        let index = (0..<Int32(part.corners)).map { $0 }
        let element = SCNGeometryElement(data: index.withUnsafeBufferPointer { Data(buffer: $0) }, primitiveType: .triangles,
                                         primitiveCount: part.corners / 3, bytesPerIndex: MemoryLayout<Int32>.size)
        var verts = part.positions
        for i in stride(from: 0, to: verts.count - 2, by: 3) {
            verts[i] -= centre.x
            verts[i + 1] -= centre.y
            verts[i + 2] -= centre.z
        }
        let built = SCNGeometry(sources: [source(verts, .vertex, 3), source(part.normals, .normal, 3),
                                          source(part.uvs, .texcoord, 2)], elements: [element])
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.isDoubleSided = true
        let info = model.materials[part.material]
        if let file = info?.texture, let picture = model.pictures[file] {
            m.diffuse.contents = picture
            m.diffuse.mipFilter = .linear
        } else if let c = info?.colour {
            m.diffuse.contents = UIColor(red: CGFloat(c[0]), green: CGFloat(c[1]), blue: CGFloat(c[2]), alpha: 1)
        }
        built.materials = [m]
        return built
    }

    /// Frame whatever is in the scene, exactly as the original does it: the model is moved so
    /// its bounding-box centre is the origin, the eye stands `0.03 × height` above that centre at
    /// `1.1 ×` the tight fit and looks straight at it. `lo`/`hi` are the OBJ's own world numbers
    /// (y≈100 on this rig), so the position is a translation of real coordinates — the same array
    /// the geometry was built from, no scale is applied anywhere. Re-run on every geometry swap
    /// because a hat changes the height.
    private static func fit(_ stage: AvatarStage3D, lo: SIMD3<Float>, hi: SIMD3<Float>) {
        guard hi.y > lo.y else { return }
        let height = hi.y - lo.y
        let width = max(hi.x - lo.x, hi.z - lo.z)
        let distance = max(height, width) / 2 / tan(15 * Float.pi / 180) * 1.1
        let centre = (lo + hi) / 2

        // The bone chain re-centres the character on the root bone (each node carries only the
        // distance to its parent's pivot), so the one translation that puts the bbox centre on the
        // origin is `centre` measured from that root — not from zero.
        stage.body.simdPosition = -(centre - stage.ground)
        stage.shadow.position = SCNVector3(0, -(height / 2) - height * 0.002, 0)
        stage.shadow.scale = SCNVector3(width * 1.35, width * 0.62, 1)
        stage.eye.position = SCNVector3(0, height * 0.03, -distance * stage.zoom)
        stage.eye.look(at: SCNVector3(0, 0, 0))

        stage.height = height
        stage.width = width
        stage.distance = distance
        Probe.say("scene: lo=\(lo.x),\(lo.y),\(lo.z) hi=\(hi.x),\(hi.y),\(hi.z) h=\(height) w=\(width) eye=\(height * 0.03) dist=\(distance)")
    }

    static func snapshot(side: CGFloat = 720) -> UIImage? {
        guard let made = make(), let device = MTLCreateSystemDefaultDevice() else { return nil }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = made.scene
        renderer.pointOfView = made.eye
        return renderer.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
    }
}

/// The idle the figure stands in, as three numbers — one place, because two callers need them: the
/// render tick that applies them every frame, and the probe line that measures how far the head
/// actually travels. `measureStance` used to guess at the size of the motion and the tick used 1.2 %:
/// a 0.4 px breath on a 211 pt figure, which is what "стоит как вкопанный" looks like.
///
/// Build 64's report said it again — «стоит в R6, анимации нет» — with 3.16 % of head travel measured.
/// The reason a bigger sway had not helped: the lean rotated about the middle of the bounding box, and
/// the Head node sits at the NECK, only ~0.6 units above that centre, so the lever was short. Now the
/// lean turns the body about its soles and the head travels 6–8 % of the height while the feet stay put.
enum Idle {
    /// ± share of the figure's height, as a uniform scale about its centre: the breath.
    static let breath: Float = 0.040
    /// A body's sway: a lean of this many degrees about the soles, slow (one full shift every ~11 s)
    /// so it reads as standing, not swaying.
    ///
    /// Run 34 measured 4.51 % of head travel for 3.2°, not the 6.5 % the arithmetic on paper promised,
    /// and the reason was the weight shift: `swayOfWidth` slides the turn-table one way while the lean
    /// tilts the head the other, and at the head both are ~0.23 units of x — they were cancelling, so
    /// only their difference (2.48 %) reached the screen. The lean is the part a viewer reads, so it is
    /// the whole sway now (4.0° · 4.09 units of lever = 7.3 % of the height, soles planted) and the
    /// bulk shift is down to a trace. Measured, not asserted: `stance: idle` in `probe.log` prints it.
    static let swayDeg: Float = 4.0
    /// The weight shift that goes with it: this share of the figure's width, side to side. Kept small —
    /// it is the one term that moves the whole figure, soles included, and above ~1 % it cancels the
    /// lean at head height instead of adding to it.
    static let swayOfWidth: Float = 0.006
    static let breathRate: Float = 1.6
    /// Build 64 stood at 0.55 rad/s — one lean every 11.4 s. The owner's report («стоит в R6,
    /// анимации нет») is about what a phone shows in a two-second glance, and a cycle that long is a
    /// still picture at that glance. 0.65 rad/s is still slower than a breath and well inside
    /// "standing", but the shots lane's 8.4 s of frames now spans 0.87 of a cycle instead of 0.74,
    /// which is also what stops the five-frame measurement from aliasing towards zero.
    static let swayRate: Float = 0.65

    /// The articulation a rigid tilt cannot fake.
    ///
    /// Measured on frames (`head over feet`), a whole-figure lean of 3.8° is 6.9 % of the head's
    /// height and still read as bolted down, because nothing INSIDE the silhouette moves: the arms
    /// hang, the chest is a picture. A standing body moves its shoulders with its breath and its
    /// chest against its hips — so the bones get a small counter-motion on top of the clip, in the
    /// two rhythms `pose` already uses. These are degrees on top of the sampled clip, one or two,
    /// never enough to leave a stance.
    static let swingDeg: Float = 3.0        // shoulders and elbows, with the breath
    static let twistDeg: Float = 1.6        // the chest counter-rolls the root's lean
    static let nodDeg: Float = 1.2          // the head keeps its gaze level over the hips

    /// Add the bone layer to whatever the clip just put on the rig. Called from the render tick right
    /// after the tracks are sampled and from `measureStance`, so the number in `probe.log` is the
    /// motion on screen. Rotations only: a bone's position stays the clip's, which is what keeps the
    /// bound parts from tearing and the feet from skating.
    static func articulate(_ stage: AvatarStage3D, clock: Float) {
        let b = sin(clock * breathRate)
        let s = sin(clock * swayRate)
        for (node, _) in stage.tracks {
            guard let name = node.name else { continue }
            var axis = SIMD3<Float>(0, 0, 1)
            var deg: Float = 0
            switch name {
            case "UpperTorso": deg = -twistDeg * s
            case "LowerTorso": deg = twistDeg * 0.5 * s
            case "Head": deg = nodDeg * s; axis = SIMD3<Float>(0.34, 0, 0.94)
            case "LeftUpperArm": deg = swingDeg * b
            case "RightUpperArm": deg = -swingDeg * b
            case "LeftLowerArm": deg = swingDeg * 0.45 * b
            case "RightLowerArm": deg = -swingDeg * 0.45 * b
            default: continue
            }
            let q = simd_quatf(angle: deg * .pi / 180, axis: simd_normalize(axis))
            node.simdOrientation = node.simdOrientation * q
        }
    }

    /// The band the owner named in build 64's report: the head must travel 6–8 % of the figure's
    /// height, and 15 % is where a stance starts to read as a dance. The `stance: idle` line marks
    /// the measurement against this band, so a build says "inside" or by how much it misses.
    ///
    /// Build 64 shipped 6.94 % of the height on the lane's copied skin and still read as bolted
    /// down: the head moved, nothing inside the silhouette did. So the answer was articulation and
    /// tempo, not more lean — `articulate` moves the shoulders, chest and head, `swayRate` takes the
    /// lean from one every 11.4 s to one every 9.7 s, and the lean itself only goes 3.8° → 4.0°.
    /// Replayed offline on the four real `/look` renders in `UITests/Fixture/data/files` with
    /// `tools/stance.py --breath 0.04 --sway 4.0 --shift 0.006`: 7.34 % (the lane's skin), 9.17,
    /// 9.82, 9.82 — the lane's skin inside the band, the broader bodies just above it and all of
    /// them under half the ceiling.
    static let band: ClosedRange<Float> = 6...8
    /// Past this the "idle" is a dance; the shots lane uses the same number as its backstop.
    static let ceiling: Float = 15

    static func pose(_ stage: AvatarStage3D, clock: Float) {
        let scale = 1 + breath * sin(clock * breathRate)
        let shift = sin(clock * swayRate)
        let lean = swayDeg * .pi / 180 * shift
        let half = stage.height * 0.5
        stage.turntable.simdScale = SIMD3<Float>(repeating: scale)
        stage.turntable.simdPosition.x = stage.width * swayOfWidth * shift - half * sin(lean)
        // The breath scales the figure about the middle of its bounding box (that is where `fit`
        // puts the origin), so half a breath of height would also push the soles below the shadow
        // and lift them off it — the part of the "jump" that belonged to this app and not to the
        // clip. Move the pivot down by exactly that much and the feet stay on the floor while the
        // chest still rises. The lean's own base displacement (`-half·sin`, `-half·(1-cos)`) does the
        // same for the rotation: the body turns about the soles, so a sway no longer skates the feet.
        stage.turntable.simdPosition.y = half * (scale - 1) - half * (1 - cos(lean))
        stage.turntable.eulerAngles.z = lean
    }
}

/// The idle — the clip's own, plus a breath and a weight shift.
///
/// `AvatarRig.json` carries `Locomotion_Rthro_Idle`: 241 keyframes of ten seconds, a CFrame per bone,
/// and the store can replace it with any animation the service read out of a skin (or the one picked
/// in the Animations shelf). This class walks the keys once per rendered frame, slerping between the
/// two that bracket the clock, and applies each bone's delta from the clip's first key.
///
/// A real idle is never perfectly still, and the clip alone was: 0.002 of a model unit on a head that
/// is 5.6 units off the floor is a tenth of a pixel on a phone. `Idle.pose` adds the two motions a
/// standing body actually makes — a breath and a lean at the soles — slowly enough to read as
/// standing rather than swaying.
final class Breather: NSObject, UIGestureRecognizerDelegate, SCNSceneRendererDelegate {
    var stage: AvatarStage3D?
    var angle: Float = 0
    var shownVersion = -1            // which store.modelVersion the view already shows
    var tickedVersion = -2           // the version whose first frame has been reported to the lane
    var touching = false
    var zoom: Float = 1
    private var last: TimeInterval = 0
    private var dawn: TimeInterval = 0     // the first tick's time
    private var frames = 0
    private var told = false
    private var throttled = false
    weak var view: SCNView?

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer else { return true }
        let v = pan.velocity(in: pan.view)
        return abs(v.x) > abs(v.y)          // sideways drags turn, vertical ones scroll the sheet
    }

    func renderer(_ r: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        guard let stage else { return }
        // The first frame drawn after a dress, reported once per version: the shots lane waits for it
        // before it asks the accessibility tree anything (a query into a re-dress times out).
        if tickedVersion != shownVersion {
            tickedVersion = shownVersion
            Probe.tick(shownVersion)
        }
        let dt = last > 0 ? Float(min(max(time - last, 0), 0.1)) : 0
        last = time
        if dawn == 0 { dawn = time }
        frames += 1
        // One line, once, inside the first two seconds: the only way to tell "the idle is subtle"
        // from "the renderer never ticked" without a device.
        let elapsed = time - dawn
        if !told, elapsed >= 1.2 {
            told = true
            if stage.rigged {
                Probe.say("idle: \(frames) ticks in \(String(format: "%.2f", elapsed)) s — keyframes on " +
                          "\(stage.tracks.count) bones (clip \"\(stage.clipName)\" \(String(format: "%.1f", stage.duration)) s), " +
                          "breath ±\(String(format: "%.1f", Idle.breath * 100)) % + a ±\(String(format: "%.1f", Idle.swayDeg))° lean at the soles")
            } else {
                Probe.say("idle: \(frames) ticks in \(String(format: "%.2f", elapsed)) s — no skeleton bound, breathing only")
            }
        }
        // The shots lane measures the idle from three frames taken in the first ~3 s and never needs
        // another moving frame after that: a software-Metal runner that keeps drawing at 12 fps for
        // the next three minutes starves the accessibility snapshots the rest of the test takes
        // ("Timed out while evaluating UI query"). Measured and then throttled, not turned off.
        if throttled == false, elapsed >= 8, ProcessInfo.processInfo.arguments.contains("-uitest") {
            throttled = true
            view?.preferredFramesPerSecond = 3
            Probe.say("idle: throttled to 3 fps for the test run (the motion has been measured)")
        }
        stage.turntable.eulerAngles.y = angle
        stage.eye.position = SCNVector3(0, stage.height * 0.03, -stage.distance * stage.zoom)

        // The breath and the weight shift, from the one place that defines them (`Idle`), so the
        // numbers in probe.log are the numbers on screen.
        Idle.pose(stage, clock: Float(time))

        guard stage.rigged, stage.duration > 0 else { return }
        var now = Float(time).truncatingRemainder(dividingBy: stage.duration)
        if now < 0 { now += stage.duration }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        SCNTransaction.disableActions = true
        for (node, track) in stage.tracks {
            let (place, turn) = track.sample(now)
            node.simdPosition = place
            node.simdOrientation = turn
        }
        // …and the layer that makes it read as a body rather than a tilting picture: shoulders with
        // the breath, the chest against the lean, the head keeping its gaze level. Same two rhythms
        // as `Idle.pose`, applied to the bones the clip just posed.
        Idle.articulate(stage, clock: Float(time))
        SCNTransaction.commit()
    }
}

/// An `SCNView` that starts its own clock the moment it has a window, and says so in probe.log.
final class IdleStageView: SCNView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        isPlaying = true
        rendersContinuously = true
        Probe.say("idle: stage in window, playing=\(isPlaying) continuous=\(rendersContinuously) fps=\(preferredFramesPerSecond)")
    }
}

struct Avatar3DView: UIViewRepresentable {
    let version: Int
    var zoom: CGFloat = 1
    var skin: String? = nil
    var animate = false

    func makeCoordinator() -> Breather { Breather() }

    func makeUIView(context: Context) -> SCNView {
        let view = IdleStageView()
        view.backgroundColor = .clear
        // The simulator renders Metal in software. 60 fps with 4× MSAA eats every core of the
        // runner and starves the accessibility snapshots the shots lane takes (its first query
        // aborts with "Timed out while evaluating UI query"). Under `-uitest` the idle still moves
        // — which is what the pixel diff measures — at a fifth of the cost.
        let testing = ProcessInfo.processInfo.arguments.contains("-uitest")
        view.antialiasingMode = testing ? .none : .multisampling4X
        // Previews (profile, overview) hold the rest pose: the idle belongs to the skin editor.
        view.isPlaying = animate
        view.rendersContinuously = animate
        view.preferredFramesPerSecond = testing ? 12 : 60
        view.scene = nil
        view.delegate = context.coordinator                    // the idle tick, frame by frame
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "avatar3D"
        view.accessibilityLabel = "Your avatar. Drag to turn it."
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Breather.pan(_:)))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        // SCNView.delegate is weak: keep the coordinator (and through it the stage) alive for the
        // whole life of the view, not just for the representable's update call.
        context.coordinator.view = view
        context.coordinator.zoom = Float(zoom)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        AvatarScene.setHeadSkin(skin)          // the stand-in head, if one is ever needed
        // The sheet's drag writes this every frame it moves; the camera follows it on the next
        // render tick, so the pull-back is part of the gesture and not an animation of its own.
        context.coordinator.zoom = Float(zoom)
        context.coordinator.stage?.zoom = Float(zoom)
        guard context.coordinator.shownVersion != version else { return }
        context.coordinator.shownVersion = version
        if let stage = context.coordinator.stage, AvatarScene.refresh(into: stage) {
            // a new outfit on the SAME scene: only the character changes
            stage.turntable.eulerAngles.y = context.coordinator.angle
            stage.zoom = context.coordinator.zoom
            view.scene = stage.scene
            view.pointOfView = stage.eye
            // assigning a scene is the one moment the clock can stop on its own; start it again.
            view.isPlaying = animate
            view.rendersContinuously = animate
            Probe.say("idle: outfit swapped into a live stage (v\(version)), playing=\(view.isPlaying), animate=\(animate)")
            Probe.stage(version)      // the lane waits for builds to stop, it cannot query during one
            return
        }
        let made = AvatarScene.make()
        made?.zoom = context.coordinator.zoom
        view.scene = made?.scene
        view.pointOfView = made?.eye
        view.isPlaying = animate
        view.rendersContinuously = animate
        context.coordinator.stage = made
        made?.turntable.eulerAngles.y = context.coordinator.angle
        Probe.say("idle: stage built (v\(version)) scene=\(made != nil) playing=\(view.isPlaying)")
        Probe.stage(version)          // built: the lane may look at the tree again
    }
}

extension Breather {
    // drag to turn — one gesture, like the original's editor
    @objc func pan(_ g: UIPanGestureRecognizer) {
        angle += Float(g.translation(in: g.view).x) * 0.012
        g.setTranslation(.zero, in: g.view)
        touching = g.state != .ended && g.state != .cancelled
        stage?.turntable.eulerAngles.y = angle
        if g.state == .ended {
            let spin = Float(g.velocity(in: g.view).x) * 0.012 * 0.25
            angle += spin
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.6
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
            stage?.turntable.eulerAngles.y = angle
            SCNTransaction.commit()
        }
    }
}

struct AvatarStage: View {
    @EnvironmentObject var store: Store
    var flat = false
    var zoom: CGFloat = 1
    /// A preview of the character outside the skin editor (profile, overview) shows a still figure:
    /// the idle belongs to the editor, every other screen holds the rest pose.
    var animated = false
    var body: some View {
        if store.modelVersion > 0, !flat {
            Avatar3DView(version: store.modelVersion, zoom: zoom, skin: Build.skin(in: store.profile.definition),
                         animate: animated)
        } else {
            AvatarPicture(image: store.avatar)
        }
    }
}
