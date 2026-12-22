import Foundation

/// Builds POSIX shell commands and the AppleScript sources that run them.
///
/// A path crosses two escaping layers before `/bin/sh` sees it:
/// 1. shell quoting makes the path one literal shell word;
/// 2. AppleScript string-literal escaping lets that command line sit inside
///    `do shell script "..."`.
enum ShellQuoting {
    /// Wraps a value as a single shell word.
    static func singleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// AppleScript source that runs a shell command line; the caller adds the
    /// privilege clause.
    static func appleScript(running shellCommand: String) -> String {
        let literal = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(literal)\""
    }
}