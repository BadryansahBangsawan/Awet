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

    init(_ text: String, actions: [BubbleAction] = [], isOpenEnded: Bool = false) {
        id = UUID()
        self.text = text
        self.actions = actions
        self.isOpenEnded = isOpenEnded
    }
}
