import AwetCore
import Foundation
import Testing
@testable import AwetEngine

/// Old versions of developer tools: what is in use, asked for or running is never shown.
@MainActor
final class OldToolVersionTests {
    private let sandbox: TestSandbox
    private lazy var service = makeCleanupService(sandbox: sandbox, defaults: MemoryDefaults(), engineCategories: [])

    init() throws { sandbox = try TestSandbox() }
    deinit { sandbox.cleanUp() }

    private func place(_ path: String) -> URL { sandbox.home.appendingPathComponent(path) }

    private func write(_ text: String, _ path: String) throws {
        try FileManager.default.createDirectory(at: place(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: place(path))
    }

    private func rust(_ versions: [String], settings: String) throws {
        for version in versions { try makeFixtureFile(place(".rustup/toolchains/\(version)-aarch64-apple-darwin/bin/rustc")) }
        try write(settings, ".rustup/settings.toml")
    }

    private func claude(_ versions: [String], current: String) throws {
        for version in versions { try makeFixtureFile(place(".local/share/claude/versions/\(version)")) }
        let command = place(".local/bin/claude")
        try FileManager.default.createDirectory(at: command.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: command)
        try FileManager.default.createSymbolicLink(at: command, withDestinationURL: place(".local/share/claude/versions/\(current)"))
    }

    private var names: [String] { OldToolVersions(home: sandbox.home, executables: []).leftovers(rustVersions: []).map(\.name) }

    @Test func rustKeepsTheDefaultTheOverridesAndWhatMovesByItself() throws {
        try rust(
            ["1.88.0", "1.90.0", "1.99.1", "stable", "nightly", "nightly-2026-12-14"],
            settings: "version = \"12\"\ndefault_toolchain = \"1.90.0-aarch64-apple-darwin\"\n\n[overrides]\n\"/a/b\" = \"1.99.1-aarch64-apple-darwin\"\n")
        #expect(names == ["Rust 1.88.0", "Rust nightly-2026-12-14"])
    }

    @Test func rustKeepsWhatAProjectAsksFor() async throws {
        try rust(["1.70.0", "1.88.0", "1.90.0", "1.99.1"], settings: "default_toolchain = \"1.90.0-aarch64-apple-darwin\"\n")
        try write("[toolchain]\nchannel = \"1.88\" # as in CI\ncomponents = [\"clippy\"]\n", "Work/kerja/native/rust-toolchain.toml")
        try write("1.99.1\n", "Work/.worktrees/port/rust-toolchain")
        try write("1.70.0\n", "Work/kerja/node_modules/dep/rust-toolchain")
        await service.scan()
        #expect(service.items(.developer).isEmpty, "without project folders nobody knows which one is needed")

        #expect(service.addProjectFolder(place("Work")) == .added)
        await service.scan()
        await service.waitUntilRead()
        #expect(service.items(.developer).map(\.name) == ["Rust 1.70.0"])
    }

    @Test func withoutADefaultNobodyKnowsWhichRustIsOld() throws {
        try rust(["1.88.0", "1.90.0"], settings: "version = \"12\"\n")
        #expect(names.isEmpty)
    }

    @Test func claudeKeepsTheCurrentAndTheRunningVersion() throws {
        try claude(["2.1.9", "2.1.10", "2.1.11", "2.1.12"], current: "2.1.12")
        let running = place(".local/share/claude/versions/2.1.10").path
        let old = OldToolVersions(home: sandbox.home, executables: [running]).leftovers(rustVersions: [])
        #expect(old.count == 1)
        #expect(old.first?.places.map(\.lastPathComponent) == ["2.1.9", "2.1.11"])

        try FileManager.default.removeItem(at: place(".local/bin/claude"))
        #expect(names.isEmpty, "without its command nobody knows which one is current")
    }

    @Test func androidKeepsTheNewestToolsAndTheImagesOfTheEmulators() throws {
        for path in ["system-images/android-36/google_apis/arm64-v8a", "system-images/android-37.0/google_apis/arm64-v8a"] {
            try makeFixtureFile(place("Library/Android/sdk/\(path)/system.img"))
        }
        for version in ["9.1.1", "27.0.1", "28.2.1"] { try makeFixtureFile(place("Library/Android/sdk/ndk/\(version)/ndk-build")) }
        try write("path=\(place("Elsewhere/pixel.avd").path)\n", ".android/avd/pixel.ini")
        try write("abi.type=arm64-v8a\nimage.sysdir.1=system-images/android-36/google_apis/arm64-v8a/\n", "Elsewhere/pixel.avd/config.ini")
        #expect(names == [t("Emulator %@", "Android 37.0"), "Android NDK 9.1.1", "Android NDK 27.0.1"])
    }

    @Test func theyAreShownUntickedAndGoToTheTrash() async throws {
        try claude(["2.1.9", "2.1.10", "2.1.11"], current: "2.1.11")
        await service.scan()
        let items = service.items(.developer)
        #expect(items.map(\.suggested) == [false] && items.first?.paths.count == 2)

        // An update went back to an older version after the scan.
        try claude(["2.1.9", "2.1.10", "2.1.11"], current: "2.1.10")
        let result = await service.clean(items)

        #expect(result.trashed.keys.map(\.lastPathComponent) == ["2.1.9"])
        #expect(result.failures.count == 1)
        #expect(exists(place(".local/share/claude/versions/2.1.10")) && exists(place(".local/share/claude/versions/2.1.11")))
    }

    @Test func toolsOutsideTheHomeFolderBelongToTheRealUserOnly() {
        #expect(OldToolVersions(home: sandbox.home, executables: []).androidFolders.allSatisfy { $0.path.contains("/Library/Android/") })
    }
}
