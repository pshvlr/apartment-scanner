import ARKit
import RealityKit
import SwiftUI

// Лише для симулятора: він не має камери й лідара, тож зйомку заміняють вигадані дані.
// Застосунок для телефона цей файл не містить.

@main
struct PreviewApp: App {
    @StateObject private var store = Demo.store()
    @StateObject private var cloud = Cloud()
    private let screen = ProcessInfo.processInfo.environment["SCREEN"] ?? "home"

    var body: some SwiftUI.Scene {
        WindowGroup {
            Group {
                switch screen {
                case "prepare": PrepareView(room: nil) { _ in }
                case "scan", "mirror", "check", "find": ScanView(store: store, room: Demo.kitchen)
                case "viewer": ViewerScreen(request: ViewRequest(title: "Моя квартира", rooms: store.rooms))
                case "room": ViewerScreen(request: ViewRequest(title: "Спальня", rooms: [store.rooms.last!])) { _ in }
                case "plan": PlanScreen()
                case "cloud": CloudView()
                case "cloud2": CloudView().onAppear {
                    cloud.connect(CloudLink("flatscanner://cloud?url=https://flat-cloud.example.workers.dev&key=" + String(repeating: "a", count: 43))!)
                    cloud.status = .done(Date())
                }
                case "wall": PlanScreen(only: "Вітальня", selected: .wall(room: "Вітальня", index: 0))
                case "door": PlanScreen(only: "Вітальня", selected: Demo.door(store))
                case "pdf": Canvas { context, size in
                    let k = size.width / 842
                    context.scaleBy(x: k, y: k)
                    context.withCGContext { PlanPDF.draw($0, CGRect(x: 0, y: 0, width: 842, height: 595), store.rooms) }
                }
                case "cloud3": CloudView().onAppear {
                    cloud.connect(CloudLink("flatscanner://cloud?url=https://flat-cloud.example.workers.dev&key=" + String(repeating: "a", count: 43))!)
                    cloud.status = .working; cloud.progress = (120, 255)
                }
                case "home2": HomeView().onAppear {
                    cloud.startedAt = .distantPast; cloud.status = .working; cloud.progress = (120, 255)
                }
                default: HomeView()
                }
            }
            .environmentObject(store)
            .environmentObject(cloud)
            .environment(\.locale, Locale(identifier: "uk"))
            .tint(.blue1)
        }
    }
}

enum Demo {
    static func plate(_ o: SIMD3<Float>, _ u: SIMD3<Float>, _ v: SIMD3<Float>, _ lu: Float, _ lv: Float, _ kind: UInt8) -> Mesh {
        var m = Mesh()
        let nu = Int(lu / 0.05), nv = Int(lv / 0.05)
        for j in 0...nv { for i in 0...nu { m.positions.append(o + u * (Float(i) * 0.05) + v * (Float(j) * 0.05)) } }
        for j in 0..<nv { for i in 0..<nu {
            let a = UInt32(j * (nu + 1) + i), b = a + UInt32(nu) + 1
            m.indices += [a, a + 1, b, a + 1, b + 1, b]
            m.faceClasses += [kind, kind]
        } }
        return m
    }

    static func mesh(x: Float, w: Float, d: Float, holes: Bool) -> Mesh {
        let ex = SIMD3<Float>(1, 0, 0), ey = SIMD3<Float>(0, 1, 0), ez = SIMD3<Float>(0, 0, 1)
        var m = plate(SIMD3(x, 0, 0), ez, ex, d, w, 2)
        m.append(plate(SIMD3(x, 2.5, 0), ex, ez, w, d, 3))
        m.append(plate(SIMD3(x, 0, 0), ey, ez, 2.5, d, 1))
        m.append(plate(SIMD3(x + w, 0, 0), ez, ey, holes ? 1.2 : d, 2.5, 1))
        m.append(plate(SIMD3(x, 0, 0), ex, ey, w, 2.5, 1))
        m.append(plate(SIMD3(x, 0, d), ey, ex, 2.5, w, 1))
        return m
    }

    static func room(_ name: String, x: Float, w: Float, d: Float, holes: Bool = false) -> (Room, Mesh) {
        var room = Room(id: name, name: name, space: 0, quality: .medium, updatedAt: Date())
        let mesh = mesh(x: x, w: w, d: d, holes: holes)
        room.take(.find(in: mesh, eyes: [SIMD2(x + w / 2, d / 2)]))
        room.photoShare = 0.86
        return (room, mesh)
    }

    /// Г-подібна кімната з дверима, вікном і розміром за рулеткою.
    static func living() -> (Room, Mesh) {
        let ex = SIMD3<Float>(1, 0, 0), ey = SIMD3<Float>(0, 1, 0), ez = SIMD3<Float>(0, 0, 1), z: Float = -4.1
        func cut(_ m: Mesh, _ hole: (SIMD3<Float>) -> Bool) -> Mesh {
            var out = m
            out.indices = []; out.faceClasses = []
            for f in 0..<m.triangleCount where !hole(m.face(f).center) {
                out.indices += m.indices[(f * 3)..<(f * 3 + 3)]; out.faceClasses.append(m.faceClasses[f])
            }
            return out
        }
        // 5,6 × 4 м без кута 1,6 × 1,4 м
        func corner(_ p: SIMD3<Float>) -> Bool { p.x > 4 && p.z < z + 1.4 }
        var m = cut(plate(SIMD3(0, 0, z), ez, ex, 4, 5.6, 2), corner)
        m.append(cut(plate(SIMD3(0, 2.5, z), ex, ez, 5.6, 4, 3), corner))
        m.append(plate(SIMD3(0, 0, z), ey, ez, 2.5, 4, 1))
        m.append(cut(plate(SIMD3(0, 0, z), ex, ey, 4, 2.5, 1)) { $0.x > 1 && $0.x < 2.8 && $0.y > 0.9 && $0.y < 2.1 })
        m.append(plate(SIMD3(1, 0.9, z), ex, ey, 1.8, 1.2, 6))
        m.append(plate(SIMD3(4, 0, z), ez, ey, 1.4, 2.5, 1))
        m.append(plate(SIMD3(4, 0, z + 1.4), ex, ey, 1.6, 2.5, 1))
        m.append(plate(SIMD3(5.6, 0, z + 1.4), ez, ey, 2.6, 2.5, 1))
        m.append(cut(plate(SIMD3(0, 0, z + 4), ey, ex, 2.5, 5.6, 1)) { $0.x > 4.4 && $0.x < 5.3 && $0.y < 2.05 })
        m.append(plate(SIMD3(4.4, 0, z + 3.9), ez, ex, 0.5, 0.9, 2))
        var room = Room(id: "Вітальня", name: "Вітальня", space: 0, quality: .medium, updatedAt: Date())
        room.take(.find(in: m, eyes: [SIMD2(2, z + 2), SIMD2(4.8, z + 2.6)]))
        room.photoShare = 0.9
        room.setTape(room.points.count - 1, length: 3.98)
        return (room, m)
    }

    static func door(_ store: FlatStore) -> FlatPlan.Hit? {
        store.rooms.first { $0.id == "Вітальня" }?.planOpenings.first { $0.kind == .door }.map { .mark(room: "Вітальня", id: $0.id) }
    }

    static var kitchen: Room { room("Кухня", x: 4, w: 3, d: 3.2, holes: true).0 }

    static func store() -> FlatStore {
        let store = FlatStore()
        for (room, mesh) in [living(), room("Спальня", x: 0, w: 3.8, d: 2.6), room("Коридор", x: 4, w: 1.6, d: 3.2, holes: true)] {
            try? store.write(room, mesh: mesh)
        }
        store.reload()
        return store
    }
}

final class ScanSession: ObservableObject {
    enum State: Equatable { case scanning, saving, checking, failed(String) }

    @Published var state: State = .scanning
    @Published var room: Room
    @Published var hint: Hint? = .turnRight
    @Published var trackingText: String?
    @Published var photoCount = 24
    @Published var isHot = false
    @Published var isFindingPlace = false
    @Published var canGiveUpFinding = false
    @Published var suspects: [Opening] = []
    @Published var coverage: Float = 0.78
    @Published var liveRoom: Room?
    @Published var eye = SIMD2<Float>(5.4, 1.8)
    @Published var forward = SIMD2<Float>(0, -1)
    @Published var isMarkingMirror = false
    @Published var markKind = Opening.Kind.mirror
    @Published var mirrorFrame: Opening?
    @Published var mirrorFirstPoint: CGPoint?
    @Published var mirrorCorners: [CGPoint] = []
    @Published var mirrorMessage: String?
    let view = ARView(frame: .zero)

    init(store: FlatStore, room: Room) {
        self.room = room
        liveRoom = room
        let opening = Opening(nx: 1, nz: 0, offset: 4, a0: 1, a1: 1.5, y0: 1, y1: 1.8, isMirror: true)
        switch ProcessInfo.processInfo.environment["SCREEN"] {
        case "mirror":
            isMarkingMirror = true; mirrorFrame = opening
            mirrorCorners = [.init(x: 120, y: 300), .init(x: 260, y: 280), .init(x: 265, y: 500), .init(x: 115, y: 480)]
        case "check": state = .checking; suspects = [opening]
        case "find":
            isFindingPlace = true; canGiveUpFinding = true
            trackingText = "Станьте там, де вже знімали, і повільно поводьте телефоном"
        default: break
        }
    }
    func start() { view.environment.background = .color(.darkGray) }
    func stop() {}
    func begin(_ room: Room) {}
    func finish() {}
    func giveUpFinding() {}
    func continueRoom() {}
    func answer(_ o: Opening, isMirror: Bool) {}
    func startMirror(_ o: Opening? = nil, kind: Opening.Kind = .mirror) {}
    func cancelMirror() {}
    func saveMirror() {}
    func tapMirror(_ p: CGPoint) {}
    func dragCorner(_ i: Int, to p: CGPoint) {}
}
