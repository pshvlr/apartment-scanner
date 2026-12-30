import SwiftUI

/// План із розмірами: тут вписують рулетку, поправляють двері й вікна і зберігають PDF.
struct PlanScreen: View {
    @EnvironmentObject private var store: FlatStore
    @Environment(\.dismiss) private var dismiss
    @State var only: String?
    @State var selected: FlatPlan.Hit?
    @State private var asks: Ask?
    @State private var number = ""
    @State private var problem: String?
    @State private var pdf: SharedFile?

    private enum Ask { case length, width }

    private var rooms: [Room] { only.flatMap { id in store.rooms.first { $0.id == id } }.map { [$0] } ?? store.rooms }

    var body: some View {
        let plan = FlatPlan(rooms)
        NavigationStack {
            VStack(spacing: 0) {
                if store.rooms.count > 1 { chips }
                drawing(plan)
                panel(plan)
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.paper)
            }
            .background(.white)
            .navigationTitle("План")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрити") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("PDF", systemImage: "square.and.arrow.up") { share() }.labelStyle(.titleAndIcon)
                }
            }
        }
        .foregroundStyle(Color.ink)
        .preferredColorScheme(.light)
        .sheet(item: $pdf) { ShareSheet(url: $0.url) }
        .alert(
            asks == .width ? "Ширина за рулеткою" : "Довжина стіни за рулеткою",
            isPresented: .init(get: { asks != nil }, set: { if !$0 { asks = nil } })
        ) {
            TextField("Наприклад, 3,98", text: $number).keyboardType(.decimalPad)
            Button("Зберегти") { save(plan) }
            Button("Скасувати", role: .cancel) {}
        } message: {
            Text("У метрах. Міряйте від стіни до стіни, без плінтусів.")
        }
        .alert(problem ?? "", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("Гаразд", role: .cancel) {}
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Уся квартира", nil)
                ForEach(store.rooms) { chip($0.name, $0.id) }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
    }

    private func chip(_ name: String, _ id: String?) -> some View {
        Button(name) { only = id; selected = nil }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14).frame(minHeight: 44)
            .foregroundStyle(only == id ? .white : Color.blue2)
            .background(only == id ? Color.blue1 : .pale, in: Capsule())
            .accessibilityAddTraits(only == id ? .isSelected : [])
    }

    private var look: PlanPainter.Look {
        var look = PlanPainter.Look()
        look.showsSizes = true; look.maxScale = 200; look.padding = 26
        look.font = only == nil ? 12 : 16
        look.wall = only == nil ? 5 : 8
        return look
    }

    private func drawing(_ plan: FlatPlan) -> some View {
        GeometryReader { space in
            let painter = PlanPainter(plan, in: CGRect(origin: .zero, size: space.size), look: look)
            Canvas { context, _ in context.withCGContext { painter.draw($0, selected: selected) } }
                .contentShape(Rectangle())
                .onTapGesture { p in
                    selected = plan.hit(painter.planPoint(p), within: Float(26 / painter.scale))
                }
        }
        .accessibilityLabel("План квартири з розмірами")
    }

    // MARK: Нижня панель

    @ViewBuilder private func panel(_ plan: FlatPlan) -> some View {
        let shape = plan.shapes.first { $0.room.id == selected?.room }
        switch (selected, shape) {
        case (.wall(_, let i), let shape?) where shape.points.indices.contains(i):
            wall(shape, i)
        case (.mark(_, let id), let shape?):
            if let mark = shape.marks.first(where: { $0.opening.id == id }) { opening(plan, shape.room, mark) } else { nothing(plan) }
        default: nothing(plan)
        }
    }

    private func nothing(_ plan: FlatPlan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(metres(plan.area, digits: 1)) м²").font(.title2.bold())
            Text("Торкніться стіни, щоб уписати її довжину за рулеткою або додати двері чи вікно. Торкніться дверей чи вікна, щоб їх поправити.")
                .font(.subheadline).foregroundStyle(Color.quiet)
        }
    }

    private func wall(_ shape: FlatPlan.Shape, _ i: Int) -> some View {
        let isTaped = shape.room.isTaped(i), p = shape.room.points, scanned = FlatPlan.long(p[(i + 1) % p.count] - p[i])
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Стіна, \(metres(shape.length(i))) м").font(.title2.bold())
                Text(isTaped ? "\(shape.room.name). За рулеткою, зі скану \(metres(scanned)) м" : "\(shape.room.name). Розмір зі скану")
                    .font(.subheadline).foregroundStyle(Color.quiet)
            }
            Button(isTaped ? "Змінити довжину" : "Вписати довжину за рулеткою") { number = ""; asks = .length }
                .buttonStyle(BigButton())
            HStack(spacing: 8) {
                Button("Додати двері") { add(.door, shape.room, i) }.buttonStyle(BigButton(kind: .quiet))
                Button("Додати вікно") { add(.window, shape.room, i) }.buttonStyle(BigButton(kind: .quiet))
            }
            if let notch = shape.room.notch(atWall: i) {
                Button("Це шафа, прибрати виступ") {
                    var room = shape.room
                    room.fills = (room.fills ?? []) + [notch]
                    store.update(room)
                    selected = nil
                }
                .fontWeight(.semibold).frame(minHeight: 44).foregroundStyle(Color.blue1)
            }
            if shape.room.fills?.isEmpty == false {
                Button("Повернути виступи зі скану") {
                    var room = shape.room
                    room.fills = nil
                    store.update(room)
                    selected = nil
                }
                .fontWeight(.semibold).frame(minHeight: 44).foregroundStyle(Color.blue1)
            }
            if isTaped {
                Button("Повернути розмір зі скану") {
                    var room = shape.room
                    room.setTape(i, length: nil)
                    store.update(room)
                }
                .fontWeight(.semibold).frame(minHeight: 44).foregroundStyle(Color.blue1)
            }
        }
    }

    private func opening(_ plan: FlatPlan, _ room: Room, _ mark: FlatPlan.Mark) -> some View {
        let isAcross = abs(mark.b.x - mark.a.x) > abs(mark.b.y - mark.a.y)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(mark.isWindow ? "Вікно" : "Двері"), \(metres(mark.opening.width)) м").font(.title2.bold())
                Text(mark.isFound ? "\(room.name). Застосунок знайшов сам, перевірте" : room.name)
                    .font(.subheadline).foregroundStyle(Color.quiet)
            }
            Picker("Що це", selection: .init(get: { mark.isWindow }, set: { isWindow in
                change(room, mark.opening) { $0.kind = isWindow ? .window : .door }
            })) {
                Text("Двері").tag(false)
                Text("Вікно").tag(true)
            }
            .pickerStyle(.segmented)
            HStack(spacing: 8) {
                Button { shift(plan, room, mark, -1) } label: { Image(systemName: isAcross ? "arrow.left" : "arrow.up") }
                    .buttonStyle(BigButton(kind: .quiet)).accessibilityLabel(isAcross ? "Посунути ліворуч на 5 см" : "Посунути вгору на 5 см")
                Button("Ширина") { number = ""; asks = .width }.buttonStyle(BigButton())
                Button { shift(plan, room, mark, 1) } label: { Image(systemName: isAcross ? "arrow.right" : "arrow.down") }
                    .buttonStyle(BigButton(kind: .quiet)).accessibilityLabel(isAcross ? "Посунути праворуч на 5 см" : "Посунути вниз на 5 см")
            }
            Button(mark.isWindow ? "Тут немає вікна" : "Тут немає дверей") {
                var room = room
                room.change(mark.opening, to: nil)
                store.update(room)
                selected = nil
            }
            .fontWeight(.semibold).frame(minHeight: 44).foregroundStyle(Color.blue1)
        }
    }

    // MARK: Дії

    private func add(_ kind: Opening.Kind, _ room: Room, _ i: Int) {
        var room = room
        guard let id = room.add(kind, toWall: i) else { problem = "Стіна закоротка"; return }
        store.update(room)
        selected = .mark(room: room.id, id: id)
    }

    private func change(_ room: Room, _ old: Opening, _ edit: (inout Opening) -> Void) {
        var room = room, new = old
        if new.kind == nil { new.kind = .door }
        edit(&new)
        room.change(old, to: new)
        store.update(room)
        selected = .mark(room: room.id, id: new.id)
    }

    /// Напрямок стрілки на екрані й напрямок уздовж стіни можуть бути протилежні.
    private func shift(_ plan: FlatPlan, _ room: Room, _ mark: FlatPlan.Mark, _ way: Float) {
        let o = mark.opening
        guard let a = plan.place(room.placement.apply(o.point(o.a0, 0)), space: room.space),
            let b = plan.place(room.placement.apply(o.point(o.a1, 0)), space: room.space) else { return }
        let d = b - a, sign: Float = (abs(d.x) > abs(d.y) ? d.x : d.y) < 0 ? -1 : 1
        change(room, o) { $0.a0 += 0.05 * way * sign; $0.a1 += 0.05 * way * sign }
    }

    private func save(_ plan: FlatPlan) {
        guard let value = readMetres(number) else {
            problem = "Не вдалося прочитати розмір. Напишіть його в метрах, наприклад 3,98."
            return
        }
        guard let selected, let room = store.rooms.first(where: { $0.id == selected.room }) else { return }
        switch selected {
        case .wall(_, let i):
            // Сусідів беремо з усієї квартири, щоб стіна посунулася у вільний бік.
            store.update(FlatPlan.taped(room, wall: i, length: value, among: store.rooms))
        case .mark(_, let id):
            guard let o = room.planOpenings.first(where: { $0.id == id }) else { return }
            change(room, o) { let m = ($0.a0 + $0.a1) / 2; $0.a0 = m - value / 2; $0.a1 = m + value / 2 }
        }
    }

    private func share() {
        do { pdf = SharedFile(url: try PlanPDF.write(rooms)) } catch { problem = "PDF не зберігся: \(error.localizedDescription)" }
    }
}
