import AwetCore
import AwetUI
import SwiftUI

struct ToolsPage: View {
    let model: IslandModel
    private var tools: ToolsModel { model.models.tools }

    var body: some View {
        HStack(spacing: 22) {
            HStack(spacing: 6) {
                ForEach(Array(Tool.allCases.enumerated()), id: \.element) { index, tool in item(tool, index) }
            }
            if let result = tools.result {
                answer(result).frame(maxWidth: .infinity, alignment: .leading).transition(.opacity)
            }
        }
        .animation(Motion.settle, value: tools.result)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .frame(height: 124)
        .onAppear { model.keys.select(count: Tool.allCases.count) { run(Tool.allCases[$0]) } }
        .onDisappear { if !tools.isPicking { tools.forget() } }
    }

    private func run(_ tool: Tool) {
        switch tool {
        case .color: model.pickColor()
        case .plain: tools.makePlain()
        case .code: tools.makeCode()
        }
    }

    private func item(_ tool: Tool, _ index: Int) -> some View {
        Button { run(tool) } label: {
            ShelfItem(width: 84, label: name(tool)) { object(tool) }
                .padding(.vertical, 6).padding(.horizontal, 3)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(model.keys.index == index ? Ink.tank : .clear))
        }
        .buttonStyle(PressStyle())
        .help(tip(tool))
        .accessibilityLabel(name(tool))
        .accessibilityHint(tip(tool))
    }

    @ViewBuilder
    private func object(_ tool: Tool) -> some View {
        switch tool {
        case .color:
            Circle().fill(tools.color.map(Color.init) ?? Ink.text).frame(width: 46, height: 46)
                .overlay { Circle().strokeBorder(Ink.empty, lineWidth: tools.color == nil ? 0 : 2) }
                .frame(height: 56, alignment: .bottom)
        case .plain: IslandVessel(.fileText, size: 56)
        case .code: IslandVessel(.scan, size: 56)
        }
    }

    @ViewBuilder
    private func answer(_ result: ToolsModel.Result) -> some View {
        switch result {
        case .color(let color): done(color.hex)
        case .plain: done(t("Teks polos"))
        case .code(let words):
            HStack(spacing: 14) {
                if let picture = ToolsModel.picture(of: words) {
                    Image(decorative: picture, scale: 1).interpolation(.none).resizable().frame(width: 108, height: 108).padding(6)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white))
                        .accessibilityElement().accessibilityLabel(t("Kode QR dari %@", String(words.prefix(80))))
                }
                Text(words).font(.awet(13, .medium)).foregroundStyle(Ink.text2).lineLimit(4).truncationMode(.middle)
            }
        case .nothingCopied: Text(t("Salin teks dulu, baru klik lagi.")).font(.awet(14, .medium)).foregroundStyle(Ink.text)
        case .tooLong: Text(t("Teksnya kepanjangan buat kode QR.")).font(.awet(14, .medium)).foregroundStyle(Ink.text)
        }
    }

    private func done(_ words: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(words).font(.awet(26, .semibold)).foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.7)
            HStack(spacing: 6) {
                Icon(.check, size: 15).foregroundStyle(Ink.water)
                Text(t("Kesalin")).font(.awet(13, .medium)).foregroundStyle(Ink.text2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func name(_ tool: Tool) -> String {
        switch tool {
        case .color: t("Warna")
        case .plain: t("Teks polos")
        case .code: t("Kode QR")
        }
    }

    private func tip(_ tool: Tool) -> String {
        switch tool {
        case .color: t("Ambil warna dari layar")
        case .plain: t("Buang gaya huruf dari teks yang disalin")
        case .code: t("Jadiin teks yang disalin kode QR")
        }
    }
}

extension Color {
    init(_ picked: PickedColor) { self.init(.sRGB, red: picked.red, green: picked.green, blue: picked.blue) }
}
