import AppKit

/// Uses Amphetamine to keep the Mac awake with the lid closed while jobs run,
/// which plain power assertions can't do on battery.
public enum Amphetamine {
    public static let bundleID = "com.if.Amphetamine"
    /// Below this, a closed Mac on battery is allowed to sleep, jobs or not.
    public static let minimumBattery = 20

    /// What Runner did, so it can undo exactly that.
    public enum Use: String, Sendable {
        /// Runner started an open-ended session; it ends it.
        case ownSession
        /// Your session was running; Runner turned closed-display mode on and turns it back off.
        case changedYourSession
        /// Your session already kept the Mac awake with the lid closed; nothing to undo.
        case yourSessionCovers
    }

    public struct State: Equatable, Sendable {
        public var active: Bool
        /// Seconds left; 0 means open-ended.
        public var remaining: Int
        /// True when the session keeps the Mac awake with the lid closed.
        public var closedDisplay: Bool

        public init(active: Bool, remaining: Int, closedDisplay: Bool) {
            self.active = active
            self.remaining = remaining
            self.closedDisplay = closedDisplay
        }
    }

    public enum Step: String, Equatable, Sendable {
        case startSession = "start new session with options {duration:0, interval:0, displaySleepAllowed:true}"
        case enableClosedDisplay = "enable closed display mode"
        case disableClosedDisplay = "disable closed display mode"
        case endSession = "end session"
    }

    public static func wanted(jobs: Int, batteryPercent: Int?) -> Bool {
        jobs > 0 && (batteryPercent ?? 100) >= minimumBattery
    }

    /// The steps to take, and what Runner will then be responsible for.
    public static func plan(engage: Bool, use: Use?, state: State) -> (steps: [Step], use: Use?) {
        switch (engage, use) {
        case (true, nil):
            if !state.active { return ([.startSession, .enableClosedDisplay], .ownSession) }
            if !state.closedDisplay { return ([.enableClosedDisplay], .changedYourSession) }
            return ([], .yourSessionCovers)
        case (true, .yourSessionCovers?) where !state.active, (true, .changedYourSession?) where !state.active:
            // Your session ended while jobs still run: take over with Runner's own.
            return ([.startSession, .enableClosedDisplay], .ownSession)
        case (true, let use?):
            // If you ended Runner's own session, that was deliberate: leave it.
            return ([], use)
        case (false, .ownSession?):
            // Only end it if it is still Runner's open-ended session.
            return (state.active && state.remaining == 0 ? [.endSession] : [], nil)
        case (false, .changedYourSession?):
            return (state.active && state.closedDisplay ? [.disableClosedDisplay] : [], nil)
        case (false, .yourSessionCovers?), (false, nil):
            return ([], nil)
        }
    }

    public static var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    public static func state() async -> State? {
        guard let text = await tell("return {session is active, session time remaining, closed display mode enabled}")
        else { return nil }
        return parseState(text)
    }

    static func parseState(_ text: String) -> State? {
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 3, let remaining = Int(parts[1]) else { return nil }
        return State(active: parts[0] == "true", remaining: remaining, closedDisplay: parts[2] == "true")
    }

    @discardableResult
    public static func perform(_ steps: [Step]) async -> Bool {
        for step in steps where await tell(step.rawValue) == nil { return false }
        return true
    }

    private static func tell(_ command: String) async -> String? {
        guard let output = try? await Command.run(
            "osascript", ["-e", "tell application id \"\(bundleID)\" to \(command)"], timeout: 10),
            output.succeeded else { return nil }
        return output.stdout
    }
}
