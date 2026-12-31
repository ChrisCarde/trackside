import SwiftUI

/// The dot from the app icon, with legs. Drawn upright on a track seen from above,
/// so it turns its face as it goes round: towards you on the way down, away on the way up.
struct RunnerFigure {
    enum Headgear: CaseIterable { case none, headband, cap }

    enum Pose: Equatable {
        case running(stride: Double, pace: Double)
        case ready, tapping, worried, asleep
        /// Seconds since it began.
        case cheering(Double), tumbling(Double)
    }

    var color: Color
    var headgear = Headgear.none
    var pose = Pose.ready
    /// 0 is right, π/2 is towards you.
    var heading = 0.6
    /// Where it looks, from -1 to 1 each way.
    var gaze = CGVector.zero
    var time = 0.0
    var legs = true

    private var outline: Color { color.mix(with: Theme.ink, by: 0.55) }

    /// `ground` is between the feet; `r` is the body's radius.
    func draw(in context: GraphicsContext, at ground: CGPoint, radius r: Double) {
        var c = context
        c.translateBy(x: ground.x, y: ground.y)

        var lift = 0.0, lean = 0.0, squash = 1.0, side = cos(heading)
        var flat = false
        switch pose {
        case .running(let stride, let pace):
            lift = abs(sin(stride)) * r * 0.22
            lean = side * (0.08 + min(pace, 0.2))
        case .ready:
            squash = 1 + sin(time * 2.6) * 0.025
            lean = stretch * 0.28
        case .tapping: squash = 1 + sin(time * 2) * 0.015
        case .worried: lean = sin(time * 9) * 0.035
        case .asleep:
            squash = 0.86 + sin(time * 1.5) * 0.035
            flat = true
        case .cheering(let age):
            let bounce = abs(sin(age * 6.2))
            lift = bounce * r * 1.25 * max(0.25, 1 - age / 3)
            squash = 0.92 + bounce * 0.14
            lean = sin(age * 12.4) * 0.1
        case .tumbling(let age):
            side = side < 0 ? -1 : 1
            if age < 0.7 {
                lean = side * age / 0.7 * (2 * .pi + 1.35)
                lift = sin(age / 0.7 * .pi) * r * 0.8
            } else {
                let up = min(max((age - 2) / 0.45, 0), 1)
                lean = side * 1.35 * (1 - up * up * (3 - 2 * up))
            }
            flat = age < 2
        }

        // Shadow stays on the ground and shrinks as the runner leaves it.
        let shade = 1 - min(lift / (r * 2.2), 0.6)
        c.fill(Path(ellipseIn: CGRect(x: -r * 0.85 * shade, y: -r * 0.2, width: r * 1.7 * shade, height: r * 0.42)),
               with: .color(.black.opacity(0.3 * shade)))

        let legLength = flat || !legs ? 0 : r * 0.62
        c.translateBy(x: 0, y: -lift - legLength - r * squash)
        c.rotate(by: .radians(lean))

        if legLength > 0 { drawLegs(c, r: r, length: legLength, squash: squash) }
        if legs { drawArms(c, r: r, behind: true) }
        drawBody(c, r: r, squash: squash)
        if legs { drawArms(c, r: r, behind: false) }
        if case .tumbling(let age) = pose, age > 0.7, age < 2.2 { drawStars(context, at: ground, r: r, age: age) }
        if pose == .asleep { drawSnores(context, at: ground, r: r) }
    }

    /// Every few seconds a waiting runner leans left, then right.
    private var stretch: Double {
        let t = time.truncatingRemainder(dividingBy: 9)
        return t < 2.6 ? sin(t / 2.6 * 2 * .pi) : 0
    }

    // MARK: Parts

    private func drawLegs(_ c: GraphicsContext, r: Double, length: Double, squash: Double) {
        let side = cos(heading), toward = sin(heading)
        for leg in [0.0, 1.0] {
            let hip = CGPoint(x: (leg - 0.5) * r * (0.45 + 0.35 * abs(toward)), y: r * squash * 0.82)
            var foot = CGPoint(x: hip.x, y: r * squash + length)
            var knee = CGPoint(x: hip.x, y: (hip.y + foot.y) / 2)
            switch pose {
            case .running(let stride, _):
                let phase = stride + leg * .pi
                let swing = sin(phase), raised = max(0, cos(phase))
                foot.x = hip.x * 0.6 + side * swing * r * 0.85
                foot.y += -raised * r * 0.55 + toward * swing * r * 0.22
                knee.x = (hip.x + foot.x) / 2 + side * raised * r * 0.5
            case .tapping where leg == 1:
                foot.x += r * 0.18
                foot.y -= max(0, sin(time * 11)) * r * 0.28
            case .ready:
                foot.x += (leg - 0.5) * abs(stretch) * r * 0.5
            case .cheering:
                foot.x += (leg - 0.5) * r * 0.6
            default: break
            }
            var path = Path()
            path.move(to: hip)
            path.addQuadCurve(to: foot, control: knee)
            c.stroke(path, with: .color(outline), style: StrokeStyle(lineWidth: r * 0.26, lineCap: .round))
            let shoe = CGRect(x: foot.x - r * 0.27 + side * r * 0.12, y: foot.y - r * 0.18, width: r * 0.56, height: r * 0.32)
            c.fill(Path(ellipseIn: shoe), with: .color(Theme.chalk))
        }
    }

    private func drawArms(_ c: GraphicsContext, r: Double, behind: Bool) {
        let side = cos(heading), toward = sin(heading)
        let left = side >= 0 ? behind : !behind
        let x = left ? -1.0 : 1.0
        let shoulder = CGPoint(x: x * r * (0.6 + 0.3 * abs(toward)), y: r * 0.45)
        var hand = CGPoint(x: x * r * 1.16, y: r * 0.86)
        switch pose {
        case .running(let stride, _):
            let swing = sin(stride + (left ? 0 : .pi))
            hand = CGPoint(x: shoulder.x + side * swing * r * 0.6 + x * r * 0.2 * abs(toward), y: r * (0.85 - 0.2 * abs(swing)))
        case .cheering(let age):
            hand = CGPoint(x: x * r * (1.35 + 0.12 * sin(age * 18)), y: -r * 0.95)
        case .ready where abs(stretch) > 0.1:
            hand = CGPoint(x: x * r * 1.12, y: r * (0.86 - 1.9 * abs(stretch)))
        case .worried: hand = CGPoint(x: x * r * 1.12, y: r * 0.02)
        case .asleep: return
        default: break
        }
        var path = Path()
        path.move(to: shoulder)
        path.addLine(to: hand)
        c.stroke(path, with: .color(outline), style: StrokeStyle(lineWidth: r * 0.24, lineCap: .round))
    }

    private func drawBody(_ context: GraphicsContext, r: Double, squash: Double) {
        var c = context
        c.scaleBy(x: 2 - squash, y: squash)
        let body = Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
        c.fill(body, with: .radialGradient(
            Gradient(colors: [color.mix(with: .white, by: 0.45), color, color.mix(with: Theme.ink, by: 0.22)]),
            center: CGPoint(x: -r * 0.35, y: -r * 0.45), startRadius: 0, endRadius: r * 1.75))
        c.stroke(body, with: .color(.white.opacity(0.35)), lineWidth: max(0.5, r * 0.05))

        let yaw = faceYaw
        drawHeadgear(c, body: body, r: r, yaw: yaw)
        drawFace(c, r: r, yaw: yaw)
    }

    /// The angle of the face, 0 towards you. In profile it cheats towards you so both eyes show.
    private var faceYaw: Double {
        let raw = atan2(cos(heading), sin(heading)), a = abs(raw)
        let shown = a < .pi / 2 ? a * 0.6 : .pi * 0.3 + (a - .pi / 2) * 1.4
        return (raw < 0 ? -shown : shown) + gaze.dx * 0.5
    }

    private func drawHeadgear(_ context: GraphicsContext, body: Path, r: Double, yaw: Double) {
        var c = context
        switch headgear {
        case .none: return
        case .headband:
            c.clip(to: body)
            var band = Path()
            band.move(to: CGPoint(x: -r * 1.1, y: -r * 0.5))
            band.addQuadCurve(to: CGPoint(x: r * 1.1, y: -r * 0.5), control: CGPoint(x: 0, y: -r * 0.28))
            c.stroke(band, with: .color(Theme.chalk), lineWidth: r * 0.26)
            c.stroke(band, with: .color(Theme.failed), lineWidth: r * 0.08)
        case .cap:
            let brim = CGRect(x: sin(yaw) * r * 0.75 - r * 0.55, y: -r * 0.62, width: r * 1.1, height: r * 0.26)
            if cos(yaw) > -0.2 { c.fill(Path(ellipseIn: brim), with: .color(Theme.ink)) }
            c.clip(to: body)
            c.fill(Path(CGRect(x: -r, y: -r, width: 2 * r, height: r * 0.54)), with: .color(Color(hex: 0x2B2F63)))
            c.fill(Path(ellipseIn: CGRect(x: -r * 0.12, y: -r * 1.02, width: r * 0.24, height: r * 0.16)), with: .color(Theme.chalk))
        }
    }

    private func drawFace(_ c: GraphicsContext, r: Double, yaw: Double) {
        let ink = GraphicsContext.Shading.color(Theme.ink)
        let lineStyle = StrokeStyle(lineWidth: r * 0.13, lineCap: .round, lineJoin: .round)
        let eyeY = -r * 0.1 + gaze.dy * r * 0.18
        let blinking = (time * 0.31 + r * 0.01).truncatingRemainder(dividingBy: 1) < 0.035

        for offset in [-0.42, 0.42] {
            let depth = cos(yaw + offset)
            guard depth > 0.22 else { continue }
            let x = sin(yaw + offset) * r * 0.86, w = r * 0.24 * (0.45 + 0.55 * depth), h = r * 0.4
            var arc = Path()
            switch pose {
            case .cheering:
                arc.move(to: CGPoint(x: x - w, y: eyeY + h * 0.2))
                arc.addQuadCurve(to: CGPoint(x: x + w, y: eyeY + h * 0.2), control: CGPoint(x: x, y: eyeY - h * 0.75))
                c.stroke(arc, with: ink, style: lineStyle)
            case .asleep:
                arc.move(to: CGPoint(x: x - w, y: eyeY))
                arc.addQuadCurve(to: CGPoint(x: x + w, y: eyeY), control: CGPoint(x: x, y: eyeY + h * 0.6))
                c.stroke(arc, with: ink, style: lineStyle)
            case .tumbling(let age) where age < 2.2:
                for d in [-1.0, 1.0] {
                    arc.move(to: CGPoint(x: x - w * 0.8, y: eyeY - d * w * 0.8))
                    arc.addLine(to: CGPoint(x: x + w * 0.8, y: eyeY + d * w * 0.8))
                }
                c.stroke(arc, with: ink, style: lineStyle)
            default:
                let height = blinking ? h * 0.15 : pose == .worried ? h * 1.15 : h
                c.fill(Path(ellipseIn: CGRect(x: x - w / 2, y: eyeY - height / 2, width: w, height: height)), with: ink)
                if !blinking {
                    c.fill(Path(ellipseIn: CGRect(x: x - w * 0.3, y: eyeY - height * 0.36, width: w * 0.4, height: w * 0.4)),
                           with: .color(.white.opacity(0.9)))
                }
            }
        }

        let depth = cos(yaw)
        guard depth > 0.15 else { return }
        let x = sin(yaw) * r * 0.86, y = r * 0.32, w = r * 0.26 * depth
        var mouth = Path()
        switch pose {
        case .cheering:
            mouth.addArc(center: CGPoint(x: x, y: y - r * 0.04), radius: w, startAngle: .zero, endAngle: .degrees(180), clockwise: false)
            mouth.closeSubpath()
            c.fill(mouth, with: ink)
        case .running(_, let pace) where pace > 0.11:
            c.fill(Path(ellipseIn: CGRect(x: x - w * 0.45, y: y - w * 0.4, width: w * 0.9, height: w * 1.1)), with: ink)
        case .asleep:
            c.fill(Path(ellipseIn: CGRect(x: x - w * 0.3, y: y - w * 0.2, width: w * 0.6, height: w * 0.6)), with: ink)
        case .worried, .tumbling:
            mouth.move(to: CGPoint(x: x - w, y: y + r * 0.1))
            mouth.addQuadCurve(to: CGPoint(x: x + w, y: y + r * 0.1), control: CGPoint(x: x, y: y - r * 0.12))
            c.stroke(mouth, with: ink, style: lineStyle)
        default:
            mouth.move(to: CGPoint(x: x - w, y: y))
            mouth.addQuadCurve(to: CGPoint(x: x + w, y: y), control: CGPoint(x: x, y: y + r * 0.24))
            c.stroke(mouth, with: ink, style: lineStyle)
        }
    }

    private func drawStars(_ context: GraphicsContext, at ground: CGPoint, r: Double, age: Double) {
        for index in 0..<3 {
            let angle = age * 5 + Double(index) * 2 * .pi / 3
            let p = CGPoint(x: ground.x + cos(angle) * r * 1.25, y: ground.y - r * 2.3 + sin(angle) * r * 0.35)
            context.fill(Path.star(center: p, radius: r * 0.3), with: .color(Color(hex: 0xFFE066)))
        }
    }

    private func drawSnores(_ context: GraphicsContext, at ground: CGPoint, r: Double) {
        for index in 0..<3 {
            let t = (time / 3.4 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
            let p = CGPoint(x: ground.x + r * (0.9 + 1.2 * t) + sin(t * 7) * r * 0.2, y: ground.y - r * (1.7 + 2.2 * t))
            let z = Text("z").font(.system(size: r * (0.6 + 0.6 * t), weight: .bold, design: .rounded))
                .foregroundStyle(Theme.chalk.opacity(sin(t * .pi) * 0.9))
            context.draw(z, at: p)
        }
    }
}

extension Path {
    static func star(center: CGPoint, radius: Double) -> Path {
        Path { path in
            for index in 0..<10 {
                let angle = Double(index) * .pi / 5 - .pi / 2, r = index.isMultiple(of: 2) ? radius : radius * 0.45
                let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                index == 0 ? path.move(to: point) : path.addLine(to: point)
            }
            path.closeSubpath()
        }
    }
}

/// A runner's face, for its row.
struct RunnerFace: View {
    let style: Int
    var pose = RunnerFigure.Pose.ready

    var body: some View {
        Canvas { context, size in
            let r = size.height * 0.44
            RunnerFigure(color: Theme.runnerColor(style), headgear: Theme.headgear(style), pose: pose, heading: 0.9, time: 1, legs: false)
                .draw(in: context, at: CGPoint(x: size.width / 2, y: size.height / 2 + r), radius: r)
        }
        .accessibilityHidden(true)
    }
}
