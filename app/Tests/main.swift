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

let whole = RoomShape.find(in: room(), around: mid)
let dims = [whole.box?.width ?? 0, whole.box?.depth ?? 0].sorted()
check(abs(dims[0] - 3) < 0.02 && abs(dims[1] - 4) < 0.02, "розміри кімнати: \(dims)")
check(abs((whole.height ?? 0) - 2.5) < 0.02 && abs(whole.floor) < 0.02, "висота стелі: \(whole.height ?? 0)")
check(whole.coverage > 0.99 && whole.gaps.isEmpty, "повна кімната знята на 100%: \(whole.coverage)")
for i in 0..<4 {
    let w = whole.wall(i)!
    check(w.distance(centre) > 1.4 && w.width > 2.9 && w.width < 4.1, "стіна \(i) дивиться всередину")
}

// Однієї стіни немає, лише її край 1,5 м.
var partial = room(skipBack: true)
partial.append(plate(SIMD3(0, 0, 3), ey, ex, 2.5, 1.5, 1))
let bad = RoomShape.find(in: partial, around: mid)
check(bad.walls.filter(\.isMissing).count == 1, "помічено одну незняту стіну: \(bad.walls.map(\.share))")
check(bad.coverage < 0.95 && bad.gaps.count > 100, "незняті клітинки позначено: \(bad.gaps.count)")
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
let shape = RoomShape.find(in: ghostly, around: mid)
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
check(RoomShape.find(in: healed, around: mid).walls.allSatisfy { !$0.isMissing }, "дозняте доповнює старе")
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
