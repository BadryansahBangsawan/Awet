import AwetCore

extension IslandPage {
    /// Pages the island can draw today. Only `initial` is on until the user chooses more.
    public static let available = Set(IslandPage.allCases)
}
