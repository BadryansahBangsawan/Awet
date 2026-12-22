import Foundation
import Testing
@testable import AwetMonitor

/// The wait of macOS (`waitUntilExit`) can miss the end of a process another thread started. Then the page that asked
/// waits for good. Many short commands side by side make that happen within a second.
@Test func everyCommandComesToAnEnd() async {
    let done = await withTaskGroup(of: Int.self) { group in
        for _ in 0..<12 {
            group.addTask {
                var ended = 0
                for _ in 0..<60 where await CommandRunner.run("/usr/bin/true", [], timeout: 20).succeeded { ended += 1 }
                return ended
            }
        }
        return await group.reduce(0, +)
    }
    #expect(done == 720)
}
