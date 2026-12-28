import Foundation
import Network

public struct LocalAPIBridgeConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var mcpEnabled: Bool
    /// Strictly loopback-only (127.0.0.1). Non-loopback bindings are forbidden.
    public let host: String
    public var port: UInt16

    public init(enabled: Bool = false, mcpEnabled: Bool = false, port: UInt16 = 11435) {
        self.enabled = enabled
        self.mcpEnabled = mcpEnabled
        self.host = "127.0.0.1"
        self.port = port
    }

    public var baseURLString: String {
        "http://127.0.0.1:\(port)/v1"
    }
}

public struct OpenAIModelInfo: Codable, Equatable, Sendable {
    public let id: String
    public let object: String
    public let owned_by: String

    public init(id: String, ownedBy: String = "hivedeck-mlx") {
        self.id = id
        self.object = "model"
        self.owned_by = ownedBy
    }
}

public struct LocalChatCompletionInput: Codable, Equatable, Sendable {
    public let model: String
    public let prompt: String
    public let maxTokens: Int
    public let stream: Bool

    public init(model: String, prompt: String, maxTokens: Int, stream: Bool) {
        self.model = model
        self.prompt = prompt
        self.maxTokens = maxTokens
        self.stream = stream
    }
}

public struct LocalChatCompletionOutput: Codable, Equatable, Sendable {
    public let model: String
    public let content: String
    public let promptTokens: Int
    public let completionTokens: Int

    public init(model: String, content: String, promptTokens: Int, completionTokens: Int) {
        self.model = model
        self.content = content
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
    }
}

/// Off-by-default loopback-only (127.0.0.1:11435) OpenAI-compatible (/v1/models, /v1/chat/completions)
/// + MCP JSON-RPC 2.0 (/mcp) HTTP server.
public final class LocalAPIBridgeServer: @unchecked Sendable {
    public typealias ModelsProvider = @Sendable () -> [OpenAIModelInfo]
    public typealias CompletionHandler = @Sendable (LocalChatCompletionInput) async throws -> LocalChatCompletionOutput
    public typealias MCPToolHandler = @Sendable (_ name: String, _ arguments: [String: Any]) async throws -> String

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.hivedeck.local-api-bridge", qos: .userInitiated)
    private var listener: NWListener?
    private var isRunningStorage = false
    private var boundPortStorage: UInt16 = 0
    private var mcpEnabledStorage = false
    private let modelsProvider: ModelsProvider
    private let completionHandler: CompletionHandler
    private let mcpToolHandler: MCPToolHandler?

    public init(
        modelsProvider: @escaping ModelsProvider,
        completionHandler: @escaping CompletionHandler,
        mcpToolHandler: MCPToolHandler? = nil
    ) {
        self.modelsProvider = modelsProvider
        self.completionHandler = completionHandler
        self.mcpToolHandler = mcpToolHandler
    }

    public var isRunning: Bool { lock.withLock { isRunningStorage } }
    public var boundPort: UInt16 { lock.withLock { boundPortStorage } }

    public func setMCPEnabled(_ enabled: Bool) {
        lock.withLock { mcpEnabledStorage = enabled }
    }

    /// Starts listening strictly on 127.0.0.1 (never 0.0.0.0).
    @discardableResult
    public func start(port: UInt16 = 11435, mcpEnabled: Bool = false) async throws -> UInt16 {
        stop()
        lock.withLock { mcpEnabledStorage = mcpEnabled }

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: port == 0 ? .any : (NWEndpoint.Port(rawValue: port) ?? .any)
        )
        let nwListener = try NWListener(using: params)

        final class OnceFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func tryFire() -> Bool {
                lock.withLock {
                    if done { return false }
                    done = true
                    return true
                }
            }
        }
        let once = OnceFlag()
        return try await withCheckedThrowingContinuation { continuation in
            nwListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let actualPort = nwListener.port?.rawValue ?? port
                    self.lock.withLock {
                        self.listener = nwListener
                        self.isRunningStorage = true
                        self.boundPortStorage = actualPort
                    }
                    if once.tryFire() {
                        continuation.resume(returning: actualPort)
                    }
                case .failed(let err):
                    self.lock.withLock {
                        self.isRunningStorage = false
                        self.boundPortStorage = 0
                    }
                    if once.tryFire() {
                        continuation.resume(throwing: err)
                    }
                default:
                    break
                }
            }

            nwListener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            nwListener.start(queue: self.queue)
        }
    }

    public func stop() {
        let old = lock.withLock { () -> NWListener? in
            let l = listener
            listener = nil
            isRunningStorage = false
            boundPortStorage = 0
            return l
        }
        old?.cancel()
    }

    private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveHTTPRequest(conn: conn, buffer: Data())
    }

    private func receiveHTTPRequest(conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            if error != nil { conn.cancel(); return }
            var acc = buffer
            if let data { acc.append(data) }

            if let headerEnd = acc.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = acc.subdata(in: acc.startIndex..<headerEnd.lowerBound)
                let bodyStart = headerEnd.upperBound
                let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                let contentLength = self.parseContentLength(headerStr)
                if acc.count - bodyStart >= contentLength {
                    let bodyData = acc.subdata(in: bodyStart..<(bodyStart + contentLength))
                    Task {
                        await self.routeHTTP(headerStr: headerStr, bodyData: bodyData, conn: conn)
                    }
                    return
                }
            }
            if isComplete {
                conn.cancel()
            } else {
                self.receiveHTTPRequest(conn: conn, buffer: acc)
            }
        }
    }

    private func parseContentLength(_ header: String) -> Int {
        for line in header.split(separator: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return Int(val) ?? 0
            }
        }
        return 0
    }

    private func routeHTTP(headerStr: String, bodyData: Data, conn: NWConnection) async {
        let firstLine = headerStr.split(separator: "\r\n").first.map(String.init) ?? ""
        let parts = firstLine.split(separator: " ").map(String.init)
        let method = parts.count > 0 ? parts[0] : "GET"
        let path = parts.count > 1 ? parts[1] : "/"

        if method == "GET" && path == "/v1/models" {
            let payload: [String: Any] = [
                "object": "list",
                "data": modelsProvider().map { ["id": $0.id, "object": $0.object, "owned_by": $0.owned_by] }
            ]
            sendJSON(conn: conn, status: "200 OK", object: payload)
            return
        }

        if method == "POST" && path == "/v1/chat/completions" {
            await handleChatCompletions(bodyData: bodyData, conn: conn)
            return
        }

        if method == "POST" && path == "/mcp" {
            let mcpOn = lock.withLock { mcpEnabledStorage }
            guard mcpOn else {
                sendJSON(conn: conn, status: "403 Forbidden", object: ["error": "MCP server is disabled in HiveDeck Settings."])
                return
            }
            await handleMCP(bodyData: bodyData, conn: conn)
            return
        }

        sendJSON(conn: conn, status: "404 Not Found", object: ["error": "Not found: \(method) \(path)"])
    }

    private func handleChatCompletions(bodyData: Data, conn: NWConnection) async {
        guard let obj = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] else {
            sendJSON(conn: conn, status: "400 Bad Request", object: ["error": ["message": "Invalid JSON body"]])
            return
        }
        let model = (obj["model"] as? String) ?? modelsProvider().first?.id ?? "mlx-community/Qwen3.8-27B-4bit"
        let maxTokens = (obj["max_tokens"] as? Int) ?? 256
        let stream = (obj["stream"] as? Bool) ?? false
        let messages = (obj["messages"] as? [[String: Any]]) ?? []
        let prompt = messages.compactMap { m -> String? in
            let role = (m["role"] as? String) ?? "user"
            let content = (m["content"] as? String) ?? ""
            return content.isEmpty ? nil : "\(role): \(content)"
        }.joined(separator: "\n")

        do {
            let out = try await completionHandler(LocalChatCompletionInput(
                model: model,
                prompt: prompt.isEmpty ? "Hello" : prompt,
                maxTokens: maxTokens,
                stream: stream
            ))
            let id = "chatcmpl-\(UUID().uuidString.prefix(12))"
            let created = Int(Date().timeIntervalSince1970)
            if stream {
                let chunk1: [String: Any] = [
                    "id": id,
                    "object": "chat.completion.chunk",
                    "created": created,
                    "model": out.model,
                    "choices": [["index": 0, "delta": ["role": "assistant", "content": out.content], "finish_reason": NSNull()]]
                ]
                let chunk2: [String: Any] = [
                    "id": id,
                    "object": "chat.completion.chunk",
                    "created": created,
                    "model": out.model,
                    "choices": [["index": 0, "delta": [:], "finish_reason": "stop"]]
                ]
                let s1 = String(data: (try? JSONSerialization.data(withJSONObject: chunk1)) ?? Data(), encoding: .utf8) ?? "{}"
                let s2 = String(data: (try? JSONSerialization.data(withJSONObject: chunk2)) ?? Data(), encoding: .utf8) ?? "{}"
                let sse = "data: \(s1)\n\ndata: \(s2)\n\ndata: [DONE]\n\n"
                sendRaw(conn: conn, status: "200 OK", contentType: "text/event-stream", body: Data(sse.utf8))
            } else {
                let response: [String: Any] = [
                    "id": id,
                    "object": "chat.completion",
                    "created": created,
                    "model": out.model,
                    "choices": [[
                        "index": 0,
                        "message": ["role": "assistant", "content": out.content],
                        "finish_reason": "stop"
                    ]],
                    "usage": [
                        "prompt_tokens": out.promptTokens,
                        "completion_tokens": out.completionTokens,
                        "total_tokens": out.promptTokens + out.completionTokens
                    ]
                ]
                sendJSON(conn: conn, status: "200 OK", object: response)
            }
        } catch {
            sendJSON(conn: conn, status: "400 Bad Request", object: ["error": ["message": error.localizedDescription]])
        }
    }

    private func handleMCP(bodyData: Data, conn: NWConnection) async {
        guard let req = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
              let method = req["method"] as? String else {
            sendJSON(conn: conn, status: "400 Bad Request", object: ["jsonrpc": "2.0", "error": ["code": -32600, "message": "Invalid JSON-RPC request"]])
            return
        }
        let id = req["id"] ?? NSNull()
        switch method {
        case "initialize":
            sendJSON(conn: conn, status: "200 OK", object: [
                "jsonrpc": "2.0",
                "id": id,
                "result": [
                    "protocolVersion": "2024-11-05",
                    "serverInfo": ["name": "HiveDeck", "version": "2.0.0"],
                    "capabilities": ["tools": [:]]
                ]
            ])
        case "tools/list":
            sendJSON(conn: conn, status: "200 OK", object: [
                "jsonrpc": "2.0",
                "id": id,
                "result": [
                    "tools": [
                        ["name": "list_models", "description": "List curated Apple Silicon MLX models"],
                        ["name": "list_tree", "description": "List files in the scoped HiveDeck workspace"],
                        ["name": "read_file", "description": "Read a file inside the scoped HiveDeck workspace"],
                        ["name": "search_text", "description": "Search text inside the scoped HiveDeck workspace"],
                        ["name": "web_search", "description": "Search the web via configured provider"]
                    ]
                ]
            ])
        case "tools/call":
            let params = (req["params"] as? [String: Any]) ?? [:]
            let toolName = (params["name"] as? String) ?? ""
            let toolArgs = (params["arguments"] as? [String: Any]) ?? [:]
            if let handler = mcpToolHandler {
                do {
                    let output = try await handler(toolName, toolArgs)
                    sendJSON(conn: conn, status: "200 OK", object: [
                        "jsonrpc": "2.0",
                        "id": id,
                        "result": ["content": [["type": "text", "text": output]]]
                    ])
                } catch {
                    sendJSON(conn: conn, status: "200 OK", object: [
                        "jsonrpc": "2.0",
                        "id": id,
                        "error": ["code": -32000, "message": error.localizedDescription]
                    ])
                }
            } else {
                sendJSON(conn: conn, status: "200 OK", object: [
                    "jsonrpc": "2.0",
                    "id": id,
                    "error": ["code": -32601, "message": "MCP tool handler unavailable"]
                ])
            }
        default:
            sendJSON(conn: conn, status: "200 OK", object: [
                "jsonrpc": "2.0",
                "id": id,
                "error": ["code": -32601, "message": "Method not found: \(method)"]
            ])
        }
    }

    private func sendJSON(conn: NWConnection, status: String, object: [String: Any]) {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{}".utf8)
        sendRaw(conn: conn, status: status, contentType: "application/json", body: body)
    }

    private func sendRaw(conn: NWConnection, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        conn.send(content: response, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }
}
