import RunnerCore
import SwiftUI

struct JobsWindow: View {
    let store: RunnerStore

    var body: some View {
        VStack(spacing: 0) {
            StatusHeader(store: store)
            Divider()
            List {
                Section("Now") {
                    if store.jobs.isEmpty {
                        Text(emptyMessage).foregroundStyle(.secondary).padding(.vertical, 6)
                    }
                    ForEach(store.jobs) { job in
                        RunningJobRow(
                            job: job, info: store.details[job.id], samples: store.samples[job.id] ?? [],
                            coreLimit: store.coreLimit(for: job))
                    }
                }
                if !store.history.jobs.isEmpty {
                    Section("Recent") {
                        ForEach(store.history.jobs) { FinishedJobRow(job: $0) }
                    }
                }
            }
            .listStyle(.inset)
        }
        .frame(minWidth: 460, minHeight: 300)
        .onAppear { store.windowOpen = true }
        .onDisappear { store.windowOpen = false }
    }

    private var emptyMessage: String {
        switch store.status {
        case .off: "The runner is off. GitLab won't send jobs to this Mac."
        case .checking: "Checking…"
        default: "No jobs right now."
        }
    }
}
