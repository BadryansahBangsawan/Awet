import Foundation
import Testing
@testable import AwetCore

// `L10n` is process-wide and other tests expect Indonesian, so every language switch runs in its own process.

@Test func numbersAndTextFollowEnglishWhenEnglishIsChosen() async {
    await #expect(processExitsWith: .success) {
        L10n.load("en")
        #expect(t("Batal") == "Cancel")
        #expect(t("Kuras %@?", "cache") == "Drain cache?")
        #expect(Fmt.bytes(17_800_000_000) == "17.8 GB")
        #expect(Fmt.clock(minute: 860) == "14:20")
        #expect(Fmt.duration(7800) == "2h 10m")
    }
}

@Test func switchingBackToIndonesianRestoresItsStyle() async {
    await #expect(processExitsWith: .success) {
        L10n.load("en")
        L10n.load("id")
        #expect(t("Batal") == "Batal")
        #expect(Fmt.bytes(17_800_000_000) == "17,8 GB")
        #expect(Fmt.clock(minute: 860) == "14.20")
    }
}

/// A Mac in an unsupported language gets English; text and numbers must never disagree.
@Test func numbersStayIndonesianWhenTheStringsCannotBeRead() async {
    await #expect(processExitsWith: .success) {
        L10n.load("en", from: URL(fileURLWithPath: "/nonexistent"))
        #expect(L10n.code == "id")
        #expect(t("Batal") == "Batal")
        #expect(Fmt.bytes(17_800_000_000) == "17,8 GB")
    }
}

@Test func everyTextHasAnEnglishEntry() throws {
    let script = AwetResources.folder.deletingLastPathComponent().appendingPathComponent("scripts/strings.py")
    let check = Process()
    check.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    check.arguments = ["python3", script.path]
    let output = Pipe()
    check.standardOutput = output
    try check.run()
    let report = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    check.waitUntilExit()
    #expect(check.terminationStatus == 0, "\(report)")
}
