import SwiftUI
import SalBloxKit
import SceneKit

enum ModelFiles {
    static let dir = Store.dir.appendingPathComponent("model", isDirectory: true)
    static var obj: URL { dir.appendingPathComponent("a.obj") }
    static var exists: Bool { FileManager.default.fileExists(atPath: obj.path) }

    static func install(_ look: Look) async throws {
        let files = FileManager.default
        let fresh = Store.dir.appendingPathComponent("model.new-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: fresh) }
        try files.createDirectory(at: fresh, withIntermediateDirectories: true)
        // a.obj/a.mtl are the character; a texture that will not come is a flat-colour part, not a
        // missing avatar — one dead link must never cost the whole screen.
        for (n, link) in ([look.obj, look.mtl] + look.textures).enumerated() {
            guard let url = URL(string: link) else { throw BloxError.said("The avatar service sent a model the app can't read.") }
            do {
                try await Roblox.fetch(url).write(to: fresh.appendingPathComponent(url.lastPathComponent))
            } catch {
                // a missing texture leaves that part flat-coloured; the body still shows
                if n >= 2 { continue }
                throw error
            }
        }
        guard let model = await AvatarScene.read(fresh) else { throw BloxError.said("The avatar service sent a model the app can't read.") }
        let old = Store.dir.appendingPathComponent("model.old", isDirectory: true)
        try? files.removeItem(at: old)
        let had = files.fileExists(atPath: dir.path)
        if had { try files.moveItem(at: dir, to: old) }
        do {
            try files.moveItem(at: fresh, to: dir)
        } catch {
            if had { try? files.moveItem(at: old, to: dir) }     // put the previous model back
            throw error
        }
        try? files.removeItem(at: old)
        await AvatarScene.use(model)
    }

    static func wipe() { try? FileManager.default.removeItem(at: dir) }
}

struct AvatarModel: @unchecked Sendable {
    let mesh: Mesh
    let materials: [String: MeshMaterial]
    let pictures: [String: UIImage]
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

    // The original's Avatar page: the character stands centred on a round podium, the camera at
    // chest height looking slightly down — never the old dead-on full-height framing.
    // The app pins `.dark` on the whole tree (SalBloxApp), so the stage defaults to its dark room;
    // the parameter exists so a light stage stays possible instead of being a rewrite.
    static func make(style: UIUserInterfaceStyle = .dark) -> (scene: SCNScene, turntable: SCNNode, eye: SCNNode)? {
        guard let built = shared else { return nil }
        let model = SCNNode(geometry: built.geometry), lo = built.min, hi = built.max
        guard hi[1] > lo[1] else { return nil }
        model.position = SCNVector3(-(lo[0] + hi[0]) / 2, -(lo[1] + hi[1]) / 2, -(lo[2] + hi[2]) / 2)
        let turntable = SCNNode()
        turntable.addChildNode(model)
        let dark = style == .dark

        let scene = SCNScene()
        scene.background.contents = studioGradient(dark: dark)
        scene.rootNode.addChildNode(turntable)

        let height = hi[1] - lo[1], width = max(hi[0] - lo[0], hi[2] - lo[2])
        // the original's framing, verified on the account's own model: the whole character plus
        // podium centred with even margins, camera at chest height looking a touch down
        let fit = max(height, width) / 2 / tan(15 * Float.pi / 180) * 1.08
        let distance = max(fit, width * 2.4) * 1.22
        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.zNear = 0.1
        camera.zFar = 1000
        let eye = SCNNode()
        eye.camera = camera
        eye.position = SCNVector3(0, height * 0.10, -distance)      // chest height, 60% up from the feet
        eye.look(at: SCNVector3(0, height * 0.01, 0))                // just under centre: the podium shows
        scene.rootNode.addChildNode(eye)

        // the podium under the feet, like the studio base behind the original's character
        let disc = SCNCylinder(radius: CGFloat(width * 0.62), height: 0.06)
        let base = SCNNode(geometry: disc)
        base.position = SCNVector3(0, -(height / 2) - 0.03, 0)
        let discMaterial = SCNMaterial()
        discMaterial.lightingModel = .lambert
        discMaterial.diffuse.contents = dark ? UIColor(white: 0.42, alpha: 1) : UIColor(white: 0.82, alpha: 1)
        disc.materials = [discMaterial]
        scene.rootNode.addChildNode(base)

        // Soft studio: the gradient alone (no block wall) plus one wide, gently lit floor plane,
        // so the character reads against a clean backdrop like the original's avatar page.
        let floor = SCNPlane(width: CGFloat(width) * 6, height: CGFloat(distance) * 6)
        let fm = SCNMaterial()
        fm.lightingModel = .lambert
        fm.diffuse.contents = dark ? UIColor(white: 0.15, alpha: 1) : UIColor(white: 0.93, alpha: 1)
        fm.isDoubleSided = true
        floor.materials = [fm]
        let floorNode = SCNNode(geometry: floor)
        floorNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        // At the feet, not at the model's centre: y=0 is waist height once the rig is recentred,
        // and a floor there cuts the character in half (the podium was buried under it).
        floorNode.position = SCNVector3(0, -(height / 2) - 0.06, 0)
        floorNode.renderingOrder = -10
        scene.rootNode.addChildNode(floorNode)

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
        return (scene, turntable, eye)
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

    /// The room behind the character: a wall of white blocks with hairline joints, five blocks
    /// high at each corner running toward the camera, and a floor the podium stands on. Each block
    /// takes one of three whites so the wall has depth instead of reading as one flat sheet.
    private static func studio(height: Float, width: Float, distance: Float) -> SCNNode {
        let room = SCNNode()
        let h = CGFloat(height)
        let block = h * 0.15, joint = h * 0.013, step = block + joint
        let wallZ = CGFloat(distance) * 0.60
        let span = max(CGFloat(width) * 2.6, CGFloat(distance) * 1.55)
        let cols = max(6, Int((span / step).rounded(.up)))
        let rows = max(5, Int(((h * 1.45) / step).rounded(.up)))
        let shades: [CGFloat] = [0.97, 0.93, 0.89]
        func blockNode(_ shade: CGFloat) -> SCNNode {
            let m = SCNMaterial()
            m.lightingModel = .lambert
            m.diffuse.contents = UIColor(white: shade, alpha: 1)
            let geo = SCNBox(width: block, height: block, length: block * 0.30, chamferRadius: block * 0.03)
            geo.materials = [m]
            return SCNNode(geometry: geo)
        }
        for r in 0..<rows {
            for c in 0..<cols {
                let n = blockNode(shades[(r * 3 + c * 5) % shades.count])
                n.position = SCNVector3((CGFloat(c) - (CGFloat(cols) - 1) / 2) * step,
                                        -h / 2 + block / 2 + CGFloat(r) * step,
                                        wallZ)
                room.addChildNode(n)
            }
        }
        for side in [CGFloat(-1), CGFloat(1)] {
            for d in 0..<3 {
                for r in 0..<min(rows, 5) {
                    let n = blockNode(shades[(d + r) % shades.count])
                    n.position = SCNVector3(side * (span / 2 + block / 2),
                                            -h / 2 + block / 2 + CGFloat(r) * step,
                                            wallZ - CGFloat(d) * step)
                    room.addChildNode(n)
                }
            }
        }
        let floorH = h * 0.02
        let floorGeo = SCNBox(width: span + step * 2, height: floorH,
                              length: CGFloat(distance) * 1.9, chamferRadius: 0)
        let floorMat = SCNMaterial()
        floorMat.lightingModel = .lambert
        floorMat.diffuse.contents = UIColor(white: 0.90, alpha: 1)
        floorGeo.materials = [floorMat]
        let floor = SCNNode(geometry: floorGeo)
        floor.position = SCNVector3(0, -h / 2 - 0.06 - floorH / 2, CGFloat(distance) * 0.28)
        room.addChildNode(floor)
        return room
    }

    static func snapshot(side: CGFloat = 720) -> UIImage? {
        guard let made = make(), let device = MTLCreateSystemDefaultDevice() else { return nil }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = made.scene
        renderer.pointOfView = made.eye
        return renderer.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
    }
}

// Breathing and a slow sway, the way the original's idle carries a standing character. SceneKit has
// no rig here, so the whole model rises a touch and rolls a degree or two — the same trick Apple's
// own SceneKit samples use when a mesh cannot be skinned.
final class Breather: NSObject, UIGestureRecognizerDelegate, SCNSceneRendererDelegate {
    var turntable: SCNNode?
    var angle: Float = 0
    var version = -1
    var touching = false

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer else { return true }
        let v = pan.velocity(in: pan.view)
        return abs(v.x) > abs(v.y)          // sideways drags turn, vertical ones scroll the sheet
    }

    func renderer(_ r: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        guard let node = turntable else { return }
        let t = Float(time)
        let breath = sin(t * 1.45) * 0.006                     // in scene units: a small rise
        let sway = sin(t * 0.9) * 0.012                        // radians: a two-degree roll
        if !touching {
            angle += 0.00035                                   // the slow turntable drift, ~2°/s
        }
        node.eulerAngles.y = angle
        node.position.y = breath * (node.boundingBox.max.y - node.boundingBox.min.y)
        node.eulerAngles.z = sway
    }
}

struct Avatar3DView: UIViewRepresentable {
    let version: Int

    func makeCoordinator() -> Breather { Breather() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously = true                        // the idle animation needs every frame
        view.scene = nil
        view.delegate = context.coordinator                    // the idle tick, frame by frame
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "avatar3D"
        view.accessibilityLabel = "Your avatar. Drag to turn it."
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Breather.pan(_:)))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        guard context.coordinator.version != version else { return }
        context.coordinator.version = version
        let made = AvatarScene.make()
        view.scene = made?.scene
        view.pointOfView = made?.eye
        context.coordinator.turntable = made?.turntable
        made?.turntable.eulerAngles.y = context.coordinator.angle
    }
}

extension Breather {
    // drag to turn — one gesture, like the original's editor
    @objc func pan(_ g: UIPanGestureRecognizer) {
        angle += Float(g.translation(in: g.view).x) * 0.012
        g.setTranslation(.zero, in: g.view)
        touching = g.state != .ended && g.state != .cancelled
        turntable?.eulerAngles.y = angle
        if g.state == .ended {
            let spin = Float(g.velocity(in: g.view).x) * 0.012 * 0.25
            angle += spin
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.6
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
            turntable?.eulerAngles.y = angle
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
