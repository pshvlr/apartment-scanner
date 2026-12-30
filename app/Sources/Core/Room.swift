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
    /// Кути контуру в осях кімнати. Немає в кімнатах, записаних версією 0.2, доки їх не переміряють.
    var outline: [SIMD2<Float>]?
    /// Двері й вікна, які застосунок знайшов сам. Перераховуються після кожної зйомки.
    var found: [Opening]?
    /// Розміри, вписані рулеткою.
    var tapes: [Tape]?
    /// Внутрішні кути виступів, які людина назвала шафами. На плані їх немає.
    var fills: [SIMD2<Float>]?
    /// Позначене людиною: дзеркала, проходи, двері, вікна, а також помилкові знахідки.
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
        default: return "Не вистачає кількох стін"
        }
        if box == nil, coverage < 0.7 { return "Знято не все довкола" }
        if height == nil { return "Не знято стелю" }
        return nil
    }

    /// Контур в осях кімнати: виміряний, а для старих записів прямокутник.
    var points: [SIMD2<Float>] {
        if let outline, outline.count >= 4 { return fills.map { Self.filled(outline, $0).points } ?? outline }
        guard let b = box else { return [] }
        return [SIMD2(b.x0, b.z0), SIMD2(b.x1, b.z0), SIMD2(b.x1, b.z1), SIMD2(b.x0, b.z1)]
    }

    /// Стан стіни i. У записах 0.2 порядок був інший, тож там його не показуємо.
    func isMissing(_ i: Int) -> Bool {
        guard let outline else { return false }
        let from = Self.filled(outline, fills ?? []).from
        return from.indices.contains(i) && from[i].allSatisfy { walls.indices.contains($0) && walls[$0].isMissing }
    }

    /// Напрямок стін у спільній системі координат, уже з урахуванням зсуву.
    var worldAngle: Float { angle - atan2(-placement.m[2], placement.m[0]) }

    var shape: RoomShape {
        var s = RoomShape()
        s.angle = angle; s.outline = points; s.box = box; s.floor = floor; s.height = height
        return s
    }

    /// Кути кімнати у світі (x, z), уже з урахуванням зсуву.
    var corners: [SIMD2<Float>] {
        let shape = shape
        return points.map {
            let p = placement.apply(shape.world($0.x, floor, $0.y))
            return SIMD2(p.x, p.z)
        }
    }

    mutating func take(_ s: RoomShape) {
        angle = s.angle; box = s.box; floor = s.floor; height = s.height
        coverage = s.coverage; walls = s.walls; plan = s.plan
        outline = s.outline.isEmpty ? nil : s.outline
        found = s.found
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
        var shape = RoomShape()
        shape.angle = a
        return .init(
            name: name, angle: a, box: moved, floor: floor + placement.m[13], height: height,
            outline: outline.map { _ in corners.map { shape.local(SIMD3($0.x, 0, $0.y)) } },
            openings: planOpenings.map { $0.moved(by: placement) })
    }

    /// Запікає зсув у числа, щоб далі працювати без нього. Сітку пересувають окремо.
    mutating func settle() {
        guard !placement.isIdentity else { return }
        let i = info, before = shape
        angle = i.angle; box = i.box; floor = i.floor
        openings = openings.map { $0.moved(by: placement) }
        found = found?.map { $0.moved(by: placement) }
        func turned(_ q: SIMD2<Float>) -> SIMD2<Float> { shape.local(placement.apply(before.world(q.x, 0, q.y))) }
        outline = outline?.map(turned)
        fills = fills?.map(turned)
        tapes = tapes?.map { var t = $0; t.a = turned(t.a); t.b = turned(t.b); return t }
        for k in photos.indices { photos[k].transform = (placement * Placement(m: photos[k].transform)).m }
        anchor = placement * anchor
        placement = .identity
    }
}
