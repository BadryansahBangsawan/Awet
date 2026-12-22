import SwiftUI

/// A Lucide line icon. Hidden from VoiceOver: the control or reading around it carries the label.
public struct Icon: View {
    private let name: IconName
    private let size: CGFloat
    private let color: Color?

    public init(_ name: IconName, size: CGFloat = 18, color: Color? = nil) {
        self.name = name
        self.size = size
        self.color = color
    }

    public var body: some View {
        IconShape(name: name)
            .stroke(
                color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.foreground),
                style: StrokeStyle(lineWidth: size / 12, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

public struct IconShape: Shape {
    let name: IconName
    public init(name: IconName) { self.name = name }
    public func path(in rect: CGRect) -> Path {
        name.path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 24, y: rect.height / 24))
    }
}

extension IconName {
    /// In a 24 x 24 box.
    public var path: Path {
        PathCache.shared.path(for: "i." + rawValue) { Self.paths[self] ?? "" }
    }
}

/// Parsing is cheap but views draw on every frame, so each shape is parsed once.
final class PathCache: @unchecked Sendable {
    static let shared = PathCache()
    private let lock = NSLock()
    private var paths: [String: Path] = [:]
    func path(for key: String, _ source: () -> String) -> Path {
        lock.withLock {
            if let path = paths[key] { return path }
            let path = SVGPath.parse(source())
            paths[key] = path
            return path
        }
    }
}
