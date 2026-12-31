import Foundation

/// Read-only GitLab lookups through `glab`, which keeps the token to itself.
public enum GitLabClient {
    public struct Job: Decodable, Equatable, Sendable {
        public struct Runner: Decodable, Equatable, Sendable {
            public let id: Int
            public init(id: Int) { self.id = id }
        }
        public let name: String
        public let status: String
        public let ref: String?
        public let started_at: String?
        public let duration: Double?
        public let runner: Runner?

        public init(name: String, status: String, ref: String?, duration: Double? = nil, runner: Runner? = nil) {
            self.name = name
            self.status = status
            self.ref = ref
            self.started_at = nil
            self.duration = duration
            self.runner = runner
        }

        public var startedAt: Date? {
            started_at.flatMap {
                (try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
                    ?? (try? Date($0, strategy: .iso8601))
            }
        }

        public var isFinished: Bool { ["success", "failed", "canceled", "skipped"].contains(status) }
    }

    public struct Runner: Decodable, Equatable, Sendable {
        public let paused: Bool
        public let online: Bool?
    }

    public static func job(_ id: Int, at url: URL) async -> Job? {
        guard let host = url.host() else { return nil }
        return await get("projects/\(encode(RunningJob.projectPath(of: url)))/jobs/\(id)", host: host)
    }

    public static func runner(_ id: Int, host: String) async -> Runner? {
        await get("runners/\(id)", host: host)
    }

    /// `glab` would send these to any server, unlike the logins it keeps itself.
    static let tokenVariables = ["GITLAB_TOKEN", "GITLAB_ACCESS_TOKEN", "OAUTH_TOKEN"]

    static func encode(_ path: String) -> String {
        path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_.~"))) ?? path
    }

    private static func get<T: Decodable>(_ path: String, host: String) async -> T? {
        guard let output = try? await Command.run(
            "glab", ["api", path], environment: ["GITLAB_HOST": host, "NO_COLOR": "1"], without: tokenVariables),
            output.succeeded else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(output.stdout.utf8))
    }
}
