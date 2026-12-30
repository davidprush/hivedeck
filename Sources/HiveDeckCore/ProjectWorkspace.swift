import Foundation
import CryptoKit

public enum WorkspaceAccessMode: String, Codable, CaseIterable, Equatable, Sendable {
    case readOnly = "Read-Only"
    case readWrite = "Read-Write"
}

public enum WorkspaceError: Error, LocalizedError, Equatable, Sendable {
    case noWorkspaceOpen
    case pathOutsideWorkspace(String)
    case protectedPath(String)
    case writeDisabledReadOnly
    case fileNotFound(String)
    case patchNotFound(String)
    case snapshotMissing(String)
    case commandNotFound(String)
    case commandRejected(String)
    case commandExecutionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noWorkspaceOpen: return "No project workspace folder is currently open."
        case .pathOutsideWorkspace(let p): return "Path escapes workspace boundary: \(p)"
        case .protectedPath(let p): return "Protected secret/git/ignored path blocked: \(p)"
        case .writeDisabledReadOnly: return "Workspace is in Read-Only mode. Switch to Read-Write to apply patches."
        case .fileNotFound(let p): return "File not found in workspace: \(p)"
        case .patchNotFound(let id): return "Proposed patch not found: \(id)"
        case .snapshotMissing(let id): return "No undo snapshot available for patch: \(id)"
        case .commandNotFound(let id): return "Pending command not found: \(id)"
        case .commandRejected(let reason): return "Command blocked: \(reason)"
        case .commandExecutionFailed(let msg): return "Command execution failed: \(msg)"
        }
    }
}

public struct WorkspaceTreeEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: String { relativePath }
    public let relativePath: String
    public let isDirectory: Bool
    public let sizeBytes: Int64

    public init(relativePath: String, isDirectory: Bool, sizeBytes: Int64) {
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
    }
}

public struct WorkspaceSearchHit: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(relativePath):\(lineNumber)" }
    public let relativePath: String
    public let lineNumber: Int
    public let lineText: String

    public init(relativePath: String, lineNumber: Int, lineText: String) {
        self.relativePath = relativePath
        self.lineNumber = lineNumber
        self.lineText = lineText
    }
}

public struct WorkspaceSnapshot: Codable, Equatable, Sendable {
    public let patchID: String
    public let relativePath: String
    public let existedBefore: Bool
    public let originalBytesBase64: String
    public let originalSHA256: String
    public let createdAt: Date

    public init(patchID: String, relativePath: String, existedBefore: Bool, originalData: Data, createdAt: Date = Date()) {
        self.patchID = patchID
        self.relativePath = relativePath
        self.existedBefore = existedBefore
        self.originalBytesBase64 = originalData.base64EncodedString()
        self.originalSHA256 = SHA256.hash(data: originalData).map { String(format: "%02x", $0) }.joined()
        self.createdAt = createdAt
    }

    public var originalData: Data {
        Data(base64Encoded: originalBytesBase64) ?? Data()
    }
}

public struct ProposedPatch: Identifiable, Codable, Equatable, Sendable {
    public enum Status: String, Codable, Equatable, Sendable {
        case pending = "PENDING"
        case approved = "APPLIED"
        case rejected = "REJECTED"
        case undone = "UNDONE"
    }

    public let id: String
    public let relativePath: String
    public let summary: String
    public let originalContent: String
    public let proposedContent: String
    public let unifiedDiff: String
    public var status: Status
    public var hasUndoSnapshot: Bool

    public init(
        id: String = UUID().uuidString,
        relativePath: String,
        summary: String,
        originalContent: String,
        proposedContent: String,
        unifiedDiff: String,
        status: Status = .pending,
        hasUndoSnapshot: Bool = false
    ) {
        self.id = id
        self.relativePath = relativePath
        self.summary = summary
        self.originalContent = originalContent
        self.proposedContent = proposedContent
        self.unifiedDiff = unifiedDiff
        self.status = status
        self.hasUndoSnapshot = hasUndoSnapshot
    }
}

public struct PendingCommandRequest: Identifiable, Codable, Equatable, Sendable {
    public enum Status: String, Codable, Equatable, Sendable {
        case pendingApproval = "NEEDS APPROVAL"
        case completed = "COMPLETED"
        case rejected = "REJECTED"
        case failed = "FAILED"
    }

    public let id: String
    public let executable: String
    public let arguments: [String]
    public let reason: String
    public var status: Status
    public var exitCode: Int32?
    public var stdout: String
    public var stderr: String

    public var displayCommand: String {
        ([executable] + arguments).joined(separator: " ")
    }

    public init(
        id: String = UUID().uuidString,
        executable: String,
        arguments: [String],
        reason: String,
        status: Status = .pendingApproval,
        exitCode: Int32? = nil,
        stdout: String = "",
        stderr: String = ""
    ) {
        self.id = id
        self.executable = executable
        self.arguments = arguments
        self.reason = reason
        self.status = status
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum UnifiedDiffBuilder {
    public static func build(relativePath: String, original: String, proposed: String) -> String {
        let oldLines = original.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let newLines = proposed.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var out: [String] = [
            "--- a/\(relativePath)",
            "+++ b/\(relativePath)",
            "@@ -1,\(oldLines.count) +1,\(newLines.count) @@"
        ]
        var i = 0
        var j = 0
        while i < oldLines.count || j < newLines.count {
            if i < oldLines.count && j < newLines.count && oldLines[i] == newLines[j] {
                out.append(" " + oldLines[i])
                i += 1
                j += 1
            } else {
                // Find next matching line within a small lookahead window.
                var foundOld: Int?
                var foundNew: Int?
                outer: for delta in 1...6 {
                    if i + delta < oldLines.count && j < newLines.count && oldLines[i + delta] == newLines[j] {
                        foundOld = i + delta
                        foundNew = j
                        break outer
                    }
                    if j + delta < newLines.count && i < oldLines.count && oldLines[i] == newLines[j + delta] {
                        foundOld = i
                        foundNew = j + delta
                        break outer
                    }
                }
                if let fo = foundOld, let fn = foundNew {
                    while i < fo { out.append("-" + oldLines[i]); i += 1 }
                    while j < fn { out.append("+" + newLines[j]); j += 1 }
                } else {
                    if i < oldLines.count { out.append("-" + oldLines[i]); i += 1 }
                    if j < newLines.count { out.append("+" + newLines[j]); j += 1 }
                }
            }
        }
        return out.joined(separator: "\n")
    }
}

public struct WorkspaceSecurityPolicy: Sendable {
    public let rootURL: URL
    public let gitignorePatterns: [String]

    public init(rootURL: URL) {
        self.rootURL = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        let giURL = self.rootURL.appendingPathComponent(".gitignore")
        if let raw = try? String(contentsOf: giURL, encoding: .utf8) {
            self.gitignorePatterns = raw
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("!") }
        } else {
            self.gitignorePatterns = []
        }
    }

    public func validateAndResolve(relativePath: String) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/") else {
            throw WorkspaceError.pathOutsideWorkspace(relativePath)
        }
        let candidate = rootURL.appendingPathComponent(trimmed).standardizedFileURL
        let resolved = FileManager.default.fileExists(atPath: candidate.path)
            ? candidate.resolvingSymlinksInPath()
            : candidate.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(candidate.lastPathComponent)

        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        guard resolved.path == rootURL.path || resolved.path.hasPrefix(rootPrefix) else {
            throw WorkspaceError.pathOutsideWorkspace(relativePath)
        }

        let rel = String(resolved.path.dropFirst(rootPrefix.count))
        if isProtected(relativePath: rel) {
            throw WorkspaceError.protectedPath(rel)
        }
        return resolved
    }

    public func isProtected(relativePath: String) -> Bool {
        let normalized = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalized.isEmpty { return false }
        let parts = normalized.split(separator: "/").map(String.init)
        let lowerParts = parts.map { $0.lowercased() }
        let last = lowerParts.last ?? ""

        // Always block .git directory and secret/credential/env files.
        if lowerParts.contains(".git") { return true }
        if last == ".env" || last.hasPrefix(".env.") || last.hasSuffix(".env") { return true }
        if last.hasSuffix(".pem") || last.hasSuffix(".key") || last.hasSuffix(".p12") || last.hasSuffix(".mobileprovision") { return true }
        if last.hasPrefix("id_rsa") || last.hasPrefix("id_ed25519") || last.contains("authorized_keys") { return true }
        if last.contains("secret") || last.contains("credential") || last == ".npmrc" || last == ".netrc" { return true }

        // Respect .gitignore patterns (directory, prefix, suffix, glob).
        for pat in gitignorePatterns {
            let clean = pat.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if clean.isEmpty { continue }
            if normalized == clean || normalized.hasPrefix(clean + "/") || parts.contains(clean) {
                return true
            }
            if clean.hasPrefix("*.") {
                let ext = String(clean.dropFirst(1))
                if last.hasSuffix(ext.lowercased()) { return true }
            }
        }
        return false
    }
}

/// Manages a scoped local project folder with security-scoped bookmarks, Read-Only/Read-Write toggle,
/// secret/.gitignore protection, inline unified diff approval + One-Click Undo snapshots, and gated run_cmd.
public final class ProjectWorkspaceManager: @unchecked Sendable {
    private let lock = NSLock()
    private let defaultsKey: String
    private var rootURL: URL?
    private var securityScopedActive = false
    private var policy: WorkspaceSecurityPolicy?
    private var accessModeStorage: WorkspaceAccessMode = .readOnly
    private var patchesStorage: [ProposedPatch] = []
    private var snapshotsStorage: [String: WorkspaceSnapshot] = [:]
    private var commandsStorage: [PendingCommandRequest] = []

    public init(defaultsKey: String = "com.hivedeck.workspace.bookmark") {
        self.defaultsKey = defaultsKey
    }

    public var currentRootURL: URL? { lock.withLock { rootURL } }
    public var accessMode: WorkspaceAccessMode {
        get { lock.withLock { accessModeStorage } }
        set { lock.withLock { accessModeStorage = newValue } }
    }
    public var proposedPatches: [ProposedPatch] { lock.withLock { patchesStorage } }
    public var pendingCommands: [PendingCommandRequest] { lock.withLock { commandsStorage } }

    public func openWorkspace(url: URL, persistBookmark: Bool = true) throws {
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkspaceError.fileNotFound(canonical.path)
        }
        lock.withLock {
            if securityScopedActive, let old = rootURL {
                old.stopAccessingSecurityScopedResource()
                securityScopedActive = false
            }
            rootURL = canonical
            policy = WorkspaceSecurityPolicy(rootURL: canonical)
            patchesStorage = []
            snapshotsStorage = [:]
            commandsStorage = []
        }
        if persistBookmark {
            if let data = try? canonical.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(data, forKey: defaultsKey)
            }
        }
    }

    @discardableResult
    public func restorePersistedBookmark() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        let started = url.startAccessingSecurityScopedResource()
        do {
            try openWorkspace(url: url, persistBookmark: stale)
            lock.withLock { securityScopedActive = started }
            return url
        } catch {
            if started { url.stopAccessingSecurityScopedResource() }
            return nil
        }
    }

    public func closeWorkspace() {
        lock.withLock {
            if securityScopedActive, let old = rootURL {
                old.stopAccessingSecurityScopedResource()
            }
            securityScopedActive = false
            rootURL = nil
            policy = nil
            patchesStorage = []
            snapshotsStorage = [:]
            commandsStorage = []
        }
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    public func listTree(maxDepth: Int = 4, limit: Int = 250) throws -> [WorkspaceTreeEntry] {
        guard let (root, pol) = lock.withLock({ (rootURL, policy) }) as? (URL, WorkspaceSecurityPolicy) else {
            throw WorkspaceError.noWorkspaceOpen
        }
        let fm = FileManager.default
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        var entries: [WorkspaceTreeEntry] = []

        func walk(_ dir: URL, depth: Int) {
            guard depth <= maxDepth, entries.count < limit else { return }
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: []) else { return }
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard entries.count < limit else { break }
                let resolved = item.standardizedFileURL.resolvingSymlinksInPath()
                guard resolved.path.hasPrefix(rootPrefix) else { continue }
                let rel = String(resolved.path.dropFirst(rootPrefix.count))
                if pol.isProtected(relativePath: rel) { continue }
                let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                let isDir = vals?.isDirectory ?? false
                let size = Int64(vals?.fileSize ?? 0)
                entries.append(WorkspaceTreeEntry(relativePath: rel, isDirectory: isDir, sizeBytes: size))
                if isDir {
                    walk(item, depth: depth + 1)
                }
            }
        }
        walk(root, depth: 1)
        return entries
    }

    public func readFile(relativePath: String, offset: Int = 0, limit: Int = 200) throws -> String {
        guard let pol = lock.withLock({ policy }) else { throw WorkspaceError.noWorkspaceOpen }
        let url = try pol.validateAndResolve(relativePath: relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw WorkspaceError.fileNotFound(relativePath)
        }
        let content = try String(contentsOf: url, encoding: .utf8)
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let start = min(max(0, offset), lines.count)
        let end = min(lines.count, start + max(1, limit))
        return lines[start..<end].joined(separator: "\n")
    }

    public func searchText(query: String, caseSensitive: Bool = false, limit: Int = 60) throws -> [WorkspaceSearchHit] {
        guard !query.isEmpty else { return [] }
        let entries = try listTree(maxDepth: 6, limit: 600)
        guard let pol = lock.withLock({ policy }) else { throw WorkspaceError.noWorkspaceOpen }
        var hits: [WorkspaceSearchHit] = []
        let needle = caseSensitive ? query : query.lowercased()

        for entry in entries where !entry.isDirectory && entry.sizeBytes < 1_048_576 {
            guard hits.count < limit else { break }
            guard let url = try? pol.validateAndResolve(relativePath: entry.relativePath),
                  let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
            for (idx, rawLine) in lines.enumerated() {
                let hay = caseSensitive ? String(rawLine) : String(rawLine).lowercased()
                if hay.contains(needle) {
                    hits.append(WorkspaceSearchHit(relativePath: entry.relativePath, lineNumber: idx + 1, lineText: String(rawLine)))
                    if hits.count >= limit { break }
                }
            }
        }
        return hits
    }

    @discardableResult
    public func proposePatch(relativePath: String, newContent: String, summary: String) throws -> ProposedPatch {
        guard let pol = lock.withLock({ policy }) else { throw WorkspaceError.noWorkspaceOpen }
        let url = try pol.validateAndResolve(relativePath: relativePath)
        let original = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let diff = UnifiedDiffBuilder.build(relativePath: relativePath, original: original, proposed: newContent)
        let patch = ProposedPatch(
            relativePath: relativePath,
            summary: summary,
            originalContent: original,
            proposedContent: newContent,
            unifiedDiff: diff,
            status: .pending,
            hasUndoSnapshot: false
        )
        lock.withLock { patchesStorage.insert(patch, at: 0) }
        return patch
    }

    @discardableResult
    public func approvePatch(id: String) throws -> ProposedPatch {
        guard lock.withLock({ accessModeStorage }) == .readWrite else {
            throw WorkspaceError.writeDisabledReadOnly
        }
        guard let pol = lock.withLock({ policy }) else { throw WorkspaceError.noWorkspaceOpen }
        guard let idx = lock.withLock({ patchesStorage.firstIndex(where: { $0.id == id }) }) else {
            throw WorkspaceError.patchNotFound(id)
        }
        var patch = lock.withLock { patchesStorage[idx] }
        let url = try pol.validateAndResolve(relativePath: patch.relativePath)

        // Capture byte-for-byte undo snapshot before applying.
        let existed = FileManager.default.fileExists(atPath: url.path)
        let beforeData = existed ? ((try? Data(contentsOf: url)) ?? Data()) : Data()
        let snapshot = WorkspaceSnapshot(patchID: patch.id, relativePath: patch.relativePath, existedBefore: existed, originalData: beforeData)

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(patch.proposedContent.utf8).write(to: url, options: .atomic)

        patch.status = .approved
        patch.hasUndoSnapshot = true
        lock.withLock {
            snapshotsStorage[patch.id] = snapshot
            patchesStorage[idx] = patch
        }
        return patch
    }

    @discardableResult
    public func rejectPatch(id: String) throws -> ProposedPatch {
        guard let idx = lock.withLock({ patchesStorage.firstIndex(where: { $0.id == id }) }) else {
            throw WorkspaceError.patchNotFound(id)
        }
        return lock.withLock {
            patchesStorage[idx].status = .rejected
            return patchesStorage[idx]
        }
    }

    @discardableResult
    public func undoPatch(id: String) throws -> ProposedPatch {
        guard let pol = lock.withLock({ policy }) else { throw WorkspaceError.noWorkspaceOpen }
        guard let snapshot = lock.withLock({ snapshotsStorage[id] }) else {
            throw WorkspaceError.snapshotMissing(id)
        }
        guard let idx = lock.withLock({ patchesStorage.firstIndex(where: { $0.id == id }) }) else {
            throw WorkspaceError.patchNotFound(id)
        }
        let url = try pol.validateAndResolve(relativePath: snapshot.relativePath)
        if snapshot.existedBefore {
            try snapshot.originalData.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
        return lock.withLock {
            patchesStorage[idx].status = .undone
            patchesStorage[idx].hasUndoSnapshot = false
            snapshotsStorage.removeValue(forKey: id)
            return patchesStorage[idx]
        }
    }

    /// Creates a pending run_cmd request; NEVER auto-executes without explicit user approval.
    @discardableResult
    public func requestCommand(executable: String, arguments: [String], reason: String) throws -> PendingCommandRequest {
        guard lock.withLock({ rootURL }) != nil else { throw WorkspaceError.noWorkspaceOpen }
        let cleanExec = executable.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanExec.isEmpty, !cleanExec.contains(";"), !cleanExec.contains("|"), !cleanExec.contains("&"), !cleanExec.contains("$( ") else {
            throw WorkspaceError.commandRejected("Shell metacharacters are not allowed in sandboxed run_cmd.")
        }
        let req = PendingCommandRequest(executable: cleanExec, arguments: arguments, reason: reason)
        lock.withLock { commandsStorage.insert(req, at: 0) }
        return req
    }

    @discardableResult
    public func rejectCommand(id: String) throws -> PendingCommandRequest {
        guard let idx = lock.withLock({ commandsStorage.firstIndex(where: { $0.id == id }) }) else {
            throw WorkspaceError.commandNotFound(id)
        }
        return lock.withLock {
            commandsStorage[idx].status = .rejected
            return commandsStorage[idx]
        }
    }

    @discardableResult
    public func approveAndRunCommand(id: String, timeoutSec: Double = 15.0) throws -> PendingCommandRequest {
        guard let root = lock.withLock({ rootURL }) else { throw WorkspaceError.noWorkspaceOpen }
        guard let idx = lock.withLock({ commandsStorage.firstIndex(where: { $0.id == id }) }) else {
            throw WorkspaceError.commandNotFound(id)
        }
        var req = lock.withLock { commandsStorage[idx] }
        let disallowedExecutables: Set<String> = ["sudo", "su", "rm", "shutdown", "reboot", "diskutil"]
        let baseName = URL(fileURLWithPath: req.executable).lastPathComponent.lowercased()
        if disallowedExecutables.contains(baseName) {
            req.status = .rejected
            lock.withLock { commandsStorage[idx] = req }
            throw WorkspaceError.commandRejected("Disallowed privileged/destructive executable: \(baseName)")
        }

        let proc = Process()
        proc.currentDirectoryURL = root
        if req.executable.hasPrefix("/") {
            proc.executableURL = URL(fileURLWithPath: req.executable)
            proc.arguments = req.arguments
        } else {
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = [req.executable] + req.arguments
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            req.status = .failed
            req.stderr = error.localizedDescription
            lock.withLock { commandsStorage[idx] = req }
            throw WorkspaceError.commandExecutionFailed(error.localizedDescription)
        }

        // Drain both pipes while the command runs so output cannot block it or defeat the timeout.
        final class PipeCapture: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            func store(_ value: Data) { lock.withLock { data = value } }
            func load() -> Data { lock.withLock { data } }
        }
        let outCapture = PipeCapture()
        let errCapture = PipeCapture()
        let readers = DispatchGroup()
        readers.enter()
        Thread {
            outCapture.store(outPipe.fileHandleForReading.readDataToEndOfFile())
            readers.leave()
        }.start()
        readers.enter()
        Thread {
            errCapture.store(errPipe.fileHandleForReading.readDataToEndOfFile())
            readers.leave()
        }.start()

        let deadline = CFAbsoluteTimeGetCurrent() + max(1.0, timeoutSec)
        while proc.isRunning && CFAbsoluteTimeGetCurrent() < deadline {
            usleep(10_000)
        }
        if proc.isRunning {
            proc.terminate()
        }
        readers.wait()
        proc.waitUntilExit()

        let outData = outCapture.load()
        let errData = errCapture.load()
        req.exitCode = proc.terminationStatus
        req.stdout = String(data: outData, encoding: .utf8) ?? ""
        req.stderr = String(data: errData, encoding: .utf8) ?? ""
        req.status = (proc.terminationStatus == 0) ? .completed : .failed
        lock.withLock { commandsStorage[idx] = req }
        return req
    }

    /// Computes a deterministic SHA-256 prefix digest of the workspace tree for persistent prompt/KV prefix caching.
    public func computeProjectPrefixDigest() throws -> String {
        let tree = try listTree(maxDepth: 4, limit: 200)
        let manifest = tree.map { "\($0.relativePath):\($0.sizeBytes)" }.joined(separator: "\n")
        return SHA256.hash(data: Data(manifest.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
