//
//  LocalCodexBridgeServer.swift
//  ThisThat
//
//  Local loopback bridge for Codex MCP. The signed menu-bar app owns macOS
//  permissions and native perception; the MCP process talks to this bridge.
//

import Foundation
import Network

@MainActor
final class LocalCodexBridgeServer {
    nonisolated static let defaultPort: UInt16 = 46789
    private static let maxRequestBytes = 2_000_000

    private weak var companionManager: CompanionManager?
    private var listener: NWListener?
    private var bridgeToken: String?

    init(companionManager: CompanionManager) {
        self.companionManager = companionManager
    }

    func start(port: UInt16 = LocalCodexBridgeServer.defaultPort) {
        guard listener == nil else { return }

        do {
            bridgeToken = try Self.installBridgeToken()
            let nwPort = NWEndpoint.Port(rawValue: port)!
            let listener = try NWListener(using: .tcp, on: nwPort)
            listener.newConnectionHandler = { [weak self] connection in
                guard Self.isLoopbackEndpoint(connection.endpoint) else {
                    print("[CodexBridge] rejected non-loopback connection from \(connection.endpoint)")
                    connection.cancel()
                    return
                }
                connection.start(queue: .global(qos: .userInitiated))
                Task { @MainActor in
                    await self?.handle(connection: connection)
                }
            }
            listener.stateUpdateHandler = { state in
                if case .failed(let error) = state {
                    print("[CodexBridge] listener failed: \(error)")
                }
            }
            listener.start(queue: .global(qos: .userInitiated))
            self.listener = listener
            print("[CodexBridge] listening on 127.0.0.1:\(port)")
            CodexBridgeAuditLog.write(event: "bridge_started", fields: [
                "port": Int(port),
                "token_path": Self.bridgeTokenURL().path
            ])
        } catch {
            print("[CodexBridge] failed to start: \(error.localizedDescription)")
            CodexBridgeAuditLog.write(event: "bridge_start_failed", fields: ["error": error.localizedDescription])
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        bridgeToken = nil
        try? FileManager.default.removeItem(at: Self.bridgeTokenURL())
        CodexBridgeAuditLog.write(event: "bridge_stopped", fields: [
            "token_removed": true
        ])
    }

    private func handle(connection: NWConnection) async {
        let bridgeRequestID = UUID().uuidString
        do {
            let startedAt = Date()
            let requestData = try await receiveRequest(from: connection)
            let request = try HTTPBridgeRequest(data: requestData)
            guard isAuthorized(request) else {
                CodexBridgeAuditLog.write(event: "bridge_request_unauthorized", fields: [
                    "bridge_request_id": bridgeRequestID,
                    "method": request.method,
                    "path": request.path
                ])
                send(response: .json(status: 401, object: [
                    "ok": false,
                    "bridge_request_id": bridgeRequestID,
                    "error": "Unauthorized Codex bridge request."
                ]), on: connection)
                return
            }
            var response = try await route(request)
            response["bridge_request_id"] = bridgeRequestID
            CodexBridgeAuditLog.write(event: "bridge_request", fields: [
                "bridge_request_id": bridgeRequestID,
                "method": request.method,
                "path": request.path,
                "duration_ms": Int(Date().timeIntervalSince(startedAt) * 1000),
                "ok": response["ok"] as? Bool ?? false,
                "request": request.jsonBody,
                "response_keys": Array(response.keys).sorted()
            ])
            send(response: .json(status: 200, object: response), on: connection)
        } catch {
            let status = (error as? BridgeServerError)?.httpStatus ?? 500
            CodexBridgeAuditLog.write(event: "bridge_request_failed", fields: [
                "bridge_request_id": bridgeRequestID,
                "status": status,
                "error": error.localizedDescription
            ])
            send(response: .json(status: status, object: [
                "ok": false,
                "bridge_request_id": bridgeRequestID,
                "error": error.localizedDescription
            ]), on: connection)
        }
    }

    private func isAuthorized(_ request: HTTPBridgeRequest) -> Bool {
        guard let bridgeToken, !bridgeToken.isEmpty else { return false }
        return request.header(name: "x-thisthat-bridge-token") == bridgeToken
    }

    private func receiveRequest(from connection: NWConnection) async throws -> Data {
        var accumulated = Data()
        while accumulated.count < Self.maxRequestBytes {
            let chunk = try await receiveChunk(from: connection)
            guard !chunk.isEmpty else { break }
            accumulated.append(chunk)

            if HTTPBridgeRequest.hasCompleteHTTPRequest(accumulated) {
                return accumulated
            }
        }

        if accumulated.count >= Self.maxRequestBytes {
            throw BridgeServerError.requestTooLarge
        }
        return accumulated
    }

    private func receiveChunk(from connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: data ?? Data())
                }
            }
        }
    }

    private func route(_ request: HTTPBridgeRequest) async throws -> [String: Any] {
        guard let companionManager else {
            return ["ok": false, "error": "CompanionManager unavailable"]
        }

        switch (request.method, request.path) {
        case ("GET", "/health"):
            return companionManager.codexBridgeHealth()
        case ("GET", "/highlight"):
            return companionManager.codexBridgeHighlightContext()
        case ("POST", "/highlight-frame"):
            return await companionManager.codexBridgeHighlightVisualFrame(request.jsonBody)
        case ("POST", "/windows"), ("GET", "/windows"):
            return companionManager.codexBridgeListWindows()
        case ("POST", "/diagnostics"), ("GET", "/diagnostics"):
            let limit = request.jsonBody["limit"] as? Int ?? 50
            return CodexBridgeAuditLog.diagnostics(limit: limit)
        case ("POST", "/permissions"), ("GET", "/permissions"):
            return companionManager.codexBridgePermissionPreflight(request.jsonBody)
        case ("POST", "/observe"), ("GET", "/observe"):
            let forceVisual = request.jsonBody["force_visual"] as? Bool ?? true
            let includeAllScreens = request.jsonBody["include_all_screens"] as? Bool ?? false
            let includeAnnotations = request.jsonBody["include_annotations"] as? Bool ?? false
            return await companionManager.codexBridgeObserve(
                forceVisual: forceVisual,
                includeAllScreens: includeAllScreens,
                includeAnnotations: includeAnnotations,
                imageFormat: CompanionScreenCaptureImageFormat(rawValue: (request.jsonBody["image_format"] as? String)?.lowercased() ?? "") ?? .jpeg
            )
        case ("POST", "/window-frame"):
            return await companionManager.codexBridgeWindowVisualFrame(request.jsonBody)
        case ("POST", "/torture-test"), ("GET", "/torture-test"):
            let iterations = request.jsonBody["iterations"] as? Int ?? 100
            let includeVisual = request.jsonBody["include_visual"] as? Bool ?? false
            let visualEvery = request.jsonBody["visual_every"] as? Int ?? 25
            return await companionManager.codexBridgeTortureTest(
                iterations: iterations,
                includeVisual: includeVisual,
                visualEvery: visualEvery
            )
        case ("POST", "/visual-test-harness"), ("GET", "/visual-test-harness"):
            let action = (request.jsonBody["action"] as? String ?? "show").lowercased()
            switch action {
            case "show":
                return CodexVisualTestHarness.shared.show()
            case "close":
                return CodexVisualTestHarness.shared.close()
            case "status":
                return CodexVisualTestHarness.shared.status()
            default:
                return [
                    "ok": false,
                    "error": "Unsupported visual test harness action: \(action)",
                    "supported_actions": ["show", "close", "status"]
                ]
            }
        case ("POST", "/crop"):
            return await companionManager.codexBridgeCropObservation(request.jsonBody)
        case ("POST", "/tiles"):
            return companionManager.codexBridgeTileObservation(request.jsonBody)
        case ("POST", "/visual-text"):
            return await companionManager.codexBridgeReadVisualText(request.jsonBody)
        case ("POST", "/visual-targets/search"):
            return companionManager.codexBridgeSearchVisualTargets(request.jsonBody)
        case ("POST", "/target-frame"):
            return await companionManager.codexBridgeTargetVisualFrame(request.jsonBody)
        case ("POST", "/visual-grid"):
            return companionManager.codexBridgeCoordinateGridObservation(request.jsonBody)
        case ("POST", "/visual-probe"):
            return companionManager.codexBridgeProbeVisualObservation(request.jsonBody)
        case ("POST", "/visual-similarity"):
            return companionManager.codexBridgeFindSimilarVisualRegions(request.jsonBody)
        case ("POST", "/visual-workflow"), ("GET", "/visual-workflow"):
            return companionManager.codexBridgeVisualWorkflowStatus(request.jsonBody)
        case ("POST", "/pointer"), ("GET", "/pointer"):
            return companionManager.codexBridgePointerStatus(request.jsonBody)
        case ("POST", "/observations"), ("GET", "/observations"):
            return companionManager.codexBridgeListVisualObservations(request.jsonBody)
        case ("POST", "/wait-visual-change"):
            return await companionManager.codexBridgeWaitForVisualChange(request.jsonBody)
        case ("POST", "/visual-diff"):
            return companionManager.codexBridgeDiffVisualObservations(request.jsonBody)
        case ("POST", "/cleanup"), ("GET", "/cleanup"):
            return companionManager.codexBridgeCleanup(request.jsonBody)
        default:
            return [
                "ok": false,
                "error": "Unknown bridge route \(request.method) \(request.path)"
            ]
        }
    }

    private func send(response: HTTPBridgeResponse, on connection: NWConnection) {
        connection.send(content: response.data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    nonisolated private static func isLoopbackEndpoint(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let address):
            return "\(address)" == "127.0.0.1"
        case .ipv6(let address):
            return "\(address)" == "::1"
        case .name(let name, _):
            return name == "localhost"
        @unknown default:
            return false
        }
    }

    nonisolated private static func bridgeTokenURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("ThisThat", isDirectory: true)
            .appendingPathComponent("CodexBridge", isDirectory: true)
            .appendingPathComponent("bridge-token")
    }

    nonisolated private static func installBridgeToken() throws -> String {
        let url = bridgeTokenURL()
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o700))],
            ofItemAtPath: url.deletingLastPathComponent().path
        )
        let token = UUID().uuidString + UUID().uuidString
        try Data(token.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o600))],
            ofItemAtPath: url.path
        )
        return token
    }
}

private enum BridgeServerError: Error, LocalizedError {
    case malformedRequest(String)
    case requestTooLarge

    var errorDescription: String? {
        switch self {
        case .malformedRequest(let reason):
            return "Malformed Codex bridge request: \(reason)"
        case .requestTooLarge:
            return "Codex bridge request exceeded the maximum allowed size."
        }
    }

    var httpStatus: Int {
        switch self {
        case .malformedRequest:
            return 400
        case .requestTooLarge:
            return 413
        }
    }
}

private struct HTTPBridgeRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let jsonBody: [String: Any]

    static func hasCompleteHTTPRequest(_ data: Data) -> Bool {
        guard let raw = String(data: data, encoding: .utf8),
              let headerRange = raw.range(of: "\r\n\r\n") else {
            return false
        }

        let headerText = String(raw[..<headerRange.lowerBound])
        let contentLength = headerText
            .components(separatedBy: "\r\n")
            .compactMap { line -> Int? in
                let pieces = line.split(separator: ":", maxSplits: 1).map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                guard pieces.count == 2,
                      pieces[0].caseInsensitiveCompare("content-length") == .orderedSame else {
                    return nil
                }
                return Int(pieces[1])
            }
            .first ?? 0

        let headerByteCount = raw[..<headerRange.upperBound].utf8.count
        return data.count >= headerByteCount + contentLength
    }

    init(data: Data) throws {
        guard let raw = String(data: data, encoding: .utf8),
              let headerRange = raw.range(of: "\r\n\r\n") else {
            throw BridgeServerError.malformedRequest("missing HTTP header terminator")
        }

        let headerText = String(raw[..<headerRange.lowerBound])
        let headerLines = headerText.components(separatedBy: "\r\n")
        guard let firstLine = headerLines.first, !firstLine.isEmpty else {
            throw BridgeServerError.malformedRequest("missing request line")
        }
        let requestLine = firstLine.split(separator: " ", omittingEmptySubsequences: true)
        guard requestLine.count >= 2 else {
            throw BridgeServerError.malformedRequest("request line must include method and path")
        }

        method = String(requestLine[0]).uppercased()
        let rawPath = String(requestLine[1])
        guard rawPath.hasPrefix("/") else {
            throw BridgeServerError.malformedRequest("request path must start with /")
        }
        let parsedPath = rawPath.components(separatedBy: "?").first ?? "/"
        path = parsedPath.isEmpty ? "/" : parsedPath

        var parsedHeaders: [String: String] = [:]
        for line in headerLines.dropFirst() {
            let pieces = line.split(separator: ":", maxSplits: 1).map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard pieces.count == 2 else { continue }
            parsedHeaders[pieces[0].lowercased()] = pieces[1]
        }
        headers = parsedHeaders

        let body = String(raw[headerRange.upperBound...])
        if let bodyData = body.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] {
            jsonBody = object
        } else {
            jsonBody = [:]
        }
    }

    func header(name: String) -> String? {
        headers[name.lowercased()]
    }
}

private struct HTTPBridgeResponse {
    let data: Data

    static func json(status: Int, object: [String: Any]) -> HTTPBridgeResponse {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 401: reason = "Unauthorized"
        case 400: reason = "Bad Request"
        case 404: reason = "Not Found"
        case 413: reason = "Payload Too Large"
        case 500: reason = "Internal Server Error"
        default: reason = "Status"
        }
        var headers = "HTTP/1.1 \(status) \(reason)\r\n"
        headers += "Content-Type: application/json\r\n"
        headers += "Content-Length: \(body.count)\r\n"
        headers += "Connection: close\r\n"
        headers += "\r\n"
        var data = Data(headers.utf8)
        data.append(body)
        return HTTPBridgeResponse(data: data)
    }
}
