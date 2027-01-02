import Foundation

/// Output and cleanup rules for the real-turn launch mode.
public enum RealTurnOutputPolicy {
    /// Refuse to replace a file that already exists.
    public static func canWrite(to path: String, fileManager: FileManager = .default) -> Bool {
        !fileManager.fileExists(atPath: path)
    }

    /// Removes the throwaway real-turn directory, including the private key stored there.
    public static func removeTemporaryDirectory(_ url: URL?, fileManager: FileManager = .default) {
        guard let url, url.lastPathComponent.hasPrefix("hivedeck-real-turn-") else { return }
        try? fileManager.removeItem(at: url)
    }
}
