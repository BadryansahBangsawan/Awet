import AppKit
import AwetScreens
import AwetUI
import SwiftUI

/// Draws a named screen in a window nobody sees and saves it at 2x.
@MainActor
enum SnapshotRunner {
    static func run(_ request: LaunchOptions.Snapshot) -> Int32 {
        let screens = RoomRegistry.standard.snapshots
        guard let screen = screens.first(where: { $0.name == request.name }) else {
            let names = screens.map(\.name).sorted().joined(separator: "\n  ")
            return fail("Snapshot \"\(request.name)\" tidak ada. Pilihan:\n  \(names)")
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let view = screen.view()
            .clipShape(RoundedRectangle(cornerRadius: screen.size == Metrics.windowSize ? 18 : 0, style: .circular))
            .environment(\.isStill, true)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: screen.size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: request.dark ? .darkAqua : .aqua)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = host
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        window.orderBack(nil)
        // Lets `.task` and geometry readers finish.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.8))
        host.layoutSubtreeIfNeeded()
        guard let image = render(host, size: screen.size), let png = image.representation(using: .png, properties: [:]) else {
            return fail("Gambar tidak bisa dibuat.")
        }
        do { try png.write(to: request.file) } catch { return fail(error.localizedDescription) }
        return 0
    }

    private static func render(_ view: NSView, size: CGSize) -> NSBitmapImageRep? {
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        image?.size = size
        if let image { view.cacheDisplay(in: view.bounds, to: image) }
        return image?.retagging(with: .sRGB)
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 1
    }
}
