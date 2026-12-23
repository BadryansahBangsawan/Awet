import Testing
import Foundation
@testable import AwetEngine

/// Project junk must offer only folders it can prove are generated output.
/// Every test builds real folders (and real git repositories) in a temporary
/// directory; nothing outside it is read or changed.
@Suite(.serialized) final class ProjectJunkTests {
    private var root: URL!
    private let fileManager = FileManager.default

    init() throws {
        root = fileManager.temporaryDirectory
            .appendingPathComponent("awet-project-junk-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        // Scan roots are compared after symlink resolution (/var -> /private/var).
        root = root.resolvingSymlinksInPath()
    }

    deinit {
        if let root { try? fileManager.removeItem(at: root) }
    }

    // MARK: - Accepted

    @Test func acceptsInstalledNodeModulesThatGitIgnores() throws {
        let app = try project("web", files: ["package.json": "{}", ".gitignore": "node_modules/\n"])
        try gitCommitAll(app)
        let modules = try npmModules(in: app)

        let evaluation = finder().evaluate(modules, roots: [root])

        guard case .accepted(let kind, let project, let evidence, let git) = evaluation else {
            Issue.record("expected accepted, got \(evaluation)")
            return
        }
        #expect((kind) == ("node_modules"))
        #expect((project.path) == (app.path))
        #expect(evidence.contains("package.json"))
        #expect(evidence.contains(".package-lock.json"))
        #expect((git) == (.ignored))
    }

    @Test func acceptsCargoTargetOutsideGitWithCacheDirTag() throws {
        let crate = try project("crate", files: ["Cargo.toml": "[package]\n"])
        let target = try folder(crate, "target", files: ["CACHEDIR.TAG": "Signature: 8a477f597d28d172789f06886806bc55", "debug/app": "bin"])

        let evaluation = finder().evaluate(target, roots: [root])

        guard case .accepted(_, _, let evidence, let git) = evaluation else {
            Issue.record("expected accepted, got \(evaluation)")
            return
        }
        #expect(evidence.contains("Cargo.toml"))
        #expect(evidence.contains("CACHEDIR.TAG"))
        #expect((git) == (.noRepository))
    }

    @Test func acceptsPythonVirtualEnvironment() throws {
        let tool = try project("tool", files: ["pyproject.toml": ""])
        let venv = try folder(tool, ".venv", files: ["pyvenv.cfg": "home = /usr/bin", "bin/python": ""])

        #expect(finder().evaluate(venv, roots: [root]).isAccepted)
    }

    // MARK: - One project, one item

    @Test func theFoldersOfOneRepositoryBelongTogether() async throws {
        let shop = try project("shop", files: ["package.json": "{}", ".gitignore": "node_modules/\ntarget/\n"])
        let core = try folder(shop, "apps/core", files: ["Cargo.toml": "[package]\n"])
        try gitCommitAll(shop)
        let packages = try npmModules(in: shop)
        let build = try folder(core, "target", files: ["CACHEDIR.TAG": "x", "debug/app": String(repeating: "b", count: 40_960)])
        let plain = try project("group/plain", files: ["package.json": "{}"])
        let web = try npmModules(in: plain.appendingPathComponent("packages/web"))
        try write(["package.json": "{}"], into: plain.appendingPathComponent("packages/web"))

        let found = try await finder().scan(roots: [root]).projects

        #expect(found.map(\.folder.path) == [shop.path, plain.path])
        #expect(found.first?.artifacts.map(\.url.path) == [build.path, packages.path])
        #expect(found.last?.artifacts.map(\.url.path) == [web.path])
        #expect(found.first?.bytes == found.first?.artifacts.reduce(0) { $0 + $1.size })
    }

    @Test func aProjectIsAsRecentAsItsNewestFileOrBuild() async throws {
        func aged(_ name: String, touch: String?) throws {
            let app = try project(name, files: ["package.json": "{}", "src/deep/main.js": "1", ".DS_Store": "x"])
            _ = try npmModules(in: app)
            let everything = try #require(fileManager.enumerator(at: app, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
            for url in everything + [app] where url.lastPathComponent != ".DS_Store" { try setModifiedDaysAgo(url, 60) }
            if let touch { try setModifiedDaysAgo(app.appendingPathComponent(touch), 2) }
        }
        try aged("a-old", touch: nil)
        try aged("b-edited", touch: "src/deep/main.js")
        try aged("c-built", touch: "node_modules/left-pad")

        let found = try await finder().scan(roots: [root]).projects.sorted { $0.folder.path < $1.folder.path }

        let days = found.map { project in project.lastUsed.map { Int((-$0.timeIntervalSinceNow / 86_400).rounded()) } }
        #expect(days == [60, 2, 2])
    }

    // MARK: - Rejected: not provably generated

    @Test func rejectsNodeModulesWithoutPackageJSON() throws {
        let loose = try project("loose", files: ["README.md": ""])
        let modules = try npmModules(in: loose)

        #expect((finder().evaluate(modules, roots: [root])) == (.rejected(.missingProjectMarker)))
    }

    @Test func rejectsNodeModulesWithoutInstallSignature() throws {
        let app = try project("handmade", files: ["package.json": "{}"])
        let modules = try folder(app, "node_modules", files: ["notes.txt": "my own files"])

        #expect((finder().evaluate(modules, roots: [root])) == (.rejected(.missingContentSignature)))
    }

    @Test func rejectsCargoTargetWithoutBuildSignature() throws {
        let crate = try project("crate", files: ["Cargo.toml": "[package]\n"])
        let target = try folder(crate, "target", files: ["deploy.md": "hand-written"])

        #expect((finder().evaluate(target, roots: [root])) == (.rejected(.missingContentSignature)))
    }

    @Test func rejectsPycacheThatHoldsSourceFiles() throws {
        let pkg = try project("pkg", files: ["setup.py": ""])
        let cache = try folder(pkg, "__pycache__", files: ["mod.cpython-312.pyc": "x", "keep.py": "print(1)"])

        #expect((finder().evaluate(cache, roots: [root])) == (.rejected(.missingContentSignature)))
    }

    @Test func rejectsFolderNamesThatOftenHoldSource() throws {
        let app = try project("site", files: ["package.json": "{}"])
        for name in ["dist", "build", "out", "src", "lib", "vendor", "bin", "public"] {
            let candidate = try folder(app, name, files: ["index.js": ""])
            #expect((finder().evaluate(candidate, roots: [root])) == (.rejected(.notAnArtifact)), "\((name))")
        }
    }

    // MARK: - Rejected: git says it is part of the project

    @Test func rejectsNodeModulesCommittedToGit() throws {
        let app = try project("vendored", files: ["package.json": "{}"])
        let modules = try npmModules(in: app)
        try gitCommitAll(app)

        #expect((finder().evaluate(modules, roots: [root])) == (.rejected(.trackedByGit)))
    }

    @Test func rejectsArtifactThatGitDoesNotIgnore() throws {
        let app = try project("unignored", files: ["package.json": "{}"])
        try gitCommitAll(app)
        let modules = try npmModules(in: app)

        #expect((finder().evaluate(modules, roots: [root])) == (.rejected(.notIgnoredByGit)))
    }

    @Test func scanningARepositoryNeverRunsItsConfiguredCommands() throws {
        // A downloaded repository can carry a .git/config whose fsmonitor hook
        // runs a program whenever git reads the index.
        let app = try project("hostile", files: ["package.json": "{}", ".gitignore": "node_modules/\n"])
        try gitCommitAll(app)
        let marker = root.appendingPathComponent("fsmonitor-ran")
        let hook = root.appendingPathComponent("hook.sh")
        try Data("#!/bin/sh\ntouch '\(marker.path)'\n".utf8).write(to: hook)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        try git(["config", "core.fsmonitor", hook.path], in: app)
        let modules = try npmModules(in: app)

        _ = finder().evaluate(modules, roots: [root])

        #expect(!(fileManager.fileExists(atPath: marker.path)), "git ran the repository's fsmonitor hook")
    }

    @Test func rejectsArtifactInRepositoryWhenGitCannotAnswer() throws {
        let app = try project("nogit", files: ["package.json": "{}", ".gitignore": "node_modules/\n"])
        try gitCommitAll(app)
        let modules = try npmModules(in: app)

        let blind = ProjectJunkFinder(cleanupLog: .test, git: UnavailableGit(), excludedPaths: [])
        #expect((blind.evaluate(modules, roots: [root])) == (.rejected(.gitUnavailable)))
    }

    // MARK: - Rejected: structure

    @Test func rejectsArtifactThatContainsARepository() throws {
        let app = try project("nested", files: ["package.json": "{}"])
        let modules = try npmModules(in: app)
        try fileManager.createDirectory(at: modules.appendingPathComponent(".git"), withIntermediateDirectories: true)

        #expect((finder().evaluate(modules, roots: [root])) == (.rejected(.containsRepository)))
    }

    @Test func rejectsSymlinkedArtifact() throws {
        let app = try project("linked", files: ["package.json": "{}"])
        let elsewhere = try project("elsewhere", files: [:])
        let real = try npmModules(in: elsewhere)
        let link = app.appendingPathComponent("node_modules")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: real)

        #expect((finder().evaluate(link, roots: [root])) == (.rejected(.symlink)))
    }

    @Test func rejectsArtifactReachedThroughSymlinkedFolder() throws {
        let real = try project("real", files: ["package.json": "{}"])
        _ = try npmModules(in: real)
        let alias = root.appendingPathComponent("alias")
        try fileManager.createSymbolicLink(at: alias, withDestinationURL: real)

        let throughAlias = alias.appendingPathComponent("node_modules")
        #expect((finder().evaluate(throughAlias, roots: [root])) == (.rejected(.symlink)))
    }

    @Test func rejectsArtifactInsideAnotherArtifact() throws {
        let app = try project("outer", files: ["package.json": "{}"])
        let modules = try npmModules(in: app)
        let inner = modules.appendingPathComponent("left-pad")
        let innerModules = try npmModules(in: inner)

        #expect((finder().evaluate(innerModules, roots: [root])) == (.rejected(.insideAnotherArtifact)))
    }

    @Test func rejectsArtifactsInsideHiddenToolFolders() throws {
        // Agent worktrees and tool caches live in hidden folders and may be in use.
        let worktree = try project("app/.claude/worktrees/agent-1", files: ["package.json": "{}"])
        let modules = try npmModules(in: worktree)

        #expect((finder().evaluate(modules, roots: [root])) == (.rejected(.insideHiddenFolder)))
    }

    @Test func rejectsScanRootAndPathsOutsideIt() throws {
        let app = try project("app", files: ["package.json": "{}"])
        let modules = try npmModules(in: app)

        #expect((finder().evaluate(modules, roots: [modules])) == (.rejected(.scanRoot)))
        let other = try project("other", files: [:])
        #expect((finder().evaluate(modules, roots: [other])) == (.rejected(.outsideProjectFolders)))
    }

    @Test func rejectsPathsTheUserExcluded() throws {
        let app = try project("keep", files: ["package.json": "{}"])
        let modules = try npmModules(in: app)

        let finder = ProjectJunkFinder(cleanupLog: .test, git: GitCommandLine(homeDirectory: root), excludedPaths: [app.path])
        #expect((finder.evaluate(modules, roots: [root])) == (.rejected(.excludedByUser)))
    }

    // MARK: - Scan

    @Test func scanOffersOnlyProvableJunkAndExplainsEverySkip() async throws {
        let web = try project("web", files: ["package.json": "{}", ".gitignore": "node_modules/\n"])
        try gitCommitAll(web)
        let webModules = try npmModules(in: web)
        _ = try npmModules(in: webModules.appendingPathComponent("left-pad")) // nested: never listed
        let crate = try project("crate", files: ["Cargo.toml": ""])
        let target = try folder(crate, "target", files: ["CACHEDIR.TAG": "Signature", "debug/app": String(repeating: "x", count: 8192)])
        let docs = try project("docs", files: ["Cargo.toml": ""])
        let handTarget = try folder(docs, "target", files: ["notes.md": "mine"])
        _ = try folder(web, "dist", files: ["app.js": ""])

        let result = try await finder().scan(roots: [root])

        #expect((Set(result.artifacts.map(\.url.path))) == ([webModules.path, target.path]))
        #expect((result.skipped.map(\.url.path)) == ([handTarget.path]))
        #expect((result.skipped.first?.reason) == (.missingContentSignature))
        #expect(result.artifacts.allSatisfy { $0.size > 0 })
    }

    // MARK: - Move to Trash

    @Test func moveToTrashChecksEveryFolderAgain() async throws {
        let app = try project("app", files: ["package.json": "{}"])
        let modules = try npmModules(in: app)
        let result = try await finder().scan(roots: [root])
        #expect((result.artifacts.map(\.url.path)) == ([modules.path]))

        try fileManager.removeItem(at: app.appendingPathComponent("package.json"))
        var trashed: [URL] = []
        let report = finder().moveToTrash(result.artifacts, roots: [root]) { trashed.append($0) }

        #expect(trashed.isEmpty)
        #expect(report.moved.isEmpty)
        #expect((report.failures.map(\.reason)) == ([.missingProjectMarker]))
    }

    @Test func moveToTrashUsesTheTrashForAcceptedFolders() async throws {
        let app = try project("app", files: ["package.json": "{}"])
        let modules = try npmModules(in: app)
        let result = try await finder().scan(roots: [root])

        var trashed: [URL] = []
        let report = finder().moveToTrash(result.artifacts, roots: [root]) { trashed.append($0) }

        #expect((trashed.map(\.path)) == ([modules.path]))
        #expect((report.moved.map(\.url.path)) == ([modules.path]))
        #expect(report.failures.isEmpty)
    }

    // MARK: - Project folders

    // MARK: - Fixtures

    private func finder() -> ProjectJunkFinder {
        ProjectJunkFinder(cleanupLog: .test, git: GitCommandLine(homeDirectory: root), excludedPaths: [])
    }

    private func project(_ name: String, files: [String: String]) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        try write(files, into: url)
        return url
    }

    private func folder(_ parent: URL, _ name: String, files: [String: String]) throws -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        try write(files, into: url)
        return url
    }

    /// A node_modules folder as npm leaves it.
    private func npmModules(in parent: URL) throws -> URL {
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        return try folder(parent, "node_modules", files: [
            ".package-lock.json": "{}",
            "left-pad/package.json": "{\"name\":\"left-pad\"}",
            "left-pad/index.js": String(repeating: "x", count: 8192),
        ])
    }

    private func write(_ files: [String: String], into directory: URL) throws {
        for (path, contents) in files {
            let url = directory.appendingPathComponent(path)
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: url)
        }
    }

    private func gitCommitAll(_ repository: URL) throws {
        try git(["init", "-q"], in: repository)
        try git(["add", "-A"], in: repository)
        try git(["-c", "user.name=Awet Tests", "-c", "user.email=tests@awet.invalid",
                 "commit", "-q", "--no-gpg-sign", "-m", "fixture"], in: repository)
    }

    private func git(_ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = GitCommandLine.locateExecutable()
        process.arguments = ["-C", directory.path] + arguments
        process.environment = ["HOME": root.path, "GIT_CONFIG_NOSYSTEM": "1"]
        try process.run()
        process.waitUntilExit()
        #expect((process.terminationStatus) == (0), "\(("git \(arguments.joined(separator: " "))"))")
    }
}

private struct UnavailableGit: ProjectGitInspecting {
    func status(ofItemAt relativePath: String, inRepository repository: URL) -> ProjectGitStatus { .unavailable }
}

