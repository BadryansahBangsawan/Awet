import AwetCore
import SwiftUI

/// What the island shows right now.
enum IslandStage: Equatable {
    /// Melted into the notch: a full-screen app is open, or there is nothing to show yet.
    case hidden
    case closed
    /// The pointer is on the closed island.
    case hint
    case news(News)
    case open(IslandTab)

    var isOpen: Bool { if case .open = self { true } else { false } }
}

enum IslandTab: Hashable {
    case page(IslandPage)
    case all
}

struct IslandLook: Equatable {
    var size: CGSize
    var radius: CGFloat

    static func of(_ stage: IslandStage, notch: CGRect, isReal: Bool, pages: [IslandPage] = []) -> IslandLook {
        let sides: CGFloat = 152
        switch stage {
        case .hidden: return IslandLook(size: CGSize(width: notch.width, height: isReal ? notch.height : 0), radius: 10)
        case .closed: return IslandLook(size: CGSize(width: notch.width + sides, height: notch.height), radius: 14)
        case .hint: return IslandLook(size: CGSize(width: notch.width + sides + 14, height: notch.height + 7), radius: 18)
        case .news: return IslandLook(size: CGSize(width: 420, height: notch.height + 80), radius: 28)
        case .open(let tab):
            let inner = tab.size(pages: pages.count)
            return IslandLook(size: CGSize(width: max(inner.width, IslandTabs(pages).width(around: notch.width)), height: notch.height + inner.height), radius: 30)
        }
    }
}

/// What goes on right now, for the closed island.
enum LiveActivity: Equatable {
    case timer
    case song(Track)
    case awake
    /// The cooler cools; the chip's temperature in whole degrees.
    case cooling(Int)
}

/// The tabs left and right of the camera.
struct IslandTabs {
    static let button: CGFloat = 38
    static let gap: CGFloat = 5
    static let margin: CGFloat = 16
    var left: [IslandPage]
    /// "Semua" and the settings follow these.
    var right: [IslandPage]

    init(_ pages: [IslandPage]) {
        left = [.agent, .monitor, .battery].filter(pages.contains)
        right = [.setups, .music].filter(pages.contains)
    }

    /// The narrowest island that keeps every tab clear of the camera, which is always in the middle.
    func width(around camera: CGFloat) -> CGFloat {
        // The pin closes the row on the left.
        let most = CGFloat(max(left.count + 1, right.count + 2))
        return camera + 2 * (Self.margin + most * (Self.button + Self.gap))
    }
}

extension IslandTab {
    /// Width, and height below the notch.
    func size(pages: Int) -> CGSize {
        switch self {
        case .page(.agent): CGSize(width: 580, height: 258)
        case .page(.monitor): CGSize(width: 580, height: 194)
        case .page(.battery): CGSize(width: 580, height: 218)
        case .page(.cleaning): CGSize(width: 460, height: 172)
        case .page(.music): CGSize(width: 460, height: 186)
        case .page(.timer), .page(.controls): CGSize(width: 520, height: 172)
        case .page(.notifications), .page(.calendar), .page(.downloads), .page(.sound), .page(.clipboard), .page(.notes), .page(.capture), .page(.files), .page(.watch), .page(.accessories): CGSize(width: 580, height: 218)
        case .page(.tools): CGSize(width: 580, height: 172)
        case .page(.setups): CGSize(width: 620, height: 204)
        case .page(.cooler): CGSize(width: 520, height: 204)
        case .page(.camera): CGSize(width: 460, height: CameraPage.height + 44)
        case .all: CGSize(width: 620, height: 134 + 108 * CGFloat(AllPage.rows(pages) - 1))
        }
    }
}

/// Hangs from the top edge: square above, round below. All three values travel on one spring.
struct IslandOutline: Shape {
    var width: CGFloat
    var height: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(width, AnimatablePair(height, radius)) }
        set { (width, height, radius) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    func path(in rect: CGRect) -> Path {
        let box = CGRect(x: rect.midX - width / 2, y: rect.minY, width: max(0, width), height: max(0, height))
        let r = max(0, min(radius, box.height, box.width / 2))
        return UnevenRoundedRectangle(bottomLeadingRadius: r, bottomTrailingRadius: r, style: .continuous).path(in: box)
    }
}
