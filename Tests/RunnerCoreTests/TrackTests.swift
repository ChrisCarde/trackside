import Foundation
import Testing
@testable import RunnerCore

@Suite struct TrackTests {
    let track = TrackGeometry(bounds: CGRect(x: 10, y: 20, width: 600, height: 300), lanes: 3, laneWidth: 16)

    @Test func lapsStartAtTheFinishLineAndRunCounterClockwise() {
        for lane in 0..<3 { #expect(abs(track.place(laps: 1, lane: Double(lane)).point.x - track.finishX) < 0.001) }
        #expect(track.place(laps: 0, lane: 1).point.y > track.bounds.midY)
        #expect(track.place(laps: 0.25, lane: 1).point.x > track.bounds.midX)
        #expect(track.place(laps: 0.5, lane: 1).point.y < track.bounds.midY)
    }

    @Test func pathHasNoJumps() {
        for lane in 0..<3 {
            var last = track.place(laps: 0, lane: Double(lane)).point
            for step in 1...1000 {
                let next = track.place(laps: Double(step) / 1000, lane: Double(lane)).point
                #expect(hypot(next.x - last.x, next.y - last.y) < 2.5)
                #expect(track.bounds.contains(next))
                #expect(!Self.stadium(track.infield, contains: next))
                last = next
            }
        }
    }

    private static func stadium(_ rect: CGRect, contains p: CGPoint) -> Bool {
        let r = rect.height / 2
        let x = min(max(p.x, rect.minX + r), rect.maxX - r)
        return hypot(p.x - x, p.y - rect.midY) < r
    }

    @Test func rowsShrinkBeforeTheyScroll() {
        #expect(NowLayout(jobs: 0, height: 560).rowsHeight == 0)
        #expect(NowLayout(jobs: 3, height: 560).compact == false)
        #expect(NowLayout(jobs: 8, height: 560).compact)
        #expect(!NowLayout(jobs: 8, height: 560).scrolls)
        // The configured maximum fits at the size the window has been used at.
        #expect(!NowLayout(jobs: 20, height: 1022).scrolls)
        #expect(NowLayout(jobs: 20, height: 560).scrolls)
    }
}

@Suite struct RaceTests {
    private func run(_ race: inout Race, seconds: Double) -> [Race.Event] {
        (0..<Int(seconds * 60)).flatMap { _ in race.step(1.0 / 60) }
    }

    @Test func aPassedJobCrossesTheLineOnceAndLeaves() {
        var race = Race(lanes: 3)
        race.update([.init(id: 1, effort: 0.5)])
        #expect(race.athletes[0].drift > 2)
        #expect(run(&race, seconds: 20) == [])
        #expect(abs(race.athletes[0].drift) < 0.01)

        race.update([.init(id: 1, ended: true)])
        #expect(race.athletes[0].stage == .coolingDown)
        #expect(run(&race, seconds: 30) == [])

        let done = Race.Entry(id: 1, ended: true, outcome: .passed)
        race.update([done])
        #expect(run(&race, seconds: 2) == [.crossedLine(1)])
        #expect(race.athletes[0].stage == .cheering)
        // The row still shows the result, but the runner doesn't come back.
        for _ in 0..<5 {
            race.update([done])
            #expect(run(&race, seconds: 1) == [])
        }
        #expect(race.athletes.isEmpty)
    }

    @Test func aFailedJobTumblesWithoutCrossing() {
        var race = Race(lanes: 3)
        race.update([.init(id: 1)])
        _ = run(&race, seconds: 1)
        race.update([.init(id: 1, ended: true, outcome: .failed)])
        #expect(race.athletes[0].stage == .tumbling)
        #expect(run(&race, seconds: 6) == [])
        #expect(race.athletes.isEmpty)
    }

    @Test func busierJobsRunFaster() {
        var race = Race(lanes: 3)
        race.update([.init(id: 1, effort: 0.05), .init(id: 2, effort: 0.9)], inPlace: true)
        _ = run(&race, seconds: 5)
        #expect(race.athletes[1].speed > race.athletes[0].speed * 1.5)
    }

    @Test func runnersSpreadOverTheLanes() {
        var race = Race(lanes: 3)
        race.update((1...20).map { .init(id: $0) }, inPlace: true)
        for lane in 0..<3 { #expect((6...7).contains(race.athletes.count { $0.lane == lane })) }
        race.update([])
        _ = run(&race, seconds: 2)
        #expect(race.athletes.isEmpty)
    }

    @Test func reducedMotionShowsResultsWithoutMoving() {
        var race = Race(lanes: 3)
        race.update([.init(id: 1), .init(id: 2)], inPlace: true)
        let places = race.athletes.map(\.laps)
        race.update([.init(id: 1, ended: true, outcome: .passed), .init(id: 2, ended: true, outcome: .failed)])
        race.settle()
        #expect(race.athletes.map(\.stage) == [.cheering, .tumbling])
        #expect(race.athletes.map(\.laps) == places)
        race.update([])
        race.settle()
        #expect(race.athletes.isEmpty)
    }

    @Test func stylesStayWithTheirJobs() {
        var book = StyleBook()
        book.assign(to: [10, 11, 12])
        let kept = book[12]
        book.assign(to: [12, 13])
        #expect(book[12] == kept)
        #expect(book[13] != kept)
    }

    @Test func allPassedNeedsTwoCleanJobs() {
        // Each job: how it went, whether others are still running, whether to celebrate.
        let steps: [(Race.Outcome, Bool, Bool)] = [
            (.passed, false, false),
            (.passed, true, false), (.passed, false, true),
            (.failed, true, false), (.passed, false, false),
            (.passed, true, false), (.passed, false, true),
        ]
        var heat = Heat()
        for (outcome, othersLeft, celebrate) in steps {
            let result = heat.finish(outcome, othersLeft: othersLeft)
            #expect(result == celebrate)
        }
    }
}

@Suite struct HistoryTests {
    private func job(_ id: Int, _ name: String = "test", _ status: String? = "success", took: Double = 60, at: Double = 0) -> FinishedJob {
        FinishedJob(id: id, url: URL(string: "https://h/a/b/-/jobs/\(id)")!, name: name, ref: nil, projectPath: "a/b",
                    status: status, duration: took, finishedAt: Date(timeIntervalSince1970: at))
    }

    @Test func usualDurationIsTheMedianOfRecentPasses() {
        let history = [job(1, took: 100), job(2, "test", "failed", took: 1), job(3, took: 80), job(4, took: 900),
                       job(5, "lint", took: 5), job(6, took: 90), job(7, took: 85), job(8, took: 5000)]
        #expect(TimeLeft.usual(name: "test", projectPath: "a/b", in: history) == 90)
        #expect(TimeLeft.usual(name: "lint", projectPath: "a/b", in: history) == 5)
        #expect(TimeLeft.usual(name: "test", projectPath: "a/c", in: history) == nil)
        #expect(TimeLeft.usual(name: "test", projectPath: "a/b", in: [job(1, took: 10), job(2, took: 20)]) == 15)
    }

    @Test func phrases() {
        #expect(TimeLeft.phrase(elapsed: 0, usual: 300) == "about 5 min left")
        #expect(TimeLeft.phrase(elapsed: 0, usual: 60) == "about 1 min left")
        #expect(TimeLeft.phrase(elapsed: 20, usual: 60) == "about 40 s left")
        #expect(TimeLeft.phrase(elapsed: 53, usual: 60) == "about 10 s left")
        #expect(TimeLeft.phrase(elapsed: 62, usual: 60) == "almost done")
        #expect(TimeLeft.phrase(elapsed: 90, usual: 60) == "longer than usual")
    }

    @Test func countsFailuresSinceLastLook() {
        let file = URL.temporaryDirectory.appending(path: "\(UUID())/history.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        var history = JobHistory(file: file)
        for entry in [job(1, "a", "failed", at: 10), job(2, "a", "failed", at: 30), job(3, at: 40)] { history.add(entry) }
        #expect(history.failures(since: Date(timeIntervalSince1970: 20)) == 1)
        #expect(history.failures(since: Date(timeIntervalSince1970: 30)) == 0)
    }
}
