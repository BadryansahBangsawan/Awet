import AwetCore
import AwetUI
import SwiftUI

struct WatchPage: View {
    let model: IslandModel
    @State private var words = ""
    @State private var problem: String?
    @Environment(\.isStill) private var isStill
    private var watch: WatchModel { model.models.watch }

    var body: some View {
        HStack(spacing: 20) {
            hero
            VStack(alignment: .leading, spacing: 6) {
                field
                if let problem {
                    Text(problem).font(.awet(13, .medium)).foregroundStyle(Ink.text2).padding(.horizontal, 14).frame(maxHeight: .infinity, alignment: .top)
                } else if watch.items.isEmpty {
                    Spacer(minLength: 0)
                } else {
                    PageList(model: model, items: watch.items, visible: 3, open: open) { row($0) }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(height: 174)
    }

    private var trouble: Int { watch.items.filter { watch.states[$0.id]?.isTrouble == true }.count }

    private var hero: some View {
        let count = watch.items.count
        return PageHero(value: count == 0 ? t("Kosong") : trouble == 0 ? t("Aman") : "\(trouble)", detail: trouble > 0 ? t("bermasalah") : nil) {
            IslandVessel(
                .eye, size: 74, level: count == 0 ? 0 : trouble > 0 ? Double(trouble) / Double(count) : 0.8, color: trouble > 0 ? Ink.float : Ink.water)
        }
    }

    private var field: some View {
        let hint = t("Alamat web, folder, atau nama proses")
        let isFull = watch.items.count >= WatchModel.most
        return HStack(spacing: 4) {
            if isStill || isFull {
                Text(isFull ? t("Udah penuh, buang satu dulu") : hint).foregroundStyle(Ink.text2).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("", text: $words, prompt: Text(hint).foregroundStyle(Ink.text2))
                    .textFieldStyle(.plain).foregroundStyle(Ink.text).tint(Ink.float)
                    .onSubmit(add).onChange(of: words) { problem = nil }
                    .accessibilityLabel(hint)
            }
            IconButton(icon: .folderOpen, tip: t("Pilih folder"), size: 32) { model.pickWatchedFolder() }.disabled(isFull)
            IconButton(icon: .plus, tip: t("Pantau"), size: 32, prominent: !words.isEmpty, action: add).disabled(isFull)
        }
        .font(.awet(14, .medium)).lineLimit(1)
        .padding(.leading, 14).padding(.trailing, 4)
        .frame(height: 40)
        .background(Capsule().fill(Ink.tank))
    }

    private func add() {
        switch WatchWords.read(words) {
        case .target(let target):
            withAnimation(Motion.settle) { watch.add(target) }
            words = ""
        case .needsHTTPS: problem = t("Pakai alamat https ya. Alamat http cuma bisa buat Mac ini sendiri.")
        case .nothing: if !words.isEmpty { problem = t("Alamatnya nggak kebaca.") }
        }
    }

    private func open(_ item: Watched) {
        switch (item.target, watch.states[item.id]) {
        case (.web(let page), _): NSWorkspace.shared.open(page)
        case (.folder(let folder), .some(let state)) where state != .missing: NSWorkspace.shared.open(folder)
        default: watch.again(item)
        }
    }

    private func row(_ item: Watched) -> some View {
        let state = watch.states[item.id] ?? .checking
        return PageRow(title: item.name, fact: words(state), tip: tip(item, state), action: { open(item) }) {
            Icon(icon(item.target), size: 18).foregroundStyle(state.isTrouble ? Ink.floatText : Ink.text2)
        } extra: {
            IconButton(icon: .x, tip: t("Berhenti mantau %@", item.name), size: 32) { withAnimation(Motion.settle) { watch.remove(item) } }
        }
    }

    private func icon(_ target: Watched.Target) -> IconName {
        switch target {
        case .folder: .folder
        case .web: .link
        case .process: .cpu
        }
    }

    private func words(_ state: WatchState) -> String {
        switch state {
        case .checking: t("Dicek...")
        case .quiet: t("Belum berubah")
        case .running: t("Jalan")
        case .up: t("Nyala")
        case .changed(let date): t("Berubah %@", Fmt.clock(date))
        case .down(let date): t("Mati %@", Fmt.clock(date))
        case .ended(let date): t("Selesai %@", Fmt.clock(date))
        case .missing: t("Nggak ketemu")
        case .offline: t("Nggak ada internet")
        }
    }

    private func tip(_ item: Watched, _ state: WatchState) -> String {
        switch item.target {
        case .web: t("Buka di browser")
        case .folder: state == .missing ? t("Cari lagi") : t("Buka folder")
        case .process: t("Cari lagi")
        }
    }
}
