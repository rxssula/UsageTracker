import Darwin
import Foundation

/// Runs a short-lived helper process and returns its output, bounded in time and size.
///
/// Worst case is roughly `timeout + 3.5` seconds: SIGTERM at `timeout`, SIGKILL one
/// second later, a hard stop of the read loop 1.5 seconds after SIGTERM, then up to
/// 2 seconds of exit polling. Output is read through a non-blocking descriptor, so no
/// read can block, and the continuation resumes exactly once.
enum ProcessRunner {
    struct Output: Sendable {
        let status: Int32
        let stdout: Data
        let timedOut: Bool
        let overflowed: Bool
    }

    enum Failure: Error {
        case launch
    }

    static func run(
        _ executable: String,
        arguments: [String],
        timeout: TimeInterval,
        stdoutLimit: Int = 1_000_000
    ) async throws -> Output {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try runBlocking(
                        executable,
                        arguments: arguments,
                        timeout: timeout,
                        stdoutLimit: stdoutLimit
                    ))
                } catch {
                    continuation.resume(throwing: Failure.launch)
                }
            }
        }
    }

    private static func runBlocking(
        _ executable: String,
        arguments: [String],
        timeout: TimeInterval,
        stdoutLimit: Int
    ) throws -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe

        do {
            try process.run()
        } catch {
            throw Failure.launch
        }

        let descriptor = pipe.fileHandleForReading.fileDescriptor
        let flags = fcntl(descriptor, F_GETFL)
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)

        var collected = Data()
        var overflowed = false
        var timedOut = false
        var terminatedAt: Date?
        var killed = false
        let deadline = Date().addingTimeInterval(timeout)
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)

        while true {
            let now = Date()
            if terminatedAt == nil, now >= deadline {
                timedOut = true
                if process.isRunning { process.terminate() }
                terminatedAt = now
            } else if let terminatedAt {
                let elapsed = now.timeIntervalSince(terminatedAt)
                if !killed, elapsed > 1, process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                    killed = true
                }
                // SIGTERM grace (1 s), SIGKILL, then a short drain window.
                if elapsed > 1.5 {
                    break
                }
            }

            let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }

            if count > 0 {
                if collected.count + count > stdoutLimit {
                    // Runaway producer: keep draining (and discarding) so it can reach
                    // EOF, but stop the process instead of buffering without bound.
                    overflowed = true
                    if terminatedAt == nil {
                        if process.isRunning { process.terminate() }
                        terminatedAt = now
                    }
                } else if !overflowed {
                    collected.append(contentsOf: buffer[0..<count])
                }
            } else if count == 0 {
                break
            } else if errno != EAGAIN, errno != EINTR {
                break
            } else {
                usleep(20_000)
            }
        }

        // Never block on waitUntilExit: poll with a hard cap instead.
        let waitDeadline = Date().addingTimeInterval(2)
        while process.isRunning, Date() < waitDeadline {
            usleep(20_000)
        }
        let status = process.isRunning ? -1 : process.terminationStatus

        return Output(status: status, stdout: collected, timedOut: timedOut, overflowed: overflowed)
    }
}
