import SwiftUI

extension Color {
    static let paper = Color(red: 0.953, green: 0.965, blue: 0.984)
    static let ink = Color(red: 0.106, green: 0.137, blue: 0.2)
    static let quiet = Color(red: 0.298, green: 0.353, blue: 0.447)
    static let blue1 = Color(red: 0.114, green: 0.306, blue: 0.62)
    static let blue2 = Color(red: 0.078, green: 0.227, blue: 0.478)
    static let pale = Color(red: 0.89, green: 0.922, blue: 0.973)
    static let mark = Color(red: 1, green: 0.831, blue: 0.369)
    static let warn = Color(red: 0.878, green: 0.541, blue: 0)
    static let glass = Color(red: 0.08, green: 0.095, blue: 0.133).opacity(0.86)
    static let sky = Color(red: 0.561, green: 0.753, blue: 1)
}

struct BigButton: ButtonStyle {
    enum Kind { case main, quiet, yellow, white }
    var kind: Kind = .main
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let colors: (Color, Color) = switch kind {
        case .main: (.blue1, .white)
        case .quiet: (.pale, .blue2)
        case .yellow: (.mark, .ink)
        case .white: (.white, .blue2)
        }
        return configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 12)
            .foregroundStyle(colors.1)
            .background(colors.0, in: RoundedRectangle(cornerRadius: 14))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

/// План зверху: стіни кімнат, незняті ділянки жовтим, інколи людина стрілкою.
struct PlanDrawing: View {
    var rooms: [Room]
    var showsNames = true
    var isDark = false
    var eye: SIMD2<Float>?
    var forward: SIMD2<Float> = .init(0, -1)

    private struct Shape2D {
        var room: Room
        var corners: [SIMD2<Float>]
        var dots: [SIMD2<Float>]
    }

    /// Кімнати з різних систем координат ставимо поруч, бо їхнє справжнє розташування невідоме.
    private func layout() -> [Shape2D] {
        var out: [Shape2D] = []
        var shift: Float = 0
        for space in Set(rooms.map(\.space)).sorted() {
            let mine = rooms.filter { $0.space == space && !$0.isEmpty || $0.space == space && $0.box != nil }
            let angle = mine.first { $0.box != nil }?.angle ?? mine.first?.angle ?? 0
            let c = cos(angle), s = sin(angle)
            func turn(_ p: SIMD2<Float>) -> SIMD2<Float> { SIMD2(p.x * c + p.y * s, p.y * c - p.x * s) }
            var shapes = mine.map { room -> Shape2D in
                let dots = room.box != nil ? [] : room.plan.map { cell -> SIMD2<Float> in
                    let p = room.placement.apply(SIMD3(Float(cell.x) * 0.1 + 0.05, 0, Float(cell.y) * 0.1 + 0.05))
                    return turn(SIMD2(p.x, p.z))
                }
                return Shape2D(room: room, corners: room.corners.map(turn), dots: dots)
            }
            let xs = shapes.flatMap { $0.corners + $0.dots }.map(\.x)
            guard let lo = xs.min(), let hi = xs.max() else { continue }
            for i in shapes.indices {
                shapes[i].corners = shapes[i].corners.map { SIMD2($0.x - lo + shift, $0.y) }
                shapes[i].dots = shapes[i].dots.map { SIMD2($0.x - lo + shift, $0.y) }
            }
            shift += hi - lo + 0.8
            out += shapes
        }
        return out
    }

    var body: some View {
        Canvas { context, size in
            let shapes = layout()
            let all = shapes.flatMap { $0.corners + $0.dots }
            guard let x0 = all.map(\.x).min(), let x1 = all.map(\.x).max(),
                let y0 = all.map(\.y).min(), let y1 = all.map(\.y).max() else { return }
            let pad: CGFloat = isDark ? 8 : 18
            let scale = min(
                (size.width - pad * 2) / CGFloat(max(0.5, x1 - x0)),
                (size.height - pad * 2) / CGFloat(max(0.5, y1 - y0)), 90)
            let ox = (size.width - CGFloat(x1 - x0) * scale) / 2, oy = (size.height - CGFloat(y1 - y0) * scale) / 2
            func at(_ p: SIMD2<Float>) -> CGPoint {
                CGPoint(x: ox + CGFloat(p.x - x0) * scale, y: oy + CGFloat(p.y - y0) * scale)
            }
            let line = isDark ? Color.sky : .blue2, thick: CGFloat = isDark ? 4 : 6

            for shape in shapes {
                for dot in shape.dots {
                    let p = at(dot), r = max(1.5, 0.05 * scale)
                    context.fill(Path(CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(line))
                }
                guard shape.corners.count == 4 else { continue }
                let q = shape.corners.map(at)
                if !isDark {
                    var fill = Path(); fill.addLines(q); fill.closeSubpath()
                    context.fill(fill, with: .color(.pale))
                }
                // Кути: (x0,z0) (x1,z0) (x1,z1) (x0,z1). Стіни: x0, x1, z0, z1.
                for (wall, ends) in [(0, 3), (1, 2), (0, 1), (3, 2)].enumerated() {
                    var path = Path()
                    path.move(to: q[ends.0]); path.addLine(to: q[ends.1])
                    let isMissing = shape.room.walls.indices.contains(wall) && shape.room.walls[wall].isMissing
                    context.stroke(
                        path, with: .color(isMissing ? (isDark ? .mark : .warn) : line),
                        style: StrokeStyle(lineWidth: thick, lineCap: .square, dash: isMissing ? [8, 9] : []))
                }
                guard showsNames else { continue }
                let middle = CGPoint(x: (q[0].x + q[2].x) / 2, y: (q[0].y + q[2].y) / 2)
                let area = shape.room.box.map { "\n" + metres($0.area, digits: 1) + " м²" }
                context.draw(
                    Text(shape.room.name + (area ?? "")).font(.footnote.weight(.semibold)).foregroundColor(.blue2),
                    at: middle)
            }
            if let eye, let room = rooms.first {
                let c = cos(room.angle), s = sin(room.angle)
                let xs = room.corners.map { $0.x * c + $0.y * s }
                    + (room.box == nil ? room.plan.map { (Float($0.x) * 0.1 + 0.05) * c + (Float($0.y) * 0.1 + 0.05) * s } : [])
                guard let lo = xs.min() else { return }
                let p = at(SIMD2(eye.x * c + eye.y * s - lo, eye.y * c - eye.x * s))
                let f = SIMD2(forward.x * c + forward.y * s, forward.y * c - forward.x * s)
                let d = CGPoint(x: CGFloat(f.x), y: CGFloat(f.y))
                var arrow = Path()
                arrow.move(to: CGPoint(x: p.x + d.x * 9, y: p.y + d.y * 9))
                arrow.addLine(to: CGPoint(x: p.x - d.x * 6 - d.y * 6, y: p.y - d.y * 6 + d.x * 6))
                arrow.addLine(to: CGPoint(x: p.x - d.x * 6 + d.y * 6, y: p.y - d.y * 6 - d.x * 6))
                arrow.closeSubpath()
                context.fill(arrow, with: .color(.white))
            }
        }
    }
}

func percent(_ v: Float) -> String { "\(Int((v * 100).rounded()))%" }
func metres(_ v: Float, digits: Int = 2) -> String {
    v.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "uk")))
}
