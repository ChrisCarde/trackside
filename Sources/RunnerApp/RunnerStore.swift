import AppKit
import Observation
import RunnerCore

/// Everything the interface shows, refreshed by polling local sources.
@MainActor @Observable
final class RunnerStore {
    struct Sample: Identifiable {
        let id: Int
        let usage: Usage
    }

    private(set) var status = RunnerStatus.checking
    private(set) var jobs: [RunningJob] = []
    private(set) var details: [Int: GitLabClient.Job] = [:]
    private(set) var samples: [Int: [Sample]] = [:]
    private(set) var history = JobHistory()
    private(set) var conditions = Conditions()
    private(set) var runners: [RunnerConfig.Runner] = []
    private(set) var runnerInfo: [Int: GitLabClient.Runner] = [:]
    private(set) var dockerAvailable = true
    private(set) var errorMessage: String?

    /// Why the runner is held back while you still want it on. Kept across
    /// launches, so a restart doesn't forget to turn it back on.
    private(set) var hold = UserDefaults.standard.string(forKey: "hold").flatMap(HoldReason.init) {
        didSet {
            guard hold != oldValue else { return }
            UserDefaults.standard.set(hold?.rawValue, forKey: "hold")
            dockerLaunchedAt = nil
            heldSince = hold == nil ? nil : .now
        }
    }
    private var heldSince: Date? = UserDefaults.standard.string(forKey: "hold") == nil ? nil : .now
    private var dockerLaunchedAt: Date?
    private let sleepGuard = SleepGuard()
    /// What Runner changed in Amphetamine; kept across launches so it is always undone.
    private(set) var amphetamineUse = UserDefaults.standard.string(forKey: "amphetamineUse").flatMap(Amphetamine.Use.init) {
        didSet { UserDefaults.standard.set(amphetamineUse?.rawValue, forKey: "amphetamineUse") }
    }
    private var amphetamineBusy = false
    private var sleepPending = false
    /// For trying out the sleep handling without waiting for the Mac to idle.
    private let simulateSleep = ProcessInfo.processInfo.environment["RUNNER_SIMULATE_SLEEP"] == "1"
    private var needsDocker: Bool { runners.contains(where: \.isDocker) }

    /// Detailed polling only happens while the window can be seen.
    var windowOpen = false { didSet { if windowOpen != oldValue { refreshSoon() } } }
    private var isWatching: Bool { windowOpen && NSApp.occlusionState.contains(.visible) }

    private let controller = RunnerController()
    private let conditionsMonitor = ConditionsMonitor()
    private var service: ServiceState?
    private var containers: [JobContainer] = []
    private var missedPolls: [Int: Int] = [:]
    private var lastLookup: [Int: Date] = [:]
    private var lastDockerCheck = Date.distantPast
    private var lastRunnerCheck = Date.distantPast
    private var sampleCount = 0
    private var isRefreshing = false
    private var tasks: [Task<Void, Never>] = []

    func start() {
        guard tasks.isEmpty else { return }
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
        case .finishing, .finishingThenOn: true
        default: false
        }
    }

    func setOn(_ on: Bool) {
        errorMessage = nil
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

    func confirmStopNow() {
        if !jobs.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Stop now?"
            alert.informativeText = "\(jobs.count == 1 ? "1 running job" : "\(jobs.count) running jobs") will fail in GitLab."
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

    // MARK: Polling

    private func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let config = RunnerConfig.load()
        runners = config?.runners ?? []
        conditions = conditionsMonitor.current()
        service = await controller.state()

        if needsDocker { dockerAvailable = await DockerGuard.ping() }
        sleepPending = simulateSleep ? true : await sleepGuard.sleepPending()
        await applyHolds()

        if case .running = service {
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
        await updateStatus()
        lookUpDetails()
        if isWatching { checkRunners() }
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
        guard engage != (amphetamineUse != nil), !amphetamineBusy else { return }
        if engage && !Amphetamine.isInstalled { return }
        amphetamineBusy = true
        defer { amphetamineBusy = false }
        guard let state = await Amphetamine.state() else { return }
        let plan = Amphetamine.plan(engage: engage, use: amphetamineUse, state: state)
        if await Amphetamine.perform(plan.steps) || !engage { amphetamineUse = plan.use }
    }

    /// Undoes any Amphetamine change before quitting.
    func releaseAmphetamine() async {
        guard let use = amphetamineUse, let state = await Amphetamine.state() else { return }
        await Amphetamine.perform(Amphetamine.plan(engage: false, use: use, state: state).steps)
        amphetamineUse = nil
    }

    private func launchDocker() {
        dockerLaunchedAt = .now
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.docker.docker") else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }

    private var dockerSlow: Bool {
        guard hold == .docker else { return false }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.docker.docker") == nil
            || Date.now.timeIntervalSince(heldSince ?? .now) > 180
    }

    private func updateStatus() async {
        let phase = await controller.phase
        status = RunnerStatus(
            service: service, phase: phase, jobs: jobs.count,
            needsDocker: needsDocker, dockerAvailable: dockerAvailable,
            hold: hold, dockerSlow: dockerSlow)
        DockStatus.show(status)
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
        jobs = current.sorted { $0.startedAt < $1.startedAt }
    }

    private func finish(_ job: RunningJob) {
        let known = details[job.id]
        let finishedAt = Date.now
        samples[job.id] = nil
        Task {
            // GitLab can lag a moment behind the runner.
            var latest: GitLabClient.Job?
            for delay in [1, 4, 15] {
                try? await Task.sleep(for: .seconds(delay))
                latest = await GitLabClient.job(job.id, at: job.url)
                if latest?.isFinished == true { break }
            }
            let info = latest ?? known
            history.add(FinishedJob(
                id: job.id, url: job.url, name: info?.name ?? "Job \(job.id)", ref: info?.ref ?? job.ref,
                projectPath: job.projectPath, status: latest?.isFinished == true ? latest?.status : nil,
                duration: latest?.duration ?? finishedAt.timeIntervalSince(job.startedAt), finishedAt: finishedAt))
            details[job.id] = nil
            lastLookup[job.id] = nil
        }
    }

    private func lookUpDetails() {
        for job in jobs where details[job.id] == nil {
            guard Date.now.timeIntervalSince(lastLookup[job.id] ?? .distantPast) > 30 else { continue }
            lastLookup[job.id] = .now
            Task {
                if let info = await GitLabClient.job(job.id, at: job.url) { details[job.id] = info }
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
        async let dockerUsage = Docker.usageByJob(containers)
        async let shellUsage = ShellJobs.usage(under: pid)
        var usage = await dockerUsage
        if let job = shellJob, let shell = await shellUsage { usage[job.id] = shell }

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
