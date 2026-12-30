import SwiftUI
import UIKit

/// Малює план однаково на екрані й у PDF.
struct PlanPainter {
    struct Look {
        var showsNames = true
        var showsSizes = false
        var isDark = false
        var wall: CGFloat = 6
        var font: CGFloat = 13
        var padding: CGFloat = 18
        var maxScale: CGFloat = 90
        /// Точок на метр, якщо масштаб заданий наперед.
        var scale: CGFloat?
    }

    let plan: FlatPlan
    let look: Look
    let scale: CGFloat
    private let origin: CGPoint

    init(_ plan: FlatPlan, in rect: CGRect, look: Look = Look()) {
        self.plan = plan
        self.look = look
        let w = CGFloat(max(0.5, plan.size.x)), h = CGFloat(max(0.5, plan.size.y))
        scale = look.scale
            ?? max(1, min((rect.width - look.padding * 2) / w, (rect.height - look.padding * 2) / h, look.maxScale))
        origin = CGPoint(
            x: rect.midX - CGFloat(plan.size.x) * scale / 2, y: rect.midY - CGFloat(plan.size.y) * scale / 2)
    }

    func at(_ p: SIMD2<Float>) -> CGPoint {
        CGPoint(x: origin.x + CGFloat(p.x) * scale, y: origin.y + CGFloat(p.y) * scale)
    }
    func planPoint(_ p: CGPoint) -> SIMD2<Float> {
        SIMD2(Float((p.x - origin.x) / scale), Float((p.y - origin.y) / scale))
    }

    private var ink: UIColor { look.isDark ? UIColor(Color.sky) : UIColor(Color.blue2) }

    func draw(_ c: CGContext, selected: FlatPlan.Hit? = nil) {
        UIGraphicsPushContext(c)
        defer { UIGraphicsPopContext() }
        c.setLineJoin(.miter)
        for shape in plan.shapes where shape.points.isEmpty {
            let r = max(1.5, 0.05 * scale)
            c.setFillColor(ink.cgColor)
            for dot in shape.dots { let p = at(dot); c.fill(CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
        }
        let rooms = plan.shapes.filter { $0.points.count > 2 }
        if !look.isDark {
            // Стіни ростуть назовні від кімнат, а між сусідніми кімнатами стіна спільна.
            c.setFillColor(ink.cgColor); c.setStrokeColor(ink.cgColor)
            c.setLineWidth(band * 2); c.setLineCap(.butt)
            for shape in rooms { c.addLines(between: shape.points.map(at)); c.closePath(); c.strokePath() }
            for wall in plan.solid { c.addLines(between: wall.map(at)); c.closePath(); c.fillPath() }
            for shape in rooms {
                c.addLines(between: shape.points.map(at)); c.closePath()
                c.setFillColor(UIColor(Color.pale).cgColor); c.fillPath()
            }
        }
        for shape in rooms { if look.isDark { walls(c, shape) } else { missing(c, shape) } }
        if case .wall = selected { highlight(c, selected) }
        for shape in rooms { for mark in shape.marks { opening(c, mark) } }
        if case .mark = selected { highlight(c, selected) }
        for shape in rooms {
            var taken: [CGRect] = []
            if look.showsNames { taken.append(name(shape)) }
            if look.showsSizes { sizes(c, shape, &taken) }
        }
    }

    /// Товщина стіни на екрані.
    private var band: CGFloat { max(2, CGFloat(FlatPlan.thickness) * scale) }

    /// Незняті стіни: оранжевий пунктир поверх синього.
    private func missing(_ c: CGContext, _ shape: FlatPlan.Shape) {
        for i in shape.points.indices where shape.room.isMissing(i) {
            let a = at(shape.points[i]), b = at(shape.end(i)), l = max(0.1, hypot(b.x - a.x, b.y - a.y))
            // Обхід за годинниковою стрілкою, тож назовні (dy, −dx).
            let o = CGPoint(x: (b.y - a.y) / l * band / 2, y: -(b.x - a.x) / l * band / 2)
            for (color, dash) in [(UIColor.white, []), (UIColor(Color.warn), [8, 7])] as [(UIColor, [CGFloat])] {
                c.setStrokeColor(color.cgColor); c.setLineWidth(band); c.setLineCap(.butt); c.setLineDash(phase: 0, lengths: dash)
                c.move(to: CGPoint(x: a.x + o.x, y: a.y + o.y)); c.addLine(to: CGPoint(x: b.x + o.x, y: b.y + o.y)); c.strokePath()
            }
        }
        c.setLineDash(phase: 0, lengths: [])
    }

    private func walls(_ c: CGContext, _ shape: FlatPlan.Shape) {
        for i in shape.points.indices {
            let isMissing = shape.room.isMissing(i)
            c.setStrokeColor(isMissing ? UIColor(look.isDark ? Color.mark : .warn).cgColor : ink.cgColor)
            c.setLineWidth(look.wall)
            c.setLineCap(isMissing ? .butt : .square)
            c.setLineDash(phase: 0, lengths: isMissing ? [8, 7] : [])
            c.move(to: at(shape.points[i])); c.addLine(to: at(shape.end(i))); c.strokePath()
        }
        c.setLineDash(phase: 0, lengths: [])
    }

    private func opening(_ c: CGContext, _ m: FlatPlan.Mark) {
        let a = at(m.a), b = at(m.b), l = max(0.1, hypot(b.x - a.x, b.y - a.y))
        // Кінці йдуть за обходом кімнати, тож назовні (dy, −dx).
        let out = CGPoint(x: (b.y - a.y) / l, y: -(b.x - a.x) / l)
        let near = look.isDark ? -look.wall / 2 : 0, far = look.isDark ? look.wall / 2 : max(band, CGFloat(m.depth) * scale)
        func p(_ q: CGPoint, _ d: CGFloat) -> CGPoint { CGPoint(x: q.x + out.x * d, y: q.y + out.y * d) }
        let line = max(0.7, look.wall / 6)
        c.setFillColor(look.isDark ? UIColor(white: 0.1, alpha: 1).cgColor : UIColor.white.cgColor)
        c.addLines(between: [p(a, near - 0.5), p(b, near - 0.5), p(b, far + 0.5), p(a, far + 0.5)]); c.closePath(); c.fillPath()
        c.setStrokeColor(ink.cgColor); c.setLineCap(.butt); c.setLineWidth(line)
        // Вікно: скло між двома лініями. Двері: лише пороги, бо куди вони відчиняються, застосунок не знає.
        for d in m.isWindow ? [near, (near + far) / 2, far] : [near, far] {
            if !m.isWindow { c.setLineWidth(max(0.5, line / 2)) }
            c.move(to: p(a, d)); c.addLine(to: p(b, d))
            c.strokePath()
        }
        c.setLineWidth(line)
        for q in [a, b] { c.move(to: p(q, near)); c.addLine(to: p(q, far)) }
        c.strokePath()
    }

    private func highlight(_ c: CGContext, _ hit: FlatPlan.Hit?) {
        guard let hit, let (a, b) = plan.ends(hit) else { return }
        c.setStrokeColor(UIColor(Color.warn).cgColor)
        c.setLineWidth(look.wall + 4); c.setLineCap(.round)
        c.move(to: at(a)); c.addLine(to: at(b)); c.strokePath()
    }

    private func text(_ s: String, size: CGFloat, weight: UIFont.Weight, color: UIColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
        ])
    }

    private func name(_ shape: FlatPlan.Shape) -> CGRect {
        let middle = shape.middle
        var p = at(middle)
        // У вузькій кімнаті зменшуємо підпис, щоб він не ліз на стіни.
        let room = CGFloat(shape.space(at: middle, 0)) * scale - 8, tall = CGFloat(shape.space(at: middle, 1)) * scale - 4
        let full = text(shape.room.name, size: look.font, weight: .semibold, color: ink).size().width
        let font = max(7, min(look.font, look.font * room / max(1, full), tall / 2.3))
        let title = text(shape.room.name, size: font, weight: .semibold, color: ink)
        let area = text(metres(shape.area, digits: 1) + " м²", size: font * 0.85, weight: .regular, color: ink)
        let t = title.size(), s = area.size()
        p.y += (t.height - s.height) / 2
        title.draw(at: CGPoint(x: p.x - t.width / 2, y: p.y - t.height))
        area.draw(at: CGPoint(x: p.x - s.width / 2, y: p.y))
        return CGRect(x: p.x - max(t.width, s.width) / 2, y: p.y - t.height, width: max(t.width, s.width), height: t.height + s.height)
    }

    /// Розміри всередині кімнати вздовж стін. Рулетка жирна й оранжева.
    private func sizes(_ c: CGContext, _ shape: FlatPlan.Shape, _ taken: inout [CGRect]) {
        for i in shape.labelled {
            let isTape = shape.room.isTaped(i)
            let label = text(
                metres(shape.length(i)), size: look.font * 0.8, weight: isTape ? .bold : .medium,
                color: isTape ? UIColor(red: 0.66, green: 0.28, blue: 0.1, alpha: 1) : ink)
            let size = label.size(), a = at(shape.points[i]), b = at(shape.end(i))
            let l = hypot(b.x - a.x, b.y - a.y)
            guard l > size.width + look.wall else { continue }
            let isAcross = abs(b.x - a.x) > abs(b.y - a.y)
            // Нормаль усередину для обходу за годинниковою стрілкою.
            let n = CGPoint(x: -(b.y - a.y) / l, y: (b.x - a.x) / l), gap = look.wall / 2 + size.height / 2 + 1
            // Якщо посередині вже щось написано, пробуємо ближче до кутів.
            for t in [0.5, 0.3, 0.7, 0.2, 0.8] as [CGFloat] where l * min(t, 1 - t) > size.width / 2 + look.wall / 2 {
                let p = CGPoint(x: a.x + (b.x - a.x) * t + n.x * gap, y: a.y + (b.y - a.y) * t + n.y * gap)
                let w = isAcross ? size.width : size.height, h = isAcross ? size.height : size.width
                let box = CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h)
                if taken.contains(where: { $0.intersects(box) }) { continue }
                taken.append(box)
                c.saveGState()
                c.translateBy(x: p.x, y: p.y)
                if !isAcross { c.rotate(by: -.pi / 2) }
                label.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
                c.restoreGState()
                break
            }
        }
    }
}

/// План зверху для головного екрана, перевірки кімнати й зйомки.
struct PlanDrawing: View {
    var rooms: [Room]
    var showsNames = true
    var isDark = false
    var eye: SIMD2<Float>?
    var forward: SIMD2<Float> = .init(0, -1)

    var body: some View {
        Canvas { context, size in
            let plan = FlatPlan(rooms, joins: !isDark)
            guard !plan.shapes.isEmpty else { return }
            var look = PlanPainter.Look()
            look.showsNames = showsNames; look.isDark = isDark
            if isDark { look.wall = 4; look.padding = 8 }
            let painter = PlanPainter(plan, in: CGRect(origin: .zero, size: size), look: look)
            context.withCGContext { painter.draw($0) }
            guard let eye, let space = rooms.first?.space, let p = plan.place(SIMD3(eye.x, 0, eye.y), space: space),
                let q = plan.place(SIMD3(eye.x + forward.x, 0, eye.y + forward.y), space: space) else { return }
            let o = painter.at(p), d = CGPoint(x: CGFloat(q.x - p.x), y: CGFloat(q.y - p.y))
            var arrow = Path()
            arrow.move(to: CGPoint(x: o.x + d.x * 9, y: o.y + d.y * 9))
            arrow.addLine(to: CGPoint(x: o.x - d.x * 6 - d.y * 6, y: o.y - d.y * 6 + d.x * 6))
            arrow.addLine(to: CGPoint(x: o.x - d.x * 6 + d.y * 6, y: o.y - d.y * 6 - d.x * 6))
            arrow.closeSubpath()
            context.fill(arrow, with: .color(.white))
        }
    }
}

/// Аркуш А4 з планом у звичному масштабі.
enum PlanPDF {
    static func write(_ rooms: [Room]) throws -> URL {
        let page = CGRect(x: 0, y: 0, width: 842, height: 595)
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("План квартири.pdf")
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: target) { pdf in
            pdf.beginPage()
            draw(pdf.cgContext, page, rooms)
        }
        return target
    }

    static func draw(_ c: CGContext, _ page: CGRect, _ rooms: [Room]) {
        let plan = FlatPlan(rooms), body = page.inset(by: UIEdgeInsets(top: 84, left: 40, bottom: 74, right: 40))
        // 1 м на папері в масштабі 1:n займає 72 / 0,0254 / n точок.
        func points(_ n: CGFloat) -> CGFloat { 72 / 0.0254 / n }
        let n = [20, 25, 50, 75, 100, 150, 200, 300].first {
            CGFloat(plan.size.x) * points($0) <= body.width && CGFloat(plan.size.y) * points($0) <= body.height
        } ?? 500
        var look = PlanPainter.Look()
        look.showsSizes = true; look.scale = points(n); look.wall = max(2.5, min(7, 0.1 * points(n))); look.font = 10.5
        let painter = PlanPainter(plan, in: body, look: look)
        painter.draw(c)

        UIGraphicsPushContext(c)
        defer { UIGraphicsPopContext() }
        let ink = UIColor(Color.blue2)
        func write(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: UIFont.Weight = .regular) {
            NSAttributedString(string: s, attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: ink,
            ]).draw(at: CGPoint(x: x, y: y))
        }
        let date = Date().formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "uk")))
        write("План квартири", 40, 30, 20, .bold)
        write("Разом \(metres(plan.area, digits: 1)) м², \(date)", 40, 56, 11)
        let y = page.maxY - 46
        c.setStrokeColor(ink.cgColor); c.setLineWidth(1.5); c.setLineCap(.butt)
        c.move(to: CGPoint(x: 40, y: y - 4)); c.addLine(to: CGPoint(x: 40, y: y + 4))
        c.move(to: CGPoint(x: 40, y: y)); c.addLine(to: CGPoint(x: 40 + points(n), y: y))
        c.move(to: CGPoint(x: 40 + points(n), y: y - 4)); c.addLine(to: CGPoint(x: 40 + points(n), y: y + 4)); c.strokePath()
        write("1 м", 48 + points(n), y - 7, 10)
        write("Масштаб 1:\(Int(n)) на аркуші А4 без зменшення. Розміри в метрах зі скану, жирні оранжеві виміряно рулеткою.", 40, y + 10, 9)
    }
}
