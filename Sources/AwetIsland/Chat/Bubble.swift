import AwetCore
import Foundation

struct BubbleAction: Identifiable {
    let id = UUID()
    var title: String
    var isPrimary = false
    var run: @MainActor () -> Void
}

/// What the mascot says. `spoken` counts the letters that are typed out so far.
struct Bubble: Identifiable {
    let id: UUID
    var text: String
    var actions: [BubbleAction]
    /// The answer is still coming in.
    var isOpenEnded: Bool
    /// The news this bubble tells. It goes away when the news is over.
    var news: News?
    /// The setups to pick from, and the one in use.
    var setups: [BubbleSetup] = []
    var active: UUID?
    /// The apps of the setup that is offered.
    var logos: [AppReference] = []
    var offerID: SetupOffer.ID?
    var pick: @MainActor (UUID) -> Void = { _ in }

    init(_ text: String, actions: [BubbleAction] = [], isOpenEnded: Bool = false) {
        id = UUID()
        self.text = text
        self.actions = actions
        self.isOpenEnded = isOpenEnded
    }
}

struct BubbleSetup: Identifiable {
    var id: UUID
    var name: String
    var symbol: String
    var logos: [AppReference]

    init(_ setup: WorkSetup) {
        (id, name, symbol) = (setup.id, setup.name, setup.symbol)
        var seen: Set<String> = []
        logos = setup.items.compactMap { item -> AppReference? in
            switch item.content {
            case .app(let app): app
            case .website(_, let browser): browser
            case .file(_, let app): app
            case .command(_, _, let terminal): terminal
            case .folder: nil
            }
        }.filter { seen.insert($0.bundleID.lowercased()).inserted }
    }
}
