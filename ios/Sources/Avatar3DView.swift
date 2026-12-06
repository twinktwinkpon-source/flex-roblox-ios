import SwiftUI
import SceneKit
import ModelIO
import UIKit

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

// MARK: - Loader

@MainActor
final class Avatar3DLoader: ObservableObject {
    @Published var scene: SCNScene?
    @Published var error: String?

    private let base: URL
    private var running = false

    nonisolated init(base: URL) {
        self.base = base
    }

    func loadIfNeeded() async {
        guard scene == nil, !running else { return }
        running = true
        defer { running = false }

        do {
            let config = try await fetchConfig()
            let dir = try cacheDirectory()
            let objURL = try url(config.obj)
            let mtlURL = try url(config.mtl)
            let objFile = dir.appendingPathComponent("scene.obj")
            let mtlFile = dir.appendingPathComponent("scene.mtl")

            try await download(objURL, to: objFile)
            try await download(mtlURL, to: mtlFile)

            var images: [String: UIImage] = [:]
            for (index, texture) in config.textures.enumerated() {
                if let u = URL(string: texture) {
                    let ext = u.lastPathComponent.isEmpty ? "png" : u.lastPathComponent
                    let file = dir.appendingPathComponent("tex\(index)-\(ext)")
                    if let _ = try? await download(u, to: file),
                       let image = UIImage(contentsOfFile: file.path) {
                        images[u.lastPathComponent] = image
                    }
                }
            }

            let scene = try buildScene(at: objFile, config: config, images: images)
            self.scene = scene
            self.error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func fetchConfig() async throws -> Avatar3DConfig {
        let u = try url("/larp/avatar3d.json")
        var req = URLRequest(url: u)
        req.timeoutInterval = 25
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw RobloxError.status(code) }
        return try JSONDecoder().decode(Avatar3DConfig.self, from: data)
    }

    private func url(_ path: String) throws -> URL {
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

    @discardableResult
    private func download(_ source: URL, to dest: URL) async throws -> URL {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: dest.path),
           let size = attrs[.size] as? Int, size > 1024 {
            return dest
        }
        let (tmp, resp) = try await URLSession.shared.download(from: source)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw RobloxError.status(code) }
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: tmp, to: dest)
        return dest
    }

    private func buildScene(at objFile: URL, config: Avatar3DConfig, images: [String: UIImage]) throws -> SCNScene {
        let asset = MDLAsset(url: objFile)
        asset.loadTextures()
        let scene = SCNScene(mdlAsset: asset)

        let body = images["body.png"]
        let dominus = images["dom.png"]

        scene.rootNode.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            for material in geometry.materials {
                let name = material.name ?? ""
                let texture = name.lowercased().contains("dominus") ? dominus : body
                if let texture = texture {
                    material.diffuse.contents = texture
                    material.diffuse.wrapS = .repeat
                    material.diffuse.wrapT = .repeat
                    material.diffuse.mipFilter = .linear
                }
                material.lightingModel = .blinn
                material.isDoubleSided = true
                material.locksAmbientWithDiffuse = true
            }
        }

        // Camera exactly as the mirror recorded it, so the framing matches the site.
        let camera = SCNCamera()
        camera.fieldOfView = CGFloat(config.camera.fov)
        camera.zNear = 0.05
        camera.zFar = 400

        // The mirror records the thumbnail camera behind the rig (the site shot the back),
        // so mirror its Z offset around the bounding box to face the wardrobe camera forward.
        let center = SCNVector3(Float((config.aabb.min.x + config.aabb.max.x) / 2),
                                Float((config.aabb.min.y + config.aabb.max.y) / 2),
                                Float((config.aabb.min.z + config.aabb.max.z) / 2))

        let recordedX = Float(config.camera.position.x)
        let recordedY = Float(config.camera.position.y)
        let recordedZ = Float(config.camera.position.z)

        let camNode = SCNNode()
        camNode.camera = camera
        camNode.position = SCNVector3(center.x + (recordedX - center.x),
                                      center.y + (recordedY - center.y),
                                      center.z - (recordedZ - center.z))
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
        return scene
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
    @StateObject private var loader: Avatar3DLoader

    init(base: URL) {
        self.base = base
        _loader = StateObject(wrappedValue: Avatar3DLoader(base: base))
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.16), Color(white: 0.09)],
                           startPoint: .top, endPoint: .bottom)

            if let scene = loader.scene {
                AvatarSceneView(scene: scene)
            } else if let error = loader.error {
                VStack(spacing: 10) {
                    Image(systemName: "cube.transparent").font(.system(size: 30)).foregroundColor(.white.opacity(0.35))
                    Text("3D не загрузился").font(.footnote.weight(.semibold)).foregroundColor(.white.opacity(0.7))
                    Text(error).font(.caption2).foregroundColor(.white.opacity(0.45)).multilineTextAlignment(.center)
                    Button("Ещё раз") { Task { await loader.loadIfNeeded() } }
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
        .task { await loader.loadIfNeeded() }
    }
}
