import Foundation

/// The one status shown by the Dock icon, the menus and the window.
public enum RunnerStatus: Equatable, Sendable {
    case checking
    case off
    case turningOn
    case idle
    case running(Int)
    case finishing(Int)
    case finishingThenQuitting(Int)
    case finishingThenOn(Int)
    case stoppingNow
    /// On, but held back from taking jobs until Docker answers.
    case waitingForDocker(slow: Bool)
    /// On, but finishing its jobs (or paused) because the Mac wants to sleep.
    case sleeping(Int)
    case problem(String, jobs: Int)

    public init(service: ServiceState?, phase: RunnerController.Phase, jobs: Int,
                needsDocker: Bool, dockerAvailable: Bool, hold: HoldReason? = nil, dockerSlow: Bool = false,
                quitting: Bool = false) {
        switch (phase, service) {
        case (.finishing, _) where quitting: self = .finishingThenQuitting(jobs)
        case (.finishing, _) where hold == .sleep, (.steady, _) where hold == .sleep: self = .sleeping(jobs)
        case (.finishing, _) where hold == .docker: self = jobs > 0 ? .finishing(jobs) : .waitingForDocker(slow: dockerSlow)
        case (.steady, _) where hold == .docker: self = .waitingForDocker(slow: dockerSlow)
        case (.turningOn, _): self = .turningOn
        case (.finishing, _): self = .finishing(jobs)
        case (.finishingThenOn, _): self = .finishingThenOn(jobs)
        case (.stoppingNow, _): self = .stoppingNow
        case (.steady, nil), (.steady, .unknown): self = .checking
        case (.steady, .stopped): self = .off
        case (.steady, .waiting): self = .problem("The runner keeps stopping", jobs: 0)
        case (.steady, .running):
            if needsDocker && !dockerAvailable { self = .problem("Docker isn't running", jobs: jobs) }
            else { self = jobs == 0 ? .idle : .running(jobs) }
        }
    }

    public static func count(_ jobs: Int) -> String { jobs == 1 ? "1 job" : "\(jobs) jobs" }

    public var sentence: String {
        switch self {
        case .checking: "Checking…"
        case .off: "Off"
        case .turningOn: "Turning on…"
        case .idle: "Ready for jobs"
        case .running(let n): "Running \(Self.count(n))"
        case .finishing(0), .finishingThenQuitting(0): "Turning off…"
        case .finishing(let n): "Finishing \(Self.count(n)), then turning off"
        case .finishingThenQuitting(let n): "Finishing \(Self.count(n)), then quitting"
        case .finishingThenOn(0): "Restarting…"
        case .finishingThenOn(let n): "Finishing \(Self.count(n)), then ready for more"
        case .stoppingNow: "Stopping now…"
        case .waitingForDocker(false): "Waiting for Docker…"
        case .waitingForDocker(true): "Docker isn't starting"
        case .sleeping(0): "Paused while the Mac sleeps"
        case .sleeping(let n): "Finishing \(Self.count(n)) before sleep"
        case .problem(let message, _): message
        }
    }

    public var badge: String? {
        switch self {
        case .running(let n), .finishing(let n), .finishingThenQuitting(let n), .finishingThenOn(let n), .sleeping(let n): n > 0 ? "\(n)" : nil
        case .problem, .waitingForDocker(true): "!"
        default: nil
        }
    }

    /// Where the on/off switch sits.
    public var isOn: Bool {
        switch self {
        case .checking, .off, .finishing, .finishingThenQuitting, .stoppingNow: false
        default: true
        }
    }
}
