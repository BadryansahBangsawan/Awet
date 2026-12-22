import AwetUI
import SwiftUI

/// One large object on a shelf, a sentence and one way forward, as on the empty and permission screens.
struct BigState: View {
    let object: Vessel
    let title: String
    var detail = ""
    var button = ""
    var icon: IconName?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 0) {
                object
                Shelf().frame(width: 300)
            }
            VStack(spacing: 3) {
                Text(title).font(.awet(20)).foregroundStyle(Color.ink)
                if !detail.isEmpty { Text(detail).font(.note).foregroundStyle(Color.ink2) }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 380)
            .accessibilityElement(children: .combine)
            if let action { PillButton(button, icon: icon, width: 220, action: action) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
