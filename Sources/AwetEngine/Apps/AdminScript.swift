import Foundation

/// Builds the single shell script handed to one administrator prompt.
///
/// Only fixed executables and fixed flag words are ever concatenated without
/// quoting. Every path, label and package id is a single-quoted argument;
/// `/bin/rm` gets `--` before its paths so a leading dash stays a file name.
enum AdminScriptBuilder {

    static func build(
        bootouts: [String],
        removalPaths: [String],
        receiptIDs: [String],
        tools: AppEnvironment.RuntimeTools
    ) -> String? {
        var lines: [String] = []

        // A failed bootout or removal must stop the script before the next
        // irreversible step: no plist removal after a failed stop, and no
        // receipt forgotten while its files remain.
        if !bootouts.isEmpty || !removalPaths.isEmpty || !receiptIDs.isEmpty {
            lines.append("set -e")
        }
        for target in bootouts where !target.isEmpty {
            lines.append(command(
                executable: tools.launchctl,
                arguments: ["bootout"],
                paths: [target]
            ))
        }
        if !removalPaths.isEmpty {
            lines.append(command(
                executable: tools.rm,
                arguments: ["-rf", "--"],
                paths: removalPaths
            ))
        }
        let safeReceipts = receiptIDs.filter { isSafePackageID($0) }
        if !safeReceipts.isEmpty {
            lines.append(command(
                executable: tools.pkgutil,
                arguments: ["--forget"],
                paths: safeReceipts
            ))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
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
