import Foundation
import Observation

/// One tick a second for every running time in the window, so twenty jobs still mean one
/// redraw. Only the labels that read `now` take part.
@MainActor @Observable
final class SecondClock {
    private(set) var now = Date.now
    @ObservationIgnored private var ticking: Task<Void, Never>?

    func run(_ on: Bool) {
        guard on != (ticking != nil) else { return }
        ticking?.cancel()
        ticking = nil
        guard on else { return }
        now = .now
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(50))
                self?.now = .now
            }
        }
    }
}
