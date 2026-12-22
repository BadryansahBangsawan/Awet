import AwetCore
import AwetUI
import SwiftUI

struct NotesPage: View {
    let model: IslandModel
    private var note: NoteModel { model.models.note }
    @State private var isCopied = false
    @FocusState private var isWriting: Bool
    @Environment(\.isStill) private var isStill

    var body: some View {
        Group {
            switch note.state {
            case .loading: PageNote(text: t("Lagi buka catatan..."))
            case .unreadable:
                PageNote(text: t("Catatannya nggak kebaca. Filenya nggak saya sentuh."), button: t("Lihat filenya")) {
                    NSWorkspace.shared.activateFileViewerSelecting([.applicationSupportDirectory.appending(path: "Awet/catatan.txt")])
                }
            case .ready: paper
            }
        }
        .frame(height: 174)
    }

    private var paper: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Ink.card)
            if note.text.isEmpty {
                Text(t("Tulis apa aja...")).font(Self.font).foregroundStyle(Ink.text2).padding(.horizontal, 19).padding(.vertical, 14)
                    .accessibilityHidden(true)
            }
            if isStill {
                Text(note.text).font(Self.font).lineSpacing(3).foregroundStyle(Ink.text).padding(.horizontal, 19).padding(.vertical, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
            } else {
                TextEditor(text: Binding { note.text } set: { note.write($0) })
                    .font(Self.font).lineSpacing(3).foregroundStyle(Ink.text).tint(Ink.float)
                    .scrollContentBackground(.hidden).scrollIndicators(.never)
                    .focused($isWriting)
                    .padding(.leading, 14).padding(.trailing, 44).padding(.vertical, 14)
                    .accessibilityLabel(t("Catatan"))
            }
            VStack(alignment: .trailing) {
                if !note.text.isEmpty {
                    IconButton(icon: isCopied ? .check : .copy, tip: t("Salin semua"), size: 34) {
                        note.copy()
                        isCopied = true
                    }
                }
                Spacer(minLength: 0)
                if note.isUnsaved {
                    Button { note.save() } label: {
                        HStack(spacing: 6) {
                            Icon(.triangleAlert, size: 15)
                            Text(t("Belum kesimpan. Coba lagi"))
                        }
                        .font(.awet(12, .semibold)).foregroundStyle(Ink.onLight)
                        .padding(.horizontal, 10).frame(height: 28).background(Capsule().fill(Ink.text))
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
        .onAppear {
            isWriting = true
            model.keepsVerticalSwipe = true
        }
        .onDisappear { model.keepsVerticalSwipe = false }
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.4))
            isCopied = false
        }
    }

    private static let font = Font.awet(15, .medium)
}
