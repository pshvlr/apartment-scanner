import ARKit
import CoreImage
import RealityKit
import UIKit

/// Веде сесію ARKit: збирає сітку лідара, сам робить фото і зберігає результат.
final class ScanSession: NSObject, ObservableObject, ARSessionDelegate {
    enum State: Equatable {
        case scanning
        case saving
        case saved(URL, triangles: Int, photos: Int)
        case failed(String)
    }

    @Published var state: State = .scanning
    @Published var triangles = 0
    @Published var photoCount = 0
    @Published var hint: String?

    let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)

    private struct Shot {
        var info: ScanInfo.Photo
        var anchor: ARAnchor
    }

    private static let maxPhotos = 400

    private let quality: Quality
    private let startedAt = Date()
    private let imageQueue = DispatchQueue(label: "photos", qos: .userInitiated)
    private let imageContext = CIContext()
    private var work: URL?
    private var shots: [Shot] = []
    private var failedFiles = Set<String>()  // змінюється лише на imageQueue
    private var pendingPhotos = 0
    private var lastFrame: (time: TimeInterval, transform: simd_float4x4)?
    private var lastCount: TimeInterval = 0

    init(quality: Quality) {
        self.quality = quality
        super.init()
    }

    func start() {
        do {
            work = try ScanStore.makeWorkFolder()
        } catch {
            state = .failed("Не вдалося створити папку для скану: \(error.localizedDescription)")
            return
        }
        let config = ARWorldTrackingConfiguration()
        config.sceneReconstruction = .meshWithClassification
        config.worldAlignment = .gravity
        config.planeDetection = [.horizontal, .vertical]
        view.debugOptions.insert(.showSceneUnderstanding)
        view.session.delegate = self
        UIApplication.shared.isIdleTimerDisabled = true
        view.session.run(config)
    }

    func stop() {
        view.session.pause()
        UIApplication.shared.isIdleTimerDisabled = false
        if let work { try? FileManager.default.removeItem(at: work) }
        work = nil
    }

    // MARK: ARSessionDelegate (викликається на головному потоці)

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard state == .scanning else { return }
        updateHint(frame.camera.trackingState)

        if frame.timestamp - lastCount > 1 {
            lastCount = frame.timestamp
            triangles = frame.anchors.reduce(0) { $0 + (($1 as? ARMeshAnchor)?.geometry.faces.count ?? 0) }
        }

        let now = frame.camera.transform
        defer { lastFrame = (frame.timestamp, now) }
        guard case .normal = frame.camera.trackingState, let last = lastFrame else { return }
        let dt = Float(frame.timestamp - last.time)
        guard dt > 0 else { return }

        // Під час швидкого руху фото буде змазане.
        let move = Self.difference(last.transform, now)
        guard move.distance / dt < 0.6, move.angle / dt < 0.7 else { return }

        guard shots.count < Self.maxPhotos, pendingPhotos < 3 else { return }
        let isNewView = shots.allSatisfy { shot in
            let d = Self.difference(shot.anchor.transform, now)
            return d.distance > quality.photoDistance || d.angle > quality.photoAngle
        }
        if isNewView { takePhoto(frame, session) }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        if (error as? ARError)?.code == .cameraUnauthorized {
            state = .failed("Немає доступу до камери. Увімкніть його: Параметри → Сканер квартири → Камера.")
        } else {
            state = .failed("Скан зупинився: \(error.localizedDescription)")
        }
    }

    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    // MARK: Фото

    private func takePhoto(_ frame: ARFrame, _ session: ARSession) {
        guard let work else { return }
        let buffer = frame.capturedImage
        let fullWidth = CVPixelBufferGetWidth(buffer)
        let fullHeight = CVPixelBufferGetHeight(buffer)
        let scale = min(1, CGFloat(quality.photoWidth) / CGFloat(fullWidth))
        let width = Int((CGFloat(fullWidth) * scale).rounded())
        let height = Int((CGFloat(fullHeight) * scale).rounded())
        let sx = Float(width) / Float(fullWidth)
        let sy = Float(height) / Float(fullHeight)
        let k = frame.camera.intrinsics
        let file = String(format: "photos/%04d.jpg", shots.count + 1)

        // ARKit уточнює положення якорів протягом скану, тож позицію фото беремо з якоря наприкінці.
        let anchor = ARAnchor(name: "photo", transform: frame.camera.transform)
        session.add(anchor: anchor)
        shots.append(Shot(
            info: ScanInfo.Photo(
                file: file, width: width, height: height,
                fx: k[0][0] * sx, fy: k[1][1] * sy, cx: k[2][0] * sx, cy: k[2][1] * sy,
                transform: Self.flat(frame.camera.transform)),
            anchor: anchor))
        photoCount = shots.count
        pendingPhotos += 1

        imageQueue.async { [self] in
            let image = CIImage(cvPixelBuffer: buffer)
                .transformed(by: CGAffineTransform(scaleX: CGFloat(sx), y: CGFloat(sy)))
                .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
            do {
                try imageContext.writeJPEGRepresentation(
                    of: image, to: work.appendingPathComponent(file),
                    colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            } catch {
                failedFiles.insert(file)
            }
            DispatchQueue.main.async { self.pendingPhotos -= 1 }
        }
    }

    // MARK: Збереження

    func finish() {
        guard state == .scanning, let work, let frame = view.session.currentFrame else { return }
        let meshAnchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        guard meshAnchors.contains(where: { $0.geometry.faces.count > 0 }) else {
            hint = "Полігонів ще немає. Повільно наведіть телефон на стіни й підлогу."
            return
        }
        state = .saving

        let current = Dictionary(frame.anchors.map { ($0.identifier, $0.transform) }, uniquingKeysWith: { $1 })
        let photos = shots.map { shot -> ScanInfo.Photo in
            var info = shot.info
            if let t = current[shot.anchor.identifier] { info.transform = Self.flat(t) }
            return info
        }
        view.session.pause()

        // Та сама черга, тож усі фото вже будуть дописані.
        imageQueue.async { [self] in
            let result: State
            do {
                let raw = Self.mesh(from: meshAnchors)
                let mesh = raw.simplified(grid: quality.gridSize)
                try GLB.encode(mesh).write(to: work.appendingPathComponent("mesh.glb"))
                let info = ScanInfo(
                    quality: quality, createdAt: startedAt,
                    rawTriangles: raw.triangleCount, triangles: mesh.triangleCount,
                    photos: photos.filter { !failedFiles.contains($0.file) })
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                try encoder.encode(info).write(to: work.appendingPathComponent("scan.json"))
                let zip = try ScanStore.pack(work, date: startedAt)
                result = .saved(zip, triangles: mesh.triangleCount, photos: info.photos.count)
            } catch {
                result = .failed("Не вдалося зберегти скан: \(error.localizedDescription)")
            }
            DispatchQueue.main.async { self.state = result }
        }
    }

    private static func mesh(from anchors: [ARMeshAnchor]) -> Mesh {
        var mesh = Mesh()
        for anchor in anchors {
            let geometry = anchor.geometry
            let base = UInt32(mesh.positions.count)

            let vertices = geometry.vertices
            let vertexStart = vertices.buffer.contents().advanced(by: vertices.offset)
            for i in 0..<vertices.count {
                let p = vertexStart.advanced(by: i * vertices.stride)
                let x = p.loadUnaligned(as: Float.self)
                let y = p.loadUnaligned(fromByteOffset: 4, as: Float.self)
                let z = p.loadUnaligned(fromByteOffset: 8, as: Float.self)
                let world = anchor.transform * SIMD4<Float>(x, y, z, 1)
                mesh.positions.append(SIMD3(world.x, world.y, world.z))
            }

            let faces = geometry.faces
            let faceStart = faces.buffer.contents()
            for i in 0..<(faces.count * 3) {
                let p = faceStart.advanced(by: i * faces.bytesPerIndex)
                let index = faces.bytesPerIndex == 2
                    ? UInt32(p.loadUnaligned(as: UInt16.self)) : p.loadUnaligned(as: UInt32.self)
                mesh.indices.append(base + index)
            }

            if let classes = geometry.classification {
                let start = classes.buffer.contents().advanced(by: classes.offset)
                for i in 0..<faces.count {
                    mesh.faceClasses.append(start.load(fromByteOffset: i * classes.stride, as: UInt8.self))
                }
            } else {
                mesh.faceClasses += [UInt8](repeating: 0, count: faces.count)
            }
        }
        return mesh
    }

    // MARK: Дрібниці

    private func updateHint(_ tracking: ARCamera.TrackingState) {
        let text: String?
        switch tracking {
        case .normal: text = nil
        case .notAvailable: text = "Камера запускається…"
        case .limited(.excessiveMotion): text = "Рухайтеся повільніше"
        case .limited(.insufficientFeatures): text = "Замало деталей або темно. Наведіть на меблі чи кут."
        case .limited(.initializing): text = "Повільно поводіть телефоном"
        case .limited(.relocalizing): text = "Поверніться туди, де щойно сканували"
        case .limited: text = "Відстеження нестабільне"
        }
        if hint != text { hint = text }
    }

    private static func difference(_ a: simd_float4x4, _ b: simd_float4x4) -> (distance: Float, angle: Float) {
        let d = simd_distance(a.columns.3, b.columns.3)
        let cosine = simd_dot(a.columns.2, b.columns.2)
        return (d, acos(max(-1, min(1, cosine))))
    }

    private static func flat(_ m: simd_float4x4) -> [Float] {
        [m.columns.0, m.columns.1, m.columns.2, m.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] }
    }
}
