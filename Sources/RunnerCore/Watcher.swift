import AppKit

/// Turns the runner off when the app is gone without having done so itself, after a crash or Force Quit.
/// If you keep the runner always on, it only undoes what the app was in the middle of.
///
/// It runs as a second process, `Trackside --watch <pid>`. After a normal quit it finds the runner off and just ends.
public struct Watcher: Sendable {
    let service: any ServiceControl
    /// Returns once the app is gone.
    let appExit: @Sendable () async -> Void
    /// True when the app has been opened again; it is in charge from then on.
    let appIsBack: @Sendable () async -> Bool
    let interval: Duration
    /// Asked once the app is gone: you can change your mind while it is open.
    let policy: @Sendable () -> RunPolicy?
    /// The app was holding the runner back.
    let isHeld: @Sendable () -> Bool

    init(service: any ServiceControl, interval: Duration = .seconds(1),
         policy: @escaping @Sendable () -> RunPolicy? = { .whileOpen }, isHeld: @escaping @Sendable () -> Bool = { false },
         appExit: @escaping @Sendable () async -> Void, appIsBack: @escaping @Sendable () async -> Bool) {
        self.service = service
        self.interval = interval
        self.policy = policy
        self.isHeld = isHeld
        self.appExit = appExit
        self.appIsBack = appIsBack
    }

    enum Outcome: Equatable { case alreadyOff, turnedOff, handedOver, leftOn }

    func run() async -> Outcome {
        await appExit()
        if await appIsBack() { return .handedOver }
        guard policy() == .whileOpen else {
            if policy() == .always, isHeld() { try? await RunnerController(service: service).turnOn() }
            return .leftOn
        }
        if await service.state() == .stopped { return .alreadyOff }

        let controller = RunnerController(service: service)
        let off = Task {
            // Nobody is left to try again.
            for _ in 0..<10 {
                do { return try await controller.turnOff() } catch { try? await Task.sleep(for: interval) }
            }
        }
        let lookout = Task {
            while true {
                try? await Task.sleep(for: interval)
                if Task.isCancelled { return false }
                if await appIsBack() {
                    // Its jobs still finish, then launchd starts it again.
                    try? await controller.turnOn()
                    return true
                }
            }
        }
        await off.value
        lookout.cancel()
        return await lookout.value ? .handedOver : .turnedOff
    }

    // MARK: The real thing

    public static let flag = "--watch"

    /// Starts the helper in a session of its own; otherwise macOS would end it together with the app.
    public static func start() {
        guard let path = Bundle.main.executablePath else { return }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
        let words: [String] = [path, flag, "\(getpid())"]
        var arguments: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) }
        arguments.append(nil)
        defer { arguments.forEach { free($0) } }
        var pid: pid_t = 0
        posix_spawn(&pid, path, nil, &attributes, &arguments, environ)
    }

    /// The helper's whole life. Keeps the Mac awake while jobs finish without the app.
    @MainActor public static func watch(app pid: pid_t) async {
        let service = LaunchdService(), bundleID = Bundle.main.bundleIdentifier
        let awake = SleepGuard()
        let watcher = Watcher(
            service: service, policy: { RunPolicy.saved }, isHeld: { HoldReason.saved != nil },
            appExit: { for await _ in service.exit(of: pid) {} ; Task { @MainActor in awake.keepAwake(jobs: 1, onPower: true) } },
            appIsBack: { @MainActor in
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleID ?? "")
                    .contains { $0.processIdentifier != pid && $0.processIdentifier != getpid() && !$0.isTerminated }
            })
        let outcome = await watcher.run()
        awake.keepAwake(jobs: 0, onPower: true)
        if outcome == .leftOn { HoldReason.saved = nil }
        // The app would have ended its Amphetamine session; if it is back, it will.
        let key = Amphetamine.useKey, saved = UserDefaults.standard
        if outcome != .handedOver, let use = saved.string(forKey: key).flatMap(Amphetamine.Use.init), await Amphetamine.release(use) {
            saved.removeObject(forKey: key)
        }
    }
}
