import Foundation

/// The runners on the track: one per job, from jogging in to leaving after the result.
/// Knows nothing about drawing, and only moves when `step` is called.
public struct Race: Sendable {
    public enum Outcome: Equatable, Sendable {
        case passed, failed, other

        public init(status: String?) {
            self = switch status {
            case "success": .passed
            case "failed": .failed
            default: .other
            }
        }
    }

    public enum Stage: Equatable, Sendable {
        case running
        /// The job is over; GitLab hasn't said how it went.
        case coolingDown
        /// Passed: hurrying to the finish line.
        case sprinting
        case cheering
        case tumbling
        case leaving
    }

    public enum Event: Equatable, Sendable { case crossedLine(Int) }

    /// What the race needs to know about a job.
    public struct Entry: Equatable, Sendable {
        public var id: Int
        public var style: Int
        /// Share of the CPU it may use, 0 to 1; nil if unknown.
        public var effort: Double?
        public var ended: Bool
        public var outcome: Outcome?

        public init(id: Int, style: Int = 0, effort: Double? = nil, ended: Bool = false, outcome: Outcome? = nil) {
            self.id = id
            self.style = style
            self.effort = effort
            self.ended = ended
            self.outcome = outcome
        }
    }

    public struct Athlete: Identifiable, Equatable, Sendable {
        public let id: Int
        public let style: Int
        public let lane: Int
        public internal(set) var laps: Double
        /// Laps per second.
        public internal(set) var speed: Double
        public internal(set) var effort: Double?
        public internal(set) var stage = Stage.running
        public internal(set) var stageAge = 0.0
        /// Leg movement, in radians.
        public internal(set) var stride = 0.0
        /// Lanes away from its own: jogging in, leaving, or passing someone.
        public internal(set) var drift: Double
        /// 0 is gone, 1 is fully there.
        public internal(set) var presence: Double

        public var lanePosition: Double { Double(lane) + drift }
    }

    public private(set) var athletes: [Athlete] = []
    /// Already off the track, though their row still shows the result.
    private var departed: Set<Int> = []
    private let lanes: Int
    private static let outside = 3.0

    public init(lanes: Int) { self.lanes = lanes }

    /// Brings the runners in line with the jobs. With `inPlace`, new ones are already
    /// spread around the track, for when the window opens on jobs under way.
    public mutating func update(_ entries: [Entry], inPlace: Bool = false) {
        let ids = Set(entries.map(\.id))
        departed.formIntersection(ids)
        for index in athletes.indices where !ids.contains(athletes[index].id) { enter(.leaving, index) }

        for entry in entries where !departed.contains(entry.id) {
            if let index = athletes.firstIndex(where: { $0.id == entry.id }) {
                athletes[index].effort = entry.effort
                guard entry.ended else { continue }
                switch (athletes[index].stage, entry.outcome) {
                case (.running, nil): enter(.coolingDown, index)
                case (.running, let outcome?), (.coolingDown, let outcome?):
                    switch outcome {
                    case .passed: enter(.sprinting, index)
                    case .failed: enter(.tumbling, index)
                    case .other: enter(.leaving, index)
                    }
                default: break
                }
            } else if entry.outcome == nil {
                add(entry, inPlace: inPlace)
            }
        }
    }

    /// For when motion is reduced: everyone stands where they belong, at once.
    public mutating func settle() {
        athletes.removeAll { $0.stage == .leaving }
        for index in athletes.indices {
            athletes[index].drift = 0
            athletes[index].presence = 1
            switch athletes[index].stage {
            case .sprinting: enter(.cheering, index)
            // Past the fall itself.
            case .tumbling: athletes[index].stageAge = 1
            default: break
            }
        }
    }

    private mutating func add(_ entry: Entry, inPlace: Bool) {
        let crowd = (0..<lanes).map { lane in athletes.count { $0.lane == lane } }
        let lane = crowd.indices.min { crowd[$0] < crowd[$1] } ?? 0
        // Golden-ratio steps spread any number of runners without clumps.
        let spread = (Double(athletes.count) * 0.618).truncatingRemainder(dividingBy: 1)
        athletes.append(Athlete(
            id: entry.id, style: entry.style, lane: lane,
            laps: inPlace ? spread : 0.76 + 0.12 * spread,
            speed: Self.pace(entry.effort), effort: entry.effort,
            stage: entry.ended ? .coolingDown : .running,
            drift: inPlace ? 0 : Self.outside + Double(lanes - lane - 1),
            presence: inPlace ? 1 : 0))
    }

    private mutating func enter(_ stage: Stage, _ index: Int) {
        guard athletes[index].stage != stage else { return }
        athletes[index].stage = stage
        athletes[index].stageAge = 0
        if stage == .sprinting {
            let laps = athletes[index].laps
            let left = laps.rounded(.down) + 1 - laps
            athletes[index].speed = max(left / 1.3, 0.17)
        }
    }

    /// Laps per second. Square root, because most jobs use a small share of the CPU.
    static func pace(_ effort: Double?) -> Double {
        0.04 + 0.11 * (min(max(effort ?? 0.15, 0), 1)).squareRoot()
    }

    public mutating func step(_ seconds: Double) -> [Event] {
        let dt = min(max(seconds, 0), 0.1)
        guard dt > 0 else { return [] }
        var events: [Event] = []
        let field = athletes

        for index in athletes.indices {
            var a = athletes[index]
            a.stageAge += dt
            let before = a.laps

            let target: Double = switch a.stage {
            case .running: Self.pace(a.effort)
            case .coolingDown: 0.05
            case .sprinting: a.speed
            case .cheering, .tumbling: 0
            case .leaving: 0.02
            }
            a.speed += (target - a.speed) * min(1, dt * (a.stage == .running ? 1.5 : 4))
            a.laps += a.speed * dt
            // Even a slow runner's legs keep turning over.
            a.stride += dt * (a.stage == .cheering || a.stage == .tumbling ? 0 : 7 + 75 * a.speed)

            let blocked = field.contains { other in
                guard other.id != a.id, other.lane == a.lane, other.stage != .leaving else { return false }
                let gap = other.laps - a.laps
                let ahead = gap - gap.rounded(.down)
                return ahead > 0 && ahead < 0.035
            }
            let aside = blocked ? (a.lane == lanes - 1 ? -0.55 : 0.55) : 0
            a.drift += ((a.stage == .leaving ? Self.outside : aside) - a.drift) * min(1, dt * (a.stage == .leaving ? 1.6 : 2.6))
            a.presence = a.stage == .leaving
                ? max(0, a.presence - dt / 0.9) : min(1, a.presence + dt / 0.35)

            athletes[index] = a
            if a.stage == .sprinting, a.laps.rounded(.down) > before.rounded(.down) {
                enter(.cheering, index)
                events.append(.crossedLine(a.id))
            } else if a.stage == .cheering, a.stageAge > 2.2 {
                enter(.leaving, index)
            } else if a.stage == .tumbling, a.stageAge > 2.8 {
                enter(.leaving, index)
            }
        }

        for a in athletes where a.stage == .leaving && a.presence <= 0 { departed.insert(a.id) }
        athletes.removeAll { $0.stage == .leaving && $0.presence <= 0 }
        return events
    }
}

/// Gives each running job a look of its own, and keeps it for as long as the job is around.
public struct StyleBook: Sendable {
    private var styles: [Int: Int] = [:]
    public init() {}

    public subscript(id: Int) -> Int { styles[id] ?? 0 }

    public mutating func assign(to ids: some Collection<Int>) {
        let current = Set(ids)
        styles = styles.filter { current.contains($0.key) }
        for id in ids where styles[id] == nil {
            let taken = Set(styles.values)
            styles[id] = (0...).first { !taken.contains($0) }
        }
    }
}

/// Jobs that ran together, from the first start until none are left.
public struct Heat: Sendable {
    private var finished = 0
    private var clean = true
    public init() {}

    /// Returns true when this was the last of at least two jobs, and all of them passed.
    public mutating func finish(_ outcome: Race.Outcome, othersLeft: Bool) -> Bool {
        finished += 1
        if outcome != .passed { clean = false }
        guard !othersLeft else { return false }
        defer { self = Heat() }
        return clean && finished >= 2
    }
}
