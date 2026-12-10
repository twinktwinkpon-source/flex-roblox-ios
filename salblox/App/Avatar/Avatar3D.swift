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
    /// `t0` is when the wear was asked for, so the three lines this writes name the slow stage:
    /// `t1 files` = the OBJ is on disk (a hit costs ~0 ms), `t2 scene` = the mesh is parsed and the
    /// geometry built — everything between t2 and the store's `t3` is out of our hands.
    @discardableResult
    static func install(_ look: Look, since t0: Date) async throws -> Bool {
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
        Probe.say("wear t1 files \(Probe.ms(t0)) key=\(stamp.prefix(10)) cache=\(unchanged)")
        let parse = Date()
        guard let model = await AvatarScene.read(kept) else {
            throw BloxError.said("The avatar service sent a model the app can't read.")
        }
        await AvatarScene.use(model)
        Probe.say("wear t2 scene \(Probe.ms(t0)) parse=\(Probe.ms(parse))")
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
/// can replace the geometry without throwing the camera and idle phase away.
final class AvatarStage3D {
    let scene: SCNScene
    let turntable: SCNNode
    let sway: SCNNode
    let model: SCNNode
    let eye: SCNNode
    var height: Float = 1
    var width: Float = 1
    var distance: Float = 1

    init(scene: SCNScene, turntable: SCNNode, sway: SCNNode, model: SCNNode, eye: SCNNode) {
        self.scene = scene
        self.turntable = turntable
        self.sway = sway
        self.model = model
        self.eye = eye
    }
}

@MainActor
enum AvatarScene {
    private static var shared: (geometry: SCNGeometry, min: [Float], max: [Float])?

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
        shared = (geometry, b.min, b.max)
    }

    // The original's Avatar page, copied rather than re-invented (roblox-larp-src, Avatar3D.make):
    //   * `scene.background.contents = UIColor.clear` — the 3D block is transparent and the page's
    //     own backdrop shows through. The hand-drawn gradient that used to live here was the black
    //     box the owner saw around the character.
    //   * the bbox CENTRE goes on the origin on all three axes, and the eye sits 3% of the height
    //     above it, looking at that centre, `1.1 ×` the tight fit away, fov 30.
    //   * no podium, no floor plane: the original has no ground under the feet, so there is nothing
    //     for the character to hover above — the sole-anchored disc is what read as levitation.
    static func make() -> AvatarStage3D? {
        guard let built = shared else { return nil }
        let scene = SCNScene()
        scene.background.contents = UIColor.clear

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

        let stage = AvatarStage3D(scene: scene, turntable: turntable, sway: sway, model: model, eye: eye)
        fit(stage, lo: built.min, hi: built.max)
        return stage
    }

    /// Replace the character in an existing scene. The camera and the idle phase survive, so
    /// putting on a hat does not throw the view back to frame zero.
    static func refresh(into stage: AvatarStage3D) -> Bool {
        guard let built = shared else { return false }
        stage.model.geometry = built.geometry
        fit(stage, lo: built.min, hi: built.max)
        return true
    }

    /// Frame whatever mesh is in the scene, exactly as the original does it: the model is moved so
    /// its bounding-box centre is the origin, the eye stands `0.03 × height` above that centre at
    /// `1.1 ×` the tight fit and looks straight at it. `lo`/`hi` are the OBJ's own world numbers
    /// (y≈100 on this rig), so the position is a translation of real coordinates — the same array
    /// the geometry was built from, no scale is applied anywhere. Re-run on every geometry swap
    /// because a hat changes the height.
    private static func fit(_ stage: AvatarStage3D, lo: [Float], hi: [Float]) {
        guard hi[1] > lo[1] else { return }
        let height = hi[1] - lo[1]
        let width = max(hi[0] - lo[0], hi[2] - lo[2])
        let distance = max(height, width) / 2 / tan(15 * Float.pi / 180) * 1.1

        stage.model.position = SCNVector3(-(lo[0] + hi[0]) / 2, -(lo[1] + hi[1]) / 2, -(lo[2] + hi[2]) / 2)
        stage.eye.position = SCNVector3(0, height * 0.03, -distance)
        stage.eye.look(at: SCNVector3(0, 0, 0))

        stage.height = height
        stage.width = width
        stage.distance = distance
        Probe.say("scene: lo=\(lo[0]),\(lo[1]),\(lo[2]) hi=\(hi[0]),\(hi[1]),\(hi[2]) h=\(height) w=\(width) eye=\(height * 0.03) dist=\(distance)")
    }

    static func snapshot(side: CGFloat = 720) -> UIImage? {
        guard let made = make(), let device = MTLCreateSystemDefaultDevice() else { return nil }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = made.scene
        renderer.pointOfView = made.eye
        return renderer.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
    }
}

/// The idle. The model is a plain OBJ from `avatar-3d` — no skeleton, no skin, no bones in the file
/// (checked with `grep '^o \|^g ' a.obj`: groups are meshes, never joints), so a Breather cannot
/// drive a rig. Instead it moves the nodes: the whole character slowly turns (1.2°/s) and rolls a
/// fraction of a degree, which is what a standing idle reads as.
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
        // No vertical bob and no positional move: the frame the model hangs from has the bbox
        // centre at the origin (see fit), so a small roll can never lift the figure or slide it off
        // where the eyes expect it — that was the "levitation".
        stage.sway.position.y = 0
        stage.sway.eulerAngles.z = sin(t * 0.9) * 0.008                 // ±0.46° about the chest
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
