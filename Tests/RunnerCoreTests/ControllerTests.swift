import Foundation
import Testing
@testable import RunnerCore

private final class FakeService: ServiceControl, @unchecked Sendable {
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
        #expect(service.log == ["QUIT"])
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
}
