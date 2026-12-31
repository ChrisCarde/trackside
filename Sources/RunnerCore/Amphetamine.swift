import AppKit

/// Uses Amphetamine to keep the Mac awake with the lid closed while jobs run,
/// which plain power assertions can't do on battery.
public enum Amphetamine {
    public static let bundleID = "com.if.Amphetamine"
    /// Where the app remembers its `Use` across launches.
    public static let useKey = "amphetamineUse"
    /// Below this, a closed Mac on battery is allowed to sleep, jobs or not.
    public static let minimumBattery = 20

    /// A timed session of yours is replaced by one this long when it is about to end.
    public static let extensionMinutes = 30

    /// What Trackside did, so it can undo exactly that.
    public enum Use: String, Sendable {
        /// Trackside started an open-ended session; it ends it.
        case ownSession
        /// Your session was running; Trackside turned closed-display mode on and turns it back off.
        case changedYourSession
        /// Your session already kept the Mac awake with the lid closed; nothing to undo.
        case yourSessionCovers
    }

    public struct State: Equatable, Sendable {
        public var active: Bool
        /// Seconds left; 0 means open-ended. Below 0, Amphetamine doesn't say: -1 is a Trigger,
        /// -2 is until a set time or while an app runs, -3 is no session.
        public var remaining: Int
        /// True when the session keeps the Mac awake with the lid closed.
        public var closedDisplay: Bool
        public var displaySleepAllowed: Bool

        public init(active: Bool, remaining: Int, closedDisplay: Bool, displaySleepAllowed: Bool = true) {
            self.active = active
            self.remaining = remaining
            self.closedDisplay = closedDisplay
            self.displaySleepAllowed = displaySleepAllowed
        }

        /// A timed session that needs extending now. A closed lid leaves it as late as is safe:
        /// Amphetamine can only replace a session, and the Mac might fall asleep in between.
        func endsSoon(lidClosed: Bool) -> Bool { active && remaining > 0 && remaining < (lidClosed ? 2 : 15) * 60 }
    }

    public enum Step: Equatable, Sendable {
        case startSession
        /// Amphetamine has no command to extend a session, only one to start a new one in its place.
        case extendSession(displaySleepAllowed: Bool)
        case enableClosedDisplay, disableClosedDisplay
        case endSession

        var command: String {
            switch self {
            case .startSession: "start new session with options {duration:0, interval:0, displaySleepAllowed:true}"
            case .extendSession(let displaySleepAllowed):
                "start new session with options {duration:\(extensionMinutes), interval:minutes, displaySleepAllowed:\(displaySleepAllowed)}"
            case .enableClosedDisplay: "enable closed display mode"
            case .disableClosedDisplay: "disable closed display mode"
            case .endSession: "end session"
            }
        }
    }

    /// When to talk to Amphetamine: at once when something changes, otherwise every 30 seconds.
    /// After it didn't answer, for example because you didn't allow it, also only every 30 seconds.
    public struct Pace: Sendable {
        private var last = Date.distantPast
        private var failed = false
        public init() {}

        public func isDue(engage: Bool, use: Use?, now: Date = .now) -> Bool {
            let changes = engage != (use != nil)
            if changes && !failed { return true }
            return (engage || changes) && now.timeIntervalSince(last) >= 30
        }

        public mutating func tried(answered: Bool, now: Date = .now) { (last, failed) = (now, !answered) }
    }

    public static func wanted(jobs: Int, batteryPercent: Int?) -> Bool {
        jobs > 0 && (batteryPercent ?? 100) >= minimumBattery
    }

    /// The steps to take, and what Trackside will then be responsible for.
    public static func plan(engage: Bool, use: Use?, state: State, lidClosed: Bool = false) -> (steps: [Step], use: Use?) {
        guard engage else {
            switch use {
            // Only end it if it is still Trackside's open-ended session.
            case .ownSession: return (state.active && state.remaining == 0 ? [.endSession] : [], nil)
            case .changedYourSession: return (state.active && state.closedDisplay ? [.disableClosedDisplay] : [], nil)
            case .yourSessionCovers, nil: return ([], nil)
            }
        }
        guard state.active else {
            // If you ended Trackside's own session, that was deliberate: leave it.
            // If yours ended while jobs still run, take over with Trackside's own.
            return use == .ownSession ? ([], use) : ([.startSession, .enableClosedDisplay], .ownSession)
        }
        // Still Trackside's own, unless you have replaced it with one of yours.
        if use == .ownSession && state.remaining == 0 { return ([], use) }

        let extend: [Step] = state.endsSoon(lidClosed: lidClosed) ? [.extendSession(displaySleepAllowed: state.displaySleepAllowed)] : []
        if use == .changedYourSession && !state.closedDisplay {
            // You set the lid back yourself; a new session must not undo that.
            return (extend.isEmpty ? [] : extend + [.disableClosedDisplay], use)
        }
        if state.closedDisplay {
            return (extend.isEmpty ? [] : extend + [.enableClosedDisplay], use == .changedYourSession ? use : .yourSessionCovers)
        }
        return (extend + [.enableClosedDisplay], .changedYourSession)
    }

    public static var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    public static func state() async -> State? {
        guard let text = await tell("return {session is active, session time remaining, closed display mode enabled, display sleep allowed}")
        else { return nil }
        return parseState(text)
    }

    static func parseState(_ text: String) -> State? {
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 4, let remaining = Int(parts[1]) else { return nil }
        return State(active: parts[0] == "true", remaining: remaining, closedDisplay: parts[2] == "true",
                     displaySleepAllowed: parts[3] == "true")
    }

    @discardableResult
    public static func perform(_ steps: [Step]) async -> Bool {
        // All in one go, so there is as little time as possible between two sessions.
        if steps.isEmpty { return true }
        return await tell(steps.map(\.command).joined(separator: "\n")) != nil
    }

    /// Undoes what Trackside did. Your own session keeps running.
    public static func release(_ use: Use) async -> Bool {
        guard let state = await state() else { return false }
        return await perform(plan(engage: false, use: use, state: state).steps)
    }

    private static func tell(_ commands: String) async -> String? {
        guard let output = try? await Command.run(
            "osascript", ["-e", "tell application id \"\(bundleID)\"\n\(commands)\nend tell"], timeout: 10),
            output.succeeded else { return nil }
        return output.stdout
    }
}
