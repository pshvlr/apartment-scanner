import Foundation

/// Розмір стіни, вписаний рулеткою. Кінці в осях кімнати, за ними стіну впізнаємо й після нової зйомки.
struct Tape: Codable, Equatable {
    var a: SIMD2<Float>, b: SIMD2<Float>
    var length: Float
    /// Який кінець посунути: false — b, true — a.
    var movesStart = false
}

extension Room {
    /// Двері й вікна для плану: позначене людиною важливіше за знайдене.
    var planOpenings: [Opening] {
        // Старий «прохід» нічого не каже про тип, тож знайдених дверей не ховає.
        let sure = openings.filter { $0.isMirror || $0.kind != nil }
        return sure.filter { $0.kind == .door || $0.kind == .window }
            + (found ?? []).filter { f in !sure.contains { $0.overlaps(f) } }
    }

    /// Номер стіни, до якої належить запис рулетки.
    func wall(of tape: Tape) -> Int? {
        let p = points, n = p.count
        func far(_ u: SIMD2<Float>, _ v: SIMD2<Float>) -> Float { let d = u - v; return max(abs(d.x), abs(d.y)) }
        let near = (0..<n).map { (index: $0, d: max(far(p[$0], tape.a), far(p[($0 + 1) % n], tape.b))) }
        guard let best = near.min(by: { $0.d < $1.d }), best.d < 0.6 else { return nil }
        return best.index
    }

    /// Контур після виправлень рулеткою.
    var taped: [SIMD2<Float>] {
        var p = points
        let n = p.count
        for tape in tapes ?? [] {
            guard let i = wall(of: tape) else { continue }
            let j = (i + 1) % n, d = p[j] - p[i], l = (d.x * d.x + d.y * d.y).squareRoot()
            guard l > 0.05 else { continue }
            let move = d / l * (tape.length - l)
            // Сусідня стіна перпендикулярна, тож переїжджає цілком разом з обома своїми кутами.
            if tape.movesStart { p[i] -= move; p[(i + n - 1) % n] -= move } else { p[j] += move; p[(j + 1) % n] += move }
        }
        return p
    }

    /// Змінює двері чи вікно. Знайдене застосунком стає позначеним, а на старому місці більше не з'являється.
    mutating func change(_ old: Opening, to new: Opening?) {
        if let i = openings.firstIndex(where: { $0.id == old.id }) {
            openings.remove(at: i)
        } else {
            var gone = old
            gone.id = UUID(); gone.kind = .nothing
            openings.append(gone)
        }
        if var new { new.isMirror = false; openings.append(new) }
    }

    /// Нові двері чи вікно посередині стіни i.
    mutating func add(_ kind: Opening.Kind, toWall i: Int) -> UUID? {
        guard var o = shape.wall(i) else { return nil }
        let half = min(o.width - 0.1, kind == .window ? 1.2 : 0.8) / 2, middle = (o.a0 + o.a1) / 2
        guard half > 0.1 else { return nil }
        o.a0 = middle - half; o.a1 = middle + half
        o.y0 = floor + (kind == .window ? 0.9 : 0); o.y1 = floor + (kind == .window ? 2.2 : 2.05)
        o.kind = kind
        openings.append(o)
        return o.id
    }

    func isTaped(_ i: Int) -> Bool { (tapes ?? []).contains { wall(of: $0) == i } }

    mutating func setTape(_ i: Int, length: Float?, movesStart: Bool = false) {
        let p = points
        guard p.indices.contains(i) else { return }
        var list = (tapes ?? []).filter { wall(of: $0) != i }
        if let length { list.append(Tape(a: p[i], b: p[(i + 1) % p.count], length: length, movesStart: movesStart)) }
        tapes = list
    }
}

extension Room {
    /// Шафа до стелі в кутку виглядає для лідара як виступ стіни. fills: внутрішні кути таких виступів.
    /// Повертає контур без них і для кожної стіни номери стін скану, з яких вона склалася.
    static func filled(_ outline: [SIMD2<Float>], _ fills: [SIMD2<Float>]) -> (points: [SIMD2<Float>], from: [[Int]]) {
        var p = outline, from = outline.indices.map { [$0] }
        for fill in fills {
            guard let i = p.indices.filter({ canFill(p, $0) }).min(by: { far(p[$0], fill) < far(p[$1], fill) }),
                far(p[i], fill) < 0.4 else { continue }
            let n = p.count, h = (i + n - 1) % n, j = (i + 1) % n
            let corner = p[h] + p[j] - p[i]
            // Стіна перед виступом тепер тягнеться до нового кута, а стіна після нього починається з цього кута.
            let before = (h + n - 1) % n
            from[before] += from[i]
            from[i] = from[h] + from[j]
            p[i] = corner
            for k in [h, j].sorted(by: >) { p.remove(at: k); from.remove(at: k) }
        }
        return (p, from)
    }

    private static func far(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { max(abs(a.x - b.x), abs(a.y - b.y)) }

    /// Кут i увігнутий, а сусідні опуклі: це виступ у кутку кімнати.
    static func canFill(_ p: [SIMD2<Float>], _ i: Int) -> Bool {
        let n = p.count
        guard n >= 6 else { return false }
        func turn(_ k: Int) -> Float {
            let a = p[(k + n - 1) % n], b = p[k % n], c = p[(k + 1) % n]
            return (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
        }
        return turn(i) < 0 && turn(i + n - 1) > 0 && turn(i + 1) > 0
    }

    /// Внутрішній кут виступу, до якого належить стіна i.
    func notch(atWall i: Int) -> SIMD2<Float>? {
        let p = points
        guard p.indices.contains(i) else { return nil }
        return [i, (i + 1) % p.count].first { Self.canFill(p, $0) }.map { p[$0] }
    }
}

extension Opening {
    /// Чи це те саме місце на тій самій стіні.
    func overlaps(_ o: Opening) -> Bool {
        guard nx * o.nx + nz * o.nz > 0.95, abs(offset - o.offset) < 0.35 else { return false }
        return min(a1, o.a1) - max(a0, o.a0) > 0.3 * min(width, o.width)
    }
}

/// План квартири, готовий до малювання: метри, x праворуч, y вниз.
struct FlatPlan {
    struct Mark {
        var opening: Opening
        var wall: Int
        var a: SIMD2<Float>, b: SIMD2<Float>
        var isWindow: Bool
        /// Знайдено застосунком, а не позначено людиною.
        var isFound: Bool
        /// Наскільки глибока стіна в цьому місці.
        var depth = FlatPlan.thickness
    }

    struct Shape {
        var room: Room
        var points: [SIMD2<Float>]
        var marks: [Mark] = []
        /// Кімната без контуру: клітинки, де були полігони.
        var dots: [SIMD2<Float>] = []

        var area: Float { abs(FlatPlan.signedArea(points)) }

        mutating func slide(_ d: SIMD2<Float>) {
            points = points.map { $0 + d }
            for k in marks.indices { marks[k].a += d; marks[k].b += d }
        }

        /// Ставить двері й вікна на найближчі стіни.
        fileprivate mutating func addMarks(_ place: (SIMD2<Float>) -> SIMD2<Float>) {
            let before = room.points, after = room.taped, n = before.count, frame = room.shape
            for o in room.planOpenings {
                let ends = [o.point(o.a0, 0), o.point(o.a1, 0)].map(frame.local)
                let centre = (ends[0] + ends[1]) / 2, e = ends[1] - ends[0]
                func far(_ k: Int) -> Float { FlatPlan.long(FlatPlan.nearest(centre, before[k], before[(k + 1) % n]) - centre) }
                // Лише стіна того самого напрямку.
                let along = (0..<n).filter { k in
                    let d = before[(k + 1) % n] - before[k]
                    return abs(d.x * e.x + d.y * e.y) > 0.9 * FlatPlan.long(d) * FlatPlan.long(e)
                }
                guard let i = along.min(by: { far($0) < far($1) }), far(i) < 0.6 else { continue }
                let a = before[i], d = before[(i + 1) % n] - a, l = FlatPlan.long(d)
                guard l > 0.05 else { continue }
                let ts = ends.map { max(0, min(1, (($0 - a).x * d.x + ($0 - a).y * d.y) / (l * l))) }.sorted()
                guard (ts[1] - ts[0]) * l > 0.1 else { continue }
                let p = after[i], q = after[(i + 1) % n], half = (ts[1] - ts[0]) * l / 2
                // Стіна могла стати довшою: місце дверей розтягується з нею, а їхня ширина ні.
                let m = p + (q - p) * ((ts[0] + ts[1]) / 2), u = (q - p) / max(0.05, FlatPlan.long(q - p))
                marks.append(Mark(
                    opening: o, wall: i, a: place(m - u * half), b: place(m + u * half),
                    isWindow: o.kind == .window, isFound: !room.openings.contains { $0.id == o.id }))
            }
        }
        /// Стіни, розмір яких варто підписати: без протилежних однакових.
        var labelled: [Int] {
            let n = points.count
            var out: [Int] = []
            for i in 0..<n {
                let l = length(i)
                guard l >= 0.45 || room.isTaped(i) else { continue }
                let same = out.firstIndex { abs(length($0) - l) < 0.05 && isParallel($0, i) }
                if let same {
                    if room.isTaped(i), !room.isTaped(out[same]) { out[same] = i }
                } else {
                    out.append(i)
                }
            }
            return out
        }
        func end(_ i: Int) -> SIMD2<Float> { points[(i + 1) % points.count] }
        func length(_ i: Int) -> Float { let d = end(i) - points[i]; return (d.x * d.x + d.y * d.y).squareRoot() }
        private func isParallel(_ i: Int, _ j: Int) -> Bool {
            let a = end(i) - points[i], b = end(j) - points[j]
            return abs(a.x * b.y - a.y * b.x) < 0.1 * length(i) * length(j)
        }
        /// Скільки місця довкола точки: axis 0 по горизонталі, 1 по вертикалі.
        func space(at q: SIMD2<Float>, _ axis: Int) -> Float {
            let other = 1 - axis
            var left: Float = -1e4, right: Float = 1e4
            for i in points.indices {
                let a = points[i], b = end(i)
                guard (a[other] > q[other]) != (b[other] > q[other]) else { continue }
                let x = a[axis] + (q[other] - a[other]) / (b[other] - a[other]) * (b[axis] - a[axis])
                if x < q[axis] { left = max(left, x) } else { right = min(right, x) }
            }
            return right - left
        }
        /// Точка всередині кімнати, найдальша від стін: туди пишемо назву.
        var middle: SIMD2<Float> {
            let xs = points.map(\.x), ys = points.map(\.y)
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return .zero }
            var best = SIMD2((x0 + x1) / 2, (y0 + y1) / 2), room: Float = -1
            var shape = RoomShape()
            shape.outline = points
            for j in 1..<20 { for i in 1..<20 {
                let q = SIMD2(x0 + (x1 - x0) * Float(i) / 20, y0 + (y1 - y0) * Float(j) / 20)
                guard shape.contains(q) else { continue }
                // Назва широка, тож простір уздовж x важливіший.
                let d = points.indices.map { k -> Float in
                    let near = FlatPlan.nearest(q, points[k], end(k)) - q
                    return ((near.x / 1.6) * (near.x / 1.6) + near.y * near.y).squareRoot()
                }.min() ?? 0
                if d > room + 0.01 { room = d; best = q }
            } }
            return best
        }
    }

    /// Як перевести точку скану на план, окремо для кожної системи координат.
    private struct Frame { var c: Float, s: Float, move: SIMD2<Float> }
    private var frames: [Int: Frame] = [:]

    func place(_ p: SIMD3<Float>, space: Int) -> SIMD2<Float>? {
        guard let f = frames[space] else { return nil }
        return SIMD2(p.x * f.c + p.z * f.s, p.z * f.c - p.x * f.s) + f.move
    }

    /// Те, чого торкнулися на плані.
    enum Hit: Equatable {
        case wall(room: String, index: Int)
        case mark(room: String, id: UUID)
        var room: String { switch self { case .wall(let r, _), .mark(let r, _): r } }
    }

    func hit(_ q: SIMD2<Float>, within radius: Float) -> Hit? {
        var best: Hit?, far = radius
        for shape in shapes { for m in shape.marks {
            let d = Self.long(Self.nearest(q, m.a, m.b) - q)
            if d < far { far = d; best = .mark(room: shape.room.id, id: m.opening.id) }
        } }
        if best != nil { return best }
        // Стіна між кімнатами спільна: беремо ту, з чийого боку палець.
        for shape in shapes where shape.points.count > 2 {
            var s = RoomShape(); s.outline = shape.points
            let bonus: Float = s.contains(q) ? 0.2 : 0
            for i in shape.points.indices {
                let d = Self.long(Self.nearest(q, shape.points[i], shape.end(i)) - q)
                if d < radius, d - bonus < far { far = d - bonus; best = .wall(room: shape.room.id, index: i) }
            }
        }
        return best
    }

    func ends(_ hit: Hit) -> (SIMD2<Float>, SIMD2<Float>)? {
        guard let shape = shapes.first(where: { $0.room.id == hit.room }) else { return nil }
        switch hit {
        case .wall(_, let i): return shape.points.indices.contains(i) ? (shape.points[i], shape.end(i)) : nil
        case .mark(_, let id): return shape.marks.first { $0.opening.id == id }.map { ($0.a, $0.b) }
        }
    }

    var shapes: [Shape] = []
    var size = SIMD2<Float>(0, 0)
    var area: Float { shapes.reduce(0) { $0 + $1.area } }

    /// Простір між двома сусідніми кімнатами: спільна стіна.
    private(set) var solid: [[SIMD2<Float>]] = []
    /// Товщина стін на плані, якщо скан не показує іншого.
    static let thickness: Float = 0.1

    /// Кімнати з різних систем координат стають поруч, бо їхнє справжнє розташування невідоме.
    /// - joins: поставити сусідні кімнати впритул через спільну стіну. Без цього вони лишаються там, де їх зняв телефон.
    init(_ rooms: [Room], joins: Bool = true) {
        var shift: Float = 0, high: Float = 0
        for space in Set(rooms.map(\.space)).sorted() {
            let mine = rooms.filter { $0.space == space && !($0.points.isEmpty && $0.plan.isEmpty) }
            guard let first = mine.max(by: { ($0.box?.area ?? 0) < ($1.box?.area ?? 0) }) else { continue }
            // Кожна кімната виміряла напрямок стін із похибкою до двох градусів. Беремо спільний, більші кімнати важливіші.
            var sum: Float = 0, weight: Float = 0
            for room in mine where !room.points.isEmpty {
                let away = Self.offGrid(room.worldAngle - first.worldAngle), w = room.box?.area ?? 1
                if abs(away) < Self.maxTilt { sum += away * w; weight += w }
            }
            let angle = first.worldAngle + (weight > 0 ? sum / weight : 0), c = cos(angle), s = sin(angle)
            func turn(_ p: SIMD3<Float>) -> SIMD2<Float> { SIMD2(p.x * c + p.z * s, p.z * c - p.x * s) }

            var group: [Shape] = [], scanned: [[SIMD2<Float>]] = []
            for room in mine {
                let frame = room.shape, before = room.points
                guard !before.isEmpty else {
                    scanned.append([])
                    group.append(Shape(room: room, points: [], dots: room.plan.map {
                        turn(room.placement.apply(SIMD3(Float($0.x) * 0.1 + 0.05, 0, Float($0.y) * 0.1 + 0.05)))
                    }))
                    continue
                }
                func real(_ q: SIMD2<Float>) -> SIMD2<Float> { turn(room.placement.apply(frame.world(q.x, 0, q.y))) }
                let xs = before.map(\.x), ys = before.map(\.y)
                let middle = SIMD2((xs.min()! + xs.max()!) / 2, (ys.min()! + ys.max()!) / 2), centre = real(middle)
                let tilt = room.worldAngle - angle, quarter = Int((tilt / (.pi / 2)).rounded())
                func place(_ q: SIMD2<Float>) -> SIMD2<Float> {
                    guard abs(Self.offGrid(tilt)) < Self.maxTilt else { return real(q) }
                    var d = q - middle
                    for _ in 0..<(((quarter % 4) + 4) % 4) { d = SIMD2(-d.y, d.x) }
                    return centre + d
                }
                scanned.append(before.map(place))
                var shape = Shape(room: room, points: room.taped.map(place))
                shape.addMarks(place)
                group.append(shape)
            }
            var walls: [[SIMD2<Float>]] = []
            if joins { walls = Self.join(&group, scanned) }

            let all = group.flatMap { $0.points + $0.dots }
            let x0 = all.map(\.x).min() ?? 0, x1 = all.map(\.x).max() ?? 0
            let y0 = all.map(\.y).min() ?? 0, y1 = all.map(\.y).max() ?? 0
            let move = SIMD2(shift - x0, -y0)
            frames[space] = Frame(c: c, s: s, move: move)
            for i in group.indices {
                group[i].dots = group[i].dots.map { $0 + move }
                group[i].slide(move)
            }
            solid += walls.map { $0.map { $0 + move } }
            shift += x1 - x0 + 0.8
            high = max(high, y1 - y0)
            shapes += group
        }
        size = SIMD2(max(0, shift - 0.8), high)
    }

    /// Кімнати, повернуті більше, стоять під кутом насправді.
    private static let maxTilt: Float = 8 * .pi / 180

    /// Наскільки кут відхиляється від найближчого прямого.
    private static func offGrid(_ a: Float) -> Float { a - (a / (.pi / 2)).rounded() * .pi / 2 }

    // MARK: Спільні стіни

    private struct Side { var axis: Int, at: Float, lo: Float, hi: Float, out: Float }

    /// Стіна вздовж осі плану, out: у який бік від неї зовні. nil для косої.
    private static func side(_ p: [SIMD2<Float>], _ i: Int) -> Side? {
        let a = p[i], b = p[(i + 1) % p.count], d = b - a, axis = abs(d.x) < abs(d.y) ? 0 : 1
        guard abs(d[axis]) < 0.01 else { return nil }
        return Side(
            axis: axis, at: a[axis], lo: min(a[1 - axis], b[1 - axis]), hi: max(a[1 - axis], b[1 - axis]),
            out: axis == 0 ? (d.y > 0 ? 1 : -1) : (d.x > 0 ? -1 : 1))
    }

    /// Сусідство шукаємо за сканом, а ставимо кімнати вже з розмірами рулеткою: якщо коридор подовшав, сусіди від'їжджають.
    private static func join(_ group: inout [Shape], _ scanned: [[SIMD2<Float>]]) -> [[SIMD2<Float>]] {
        struct Pair { var a: Int, b: Int, i: Int, j: Int, axis: Int, out: Float, weight: Float, gap: Float, isShared: Bool }
        var pairs: [Pair] = []
        for a in group.indices { for b in group.indices where b > a {
            for i in scanned[a].indices { for j in scanned[b].indices {
                guard let u = side(scanned[a], i), let v = side(scanned[b], j), u.axis == v.axis else { continue }
                let common = min(u.hi, v.hi) - max(u.lo, v.lo), gap = (v.at - u.at) * u.out
                if u.out != v.out, common > 0.4, gap > -0.35, gap < 0.45 {
                    pairs.append(Pair(
                        a: a, b: b, i: i, j: j, axis: u.axis, out: u.out, weight: common,
                        gap: gap > 0.2 ? gap : thickness, isShared: true))
                } else if u.out == v.out, common > -0.5, common < 0.1, abs(gap) < 0.1 {
                    // Стіни однієї лінії, як-от зовнішня стіна двох кімнат.
                    pairs.append(Pair(a: a, b: b, i: i, j: j, axis: u.axis, out: u.out, weight: 0.2, gap: 0, isShared: false))
                }
            } }
        } }
        guard !pairs.isEmpty else { return [] }

        // Найменші квадрати: кожна кімната по черзі стає туди, де її хочуть бачити сусіди.
        var moves = [SIMD2<Float>](repeating: .zero, count: group.count)
        for _ in 0..<400 { for r in group.indices { for axis in 0...1 {
            var sum: Float = 0, weight: Float = 0.002
            for p in pairs where p.axis == axis && (p.a == r || p.b == r) {
                let want = group[p.b].points[p.j][axis] - group[p.a].points[p.i][axis] - p.gap * p.out
                sum += p.weight * (p.a == r ? want + moves[p.b][axis] : moves[p.a][axis] - want)
                weight += p.weight
            }
            moves[r][axis] = sum / weight
        } } }
        for r in group.indices { group[r].slide(moves[r]) }

        var solid: [[SIMD2<Float>]] = [], gone: [Int: Set<Int>] = [:]
        for p in pairs where p.isShared {
            guard let u = side(group[p.a].points, p.i), let v = side(group[p.b].points, p.j) else { continue }
            let lo = max(u.lo, v.lo), hi = min(u.hi, v.hi), gap = (v.at - u.at) * u.out, along = 1 - p.axis
            if hi > lo, gap > 0 {
                func corner(_ at: Float, _ along: Float) -> SIMD2<Float> { p.axis == 0 ? SIMD2(at, along) : SIMD2(along, at) }
                solid.append([corner(u.at, lo), corner(v.at, lo), corner(v.at, hi), corner(u.at, hi)])
            }
            // Прохід між кімнатами один, а бачили його з двох боків. Позначене людиною важливіше, далі вужче:
            // за широкий прохід застосунок міг узяти двоє дверей поруч.
            for (k, m) in group[p.a].marks.enumerated() where m.wall == p.i {
                for (l, n) in group[p.b].marks.enumerated() where n.wall == p.j {
                    let m0 = min(m.a[along], m.b[along]), m1 = max(m.a[along], m.b[along])
                    let n0 = min(n.a[along], n.b[along]), n1 = max(n.a[along], n.b[along])
                    guard min(m1, n1) - max(m0, n0) > 0.3 * min(m1 - m0, n1 - n0) else { continue }
                    if m.isFound, !n.isFound || m1 - m0 >= n1 - n0 {
                        gone[p.a, default: []].insert(k)
                    } else if n.isFound {
                        gone[p.b, default: []].insert(l)
                    }
                }
            }
            let depth = max(0.05, gap)
            for k in group[p.a].marks.indices where group[p.a].marks[k].wall == p.i { group[p.a].marks[k].depth = depth }
            for k in group[p.b].marks.indices where group[p.b].marks[k].wall == p.j { group[p.b].marks[k].depth = depth }
        }
        for (r, marks) in gone {
            group[r].marks = group[r].marks.enumerated().filter { !marks.contains($0.offset) }.map(\.element)
        }
        return solid
    }

    static func long(_ d: SIMD2<Float>) -> Float { (d.x * d.x + d.y * d.y).squareRoot() }

    static func signedArea(_ p: [SIMD2<Float>]) -> Float {
        p.indices.reduce(0) { let a = p[$1], b = p[($1 + 1) % p.count]; return $0 + (a.x * b.y - b.x * a.y) / 2 }
    }

    static func nearest(_ q: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> SIMD2<Float> {
        let d = b - a, l = d.x * d.x + d.y * d.y
        guard l > 0 else { return a }
        return a + d * max(0, min(1, ((q - a).x * d.x + (q - a).y * d.y) / l))
    }

    /// Скільки метрів квадратних ця кімната ділить з іншими.
    func overlap(of index: Int) -> Float {
        let mine = shapes[index]
        var one = RoomShape()
        one.outline = mine.points
        let others = shapes.indices.filter { $0 != index }.map { i -> RoomShape in
            var s = RoomShape(); s.outline = shapes[i].points; return s
        }
        guard mine.points.count > 2 else { return 0 }
        let xs = mine.points.map(\.x), ys = mine.points.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return 0 }
        var sum: Float = 0
        for y in stride(from: y0 + 0.05, to: y1, by: 0.1) { for x in stride(from: x0 + 0.05, to: x1, by: 0.1) {
            let q = SIMD2(x, y)
            if one.contains(q), others.contains(where: { $0.contains(q) }) { sum += 0.01 }
        } }
        return sum
    }

    /// Вписує розмір і сам обирає, яку зі сусідніх стін посунути: щоб кімната не налізла на іншу.
    static func taped(_ room: Room, wall: Int, length: Float, among rooms: [Room]) -> Room {
        let options = [false, true].map { start -> (Room, Float) in
            var r = room
            r.setTape(wall, length: length, movesStart: start)
            let plan = FlatPlan(rooms.map { $0.id == r.id ? r : $0 }, joins: false)
            guard let i = plan.shapes.firstIndex(where: { $0.room.id == r.id }) else { return (r, 0) }
            return (r, plan.overlap(of: i))
        }
        return options[1].1 < options[0].1 - 0.02 ? options[1].0 : options[0].0
    }
}
