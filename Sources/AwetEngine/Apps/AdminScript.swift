import Foundation
import AwetCore

/// One item the administrator step moves to the Trash.
struct AdminMove: Equatable {
    let source: URL
    let destination: URL
    /// The service that has to be stopped before the item moves.
    let service: String?
}

/// The single shell script behind one password prompt. It never deletes and never changes an owner: a move inside one
/// volume is one rename, so owners, rights and a power cut in the middle are all harmless.
///
/// Every path and label is one single-quoted word. The folders on the system side are checked by `SystemFolder` before; the
/// Trash can be swapped by any program of the user, so the script steps into it and works from there: once inside, a swap
/// of the name no longer matters. It answers with one line per step, `ok <name>` or `stop <name>`.
enum AdminScript {
    struct Uninstall {
        var moves: [AdminMove] = []
        /// Forgotten only when every move worked and the app is really gone.
        var records: [String] = []
        var app: URL?
        /// Reset while the app is still in place: macOS no longer knows the id afterwards.
        var permissionsOf: String?
    }

    static func uninstall(_ plan: Uninstall, tools: AppEnvironment.RuntimeTools, uid: uid_t) -> String {
        var lines = ["all=1"]
        if let id = plan.permissionsOf {
            let reset = command(
                tools.launchctl, ["asuser", String(uid), tools.sudo, "-u", "#\(uid)", tools.tccutil, "reset", "All", id])
            lines.append("\(reset) >/dev/null 2>&1 && echo 'ok permissions'")
        }
        for (index, move) in plan.moves.enumerated() {
            let trash = move.destination.deletingLastPathComponent()
            let folder = command(tools.stat, ["-f", "%d", move.source.deletingLastPathComponent().path])
            let rename = command(tools.mv, ["-n", "--", move.source.path, "./" + move.destination.lastPathComponent])
            let step = "( \(enter(trash)) && [ \"$(\(quoted(tools.stat)) -f %d .)\" = \"$(\(folder))\" ] && \(rename) )"
                + " && echo 'ok \(index)' || all=0"
            if let service = move.service {
                lines.append(stop(service, tools: tools))
                lines.append("if [ $s = 113 ]; then \(step); else echo 'stop \(index)'; all=0; fi")
            } else {
                lines.append(step)
            }
        }
        for id in plan.records where isSafeRecordID(id) {
            let gone = plan.app.map { "[ ! -e \(quoted($0.path)) ] && [ ! -L \(quoted($0.path)) ]" } ?? "true"
            lines.append(
                "[ $all = 1 ] && \(gone) && \(command(tools.pkgutil, ["--forget", id])) >/dev/null 2>&1 && echo \(quoted("ok record " + id))")
        }
        lines.append("exit 0")
        return lines.joined(separator: "\n")
    }

    /// Brings items back. What lies in the Trash may have been swapped since, so each item first goes into a folder only the
    /// system can open, and moves on only when it is still the very same file. Whatever does not arrive goes back to the Trash.
    static func restore(
        _ items: [(trashed: URL, original: URL, identity: FileIdentity)], staging: URL, tools: AppEnvironment.RuntimeTools
    ) -> String {
        var lines = ["\(command(tools.mkdir, ["-m", "700", staging.path])) || exit 1"]
        for (index, item) in items.enumerated() {
            let name = "./" + item.trashed.lastPathComponent
            let staged = staging.appendingPathComponent("item\(index)").path, original = quoted(item.original.path)
            let same = "[ \"$(\(command(tools.stat, ["-f", "%d:%i:%u:%g:%p", staged])))\" = \(quoted(item.identity.text)) ]"
            lines.append("""
                ( \(enter(item.trashed.deletingLastPathComponent())) && \(command(tools.mv, ["-n", "--", name, staged])) || exit 1
                if \(same) && [ ! -e \(original) ] && [ ! -L \(original) ]; then
                \(command(tools.mv, ["-n", "--", staged, item.original.path])) && echo 'ok \(index)'; fi
                if [ -e \(quoted(staged)) ] || [ -L \(quoted(staged)) ]; then \(command(tools.mv, ["-n", "--", staged, name])); fi )
                """)
        }
        lines.append(command(tools.rmdir, [staging.path]))
        lines.append("exit 0")
        return lines.joined(separator: "\n")
    }

    private static func enter(_ folder: URL) -> String {
        let real = SystemFolder.realPath(folder.deletingLastPathComponent().path).map { $0 + "/" + folder.lastPathComponent }
        return "cd \(quoted(folder.path)) && [ \"$(/bin/pwd -P)\" = \(quoted(real ?? folder.path)) ]"
    }

    /// Leaves 113 in `$s` when the service is certainly not running.
    private static func stop(_ service: String, tools: AppEnvironment.RuntimeTools) -> String {
        let look = "\(command(tools.launchctl, ["print", service])) >/dev/null 2>&1; s=$?"
        return """
            \(look)
            if [ $s = 0 ]; then \(command(tools.launchctl, ["bootout", service])) >/dev/null 2>&1
            for i in 1 2 3 4 5; do \(look); [ $s = 113 ] && break; sleep 0.2; done; fi
            """
    }

    private static func command(_ tool: String, _ words: [String]) -> String {
        ([tool] + words).map(ShellQuoting.singleQuoted).joined(separator: " ")
    }

    private static func quoted(_ word: String) -> String { ShellQuoting.singleQuoted(word) }

    /// `pkgutil` has no `--`, so an id that starts with a dash would be read as an option.
    static func isSafeRecordID(_ id: String) -> Bool {
        !id.isEmpty && !id.hasPrefix("-") && !id.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }
}

/// How the password prompt ended.
enum AdminAnswer: Equatable, Sendable {
    case ran(String)
    case cancelled
    case failed

    var lines: Set<String> {
        if case .ran(let output) = self { Set(output.split(whereSeparator: \.isNewline).map(String.init)) } else { [] }
    }

    /// Nothing of the script ran: the user said no, or the password was wrong.
    var refusal: String? {
        switch self {
        case .ran: nil
        case .cancelled: t("Kata sandinya nggak jadi diisi, jadi ini nggak disentuh.")
        case .failed: t("Izin pengelola Mac-nya nggak didapat, jadi ini nggak disentuh.")
        }
    }
}

struct AdminTrashOutcome {
    var trashed: [URL: URL] = [:]
    /// By trashed path: what `putBack` has to find again.
    var identities: [String: FileIdentity] = [:]
    var failures: [CleanResult.Failure] = []
    var forgotten: Set<String> = []
    var permissionsReset = false
    var answer = AdminAnswer.ran("")
}

/// Collects the items that need the password and asks once for all of them.
struct AdminTrash {
    let env: AppEnvironment
    private(set) var moves: [AdminMove] = []

    init(env: AppEnvironment) { self.env = env }

    /// Returns why the item cannot join, or nil when it did.
    mutating func add(_ source: URL, service: String? = nil) -> String? {
        guard SystemFolder.isLocked(source.deletingLastPathComponent(), owners: env.systemOwners) else {
            return t("Butuh izin lebih buat file ini. Buang sendiri lewat Finder, ya.")
        }
        guard let destination = TrashLocation.destination(for: source, env: env) else {
            return t("Nggak ada Tong Sampah di disk ini.")
        }
        moves.append(AdminMove(source: source, destination: destination, service: service))
        return nil
    }

    func run(records: [String] = [], app: URL? = nil, permissionsOf: String? = nil) async -> AdminTrashOutcome {
        var outcome = AdminTrashOutcome()
        guard !moves.isEmpty || !records.isEmpty else { return outcome }
        let before = moves.map { FileIdentity(path: $0.source.path) }
        let plan = AdminScript.Uninstall(moves: moves, records: records, app: app, permissionsOf: permissionsOf)
        outcome.answer = await env.escalate(AdminScript.uninstall(plan, tools: env.runtimeTools, uid: env.uid))
        let lines = outcome.answer.lines
        for (index, move) in moves.enumerated() {
            // The disk decides, not the script: it may have finished after a timeout.
            if let identity = before[index], FileIdentity(path: move.destination.path) == identity {
                outcome.trashed[move.source] = move.destination
                outcome.identities[move.destination.path] = identity
            } else if FileIdentity(path: move.source.path) != nil {
                let reason = lines.contains("stop \(index)")
                    ? t("Layanan latarnya nggak mau berhenti.")
                    : outcome.answer.refusal ?? t("Nggak bisa dipindah ke Tong Sampah.")
                outcome.failures.append(CleanResult.Failure(path: move.source.path, reason: reason))
            }
        }
        outcome.forgotten = Set(records.filter { lines.contains("ok record " + $0) })
        outcome.permissionsReset = lines.contains("ok permissions")
        return outcome
    }
}
