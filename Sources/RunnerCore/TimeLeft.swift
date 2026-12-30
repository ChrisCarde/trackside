import Foundation

/// Guesses how long a job still needs from how long it took before.
public enum TimeLeft {
    /// The median of the last five passed runs, or nil if there are none.
    public static func usual(name: String, projectPath: String, in history: [FinishedJob]) -> TimeInterval? {
        let runs = history.lazy
            .filter { $0.status == "success" && $0.name == name && $0.projectPath == projectPath }
            .prefix(5).map(\.duration).sorted()
        guard !runs.isEmpty else { return nil }
        let middle = runs.count / 2
        return runs.count.isMultiple(of: 2) ? (runs[middle - 1] + runs[middle]) / 2 : runs[middle]
    }

    /// Rounded, because it is only a guess.
    public static func phrase(elapsed: TimeInterval, usual: TimeInterval) -> String {
        let left = usual - elapsed
        if left >= 90 { return "about \(Int((left / 60).rounded())) min left" }
        if left >= 55 { return "about 1 min left" }
        if left >= 5 { return "about \(max(10, Int((left / 10).rounded()) * 10)) s left" }
        return elapsed > usual * 1.15 + 5 ? "longer than usual" : "almost done"
    }
}
