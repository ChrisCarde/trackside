import RunnerCore
import SwiftUI

/// The live stadium. Each running job is a runner; its speed follows its CPU use.
struct TrackView<Scoreboard: View>: View {
    let store: RunnerStore
    let isVisible: Bool
    /// The job under the pointer, here or in the rows below.
    @Binding var hoveredJob: Int?
    @ViewBuilder let scoreboard: (CGRect) -> Scoreboard

    @State private var director = Director()
    @State private var pointer: CGPoint?
    @State private var isCelebrating = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    var body: some View {
        GeometryReader { proxy in
            let track = TrackGeometry(fitting: proxy.size), theme = Theme(colorScheme), scene = TrackScene(store.status)
            ZStack {
                Stadium(track: track, theme: theme).equatable()
                Lighting(track: track, theme: theme, scene: scene)
                    // The track already resizes smoothly; animating the lamps as well makes them trail behind.
                    .transaction(value: track) { $0.animation = nil }
                runners(track: track, theme: theme, scene: scene)
                scoreboard(track.infield)
                    .position(x: track.infield.midX, y: track.infield.midY)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { pointer = point } else { pointer = nil }
                let hit = pointer.flatMap { director.athlete(near: $0) }
                if hit != hoveredJob { hoveredJob = hit }
            }
            .onTapGesture { point in
                if let id = director.athlete(near: point), let row = store.rows.first(where: { $0.id == id }) {
                    openURL(row.job.url)
                } else {
                    director.poke(at: point)
                }
            }
        }
    }

    private func runners(track: TrackGeometry, theme: Theme, scene: TrackScene) -> some View {
        let rows = store.rows
        let entries = rows.map { row in
            Race.Entry(id: row.id, style: store.styles[row.id], effort: store.effort(of: row.job),
                       ended: row.landing != nil, outcome: row.landing?.result.map { Race.Outcome(status: $0.status) })
        }
        let label = hoveredJob.flatMap { id in rows.first { $0.id == id }?.name }
        let still = Motion.isReduced
        return AnimatedCanvas(
            framesPerSecond: framesPerSecond(jobs: rows.count, scene: scene), isPaused: still || !isVisible
        ) { [director, pointer, hoveredJob] date in
            let frame = director.advance(to: date, entries: entries, scene: scene, track: track, pointer: pointer, still: still)
            // Later, because a paused canvas asks for its frame during a view update.
            if frame.isCelebrating != isCelebrating { Task { isCelebrating = frame.isCelebrating } }
            return { context, _ in frame.draw(in: context, highlighted: hoveredJob, label: label, theme: theme) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// This Mac has CI jobs to run, so no more frames than the scene needs.
    private func framesPerSecond(jobs: Int, scene: TrackScene) -> Double {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return 15 }
        if isCelebrating { return 60 }
        if jobs > 0 { return 30 }
        return scene.mascot == .asleep ? 12 : 20
    }
}

/// Moves everything on the track from one frame to the next.
@MainActor
private final class Director {
    private var race = Race(lanes: TrackGeometry.laneCount)
    private var confetti = Confetti()
    private var last: Date?
    private var opened = false
    private var clock = 0.0
    private var barrier = 0.0
    private var mascotPresence = 0.0
    private var mascot = TrackScene.Mascot.ready
    private var jump: Double?
    private var frame: Frame?

    func athlete(near point: CGPoint) -> Int? {
        guard let frame else { return nil }
        return frame.athletes
            .map { ($0.id, hypot(frame.position($0).x - point.x, frame.position($0).y - frame.radius * 1.6 - point.y)) }
            .filter { $0.1 < frame.radius * 2.1 }
            .min { $0.1 < $1.1 }?.0
    }

    /// Clicking the waiting runner makes it jump.
    func poke(at point: CGPoint) {
        guard let frame, mascotPresence > 0.5, mascot != .asleep, jump == nil else { return }
        let feet = frame.mascotPoint, r = frame.mascotRadius
        if hypot(feet.x - point.x, feet.y - r * 1.6 - point.y) < r * 2.4 { jump = 0 }
    }

    func advance(to date: Date, entries: [Race.Entry], scene: TrackScene, track: TrackGeometry, pointer: CGPoint?, still: Bool) -> Frame {
        let dt = still ? 0 : min(max(date.timeIntervalSince(last ?? date), 0), 0.1)
        last = date
        clock += dt
        race.update(entries, inPlace: !opened || still)
        opened = opened || !entries.isEmpty || clock > 3

        var next = Frame(track: track, time: clock)
        if still {
            race.settle()
            (barrier, mascotPresence) = (scene.barrier ? 1 : 0, race.athletes.isEmpty && scene.mascot != nil ? 1 : 0)
        } else {
            for case .crossedLine(let id) in race.step(dt) {
                guard let athlete = race.athletes.first(where: { $0.id == id }) else { continue }
                var point = next.position(athlete)
                point.y -= next.radius * 2
                confetti.burst(at: point, count: 30, speed: 130...330, color: Theme.runnerColor(athlete.style))
            }
            confetti.step(dt)
            barrier += ((scene.barrier ? 1 : 0) - barrier) * min(1, dt * 5)
            let wanted = race.athletes.isEmpty && scene.mascot != nil
            mascotPresence = min(1, max(0, mascotPresence + (wanted ? dt : -dt) / 0.35))
            if let age = jump { jump = age + dt > 1.52 ? nil : age + dt }
        }
        if let wanted = scene.mascot { mascot = wanted }

        next.athletes = race.athletes
        next.confetti = confetti
        next.barrier = barrier
        next.mascot = (mascot, mascotPresence, jump)
        next.pointer = pointer
        frame = next
        return next
    }
}

/// One moment on the track, ready to draw.
private struct Frame {
    let track: TrackGeometry
    let time: Double
    var athletes: [Race.Athlete] = []
    var confetti = Confetti()
    var barrier = 0.0
    var mascot: (pose: TrackScene.Mascot, presence: Double, jump: Double?) = (.ready, 0, nil)
    var pointer: CGPoint?

    /// Confetti in the air is worth a few more frames.
    var isCelebrating: Bool { !confetti.isEmpty }
    var radius: Double { track.laneWidth * 0.6 }
    var mascotRadius: Double { track.laneWidth * 0.95 }
    var mascotPoint: CGPoint { CGPoint(x: track.finishX - track.laneWidth * 2.6, y: track.homeStraightY(lane: 1.2)) }

    func position(_ athlete: Race.Athlete) -> CGPoint {
        let place = track.place(laps: athlete.laps, lane: athlete.lanePosition)
        return CGPoint(x: place.point.x, y: place.point.y + radius * 0.5)
    }

    func draw(in context: GraphicsContext, highlighted: Int?, label: String?, theme: Theme) {
        for athlete in athletes { drawTrail(context, athlete, glow: theme.isNight) }
        // Nearer runners cover the ones behind them.
        for (athlete, point) in athletes.map({ ($0, position($0)) }).sorted(by: { $0.1.y < $1.1.y }) {
            draw(athlete, at: point, in: context, highlighted: athlete.id == highlighted)
        }
        drawMascot(context)
        drawBarrier(context)
        confetti.draw(in: context)
        if let label, let athlete = athletes.first(where: { $0.id == highlighted }) {
            drawLabel(label, above: position(athlete), in: context)
        }
    }

    private func draw(_ athlete: Race.Athlete, at point: CGPoint, in context: GraphicsContext, highlighted: Bool) {
        var c = context
        c.opacity = athlete.presence
        if highlighted {
            let halo = CGRect(x: point.x - radius * 1.7, y: point.y - radius * 0.75, width: radius * 3.4, height: radius * 1.5)
            c.stroke(Path(ellipseIn: halo), with: .color(Theme.chalk), lineWidth: 2)
        }
        let pose: RunnerFigure.Pose = switch athlete.stage {
        case .cheering: .cheering(athlete.stageAge)
        case .tumbling: .tumbling(athlete.stageAge)
        default: .running(stride: athlete.stride, pace: athlete.speed)
        }
        // Leaving, it walks off away from the infield.
        let place = track.place(laps: athlete.laps, lane: athlete.lanePosition)
        let heading = athlete.stage == .cheering ? .pi / 2 : athlete.stage == .leaving ? place.heading + .pi / 2 : place.heading
        RunnerFigure(
            color: Theme.runnerColor(athlete.style), headgear: Theme.headgear(athlete.style), pose: pose,
            // Headings here turn with the track; the figure wants "down" to be positive.
            heading: heading, time: time + Double(athlete.id % 17))
            .draw(in: c, at: point, radius: radius * (highlighted ? 1.25 : 1))
    }

    /// A streak of light, longer the faster it runs.
    private func drawTrail(_ context: GraphicsContext, _ athlete: Race.Athlete, glow: Bool) {
        guard athlete.stage != .leaving, athlete.speed > 0.03 else { return }
        let length = min(athlete.speed * 0.8, 0.15), steps = 12
        let color = Theme.runnerColor(athlete.style)
        func edge(_ step: Int, _ side: Double) -> CGPoint {
            let share = Double(step) / Double(steps)
            return track.place(laps: athlete.laps - length * share, lane: athlete.lanePosition + side * 0.26 * (1 - share)).point
        }
        var path = Path()
        path.addLines((0...steps).map { edge($0, 1) } + (0...steps).reversed().map { edge($0, -1) })
        path.closeSubpath()
        var c = context
        if glow { c.blendMode = .plusLighter }
        c.fill(path, with: .linearGradient(
            Gradient(colors: [color.opacity((glow ? 0.6 : 0.75) * athlete.presence), color.opacity(0)]),
            startPoint: edge(0, 0), endPoint: edge(steps, 0)))
    }

    private func drawMascot(_ context: GraphicsContext) {
        guard mascot.presence > 0 else { return }
        var c = context
        c.opacity = mascot.presence
        let r = mascotRadius, feet = mascotPoint
        let pose: RunnerFigure.Pose = if let jump = mascot.jump { .cheering(jump) } else {
            switch mascot.pose {
            case .ready: .ready
            case .tapping: .tapping
            case .worried: .worried
            case .asleep: .asleep
            }
        }
        var gaze = CGVector.zero
        if let pointer, mascot.pose != .asleep {
            let dx = pointer.x - feet.x, dy = pointer.y - (feet.y - r * 1.6), distance = max(hypot(dx, dy), 60)
            gaze = CGVector(dx: dx / distance, dy: dy / distance)
        }
        RunnerFigure(color: Theme.amber, pose: pose, heading: pointer == nil ? 0.7 : .pi / 2, gaze: gaze, time: time)
            .draw(in: c, at: feet, radius: r * (0.6 + 0.4 * mascot.presence))
    }

    /// A striped arm that swings down across the lanes, just past the start.
    private func drawBarrier(_ context: GraphicsContext) {
        guard barrier > 0.02 else { return }
        let length = track.laneWidth * (Double(track.lanes) + 0.4)
        var c = context
        c.opacity = min(1, barrier * 2)
        c.translateBy(x: track.finishX + track.laneWidth * 1.3, y: track.bounds.maxY + 3)
        c.rotate(by: .degrees(80 * (1 - barrier)))
        let arm = Path(roundedRect: CGRect(x: -3, y: -length, width: 6, height: length), cornerRadius: 3)
        var shadowed = c
        shadowed.addFilter(.shadow(color: .black.opacity(0.4), radius: 3, x: 2, y: 2))
        shadowed.fill(arm, with: .color(Theme.chalk))
        c.fill(Path(ellipseIn: CGRect(x: -6, y: -6, width: 12, height: 12)), with: .color(Theme.ink))
        c.clip(to: arm)
        for y in stride(from: -length, to: 0, by: 12) {
            c.fill(Path(CGRect(x: -3, y: y, width: 6, height: 6)), with: .color(Theme.failed))
        }
    }

    private func drawLabel(_ label: String, above point: CGPoint, in context: GraphicsContext) {
        let text = context.resolve(Text(label).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink))
        let size = text.measure(in: CGSize(width: 220, height: 40))
        let x = min(max(point.x, track.bounds.minX + size.width / 2), track.bounds.maxX - size.width / 2)
        let box = CGRect(x: x - size.width / 2 - 8, y: point.y - radius * 4.4 - size.height, width: size.width + 16, height: size.height + 6)
        context.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(Theme.chalk))
        context.draw(text, at: CGPoint(x: box.midX, y: box.midY))
    }
}
