import Foundation

/// Whether the All Spaces feature exists on this Mac.
///
/// The feature writes the wallpaper store of macOS 14 and newer. The toggle
/// stays visible on macOS 13, so the user sees what the app offers, but it
/// cannot be turned on there.
enum AllSpacesSupport {
    static var isAvailable: Bool {
        if #available(macOS 14, *) {
            return true
        }
        return false
    }
}

/// The failure of an apply.
struct AllSpacesApplyFailure: Error, LocalizedError, Equatable {
    /// The wallpaper that could not be put on every Space.
    let imagePath: String
    /// Why the apply failed.
    let reason: String

    var errorDescription: String? {
        let name = URL(fileURLWithPath: imagePath).lastPathComponent
        return "The wallpaper \(name) could not be put on every Space. \(reason)"
    }
}

enum AllSpacesApplierError: Error, LocalizedError, Equatable {
    case wallpaperNotFound(path: String)
    case storeNotFound(path: String)
    case backupFailed(path: String, reason: String)
    case verificationFailed(attempts: Int)
    case storeFailure(reason: String)
    case agentDidNotComeBack
    case agentWasNotRunning

    var errorDescription: String? {
        switch self {
        case .wallpaperNotFound(let path):
            return "The wallpaper file is missing: \(path)"
        case .storeNotFound:
            return "This feature needs macOS 14 or newer, because this Mac has no wallpaper store."
        case .backupFailed(let path, let reason):
            return "The wallpaper store could not be backed up to \(path): \(reason)"
        case .verificationFailed(let attempts):
            return "The wallpaper store did not keep the wallpaper after \(attempts) tries."
        case .storeFailure(let reason):
            return reason
        case .agentDidNotComeBack:
            return "The wallpaper agent of macOS did not come back in time. "
                + "The wallpaper store was written, but the app could not check it."
        case .agentWasNotRunning:
            return "The wallpaper agent of macOS was not running."
        }
    }
}

/// The wallpaper agent of macOS.
///
/// The agent is an XPC service of launchd, so `NSWorkspace` does not list
/// it. Its processes are found with `pgrep`.
struct WallpaperAgent: Sendable {
    /// Restarts the agent, so it reads the store again.
    var restart: @Sendable () -> Void
    /// The identifiers of the agent processes that run.
    var identifiers: @Sendable () -> [Int]
    /// The seconds the applier waits for the agent to come back.
    var restartTimeout: TimeInterval
    /// The seconds the store is given to settle after the agent came back.
    var settleTime: TimeInterval

    /// The agent of the Mac the app runs on.
    static let live = WallpaperAgent(
        restart: { AllSpacesApplier.restartWallpaperAgent() },
        identifiers: { AllSpacesApplier.runningAgentProcessIdentifiers() },
        restartTimeout: 5,
        settleTime: 0.3
    )
}

/// Puts the wallpaper on every Space.
///
/// The wallpaper agent keeps the wallpaper of every Space and Display in its
/// store file. The app writes that file and restarts the agent, so the
/// wallpaper reaches every Space.
///
/// macOS has no public way to ask which wallpaper a Space shows, so the app
/// cannot prove that the wallpaper reached every Space. It proves that the
/// store still holds the wallpaper after the agent restarted and came back,
/// and it reports a failure when there was no agent that could read the
/// store.
///
/// The work runs on a queue of its own: it reads and writes files, restarts
/// the agent and reads the store again. That takes longer than the main
/// actor may be blocked, because the interface would freeze while the
/// desktop flickers.
@MainActor
class AllSpacesApplier {

    /// The backup of the store, taken once before the first write.
    ///
    /// The backup lives in the folder of the app, not next to the store.
    nonisolated static var defaultBackupURL: URL {
        SettingsManager.defaultSettingsDirectory
            .appendingPathComponent("WallpaperIndex.plist.backup", isDirectory: false)
    }

    /// Reports the result of the apply.
    ///
    /// The result is reported on the main actor: the failure when the apply
    /// could not be proven, the success when the store still holds the
    /// wallpaper after the agent came back.
    var onResult: (@MainActor (Result<Void, AllSpacesApplyFailure>) -> Void)?

    /// The queue the work runs on.
    ///
    /// The queue is serial, so two applies cannot write the store at the
    /// same time.
    private static let workQueue = DispatchQueue(
        label: "com.wallpaper-selector.all-spaces",
        qos: .userInitiated
    )

    /// The store the applier writes.
    ///
    /// A test reads it to make sure the store of macOS is never written.
    let storeURL: URL

    private let store: WallpaperStore
    private let backupURL: URL
    private let agent: WallpaperAgent

    /// The apply that waits to run, if any.
    ///
    /// Only one apply waits, because only one apply runs at a time. A new
    /// apply replaces the waiting one, and the replaced apply never runs.
    private var pendingWork: PendingApply?

    /// Whether an apply is running, or its result is on the way to the main
    /// actor and the waiting apply has not been taken yet.
    private var isApplying = false

    /// An apply that has not run yet.
    private struct PendingApply {
        let work: AllSpacesWork
        let imageURL: URL
    }

    /// The store and the agent have to be passed, so a test cannot write the
    /// store of macOS and kill the wallpaper agent of the user by accident.
    init(
        storeURL: URL,
        backupURL: URL = AllSpacesApplier.defaultBackupURL,
        agent: WallpaperAgent
    ) {
        self.store = WallpaperStore()
        self.storeURL = storeURL
        self.backupURL = backupURL
        self.agent = agent
    }

    /// Puts the wallpaper on every Space.
    ///
    /// The call returns at once, because the work runs on the queue of the
    /// applier. The result is reported through `onResult` on the main actor.
    ///
    /// Rapid picks coalesce latest-wins: while an apply runs, a new pick
    /// replaces the apply that waits, and only the latest waiting pick runs
    /// after the running one. A replaced apply reports no result, because a
    /// newer pick already replaced it and a failure report for it would
    /// mislead the interface. The running apply always reports its result.
    func apply(_ imageURL: URL, pins: [String: URL] = [:], spaceIDs: [String] = []) {
        let work = AllSpacesWork(
            store: store,
            storeURL: storeURL,
            backupURL: backupURL,
            agent: agent,
            pins: pins,
            spaceIDs: spaceIDs
        )
        // Superseded applies are dropped silently: this apply replaces any
        // apply that has not started yet, and a newer pick already replaced
        // the replaced one. Reporting a failure for it would mislead the
        // interface, so it never runs and never reports.
        pendingWork = PendingApply(work: work, imageURL: imageURL)
        guard !isApplying else { return }
        isApplying = true
        runNextPending()
    }

    /// Runs the waiting apply, or stops when no apply waits.
    ///
    /// This runs on the main actor, like `apply(_:pins:spaceIDs:)`, so
    /// taking the waiting apply and clearing `isApplying` cannot race a
    /// new pick. The next waiting apply is taken only after the result of
    /// the running one was reported, so results arrive in the order the
    /// applies ran. A pick made from `onResult` itself waits in
    /// `pendingWork` and is taken by the call after the report.
    private func runNextPending() {
        guard let pending = pendingWork else {
            isApplying = false
            return
        }
        pendingWork = nil
        Self.workQueue.async { [weak self] in
            let result = pending.work.run(pending.imageURL)
            Task { @MainActor in
                guard let self else { return }
                self.onResult?(result)
                self.runNextPending()
            }
        }
    }

    /// Restarts the wallpaper agent, so it reads the store that was written.
    ///
    /// The agent is started by launchd, so it comes back on its own. The
    /// `killall` only waits for itself, so the caller waits for the new
    /// agent with `AllSpacesWork.waitForAgent`.
    nonisolated static func restartWallpaperAgent() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["WallpaperAgent"]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            // The agent is started by launchd, so a missing `killall` only
            // means that the agent keeps running. The check of the store
            // reports that.
        }
    }

    /// The identifiers of the running wallpaper agent processes.
    ///
    /// The agent is an XPC service of launchd, so `NSWorkspace` does not
    /// list it. `pgrep` finds it by its exact name. Only the processes of
    /// the user of this session count, so another user of Fast User Switching
    /// cannot make the wait think that the agent of this session is alive.
    /// A missing `pgrep` gives no identifier at all.
    nonisolated static func runningAgentProcessIdentifiers() -> [Int] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-x", "-u", String(getuid()), "WallpaperAgent"]
        let output = Pipe()
        process.standardOutput = output
        do {
            try process.run()
        } catch {
            return []
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
            .split(separator: "\n")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }
}

/// The work of the applier.
///
/// It runs off the main actor, so it carries everything it needs on its own.
/// The store holds closures, so the struct is unchecked: the closures only
/// run on the queue of the applier.
private struct AllSpacesWork: @unchecked Sendable {
    let store: WallpaperStore
    let storeURL: URL
    let backupURL: URL
    let agent: WallpaperAgent
    /// The wallpaper a Space keeps, keyed by the id of the Space.
    let pins: [String: URL]
    /// The Spaces that get the default wallpaper.
    let spaceIDs: [String]

    /// The number of times the store is written before the apply is given up.
    ///
    /// shortcut: the agent can write the store from its own memory while it
    /// is dying, so the wallpaper is written again. Three tries are enough
    /// in practice; the apply fails when the agent keeps overwriting the
    /// store.
    private static let maximumAttempts = 3

    /// The seconds between two looks at the processes of the agent.
    private static let pollInterval: TimeInterval = 0.2

    /// The seconds the app waits for a running agent before the first write.
    private static let agentStartupTimeout: TimeInterval = 1.5

    /// The seconds between two tries, so launchd is not asked to respawn the
    /// agent three times in under a second.
    private static let retryInterval: TimeInterval = 1

    func run(_ imageURL: URL) -> Result<Void, AllSpacesApplyFailure> {
        do {
            try applyWallpaper(imageURL)
            return .success(())
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return .failure(AllSpacesApplyFailure(imagePath: imageURL.path, reason: reason))
        }
    }

    private func applyWallpaper(_ imageURL: URL) throws {
        guard FileManager.default.fileExists(atPath: imageURL.path) else {
            throw AllSpacesApplierError.wallpaperNotFound(path: imageURL.path)
        }
        for (_, pin) in pins where !FileManager.default.fileExists(atPath: pin.path) {
            throw AllSpacesApplierError.wallpaperNotFound(path: pin.path)
        }
        guard FileManager.default.fileExists(atPath: storeURL.path) else {
            throw AllSpacesApplierError.storeNotFound(path: storeURL.path)
        }

        try takeBackup()
        // Without a running agent there is nothing that could read the store,
        // so the write could not be proven. The agent is looked up once with
        // a grace period, because launchd may still be starting it.
        try waitForRunningAgent()

        for attempt in 1...Self.maximumAttempts {
            if attempt > 1 {
                Thread.sleep(forTimeInterval: Self.retryInterval)
            }
            // The agent is looked up before it is killed, so a new agent can
            // be told from the old one. An empty list is not fatal here: the
            // agent can vanish between the preflight and the write, and the
            // wait below then accepts any agent that runs.
            let agentsBefore = agent.identifiers()
            try patch(imageURL)
            agent.restart()
            switch waitForAgent(after: agentsBefore) {
            case .cameBack:
                // The new agent reads the store and writes it again, so the
                // store is given a moment before it is checked.
                Thread.sleep(forTimeInterval: agent.settleTime)
            case .timedOut:
                // The agent is still alive and can write the store from its
                // own memory, so the wallpaper cannot be checked.
                throw AllSpacesApplierError.agentDidNotComeBack
            }
            // The check reads the file the app wrote, so it proves that the
            // store still holds the wallpaper after the agent came back.
            //
            // shortcut: the `LastSet` of the store cannot tell the write of
            // the app from the write of the agent, because the patch of the
            // app writes `LastSet` itself. Upgrade this when macOS can be
            // asked which wallpaper a Space shows.
            let kept = pins.isEmpty
                ? (store.holdsWallpaper(imageURL, inStoreAt: storeURL)
                    || store.holdsWallpaperInEverySpace(imageURL, inStoreAt: storeURL))
                : store.holdsWallpapers(
                    default: imageURL,
                    pins: pins,
                    spaceIDs: spaceIDs,
                    inStoreAt: storeURL
                )
            guard kept else { continue }
            return
        }
        throw AllSpacesApplierError.verificationFailed(attempts: Self.maximumAttempts)
    }

    /// Waits for a running agent before the store is written.
    ///
    /// The wait is a grace period: an agent that launchd is still starting is
    /// not reported as missing right away.
    private func waitForRunningAgent() throws {
        let deadline = DispatchTime.now() + Self.agentStartupTimeout
        while true {
            guard agent.identifiers().isEmpty else { return }
            guard DispatchTime.now() < deadline else {
                throw AllSpacesApplierError.agentWasNotRunning
            }
            Thread.sleep(forTimeInterval: Self.pollInterval)
        }
    }

    /// What the wait for the wallpaper agent saw.
    private enum AgentWait {
        /// A new agent came back.
        case cameBack
        /// The agent was running and did not come back in time.
        case timedOut
    }

    /// Waits until the agent has stopped and a new one runs.
    ///
    /// The store is only checked after the agent came back: an agent that is
    /// still alive can write the store from its own memory, and then the
    /// check would pass while the wallpaper is gone a moment later.
    ///
    /// An empty `previous` means that no agent was seen before the write, so
    /// there is no old agent to wait for, and any running agent is the one
    /// that reads the store.
    private func waitForAgent(after previous: [Int]) -> AgentWait {
        let deadline = DispatchTime.now() + agent.restartTimeout
        while true {
            let current = agent.identifiers()
            let oldIsGone = previous.allSatisfy { !current.contains($0) }
            let newAgentRuns = previous.isEmpty
                ? !current.isEmpty
                : current.contains { !previous.contains($0) }
            if oldIsGone && newAgentRuns { return .cameBack }
            guard DispatchTime.now() < deadline else { return .timedOut }
            Thread.sleep(forTimeInterval: Self.pollInterval)
        }
    }

    /// Writes the wallpaper into the store.
    private func patch(_ imageURL: URL) throws {
        do {
            if pins.isEmpty {
                try store.setWallpaper(imageURL, inStoreAt: storeURL)
            } else {
                var contents = try store.read(at: storeURL)
                try store.setWallpapers(
                    default: imageURL,
                    pins: pins,
                    spaceIDs: spaceIDs,
                    in: &contents
                )
                try store.write(contents, to: storeURL)
            }
        } catch let error as WallpaperStoreError {
            throw AllSpacesApplierError.storeFailure(reason: error.errorDescription ?? "")
        }
    }

    /// Takes the backup of the store once.
    ///
    /// The backup is never overwritten, so it always holds the store as it
    /// was before All Spaces wrote it. The current-Space wallpaper may already
    /// be applied at this point; the global and per-Space containers this
    /// feature writes are untouched. The content is read and parsed as a
    /// property list first, so a backup that cannot be put back is never
    /// written.
    private func takeBackup() throws {
        guard !FileManager.default.fileExists(atPath: backupURL.path) else { return }
        do {
            let data = try Data(contentsOf: storeURL)
            var format = PropertyListSerialization.PropertyListFormat.binary
            let plist = try PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: &format
            )
            guard plist as? [String: Any] != nil else {
                throw AllSpacesApplierError.backupFailed(
                    path: backupURL.path,
                    reason: "the store is not a property list dictionary"
                )
            }
            try FileManager.default.createDirectory(
                at: backupURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: backupURL, options: .atomic)
        } catch let error as AllSpacesApplierError {
            throw error
        } catch {
            throw AllSpacesApplierError.backupFailed(path: backupURL.path, reason: error.localizedDescription)
        }
    }
}
