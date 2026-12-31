import AppKit
import RunnerCore
import SwiftUI

/// GitLab Runner's essential options, and the app's own few.
struct SettingsWindow: View {
    enum Tab: Hashable { case runner(String), app }

    @Bindable var model: SettingsModel
    let store: RunnerStore
    let updates: Updates?
    @State private var tab = Tab.app
    @State private var hasChosen = false
    @State private var isVisible = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let settings = model.settings
        VStack(spacing: 16) {
            if settings.runners.isEmpty {
                ContentUnavailableView(
                    "No runners yet", systemImage: "figure.run",
                    description: Text(model.hasConfig ? "Add one with gitlab-runner register." : "GitLab Runner has no config.toml yet. Add a runner with gitlab-runner register."))
                    .frame(height: 200)
            } else {
                AtOnce(model: model)
                StartingGrid(model: model, isVisible: isVisible, selection: $tab)
                FullHouseView(house: FullHouse(settings), capacity: model.capacity)
            }
            TabPicker(tabs: tabs, selection: $tab)
            panel
                // A form keeps its own distance from the edges; line it up with everything above.
                .padding(.horizontal, -20)
                .padding(.vertical, -18)
                .frame(height: 332, alignment: .top)
            footer
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .frame(width: 640)
        .containerBackground(Theme(colorScheme).surround, for: .window)
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background { WindowVisibility(isVisible: $isVisible) }
        .task(id: isVisible) { if isVisible { await model.follow() } }
        .onChange(of: undoManager, initial: true) { model.undoManager = undoManager }
        .onChange(of: settings.runners.map(\.id), initial: true) { _, ids in
            // Starts with the busiest runner; later, only when the chosen one is gone.
            if case .runner(let id) = tab, ids.contains(id) { return }
            if hasChosen && tab == .app { return }
            if let busiest = settings.runners.max(by: { rank($0) < rank($1) }) { tab = .runner(busiest.id); hasChosen = true } else { tab = .app }
        }
        .onDisappear { model.settle() }
    }

    private func rank(_ runner: RunnerSettings.Runner) -> Int { runner.limit == 0 ? .max : runner.limit }

    private var tabs: [(tab: Tab, title: String)] {
        let runners = model.settings.runners
        return runners.map { runner in
            // Two of a kind are told apart by name.
            let isUnique = runners.count { $0.label == runner.label } == 1
            return (.runner(runner.id), isUnique || runner.name.isEmpty ? runner.label : runner.name)
        } + [(.app, "App")]
    }

    @ViewBuilder private var panel: some View {
        switch tab {
        case .app: AppPanel(model: model, store: store, updates: updates)
        case .runner(let id):
            if let runner = model.settings.runners.first(where: { $0.id == id }) {
                RunnerPanel(model: model, runner: runner).id(id)
            }
        }
    }

    private var footer: some View {
        Group {
            switch model.message {
            case .saved?: note("Saved. The next jobs use it.", "checkmark.circle.fill", Theme.passed)
            case .failed(let reason)?: note(reason, "exclamationmark.triangle.fill", Theme.failed).textSelection(.enabled)
            case nil: Text("Running jobs keep their settings; changes apply to the next ones.").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .frame(minHeight: 18)
        .contentTransition(.opacity)
        .animation(Motion.snappy, value: model.message)
    }

    private func note(_ text: String, _ symbol: String, _ color: Color) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(color) }
    }
}

/// The one big number.
private struct AtOnce: View {
    let model: SettingsModel

    var body: some View {
        let concurrent = model.settings.concurrent
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Jobs at once").font(.system(size: 20, weight: .bold).width(.expanded))
                Text(FullHouse.hint(model.settings) ?? "Over all runners. Drag a gate to limit just one.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            button("minus", "Fewer jobs at once", by: -1).disabled(concurrent <= 1)
            Text("\(concurrent)")
                .font(.system(size: 44, weight: .heavy).width(.expanded).monospacedDigit())
                .contentTransition(.numericText(value: Double(concurrent)))
                .frame(minWidth: 74)
                .animation(Motion.snappy, value: concurrent)
            button("plus", "More jobs at once", by: 1)
        }
        .frame(minHeight: 54)
        .accessibilityElement(children: .contain)
    }

    private func button(_ symbol: String, _ title: String, by step: Int) -> some View {
        Button { model.change { $0.concurrent = max(1, $0.concurrent + step) } } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .bold)).frame(width: 18, height: 20)
        }
            .accessibilityLabel(title)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .buttonRepeatBehavior(.enabled)
            .accessibilityValue("\(model.settings.concurrent)")
    }
}

/// A row of glass; the chosen tab's pill glides along.
private struct TabPicker: View {
    let tabs: [(tab: SettingsWindow.Tab, title: String)]
    @Binding var selection: SettingsWindow.Tab
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.tab) { item in
                let isSelected = item.tab == selection
                Button { selection = item.tab } label: {
                    Text(item.title)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .foregroundStyle(isSelected ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .padding(.horizontal, 18)
                        .frame(height: 28)
                        .background { if isSelected { Capsule().fill(Theme.amber).matchedGeometryEffect(id: "pill", in: pill) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .glassEffect(.regular, in: .capsule)
        .animation(Motion.snappy, value: selection)
    }
}

/// What a full house would ask of this Mac.
private struct FullHouseView: View {
    let house: FullHouse
    let capacity: Docker.Capacity?

    var body: some View {
        if house.dockerJobs > 0 {
            HStack(spacing: 12) {
                gauge("CPU", need: house.cores, has: capacity?.cores,
                      amount: { need, has in "\(Self.number(need)) of \(Self.number(has)) cores" },
                      fits: "Room for \(jobs) at full speed.",
                      over: "With \(jobs) running flat out, they take turns and get slower.", isRisky: false)
                gauge("Memory", need: house.memory.map { $0 / Self.gigabyte }, has: capacity.map { $0.memory / Self.gigabyte },
                      amount: { need, has in "\(Self.number(need)) of \(Self.number(has)) GB" },
                      fits: "Room for \(jobs) at their limit.",
                      over: "If \(jobs) use all they may, Docker runs out and jobs fail.", isRisky: true)
            }
        }
    }

    private static let gigabyte = 1_073_741_824.0
    private var jobs: String { house.dockerJobs == 1 ? "1 Docker job" : "\(house.dockerJobs) Docker jobs" }
    private static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }

    private func gauge(_ title: String, need: Double?, has: Double?, amount: (Double, Double) -> String,
                       fits: String, over: String, isRisky: Bool) -> some View {
        let isOver = if let need, let has { need > has } else { need == nil }
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).fontWeight(.semibold)
                if isOver && isRisky {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.amber).accessibilityLabel("Warning")
                }
                Spacer()
                Text(need.flatMap { need in has.map { amount(need, $0) } } ?? (need == nil ? "No limit" : " "))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            Bar(need: need, has: has).frame(height: 12)
            Text(need == nil ? "Each job may take everything there is." : isOver ? over : fits)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.05), in: .rect(cornerRadius: 16))
        .animation(Motion.spring, value: need)
        .accessibilityElement(children: .combine)
    }

    /// Solid up to what the Mac has, striped for what goes beyond.
    private struct Bar: View {
        let need: Double?
        let has: Double?

        var body: some View {
            GeometryReader { proxy in
                let need = need ?? (has ?? 1) * 2, has = has ?? 0, scale = proxy.size.width / max(need, has, 0.001)
                let solid = min(need, has) * scale, extra = max(need - has, 0) * scale
                ZStack(alignment: .leading) {
                    Rectangle().fill(.primary.opacity(0.1))
                    Rectangle().fill(Theme.passed).frame(width: solid)
                    if has > 0 {
                        Stripes().frame(width: extra).offset(x: solid)
                        Rectangle().fill(.primary).frame(width: 2).offset(x: has * scale - 1).opacity(extra > 0 ? 0.8 : 0)
                    }
                }
                .clipShape(.capsule)
            }
            .accessibilityHidden(true)
        }
    }

    private struct Stripes: View {
        var body: some View {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.amber))
                var lines = Path()
                for x in stride(from: -size.height, to: size.width, by: 9) {
                    lines.move(to: CGPoint(x: x, y: size.height))
                    lines.addLine(to: CGPoint(x: x + size.height, y: 0))
                }
                context.stroke(lines, with: .color(Theme.ink.opacity(0.28)), lineWidth: 3)
            }
        }
    }
}
