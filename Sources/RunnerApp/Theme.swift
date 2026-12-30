import AppKit
import RunnerCore
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// The stadium's colours: night in dark mode, day in light mode.
struct Theme: Equatable {
    let isNight: Bool
    init(_ scheme: ColorScheme) { isNight = scheme == .dark }

    static let amber = Color(hex: 0xFF9E33)
    static let ink = Color(hex: 0x14162E)
    static let chalk = Color(hex: 0xF3F4FF)

    var surround: Gradient {
        Gradient(colors: isNight ? [Color(hex: 0x14162E), Color(hex: 0x1D2046)] : [Color(hex: 0xDCE6FF), Color(hex: 0xF4F6FF)])
    }
    var track: Gradient {
        Gradient(colors: isNight ? [Color(hex: 0x3A48A6), Color(hex: 0x4453B8)] : [Color(hex: 0x6A85F0), Color(hex: 0x5470E2)])
    }
    var infield: Gradient {
        Gradient(colors: isNight ? [Color(hex: 0x24595A), Color(hex: 0x1A4342)] : [Color(hex: 0xBDE5C4), Color(hex: 0xA2D6AE)])
    }
    var mowing: Color { isNight ? .white.opacity(0.035) : .white.opacity(0.22) }
    var lines: Color { Self.chalk.opacity(isNight ? 0.55 : 0.9) }
    var dusk: Color { isNight ? Color(hex: 0x0B0C1C) : Color(hex: 0x2B3568) }
    var floodlight: Color { isNight ? Color(hex: 0xFFF1CF) : .white }

    /// Ordered so neighbours stay apart for colour-blind eyes. No blue: it would vanish on the track.
    private static let runners: [UInt32] = [0xFF9E33, 0xFF8FD8, 0xFFE066, 0x5FE3F0, 0xFF7A8A, 0xB98CFF, 0x5CE0A0]

    static func runnerColor(_ style: Int) -> Color { Color(hex: runners[style % runners.count]) }

    static func headgear(_ style: Int) -> RunnerFigure.Headgear {
        RunnerFigure.Headgear.allCases[style / runners.count % RunnerFigure.Headgear.allCases.count]
    }

    static let passed = Color(hex: 0x35C98A), failed = Color(hex: 0xFF5D5D)
}

@MainActor
enum Motion {
    static var isReduced: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || Demo.reduceMotion
    }
    /// Springs for things that arrive or move; a plain fade when motion is reduced.
    static var spring: Animation { isReduced ? .easeOut(duration: 0.2) : .spring(duration: 0.55, bounce: 0.28) }
    static var snappy: Animation { isReduced ? .easeOut(duration: 0.15) : .snappy(duration: 0.3) }
}
