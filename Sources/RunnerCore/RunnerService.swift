import Foundation

public enum ServiceState: Equatable, Sendable {
    case running(pid: Int32)
    /// Loaded, but launchd has no live process for it (restarting or crashing).
    case waiting
    case stopped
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
    /// It should only run while the app does, so macOS must not start it at login by itself.
    func keepFromStartingAtLogin() async
}

public struct ServiceError: LocalizedError, Equatable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// The Homebrew launchd service.
public struct LaunchdService: ServiceControl {
    /// `TRACKSIDE_SERVICE` points the app at another service's plist, for trying it out.
    private static let plist = ProcessInfo.processInfo.environment["TRACKSIDE_SERVICE"].map(URL.init(fileURLWithPath:))
        ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents/sh.brew.gitlab-runner.plist")
    private var plist: URL { Self.plist }
    private var domain: String { "gui/\(getuid())" }
    private var target: String { "\(domain)/\(plist.deletingPathExtension().lastPathComponent)" }

    public init() {}

    public func state() async -> ServiceState {
        guard let output = try? await Command.run("launchctl", ["print", target]), output.succeeded
        else { return .stopped }
        return Self.parse(output.stdout)
    }

    static func parse(_ text: String) -> ServiceState {
        // Top-level keys are indented by exactly one tab; nested ones by more.
        for line in text.split(separator: "\n") where line.hasPrefix("\tpid = ") {
            if let pid = Int32(line.dropFirst("\tpid = ".count)) { return .running(pid: pid) }
        }
        return .waiting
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
        guard FileManager.default.fileExists(atPath: plist.path()) else {
            // `brew services stop` removes the plist; brew can recreate it.
            let brew = try await Command.run("brew", ["services", "start", "gitlab-runner"], timeout: 60)
            guard brew.succeeded else { throw ServiceError("Homebrew couldn't start GitLab Runner.") }
            await keepFromStartingAtLogin()
            return
        }
        _ = try await Command.run("launchctl", ["enable", target])
        let output = try await Command.run("launchctl", ["bootstrap", domain, plist.path()])
        if !output.succeeded, await state() == .stopped {
            throw ServiceError("macOS couldn't start GitLab Runner (launchctl error \(output.status)).")
        }
        await keepFromStartingAtLogin()
    }

    /// A disabled service that is already loaded keeps running, and still restarts after a crash.
    public func keepFromStartingAtLogin() async {
        _ = try? await Command.run("launchctl", ["disable", target])
    }

    public func unload() async throws {
        let output = try await Command.run("launchctl", ["bootout", target])
        await keepFromStartingAtLogin()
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

    /// Takes over a runner that is already on, without disturbing its jobs.
    public func adopt() async { await service.keepFromStartingAtLogin() }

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
        phase = .finishing
        defer { phase = .steady; pid = nil }

        if case .running(let pid) = await service.state() {
            self.pid = pid
            let exit = service.exit(of: pid)
            if phase == .stoppingNow { signalStopNow(pid) }
            else if service.send(SIGQUIT, to: pid) == false { /* already gone; `exit` finishes */ }
            for await _ in exit {}
        }
        if phase != .finishingThenOn { try await service.unload() }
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
