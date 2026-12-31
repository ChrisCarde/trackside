import Foundation

/// Checks whether the Docker engine answers.
public enum DockerGuard {
    /// The Docker socket: `DOCKER_HOST` if it names one, else Docker Desktop's, else the system one.
    public static func socketPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let override = environment["TRACKSIDE_DOCKER_SOCKET"] { return override }
        if let host = environment["DOCKER_HOST"], host.hasPrefix("unix://") { return String(host.dropFirst(7)) }
        let desktop = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".docker/run/docker.sock").path()
        return FileManager.default.fileExists(atPath: desktop) ? desktop : "/var/run/docker.sock"
    }

    /// Asks the Docker engine `/_ping`. True only when it answers OK.
    public static func ping(socket path: String = socketPath(), timeout: TimeInterval = 2) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: pingBlocking(path, timeout: timeout))
            }
        }
    }

    private static func pingBlocking(_ path: String, timeout: TimeInterval) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var time = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout.truncatingRemainder(dividingBy: 1)) * 1e6))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return false }

        let request = Array("GET /_ping HTTP/1.0\r\nHost: docker\r\n\r\n".utf8)
        guard write(fd, request, request.count) == request.count else { return false }
        var response = [UInt8](repeating: 0, count: 512), total = 0
        while total < response.count {
            let count = response.withUnsafeMutableBytes { read(fd, $0.baseAddress! + total, $0.count - total) }
            if count <= 0 { break }
            total += count
        }
        return isOK(String(decoding: response[..<total], as: UTF8.self))
    }

    static func isOK(_ response: String) -> Bool {
        response.hasPrefix("HTTP/1.") && response.split(separator: "\r\n").first?.contains(" 200 ") == true
            && response.hasSuffix("OK")
    }
}
