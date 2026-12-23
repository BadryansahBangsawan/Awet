import Foundation

/// The real Trash move. NSError from this call is what makes a Trash failure
/// an error: nothing falls back to unlinking the path.
func systemTrashItem(_ url: URL) throws -> String? {
    var resulting: NSURL?
    try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
    guard let resulting else { return nil }
    return resulting.path
}

actor CleaningEngine {
    private let fileManager = FileManager.default
    /// Always symlink-resolved so allow-listed roots agree with ScanEngine and
    /// XcodeBuildMCPDerivedDataSupport path checks on symlinked homes.
    private let homeDirectory: URL
    /// Whether an app with this bundle identifier is running. The Claude VM
    /// bundle is refused while Claude runs; injectable for tests.
    private let isAppRunning: (String) -> Bool
    /// Moves a path to the Trash and returns its destination. Injectable so a
    /// test can point the Trash at a temporary directory instead of the real
    /// one in the user's home.
    private let trashOperation: (URL) throws -> String?
    /// Docker CLI locations, in search order. Injectable so a test can run a
    /// fixture CLI instead of the user's Docker installation.
    private let dockerBinaryPaths: [String]
    private let cleanupLog: CleanupLog
    private let varFolderRoots: [URL]
    private let exclusions: () -> [String]

    init(
        cleanupLog: CleanupLog,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        isAppRunning: @escaping (String) -> Bool = { bundleID in
            RunningAppGuard.systemIsRunning(bundleIdentifier: bundleID, appURL: nil)
        },
        trashOperation: @escaping (URL) throws -> String? = systemTrashItem,
        dockerBinaryPaths: [String] = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker"],
        varFolderRoots: [URL] = VarFolderPolicy.defaultRoots,
        exclusions: @escaping () -> [String] = { CleanupExclusions.paths() }
    ) {
        self.homeDirectory = XcodeBuildMCPDerivedDataSupport.canonicalHomeDirectory(homeDirectory)
        self.isAppRunning = isAppRunning
        self.trashOperation = trashOperation
        self.dockerBinaryPaths = dockerBinaryPaths
        self.cleanupLog = cleanupLog
        self.varFolderRoots = varFolderRoots
        self.exclusions = exclusions
    }

    struct CleaningResult {
        var freedSpace: Int64 = 0
        /// Bytes moved to the Trash. Not freed: they stay on disk until the
        /// Trash is emptied, which records those bytes itself. Reported
        /// separately so a cleanup never claims freed space it did not free.
        var trashedSpace: Int64 = 0
        var itemsCleaned: Int = 0
        var errors: [String] = []
        var cleanedPaths: Set<String> = []
        /// What is still there of items that went only partly, by item path. The
        /// part that went is already in `freedSpace` or `trashedSpace`.
        var remainingSizes: [String: Int64] = [:]
        /// Destination paths returned by FileManager.trashItem. Keeping these
        /// lets callers and tests distinguish recoverable Trash moves from
        /// irreversible removals.
        var trashedPaths: Set<String> = []
        /// Source path -> destination path for every item moved to the Trash,
        /// so the public cleanup service can restore it with `putBack`.
        var trashedDestinations: [String: String] = [:]
        // Items that user-level FileManager.removeItem refused with EACCES /
        // EPERM. These are root-owned and stay where they are.
        var requiresAdmin: [CleanableItem] = []
        // Paths skipped because they are SIP-protected or immutable (see
        // FileProtection). Deleting these fails even as root, so they are
        // recorded here — not in errors — and must never trigger the
        // "Couldn't clean everything" alert.
        var protectedPaths: Set<String> = []
        /// Paths the cleaner left alone on purpose, with the reason: a temp
        /// entry that turned live, Claude running, a session the user resumed,
        /// an excluded or unsafe path. None of these are permission failures,
        /// so they are reported separately instead of as errors.
        var skippedPaths: [String: String] = [:]
        /// Why each path that is still there was left, for the screens to put in words.
        var refusals: [String: CleanRefusal] = [:]
    }

    // MARK: - Public API

    /// `unattended` is the scheduled clean: nobody is watching, so everything
    /// it touches has to stay recoverable. Every row goes to the Trash, and a
    /// row that cannot (an action, a simulator runtime, anything root-owned)
    /// is left for the user's next manual clean instead of being deleted.
    func cleanItems(
        _ items: [CleanableItem],
        unattended: Bool = false,
        logSource: String = "manual"
    ) async -> CleaningResult {
        var result = CleaningResult()
        let exclusions = self.exclusions()
        lazy var openAgents = OpenAgentSessions.read(home: homeDirectory.path)
        lazy var tools = OldToolVersions(home: homeDirectory)

        for item in items {
            if unattended && item.isActionItem {
                // Docker prune, a simulator
                // runtime: nothing on disk to move to the Trash.
                let reason = "Left for a manual clean: it can only be removed by hand."
                result.skippedPaths[item.path] = reason
                recordCleanupLog(item, action: .skipped, source: logSource, reason: reason)
                continue
            }
            if CleanupExclusions.excludes(item.path, paths: exclusions) {
                let reason = "Excluded from cleanup: \(item.name)"
                result.refusals[item.path] = .excluded
                result.skippedPaths[item.path] = reason
                recordCleanupLog(item, action: .skipped, source: logSource, reason: reason)
                continue
            }

            if item.category == .aiApps, !AIToolCleanupCatalog.accepts(item: item, home: homeDirectory.path) {
                let reason = "Not a supported AI tool path."
                result.refusals[item.path] = .notCleanable
                result.skippedPaths[item.path] = reason
                recordCleanupLog(item, action: .skipped, source: logSource, reason: reason)
                continue
            }

            if item.category == .aiApps {
                // The Claude VM image cannot be written while Claude runs.
                // Re-check the guard right before removal, not at scan time.
                if let bundleID = AIToolCleanupCatalog.quitRequiredBundleID(
                    forPath: item.path,
                    home: homeDirectory.path
                ), isAppRunning(bundleID) {
                    let detail = "Skipped: Claude is running. Quit Claude and scan again."
                    result.refusals[item.path] = .appIsOpen("Claude")
                    result.skippedPaths[item.path] = detail
                    Logger.shared.log("Skipped AI tool item: \(item.path) — \(detail)", level: .info)
                    recordCleanupLog(item, action: .skipped, source: logSource, reason: detail)
                    continue
                }
                // A session the user resumed after the scan is live work. The
                // scan only offers transcripts untouched for ten minutes, and
                // that can change between the scan and the click.
                if AIToolCleanupCatalog.isOpenSession(
                    path: item.path,
                    home: homeDirectory.path,
                    listedAt: item.lastModified
                ) {
                    let detail = "Skipped: this session is open. Quit the session and scan again."
                    result.refusals[item.path] = .sessionIsOpen
                    result.skippedPaths[item.path] = detail
                    Logger.shared.log("Skipped open AI session: \(item.path)", level: .info)
                    recordCleanupLog(item, action: .skipped, source: logSource, reason: detail)
                    continue
                }
            }

            if item.category == .dockerCache && item.path.isEmpty {
                // The virtual "Docker prune" entry (empty path) reclaims space inside the Docker/OrbStack VM
                // via `docker system prune -f` — there is no file to unlink.
                let pruneOutcome = await pruneDockerSystem()
                result.freedSpace += pruneOutcome.freed
                if pruneOutcome.freed > 0 { result.itemsCleaned += 1 }
                // A virtual row has no path to re-stat: only mark it cleaned
                // when the prune actually ran. A failure keeps the row so the
                // user can retry instead of rescanning the whole category.
                if pruneOutcome.error == nil {
                    result.cleanedPaths.insert(item.path)
                }
                if let error = pruneOutcome.error {
                    result.errors.append(error)
                }
                continue
            }

            if let runtimeID = item.simctlRuntimeIdentifier {
                // Simulator runtimes live in CoreSimulator's secure storage;
                // deleting the mount path by hand leaves orphaned disk images.
                // Always go through `xcrun simctl runtime delete`.
                let deleteOutcome = await deleteSimulatorRuntime(identifier: runtimeID, reportedSize: item.size)
                result.freedSpace += deleteOutcome.freed
                if deleteOutcome.cleaned {
                    result.itemsCleaned += 1
                    result.cleanedPaths.insert(item.path)
                }
                if let error = deleteOutcome.error {
                    result.errors.append(error)
                }
                if deleteOutcome.cleaned {
                    recordCleanupLog(item, action: .removed, source: logSource, bytes: deleteOutcome.freed)
                } else if let error = deleteOutcome.error {
                    recordCleanupLog(item, action: .failed, source: logSource, reason: error)
                }
                continue
            }

            // System temp entries are only offered when provably unused, and
            // that can change between the scan and the click. Re-verify right
            // before deleting: a repo, a socket, or a fresh write means live
            // work, so the entry is left alone.
            if item.category == .systemJunk, TmpJunkPolicy.contains(item.path) {
                let agent = AgentSessionFolder(path: item.path)
                if let agent, openAgents.contains(agent) {
                    let reason = "Skipped: this session is open. Quit the session and scan again."
                    result.refusals[item.path] = .sessionIsOpen
                    result.skippedPaths[item.path] = reason
                    recordCleanupLog(item, action: .skipped, source: logSource, reason: reason)
                    continue
                }
                let inspection = TmpJunkPolicy.inspect(
                    path: item.path,
                    now: Date(),
                    quietFor: agent.map { openAgents.quietTime(for: $0) } ?? TmpJunkPolicy.staleAfter,
                    fileManager: fileManager
                )
                guard inspection.isOfferable else {
                    let remainder = inspection.rejectionReason ?? "could not be verified"
                    let msg = "Skipped temporary entry \(item.name) at \(item.path): it \(remainder)"
                    Logger.shared.log(msg, level: .warning)
                    let reason = "Temporary entry is in use: it \(remainder)"
                    result.refusals[item.path] = .stillInUse
                    result.skippedPaths[item.path] = reason
                    recordCleanupLog(item, action: .skipped, source: logSource, reason: reason)
                    continue
                }
            }

            // The tool may have switched to this version since the scan.
            if tools.owns(item.path), !tools.isLeftover(item.path) || !item.movesToTrash {
                let reason = "This version is in use"
                result.refusals[item.path] = .stillInUse
                result.skippedPaths[item.path] = reason
                recordCleanupLog(item, action: .skipped, source: logSource, reason: reason)
                continue
            }

            if item.category == .systemJunk, VarFolderPolicy.isEntry(item.path, roots: varFolderRoots) {
                let inspection = TmpJunkPolicy.inspect(
                    path: item.path,
                    now: Date(),
                    quietFor: VarFolderPolicy.quietTime(of: (item.path as NSString).lastPathComponent),
                    fileManager: fileManager
                )
                guard inspection.isOfferable else {
                    let reason = "Temporary entry is in use or younger than three days"
                    result.refusals[item.path] = .stillInUse
                    result.skippedPaths[item.path] = reason
                    recordCleanupLog(item, action: .skipped, source: logSource, reason: reason)
                    continue
                }
            }

            var usesTrash = unattended || item.movesToTrash
            var companionBytesGone: Int64 = 0
            do {
                let itemURL = URL(fileURLWithPath: item.path)
                guard !hasUnexpectedSymlink(in: item.path) else {
                    Logger.shared.log("Skipped symlink or unsafe path: \(item.path)", level: .warning)
                    let reason = "Unsafe path: a symlink points elsewhere."
                    result.refusals[item.path] = .outsideAllowedFolders
                    result.skippedPaths[item.path] = reason
                    recordCleanupLog(item, action: .skipped, source: logSource, reason: reason)
                    continue
                }
                guard fileManager.fileExists(atPath: item.path) else {
                    result.cleanedPaths.insert(item.path)
                    recordCleanupLog(
                        item,
                        action: .skipped,
                        source: logSource,
                        reason: "File no longer exists"
                    )
                    continue
                }
                let resolvedURL = itemURL.resolvingSymlinksInPath()
                let resolved = resolvedURL.path

                // Large files surfaced by scanLargeFiles are per-file items
                // under Downloads/Documents/Desktop; those get a narrower check
                // instead of the whole-subtree allow-list.
                let pathAccepted = tools.owns(item.path) ? resolved == item.path : isSafeToDelete(item: item, resolvedPath: resolved)
                guard pathAccepted else {
                    Logger.shared.log("Skipped symlink or unsafe path: \(item.path) -> \(resolved)", level: .warning)
                    let reason = "Outside the folders Awet cleans."
                    result.refusals[item.path] = .outsideAllowedFolders
                    result.skippedPaths[item.path] = reason
                    recordCleanupLog(item, action: .skipped, source: logSource, reason: reason)
                    continue
                }

                // Narrow the TOCTOU window: re-resolve right before the delete
                // and require the resolved path to still match. Any concurrent
                // swap between check and delete aborts the operation.
                let reResolved = itemURL.resolvingSymlinksInPath().path
                guard reResolved == resolved, !hasUnexpectedSymlink(in: item.path) else {
                    let msg = "Aborting delete: path resolution changed between check and unlink for \(item.path)"
                    Logger.shared.log(msg, level: .warning)
                    result.errors.append(msg)
                    result.refusals[item.path] = .outsideAllowedFolders
                    recordCleanupLog(item, action: .failed, source: logSource, reason: msg)
                    continue
                }

                // Re-check immutability and SIP protection right before the
                // delete: a flag can be set between the scan and the click.
                if FileProtection.isProtectedFromDeletion(path: resolved) {
                    let reason = "Protected by macOS (SIP)."
                    result.protectedPaths.insert(item.path)
                    result.refusals[item.path] = .protectedByMacOS
                    result.skippedPaths[item.path] = reason
                    Logger.shared.log("Skipping protected path: \(item.path)", level: .info)
                    recordCleanupLog(item, action: .skipped, source: logSource, reason: reason)
                    continue
                }

                let isManagedDerivedData = XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
                    item.path,
                    homeDirectory: homeDirectory
                ) || XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
                    resolved,
                    homeDirectory: homeDirectory
                )

                if item.category == .aiApps {
                    // Caches/logs are unlinked; opt-in history is moved to the
                    // Trash so it stays recoverable. An unattended clean moves
                    // every AI row there, cache or history. A session's
                    // companion folder goes before the transcript: a session
                    // that keeps its folder stays listed and can be tried again.
                    let useTrash = unattended || item.movesToTrash || (AIToolCleanupCatalog.entry(
                        for: item.path,
                        home: homeDirectory.path
                    )?.isOptIn ?? false)
                    usesTrash = useTrash
                    let logAction: CleanupLog.Action = useTrash ? .trashed : .removed
                    var removalError: String?
                    for companion in item.companionPaths {
                        if CleanupExclusions.excludes(companion, paths: exclusions) {
                            result.skippedPaths[companion] = "Excluded from cleanup."
                            recordCleanupLog(
                                item,
                                action: .skipped,
                                source: logSource,
                                reason: "Excluded from cleanup.",
                                path: companion
                            )
                            continue
                        }
                        guard !AIToolCleanupCatalog.isNeverTouch(companion),
                              fileManager.fileExists(atPath: companion),
                              !hasUnexpectedSymlink(in: companion) else {
                            if !fileManager.fileExists(atPath: companion) { continue }
                            removalError = "Refused AI tool companion path: \(companion)"
                            break
                        }
                        let companionURL = URL(fileURLWithPath: companion)
                        guard companionURL.resolvingSymlinksInPath().path == companion else {
                            removalError = "Refused AI tool companion path: \(companion)"
                            break
                        }
                        let bytes = FileSizeCalculator.privateSize(of: companionURL) ?? 0
                        if let trashed = try removeAIPath(at: companionURL, useTrash: useTrash) {
                            result.trashedPaths.insert(trashed)
                            result.trashedDestinations[companion] = trashed
                        }
                        companionBytesGone += bytes
                        cleanupLog.record(
                            source: logSource,
                            category: item.category.rawValue,
                            action: logAction,
                            path: companion,
                            bytes: nil
                        )
                    }
                    if removalError == nil, let trashed = try removeAIPath(at: resolvedURL, useTrash: useTrash) {
                        result.trashedPaths.insert(trashed)
                        result.trashedDestinations[item.path] = trashed
                    }
                    if removalError == nil {
                        recordCleanupLog(item, action: logAction, source: logSource, bytes: item.size)
                    }
                    if let removalError {
                        countPart(of: item, gone: companionBytesGone, usesTrash: useTrash, in: &result)
                        result.errors.append(removalError)
                        result.refusals[item.path] = .outsideAllowedFolders
                        Logger.shared.log("Clean failed: \(removalError)", level: .error)
                        recordCleanupLog(item, action: .failed, source: logSource, reason: removalError)
                    } else {
                        // A Trash move reclaims nothing until the user empties the
                        // Trash, so only unlinked caches and logs count as freed here.
                        if useTrash {
                            result.trashedSpace += item.size
                        } else {
                            result.freedSpace += item.size
                        }
                        result.itemsCleaned += 1
                        result.cleanedPaths.insert(item.path)
                    }
                    continue
                }

                let logAction: CleanupLog.Action
                if isManagedDerivedData {
                    usesTrash = true
                    // The legacy shared root predates XcodeBuildMCP's
                    // per-workspace lock, so only workspace DerivedData waits
                    // for the lock before moving to the Trash.
                    var lifecycleLock: XcodeBuildMCPDerivedDataSupport.LifecycleLock?
                    if XcodeBuildMCPDerivedDataSupport.workspaceKey(
                        forManagedDerivedDataPath: resolved,
                        homeDirectory: homeDirectory
                    ) != nil {
                        guard let acquired = XcodeBuildMCPDerivedDataSupport.acquireLifecycleLock(
                            forManagedDerivedDataPath: resolved,
                            homeDirectory: homeDirectory,
                            fileManager: fileManager
                        ) else {
                            let detail = "Skipped XcodeBuildMCP DerivedData: lifecycle lock is unavailable: \(item.path)"
                            Logger.shared.log(detail, level: .warning)
                            result.refusals[item.path] = .appIsOpen("Xcode")
                            result.skippedPaths[item.path] = "In use by a running Xcode build."
                            result.errors.append(detail)
                            continue
                        }
                        lifecycleLock = acquired
                    }
                    defer {
                        if let lifecycleLock {
                            XcodeBuildMCPDerivedDataSupport.releaseLifecycleLock(
                                lifecycleLock,
                                fileManager: fileManager
                            )
                        }
                    }
                    // Awet's safety contract is Trash-only for recoverable
                    // cleanup. XcodeBuildMCP DerivedData must not be unlinked.
                    if let trashedPath = try trashOperation(resolvedURL) {
                        result.trashedPaths.insert(trashedPath)
                        result.trashedDestinations[item.path] = trashedPath
                    }
                    // Trashed, not unlinked: the bytes are still on disk until
                    // the Trash is emptied (which records them itself), so this
                    // item must not add to freedSpace here.
                    result.trashedSpace += item.size
                    logAction = .trashed
                } else if item.movesToTrash || unattended {
                    // Rows the user opted into that hold work rather than junk
                    // (Xcode Archives) leave through the Trash so they stay
                    // recoverable. An unattended clean sends every row there
                    // for the same reason: nobody is watching to undo it.
                    if let trashedPath = try trashOperation(resolvedURL) {
                        result.trashedPaths.insert(trashedPath)
                        result.trashedDestinations[item.path] = trashedPath
                    }
                    result.trashedSpace += item.size
                    logAction = .trashed
                } else {
                    try ReadOnlyRemoval.remove(itemURL)
                    result.freedSpace += item.size
                    logAction = .removed
                }
                result.itemsCleaned += 1
                result.cleanedPaths.insert(item.path)
                recordCleanupLog(item, action: logAction, source: logSource, bytes: item.size)
            } catch {
                // A move is whole or not at all; a delete can stop halfway.
                let gone = usesTrash
                    ? companionBytesGone
                    : item.size - ([item.path] + item.companionPaths).reduce(Int64(0)) {
                        $0 + (FileSizeCalculator.privateSize(of: URL(fileURLWithPath: $1)) ?? 0)
                    }
                countPart(of: item, gone: gone, usesTrash: usesTrash, in: &result)
                let nsError = error as NSError
                let isPermissionDenied =
                    (nsError.domain == NSCocoaErrorDomain &&
                        (nsError.code == NSFileWriteNoPermissionError ||
                         nsError.code == NSFileReadNoPermissionError)) ||
                    (nsError.domain == NSPOSIXErrorDomain &&
                        (nsError.code == Int(EACCES) || nsError.code == Int(EPERM)))
                result.refusals[item.path] = item.movesToTrash || (unattended && !isPermissionDenied)
                    ? .trashFailed(error.localizedDescription)
                    : isPermissionDenied ? .needsAdmin : .deleteFailed(error.localizedDescription)
                if item.movesToTrash {
                    // A recoverable row must never be escalated to the admin
                    // pass, which unlinks with /bin/rm: if the Trash move
                    // failed, report it and leave the file where it is.
                    let detail = "\(item.name) at \(item.path): \(error.localizedDescription)"
                    result.errors.append(detail)
                    Logger.shared.log("Clean failed: \(detail)", level: .error)
                    recordCleanupLog(item, action: .failed, source: logSource, reason: detail)
                    continue
                }
                if isPermissionDenied {
                    if unattended {
                        // A scheduled clean cannot ask for an administrator
                        // password, and it must not leave a delete half-done:
                        // the row stays where it is for the next manual review.
                        result.skippedPaths[item.path] = "Left for a manual clean: it needs administrator privileges."
                        Logger.shared.log("Scheduled clean left a root-owned path: \(item.path)", level: .info)
                        recordCleanupLog(
                            item,
                            action: .skipped,
                            source: logSource,
                            reason: "Needs administrator privileges; left for a manual clean."
                        )
                        continue
                    }
                    if item.category == .aiApps {
                        let detail = "AI app cleanup requires access as the current user: \(item.path)"
                        result.errors.append(detail)
                        Logger.shared.log(detail, level: .warning)
                        recordCleanupLog(item, action: .failed, source: logSource, reason: detail)
                        continue
                    }
                    if XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
                        item.path,
                        homeDirectory: homeDirectory
                    ) {
                        let detail = "Refusing administrator escalation for XcodeBuildMCP DerivedData: \(item.path)"
                        result.errors.append(detail)
                        Logger.shared.log(detail, level: .warning)
                        recordCleanupLog(item, action: .failed, source: logSource, reason: detail)
                        continue
                    }
                    // SIP-protected/immutable entries fail even as root, so
                    // escalating them just wastes an auth prompt and produces
                    // a bogus "survived admin removal" error. Record and move on.
                    if FileProtection.isProtectedFromDeletion(path: item.path) {
                        result.protectedPaths.insert(item.path)
                        result.refusals[item.path] = .protectedByMacOS
                        Logger.shared.log("Skipping SIP-protected path: \(item.path)", level: .info)
                        recordCleanupLog(
                            item,
                            action: .skipped,
                            source: logSource,
                            reason: "Protected by macOS (SIP)."
                        )
                        continue
                    }
                    // Defer to the admin pass — these are typically root-owned
                    // system caches that the user-level process can't unlink.
                    result.requiresAdmin.append(item)
                    Logger.shared.log("Deferring to admin pass: \(item.path)", level: .info)
                } else {
                    let detail = "\(item.name) at \(item.path): \(error.localizedDescription)"
                    result.errors.append(detail)
                    Logger.shared.log("Clean failed: \(detail)", level: .error)
                    recordCleanupLog(item, action: .failed, source: logSource, reason: detail)
                }
            }
        }

        return result
    }

    private func countPart(of item: CleanableItem, gone: Int64, usesTrash: Bool, in result: inout CleaningResult) {
        guard gone > 0 else { return }
        if usesTrash { result.trashedSpace += gone } else { result.freedSpace += gone }
        result.remainingSizes[item.path] = max(0, item.size - gone)
    }

    private func recordCleanupLog(
        _ item: CleanableItem,
        action: CleanupLog.Action,
        source: String,
        bytes: Int64? = nil,
        reason: String? = nil,
        path: String? = nil
    ) {
        cleanupLog.record(
            source: source,
            category: item.category.rawValue,
            action: action,
            path: path ?? item.path,
            bytes: bytes,
            reason: reason
        )
    }

    // MARK: - Docker

    /// Runs `docker system prune -f` (no -a: tagged images and running
    /// containers survive) and reports the bytes Docker says it reclaimed.
    /// This is the clean action behind the virtual "Docker prune" item —
    /// with a VM-based runtime (Docker Desktop, OrbStack) the junk lives
    /// inside the VM disk, unreachable by any file unlink from the host.
    /// Returns a friendly error when no CLI is installed or the daemon is
    /// not running — common with OrbStack, which only runs on demand.
    func pruneDockerSystem() async -> (freed: Int64, error: String?) {
        guard let dockerBin = dockerBinaryPaths.first(where: { fileManager.isExecutableFile(atPath: $0) }) else {
            return (0, "Docker CLI not found — install Docker Desktop or OrbStack")
        }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: dockerBin)
        task.arguments = ["system", "prune", "-f"]
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        task.standardOutput = stdoutPipe
        task.standardError = stderrPipe
        do {
            try task.run()
        } catch {
            Logger.shared.log("docker system prune failed to launch: \(error.localizedDescription)", level: .error)
            return (0, "Couldn't run docker system prune: \(error.localizedDescription)")
        }
        // Drain both pipes BEFORE waiting: prune lists every deleted object
        // and can overflow the 64 KB pipe buffer, deadlocking waitUntilExit.
        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()

        guard task.terminationStatus == 0 else {
            let stderrText = String(data: errData, encoding: .utf8) ?? ""
            if stderrText.contains("Cannot connect") || stderrText.contains("dial unix")
                || stderrText.contains("daemon") {
                return (0, "Docker isn't running — start Docker Desktop or OrbStack, then clean again")
            }
            Logger.shared.log("docker system prune exited \(task.terminationStatus): \(stderrText)", level: .error)
            return (0, "docker system prune failed (exit \(task.terminationStatus))")
        }

        // Final line reads "Total reclaimed space: 1.234GB" ("0B" when idle).
        let output = String(data: outData, encoding: .utf8) ?? ""
        if let line = output.split(separator: "\n").last(where: { $0.contains("Total reclaimed space:") }),
           let raw = line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces),
           let bytes = parseDockerBytes(raw) {
            Logger.shared.log("docker system prune reclaimed \(bytes) bytes", level: .info)
            return (bytes, nil)
        }
        return (0, nil)
    }

    // MARK: - Simulator Runtimes

    /// Deletes one simulator runtime disk image via
    /// `xcrun simctl runtime delete <identifier>`. Uses the scan-time size as
    /// the freed estimate — simctl does not print reclaimable bytes.
    /// When `xcrun` is missing, returns a clear error and does not attempt
    /// a Process launch (avoids a cryptic "No such file" failure).
    func deleteSimulatorRuntime(identifier: String, reportedSize: Int64) async -> (freed: Int64, cleaned: Bool, error: String?) {
        guard SimulatorRuntimeSupport.isXcrunAvailable() else {
            return (0, false, SimulatorRuntimeSupport.missingXcrunMessage)
        }

        let result = SimulatorRuntimeSupport.runXcrun(["simctl", "runtime", "delete", identifier])
        guard result.status == 0 else {
            let detail = result.stderr.isEmpty ? result.stdout : result.stderr
            if detail == SimulatorRuntimeSupport.missingXcrunMessage {
                return (0, false, SimulatorRuntimeSupport.missingXcrunMessage)
            }
            if detail.localizedCaseInsensitiveContains("CoreSimulator")
                || detail.localizedCaseInsensitiveContains("simdiskimaged") {
                return (0, false, "Simulator services unavailable — open Xcode once, then try again")
            }
            Logger.shared.log("simctl runtime delete \(identifier) exited \(result.status): \(detail)", level: .error)
            return (0, false, "Couldn't delete simulator runtime \(identifier)")
        }

        Logger.shared.log("Deleted simulator runtime \(identifier) (~\(reportedSize) bytes)", level: .info)
        return (reportedSize, true, nil)
    }

    /// Parse Docker's compact size format ("1.23GB", "456MB", "789kB", "0B").
    private func parseDockerBytes(_ s: String) -> Int64? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let units: [(String, Double)] = [
            ("TB", 1_000_000_000_000),
            ("GB", 1_000_000_000),
            ("MB", 1_000_000),
            ("kB", 1_000),
            ("KB", 1_000),
            ("B", 1),
        ]
        for (suffix, multiplier) in units {
            if trimmed.hasSuffix(suffix) {
                let numberPart = String(trimmed.dropLast(suffix.count))
                if let value = Double(numberPart) {
                    return Int64(value * multiplier)
                }
            }
        }
        return nil
    }

        // MARK: - Helpers

    private func isSafeToDelete(
        item: CleanableItem,
        resolvedPath: String,
        includeUninstallPaths: Bool = false
    ) -> Bool {
        if item.category == .aiApps {
            return item.path == resolvedPath
                && AIToolCleanupCatalog.accepts(item: item, home: homeDirectory.path)
        }
        let originalIsManaged = XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
            item.path,
            homeDirectory: homeDirectory
        )
        let resolvedIsManaged = XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
            resolvedPath,
            homeDirectory: homeDirectory
        )

        // A managed path must remain managed after symlink resolution. Do not
        // fall through to broader roots such as Application Support: that
        // would turn a symlinked XcodeBuildMCP root into an allow-list bypass.
        if originalIsManaged || resolvedIsManaged {
            let original = (item.path as NSString).standardizingPath
            let resolved = (resolvedPath as NSString).standardizingPath
            return originalIsManaged && resolvedIsManaged && original == resolved
        }
        // Installers, like large files, are arbitrary single files inside the
        // user's own folders — the category-scoped allow-lists below do not
        // cover them, so they ride the same per-file rule.
        if item.category == .largeFiles || item.category == .installers {
            return isExplicitSingleFileDeletable(resolvedPath: resolvedPath)
        }
        return isSafeToDelete(resolvedPath: resolvedPath)
            || (includeUninstallPaths && isSafeUninstallEscalationPath(resolvedPath))
    }

    /// Removes one allow-listed AI tool path. Returns the Trash destination when
    /// an opt-in history item was moved instead of unlinked.
    private func removeAIPath(at url: URL, useTrash: Bool) throws -> String? {
        if useTrash {
            return try trashOperation(url)
        }
        try fileManager.removeItem(at: url)
        return nil
    }

    private static let sharedLibraryFolders = [
        "Application Support", "Caches", "Containers", "Group Containers", "HTTPStorages", "LaunchAgents",
        "Logs", "Preferences", "Saved Application State", "WebKit",
    ]

    /// Validates that a resolved path is safe to delete.
    /// Prevents symlink attacks where a link in ~/Library/Caches points to ~/.ssh.
    /// Downloads, Documents, and Desktop are intentionally NOT whole-subtree
    /// allow-listed - scanLargeFiles emits per-file items instead, so those
    /// deletions can still happen through the explicit per-item flow.
    private func isSafeToDelete(resolvedPath: String) -> Bool {
        let home = homeDirectory.path
        // Cloud File Provider state is never deletable, whatever category asked
        // and whichever allowed root it happens to sit under (issue #142).
        // Checked before the allowlist because several provider directories live
        // inside ~/Library/Caches and ~/Library/Application Support, which are
        // themselves allowed roots.
        if ProviderPaths.isProviderOwned(resolvedPath, homeDirectory: homeDirectory) {
            Logger.shared.log(
                "Refusing to delete cloud provider state: \(resolvedPath)",
                level: .warning
            )
            return false
        }

        let allowedRoots = [
            "\(home)/Library/Caches",
            "\(home)/Library/Logs",
            "\(home)/Library/Saved Application State",
            "\(home)/Library/HTTPStorages",
            "\(home)/Library/WebKit",
            "\(home)/Library/Containers",
            "\(home)/Library/Group Containers",
            "\(home)/Library/Application Support",
            "\(home)/Library/Preferences",
            "\(home)/Library/LaunchAgents",
            "\(home)/Library/Mail Downloads",
            "\(home)/Library/Developer/Xcode/DerivedData",
            "\(home)/Library/Developer/Xcode/Archives",
            "\(home)/Library/Developer/CoreSimulator/Caches",
            "\(home)/Library/Developer/Xcode/iOS DeviceSupport",
            "\(home)/Library/Developer/Xcode/watchOS DeviceSupport",
            "\(home)/Library/Developer/Xcode/tvOS DeviceSupport",
            "\(home)/Library/Developer/XCTestDevices",
            "\(home)/Library/Developer/Xcode/UserData/Previews",
            "\(home)/Library/Developer/Xcode/DocumentationCache",
            "\(home)/Library/org.swift.swiftpm",
            "\(home)/Library/pnpm/store",
            "\(home)/.npm",
            "\(home)/.pnpm-store",
            "\(home)/.cache/yarn",
            "\(home)/.cache/pnpm",
            "\(home)/.cache/pip",
            "\(home)/.local/share/pnpm/store",
            "\(home)/Library/Containers/com.docker.docker",
            // Docker/OrbStack cache + log roots surfaced by scanDockerCache.
            // Without these the items scan fine but every delete is refused
            // as "unsafe path" — the category looked broken. Narrow roots
            // only; ~/.docker itself holds config.json and TLS certs, and
            // ~/.orbstack/data is the VM disk, so neither is allow-listed.
            "\(home)/.docker/cli-plugins/.cache",
            "\(home)/.docker/buildx/cache",
            "\(home)/.orbstack/log",
            "\(home)/.android/avd",
            "/Library/Caches",
            "/Library/Logs",
            "/opt/homebrew/Library/Caches",
            "/usr/local/Homebrew/Library/Caches",
            "/private/var/log",
            "/private/var/tmp",
            "/private/tmp",
            // /var is a symlink to /private/var, and resolvingSymlinksInPath
            // gives the /var form. Both spellings must be allow-listed or
            // every system log/tmp deletion silently fails the safety check.
            "/var/log",
            "/var/tmp",
            "/tmp",
        ]
        // Either the path equals an allow-listed root (whole-subtree wipe by
        // the scanner that emits the root itself, e.g. DerivedData) or it
        // sits strictly inside one. The trailing "/" on the prefix match
        // prevents siblings like "/tmpfoo" from sneaking past "/tmp".
        let normalized = (resolvedPath as NSString).standardizingPath
        if VarFolderPolicy.isEntry(normalized, roots: varFolderRoots) { return true }
        if PackageStore.at(normalized, home: home) != nil { return true }
        // One simulator or one update file, never the folder that holds them.
        let (folder, name) = ((normalized as NSString).deletingLastPathComponent, (normalized as NSString).lastPathComponent)
        if folder == NewJunkScanner.simulatorFolder(home: home), UUID(uuidString: name) != nil { return true }
        if NewJunkScanner.deviceUpdateFolders(home: home).contains(folder), name.lowercased().hasSuffix(".ipsw") { return true }
        // These hold every app's data. One app's folder may go, all of them never.
        if Self.sharedLibraryFolders.contains(where: { normalized == "\(home)/Library/\($0)" }) { return false }
        return allowedRoots.contains { root in
            if normalized == root { return true }
            let rootWithSeparator = root.hasSuffix("/") ? root : root + "/"
            return normalized.hasPrefix(rootWithSeparator)
        }
    }

    /// Allows the app uninstaller to escalate only the protected roots it
    /// owns, and only their direct children. The shape rules live in
    /// `UninstallEscalationPolicy` so they can be tested without the cleaner.
    private func isSafeUninstallEscalationPath(_ path: String) -> Bool {
        UninstallEscalationPolicy.allows(path, home: homeDirectory.path)
    }

    private func hasUnexpectedSymlink(in path: String) -> Bool {
        var url = URL(fileURLWithPath: path).standardizedFileURL
        while url.path != "/" {
            let current = url.path
            let type = (try? fileManager.attributesOfItem(atPath: current)[.type]) as? FileAttributeType
            if type == .typeSymbolicLink, current != "/tmp", current != "/var" {
                return true
            }
            let parent = url.deletingLastPathComponent()
            if parent.path == current { break }
            url = parent
        }
        return false
    }

    /// Allow a single-file delete in the places of `LargeFilePlaces` when it
    /// was explicitly surfaced by a scanner (e.g. scanLargeFiles). Whole-subtree
    /// deletion of those roots remains blocked.
    func isExplicitSingleFileDeletable(resolvedPath: String) -> Bool {
        let normalized = (resolvedPath as NSString).standardizingPath
        // A directory or symlink may have replaced the scanned file. Only a
        // regular file may use the per-file allowance; anything else falls
        // back to the whole-subtree deny.
        guard let attributes = try? fileManager.attributesOfItem(atPath: normalized),
              (attributes[.type] as? FileAttributeType) == .typeRegular else {
            return false
        }
        return LargeFilePlaces.contain(normalized, home: homeDirectory.path)
    }

}
