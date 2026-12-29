import ARKit
import RealityKit
import RoomPlan
import SwiftUI

/// Проба для версії 0.3: чи дає телефон сітку лідара, поки працює RoomPlan.
final class Probe: NSObject, ObservableObject, RoomCaptureSessionDelegate {
    @Published var walls = 0
    @Published var doors = 0
    @Published var windows = 0
    @Published var triangles = 0
    @Published var seconds = 0
    @Published var problem: String?

    let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
    private var capture: RoomCaptureSession?
    private var timer: Timer?

    private var meshConfig: ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        config.sceneReconstruction = .meshWithClassification
        config.planeDetection = [.horizontal, .vertical]
        config.frameSemantics.insert(.sceneDepth)
        return config
    }

    func start() {
        guard RoomCaptureSession.isSupported else { problem = "RoomPlan тут не підтримується"; return }
        view.debugOptions.insert(.showSceneUnderstanding)
        view.session.run(meshConfig)
        let capture = RoomCaptureSession(arSession: view.session)
        capture.delegate = self
        capture.run(configuration: .init())
        self.capture = capture
        timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            seconds += 1
            let anchors = view.session.currentFrame?.anchors ?? []
            triangles = anchors.reduce(0) { $0 + (($1 as? ARMeshAnchor)?.geometry.faces.count ?? 0) }
        }
    }

    func stop() {
        timer?.invalidate()
        capture?.stop()
        view.session.pause()
    }

    // RoomPlan міняє налаштування сесії, тож повертаємо наші одразу після старту.
    func captureSession(_ session: RoomCaptureSession, didStartWith configuration: RoomCaptureSession.Configuration) {
        DispatchQueue.main.async { self.view.session.run(self.meshConfig) }
    }

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        DispatchQueue.main.async {
            self.walls = room.walls.count
            self.doors = room.doors.count
            self.windows = room.windows.count
        }
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: (any Error)?) {
        guard let error else { return }
        DispatchQueue.main.async { self.problem = error.localizedDescription }
    }

    var report: String {
        "Проба автоплану: \(seconds) с, стін \(walls), дверей \(doors), вікон \(windows), полігонів \(triangles)"
            + (problem.map { ", помилка: \($0)" } ?? "")
    }
}

struct ProbeView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var probe = Probe()

    var body: some View {
        ZStack {
            CameraView(view: probe.view).ignoresSafeArea()
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Проба автоплану").fontWeight(.bold)
                    Text("Повільно обійдіть кімнату приблизно 30 секунд і надішліть результат Claude. Скан не зберігається.")
                        .font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14).background(Color.mark, in: RoundedRectangle(cornerRadius: 16))
                Spacer()
                VStack(spacing: 10) {
                    Text(probe.report).font(.subheadline.monospacedDigit()).frame(maxWidth: .infinity, alignment: .leading)
                    ShareLink(item: probe.report) { Text("Надіслати результат") }.buttonStyle(BigButton())
                    Button("Закрити") { dismiss() }.buttonStyle(BigButton(kind: .quiet))
                }
                .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 20))
            }
            .foregroundStyle(Color.ink)
            .padding(16)
        }
        .preferredColorScheme(.light)
        .onAppear { probe.start() }
        .onDisappear { probe.stop() }
    }
}
