import RunnerCore
import SwiftUI

/// A lane per runner, with a little figure for each job it may run. Drag the gate to change how many.
struct StartingGrid: View {
    let model: SettingsModel
    let isVisible: Bool
    /// The runner whose settings are shown below.
    @Binding var selection: SettingsWindow.Tab

    @State private var crowd = Crowd()
    @State private var pointer: CGPoint?
    @State private var isMoving = true
    @Environment(\.colorScheme) private var colorScheme

    static let laneHeight = 50.0

    var body: some View {
        let settings = model.settings, theme = Theme(colorScheme)
        GeometryReader { proxy in
            let grid = Grid(width: proxy.size.width, settings: settings)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LinearGradient(gradient: theme.track, startPoint: .top, endPoint: .bottom))
                ForEach(Array(settings.runners.enumerated()), id: \.element.id) { index, runner in
                    lane(runner, index: index, grid: grid, theme: theme)
                }
                figures(settings, grid: grid)
                ForEach(Array(settings.runners.enumerated()), id: \.element.id) { index, runner in
                    Gate(limit: runner.limit, label: runner.label, grid: grid, model: model, runner: runner.id) { selection = .runner(runner.id) }
                        .offset(y: Double(index) * Self.laneHeight)
                }
            }
            .clipShape(.rect(cornerRadius: 18, style: .continuous))
            .onContinuousHover { if case .active(let point) = $0 { pointer = point } else { pointer = nil } }
        }
        .frame(height: Double(settings.runners.count) * Self.laneHeight)
        .shadow(color: .black.opacity(theme.isNight ? 0.35 : 0.15), radius: 8, y: 3)
    }

    private func lane(_ runner: RunnerSettings.Runner, index: Int, grid: Grid, theme: Theme) -> some View {
        let isSelected = selection == .runner(runner.id)
        return Button { selection = .runner(runner.id) } label: {
            Text(runner.label)
                .font(.system(size: 13, weight: .bold).width(.expanded))
                .foregroundStyle(Theme.chalk)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: Grid.labelWidth - 26, alignment: .leading)
                .padding(.leading, 16)
                .frame(width: grid.width, height: Self.laneHeight, alignment: .leading)
                .background(.white.opacity(isSelected ? 0.12 : 0))
                .overlay(alignment: .top) { if index > 0 { theme.lines.frame(height: 1) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(runner.name)
        .accessibilityLabel("\(runner.label) settings")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .offset(y: Double(index) * Self.laneHeight)
        .animation(Motion.snappy, value: isSelected)
    }

    private func figures(_ settings: RunnerSettings, grid: Grid) -> some View {
        let lanes = settings.runners.map { Crowd.Lane(id: $0.id, places: $0.limit == 0 ? grid.slots : $0.limit) }
        let concurrent = settings.concurrent, still = Motion.isReduced
        let rate = ProcessInfo.processInfo.isLowPowerModeEnabled ? 12.0 : isMoving ? 30 : 12
        return AnimatedCanvas(framesPerSecond: rate, isPaused: still || !isVisible) { [crowd, pointer] date in
            crowd.advance(to: date, lanes: lanes, grid: grid, still: still)
            if crowd.isMoving != isMoving { Task { isMoving = crowd.isMoving } }
            let (figures, time) = (crowd.figures, crowd.time)
            return { context, _ in Crowd.draw(figures, in: context, grid: grid, awake: concurrent, pointer: pointer, time: time) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Where everything stands.
    struct Grid: Equatable {
        static let labelWidth = 136.0
        let width: Double
        /// Places drawn; the gate can be dragged one further, to no limit.
        let slots: Int
        var step: Double { (width - Self.labelWidth - 58) / Double(slots) }
        var radius: Double { min(step * 0.4, 8.5) }

        init(width: Double, settings: RunnerSettings) {
            self.width = width
            slots = max(20, settings.concurrent, settings.runners.map(\.limit).max() ?? 0)
        }

        func x(slot: Int) -> Double { Self.labelWidth + (Double(slot) + 0.5) * step }
        /// The gate stands right behind the last place; 0 is no limit.
        func gateX(_ limit: Int) -> Double { Self.labelWidth + (limit == 0 ? Double(slots) * step + 14 : Double(limit) * step + 3) }
        func limit(at x: Double) -> Int {
            let places = Int(((x - Self.labelWidth - 3) / step).rounded())
            return x > gateX(slots) + 7 ? 0 : min(max(places, 1), slots)
        }
    }
}

/// The end of a lane, with the limit on its flag.
private struct Gate: View {
    let limit: Int
    let label: String
    let grid: StartingGrid.Grid
    let model: SettingsModel
    let runner: String
    let onTouch: () -> Void

    private static let flag = UnevenRoundedRectangle(bottomTrailingRadius: 7, topTrailingRadius: 7)
    @State private var dragX: Double?
    @State private var startLimit: Int?
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let height = StartingGrid.laneHeight
        HStack(spacing: 0) {
            Checkers().frame(width: 8, height: height - 8)
            Text(limit == 0 ? "∞" : "\(limit)")
                .font(.system(size: 13, weight: .heavy).width(.expanded).monospacedDigit())
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 6)
                .frame(minWidth: 26, minHeight: 22)
                .background(dragX != nil ? Theme.amber : Theme.chalk, in: Self.flag)
                .overlay { if isFocused { Self.flag.inset(by: -1.5).stroke(Theme.amber, lineWidth: 2.5) } }
        }
        .scaleEffect(isHovered || dragX != nil ? 1.08 : 1, anchor: .leading)
        .frame(height: height)
        .contentShape(Rectangle().inset(by: -5))
        .pointerStyle(.columnResize)
        .onHover { isHovered = $0 }
        .offset(x: dragX ?? grid.gateX(limit))
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { drag in
                if dragX == nil { onTouch(); isFocused = true }
                let x = grid.gateX(startLimit ?? limit) + drag.translation.width
                if startLimit == nil { startLimit = limit }
                dragX = min(max(x, grid.gateX(1) - 6), grid.gateX(0) + 4)
                set(grid.limit(at: dragX ?? x), whileDragging: true)
            }
            .onEnded { _ in
                (dragX, startLimit) = (nil, nil)
                model.settle()
            })
        .animation(Motion.snappy, value: isHovered)
        .animation(dragX == nil ? Motion.spring : nil, value: grid.gateX(limit))
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            step(press.key == .rightArrow ? 1 : -1)
            return .handled
        }
        .help("Drag to change how many jobs may run")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), most jobs at once")
        .accessibilityValue(limit == 0 ? "No limit" : RunnerStatus.count(limit))
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
    }

    /// One past the last place is no limit.
    private func step(_ by: Int) {
        let places = limit == 0 ? grid.slots + 1 : limit
        let new = min(max(places + by, 1), grid.slots + 1)
        set(new > grid.slots ? 0 : new)
    }

    private func set(_ new: Int, whileDragging: Bool = false) {
        model.change(runner, whileDragging: whileDragging) { $0.limit = new }
    }
}

private struct Checkers: View {
    var body: some View {
        Canvas { context, size in
            let side = size.width / 2
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.chalk))
            for row in 0..<Int((size.height / side).rounded(.up)) {
                context.fill(Path(CGRect(x: row.isMultiple(of: 2) ? 0 : side, y: Double(row) * side, width: side, height: side)), with: .color(Theme.ink))
            }
        }
        .clipShape(.rect(cornerRadius: 2))
    }
}

/// The figures on the grid: new ones jog in to their place, surplus ones trip and leave.
@MainActor
final class Crowd {
    struct Lane { let id: String, places: Int }
    struct Figure {
        enum State { case arriving(delay: Double), waiting, leaving(age: Double) }
        let lane: Int, slot: Int
        var x: Double
        var state: State
    }

    private(set) var figures: [Figure] = []
    private(set) var time = 0.0
    private(set) var isMoving = false
    private var last: Date?
    private static let farewell = 0.75

    func advance(to date: Date, lanes: [Lane], grid: StartingGrid.Grid, still: Bool) {
        let dt = min(max(date.timeIntervalSince(last ?? date), 0), 0.1)
        last = date
        time += dt
        if still {
            figures = lanes.enumerated().flatMap { lane, item in
                (0..<item.places).map { Figure(lane: lane, slot: $0, x: grid.x(slot: $0), state: .waiting) }
            }
            isMoving = false
            return
        }

        for (lane, item) in lanes.enumerated() {
            var taken = Set<Int>()
            for index in figures.indices where figures[index].lane == lane {
                let slot = figures[index].slot
                switch figures[index].state {
                case .leaving where slot < item.places && !taken.contains(slot): figures[index].state = .arriving(delay: 0)
                case .leaving: continue
                case _ where slot >= item.places: figures[index].state = .leaving(age: 0); continue
                default: break
                }
                taken.insert(slot)
            }
            for (order, slot) in (0..<item.places).filter({ !taken.contains($0) }).reversed().enumerated() {
                figures.append(Figure(lane: lane, slot: slot, x: StartingGrid.Grid.labelWidth - 30, state: .arriving(delay: Double(order) * 0.06)))
            }
        }

        isMoving = false
        figures = figures.compactMap { figure in
            var figure = figure
            guard figure.lane < lanes.count else { return nil }
            let goal = grid.x(slot: figure.slot)
            switch figure.state {
            case .arriving(let delay) where delay > 0:
                figure.state = .arriving(delay: delay - dt)
                isMoving = true
            case .arriving:
                figure.x += min(max(goal - figure.x, -420 * dt), 420 * dt)
                if abs(goal - figure.x) < 0.5 { figure.state = .waiting }
                isMoving = true
            case .waiting:
                // The places move when the grid grows.
                figure.x += (goal - figure.x) * min(1, dt * 10)
                if abs(goal - figure.x) > 0.5 { isMoving = true }
            case .leaving(let age):
                guard age < Self.farewell else { return nil }
                figure.state = .leaving(age: age + dt)
                figure.x += 34 * dt
                isMoving = true
            }
            return figure
        }
    }

    /// Beyond `awake`, a place is never used, so its figure dozes.
    static func draw(_ figures: [Figure], in context: GraphicsContext, grid: StartingGrid.Grid, awake: Int, pointer: CGPoint?, time: Double) {
        let r = grid.radius
        for figure in figures {
            let ground = CGPoint(x: figure.x, y: (Double(figure.lane) + 0.5) * StartingGrid.laneHeight + r * 1.35)
            var shape = RunnerFigure(color: Theme.runnerColor(figure.slot), headgear: Theme.headgear(figure.slot), heading: 0.9)
            shape.time = time + Double(figure.slot) * 1.7
            var context = context
            switch figure.state {
            case .arriving(let delay):
                if delay > 0 { continue }
                shape.pose = .running(stride: figure.x * 0.28, pace: 0.16)
                shape.heading = 0.25
                context.opacity = min(1, (figure.x - StartingGrid.Grid.labelWidth + 30) / 30)
            case .waiting:
                shape.pose = figure.slot < awake ? .ready : .asleep
                if figure.slot >= awake { context.opacity = 0.4 }
                if let pointer {
                    let (dx, dy) = (pointer.x - ground.x, pointer.y - (ground.y - r * 1.6)), distance = max(hypot(dx, dy), 1)
                    shape.gaze = CGVector(dx: dx / distance, dy: dy / distance)
                }
            case .leaving(let age):
                shape.pose = .tumbling(age)
                context.opacity = min(1, (farewell - age) / 0.3)
            }
            shape.draw(in: context, at: ground, radius: r)
        }
    }
}
