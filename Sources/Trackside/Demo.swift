import AppKit
import RunnerCore

/// Invented jobs for trying out the interface: `TRACKSIDE_DEMO=<scene>`.
/// Never touches the real runner, Docker, GitLab, job history or saved settings.
@MainActor
final class Demo {
    enum Scene: String { case tour, off, idle, running, busy, passed, failed, finishing, quit, docker, dockerslow, sleep, problem, settings, setup, alwayson }

    static let current = ProcessInfo.processInfo.environment["TRACKSIDE_DEMO"].map { Demo(Scene(rawValue: $0) ?? .tour) }
    nonisolated static let reduceMotion = ProcessInfo.processInfo.environment["TRACKSIDE_DEMO_REDUCE_MOTION"] == "1"
    /// Settings switched in a demo stay in the demo.
    static let settings = ProcessInfo.processInfo.environment["TRACKSIDE_DEMO"] == nil
        ? UserDefaults.standard : UserDefaults(suiteName: "trackside-demo") ?? .standard

    private struct Job {
        let running: RunningJob
        let name: String
        let duration: TimeInterval
        let status: String
        let load: Double
    }

    let scene: Scene
    let service: DemoService
    private(set) var dockerUp = true
    private(set) var sleepPending = false
    private var target: Int
    private var jobs: [Job] = []
    private var finished: [Int: Job] = [:]
    private var nextID = 48_200

    private static let project = "acme/rocket"
    private static let kinds: [(name: String, duration: Double, load: Double)] = [
        ("test", 95, 0.8), ("typecheck", 64, 0.35), ("lint", 42, 0.15), ("build:ios", 130, 1), ("test:it", 75, 0.55),
        ("voice", 58, 0.25), ("guard:secrets", 24, 0.05), ("tools:test", 70, 0.45), ("tf:check", 36, 0.1), ("db:drift", 30, 0.2),
    ]

    private init(_ scene: Scene) {
        self.scene = scene
        service = DemoService(loaded: ![.off, .tour, .setup].contains(scene), crashing: scene == .problem, asksPolicy: scene == .alwayson)
        if scene == .setup { setup = Setup(hasHomebrew: true, hasRunner: false, isConnected: false, hasJobList: false, glab: .missing) }
        target = switch scene {
        case .running, .finishing, .quit, .sleep: 3
        case .busy: 20
        default: 0
        }
        dockerUp = scene != .docker && scene != .dockerslow
        // Under way already, as when the window opens mid-pipeline.
        for index in 0..<target { spawn(age: Double(index * 7 % 40) + 5) }
        // Three jobs about to end: all passed, or the second one failed.
        if scene == .passed || scene == .failed {
            for index in 0..<3 {
                spawn(age: 30)
                let job = jobs[index]
                jobs[index] = Job(running: job.running, name: job.name, duration: 35 + Double(index) * 2.5,
                                  status: scene == .failed && index == 1 ? "failed" : "success", load: job.load)
            }
        }
    }

    var dockerSlow: Bool { scene == .dockerslow }

    /// An invented `config.toml`, so Settings has something to change.
    static let configURL: URL = {
        let folder = URL.temporaryDirectory.appending(path: "trackside-demo")
        let file = folder.appending(path: "config.toml")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data("""
        concurrent = 20

        [[runners]]
          name = "Demo Docker"
          url = "https://gitlab.example.com"
          id = 1
          limit = 16
          token = "not-a-real-token"
          executor = "docker"
          environment = ["DOCKER_DEFAULT_PLATFORM=linux/amd64", "NPM_TOKEN=not-a-real-token"]
          [runners.docker]
            image = "ruby:3.3"
            privileged = true
            cpus = "6"
            memory = "8g"
            pull_policy = ["if-not-present"]

        [[runners]]
          name = "Demo shell"
          url = "https://gitlab.example.com"
          id = 2
          limit = 1
          token = "not-a-real-token"
          executor = "shell"

        """.utf8).write(to: file)
        return file
    }()

    var config: RunnerConfig { setup.isConnected ? RunnerConfig.load(from: Self.configURL) ?? RunnerConfig() : RunnerConfig() }

    /// A Mac that has nothing yet. Each step takes a moment, and connecting happens by itself, as if you did it in Terminal.
    var setup = Setup(hasHomebrew: true, hasRunner: true, isConnected: true, hasJobList: true, glab: .ready)
    var policy: RunPolicy? { scene == .setup || scene == .alwayson ? nil : .whileOpen }

    func installRunner() async throws {
        try await Task.sleep(for: .seconds(4))
        setup.hasRunner = true
        Task {
            try? await Task.sleep(for: .seconds(6))
            setup.isConnected = true
        }
    }

    /// Past runs, so there are estimates and a failure you haven't seen.
    static func history() -> JobHistory {
        let file = URL.temporaryDirectory.appending(path: "trackside-demo.json")
        try? FileManager.default.removeItem(at: file)
        var history = JobHistory(file: file)
        for (index, kind) in (kinds + kinds).enumerated() where kind.name != "db:drift" {
            history.add(FinishedJob(
                id: 100 + index, url: url(100 + index), name: kind.name, ref: "main", projectPath: project,
                status: index == 17 || index == 4 ? "failed" : "success", duration: kind.duration,
                finishedAt: .now.addingTimeInterval(Double(index - 20) * 400)))
        }
        return history
    }

    private static func url(_ id: Int) -> URL { URL(string: "https://gitlab.example.com/\(project)/-/jobs/\(id)")! }

    private func spawn(age: Double = 0) {
        nextID += 1
        let kind = Self.kinds[nextID % Self.kinds.count]
        jobs.append(Job(
            running: RunningJob(id: nextID, url: Self.url(nextID), startedAt: .now.addingTimeInterval(-age), ref: "feature/liftoff"),
            name: kind.name, duration: kind.duration * (0.85 + Double(nextID % 5) * 0.08),
            status: nextID % 6 == 0 ? "failed" : "success", load: kind.load))
    }

    func poll() -> [RunningJob] {
        let killed = service.killed
        for job in jobs where killed || Date.now.timeIntervalSince(job.running.startedAt) > job.duration {
            finished[job.running.id] = job
        }
        jobs.removeAll { finished[$0.running.id] != nil }
        if service.isDraining {
            if jobs.isEmpty { service.exitNow() }
        } else if jobs.count < target {
            spawn()
        }
        return jobs.map(\.running)
    }

    func details(_ id: Int) -> GitLabClient.Job? {
        guard let job = jobs.first(where: { $0.running.id == id }) ?? finished[id] else { return nil }
        let done = finished[id] != nil
        return GitLabClient.Job(
            name: job.name, status: done ? (service.killed ? "canceled" : job.status) : "running", ref: job.running.ref,
            duration: done ? Date.now.timeIntervalSince(job.running.startedAt) : nil, runner: .init(id: 1))
    }

    func usage() -> [Int: Usage] {
        let now = Date.now.timeIntervalSinceReferenceDate
        return Dictionary(uniqueKeysWithValues: jobs.map { job in
            let wobble = 0.75 + 0.2 * sin(now / 5 + Double(job.running.id)) + 0.12 * sin(now / 1.7 + Double(job.running.id * 3))
            return (job.running.id, Usage(cores: 6 * job.load * wobble, memoryBytes: 3e8 + 2.4e9 * job.load * wobble))
        })
    }

    /// Flips the switches that a scene needs after launch.
    func play(on store: RunnerStore) async {
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        switch scene {
        case .finishing:
            await wait(2)
            store.setOn(false)
        case .quit:
            await wait(2)
            NSApp.terminate(nil)
        case .sleep:
            await wait(2)
            sleepPending = true
        case .tour:
            while !Task.isCancelled {
                await wait(5); store.setOn(true)
                await wait(8); target = 3
                await wait(45); target = 8
                await wait(45); target = 0
                await wait(60); dockerUp = false
                await wait(12); dockerUp = true
                await wait(8); target = 2
                await wait(12); store.setOn(false)
                await wait(6); store.confirmStopNow(asking: false)
                await wait(12); target = 0
            }
        default: break
        }
    }
}

/// Stands in for launchd.
final class DemoService: ServiceControl, @unchecked Sendable {
    private let lock = NSLock()
    private var loaded: Bool
    private let crashing: Bool
    private var pid: Int32 = 100
    private var draining = false, terminated = false
    private var waiting: AsyncStream<Void>.Continuation?

    private let asksPolicy: Bool

    init(loaded: Bool, crashing: Bool, asksPolicy: Bool) {
        self.loaded = loaded
        self.crashing = crashing
        self.asksPolicy = asksPolicy
    }

    var isDraining: Bool { lock.withLock { draining } }
    var killed: Bool { lock.withLock { terminated } }

    func exitNow() {
        let continuation = lock.withLock {
            defer { waiting = nil }
            draining = false
            pid += 1
            return waiting
        }
        continuation?.finish()
    }

    func state() async -> ServiceState {
        lock.withLock { !loaded ? .stopped : crashing ? .waiting : .running(pid: pid) }
    }

    func send(_ signal: Int32, to pid: Int32) -> Bool {
        lock.withLock {
            draining = true
            if signal != SIGQUIT { terminated = true }
        }
        return true
    }

    func exit(of pid: Int32) -> AsyncStream<Void> {
        AsyncStream { continuation in lock.withLock { waiting = continuation } }
    }

    func load() async throws {
        try await Task.sleep(for: .seconds(1.4))
        lock.withLock { loaded = true; terminated = false }
    }

    func unload() async throws { lock.withLock { loaded = false } }

    func kick() async {}
    func applyPolicy() async {}
    func startsAtLogin() async -> Bool { asksPolicy }
}
