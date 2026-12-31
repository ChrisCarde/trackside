import AppKit
import RunnerCore
import SwiftUI

/// The app icon: a running track with one runner on it.
struct IconArt: View {
    enum Look { case normal, dimmed, off }
    var look = Look.normal
    /// How far round the runner is; nil is its usual spot.
    var laps: Double?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size.width
            let tile = size * 0.805
            ZStack {
                RoundedRectangle(cornerRadius: tile * 0.2237, style: .continuous)
                    .fill(LinearGradient(colors: background, startPoint: .top, endPoint: .bottom))
                    .frame(width: tile, height: tile)
                    .shadow(color: .black.opacity(0.3), radius: size * 0.012, y: size * 0.01)

                Capsule().stroke(.white.opacity(0.28), lineWidth: tile * 0.035)
                    .frame(width: tile * 0.70, height: tile * 0.46)
                Capsule().stroke(.white.opacity(look == .off ? 0.45 : 0.95), lineWidth: tile * 0.06)
                    .frame(width: tile * 0.50, height: tile * 0.26)
                if look == .off {
                    ZStack {
                        Capsule().fill(background[1]).frame(width: tile * 0.15, height: tile * 0.82)
                        Capsule().fill(.white.opacity(0.9)).frame(width: tile * 0.06, height: tile * 0.74)
                    }
                    .rotationEffect(.degrees(45))
                } else {
                    Circle().fill(Color(red: 1, green: 0.62, blue: 0.2))
                        .stroke(background[0], lineWidth: tile * 0.035)
                        .frame(width: tile * 0.19, height: tile * 0.19)
                        .offset(runnerOffset(tile: tile))
                }
            }
            .opacity(look == .dimmed ? 0.55 : 1)
            .frame(width: size, height: size)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func runnerOffset(tile: Double) -> CGSize {
        guard let laps else { return CGSize(width: tile * 0.12, height: -tile * 0.13) }
        let line = CGRect(x: -tile * 0.25, y: -tile * 0.13, width: tile * 0.5, height: tile * 0.26)
        let point = TrackGeometry(bounds: line, lanes: 1, laneWidth: 0).place(laps: laps, lane: 0).point
        return CGSize(width: point.x, height: point.y)
    }

    private var background: [Color] {
        look == .off
            ? [Color(white: 0.50), Color(white: 0.36)]
            : [Color(red: 0.25, green: 0.27, blue: 0.45), Color(red: 0.11, green: 0.12, blue: 0.24)]
    }

    @MainActor func image(pixels: Int) -> CGImage? {
        ImageRenderer(content: frame(width: CGFloat(pixels), height: CGFloat(pixels))).cgImage
    }

    @MainActor func png(pixels: Int) -> Data? {
        image(pixels: pixels).flatMap {
            NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
        }
    }
}

@MainActor
enum DockStatus {
    private static var shown: RunnerStatus?
    private static var look = IconArt.Look.normal
    private static let tile = NSImageView()
    private static var lapping: Task<Void, Never>?
    /// Where the runner is on its lap; nil is its usual spot.
    private static var step: Int?
    private static let stepsPerLap = 40
    /// Each picture is drawn once, so running in the Dock costs next to nothing.
    private static var pictures: [String: NSImage] = [:]

    static func show(_ status: RunnerStatus, onBattery: Bool) {
        let hasJobs = switch status {
        case .running(let n), .finishing(let n), .finishingThenQuitting(let n), .finishingThenOn(let n), .sleeping(let n): n > 0
        default: false
        }
        lap(hasJobs && !onBattery && !Motion.isReduced && !ProcessInfo.processInfo.isLowPowerModeEnabled)

        guard status != shown else { return }
        shown = status
        look = switch status {
        case .off: .off
        case .finishing, .finishingThenQuitting, .finishingThenOn, .stoppingNow, .turningOn, .checking, .waitingForDocker, .sleeping: .dimmed
        default: .normal
        }
        NSApp.dockTile.contentView = tile
        NSApp.dockTile.badgeLabel = status.badge
        redraw()
    }

    private static func redraw() {
        let key = "\(look) \(step ?? -1)"
        if pictures[key] == nil {
            let art = IconArt(look: look, laps: step.map { Double($0) / Double(stepsPerLap) })
            pictures[key] = art.image(pixels: 256).map { NSImage(cgImage: $0, size: NSSize(width: 128, height: 128)) }
        }
        tile.image = pictures[key]
        NSApp.dockTile.display()
    }

    /// Sends the runner round while there are jobs.
    private static func lap(_ on: Bool) {
        guard on != (lapping != nil) else { return }
        lapping?.cancel()
        lapping = nil
        guard on else {
            step = nil
            return redraw()
        }
        lapping = Task {
            while !Task.isCancelled {
                step = ((step ?? 0) + 1) % stepsPerLap
                redraw()
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    /// The right-click menu. macOS adds Show and Quit itself.
    static func menu(for store: RunnerStore) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let title = NSMenuItem(title: store.status.sentence, action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        for action in StatusAction.available(for: store.status) {
            menu.addItem(ActionItem(title: action.title) { action.perform(on: store) })
        }
        return menu
    }

    private final class ActionItem: NSMenuItem {
        private let handler: () -> Void
        init(title: String, handler: @escaping () -> Void) {
            self.handler = handler
            super.init(title: title, action: #selector(fire), keyEquivalent: "")
            target = self
        }
        @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
        @objc private func fire() { handler() }
    }
}

/// What can be done in each state; shared by the Dock menu, menu bar and window.
enum StatusAction: CaseIterable, Identifiable {
    case turnOn, turnOff, keepOn, stopNow, quitNow
    var id: Self { self }

    static func available(for status: RunnerStatus) -> [StatusAction] {
        switch status {
        case .off: [.turnOn]
        case .idle, .running, .problem: [.turnOff]
        case .finishing: [.stopNow, .keepOn]
        case .finishingThenQuitting: [.quitNow, .keepOn]
        case .finishingThenOn, .waitingForDocker, .sleeping: [.turnOff]
        case .checking, .turningOn, .stoppingNow: []
        }
    }

    var title: String {
        switch self {
        case .turnOn: "Turn On"
        case .turnOff: "Turn Off"
        case .keepOn: "Keep On"
        case .stopNow: "Stop Now"
        case .quitNow: "Quit Now…"
        }
    }

    @MainActor func perform(on store: RunnerStore) {
        switch self {
        case .turnOn, .keepOn: store.setOn(true)
        case .turnOff: store.setOn(false)
        case .stopNow: store.confirmStopNow()
        // `Quitter` asks if you are sure.
        case .quitNow: NSApp.terminate(nil)
        }
    }
}
