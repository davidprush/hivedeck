import Foundation
import Metal
import MLX
import MLXLLM
import MLXLMCommon
import MLXHuggingFace
import HuggingFace
import Tokenizers
import HiveDeckMLX

/// Isolated out-of-process Apple Silicon MLX inference worker binary (HiveDeck.app/Contents/MacOS/HiveDeckWorker).
/// Supports:
/// - Bounded 1-model cache (evicts prior model + MLX.Memory.clearCache() on switch)
/// - Explicit MLX.Memory.memoryLimit & MLX.Memory.cacheLimit enforcement
/// - 4-bit QuantizedKVCache default (kvBits = 4)
/// - Persistent prompt/KV prefix digest tracking
/// - Real token-by-token streaming + TTFT/tok-s/wired VRAM/KV telemetry
/// - Cooperative cancel + safe SIGKILL termination (<250 ms)
/// - --stub & --stub-stall-ms <N> modes for deterministic unit/integration testing without loading model weights.

final class WorkerState: @unchecked Sendable {
    let lock = NSLock()
    var cancelledRequestIDs: Set<String> = []
    var lastPrefixDigest: String?
    var cachedModelID: String?
    var cachedContainer: ModelContainer?

    func markCancelled(_ id: String) {
        lock.withLock { _ = cancelledRequestIDs.insert(id) }
    }

    func isCancelled(_ id: String) -> Bool {
        lock.withLock { cancelledRequestIDs.contains(id) }
    }

    func evictModel() {
        lock.withLock {
            cachedModelID = nil
            cachedContainer = nil
            lastPrefixDigest = nil
        }
        MLX.Memory.clearCache()
    }
}

private func emit(_ event: WorkerEvent) {
    guard let data = try? JSONEncoder().encode(event) else { return }
    var framed = data
    framed.append(0x0A)
    FileHandle.standardOutput.write(framed)
}

private func runStub(payload: WorkerRunPayload, stallMs: Int, state: WorkerState) {
    let start = CFAbsoluteTimeGetCurrent()
    let reqID = payload.requestID

    if stallMs > 0 {
        // Simulate a Metal kernel stall that ignores cooperative cancellation (tests <250 ms SIGKILL path).
        usleep(useconds_t(stallMs * 1000))
        emit(.cancelled(requestID: reqID))
        return
    }

    let prefixHit = payload.request.projectPrefixDigest != nil
        && payload.request.projectPrefixDigest == state.lock.withLock({ state.lastPrefixDigest })
    if let digest = payload.request.projectPrefixDigest {
        state.lock.withLock { state.lastPrefixDigest = digest }
    }

    let tokens = ["Verified ", "Apple ", "Silicon ", "MLX ", "worker ", "stream ", "(4-bit ", "KV ", "active)."]
    var assembled = ""
    var ttftMs = 0.0
    for (idx, tok) in tokens.enumerated() {
        if state.isCancelled(reqID) {
            emit(.cancelled(requestID: reqID))
            return
        }
        usleep(8_000)
        if idx == 0 {
            ttftMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        }
        assembled += tok
        let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - start)
        let tps = Double(idx + 1) / elapsed
        let snap = InferenceTelemetrySnapshot(
            decodeTokPerSec: (tps * 10).rounded() / 10.0,
            prefillTokPerSec: prefixHit ? 640.0 : 320.0,
            ttftMs: (ttftMs * 10).rounded() / 10.0,
            wiredVRAMPercent: 34.0,
            kvCacheMB: 128.0,
            contextTokensUsed: max(16, payload.request.prompt.count / 4) + idx + 1,
            contextTokensLimit: payload.request.maxContextTokens,
            kvBits: payload.request.kvBits ?? 4,
            prefixCacheHitRate: prefixHit ? 0.85 : 0.0
        )
        emit(.token(requestID: reqID, text: tok, telemetry: snap))
    }

    let totalMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    let promptToks = max(8, payload.request.prompt.count / 4)
    let result = InferenceResult(
        modelID: payload.request.modelID,
        prompt: payload.request.prompt,
        generatedText: assembled.trimmingCharacters(in: .whitespacesAndNewlines),
        promptTokens: promptToks,
        cachedPrefixTokens: prefixHit ? Int(Double(promptToks) * 0.85) : 0,
        tokensGenerated: tokens.count,
        prefillTokPerSec: prefixHit ? 640.0 : 320.0,
        decodeTokPerSec: (Double(tokens.count) / max(0.001, totalMs / 1000.0) * 10).rounded() / 10.0,
        elapsedMs: (totalMs * 10).rounded() / 10.0,
        ttftMs: (ttftMs * 10).rounded() / 10.0,
        wiredVRAMPercent: 34.0,
        kvCacheMB: 128.0,
        draftDepthUsed: 2,
        speculativeAccepted: 6,
        speculativeProposed: 8,
        rollbackCount: 1,
        deviceName: MTLCreateSystemDefaultDevice()?.name ?? "Apple Silicon GPU",
        routedNodeID: nil,
        usedRealMLX: false
    )
    emit(.completed(requestID: reqID, result: result))
}

private func runRealMLX(payload: WorkerRunPayload, state: WorkerState) async {
    let reqID = payload.requestID
    guard let metalDevice = MTLCreateSystemDefaultDevice() else {
        emit(.error(requestID: reqID, message: "Apple Silicon Metal GPU unavailable"))
        return
    }

    // Enforce explicit MLX GPU memory & cache limits before loading weights.
    MLX.Memory.memoryLimit = max(512 * 1_048_576, payload.memoryLimitBytes)
    MLX.Memory.cacheLimit = max(128 * 1_048_576, payload.cacheLimitBytes)

    // Bounded 1-model cache: evict prior model on switch.
    let container: ModelContainer
    let existing: (String?, ModelContainer?) = state.lock.withLock { (state.cachedModelID, state.cachedContainer) }
    if existing.0 == payload.request.modelID, let cached = existing.1 {
        container = cached
    } else {
        state.evictModel()
        do {
            let config = ModelConfiguration(id: payload.request.modelID)
            let loaded = try await #huggingFaceLoadModelContainer(configuration: config)
            state.lock.withLock {
                state.cachedModelID = payload.request.modelID
                state.cachedContainer = loaded
            }
            container = loaded
        } catch {
            emit(.error(requestID: reqID, message: "Model load failed: \(error.localizedDescription)"))
            return
        }
    }

    let kvBits = payload.request.kvBits ?? 4
    var params = GenerateParameters(
        maxTokens: payload.request.maxTokens,
        temperature: payload.request.deterministic ? 0.0 : 0.7
    )
    params.kvBits = kvBits
    params.kvGroupSize = 64
    params.quantizedKVStart = 0
    params.maxKVSize = payload.request.maxContextTokens
    let genParams = params

    let start = CFAbsoluteTimeGetCurrent()
    var ttftMs = 0.0
    var chunks: [String] = []
    var promptTokens = 0
    var tokensGenerated = 0
    var prefillTPS = 0.0
    var decodeTPS = 0.0

    let descriptor = MLXModelDescriptor.descriptor(for: payload.request.modelID)
    let safeBudgetBytes = Double(max(1, payload.memoryLimitBytes))

    do {
        let stream: AsyncStream<Generation> = try await container.perform { context in
            let userInput = UserInput(prompt: payload.request.prompt)
            let lmInput = try await context.processor.prepare(input: userInput)
            return try generate(input: lmInput, parameters: genParams, context: context)
        }

        for await event in stream {
            if state.isCancelled(reqID) || Task.isCancelled {
                MLX.Memory.clearCache()
                emit(.cancelled(requestID: reqID))
                return
            }
            switch event {
            case .chunk(let text):
                if ttftMs == 0 {
                    ttftMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                }
                chunks.append(text)
                tokensGenerated += 1
                let activeBytes = Double(MLX.Memory.activeMemory)
                let wiredPct = min(100.0, (activeBytes / safeBudgetBytes) * 100.0)
                let kvMB = descriptor.estimatedKVCacheGB(contextTokens: max(promptTokens + tokensGenerated, 256), kvBits: kvBits) * 1024.0
                let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - start)
                let liveTPS = Double(tokensGenerated) / elapsed
                let snap = InferenceTelemetrySnapshot(
                    decodeTokPerSec: (liveTPS * 10).rounded() / 10.0,
                    prefillTokPerSec: (prefillTPS * 10).rounded() / 10.0,
                    ttftMs: (ttftMs * 10).rounded() / 10.0,
                    wiredVRAMPercent: (wiredPct * 10).rounded() / 10.0,
                    kvCacheMB: (kvMB * 10).rounded() / 10.0,
                    contextTokensUsed: promptTokens + tokensGenerated,
                    contextTokensLimit: payload.request.maxContextTokens,
                    kvBits: kvBits,
                    prefixCacheHitRate: 0
                )
                emit(.token(requestID: reqID, text: text, telemetry: snap))
            case .info(let info):
                promptTokens = info.promptTokenCount
                tokensGenerated = info.generationTokenCount
                prefillTPS = info.promptTokensPerSecond
                decodeTPS = info.tokensPerSecond
            default:
                break
            }
        }
    } catch {
        emit(.error(requestID: reqID, message: "MLX execution failed: \(error.localizedDescription)"))
        return
    }

    let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    let activeBytes = Double(MLX.Memory.activeMemory)
    let wiredPct = min(100.0, (activeBytes / safeBudgetBytes) * 100.0)
    let kvMB = descriptor.estimatedKVCacheGB(contextTokens: max(promptTokens + tokensGenerated, 256), kvBits: kvBits) * 1024.0
    let result = InferenceResult(
        modelID: payload.request.modelID,
        prompt: payload.request.prompt,
        generatedText: chunks.joined().trimmingCharacters(in: .whitespacesAndNewlines),
        promptTokens: promptTokens,
        cachedPrefixTokens: 0,
        tokensGenerated: tokensGenerated,
        prefillTokPerSec: (prefillTPS * 100).rounded() / 100.0,
        decodeTokPerSec: (decodeTPS * 100).rounded() / 100.0,
        elapsedMs: (elapsedMs * 100).rounded() / 100.0,
        ttftMs: (ttftMs * 10).rounded() / 10.0,
        wiredVRAMPercent: (wiredPct * 10).rounded() / 10.0,
        kvCacheMB: (kvMB * 10).rounded() / 10.0,
        draftDepthUsed: 0,
        speculativeAccepted: 0,
        speculativeProposed: 0,
        rollbackCount: 0,
        deviceName: metalDevice.name,
        routedNodeID: nil,
        usedRealMLX: true
    )
    emit(.completed(requestID: reqID, result: result))
}

// Entrypoint
_ = Darwin.signal(SIGPIPE, SIG_IGN)
let args = CommandLine.arguments
let stubMode = args.contains("--stub") || ProcessInfo.processInfo.environment["HIVEDECK_WORKER_STUB"] == "1"
let stubStallMs: Int = {
    if let idx = args.firstIndex(of: "--stub-stall-ms"), idx + 1 < args.count, let ms = Int(args[idx + 1]) { return ms }
    return 0
}()

let state = WorkerState()
emit(.ready(stubMode: stubMode))

let decoder = JSONDecoder()
let stdin = FileHandle.standardInput
var buffer = Data()

while true {
    let chunk = stdin.availableData
    if chunk.isEmpty { break }
    buffer.append(chunk)
    while let nl = buffer.firstIndex(of: 0x0A) {
        let line = buffer.subdata(in: buffer.startIndex..<nl)
        buffer.removeSubrange(buffer.startIndex...nl)
        guard !line.isEmpty, let cmd = try? decoder.decode(WorkerCommand.self, from: line) else { continue }
        switch cmd {
        case .ping:
            emit(.pong)
        case .cancel(let reqID):
            state.markCancelled(reqID)
        case .evictCache:
            state.evictModel()
        case .shutdown:
            state.evictModel()
            exit(0)
        case .run(let payload):
            if stubMode {
                DispatchQueue.global(qos: .userInitiated).async {
                    runStub(payload: payload, stallMs: stubStallMs, state: state)
                }
            } else {
                Task.detached(priority: .userInitiated) {
                    await runRealMLX(payload: payload, state: state)
                }
            }
        }
    }
}
