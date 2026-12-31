import Foundation
import IOKit.ps
import Network

/// Conditions under which you might want the runner off. Only ever a hint.
public struct Conditions: Equatable, Sendable {
    public var batteryPercent: Int?   // nil on mains power
    public var isOffline = false
    public var isHotspot = false
    public var isLowData = false

    public init(batteryPercent: Int? = nil, isOffline: Bool = false, isHotspot: Bool = false, isLowData: Bool = false) {
        self.batteryPercent = batteryPercent
        self.isOffline = isOffline
        self.isHotspot = isHotspot
        self.isLowData = isLowData
    }

    public var hint: String? {
        var parts: [String] = []
        if let batteryPercent { parts.append("On battery, \(batteryPercent)%") }
        if isOffline { parts.append("No network") }
        else if isHotspot { parts.append("On a hotspot") }
        else if isLowData { parts.append("Low Data Mode") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Whether this Mac can run on battery at all.
    public static var hasBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return false }
        return sources.contains {
            let details = IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]
            return details?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }

    static func batteryPercent() -> Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue,
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            if let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
               let current = details[kIOPSCurrentCapacityKey] as? Int,
               let maximum = details[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
                return current * 100 / maximum
            }
        }
        return nil
    }
}

public final class ConditionsMonitor: Sendable {
    private let monitor = NWPathMonitor()

    public init() { monitor.start(queue: .global(qos: .utility)) }
    deinit { monitor.cancel() }

    public func current() -> Conditions {
        let path = monitor.currentPath
        return Conditions(
            batteryPercent: Conditions.batteryPercent(),
            isOffline: path.status == .unsatisfied,
            isHotspot: path.isExpensive,
            isLowData: path.isConstrained)
    }
}
