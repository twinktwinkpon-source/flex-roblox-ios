import SwiftUI
import SalBloxKit
import SceneKit
import CryptoKit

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
    @discardableResult
    static func install(_ look: Look) async throws -> Bool {
        let files = FileManager.default
        let started = Date()
        let stamp = fingerprint(look)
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
            for (n, link) in ([look.obj, look.mtl] + look.textures).enumerated() {
                guard let url = URL(string: link) else { throw BloxError.said("The avatar service sent a model the app can't read.") }
                do {
                    try await Roblox.fetch(url).write(to: fresh.appendingPathComponent(url.lastPathComponent))
                } catch {
                    if n >= 2 { continue }
                    throw error
                }
            }
            files.createFile(atPath: fresh.appendingPathComponent("done").path, contents: Data())
            try? files.removeItem(at: kept)
            try files.moveItem(at: fresh, to: kept)
            prune(keeping: stamp)
            Probe.say("model: \(stamp.prefix(10)) fetched in \(Probe.ms(started))")
        }
        try? Data(stamp.utf8).write(to: keyFile, options: .atomic)
        let parse = Date()
        guard let model = await AvatarScene.read(kept) else {
            throw BloxError.said("The avatar service sent a model the app can't read.")
        }
        await AvatarScene.use(model)
        Probe.say("model: \(stamp.prefix(10)) onDevice=\(unchanged) total=\(Probe.ms(started)) parse=\(Probe.ms(parse))")
        return !unchanged
    }

    /// Three outfits is plenty of history on a phone; the service sweeps its own copies after two days.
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
        for (name, _) in folders.dropFirst(2) {
            try? files.removeItem(at: root.appendingPathComponent(name))
        }
    }

    static func wipe() {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: keyFile)
    }
}

struct AvatarModel: @unchecked Sendable {
    let mesh: Mesh
    let materials: [String: MeshMaterial]
    let pictures: [String: UIImage]
}

/// The built scene: the turntable (yaw), a sway pivot (the idle) and the model itself, so a new look
/// can replace the geometry without throwing the camera, floor and idle phase away.
final class AvatarStage3D {
    let scene: SCNScene
    let turntable: SCNNode
    let sway: SCNNode
    let model: SCNNode
    let eye: SCNNode
    let podium: SCNNode
    let floor: SCNNode
    let dark: Bool
    var height: Float = 1
    var width: Float = 1
    var distance: Float = 1

    init(scene: SCNScene, turntable: SCNNode, sway: SCNNode, model: SCNNode,
         eye: SCNNode, podium: SCNNode, floor: SCNNode, dark: Bool) {
        self.scene = scene
        self.turntable = turntable
        self.sway = sway
        self.model = model
        self.eye = eye
        self.podium = podium
        self.floor = floor
        self.dark = dark
    }
}

@MainActor
enum AvatarScene {
    private static var shared: (geometry: SCNGeometry, min: [Float], max: [Float], stance: Float)?

    nonisolated static func read(_ folder: URL) async -> AvatarModel? {
        await Task.detached(priority: .userInitiated) { () -> AvatarModel? in
            guard let obj = try? String(contentsOf: folder.appendingPathComponent("a.obj"), encoding: .utf8) else { return nil }
            let mesh = parseObj(obj)
            guard mesh.corners > 0, !mesh.parts.isEmpty else { return nil }
            let materials = (try? String(contentsOf: folder.appendingPathComponent("a.mtl"), encoding: .utf8)).map(parseMtl) ?? [:]
            var pictures: [String: UIImage] = [:]
            for file in Set(materials.values.compactMap(\.texture)) {
                if let data = try? Data(contentsOf: folder.appendingPathComponent(file)) { pictures[file] = UIImage(data: data) }
            }
            return AvatarModel(mesh: mesh, materials: materials, pictures: pictures)
        }.value
    }

    static func prepare() async -> Bool {
        guard let model = await read(ModelFiles.dir) else { return false }
        use(model)
        return true
    }

    static func forget() { shared = nil }

    static func use(_ model: AvatarModel) {
        let mesh = model.mesh
        func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic, _ width: Int) -> SCNGeometrySource {
            let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
            return SCNGeometrySource(data: data, semantic: semantic, vectorCount: values.count / width, usesFloatComponents: true,
                                     componentsPerVector: width, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                     dataStride: MemoryLayout<Float>.size * width)
        }
        let elements = mesh.parts.map { part in
            SCNGeometryElement(data: part.indices.withUnsafeBufferPointer { Data(buffer: $0) }, primitiveType: .triangles,
                               primitiveCount: part.indices.count / 3, bytesPerIndex: MemoryLayout<Int32>.size)
        }
        let geometry = SCNGeometry(sources: [source(mesh.positions, .vertex, 3), source(mesh.normals, .normal, 3),
                                             source(mesh.uvs, .texcoord, 2)], elements: elements)
        geometry.materials = mesh.parts.map { part in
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
            return m
        }
        let b = mesh.bounds
        // How wide the shoes are. The whole mesh's x/z extent is the arms, and a disc cut to that
        // is wider than the character and reads as a stage; the bottom 6% of the height is feet.
        let foot = b.min[1] + (b.max[1] - b.min[1]) * 0.06
        var low = (x: Float.infinity, z: Float.infinity)
        var high = (x: -Float.infinity, z: -Float.infinity)
        var i = 0
        while i + 2 < mesh.positions.count {
            if mesh.positions[i + 1] <= foot {
                let x = mesh.positions[i], z = mesh.positions[i + 2]
                low.x = min(low.x, x)
                low.z = min(low.z, z)
                high.x = max(high.x, x)
                high.z = max(high.z, z)
            }
            i += 3
        }
        let stance = low.x.isFinite && high.x.isFinite ? max(high.x - low.x, high.z - low.z) : 0
        shared = (geometry, b.min, b.max, stance)
    }

    // The original's Avatar page: the character stands centred on a round podium, the camera at
    // chest height looking slightly down — never the old dead-on full-height framing.
    // The app pins `.dark` on the whole tree (SalBloxApp), so the stage defaults to its dark room;
    // the parameter exists so a light stage stays possible instead of being a rewrite.
    //
    // The backdrop is a theme gradient plus one soft floor plane. Roblox's own web 3D block is drawn
    // by Babylon with a transparent clear and no environment texture of its own (checked 2026-12-09:
    // Thumbnails3d.js carries `environmentTexture:null` and the only skybox it knows is the Babylon
    // playground's; thumbnails.roblox.com/v1/users/avatar-3d wants a login, and guessed rbxcdn
    // env-map paths answer 403), so a real environment map cannot be shipped — the gradient IS the
    // authentic backdrop.
    static func make(style: UIUserInterfaceStyle = .dark) -> AvatarStage3D? {
        guard let built = shared else { return nil }
        let dark = style == .dark
        let scene = SCNScene()
        scene.background.contents = studioGradient(dark: dark)

        let model = SCNNode(geometry: built.geometry)
        let sway = SCNNode()
        sway.addChildNode(model)
        let turntable = SCNNode()
        turntable.addChildNode(sway)
        scene.rootNode.addChildNode(turntable)

        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.zNear = 0.1
        camera.zFar = 1000
        let eye = SCNNode()
        eye.camera = camera
        scene.rootNode.addChildNode(eye)

        // the podium under the feet, like the studio base behind the original's character
        let podium = SCNNode(geometry: SCNCylinder(radius: 1, height: 0.06))
        scene.rootNode.addChildNode(podium)

        // one wide, gently lit floor plane: the character reads against a clean backdrop
        let floor = SCNNode(geometry: SCNPlane(width: 1, height: 1))
        floor.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        floor.renderingOrder = -10
        scene.rootNode.addChildNode(floor)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 900
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 500
        key.eulerAngles = SCNVector3(-0.5, Float.pi + 0.5, 0)
        scene.rootNode.addChildNode(key)

        let stage = AvatarStage3D(scene: scene, turntable: turntable, sway: sway, model: model,
                                  eye: eye, podium: podium, floor: floor, dark: dark)
        fit(stage, lo: built.min, hi: built.max, stance: built.stance)
        return stage
    }

    /// Replace the character in an existing scene. The camera, the podium, the floor and the idle
    /// phase all survive, so putting on a hat does not throw the view back to frame zero.
    static func refresh(into stage: AvatarStage3D) -> Bool {
        guard let built = shared else { return false }
        stage.model.geometry = built.geometry
        fit(stage, lo: built.min, hi: built.max, stance: built.stance)
        return true
    }

    /// Frame whatever mesh is in the scene: the shoes on the disc, the eye where the owner's own
    /// source puts it (Avatar3D.make: a tenth of the height farther back than a tight fit, the eye
    /// 3% of the height above the middle, looking at the middle), the floor under the feet.
    /// Re-run on every geometry swap because a hat changes the height.
    private static func fit(_ stage: AvatarStage3D, lo: [Float], hi: [Float], stance: Float) {
        guard hi[1] > lo[1] else { return }
        let height = hi[1] - lo[1]
        let width = max(hi[0] - lo[0], hi[2] - lo[2])
        let distance = max(height, width) / 2 / tan(15 * Float.pi / 180) * 1.12

        // y = 0 is the ground, and the feet are exactly on it. Centring the mesh on its own middle
        // is what made a breathing bob read as levitation and a roll swing the shoes off the disc:
        // the pivot was the belly, so every idle frame moved the feet and the character hung.
        stage.model.position = SCNVector3(-(lo[0] + hi[0]) / 2, -lo[1], -(lo[2] + hi[2]) / 2)
        stage.eye.position = SCNVector3(0, height * 0.53, -distance)   // 3% of the height above the middle
        stage.eye.look(at: SCNVector3(0, height * 0.50, 0))

        let disc = SCNCylinder(radius: CGFloat(max(stance, width * 0.12) * 0.85), height: 0.06)
        let discMaterial = SCNMaterial()
        discMaterial.lightingModel = .lambert
        discMaterial.diffuse.contents = stage.dark ? UIColor(white: 0.42, alpha: 1) : UIColor(white: 0.82, alpha: 1)
        disc.materials = [discMaterial]
        stage.podium.geometry = disc
        stage.podium.position = SCNVector3(0, -0.03, 0)                 // its top is the soles' plane

        // The floor is the disc's own bottom, one hair lower: the soles (y=0) sit on the disc, the
        // disc on the floor, and nothing is drawn through the character's shins.
        let plane = SCNPlane(width: CGFloat(width) * 6, height: CGFloat(distance) * 6)
        let floorMaterial = SCNMaterial()
        floorMaterial.lightingModel = .lambert
        floorMaterial.diffuse.contents = stage.dark ? UIColor(white: 0.15, alpha: 1) : UIColor(white: 0.93, alpha: 1)
        floorMaterial.isDoubleSided = true
        plane.materials = [floorMaterial]
        stage.floor.geometry = plane
        stage.floor.position = SCNVector3(0, -0.065, 0)

        stage.height = height
        stage.width = width
        stage.distance = distance
    }

    static func snapshot(side: CGFloat = 720) -> UIImage? {
        guard let made = make(), let device = MTLCreateSystemDefaultDevice() else { return nil }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = made.scene
        renderer.pointOfView = made.eye
        return renderer.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
    }

    // MARK: studio

    /// A flat two-stop backdrop, drawn once and handed to SceneKit as the scene's sky. It follows
    /// the app theme: near-white in light mode, near-black in dark — the original's avatar stage
    /// sits on the page background, so a fixed white room in dark mode reads as a broken screen.
    private static func studioGradient(dark: Bool) -> UIImage {
        let size = CGSize(width: 6, height: 256)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let top = dark ? UIColor(white: 0.11, alpha: 1) : UIColor(white: 0.97, alpha: 1)
            let bottom = dark ? UIColor(white: 0.05, alpha: 1) : UIColor(white: 1, alpha: 1)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let g = CGGradient(colorsSpace: space, colors: [top.cgColor, bottom.cgColor] as CFArray,
                                     locations: [0, 1]) else { return }
            ctx.cgContext.drawLinearGradient(g, start: .zero,
                                             end: CGPoint(x: 0, y: size.height), options: [])
        }
    }
}

/// The idle. The model is a plain OBJ from `avatar-3d` — no skeleton, no skin, no bones in the file
/// (checked with `grep '^o \\|^g ' a.obj`: groups are meshes, never joints), so a Breather cannot
/// drive a rig. Instead it moves the nodes: the whole character slowly turns (1.2°/s), rises and
/// falls by 0.6% of its own height, and rolls ±0.8°, which is what a standing idle reads as.
/// `SCNView.isPlaying` must be true (with `rendersContinuously`) or SceneKit never calls this.
final class Breather: NSObject, UIGestureRecognizerDelegate, SCNSceneRendererDelegate {
    var stage: AvatarStage3D?
    var angle: Float = 0
    var shownVersion = -1            // which store.modelVersion the view already shows
    var touching = false
    private var last: TimeInterval = 0
    weak var view: SCNView?

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer else { return true }
        let v = pan.velocity(in: pan.view)
        return abs(v.x) > abs(v.y)          // sideways drags turn, vertical ones scroll the sheet
    }

    func renderer(_ r: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        guard let stage else { return }
        let dt = last > 0 ? Float(min(max(time - last, 0), 0.1)) : 0
        last = time
        if !touching { angle += dt * 0.0209 }             // 1.2°/s, frame-rate independent
        let t = Float(time)
        stage.turntable.eulerAngles.y = angle
        // A standing idle may never lift the shoes. The pivot is the soles now, so a small roll
        // swings the body over the feet; there is no vertical bob — that was the levitation.
        stage.sway.position.y = 0
        stage.sway.eulerAngles.z = sin(t * 0.9) * 0.008                 // ±0.46° over the feet
        stage.sway.eulerAngles.x = 0
    }
}

struct Avatar3DView: UIViewRepresentable {
    let version: Int

    func makeCoordinator() -> Breather { Breather() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.isPlaying = true                                  // required: without it the idle delegate never ticks
        view.rendersContinuously = true                        // the idle animation needs every frame
        view.preferredFramesPerSecond = 60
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
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        guard context.coordinator.shownVersion != version else { return }
        context.coordinator.shownVersion = version
        if let stage = context.coordinator.stage, AvatarScene.refresh(into: stage) {
            // a new outfit on the SAME scene: only the character changes
            stage.turntable.eulerAngles.y = context.coordinator.angle
            view.scene = stage.scene
            view.pointOfView = stage.eye
            return
        }
        let made = AvatarScene.make()
        view.scene = made?.scene
        view.pointOfView = made?.eye
        context.coordinator.stage = made
        made?.turntable.eulerAngles.y = context.coordinator.angle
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
    var body: some View {
        if store.modelVersion > 0, !flat {
            Avatar3DView(version: store.modelVersion)
        } else {
            AvatarPicture(image: store.avatar)
        }
    }
}
