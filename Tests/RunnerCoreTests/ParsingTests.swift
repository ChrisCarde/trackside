import Foundation
import Testing
@testable import RunnerCore

@Suite struct ParsingTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func jobList() {
        let jobs = JobList.parse("""
        url=https://gitlab.example.com/group/app/-/jobs/12 state=running stage=step_script executor_stage=docker_run duration=1m2.5s
        url=https://gitlab.example.com/group/sub/app/-/jobs/7 state=pending stage= executor_stage= duration=850ms

        nonsense
        """, now: now)
        #expect(jobs.map(\.id) == [7, 12])
        #expect(jobs[0].projectPath == "group/sub/app")
        #expect(jobs[1].startedAt == now.addingTimeInterval(-62.5))
        #expect(JobList.parse("").isEmpty)
    }

    @Test func goDurations() {
        #expect(JobList.goDuration("1h2m3s") == 3723)
        #expect(JobList.goDuration("0s") == 0)
        #expect(JobList.goDuration("12") == nil)
        #expect(JobList.goDuration("") == nil)
    }

    @Test func configKeepsOnlySafeKeys() {
        let config = RunnerConfig.parse("""
        listen_address = "127.0.0.1:9252"
        concurrent = 20
        [session_server]
          session_timeout = 1800
        [[runners]]
          name = "Chris's \\"Mac\\" # 1"
          url = "https://gitlab.example.com"
          id = 9 # comment
          token = "secret-token"
          executor = "shell"
        [[runners]]
          id = 10
          executor = "docker"
          [runners.docker]
            cpus = "6"
            name = "ignored"
        """)
        #expect(config.runners.count == 2)
        #expect(config.runners[0].name == "Chris's \"Mac\" # 1")
        #expect(config.runners[0].id == 9)
        #expect(config.runners[1].cpus == 6)
        #expect(config.runners[1].name == "")
        #expect(config.jobListURL?.absoluteString == "http://127.0.0.1:9252/debug/jobs/list")
        #expect(!String(describing: config).contains("secret-token"))
    }

    @Test func listenAddressForms() {
        var config = RunnerConfig()
        #expect(config.jobListURL == nil)
        config.listenAddress = ":9999"
        #expect(config.jobListURL?.absoluteString == "http://127.0.0.1:9999/debug/jobs/list")
        config.listenAddress = "localhost"
        #expect(config.jobListURL?.absoluteString == "http://localhost:9252/debug/jobs/list")
    }

    @Test func launchctlState() {
        #expect(LaunchdService.parse("x = {\n\tstate = running\n\tpid = 1366\n\t\tpid = 5\n}") == .running(pid: 1366))
        #expect(LaunchdService.parse("x = {\n\tstate = spawn scheduled\n}") == .waiting)
        #expect(LaunchdService.parse("x = {\n\tstate = running\n\t\tpid = 5\n}") == .unknown)
        #expect(LaunchdService.parse("something new") == .unknown)
    }

    private func container(_ id: String, job: Int, created: String) -> String {
        // A branch may be called this; it must not pass for another label.
        #"{"id":"\#(id)","created":"\#(created)","job":"\#(job)","url":"https://h/g/p/-/jobs/\#(job)","ref":"a,com.gitlab.gitlab-runner.job.id=none"}"#
    }

    @Test func usageAddsUpEveryContainerOfAJob() {
        let containers = Docker.parseContainers([
            container("aaa", job: 1, created: "2026-11-29 16:27:21 +0100 CET"),
            container("bbb", job: 1, created: "2026-11-29 16:27:11 +0100 CET"),
            container("ccc", job: 2, created: "2026-11-29 16:27:21 +0100 CET"),
        ].joined(separator: "\n"))
        #expect(containers.count == 3)
        #expect(containers[0].job.ref == "a,com.gitlab.gitlab-runner.job.id=none")
        #expect(Docker.parseContainers(#"{"id":"x","created":"","job":"","url":"","ref":""}"#).isEmpty)
        #expect(Docker.format.contains(#""job":{{json (.Label "com.gitlab.gitlab-runner.job.id")}}"#))

        let jobs = Docker.jobs(in: containers)
        #expect(jobs.map(\.id) == [1, 2])
        #expect(jobs[1].startedAt.timeIntervalSince(jobs[0].startedAt) == 10)

        let usage = Docker.usageByJob(containers, stats: """
        {"ID":"aaa","CPUPerc":"150.00%","MemUsage":"1GiB / 8GiB"}
        {"ID":"bbb","CPUPerc":"50.00%","MemUsage":"512MiB / 8GiB"}
        {"ID":"zzz","CPUPerc":"99.00%","MemUsage":"1GiB / 8GiB"}
        """)
        #expect(usage == [1: Usage(cores: 2, memoryBytes: 1.5 * 1_073_741_824)])
    }

    @Test func dockerCapacity() {
        #expect(Docker.parseCapacity("18 100861726720\n") == Docker.Capacity(cores: 18, memory: 100_861_726_720))
        // What it says while Docker isn't running, with or without a message.
        #expect(Docker.parseCapacity("0 0\n") == nil)
        #expect(Docker.parseCapacity("Cannot connect to the Docker daemon") == nil)
        #expect(Docker.parseCapacity("") == nil)
    }

    @Test func shellUsageCoversTheWholeTree() {
        let ps = "  1 0 5.0 10\n 50 1 1.0 10\n 60 50 100.0 1\n 61 60 50.0 2\n 70 1 9.0 9\n"
        #expect(ShellJobs.usage(under: 50, ps: ps) == Usage(cores: 1.5, memoryBytes: 3072))
        #expect(ShellJobs.usage(under: 61, ps: ps) == nil)
    }

    @Test func gitLabJob() throws {
        let job = try JSONDecoder().decode(GitLabClient.Job.self, from: Data(
            #"{"name":"lint","status":"success","ref":"dev","started_at":"2026-12-17T10:20:58.358Z","duration":14.4,"runner":{"id":10}}"#.utf8))
        #expect(job.startedAt != nil)
        #expect(job.isFinished)
        #expect(GitLabClient.encode("a/b-c") == "a%2Fb-c")
    }

    @Test func historyIsCappedAndReloads() {
        let file = URL.temporaryDirectory.appending(path: "\(UUID())/history.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        var history = JobHistory(file: file)
        for id in 1...510 {
            history.add(FinishedJob(id: id, url: URL(string: "https://h/p/-/jobs/\(id)")!, name: "j", ref: nil,
                                    projectPath: "p", status: "success", duration: 1, finishedAt: now))
        }
        #expect(history.jobs.count == 500)
        #expect(history.recent.count == 50)
        #expect(JobHistory(file: file).jobs.first?.id == 510)
    }

    @Test func absurdDurationsAreCutShort() throws {
        let month = 31.0 * 86_400
        func job(_ duration: Double) -> FinishedJob {
            FinishedJob(id: 1, url: URL(string: "https://h/g/p/-/jobs/1")!, name: "x", ref: nil, projectPath: "g/p",
                        status: "success", duration: duration, finishedAt: .now)
        }
        #expect([1e300, .infinity, .nan, -5, 60].map { job($0).duration } == [month, 0, 0, 0, 60])
        // Also in a history that was saved before.
        let saved = String(decoding: try JSONEncoder().encode(job(60)), as: UTF8.self).replacing("\"duration\":60", with: "\"duration\":1e300")
        #expect(saved.contains("1e300"))
        #expect(try JSONDecoder().decode(FinishedJob.self, from: Data(saved.utf8)).duration == month)
        let now = Date.now
        let listed = JobList.parse("url=https://h/g/p/-/jobs/7 duration=99999999999999999999999h", now: now)
        #expect(listed.first.map { now.timeIntervalSince($0.startedAt) <= month + 1 } == true)
    }

    @Test func hints() {
        #expect(Conditions().hint == nil)
        #expect(Conditions(batteryPercent: 34, isHotspot: true, isLowData: true).hint == "On battery, 34% · On a hotspot")
    }

    @Test func statuses() {
        func status(_ service: ServiceState?, _ phase: RunnerController.Phase = .steady, jobs: Int = 0, docker: Bool = true) -> RunnerStatus {
            RunnerStatus(service: service, phase: phase, jobs: jobs, needsDocker: true, dockerAvailable: docker)
        }
        #expect(status(.stopped) == .off)
        #expect(status(.stopped, docker: false) == .off)
        #expect(status(.running(pid: 1), jobs: 1).sentence == "Running 1 job")
        #expect(status(.running(pid: 1), jobs: 2).badge == "2")
        #expect(status(.running(pid: 1), docker: false).badge == "!")
        #expect(status(.running(pid: 1), .finishing, jobs: 2).sentence == "Finishing 2 jobs, then turning off")
        #expect(!status(.running(pid: 1), .finishing, jobs: 2).isOn)
        #expect(status(nil) == .checking)

        let held = RunnerStatus(service: .stopped, phase: .steady, jobs: 0, needsDocker: true, dockerAvailable: false, hold: .docker)
        #expect(held == .waitingForDocker(slow: false))
        #expect(held.isOn)
        #expect(held.badge == nil)
        #expect(RunnerStatus(service: .stopped, phase: .steady, jobs: 0, needsDocker: true, dockerAvailable: false,
                             hold: .docker, dockerSlow: true).badge == "!")
        let sleeping = RunnerStatus(service: .running(pid: 1), phase: .finishing, jobs: 2, needsDocker: true, dockerAvailable: true, hold: .sleep)
        #expect(sleeping.sentence == "Finishing 2 jobs before sleep")
        #expect(sleeping.isOn && sleeping.badge == "2")
    }

    @Test func amphetamine() {
        typealias A = Amphetamine
        let none = A.State(active: false, remaining: -3, closedDisplay: false)
        let yours = A.State(active: true, remaining: 1500, closedDisplay: false)
        let yoursClosed = A.State(active: true, remaining: 1500, closedDisplay: true)
        let ours = A.State(active: true, remaining: 0, closedDisplay: true)

        // None of yours: Runner's own, ended with the jobs.
        #expect(A.plan(engage: true, use: nil, state: none) == ([.startSession, .enableClosedDisplay], .ownSession))
        #expect(A.plan(engage: true, use: .ownSession, state: ours) == ([], .ownSession))
        #expect(A.plan(engage: false, use: .ownSession, state: ours) == ([.endSession], nil))
        // You ended Runner's session: deliberate.
        #expect(A.plan(engage: true, use: .ownSession, state: none) == ([], .ownSession))

        // Yours, with time to spare: only the lid.
        #expect(A.plan(engage: true, use: nil, state: yours) == ([.enableClosedDisplay], .changedYourSession))
        #expect(A.plan(engage: true, use: nil, state: yoursClosed) == ([], .yourSessionCovers))
        #expect(A.plan(engage: true, use: .yourSessionCovers, state: yoursClosed) == ([], .yourSessionCovers))
        // Yours ended while jobs run: take over.
        #expect(A.plan(engage: true, use: .yourSessionCovers, state: none) == ([.startSession, .enableClosedDisplay], .ownSession))
        #expect(A.plan(engage: true, use: .changedYourSession, state: none) == ([.startSession, .enableClosedDisplay], .ownSession))
        // Jobs done: never ended, and the lid goes back to how you had it.
        #expect(A.plan(engage: false, use: .changedYourSession, state: yoursClosed) == ([.disableClosedDisplay], nil))
        #expect(A.plan(engage: false, use: .changedYourSession, state: none) == ([], nil))
        #expect(A.plan(engage: false, use: .yourSessionCovers, state: yoursClosed) == ([], nil))
        // You replaced Runner's session with your own: from then on it is yours.
        #expect(A.plan(engage: true, use: .ownSession, state: yours) == ([.enableClosedDisplay], .changedYourSession))
        #expect(A.plan(engage: false, use: .ownSession, state: yoursClosed) == ([], nil))

        #expect(A.wanted(jobs: 1, batteryPercent: nil))
        #expect(A.wanted(jobs: 1, batteryPercent: 20))
        #expect(!A.wanted(jobs: 1, batteryPercent: 19))
        #expect(!A.wanted(jobs: 0, batteryPercent: nil))
        #expect(A.parseState("true, 1500, false, true\n") == yours)
        #expect(A.parseState("true, 1500, false") == nil)
        #expect(A.parseState("nonsense") == nil)
    }

    @Test func amphetamineExtendsYourTimedSession() {
        typealias A = Amphetamine
        func state(_ remaining: Int, closed: Bool = true, display: Bool = false) -> A.State {
            A.State(active: true, remaining: remaining, closedDisplay: closed, displaySleepAllowed: display)
        }
        let extend = A.Step.extendSession(displaySleepAllowed: false)

        #expect(A.plan(engage: true, use: .yourSessionCovers, state: state(900)) == ([], .yourSessionCovers))
        #expect(A.plan(engage: true, use: .yourSessionCovers, state: state(899)) == ([extend, .enableClosedDisplay], .yourSessionCovers))
        #expect(A.plan(engage: true, use: nil, state: state(60, display: true))
            == ([.extendSession(displaySleepAllowed: true), .enableClosedDisplay], .yourSessionCovers))
        // Remember that the lid was your choice, also after extending.
        #expect(A.plan(engage: true, use: nil, state: state(60, closed: false)) == ([extend, .enableClosedDisplay], .changedYourSession))
        #expect(A.plan(engage: true, use: .changedYourSession, state: state(60)) == ([extend, .enableClosedDisplay], .changedYourSession))
        // You set the lid back during the jobs: respected.
        #expect(A.plan(engage: true, use: .changedYourSession, state: state(900, closed: false)) == ([], .changedYourSession))
        #expect(A.plan(engage: true, use: .changedYourSession, state: state(60, closed: false)) == ([extend, .disableClosedDisplay], .changedYourSession))
        // Lid closed: as late as possible.
        #expect(A.plan(engage: true, use: .yourSessionCovers, state: state(120), lidClosed: true) == ([], .yourSessionCovers))
        #expect(A.plan(engage: true, use: .yourSessionCovers, state: state(119), lidClosed: true).steps == [extend, .enableClosedDisplay])
        // Open-ended, Trigger, and until a set time: nothing to extend.
        for remaining in [0, -1, -2] {
            #expect(A.plan(engage: true, use: .yourSessionCovers, state: state(remaining)) == ([], .yourSessionCovers))
        }
        // No jobs, no extension.
        #expect(A.plan(engage: false, use: .yourSessionCovers, state: state(60)) == ([], nil))
        #expect(extend.command == "start new session with options {duration:30, interval:minutes, displaySleepAllowed:false}")
    }

    @Test func holds() {
        func next(running: Bool = true, steady: Bool = true, docker: Bool = true, sleep: Bool = false,
                  jobs: Int = 1, held: HoldReason? = nil) -> Holds.Action {
            Holds.next(serviceRunning: running, steady: steady, needsDocker: true, dockerUp: docker,
                       sleepPending: sleep, jobs: jobs, held: held)
        }
        #expect(next() == .none)
        #expect(next(docker: false) == .hold(.docker))
        #expect(next(running: false, docker: false) == .none)
        #expect(next(steady: false, docker: false) == .none)
        #expect(next(running: false, docker: false, held: .docker) == .none)
        #expect(next(running: false, held: .docker) == .release)
        #expect(next(sleep: true) == .hold(.sleep))
        #expect(next(sleep: true, jobs: 0) == .none)
        #expect(next(running: false, sleep: true, jobs: 0, held: .sleep) == .none)
        #expect(next(running: false, held: .sleep) == .release)
        #expect(next(running: false, docker: false, held: .sleep) == .switchTo(.docker))
        #expect(next(running: false, sleep: true, held: .docker) == .switchTo(.sleep))
        #expect(SleepGuard.idlePastSleep(idleSeconds: 601, sleepMinutes: 10))
        #expect(!SleepGuard.idlePastSleep(idleSeconds: 599, sleepMinutes: 10))
        #expect(!SleepGuard.idlePastSleep(idleSeconds: 9999, sleepMinutes: 0))
        #expect(SleepGuard.parseSleepMinutes(" displaysleep         10\n sleep                1 (sleep prevented by sharingd)\n") == 1)
        #expect(SleepGuard.parseSleepMinutes("nothing") == nil)
        #expect(DockerGuard.isOK("HTTP/1.1 200 OK\r\nApi-Version: 1.47\r\nContent-Length: 2\r\n\r\nOK"))
        #expect(!DockerGuard.isOK("HTTP/1.1 500 Internal Server Error\r\n\r\nerror"))
        #expect(DockerGuard.socketPath(environment: ["DOCKER_HOST": "unix:///tmp/d.sock"]) == "/tmp/d.sock")
    }
}
