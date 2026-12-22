import AppKit
import Testing
import Foundation

@testable import AwetEngine

/// One byte formatter for the whole app. Every size the UI or the CLI prints
/// must come from `SiftFormat.bytes`, so an empty size reads "0 KB" and never
/// the formatter's spelled-out "Zero KB".
@Suite(.serialized) final class SiftFormatTests {
    private let sizes: [Int64] = [0, 1, 999, 1_234_567, 64_000_000_000]

    @Test func everySizeLabelUsesTheOneFormatter() {
        for size in sizes {
            let expected = SiftFormat.bytes(size)
            let item = CleanableItem(
                name: "x", path: "/tmp/x", size: size, category: .systemJunk,
                isSelected: false, lastModified: nil)
            #expect((item.formattedSize) == (expected), "item size \(size)")

            let result = CategoryResult(category: .systemJunk, items: [item], totalSize: size)
            #expect((result.formattedSize) == (expected), "category size \(size)")

            let disk = DiskInfo(totalSpace: size, freeSpace: size, usedSpace: size, purgeableSpace: size)
            #expect((disk.formattedTotal) == (expected), "disk total \(size)")
            #expect((disk.formattedFree) == (expected), "disk free \(size)")
            #expect((disk.formattedUsed) == (expected), "disk used \(size)")
            #expect((disk.formattedPurgeable) == (expected), "disk purgeable \(size)")

            let app = InstalledApp(
                id: UUID(), appName: "A", bundleIdentifier: "b",
                path: URL(fileURLWithPath: "/Applications/A.app"),
                icon: NSImage(), size: size)
            #expect((app.formattedSize) == (expected), "app size \(size)")
        }
    }

    @Test func anEmptySizeIsNeverSpeltOut() {
        #expect((SiftFormat.bytes(0)) == ("0 KB"))
        let item = CleanableItem(
            name: "empty", path: "/tmp/empty", size: 0, category: .systemJunk,
            isSelected: false, lastModified: nil)
        let result = CategoryResult(category: .systemJunk, items: [], totalSize: 0)
        let app = InstalledApp(
            id: UUID(), appName: "A", bundleIdentifier: "b",
            path: URL(fileURLWithPath: "/Applications/A.app"), icon: NSImage(), size: 0)
        for (label, text) in [
            ("item", item.formattedSize),
            ("category", result.formattedSize),
            ("app", app.formattedSize),
            ("disk", DiskInfo().formattedFree),
        ] {
            #expect(!(text.localizedCaseInsensitiveContains("zero")), "\(label) spells out zero: \(text)")
        }
    }

    // MARK: - Edges

    /// A size the filesystem cannot report as positive still has to print a
    /// size, not a minus sign: the scanner clamps its own arithmetic, and the
    /// formatter must not hand a negative number to the label.
    @Test func aNegativeSizePrintsAsEmpty() {
        #expect((SiftFormat.bytes(-1)) == (SiftFormat.bytes(0)))
        let item = CleanableItem(
            name: "odd", path: "/tmp/odd", size: -4_096, category: .systemJunk,
            isSelected: false, lastModified: nil)
        #expect((item.formattedSize) == ("0 KB"))
    }

    /// The dashboard counts in KB and up, so a byte count below a kilobyte
    /// still shows a unit the other screens use, never "bytes".
    @Test func smallSizesUseTheSameUnitsAsTheDashboard() {
        for size in [1, 512, 999] {
            let text = SiftFormat.bytes(Int64(size))
            #expect(text.hasSuffix("KB"), "\(size) printed as \(text)")
        }
        #expect(SiftFormat.bytes(1_234_567).hasSuffix("MB"))
        #expect(SiftFormat.bytes(64_000_000_000).hasSuffix("GB"))
    }
}
