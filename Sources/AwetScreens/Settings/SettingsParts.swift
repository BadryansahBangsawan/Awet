import AwetCore
import AwetUI
import SwiftUI

/// Back button and name, in place of the tabs. Escape goes back too.
struct BackHeader: View {
    let title: String
    @Environment(Navigator.self) private var navigator: Navigator

    var body: some View {
        HStack(spacing: 10) {
            RoundButton(.arrowLeft, label: t("Kembali"), size: 36) { navigator.open(.settings, page: "main") }
                .keyboardShortcut(.cancelAction)
            Text(title).font(.awet(15)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
        }
    }
}

/// One object on a shelf, a sentence and the ways forward, in the middle of a page.
struct CenterStage<Object: View, Actions: View>: View {
    let title: String
    var detail: String = ""
    @ViewBuilder var object: Object
    @ViewBuilder var actions: Actions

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
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 440)
            .accessibilityElement(children: .combine)
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
