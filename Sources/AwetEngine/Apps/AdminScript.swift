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

        for target in bootouts where !target.isEmpty {
            lines.append(ShellQuoting.command(
                executable: tools.launchctl,
                arguments: ["bootout"],
                paths: [target]
            ))
        }
        if !removalPaths.isEmpty {
            lines.append(ShellQuoting.command(
                executable: tools.rm,
                arguments: ["-rf", "--"],
                paths: removalPaths
            ))
        }
        let safeReceipts = receiptIDs.filter { isSafePackageID($0) }
        if !safeReceipts.isEmpty {
            lines.append(ShellQuoting.command(
                executable: tools.pkgutil,
                arguments: ["--forget"],
                paths: safeReceipts
            ))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// A package id cannot start with a dash: pkgutil has no `--` separator,
    /// so `--forget -foo` would be parsed as another option.
    static func isSafePackageID(_ id: String) -> Bool {
        guard !id.isEmpty, !id.hasPrefix("-"), !id.contains("\0") else { return false }
        return !id.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }
}
