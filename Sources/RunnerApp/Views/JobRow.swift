import Charts
import RunnerCore
import SwiftUI

struct RunningJobRow: View {
    let job: RunningJob
    let info: GitLabClient.Job?
    let samples: [RunnerStore.Sample]
    let coreLimit: Double

    var body: some View {
        JobLink(url: job.url) {
            JobTitle(name: info?.name ?? "Job \(job.id)", projectPath: job.projectPath, ref: info?.ref ?? job.ref)
            if let usage = samples.last?.usage {
                Sparkline(samples: samples, coreLimit: coreLimit)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(usage.cores, format: .number.precision(.fractionLength(1))) cores")
                    Text(Int64(usage.memoryBytes), format: .byteCount(style: .memory)).foregroundStyle(.secondary)
                }
                .font(.callout.monospacedDigit())
                .frame(width: 76, alignment: .trailing)
            }
            Text(timerInterval: job.startedAt...Date.distantFuture, countsDown: false)
                .font(.callout.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(width: 58, alignment: .trailing)
        }
    }
}

struct FinishedJobRow: View {
    let job: FinishedJob

    var body: some View {
        JobLink(url: job.url) {
            Image(systemName: outcome.symbol)
                .foregroundStyle(outcome.color)
                .accessibilityLabel(outcome.label)
                .help(outcome.label)
            JobTitle(name: job.name, projectPath: job.projectPath, ref: job.ref)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Duration.seconds(job.duration), format: .time(pattern: job.duration >= 3600 ? .hourMinuteSecond : .minuteSecond))
                Text(job.finishedAt, format: .relative(presentation: .named)).foregroundStyle(.secondary)
            }
            .font(.callout.monospacedDigit())
            .fixedSize()
        }
    }

    private var outcome: (symbol: String, color: Color, label: String) {
        switch job.status {
        case "success": ("checkmark.circle.fill", .green, "Passed")
        case "failed": ("xmark.circle.fill", .red, "Failed")
        case "canceled": ("slash.circle.fill", .secondary, "Canceled")
        default: ("questionmark.circle", .secondary, "Result unknown")
        }
    }
}

private struct JobTitle: View {
    let name: String
    let projectPath: String
    let ref: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).fontWeight(.medium)
            Text([projectPath.split(separator: "/").last.map(String.init), ref].compactMap(\.self).joined(separator: " · "))
                .font(.callout)
                .foregroundStyle(.secondary)
                .help(projectPath)
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct JobLink<Content: View>: View {
    let url: URL
    @ViewBuilder let content: Content
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(url) } label: {
            HStack(spacing: 10) { content }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the job in GitLab")
    }
}

/// CPU over the last minute or two, scaled to what the job is allowed to use.
private struct Sparkline: View {
    let samples: [RunnerStore.Sample]
    let coreLimit: Double

    var body: some View {
        Chart(samples) { sample in
            AreaMark(x: .value("Sample", sample.id), y: .value("Cores", sample.usage.cores))
                .foregroundStyle(Color.accentColor.opacity(0.15))
            LineMark(x: .value("Sample", sample.id), y: .value("Cores", sample.usage.cores))
                .foregroundStyle(Color.accentColor)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...max(coreLimit, samples.map(\.usage.cores).max() ?? 0))
        .frame(width: 90, height: 28)
        .help("CPU, out of \(coreLimit.formatted()) cores. Peak \((samples.map(\.usage.cores).max() ?? 0).formatted(.number.precision(.fractionLength(1)))).")
        .accessibilityHidden(true)
    }
}
