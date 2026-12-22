import AwetCore

extension IslandPage {
    /// Pages the island can draw today. The rest are not offered.
    public static let available: Set<IslandPage> = IslandPage.initial.union([.controls])
}
