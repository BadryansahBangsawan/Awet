import AwetCore
import AwetUI
import SwiftUI

/// A pool for each setup: click opens it, the orange button says it is done.
struct SetupsPage: View {
    let model: IslandModel
    @Environment(\.isStill) private var isStill

    var body: some View {
        let setups = model.services.setups.setups
        if setups.isEmpty {
            PageNote(text: t("Belum ada setup"), button: t("Bikin setup")) { model.leave(for: "setup") }
        } else {
            ScrollViewReader { scroll in
                // A picture draws no scroll view.
                if isStill {
                    row(setups).frame(width: 588, alignment: .leading).clipped()
                } else {
                    ScrollView(.horizontal) { row(setups) }
                        .scrollIndicators(.never)
                        .onChange(of: model.keys.index) { _, index in if let index { scroll.scrollTo(index) } }
                }
            }
            .frame(height: 172)
            .onAppear {
                model.keys.select(count: setups.count) { index in
                    let now = model.services.setups.setups
                    if now.indices.contains(index) { open(now[index].id) }
                }
            }
        }
    }

    private func row(_ setups: [WorkSetup]) -> some View {
        HStack(spacing: 12) {
            ForEach(Array(setups.enumerated()), id: \.element.id) { index, setup in
                SetupCardTile(
                    setup: setup, isActive: model.services.setups.activeID == setup.id,
                    isSelected: model.keys.index == index, open: { open(setup.id) }, finish: finish
                )
                .id(index)
            }
        }
        .fixedSize()
    }

    private func open(_ id: UUID) {
        model.close()
        Task { await SetupLaunch.open(id, model.services.setups) { model.openMainWindow($0) } }
    }

    private func finish() {
        Task { if await !model.services.setups.finish() { model.openMainWindow("setup") } }
    }
}

private struct SetupCardTile: View {
    let setup: WorkSetup
    let isActive: Bool
    let isSelected: Bool
    let open: () -> Void
    let finish: () -> Void
    @State private var hovering = false

    var body: some View {
        let logos = BubbleSetup(setup).logos
        Button(action: open) {
            Filling(level: isActive ? 0.55 : 0.2) { level in
                ZStack(alignment: .bottom) {
                    Ink.tank
                    WaterShape(level: level, wave: 4).fill(Ink.water)
                    SetupLogos(apps: logos, size: 30, spacing: 8)
                        .offset(y: -(172 * level - 14) - (hovering ? 4 : 0))
                    WaterShape(level: level, wave: 4).fill(Ink.water.opacity(0.62)).allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 7) {
                    SetupGlyph(symbol: setup.symbol, color: Ink.text)
                    Text(setup.name).font(.awet(14)).foregroundStyle(Ink.text).lineLimit(1)
                }
                .padding(12)
            }
            .frame(width: 138, height: 172)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .circular))
            .overlay { if isSelected { RoundedRectangle(cornerRadius: 16, style: .circular).strokeBorder(Ink.float, lineWidth: 2) } }
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .accessibilityLabel(t("Buka %@", setup.name))
        .accessibilityValue(isActive ? t("Lagi dipakai") : "")
        .overlay(alignment: .bottomTrailing) {
            if isActive {
                Button(action: finish) {
                    Icon(.square, size: 12, color: Ink.onWater).frame(width: 28, height: 28).background(Ink.float, in: Circle())
                }
                .buttonStyle(PressStyle())
                .help(t("Selesai"))
                .accessibilityLabel(t("Selesai, %@", setup.name))
                .padding(10)
            }
        }
    }
}
