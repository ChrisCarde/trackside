import RunnerCore
import SwiftUI

/// The settings of one runner.
struct RunnerPanel: View {
    let model: SettingsModel
    let runner: RunnerSettings.Runner

    var body: some View {
        Form {
            Section {
                if let docker = runner.docker { dockerRows(docker) }
                LabeledContent("Environment variables") { EnvironmentButton(model: model, runner: runner) }
                Picker("Largest job log", selection: binding(\.outputLimit)) {
                    ForEach(Self.stops([1, 4, 16, 64, 256].map { $0 * 1024 }, runner.outputLimit), id: \.self) { kilobytes in
                        Text(kilobytes % 1024 == 0 ? "\(kilobytes / 1024) MB" : "\(kilobytes) KB").tag(kilobytes)
                    }
                }
                LabeledContent("Jobs to ask GitLab for at the same time") {
                    HStack(spacing: 8) {
                        Text("\(runner.requestConcurrency)").monospacedDigit()
                        Stepper("Jobs to ask GitLab for at the same time", value: binding(\.requestConcurrency),
                                in: 1...max(runner.limit, model.settings.concurrent, runner.requestConcurrency))
                            .labelsHidden()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .tint(Theme.amber)
        .scrollContentBackground(.hidden)
        .scrollDisabled(true)
        .contentMargins(.all, 0, for: .scrollContent)
    }

    @ViewBuilder private func dockerRows(_ docker: RunnerSettings.Runner.Docker) -> some View {
        LimitSlider(title: "CPU per job", stops: Self.cpuStops(model.capacity, docker.cpus), value: docker.cpus,
                    text: { $0 == 1 ? "1 core" : "\(Self.number($0)) cores" }, onEnd: model.settle) { value, isDragging in
            model.change(runner.id, whileDragging: isDragging) { $0.docker?.cpus = value }
        }
        LimitSlider(title: "Memory per job", stops: Self.memoryStops(model.capacity, docker.memory), value: docker.memory,
                    text: { $0 < Self.gigabyte ? "\(Self.number($0 / 1_048_576)) MB" : "\(Self.number($0 / Self.gigabyte)) GB" }, onEnd: model.settle) { value, isDragging in
            model.change(runner.id, whileDragging: isDragging) { $0.docker?.memory = value }
        }
        CommittedField(title: "Image for jobs that name none", prompt: "ruby:3.3", text: docker.image) { image in
            // GitLab Runner needs one, so an empty field changes nothing.
            if !image.isEmpty { model.change(runner.id) { $0.docker?.image = image } }
        }
        Picker("Download images", selection: Binding(
            get: { docker.pullPolicy }, set: { policy in model.change(runner.id) { $0.docker?.pullPolicy = policy } })
        ) {
            Text("Only if missing").tag(["if-not-present"])
            Text("Before every job").tag(["always"])
            Text("Before every job, or use the local copy").tag(["always", "if-not-present"])
            Text("Never").tag(["never"])
            if !Self.policies.contains(docker.pullPolicy) {
                Text(docker.pullPolicy.isEmpty ? "Before every job (default)" : docker.pullPolicy.joined(separator: ", ")).tag(docker.pullPolicy)
            }
        }
        Toggle(isOn: Binding(get: { docker.privileged }, set: { on in model.change(runner.id) { $0.docker?.privileged = on } })) {
            Text("Privileged mode")
            Text(docker.privileged ? "Jobs have full control of Docker's Linux machine. Only for projects you trust."
                                   : "Jobs that build images with Docker inside Docker need this.")
        }
    }

    private static let policies = [["if-not-present"], ["always"], ["always", "if-not-present"], ["never"]]
    private static let gigabyte = 1_073_741_824.0

    private func binding<Value>(_ path: WritableKeyPath<RunnerSettings.Runner, Value>) -> Binding<Value> {
        Binding(get: { runner[keyPath: path] }, set: { value in model.change(runner.id) { $0[keyPath: path] = value } })
    }

    private static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }

    /// The usual choices, and the current one if it is none of them.
    private static func stops<Value: Comparable>(_ usual: [Value], _ current: Value?) -> [Value] {
        guard let current, !usual.contains(current) else { return usual }
        return (usual + [current]).sorted()
    }
    private static func cpuStops(_ capacity: Docker.Capacity?, _ current: Double?) -> [Double] {
        stops([0.5] + (1...max(Int(capacity?.cores ?? 16), 1)).map(Double.init), current)
    }
    private static func memoryStops(_ capacity: Docker.Capacity?, _ current: Double?) -> [Double] {
        let most = (capacity?.memory ?? 64 * gigabyte) / gigabyte
        return stops([0.5, 1, 2, 3, 4, 6, 8, 10, 12, 16, 20, 24, 32, 48, 64, 96, 128, 192, 256].filter { $0 <= most }.map { $0 * gigabyte }, current)
    }
}

/// A slider over sensible values, with "No limit" at its end.
private struct LimitSlider: View {
    let title: String
    let stops: [Double]
    let value: Double?
    let text: (Double) -> String
    let onEnd: () -> Void
    /// The new value, and whether the knob is still held. Keys and VoiceOver never hold it.
    let onChange: (Double?, Bool) -> Void
    @State private var isDragging = false

    var body: some View {
        let position = value.flatMap { stops.firstIndex(of: $0) } ?? stops.count
        let label = value.map(text) ?? "No limit"
        LabeledContent(title) {
            HStack(spacing: 12) {
                Slider(
                    value: Binding(get: { Double(position) }, set: { new in
                        let index = Int(new.rounded())
                        if index != position { onChange(index < stops.count ? stops[index] : nil, isDragging) }
                    }),
                    in: 0...Double(stops.count)) { Text(title) } onEditingChanged: { isDragging = $0; if !$0 { onEnd() } }
                    .labelsHidden()
                    .tint(Theme.amber)
                    .frame(width: 230)
                    .accessibilityValue(label)
                Text(label).monospacedDigit().frame(width: 72, alignment: .trailing)
            }
        }
    }
}

/// Text that counts once you press Return or leave the field.
private struct CommittedField: View {
    let title: String
    let prompt: String
    let text: String
    let commit: (String) -> Void

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $draft, prompt: Text(prompt))
            .focused($isFocused)
            .autocorrectionDisabled()
            .onSubmit(finish)
            .onChange(of: isFocused) { if !isFocused { finish() } }
            .onChange(of: text, initial: true) { draft = text }
    }

    private func finish() {
        let value = draft.trimmingCharacters(in: .whitespaces)
        if value != text { commit(value) }
        if value.isEmpty { draft = text }
    }
}

/// Opens the runner's environment variables.
private struct EnvironmentButton: View {
    let model: SettingsModel
    let runner: RunnerSettings.Runner
    @State private var isOpen = false

    var body: some View {
        Button(runner.environment.isEmpty ? "Add…" : "Edit \(runner.environment.count)…") { isOpen = true }
            .accessibilityLabel("Edit environment variables")
            .accessibilityValue("\(runner.environment.count)")
            .popover(isPresented: $isOpen, arrowEdge: .trailing) { EnvironmentEditor(model: model, runner: runner) }
    }
}

private struct EnvironmentEditor: View {
    let model: SettingsModel
    let runner: RunnerSettings.Runner

    private struct Variable: Identifiable {
        let id = UUID()
        var name = "", value = ""
        /// How it was written, if it isn't `NAME=value`.
        var raw: String?
        var isShown = false

        init() {}
        init(_ text: String) {
            guard let equals = text.firstIndex(of: "=") else { (name, raw) = (text, text); return }
            (name, value) = (String(text[..<equals]), String(text[text.index(after: equals)...]))
        }
        var text: String { raw == name && value.isEmpty ? name : "\(name)=\(value)" }
        var isSecret: Bool {
            ["TOKEN", "SECRET", "PASS", "KEY", "CREDENTIAL", "AUTH"].contains { name.uppercased().contains($0) }
        }
    }

    @State private var variables: [Variable] = []
    @FocusState private var focus: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Environment variables").font(.headline)
                Text("Every job on \(runner.label) gets these.").font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach($variables) { $variable in row($variable) }
                }
                .padding(1)
            }
            .frame(height: min(Double(max(variables.count, 1)) * 32, 260))
            HStack {
                Button("Add Variable", systemImage: "plus") {
                    let new = Variable()
                    variables.append(new)
                    focus = new.id
                }
                Spacer()
                Text("Return saves").font(.callout).foregroundStyle(.secondary)
            }
        }
        .textFieldStyle(.roundedBorder)
        .multilineTextAlignment(.leading)
        .padding(16)
        .frame(width: 560)
        .onAppear { variables = runner.environment.map(Variable.init) }
        .onSubmit(save)
        .onDisappear(perform: save)
    }

    private func row(_ variable: Binding<Variable>) -> some View {
        let isHidden = variable.wrappedValue.isSecret && !variable.wrappedValue.isShown
        return HStack(spacing: 8) {
            TextField("Name", text: variable.name, prompt: Text("NAME"))
                .focused($focus, equals: variable.wrappedValue.id)
                .frame(width: 225)
            Group {
                if isHidden { SecureField("Value", text: variable.value, prompt: Text("value")) }
                else { TextField("Value", text: variable.value, prompt: Text("value")) }
            }
            if variable.wrappedValue.isSecret {
                Button(isHidden ? "Show" : "Hide", systemImage: isHidden ? "eye" : "eye.slash") { variable.wrappedValue.isShown.toggle() }
            }
            Button("Remove \(variable.wrappedValue.name)", systemImage: "minus.circle") {
                variables.removeAll { $0.id == variable.wrappedValue.id }
                save()
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .labelsHidden()
        .autocorrectionDisabled()
        .fontDesign(.monospaced)
    }

    private func save() {
        // A variable needs a name; one without is still being typed.
        let list = variables.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }.map(\.text)
        guard list != runner.environment else { return }
        model.change(runner.id) { $0.environment = list }
        model.settle()
    }
}
