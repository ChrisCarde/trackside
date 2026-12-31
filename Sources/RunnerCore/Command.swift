import Foundation

/// Runs command-line tools. Apps opened from the Dock get a minimal PATH, so
/// tools are looked up in the usual Homebrew and Docker locations. macOS's own come first there,
/// because other programs can write to Homebrew's folder.
public enum Command {
    public struct Output: Sendable {
        public let status: Int32
        public let stdout: String
        public let stderr: String
        public var succeeded: Bool { status == 0 }
    }

    public struct NotFound: Error { public let tool: String }

    private static let system = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"], added = ["/opt/homebrew/bin", "/usr/local/bin"]

    public static func path(of tool: String) -> String? {
        (system + added).map { "\($0)/\(tool)" }.first(where: FileManager.default.isExecutableFile(atPath:))
    }

    public static func run(
        _ tool: String, _ arguments: [String],
        environment: [String: String] = [:], without secrets: [String] = [], timeout: TimeInterval = 15
    ) async throws -> Output {
        guard let path = path(of: tool) else { throw NotFound(tool: tool) }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    try runBlocking(path, arguments, environment: environment, without: secrets, timeout: timeout)
                })
            }
        }
    }

    private final class Buffer: @unchecked Sendable { var data = Data() }
    private struct Running: @unchecked Sendable { let process: Process }

    private static func runBlocking(
        _ path: String, _ arguments: [String],
        environment: [String: String], without secrets: [String], timeout: TimeInterval
    ) throws -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.environment = ProcessInfo.processInfo.environment
            .filter { !secrets.contains($0.key) }
            .merging(["PATH": (added + system).joined(separator: ":")]) { $1 }
            .merging(environment) { $1 }
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()

        // Once it has ended, its number may belong to another process.
        let pid = process.processIdentifier, running = Running(process: process)
        let killer = DispatchWorkItem { if running.process.isRunning { kill(pid, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

        // Drain both pipes at once so a chatty tool can't block on a full one.
        let errors = Buffer(), group = DispatchGroup()
        let errHandle = err.fileHandleForReading
        DispatchQueue.global().async(group: group) { errors.data = errHandle.readDataToEndOfFile() }
        let output = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        killer.cancel()

        return Output(
            status: process.terminationStatus,
            stdout: String(decoding: output, as: UTF8.self),
            stderr: String(decoding: errors.data, as: UTF8.self))
    }
}
