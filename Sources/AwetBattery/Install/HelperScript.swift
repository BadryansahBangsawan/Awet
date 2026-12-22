import Foundation

/// The exact text that runs as administrator. Pure, so every line can be tested without running it.
enum HelperScript {
    static let program = "/Library/PrivilegedHelperTools/com.awet.helper"
    static let plist = "/Library/LaunchDaemons/com.awet.helper.plist"
    static let folder = "/Library/Application Support/Awet"
    private static let service = "system/com.awet.helper"

    /// Exit codes the app turns into a sentence.
    static let changedFile = 65, notStarted = 66, notRestored = 67

    static let plistText = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>com.awet.helper</string>
            <key>ProgramArguments</key><array><string>\(program)</string></array>
            <key>MachServices</key><dict><key>com.awet.helper</key><true/></dict>
            <key>AssociatedBundleIdentifiers</key><array><string>com.awet.app</string></array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><true/>
            <key>ProcessType</key><string>Interactive</string>
            <key>ExitTimeOut</key><integer>15</integer>
        </dict>
        </plist>

        """

    /// `sha256` is of the file the app checked. The copy is compared with it after it is out of the user's reach, so
    /// swapping the file while the password dialog is open gains nothing. A failed check leaves the old helper running.
    static func install(from source: String, sha256: String) -> String? {
        guard isPlainPath(source), sha256.count == 64, sha256.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }
        return """
            set -eu
            umask 022
            /bin/mkdir -p /Library/PrivilegedHelperTools
            /bin/rm -f \(program).new
            /bin/cp -X \(quoted(source)) \(program).new
            /usr/sbin/chown root:wheel \(program).new
            /bin/chmod 755 \(program).new
            if [ "$(/usr/bin/shasum -a 256 \(program).new | /usr/bin/cut -c 1-64)" != \(quoted(sha256.lowercased())) ]; then
              /bin/rm -f \(program).new
              exit \(changedFile)
            fi
            /usr/bin/printf '%s' \(quoted(plistText)) > \(plist)
            /usr/sbin/chown root:wheel \(plist)
            /bin/chmod 644 \(plist)
            /bin/launchctl bootout \(service) 2>/dev/null || true
            /bin/mv -f \(program).new \(program)
            /bin/launchctl enable \(service)
            \(start(failure: notStarted))
            """
    }

    /// Charging is restored twice: by the helper when it is stopped, and by a fresh run of it that checks the keys.
    static let remove = """
        set -eu
        /bin/launchctl bootout \(service) 2>/dev/null || true
        if [ -x \(program) ] && ! \(program) --restore; then
          \(start(failure: notRestored).replacingOccurrences(of: "\n", with: "\n  "))
          exit \(notRestored)
        fi
        /bin/rm -f \(program) \(plist)
        /bin/rm -rf \(quoted(folder))
        """

    /// The old helper may still be leaving, and launchd refuses a second one until it is gone.
    private static func start(failure: Int) -> String {
        """
        tries=0
        until /bin/launchctl bootstrap system \(plist) 2>/dev/null; do
          tries=$((tries + 1))
          [ "$tries" -lt 20 ] || exit \(failure)
          /bin/sleep 1
        done
        """
    }

    /// One AppleScript statement that shows the system's password dialog.
    static func appleScript(running shell: String, prompt: String) -> String {
        "do shell script \(appleQuoted(shell)) with prompt \(appleQuoted(prompt)) with administrator privileges"
    }

    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    private static func appleQuoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func isPlainPath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }
}
