import Foundation

/// Bounds pairing retries after a peer unenrolls and rebinds its listener.
public enum PairingRetryPolicy {
    public static let maxAttempts = 6
    public static let budgetSeconds: TimeInterval = 2.0

    public static func shouldRetry(_ error: Error, attempt: Int, elapsed: TimeInterval) -> Bool {
        guard attempt < maxAttempts, elapsed < budgetSeconds else { return false }
        let text = error.localizedDescription.lowercased()
        if text.contains("rejected") || text.contains("pairing code") || text.contains("fingerprint") || text.contains("signature") {
            return false
        }
        if text.contains("timed out") || text.contains("timeout") || text.contains("unreachable") {
            return false
        }
        return text.contains("connection failed") || text.contains("refused") || text.contains("connection reset")
    }
}
