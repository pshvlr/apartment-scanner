import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { failures += 1 }
}

// Рівна підлога 2 x 2 м із кроком 2 см.
var floor = Mesh()
let n = 101
for z in 0..<n { for x in 0..<n { floor.positions.append(SIMD3(Float(x) * 0.02, 0.01, Float(z) * 0.02)) } }
for z in 0..<(n - 1) {
    for x in 0..<(n - 1) {
        let i = UInt32(z * n + x), w = UInt32(n)
        floor.indices += [i, i + w, i + 1, i + 1, i + w, i + w + 1]
        floor.faceClasses += [2, 2]
    }
}

func area(_ m: Mesh) -> Float {
    var sum: Float = 0
    for f in 0..<m.triangleCount {
        let a = m.positions[Int(m.indices[f * 3])]
        let u = m.positions[Int(m.indices[f * 3 + 1])] - a
        let v = m.positions[Int(m.indices[f * 3 + 2])] - a
        sum += abs(u.x * v.z - u.z * v.x) / 2
    }
    return sum
}

let low = floor.simplified(grid: Quality.low.gridSize)
check(floor.simplified(grid: 0).triangleCount == floor.triangleCount, "висока якість не змінює сітку")
check(low.triangleCount < floor.triangleCount / 8, "низька якість сильно зменшує кількість полігонів")
check(abs(area(low) - 4) < 0.3, "площа підлоги майже не змінилась: \(area(low))")
check(low.faceClasses.count == low.triangleCount, "клас є в кожного полігона")
check(low.indices.allSatisfy { Int($0) < low.positions.count }, "індекси не виходять за межі")
check(low.positions.allSatisfy { abs($0.y - 0.01) < 0.0001 }, "підлога лишилась рівною")

let glb = try GLB.encode(low)
func word(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(glb[at + $1]) << (8 * $1) } }
check(word(0) == 0x4654_6C67 && word(4) == 2 && word(8) == glb.count, "заголовок GLB правильний")
let json = try JSONSerialization.jsonObject(with: glb[20..<(20 + word(12))]) as! [String: Any]
check((json["materials"] as! [[String: Any]])[0]["name"] as? String == "floor", "клас записано в матеріал")
check((try? GLB.encode(Mesh())) == nil, "порожня сітка дає помилку")

// MARK: Кімната 4 x 3 x 2,5 м, повернута на 20°, із вікном-діркою та відображенням за стіною x1.

let turn: Float = 20 * .pi / 180
func spin(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> {
    SIMD3(x * cos(turn) - z * sin(turn), y, x * sin(turn) + z * cos(turn))
}
/// Прямокутник o + u·i + v·j із кроком 5 см. Нормаль дивиться туди, куди u × v.
func plate(
    _ o: SIMD3<Float>, _ u: SIMD3<Float>, _ v: SIMD3<Float>, _ lu: Float, _ lv: Float, _ kind: UInt8,
    hole: (Float, Float) -> Bool = { _, _ in false }
) -> Mesh {
    var m = Mesh()
    let nu = Int((lu / 0.05).rounded()), nv = Int((lv / 0.05).rounded())
    for j in 0...nv { for i in 0...nu {
        let p = o + u * (Float(i) * 0.05) + v * (Float(j) * 0.05)
        m.positions.append(spin(p.x, p.y, p.z))
    } }
    for j in 0..<nv { for i in 0..<nu where !hole((Float(i) + 0.5) * 0.05, (Float(j) + 0.5) * 0.05) {
        let a = UInt32(j * (nu + 1) + i), b = a + UInt32(nu) + 1
        m.indices += [a, a + 1, b, a + 1, b + 1, b]
        m.faceClasses += [kind, kind]
    } }
    return m
}
let ex = SIMD3<Float>(1, 0, 0), ey = SIMD3<Float>(0, 1, 0), ez = SIMD3<Float>(0, 0, 1)
func room(skipBack: Bool = false, mirrorHole: Bool = false) -> Mesh {
    var m = plate(.zero, ez, ex, 3, 4, 2)
    m.append(plate(SIMD3(0, 2.5, 0), ex, ez, 4, 3, 3))
    m.append(plate(.zero, ey, ez, 2.5, 3, 1))                       // x = 0, нормаль +x
    m.append(plate(SIMD3(4, 0, 0), ez, ey, 3, 2.5, 1) { z, y in      // x = 4, нормаль −x
        mirrorHole && z > 1 && z < 1.5 && y > 1 && y < 1.8
    })
    m.append(plate(.zero, ex, ey, 4, 2.5, 1))                       // z = 0, нормаль +z
    if !skipBack { m.append(plate(SIMD3(0, 0, 3), ey, ex, 2.5, 4, 1)) }  // z = 3, нормаль −z
    return m
}
let centre = spin(2, 0, 1.5), mid = SIMD2(centre.x, centre.z)

let whole = RoomShape.find(in: room(), eyes: [mid])
let dims = [whole.box?.width ?? 0, whole.box?.depth ?? 0].sorted()
check(abs(dims[0] - 3) < 0.02 && abs(dims[1] - 4) < 0.02, "розміри кімнати: \(dims)")
check(abs((whole.height ?? 0) - 2.5) < 0.02 && abs(whole.floor) < 0.02, "висота стелі: \(whole.height ?? 0)")
check(whole.coverage > 0.99 && whole.gaps.isEmpty, "повна кімната знята на 100%: \(whole.coverage)")
check(whole.outline.count == 4 && FlatPlan.signedArea(whole.outline) > 0, "чотири кути за годинниковою стрілкою")
for i in 0..<4 {
    let w = whole.wall(i)!
    check(w.distance(centre) > 1.4 && w.width > 2.9 && w.width < 4.1, "стіна \(i) дивиться всередину")
}

// Однієї стіни немає, лише її край 1,5 м.
var partial = room(skipBack: true)
partial.append(plate(SIMD3(0, 0, 3), ey, ex, 2.5, 1.5, 1))
let bad = RoomShape.find(in: partial, eyes: [mid])
check(bad.walls.filter(\.isMissing).count == 1, "помічено одну незняту стіну: \(bad.walls.map(\.share))")
check(bad.coverage < 0.95 && bad.gaps.count > 100, "незняті клітинки позначено: \(bad.gaps.count)")
check(bad.found.allSatisfy { $0.kind != .door }, "незнята стіна не стає дверима")
let gapsRight = bad.gaps.allSatisfy { let q = $0.point; return abs(-q.x * sin(turn) + q.z * cos(turn) - 3) < 0.05 }
check(gapsRight, "позначки лежать на незнятій стіні")

// Мале дзеркало 50 x 80 см і двері на тій самій стіні: за обома є «кімната».
let eye = spin(1.5, 1.4, 1.2)
var ghostly = room(mirrorHole: true)
let ghostWall = plate(SIMD3(6, 0, -1), ez, ey, 5, 2.5, 1)
ghostly.append(ghostWall)
var sights = Sights()
let mirrorTrue = (a0: Float(1), a1: Float(1.5), y0: Float(1), y1: Float(1.8))
var ghosts = 0, others = 0
// Крізь дзеркало видно лише частину стіни-привида. Решту «бачимо» крізь двері з іншого місця.
let eyeAtDoor = spin(3.5, 1.4, 2.6)
for f in 0..<ghostWall.triangleCount {
    let c = ghostWall.face(f).center
    let x = c.x * cos(turn) + c.z * sin(turn), z = c.z * cos(turn) - c.x * sin(turn)
    let t = (4 - Float(1.5)) / (x - 1.5)
    let z4 = 1.2 + (z - 1.2) * t, y4 = 1.4 + (c.y - 1.4) * t
    if z4 > mirrorTrue.a0, z4 < mirrorTrue.a1, y4 > mirrorTrue.y0, y4 < mirrorTrue.y1 {
        sights.add(c, from: eye); ghosts += 1
    } else if z > 2.4 {
        sights.add(c, from: eyeAtDoor); others += 1
    }
}
let shape = RoomShape.find(in: ghostly, eyes: [mid])
let found = shape.suspects(in: ghostly, sights: sights, known: [])
let small = found.first { abs($0.width - 0.5) < 0.25 && abs($0.height - 0.8) < 0.25 }
check(found.count >= 1 && small != nil, "застосунок сам знайшов мале дзеркало: \(found.map { [$0.width, $0.height] })")
if var m = small {
    m.isMirror = true
    let clean = ghostly.withMirrors([m], sights: sights, eyes: [eye])
    var left = 0, wall = 0
    for f in 0..<clean.triangleCount {
        let c = clean.face(f).center
        let x = c.x * cos(turn) + c.z * sin(turn)
        if x > 5.9 { left += 1 }
        if abs(x - 4) < 0.02, clean.faceClasses[f] == 1 { wall += 1 }
    }
    let before = (0..<ghostly.triangleCount).filter {
        let c = ghostly.face($0).center
        return abs(c.x * cos(turn) + c.z * sin(turn) - 4) < 0.02 && ghostly.faceClasses[$0] == 1
    }.count
    check(ghosts > 50 && left < ghostWall.triangleCount - ghosts / 2, "відображення прибрано: було \(ghosts)")
    check(left >= others, "видиме крізь двері лишилось: \(left) з \(others)")
    check(wall == before, "стіна довкола дзеркала ціла")
    check(clean.faceClasses.contains(Mesh.mirrorClass), "дзеркало стало окремим предметом")
    check(shape.suspects(in: clean, sights: sights, known: [m]).allSatisfy { abs($0.a0 - m.a0) > 0.2 }, "про те саме дзеркало вдруге не питає")
    let there = Placement(m: [0, 0, -1, 0, 0, 1, 0, 0, 1, 0, 0, 0, 2, 0.1, -1, 1])
    let shifted = m.moved(by: there)
    let same = zip(m.corners, shifted.corners).allSatisfy { a, b in
        let d = there.apply(a) - b
        return abs(d.x) + abs(d.y) + abs(d.z) < 0.001
    }
    check(same, "рамка рухається разом із кімнатою")
}

// Накладання зйомок і файл сітки.
let one = room()
let again = one.merged(over: one)
check(again.triangleCount == one.triangleCount, "повторна зйомка не подвоює полігони")
let healed = partial.merged(over: room())
check(RoomShape.find(in: healed, eyes: [mid]).walls.allSatisfy { !$0.isMissing }, "дозняте доповнює старе")
let copy = try Mesh(encoded: one.encoded())
check(copy.positions == one.positions && copy.indices == one.indices && copy.faceClasses == one.faceClasses, "сітка читається з файлу без змін")
check((try? Mesh(encoded: one.encoded().dropLast(3))) == nil, "обрізаний файл дає помилку")

let there = Placement(m: [0, 0, -1, 0, 0, 1, 0, 0, 1, 0, 0, 0, 2, 0.1, -1, 1])
let back = (there.inverse * there).m
check(zip(back, Placement.identity.m).allSatisfy { abs($0 - $1) < 1e-5 }, "обернений рух")
var moved = Room(id: "a", name: "Кухня", space: 0, quality: .low, updatedAt: Date())
moved.take(whole)
moved.placement = there
let cornersBefore = moved.corners
moved.settle()
let sameCorners = cornersBefore.allSatisfy { a in moved.corners.contains { abs($0.x - a.x) + abs($0.y - a.y) < 0.002 } }
check(sameCorners && moved.placement.isIdentity, "зсув кімнати не псує її кути")
let decoded = try JSONDecoder().decode(Room.self, from: JSONEncoder().encode(moved))
check(decoded == moved, "кімната зберігається і читається")

// MARK: Г-подібна кімната 5,6 × 4 м без кута 1,6 × 1,4 м, із дверима, вікном і сусідньою кімнатою за дверима.

func lRoom() -> Mesh {
    var m = plate(.zero, ez, ex, 4, 5.6, 2) { z, x in x > 4 && z < 1.4 }
    m.append(plate(SIMD3(0, 2.5, 0), ex, ez, 5.6, 4, 3) { x, z in x > 4 && z < 1.4 })
    m.append(plate(.zero, ey, ez, 2.5, 4, 1))
    m.append(plate(.zero, ex, ey, 4, 2.5, 1) { x, y in x > 1 && x < 2.8 && y > 0.9 && y < 2.1 })
    m.append(plate(SIMD3(1, 0.9, -0.1), ex, ey, 1.8, 1.2, 6))            // скло в отворі
    m.append(plate(SIMD3(4, 0, 0), ez, ey, 1.4, 2.5, 1))
    m.append(plate(SIMD3(4, 0, 1.4), ex, ey, 1.6, 2.5, 1))
    m.append(plate(SIMD3(5.6, 0, 1.4), ez, ey, 2.6, 2.5, 1))
    m.append(plate(SIMD3(0, 0, 4), ey, ex, 2.5, 5.6, 1) { y, x in x > 4.4 && x < 5.3 && y < 2.05 })
    // Сусідня кімната крізь двері: підлога, стеля й дальня стіна.
    m.append(plate(SIMD3(4, 0, 4), ez, ex, 2, 1.6, 2))
    m.append(plate(SIMD3(4, 2.5, 4.1), ex, ez, 1.6, 1.9, 3))
    m.append(plate(SIMD3(4, 0, 6), ey, ex, 2.5, 1.6, 1))
    return m
}
let stood = [spin(2, 0, 2), spin(4.8, 0, 2.6)].map { SIMD2($0.x, $0.z) }
let bent = RoomShape.find(in: lRoom(), eyes: stood)
let sizes = bent.outline.indices.map { FlatPlan.long(bent.outline[($0 + 1) % bent.outline.count] - bent.outline[$0]) }.sorted()
check(bent.outline.count == 6 && zip(sizes, [1.4, 1.6, 2.6, 4, 4, 5.6] as [Float]).allSatisfy { abs($0 - $1) < 0.03 }, "Г-подібна кімната має шість стін: \(sizes)")
check(abs(FlatPlan.signedArea(bent.outline) - 20.16) < 0.3, "площа Г-подібної кімнати: \(FlatPlan.signedArea(bent.outline))")
let doors = bent.found.filter { $0.kind == .door }, windows = bent.found.filter { $0.kind == .window }
check(doors.count == 1 && abs(doors[0].width - 0.9) < 0.12, "знайдено одні двері: \(doors.map(\.width))")
check(windows.count == 1 && abs(windows[0].width - 1.8) < 0.12, "знайдено одне вікно: \(windows.map(\.width))")
if let d = doors.first {
    let c = d.point((d.a0 + d.a1) / 2, 0), want = spin(4.85, 0, 4)
    check(abs(c.x - want.x) + abs(c.z - want.z) < 0.15, "двері на своєму місці")
}

var living = Room(id: "l", name: "Вітальня", space: 0, quality: .low, updatedAt: Date())
living.take(bent)
let plan = FlatPlan([living])
check(plan.shapes.first?.marks.count == 2 && abs(plan.area - 20.16) < 0.3, "план: кімната, двері й вікно")
let long = (0..<living.points.count).max { plan.shapes[0].length($0) < plan.shapes[0].length($1) }!
var measured = living
measured.setTape(long, length: 5.8)
let fixed = FlatPlan([measured])
check(abs(fixed.shapes[0].length(long) - 5.8) < 0.001 && measured.isTaped(long), "рулетка виправляє довжину стіни")
let square = zip(fixed.shapes[0].points.indices, fixed.shapes[0].points).allSatisfy { i, _ in
    let s = fixed.shapes[0], a = s.end(i) - s.points[i], b = s.end((i + 1) % 6) - s.points[(i + 1) % 6]
    return abs(a.x * b.x + a.y * b.y) < 0.02
}
check(square && fixed.shapes[0].marks.count == 2, "після рулетки кути прямі, двері на місці")
measured.placement = there
measured.settle()
check(abs(FlatPlan([measured]).shapes[0].length(long) - 5.8) < 0.01 && measured.found?.count == 2, "рулетка переживає зсув кімнати")
measured = living
measured.setTape(long, length: 5.8)
measured.setTape(long, length: nil)
check(!measured.isTaped(long) && abs(FlatPlan([measured]).shapes[0].length(long) - 5.6) < 0.03, "розмір зі скану можна повернути")

// Сусід праворуч: стіна має посунутися ліворуч, а не в нього.
var right = Room(id: "r", name: "Сусідня", space: 0, quality: .low, updatedAt: Date()), left = right
left.id = "a"
func square(_ x0: Float, _ x1: Float) -> [SIMD2<Float>] { [SIMD2(x0, 0), SIMD2(x1, 0), SIMD2(x1, 3), SIMD2(x0, 3)] }
left.outline = square(0, 4); left.box = RoomBox(x0: 0, x1: 4, z0: 0, z1: 3)
right.outline = square(4.1, 8); right.box = RoomBox(x0: 4.1, x1: 8, z0: 0, z1: 3)
let pushed = FlatPlan.taped(left, wall: 0, length: 4.5, among: [left, right])
check(abs(pushed.taped[0].x + 0.5) < 0.001 && abs(pushed.taped[1].x - 4) < 0.001, "стіна сунеться у вільний бік")
let pair = FlatPlan([left, right])
check(pair.hit(SIMD2(2, 0.1), within: 0.3) == .wall(room: "a", index: 0), "дотик обирає стіну")

// Дві кімнати, зняті з похибкою 1,5° і щілиною 4 см: на плані стіна спільна, а кути прямі.
do {
    func shot(_ id: String, _ x0: Float, _ x1: Float, tilt: Float, dx: Float) -> Room {
        var r = Room(id: id, name: id, space: 0, quality: .low, updatedAt: Date())
        r.outline = square(x0, x1); r.box = RoomBox(x0: x0, x1: x1, z0: 0, z1: 3); r.angle = tilt
        r.placement.m[12] = dx
        return r
    }
    func door(_ r: Room, _ wall: Int, _ from: Float, _ to: Float) -> Opening {
        var o = r.shape.wall(wall)!
        let whole = o
        o.a0 = whole.a0 + from; o.a1 = whole.a0 + to; o.kind = .door
        return o
    }
    var a = shot("a", 0, 4, tilt: 0.026, dx: 0), b = shot("b", 4.04, 7, tilt: 0, dx: 0)
    // Широкий прохід з одного боку і двоє дверей з іншого: справжні двері двоє.
    a.found = [door(a, 1, 0.3, 2.6)]
    b.found = [door(b, 3, 0.4, 1.2), door(b, 3, 1.7, 2.5)]
    let plan = FlatPlan([a, b]), p = plan.shapes[0].points, q = plan.shapes[1].points
    let isStraight = (p + q).indices.allSatisfy { k in
        let s = k < 4 ? p : q, d = s[(k + 1) % 4] - s[k % 4]
        return abs(d.x) < 0.001 || abs(d.y) < 0.001
    }
    check(isStraight, "сусідні кімнати стоять рівно")
    check(abs(q[0].x - p[1].x - 0.1) < 0.005 && plan.solid.count == 1, "стіна між кімнатами спільна: \(q[0].x - p[1].x)")
    check(plan.shapes.map(\.marks.count) == [0, 2], "двері між кімнатами не подвоюються: \(plan.shapes.map(\.marks.count))")
    a.setTape(0, length: 4.4)
    let longer = FlatPlan([a, b])
    check(abs(longer.shapes[1].points[0].x - longer.shapes[0].points[1].x - 0.1) < 0.01 && abs(longer.shapes[0].length(0) - 4.4) < 0.001,
        "сусід від'їжджає, коли кімната довша за рулеткою")
    b.angle = 0.5
    let slanted = FlatPlan([a, b]).shapes[1].points
    check(abs(slanted[1].y - slanted[0].y) > 0.5, "справді коса кімната лишається косою")
    b.angle = .pi / 2 - 0.01
    let turned = FlatPlan([a, b]).shapes[1].points
    check(abs(turned[1].x - turned[0].x) < 0.001 && turned[1].y > turned[0].y, "кімната, повернута на чверть, стоїть рівно")

    // Шафа до стелі в кутку.
    var c = shot("c", 0, 4, tilt: 0.1, dx: 0.3)
    c.outline = [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 2.4), SIMD2(3, 2.4), SIMD2(3, 3), SIMD2(0, 3)]
    c.walls = [1, 1, 1, 0.2, 1, 1].map { WallState(share: $0) }
    check(c.notch(atWall: 2) == SIMD2(3, 2.4) && c.notch(atWall: 3) == SIMD2(3, 2.4) && c.notch(atWall: 0) == nil, "виступ у кутку впізнається")
    c.fills = [SIMD2(3, 2.4)]
    check(c.points.count == 4 && abs(FlatPlan.signedArea(c.points) - 12) < 0.001, "без шафи кімната прямокутна")
    check((0..<4).allSatisfy { !c.isMissing($0) }, "стіна за шафою не вважається незнятою")
    let was = c.corners
    c.settle()
    check(c.outline?.count == 6 && zip(c.corners, was).allSatisfy { FlatPlan.long($0 - $1) < 0.002 }, "шафа переживає зсув кімнати")
    check(try JSONDecoder().decode(RoomEdits.self, from: CloudSync.encode(c.edits)).fills == c.fills, "шафа йде в хмару")
}

var edited = living
if let d = edited.planOpenings.first(where: { $0.kind == .door }) {
    var wide = d
    wide.a0 += 1.5; wide.a1 += 1.5
    edited.change(d, to: wide)
    check(edited.planOpenings.filter { $0.kind == .door }.count == 1, "посунуті двері не подвоюються")
    edited.change(wide, to: nil)
    check(edited.planOpenings.allSatisfy { $0.kind != .door }, "прибрані двері не повертаються")
}
check(edited.add(.window, toWall: long) != nil, "вікно додається на стіну")

// Запис версії 0.2 без нових полів.
var before = try JSONSerialization.jsonObject(with: JSONEncoder().encode(living)) as! [String: Any]
for key in ["outline", "found", "tapes", "fills"] { before[key] = nil }
let legacy = try JSONDecoder().decode(Room.self, from: JSONSerialization.data(withJSONObject: before))
check(legacy.outline == nil && legacy.points.count == 4 && legacy.corners.count == 4, "кімнати з версії 0.2 читаються")

// MARK: Хмара

final class FakeDrive: CloudDrive {
    var files: [String: (data: Data, tag: Int)] = [:], writes: [String] = [], count = 0
    var beforeWrite: ((FakeDrive) -> Void)?
    func list() -> [String: String] { files.mapValues { String($0.tag) } }
    func read(_ path: String) throws -> (data: Data, tag: String) { (files[path]!.data, String(files[path]!.tag)) }
    func put(_ path: String, _ data: Data) { count += 1; files[path] = (data, count) }
    func write(_ path: String, _ data: Data, replacing tag: String?) throws -> String {
        if let hook = beforeWrite { beforeWrite = nil; hook(self) }
        guard files[path].map({ String($0.tag) }) == tag else { throw CloudError.changed }
        put(path, data); writes.append(path)
        return String(count)
    }
    func edit<T: Codable>(_ path: String, _ change: (inout T) -> Void) {
        var v = try! JSONDecoder().decode(T.self, from: files[path]!.data)
        change(&v); put(path, try! CloudSync.encode(v))
    }
}
final class FakeFlat: LocalFlat {
    var rooms: [Room], settings = AppSettings()
    init(_ rooms: [Room]) { self.rooms = rooms }
    func mesh(of room: Room) -> Data { Data([1, 2, 3]) }
    func photo(_ file: String, of room: Room) -> Data { Data([9]) }
    var busy = false
    func apply(_ new: AppSettings) -> Bool { settings = new; return true }
    func apply(_ edits: RoomEdits, to room: Room) -> Bool {
        if busy { return false }
        for i in rooms.indices where rooms[i].id == room.id { rooms[i].edits = edits }
        return true
    }
}
let drive = FakeDrive()
var cloudRoom = living
cloudRoom.photos = [.init(file: "photos/a.jpg", width: 1, height: 1, fx: 1, fy: 1, cx: 0, cy: 0, transform: Placement.identity.m)]
let flat = FakeFlat([cloudRoom])
let editsPath = "rooms/l/edits.json"
var sync = CloudSync(drive: drive)
try sync.run(flat)
check(Set(drive.files.keys) == ["settings.json", "flat.json", editsPath, "rooms/l/room.json", "rooms/l/mesh.bin"], "у хмарі всі файли, але без фото")
drive.writes = []
try sync.run(flat)
check(drive.writes.isEmpty, "без змін нічого не надсилається")

// Claude міняє в хмарі назву й додає двері, а людина тим часом вписує рулетку.
let cloudDoor = Opening(nx: 1, nz: 0, offset: 0, a0: 1, a1: 1.8, y0: 0, y1: 2, isMirror: false, kind: .door)
drive.edit(editsPath) { (e: inout RoomEdits) in e.name = "Велика кімната"; e.openings.append(cloudDoor) }
flat.rooms[0].setTape(long, length: 5.7)
try sync.run(flat)
check(flat.rooms[0].name == "Велика кімната" && flat.rooms[0].openings.contains(cloudDoor), "правки з хмари дійшли до телефона")
let inCloud = try JSONDecoder().decode(RoomEdits.self, from: drive.files[editsPath]!.data)
check(inCloud == flat.rooms[0].edits && inCloud.tapes.first?.length == 5.7, "рулетка з телефона дійшла до хмари")

drive.edit(editsPath) { (e: inout RoomEdits) in e.openings.removeAll(); e.name = "З хмари" }
flat.rooms[0].name = "З телефона"
try sync.run(flat)
check(flat.rooms[0].openings.isEmpty && flat.rooms[0].name == "З телефона", "прибране не повертається, спірне лишається з телефона")

// Файл змінили саме під час запису.
flat.rooms[0].name = "Вітальня"
drive.beforeWrite = { d in d.edit(editsPath) { (e: inout RoomEdits) in e.openings.append(cloudDoor) } }
try sync.run(flat)
let raced = try JSONDecoder().decode(RoomEdits.self, from: drive.files[editsPath]!.data)
check(raced.name == "Вітальня" && raced.openings == [cloudDoor] && flat.rooms[0].openings == [cloudDoor], "одночасні правки не губляться")

// Нова зйомка: старі координати з хмари вже не годяться.
drive.edit(editsPath) { (e: inout RoomEdits) in e.openings.append(Opening(nx: 0, nz: 1, offset: 0, a0: 0, a1: 1, y0: 0, y1: 2, isMirror: false, kind: .door)) }
flat.rooms[0].updatedAt = Date(timeIntervalSinceReferenceDate: 5)
try sync.run(flat)
check(flat.rooms[0].openings == [cloudDoor], "правки до старого скану не псують новий")

let broken = Data("{ помилка".utf8)
drive.put(editsPath, broken)
flat.rooms[0].name = "Інша"
try sync.run(flat)
check(sync.damaged == [editsPath] && drive.files[editsPath]!.data == broken && flat.rooms[0].name == "Інша", "зіпсований файл не чіпає телефон і не затирається")

flat.settings.quality = .high
drive.edit("settings.json") { (s: inout AppSettings) in s.closest = 0.8; s.roomNames = ["Кабінет"] }
var photoSync = CloudSync(drive: drive, state: sync.state, sendsPhotos: true)
try photoSync.run(flat)
check(flat.settings.quality == .high && flat.settings.closest == 0.8 && flat.settings.roomNames == ["Кабінет"], "налаштування зводяться по одному")
check(drive.files["rooms/l/photos/a.jpg"] != nil, "фото йдуть лише з дозволу")
let odd = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"quality":"ultra","maxPhotos":99999,"closest":"x","roomNames":[" "]}"#.utf8))
check(odd.quality == .medium && odd.maxPhotos == 1000 && odd.closest == 0.6 && odd.roomNames.count == 8, "дивні налаштування не ламають застосунок")

// Людина саме щось змінювала, коли прийшла правка з хмари.
drive.put(editsPath, try CloudSync.encode(flat.rooms[0].edits))
try photoSync.run(flat)
drive.edit(editsPath) { (e: inout RoomEdits) in e.name = "Пізніше" }
flat.busy = true
try photoSync.run(flat)
let waited = flat.rooms[0].name
flat.busy = false
try photoSync.run(flat)
check(waited == "Інша" && flat.rooms[0].name == "Пізніше", "відкладена правка доходить наступного разу")

let key = "phone-test-key-phone-test-key-0000"
check(CloudLink("flatscanner://cloud?url=https%3A%2F%2Fa.example&key=\(key)")?.host == "a.example", "посилання на сховище читається")
check(["https://a.example", "flatscanner://cloud?url=http%3A%2F%2Fa.example&key=\(key)", "flatscanner://cloud?url=https%3A%2F%2Fa.example&key=x"]
    .allSatisfy { CloudLink($0) == nil }, "небезпечне посилання відхиляється")

// Справжнє сховище з теки cloud/, запущене поруч.
if let address = ProcessInfo.processInfo.environment["CLOUD_TEST"] {
    let real = HTTPDrive(CloudLink("flatscanner://cloud?url=\(address)&key=\(key)")!)
    let phoneFlat = FakeFlat([cloudRoom])
    var live = CloudSync(drive: real, sendsPhotos: true)
    var steps: [Int] = [], total = 0
    live.onProgress = { steps.append($0); total = $1 }
    try live.run(phoneFlat)
    check(steps == Array(0...total) && total == 6, "прогрес рахує кожен файл: \(steps) із \(total)")
    let files = try real.list()
    check(files.count == 6, "справжнє сховище прийняло всі файли: \(files.count)")
    let old = try real.read(editsPath)
    var edited = try JSONDecoder().decode(RoomEdits.self, from: old.data)
    edited.name = "Правка з комп'ютера"
    _ = try real.write(editsPath, CloudSync.encode(edited), replacing: old.tag)
    do {
        _ = try real.write(editsPath, old.data, replacing: old.tag)
        check(false, "сховище не дає затерти чужу правку")
    } catch CloudError.changed { check(true, "сховище не дає затерти чужу правку") }
    try live.run(phoneFlat)
    check(phoneFlat.rooms[0].name == "Правка з комп'ютера", "правка пройшла через справжнє сховище")
    try real.erase()
    check(try real.list().isEmpty, "сховище стирається")
    let stranger = HTTPDrive(CloudLink("flatscanner://cloud?url=\(address)&key=\(key)x")!)
    check((try? stranger.list()) == nil, "чужий ключ не підходить")
}

flat.rooms = []
try photoSync.run(flat)
check(drive.files["rooms/l/mesh.bin"] != nil, "видалене на телефоні лишається в хмарі")

// Підказки. Дивимося вздовж −Z: праворуч +X.
let ahead = SIMD2<Float>(0, -1)
check(Hint.direction(from: .zero, forward: ahead, to: SIMD2(3, 0)) == .turnRight, "праворуч")
check(Hint.direction(from: .zero, forward: ahead, to: SIMD2(-3, 0)) == .turnLeft, "ліворуч")
check(Hint.direction(from: .zero, forward: ahead, to: SIMD2(0, 3)) == .turnBack, "назад")
check(Hint.direction(from: .zero, forward: ahead, to: SIMD2(0, -3)) == .aimAtGap, "прямо")
var filter = HintFilter()
check(filter.update(.tooClose, at: 10) == nil && filter.update(.tooClose, at: 10.8) == .tooClose, "підказка з'являється не одразу")
check(filter.update(nil, at: 11) == .tooClose && filter.update(nil, at: 12.5) == nil, "підказка не блимає")

if CommandLine.arguments.count > 1 { try glb.write(to: URL(fileURLWithPath: CommandLine.arguments[1])) }
exit(failures == 0 ? 0 : 1)
