import Foundation
import Synchronization
import Testing
@testable import RunnerCore

/// Stands in for `launchctl` and `brew`, and remembers what is loaded and disabled.
private final class FakeMac: Sendable {
    struct State { var loaded: Set<String> = [], disabled: Set<String> = [], calls: [String] = [], brewMakes: URL? }
    let state = Mutex(State())
    let folder: URL

    init(plists: [String: String] = [:], loaded: Set<String> = [], disabled: Set<String> = []) throws {
        folder = URL.temporaryDirectory.appending(path: "trackside-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, label) in plists { try write(name, label: label) }
        state.withLock { $0.loaded = loaded; $0.disabled = disabled }
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func plist(_ name: String) -> URL { folder.appending(path: "\(name).plist") }
    func write(_ name: String, label: String) throws {
        try PropertyListSerialization.data(fromPropertyList: ["Label": label], format: .xml, options: 0).write(to: plist(name))
    }

    func service(_ policy: RunPolicy? = .whileOpen, formula: Bool? = false) -> LaunchdService {
        let plists = LaunchdService.usual.map { folder.appending(path: $0.lastPathComponent) }
        var hasFormula: (@Sendable () -> Bool)?
        if let formula { hasFormula = { formula } }
        return LaunchdService(plists: plists, policy: { policy }, hasFormula: hasFormula) { tool, arguments, _ in
            try await self.run(tool, arguments)
        }
    }

    var calls: [String] { state.withLock { $0.calls } }
    var changes: [String] { calls.filter { !$0.hasPrefix("print") } }

    private func run(_ tool: String, _ arguments: [String]) async throws -> Command.Output {
        func output(_ status: Int32, _ text: String = "") -> Command.Output { .init(status: status, stdout: text, stderr: "") }
        let label = arguments.last!.split(separator: "/").last.map(String.init)!
        return try state.withLock { state in
            state.calls.append(tool == "brew" ? "brew \(arguments.joined(separator: " "))" : "\(arguments[0]) \(label)")
            switch (tool, arguments[0]) {
            case ("brew", _):
                guard let plist = state.brewMakes else { return output(1) }
                let name = plist.deletingPathExtension().lastPathComponent
                try write(name, label: name)
                state.loaded.insert(name)
                return output(0)
            case (_, "print"): return state.loaded.contains(label) ? output(0, "x = {\n\tstate = running\n\tpid = 4242\n}") : output(113)
            case (_, "print-disabled"):
                return output(0, "\tdisabled services = {\n" + state.disabled.map { "\t\t\"\($0)\" => disabled\n" }.joined()
                    + "\t\t\"com.example\" => enabled\n\t}")
            case (_, "enable"): state.disabled.remove(label)
            case (_, "disable"): state.disabled.insert(label)
            case (_, "bootstrap"):
                let name = label.replacing(".plist", with: "")
                if state.disabled.contains(name) || state.loaded.contains(name) { return output(5) }
                state.loaded.insert(name)
            case (_, "bootout"): state.loaded.remove(label)
            default: break
            }
            return output(0)
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct ServiceTests {
    static let names = ["sh.brew.gitlab-runner", "homebrew.mxcl.gitlab-runner", "gitlab-runner"]

    @Test(arguments: names) func findsWhoeverSetItUp(_ name: String) async throws {
        let mac = try FakeMac(plists: [name: name], loaded: [name]), service = mac.service()
        #expect(await service.state() == .running(pid: 4242))
        try await service.unload()
        #expect(await service.state() == .stopped)
        #expect(mac.changes == ["bootout \(name)", "disable \(name)"])
        try await service.load()
        #expect(await service.state() == .running(pid: 4242))
    }

    @Test func prefersTheOneThatIsOn() async throws {
        // A left-over plist of an older install must not start a second runner.
        let mac = try FakeMac(plists: [Self.names[0]: Self.names[0], Self.names[2]: Self.names[2]], loaded: [Self.names[2]])
        let service = mac.service()
        #expect(await service.state() == .running(pid: 4242))
        try await service.load()
        #expect(mac.state.withLock { $0.loaded } == [Self.names[2]])
    }

    @Test func readsTheLabelFromThePlist() async throws {
        let mac = try FakeMac(plists: ["gitlab-runner": "com.example.runner"], loaded: ["com.example.runner"])
        #expect(await mac.service().state() == .running(pid: 4242))
    }

    @Test func onlyWhileOpenKeepsItFromStartingAtLogin() async throws {
        let name = Self.names[0], mac = try FakeMac(plists: [name: name], disabled: [name])
        try await mac.service(.whileOpen).load()
        #expect(mac.changes == ["enable \(name)", "bootstrap \(name).plist", "disable \(name)"])
        #expect(mac.state.withLock { $0.loaded.contains(name) && $0.disabled.contains(name) })
    }

    @Test func alwaysOnStartsAtLogin() async throws {
        let name = Self.names[0], mac = try FakeMac(plists: [name: name], disabled: [name])
        try await mac.service(.always).load()
        #expect(mac.state.withLock { $0.loaded.contains(name) && $0.disabled.isEmpty })
        // Turned off by you: it stays off, also at login.
        try await mac.service(.always).unload()
        #expect(mac.state.withLock { $0.loaded.isEmpty && $0.disabled.contains(name) })
    }

    @Test func changesNothingBeforeYouDecide() async throws {
        let name = Self.names[0], mac = try FakeMac(plists: [name: name], loaded: [name])
        let service = mac.service(nil)
        #expect(await service.startsAtLogin())
        await service.applyPolicy()
        #expect(mac.changes == [])
    }

    @Test func switchingThePolicyAppliesToARunnerThatIsOn() async throws {
        let name = Self.names[1], mac = try FakeMac(plists: [name: name], loaded: [name])
        await mac.service(.whileOpen).applyPolicy()
        #expect(await mac.service().startsAtLogin() == false)
        await mac.service(.always).applyPolicy()
        #expect(await mac.service().startsAtLogin())
    }

    @Test func nothingInstalledDoesNotStartAtLogin() async throws {
        #expect(await (try FakeMac()).service().startsAtLogin() == false)
    }

    @Test func asksRatherThanGuessesWhenLaunchdDoesNotAnswer() async throws {
        let mac = try FakeMac(plists: ["gitlab-runner": "gitlab-runner"])
        let service = LaunchdService(plists: [mac.plist("gitlab-runner")], policy: { nil }, hasFormula: nil) { tool, _, _ in
            throw Command.NotFound(tool: tool)
        }
        #expect(await service.startsAtLogin())
    }

    /// Taking no answer for "off" would unload the runner under its jobs.
    @Test(arguments: [nil, (1, ""), (9, ""), (0, "x = {\n}"), (0, "x = {\n\tstate = running\n}"), (0, "x = {\n\tpid = ?\n}")] as [(Int32, String)?])
    func leavesTheRunnerAloneWithoutAClearAnswer(_ answer: (Int32, String)?) async throws {
        let mac = try FakeMac(plists: ["gitlab-runner": "gitlab-runner"]), calls = Mutex<[String]>([])
        let service = LaunchdService(plists: [mac.plist("gitlab-runner")], policy: { .whileOpen }, hasFormula: nil) { tool, arguments, _ in
            calls.withLock { $0.append(arguments[0]) }
            guard let answer else { throw Command.NotFound(tool: tool) }
            return .init(status: answer.0, stdout: answer.1, stderr: "")
        }
        #expect(await service.state() == .unknown)
        await #expect(throws: ServiceError.self) { try await RunnerController(service: service).turnOff() }
        #expect(Set(calls.withLock { $0 }) == ["print"])
    }

    @Test func macOSToolsComeFromMacOS() {
        for tool in ["launchctl", "osascript", "ps", "pmset"] {
            let path = Command.path(of: tool) ?? ""
            #expect(["/bin/", "/usr/bin/"].contains { path.hasPrefix($0) }, "\(tool): \(path)")
        }
    }

    @Test func keepsTokensFromACommand() async throws {
        setenv("TRACKSIDE_TEST_TOKEN", "secret", 1)
        defer { unsetenv("TRACKSIDE_TEST_TOKEN") }
        #expect(try await Command.run("env", []).stdout.contains("TRACKSIDE_TEST_TOKEN=secret"))
        #expect(try await !Command.run("env", [], without: ["TRACKSIDE_TEST_TOKEN"]).stdout.contains("TRACKSIDE_TEST_TOKEN"))
    }

    @Test func endsACommandThatHangs() async throws {
        let start = Date.now
        let output = try await Command.run("sleep", ["20"], timeout: 0.3)
        #expect(!output.succeeded && Date.now.timeIntervalSince(start) < 10)
    }

    @Test(arguments: names.prefix(2)) func homebrewSetsUpTheFirstService(_ name: String) async throws {
        let mac = try FakeMac()
        mac.state.withLock { $0.brewMakes = mac.plist(name) }
        let service = mac.service(formula: true)
        try await service.load()
        #expect(mac.calls.first == "brew services start gitlab-runner")
        #expect(mac.changes.last == "disable \(name)")
        #expect(await service.state() == .running(pid: 4242))
    }

    @Test func neverStartsAnotherServiceInstead() async throws {
        // With TRACKSIDE_SERVICE, or without Homebrew's runner, `brew services start` would start the wrong one.
        for formula in [nil, false] as [Bool?] {
            let mac = try FakeMac()
            await #expect(throws: ServiceError.self) { try await mac.service(formula: formula).load() }
            #expect(mac.changes == [])
        }
    }

    @Test func signalsOnlyGoToOneProcess() {
        #expect(LaunchdService.parse("x = {\n\tpid = 77\n}") == .running(pid: 77))
        for pid in ["0", "1", "-1", "-77", "99999999999", "x"] {
            #expect(LaunchdService.parse("x = {\n\tpid = \(pid)\n}") == .unknown)
        }
    }

    @Test func readsBothSpellingsOfDisabled() {
        let text = "\tdisabled services = {\n\t\t\"a\" => disabled\n\t\t\"b\" => true\n\t\t\"c\" => enabled\n\t\t\"d\" => false\n\t}"
        #expect(LaunchdService.disabled(in: text) == ["a", "b"])
    }
}

@Suite struct SetupTests {
    @Test func sayingWhatIsMissing() {
        var setup = Setup(hasHomebrew: true, hasRunner: false, isConnected: false, hasJobList: false)
        #expect(!setup.canRun && !setup.isComplete)
        setup.hasRunner = true
        #expect(!setup.canRun)
        setup.isConnected = true
        #expect(setup.canRun && !setup.isComplete)
        setup.hasJobList = true
        #expect(setup.isComplete)
    }

    @Test func homebrewsReason() {
        #expect(Homebrew.problem(in: "Warning: x\nError: No space left\nMore") == "Homebrew says: No space left")
        #expect(Homebrew.problem(in: "") == "Homebrew couldn't install it.")
    }

    @Test(arguments: ["", "# Mine.\nconcurrent = 4\n\n[session_server]\n  session_timeout = 1800\n\n[[runners]]\n  id = 1\n  token = \"t\"\n"])
    func jobListGoesToTheTopOfTheFile(_ text: String) async throws {
        let url = URL.temporaryDirectory.appending(path: "trackside-\(UUID().uuidString).toml")
        defer { for file in [url, ConfigSaver.backupURL(for: url)] { try? FileManager.default.removeItem(at: file) } }
        try Data(text.utf8).write(to: url)
        try await ConfigSaver(url: url) { _ in nil }.edit { $0.set(.global("listen_address"), to: .string("127.0.0.1:9252")) }
        let new = try String(contentsOf: url, encoding: .utf8), line = "listen_address = \"127.0.0.1:9252\"\n"
        #expect(new.contains(line) && new.replacing(line, with: "") == text)
        #expect(RunnerConfig.parse(new).jobListURL?.absoluteString == "http://127.0.0.1:9252/debug/jobs/list")
        #expect(RunnerConfig.parse(new).runners.count == RunnerConfig.parse(text).runners.count)
    }

    @Test func jobListAvoidsAPortThatIsTaken() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var address = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let port = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
                _ = bind(descriptor, pointer, size)
                listen(descriptor, 1)
                getsockname(descriptor, pointer, &size)
            }
            return UInt16(bigEndian: $0.pointee.sin_port)
        }
        try #require(port > 0 && port < 65_500)
        let found = Setup.jobListAddress(from: port)
        #expect(found.hasPrefix("127.0.0.1:") && found != "127.0.0.1:\(port)")
    }

    @Test func onlyPagesOfYourServersAreOpened() {
        let config = RunnerConfig.parse("""
        [[runners]]
          url = "https://GitLab.example.com/"
          clone_url = "http://git.internal:8080"
        """)
        #expect(config.servers == ["gitlab.example.com", "git.internal"])
        func trusted(_ link: String) -> Bool { RunningJob.isTrusted(URL(string: link)!, servers: config.servers) }
        #expect(trusted("https://gitlab.example.com/a/b/-/jobs/1") && trusted("HTTPS://GITLAB.example.com/x") && trusted("http://git.internal:8080/a/-/jobs/1"))
        for link in ["https://evil.example/a/-/jobs/1", "https://gitlab.example.com@evil.example/1", "https://gitlab.example.com.evil.example/1",
                     "file:///etc/passwd", "ssh://gitlab.example.com/1", "x-apple.systempreferences:com.apple.preference", "javascript:alert(1)", "/a/b"] {
            #expect(!trusted(link), "\(link)")
        }
    }

    @Test func asksAmphetamineLessOftenAfterNoAnswer() {
        var pace = Amphetamine.Pace()
        let start = Date.now
        func due(_ seconds: Double, engage: Bool = true, use: Amphetamine.Use? = nil) -> Bool {
            pace.isDue(engage: engage, use: use, now: start.addingTimeInterval(seconds))
        }
        #expect(due(0) && !due(0, engage: false))
        pace.tried(answered: false, now: start)
        #expect(!due(2) && !due(29) && due(30))
        #expect(!due(2, engage: false, use: .ownSession) && due(30, engage: false, use: .ownSession))
        pace.tried(answered: true, now: start)
        #expect(!due(2, use: .ownSession) && due(30, use: .ownSession))
        // Jobs are done: undo it at once.
        #expect(due(2, engage: false, use: .ownSession))
    }
}
