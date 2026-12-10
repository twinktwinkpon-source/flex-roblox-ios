import SwiftUI
import Foundation
import SalBloxKit
import SceneKit
import UIKit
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

/// The built scene: the turntable (yaw), a sway pivot (the idle), a soft floor shadow and the model
/// itself, so a new look can replace the geometry without throwing the camera and idle phase away.
final class AvatarStage3D {
    let scene: SCNScene
    let turntable: SCNNode
    let sway: SCNNode
    let model: SCNNode
    let shadow: SCNNode
    let eye: SCNNode
    var height: Float = 1
    var width: Float = 1
    var distance: Float = 1

    init(scene: SCNScene, turntable: SCNNode, sway: SCNNode, model: SCNNode, shadow: SCNNode, eye: SCNNode) {
        self.scene = scene
        self.turntable = turntable
        self.sway = sway
        self.model = model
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
    //   * no podium: a podium is a lit cylinder with visible edges, which reads as a cube under a
    //     standing figure. What the original does have is a soft shadow where the soles meet the
    //     floor, so the figure is not floating — that is `AvatarShadow`, a flat gradient with no
    //     geometry you can see the edges of.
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

        let stage = AvatarStage3D(scene: scene, turntable: turntable, sway: sway, model: model, shadow: shadow, eye: eye)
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
        // The soles sit at -height/2 once the bbox centre owns the origin. The pool of shade is laid
        // there, 1.35 × the width across and 0.62 of that deep: wide and shallow, the way a soft
        // light on a floor looks from a camera at chest height. A hair below the soles so it can
        // never paint over them.
        stage.shadow.position = SCNVector3(0, -(height / 2) - height * 0.002, 0)
        stage.shadow.scale = SCNVector3(width * 1.35, width * 0.62, 1)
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
/// drive a rig. Instead it moves the nodes: the whole character slowly turns (1.2°/s), rolls about
/// the chest, breathes by scaling ±1.5 % and drifts sideways a little — the amplitudes are set to
/// what an eye catches on a 260 pt stage, not to what a physics model would call a breath.
/// `SCNView.isPlaying` must be true (with `rendersContinuously`) or SceneKit never calls this, and
/// the view has to say so itself once it is in a window: `isPlaying` set before a scene exists does
/// not always survive the assignment, and a stage that draws one frame and freezes is exactly the
/// "statue" the shots lane photographed (0 of 10660 pixels moved over 2.6 s).
final class Breather: NSObject, UIGestureRecognizerDelegate, SCNSceneRendererDelegate {
    var stage: AvatarStage3D?
    var angle: Float = 0
    var shownVersion = -1            // which store.modelVersion the view already shows
    var touching = false
    private var last: TimeInterval = 0
    private var dawn: TimeInterval = 0     // the first tick's time
    private var frames = 0
    private var told = false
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
        if dawn == 0 { dawn = time }
        frames += 1
        // One line, once, inside the first two seconds: the only way to tell "the idle is subtle"
        // from "the renderer never ticked" without a device.
        let elapsed = time - dawn
        if !told, elapsed >= 1.2 {
            told = true
            Probe.say(String(format: "idle: %d ticks in %.2f s — roll ±2.0°, breath ±1.5%%, drift on", frames, elapsed))
        }
        if !touching { angle += dt * 0.0209 }             // 1.2°/s, frame-rate independent
        let t = Float(time)
        stage.turntable.eulerAngles.y = angle
        // No vertical bob: the frame the model hangs from has the bbox centre at the origin (see
        // fit), so a roll can never lift the figure or slide it off where the eyes expect it — that
        // was the "levitation". Breathing is a scale about that same centre, and the sideways drift
        // is horizontal only, so neither reads as a hop.
        stage.sway.position = SCNVector3(sin(t * 0.45) * stage.width * 0.012, 0, 0)
        stage.sway.eulerAngles = SCNVector3(sin(t * 0.37) * 0.012, 0, sin(t * 0.9) * 0.035)
        let breath = 1 + sin(t * 1.15) * 0.015            // ±1.5 % of the figure, about its centre
        stage.sway.scale = SCNVector3(breath, breath, breath)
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
        view.isPlaying = true                                  // required: without it the idle delegate never ticks
        view.rendersContinuously = true                        // the idle animation needs every frame
        view.preferredFramesPerSecond = testing ? 20 : 60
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
            // assigning a scene is the one moment the clock can stop on its own; start it again.
            view.isPlaying = true
            view.rendersContinuously = true
            Probe.say("idle: outfit swapped into a live stage (v\(version)), playing=\(view.isPlaying)")
            return
        }
        let made = AvatarScene.make()
        view.scene = made?.scene
        view.pointOfView = made?.eye
        view.isPlaying = true
        view.rendersContinuously = true
        context.coordinator.stage = made
        made?.turntable.eulerAngles.y = context.coordinator.angle
        Probe.say("idle: stage built (v\(version)) scene=\(made != nil) playing=\(view.isPlaying)")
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
