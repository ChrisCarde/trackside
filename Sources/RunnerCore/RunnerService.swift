import Foundation
import Synchronization

public enum ServiceState: Equatable, Sendable {
    case running(pid: Int32)
    /// Loaded, but launchd has no live process for it (restarting or crashing).
    case waiting
    case stopped
    /// launchd didn't say.
    case unknown
}

/// What the stop sequence needs from launchd; tests substitute a fake.
public protocol ServiceControl: Sendable {
    func state() async -> ServiceState
    /// Sends `signal` and returns false if the process is already gone.
    func send(_ signal: Int32, to pid: Int32) -> Bool
    /// Finishes once the process has exited.
    func exit(of pid: Int32) -> AsyncStream<Void>
    func load() async throws
    func unload() async throws
    /// Starts the process of a loaded service now, if launchd hasn't already.
    func kick() async
    /// Has macOS start it at login, or not, as the `RunPolicy` says.
    func applyPolicy() async
    func startsAtLogin() async -> Bool
}

public struct ServiceError: LocalizedError, Equatable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// Who keeps GitLab Runner going.
public enum RunPolicy: String, Sendable {
    /// It runs while Trackside is open, and only then.
    case whileOpen
    /// macOS starts it at login, and it carries on without Trackside.
    case always

    /// nil until it is decided. Never cached: the app and its helper are two processes.
    public static var saved: RunPolicy? {
        get { UserDefaults.standard.string(forKey: "runPolicy").flatMap(RunPolicy.init) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: "runPolicy") }
    }
}

/// GitLab Runner as a background service of this user, whoever set it up.
public final class LaunchdService: ServiceControl {
    typealias Run = @Sendable (_ tool: String, _ arguments: [String], _ timeout: TimeInterval) async throws -> Command.Output

    /// Homebrew, Homebrew before September 2026, and GitLab's own `gitlab-runner install`.
    static let usual = ["sh.brew.gitlab-runner", "homebrew.mxcl.gitlab-runner", "gitlab-runner"].map {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents/\($0).plist")
    }

    private let plists: [URL]
    /// The one found last.
    private let current: Mutex<URL>
    private let policy: @Sendable () -> RunPolicy?
    /// nil if Homebrew must not be asked to set up a service.
    private let hasFormula: (@Sendable () -> Bool)?
    private let run: Run

    /// `TRACKSIDE_SERVICE` points the app at another service's plist, for trying it out.
    public convenience init() {
        let run: Run = { try await Command.run($0, $1, timeout: $2) }
        if let other = ProcessInfo.processInfo.environment["TRACKSIDE_SERVICE"] {
            self.init(plists: [URL(fileURLWithPath: other)], policy: { RunPolicy.saved }, hasFormula: nil, run: run)
        } else {
            self.init(plists: Self.usual, policy: { RunPolicy.saved }, hasFormula: { Homebrew.has("gitlab-runner") }, run: run)
        }
    }

    init(plists: [URL], policy: @escaping @Sendable () -> RunPolicy?, hasFormula: (@Sendable () -> Bool)?, run: @escaping Run) {
        self.plists = plists
        self.policy = policy
        self.hasFormula = hasFormula
        self.run = run
        current = Mutex(plists.first(where: Self.exists) ?? plists[0])
    }

    private static func exists(_ plist: URL) -> Bool { FileManager.default.fileExists(atPath: plist.path) }

    private static func label(_ plist: URL) -> String {
        struct Job: Decodable { let Label: String }
        let job = (try? Data(contentsOf: plist)).flatMap { try? PropertyListDecoder().decode(Job.self, from: $0) }
        return job?.Label ?? plist.deletingPathExtension().lastPathComponent
    }

    private var domain: String { "gui/\(getuid())" }
    private func target(_ plist: URL) -> String { "\(domain)/\(Self.label(plist))" }
    private var target: String { target(current.withLock { $0 }) }

    @discardableResult
    private func launchctl(_ arguments: String...) async throws -> Command.Output { try await run("launchctl", arguments, 15) }

    public func state() async -> ServiceState {
        // Only while the known one is off can it be another one.
        let known = current.withLock { $0 }
        for plist in [known] + plists.filter({ $0 != known }) {
            guard let output = try? await launchctl("print", target(plist)) else { return .unknown }
            if output.status == Self.notFound { continue }
            guard output.succeeded else { return .unknown }
            current.withLock { $0 = plist }
            return Self.parse(output.stdout)
        }
        return .stopped
    }

    /// What `launchctl print` exits with for a service that isn't loaded.
    static let notFound: Int32 = 113

    static func parse(_ text: String) -> ServiceState {
        // Top-level keys are indented by exactly one tab; nested ones by more.
        for line in text.split(separator: "\n") where line.hasPrefix("\tpid = ") {
            // This number gets signals: 0 and below would mean many processes, and 1 is launchd itself.
            if let pid = Int32(line.dropFirst("\tpid = ".count)), pid > 1 { return .running(pid: pid) }
            return .unknown
        }
        // It has no process only if launchd says so. Unloading one that is running would kill its jobs.
        let state = text.split(separator: "\n").first { $0.hasPrefix("\tstate = ") }?.dropFirst("\tstate = ".count)
        return state == nil || state == "running" ? .unknown : .waiting
    }

    public func send(_ signal: Int32, to pid: Int32) -> Bool { kill(pid, signal) == 0 }

    public func exit(of pid: Int32) -> AsyncStream<Void> {
        AsyncStream { continuation in
            let source = DispatchSource.makeProcessSource(
                identifier: pid, eventMask: .exit, queue: .global(qos: .userInteractive))
            source.setEventHandler { continuation.finish() }
            continuation.onTermination = { _ in source.cancel() }
            source.activate()
            if kill(pid, 0) != 0 && errno == ESRCH { continuation.finish() }
        }
    }

    public func load() async throws {
        let known = current.withLock { $0 }
        guard let plist = ([known] + plists).first(where: Self.exists) else { return try await create() }
        current.withLock { $0 = plist }
        // launchd refuses to load a disabled service.
        try await launchctl("enable", target(plist))
        let output = try await launchctl("bootstrap", domain, plist.path)
        if !output.succeeded, [.stopped, .unknown].contains(await state()) {
            throw ServiceError("macOS couldn't start GitLab Runner (launchctl error \(output.status)).")
        }
        await applyPolicy()
    }

    /// `brew services stop` removes the plist, and a new install has none yet; Homebrew can make one.
    private func create() async throws {
        guard let hasFormula else { throw ServiceError("There is no service at \(plists[0].path).") }
        guard hasFormula() else {
            throw ServiceError("GitLab Runner isn't set up as a service yet. Run \u{201C}gitlab-runner install\u{201D} in Terminal, then try again.")
        }
        guard try await run("brew", ["services", "start", "gitlab-runner"], 60).succeeded else {
            throw ServiceError("Homebrew couldn't start GitLab Runner.")
        }
        // Which name it got depends on Homebrew's version.
        _ = await state()
        await applyPolicy()
    }

    public func kick() async { _ = try? await launchctl("kickstart", target) }

    /// A disabled service that is already loaded keeps running, and still restarts after a crash.
    public func applyPolicy() async {
        switch policy() {
        case .whileOpen?: _ = try? await launchctl("disable", target)
        case .always?: _ = try? await launchctl("enable", target)
        case nil: break
        }
    }

    public func startsAtLogin() async -> Bool {
        let installed = plists.filter(Self.exists)
        guard !installed.isEmpty else { return false }
        // Without an answer, assume it does: then you are asked before anything changes.
        guard let output = try? await launchctl("print-disabled", domain) else { return true }
        let disabled = Self.disabled(in: output.stdout)
        return installed.contains { !disabled.contains(Self.label($0)) }
    }

    /// Lines such as `"sh.brew.gitlab-runner" => disabled`; older versions of macOS say `true`.
    static func disabled(in text: String) -> Set<String> {
        Set(text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
            guard parts.count == 3, ["=> disabled", "=> true"].contains(parts[2].trimmingCharacters(in: .whitespaces)) else { return nil }
            return String(parts[1])
        })
    }

    /// Whatever the policy: you turned it off, so it stays off until you turn it on.
    public func unload() async throws {
        let output = try await launchctl("bootout", target)
        try await launchctl("disable", target)
        for _ in 0..<40 {
            if await state() == .stopped { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw ServiceError("macOS couldn't turn GitLab Runner off (launchctl error \(output.status)).")
    }
}

/// Turns the runner on and off without losing jobs.
///
/// launchd restarts the runner whenever it exits, and unloading it directly
/// allows only 5 seconds before killing it. So the runner is asked to finish
/// first, and unloaded the moment it exits.
public actor RunnerController {
    public enum Phase: Equatable, Sendable {
        case steady
        case turningOn
        case finishing
        case stoppingNow
        /// Asked to finish, then told to stay on: launchd will restart it.
        case finishingThenOn
    }

    public private(set) var phase = Phase.steady
    private let service: any ServiceControl
    private let forceAfter: Duration
    private var pid: Int32?

    public init(service: any ServiceControl = LaunchdService(), forceAfter: Duration = .seconds(30)) {
        self.service = service
        self.forceAfter = forceAfter
    }

    public func state() async -> ServiceState { await service.state() }

    public func startsAtLogin() async -> Bool { await service.startsAtLogin() }

    /// Takes over a runner that is already on, without disturbing its jobs. Also after the policy has changed.
    public func adopt() async { await service.applyPolicy() }

    public func turnOn() async throws {
        switch phase {
        case .finishing: phase = .finishingThenOn
        case .steady:
            phase = .turningOn
            defer { phase = .steady }
            try await service.load()
        default: break
        }
    }

    /// Takes no new jobs, finishes the current ones, then turns off.
    /// Returns once the runner is off, or has been told to stay on.
    public func turnOff() async throws {
        if phase == .finishingThenOn { phase = .finishing; return }
        guard phase == .steady else { return }
        try await finish(as: .finishing)
    }

    /// Finishes the jobs and starts again, for settings the runner only reads when it starts.
    public func restart() async throws {
        guard phase == .steady else { return }
        try await finish(as: .finishingThenOn)
    }

    private func finish(as wanted: Phase) async throws {
        phase = wanted
        defer { phase = .steady; pid = nil }

        switch await clearState() {
        case .running(let pid):
            self.pid = pid
            let exit = service.exit(of: pid)
            if phase == .stoppingNow { signalStopNow(pid) }
            else if service.send(SIGQUIT, to: pid) == false { /* already gone; `exit` finishes */ }
            for await _ in exit {}
            // The number may soon belong to another process.
            self.pid = nil
        case .waiting, .stopped: break
        case .unknown:
            throw ServiceError("macOS didn't say whether GitLab Runner has jobs, so Trackside left it on.")
        }
        if phase == .finishingThenOn { await service.kick() } else { try await service.unload() }
    }

    /// Asks again before giving up on an answer.
    private func clearState() async -> ServiceState {
        for _ in 0..<4 {
            let state = await service.state()
            if state != .unknown { return state }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return .unknown
    }

    /// Aborts running jobs. The runner still gets a moment to report them.
    public func stopNow() {
        guard phase == .finishing else { return }
        phase = .stoppingNow
        if let pid { signalStopNow(pid) }
    }

    private func signalStopNow(_ pid: Int32) {
        _ = service.send(SIGTERM, to: pid)
        Task {
            try? await Task.sleep(for: forceAfter)
            if phase == .stoppingNow, self.pid == pid { _ = service.send(SIGKILL, to: pid) }
        }
    }
}
