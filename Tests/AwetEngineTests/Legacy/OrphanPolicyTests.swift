import Testing
import Foundation
@testable import AwetEngine

/// The safety policy decides what may even be offered as a leftover.
@Suite(.serialized) final class OrphanPolicyTests {
    @Test func metadataAndSharedWebKitFoldersAreNeverOrphanCandidates() {
        let cases = [
            "\(home)/Library/HTTPStorages/.DS_Store",
            "\(home)/Library/WebKit/.DS_Store",
            "\(home)/Library/WebKit/LocalStorage",
            "\(home)/Library/Caches/org.swift.swiftpm",
        ]
        for path in cases {
            #expect(!(OrphanSafetyPolicy.isSafeCandidate(URL(fileURLWithPath: path))), "\(path) is Finder or WebKit metadata, not an app's leftover")
        }
        #expect(OrphanSafetyPolicy.isSafeCandidate(URL(fileURLWithPath: "\(home)/Library/Caches/com.example.goneapp")))
    }


    @Test func onlyTheExactSharedPathsAreExcluded() {
        #expect(OrphanSafetyPolicy.isSafeCandidate(URL(fileURLWithPath: "\(home)/Library/WebKit/com.example.goneapp")), "An app's own WebKit folder is still a leftover")
        #expect(OrphanSafetyPolicy.isSafeCandidate(URL(fileURLWithPath: "\(home)/Library/Caches/org.swift.swiftpm.extra")), "Only the toolchain's own cache is excluded, not a look-alike name")
        #expect(OrphanSafetyPolicy.isSafeCandidate(URL(fileURLWithPath: "\(home)/Library/Caches/com.example.goneapp")), "Ordinary app caches stay candidates")
    }
}
