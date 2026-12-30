import Foundation

/// The few non-secret settings the app needs from `config.toml`.
/// Only the keys listed here are ever kept; tokens are skipped.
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

    public init() {}

    /// `RUNNER_CONFIG` points the app at another file, for trying it out with fake jobs.
    public static let defaultURL = ProcessInfo.processInfo.environment["RUNNER_CONFIG"].map(URL.init(fileURLWithPath:))
        ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".gitlab-runner/config.toml")

    public static func load(from url: URL = defaultURL) -> RunnerConfig? {
        (try? String(contentsOf: url, encoding: .utf8)).map(parse)
    }

    public static func parse(_ text: String) -> RunnerConfig {
        var config = RunnerConfig()
        var section = ""
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                section = line.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
                if section == "[[runners]]" { config.runners.append(Runner()) }
                continue
            }
            guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = scalar(line[line.index(after: equals)...])
            let last = config.runners.count - 1

            switch (section, key) {
            case ("", "listen_address"): config.listenAddress = value
            case ("[[runners]]", "id"): config.runners[last].id = Int(value) ?? 0
            case ("[[runners]]", "name"): config.runners[last].name = value
            case ("[[runners]]", "url"): config.runners[last].url = value
            case ("[[runners]]", "executor"): config.runners[last].executor = value
            case ("[runners.docker]", "cpus") where last >= 0: config.runners[last].cpus = Double(value)
            default: break
            }
        }
        return config
    }

    private static func scalar(_ text: Substring) -> String {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let quote = text.first, quote == "\"" || quote == "'" else {
            return text.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
        }
        var result = "", escaped = false
        for character in text.dropFirst() {
            if escaped { result.append(character); escaped = false }
            else if character == "\\" && quote == "\"" { escaped = true }
            else if character == quote { break }
            else { result.append(character) }
        }
        return result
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
