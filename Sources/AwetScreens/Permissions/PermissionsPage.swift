import AwetCore
import AwetUI
import SwiftUI

/// Setelan, Izin.
struct PermissionsPage: View {
    @Environment(\.services) private var services: AppServices
    var body: some View { PermissionsHost(services: services) }
}

private struct PermissionsHost: View {
    @Environment(\.roomSize) private var roomSize: CGSize
    @State private var model: PermissionsModel
    init(services: AppServices) { _model = State(initialValue: PermissionsModel(services: services)) }

    var body: some View {
        PermissionGrid(model: model, size: roomSize)
            .roomHeader { BackHeader(title: t("Izin")) }
    }
}
