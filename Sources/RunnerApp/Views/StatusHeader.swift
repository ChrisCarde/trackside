import RunnerCore
import SwiftUI

struct StatusHeader: View {
    let store: RunnerStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: symbol.name)
                    .font(.title2)
                    .foregroundStyle(symbol.color)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.status.sentence).font(.title3.weight(.semibold))
                    if case .waitingForDocker(let slow) = store.status {
                        Text(slow ? "Open Docker Desktop to check on it. Runner starts taking jobs once Docker is ready."
                                  : "Starting Docker Desktop. Runner starts taking jobs once Docker is ready.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if case .sleeping(let jobs) = store.status {
                        Text(jobs > 0 ? "The Mac sleeps once they're done, and the runner starts again when you're back."
                                      : "The runner starts again when you're back.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if let hint {
                        Text(hint).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if store.isFinishing {
                    ForEach(StatusAction.available(for: store.status).filter { $0 != .turnOff }) { action in
                        Button(action.title) { action.perform(on: store) }
                            .accessibilityLabel(action.title)
                    }
                }
                Toggle("Runner", isOn: Binding(get: { store.status.isOn }, set: { store.setOn($0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(StatusAction.available(for: store.status).isEmpty)
                    .help(store.status.isOn ? "Finish current jobs, then turn off" : "Turn on")
            }
            if let error = store.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout)
            }
            if !store.runners.isEmpty {
                HStack(spacing: 18) {
                    ForEach(store.runners) { runner in
                        HStack(spacing: 5) {
                            Text(runner.label).fontWeight(.medium)
                            Text(state(of: runner)).foregroundStyle(.secondary)
                        }
                        .help(runner.name)
                    }
                }
                .font(.callout)
                .padding(.leading, 38)
            }
        }
        .padding(16)
    }

    private func state(of runner: RunnerConfig.Runner) -> String {
        if case .off = store.status { return "off" }
        if store.runnerInfo[runner.id]?.paused == true { return "paused in GitLab" }
        if runner.isDocker && !store.dockerAvailable { return "waiting for Docker" }
        if case .waitingForDocker = store.status { return "waiting for Docker" }
        if case .sleeping = store.status { return "not taking jobs" }
        switch store.status {
        case .idle, .running, .problem: return "ready"
        default: return "not taking jobs"
        }
    }

    /// Battery, network, and on battery with jobs running: what a closed lid would do.
    private var hint: String? {
        var parts = [store.conditions.hint].compactMap(\.self)
        if store.amphetamineUse != nil {
            parts.append("Amphetamine keeps the Mac awake until the jobs finish, even with the lid closed")
        } else if store.conditions.batteryPercent != nil, !store.jobs.isEmpty {
            parts.append("Closing the lid will pause \(store.jobs.count == 1 ? "the job" : "the jobs")")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var symbol: (name: String, color: Color) {
        switch store.status {
        case .idle: ("checkmark.circle.fill", .green)
        case .running: ("play.circle.fill", .green)
        case .problem, .waitingForDocker(true): ("exclamationmark.triangle.fill", .orange)
        case .off: ("pause.circle.fill", .secondary)
        default: ("hourglass", .secondary)
        }
    }
}
