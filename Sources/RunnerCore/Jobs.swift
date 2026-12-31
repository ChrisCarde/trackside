import Foundation

/// A job this Mac is working on right now.
public struct RunningJob: Equatable, Sendable, Identifiable {
    public let id: Int
    public let url: URL
    public var startedAt: Date
    public var ref: String?

    public init(id: Int, url: URL, startedAt: Date, ref: String? = nil) {
        self.id = id
        self.url = url
        self.startedAt = startedAt
        self.ref = ref
    }

    /// `group/app` from `https://host/group/app/-/jobs/1`.
    public var projectPath: String { Self.projectPath(of: url) }

    /// Whether a link is safe to open and to look up. A job can put any address on a container
    /// it starts, so only web pages of servers you use count.
    public static func isTrusted(_ link: URL, servers: Set<String>) -> Bool {
        ["https", "http"].contains(link.scheme?.lowercased()) && link.host().map { servers.contains($0.lowercased()) } == true
    }

    static func projectPath(of url: URL) -> String {
        let path = url.path().components(separatedBy: "/-/").first ?? ""
        return path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

public enum JobList {
    /// Parses the runner's `/debug/jobs/list`, one job per line:
    /// `url=… state=… stage=… executor_stage=… duration=1m2.5s`
    public static func parse(_ text: String, now: Date = .now) -> [RunningJob] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            var fields: [Substring: Substring] = [:]
            for pair in line.split(separator: " ") {
                let parts = pair.split(separator: "=", maxSplits: 1)
                if parts.count == 2 { fields[parts[0]] = parts[1] }
            }
            guard let url = fields["url"].flatMap({ URL(string: String($0)) }),
                  let id = Int(url.lastPathComponent) else { return nil }
            let duration = fields["duration"].flatMap { goDuration(String($0)) }?.plausible ?? 0
            return RunningJob(id: id, url: url, startedAt: now.addingTimeInterval(-duration))
        }
        .sorted { $0.id < $1.id }
    }

    /// Parses Go durations such as `1h2m3.5s` or `850ms`.
    static func goDuration(_ text: String) -> TimeInterval? {
        let units: [String: Double] = ["h": 3600, "m": 60, "s": 1, "ms": 1e-3, "µs": 1e-6, "μs": 1e-6, "us": 1e-6, "ns": 1e-9]
        var total = 0.0, rest = Substring(text)
        guard !rest.isEmpty else { return nil }
        while !rest.isEmpty {
            let number = rest.prefix { $0.isNumber || $0 == "." }
            rest = rest.dropFirst(number.count)
            let unit = rest.prefix { !$0.isNumber && $0 != "." }
            rest = rest.dropFirst(unit.count)
            guard let value = Double(number), let scale = units[String(unit)] else { return nil }
            total += value * scale
        }
        return total
    }

    public static func fetch(from url: URL) async -> [RunningJob]? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 2
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(String(decoding: data, as: UTF8.self))
    }
}
