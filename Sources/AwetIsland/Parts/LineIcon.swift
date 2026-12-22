import SwiftUI

/// Line icons on a 24 grid, from the Lucide set (ISC licence).
enum LineIcon: String, CaseIterable {
    case bot = "M12 8V4H8M6 8H18A2 2 0 0 1 20 10V18A2 2 0 0 1 18 20H6A2 2 0 0 1 4 18V10A2 2 0 0 1 6 8ZM2 14h2M20 14h2M15 13v2M9 13v2"
    case gauge = "m12 14 4-4M3.34 19a10 10 0 1 1 17.32 0"
    case battery = "M10 14v-4M6 14v-4M22 14v-4M4 6H16A2 2 0 0 1 18 8V16A2 2 0 0 1 16 18H4A2 2 0 0 1 2 16V8A2 2 0 0 1 4 6Z"
    case music = "M9 18V5l12-2v13M9 18A3 3 0 1 1 3 18A3 3 0 1 1 9 18M21 16A3 3 0 1 1 15 16A3 3 0 1 1 21 16"
    case grid = "M4 3h5a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1ZM15 3h5a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1h-5a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1ZM15 14h5a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1h-5a1 1 0 0 1-1-1v-5a1 1 0 0 1 1-1ZM4 14h5a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1v-5a1 1 0 0 1 1-1Z"
    case settings = "M14 17H5M19 7h-9M20 17A3 3 0 1 1 14 17A3 3 0 1 1 20 17M10 7A3 3 0 1 1 4 7A3 3 0 1 1 10 7"
    case clock = "M22 12A10 10 0 1 1 2 12A10 10 0 1 1 22 12M12 6v6l4 2"
    case calendar = "M8 2v4M16 2v4M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2ZM3 10h18M8 14h.01M12 14h.01M16 14h.01M8 18h.01M12 18h.01M16 18h.01"
    case open = "M7 7h10v10M7 17 17 7"
    case back = "M19 20 9 12 19 4ZM5 19V5"
    case next = "M5 4 15 12 5 20ZM19 5v14"
    case pause = "M15 4h2a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1h-2a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1ZM7 4h2a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1Z"
    case play = "M6 3 20 12 6 21Z"
    case lock = "M5 11h14a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2ZM7 11V7a5 5 0 0 1 10 0v4"
    case bolt = "M4 14a1 1 0 0 1-.78-1.63l9.9-10.2a.5.5 0 0 1 .86.46l-1.92 6.02A1 1 0 0 0 13 10h7a1 1 0 0 1 .78 1.63l-9.9 10.2a.5.5 0 0 1-.86-.46l1.92-6.02A1 1 0 0 0 11 14Z"
    case thermometer = "M14 4v10.54a4 4 0 1 1-4 0V4a2 2 0 0 1 4 0Z"
    case send = "m5 12 7-7 7 7M12 19V5"
    case fill = "M5 3h14M18 13l-6-6-6 6M12 7v14"
    case plus = "M5 12h14M12 5v14"
    case minus = "M5 12h14"
    case close = "M18 6 6 18M6 6l12 12"
    case folder = "M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"
    case terminal = "m4 17 6-6-6-6M12 19h8"
    case warning = "m21.73 18-8-14a2 2 0 0 0-3.46 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3M12 9v4M12 17h.01"
    case retry = "M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8M3 3v5h5"

    @MainActor private static var cache: [LineIcon: Path] = [:]

    @MainActor var path: Path {
        if let known = Self.cache[self] { return known }
        let path = SVGPath.parse(rawValue)
        Self.cache[self] = path
        return path
    }
}

struct IconView: View {
    let icon: LineIcon
    var size: CGFloat = 16
    var body: some View {
        ScaledPath(path: icon.path, box: 24)
            .stroke(style: StrokeStyle(lineWidth: size / 12, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A path drawn in a square box, scaled to the view.
struct ScaledPath: Shape {
    let path: Path
    let box: CGFloat
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / box
        return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale))
    }
}
