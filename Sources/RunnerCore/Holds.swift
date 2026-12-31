import Foundation

/// Why the app is keeping the runner from taking jobs while you still want it on.
public enum HoldReason: String, Sendable {
    /// Docker isn't answering, so Docker jobs would fail at once.
    case docker
    /// The Mac wants to sleep: finish the current jobs, take no new ones.
    case sleep

    /// Kept across launches, so a restart doesn't forget to turn the runner back on.
    public static var saved: HoldReason? {
        get { UserDefaults.standard.string(forKey: "hold").flatMap(HoldReason.init) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: "hold") }
    }
}

public enum Holds {
    public enum Action: Equatable, Sendable {
        case none
        /// Stop taking jobs (graceful) for this reason.
        case hold(HoldReason)
        /// Still held, but now for another reason.
        case switchTo(HoldReason)
        /// Nothing holds it back any more: turn the runner on again.
        case release
    }

    public static func next(
        serviceRunning: Bool, steady: Bool, needsDocker: Bool, dockerUp: Bool,
        sleepPending: Bool, jobs: Int, held: HoldReason?
    ) -> Action {
        guard steady else { return .none }
        let dockerDown = needsDocker && !dockerUp
        if let held {
            let wanted: HoldReason? = dockerDown ? .docker : (sleepPending ? .sleep : nil)
            guard let wanted else { return .release }
            return wanted == held ? .none : .switchTo(wanted)
        }
        guard serviceRunning else { return .none }
        if dockerDown { return .hold(.docker) }
        // With no jobs running the Mac simply sleeps; nothing to protect.
        if sleepPending && jobs > 0 { return .hold(.sleep) }
        return .none
    }
}
