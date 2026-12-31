import Foundation

/// A running container that belongs to a CI job.
public struct JobContainer: Equatable, Sendable {
    public let id: String
    public let job: RunningJob
}

public struct Usage: Equatable, Sendable {
    /// CPU cores in use; 1.5 means one and a half cores.
    public var cores: Double
    public var memoryBytes: Double

    public init(cores: Double = 0, memoryBytes: Double = 0) {
        self.cores = cores
        self.memoryBytes = memoryBytes
    }

    static func + (a: Usage, b: Usage) -> Usage {
        Usage(cores: a.cores + b.cores, memoryBytes: a.memoryBytes + b.memoryBytes)
    }
}

public enum Docker {
    static let labelPrefix = "com.gitlab.gitlab-runner."

    /// Returns nil when Docker can't be reached.
    public static func jobContainers() async -> [JobContainer]? {
        guard let output = try? await Command.run("docker", [
            "ps", "--no-trunc", "--format", "json", "--filter", "label=\(labelPrefix)managed=true",
        ], timeout: 8), output.succeeded else { return nil }
        return parseContainers(output.stdout)
    }

    public static func usageByJob(_ containers: [JobContainer]) async -> [Int: Usage] {
        guard !containers.isEmpty,
              let output = try? await Command.run("docker", ["stats", "--no-stream", "--no-trunc", "--format", "json"]),
              output.succeeded else { return [:] }
        return usageByJob(containers, stats: output.stdout)
    }

    /// What Docker may use of this Mac.
    public struct Capacity: Equatable, Sendable {
        public let cores: Double
        public let memory: Double
        public init(cores: Double, memory: Double) {
            self.cores = cores
            self.memory = memory
        }
    }

    public static func capacity() async -> Capacity? {
        guard let output = try? await Command.run("docker", ["info", "--format", "{{.NCPU}} {{.MemTotal}}"], timeout: 8),
              output.succeeded else { return nil }
        return parseCapacity(output.stdout)
    }

    static func parseCapacity(_ text: String) -> Capacity? {
        let fields = text.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        // Zeros are what it says while Docker isn't running.
        return fields.count == 2 && fields[0] > 0 && fields[1] > 0 ? Capacity(cores: fields[0], memory: fields[1]) : nil
    }

    struct PSRow: Decodable { let ID: String; let Labels: String; let CreatedAt: String }
    struct StatsRow: Decodable { let ID: String; let CPUPerc: String; let MemUsage: String }

    static func rows<T: Decodable>(_ text: String, as: T.Type) -> [T] {
        text.split(whereSeparator: \.isNewline)
            .compactMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) }
    }

    static func parseContainers(_ text: String) -> [JobContainer] {
        rows(text, as: PSRow.self).compactMap { row in
            let labels = parseLabels(row.Labels)
            guard let id = labels["job.id"].flatMap(Int.init),
                  let url = labels["job.url"].flatMap(URL.init(string:)) else { return nil }
            return JobContainer(id: row.ID, job: RunningJob(
                id: id, url: url, startedAt: parseCreated(row.CreatedAt) ?? .now, ref: labels["job.ref"]))
        }
    }

    /// Labels arrive as `a=1,b=2`; a piece without `=` continues the previous value.
    static func parseLabels(_ text: String) -> [String: String] {
        var labels: [String: String] = [:], current: String?
        for piece in text.components(separatedBy: ",") {
            if let equals = piece.firstIndex(of: "=") {
                let key = String(piece[..<equals])
                current = key.hasPrefix(labelPrefix) ? String(key.dropFirst(labelPrefix.count)) : nil
                if let current { labels[current] = String(piece[piece.index(after: equals)...]) }
            } else if let current {
                labels[current, default: ""] += "," + piece
            }
        }
        return labels
    }

    /// `2026-11-29 16:27:21 +0100 CET`
    static func parseCreated(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter.date(from: text.split(separator: " ").prefix(3).joined(separator: " "))
    }

    /// Distinct jobs, dated from their oldest container.
    public static func jobs(in containers: [JobContainer]) -> [RunningJob] {
        Dictionary(grouping: containers.map(\.job), by: \.id)
            .compactMap { $0.value.min { $0.startedAt < $1.startedAt } }
            .sorted { $0.id < $1.id }
    }

    static func usageByJob(_ containers: [JobContainer], stats: String) -> [Int: Usage] {
        let jobs = Dictionary(containers.map { ($0.id, $0.job.id) }) { first, _ in first }
        var result: [Int: Usage] = [:]
        for row in rows(stats, as: StatsRow.self) {
            guard let job = jobs[row.ID] else { continue }
            let cpu = (Double(row.CPUPerc.replacing("%", with: "")) ?? 0) / 100
            let memory = parseBytes(row.MemUsage.components(separatedBy: " / ").first ?? "")
            result[job] = (result[job] ?? Usage()) + Usage(cores: cpu, memoryBytes: memory)
        }
        return result
    }

    static func parseBytes(_ text: String) -> Double {
        let units: [String: Double] = [
            "B": 1, "KiB": 1024, "MiB": 1_048_576, "GiB": 1_073_741_824, "TiB": 1_099_511_627_776,
            "kB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12,
        ]
        let number = text.prefix { $0.isNumber || $0 == "." }
        let unit = text.dropFirst(number.count).trimmingCharacters(in: .whitespaces)
        return (Double(number) ?? 0) * (units[unit] ?? 0)
    }
}

/// Shell jobs run as ordinary processes underneath the runner.
public enum ShellJobs {
    public static func usage(under pid: Int32) async -> Usage? {
        guard let output = try? await Command.run("ps", ["-axo", "pid=,ppid=,%cpu=,rss="]) else { return nil }
        return usage(under: pid, ps: output.stdout)
    }

    /// Totals every descendant of `pid`, or nil if it has none.
    static func usage(under pid: Int32, ps: String) -> Usage? {
        var children: [Int32: [(pid: Int32, usage: Usage)]] = [:]
        for line in ps.split(whereSeparator: \.isNewline) {
            let f = line.split(separator: " ")
            guard f.count == 4, let child = Int32(f[0]), let parent = Int32(f[1]),
                  let cpu = Double(f[2].replacing(",", with: ".")), let kilobytes = Double(f[3]) else { continue }
            children[parent, default: []].append((child, Usage(cores: cpu / 100, memoryBytes: kilobytes * 1024)))
        }
        var total: Usage?, queue = [pid]
        while let next = queue.popLast() {
            for child in children.removeValue(forKey: next) ?? [] {
                total = (total ?? Usage()) + child.usage
                queue.append(child.pid)
            }
        }
        return total
    }
}
