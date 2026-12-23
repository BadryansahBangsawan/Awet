import AwetUI
import SwiftUI

/// Step 2: every permission at once. The user may go on without giving any.
struct WelcomePermissions: View {
    let model: PermissionsModel
    let size: CGSize

    var body: some View {
        PermissionGrid(model: model, size: CGSize(width: 684, height: 440))
            .frame(width: size.width)
            .offset(y: 66 + (size.height - Metrics.windowSize.height) / 2)
    }
}
