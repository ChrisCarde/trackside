import RunnerCore
import SwiftUI

/// A job that is running, or that has just ended and is showing how it went.
struct JobRow: View {
    let row: RunnerStore.Row
    let style: Int
    let samples: [RunnerStore.Sample]
    let coreLimit: Double
    let usual: TimeInterval?
    let clock: SecondClock
    let compact: Bool
    let wide: Bool
    let isHighlighted: Bool
    let highlight: Namespace.ID

    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @State private var pointer = CGPoint.zero
    @State private var ripple: Ripple?

    private struct Ripple: Equatable { let id = UUID(); let center: CGPoint }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: compact ? 10 : 16) }
    private var result: FinishedJob? { row.landing?.result }

    var body: some View {
        Button {
            if !Motion.isReduced { ripple = Ripple(center: pointer) }
            openURL(row.job.url)
        } label: {
            HStack(spacing: compact ? 9 : 12) {
                RunnerFace(style: style, pose: facePose)
                    .frame(width: compact ? 21 : 32, height: compact ? 21 : 32)
                title
                Group {
                    if let landing = row.landing { landingStatus(landing) } else { live }
                }
                .transition(.blurReplace)
            }
            .padding(.horizontal, 12)
            .frame(height: compact ? NowLayout.compactRowHeight : NowLayout.rowHeight)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            if isHighlighted {
                // Lightened, or the glass turns dark: hard to see at night, and hard to read on by day.
                shape.fill(.white.opacity(colorScheme == .dark ? 0.1 : 0.35))
                    .glassEffect(.regular.tint(.white.opacity(colorScheme == .dark ? 0.1 : 0.65)), in: shape)
                    .matchedGeometryEffect(id: "highlight", in: highlight)
                    .transition(.opacity)
            }
        }
        .overlay {
            if let ripple { RippleView(center: ripple.center, color: Theme.runnerColor(style)).id(ripple.id).clipShape(shape) }
        }
        .onContinuousHover { if case .active(let point) = $0 { pointer = point } }
        .animation(Motion.spring, value: row.landing)
        .accessibilityHint("Opens the job in GitLab")
    }

    private var facePose: RunnerFigure.Pose {
        guard let result else { return .ready }
        return switch Race.Outcome(status: result.status) {
        case .passed: .cheering(0)
        case .failed: .worried
        case .other: .ready
        }
    }

    private var title: some View {
        let place = [row.job.projectPath.split(separator: "/").last.map(String.init), row.ref].compactMap(\.self).joined(separator: " · ")
        let layout = compact ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
        return layout {
            Text(row.name).font(compact ? .body : .title3).fontWeight(.semibold).layoutPriority(1)
                .contentTransition(.opacity)
            Text(place).font(.callout).foregroundStyle(.secondary).help(row.job.projectPath)
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Running

    @ViewBuilder private var live: some View {
        if let usage = samples.last?.usage {
            if wide {
                Sparkline(samples: samples, coreLimit: coreLimit, color: Theme.runnerColor(style))
                    .frame(width: compact ? 64 : 92, height: compact ? 18 : 30)
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(usage.cores, format: .number.precision(.fractionLength(1))) cores")
                    .help(compact ? "Memory: \(Int64(usage.memoryBytes).formatted(.byteCount(style: .memory)))" : "")
                if !compact {
                    Text(Int64(usage.memoryBytes), format: .byteCount(style: .memory))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout.monospacedDigit())
            .lineLimit(1)
            .frame(width: 76, alignment: .trailing)
        }
        if compact {
            if wide { timeLeft.frame(width: 124, alignment: .trailing) }
            elapsed
        } else {
            VStack(alignment: .trailing, spacing: 2) {
                elapsed
                timeLeft
            }
            .frame(width: 124, alignment: .trailing)
        }
    }

    private var elapsed: some View {
        ElapsedLabel(clock: clock, start: row.job.startedAt).frame(width: 56, alignment: .trailing)
    }

    @ViewBuilder private var timeLeft: some View {
        if let usual {
            TimeLeftLabel(clock: clock, start: row.job.startedAt, usual: usual)
        } else if compact {
            // Keeps the columns lined up.
            Color.clear.frame(height: 1)
        }
    }

    // MARK: Ended

    @ViewBuilder private func landingStatus(_ landing: RunnerStore.Landing) -> some View {
        if let result {
            let outcome = Outcome(result.status)
            HStack(spacing: 6) {
                Image(systemName: outcome.symbol)
                    .font(compact ? .body : .title3)
                    .foregroundStyle(outcome.color)
                    .transition(.symbolEffect(.drawOn))
                Text("\(outcome.label) in \(Duration.seconds(result.duration).formatted(.time(pattern: result.duration >= 3600 ? .hourMinuteSecond : .minuteSecond)))")
                    .fontWeight(.medium)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: 8) {
                Text("Getting the result…").foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
            }
            .font(.callout)
        }
    }
}

private struct ElapsedLabel: View {
    let clock: SecondClock
    let start: Date

    var body: some View {
        let seconds = max(0, clock.now.timeIntervalSince(start)).rounded(.down)
        Text(Duration.seconds(seconds), format: .time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
            .font(.callout.monospacedDigit())
    }
}

private struct TimeLeftLabel: View {
    let clock: SecondClock
    let start: Date
    let usual: TimeInterval

    var body: some View {
        // No rolling digits in the rows: animating them costs more than the whole track.
        Text(TimeLeft.phrase(elapsed: clock.now.timeIntervalSince(start), usual: usual))
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .help("Usually takes \(Duration.seconds(usual).formatted(.time(pattern: .minuteSecond)))")
    }
}

/// How a finished job is shown, here and in History.
struct Outcome {
    let symbol: String, color: Color, label: String

    init(_ status: String?) {
        (symbol, color, label) = switch status {
        case "success": ("checkmark.circle.fill", Theme.passed, "Passed")
        case "failed": ("xmark.circle.fill", Theme.failed, "Failed")
        case "canceled": ("slash.circle.fill", .secondary, "Canceled")
        default: ("questionmark.circle", .secondary, "Result unknown")
        }
    }
}

/// CPU over the last minute or two, scaled to what the job is allowed to use.
private struct Sparkline: View {
    let samples: [RunnerStore.Sample]
    let coreLimit: Double
    let color: Color
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let peak = samples.map(\.usage.cores).max() ?? 0
        Canvas { context, size in
            let top = max(coreLimit, peak, 0.1), inset = 3.0
            // New samples come in at the right. Short jobs get fewer, wider steps, so there is something to see.
            let step = (size.width - 2 * inset) / Double(max(samples.count, 12) - 1)
            let points = samples.enumerated().map { index, sample in
                CGPoint(x: size.width - inset - Double(samples.count - 1 - index) * step,
                        y: size.height - inset - sample.usage.cores / top * (size.height - 2 * inset))
            }
            guard let first = points.first, let last = points.last else { return }
            let ink = colorScheme == .dark ? color : color.mix(with: Theme.ink, by: 0.3)

            var line = Path()
            line.move(to: first)
            for (a, b) in zip(points, points.dropFirst()) {
                let middle = (a.x + b.x) / 2
                line.addCurve(to: b, control1: CGPoint(x: middle, y: a.y), control2: CGPoint(x: middle, y: b.y))
            }
            var area = line
            area.addLine(to: CGPoint(x: last.x, y: size.height))
            area.addLine(to: CGPoint(x: first.x, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(
                Gradient(colors: [ink.opacity(0.4), ink.opacity(0.02)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            context.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(ink))
        }
        .help("CPU, out of \(coreLimit.formatted()) cores. Peak \(peak.formatted(.number.precision(.fractionLength(1)))).")
        .accessibilityHidden(true)
    }
}

/// Light spreading from where you clicked.
private struct RippleView: View {
    let center: CGPoint
    let color: Color
    @State private var spread = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size.width * 2.2
            Circle()
                .fill(RadialGradient(stops: [.init(color: color.opacity(0.12), location: 0), .init(color: color.opacity(0.5), location: 0.7),
                                             .init(color: color.opacity(0), location: 1)],
                                     center: .center, startRadius: 0, endRadius: size / 2))
                .frame(width: size, height: size)
                .scaleEffect(spread ? 1 : 0.02)
                .opacity(spread ? 0 : 0.9)
                .position(center)
        }
        .allowsHitTesting(false)
        .onAppear { withAnimation(.easeOut(duration: 0.75)) { spread = true } }
    }
}
