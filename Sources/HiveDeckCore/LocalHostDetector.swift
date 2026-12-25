import Foundation
import Darwin

public struct LocalHostInfo: Sendable, Equatable {
    public let displayName: String
    public let chipName: String
    public let memoryTotalGB: Double
    public let modelIdentifier: String

    public init(displayName: String, chipName: String, memoryTotalGB: Double, modelIdentifier: String) {
        self.displayName = displayName
        self.chipName = chipName
        self.memoryTotalGB = memoryTotalGB
        self.modelIdentifier = modelIdentifier
    }
}

public enum LocalHostDetector {
    public static func detect() -> LocalHostInfo {
        let rawHost = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let cleanName = rawHost.replacingOccurrences(of: ".local", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = cleanName.isEmpty ? "Local Mac" : cleanName

        let chip = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let modelID = sysctlString("hw.model") ?? "Mac"
        let memBytes = ProcessInfo.processInfo.physicalMemory
        let memGB = (Double(memBytes) / 1_073_741_824.0).rounded()

        return LocalHostInfo(
            displayName: displayName,
            chipName: chip,
            memoryTotalGB: max(8, memGB),
            modelIdentifier: modelID
        )
    }

    private static func sysctlString(_ name: String) -> String? {
        var size: Int = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
