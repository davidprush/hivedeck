import Foundation
import Darwin

public enum WorkerCommand: Codable, Sendable {
    case ping
    case run(WorkerRunPayload)
    case cancel(requestID: String)
    case evictCache
    case shutdown
}

public struct WorkerRunPayload: Codable, Sendable {
    public let requestID: String
    public let request: InferenceRequest
    public let memoryLimitBytes: Int
    public let cacheLimitBytes: Int

    public init(requestID: String, request: InferenceRequest, memoryLimitBytes: Int, cacheLimitBytes: Int) {
        self.requestID = requestID
        self.request = request
        self.memoryLimitBytes = memoryLimitBytes
        self.cacheLimitBytes = cacheLimitBytes
    }
}

public enum WorkerEvent: Codable, Sendable {
    case ready(stubMode: Bool)
    case pong
    case token(requestID: String, text: String, telemetry: InferenceTelemetrySnapshot)
    case completed(requestID: String, result: InferenceResult)
    case cancelled(requestID: String)
    case error(requestID: String?, message: String)
}

/// Accumulates worker stderr independently of the live stdout stream.
private final class WorkerStderrCapture: @unchecked Sendable {
    private let lock = NSLock()
    private let done = DispatchGroup()
    private var data = Data()
    private var finished = false

    init(_ pipe: Pipe) {
        done.enter()
        let handle = pipe.fileHandleForReading
        handle.readabilityHandler = { [self] handle in
            lock.withLock {
                guard !finished else { return }
                let chunk = handle.availableData
                if chunk.isEmpty {
                    finished = true
                    handle.readabilityHandler = nil
                    done.leave()
                } else {
                    data.append(chunk)
                }
            }
        }
    }

    func finish() -> Data {
        done.wait()
        return lock.withLock { data }
    }
}

private final class WorkerStreamWatchdogState: @unchecked Sendable {
    private let lock = NSLock()
    private var receivedFirstToken = false
    private var streamFinished = false

    func markFirstToken() {
        lock.withLock { receivedFirstToken = true }
    }

    func hasReceivedFirstToken() -> Bool {
        lock.withLock { receivedFirstToken }
    }

    /// Transitions streamFinished from false -> true; returns true if this caller won the transition.
    func tryFinish() -> Bool {
        lock.withLock {
            if streamFinished { return false }
            streamFinished = true
            return true
        }
    }
}

/// Manages an isolated out-of-process HiveDeckWorker helper binary over line-delimited JSON IPC.
/// Guarantees <250 ms cancellation via cooperative cancel followed by immediate SIGKILL if Metal stalls.
public final class HiveDeckWorkerClient: @unchecked Sendable {
    private let lock = NSLock()
    private let executableURL: URL?
    private let extraArguments: [String]
    public let firstTokenTimeoutSeconds: TimeInterval
    public let overallTimeoutSeconds: TimeInterval
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var activeRequestID: String?
    private var activeContinuation: AsyncThrowingStream<InferenceStreamEvent, Error>.Continuation?
    private var cancelRequested = false
    private var timeoutErrorMessage: String?

    public init(
        executableURL: URL? = nil,
        extraArguments: [String] = [],
        firstTokenTimeoutSeconds: TimeInterval = 90.0,
        overallTimeoutSeconds: TimeInterval = 300.0
    ) {
        _ = Darwin.signal(SIGPIPE, SIG_IGN)
        self.executableURL = executableURL
        self.extraArguments = extraArguments
        self.firstTokenTimeoutSeconds = firstTokenTimeoutSeconds
        self.overallTimeoutSeconds = overallTimeoutSeconds
    }

    public static func resolveBundledWorkerURL() -> URL? {
        if let envPath = ProcessInfo.processInfo.environment["HIVEDECK_WORKER_PATH"], !envPath.isEmpty {
            let url = URL(fileURLWithPath: envPath)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let candidate = execDir.appendingPathComponent("HiveDeckWorker")
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
            let macOSCandidate = execDir.deletingLastPathComponent().appendingPathComponent("MacOS/HiveDeckWorker")
            if FileManager.default.isExecutableFile(atPath: macOSCandidate.path) { return macOSCandidate }
        }
        if let arg0 = CommandLine.arguments.first {
            let dir = URL(fileURLWithPath: arg0).deletingLastPathComponent()
            let sibling = dir.appendingPathComponent("HiveDeckWorker")
            if FileManager.default.isExecutableFile(atPath: sibling.path) { return sibling }
            let macOSCandidate = dir.deletingLastPathComponent().appendingPathComponent("MacOS/HiveDeckWorker")
            if FileManager.default.isExecutableFile(atPath: macOSCandidate.path) { return macOSCandidate }
        }
        return nil
    }

    public var isWorkerAvailable: Bool {
        (executableURL ?? Self.resolveBundledWorkerURL()) != nil
    }

    public func streamInference(
        request: InferenceRequest,
        memoryLimitBytes: Int,
        cacheLimitBytes: Int
    ) -> AsyncThrowingStream<InferenceStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let requestID = UUID().uuidString
            guard let workerURL = self.executableURL ?? Self.resolveBundledWorkerURL() else {
                continuation.finish(throwing: MLXRuntimeError.executionFailed("HiveDeckWorker binary not found"))
                return
            }

            let proc = Process()
            proc.executableURL = workerURL
            proc.arguments = self.extraArguments
            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            proc.standardInput = stdinPipe
            proc.standardOutput = stdoutPipe
            proc.standardError = stderrPipe

            self.lock.withLock {
                self.terminateLocked(forceKill: true)
                self.process = proc
                self.stdinHandle = stdinPipe.fileHandleForWriting
                self.activeRequestID = requestID
                self.activeContinuation = continuation
                self.cancelRequested = false
                self.timeoutErrorMessage = nil
            }

            let watchdog = WorkerStreamWatchdogState()

            let firstTokenTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
            let overallTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
            let cancelTimers: @Sendable () -> Void = {
                firstTokenTimer.cancel()
                overallTimer.cancel()
            }

            continuation.onTermination = { [weak self] _ in
                cancelTimers()
                // Only cancel the worker if this specific request was still active (not already completed normally).
                guard watchdog.tryFinish() else { return }
                let stillThisRequest = self?.lock.withLock { self?.activeRequestID == requestID } ?? false
                if stillThisRequest {
                    _ = self?.cancelActive(graceMs: 35)
                }
            }

            do {
                try proc.run()
            } catch {
                self.lock.withLock {
                    self.process = nil
                    self.stdinHandle = nil
                    self.activeContinuation = nil
                    self.activeRequestID = nil
                }
                continuation.finish(throwing: MLXRuntimeError.executionFailed("Failed to launch HiveDeckWorker: (error.localizedDescription)"))
                return
            }

            let stderrCapture = WorkerStderrCapture(stderrPipe)

            let triggerTimeout: @Sendable (String) -> Void = { [weak self] message in
                let shouldFire = watchdog.tryFinish()
                guard shouldFire else { return }
                cancelTimers()
                self?.lock.withLock {
                    self?.timeoutErrorMessage = message
                }
                if proc.isRunning, proc.processIdentifier > 0 {
                    _ = Darwin.kill(proc.processIdentifier, SIGKILL)
                }
                let contToFinish: AsyncThrowingStream<InferenceStreamEvent, Error>.Continuation? = self?.lock.withLock {
                    let cont = self?.activeContinuation
                    self?.activeContinuation = nil
                    if self?.process === proc {
                        self?.process = nil
                        self?.stdinHandle = nil
                        self?.activeRequestID = nil
                    }
                    return cont
                }
                contToFinish?.finish(throwing: MLXRuntimeError.executionFailed(message))
            }

            if self.firstTokenTimeoutSeconds > 0 {
                firstTokenTimer.schedule(deadline: .now() + self.firstTokenTimeoutSeconds)
                firstTokenTimer.setEventHandler {
                    let alreadyGotToken = watchdog.hasReceivedFirstToken()
                    if !alreadyGotToken {
                        triggerTimeout(String(format: "HiveDeckWorker timed out waiting for first token after %.1fs", self.firstTokenTimeoutSeconds))
                    }
                }
                firstTokenTimer.resume()
            } else {
                firstTokenTimer.cancel()
            }

            if self.overallTimeoutSeconds > 0 {
                overallTimer.schedule(deadline: .now() + self.overallTimeoutSeconds)
                overallTimer.setEventHandler {
                    triggerTimeout(String(format: "HiveDeckWorker exceeded overall timeout of %.1fs", self.overallTimeoutSeconds))
                }
                overallTimer.resume()
            } else {
                overallTimer.cancel()
            }

            let payload = WorkerRunPayload(
                requestID: requestID,
                request: request,
                memoryLimitBytes: memoryLimitBytes,
                cacheLimitBytes: cacheLimitBytes
            )
            self.sendLockedCommand(.run(payload), handle: stdinPipe.fileHandleForWriting)

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let reader = stdoutPipe.fileHandleForReading
                var buffer = Data()
                let decoder = JSONDecoder()

                while true {
                    let chunk = reader.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let nl = buffer.firstIndex(of: 0x0A) {
                        let line = buffer.subdata(in: buffer.startIndex..<nl)
                        buffer.removeSubrange(buffer.startIndex...nl)
                        guard !line.isEmpty else { continue }
                        if let event = try? decoder.decode(WorkerEvent.self, from: line) {
                            switch event {
                            case .ready, .pong:
                                break
                            case .token(_, let text, let telemetry):
                                watchdog.markFirstToken()
                                firstTokenTimer.cancel()
                                continuation.yield(.token(text, telemetry))
                            case .completed(_, let result):
                                _ = watchdog.tryFinish()
                                cancelTimers()
                                continuation.yield(.completed(result))
                                continuation.finish()
                                self?.cleanupProcess(proc)
                                return
                            case .cancelled:
                                _ = watchdog.tryFinish()
                                cancelTimers()
                                continuation.finish(throwing: MLXRuntimeError.cancelled)
                                self?.cleanupProcess(proc)
                                return
                            case .error(_, let msg):
                                _ = watchdog.tryFinish()
                                cancelTimers()
                                continuation.finish(throwing: MLXRuntimeError.executionFailed(msg))
                                self?.cleanupProcess(proc)
                                return
                            }
                        }
                    }
                }

                let alreadyHandled = !watchdog.tryFinish()
                cancelTimers()
                if !alreadyHandled {
                    let (wasCancelled, timeoutMsg) = self?.lock.withLock {
                        (self?.cancelRequested ?? false, self?.timeoutErrorMessage)
                    } ?? (false, nil)
                    if let timeoutMsg {
                        continuation.finish(throwing: MLXRuntimeError.executionFailed(timeoutMsg))
                    } else if wasCancelled {
                        continuation.finish(throwing: MLXRuntimeError.cancelled)
                    } else {
                        let errData = stderrCapture.finish()
                        let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        continuation.finish(throwing: MLXRuntimeError.executionFailed(errStr.isEmpty ? "HiveDeckWorker exited unexpectedly" : errStr))
                    }
                }
                self?.cleanupProcess(proc)
            }
        }
    }

    /// Cancels active worker inference cooperatively and hard-terminates via SIGKILL if Metal stalls.
    /// Returns elapsed cancellation latency in milliseconds.
    @discardableResult
    public func cancelActive(graceMs: Int = 35) -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        let snapshot: (Process?, FileHandle?, String?, AsyncThrowingStream<InferenceStreamEvent, Error>.Continuation?) = lock.withLock {
            cancelRequested = true
            let snap = (process, stdinHandle, activeRequestID, activeContinuation)
            return snap
        }

        if let reqID = snapshot.2, let handle = snapshot.1 {
            sendLockedCommand(.cancel(requestID: reqID), handle: handle)
        }

        if let proc = snapshot.0, proc.isRunning {
            let deadline = CFAbsoluteTimeGetCurrent() + Double(max(5, graceMs)) / 1000.0
            while proc.isRunning && CFAbsoluteTimeGetCurrent() < deadline {
                usleep(3_000)
            }
            if proc.isRunning {
                let pid = proc.processIdentifier
                if pid > 0 {
                    _ = Darwin.kill(pid, SIGKILL)
                }
                proc.terminate()
                let killDeadline = CFAbsoluteTimeGetCurrent() + 0.12
                while proc.isRunning && CFAbsoluteTimeGetCurrent() < killDeadline {
                    usleep(2_000)
                }
            }
        }

        let contToCancel: AsyncThrowingStream<InferenceStreamEvent, Error>.Continuation? = lock.withLock {
            let cont = activeContinuation
            activeContinuation = nil
            process = nil
            stdinHandle = nil
            activeRequestID = nil
            return cont
        }
        contToCancel?.finish(throwing: MLXRuntimeError.cancelled)
        return (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    }

    private func cleanupProcess(_ proc: Process) {
        lock.withLock {
            if process === proc {
                process = nil
                stdinHandle = nil
                activeRequestID = nil
                activeContinuation = nil
            }
        }
        if proc.isRunning {
            let pid = proc.processIdentifier
            if pid > 0 { _ = Darwin.kill(pid, SIGKILL) }
        }
    }

    private func terminateLocked(forceKill: Bool) {
        guard let proc = process else { return }
        if proc.isRunning {
            if forceKill && proc.processIdentifier > 0 {
                _ = Darwin.kill(proc.processIdentifier, SIGKILL)
            } else {
                proc.terminate()
            }
        }
        process = nil
        stdinHandle = nil
        activeRequestID = nil
    }

    private func sendLockedCommand(_ command: WorkerCommand, handle: FileHandle) {
        guard let data = try? JSONEncoder().encode(command) else { return }
        var framed = data
        framed.append(0x0A)
        try? handle.write(contentsOf: framed)
    }
}
