import AwetCore
import Foundation

/// Finds work running inside an app's terminals. Any app can have some: an editor with a built-in terminal counts too.
/// Every doubt ends in `unsure`, because a wrong "nothing runs" would kill the user's work.
struct RunningWork: Equatable {
    var jobs: [RunningJob] = []
    /// The app shows terminals, but its shells cannot be found or read.
    var unsure = false
    var isIdle: Bool { jobs.isEmpty && !unsure }

    private static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "tcsh", "csh", "ksh", "dash", "nu", "xonsh", "elvish", "pwsh"]
    /// Only wraps a shell, or helps its prompt.
    private static let wrappers: Set<String> = ["login", "gitstatusd"]
    /// Hands every window its own shell, so without a child process there is no shell either.
    private static let holdsOwnShells: Set<String> = ["com.apple.terminal"]
    private static let terminals: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.warp-stable", "dev.warp.warp", "net.kovidgoyal.kitty",
        "org.alacritty", "io.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby", "com.raphaelamorim.rio", "dev.commandline.waveterm",
    ]

    static func isKnownTerminal(_ app: AppReference) -> Bool { terminals.contains(app.bundleID.lowercased()) }

    /// - Parameter isTerminal: the app says of itself that it runs shell scripts.
    static func inspect(_ running: RunningApp, isTerminal: Bool, processes: [ProcessEntry]?) -> RunningWork {
        guard let processes, processes.contains(where: { $0.pid == running.pid }) else { return RunningWork(unsure: true) }
        let tree = ProcessTree(processes)
        let own = tree.descendants(of: running.pid)
        var work = RunningWork()

        // Shells kept alive by a server outside the app's own tree: it carries the app's name, or it is the same program
        // as a helper of the app, which then only passes the text on.
        let helpers = own.compactMap { tree.entry[$0] }.filter { $0.terminal == nil && !isShell($0) }
        let servers = tree.servers(outside: own.union([running.pid])) { server in
            belongs(server, to: running.app) || (server.terminal == nil && helpers.contains { $0.user == server.user && isSameProgram($0, server) })
        }
        for root in [running.pid] + servers { work.add(jobs(under: root, tree: tree)) }

        // Left running after its shell ended, still tied to one of these terminal windows.
        let owned = own.union(servers.flatMap { tree.descendants(of: $0) })
        let windows = Set(owned.compactMap { tree.entry[$0]?.terminal }).subtracting([tree.entry[running.pid]?.terminal].compactMap { $0 })
        for entry in processes where entry.terminal.map(windows.contains) == true && !owned.contains(entry.pid) && entry.pid != running.pid {
            if !isShell(entry), !wrappers.contains(entry.name) { work.add([entry]) }
        }

        // A client such as a multiplexer shows shells that hang under its server.
        for client in work.jobs.compactMap({ tree.entry[$0.id] }) {
            let behind = tree.servers(outside: owned.union([running.pid])) {
                $0.terminal == nil && $0.user == client.user && isSameProgram($0, client)
            }
            let found = behind.flatMap { jobs(under: $0, tree: tree) }
            // Closing the window may end them or not. Name them, so the user can judge.
            if !found.isEmpty {
                work.jobs.removeAll { $0.id == client.pid }
                work.add(found)
            }
        }

        let terminal = isTerminal || isKnownTerminal(running.app)
        if terminal, windows.isEmpty, !holdsOwnShells.contains(running.app.bundleID.lowercased()) { work.unsure = work.jobs.isEmpty }
        return work
    }

    private mutating func add(_ entries: [ProcessEntry]) {
        var groups = Set<Int32>()
        for entry in entries where groups.insert(entry.group).inserted && !jobs.contains(where: { $0.id == entry.pid }) {
            jobs.append(RunningJob(id: entry.pid, name: entry.name))
        }
    }

    /// The top process of each piece of work. What that process started itself is part of it.
    private static func jobs(under root: Int32, tree: ProcessTree) -> [ProcessEntry] {
        var found: [ProcessEntry] = []
        var open = tree.children[root] ?? []
        // Helpers of an app that was itself started in a terminal share that one.
        let own = tree.entry[root]?.terminal
        while let entry = open.popLast() {
            let children = tree.children[entry.pid] ?? []
            if wrappers.contains(entry.name) || isIdleShell(entry, tree: tree) {
                open += children
            } else if (entry.terminal != nil && entry.terminal != own) || isShell(entry) || tree.isShell(entry.parent) {
                found.append(entry)
            } else {
                // The app's own helper, which may hold shells itself.
                open += children
            }
        }
        return found.sorted { $0.pid < $1.pid }
    }

    static func isShell(_ entry: ProcessEntry) -> Bool {
        shells.contains(entry.name.hasPrefix("-") ? String(entry.name.dropFirst()) : entry.name)
    }

    /// A shell that only waits at its prompt. A script is a shell too, and that is work.
    private static func isIdleShell(_ entry: ProcessEntry, tree: ProcessTree) -> Bool {
        guard isShell(entry) else { return false }
        guard let arguments = entry.arguments?.dropFirst() else { return !tree.isShell(entry.parent) }
        // The receiving end of a pipe runs what comes in.
        if tree.isShell(entry.parent), entry.group != entry.pid { return false }
        let harmless: Set<String> = ["--login", "--interactive", "--norc", "--noprofile", "--no-rcs", "--no-globalrcs", "--no-config"]
        // Anything else may be a script, so it counts as work.
        return arguments.allSatisfy { word in
            harmless.contains(word) || (word.hasPrefix("-") && word.dropFirst().allSatisfy { "lifd".contains($0) } && word.count > 1)
        }
    }

    private static func belongs(_ server: ProcessEntry, to app: AppReference) -> Bool {
        if let bundle = app.path, server.path?.hasPrefix(bundle + "/") == true { return true }
        let names = [app.name, app.bundleID.split(separator: ".").last.map(String.init) ?? ""].map(letters).filter { $0.count >= 4 }
        let program = letters(server.path.map { ($0 as NSString).lastPathComponent } ?? server.name)
        return names.contains { program.contains($0) }
    }
    private static func isSameProgram(_ a: ProcessEntry, _ b: ProcessEntry) -> Bool {
        if let one = a.path, one == b.path, !["node", "python", "python3", "ruby", "bun"].contains((one as NSString).lastPathComponent) { return true }
        return letters(a.name) == letters(b.name) && !["node", "python", "ruby", "bun", "ssh"].contains(letters(a.name))
    }
    private static func letters(_ name: String) -> String { name.lowercased().filter(\.isLetter) }
}

private struct ProcessTree {
    var entry: [Int32: ProcessEntry] = [:]
    var children: [Int32: [ProcessEntry]] = [:]

    init(_ processes: [ProcessEntry]) {
        for process in processes {
            entry[process.pid] = process
            if process.parent != process.pid { children[process.parent, default: []].append(process) }
        }
    }
    func isShell(_ pid: Int32) -> Bool { entry[pid].map(RunningWork.isShell) ?? false }

    func descendants(of root: Int32) -> Set<Int32> {
        var found = Set<Int32>(), open = [root]
        while let next = open.popLast() {
            for child in children[next] ?? [] where found.insert(child.pid).inserted { open.append(child.pid) }
        }
        return found
    }
    /// Processes that fit and have something under them with a terminal of its own.
    func servers(outside tree: Set<Int32>, where fits: (ProcessEntry) -> Bool) -> [Int32] {
        entry.values.filter { candidate in
            !tree.contains(candidate.pid) && fits(candidate)
                && descendants(of: candidate.pid).contains { entry[$0]?.terminal.map { $0 != candidate.terminal } == true }
        }.map(\.pid).sorted()
    }
}
