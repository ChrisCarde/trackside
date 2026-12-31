import RunnerCore
import SwiftUI

extension TrackGeometry {
    static let laneCount = 3

    /// Room for the title bar above, and a little air elsewhere.
    private static let margins = (side: 18.0, top: 46.0, bottom: 16.0)
    /// Taller than this for its width, and the track looks like a circle.
    private static let roundest = 0.66

    /// The height a track can put to use at this width.
    static func naturalHeight(width: Double) -> Double {
        (width - 2 * margins.side) * roundest + margins.top + margins.bottom
    }

    /// The largest track that fits.
    init(fitting size: CGSize) {
        let m = Self.margins
        let area = CGRect(x: m.side, y: m.top, width: max(size.width - 2 * m.side, 100), height: max(size.height - m.top - m.bottom, 80))
        let height = min(area.height, area.width * Self.roundest)
        self.init(
            bounds: CGRect(x: area.minX, y: area.midY - height / 2, width: area.width, height: height),
            lanes: Self.laneCount, laneWidth: min(max(height * 0.062, 12), 20))
    }

    func stadium(_ inset: Double) -> Path {
        let rect = edge(inset)
        return Path(roundedRect: rect, cornerRadius: rect.height / 2, style: .circular)
    }

    /// Where a runner's feet are across the track, at `lane`, on the home straight.
    func homeStraightY(lane: Double) -> Double { bounds.midY + radius(lane: lane) }
}

/// The parts that stand still. Drawn once per size and colour scheme, not per frame.
struct Stadium: View, Equatable {
    let track: TrackGeometry
    let theme: Theme

    var body: some View {
        Canvas { context, size in
            if theme.isNight { drawStars(context, size: size) }

            let outer = track.stadium(0), infield = track.stadium(Double(track.lanes)), b = track.bounds
            var raised = context
            raised.addFilter(.shadow(color: .black.opacity(theme.isNight ? 0.5 : 0.22), radius: 16, y: 8))
            raised.fill(outer, with: .linearGradient(
                theme.track, startPoint: CGPoint(x: b.midX, y: b.minY), endPoint: CGPoint(x: b.midX, y: b.maxY)))
            context.stroke(track.stadium(0.06), with: .color(theme.lines), lineWidth: 1.5)

            context.fill(infield, with: .linearGradient(
                theme.infield, startPoint: CGPoint(x: b.midX, y: b.minY), endPoint: CGPoint(x: b.midX, y: b.maxY)))
            var grass = context
            grass.clip(to: infield)
            let stripe = b.width / 14
            for index in stride(from: 0, to: 14, by: 2) {
                grass.fill(Path(CGRect(x: b.minX + Double(index) * stripe, y: b.minY, width: stripe, height: b.height)),
                           with: .color(theme.mowing))
            }
            context.stroke(infield, with: .color(theme.lines), lineWidth: 1.5)
            for lane in 1..<track.lanes {
                context.stroke(track.stadium(Double(lane)), with: .color(theme.lines.opacity(0.7)), lineWidth: 1)
            }
            drawFinish(context)
        }
        // Room for the shadow below the track, so it doesn't end in a line above the rows.
        .padding(.bottom, -60)
        .accessibilityHidden(true)
    }

    private func drawFinish(_ context: GraphicsContext) {
        let cell = track.laneWidth / 3, rows = track.lanes * 3
        let top = track.bounds.maxY - Double(track.lanes) * track.laneWidth
        for row in 0..<rows {
            for column in 0..<2 {
                let square = CGRect(x: track.finishX + Double(column - 1) * cell, y: top + Double(row) * cell, width: cell, height: cell)
                context.fill(Path(square), with: .color((row + column).isMultiple(of: 2) ? Theme.chalk : Theme.ink))
            }
        }
    }

    private func drawStars(_ context: GraphicsContext, size: CGSize) {
        for index in 1...46 {
            // The golden ratio again: scattered, but the same every time.
            let x = (Double(index) * 0.618).truncatingRemainder(dividingBy: 1), y = (Double(index) * 0.7549).truncatingRemainder(dividingBy: 1)
            let r = index.isMultiple(of: 7) ? 1.3 : 0.7
            context.fill(Path(ellipseIn: CGRect(x: x * size.width, y: y * size.height, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity(0.18 + 0.4 * x * y)))
        }
    }
}

/// Darkness, floodlights, the moon and the warning light. SwiftUI fades these without redrawing them.
struct Lighting: View {
    let track: TrackGeometry
    let theme: Theme
    let scene: TrackScene

    var body: some View {
        let b = track.bounds
        // Just off the track, where the curves begin.
        let left = b.minX + b.height * 0.3, right = b.maxX - b.height * 0.3
        let lamps = [CGPoint(x: left, y: b.minY - 7), CGPoint(x: right, y: b.minY - 7),
                     CGPoint(x: left, y: b.maxY + 7), CGPoint(x: right, y: b.maxY + 7)]
        ZStack {
            // Reaches behind the rows too.
            theme.dusk.opacity((1 - scene.lights) * (theme.isNight ? 0.72 : 0.5))
                .padding(.bottom, -2000)
                .animation(.easeInOut(duration: 0.9), value: scene.lights)

            ForEach(0..<4, id: \.self) { index in
                let lamp = lamps[index]
                ZStack {
                    // The beam lands on the track; the night around it stays dark.
                    glow(radius: b.height * 0.75, strength: theme.isNight ? 0.34 : 0.14)
                        .position(lamp)
                        .mask { track.stadium(0) }
                    glow(radius: 30, strength: theme.isNight ? 0.55 : 0.25).position(lamp)
                    Circle().fill(.white).frame(width: 7, height: 7).shadow(color: theme.floodlight, radius: 6).position(lamp)
                }
                .opacity(scene.lights)
                .animation(Motion.isReduced ? .easeOut(duration: 0.3) : .bouncy(duration: 0.4, extraBounce: 0.3).delay(Double(index) * 0.22),
                           value: scene.lights)
                Circle().fill(theme.isNight ? Theme.chalk.opacity(0.35) : Theme.ink.opacity(0.35)).frame(width: 7, height: 7).position(lamp)
            }

            Image(systemName: "moon.fill")
                .font(.system(size: 28))
                .foregroundStyle(Color(hex: 0xFFF1CF))
                .shadow(color: Color(hex: 0xFFF1CF).opacity(0.7), radius: 18)
                .position(x: b.minX + b.width * 0.36, y: scene.moon ? 24 : -50)
                .animation(Motion.isReduced ? nil : .spring(duration: 1.4, bounce: 0.2), value: scene.moon)

            if scene.caution {
                CautionLight(track: track).transition(.opacity.animation(.easeInOut(duration: 0.6)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func glow(radius: Double, strength: Double) -> some View {
        RadialGradient(colors: [theme.floodlight.opacity(strength), theme.floodlight.opacity(strength * 0.3), theme.floodlight.opacity(0)],
                       center: .center, startRadius: 0, endRadius: radius)
            .frame(width: radius * 2, height: radius * 2)
            .blendMode(.plusLighter)
    }
}

/// A slow amber pulse around the track.
private struct CautionLight: View {
    let track: TrackGeometry
    @State private var bright = false

    var body: some View {
        track.stadium(0).stroke(Theme.amber, lineWidth: 5)
            .shadow(color: Theme.amber, radius: 16)
            .opacity(bright ? 0.95 : 0.35)
            .onAppear {
                guard !Motion.isReduced else { bright = true; return }
                withAnimation(.easeInOut(duration: 1.3).repeatForever()) { bright = true }
            }
    }
}
