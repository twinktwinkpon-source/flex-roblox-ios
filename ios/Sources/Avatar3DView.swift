import SwiftUI
import SceneKit
import UIKit
import Foundation

// MARK: - Outfit feed
//
// Equipping and un-equipping happen on three different screens (гардероб, каталог, аватар),
// but all of them have to move the same 3D rig. One counter every 3D view watches is enough:
// when it ticks, the shared scene re-reads `/larp/worn.json` and re-dresses itself.

final class OutfitFeed: ObservableObject {
    static let shared = OutfitFeed()

    @Published private(set) var version: Int = 0

    @MainActor
    func bump() { version &+= 1 }
}

// MARK: - Scene description

struct Avatar3DConfig: Decodable {
    struct Vec: Decodable {
        let x: Double
        let y: Double
        let z: Double
    }
    struct Cam: Decodable {
        let position: Vec
        let direction: Vec
        let fov: Double
    }
    struct Box: Decodable {
        let min: Vec
        let max: Vec
    }
    let camera: Cam
    let aabb: Box
    let mtl: String
    let obj: String
    let textures: [String]
}

// MARK: - Wavefront OBJ → SceneKit
//
// SceneKit on iOS cannot import OBJ (MDLAsset→SCNScene is macOS-only), so the mesh is
// parsed here and turned into one SCNGeometry per `usemtl` group. The group name is kept
// as the node name: that is what lets an outfit change hide the Dominus horns when the
// hat comes off.

enum ObjLoader {
    private struct Group {
        var positions: [SCNVector3] = []
        var uvs: [CGPoint] = []
        var normals: [SCNVector3] = []
    }

    static func scene(objFile: URL, textures: [String: UIImage]) throws -> (SCNScene, [String: SCNNode]) {
        let text = try String(contentsOf: objFile, encoding: .utf8)

        var positions: [SCNVector3] = []
        var uvs: [CGPoint] = []
        var normals: [SCNVector3] = []

        var groups: [String: Group] = [:]
        var order: [String] = []
        var current = "mesh"

        func parseIndex(_ token: Substring, count: Int) -> Int {
            guard let raw = Int(token) else { return 0 }
            let idx = raw < 0 ? count + raw : raw - 1
            return max(0, min(count - 1, idx))
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let first = parts.first else { continue }
            let head = String(first)

            switch head {
            case "v" where parts.count >= 4:
                positions.append(SCNVector3(Float(parts[1]) ?? 0,
                                            Float(parts[2]) ?? 0,
                                            Float(parts[3]) ?? 0))
            case "vt" where parts.count >= 3:
                uvs.append(CGPoint(x: CGFloat(Float(parts[1]) ?? 0),
                                   y: CGFloat(Float(parts[2]) ?? 0)))
            case "vn" where parts.count >= 4:
                normals.append(SCNVector3(Float(parts[1]) ?? 0,
                                          Float(parts[2]) ?? 0,
                                          Float(parts[3]) ?? 0))
            case "usemtl" where parts.count >= 2:
                current = String(parts[1])
                if groups[current] == nil {
                    groups[current] = Group()
                    order.append(current)
                }
            case "f" where parts.count >= 4:
                var posIdx: [Int] = []
                var uvIdx: [Int] = []
                var nrmIdx: [Int] = []
                for token in parts[1...] {
                    let comps = token.split(separator: "/", omittingEmptySubsequences: false)
                    posIdx.append(parseIndex(comps[0], count: positions.count))
                    if comps.count > 1, !comps[1].isEmpty {
                        uvIdx.append(parseIndex(comps[1], count: uvs.count))
                    } else {
                        uvIdx.append(0)
                    }
                    if comps.count > 2, !comps[2].isEmpty {
                        nrmIdx.append(parseIndex(comps[2], count: normals.count))
                    } else {
                        nrmIdx.append(0)
                    }
                }
                // fan triangulation
                var local = groups[current] ?? Group()
                var tri = 1
                while tri + 1 < posIdx.count {
                    for k in [0, tri, tri + 1] {
                        local.positions.append(positions[posIdx[k]])
                        local.uvs.append(uvs.isEmpty ? .zero : uvs[uvIdx[k]])
                        local.normals.append(normals.isEmpty ? SCNVector3(0, 1, 0) : normals[nrmIdx[k]])
                    }
                    tri += 1
                }
                groups[current] = local
            default:
                break
            }
        }

        let scene = SCNScene()
        var nodes: [String: SCNNode] = [:]

        for name in order {
            guard let group = groups[name], !group.positions.isEmpty else { continue }

            let sources = [
                SCNGeometrySource(vertices: group.positions),
                SCNGeometrySource(textureCoordinates: group.uvs),
                SCNGeometrySource(normals: group.normals)
            ]
            let indices = (0..<Int32(group.positions.count)).map { $0 }
            let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
            let geometry = SCNGeometry(sources: sources, elements: [element])

            let material = SCNMaterial()
            material.name = name
            let key = name.lowercased().contains("dominus") ? "dom.png" : "body.png"
            if let image = textures[key] {
                material.diffuse.contents = image
                material.diffuse.wrapS = .repeat
                material.diffuse.wrapT = .repeat
                material.diffuse.mipFilter = .linear
            }
            material.lightingModel = .blinn
            material.isDoubleSided = true
            material.locksAmbientWithDiffuse = true
            geometry.materials = [material]

            let node = SCNNode(geometry: geometry)
            node.name = name
            nodes[name] = node
            scene.rootNode.addChildNode(node)
        }

        return (scene, nodes)
    }
}

// MARK: - Shared 3D store
//
// One scene for the whole app: the avatar hero, the wardrobe preview and the full-screen
// board host the same SCNScene, so the rig is parsed once and an outfit change shows up on
// every screen at the same moment. Not actor-isolated as a class so SwiftUI views can hold
// it from a property initialiser; every mutation happens in a @MainActor method.

final class Avatar3DStore: ObservableObject {
    static let shared = Avatar3DStore()

    @Published private(set) var scene: SCNScene?
    @Published private(set) var error: String?
    @Published private(set) var syncing = false

    /// Materials the baked rig models itself, mapped to the asset that must be worn for
    /// them to appear. Everything else the account wears on the head arrives as a sprite.
    private let modeled: [String: Int] = ["Dominus": 21070012]
    /// Slots that make sense as a billboard over the head.
    private let spriteSlots: Set<String> = ["Hat", "HairAccessory"]

    private var base: URL?
    private var materialNodes: [String: SCNNode] = [:]
    private var spriteRoot: SCNNode?
    private var headNode: SCNNode?
    private var running = false
    private var syncedVersion = -1

    // MARK: Load

    @MainActor
    func load(base url: URL, force: Bool = false) async {
        if running { return }
        if scene != nil && base == url && !force { return }

        running = true
        error = nil
        if force { scene = nil }

        do {
            let config = try await fetchConfig(base: url)
            let dir = try cacheDirectory()
            let objURL = try absolute(config.obj, base: url)
            let mtlURL = try absolute(config.mtl, base: url)
            let objFile = dir.appendingPathComponent("scene.obj")
            let mtlFile = dir.appendingPathComponent("scene.mtl")

            try await download(objURL, to: objFile, force: force)
            try await download(mtlURL, to: mtlFile, force: force)

            var images: [String: UIImage] = [:]
            for (index, texture) in config.textures.enumerated() {
                if let u = URL(string: texture) {
                    let ext = u.lastPathComponent.isEmpty ? "png" : u.lastPathComponent
                    let file = dir.appendingPathComponent("tex\(index)-\(ext)")
                    try await download(u, to: file, force: force)
                    if let image = UIImage(contentsOfFile: file.path) {
                        images[u.lastPathComponent] = image
                    }
                }
            }

            let (built, nodes) = try ObjLoader.scene(objFile: objFile, textures: images)
            dress(built, config: config)

            materialNodes = nodes
            headNode = nodes["BodySkin"] ?? nodes.first(where: { $0.key.lowercased().contains("head") })?.value

            spriteRoot?.removeFromParentNode()
            let sprites = SCNNode()
            sprites.name = "sprites"
            built.rootNode.addChildNode(sprites)
            spriteRoot = sprites

            base = url
            scene = built
            syncedVersion = -1
            error = nil
        } catch {
            self.error = error.localizedDescription
        }

        running = false
    }

    // MARK: Outfit

    /// Re-reads the worn list and re-dresses the shared rig. Cheap: no mesh is rebuilt.
    @MainActor
    func syncIfNeeded() async {
        guard let base = base, scene != nil else { return }
        guard syncedVersion != OutfitFeed.shared.version else { return }
        syncedVersion = OutfitFeed.shared.version
        syncing = true
        defer { syncing = false }

        let snap = await wornSnapshot(base: base)
        await apply(worn: snap.ids, meta: snap.meta, base: base)
    }

    private struct WornMeta: Decodable {
        let name: String?
        let assetTypeName: String?
    }

    private struct WornFile: Decodable {
        let ids: [Int]
        let meta: [String: WornMeta]?

        enum CodingKeys: String, CodingKey { case ids, meta }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ids = (try? c.decode([Int].self, forKey: .ids)) ?? []
            meta = try? c.decode([String: WornMeta].self, forKey: .meta)
        }
    }

    private func wornSnapshot(base: URL) async -> (ids: Set<Int>, meta: [String: WornMeta]) {
        guard let url = URL(string: "/larp/worn.json", relativeTo: base) else { return ([], [:]) }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (200..<300).contains((resp as? HTTPURLResponse)?.statusCode ?? 0),
              let file = try? JSONDecoder().decode(WornFile.self, from: data)
        else { return ([], [:]) }
        return (Set(file.ids), file.meta ?? [:])
    }

    @MainActor
    private func apply(worn: Set<Int>, meta: [String: WornMeta], base: URL) async {
        // 1. Parts the mesh already models are simply shown or hidden.
        for (material, assetID) in modeled {
            materialNodes[material]?.isHidden = !worn.contains(assetID)
        }

        // 2. Anything else worn on the head becomes a sprite hanging over the head.
        var wanted: [Int] = []
        for id in worn {
            if modeled.values.contains(id) { continue }
            guard let slot = meta[String(id)]?.assetTypeName, spriteSlots.contains(slot) else { continue }
            wanted.append(id)
        }
        wanted.sort()

        guard let root = spriteRoot else { return }
        root.childNodes.forEach { $0.removeFromParentNode() }
        guard !wanted.isEmpty else { return }

        let images = await spriteImages(ids: wanted, base: base)
        guard !images.isEmpty else { return }
        root.childNodes.forEach { $0.removeFromParentNode() }

        let head = headBounds()
        var index = 0
        for id in wanted {
            guard let image = images[id] else { continue }
            root.addChildNode(spriteNode(image: image, head: head, index: index))
            index += 1
        }
    }

    /// Head box taken from the rig itself, so the sprite sits on the head whatever the
    /// model's scale is.
    private func headBounds() -> (min: SCNVector3, max: SCNVector3) {
        if let head = headNode {
            let box = head.boundingBox
            if box.max.x > box.min.x, box.max.y > box.min.y { return (box.min, box.max) }
        }
        guard let scene = scene else {
            return (SCNVector3(-0.6, 104, -0.6), SCNVector3(0.6, 105.2, 0.6))
        }
        let box = scene.rootNode.boundingBox
        let height = box.max.y - box.min.y
        return (SCNVector3(-0.6, box.max.y - height * 0.20, -0.6),
                SCNVector3(0.6, box.max.y - height * 0.05, 0.6))
    }

    private func spriteNode(image: UIImage, head: (min: SCNVector3, max: SCNVector3), index: Int) -> SCNNode {
        let width = CGFloat(head.max.x - head.min.x) * 1.9
        let side = max(width, 0.8)
        let plane = SCNPlane(width: side, height: side)

        let material = SCNMaterial()
        material.diffuse.contents = image
        material.diffuse.mipFilter = .linear
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.transparencyMode = .aOne
        plane.materials = [material]

        let node = SCNNode(geometry: plane)
        node.name = "sprite-\(index)"
        let cx = (head.min.x + head.max.x) / 2
        let cz = (head.min.z + head.max.z) / 2
        let lift = Float(side) * 0.30
        node.position = SCNVector3(cx, head.max.y + lift, cz)
        node.constraints = [SCNBillboardConstraint()]
        node.renderingOrder = 90 + index
        return node
    }

    private func spriteImages(ids: [Int], base: URL) async -> [Int: UIImage] {
        guard !ids.isEmpty else { return [:] }
        let list = ids.prefix(20).map(String.init).joined(separator: ",")
        guard let url = URL(string: "/rbxthumb/v1/assets?assetIds=\(list)&size=420x420&format=Png", relativeTo: base) else {
            return [:]
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (200..<300).contains((resp as? HTTPURLResponse)?.statusCode ?? 0),
              let page = try? JSONDecoder().decode(ThumbResponse.self, from: data)
        else { return [:] }

        var out: [Int: UIImage] = [:]
        for entry in page.data {
            guard let src = URL(string: entry.imageUrl) else { continue }
            var imgReq = URLRequest(url: src)
            imgReq.timeoutInterval = 20
            if let (raw, response) = try? await URLSession.shared.data(for: imgReq),
               (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0),
               let image = UIImage(data: raw) {
                out[entry.targetId] = image
            }
        }
        return out
    }

    // MARK: Scene dressing

    /// Camera, lights and framing around the rig recorded by the mirror.
    private func dress(_ scene: SCNScene, config: Avatar3DConfig) {
        let camera = SCNCamera()
        camera.fieldOfView = CGFloat(config.camera.fov)
        camera.zNear = 0.05
        camera.zFar = 400

        // avatar3d.json carries Roblox's own thumbnail camera. The rig is exported in Roblox's
        // avatar-3d frame (feet at -Z) and the model we serve is no longer turned 180°, so the
        // recorded camera already sits on the face side — use it as-is. Mirroring it here, as an
        // earlier build did to compensate for the rotated rig, now shows the back of the hood.
        let center = SCNVector3(Float((config.aabb.min.x + config.aabb.max.x) / 2),
                                Float((config.aabb.min.y + config.aabb.max.y) / 2),
                                Float((config.aabb.min.z + config.aabb.max.z) / 2))
        let recordedX = Float(config.camera.position.x)
        let recordedY = Float(config.camera.position.y)
        let recordedZ = Float(config.camera.position.z)

        let camNode = SCNNode()
        camNode.camera = camera
        camNode.position = SCNVector3(recordedX, recordedY, recordedZ)
        scene.rootNode.addChildNode(camNode)
        camNode.look(at: center)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 620
        ambient.light?.color = UIColor(white: 1.0, alpha: 1.0)
        scene.rootNode.addChildNode(ambient)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 900
        key.light?.castsShadow = false
        key.position = SCNVector3(-6, 120, 8)
        key.look(at: SCNVector3(0, 102, 0))
        scene.rootNode.addChildNode(key)

        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 260
        fill.position = SCNVector3(6, 110, 8)
        fill.look(at: SCNVector3(0, 102, 0))
        scene.rootNode.addChildNode(fill)

        scene.background.contents = UIColor.clear
    }

    // MARK: Network

    private func fetchConfig(base: URL) async throws -> Avatar3DConfig {
        guard let u = URL(string: "/larp/avatar3d.json", relativeTo: base) else { throw RobloxError.badURL }
        var req = URLRequest(url: u)
        req.timeoutInterval = 25
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw RobloxError.status(code) }
        return try JSONDecoder().decode(Avatar3DConfig.self, from: data)
    }

    private func absolute(_ path: String, base: URL) throws -> URL {
        if let absolute = URL(string: path), absolute.scheme != nil { return absolute }
        guard let u = URL(string: path, relativeTo: base) else { throw RobloxError.badURL }
        return u
    }

    private func cacheDirectory() throws -> URL {
        let fm = FileManager.default
        let root = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = root.appendingPathComponent("av3d", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func download(_ source: URL, to dest: URL, force: Bool) async throws {
        let fm = FileManager.default
        if !force, let attrs = try? fm.attributesOfItem(atPath: dest.path),
           let size = attrs[.size] as? Int, size > 1024 {
            return
        }
        let (tmp, resp) = try await URLSession.shared.download(from: source)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw RobloxError.status(code) }
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: tmp, to: dest)
    }
}

// MARK: - SceneKit host

struct AvatarSceneView: UIViewRepresentable {
    let scene: SCNScene

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = scene
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.isPlaying = false
        view.rendersContinuously = false
        view.preferredFramesPerSecond = 30
        view.pointOfView = scene.rootNode.childNodes.first { $0.camera != nil }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        if view.scene !== scene {
            view.scene = scene
            view.pointOfView = scene.rootNode.childNodes.first { $0.camera != nil }
        }
    }
}

// MARK: - SwiftUI wrapper

struct Avatar3DView: View {
    let base: URL

    @ObservedObject private var store = Avatar3DStore.shared
    @ObservedObject private var outfit = OutfitFeed.shared

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.16), Color(white: 0.09)],
                           startPoint: .top, endPoint: .bottom)

            if let scene = store.scene {
                AvatarSceneView(scene: scene)

                if store.syncing {
                    VStack {
                        HStack {
                            Spacer()
                            Text("Примеряю образ")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.black.opacity(0.45))
                                .foregroundColor(.white.opacity(0.8))
                                .clipShape(Capsule())
                                .padding(10)
                        }
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
            } else if let error = store.error {
                VStack(spacing: 10) {
                    Image(systemName: "cube.transparent").font(.system(size: 30)).foregroundColor(.white.opacity(0.35))
                    Text("3D не загрузился").font(.footnote.weight(.semibold)).foregroundColor(.white.opacity(0.7))
                    Text(error).font(.caption2).foregroundColor(.white.opacity(0.45)).multilineTextAlignment(.center)
                    Button("Ещё раз") {
                        Task {
                            await store.load(base: base, force: true)
                            await store.syncIfNeeded()
                        }
                    }
                    .font(.caption.weight(.bold)).foregroundColor(Color(red: 0, green: 0.64, blue: 1))
                }
                .padding(16)
            } else {
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("Собираю 3D-аватар").font(.caption).foregroundColor(.white.opacity(0.5))
                }
            }
        }
        .task {
            await store.load(base: base)
            await store.syncIfNeeded()
        }
        .onChange(of: outfit.version) { _ in
            Task { await store.syncIfNeeded() }
        }
    }
}
