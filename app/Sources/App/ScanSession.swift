import ARKit
import CoreImage
import RealityKit
import UIKit

/// Веде сесію ARKit через усі кімнати: сітка лідара, фото, підказки, дзеркала, запис на диск.
final class ScanSession: NSObject, ObservableObject, ARSessionDelegate {
    enum State: Equatable {
        case scanning
        case saving
        /// Кімнату вже записано на диск, людина дивиться на результат.
        case checking
        case failed(String)
    }

    @Published var state: State = .scanning
    @Published var room: Room
    @Published var hint: Hint?
    /// Повідомлення самого ARKit, важливіше за підказки.
    @Published var trackingText: String?
    @Published var photoCount = 0
    @Published var isHot = false
    /// Чекаємо, поки телефон упізнає квартиру за збереженою картою.
    @Published var isFindingPlace = false
    @Published var canGiveUpFinding = false
    @Published var suspects: [Opening] = []

    // Живий стан кімнати, оновлюється кожні 2 секунди.
    @Published var coverage: Float = 0
    @Published var liveRoom: Room?
    @Published var eye = SIMD2<Float>(0, 0)
    @Published var forward = SIMD2<Float>(0, -1)

    // Рамка дзеркала, яку зараз ставить людина.
    @Published private(set) var markKind = Opening.Kind.mirror
    @Published var isMarkingMirror = false
    @Published var mirrorFrame: Opening?
    @Published var mirrorFirstPoint: CGPoint?
    @Published var mirrorCorners: [CGPoint] = []
    @Published var mirrorMessage: String?

    let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)

    private struct Shot {
        var info: ScanInfo.Photo
        var anchor: ARAnchor
    }


    private let store: FlatStore
    private let imageQueue = DispatchQueue(label: "photos", qos: .userInitiated)
    private let mathQueue = DispatchQueue(label: "math", qos: .userInitiated)
    private let imageContext = CIContext()
    private let overlay = AnchorEntity(world: .zero)
    private let gapsEntity = ModelEntity()

    /// Кімната до початку цієї зйомки. Кожен запис складається з неї та всього знятого зараз.
    private var baseRoom: Room
    private var shots: [Shot] = []
    private var failedFiles = Set<String>()  // лише на imageQueue
    private var pendingPhotos = 0
    private var touched = Set<UUID>()
    private var sights = Sights()
    private var photoCells = Set<SIMD3<Int32>>()
    /// Де стояла людина, через кожні 20 см.
    private var eyes: [SIMD2<Float>] = []
    private var gaps: [(point: SIMD3<Float>, wall: Int)] = []
    private var missing = Set<Int>()
    private var liveShape: RoomShape?
    private var isAnalysing = false
    private var roomStart: TimeInterval?
    private var hints = HintFilter()
    private var placeStart: TimeInterval?
    private var mirrorPoint: SIMD3<Float>?

    // Лише на mathQueue.
    private var baseMesh = Mesh()
    private var claimed = Set<Mesh.Patch>()
    private var rawMesh = Mesh()
    private var rawSights = Sights()
    private var rawEyes: [SIMD3<Float>] = []

    private var last: (time: TimeInterval, transform: simd_float4x4)?
    private var lastDepth: TimeInterval = 0
    private var lastAnalysis: TimeInterval = 0

    init(store: FlatStore, room: Room) {
        self.store = store
        self.room = room
        baseRoom = room
        super.init()
        overlay.addChild(gapsEntity)
        view.scene.addAnchor(overlay)
    }

    // MARK: Початок і кінець

    func start() {
        view.debugOptions.insert(.showSceneUnderstanding)
        view.session.delegate = self
        UIApplication.shared.isIdleTimerDisabled = true
        var map: ARWorldMap?
        if let data = try? Data(contentsOf: store.mapFile(room.space)) {
            map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
        }
        // Без карти телефон не знає, де стоять уже зняті кімнати, тож для нової потрібна своя система координат.
        if map == nil, store.rooms.contains(where: { $0.space == room.space }) {
            giveUpFinding()
            return
        }
        isFindingPlace = map != nil
        run(map: map)
        begin(room)
    }

    private func run(map: ARWorldMap?) {
        let config = ARWorldTrackingConfiguration()
        config.sceneReconstruction = .meshWithClassification
        config.worldAlignment = .gravity
        config.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        config.initialWorldMap = map
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors, .resetSceneReconstruction])
    }

    /// Телефон не впізнав квартиру: знімаємо в новій системі координат.
    func giveUpFinding() {
        var fresh = Room(
            id: UUID().uuidString, name: room.name, space: store.newSpace, quality: room.quality, updatedAt: Date())
        fresh.name = room.isEmpty ? room.name : "\(room.name) (окремо)"
        isFindingPlace = false
        run(map: nil)
        begin(fresh)
    }

    func stop() {
        view.session.pause()
        UIApplication.shared.isIdleTimerDisabled = false
        let saved = store.folder(room.id).appendingPathComponent("room.json")
        if FileManager.default.fileExists(atPath: saved.path) {
            // Незбережені фото цієї зйомки більше нікому не потрібні.
            let store = store, id = room.id
            imageQueue.async {
                DispatchQueue.main.async {
                    if let kept = store.rooms.first(where: { $0.id == id }) { store.removeOrphanPhotos(of: kept) }
                }
            }
        } else {
            let folder = store.folder(room.id)
            imageQueue.async { try? FileManager.default.removeItem(at: folder) }
        }
        store.reload()
    }

    /// Починає зйомку кімнати, не перериваючи сесію.
    func begin(_ next: Room) {
        var next = next
        let oldPlacement = next.placement
        next.settle()
        room = next
        baseRoom = next
        shots = []; photoCount = next.photos.count
        touched = []; sights = Sights(); photoCells = []
        eyes = next.photos.map(\.eye)
        gaps = []; missing = []; liveShape = nil; liveRoom = nil
        coverage = next.coverage
        suspects = []; roomStart = nil; hints = HintFilter(); hint = nil
        gapsEntity.model = nil
        cancelMirror()
        state = .scanning

        let store = store, others = store.rooms.filter { $0.space == next.space && $0.id != next.id }
        try? FileManager.default.createDirectory(
            at: store.folder(next.id).appendingPathComponent("photos"), withIntermediateDirectories: true)
        mathQueue.async { [self] in
            baseMesh = ((try? store.mesh(next)) ?? Mesh()).moved(by: oldPlacement)
            claimed = []
            for other in others {
                if let m = try? store.mesh(other) { claimed.formUnion(m.moved(by: other.placement).patches()) }
            }
        }
    }

    // MARK: ARSessionDelegate (викликається на головному потоці)

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) { touch(anchors) }
    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) { touch(anchors) }

    private func touch(_ anchors: [ARAnchor]) {
        guard state == .scanning, !isFindingPlace else { return }
        for a in anchors where a is ARMeshAnchor { touched.insert(a.identifier) }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        projectMirror()
        guard state == .scanning else { return }
        updateTracking(frame.camera.trackingState)

        let now = frame.camera.transform
        defer { last = (frame.timestamp, now) }
        let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        if hot != isHot { isHot = hot }

        guard case .normal = frame.camera.trackingState else {
            if isFindingPlace {
                if placeStart == nil { placeStart = frame.timestamp }
                if frame.timestamp - (placeStart ?? 0) > 15, !canGiveUpFinding { canGiveUpFinding = true }
            }
            return
        }
        if isFindingPlace { isFindingPlace = false; canGiveUpFinding = false }
        if roomStart == nil { roomStart = frame.timestamp }
        guard let last, frame.timestamp > last.time else { return }

        let dt = Float(frame.timestamp - last.time)
        let move = Self.difference(last.transform, now)
        let speed = (move: move.distance / dt, turn: move.angle / dt)

        if frame.timestamp - lastDepth > 0.25 {
            lastDepth = frame.timestamp
            eye = SIMD2(now.columns.3.x, now.columns.3.z)
            let f = SIMD2(-now.columns.2.x, -now.columns.2.z)
            if simd_length(f) > 0.3 { forward = simd_normalize(f) }
            if eyes.allSatisfy({ simd_distance($0, eye) > 0.2 }) { eyes.append(eye) }
            let depth = readDepth(frame, forPhoto: false)
            let next = hints.update(chooseHint(depth, speed, frame.timestamp), at: frame.timestamp)
            if next != hint { hint = next }
        }
        if frame.timestamp - lastAnalysis > 2 {
            lastAnalysis = frame.timestamp
            analyse(frame)
        }

        // Під час швидкого руху фото буде змазане.
        guard speed.move < 0.6, speed.turn < 0.7, !isMarkingMirror else { return }
        guard shots.count < store.settings.maxPhotos, pendingPhotos < 3 else { return }
        let isNewView = shots.allSatisfy { shot in
            let d = Self.difference(shot.anchor.transform, now)
            return d.distance > room.quality.photoDistance || d.angle > room.quality.photoAngle
        }
        if isNewView {
            takePhoto(frame, session)
            _ = readDepth(frame, forPhoto: true)
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        if (error as? ARError)?.code == .cameraUnauthorized {
            state = .failed("Немає доступу до камери. Увімкніть його: Параметри → Сканер квартири → Камера.")
        } else {
            state = .failed("Скан зупинився: \(error.localizedDescription). Збережені кімнати на місці.")
        }
    }

    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    private func updateTracking(_ tracking: ARCamera.TrackingState) {
        let text: String?
        switch tracking {
        case .normal: text = nil
        case _ where isFindingPlace: text = "Станьте там, де вже знімали, і повільно поводьте телефоном"
        case .notAvailable: text = "Камера запускається…"
        case .limited(.excessiveMotion): text = "Рухайтеся повільніше"
        case .limited(.insufficientFeatures): text = "Замало деталей або темно. Наведіть на меблі чи кут."
        case .limited(.initializing): text = "Повільно поводьте телефоном"
        case .limited(.relocalizing): text = "Поверніться туди, де щойно сканували"
        case .limited: text = "Телефон губить місце, рухайтеся повільніше"
        }
        if trackingText != text { trackingText = text }
    }

    // MARK: Глибина

    /// Записує, що й звідки бачить лідар. Повертає відстань і кут до поверхні в центрі кадру.
    private func readDepth(_ frame: ARFrame, forPhoto: Bool) -> (distance: Float, angle: Float)? {
        guard let depth = frame.sceneDepth, let confidence = depth.confidenceMap else { return nil }
        let map = depth.depthMap
        CVPixelBufferLockBaseAddress(map, .readOnly)
        CVPixelBufferLockBaseAddress(confidence, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(map, .readOnly)
            CVPixelBufferUnlockBaseAddress(confidence, .readOnly)
        }
        guard let d = CVPixelBufferGetBaseAddress(map), let c = CVPixelBufferGetBaseAddress(confidence)
        else { return nil }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        let dRow = CVPixelBufferGetBytesPerRow(map), cRow = CVPixelBufferGetBytesPerRow(confidence)
        let k = frame.camera.intrinsics
        let s = Float(w) / Float(frame.camera.imageResolution.width)
        let fx = k[0][0] * s, fy = k[1][1] * s, cx = k[2][0] * s, cy = k[2][1] * s
        let t = frame.camera.transform
        let from = SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z)

        func point(_ u: Int, _ v: Int) -> (SIMD3<Float>, Float)? {
            guard c.load(fromByteOffset: v * cRow + u, as: UInt8.self) >= 1 else { return nil }
            let z = d.load(fromByteOffset: v * dRow + u * 4, as: Float32.self)
            guard z.isFinite, z > 0.05, z < 5 else { return nil }
            let p = t * SIMD4((Float(u) - cx) / fx * z, -(Float(v) - cy) / fy * z, -z, 1)
            return (SIMD3(p.x, p.y, p.z), z)
        }

        var middle: [Float] = []
        for v in stride(from: 2, to: h, by: 4) {
            for u in stride(from: 2, to: w, by: 4) {
                guard let (p, z) = point(u, v) else { continue }
                if forPhoto { photoCells.insert(Self.photoCell(p)) } else { sights.add(p, from: from) }
                if abs(u - w / 2) < w / 6, abs(v - h / 2) < h / 6 { middle.append(z) }
            }
        }
        guard !forPhoto, middle.count > 20 else { return nil }
        middle.sort()
        var angle: Float = 0
        if let a = point(w / 2 - 14, h / 2), let b = point(w / 2 + 14, h / 2),
            let e = point(w / 2, h / 2 - 14), let g = point(w / 2, h / 2 + 14) {
            let n = simd_cross(b.0 - a.0, g.0 - e.0)
            let length = simd_length(n)
            let ray = SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z)
            if length > 1e-6 { angle = acos(min(1, abs(simd_dot(n / length, ray)))) }
        }
        return (middle[middle.count / 2], angle)
    }

    private static func photoCell(_ p: SIMD3<Float>) -> SIMD3<Int32> {
        let q = p / 0.2
        return SIMD3(Int32(q.x.rounded(.down)), Int32(q.y.rounded(.down)), Int32(q.z.rounded(.down)))
    }

    private func chooseHint(
        _ depth: (distance: Float, angle: Float)?, _ speed: (move: Float, turn: Float), _ time: TimeInterval
    ) -> Hint? {
        if speed.move > 1 || speed.turn > 1.3 { return .tooFast }
        if let depth {
            if depth.distance < store.settings.closest { return .tooClose }
            if depth.distance < 2.5, depth.angle > store.settings.steepest * .pi / 180 { return .tooSteep }
        }
        // Спершу даємо людині просто пройтися кімнатою.
        guard let start = roomStart, time - start > store.settings.quietSeconds else { return nil }
        let open = gaps.filter { missing.contains($0.wall) }
        if !open.isEmpty {
            // Ведемо до найбільшої незнятої стіни.
            let wall = Dictionary(grouping: open, by: \.wall).max { $0.value.count < $1.value.count }!.value
            let sum = wall.reduce(SIMD3<Float>.zero) { $0 + $1.point } / Float(wall.count)
            return Hint.direction(from: eye, forward: forward, to: SIMD2(sum.x, sum.z))
        }
        if let shape = liveShape, shape.box != nil, shape.height == nil, time - start > 40 { return .ceiling }
        return nil
    }

    // MARK: Живий аналіз

    private func meshAnchors(_ frame: ARFrame) -> [ARMeshAnchor] {
        frame.anchors.compactMap { $0 as? ARMeshAnchor }.filter { touched.contains($0.identifier) }
    }

    private func analyse(_ frame: ARFrame) {
        guard !isAnalysing else { return }
        isAnalysing = true
        let anchors = meshAnchors(frame), stood = eyes
        let openings = room.openings, sights = sights, id = room.id
        mathQueue.async { [self] in
            let mesh = Self.mesh(from: anchors).free(of: claimed).merged(over: baseMesh)
                .withMirrors(openings, sights: sights, eyes: [])
            let shape = RoomShape.find(in: mesh, eyes: stood)
            DispatchQueue.main.async {
                self.isAnalysing = false
                guard self.room.id == id, self.state == .scanning else { return }
                self.show(shape)
            }
        }
    }

    private func show(_ shape: RoomShape) {
        liveShape = shape
        coverage = shape.coverage
        gaps = shape.gaps
        missing = Set(shape.walls.indices.filter { shape.walls[$0].isMissing })
        var live = room
        live.take(shape)
        live.placement = .identity
        liveRoom = live
        drawGaps(shape)
    }

    /// Жовті квадрати там, де на стінах ще немає полігонів.
    private func drawGaps(_ shape: RoomShape) {
        guard !shape.gaps.isEmpty else { gapsEntity.model = nil; return }
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        let r = RoomShape.cell / 2 - 0.015
        for gap in shape.gaps {
            guard let wall = shape.wall(gap.wall) else { continue }
            let a = wall.along(gap.point), base = UInt32(positions.count)
            let inward = SIMD3(wall.nx, 0, wall.nz) * 0.02
            positions += [
                wall.point(a - r, gap.point.y - r) + inward, wall.point(a + r, gap.point.y - r) + inward,
                wall.point(a + r, gap.point.y + r) + inward, wall.point(a - r, gap.point.y + r) + inward,
            ]
            // Обидва боки, щоб не залежати від напрямку.
            indices += [0, 1, 2, 0, 2, 3, 2, 1, 0, 3, 2, 0].map { $0 + base }
        }
        var descriptor = MeshDescriptor(name: "gaps")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return }
        var material = UnlitMaterial()
        material.color = .init(tint: UIColor(red: 1, green: 0.83, blue: 0.37, alpha: 1))
        material.blending = .transparent(opacity: .init(floatLiteral: 0.55))
        gapsEntity.model = ModelComponent(mesh: mesh, materials: [material])
    }

    // MARK: Дзеркало

    func startMirror(_ frame: Opening? = nil, kind: Opening.Kind = .mirror) {
        markKind = kind
        isMarkingMirror = true
        mirrorFrame = frame
        mirrorPoint = nil; mirrorFirstPoint = nil; mirrorCorners = []; mirrorMessage = nil
        if frame != nil { state = .scanning }
    }

    func cancelMirror() {
        isMarkingMirror = false
        mirrorFrame = nil; mirrorPoint = nil; mirrorFirstPoint = nil; mirrorCorners = []; mirrorMessage = nil
    }

    func saveMirror() {
        guard var frame = mirrorFrame else { return }
        frame.isMirror = markKind == .mirror
        frame.kind = markKind
        // Двері стоять на підлозі, навіть якщо другий кут поставили трохи вище.
        if markKind == .door, let floor = liveShape?.floor, abs(frame.y0 - floor) < 0.5 { frame.y0 = floor }
        room.openings.removeAll { $0.id == frame.id }
        room.openings.append(frame)
        cancelMirror()
    }

    /// Перший дотик обирає стіну, другий ставить протилежний кут.
    func tapMirror(_ at: CGPoint) {
        guard mirrorFrame == nil else { return }
        mirrorMessage = nil
        if let first = mirrorPoint, let wall = mirrorWall {
            guard let p = hit(wall, at) else { return }
            var frame = wall
            let a = [wall.along(first), wall.along(p)].sorted(), y = [first.y, p.y].sorted()
            frame.a0 = a[0]; frame.a1 = a[1]; frame.y0 = y[0]; frame.y1 = y[1]
            guard frame.width > 0.1, frame.height > 0.1 else {
                mirrorMessage = "Кути надто близько. Торкніться протилежного кута."
                return
            }
            mirrorFrame = frame
        } else if let wall = findWall(at), let p = hit(wall, at) {
            mirrorWall = wall
            mirrorPoint = p
        } else {
            mirrorMessage = "Тут не видно стіни. Торкніться рами або стіни біля неї."
        }
    }

    private var mirrorWall: Opening?

    func dragCorner(_ i: Int, to at: CGPoint) {
        guard var frame = mirrorFrame, let p = hit(frame, at) else { return }
        let a = frame.along(p)
        if i == 0 || i == 3 { frame.a0 = min(a, frame.a1 - 0.1) } else { frame.a1 = max(a, frame.a0 + 0.1) }
        if i < 2 { frame.y1 = max(p.y, frame.y0 + 0.1) } else { frame.y0 = min(p.y, frame.y1 - 0.1) }
        mirrorFrame = frame
    }

    private func hit(_ wall: Opening, _ at: CGPoint) -> SIMD3<Float>? {
        guard let ray = view.ray(through: at) else { return nil }
        let speed = ray.direction.x * wall.nx + ray.direction.z * wall.nz
        guard abs(speed) > 0.05 else { return nil }
        let t = -wall.distance(ray.origin) / speed
        return t > 0 && t < 8 ? ray.origin + ray.direction * t : nil
    }

    /// Найближча до людини стіна під пальцем: площина ARKit або стіна з виміряної кімнати.
    private func findWall(_ at: CGPoint) -> Opening? {
        guard let ray = view.ray(through: at) else { return nil }
        var found: [(Opening, Float)] = []
        func add(_ wall: Opening) {
            if let p = hit(wall, at) { found.append((wall, simd_distance(p, ray.origin))) }
        }
        if let shape = liveShape {
            for i in shape.outline.indices {
                if let wall = shape.wall(i), wall.distance(ray.origin) > 0 { add(wall) }
            }
        }
        for target in [ARRaycastQuery.Target.existingPlaneGeometry, .estimatedPlane] {
            guard let r = view.raycast(from: at, allowing: target, alignment: .vertical).first else { continue }
            let n = r.worldTransform.columns.1, p = r.worldTransform.columns.3
            var d = SIMD2(n.x, n.z)
            guard simd_length(d) > 0.5 else { continue }
            d = simd_normalize(d)
            // Дверцята шафи паралельні стінам, тож вирівнюємо грубу площину за осями кімнати.
            if let shape = liveShape, !shape.outline.isEmpty {
                let q = shape.local(SIMD3(d.x, 0, d.y)), axis = abs(q.x) > abs(q.y) ? SIMD2(q.x.sign == .minus ? -1 : 1, 0) : SIMD2<Float>(0, q.y.sign == .minus ? -1 : 1)
                guard simd_dot(q, axis) > 0.9 else { continue }
                let w = shape.world(axis.x, 0, axis.y)
                d = SIMD2(w.x, w.z)
            }
            if d.x * (ray.origin.x - p.x) + d.y * (ray.origin.z - p.z) < 0 { d = -d }
            add(Opening(
                nx: d.x, nz: d.y, offset: d.x * p.x + d.y * p.z, a0: 0, a1: 0, y0: 0, y1: 0, isMirror: true))
        }
        return found.min { $0.1 < $1.1 }?.0
    }

    private func projectMirror() {
        guard isMarkingMirror else { return }
        if let frame = mirrorFrame {
            let points = frame.corners.compactMap { view.project($0) }
            mirrorCorners = points.count == 4 ? points : []
            mirrorFirstPoint = nil
        } else {
            mirrorFirstPoint = mirrorPoint.flatMap { view.project($0) }
        }
    }

    // MARK: Фото

    private func takePhoto(_ frame: ARFrame, _ session: ARSession) {
        let buffer = frame.capturedImage
        let fullWidth = CVPixelBufferGetWidth(buffer)
        let fullHeight = CVPixelBufferGetHeight(buffer)
        let scale = min(1, CGFloat(room.quality.photoWidth) / CGFloat(fullWidth))
        let width = Int((CGFloat(fullWidth) * scale).rounded())
        let height = Int((CGFloat(fullHeight) * scale).rounded())
        let sx = Float(width) / Float(fullWidth)
        let sy = Float(height) / Float(fullHeight)
        let k = frame.camera.intrinsics
        let file = "photos/\(UUID().uuidString.prefix(8)).jpg"
        let target = store.folder(room.id).appendingPathComponent(file)

        // ARKit уточнює положення якорів протягом скану, тож позицію фото беремо з якоря наприкінці.
        let anchor = ARAnchor(name: "photo", transform: frame.camera.transform)
        session.add(anchor: anchor)
        shots.append(Shot(
            info: ScanInfo.Photo(
                file: file, width: width, height: height,
                fx: k[0][0] * sx, fy: k[1][1] * sy, cx: k[2][0] * sx, cy: k[2][1] * sy,
                transform: Self.flat(frame.camera.transform)),
            anchor: anchor))
        photoCount = baseRoom.photos.count + shots.count
        pendingPhotos += 1

        imageQueue.async { [self] in
            let image = CIImage(cvPixelBuffer: buffer)
                .transformed(by: CGAffineTransform(scaleX: CGFloat(sx), y: CGFloat(sy)))
                .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
            do {
                try imageContext.writeJPEGRepresentation(
                    of: image, to: target, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            } catch {
                failedFiles.insert(file)
            }
            DispatchQueue.main.async { self.pendingPhotos -= 1 }
        }
    }

    // MARK: Запис кімнати

    func finish() {
        guard state == .scanning, let frame = view.session.currentFrame else { return }
        cancelMirror()
        let anchors = meshAnchors(frame)
        guard anchors.contains(where: { $0.geometry.faces.count > 0 }) else {
            trackingText = "Полігонів ще немає. Повільно наведіть телефон на стіни й підлогу."
            return
        }
        state = .saving

        let current = Dictionary(frame.anchors.map { ($0.identifier, $0.transform) }, uniquingKeysWith: { $1 })
        let photos = shots.map { shot -> ScanInfo.Photo in
            var info = shot.info
            if let t = current[shot.anchor.identifier] { info.transform = Self.flat(t) }
            return info
        }

        // Якорі кімнат: ARKit посуває їх, коли уточнює карту, і ми посуваємо кімнати слідом.
        var moved: [Room] = []
        for anchor in frame.anchors {
            guard let name = anchor.name, name.hasPrefix("room:") else { continue }
            let id = String(name.dropFirst(5))
            if id == room.id {
                view.session.remove(anchor: anchor)
            } else if var other = store.rooms.first(where: { $0.id == id }), other.space == room.space {
                other.placement = Placement(m: Self.flat(anchor.transform)) * other.anchor.inverse
                moved.append(other)
            }
        }
        let anchor = ARAnchor(name: "room:\(room.id)", transform: frame.camera.transform)
        view.session.add(anchor: anchor)
        room.anchor = Placement(m: Self.flat(anchor.transform))
        saveMapSoon()

        let sights = sights, stood = eyes, cells = photoCells
        mathQueue.async { [self] in
            rawMesh = Self.mesh(from: anchors).free(of: claimed).merged(over: baseMesh)
            rawSights = sights
            var failed = Set<String>()
            imageQueue.sync { failed = failedFiles }  // тут уже дописано всі фото
            let good = baseRoom.photos + photos.filter { !failed.contains($0.file) }
            rawEyes = good.map { SIMD3($0.transform[12], $0.transform[13], $0.transform[14]) }
            for other in moved { try? store.write(other) }

            var covered: Float = 0, all: Float = 0
            for f in 0..<rawMesh.triangleCount {
                let (c, _, area) = rawMesh.face(f)
                all += area
                if cells.contains(Self.photoCell(c)) { covered += area }
            }
            let share = max(baseRoom.photoShare, all > 0 ? covered / all : 0)
            DispatchQueue.main.async {
                self.room.photos = good
                self.room.photoShare = share
                self.process(stood)
            }
        }
    }

    private var lastEyes: [SIMD2<Float>] = []

    /// Прибирає дзеркала, міряє кімнату і пише її на диск. Викликається знову після кожної відповіді.
    private func process(_ stood: [SIMD2<Float>]) {
        state = .saving
        lastEyes = stood
        var room = room
        mathQueue.async { [self] in
            let mesh = rawMesh.withMirrors(room.openings, sights: rawSights, eyes: rawEyes)
            let shape = RoomShape.find(in: mesh, eyes: stood)
            room.take(shape)
            room.updatedAt = Date()
            let found = shape.suspects(in: mesh, sights: rawSights, known: room.openings.filter { $0.kind != .nothing })
            var problem: String?
            do { try store.write(room, mesh: mesh) } catch { problem = error.localizedDescription }
            DispatchQueue.main.async { [room] in
                self.room = room
                self.suspects = found
                self.store.reload()
                self.state = problem.map { .failed("Не вдалося зберегти кімнату: \($0)") } ?? .checking
            }
        }
    }

    func answer(_ opening: Opening, isMirror: Bool) {
        var opening = opening
        opening.isMirror = isMirror
        room.openings.append(opening)
        process(lastEyes)
    }

    func continueRoom() {
        guard state == .checking else { return }
        state = .scanning
    }

    /// Карта потрібна, щоб іншим разом телефон упізнав квартиру. Нові якорі потрапляють у неї з наступним кадром.
    private func saveMapSoon() {
        let file = store.mapFile(room.space)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.view.session.getCurrentWorldMap { map, _ in
                guard let map else { return }
                self.mathQueue.async {
                    let data = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
                    try? data?.write(to: file, options: .atomic)
                }
            }
        }
    }

    // MARK: Дрібниці

    static func mesh(from anchors: [ARMeshAnchor]) -> Mesh {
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

    private static func difference(_ a: simd_float4x4, _ b: simd_float4x4) -> (distance: Float, angle: Float) {
        let d = simd_distance(a.columns.3, b.columns.3)
        let cosine = simd_dot(a.columns.2, b.columns.2)
        return (d, acos(max(-1, min(1, cosine))))
    }

    private static func flat(_ m: simd_float4x4) -> [Float] {
        [m.columns.0, m.columns.1, m.columns.2, m.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] }
    }
}
