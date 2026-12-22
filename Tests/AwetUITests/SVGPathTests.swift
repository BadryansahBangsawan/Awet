import SwiftUI
import Testing
@testable import AwetUI

struct SVGPathTests {
    private func elements(_ d: String) -> [Path.Element] {
        var list: [Path.Element] = []
        SVGPath.parse(d).forEach { list.append($0) }
        return list
    }

    private func isNear(_ a: CGPoint?, _ x: Double, _ y: Double) -> Bool {
        guard let a else { return false }
        return abs(a.x - x) < 0.001 && abs(a.y - y) < 0.001
    }

    @Test func absoluteLines() {
        #expect(elements("M1 2L3 4H10V20Z") == [
            .move(to: CGPoint(x: 1, y: 2)), .line(to: CGPoint(x: 3, y: 4)), .line(to: CGPoint(x: 10, y: 4)),
            .line(to: CGPoint(x: 10, y: 20)), .closeSubpath,
        ])
    }

    @Test func relativeLinesAndPackedNumbers() {
        #expect(elements("m1 1l.5-.5h2v-3.5z m1,1 2,2") == [
            .move(to: CGPoint(x: 1, y: 1)), .line(to: CGPoint(x: 1.5, y: 0.5)), .line(to: CGPoint(x: 3.5, y: 0.5)),
            .line(to: CGPoint(x: 3.5, y: -3)), .closeSubpath, .move(to: CGPoint(x: 2, y: 2)), .line(to: CGPoint(x: 4, y: 4)),
        ])
    }

    @Test func pairsAfterMoveAreLines() {
        #expect(elements("M0 0 5 5 6 0") == elements("M0 0L5 5L6 0"))
    }

    @Test func smoothCurvesMirrorTheControlPoint() {
        #expect(elements("M0 0C0 10 10 10 10 0S20 -10 20 0") == elements("M0 0C0 10 10 10 10 0C10 -10 20 -10 20 0"))
        #expect(elements("M0 0Q5 10 10 0T20 0") == elements("M0 0Q5 10 10 0Q15 -10 20 0"))
        #expect(elements("M0 0L10 0T20 0") == elements("M0 0L10 0Q10 0 20 0"))
    }

    @Test func relativeCurves() {
        #expect(elements("M10 10c1 1 2 1 3 0q1 1 2 0") == elements("M10 10C11 11 12 11 13 10Q14 11 15 10"))
    }

    @Test func arcEndsWhereItShouldAndBulgesTheRightWay() {
        let up = SVGPath.parse("M0 0A10 10 0 0 1 20 0"), down = SVGPath.parse("M0 0A10 10 0 0 0 20 0")
        #expect(isNear(up.currentPoint, 20, 0))
        #expect(abs(up.boundingRect.minY + 10) < 0.05 && abs(up.boundingRect.maxY) < 0.05)
        #expect(abs(down.boundingRect.maxY - 10) < 0.05 && abs(down.boundingRect.minY) < 0.05)
    }

    @Test func arcTooSmallGrowsAndZeroRadiusIsALine() {
        #expect(abs(SVGPath.parse("M0 0A1 1 0 0 1 20 0").boundingRect.height - 10) < 0.05)
        #expect(elements("M0 0A0 5 0 0 1 20 0") == elements("M0 0L20 0"))
    }

    @Test func arcFlagsWithoutSpaces() {
        #expect(isNear(SVGPath.parse("M5 5a2 2 0 01.5.5").currentPoint, 5.5, 5.5))
    }

    @Test func brokenDataKeepsWhatWasRead() {
        #expect(elements("M0 0L5 5L7") == elements("M0 0L5 5"))
        #expect(elements("").isEmpty && elements("12 3").isEmpty)
    }

    @Test(arguments: IconName.allCases) func everyIconStaysInItsBox(_ icon: IconName) {
        let box = icon.path.boundingRect
        #expect(!icon.path.isEmpty)
        #expect(CGRect(x: 0, y: 0, width: 24, height: 24).insetBy(dx: -0.6, dy: -0.6).contains(box))
    }

    @Test(arguments: VesselKind.allCases) func everyVesselFillsItsBox(_ kind: VesselKind) {
        let box = kind.outline(100).boundingRect
        #expect(CGRect(x: 0, y: 0, width: 100, height: 100).insetBy(dx: -2, dy: -2).contains(box))
        #expect(box.height > 40 && box.maxY > 72)
    }
}
