import AwetCore
import AwetUI
import SwiftUI

/// The 232 wide tank on the left of every list page: sand, a caption on top, an icon and a number that counts.
struct SideTank: View {
    let height: CGFloat
    let level: Double
    var layers: [TankLayer] = []
    var caption = ""
    var icon: IconName?
    var busy = false
    /// Shown large at the bottom and counted up or down.
    var bytes: Int64?
    let label: String
    let spoken: String

    static let width: CGFloat = 232

    @State private var counter = Counter()
    @Environment(\.isStill) private var isStill: Bool

    var body: some View {
        let number = bytes.map { _ in Self.number(Int64(counter.value)) }
        Tank(level: level, label: label, spoken: spoken, number: number.map {
            TankNumber($0.value, unit: $0.unit, size: 54, unitSize: 18, place: .fixed(height - 31))
        }, layers: layers)
        .frame(width: Self.width, height: height)
        .overlay(alignment: .topLeading) { extras.allowsHitTesting(false).accessibilityHidden(true) }
        .onAppear { counter.set(Double(bytes ?? 0), still: true) }
        .onChange(of: bytes) { counter.set(Double(bytes ?? 0), still: isStill) }
    }

    private static func number(_ bytes: Int64) -> (value: String, unit: String) {
        bytes > 0 ? Fmt.size(bytes) : ("0", "GB")
    }

    private var extras: some View {
        // Height of the water line from the top, to pick a colour that stays readable.
        let line = height - level * (height - 36) / 100
        let iconY = height - 122
        return ZStack(alignment: .topLeading) {
            Text(caption)
                .font(.body13)
                .foregroundStyle(line < 24 ? Color.onWater : .onTank)
                .frame(width: Self.width, height: 16)
                .offset(y: 16)
            Group {
                if busy {
                    Spinner(size: 34, color: line < iconY + 17 ? .onWater : .onTank)
                } else if let icon {
                    Icon(icon, size: 34, color: line < iconY + 17 ? .onWater : .onTank)
                }
            }
            .frame(width: Self.width, height: 34)
            .offset(y: iconY)
        }
        .frame(width: Self.width, height: height, alignment: .topLeading)
    }
}
