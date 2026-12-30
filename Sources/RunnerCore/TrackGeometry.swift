import Foundation

/// A running track seen from above: two straights joined by two half circles.
/// Runners go counter-clockwise, as in athletics, and laps start at the finish line.
public struct TrackGeometry: Equatable, Sendable {
    /// The outer edge.
    public let bounds: CGRect
    public let lanes: Int
    public let laneWidth: Double

    /// How far along the bottom straight the finish line is, from the left.
    public static let finish = 0.72

    public init(bounds: CGRect, lanes: Int, laneWidth: Double) {
        self.bounds = bounds
        self.lanes = lanes
        self.laneWidth = laneWidth
    }

    private var straight: Double { max(0, bounds.width - bounds.height) }

    /// Lane 0 is the innermost. Fractions fall between lanes, and values past the ends lie off the track.
    public func radius(lane: Double) -> Double {
        bounds.height / 2 - laneWidth * (Double(lanes) - lane - 0.5)
    }

    /// The grass in the middle.
    public var infield: CGRect { edge(Double(lanes)) }

    /// The line `inset` lanes in from the outer edge.
    public func edge(_ inset: Double) -> CGRect {
        bounds.insetBy(dx: inset * laneWidth, dy: inset * laneWidth)
    }

    public var finishX: Double { bounds.midX - straight / 2 + straight * Self.finish }

    /// Where a runner is after `laps`, and which way it faces: 0 is right, negative is anticlockwise.
    /// Every lane shares the same timing, so the finish line is straight across all of them.
    public func place(laps: Double, lane: Double) -> (point: CGPoint, heading: Double) {
        let r = radius(lane: lane), middle = radius(lane: Double(lanes - 1) / 2)
        let left = bounds.midX - straight / 2, right = bounds.midX + straight / 2, y = bounds.midY
        let curve = Double.pi * middle
        var d = (laps - laps.rounded(.down)) * (2 * straight + 2 * curve)

        let home = straight * (1 - Self.finish)
        if d < home { return (CGPoint(x: finishX + d, y: y + r), 0) }
        d -= home
        if d < curve {
            let a = d / middle
            return (CGPoint(x: right + r * sin(a), y: y + r * cos(a)), -a)
        }
        d -= curve
        if d < straight { return (CGPoint(x: right - d, y: y - r), -.pi) }
        d -= straight
        if d < curve {
            let a = d / middle
            return (CGPoint(x: left - r * sin(a), y: y - r * cos(a)), -.pi - a)
        }
        d -= curve
        return (CGPoint(x: left + d, y: y + r), -2 * .pi)
    }
}

/// How the window divides its height between the track and the running jobs.
public struct NowLayout: Equatable, Sendable {
    public static let rowHeight = 54.0, compactRowHeight = 33.0
    public static let minimumTrack = 270.0, padding = 14.0

    public let compact: Bool
    public let scrolls: Bool
    public let rowsHeight: Double

    /// Rows shrink before they scroll, so everything running stays in view.
    public init(jobs: Int, height: Double) {
        let available = height - Self.minimumTrack
        func needed(_ row: Double) -> Double { jobs == 0 ? 0 : Double(jobs) * row + Self.padding }
        compact = needed(Self.rowHeight) > available
        let wanted = needed(compact ? Self.compactRowHeight : Self.rowHeight)
        scrolls = wanted > available
        rowsHeight = max(0, min(wanted, available))
    }
}
