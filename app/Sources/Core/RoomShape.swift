import Foundation

/// Прямокутник кімнати в осях, повернутих на `angle`: x = X·cos + Z·sin, z = Z·cos − X·sin.
struct RoomBox: Codable, Equatable {
    var x0: Float, x1: Float, z0: Float, z1: Float
    var width: Float { x1 - x0 }
    var depth: Float { z1 - z0 }
    var area: Float { width * depth }
}

/// Що відомо про стіну. Стіна i йде від кута i до наступного кута контуру.
struct WallState: Codable, Equatable {
    /// Частка стіни, яку закривають полігони (самої стіни або меблів перед нею).
    var share: Float
    var isMissing: Bool { share < 0.6 }
}

/// Рамка на стіні: дзеркало або прохід. Площина: n·(x, z) = offset, n дивиться всередину кімнати.
/// Уздовж стіни міряємо напрямком (−nz, nx).
struct Opening: Codable, Equatable, Identifiable {
    var id = UUID()
    var nx: Float, nz: Float, offset: Float
    var a0: Float, a1: Float, y0: Float, y1: Float
    var isMirror: Bool
    /// Що людина позначила на плані. nil у старих записах: дзеркало або прохід.
    var kind: Kind?

    enum Kind: String, Codable {
        case mirror, door, window
        /// Застосунок помилився, на плані цього місця не показувати.
        case nothing
    }

    var width: Float { a1 - a0 }
    var height: Float { y1 - y0 }

    func distance(_ p: SIMD3<Float>) -> Float { p.x * nx + p.z * nz - offset }
    func along(_ p: SIMD3<Float>) -> Float { p.z * nx - p.x * nz }
    func point(_ along: Float, _ y: Float) -> SIMD3<Float> {
        SIMD3(nx * offset - nz * along, y, nz * offset + nx * along)
    }
    /// Кути за годинниковою стрілкою, починаючи з (a0, y1).
    var corners: [SIMD3<Float>] { [point(a0, y1), point(a1, y1), point(a1, y0), point(a0, y0)] }

    /// Де промінь перетинає площину: (уздовж стіни, висота).
    func crossing(from eye: SIMD3<Float>, to p: SIMD3<Float>) -> SIMD2<Float>? {
        let d0 = distance(eye), d1 = distance(p)
        guard d0 > 0, d1 < 0 else { return nil }
        let q = eye + (p - eye) * (d0 / (d0 - d1))
        return SIMD2(along(q), q.y)
    }

    func contains(_ q: SIMD2<Float>, margin: Float) -> Bool {
        q.x > a0 - margin && q.x < a1 + margin && q.y > y0 - margin && q.y < y1 + margin
    }

    /// Чи видно точку саме крізь цю рамку.
    func isSeenThrough(_ p: SIMD3<Float>, from eye: SIMD3<Float>) -> Bool {
        guard distance(p) < -0.08, let q = crossing(from: eye, to: p) else { return false }
        return contains(q, margin: 0.08)
    }

    func moved(by t: Placement) -> Opening {
        let p = t.apply(point(a0, 0)), q = t.apply(point(a1, 0))
        var out = self
        let dx = q.x - p.x, dz = q.z - p.z, l = max(1e-6, (dx * dx + dz * dz).squareRoot())
        // Напрямок уздовж стіни (−nz, nx) = (dx, dz) / l.
        out.nz = -dx / l; out.nx = dz / l
        out.offset = out.nx * p.x + out.nz * p.z
        out.a0 = out.along(p); out.a1 = out.along(q)
        out.y0 += t.m[13]; out.y1 += t.m[13]
        return out
    }

    /// Поверхня дзеркала для сітки, клітинками 10 см.
    func surface() -> Mesh {
        var m = Mesh()
        let nu = max(1, Int((width / 0.1).rounded())), nv = max(1, Int((height / 0.1).rounded()))
        for j in 0...nv {
            for i in 0...nu {
                m.positions.append(point(
                    a0 + width * Float(i) / Float(nu), y0 + height * Float(j) / Float(nv)))
            }
        }
        for j in 0..<nv {
            for i in 0..<nu {
                let a = UInt32(j * (nu + 1) + i), b = a + UInt32(nu) + 1
                m.indices += [a, b, a + 1, a + 1, b, b + 1]
                m.faceClasses += [Mesh.mirrorClass, Mesh.mirrorClass]
            }
        }
        return m
    }
}

/// Звідки лідар бачив кожну клітинку 10 см. Потрібно, щоб відрізнити відображення від справжньої кімнати.
struct Sights {
    private(set) var eyes: [SIMD3<Int32>: SIMD3<Float>] = [:]

    static func cell(_ p: SIMD3<Float>) -> SIMD3<Int32> {
        let q = p / 0.1
        return SIMD3(Int32(q.x.rounded(.down)), Int32(q.y.rounded(.down)), Int32(q.z.rounded(.down)))
    }

    mutating func add(_ p: SIMD3<Float>, from eye: SIMD3<Float>) {
        let c = Self.cell(p)
        if eyes[c] == nil { eyes[c] = eye }
    }

    func eye(for p: SIMD3<Float>) -> SIMD3<Float>? {
        let c = Self.cell(p)
        if let e = eyes[c] { return e }
        for dx in Int32(-1)...1 { for dy in Int32(-1)...1 { for dz in Int32(-1)...1 {
            if let e = eyes[SIMD3(c.x + dx, c.y + dy, c.z + dz)] { return e }
        } } }
        return nil
    }
}

/// Форма кімнати і те, наскільки вона знята. Рахується із сітки.
struct RoomShape {
    var angle: Float = 0
    /// Кути кімнати в її осях, за годинниковою стрілкою, якщо z дивиться вниз.
    var outline: [SIMD2<Float>] = []
    /// Прямокутник довкола контуру.
    var box: RoomBox?
    /// Двері й вікна, які застосунок знайшов сам.
    var found: [Opening] = []
    var floor: Float = 0
    /// Немає, поки не знято стелю.
    var height: Float?
    var walls: [WallState] = []
    var coverage: Float = 0
    /// Центри незнятих клітинок стін у світі разом із номером стіни.
    var gaps: [(point: SIMD3<Float>, wall: Int)] = []
    /// Клітинки 10 см, де є вертикальні поверхні: x, z у світі.
    var plan: [SIMD2<Int16>] = []

    static let cell: Float = 0.2

    func local(_ p: SIMD3<Float>) -> SIMD2<Float> {
        SIMD2(p.x * cos(angle) + p.z * sin(angle), p.z * cos(angle) - p.x * sin(angle))
    }
    func world(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> {
        SIMD3(x * cos(angle) - z * sin(angle), y, x * sin(angle) + z * cos(angle))
    }

    /// Уся стіна як рамка, нормаль усередину.
    func wall(_ i: Int) -> Opening? {
        guard outline.indices.contains(i) else { return nil }
        let a = outline[i], b = outline[(i + 1) % outline.count]
        let d = b - a, l = (d.x * d.x + d.y * d.y).squareRoot()
        guard l > 1e-4 else { return nil }
        let n = SIMD2(-d.y / l, d.x / l), c = cos(angle), s = sin(angle)
        var out = Opening(
            nx: n.x * c - n.y * s, nz: n.x * s + n.y * c, offset: n.x * a.x + n.y * a.y, a0: 0, a1: 0,
            y0: floor, y1: floor + (height ?? 2.4), isMirror: false)
        let ends = [out.along(world(a.x, 0, a.y)), out.along(world(b.x, 0, b.y))]
        out.a0 = min(ends[0], ends[1]); out.a1 = max(ends[0], ends[1])
        return out
    }

    func contains(_ q: SIMD2<Float>) -> Bool {
        var inside = false
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            if (a.y > q.y) != (b.y > q.y), q.x < a.x + (q.y - a.y) / (b.y - a.y) * (b.x - a.x) { inside.toggle() }
        }
        return inside
    }

    /// - eyes: де стояла людина (x, z). Кімната довкола цих точок.
    static func find(in mesh: Mesh, eyes: [SIMD2<Float>]) -> RoomShape {
        let center = eyes.isEmpty ? nil : eyes.reduce(SIMD2<Float>.zero, +) / Float(eyes.count)
        var out = RoomShape()
        let n = mesh.triangleCount
        guard n > 0 else { return out }
        let faces = (0..<n).map(mesh.face)

        // Напрямок стін: кути з періодом 90° складаємо як вектори.
        var re: Float = 0, im: Float = 0
        var floors: [Int: (Float, Float)] = [:], ceilings: [Int: (Float, Float)] = [:]
        var cells = Set<SIMD2<Int16>>()
        for (i, f) in faces.enumerated() where f.area > 0 {
            if abs(f.normal.y) < 0.2 {
                let t = 4 * atan2(f.normal.z, f.normal.x)
                re += f.area * cos(t); im += f.area * sin(t)
                let limit: Float = 3000
                if abs(f.center.x) < limit, abs(f.center.z) < limit {
                    cells.insert(SIMD2(
                        Int16((f.center.x / 0.1).rounded(.down)), Int16((f.center.z / 0.1).rounded(.down))))
                }
            }
            let key = Int((f.center.y / 0.05).rounded())
            if mesh.faceClasses[i] == 2 || f.normal.y > 0.9 {
                // Стіл теж горизонтальний, тож класові «підлога» довіряємо більше.
                let w = f.area * (mesh.faceClasses[i] == 2 ? 4 : 1)
                let old = floors[key] ?? (0, 0)
                floors[key] = (old.0 + w, old.1 + w * f.center.y)
            } else if mesh.faceClasses[i] == 3 || f.normal.y < -0.9 {
                let old = ceilings[key] ?? (0, 0)
                ceilings[key] = (old.0 + f.area, old.1 + f.area * f.center.y)
            }
        }
        out.plan = Array(cells)
        out.angle = atan2(im, re) / 4
        let lowest = mesh.positions.map(\.y).min() ?? 0
        if let best = floors.values.max(by: { $0.0 < $1.0 }) { out.floor = best.1 / best.0 } else { out.floor = lowest }
        if let best = ceilings.values.max(by: { $0.0 < $1.0 }), best.0 > 0.5 {
            let h = best.1 / best.0 - out.floor
            if h > 1.8 { out.height = h }
        }

        let mid = center.map { out.local(SIMD3($0.x, 0, $0.y)) }
        func side(_ axis: Int, _ sign: Float) -> Float? {
            var bins: [Int: Float] = [:]
            var hits: [(at: Float, area: Float, cell: SIMD2<Int32>)] = []
            let ax = axis == 0 ? SIMD2(cos(out.angle), sin(out.angle)) : SIMD2(-sin(out.angle), cos(out.angle))
            for f in faces where (f.normal.x * ax.x + f.normal.z * ax.y) * sign > 0.95 {
                let o = f.center.x * ax.x + f.center.z * ax.y
                if let mid, (mid[axis] - o) * sign < 0.2 { continue }
                let along = f.center.z * ax.x - f.center.x * ax.y
                let cell = SIMD2(Int32((along / 0.2).rounded(.down)), Int32((f.center.y / 0.2).rounded(.down)))
                hits.append((o, f.area, cell))
                bins[Int((o / 0.04).rounded()), default: 0] += f.area
            }
            // Площини-кандидати: місцеві максимуми площі.
            let sums = bins.keys.map { k in (k: k, area: (bins[k - 1] ?? 0) + bins[k]! + (bins[k + 1] ?? 0)) }
            guard let most = sums.map(\.area).max(), most > 1 else { return nil }
            let areaAt = Dictionary(uniqueKeysWithValues: sums.map { ($0.k, $0.area) })
            var peaks = sums.filter { p in
                p.area > max(1, most * 0.25)
                    && (-2...2).allSatisfy { $0 == 0 || (areaAt[p.k + $0] ?? 0) <= p.area }
            }
            // Від найближчої до людини: стіна з нормаллю +axis ближча, коли її координата більша.
            peaks.sort { Float($0.k) * sign > Float($1.k) * sign }
            func near(_ k: Int) -> [(at: Float, area: Float, cell: SIMD2<Int32>)] {
                hits.filter { abs($0.at - Float(k) * 0.04) < 0.06 }
            }
            guard var chosen = peaks.firstIndex(where: { $0.area == most }) else { return nil }
            // Якщо велика площина просвічує там, де ближча стіна суцільна, то це сусідня кімната
            // або відображення. Шафа перед стіною такого збігу не дає, бо затуляє стіну собою.
            let far = Set(near(peaks[chosen].k).map(\.cell))
            for i in 0..<chosen {
                let shared = far.intersection(near(peaks[i].k).map(\.cell)).count
                if Float(shared) > Float(far.count) * 0.3 { chosen = i; break }
            }
            let wall = near(peaks[chosen].k)
            return wall.reduce(0) { $0 + $1.at * $1.area } / wall.reduce(0) { $0 + $1.area }
        }
        let flat = zip(faces, mesh.faceClasses).map { f, kind -> Outline.Face in
            let p = out.local(f.center), n = out.local(f.normal)
            return .init(
                x: p.x, y: f.center.y - out.floor, z: p.y, nx: n.x, ny: f.normal.y, nz: n.y, area: f.area, kind: kind)
        }
        if let h = out.height,
            let outline = Outline(faces: flat, height: h, eyes: eyes.map { out.local(SIMD3($0.x, 0, $0.y)) }) {
            out.outline = outline.points
        } else if let x0 = side(0, 1), let x1 = side(0, -1), let z0 = side(1, 1), let z1 = side(1, -1),
            x1 - x0 > 0.8, z1 - z0 > 0.8 {
            // Стелі ще немає: найближчі великі площини з чотирьох боків.
            out.outline = [SIMD2(x0, z0), SIMD2(x1, z0), SIMD2(x1, z1), SIMD2(x0, z1)]
        }
        guard !out.outline.isEmpty else {
            out.measureSectors(faces, center: center)
            return out
        }
        out.box = RoomBox(
            x0: out.outline.map(\.x).min()!, x1: out.outline.map(\.x).max()!,
            z0: out.outline.map(\.y).min()!, z1: out.outline.map(\.y).max()!)
        out.measure(flat)
        out.found = Outline.gaps(out.outline, flat, height: out.height ?? 2.4).compactMap { gap in
            guard var o = out.wall(gap.edge) else { return nil }
            // Уздовж краю міряли від меншої координати, а в рамки вісь може йти навпаки.
            let a = out.outline[gap.edge], b = out.outline[(gap.edge + 1) % out.outline.count]
            let low = SIMD2(min(a.x, b.x), min(a.y, b.y)), along = abs(a.x - b.x) > abs(a.y - b.y) ? SIMD2<Float>(1, 0) : SIMD2(0, 1)
            let ends = [gap.from, gap.to].map { t -> Float in
                let p = low + along * t
                return o.along(out.world(p.x, 0, p.y))
            }
            o.a0 = min(ends[0], ends[1]); o.a1 = max(ends[0], ends[1])
            o.y0 = out.floor + gap.y0; o.y1 = out.floor + gap.y1
            o.kind = gap.isWindow ? .window : .door
            return o
        }
        return out
    }

    /// Ділить стіни й підлогу на клітинки 20 см і дивиться, де немає жодного полігона.
    private mutating func measure(_ faces: [Outline.Face]) {
        guard let b = box else { return }
        let step = Self.cell, rows = max(1, Int(min(height ?? 2.4, 2.6) / step)), count = outline.count
        let edges = (0..<count).map { i -> (a: SIMD2<Float>, d: SIMD2<Float>, length: Float, columns: Int) in
            let a = outline[i], v = outline[(i + 1) % count] - a, l = max(1e-4, (v.x * v.x + v.y * v.y).squareRoot())
            return (a, v / l, l, max(1, Int((l / step).rounded())))
        }
        var seen = edges.map { [Bool](repeating: false, count: $0.columns * rows) }
        let fw = max(1, Int((b.width / step).rounded())), fd = max(1, Int((b.depth / step).rounded()))
        var ground = [Bool](repeating: false, count: fw * fd)
        let inner = (0..<(fw * fd)).map { k in
            contains(SIMD2(b.x0 + (Float(k % fw) + 0.5) / Float(fw) * b.width, b.z0 + (Float(k / fw) + 0.5) / Float(fd) * b.depth))
        }

        for f in faces where f.area > 0 {
            let i = Int(((f.x - b.x0) / b.width * Float(fw)).rounded(.down))
            let j = Int(((f.z - b.z0) / b.depth * Float(fd)).rounded(.down))
            if i >= 0, j >= 0, i < fw, j < fd { ground[j * fw + i] = true }
            let row = Int((f.y / step).rounded(.down))
            guard abs(f.ny) < 0.8, row >= 0, row < rows else { continue }
            for (w, e) in edges.enumerated() {
                let q = SIMD2(f.x, f.z) - e.a, along = q.x * e.d.x + q.y * e.d.y, inward = q.y * e.d.x - q.x * e.d.y
                guard along > -0.1, along < e.length + 0.1, inward > -0.2, inward < 1 else { continue }
                seen[w][row * e.columns + max(0, min(e.columns - 1, Int(along / e.length * Float(e.columns))))] = true
            }
        }

        var done = 0, all = 0
        for k in ground.indices where inner[k] { all += 1; if ground[k] { done += 1 } }
        walls = []
        gaps = []
        for (w, e) in edges.enumerated() {
            let hit = seen[w].filter { $0 }.count
            done += hit; all += seen[w].count
            walls.append(WallState(share: Float(hit) / Float(seen[w].count)))
            for (i, ok) in seen[w].enumerated() where !ok {
                let p = e.a + e.d * ((Float(i % e.columns) + 0.5) / Float(e.columns) * e.length)
                gaps.append((world(p.x, floor + (Float(i / e.columns) + 0.5) * step, p.y), w))
            }
        }
        coverage = all > 0 ? Float(done) / Float(all) : 0
    }

    /// Для кімнати складної форми: у скількох із 36 напрямків довкола людини видно стіну.
    private mutating func measureSectors(
        _ faces: [(center: SIMD3<Float>, normal: SIMD3<Float>, area: Float)], center: SIMD2<Float>?
    ) {
        guard let center else { return }
        var sum = [Float](repeating: 0, count: 36)
        for f in faces where abs(f.normal.y) < 0.3 {
            let a = atan2(f.center.z - center.y, f.center.x - center.x) + .pi
            sum[min(35, Int(a / (2 * .pi) * 36))] += f.area
        }
        coverage = Float(sum.filter { $0 > 0.15 }.count) / 36
    }

    /// Місця, крізь які видно щось за стіною: можливі дзеркала або проходи.
    func suspects(in mesh: Mesh, sights: Sights, known: [Opening]) -> [Opening] {
        var out: [Opening] = []
        for w in outline.indices {
            guard let wall = wall(w), wall.width > 0.3 else { continue }
            var cells: [SIMD2<Int32>: Float] = [:]
            for f in 0..<mesh.triangleCount {
                let (c, _, area) = mesh.face(f)
                guard wall.distance(c) < -0.3, let eye = sights.eye(for: c),
                    let q = wall.crossing(from: eye, to: c), wall.contains(q, margin: 0) else { continue }
                if known.contains(where: { abs($0.nx * wall.nx + $0.nz * wall.nz) > 0.95
                    && abs($0.offset - wall.offset) < 0.3 && $0.contains(q, margin: 0.2) }) { continue }
                cells[SIMD2(Int32((q.x / 0.1).rounded(.down)), Int32((q.y / 0.1).rounded(.down))), default: 0] += area
            }
            // Сусідні клітинки складаємо в плями, кожна пляма стає рамкою.
            while let start = cells.keys.first {
                var queue = [start], area = cells.removeValue(forKey: start) ?? 0
                var lo = start, hi = start, count = 1
                while let c = queue.popLast() {
                    for dx in Int32(-2)...2 { for dy in Int32(-2)...2 {
                        let n = SIMD2(c.x + dx, c.y + dy)
                        guard let a = cells.removeValue(forKey: n) else { continue }
                        area += a; count += 1; queue.append(n)
                        lo = SIMD2(min(lo.x, n.x), min(lo.y, n.y)); hi = SIMD2(max(hi.x, n.x), max(hi.y, n.y))
                    } }
                }
                guard area > 0.4, count >= 4 else { continue }
                var o = wall
                o.id = UUID()
                o.a0 = max(wall.a0, Float(lo.x) * 0.1); o.a1 = min(wall.a1, Float(hi.x + 1) * 0.1)
                o.y0 = max(wall.y0, Float(lo.y) * 0.1); o.y1 = min(wall.y1, Float(hi.y + 1) * 0.1)
                if o.width >= 0.2, o.height >= 0.2 { out.append(o) }
            }
        }
        return out.sorted { $0.width * $0.height > $1.width * $1.height }
    }
}

extension Mesh {
    /// Клас, якого немає в ARKit: дзеркало, позначене людиною.
    static let mirrorClass: UInt8 = 8

    /// Прибирає побачене крізь дзеркала і ставить на їхнє місце рівну поверхню.
    func withMirrors(_ openings: [Opening], sights: Sights, eyes: [SIMD3<Float>]) -> Mesh {
        let mirrors = openings.filter(\.isMirror)
        guard !mirrors.isEmpty else { return self }
        var out = filtered { f in
            if faceClasses[f] == Mesh.mirrorClass { return false }
            let c = face(f).center
            guard mirrors.contains(where: { $0.distance(c) < -0.08 }) else { return true }
            if let eye = sights.eye(for: c) { return !mirrors.contains { $0.isSeenThrough(c, from: eye) } }
            return !mirrors.contains { m in eyes.contains { m.isSeenThrough(c, from: $0) } }
        }
        for m in mirrors { out.append(m.surface()) }
        return out
    }
}
