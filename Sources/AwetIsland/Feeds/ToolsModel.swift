import AppKit
import CoreImage.CIFilterBuiltins
import Observation

enum Tool: CaseIterable, Sendable { case color, plain, code }

struct PickedColor: Equatable, Sendable {
    /// 0...1, sRGB.
    var red, green, blue: Double
    var hex: String {
        let parts = [red, green, blue].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}

@MainActor
protocol ToolSource {
    func pickColor() async -> PickedColor?
    /// The words on the clipboard. nil when there are none, or they are marked as secret.
    func words() -> String?
    func put(_ words: String)
}

/// Small tools that do one thing in one click and need no permission.
@MainActor
@Observable
final class ToolsModel {
    enum Result: Equatable { case color(PickedColor), plain, code(String), nothingCopied, tooLong }

    private(set) var result: Result?
    /// Stays on the shelf as the colour of the first object.
    private(set) var color: PickedColor?
    @ObservationIgnored private(set) var isPicking = false
    @ObservationIgnored private let source: any ToolSource
    /// What a phone still reads from a small picture.
    static let longest = 600

    init(source: any ToolSource = MacTools(), fixed: Result? = nil) {
        self.source = source
        result = fixed
        if case .color(let picked) = fixed { color = picked }
    }

    func pickColor() async -> Bool {
        guard !isPicking else { return false }
        isPicking = true
        defer { isPicking = false }
        guard let picked = await source.pickColor() else { return false }
        source.put(picked.hex)
        (color, result) = (picked, .color(picked))
        return true
    }

    /// The same words again, without fonts, sizes and colours.
    func makePlain() {
        guard let words = source.words() else { return result = .nothingCopied }
        source.put(words)
        result = .plain
    }

    func makeCode() {
        guard let words = source.words()?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else { return result = .nothingCopied }
        result = words.utf8.count > Self.longest ? .tooLong : .code(words)
    }

    func forget() { result = nil }

    static func picture(of words: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(words.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }
}

struct MacTools: ToolSource {
    nonisolated init() {}

    func pickColor() async -> PickedColor? {
        await withCheckedContinuation { done in
            NSColorSampler().show { color in
                let color = color?.usingColorSpace(.sRGB)
                done.resume(returning: color.map { PickedColor(red: $0.redComponent, green: $0.greenComponent, blue: $0.blueComponent) })
            }
        }
    }

    func words() -> String? { MacClipboard.words(.general) }
    func put(_ words: String) { MacClipboard.write(.text(words), to: .general) }
}
