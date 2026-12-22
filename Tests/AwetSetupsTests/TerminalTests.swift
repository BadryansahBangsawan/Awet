import AwetCore
import Foundation
import Testing
@testable import AwetSetups

struct RunningWorkTests {
    /// pid, parent, name, terminal, arguments. Its own process group unless given.
    static func p(_ pid: Int32, _ parent: Int32, _ name: String, _ terminal: Int32? = nil, _ arguments: [String]? = nil, group: Int32? = nil, path: String? = nil) -> ProcessEntry {
        ProcessEntry(pid: pid, parent: parent, group: group ?? pid, user: 501, terminal: terminal, name: name, arguments: arguments, path: path)
    }
    static func work(_ id: String = "com.apple.Terminal", name: String = "Terminal", isTerminal: Bool = false, _ processes: [ProcessEntry]?) -> RunningWork {
        RunningWork.inspect(
            RunningApp(pid: 10, app: AppReference(bundleID: id, name: name, path: "/Applications/\(name).app")), isTerminal: isTerminal, processes: processes)
    }
    static func work(_ processes: [ProcessEntry]?) -> RunningWork { work("com.apple.Terminal", processes) }
    static let app = p(10, 1, "Terminal"), login = p(11, 10, "login", 5), prompt = p(12, 11, "zsh", 5, ["-zsh"])

    @Test func `a window that waits at its prompt is idle`() {
        #expect(Self.work([Self.app, Self.login, Self.prompt]).isIdle)
        #expect(Self.work([Self.app]).isIdle, "Terminal without windows")
        #expect(Self.work([Self.app, Self.login, Self.prompt, Self.p(13, 12, "zsh", 5, ["zsh", "-l", "-i"])]).isIdle, "a shell inside a shell")
        #expect(Self.work([Self.app, Self.login, Self.prompt, Self.p(13, 12, "gitstatusd", 5, ["gitstatusd"])]).isIdle)
        #expect(Self.work([Self.app, Self.login, Self.p(12, 11, "zsh", 5, nil)]).isIdle, "arguments hidden by macOS")
    }

    @Test(arguments: [
        ("a program", [p(13, 12, "node", 5, ["node"])], 1),
        ("its own helpers are part of it", [p(13, 12, "bun", 5), p(14, 13, "node", 5), p(15, 13, "esbuild", 5)], 1),
        ("a pipeline is one job", [p(13, 12, "cat", 5, group: 13), p(14, 12, "grep", 5, group: 13)], 1),
        ("two jobs in one window", [p(13, 12, "node", 5), p(14, 12, "vim", 5)], 2),
        ("a script", [p(13, 12, "zsh", 5, ["zsh", "./deploy.sh"])], 1),
        ("a shell with a command", [p(13, 12, "bash", 5, ["bash", "-lic", "make"])], 1),
        ("a downloaded script piped to a shell", [p(13, 12, "curl", 5, group: 13), p(14, 12, "bash", 5, ["bash"], group: 13)], 1),
        ("a job without a terminal", [p(13, 12, "server", nil, ["server"])], 1),
        ("a job left behind by its shell", [p(13, 1, "server", 5, ["server"])], 1),
        ("an unreadable shell inside a shell", [p(13, 12, "bash", 5, nil)], 1),
        ("an unknown option", [p(13, 12, "nu", 5, ["nu", "--commands=x"])], 1),
    ] as [(String, [ProcessEntry], Int)])
    func `running work is found`(what: String, more: [ProcessEntry], jobs: Int) {
        let work = Self.work([Self.app, Self.login, Self.prompt] + more)
        #expect(work.jobs.count == jobs, "\(what)")
        #expect(!work.isIdle)
    }

    @Test func `the terminal shows a client and the work hangs under a server`() {
        let server = [
            Self.p(50, 1, "mux", nil, ["mux", "server"], path: "/opt/mux"), Self.p(51, 50, "zsh", 6, ["-zsh"]), Self.p(52, 51, "cargo", 6),
            Self.p(53, 50, "zsh", 7, ["-zsh"]), Self.p(54, 53, "ssh", 7), Self.p(55, 50, "zsh", 8, ["-zsh"]),
        ]
        let client = Self.p(13, 12, "mux", 5, ["mux"], path: "/opt/mux")
        #expect(Self.work([Self.app, Self.login, Self.prompt, client] + server).jobs.map(\.name) == ["cargo", "ssh"])
        // Nothing found behind it: the client itself still counts.
        #expect(Self.work([Self.app, Self.login, Self.prompt, client]).jobs.map(\.name) == ["mux"])
    }

    @Test func `a terminal whose own server holds the shells is looked into, and asked about when nothing is found`() {
        let app = Self.p(10, 1, "iTerm2")
        let server = [Self.p(60, 1, "iTermServer-3.5", nil, nil, path: "/Users/tes/Library/iTermServer-3.5"), Self.p(61, 60, "zsh", 9, ["-zsh"])]
        #expect(Self.work("com.googlecode.iterm2", name: "iTerm", [app] + server).isIdle)
        #expect(Self.work("com.googlecode.iterm2", name: "iTerm", [app] + server + [Self.p(62, 61, "node", 9)]).jobs.map(\.name) == ["node"])
        #expect(Self.work("com.googlecode.iterm2", name: "iTerm", [app]).unsure)
        #expect(Self.work("test.unknown", name: "Baru", isTerminal: true, [app]).unsure, "a terminal Awet does not know by name")
    }

    @Test func `a window app without terminals of its own is followed to the server its helper talks to`() {
        let app = [Self.p(10, 1, "Layar"), Self.p(20, 10, "sesi", path: "/opt/sesi")]
        let server = [
            Self.p(70, 1, "sesi", path: "/opt/sesi"), Self.p(71, 70, "sesi-inti", path: "/opt/lain/sesi-inti"), Self.p(72, 71, "zsh", 6, ["zsh"]),
            Self.p(73, 72, "agent", 6), Self.p(74, 71, "zsh", 7, ["zsh"]),
        ]
        #expect(Self.work("test.layar", name: "Layar", app + server).jobs.map(\.name) == ["agent"])
        #expect(Self.work("test.layar", name: "Layar", app + server.filter { $0.pid != 73 }).isIdle)
        #expect(Self.work("test.other", name: "Lain", [Self.p(10, 1, "Lain")] + server).isIdle, "another app has nothing to do with it")
    }

    @Test func `an editor's built-in terminal counts, its other helpers do not`() {
        let editor = [Self.p(10, 1, "Editor"), Self.p(20, 10, "Editor Helper"), Self.p(21, 20, "language-server"), Self.p(22, 20, "zsh", 5, ["zsh", "-l"])]
        #expect(Self.work("test.editor", name: "Editor", editor).isIdle)
        #expect(Self.work("test.editor", name: "Editor", editor + [Self.p(23, 22, "node", 5)]).jobs.map(\.name) == ["node"])
    }

    /// Reads what macOS knows about two of its own apps; opens nothing.
    @Test func `macOS tells which apps run scripts, and an editor is not one`() async {
        #expect(await MacApps().isTerminal(AppReference(bundleID: "com.apple.Terminal", name: "")))
        #expect(await !MacApps().isTerminal(AppReference(bundleID: "com.apple.TextEdit", name: "")))
    }

    @Test func `without a process list every app counts as busy`() {
        #expect(Self.work(nil).unsure)
        #expect(Self.work([Self.p(99, 1, "other")]).unsure)
    }

    /// Real processes: a pseudo terminal with a shell and a job, held by this test instead of a terminal app.
    @Test func `real shells are read from the running system`() async throws {
        let window = try PseudoTerminal(["/bin/zsh", "-f", "-i"], environment: [:])
        defer { window.close() }
        // Only this window: other tests run shells at the same time.
        let app = RunningApp(pid: window.pid, app: AppReference(bundleID: "test.window", name: "Jendela"))
        func jobs() async -> [String] {
            RunningWork.inspect(app, isTerminal: false, processes: await ProcessTable().processes()).jobs.map(\.name)
        }
        // The window starts as a small launcher that turns into the shell.
        for _ in 0..<100 where await !jobs().isEmpty || !window.hasShell { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(await jobs().isEmpty)
        window.type("sleep 4747\n")
        var found: [String] = []
        for _ in 0..<60 where found.isEmpty {
            try? await Task.sleep(for: .milliseconds(50))
            found = await jobs()
        }
        #expect(found == ["sleep"])
    }
}

/// Runs the real script file in a pseudo terminal, with a home folder of its own.
struct CommandTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("awet runs \(UUID().uuidString)")

    struct Case: CustomTestStringConvertible {
        var folder: String
        var text: String
        var expected: String
        var testDescription: String { text.debugDescription }
    }
    static let cases = [
        Case(folder: "biasa", text: "echo hai", expected: "hai\n"),
        Case(folder: "Badry's \"SSD\" $(touch BAHAYA) `x` $HOME", text: "print -r -- \"it's\" 'a \"b\"' '$(id)' \\$HOME", expected: "it's a \"b\" $(id) $HOME\n"),
        Case(folder: "-rf", text: "print -r -- satu\nprint -r -- 'dua\ntiga'", expected: "satu\ndua\ntiga\n"),
        Case(folder: "baris\nbaru\n", text: "x=1; for i in 1 2; do print -r -- $((x + i)); done # komentar", expected: "2\n3\n"),
        Case(folder: "é 日本 ~", text: "print -r -- \"a\\\\b\" '; exit 1 #' && print -r -- %s", expected: "a\\b ; exit 1 #\n%s\n"),
    ]

    @Test(arguments: cases, ["/bin/zsh", "/bin/bash"])
    func `folder and command arrive exactly as typed`(one: Case, shell: String) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // bash has no print, so there only the folder and the text itself are checked.
        let text = shell == "/bin/zsh" ? one.text : one.text.replacingOccurrences(of: "print -r --", with: "printf '%s\\n'").replacingOccurrences(of: "\\n' %s", with: "\\n' '%s'")
        let work = folder.appendingPathComponent("kerja/" + one.folder), home = folder.appendingPathComponent("home")
        for place in [work, home] { try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }
        let mac = FakeMac(), item = UUID(), output = folder.appendingPathComponent("hasil"), terminal = Terminals()
        mac.terminal = { script in terminal.open(script, shell: shell, home: home, output: output) }
        let runner = CommandRunner(folder: folder.appendingPathComponent("Runs"), apps: mac, clock: mac)
        // The group sends the output of the text to a file, without changing the text.
        let whole = "{ pwd > \"$AWET_TEST_OUTPUT.folder\"\n\(text)\n} > \"$AWET_TEST_OUTPUT\""
        let outcome = await runner.start(
            item, text: whole, in: work.path, terminal: AppReference(bundleID: "t", name: "T"), at: URL(fileURLWithPath: "/t.app"), wait: 1000)
        #expect(outcome == .opened)
        defer { terminal.close() }
        // The folder of a run disappears when its command is done.
        let place = folder.appendingPathComponent("Runs/\(item.uuidString)")
        for _ in 0..<200 where FileManager.default.fileExists(atPath: place.path) { try? await Task.sleep(for: .milliseconds(20)) }
        let printed = try String(contentsOf: output, encoding: .utf8)
        let expected = shell == "/bin/bash" && one.expected.hasPrefix("it's a") ? "it's\na \"b\"\n$(id)\n$HOME\n" : shell == "/bin/bash" ? one.expected.replacingOccurrences(of: "a\\b ; exit", with: "a\\b\n; exit") : one.expected
        #expect(printed == expected)
        let used = try String(contentsOf: URL(fileURLWithPath: output.path + ".folder"), encoding: .utf8)
        #expect(used.dropLast() == work.resolvingSymlinksInPath().path || used.dropLast() == "/private" + work.path)
        #expect(!FileManager.default.fileExists(atPath: work.appendingPathComponent("BAHAYA").path))
        #expect(!runner.isRunning(item))
    }

    @Test func `a command runs once per opening, and one that still runs is not started again`() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let home = folder.appendingPathComponent("home"), output = folder.appendingPathComponent("hasil")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let mac = FakeMac(), item = UUID(), terminal = Terminals()
        defer { terminal.close() }
        mac.terminal = { script in terminal.open(script, shell: "/bin/zsh", home: home, output: output) }
        let runner = CommandRunner(folder: folder.appendingPathComponent("Runs"), apps: mac, clock: mac)
        let start = { await runner.start(item, text: "echo x >> \"$AWET_TEST_OUTPUT\"; sleep 30", in: home.path, terminal: AppReference(bundleID: "t", name: "T"), at: home, wait: 1000) }
        #expect(await start() == .opened)
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: output.path) { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(runner.isRunning(item))
        runner.clean()
        #expect(runner.isRunning(item), "a restart of Awet leaves it alone")

        // The terminal brings its old window back and opens the same script again.
        let script = folder.appendingPathComponent("Runs/\(item.uuidString)/run.command")
        _ = terminal.open(script, shell: "/bin/zsh", home: home, output: output)
        try? await Task.sleep(for: .milliseconds(400))
        #expect(try String(contentsOf: output, encoding: .utf8) == "x\n")
        terminal.close()
        for _ in 0..<100 where runner.isRunning(item) { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(!runner.isRunning(item))
    }

    @Test func `a terminal that takes no commands, or never starts it, is reported`() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let mac = FakeMac(), app = AppReference(bundleID: "t", name: "Aneh"), place = URL(fileURLWithPath: "/t.app")
        let runner = CommandRunner(folder: folder, apps: mac, clock: mac)
        mac.terminal = { _ in false }
        #expect(await runner.start(UUID(), text: "ls", in: "/", terminal: app, at: place, wait: 20) == .failed(.terminalRefuses("Aneh")))
        mac.terminal = { _ in true }
        #expect(await runner.start(UUID(), text: "ls", in: "/", terminal: app, at: place, wait: 20) == .failed(.tooSlow))
        mac.now = mac.now.addingTimeInterval(1e9)
        runner.clean()
        #expect((try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true, "an old command cannot start later")
    }

    @Test func `the script is the same text for every command`() {
        #expect(!CommandRunner.script.contains("\\("))
        #expect(MacApps.arguments(for: "io.alacritty", script: "/a b/run.command") == ["-e", "/a b/run.command"])
        #expect(MacApps.arguments(for: "test.unknown", script: "/a") == nil)
    }
}

/// Stands in for a terminal app that opens script files.
private final class Terminals: @unchecked Sendable {
    private let lock = NSLock()
    private var windows: [PseudoTerminal] = []
    func open(_ script: URL, shell: String, home: URL, output: URL) -> Bool {
        guard let window = try? PseudoTerminal([script.path], environment: [
            "SHELL": shell, "HOME": home.path, "ZDOTDIR": home.path, "PATH": "/usr/bin:/bin", "TERM": "dumb", "AWET_TEST_OUTPUT": output.path,
            "LANG": "en_US.UTF-8", "BASH_SILENCE_DEPRECATION_WARNING": "1",
        ]) else { return false }
        lock.withLock { windows.append(window) }
        return true
    }
    func close() { lock.withLock { windows.forEach { $0.close() }; windows = [] } }
}

/// A program in its own pseudo terminal, started the way terminal apps do.
final class PseudoTerminal: @unchecked Sendable {
    private let process = Process(), master: FileHandle

    init(_ command: [String], environment: [String: String]) throws {
        var one: Int32 = 0, other: Int32 = 0
        guard openpty(&one, &other, nil, nil, nil) == 0 else { throw CocoaError(.fileReadUnknown) }
        master = FileHandle(fileDescriptor: one, closeOnDealloc: true)
        let slave = FileHandle(fileDescriptor: other, closeOnDealloc: true)
        // Python makes the new session, which Process cannot, so the shell gets this terminal as its own.
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-c", "import os,sys,fcntl,termios\nif os.fork():\n os.wait()\n sys.exit()\nos.setsid()\nfcntl.ioctl(0,termios.TIOCSCTTY,0)\nos.execve(sys.argv[1],sys.argv[1:],os.environ)"] + command
        process.environment = environment.isEmpty ? ["PATH": "/usr/bin:/bin", "TERM": "dumb"] : environment
        (process.standardInput, process.standardOutput, process.standardError) = (slave, slave, slave)
        // Someone must read, or a full buffer stops the program.
        master.readabilityHandler = { _ = $0.availableData }
        try process.run()
    }
    var pid: Int32 { process.processIdentifier }
    var hasShell: Bool { children(of: pid).contains { ProcessTable.path(of: $0) == "/bin/zsh" } }
    func type(_ text: String) { master.write(Data(text.utf8)) }
    func close() {
        master.readabilityHandler = nil
        // Like closing a window: the whole session gets the hang-up.
        for entry in children(of: process.processIdentifier) { kill(entry, SIGKILL) }
        // Not `waitUntilExit`: on another thread than the one that started it, it can wait for good.
        while process.isRunning { usleep(5000) }
    }
    private func children(of root: Int32) -> [Int32] {
        var pids = [Int32](repeating: 0, count: 256)
        let count = Int(proc_listchildpids(root, &pids, Int32(pids.count * MemoryLayout<Int32>.size)))
        return pids.prefix(max(0, count)).filter { $0 > 0 }.flatMap(children) + [root]
    }
}
