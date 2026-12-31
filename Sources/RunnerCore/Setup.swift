import Foundation

public enum Homebrew {
    public static var isInstalled: Bool { Command.path(of: "brew") != nil }

    public static func has(_ formula: String) -> Bool {
        ["/opt/homebrew/opt", "/usr/local/opt"].contains { FileManager.default.fileExists(atPath: "\($0)/\(formula)") }
    }

    /// Can take minutes: Homebrew may update itself first.
    public static func install(_ formula: String) async throws {
        let output = try await Command.run(
            "brew", ["install", "--formula", formula],
            environment: ["NONINTERACTIVE": "1", "HOMEBREW_NO_ENV_HINTS": "1"], timeout: 1800)
        guard output.succeeded else { throw ServiceError(problem(in: output.stderr)) }
    }

    static func problem(in text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).last { $0.hasPrefix("Error: ") }
        return line.map { "Homebrew says: \($0.dropFirst("Error: ".count))" } ?? "Homebrew couldn't install it."
    }
}

/// What this Mac has of the things Trackside works with.
public struct Setup: Equatable, Sendable {
    public enum GLab: Equatable, Sendable { case missing, signedOut, ready }

    /// What Trackside adds to `config.toml`: only programs on this Mac can read the list.
    public static let jobListAddress = "127.0.0.1:9252"

    public var hasHomebrew: Bool
    public var hasRunner: Bool
    /// At least one runner is registered with a GitLab server.
    public var isConnected: Bool
    public var hasJobList: Bool
    /// nil until it has been looked up, which asks the server.
    public var glab: GLab?

    public init(hasHomebrew: Bool, hasRunner: Bool, isConnected: Bool, hasJobList: Bool, glab: GLab? = nil) {
        self.hasHomebrew = hasHomebrew
        self.hasRunner = hasRunner
        self.isConnected = isConnected
        self.hasJobList = hasJobList
        self.glab = glab
    }

    /// Without looking up `glab`, this only checks for files.
    public init(config: RunnerConfig?) {
        self.init(
            hasHomebrew: Homebrew.isInstalled, hasRunner: Command.path(of: "gitlab-runner") != nil,
            isConnected: config?.runners.isEmpty == false, hasJobList: config?.jobListURL != nil)
    }

    /// GitLab Runner can do jobs.
    public var canRun: Bool { hasRunner && isConnected }
    public var isComplete: Bool { canRun && hasJobList }

    public static func glab(host: String?) async -> GLab {
        guard Command.path(of: "glab") != nil else { return .missing }
        guard let host else { return .signedOut }
        let output = try? await Command.run("glab", ["auth", "status", "--hostname", host], environment: ["NO_COLOR": "1"])
        return output?.succeeded == true ? .ready : .signedOut
    }
}
