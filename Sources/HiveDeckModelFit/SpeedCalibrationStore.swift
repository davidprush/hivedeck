import Foundation

/// Privacy-safe local calibration store for observed decode speeds.
/// Stores only numeric tokens/s values keyed by chip, model ID, quantization, and context bucket.
/// Never stores prompts, replies, or user content. Capped at 20 samples per key.
public final class SpeedCalibrationStore: @unchecked Sendable {
    public struct CalibrationKey: Codable, Hashable, Sendable {
        public let chipName: String
        public let modelID: String
        public let quantization: String
        public let contextBucket: Int

        public init(chipName: String, modelID: String, quantization: String, contextTokens: Int) {
            self.chipName = chipName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            self.modelID = modelID
            self.quantization = quantization.lowercased()
            // Bucket contexts to 4K / 8K / 16K / 32K+ so similar lengths share calibration
            if contextTokens <= 4096 {
                self.contextBucket = 4096
            } else if contextTokens <= 8192 {
                self.contextBucket = 8192
            } else if contextTokens <= 16384 {
                self.contextBucket = 16384
            } else {
                self.contextBucket = 32768
            }
        }
    }

    public struct ObservedStats: Equatable, Sendable {
        public let sampleCount: Int
        public let medianTokPerSec: Double
        public let p25TokPerSec: Double
        public let p75TokPerSec: Double
    }

    public static let maxSamplesPerKey = 20
    public static let minSamplesForBlend = 3

    private let lock = NSLock()
    private let storageURL: URL?
    private var samplesByKey: [String: [Double]] = [:]

    public init(storageURL: URL? = nil) {
        self.storageURL = storageURL
        if let url = storageURL,
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: [Double]].self, from: data) {
            self.samplesByKey = decoded
        }
    }

    private func encodeKey(_ key: CalibrationKey) -> String {
        "\(key.chipName)|\(key.modelID)|\(key.quantization)|\(key.contextBucket)"
    }

    public func record(
        chipName: String,
        modelID: String,
        quantization: String,
        contextTokens: Int,
        decodeTokPerSec: Double
    ) {
        guard decodeTokPerSec.isFinite, decodeTokPerSec > 0.1 else { return }
        let key = encodeKey(CalibrationKey(
            chipName: chipName,
            modelID: modelID,
            quantization: quantization,
            contextTokens: contextTokens
        ))
        lock.withLock {
            var arr = samplesByKey[key] ?? []
            arr.append((decodeTokPerSec * 10).rounded() / 10.0)
            if arr.count > Self.maxSamplesPerKey {
                arr.removeFirst(arr.count - Self.maxSamplesPerKey)
            }
            samplesByKey[key] = arr
            persistLocked()
        }
    }

    public func stats(
        chipName: String,
        modelID: String,
        quantization: String,
        contextTokens: Int
    ) -> ObservedStats? {
        let key = encodeKey(CalibrationKey(
            chipName: chipName,
            modelID: modelID,
            quantization: quantization,
            contextTokens: contextTokens
        ))
        return lock.withLock {
            guard let raw = samplesByKey[key], !raw.isEmpty else { return nil }
            let sorted = raw.sorted()
            let count = sorted.count
            let median = percentile(sorted, p: 0.5)
            let p25 = percentile(sorted, p: 0.25)
            let p75 = percentile(sorted, p: 0.75)
            return ObservedStats(
                sampleCount: count,
                medianTokPerSec: median,
                p25TokPerSec: p25,
                p75TokPerSec: p75
            )
        }
    }

    public var totalSampleCount: Int {
        lock.withLock { samplesByKey.values.reduce(0) { $0 + $1.count } }
    }

    public func clear() {
        lock.withLock {
            samplesByKey.removeAll()
            persistLocked()
        }
    }

    private func percentile(_ sorted: [Double], p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        if sorted.count == 1 { return sorted[0] }
        let idx = p * Double(sorted.count - 1)
        let lo = Int(floor(idx))
        let hi = Int(ceil(idx))
        if lo == hi { return sorted[lo] }
        let frac = idx - Double(lo)
        return sorted[lo] + (sorted[hi] - sorted[lo]) * frac
    }

    private func persistLocked() {
        guard let url = storageURL else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(samplesByKey) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
