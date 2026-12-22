import Foundation

/// Builds the single shell script handed to one administrator prompt.
///
/// Every path, label and package id is one single-quoted shell word. Root-owned
/// items are never deleted: they move to a unique name in the Trash of their
/// own volume and ownership goes to the user (or root when restoring). A job is
/// stopped only when `launchctl print` says it is loaded; an unloaded job skips
/// the stop and still moves its plist. A loaded job that fails to stop keeps
/// its plist while the other items keep going.
enum AdminScriptBuilder {

    static func build(
        moves: [AdminMove],
        receiptIDs: [String],
        tools: AppEnvironment.RuntimeTools,
        chownUID: uid_t
    ) -> String? {
        let safeReceipts = receiptIDs.filter { isSafePackageID($0) }
        guard !moves.isEmpty || !safeReceipts.isEmpty else { return nil }
        var lines: [String] = []
        if !moves.isEmpty {
            lines.append("move_failed=0")
        }
        for move in moves {
            let moveCommand = command(
                executable: tools.mv,
                arguments: ["-n", "--"],
                paths: [move.source.path, move.destination.path]
            )
            let chownCommand = command(
                executable: tools.chown,
                arguments: ["-R", "-h", String(chownUID)],
                paths: [move.destination.path]
            )
            let moveLine = "\(moveCommand) && \(chownCommand) || move_failed=1"
            if let target = move.bootoutTarget, !target.isEmpty {
                let printCommand = command(executable: tools.launchctl, arguments: ["print"], paths: [target])
                let bootoutCommand = command(executable: tools.launchctl, arguments: ["bootout"], paths: [target])
                lines.append("if ! \(printCommand) >/dev/null 2>&1 || \(bootoutCommand); then \(moveLine); fi")
            } else {
                lines.append(moveLine)
            }
        }
        for packageID in safeReceipts {
            let forget = command(executable: tools.pkgutil, arguments: ["--forget"], paths: [packageID])
            lines.append("if [ \"$move_failed\" = 0 ]; then \(forget) || exit 1; fi")
        }
        if !moves.isEmpty {
            lines.append("if [ \"$move_failed\" != 0 ]; then exit 1; fi")
        }
        return lines.joined(separator: "\n")
    }

    /// Every word, including the executable path, is a single shell word.
    private static func command(executable: String, arguments: [String], paths: [String]) -> String {
        ShellQuoting.command(
            executable: ShellQuoting.singleQuoted(executable),
            arguments: arguments,
            paths: paths
        )
    }

    /// A package id cannot start with a dash: pkgutil has no `--` separator,
    /// so `--forget -foo` would be parsed as another option.
    static func isSafePackageID(_ id: String) -> Bool {
        guard !id.isEmpty, !id.hasPrefix("-"), !id.contains("\0") else { return false }
        return !id.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }
}
