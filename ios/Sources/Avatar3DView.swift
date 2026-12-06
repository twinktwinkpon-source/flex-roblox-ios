import SwiftUI
import SceneKit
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

// MARK: - Wavefront OBJ → SceneKit
//
// SceneKit on iOS cannot import OBJ (MDLAsset→SCNScene is macOS-only), so the mesh is
// parsed here and turned into one SCNGeometry per `usemtl` group.

enum ObjLoader {
    private struct Group {
        var positions: [SCNVector3] = []
        var uvs: [CGPoint] = []
        var normals: [SCNVector3] = []
    }

    static func scene(objFile: URL, textures: [String: UIImage]) throws -> SCNScene {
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

            scene.rootNode.addChildNode(SCNNode(geometry: geometry))
        }

        return scene
    }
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
                    try await download(u, to: file)
                    if let image = UIImage(contentsOfFile: file.path) {
                        images[u.lastPathComponent] = image
                    }
                }
            }

            let built = try ObjLoader.scene(objFile: objFile, textures: images)
            dress(built, config: config)
            self.scene = built
            self.error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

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

    private func download(_ source: URL, to dest: URL) async throws {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: dest.path),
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
