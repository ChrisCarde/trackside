import AppKit
import IOKit
import IOKit.pwr_mgt

/// Keeps the Mac awake while jobs run, and tells when it wants to sleep.
///
/// macOS honours "don't sleep" for idle timeouts always, and for a closed lid
/// only on power. On battery a closed lid sleeps the Mac regardless.
@MainActor
public final class SleepGuard {
    private var idleAssertion: IOPMAssertionID?
    private var systemAssertion: IOPMAssertionID?
    private var sleepMinutes: Int?
    private var sleepMinutesCheckedAt = Date.distantPast

    public init() {}

    /// Holds the assertions while `jobs` > 0; the system one only on power.
    public func keepAwake(jobs: Int, onPower: Bool) {
        let reason = "Finishing \(jobs == 1 ? "a CI job" : "\(jobs) CI jobs")"
        set(&idleAssertion, kIOPMAssertionTypePreventUserIdleSystemSleep, on: jobs > 0, reason: reason)
        set(&systemAssertion, kIOPMAssertionTypePreventSystemSleep, on: jobs > 0 && onPower, reason: reason)
    }

    private func set(_ id: inout IOPMAssertionID?, _ type: String, on: Bool, reason: String) {
        if on, id == nil {
            var new = IOPMAssertionID(0)
            if IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           reason as CFString, &new) == kIOReturnSuccess { id = new }
        } else if !on, let current = id {
            IOPMAssertionRelease(current)
            id = nil
        }
    }

    /// True when, without our assertions, the Mac would be asleep by now.
    public func sleepPending() async -> Bool {
        if lidClosed() && !hasExternalDisplay() { return true }
        if Date.now.timeIntervalSince(sleepMinutesCheckedAt) > 60 {
            sleepMinutesCheckedAt = .now
            sleepMinutes = await Self.systemSleepMinutes()
        }
        return Self.idlePastSleep(idleSeconds: Self.idleSeconds(), sleepMinutes: sleepMinutes)
    }

    nonisolated static func idlePastSleep(idleSeconds: TimeInterval?, sleepMinutes: Int?) -> Bool {
        guard let idleSeconds, let sleepMinutes, sleepMinutes > 0 else { return false }
        return idleSeconds >= Double(sleepMinutes * 60)
    }

    private func lidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool ?? false
    }

    /// A closed lid with an external display is clamshell mode: meant to stay awake.
    private func hasExternalDisplay() -> Bool {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &displays, &count)
        return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    nonisolated static func idleSeconds() -> TimeInterval? {
        let hid = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        defer { IOObjectRelease(hid) }
        let value = IORegistryEntryCreateCFProperty(hid, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber
        return value.map { $0.doubleValue / 1e9 }
    }

    /// The "sleep" setting for the current power source, in minutes; 0 is never.
    nonisolated static func systemSleepMinutes() async -> Int? {
        guard let output = try? await Command.run("pmset", ["-g"]) else { return nil }
        return parseSleepMinutes(output.stdout)
    }

    nonisolated static func parseSleepMinutes(_ text: String) -> Int? {
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            if fields.count >= 2, fields[0] == "sleep" { return Int(fields[1]) }
        }
        return nil
    }
}
