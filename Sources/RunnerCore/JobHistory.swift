import Foundation

public struct FinishedJob: Codable, Equatable, Sendable, Identifiable {
    public let id: Int
    public let url: URL
    public var name: String
    public var ref: String?
    public var projectPath: String
    /// GitLab's status, or nil if it couldn't be looked up.
    public var status: String?
    public private(set) var duration: TimeInterval
    public var finishedAt: Date

    public init(id: Int, url: URL, name: String, ref: String?, projectPath: String,
                status: String?, duration: TimeInterval, finishedAt: Date) {
        self.id = id
        self.url = url
        self.name = name
        self.ref = ref
        self.projectPath = projectPath
        self.status = status
        self.duration = duration.plausible
        self.finishedAt = finishedAt
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(Int.self, forKey: .id), url: try values.decode(URL.self, forKey: .url),
            name: try values.decode(String.self, forKey: .name), ref: try values.decodeIfPresent(String.self, forKey: .ref),
            projectPath: try values.decode(String.self, forKey: .projectPath),
            status: try values.decodeIfPresent(String.self, forKey: .status),
            duration: try values.decode(TimeInterval.self, forKey: .duration),
            finishedAt: try values.decode(Date.self, forKey: .finishedAt))
    }
}

extension TimeInterval {
    /// Durations come from GitLab and GitLab Runner. An absurd one would crash the app when shown,
    /// and no job runs for more than a month.
    var plausible: TimeInterval { isFinite ? min(max(self, 0), 31 * 86_400) : 0 }
}

/// The jobs the app saw finish, newest first. It keeps more than it shows,
/// so there is something to base the time left on.
public struct JobHistory: Sendable {
    public private(set) var jobs: [FinishedJob]
    private let file: URL
    static let limit = 500

    /// What History shows.
    public var recent: ArraySlice<FinishedJob> { jobs.prefix(50) }

    public func failures(since date: Date) -> Int {
        recent.count { $0.status == "failed" && $0.finishedAt > date }
    }

    public static let defaultFile = URL.applicationSupportDirectory.appending(path: "Trackside/history.json")

    public init(file: URL = defaultFile) {
        self.file = file
        jobs = (try? JSONDecoder().decode([FinishedJob].self, from: Data(contentsOf: file))) ?? []
    }

    public mutating func add(_ job: FinishedJob) {
        jobs.removeAll { $0.id == job.id }
        jobs.insert(job, at: 0)
        jobs = Array(jobs.prefix(Self.limit))
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(jobs).write(to: file, options: .atomic)
    }
}
