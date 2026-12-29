import Foundation

/// Знята кімната. Сітка й фото лежать поруч у її папці.
struct Room: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    /// Кімнати з однаковим номером стоять в одній системі координат.
    var space: Int
    var quality: Quality
    var updatedAt: Date
    var angle: Float = 0
    var box: RoomBox?
    var floor: Float = 0
    var height: Float?
    var coverage: Float = 0
    var photoShare: Float = 0
    var walls: [WallState] = []
    /// Позначені людиною дзеркала і проходи.
    var openings: [Opening] = []
    var plan: [SIMD2<Int16>] = []
    var photos: [ScanInfo.Photo] = []
    /// Якір, який ARKit уточнює далі, і його положення під час запису сітки.
    var anchor: Placement = .identity
    /// Наскільки кімната зсунулася відтоді.
    var placement: Placement = .identity

    var isEmpty: Bool { photos.isEmpty && plan.isEmpty }

    var missingWalls: Int { walls.filter(\.isMissing).count }

    var problem: String? {
        if isEmpty { return "Ще не знято" }
        switch missingWalls {
        case 0: break
        case 1: return "Не вистачає однієї стіни"
        case 2: return "Не вистачає двох стін"
        case 3: return "Не вистачає трьох стін"
        default: return "Не вистачає чотирьох стін"
        }
        if box == nil, coverage < 0.7 { return "Знято не все довкола" }
        if height == nil { return "Не знято стелю" }
        return nil
    }

    /// Кути кімнати у світі (x, z), уже з урахуванням зсуву.
    var corners: [SIMD2<Float>] {
        guard let b = box else { return [] }
        var shape = RoomShape()
        shape.angle = angle
        return [(b.x0, b.z0), (b.x1, b.z0), (b.x1, b.z1), (b.x0, b.z1)].map {
            let p = placement.apply(shape.world($0.0, floor, $0.1))
            return SIMD2(p.x, p.z)
        }
    }

    mutating func take(_ s: RoomShape) {
        angle = s.angle; box = s.box; floor = s.floor; height = s.height
        coverage = s.coverage; walls = s.walls; plan = s.plan
    }

    /// Кут і прямокутник після зсуву, для файлу скану.
    var info: ScanInfo.RoomInfo {
        var a = angle, moved = box
        if !placement.isIdentity, let b = box {
            let turn = atan2(-placement.m[2], placement.m[0])  // поворот довкола Y
            a -= turn
            var shape = RoomShape()
            shape.angle = a
            let q = corners.map { shape.local(SIMD3($0.x, 0, $0.y)) }
            moved = RoomBox(
                x0: q.map(\.x).min() ?? b.x0, x1: q.map(\.x).max() ?? b.x1,
                z0: q.map(\.y).min() ?? b.z0, z1: q.map(\.y).max() ?? b.z1)
        }
        return .init(name: name, angle: a, box: moved, floor: floor + placement.m[13], height: height)
    }

    /// Запікає зсув у числа, щоб далі працювати без нього. Сітку пересувають окремо.
    mutating func settle() {
        guard !placement.isIdentity else { return }
        let i = info
        angle = i.angle; box = i.box; floor = i.floor
        openings = openings.map { $0.moved(by: placement) }
        for k in photos.indices { photos[k].transform = (placement * Placement(m: photos[k].transform)).m }
        anchor = placement * anchor
        placement = .identity
    }
}
