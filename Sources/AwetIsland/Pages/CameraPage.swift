import AwetCore
import AwetUI
import SwiftUI

struct CameraPage: View {
    let model: IslandModel
    private var camera: CameraModel { model.models.camera }

    var body: some View {
        Group {
            switch camera.state {
            case .needsPermission: PageNote(text: t("Awet butuh izin macOS buat pakai kamera."), button: t("Minta izin")) { camera.ask() }
            case .denied:
                PageNote(text: t("Izin kamera dimatikan. Nyalain di Setelan, bagian Kamera."), button: t("Buka Setelan")) { PrivacySettings.open("Camera") }
            case .failed: PageNote(text: t("Kameranya nggak nyala. Mungkin lagi nggak kesambung."), button: t("Coba lagi")) { camera.run() }
            case .off, .starting, .running: mirror
            }
        }
        .frame(height: CameraPage.height)
    }

    static let height: CGFloat = 242

    private var mirror: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Ink.card)
            if let feed = camera.feed {
                LensView(layer: feed.layer).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .transition(.opacity)
            } else {
                IslandVessel(.camera, size: 74, level: 0)
            }
        }
        // The shape of the picture; a wider mirror would cut off the top of a head.
        .frame(maxWidth: 428)
        .animation(Motion.settle, value: camera.state)
        .accessibilityElement()
        .accessibilityLabel(camera.feed == nil ? t("Kamera lagi nyala...") : t("Cermin dari kamera"))
    }
}

private struct LensView: NSViewRepresentable {
    let layer: CALayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
