//
//  CodexBridgeAuditLog.swift
//  ThisThat
//
//  JSONL diagnostics for the Codex MCP bridge. Keep this local and redacted:
//  it is meant for reproducing desktop automation failures, not telemetry.
//

import Foundation

enum CodexBridgeAuditLog {
    private static let exactSensitiveKeys: Set<String> = [
        "text",
        "value",
        "url",
        "email",
        "recipient",
        "sender",
        "cc",
        "bcc",
        "subject",
        "body",
        "message",
        "semantic_intent",
        "phone",
        "phone_number",
        "card",
        "card_number",
        "credit_card",
        "debit_card",
        "ssn",
        "social_security_number"
    ]

    private static let sensitiveKeyFragments = [
        "password",
        "passcode",
        "secret",
        "token",
        "api_key",
        "apikey",
        "authorization",
        "cookie",
        "credential",
        "private_key",
        "client_secret",
        "bearer",
        "otp",
        "2fa",
        "mfa",
        "cvv",
        "cvc",
        "routing_number",
        "account_number"
    ]

    private static let maxLoggedStringLength = 512
    private static let maxLoggedArrayItems = 50

    static func write(event: String, fields: [String: Any] = [:]) {
        var payload = (redact(fields) as? [String: Any]) ?? [:]
        payload["event"] = event
        payload["timestamp"] = ISO8601DateFormatter().string(from: Date())

        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else {
            return
        }

        do {
            let url = try logURL()
            if FileManager.default.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url)
                handle.seekToEndOfFile()
                handle.write(Data((line + "\n").utf8))
                handle.closeFile()
            } else {
                try Data((line + "\n").utf8).write(to: url, options: .atomic)
            }
            try securePermissions(for: url)
        } catch {
            print("[CodexBridgeAuditLog] failed: \(error.localizedDescription)")
        }
    }

    static func diagnostics(limit: Int = 50) -> [String: Any] {
        do {
            let url = try logURL()
            guard FileManager.default.fileExists(atPath: url.path) else {
            return [
                "ok": true,
                "path": url.path,
                "entries": [],
                "entry_count": 0,
                "summary": diagnosticsSummary(entries: []),
                "visual_recovery": CodexBridgeObservationRecovery.diagnosticsRecovery(),
                "recommended_next_steps": diagnosticsNextSteps(entries: [])
            ]
            }

            let data = try Data(contentsOf: url)
            let text = String(data: data, encoding: .utf8) ?? ""
            let lines = text
                .split(separator: "\n", omittingEmptySubsequences: true)
                .suffix(max(1, min(limit, 500)))

            let entries: [[String: Any]] = lines.compactMap { line in
                guard let data = String(line).data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return nil
                }
                return object
            }

            return [
                "ok": true,
                "path": url.path,
                "entry_count": entries.count,
                "entries": entries,
                "summary": diagnosticsSummary(entries: entries),
                "visual_recovery": CodexBridgeObservationRecovery.diagnosticsRecovery(),
                "recommended_next_steps": diagnosticsNextSteps(entries: entries)
            ]
        } catch {
            return [
                "ok": false,
                "error": error.localizedDescription,
                "recommended_next_steps": [[
                    "tool": "launch_companion",
                    "reason": "restart the signed companion if bridge diagnostics cannot be read",
                    "arguments": [:]
                ]]
            ]
        }
    }

    private static func diagnosticsSummary(entries: [[String: Any]]) -> [String: Any] {
        var events: [String: Int] = [:]
        var paths: [String: Int] = [:]
        var failureCount = 0
        var recentFailures: [[String: Any]] = []

        for entry in entries {
            let event = entry["event"] as? String ?? "unknown"
            events[event, default: 0] += 1
            if let path = entry["path"] as? String {
                paths[path, default: 0] += 1
            }
            let failed = event.contains("failed")
                || event.contains("unauthorized")
                || (entry["ok"] as? Bool == false)
            if failed {
                failureCount += 1
                recentFailures.append([
                    "event": event,
                    "path": entry["path"] ?? NSNull(),
                    "bridge_request_id": entry["bridge_request_id"] ?? NSNull(),
                    "error": entry["error"] ?? NSNull(),
                    "status": entry["status"] ?? NSNull()
                ])
            }
        }

        return [
            "event_counts": events,
            "path_counts": paths,
            "failure_count": failureCount,
            "recent_failures": Array(recentFailures.suffix(10))
        ]
    }

    private static func diagnosticsNextSteps(entries: [[String: Any]]) -> [[String: Any]] {
        var steps: [[String: Any]] = [[
            "tool": "bridge_health",
            "reason": "confirm the signed companion bridge is still reachable",
            "arguments": [:]
        ]]

        let recentPaths = Set(entries.compactMap { $0["path"] as? String })
        let hasFailed = entries.contains { entry in
            let event = entry["event"] as? String ?? ""
            return event.contains("failed")
                || event.contains("unauthorized")
                || (entry["ok"] as? Bool == false)
        }

        if hasFailed {
            steps.append([
                "tool": "permission_preflight",
                "reason": "check whether a recent failure was caused by missing Accessibility or Screen Recording permission",
                "arguments": [
                    "permissions": ["accessibility", "screen_recording", "screen_content"],
                    "request_prompts": false,
                    "open_settings": false
                ]
            ])
        }

        if recentPaths.contains("/observe")
            || recentPaths.contains("/window-frame")
            || recentPaths.contains("/highlight-frame")
            || recentPaths.contains("/crop") {
            steps.append([
                "tool": "list_visual_observations",
                "reason": "recover the latest cached visual frames and continue without recapturing",
                "arguments": ["limit": 10]
            ])
        }

        let visualOrActionFailure = hasFailed && (
            recentPaths.contains("/observe")
                || recentPaths.contains("/window-frame")
                || recentPaths.contains("/highlight-frame")
                || recentPaths.contains("/target-frame")
                || recentPaths.contains("/crop")
                || recentPaths.contains("/tiles")
                || recentPaths.contains("/visual-grid")
                || recentPaths.contains("/visual-targets/search")
                || recentPaths.contains("/visual-text")
                || recentPaths.contains("/visual-workflow")
                || recentPaths.contains("/action/validate")
                || recentPaths.contains("/act")
        )
        if visualOrActionFailure {
            let visualRecoverySteps = (CodexBridgeObservationRecovery.diagnosticsRecovery()["recommended_next_steps"] as? [[String: Any]]) ?? []
            steps.append(contentsOf: visualRecoverySteps)
            steps.append([
                "tool": "open_visual_test_harness",
                "reason": "rerun the deterministic debug_recipe against the safe visual harness before retrying the real app",
                "arguments": ["action": "show"]
            ])
        }

        if recentPaths.contains("/act") || recentPaths.contains("/action/validate") {
            let recovery = CodexBridgeObservationRecovery.diagnosticsRecovery()
            if let actions = recovery["recommended_actions"] as? [String: Any],
               let dryRunAction = actions["dry_run_center_action"] as? [String: Any],
               let actionPayload = dryRunAction["arguments"] as? [String: Any] {
                steps.append([
                    "tool": "validate_visual_action",
                    "reason": "dry-run a concrete cached-frame center action before mutating the desktop again",
                    "arguments": ["action_payload": actionPayload]
                ])
            } else {
                steps.append([
                    "tool": "visual_grounding_frame",
                    "reason": "capture an action-capable visual frame before validating the next desktop mutation",
                    "arguments": [
                        "instruction": "capture a fresh frame for action validation recovery",
                        "include_image": true
                    ]
                ])
            }
        }

        steps.append([
            "tool": "bridge_diagnostics",
            "reason": "re-read recent redacted bridge events after the next retry",
            "arguments": ["limit": 25]
        ])
        return steps
    }

    private static func logURL() throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base
            .appendingPathComponent("ThisThat", isDirectory: true)
            .appendingPathComponent("CodexBridge", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o700))],
            ofItemAtPath: directory.path
        )
        return directory.appendingPathComponent("audit.jsonl")
    }

    private static func securePermissions(for url: URL) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o600))],
            ofItemAtPath: url.path
        )
    }

    private static func redact(_ value: Any) -> Any {
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, child) in dictionary {
                if isSensitiveKey(key) {
                    result[key] = "[redacted]"
                } else {
                    result[key] = redact(child)
                }
            }
            return result
        }

        if let array = value as? [Any] {
            let redacted = array.prefix(maxLoggedArrayItems).map(redact)
            if array.count > maxLoggedArrayItems {
                return redacted + ["[truncated \(array.count - maxLoggedArrayItems) items]"]
            }
            return redacted
        }

        if let string = value as? String {
            let redacted = redactSensitiveStrings(string)
            guard redacted.count > maxLoggedStringLength else { return redacted }
            return String(redacted.prefix(maxLoggedStringLength)) + "...[truncated]"
        }

        return value
    }

    private static func isSensitiveKey(_ key: String) -> Bool {
        let normalized = key.lowercased()
        if exactSensitiveKeys.contains(normalized) { return true }
        return sensitiveKeyFragments.contains { normalized.contains($0) }
    }

    private static func redactSensitiveStrings(_ string: String) -> String {
        var redacted = string
        let replacements = [
            (#"(?i)\bBearer\s+[A-Za-z0-9._~+/=-]{8,}"#, "Bearer [redacted]"),
            (#"(?i)\bBasic\s+[A-Za-z0-9._~+/=-]{8,}"#, "Basic [redacted]"),
            (#"(?i)\bhttps?://[^\s"'<>)]+"#, "[redacted-url]"),
            (#"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#, "[redacted-email]"),
            (#"\b(?:\+?1[\s.-]?)?(?:\([2-9][0-9]{2}\)|[2-9][0-9]{2})[\s.-]?[0-9]{3}[\s.-]?[0-9]{4}\b"#, "[redacted-phone]"),
            (#"\b(?:\d[ -]?){13,19}\b"#, "[redacted-card]"),
            (#"(?i)(password|passcode|secret|token|api[_-]?key|authorization|cookie|credential|client[_-]?secret)\s*[:=]\s*[^\s,;]+"#, "$1=[redacted]")
        ]

        for (pattern, template) in replacements {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(redacted.startIndex..<redacted.endIndex, in: redacted)
            redacted = regex.stringByReplacingMatches(
                in: redacted,
                options: [],
                range: range,
                withTemplate: template
            )
        }

        return redacted
    }
}
