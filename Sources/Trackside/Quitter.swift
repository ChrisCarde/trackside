import AppKit
import RunnerCore
import SwiftUI

/// Quitting turns GitLab Runner off first, and asks before that costs a job.
@MainActor
final class Quitter {
    private let store: RunnerStore
    /// GitLab Runner is off, or you decided to quit regardless.
    private var isReady = false
    /// macOS is waiting to hear whether the app may quit. The app's windows don't take clicks meanwhile.
    private var isReplyPending = false
    private var progress: Task<Void, Never>?

    init(store: RunnerStore) { self.store = store }

    func shouldTerminate() -> NSApplication.TerminateReply {
        if isReady { return .terminateNow }
        if isReplyPending { return .terminateLater }
        // It stays on; only what Trackside is in the middle of needs undoing.
        if store.runnerOutlivesApp, !store.isQuitting {
            isReplyPending = true
            Task {
                await store.letGo()
                await quit()
            }
            return .terminateLater
        }
        // No jobs: it takes a second, and logging out can go straight on.
        if store.jobs.isEmpty { return replyLater() }

        // Already waiting, so asking to quit again means now.
        if store.isQuitting { return confirmAbort() ? abort() : .terminateCancel }

        let count = store.jobs.count
        let alert = NSAlert()
        alert.icon = Self.face(.tapping)
        alert.messageText = count == 1 ? "1 job is still running" : "\(count) jobs are still running"
        alert.informativeText = "GitLab Runner turns off when you quit. It can finish \(count == 1 ? "the job" : "the jobs") first, without taking new ones."
        alert.addButton(withTitle: count == 1 ? "Finish Job, Then Quit" : "Finish Jobs, Then Quit")
        alert.addButton(withTitle: "Quit Now…")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1B}"
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            store.startQuitting()
            follow()
            return .terminateCancel
        case .alertSecondButtonReturn:
            return confirmAbort() ? abort() : .terminateCancel
        default:
            return .terminateCancel
        }
    }

    private func confirmAbort() -> Bool {
        // They may have finished while the first question was open.
        let count = store.jobs.count
        guard count > 0 else { return true }
        let alert = NSAlert()
        alert.icon = Self.face(.worried)
        alert.messageText = "Are you sure?"
        alert.informativeText = "\(count == 1 ? "1 running job" : "\(count) running jobs") will be aborted and fail in GitLab."
        alert.addButton(withTitle: "Go Back").keyEquivalent = "\r"
        let abort = alert.addButton(withTitle: count == 1 ? "Abort Job and Quit" : "Abort Jobs and Quit")
        abort.hasDestructiveAction = true
        abort.keyEquivalent = ""
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func abort() -> NSApplication.TerminateReply {
        store.startQuitting(aborting: true)
        return replyLater()
    }

    private func replyLater() -> NSApplication.TerminateReply {
        isReplyPending = true
        if !store.isQuitting { store.startQuitting() }
        follow()
        return .terminateLater
    }

    private func reply(_ quit: Bool) {
        guard isReplyPending else { return }
        isReplyPending = false
        NSApp.reply(toApplicationShouldTerminate: quit)
    }

    /// Sees the runner off, then quits.
    private func follow() {
        guard progress == nil else { return }
        progress = Task {
            defer { progress = nil }
            while store.isQuitting {
                switch await store.continueQuitting() {
                case .off: return await quit()
                case .failed(let reason):
                    if quitAnyway(reason) { return await quit() }
                    store.stopQuitting()
                case .working:
                    // A job slipped in after all: wait for it with a window that works.
                    if !store.jobs.isEmpty, !store.isAborting { reply(false) }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            reply(false)
        }
    }

    private func quit() async {
        await store.releaseAmphetamine()
        isReady = true
        if isReplyPending { reply(true) } else { NSApp.terminate(nil) }
    }

    private func quitAnyway(_ reason: String) -> Bool {
        let alert = NSAlert()
        alert.icon = Self.face(.worried)
        alert.messageText = "GitLab Runner is still on"
        alert.informativeText = "\(reason) If you quit anyway, it may keep taking jobs."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static func face(_ pose: RunnerFigure.Pose) -> NSImage? {
        let picture = Canvas { context, size in
            RunnerFigure(color: Theme.runnerColor(0), pose: pose, heading: 0.9, time: 1)
                .draw(in: context, at: CGPoint(x: size.width / 2, y: size.height * 0.9), radius: size.width * 0.3)
        }
        let renderer = ImageRenderer(content: picture.frame(width: 64, height: 64))
        renderer.scale = 4
        return renderer.nsImage
    }
}
