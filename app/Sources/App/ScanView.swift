import ARKit
import RealityKit
import SwiftUI

/// Зйомка: одна сесія ARKit на всі кімнати, поки людина не вийде.
struct ScanView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: ScanSession
    @State private var asksToLeave = false
    @State private var picksNext = false

    init(store: FlatStore, room: Room) {
        _session = StateObject(wrappedValue: ScanSession(store: store, room: room))
    }

    var body: some View {
        ZStack {
            CameraView(view: session.view).ignoresSafeArea()
            switch session.state {
            case .scanning:
                if session.isMarkingMirror { MirrorOverlay(session: session) } else { scanning }
            case .saving:
                ProgressView("Зберігаю кімнату…").padding(24)
                    .background(.white, in: RoundedRectangle(cornerRadius: 20))
            case .checking:
                CheckView(session: session, next: { picksNext = true }, close: { dismiss() })
            case .failed(let text):
                VStack(spacing: 16) {
                    Text(text).multilineTextAlignment(.center)
                    Button("Закрити") { dismiss() }.buttonStyle(BigButton())
                }
                .padding(24).background(.white, in: RoundedRectangle(cornerRadius: 20)).padding(24)
            }
        }
        .foregroundStyle(Color.ink)
        .preferredColorScheme(.light)
        .onAppear { session.start() }
        .onDisappear { session.stop() }
        .confirmationDialog("Зупинити зйомку?", isPresented: $asksToLeave, titleVisibility: .visible) {
            Button("Зберегти кімнату") { session.finish() }
            Button("Вийти без збереження", role: .destructive) { dismiss() }
            Button("Знімати далі", role: .cancel) {}
        }
        .sheet(isPresented: $picksNext) {
            NextRoomView { session.begin(.fresh($0, session.room.quality, space: session.room.space)) }
        }
    }

    private var scanning: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top) {
                Button("Пауза") { asksToLeave = true }
                    .fontWeight(.semibold)
                    .padding(.horizontal, 18).frame(minHeight: 44)
                    .background(Color.glass, in: Capsule())
                Spacer()
                VStack(spacing: 4) {
                    PlanDrawing(
                        rooms: session.liveRoom.map { [$0] } ?? [], showsNames: false, isDark: true,
                        eye: session.eye, forward: session.forward
                    )
                    .frame(width: 110, height: 80)
                    Text(session.room.name).font(.footnote.weight(.semibold)).lineLimit(1)
                }
                .frame(width: 110).padding(8)
                .background(Color.glass, in: RoundedRectangle(cornerRadius: 16))
            }
            Spacer()
            message
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("Знято")
                        Spacer()
                        Text(percent(session.coverage)).monospacedDigit()
                    }
                    .fontWeight(.semibold)
                    ProgressView(value: Double(min(1, max(0, session.coverage)))).tint(.sky)
                    Text("Фото: \(session.photoCount)").font(.footnote).foregroundStyle(.white.opacity(0.8))
                }
                Button("Готово") { session.finish() }
                    .buttonStyle(BigButton(kind: .white))
                    .frame(width: 112)
                    .disabled(session.isFindingPlace)
            }
            .padding(14)
            .background(Color.glass, in: RoundedRectangle(cornerRadius: 20))
        }
        .foregroundStyle(.white)
        .padding(16)
    }

    @ViewBuilder private var message: some View {
        if let text = session.trackingText {
            VStack(spacing: 10) {
                banner(symbol: "iphone.gen3.radiowaves.left.and.right", title: text, details: nil)
                if session.canGiveUpFinding, session.isFindingPlace {
                    Button("Не впізнає, зняти окремо") { session.giveUpFinding() }.buttonStyle(BigButton(kind: .white))
                }
            }
        } else if session.isHot {
            banner(symbol: "thermometer.high", title: "Телефон нагрівся", details: "Натисніть «Готово» і дайте йому охолонути")
        } else if let hint = session.hint {
            banner(symbol: hint.symbol, title: hint.title, details: hint.details)
        }
        HStack {
            Menu {
                Button("Дзеркало", systemImage: "rectangle.portrait") { session.startMirror() }
                Button("Двері", systemImage: "door.left.hand.open") { session.startMirror(kind: .door) }
                Button("Вікно", systemImage: "window.vertical.closed") { session.startMirror(kind: .window) }
            } label: {
                Label("Позначити", systemImage: "viewfinder")
                    .labelStyle(.titleAndIcon).fontWeight(.semibold)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(Color.glass, in: Capsule())
            }
            .disabled(session.isFindingPlace)
            Spacer()
        }
    }

    private func banner(symbol: String, title: String, details: String?) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title2.weight(.semibold)).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.bold)
                if let details { Text(details).font(.subheadline) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.ink)
        .padding(14)
        .background(Color.mark, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

/// Рамка дзеркала поверх камери. Координати збігаються з екраном, бо камера теж на весь екран.
private struct MirrorOverlay: View {
    @ObservedObject var session: ScanSession

    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .global) { session.tapMirror($0) }
                .ignoresSafeArea()
            GeometryReader { _ in
                if session.mirrorCorners.count == 4 {
                    Path { $0.addLines(session.mirrorCorners); $0.closeSubpath() }.fill(Color.sky.opacity(0.35))
                    Path { $0.addLines(session.mirrorCorners); $0.closeSubpath() }.stroke(.white, lineWidth: 3)
                    ForEach(0..<4, id: \.self) { i in
                        Circle().fill(Color.mark).frame(width: 26, height: 26)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .padding(12).contentShape(Circle())
                            .position(session.mirrorCorners[i])
                            .gesture(DragGesture(coordinateSpace: .global).onChanged {
                                session.dragCorner(i, to: $0.location)
                            })
                    }
                } else if let p = session.mirrorFirstPoint {
                    Circle().fill(Color.mark).frame(width: 26, height: 26)
                        .overlay(Circle().stroke(.white, lineWidth: 2)).position(p)
                }
            }
            .ignoresSafeArea()
            VStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.bold)
                    Text(session.mirrorMessage ?? details).font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Color.ink)
                .padding(14)
                .background(Color.mark, in: RoundedRectangle(cornerRadius: 16))
                Spacer()
                if session.mirrorFrame != nil {
                    Button("Зберегти \(names.0)") { session.saveMirror() }.buttonStyle(BigButton())
                }
                Button("Скасувати") { session.cancelMirror() }.buttonStyle(BigButton(kind: .white))
            }
            .padding(16)
        }
    }

    private var title: String {
        if session.mirrorFrame != nil { return "Поправте кути" }
        return session.mirrorFirstPoint == nil ? "Торкніться кута \(names.1)" : "Тепер протилежного кута"
    }
    private var details: String {
        if session.mirrorFrame != nil { return "Тягніть жовті кружки. Можна підійти ближче." }
        return session.markKind == .mirror
            ? "Краще по рамі або стіні біля неї, не по самому склу" : "Краще по рамі або стіні біля неї, не крізь отвір"
    }
    private var names: (String, String) {
        switch session.markKind {
        case .door: ("двері", "дверей")
        case .window: ("вікно", "вікна")
        default: ("дзеркало", "дзеркала")
        }
    }
}

/// Що вийшло: план, чого бракує, дзеркала. Кімната вже збережена.
private struct CheckView: View {
    @ObservedObject var session: ScanSession
    let next: () -> Void
    let close: () -> Void

    var body: some View {
        let room = session.room
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(room.name).foregroundStyle(Color.quiet)
                        Text(room.problem ?? "Кімнату знято").font(.title.bold())
                    }
                    PlanDrawing(rooms: [room], showsNames: false)
                        .frame(height: 240)
                        .background(.white, in: RoundedRectangle(cornerRadius: 20))
                    if let opening = session.suspects.first { question(opening) }
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 14) {
                        fact("Полігони", percent(room.coverage))
                        fact("Фото", percent(room.photoShare))
                        fact("Розмір", room.sizeText ?? "складна форма")
                        fact("Стеля", room.height.map { "\(metres($0)) м" } ?? "не знято")
                    }
                    let mirrors = room.openings.filter(\.isMirror).count
                    if mirrors > 0 { Text("Позначено дзеркал: \(mirrors)").foregroundStyle(Color.quiet) }
                    let marks = room.planOpenings, windows = marks.filter { $0.kind == .window }.count
                    Text("Дверей на плані: \(marks.count - windows), вікон: \(windows). Поправити можна на плані.").foregroundStyle(Color.quiet)
                    Text("Кімнату вже збережено, її можна дозняти й пізніше.").font(.subheadline).foregroundStyle(Color.quiet)
                }
                .padding(20)
            }
            VStack(spacing: 10) {
                Button(room.missingWalls > 0 ? "Дозняти стіну" : "Дозняти") { session.continueRoom() }
                    .buttonStyle(BigButton(kind: room.problem == nil ? .quiet : .main))
                Button("Далі, наступна кімната", action: next)
                    .buttonStyle(BigButton(kind: room.problem == nil ? .main : .quiet))
                Button("Завершити", action: close).fontWeight(.semibold).frame(minHeight: 44).foregroundStyle(Color.blue1)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
        .background(Color.paper.ignoresSafeArea())
    }

    private func question(_ o: Opening) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Тут дзеркало чи прохід?").fontWeight(.semibold)
                Text("Крізь ділянку \(metres(o.width)) × \(metres(o.height)) м, \(metres(o.y0 - session.room.floor)) м від підлоги, лідар бачить щось за стіною.")
                    .font(.subheadline).foregroundStyle(Color.quiet)
            }
            HStack(spacing: 8) {
                Button("Дзеркало") { session.answer(o, isMirror: true) }.buttonStyle(BigButton())
                Button("Прохід") { session.answer(o, isMirror: false) }.buttonStyle(BigButton(kind: .quiet))
            }
            Button("Показати на стіні й поправити рамку") { session.startMirror(o) }
                .font(.subheadline.weight(.semibold)).frame(minHeight: 44).foregroundStyle(Color.blue1)
        }
        .padding(16)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.subheadline).foregroundStyle(Color.quiet)
            Text(value).font(.title3.bold())
        }
    }
}

private struct NextRoomView: View {
    let start: (String) -> Void
    @EnvironmentObject private var store: FlatStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Перейдіть до наступної кімнати").font(.title2.bold())
            Text("Не закривайте камеру рукою і йдіть спокійно, тоді телефон не загубить місце.").foregroundStyle(Color.quiet)
            RoomNamePicker(name: $name, taken: store.rooms.map(\.name))
            Spacer()
            Button("Почати") { start(name); dismiss() }
                .buttonStyle(BigButton())
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .foregroundStyle(Color.ink)
        .padding(20)
        .background(Color.paper.ignoresSafeArea())
        .onAppear { name = store.settings.roomNames.first { !store.rooms.map(\.name).contains($0) } ?? "Кімната" }
    }
}

struct CameraView: UIViewRepresentable {
    let view: ARView
    func makeUIView(context: Context) -> ARView { view }
    func updateUIView(_ view: ARView, context: Context) {}
}
