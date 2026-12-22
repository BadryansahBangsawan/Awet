import AwetCore
import SwiftUI

/// Search with a clear button. `.large` is the one in the search card, `.small` sits above lists.
public struct SearchField: View {
    public enum Size: Sendable { case small, large }
    @Binding private var text: String
    private let label: String
    private let size: Size
    private let focusOnAppear: Bool
    private let onSubmit: () -> Void
    private let onClose: (() -> Void)?
    @FocusState private var focused: Bool

    /// `onClose` keeps the cross visible while the field is empty and calls this instead of clearing.
    public init(
        text: Binding<String>, label: String, size: Size = .small, focusOnAppear: Bool = false,
        onSubmit: @escaping () -> Void = {}, onClose: (() -> Void)? = nil
    ) {
        _text = text
        self.label = label
        self.size = size
        self.focusOnAppear = focusOnAppear
        self.onSubmit = onSubmit
        self.onClose = onClose
    }

    public var body: some View {
        let large: Bool = size == .large
        HStack(spacing: large ? 11 : 8) {
            Icon(.search, size: large ? 20 : 16, color: large ? .ink : .ink2)
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(large ? .value : .body13)
                .foregroundStyle(Color.ink)
                .tint(.float)
                .focused($focused)
                .onSubmit(onSubmit)
                .accessibilityLabel(label)
            if onClose != nil || !text.isEmpty {
                RoundButton(.x, label: text.isEmpty ? t("Tutup") : t("Hapus tulisan"), size: large ? 28 : 22, look: large ? .card : .inset) {
                    if let onClose, text.isEmpty { onClose() } else { text = "" }
                }
            }
        }
        .padding(.horizontal, large ? 16 : 11)
        .frame(height: large ? 48 : 34)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: large ? 16 : 11, style: .circular))
        .overlay { FocusRing(visible: focused && !large, radius: 11) }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onAppear { if focusOnAppear { focused = true } }
    }
}
