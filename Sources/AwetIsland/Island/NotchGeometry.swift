import CoreGraphics

/// Where the camera housing sits, in screen coordinates (y grows upwards).
struct NotchGeometry: Equatable {
    var screen: CGRect
    var notch: CGRect
    /// False when the notch is only drawn.
    var isReal: Bool

    static let drawnWidth: CGFloat = 180

    init(screen: CGRect, safeTop: CGFloat, left: CGRect?, right: CGRect?, menuBar: CGFloat) {
        self.screen = screen
        if safeTop > 0, let left, let right, screen.width - left.width - right.width > 40 {
            let width = screen.width - left.width - right.width
            notch = CGRect(x: screen.minX + left.width, y: screen.maxY - safeTop, width: width, height: safeTop)
            isReal = true
        } else {
            let height = min(max(menuBar, 24), 40)
            notch = CGRect(
                x: (screen.midX - Self.drawnWidth / 2).rounded(), y: screen.maxY - height, width: Self.drawnWidth, height: height)
            isReal = false
        }
    }

    /// Frame of an island of this size, hanging from the top edge and centred on the camera, always on the screen.
    func frame(_ size: CGSize) -> CGRect {
        let width = min(size.width, screen.width)
        let x = min(max(notch.midX - width / 2, screen.minX), screen.maxX - width)
        return CGRect(x: x.rounded(), y: screen.maxY - size.height, width: width, height: size.height)
    }
}
