import RunnerCore
import SwiftUI

/// The status and the on/off switch, on glass in the middle of the track.
struct Scoreboard: View {
    let store: RunnerStore
    let infield: CGRect
    @Namespace private var glass

    var body: some View {
        // The infield is round at the ends; keep the corners of the board on the grass.
        let width = min(infield.width - infield.height * 0.42, 460)
        GlassEffectContainer(spacing: 16) {
            VStack(spacing: 10) {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(store.status.sentence)
                            .font(.system(size: infield.height > 190 ? 24 : infield.height > 150 ? 20 : 17, weight: .bold).width(.expanded))
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                            .contentTransition(.numericText())
                        details
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Toggle("GitLab Runner", isOn: Binding(get: { store.status.isOn }, set: { store.setOn($0) }))
                        .toggleStyle(.switch)
                        .controlSize(.large)
                        .tint(Theme.amber)
                        .labelsHidden()
                        .disabled(StatusAction.available(for: store.status).isEmpty)
                        .help(store.status.isOn ? "Finish current jobs, then turn off" : "Turn on")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .glassEffect(.regular, in: .rect(cornerRadius: 24))
                .glassEffectID("board", in: glass)

                if store.isFinishing {
                    HStack(spacing: 10) {
                        ForEach(StatusAction.available(for: store.status).filter { $0 != .turnOff }) { action in
                            Button(action.title) { action.perform(on: store) }
                                .buttonStyle(.glass)
                                .controlSize(.large)
                                .glassEffectID(action, in: glass)
                        }
                    }
                }
            }
        }
        .frame(width: max(width, 220))
        .animation(Motion.spring, value: store.status)
        .animation(Motion.spring, value: store.errorMessage)
    }

    @ViewBuilder private var details: some View {
        Group {
            if case .waitingForDocker(let slow) = store.status {
                Text(slow ? "Open Docker Desktop to check on it. GitLab Runner starts taking jobs once Docker is ready."
                          : "Starting Docker Desktop. GitLab Runner starts taking jobs once Docker is ready.")
            } else if case .sleeping(let jobs) = store.status {
                Text(jobs > 0 ? "The Mac sleeps once they're done, and the runner starts again when you're back."
                              : "The runner starts again when you're back.")
            } else if !store.isFinishing && store.status != .stoppingNow {
                HStack(spacing: 14) {
                    ForEach(runnerStates, id: \.names) { group in
                        Text(line(for: group))
                    }
                }
            }
            if let hint { Text(hint) }
            if let error = store.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.primary)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Runners in the same state share an entry: "Docker, macOS shell  ready".
    private var runnerStates: [(names: String, state: String)] {
        var states: [String] = []
        for runner in store.runners where !states.contains(state(of: runner)) { states.append(state(of: runner)) }
        return states.map { state in
            (store.runners.filter { self.state(of: $0) == state }.map(\.label).joined(separator: ", "), state)
        }
    }

    private func line(for group: (names: String, state: String)) -> AttributedString {
        var names = AttributedString(group.names)
        names.font = .callout.weight(.semibold)
        names.foregroundColor = .primary
        return names + AttributedString("  \(group.state)")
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
        if let use = store.amphetamineUse {
            parts.append(use == .ownSession ? "Amphetamine keeps the Mac awake until the jobs finish, even with the lid closed"
                                            : "Your Amphetamine session keeps the Mac awake, even with the lid closed")
        } else if store.conditions.batteryPercent != nil, !store.jobs.isEmpty {
            parts.append("Closing the lid will pause \(store.jobs.count == 1 ? "the job" : "the jobs")")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
