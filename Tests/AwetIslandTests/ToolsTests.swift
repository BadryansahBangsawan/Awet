import AppKit
import CoreImage
import Testing
@testable import AwetIsland

@MainActor
final class FakeTools: ToolSource {
    nonisolated init() {}
    var color: PickedColor?
    var copied: String?
    private(set) var put: [String] = []
    func pickColor() async -> PickedColor? { color }
    func words() -> String? { copied }
    func put(_ words: String) { put.append(words) }
}

@MainActor
struct ToolsTests {
    private let source = FakeTools()
    private let tools: ToolsModel
    init() { tools = ToolsModel(source: source) }

    @Test func aPickedColourIsCopiedAndTheIslandComesBack() async {
        source.color = PickedColor(red: 1, green: 0.5, blue: 0)
        var models = PageModels.fakes()
        models.tools = tools
        let island = testIsland([.tools], models: models)
        island.open(.page(.tools))
        island.pickColor()
        #expect(!island.stage.isOpen)
        await until { island.stage.isOpen }
        #expect(source.put == ["#FF8000"])
        #expect(tools.result == .color(PickedColor(red: 1, green: 0.5, blue: 0)))
    }

    @Test func escapeInTheMagnifierChangesNothing() async {
        #expect(await !tools.pickColor())
        #expect(source.put.isEmpty && tools.result == nil)
    }

    @Test func plainTextAndNothing() {
        tools.makePlain()
        #expect(tools.result == .nothingCopied && source.put.isEmpty)
        source.copied = "halo"
        tools.makePlain()
        #expect(tools.result == .plain && source.put == ["halo"])
    }

    @Test func theCodeSaysWhatWasCopied() throws {
        source.copied = "https://example.com/semen?a=1"
        tools.makeCode()
        #expect(tools.result == .code("https://example.com/semen?a=1"))
        let small = try #require(ToolsModel.picture(of: "https://example.com/semen?a=1"))
        let large = CIImage(cgImage: small).transformed(by: CGAffineTransform(scaleX: 8, y: 8).concatenating(.init(translationX: 40, y: 40)))
            .composited(over: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: small.width * 8 + 80, height: small.height * 8 + 80)))
        let reader = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let read = reader?.features(in: large).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        #expect(read == ["https://example.com/semen?a=1"])
        source.copied = String(repeating: "a", count: ToolsModel.longest + 1)
        tools.makeCode()
        #expect(tools.result == .tooLong)
    }

    @Test func stylesAreGoneAndSecretsAreLeftAlone() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let styled = NSAttributedString(string: "tebal", attributes: [.font: NSFont.boldSystemFont(ofSize: 30)])
        board.writeObjects([styled])
        #expect(board.types?.contains(.rtf) == true)
        MacClipboard.write(.text(MacClipboard.words(board) ?? ""), to: board)
        #expect(board.types?.contains(.rtf) == false && board.string(forType: .string) == "tebal")
        board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        #expect(MacClipboard.words(board) == nil)
    }
}
