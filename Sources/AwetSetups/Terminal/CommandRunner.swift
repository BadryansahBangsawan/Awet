import AwetCore
import Foundation

/// Hands a command to a terminal as a script file the terminal opens like any document, so no permission is needed and
/// every terminal is treated the same. The script is the same text every time; folder and command lie next to it as
/// data, so nothing the user typed is ever pasted into shell or AppleScript text.
///
/// The script takes the command file away before it runs it. That makes one opening one run, also when the terminal
/// brings its old windows back, and tells Awet that the terminal really took it.
struct CommandRunner: Sendable {
    let folder: URL
    let apps: any AppControl
    let clock: any SetupClock

    static let script = #"""
        #!/bin/zsh -f
        # Written by Awet. The folder and the command are data in the files next to this one.
        here=${0:A:h}
        main() {
          local folder command shell=${SHELL:-/bin/zsh}
          IFS= read -r -d '' folder < "$here/folder" || exit 1
          IFS= read -r -d '' command < "$here/command" || exit 1
          rm -f -- "$here/command" || exit 1
          print -r -- $$ > "$here/pid"
          # Control-C ends the command, not this window.
          trap ':' INT
          if cd -- "$folder"; then
            AWET_COMMAND=$command "$shell" -l -i -c 'eval " $AWET_COMMAND"'
          fi
          rm -rf -- "$here"
          exec "$shell" -l -i
        }
        main
        """# + "\n"

    private func place(_ item: UUID) -> URL { folder.appendingPathComponent(item.uuidString) }

    /// The command from an earlier opening is still going, or is about to start.
    func isRunning(_ item: UUID) -> Bool {
        let place = place(item)
        if let text = try? String(contentsOf: place.appendingPathComponent("pid"), encoding: .utf8),
            let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            // The number may belong to another process by now.
            return ProcessTable.arguments(of: pid)?.contains { $0.contains(item.uuidString) } == true
        }
        let written = try? FileManager.default.attributesOfItem(atPath: place.appendingPathComponent("command").path)[.creationDate] as? Date
        return written.map { abs(clock.now.timeIntervalSince($0)) < 30 } ?? false
    }

    /// Removes what no terminal took, so an old command cannot start later.
    func clean() {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for place in items where UUID(uuidString: place.lastPathComponent).map(isRunning) != true {
            try? FileManager.default.removeItem(at: place)
        }
    }

    func start(_ item: UUID, text: String, in directory: String, terminal: AppReference, at app: URL, wait: Double) async -> ItemOutcome {
        guard !text.contains("\0"), !directory.contains("\0"), directory.hasPrefix("/") else { return .failed(.refused) }
        let place = place(item), files = FileManager.default
        let script = place.appendingPathComponent("run.command"), command = place.appendingPathComponent("command")
        do {
            try? files.removeItem(at: place)
            try files.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data((directory + "\0").utf8).write(to: place.appendingPathComponent("folder"))
            try Data((text + "\0").utf8).write(to: command)
            try Data(Self.script.utf8).write(to: script)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            guard try await apps.run(script: script, in: app) else {
                try? files.removeItem(at: place)
                return .failed(.terminalRefuses(terminal.name))
            }
        } catch {
            try? files.removeItem(at: place)
            return .failed(.refused)
        }
        var waited = 0.0
        while files.fileExists(atPath: command.path) {
            // The terminal may still ask the user. If they agree later it runs, once.
            guard waited < wait, !Task.isCancelled else { return .failed(.tooSlow) }
            await clock.sleep(0.2)
            waited += 0.2
        }
        return .opened
    }
}
