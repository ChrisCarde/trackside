import AppKit
import RunnerCore
import SwiftUI

/// What is happening now: the track, and a row for each running job.
struct JobsWindow: View {
    static let id = "now"
    let store: RunnerStore

    @State private var isVisible = true
    @State private var hoveredJob: Int?
    @State private var clock = SecondClock()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        GeometryReader { proxy in
            let rows = store.rows
            let layout = NowLayout(jobs: rows.count, height: proxy.size.height)
            // In a tall window the rows stay right below the track; any space left over goes underneath.
            let trackHeight = rows.isEmpty ? proxy.size.height
                : min(proxy.size.height - layout.rowsHeight, TrackGeometry.naturalHeight(width: proxy.size.width))
            VStack(spacing: 0) {
                TrackView(store: store, isVisible: isVisible, hoveredJob: $hoveredJob) { infield in
                    Scoreboard(store: store, infield: infield)
                }
                .frame(height: trackHeight)

                NowRows(store: store, rows: rows, layout: layout, clock: clock, windowWidth: proxy.size.width, hoveredJob: $hoveredJob)
                    .frame(height: layout.rowsHeight, alignment: .top)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .animation(Motion.spring, value: layout)
            .animation(Motion.spring, value: rows.map(\.id))
        }
        .overlay { AllPassedConfetti(trigger: store.allPassedCount) }
        .background { Rectangle().fill(Theme(colorScheme).surround) }
        .coordinateSpace(.named(Self.id))
        .ignoresSafeArea()
        .frame(minWidth: 480, minHeight: 440)
        .toolbar {
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) { SettingsLink { Label("Settings", systemImage: "gearshape") }.help("Settings") }
            ToolbarItem(placement: .primaryAction) { HistoryButton(store: store) }
        }
        // After the toolbar, so it covers History too.
        .environment(\.openURL, OpenURLAction { store.open($0) })
        .sheet(isPresented: Bindable(store).showsSetup) { SetupView(store: store) }
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background { WindowVisibility(isVisible: $isVisible) }
        .onChange(of: isVisible, initial: true) { store.isWatching = isVisible }
        .onChange(of: isVisible && !store.jobs.isEmpty, initial: true) { _, isNeeded in clock.run(isNeeded) }
        .task { if Demo.current?.scene == .settings { openSettings() } }
        .onDisappear {
            // Said outright: a view that is gone no longer reacts to `isVisible` changing.
            isVisible = false
            store.isWatching = false
            clock.run(false)
        }
    }
}

private struct NowRows: View {
    let store: RunnerStore
    let rows: [RunnerStore.Row]
    let layout: NowLayout
    let clock: SecondClock
    let windowWidth: Double
    @Binding var hoveredJob: Int?
    @Namespace private var highlight

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    JobRow(
                        row: row, style: store.styles[row.id], samples: store.samples[row.id] ?? [],
                        coreLimit: store.coreLimit(for: row.job), usual: store.usualDuration(of: row.job), clock: clock,
                        compact: layout.compact, wide: windowWidth >= 580,
                        isHighlighted: hoveredJob == row.id, highlight: highlight)
                        .onHover { inside in
                            if inside { hoveredJob = row.id } else if hoveredJob == row.id { hoveredJob = nil }
                        }
                        .transition(Motion.isReduced ? AnyTransition.opacity : AnyTransition.asymmetric(
                            insertion: .offset(y: 26).combined(with: .scale(scale: 0.94)).combined(with: .opacity),
                            removal: AnyTransition(FlyToHistory(windowWidth: windowWidth))))
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, NowLayout.padding)
            .animation(Motion.snappy, value: hoveredJob)
        }
        .scrollDisabled(!layout.scrolls)
        .scrollIndicators(layout.scrolls ? .automatic : .never)
        .scrollClipDisabled(!layout.scrolls)
        .scrollEdgeEffectStyle(.soft, for: .top)
    }
}

/// A finished row shrinks into the History button, so you see where it went.
private struct FlyToHistory: Transition {
    let windowWidth: Double

    func body(content: Content, phase: TransitionPhase) -> some View {
        let gone = phase == .didDisappear
        content
            .visualEffect { [windowWidth] view, proxy in
                let frame = proxy.frame(in: .named("now"))
                return view
                    .scaleEffect(gone ? 0.06 : 1)
                    .offset(x: gone ? windowWidth - 44 - frame.midX : 0, y: gone ? 26 - frame.midY : 0)
            }
            .opacity(gone ? 0.2 : 1)
    }
}

/// Tells whether any part of this window can be seen, so animation can stop when it can't.
struct WindowVisibility: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.report = { isVisible = $0 }
        return probe
    }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        var report: (Bool) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            // Reopened after being closed: there is no notification for that.
            DispatchQueue.main.async { [weak self] in self?.changed() }
            NotificationCenter.default.addObserver(
                self, selector: #selector(changed), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        @objc private func changed() { report(window?.occlusionState.contains(.visible) ?? false) }
    }
}
