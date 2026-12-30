import SwiftUI

/// Paper bits that fly, flutter and fade.
struct Confetti {
    private struct Piece {
        var position: CGPoint
        var velocity: CGVector
        var spin: Double, angle: Double, sway: Double
        var age = 0.0
        let life: Double, size: Double
        let color: Color
    }

    private var pieces: [Piece] = []
    var isEmpty: Bool { pieces.isEmpty }

    /// `angle` is the middle of the spray, with -π/2 straight up.
    mutating func burst(at point: CGPoint, count: Int, angle: Double = -.pi / 2, spread: Double = 1.5,
                        speed: ClosedRange<Double>, life: ClosedRange<Double> = 0.9...1.7, color: Color? = nil) {
        for index in 0..<count {
            let direction = angle + .random(in: -spread...spread) / 2, v = Double.random(in: speed)
            pieces.append(Piece(
                position: point, velocity: CGVector(dx: cos(direction) * v, dy: sin(direction) * v),
                spin: .random(in: -9...9), angle: .random(in: 0...6), sway: .random(in: 0...6),
                life: .random(in: life), size: .random(in: 3.5...7),
                color: color != nil && index.isMultiple(of: 2) ? color! : Theme.runnerColor(.random(in: 0..<7))))
        }
    }

    mutating func step(_ seconds: Double) {
        let dt = min(max(seconds, 0), 0.05)
        for index in pieces.indices {
            var p = pieces[index]
            p.age += dt
            p.velocity.dy += 420 * dt
            let drag = 1 - min(1, 2.1 * dt)
            p.velocity.dx = p.velocity.dx * drag + sin(p.age * 7 + p.sway) * 60 * dt
            p.velocity.dy *= drag
            p.position.x += p.velocity.dx * dt
            p.position.y += p.velocity.dy * dt
            p.angle += p.spin * dt
            pieces[index] = p
        }
        pieces.removeAll { $0.age >= $0.life }
    }

    func draw(in context: GraphicsContext) {
        for p in pieces {
            var c = context
            c.translateBy(x: p.position.x, y: p.position.y)
            c.rotate(by: .radians(p.angle))
            // Turning over in the air: the paper gets narrow, then wide again.
            c.scaleBy(x: 1, y: cos(p.angle * 1.7 + p.sway))
            c.opacity = min(1, (p.life - p.age) / 0.4)
            c.fill(Path(roundedRect: CGRect(x: -p.size / 2, y: -p.size * 0.3, width: p.size, height: p.size * 0.6), cornerRadius: 1),
                   with: .color(p.color))
        }
    }
}

/// The big one: when a group of jobs is done and every one passed.
struct AllPassedConfetti: View {
    let trigger: Int
    @State private var party: Party?

    @MainActor private final class Party {
        var confetti = Confetti()
        var last: Date?
        var bursts = [0.0, 0.25, 0.55]
        var age = 0.0

        func advance(to date: Date, size: CGSize) -> Confetti {
            let dt = min(date.timeIntervalSince(last ?? date), 0.05)
            last = date
            age += dt
            while let next = bursts.first, age >= next {
                bursts.removeFirst()
                let push = size.height * 1.5
                confetti.burst(at: CGPoint(x: 0, y: size.height * 0.75), count: 45, angle: -1.05, spread: 0.7,
                               speed: push * 0.5...push * 1.15, life: 2...3.4)
                confetti.burst(at: CGPoint(x: size.width, y: size.height * 0.75), count: 45, angle: -.pi + 1.05, spread: 0.7,
                               speed: push * 0.5...push * 1.15, life: 2...3.4)
            }
            confetti.step(dt)
            return confetti
        }
    }

    var body: some View {
        GeometryReader { proxy in
            if let party {
                TimelineView(.animation) { timeline in
                    let confetti = party.advance(to: timeline.date, size: proxy.size)
                    Canvas { context, _ in confetti.draw(in: context) }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) { if !Motion.isReduced { party = Party() } }
        .task(id: trigger) {
            guard trigger > 0 else { return }
            try? await Task.sleep(for: .seconds(4.2))
            if !Task.isCancelled { party = nil }
        }
    }
}
