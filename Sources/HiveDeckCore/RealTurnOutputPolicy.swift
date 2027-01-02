import Foundation
import Darwin

/// Output and cleanup rules for the real-turn launch mode.
public enum RealTurnOutputPolicy {
    /// True when nothing exists at the path, including a dangling symbolic link.
    public static func canWrite(to path: String, fileManager: FileManager = .default) -> Bool {
        var info = stat()
        return lstat(path, &info) != 0
    }

    /// Creates the file exclusively and does not follow a symbolic link.
    /// Returns false if the path already exists, including as a dangling symlink.
    @discardableResult
    public static func writeExclusive(_ data: Data, to path: String) -> Bool {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return true }
            var written = 0
            while written < buffer.count {
                let n = write(fd, base.advanced(by: written), buffer.count - written)
                if n <= 0 { return false }
                written += n
            }
            return true
        }
    }

    /// Removes the throwaway real-turn directory, including the private key stored there.
    public static func removeTemporaryDirectory(_ url: URL?, fileManager: FileManager = .default) {
        guard let url, url.lastPathComponent.hasPrefix("hivedeck-real-turn-") else { return }
        try? fileManager.removeItem(at: url)
    }

    /// True when the Hugging Face hub cache has a snapshot for this model id.
    public static func cachedModelExists(
        _ modelID: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        var roots: [URL] = []
        if let hub = environment["HF_HUB_CACHE"], !hub.isEmpty {
            roots.append(URL(fileURLWithPath: hub, isDirectory: true))
        }
        if let hf = environment["HF_HOME"], !hf.isEmpty {
            roots.append(URL(fileURLWithPath: hf, isDirectory: true).appendingPathComponent("hub", isDirectory: true))
        }
        roots.append(home.appendingPathComponent(".cache/huggingface/hub", isDirectory: true))
        let folder = "models--" + modelID.replacingOccurrences(of: "/", with: "--")
        for root in roots {
            let snapshots = root.appendingPathComponent(folder).appendingPathComponent("snapshots")
            if let entries = try? FileManager.default.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil),
               entries.contains(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("config.json").path) }) {
                return true
            }
        }
        return false
    }
}
