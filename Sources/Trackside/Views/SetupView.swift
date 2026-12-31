import AppKit
import RunnerCore
import SwiftUI

/// What is still missing before GitLab Runner can do jobs, and who keeps it going.
struct SetupView: View {
    let store: RunnerStore
    @State private var policy = RunPolicy.whileOpen
    @State private var isInstalling = false
    @State private var problem: String?
    @Environment(\.colorScheme) private var colorScheme

    private var setup: Setup { store.setup }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if !setup.isComplete {
                VStack(spacing: 0) {
                    runnerRow
                    Divider()
                    connectionRow
                    Divider()
                    jobListRow
                    Divider()
                    glabRow
                }
                .modifier(Card())
            }
            if store.asksPolicy { policyQuestion.modifier(Card()) }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.failed)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if store.recommendsAmphetamine { AmphetamineTip() }
            buttons
        }
        .padding(24)
        .frame(width: 520)
        .background(Theme(colorScheme).surround)
        .background { QuitsWithSheetOpen() }
        // These are Trackside's own links, not a job's.
        .environment(\.openURL, OpenURLAction { _ in .systemAction })
        .animation(Motion.snappy, value: setup)
        .animation(Motion.snappy, value: problem)
        .task {
            while !Task.isCancelled {
                await store.lookUpGLab()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            RunnerFace(style: 0).frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(setup.isComplete ? "Ready to run" : "On your marks").font(.system(size: 22, weight: .bold).width(.expanded))
                Text(setup.isComplete ? "GitLab Runner is set up on this Mac."
                     : setup.canRun ? "GitLab Runner works. One more thing helps." : "Trackside needs a few things to get going.")
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: The list

    private var runnerRow: some View {
        Row(isDone: setup.hasRunner, title: "GitLab Runner",
            note: setup.hasRunner ? "Installed." : isInstalling ? "Installing with Homebrew. This can take a few minutes."
                : setup.hasHomebrew ? "Does the jobs. Homebrew installs it and keeps it up to date."
                : "Does the jobs. Trackside can install it once you have Homebrew.") {
            if isInstalling {
                ProgressView().controlSize(.small)
            } else if setup.hasHomebrew {
                Button("Install") { install() }
            } else {
                Link("Get Homebrew", destination: URL(string: "https://brew.sh")!)
            }
        }
    }

    private var connectionRow: some View {
        Row(isDone: setup.isConnected, title: "Your GitLab server",
            note: setup.isConnected ? "Connected to \(servers)."
                : "In GitLab, create a runner under Settings > CI/CD > Runners. It gives you a command to run in Terminal.") {
            Link("Show Me How", destination: URL(string: "https://docs.gitlab.com/runner/register/")!)
        }
        .disabled(!setup.hasRunner)
    }

    private var jobListRow: some View {
        Row(isDone: setup.hasJobList, title: "Local job list",
            note: setup.hasJobList ? "On." : "Tells Trackside which jobs are running. Any program on this Mac can read it.") {
            Button("Turn On") {
                problem = nil
                Task { do { try await store.turnOnJobList() } catch { problem = error.localizedDescription } }
            }
        }
        .disabled(!setup.canRun)
    }

    private var glabRow: some View {
        Row(isDone: setup.glab == .ready, title: "GitLab's command-line tool",
            note: setup.glab == .ready ? "Signed in."
                : setup.glab == .signedOut ? "Optional, for job names and results. Sign in with this command in Terminal."
                : "Optional, for job names and results. Install it with this command in Terminal.") {
            let command = setup.glab == .signedOut ? "glab auth login" + (host.map { " --hostname \($0)" } ?? "") : "brew install glab"
            CopyButton(text: command)
        }
        .opacity(setup.glab == nil ? 0.5 : 1)
    }

    private var host: String? { store.runners.lazy.compactMap(\.host).first }
    private var servers: String { Set(store.runners.compactMap(\.host)).sorted().formatted(.list(type: .and)) }

    private func install() {
        (isInstalling, problem) = (true, nil)
        Task {
            do { try await store.installRunner() } catch { problem = error.localizedDescription }
            isInstalling = false
        }
    }

    // MARK: Always on?

    private var policyQuestion: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("GitLab Runner starts by itself when you log in. How should it run from now on?")
                .fontWeight(.semibold)
                .fixedSize(horizontal: false, vertical: true)
            Picker("How should GitLab Runner run?", selection: $policy) {
                choice("Only while Trackside is open", "Quitting Trackside turns it off, once its jobs are done.").tag(RunPolicy.whileOpen)
                choice("Keep it always on", "It carries on without Trackside, as it does now.").tag(RunPolicy.always)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            Text("You can change this in Settings.").font(.callout).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choice(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
            Text(note).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }

    private var buttons: some View {
        HStack {
            Spacer()
            if store.asksPolicy || !setup.canRun {
                Button(store.asksPolicy ? "Decide Later" : "Later") { store.showsSetup = false }.keyboardShortcut(.cancelAction)
            }
            if store.asksPolicy || setup.canRun {
                Button("Done") {
                    if store.asksPolicy { store.choose(policy) }
                    store.showsSetup = false
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .tint(Theme.amber)
            }
        }
        .controlSize(.large)
    }
}

/// macOS refuses to quit, and so to log out, while a sheet is open. This one only asks something that can wait.
private struct QuitsWithSheetOpen: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.preventsApplicationTerminationWhenModal = false
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}

private struct Row<Action: View>: View {
    let isDone: Bool
    let title: String
    let note: String
    @ViewBuilder let action: Action
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(isDone ? AnyShapeStyle(Theme.passed) : AnyShapeStyle(.tertiary))
                .contentTransition(.symbolEffect(.replace))
                .accessibilityLabel(isDone ? "Done" : "Missing")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isDone { action }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .opacity(isEnabled || isDone ? 1 : 0.5)
    }
}

/// Shows a command and copies it.
private struct CopyButton: View {
    let text: String
    @State private var isCopied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            isCopied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                isCopied = false
            }
        } label: {
            Label {
                Text(text).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
            } icon: {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace))
            }
        }
        .frame(maxWidth: 210)
        .help("Copy")
        .accessibilityLabel("Copy \(text)")
    }
}

private struct Card: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background(.white.opacity(colorScheme == .dark ? 0.07 : 0.6), in: .rect(cornerRadius: 16))
    }
}

/// Everything works without Amphetamine, except a closed lid on battery.
struct AmphetamineTip: View {
    static let page = URL(string: "https://apps.apple.com/app/amphetamine/id937984704")!

    var body: some View {
        Text("For unattended builds on the go with the lid closed, I recommend [Amphetamine](\(Self.page.absoluteString)), free on the Mac App Store. I'm not affiliated with it, I just like the app.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
