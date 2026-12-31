import Foundation

/// The settings of `config.toml` that Settings can change. Never includes tokens.
public struct RunnerSettings: Equatable, Sendable {
    public struct Runner: Equatable, Sendable, Identifiable {
        public struct Docker: Equatable, Sendable {
            /// nil is no limit.
            public var cpus: Double?
            /// In bytes; nil is no limit.
            public var memory: Double?
            public var image = ""
            public var pullPolicy: [String] = []
            public var privileged = false
        }

        public internal(set) var runnerID = 0
        public internal(set) var url = ""
        public internal(set) var name = ""
        public internal(set) var executor = ""
        /// Counts runners with the same address and number, such as old entries without an `id`.
        public internal(set) var twin = 0
        /// 0 is no limit.
        public var limit = 0
        /// How many jobs it may ask GitLab for at the same time.
        public var requestConcurrency = 1
        /// The largest job log, in kilobytes.
        public var outputLimit = Self.defaultOutputLimit
        /// `NAME=value`, one for each variable.
        public var environment: [String] = []
        /// nil unless jobs run in Docker.
        public var docker: Docker?

        public static let defaultOutputLimit = 4096
        public var id: String { twin == 0 ? "\(url)#\(runnerID)" : "\(url)#\(runnerID)/\(twin)" }
        public var label: String { docker != nil ? "Docker" : executor == "shell" ? "macOS shell" : executor }
    }

    /// Jobs at once, over all runners.
    public var concurrent = 1
    /// Seconds between asking GitLab for jobs.
    public var checkInterval = Self.defaultCheckInterval
    public var runners: [Runner] = []

    public static let defaultCheckInterval = 3

    public init() {}

    public init(_ file: ConfigFile) {
        func integer(_ key: ConfigFile.Key) -> Int? { if case .integer(let value)? = file.value(key) { value } else { nil } }
        func string(_ key: ConfigFile.Key) -> String { if case .string(let value)? = file.value(key) { value } else { "" } }
        func strings(_ key: ConfigFile.Key) -> [String] {
            switch file.value(key) {
            case .strings(let value)?: value
            case .string(let value)? where !value.isEmpty: [value]
            default: []
            }
        }
        concurrent = integer(.global("concurrent")) ?? 1
        // 0 or less means the default to GitLab Runner.
        checkInterval = integer(.global("check_interval")).flatMap { $0 > 0 ? $0 : nil } ?? Self.defaultCheckInterval
        runners = (0..<file.runnerCount).map { index in
            var runner = Runner()
            runner.runnerID = integer(.runner(index, "id")) ?? 0
            runner.url = string(.runner(index, "url"))
            runner.name = string(.runner(index, "name"))
            runner.executor = string(.runner(index, "executor"))
            runner.limit = max(integer(.runner(index, "limit")) ?? 0, 0)
            runner.requestConcurrency = max(integer(.runner(index, "request_concurrency")) ?? 1, 1)
            runner.outputLimit = integer(.runner(index, "output_limit")).flatMap { $0 > 0 ? $0 : nil } ?? Runner.defaultOutputLimit
            runner.environment = strings(.runner(index, "environment"))
            if runner.executor.hasPrefix("docker") {
                var docker = Runner.Docker()
                docker.cpus = Double(string(.runner(index, "docker.cpus"))).flatMap { $0 > 0 ? min($0, 1024) : nil }
                docker.memory = Self.bytes(string(.runner(index, "docker.memory")))
                docker.image = string(.runner(index, "docker.image"))
                docker.pullPolicy = strings(.runner(index, "docker.pull_policy"))
                docker.privileged = file.value(.runner(index, "docker.privileged")) == .boolean(true)
                runner.docker = docker
            }
            return runner
        }
        for index in runners.indices {
            runners[index].twin = runners[..<index].count { $0.url == runners[index].url && $0.runnerID == runners[index].runnerID }
        }
    }

    public struct RunnerUnclear: LocalizedError {
        public let errorDescription: String? = "config.toml has several runners with the same id, and it was changed by something else just now. Try again."
    }

    public struct RunnerGone: LocalizedError {
        public let errorDescription: String? = "That runner is no longer in config.toml."
    }

    /// Writes only what differs from `old`, so changes made elsewhere meanwhile survive.
    public func write(to file: inout ConfigFile, changedFrom old: RunnerSettings) throws {
        if concurrent != old.concurrent { file.set(.global("concurrent"), to: .integer(concurrent)) }
        if checkInterval != old.checkInterval { file.set(.global("check_interval"), to: .integer(checkInterval)) }
        let present = RunnerSettings(file).runners
        for runner in runners {
            guard let before = old.runners.first(where: { $0.id == runner.id }), before != runner else { continue }
            guard let index = present.firstIndex(where: { $0.id == runner.id }) else { throw RunnerGone() }
            // Only their order tells twins apart, so one runner's settings must not end up in another.
            if (present + old.runners).contains(where: { $0.id != runner.id && $0.url == runner.url && $0.runnerID == runner.runnerID }) {
                guard present.map(\.id) == old.runners.map(\.id), present[index] == before else { throw RunnerUnclear() }
            }
            func set(_ name: String, _ value: ConfigFile.Value, if changed: Bool) {
                if changed { file.set(.runner(index, name), to: value) }
            }
            set("limit", .integer(runner.limit), if: runner.limit != before.limit)
            set("request_concurrency", .integer(runner.requestConcurrency), if: runner.requestConcurrency != before.requestConcurrency)
            set("output_limit", .integer(runner.outputLimit), if: runner.outputLimit != before.outputLimit)
            set("environment", .strings(runner.environment), if: runner.environment != before.environment)
            guard let docker = runner.docker, let was = before.docker else { continue }
            set("docker.cpus", .string(docker.cpus.map(Self.number) ?? ""), if: docker.cpus != was.cpus)
            set("docker.memory", .string(docker.memory.map(Self.size) ?? ""), if: docker.memory != was.memory)
            set("docker.image", .string(docker.image), if: docker.image != was.image)
            set("docker.pull_policy", .strings(docker.pullPolicy), if: docker.pullPolicy != was.pullPolicy)
            set("docker.privileged", .boolean(docker.privileged), if: docker.privileged != was.privileged)
        }
    }

    // MARK: Docker's units

    /// `8g`, `512m` or plain bytes, the way Docker reads them.
    static func bytes(_ text: String) -> Double? {
        let text = text.lowercased().trimmingCharacters(in: .whitespaces)
        let number = text.prefix { $0.isNumber || $0 == "." }
        let units: [Character: Double] = ["b": 1, "k": 1024, "m": 1_048_576, "g": 1_073_741_824, "t": 1_099_511_627_776]
        let unit = text.dropFirst(number.count).trimmingCharacters(in: .whitespaces).first
        guard let value = Double(number), value > 0, let scale = unit.map({ units[$0] }) ?? 1 else { return nil }
        return min(value * scale, 1_125_899_906_842_624)
    }

    static func size(_ bytes: Double) -> String {
        let megabytes = Int((bytes / 1_048_576).rounded())
        return megabytes % 1024 == 0 ? "\(megabytes / 1024)g" : "\(megabytes)m"
    }

    static func number(_ value: Double) -> String { value == value.rounded() ? "\(Int(value))" : "\(value)" }
}

/// What all jobs together could ask of this Mac, if every place were taken.
public struct FullHouse: Equatable, Sendable {
    /// Jobs that can run at once, whichever limit is reached first.
    public let jobs: Int
    /// Docker jobs in the most demanding mix.
    public let dockerJobs: Int
    /// nil when a Docker job may take as much as it likes.
    public let cores: Double?
    public let memory: Double?

    public init(_ settings: RunnerSettings) {
        func places(_ runner: RunnerSettings.Runner) -> Int {
            runner.limit == 0 ? settings.concurrent : min(runner.limit, settings.concurrent)
        }
        jobs = min(settings.runners.reduce(0) { $0 + places($1) }, settings.concurrent)

        /// Fills the places with the hungriest jobs first.
        func demand(_ need: (RunnerSettings.Runner.Docker) -> Double?) -> Double? {
            var left = settings.concurrent, total = 0.0
            let hungriest = settings.runners.compactMap { runner in runner.docker.map { (runner, need($0)) } }
                .sorted { ($0.1 ?? .infinity) > ($1.1 ?? .infinity) }
            for (runner, each) in hungriest {
                let count = min(places(runner), left)
                guard count > 0 else { continue }
                guard let each else { return nil }
                total += each * Double(count)
                left -= count
            }
            return total
        }
        cores = demand(\.cpus)
        memory = demand(\.memory)
        dockerJobs = min(settings.runners.filter { $0.docker != nil }.reduce(0) { $0 + places($1) }, settings.concurrent)
    }

    /// Why a number you set doesn't do what it seems to, if so.
    public static func hint(_ settings: RunnerSettings) -> String? {
        let limits = settings.runners.map(\.limit)
        if !limits.isEmpty, !limits.contains(0) {
            let sum = limits.reduce(0, +)
            if sum < settings.concurrent { return "The runners' limits add up to \(sum), so no more than \(sum) jobs run at once." }
        }
        if let runner = settings.runners.first(where: { $0.limit > settings.concurrent }) {
            return "\(runner.label) never reaches its limit of \(runner.limit), because only \(RunnerStatus.count(settings.concurrent)) can run at once."
        }
        return nil
    }
}

/// Saves changes to `config.toml`. GitLab Runner rereads it within seconds, without a restart.
public actor ConfigSaver {
    public struct Refused: LocalizedError {
        public let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    private let url: URL
    private let backup: URL
    private let check: @Sendable (URL) async throws -> String?

    /// `check` returns what is wrong with a file, or nil if it is fine.
    public init(url: URL, check: @escaping @Sendable (URL) async throws -> String? = ConfigSaver.lint) {
        self.url = url.resolvingSymlinksInPath()
        // Not where a link leads: that could be a folder you share, and the copy holds tokens.
        backup = Self.backupURL(for: url)
        self.check = check
    }

    public nonisolated static func backupURL(for url: URL) -> URL {
        url.deletingLastPathComponent().appending(path: url.lastPathComponent + ".bak-trackside")
    }

    @discardableResult
    public func save(_ settings: RunnerSettings, changedFrom old: RunnerSettings) async throws -> RunnerSettings {
        try await edit { try settings.write(to: &$0, changedFrom: old) }
    }

    @discardableResult
    public func edit(_ change: @Sendable (inout ConfigFile) throws -> Void) async throws -> RunnerSettings {
        let original = try ConfigFile(contentsOf: url)
        var file = original
        try change(&file)
        guard file != original else { return RunnerSettings(file) }
        removeLeftovers()

        // A private copy next to the original, so it can take its place in one move.
        let draft = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).trackside-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: draft) }
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] ?? 0o600
        try Self.create(draft, file.bytes, mode: 0o600)
        if let problem = try await check(draft) {
            // Not our doing if the file had the same problem before.
            let copy = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).trackside-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: copy) }
            try Self.create(copy, original.bytes, mode: 0o600)
            guard try await check(copy) == problem else { throw Refused("GitLab Runner wouldn't accept this, so nothing was changed. \(problem)") }
        }
        guard try ConfigFile(contentsOf: url) == original else {
            throw Refused("config.toml was changed by something else just now. Try again.")
        }
        // The file as it was before Trackside ever changed it. Later changes leave it alone.
        if !FileManager.default.fileExists(atPath: backup.path) { try Self.create(backup, original.bytes, mode: 0o600) }
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: draft.path)
        guard rename(draft.path, url.path) == 0 else { throw Refused("macOS couldn't save config.toml (error \(errno)).") }
        return RunnerSettings(file)
    }

    /// Drafts from a save that was cut short; they hold tokens too.
    private func removeLeftovers() {
        let folder = url.deletingLastPathComponent(), files = FileManager.default
        for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(".\(url.lastPathComponent).trackside-") {
            let file = folder.appending(path: name)
            let changed = (try? files.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
            if let changed, changed < .now.addingTimeInterval(-3600) { try? files.removeItem(at: file) }
        }
    }

    /// Never readable by others, not even for a moment: the file holds tokens.
    private static func create(_ url: URL, _ bytes: [UInt8], mode: mode_t) throws {
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, mode)
        guard descriptor >= 0 else { throw Refused("macOS couldn't save config.toml (error \(errno)).") }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: Data(bytes))
        try handle.synchronize()
        try handle.close()
    }

    /// Asks GitLab Runner itself. `lint` reads the file only, and prints no tokens.
    public static let lint: @Sendable (URL) async throws -> String? = { file in
        let output: Command.Output
        do { output = try await Command.run("gitlab-runner", ["lint", "--config", file.path]) }
        catch is Command.NotFound { throw Refused("Couldn't find gitlab-runner to check the change, so nothing was changed.") }
        if output.succeeded { return nil }
        let text = output.stderr + output.stdout, reason = problem(in: text, file: file)
        // Anything else, such as an old version without `lint`, means it hasn't been checked.
        guard isAboutTheFile(text) else {
            throw Refused("GitLab Runner couldn't check the change, so nothing was saved. Changing settings needs GitLab Runner 19.4 or later. \(reason)")
        }
        return reason
    }

    static func isAboutTheFile(_ text: String) -> Bool { text.contains("toml: ") || text.contains("unknown key") }

    static func problem(in text: String, file: URL) -> String {
        let plain = text.replacing(/\u{1B}\[[0-9;]*m/, with: "").replacing(file.path, with: "config.toml")
        let lines = plain.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let start = lines.firstIndex(where: { $0.hasPrefix("FATAL:") || $0.hasPrefix("ERROR:") }) else { return "It gave no reason." }
        return lines[start...].joined(separator: " ").replacing(/^(FATAL|ERROR): (decoding config: )?(decoding configuration file: )?/, with: "")
    }
}
