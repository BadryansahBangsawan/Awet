import SwiftUI

/// Line an object stands on.
public struct Shelf: View {
    let color: Color
    public init(color: Color = .idle) { self.color = color }
    public var body: some View {
        RoundedRectangle(cornerRadius: 1.5, style: .circular).fill(color).frame(height: Metrics.shelfHeight)
    }
}

/// Object on a shelf, number and one word below. No box around it.
/// Shelves line up in a row of tiles of the same height, whatever the object size.
public struct ShelfTile<Object: View, Corner: View, Footer: View>: View {
    private let title: String
    private let word: String
    private let titleColor: Color
    private let size: CGSize
    private let objectSize: CGSize
    private let cornerPlace: ShelfCorner
    private let label: String
    private let hint: String
    private let action: (() -> Void)?
    private let object: Object
    private let corner: Corner
    private let footer: Footer

    /// - Parameters:
    ///   - objectSize: frame of `object`; it stands on the shelf.
    ///   - cornerAt: `.top` for a tick or small icon, `.tube` for a `TubeSwitch`.
    ///   - label: VoiceOver name and tip. Defaults to the number and word.
    ///   - action: makes the object and text one button.
    public init(
        _ title: String, word: String = "", titleColor: Color = .ink, size: CGSize, objectSize: CGSize,
        cornerAt cornerPlace: ShelfCorner = .top, label: String? = nil, hint: String = "", action: (() -> Void)? = nil,
        @ViewBuilder object: () -> Object, @ViewBuilder corner: () -> Corner = { EmptyView() },
        @ViewBuilder footer: () -> Footer = { EmptyView() }
    ) {
        self.title = title
        self.word = word
        self.titleColor = titleColor
        self.size = size
        self.objectSize = objectSize
        self.cornerPlace = cornerPlace
        self.label = label ?? [word, title].filter { !$0.isEmpty }.joined(separator: ", ")
        self.hint = hint
        self.action = action
        self.object = object()
        self.corner = corner()
        self.footer = footer()
    }

    public var body: some View {
        let shelf: CGFloat = Self.shelfY(height: size.height)
        let hasTube: Bool = cornerPlace == .tube
        let x: CGFloat = ((size.width - objectSize.width - (hasTube ? 30 : 0)) / 2).rounded()
        let top: CGFloat = shelf - objectSize.height
        let textHeight: CGFloat = (title.isEmpty ? 0 : 20) + (word.isEmpty ? 0 : 16)
        ZStack(alignment: .topLeading) {
            main(x: x, top: top, shelf: shelf)
            corner
                .offset(
                    x: hasTube ? x + objectSize.width + 8 : min(size.width - 19, x + objectSize.width + 5),
                    y: hasTube ? shelf - 42 : top)
            footer
                .frame(width: size.width, height: 32)
                .offset(y: shelf + textHeight + 24)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    @ViewBuilder private func main(x: CGFloat, top: CGFloat, shelf: CGFloat) -> some View {
        let picture = TilePicture(
            title: title, word: word, titleColor: titleColor, size: size, x: x, top: top, shelf: shelf, objectSize: objectSize, object: object)
        if let action {
            Button(action: action) { picture }
                .buttonStyle(AwetPress(radius: 12, hoverScale: 1))
                .tip(label, hint)
        } else {
            picture
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityHint(hint)
        }
    }

    /// Same shelf height for every tile in a row, from the design.
    static func shelfY(height h: CGFloat) -> CGFloat {
        h < 150 ? h - 48 : h < 200 ? ((h + 46) / 2).rounded() : h < 300 ? ((h + 60) / 2).rounded() : ((h + 95) / 2).rounded()
    }
}

public enum ShelfCorner: Sendable { case top, tube }

private struct TilePicture<Object: View>: View {
    let title: String
    let word: String
    let titleColor: Color
    let size: CGSize
    let x: CGFloat
    let top: CGFloat
    let shelf: CGFloat
    let objectSize: CGSize
    let object: Object
    @Environment(\.isHovered) private var isHovered: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Shelf(color: isHovered ? .ink2 : .idle)
                .frame(width: size.width)
                .offset(y: shelf)
            object
                .frame(width: objectSize.width, height: objectSize.height)
                .offset(x: x, y: top - (isHovered ? 5 : 0))
            VStack(spacing: 0) {
                if !title.isEmpty { Text(title).font(.value).foregroundStyle(titleColor).lineLimit(1).frame(height: 20) }
                if !word.isEmpty { Text(word).font(.caption).foregroundStyle(Color.ink2).lineLimit(1).frame(height: 16) }
            }
            .minimumScaleFactor(0.75)
            .frame(width: size.width)
            .offset(y: shelf + 11)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .motion(Motion.snap, value: isHovered)
    }
}

/// The round main action standing on a shelf in a grid of tiles.
public struct HeroTile: View {
    private let icon: IconName
    private let title: String
    private let size: CGSize
    private let isBusy: Bool
    private let action: () -> Void
    public init(_ title: String, icon: IconName, size: CGSize, isBusy: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.size = size
        self.isBusy = isBusy
        self.action = action
    }
    public var body: some View {
        let ball: CGFloat = min(124, (size.height * 0.56).rounded())
        ShelfTile(
            title, size: size, objectSize: CGSize(width: ball, height: ball), label: title,
            action: { if !isBusy { action() } },
            object: {
                ZStack {
                    Circle().fill(Color.primaryFill)
                    if isBusy {
                        Spinner(size: (ball * 0.44).rounded(), color: .primaryIcon)
                    } else {
                        Icon(icon, size: (ball * 0.44).rounded(), color: .primaryIcon)
                    }
                }
            })
    }
}
