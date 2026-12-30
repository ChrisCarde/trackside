import AppKit
import RunnerCore
import SwiftUI

/// The app icon: a running track with one runner on it.
struct IconArt: View {
    enum Look { case normal, dimmed, off }
    var look = Look.normal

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
                        .offset(x: tile * 0.12, y: -tile * 0.13)
                }
            }
            .opacity(look == .dimmed ? 0.55 : 1)
            .frame(width: size, height: size)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private var background: [Color] {
        look == .off
            ? [Color(white: 0.50), Color(white: 0.36)]
            : [Color(red: 0.25, green: 0.27, blue: 0.45), Color(red: 0.11, green: 0.12, blue: 0.24)]
    }

    @MainActor func png(pixels: Int) -> Data? {
        let renderer = ImageRenderer(content: frame(width: CGFloat(pixels), height: CGFloat(pixels)))
        return renderer.cgImage.flatMap {
            NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
        }
    }
}

@MainActor
enum DockStatus {
    private static var shown: RunnerStatus?

    static func show(_ status: RunnerStatus) {
        guard status != shown else { return }
        shown = status
        let look: IconArt.Look = switch status {
        case .off: .off
        case .finishing, .finishingThenOn, .stoppingNow, .turningOn, .checking, .waitingForDocker, .sleeping: .dimmed
        default: .normal
        }
        NSApp.dockTile.contentView = NSHostingView(rootView: IconArt(look: look))
        NSApp.dockTile.badgeLabel = status.badge
        NSApp.dockTile.display()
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
    case turnOn, turnOff, keepOn, stopNow
    var id: Self { self }

    static func available(for status: RunnerStatus) -> [StatusAction] {
        switch status {
        case .off: [.turnOn]
        case .idle, .running, .problem: [.turnOff]
        case .finishing: [.stopNow, .keepOn]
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
        }
    }

    @MainActor func perform(on store: RunnerStore) {
        switch self {
        case .turnOn, .keepOn: store.setOn(true)
        case .turnOff: store.setOn(false)
        case .stopNow: store.confirmStopNow()
        }
    }
}
