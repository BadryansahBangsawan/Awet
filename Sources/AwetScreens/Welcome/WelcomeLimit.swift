import AwetCore
import AwetUI
import SwiftUI

/// Step 3: hang the float where charging should stop, or take one of three ready limits.
struct WelcomeLimit: View {
    let model: WelcomeModel
    let size: CGSize
    @State private var arrived = false
    @Environment(\.isStill) private var isStill: Bool

    private var choices: [(limit: Int, kind: VesselKind, place: String)] {
        [(60, .house, t("Rumah")), (80, .briefcaseBusiness, t("Kerja")), (100, .plane, t("Jalan"))]
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Tank(
                level: arrived || isStill ? Double(model.limit) : 0, label: t("Batas ngecas"), spoken: "\(model.limit)%",
                number: TankNumber("\(model.limit)", size: 140), showsScale: true, floats: floats
            )
            .frame(width: size.width - 124, height: size.height - 278)
            .offset(x: 62, y: 56)
            HStack(spacing: 20) {
                ForEach(choices, id: \.limit) { choice in
                    tile(choice.limit, choice.kind, choice.place)
                }
            }
            .frame(width: size.width)
            .offset(y: size.height - 208)
            if let error = model.limitError {
                Text(error)
                    .font(.awet(12, .medium))
                    .foregroundStyle(Color.floatText)
                    .frame(width: size.width, height: 16)
                    .offset(y: size.height - 100)
            }
        }
        .onAppear { arrived = true }
    }

    private var floats: [TankFloat] {
        [
            TankFloat(id: "limit", value: Double(model.limit), range: 50...100, label: t("Batas ngecas")) {
                await model.set(limit: Int($0))
            },
            TankFloat(
                id: "resume", value: Double(model.resume), range: 20...98, label: t("Mulai ngecas lagi"),
                size: CGSize(width: 32, height: 16)
            ) { await model.set(resume: Int($0)) },
        ]
    }

    private func tile(_ limit: Int, _ kind: VesselKind, _ place: String) -> some View {
        let isOn: Bool = model.limit == limit
        return ShelfTile(
            "\(limit)%", titleColor: isOn ? .ink : .ink2, size: CGSize(width: 150, height: 126),
            objectSize: CGSize(width: 74, height: 74), label: "\(place), \(limit)%",
            action: { Task { await model.set(limit: limit, resume: limit - 10) } }
        ) {
            Vessel(kind, size: 74, level: isOn ? Double(limit) : 0, limit: isOn ? Double(limit) : nil)
        }
        .overlay(alignment: .top) {
            Shelf(color: .ink)
                .scaleEffect(x: isOn ? 1 : 0)
                .opacity(isOn ? 1 : 0)
                .offset(y: 78)
                .allowsHitTesting(false)
                .motion(Motion.slide, value: isOn)
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
