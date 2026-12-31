import AppKit
import Observation
import RunnerCore
import SwiftUI

/// Everything the interface shows, refreshed by polling local sources.
@MainActor @Observable
final class RunnerStore {
    struct Sample: Identifiable {
        let id: Int
        let usage: Usage
    }

    /// A job that has ended but is still in the window: first waiting for
    /// GitLab's result, then showing it for a moment.
    struct Landing: Identifiable, Equatable {
        let job: RunningJob
        let name: String?
        let endedAt: Date
        var result: FinishedJob?
        var id: Int { job.id }
    }

    /// A line in the window: a running job, or one that is landing.
    struct Row: Identifiable, Equatable {
        let job: RunningJob
        let name: String
        let ref: String?
        let landing: Landing?
        var id: Int { job.id }
    }

    private(set) var status = RunnerStatus.checking
    private(set) var jobs: [RunningJob] = []
    private(set) var details: [Int: GitLabClient.Job] = [:]
    private(set) var samples: [Int: [Sample]] = [:]
    private(set) var landings: [Landing] = []
    /// Goes up whenever a group of jobs has ended and all of them passed.
    private(set) var allPassedCount = 0
    /// Goes up whenever a finished job moves to History.
    private(set) var landedCount = 0
    private var heat = Heat()
    private(set) var styles = StyleBook()
    private(set) var history: JobHistory
    /// When History was last open; later failures are counted on its button.
    private var historySeenAt: Date {
        didSet { if demo == nil { UserDefaults.standard.set(historySeenAt, forKey: "historySeenAt") } }
    }
    private(set) var conditions = Conditions()
    private(set) var runners: [RunnerConfig.Runner] = []
    private(set) var runnerInfo: [Int: GitLabClient.Runner] = [:]
    private(set) var dockerAvailable = true
    private(set) var errorMessage: String?

    /// Why the runner is held back while you still want it on. Kept across
    /// launches, so a restart doesn't forget to turn it back on.
    private(set) var hold: HoldReason? {
        didSet {
            guard hold != oldValue else { return }
            if demo == nil { HoldReason.saved = hold }
            dockerLaunchedAt = nil
            heldSince = hold == nil ? nil : .now
        }
    }
    private var heldSince: Date?
    private var dockerLaunchedAt: Date?
    private let sleepGuard = SleepGuard()
    /// What Trackside changed in Amphetamine; kept across launches so it is always undone.
    private(set) var amphetamineUse: Amphetamine.Use? {
        didSet { UserDefaults.standard.set(amphetamineUse?.rawValue, forKey: Amphetamine.useKey) }
    }
    private var amphetamineBusy = false
    private var amphetaminePace = Amphetamine.Pace()
    private var sleepPending = false
    /// For trying out the sleep handling without waiting for the Mac to idle.
    private let simulateSleep = ProcessInfo.processInfo.environment["TRACKSIDE_SIMULATE_SLEEP"] == "1"
    private var needsDocker: Bool { runners.contains(where: \.isDocker) }

    /// Whether any part of the window can be seen. Detailed polling only happens while it can.
    var isWatching = false {
        didSet {
            guard isWatching != oldValue else { return }
            refreshSoon()
            if isWatching { Task { await sampleUsage() } }
        }
    }

    private let demo: Demo?
    private let controller: RunnerController
    private let conditionsMonitor = ConditionsMonitor()
    private var service: ServiceState?
    private var containers: [JobContainer] = []
    private var missedPolls: [Int: Int] = [:]
    private var lastLookup: [Int: Date] = [:]
    private var lastDockerCheck = Date.distantPast
    private var lastRunnerCheck = Date.distantPast
    private var sampleCount = 0
    private var isRefreshing = false
    private var hasRefreshed = false
    private var tasks: [Task<Void, Never>] = []

    /// What this Mac has and lacks. Assumed complete until the first look.
    private(set) var setup = Setup(hasHomebrew: true, hasRunner: true, isConnected: true, hasJobList: true)
    var showsSetup = false
    private var hasOfferedSetup = false
    /// nil until it is decided; nothing about the background service changes by itself before that.
    private(set) var policy: RunPolicy? {
        didSet { if demo == nil { RunPolicy.saved = policy } }
    }
    /// GitLab Runner starts at login already, so what happens to it is for you to say.
    private(set) var asksPolicy = false
    /// The GitLab servers in `config.toml`.
    private var servers: Set<String> = []

    /// On its way out: finishing jobs, or aborting them.
    private(set) var isQuitting = false
    private(set) var isAborting = false
    private var quitError: String?
    /// Opening the app turns the runner on; until then it may still be going off from last time.
    private var startsUntil: Date?
    private var hasAdopted = false

    init(demo: Demo? = .current) {
        self.demo = demo
        if let demo {
            controller = RunnerController(service: demo.service)
            history = Demo.history()
            policy = demo.policy
            historySeenAt = .now.addingTimeInterval(-3000)
        } else {
            let saved = UserDefaults.standard
            controller = RunnerController()
            history = JobHistory()
            // Failures from before the counter existed are old news.
            historySeenAt = saved.object(forKey: "historySeenAt") as? Date ?? .now
            hold = HoldReason.saved
            policy = RunPolicy.saved
            heldSince = hold == nil ? nil : .now
            amphetamineUse = saved.string(forKey: Amphetamine.useKey).flatMap(Amphetamine.Use.init)
            saved.set(historySeenAt, forKey: "historySeenAt")
        }
    }

    /// Invented jobs have no page to open.
    var isDemo: Bool { demo != nil }

    // MARK: What the window shows

    /// Running and just-ended jobs together, so a job keeps its place when it ends.
    var rows: [Row] {
        let running = Set(jobs.map(\.id))
        let ended = landings.filter { !running.contains($0.id) }
        return (jobs.map { Row(job: $0, name: name(of: $0), ref: details[$0.id]?.ref ?? $0.ref, landing: nil) }
            + ended.map { Row(job: $0.job, name: $0.result?.name ?? $0.name ?? "Job \($0.id)",
                              ref: $0.result?.ref ?? $0.job.ref, landing: $0) })
            .sorted { ($0.job.startedAt, $0.id) < ($1.job.startedAt, $1.id) }
    }

    private func name(of job: RunningJob) -> String { details[job.id]?.name ?? "Job \(job.id)" }

    /// How long this job usually takes, if the app has seen it pass before.
    func usualDuration(of job: RunningJob) -> TimeInterval? {
        guard let name = details[job.id]?.name else { return nil }
        return TimeLeft.usual(name: name, projectPath: job.projectPath, in: history.jobs)
    }

    /// Share of the CPU it may use, 0 to 1.
    func effort(of job: RunningJob) -> Double? {
        samples[job.id]?.last.map { $0.usage.cores / max(coreLimit(for: job), 0.1) }
    }

    var unseenFailures: Int { history.failures(since: historySeenAt) }
    func markHistorySeen() { historySeenAt = .now }

    func start() {
        guard tasks.isEmpty else { return }
        if let demo {
            Task { await demo.play(on: self) }
            if demo.policy == nil { startsUntil = .now.addingTimeInterval(20) }
        } else {
            startsUntil = .now.addingTimeInterval(20)
            Watcher.start()
        }
        tasks = [
            Task { [weak self] in
                while let self, !Task.isCancelled {
                    await refresh()
                    try? await Task.sleep(for: .seconds(isWatching ? 2 : 5))
                }
            },
            Task { [weak self] in
                while let self, !Task.isCancelled {
                    if isWatching { await sampleUsage() }
                    try? await Task.sleep(for: .seconds(2))
                }
            },
        ]
    }

    private func refreshSoon() { Task { await refresh() } }

    func wake() { refreshSoon() }

    // MARK: Switching

    var isFinishing: Bool {
        switch status {
        case .finishing, .finishingThenQuitting, .finishingThenOn: true
        default: false
        }
    }

    func setOn(_ on: Bool) {
        errorMessage = nil
        if on && !setup.canRun { showsSetup = true; return }
        startsUntil = nil
        if on { stopQuitting() }
        if hold != nil {
            // Already on, just held back; switching off stops the hold.
            if !on { hold = nil }
            Task { await refresh() }
            if on { return }
        } else if on && needsDocker && !dockerAvailable {
            hold = .docker
            launchDocker()
            Task { await updateStatus() }
            return
        }
        Task {
            do { on ? try await controller.turnOn() : try await controller.turnOff() }
            catch { errorMessage = error.localizedDescription }
            await refresh()
        }
        // The calls above return only when done; show the new phase right away.
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            await updateStatus()
        }
    }

    func confirmStopNow(asking: Bool = true) {
        // Without the job list, there may be jobs that Trackside can't see.
        if asking && !(jobs.isEmpty && setup.hasJobList) {
            let alert = NSAlert()
            let jobs = jobs.isEmpty ? "Any running jobs" : jobs.count == 1 ? "1 running job" : "\(jobs.count) running jobs"
            alert.messageText = "Stop now?"
            alert.informativeText = "\(jobs) will fail in GitLab."
            alert.addButton(withTitle: "Stop Now").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        Task {
            await controller.stopNow()
            await updateStatus()
        }
    }

    // MARK: Opening and quitting

    /// The runner belongs to the app: it is on once the app is open. Unless you keep it always on;
    /// then it is only off because you turned it off.
    private func startWithTheApp() async {
        guard let until = startsUntil else { return }
        // Waits for setup and for your answer, however long that takes.
        guard let policy, setup.canRun else { startsUntil = .now.addingTimeInterval(20); return }
        guard until > .now, !isQuitting else { startsUntil = nil; return }
        guard await controller.phase == .steady, let service else { return }
        if service != .stopped {
            if !hasAdopted { await controller.adopt() }
            hasAdopted = true
        } else if hold == nil, policy == .whileOpen {
            setOn(true)
        }
    }

    /// GitLab Runner carries on without the app. Not while it is going off because you said so.
    var runnerOutlivesApp: Bool {
        guard policy != .whileOpen else { return false }
        switch status {
        case .finishing, .stoppingNow: return hold != nil
        default: return true
        }
    }

    /// Stops holding the runner back, as there will be nobody left to let go of it.
    func letGo() async {
        guard hold != nil else { return }
        hold = nil
        try? await controller.turnOn()
    }

    // MARK: Setup

    func choose(_ new: RunPolicy) {
        asksPolicy = false
        guard new != policy else { return }
        policy = new
        Task {
            if await controller.state() != .stopped { await controller.adopt() }
            await refresh()
        }
    }

    private func checkSetup(_ config: RunnerConfig?) async {
        var fresh = demo?.setup ?? Setup(config: config)
        if demo == nil { fresh.glab = setup.glab }
        if fresh != setup { setup = fresh }

        if policy == nil, !asksPolicy {
            if await controller.startsAtLogin() { asksPolicy = true } else { choose(.whileOpen) }
        }
        guard !hasOfferedSetup else { return }
        hasOfferedSetup = true
        // The job list is worth one offer; without the others, nothing works.
        let isFirstOffer = demo != nil || !UserDefaults.standard.bool(forKey: "hasOfferedJobList")
        if asksPolicy || !setup.canRun || (!setup.hasJobList && isFirstOffer) { showsSetup = true }
        if demo == nil { UserDefaults.standard.set(true, forKey: "hasOfferedJobList") }
    }

    /// Only useful on a Mac that can leave the desk.
    var recommendsAmphetamine: Bool { demo.map { !$0.setup.hasJobList } ?? (Conditions.hasBattery && !Amphetamine.isInstalled) }

    /// Asks the server, so only while someone is looking.
    func lookUpGLab() async {
        guard demo == nil else { return }
        let glab = await Setup.glab(host: runners.lazy.compactMap(\.host).first)
        if glab != setup.glab { setup.glab = glab }
    }

    func installRunner() async throws {
        if let demo { try await demo.installRunner() } else { try await Homebrew.install("gitlab-runner") }
        await refresh()
    }

    /// GitLab Runner reads this setting only when it starts, so it restarts once its jobs are done.
    func turnOnJobList() async throws {
        if let demo {
            demo.setup.hasJobList = true
        } else {
            try await ConfigSaver(url: RunnerConfig.defaultURL).edit {
                $0.set(.global("listen_address"), to: .string(Setup.jobListAddress()))
            }
            if case .running = service {
                Task {
                    do { try await controller.restart() } catch { errorMessage = error.localizedDescription }
                    await refresh()
                }
            }
        }
        await refresh()
    }

    // MARK: Links

    private func isTrusted(_ link: URL) -> Bool { RunningJob.isTrusted(link, servers: servers) }

    /// What a click on a job does.
    func open(_ link: URL) -> OpenURLAction.Result {
        if isDemo { return .handled }
        if isTrusted(link) { return .systemAction }
        // GitLab can go by another address than the one in config.toml, so that is for you to say.
        if let host = link.host()?.lowercased(), RunningJob.isTrusted(link, servers: [host]) { Task { ask(host, link) } }
        return .handled
    }

    private func ask(_ host: String, _ link: URL) {
        let alert = NSAlert()
        alert.messageText = "Open \(host)?"
        alert.informativeText = "This job links to a server that isn't in GitLab Runner's config.toml."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Open")
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(link) }
    }

    // MARK: Quitting

    /// Takes no new jobs and finishes the current ones, or aborts them.
    func startQuitting(aborting: Bool = false) {
        (isQuitting, isAborting, quitError, startsUntil) = (true, aborting, nil, nil)
        errorMessage = nil
        hold = nil
    }

    func stopQuitting() { (isQuitting, isAborting) = (false, false) }

    enum QuitProgress { case working, off, failed(String) }

    /// Called again and again while quitting.
    func continueQuitting() async -> QuitProgress {
        if let quitError { return .failed(quitError) }
        switch await controller.phase {
        case .steady:
            if await controller.state() == .stopped { return .off }
            fallthrough
        case .finishingThenOn:
            Task {
                do { try await controller.turnOff() } catch { quitError = error.localizedDescription }
            }
        case .finishing where isAborting:
            await controller.stopNow()
        case .finishing, .turningOn, .stoppingNow: break
        }
        // Lets the phase change before it is shown.
        try? await Task.sleep(for: .milliseconds(50))
        await updateStatus()
        return .working
    }

    // MARK: Polling

    private func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let config = demo?.config ?? RunnerConfig.load()
        runners = config?.runners ?? []
        servers = config?.servers ?? []
        conditions = demo == nil ? conditionsMonitor.current() : Conditions()
        // Without an answer from launchd, what was true a moment ago is the best guess.
        let state = await controller.state()
        if state != .unknown { service = state }

        if let demo {
            (dockerAvailable, sleepPending) = (demo.dockerUp, demo.sleepPending)
        } else {
            if needsDocker { dockerAvailable = await DockerGuard.ping() }
            sleepPending = simulateSleep ? true : await sleepGuard.sleepPending()
        }
        await checkSetup(config)
        if !isQuitting, policy != nil { await applyHolds() }
        await startWithTheApp()

        if let demo {
            if case .running = service { update(jobs: demo.poll()) } else { update(jobs: [], certain: true) }
        } else if case .running = service {
            let listed = await fetchListedJobs(config?.jobListURL)
            await checkDocker(needed: listed == nil)
            update(jobs: listed ?? Docker.jobs(in: containers))
            sleepGuard.keepAwake(jobs: jobs.count, onPower: conditions.batteryPercent == nil)
            await updateAmphetamine()
        } else {
            containers = []
            update(jobs: [], certain: true)
            sleepGuard.keepAwake(jobs: 0, onPower: true)
            await updateAmphetamine()
        }
        hasRefreshed = true
        await updateStatus()
        lookUpDetails()
        if isWatching, demo == nil { checkRunners() }
    }

    private func fetchListedJobs(_ url: URL?) async -> [RunningJob]? {
        guard let url else { return nil }
        return await JobList.fetch(from: url)
    }

    private func checkDocker(needed: Bool) async {
        guard needsDocker, dockerAvailable else { containers = []; return }
        let interval: TimeInterval = isWatching ? 4 : 30
        guard needed || Date.now.timeIntervalSince(lastDockerCheck) >= interval else { return }
        lastDockerCheck = .now
        containers = await Docker.jobContainers() ?? []
    }

    /// Holds the runner back while it can't do jobs well: Docker is down, or
    /// the Mac wants to sleep. Turns it back on once that has passed.
    private func applyHolds() async {
        let running = if case .running = service { true } else { false }
        let action = Holds.next(
            serviceRunning: running, steady: await controller.phase == .steady,
            needsDocker: needsDocker, dockerUp: dockerAvailable,
            sleepPending: sleepPending, jobs: jobs.count, held: hold)
        switch action {
        case .hold(let reason):
            hold = reason
            if reason == .docker { launchDocker() }
            Task {
                do { try await controller.turnOff() } catch { errorMessage = error.localizedDescription }
                await refresh()
            }
        case .switchTo(let reason):
            hold = reason
            if reason == .docker { launchDocker() }
        case .release:
            hold = nil
            Task {
                do { try await controller.turnOn() } catch { errorMessage = error.localizedDescription }
                await refresh()
            }
        case .none:
            if hold == .docker && !dockerAvailable,
               Date.now.timeIntervalSince(dockerLaunchedAt ?? .distantPast) > 120 { launchDocker() }
        }
    }

    /// Keeps the Mac awake with the lid closed while jobs run, through Amphetamine.
    private func updateAmphetamine() async {
        let engage = Amphetamine.wanted(jobs: jobs.count, batteryPercent: conditions.batteryPercent)
        // Also looks now and then in case your session is about to end, has ended, or has replaced Trackside's.
        guard amphetaminePace.isDue(engage: engage, use: amphetamineUse), !amphetamineBusy else { return }
        guard Amphetamine.isInstalled else {
            // Deleted meanwhile, and its session went with it.
            if amphetamineUse != nil { amphetamineUse = nil }
            amphetaminePace.tried(answered: false)
            return
        }
        amphetamineBusy = true
        defer { amphetamineBusy = false }
        guard let state = await Amphetamine.state() else { amphetaminePace.tried(answered: false); return }
        let plan = Amphetamine.plan(engage: engage, use: amphetamineUse, state: state, lidClosed: sleepGuard.lidClosed())
        let isDone = await Amphetamine.perform(plan.steps)
        amphetaminePace.tried(answered: isDone)
        if isDone || !engage { amphetamineUse = plan.use }
    }

    /// Undoes any Amphetamine change before quitting.
    func releaseAmphetamine() async {
        guard let use = amphetamineUse, await Amphetamine.release(use) else { return }
        amphetamineUse = nil
    }

    private func launchDocker() {
        dockerLaunchedAt = .now
        guard demo == nil else { return }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.docker.docker") else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }

    private var dockerSlow: Bool {
        guard hold == .docker else { return false }
        if let demo { return demo.dockerSlow }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.docker.docker") == nil
            || Date.now.timeIntervalSince(heldSince ?? .now) > 180
    }

    private func updateStatus() async {
        let phase = await controller.phase
        status = RunnerStatus(
            service: service, phase: phase, jobs: jobs.count,
            needsDocker: needsDocker, dockerAvailable: dockerAvailable,
            hold: hold, dockerSlow: dockerSlow, quitting: isQuitting)
        DockStatus.show(status, onBattery: conditions.batteryPercent != nil)
    }

    /// A job must be missing twice before it counts as finished, so one failed
    /// poll doesn't make it flicker.
    private func update(jobs new: [RunningJob], certain: Bool = false) {
        var current = new
        let seen = Set(new.map(\.id))
        for id in seen { missedPolls[id] = nil }
        for job in jobs where !seen.contains(job.id) {
            missedPolls[job.id, default: 0] += 1
            if certain || missedPolls[job.id]! >= 2 {
                missedPolls[job.id] = nil
                finish(job)
            } else {
                current.append(job)
            }
        }
        // Keep the first start time seen, so the clock doesn't jitter.
        let starts = Dictionary(jobs.map { ($0.id, $0.startedAt) }) { first, _ in first }
        for index in current.indices {
            if let start = starts[current[index].id] { current[index].startedAt = start }
        }
        if hasRefreshed, !seen.isSubset(of: starts.keys) { Sounds.play(.started) }
        jobs = current.sorted { $0.startedAt < $1.startedAt }
        styles.assign(to: jobs.map(\.id) + landings.map(\.id))
    }

    private func finish(_ job: RunningJob) {
        let known = details[job.id]
        let finishedAt = Date.now
        landings.removeAll { $0.id == job.id }
        landings.append(Landing(job: job, name: known?.name, endedAt: finishedAt))
        Task {
            // GitLab can lag a moment behind the runner.
            var latest: GitLabClient.Job?
            for delay in [1, 4, 15] {
                try? await Task.sleep(for: .seconds(delay))
                latest = await fetchDetails(job)
                if latest?.isFinished == true { break }
            }
            let info = latest ?? known
            let result = FinishedJob(
                id: job.id, url: job.url, name: info?.name ?? "Job \(job.id)", ref: info?.ref ?? job.ref,
                projectPath: job.projectPath, status: latest?.isFinished == true ? latest?.status : nil,
                duration: latest?.duration ?? finishedAt.timeIntervalSince(job.startedAt), finishedAt: finishedAt)
            history.add(result)
            land(result)
            details[job.id] = nil
            samples[job.id] = nil
            lastLookup[job.id] = nil
            try? await Task.sleep(for: .seconds(4))
            landings.removeAll { $0.id == job.id }
            landedCount += 1
        }
    }

    private func land(_ result: FinishedJob) {
        if let index = landings.firstIndex(where: { $0.id == result.id }) { landings[index].result = result }
        let outcome = Race.Outcome(status: result.status)
        let othersLeft = !jobs.isEmpty || landings.contains { $0.result == nil }
        let allPassed = heat.finish(outcome, othersLeft: othersLeft)
        if outcome == .failed { Sounds.play(.failed) }
        guard outcome == .passed else { return }
        Task {
            // Its runner is still on the way to the finish line.
            try? await Task.sleep(for: .seconds(1.3))
            Sounds.play(allPassed ? .allPassed : .passed)
            if allPassed { allPassedCount += 1 }
        }
    }

    private func fetchDetails(_ job: RunningJob) async -> GitLabClient.Job? {
        if let demo { return demo.details(job.id) }
        guard isTrusted(job.url) else { return nil }
        return await GitLabClient.job(job.id, at: job.url)
    }

    private func lookUpDetails() {
        for job in jobs where details[job.id] == nil {
            guard Date.now.timeIntervalSince(lastLookup[job.id] ?? .distantPast) > 30 else { continue }
            lastLookup[job.id] = .now
            Task {
                if let info = await fetchDetails(job) { details[job.id] = info }
            }
        }
    }

    private func checkRunners() {
        guard Date.now.timeIntervalSince(lastRunnerCheck) >= 60 else { return }
        lastRunnerCheck = .now
        for runner in runners {
            guard let host = runner.host else { continue }
            Task { runnerInfo[runner.id] = await GitLabClient.runner(runner.id, host: host) }
        }
    }

    private func sampleUsage() async {
        guard !jobs.isEmpty, case .running(let pid) = service else { return }
        var usage: [Int: Usage]
        if let demo {
            usage = demo.usage()
        } else {
            async let dockerUsage = Docker.usageByJob(containers)
            async let shellUsage = ShellJobs.usage(under: pid)
            usage = await dockerUsage
            if let job = shellJob, let shell = await shellUsage { usage[job.id] = shell }
        }

        sampleCount += 1
        for job in jobs {
            guard let value = usage[job.id] else { continue }
            samples[job.id] = (samples[job.id] ?? []).suffix(39) + [Sample(id: sampleCount, usage: value)]
        }
    }

    /// Process usage can only be pinned to a job when exactly one shell job runs.
    private var shellJob: RunningJob? {
        let inDocker = Set(containers.map(\.job.id))
        let dockerRunners = Set(runners.filter(\.isDocker).map(\.id))
        let candidates = jobs.filter { job in
            guard !inDocker.contains(job.id) else { return false }
            return details[job.id]?.runner.map { !dockerRunners.contains($0.id) } ?? true
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// Cores a job may use, which sets the top of its usage graph.
    func coreLimit(for job: RunningJob) -> Double {
        let runner = runners.first { $0.id == details[job.id]?.runner?.id }
            ?? (containers.contains { $0.job.id == job.id } ? runners.first(where: \.isDocker) : nil)
        return runner?.cpus ?? Double(ProcessInfo.processInfo.activeProcessorCount)
    }
}
