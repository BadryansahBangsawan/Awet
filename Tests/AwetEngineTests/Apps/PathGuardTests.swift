import Foundation
import Testing
import AwetCore
@testable import AwetEngine

@MainActor
@Test func pathGuardRefusesUnsafePathsAndInvalidAppIdentity() throws {
    let fixture = try Fixture()
    let safe = try fixture.writeFile("home/Library/Caches/safe.txt")
    #expect(PathGuard.refusal(for: safe.path, env: fixture.env) == nil)

    let real = try fixture.createDirectory("home/Library/Caches/real")
    let link = fixture.url("home/Library/Caches/link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    let viaLink = link.appendingPathComponent("file")
    let newline = fixture.url("home/Library/Caches/bad\nname")
    let blankName = fixture.url("home/Library/Caches/   ")

    let unsafe = [
        "/",
        "/Library",
        "/Applications",
        fixture.env.home.path,
        "~/Library/Application Support",
        "",
        "..",
        viaLink.path,
        newline.path,
        blankName.path,
    ]
    for path in unsafe {
        #expect(PathGuard.refusal(for: path, env: fixture.env) != nil, "expected refusal for \(path)")
    }

    let badApps = [
        AppInfo(url: fixture.url("Applications/Fixture.app"), bundleID: "", name: "Fixture", version: "1"),
        AppInfo(url: fixture.url("Applications/Fixture.app"), bundleID: "com.example.fixture", name: "", version: "1"),
        AppInfo(url: fixture.url("Applications/Safari.app"), bundleID: "com.apple.Safari", name: "Safari", version: "1"),
        AppInfo(url: fixture.url("Applications/Awet.app"), bundleID: "com.awet.app", name: "Awet", version: "1"),
    ]
    for app in badApps {
        #expect(PathGuard.refusal(for: safe.path, env: fixture.env, app: app) != nil)
    }

    let forbidden = try fixture.writeFile("home/Library/Caches/com.apple.something")
    #expect(PathGuard.refusal(for: forbidden.path, env: fixture.env) != nil)
}
