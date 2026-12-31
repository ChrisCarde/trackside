import Foundation

/// The few non-secret settings the app needs from `config.toml`.
/// Only the keys listed here are ever kept; tokens are skipped. `RunnerSettings` has the ones you can change.
public struct RunnerConfig: Equatable, Sendable {
    public struct Runner: Equatable, Sendable, Identifiable {
        public var id = 0
        public var name = ""
        public var url = ""
        public var executor = ""
        public var cpus: Double?

        public init() {}

        public var isDocker: Bool { executor.hasPrefix("docker") }
        public var label: String { isDocker ? "Docker" : executor == "shell" ? "macOS shell" : executor }
        public var host: String? { URL(string: url)?.host() }
    }

    public var listenAddress: String?
    public var runners: [Runner] = []
    /// The GitLab servers in the file, in lower case.
    public private(set) var servers: Set<String> = []

    public init() {}

    /// `TRACKSIDE_CONFIG` points the app at another file, for trying it out with fake jobs.
    public static let defaultURL = ProcessInfo.processInfo.environment["TRACKSIDE_CONFIG"].map(URL.init(fileURLWithPath:))
        ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".gitlab-runner/config.toml")

    public static func load(from url: URL = defaultURL) -> RunnerConfig? {
        (try? String(contentsOf: url, encoding: .utf8)).map(parse)
    }

    public static func parse(_ text: String) -> RunnerConfig {
        let file = ConfigFile(text)
        func string(_ key: ConfigFile.Key) -> String? { if case .string(let value)? = file.value(key) { value } else { nil } }
        var config = RunnerConfig()
        config.listenAddress = string(.global("listen_address"))
        config.runners = (0..<file.runnerCount).map { index in
            var runner = Runner()
            if case .integer(let id)? = file.value(.runner(index, "id")) { runner.id = id }
            runner.name = string(.runner(index, "name")) ?? ""
            runner.url = string(.runner(index, "url")) ?? ""
            runner.executor = string(.runner(index, "executor")) ?? ""
            runner.cpus = string(.runner(index, "docker.cpus")).flatMap(Double.init)
            // Jobs can be linked under `clone_url` instead.
            for address in [runner.url, string(.runner(index, "clone_url")) ?? ""] {
                if let host = URL(string: address)?.host()?.lowercased() { config.servers.insert(host) }
            }
            return runner
        }
        return config
    }

    /// Where the runner's local job list is served, if it is turned on.
    public var jobListURL: URL? {
        guard let listenAddress, !listenAddress.isEmpty else { return nil }
        let parts = listenAddress.split(separator: ":", omittingEmptySubsequences: false)
        let port = parts.count > 1 ? Int(parts.last!) ?? 9252 : 9252
        let host = parts.first.map(String.init) ?? ""
        let reachable = ["", "0.0.0.0"].contains(host) ? "127.0.0.1" : host
        return URL(string: "http://\(reachable):\(port)/debug/jobs/list")
    }
}
