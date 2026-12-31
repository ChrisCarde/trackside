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

    /// What Trackside adds to `config.toml`: programs on this Mac can read the list, others can't.
    /// GitLab Runner doesn't start if its port is taken, so this looks for a free one.
    public static func jobListAddress(from port: UInt16 = 9252) -> String {
        "127.0.0.1:\((port..<port + 20).first(where: isFree) ?? port)"
    }

    private static func isFree(_ port: UInt16) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }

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
        let output = try? await Command.run("glab", ["auth", "status", "--hostname", host], environment: ["NO_COLOR": "1"], without: GitLabClient.tokenVariables)
        return output?.succeeded == true ? .ready : .signedOut
    }
}
