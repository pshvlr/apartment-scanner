import ARKit
import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: FlatStore
    @EnvironmentObject private var cloud: Cloud
    @State private var preparing: PrepareRequest?
    @State private var scanning: Room?
    @State private var viewing: ViewRequest?
    @State private var renaming: Room?
    @State private var newName = ""
    @State private var deleting: Room?
    @State private var showsOld = false
    @State private var showsPlan = false
    @State private var showsCloud = false

    private var hasLidar: Bool {
        ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Кілька файлів ідуть за мить, тож смужку показуємо лише тоді, коли це триває.
                    if cloud.status == .working, let progress = cloud.progress, cloud.isSlow {
                        CloudProgress(progress: progress)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                            .background(.white, in: RoundedRectangle(cornerRadius: 16))
                    } else if case .failed(let text) = cloud.status, cloud.link != nil {
                        Button { showsCloud = true } label: {
                            Label("Хмара: \(text)", systemImage: "exclamationmark.triangle").font(.subheadline)
                        }
                    }
                    if store.rooms.isEmpty { empty } else { flat }
                }
                .padding(20)
            }
            .background(Color.paper)
            .safeAreaInset(edge: .bottom) { buttons }
            .navigationTitle("Моя квартира")
            .toolbar {
                Menu {
                    Button("Хмара", systemImage: "icloud") { showsCloud = true }
                    Button("Скани версії 0.1", systemImage: "archivebox") { showsOld = true }
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("Ще")
                }
            }
        }
        .preferredColorScheme(.light)
        .sheet(item: $preparing) { request in
            PrepareView(room: request.room) { room in
                preparing = nil
                // Повноекранна зйомка відкривається лише після того, як закрився аркуш.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { scanning = room }
            }
        }
        .fullScreenCover(item: $scanning) { room in ScanView(store: store, room: room) }
        .fullScreenCover(item: $viewing) { request in
            ViewerScreen(request: request) { room in
                viewing = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { preparing = PrepareRequest(room: room) }
            }
        }
        .sheet(isPresented: $showsOld) { OldScansView() }
        .sheet(isPresented: $showsCloud) { CloudView() }
        .fullScreenCover(isPresented: $showsPlan) { PlanScreen() }
        .alert("Назва кімнати", isPresented: .init(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Назва", text: $newName)
            Button("Зберегти") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let renaming, !name.isEmpty { store.rename(renaming, to: name) }
            }
            Button("Скасувати", role: .cancel) {}
        }
        .confirmationDialog(
            "Видалити кімнату «\(deleting?.name ?? "")»?",
            isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible
        ) {
            Button("Видалити скан і фото", role: .destructive) { if let deleting { store.delete(deleting) } }
            Button("Залишити", role: .cancel) {}
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Почніть з однієї кімнати").font(.title2.bold())
            Text("Застосунок підкаже, куди навести телефон, і покаже, чого ще бракує. Далі додасте сусідні кімнати, і з них складеться план.")
                .foregroundStyle(Color.quiet)
            if !hasLidar { Text("На цьому пристрої немає лідара, сканувати не вийде.").foregroundStyle(.red) }
        }
    }

    @ViewBuilder private var flat: some View {
        Button { showsPlan = true } label: {
            VStack(spacing: 0) {
                PlanDrawing(rooms: store.rooms).frame(height: 240)
                HStack {
                    Text("Розміри, двері й PDF").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(Color.blue1)
                .padding(.horizontal, 18).frame(minHeight: 48)
            }
            .background(.white, in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        if Set(store.rooms.map(\.space)).count > 1 {
            Text("Деякі кімнати зняті окремо, тому на плані вони стоять поруч, а не на своїх місцях.")
                .font(.subheadline).foregroundStyle(Color.quiet)
        }
        VStack(spacing: 0) {
            ForEach(store.rooms) { room in
                Button { viewing = ViewRequest(title: room.name, rooms: [room]) } label: { RoomRow(room: room) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Дозняти", systemImage: "viewfinder") { preparing = PrepareRequest(room: room) }
                        Button("Перейменувати", systemImage: "pencil") { newName = room.name; renaming = room }
                        Button("Видалити", systemImage: "trash", role: .destructive) { deleting = room }
                    }
            }
        }
        Text("Торкніться кімнати, щоб відкрити її в 3D. Утримуйте, щоб дознімати, перейменувати або видалити.")
            .font(.subheadline).foregroundStyle(Color.quiet)
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button(store.rooms.isEmpty ? "Почати зйомку" : "Сканувати далі") {
                preparing = PrepareRequest(room: nil)
            }
            .buttonStyle(BigButton())
            .disabled(!hasLidar)
            if let space = store.mainSpace {
                Button("Переглянути в 3D") {
                    viewing = ViewRequest(title: "Моя квартира", rooms: store.rooms.filter { $0.space == space })
                }
                .buttonStyle(BigButton(kind: .quiet))
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(Color.paper)
    }
}

struct PrepareRequest: Identifiable {
    let id = UUID()
    /// nil означає нову кімнату.
    var room: Room?
}

private struct RoomRow: View {
    let room: Room

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: room.problem == nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.title)
                .foregroundStyle(room.problem == nil ? Color.white : .ink, room.problem == nil ? Color.blue1 : .mark)
            VStack(alignment: .leading, spacing: 2) {
                Text(room.name).fontWeight(.semibold)
                Text(details).font(.subheadline).foregroundStyle(Color.quiet)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.quiet)
        }
        .foregroundStyle(Color.ink)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }

    private var details: String {
        if let problem = room.problem { return problem }
        let size = room.sizeText.map { ", " + $0 } ?? ""
        return "Знято \(percent(room.coverage))\(size)"
    }
}

/// Перед зйомкою: назва кімнати, поради, якість.
struct PrepareView: View {
    let room: Room?
    let start: (Room) -> Void

    @EnvironmentObject private var store: FlatStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if room == nil { RoomNamePicker(name: $name, taken: store.rooms.map(\.name)) }
                    VStack(alignment: .leading, spacing: 16) {
                        tip("lightbulb", "Увімкніть світло", "У темряві камера губить місце")
                        tip("curtains.open", "Розсуньте штори", "Інакше вікно не потрапить на план")
                        tip("door.left.hand.open", "Відчиніть двері", "Кімнати з'єднаються через них")
                        tip("rectangle.portrait", "Є дзеркало?", "Під час зйомки торкніться «Позначити» і вкажіть два кути")
                        if !store.rooms.isEmpty {
                            tip("figure.walk", "Почніть там, де вже знімали", "Телефон упізнає місце, і кімнати стануть поруч")
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Якість").fontWeight(.semibold)
                        Picker("Якість", selection: $store.settings.quality) {
                            ForEach(Quality.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text(store.settings.quality.details).font(.subheadline).foregroundStyle(Color.quiet)
                    }
                }
                .padding(20)
            }
            .background(Color.paper)
            .navigationTitle(room.map { "Дозняти: \($0.name)" } ?? "Нова кімната")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрити") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button("Почати зйомку") {
                    if var room {
                        room.quality = store.settings.quality
                        start(room)
                    } else {
                        start(.fresh(name, store.settings.quality, space: store.mainSpace ?? 0))
                    }
                }
                .buttonStyle(BigButton())
                .disabled(room == nil && name.trimmingCharacters(in: .whitespaces).isEmpty)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(Color.paper)
            }
        }
        .onAppear {
            if name.isEmpty { name = store.settings.roomNames.first { !store.rooms.map(\.name).contains($0) } ?? "Кімната" }
        }
    }

    private func tip(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(Color.blue2)
                .frame(width: 44, height: 44)
                .background(Color.pale, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(text).font(.subheadline).foregroundStyle(Color.quiet)
            }
        }
    }
}

extension Room {
    static func fresh(_ name: String, _ quality: Quality, space: Int) -> Room {
        Room(
            id: UUID().uuidString, name: name.trimmingCharacters(in: .whitespaces), space: space, quality: quality,
            updatedAt: Date())
    }
}

struct RoomNamePicker: View {
    @Binding var name: String
    var taken: [String]
    @EnvironmentObject private var store: FlatStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Яка це кімната?").fontWeight(.semibold)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                ForEach(store.settings.roomNames.filter { !taken.contains($0) }, id: \.self) { option in
                    Button(option) { name = option }
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(name == option ? .white : Color.blue2)
                        .background(name == option ? Color.blue1 : .pale, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            TextField("Інша назва", text: $name)
                .padding(.horizontal, 14).frame(minHeight: 48)
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
        }
        .foregroundStyle(Color.ink)
    }
}
