import Testing
@testable import AwetApp

@Test func snapshotsAreIndonesianUnlessAnotherLanguageIsAsked() {
    #expect(LaunchOptions(["Awet", "--snapshot", "setelan", "a.png"]).snapshot?.language == "id")
    let english = LaunchOptions(["Awet", "--snapshot", "setelan", "a.png", "--language", "en"]).snapshot
    #expect(english?.language == "en")
    #expect(english?.name == "setelan")
}
