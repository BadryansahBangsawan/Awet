import AppKit
import AwetCore

/// Asks browsers and Finder what they show. The scripts are fixed texts; app and address travel as arguments.
struct BrowserScript: PageReading {
    private static let readable: Set<String> = [
        "com.apple.safari", "com.google.chrome", "com.brave.browser", "com.microsoft.edgemac", "com.vivaldi.vivaldi", "com.operasoftware.opera",
        "company.thebrowser.browser", "org.chromium.chromium",
    ]
    static func canRead(_ app: AppReference) -> Bool { readable.contains(app.bundleID.lowercased()) }

    static let tabs = """
        function run(argv) {
          const found = [];
          for (const window of Application(argv[0]).windows()) {
            try { for (const address of window.tabs.url()) if (address) found.push(address); } catch (error) {}
          }
          return JSON.stringify(found);
        }
        """
    static let show = """
        function run(argv) {
          const app = Application(argv[0]), plain = (text) => text.replace(/\\/$/, "");
          for (const window of app.windows()) {
            let addresses = [];
            try { addresses = window.tabs.url(); } catch (error) { continue; }
            const at = addresses.findIndex((address) => address && plain(address) === plain(argv[1]));
            if (at < 0) continue;
            if (argv[0].toLowerCase() === "com.apple.safari") window.currentTab = window.tabs[at];
            else window.activeTabIndex = at + 1;
            window.index = 1;
            app.activate();
            return "yes";
          }
          return "no";
        }
        """
    static let folders = """
        function run() {
          const found = [];
          for (const window of Application("com.apple.finder").finderWindows()) {
            try { found.push(window.target().url()); } catch (error) {}
          }
          return JSON.stringify(found);
        }
        """

    func tabs(of browser: AppReference, asking: Bool) async -> [String]? {
        guard Self.canRead(browser), await allowed(browser.bundleID, asking: asking) else { return nil }
        return await run(Self.tabs, [browser.bundleID]).flatMap(Self.list)
    }
    func showTab(_ address: String, in browser: AppReference) async -> Bool {
        guard Self.canRead(browser), await allowed(browser.bundleID, asking: false) else { return false }
        return await run(Self.show, [browser.bundleID, address]) == "yes"
    }
    func finderFolders(asking: Bool) async -> [String]? {
        guard await allowed("com.apple.finder", asking: asking) else { return nil }
        return await run(Self.folders, []).flatMap(Self.list)?.compactMap { URL(string: $0) }.filter(\.isFileURL).map { url in
            url.path.count > 1 && url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
        }
    }

    static func list(_ text: String) -> [String]? { try? JSONDecoder().decode([String].self, from: Data(text.utf8)) }

    private func allowed(_ bundleID: String, asking: Bool) async -> Bool {
        await inBackground {
            var target = AEAddressDesc()
            let id = Array(bundleID.utf8)
            guard AECreateDesc(typeApplicationBundleID, id, id.count, &target) == noErr else { return false }
            defer { AEDisposeDesc(&target) }
            // Waits for the user's answer when macOS asks.
            return AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, asking) == noErr
        }
    }

    private func run(_ script: String, _ arguments: [String]) async -> String? {
        await inBackground {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-l", "JavaScript", "-e", script] + arguments
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let stuck = DispatchWorkItem { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: stuck)
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            stuck.cancel()
            guard process.terminationStatus == 0 else { return nil }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        }
    }

    private func inBackground<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) } }
    }
}
