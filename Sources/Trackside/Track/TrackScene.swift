import RunnerCore

/// What the stadium looks like for each status.
struct TrackScene: Equatable {
    /// The runner that is there when no job is.
    enum Mascot: Equatable { case ready, tapping, worried, asleep }

    /// 0 is lights out, 1 is all floodlights on.
    var lights = 1.0
    var mascot: Mascot? = .ready
    /// Closes the track to new runners.
    var barrier = false
    var moon = false
    var caution = false

    init(_ status: RunnerStatus) {
        switch status {
        case .checking: (lights, mascot) = (0.35, nil)
        case .off: (lights, mascot) = (0, .asleep)
        case .turningOn, .idle, .running: break
        case .finishing, .finishingThenQuitting: (lights, mascot, barrier) = (0.6, .tapping, true)
        case .finishingThenOn: lights = 0.8
        case .stoppingNow: (lights, mascot, barrier) = (0.3, nil, true)
        case .waitingForDocker(let slow): (lights, mascot, barrier, caution) = (0.7, slow ? .worried : .tapping, true, slow)
        case .sleeping: (lights, mascot, barrier, moon) = (0.15, .asleep, true, true)
        case .problem: (lights, mascot, caution) = (0.7, .worried, true)
        }
    }
}
