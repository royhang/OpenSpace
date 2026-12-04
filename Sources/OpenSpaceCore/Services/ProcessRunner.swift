import Foundation

/// Output captured from an executed subprocess.
public struct ProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public var stdoutString: String {
        String(data: stdout, encoding: .utf8) ?? ""
    }

    public var stderrString: String {
        String(data: stderr, encoding: .utf8) ?? ""
    }
}

/// Errors thrown by ProcessRunner.
public enum ProcessRunnerError: LocalizedError, Sendable {
    case launchFailed(executable: String, reason: String)
    case nonZeroExit(executable: String, exitCode: Int32, stderr: String)
    case timedOut(executable: String, seconds: TimeInterval)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let executable, let reason):
            return "无法启动命令 \(executable)：\(reason)"
        case .nonZeroExit(let executable, let exitCode, let stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "命令 \(executable) 退出异常（代码 \(exitCode)）"
                : "命令 \(executable) 执行失败（代码 \(exitCode)）：\(detail)"
        case .timedOut(let executable, let seconds):
            return "命令 \(executable) 执行超时（\(Int(seconds)) 秒）"
        case .cancelled:
            return "操作已取消"
        }
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) {
        self.value = value
    }

    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

/// Safe async subprocess runner that drains stdout/stderr concurrently and uses
/// `terminationHandler` to avoid `waitUntilExit()` runloop race conditions.
public struct ProcessRunner: Sendable {
    public static func run(
        executable: String,
        arguments: [String],
        currentDirectoryURL: URL? = nil,
        environment: [String: String]? = nil,
        stdinData: Data? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ProcessResult {
        try Task.checkCancellation()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let currentDirectoryURL {
            process.currentDirectoryURL = currentDirectoryURL
        }
        if let environment {
            var merged = ProcessInfo.processInfo.environment
            for (k, v) in environment {
                merged[k] = v
            }
            process.environment = merged
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdinPipe: Pipe? = stdinData != nil ? Pipe() : nil
        if let stdinPipe {
            process.standardInput = stdinPipe
        }

        let stateBox = LockedBox<(finished: Bool, timedOut: Bool)>((false, false))
        let stdoutDataBox = LockedBox<Data>(Data())
        let stderrDataBox = LockedBox<Data>(Data())

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let pipeGroup = DispatchGroup()
                pipeGroup.enter()
                pipeGroup.enter()

                let timeoutTaskBox = LockedBox<Task<Void, Never>?>(nil)

                process.terminationHandler = { proc in
                    DispatchQueue.global(qos: .userInitiated).async {
                        pipeGroup.wait()
                        timeoutTaskBox.withLock { $0?.cancel() }

                        let timedOut = stateBox.withLock { state -> Bool in
                            state.finished = true
                            return state.timedOut
                        }

                        if timedOut {
                            continuation.resume(
                                throwing: ProcessRunnerError.timedOut(
                                    executable: executable,
                                    seconds: timeout ?? 0
                                )
                            )
                            return
                        }

                        if Task.isCancelled {
                            continuation.resume(throwing: ProcessRunnerError.cancelled)
                            return
                        }

                        let outData = stdoutDataBox.withLock { $0 }
                        let errData = stderrDataBox.withLock { $0 }
                        continuation.resume(
                            returning: ProcessResult(
                                exitCode: proc.terminationStatus,
                                stdout: outData,
                                stderr: errData
                            )
                        )
                    }
                }

                do {
                    try process.run()
                } catch {
                    // Clean up entered pipeGroup entries and balance continuation
                    pipeGroup.leave()
                    pipeGroup.leave()
                    continuation.resume(
                        throwing: ProcessRunnerError.launchFailed(
                            executable: executable,
                            reason: error.localizedDescription
                        )
                    )
                    return
                }

                if let stdinPipe, let stdinData {
                    DispatchQueue.global(qos: .userInitiated).async {
                        stdinPipe.fileHandleForWriting.write(stdinData)
                        try? stdinPipe.fileHandleForWriting.close()
                    }
                }

                // Drain stdout and stderr concurrently
                DispatchQueue.global(qos: .userInitiated).async {
                    let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    stdoutDataBox.withLock { $0 = data }
                    pipeGroup.leave()
                }

                DispatchQueue.global(qos: .userInitiated).async {
                    let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    stderrDataBox.withLock { $0 = data }
                    pipeGroup.leave()
                }

                if let timeout, timeout > 0 {
                    let task = Task {
                        try? await Task.sleep(for: .seconds(timeout))
                        let shouldTerminate = stateBox.withLock { state -> Bool in
                            if state.finished { return false }
                            state.timedOut = true
                            return true
                        }
                        if shouldTerminate && process.isRunning {
                            process.terminate()
                        }
                    }
                    timeoutTaskBox.withLock { $0 = task }
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}
