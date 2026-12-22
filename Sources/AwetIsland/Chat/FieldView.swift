import AwetCore
import AwetUI
import SwiftUI

struct FieldView: View {
    @Bindable var chat: ChatModel
    @FocusState private var isFocused: Bool
    @Environment(\.isStill) private var isStill
    static let size = CGSize(width: 420, height: 48)

    var body: some View {
        HStack(spacing: 6) {
            ForEach(chat.services.agents.installedTools) { tool in
                let on = chat.services.agents.chatTool == tool
                round(tip: t("Suruh %@", tool.name), fill: on ? Ink.paper2 : .clear) {
                    BrandMark(tool).view(18, onLight: true)
                } action: { chat.services.agents.chatTool = tool }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            input
            if !chat.services.agents.installedTools.isEmpty { folder }
            round(tip: chat.isWorking ? t("Stop") : t("Kirim"), fill: Ink.float) {
                IconView(icon: chat.isWorking ? .close : .send, size: 18)
            } action: { chat.isWorking ? chat.stopWork() : chat.submit() }
            .opacity(chat.isWorking || !chat.draft.isEmpty || isStill ? 1 : 0.55)
        }
        .padding(5)
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(Ink.onWater)
        .background(Capsule().fill(Ink.paper))
        .overlay(Capsule().strokeBorder(Ink.onWater.opacity(isFocused ? 1 : 0.12), lineWidth: isFocused ? 2 : 1))
        .environment(\.colorScheme, .light)
        .onAppear { isFocused = true }
        .onExitCommand { chat.escape() }
    }

    @ViewBuilder
    private var input: some View {
        let hint = t("Suruh atau tanya apa aja")
        if isStill {
            Text(hint).font(.awet(15, .medium)).foregroundStyle(Ink.paperText2).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4)
        } else {
            TextField("", text: $chat.draft, prompt: Text(hint).foregroundStyle(Ink.paperText2))
                .textFieldStyle(.plain).font(.awet(15, .medium)).tint(Ink.float)
                .focused($isFocused)
                .onSubmit { chat.submit() }
                .disabled(chat.isWorking)
                .padding(.leading, 4)
                .accessibilityLabel(hint)
        }
    }

    private var folder: some View {
        let name = chat.services.agents.projectFolder?.lastPathComponent
        return round(tip: name.map { t("Kerja di %@. Klik buat ganti.", $0) } ?? t("Pilih folder proyek"), fill: .clear) {
            IconView(icon: .folder, size: 17).foregroundStyle(name == nil ? Ink.paperText2 : Ink.onWater)
        } action: {
            Task { if let url = await chat.pickFolder() { chat.services.agents.projectFolder = url } }
        }
    }

    private func round(
        tip: String, fill: Color, @ViewBuilder icon: () -> some View, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { icon().frame(width: 38, height: 38).background(Circle().fill(fill)) }
            .buttonStyle(PressStyle()).help(tip).accessibilityLabel(tip)
    }
}
