import Foundation

/// A Model Context Protocol server over stdio, with tools only: an AI app (Claude, Codex, a local
/// model's app) starts this program and talks to it on stdin and stdout, a JSON-RPC message a
/// line. Nothing listens on the network.
///
/// It answers initialize, ping, tools/list and tools/call, which are the same in every version of
/// the protocol it accepts; notifications (initialized, cancelled) need no answer. Logs go to
/// stderr, since stdout is the protocol's.
struct MCPServer {
    struct Tool {
        let name: String
        let title: String
        let description: String
        /// The arguments' JSON Schema properties, and which are required.
        let properties: [String: [String: Any]]
        var required: [String] = []
        /// Returns the text to answer with; a thrown ToolError is shown to the model as an error.
        let call: ([String: Any]) throws -> String
    }

    struct ToolError: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    /// Newest first; the first is offered when the client asks for one we don't know.
    static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    let name: String
    let title: String
    let version: String
    let instructions: String
    let tools: [Tool]

    func run() {
        while let line = readLine(strippingNewline: true) {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let data = line.data(using: .utf8), let message = try? JSONSerialization.jsonObject(with: data) else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
                continue
            }
            if let batch = message as? [Any] {
                let replies = batch.compactMap { ($0 as? [String: Any]).flatMap(handle) }
                if !replies.isEmpty { send(replies) }
            } else if let message = message as? [String: Any], let reply = handle(message) {
                send(reply)
            }
        }
    }

    /// The reply to a request, or nil for a notification (or a response, which we never ask for).
    private func handle(_ message: [String: Any]) -> [String: Any]? {
        guard let method = message["method"] as? String, let id = message["id"], !(id is NSNull) else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        do {
            return ["jsonrpc": "2.0", "id": id, "result": try result(method, params)]
        } catch let error as RPCError {
            return ["jsonrpc": "2.0", "id": id, "error": ["code": error.code, "message": error.message]]
        } catch {
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32603, "message": "\(error)"]]
        }
    }

    private struct RPCError: Error {
        let code: Int
        let message: String
    }

    private func result(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            return [
                "protocolVersion": Self.protocolVersions.contains(asked) ? asked : Self.protocolVersions[0],
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": name, "title": title, "version": version],
                "instructions": instructions,
            ]
        case "ping":
            return [:]
        case "tools/list":
            return ["tools": tools.map { tool in
                [
                    "name": tool.name,
                    "title": tool.title,
                    "description": tool.description,
                    "inputSchema": ["type": "object", "properties": tool.properties, "required": tool.required] as [String: Any],
                    "annotations": ["title": tool.title, "readOnlyHint": true, "openWorldHint": false] as [String: Any],
                ] as [String: Any]
            }]
        case "tools/call":
            guard let name = params["name"] as? String, let tool = tools.first(where: { $0.name == name }) else {
                throw RPCError(code: -32602, message: "Unknown tool: \(params["name"] ?? "")")
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            do {
                return ["content": [["type": "text", "text": try tool.call(arguments)]], "isError": false]
            } catch let error as ToolError {
                return ["content": [["type": "text", "text": error.message]], "isError": true]
            } catch {
                log("\(name) failed: \(error)")
                return ["content": [["type": "text", "text": "\(error.localizedDescription)"]], "isError": true]
            }
        default:
            throw RPCError(code: -32601, message: "Method not found: \(method)")
        }
    }

    private func send(_ message: Any) {
        guard var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else {
            log("unencodable reply")
            return
        }
        data.append(UInt8(ascii: "\n"))
        FileHandle.standardOutput.write(data)
    }
}

func log(_ message: String) {
    FileHandle.standardError.write(Data("instant-mcp: \(message)\n".utf8))
}

/// Arguments as they come in JSON: numbers may be Int or Double, or even strings.
extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String? {
        (self[key] as? String).map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    func int(_ key: String) -> Int? {
        if let number = self[key] as? NSNumber { return number.intValue }
        return (self[key] as? String).flatMap { Int($0) }
    }

    func double(_ key: String) -> Double? {
        if let number = self[key] as? NSNumber { return number.doubleValue }
        return (self[key] as? String).flatMap { Double($0) }
    }
}
