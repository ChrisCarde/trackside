import Foundation
import Testing
@testable import RunnerCore

final class FakeService: ServiceControl, @unchecked Sendable {
    private let lock = NSLock()
    private var _log: [String] = []
    private var exitContinuation: AsyncStream<Void>.Continuation?
    let initial: ServiceState

    init(_ initial: ServiceState = .running(pid: 42)) { self.initial = initial }

    var log: [String] { lock.withLock { _log } }
    private func record(_ entry: String) { lock.withLock { _log.append(entry) } }

    func state() async -> ServiceState { initial }
    func send(_ signal: Int32, to pid: Int32) -> Bool {
        record(signal == SIGQUIT ? "QUIT" : signal == SIGTERM ? "TERM" : "KILL")
        if signal == SIGKILL { finish() }
        return true
    }
    func exit(of pid: Int32) -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        lock.withLock { exitContinuation = continuation }
        return stream
    }
    func finish() { lock.withLock { exitContinuation }?.finish() }
    func load() async throws { record("load") }
    func unload() async throws { record("unload") }
    func kick() async { record("kick") }
    func applyPolicy() async { record("policy") }
    func startsAtLogin() async -> Bool { false }

    func waitFor(_ entry: String) async {
        while !log.contains(entry) { await Task.yield() }
    }
}

@Suite(.timeLimit(.minutes(1))) struct ControllerTests {
    @Test func finishesJobsBeforeUnloading() async throws {
        let service = FakeService(), controller = RunnerController(service: service)
        async let off: Void = controller.turnOff()
        await service.waitFor("QUIT")
        #expect(await controller.phase == .finishing)
        #expect(service.log == ["QUIT"])
        service.finish()
        try await off
        #expect(service.log == ["QUIT", "unload"])
        #expect(await controller.phase == .steady)
    }

    @Test func keepOnLeavesItLoaded() async throws {
        let service = FakeService(), controller = RunnerController(service: service)
        async let off: Void = controller.turnOff()
        await service.waitFor("QUIT")
        try await controller.turnOn()
        #expect(await controller.phase == .finishingThenOn)
        service.finish()
        try await off
        #expect(service.log == ["QUIT", "kick"])
    }

    @Test func changingYourMindTwiceStillTurnsOff() async throws {
        let service = FakeService(), controller = RunnerController(service: service)
        async let off: Void = controller.turnOff()
        await service.waitFor("QUIT")
        try await controller.turnOn()
        try await controller.turnOff()
        service.finish()
        try await off
        #expect(service.log == ["QUIT", "unload"])
    }

    @Test func stopNowForcesAStuckRunner() async throws {
        let service = FakeService()
        let controller = RunnerController(service: service, forceAfter: .milliseconds(20))
        async let off: Void = controller.turnOff()
        await service.waitFor("QUIT")
        await controller.stopNow()
        try await off
        #expect(service.log == ["QUIT", "TERM", "KILL", "unload"])
    }

    @Test func turnOnLoads() async throws {
        let service = FakeService(.stopped), controller = RunnerController(service: service)
        try await controller.turnOn()
        #expect(service.log == ["load"])
        #expect(await controller.phase == .steady)
    }

    @Test func restartFinishesJobsFirst() async throws {
        let service = FakeService(), controller = RunnerController(service: service)
        async let restart: Void = controller.restart()
        await service.waitFor("QUIT")
        #expect(await controller.phase == .finishingThenOn)
        service.finish()
        try await restart
        #expect(service.log == ["QUIT", "kick"])
        #expect(await controller.phase == .steady)
    }

    @Test func turningOffWhileItRestartsTurnsItOff() async throws {
        let service = FakeService(), controller = RunnerController(service: service)
        async let restart: Void = controller.restart()
        await service.waitFor("QUIT")
        try await controller.turnOff()
        service.finish()
        try await restart
        #expect(service.log == ["QUIT", "unload"])
    }

    @Test func adoptingDoesNotDisturbTheRunner() async {
        let service = FakeService()
        await RunnerController(service: service).adopt()
        #expect(service.log == ["policy"])
    }

    // MARK: The helper that takes over when the app is gone

    @Test func helperFinishesJobsThenTurnsOff() async {
        let service = FakeService()
        let watcher = Watcher(service: service, interval: .milliseconds(5), appExit: {}, appIsBack: { false })
        async let outcome = watcher.run()
        await service.waitFor("QUIT")
        try? await Task.sleep(for: .milliseconds(30))
        #expect(service.log == ["QUIT"])
        service.finish()
        #expect(await outcome == .turnedOff)
        #expect(service.log == ["QUIT", "unload"])
    }

    @Test func helperHasNothingToDoAfterANormalQuit() async {
        let service = FakeService(.stopped)
        let watcher = Watcher(service: service, appExit: {}, appIsBack: { false })
        #expect(await watcher.run() == .alreadyOff)
        #expect(service.log == [])
    }

    @Test func helperStepsBackWhenTheAppIsOpenAgain() async {
        let service = FakeService()
        let watcher = Watcher(service: service, interval: .milliseconds(5), appExit: {}, appIsBack: { service.log.contains("QUIT") })
        async let outcome = watcher.run()
        await service.waitFor("QUIT")
        try? await Task.sleep(for: .milliseconds(60))
        service.finish()
        #expect(await outcome == .handedOver)
        #expect(service.log == ["QUIT", "kick"])

        let quick = FakeService()
        #expect(await Watcher(service: quick, appExit: {}, appIsBack: { true }).run() == .handedOver)
        #expect(quick.log == [])
    }

    @Test func helperLeavesAnAlwaysOnRunnerAlone() async {
        let service = FakeService()
        #expect(await Watcher(service: service, policy: { .always }, appExit: {}, appIsBack: { false }).run() == .leftOn)
        #expect(service.log == [])
        // Undecided counts as "leave it".
        #expect(await Watcher(service: service, policy: { nil }, isHeld: { true }, appExit: {}, appIsBack: { false }).run() == .leftOn)
        #expect(service.log == [])
        // The app was holding it back for Docker or sleep, and can't let go of it any more.
        #expect(await Watcher(service: service, policy: { .always }, isHeld: { true }, appExit: {}, appIsBack: { false }).run() == .leftOn)
        #expect(service.log == ["load"])
    }

    @Test func helperWaitsForTheAppToEnd() async {
        let service = FakeService(), (gone, app) = AsyncStream<Void>.makeStream()
        let watcher = Watcher(service: service, appExit: { for await _ in gone {} }, appIsBack: { false })
        async let outcome = watcher.run()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(service.log == [])
        app.finish()
        await service.waitFor("QUIT")
        service.finish()
        #expect(await outcome == .turnedOff)
    }

    @Test func quittingHasItsOwnStatus() {
        func status(_ phase: RunnerController.Phase, _ jobs: Int, _ service: ServiceState = .running(pid: 1)) -> RunnerStatus {
            RunnerStatus(service: service, phase: phase, jobs: jobs, needsDocker: false, dockerAvailable: true, quitting: true)
        }
        #expect(status(.finishing, 3).sentence == "Finishing 3 jobs, then quitting")
        #expect(status(.finishing, 0).sentence == "Turning off…")
        #expect(status(.stoppingNow, 3) == .stoppingNow)
        #expect(status(.steady, 0, .stopped) == .off)
        #expect(!status(.finishing, 3).isOn)
        #expect(status(.finishing, 3).badge == "3")
    }
}
