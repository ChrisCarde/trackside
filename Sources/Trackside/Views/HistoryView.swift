import RunnerCore
import SwiftUI

/// Finished jobs, out of the way until you ask for them.
struct HistoryButton: View {
    let store: RunnerStore
    @State private var isOpen = false

    var body: some View {
        let unseen = store.unseenFailures
        Button { isOpen.toggle() } label: {
            Label("History", systemImage: "clock.arrow.circlepath")
                .symbolEffect(.bounce, options: .speed(1.3), value: Motion.isReduced ? 0 : store.landedCount)
        }
        .badge(unseen)
        .keyboardShortcut("y")
        .help(unseen == 0 ? "Finished jobs" : "Finished jobs, \(unseen) failed since you last looked")
        .accessibilityValue(unseen == 0 ? "" : "\(unseen) failed since you last looked")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            HistoryView(jobs: Array(store.history.recent))
        }
        .onChange(of: isOpen) { store.markHistorySeen() }
        // Failures that arrive while it is open have been seen too.
        .onChange(of: unseen) { if isOpen { store.markHistorySeen() } }
    }
}

private struct HistoryView: View {
    let jobs: [FinishedJob]

    var body: some View {
        if jobs.isEmpty {
            ContentUnavailableView("No finished jobs yet", systemImage: "clock.arrow.circlepath",
                                   description: Text("Jobs appear here once they're done on this Mac."))
                .frame(width: 380, height: 220)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) { ForEach(jobs) { FinishedJobRow(job: $0) } }
                    .padding(8)
            }
            .frame(width: 430, height: min(Double(jobs.count) * 50 + 16, 480))
        }
    }
}

private struct FinishedJobRow: View {
    let job: FinishedJob
    @Environment(\.openURL) private var openURL
    @State private var isHovered = false

    var body: some View {
        let outcome = Outcome(job.status)
        Button { openURL(job.url) } label: {
            HStack(spacing: 10) {
                Image(systemName: outcome.symbol)
                    .font(.title3)
                    .foregroundStyle(outcome.color)
                    .accessibilityLabel(outcome.label)
                    .help(outcome.label)
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.name).fontWeight(.medium)
                    Text([job.projectPath.split(separator: "/").last.map(String.init), job.ref].compactMap(\.self).joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary).help(job.projectPath)
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Duration.seconds(job.duration), format: .time(pattern: job.duration >= 3600 ? .hourMinuteSecond : .minuteSecond))
                    Text(job.finishedAt, format: .relative(presentation: .named)).foregroundStyle(.secondary)
                }
                .font(.callout.monospacedDigit())
                .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(height: 50)
            .background(.primary.opacity(isHovered ? 0.08 : 0), in: .rect(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .accessibilityHint("Opens the job in GitLab")
    }
}
