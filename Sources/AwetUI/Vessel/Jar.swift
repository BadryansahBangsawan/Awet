import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Icons of installed apps, from macOS.
@MainActor
public enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    public static func image(bundleID: String?, url: URL? = nil) -> NSImage {
        let key = url?.path ?? bundleID ?? ""
        if let image = cache[key] { return image }
        let place = url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            ?? bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        let image = place.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .applicationBundle)
        cache[key] = image
        return image
    }
}

/// `size` is the visible size: macOS icons carry a transparent margin, which is drawn outside the frame.
public struct AppIcon: View {
    private let bundleID: String?
    private let url: URL?
    private let size: CGFloat
    public init(bundleID: String?, url: URL? = nil, size: CGFloat) {
        self.bundleID = bundleID
        self.url = url
        self.size = size
    }
    public var body: some View {
        Image(nsImage: AppIcons.image(bundleID: bundleID, url: url))
            .resizable()
            .interpolation(.high)
            .frame(width: size * 1.22, height: size * 1.22)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// An app floating in a jar. The front water covers the icon's feet.
public struct Jar: View {
    private let bundleID: String?
    private let url: URL?
    private let size: CGFloat
    private let level: Double
    private let color: Color

    public init(bundleID: String?, url: URL? = nil, size: CGFloat, level: Double = 55, color: Color = .water) {
        self.bundleID = bundleID
        self.url = url
        self.size = size
        self.level = level
        self.color = color
    }

    public var body: some View {
        let icon: CGFloat = (size * 0.5).rounded()
        let y: CGFloat = VesselDrawing.liquidY(level: level, size: size)
        let top: CGFloat = min(size * 0.93 - icon, max(size * 0.17, y - icon * 0.66))
        ZStack(alignment: .topLeading) {
            Vessel(.toples, size: size, level: level, color: color)
            AppIcon(bundleID: bundleID, url: url, size: icon)
                .offset(x: (size - icon) / 2, y: top)
            FrontWater(size: size, y: y + icon * 0.12, color: color)
        }
        .frame(width: size, height: size)
        .motion(Motion.water, value: level)
        .accessibilityHidden(true)
    }
}

private struct FrontWater: View, Animatable {
    let size: CGFloat
    var y: CGFloat
    let color: Color
    var animatableData: CGFloat {
        get { y }
        set { y = newValue }
    }
    var body: some View {
        Canvas { context, _ in
            var inside = context
            inside.clip(to: VesselKind.toples.outline(size))
            inside.opacity = 0.55
            inside.fill(Wave.path(width: size, y: y, bottom: size, amplitude: 1.8, flipped: true, steps: 24), with: .color(color))
        }
        .frame(width: size, height: size)
    }
}
