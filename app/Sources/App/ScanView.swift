import ARKit
import RealityKit
import SwiftUI

struct ScanView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: ScanSession
    @State private var confirmCancel = false

    init(quality: Quality) {
        _session = StateObject(wrappedValue: ScanSession(quality: quality))
    }

    var body: some View {
        ZStack {
            CameraView(view: session.view).ignoresSafeArea()
            switch session.state {
            case .scanning: scanningPanel
            case .saving: message { ProgressView("Зберігаю скан…") }
            case .saved(let url, let triangles, let photos):
                message {
                    Text("Скан готовий").font(.title2.bold())
                    Text("Полігонів: \(triangles), фото: \(photos), \(ScanStore.sizeText(url))")
                    ShareLink(item: url) { Label("Надіслати файл", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.borderedProminent)
                    Button("Закрити") { dismiss() }
                }
            case .failed(let text):
                message {
                    Text(text).multilineTextAlignment(.center)
                    Button("Закрити") { dismiss() }.buttonStyle(.borderedProminent)
                }
            }
        }
        .onAppear { session.start() }
        .onDisappear { session.stop() }
        .confirmationDialog("Викинути цей скан?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Викинути", role: .destructive) { dismiss() }
            Button("Сканувати далі", role: .cancel) {}
        }
    }

    private var scanningPanel: some View {
        VStack {
            if let hint = session.hint {
                Text(hint).padding(12).background(.regularMaterial, in: Capsule())
            }
            Spacer()
            VStack(spacing: 14) {
                HStack {
                    counter("Полігони лідара", session.triangles)
                    counter("Фото", session.photoCount)
                }
                HStack {
                    Button("Скасувати") { confirmCancel = true }.buttonStyle(.bordered)
                    Spacer()
                    Button("Готово") { session.finish() }.buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
            }
            .padding()
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        }
        .padding()
    }

    private func counter(_ name: String, _ value: Int) -> some View {
        VStack {
            Text(value, format: .number).font(.title2.bold().monospacedDigit())
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func message<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 16, content: content)
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            .padding(32)
    }
}

private struct CameraView: UIViewRepresentable {
    let view: ARView
    func makeUIView(context: Context) -> ARView { view }
    func updateUIView(_ view: ARView, context: Context) {}
}
