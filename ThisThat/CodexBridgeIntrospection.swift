//
//  CodexBridgeIntrospection.swift
//  ThisThat
//
//  Codex-facing observation payloads for the local MCP visual-context bridge.
//

import AppKit
import CryptoKit
import Foundation
import Vision

enum CodexBridgeSensitiveScope: String, CaseIterable {
    case sensitiveText = "sensitive_text"
    case sendMessage = "send_message"
    case purchase = "purchase"
    case deleteOrDestructive = "delete_or_destructive"
    case securitySettings = "security_settings"
    case financial = "financial"
    case openWorldNavigation = "open_world_navigation"

    var displayName: String {
        switch self {
        case .sensitiveText:
            return "Type or paste sensitive text"
        case .sendMessage:
            return "Send emails or messages"
        case .purchase:
            return "Make purchases or check out"
        case .deleteOrDestructive:
            return "Delete, trash, or destructively change files/data"
        case .securitySettings:
            return "Change security, privacy, or password settings"
        case .financial:
            return "Perform financial actions"
        case .openWorldNavigation:
            return "Open websites or navigate outside the current app"
        }
    }
}

private struct CodexBridgeTaskSession {
    let token: String
    let goal: String
    let approvedScopes: Set<String>
    let createdAt: Date

    var expiresAt: Date {
        createdAt.addingTimeInterval(CodexBridgeTaskRegistry.sessionTTLSeconds)
    }
}

private final class CodexBridgeTaskRegistry {
    static let shared = CodexBridgeTaskRegistry()
    static let sessionTTLSeconds: TimeInterval = 60 * 60 * 6

    private let lock = NSLock()
    private var sessions: [String: CodexBridgeTaskSession] = [:]

    func begin(goal: String, approvedScopes: [String]) -> CodexBridgeTaskSession {
        let normalizedScopes = Set(approvedScopes.map { $0.lowercased() })
        let session = CodexBridgeTaskSession(
            token: UUID().uuidString,
            goal: goal,
            approvedScopes: normalizedScopes,
            createdAt: Date()
        )
        lock.lock()
        sessions[session.token] = session
        lock.unlock()
        return session
    }

    func approveAdditionalScopes(token: String, goal: String?, approvedScopes: [String]) -> CodexBridgeTaskSession? {
        let normalizedScopes = Set(approvedScopes.map { $0.lowercased() })
        lock.lock()
        guard let existing = sessions[token] else {
            lock.unlock()
            return nil
        }
        let updated = CodexBridgeTaskSession(
            token: existing.token,
            goal: goal?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? goal! : existing.goal,
            approvedScopes: existing.approvedScopes.union(normalizedScopes),
            createdAt: existing.createdAt
        )
        sessions[token] = updated
        lock.unlock()
        return updated
    }

    func end(token: String) -> Bool {
        lock.lock()
        let existed = sessions.removeValue(forKey: token) != nil
        lock.unlock()
        return existed
    }

    func session(for token: String?) -> CodexBridgeTaskSession? {
        guard let token else { return nil }
        lock.lock()
        let session = sessions[token]
        lock.unlock()
        guard let session, Date().timeIntervalSince(session.createdAt) < Self.sessionTTLSeconds else {
            if let session {
                _ = end(token: session.token)
            }
            return nil
        }
        return session
    }
}

private struct CodexBridgeObservationFrame {
    let id: String
    let screenshotHash: String
    let perceptualHash: UInt64?
    let screenshotPath: String
    let imageWidth: CGFloat
    let imageHeight: CGFloat
    let displayFrame: CGRect
    let capturedAt: Date
    let sourceWindowID: UInt32?
    let sourceAppName: String?
    let sourceBundleIdentifier: String?
    let sourceProcessIdentifier: pid_t?
    let sourceWindowTitle: String?
    var visualTargets: [String: Any]?
}

private struct CodexBridgeComparableCapture {
    let imageData: Data
    let cgImage: CGImage
    let imageWidth: Int
    let imageHeight: Int
    let displayFrame: CGRect
    let label: String
    let comparisonRegion: String
    let capturedAt: Date
}

private struct CodexBridgeWindowSnapshot {
    let windowID: UInt32
    let ownerName: String
    let bundleIdentifier: String?
    let processIdentifier: pid_t
    let title: String
    let bounds: CGRect
    let isFrontmostOwner: Bool
}

private struct CodexBridgeRGBASampler {
    let width: Int
    let height: Int
    let bytes: [UInt8]
}

private final class CodexBridgeObservationStore {
    static let shared = CodexBridgeObservationStore()
    static let retentionSeconds: TimeInterval = 60 * 10

    private let lock = NSLock()
    private var frames: [String: CodexBridgeObservationFrame] = [:]
    private var latestID: String?

    func record(
        screenshotHash: String,
        perceptualHash: UInt64?,
        screenshotPath: String,
        imageWidth: Int,
        imageHeight: Int,
        displayFrame: CGRect,
        capturedAt: Date,
        sourceWindow: CodexBridgeWindowSnapshot? = nil,
        inheritedSource: CodexBridgeObservationFrame? = nil
    ) -> CodexBridgeObservationFrame {
        let frontmostApplication = NSWorkspace.shared.frontmostApplication
        let frame = CodexBridgeObservationFrame(
            id: UUID().uuidString,
            screenshotHash: screenshotHash,
            perceptualHash: perceptualHash,
            screenshotPath: screenshotPath,
            imageWidth: CGFloat(imageWidth),
            imageHeight: CGFloat(imageHeight),
            displayFrame: displayFrame,
            capturedAt: capturedAt,
            sourceWindowID: sourceWindow?.windowID ?? inheritedSource?.sourceWindowID,
            sourceAppName: sourceWindow?.ownerName ?? inheritedSource?.sourceAppName ?? frontmostApplication?.localizedName,
            sourceBundleIdentifier: sourceWindow?.bundleIdentifier ?? inheritedSource?.sourceBundleIdentifier ?? frontmostApplication?.bundleIdentifier,
            sourceProcessIdentifier: sourceWindow?.processIdentifier ?? inheritedSource?.sourceProcessIdentifier ?? frontmostApplication?.processIdentifier,
            sourceWindowTitle: sourceWindow?.title ?? inheritedSource?.sourceWindowTitle,
            visualTargets: nil
        )

        lock.lock()
        frames[frame.id] = frame
        latestID = frame.id
        _ = pruneLocked(olderThan: Self.retentionSeconds)
        lock.unlock()

        return frame
    }

    func frame(id: String?) -> CodexBridgeObservationFrame? {
        lock.lock()
        defer { lock.unlock() }

        _ = pruneLocked(olderThan: Self.retentionSeconds)

        if let id {
            return frames[id]
        }

        guard let latestID else { return nil }
        return frames[latestID]
    }

    func storeVisualTargets(_ visualTargets: [String: Any], observationID: String) {
        lock.lock()
        _ = pruneLocked(olderThan: Self.retentionSeconds)
        if var frame = frames[observationID] {
            frame.visualTargets = visualTargets
            frames[observationID] = frame
        }
        lock.unlock()
    }

    func visualTargets(observationID: String?) -> [String: Any]? {
        frame(id: observationID)?.visualTargets
    }

    func snapshots(limit: Int) -> [(frame: CodexBridgeObservationFrame, isLatest: Bool)] {
        lock.lock()
        defer { lock.unlock() }

        _ = pruneLocked(olderThan: Self.retentionSeconds)

        let latest = latestID
        return frames.values
            .sorted { $0.capturedAt > $1.capturedAt }
            .prefix(max(1, limit))
            .map { ($0, $0.id == latest) }
    }

    func cleanup(olderThan seconds: TimeInterval = retentionSeconds) -> [String: Any] {
        lock.lock()
        let beforeCount = frames.count
        let expiredRemoved = pruneLocked(olderThan: seconds)
        let missingScreenshotRemoved = pruneMissingScreenshotsLocked()
        let afterCount = frames.count
        lock.unlock()

        return [
            "metadata_removed": beforeCount - afterCount,
            "expired_metadata_removed": expiredRemoved,
            "missing_screenshot_metadata_removed": missingScreenshotRemoved,
            "metadata_remaining": afterCount
        ]
    }

    private func pruneLocked(olderThan seconds: TimeInterval) -> Int {
        let beforeCount = frames.count
        let cutoff = Date().addingTimeInterval(-seconds)
        frames = frames.filter { $0.value.capturedAt >= cutoff }
        if let latestID, frames[latestID] == nil {
            self.latestID = frames.values.sorted { $0.capturedAt > $1.capturedAt }.first?.id
        }
        return beforeCount - frames.count
    }

    private func pruneMissingScreenshotsLocked() -> Int {
        let beforeCount = frames.count
        let fileManager = FileManager.default
        frames = frames.filter { fileManager.fileExists(atPath: $0.value.screenshotPath) }
        if let latestID, frames[latestID] == nil {
            self.latestID = frames.values.sorted { $0.capturedAt > $1.capturedAt }.first?.id
        }
        return beforeCount - frames.count
    }
}

enum CodexBridgeObservationRecovery {
    private static func codexBridgeCenterProbeRegion(
        imageWidth: CGFloat,
        imageHeight: CGFloat,
        label: String
    ) -> [String: Any] {
        let safeWidth = max(1, imageWidth)
        let safeHeight = max(1, imageHeight)
        let regionWidth = max(1, min(floor(safeWidth / 2), ceil(safeWidth * 0.2), 240))
        let regionHeight = max(1, min(floor(safeHeight / 2), ceil(safeHeight * 0.2), 240))
        let centerX = safeWidth / 2
        let centerY = safeHeight / 2
        return [
            "x": max(0, floor(centerX - regionWidth / 2)),
            "y": max(0, floor(centerY - regionHeight / 2)),
            "width": regionWidth,
            "height": regionHeight,
            "label": label
        ]
    }

    private static func codexBridgeCenterExemplarRegion(
        imageWidth: CGFloat,
        imageHeight: CGFloat
    ) -> [String: Any] {
        let region = codexBridgeCenterProbeRegion(
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            label: "center visual exemplar"
        )
        return [
            "x": region["x"] ?? 0,
            "y": region["y"] ?? 0,
            "width": region["width"] ?? 1,
            "height": region["height"] ?? 1
        ]
    }

    private static func codexBridgeCenterGeometryBasis(
        imageWidth: CGFloat,
        imageHeight: CGFloat
    ) -> [String: Any] {
        return [
            "image_size_pixels": [
                "width": max(1, Int(imageWidth)),
                "height": max(1, Int(imageHeight))
            ],
            "source": "observation",
            "region_policy": "centered 20 percent of the cached observation, capped at 240 pixels per side"
        ]
    }

    static func diagnosticsRecovery(limit: Int = 3) -> [String: Any] {
        let snapshots = CodexBridgeObservationStore.shared.snapshots(limit: max(2, min(limit, 5)))
        guard let latest = snapshots.first?.frame else {
            return [
                "available": false,
                "reason": "no_cached_visual_observations",
                "recommended_next_steps": [[
                    "tool": "visual_grounding_frame",
                    "reason": "capture a fresh action-capable visual observation before retrying the visual workflow",
                    "arguments": [
                        "instruction": "capture a fresh visual frame for diagnostics recovery",
                        "include_image": true
                    ]
                ]]
            ]
        }

        let older = snapshots.dropFirst().first?.frame
        let now = Date()
        let age = now.timeIntervalSince(latest.capturedAt)
        let remainingRetention = max(0, CodexBridgeObservationStore.retentionSeconds - age)
        let screenshotFileExists = FileManager.default.fileExists(atPath: latest.screenshotPath)
        let firstTargetID = ((latest.visualTargets?["accessibility_targets"] as? [[String: Any]])?.first?["id"] as? String)
            ?? ((latest.visualTargets?["visual_targets"] as? [[String: Any]])?.first?["id"] as? String)
        var visualSimilarityArguments: [String: Any] = [
            "observation_id": latest.id,
            "max_results": 12,
            "use_feature_print": true,
            "feature_print_refine_limit": 30,
            "include_exemplar": true
        ]
        if let firstTargetID {
            visualSimilarityArguments["target_id"] = firstTargetID
        } else {
            visualSimilarityArguments["exemplar_region"] = codexBridgeCenterExemplarRegion(
                imageWidth: latest.imageWidth,
                imageHeight: latest.imageHeight
            )
        }
        var actions: [String: Any] = [
            "inspect_cached_frame": [
                "tool": "visual_inspection_bundle",
                "arguments": [
                    "source": "observation",
                    "observation_id": latest.id,
                    "detail_level": "balanced",
                    "include_images": true
                ]
            ],
            "deep_inspect_cached_frame": [
                "tool": "visual_inspection_bundle",
                "arguments": [
                    "source": "observation",
                    "observation_id": latest.id,
                    "detail_level": "deep",
                    "include_images": true,
                    "tile_rows": 3,
                    "tile_columns": 3,
                    "max_attached_tile_images": 4
                ]
            ],
            "read_text": [
                "tool": "read_visual_text",
                "arguments": [
                    "observation_id": latest.id,
                    "max_results": 40
                ]
            ],
            "search_targets": [
                "tool": "search_visual_targets",
                "arguments": [
                    "observation_id": latest.id,
                    "source": "any",
                    "max_results": 20
                ]
            ],
            "visual_similarity": [
                "tool": "find_similar_visual_regions",
                "arguments": visualSimilarityArguments
            ],
            "coordinate_grid": [
                "tool": "coordinate_grid_frame",
                "arguments": [
                    "observation_id": latest.id,
                    "rows": 8,
                    "columns": 12,
                    "include_image": true
                ]
            ],
            "visual_probe": [
                "tool": "probe_visual_observation",
                "arguments": [
                    "observation_id": latest.id,
                    "points": [[
                        "x": latest.imageWidth / 2,
                        "y": latest.imageHeight / 2,
                        "label": "diagnostic center pixel"
                    ]],
                    "regions": [codexBridgeCenterProbeRegion(
                        imageWidth: latest.imageWidth,
                        imageHeight: latest.imageHeight,
                        label: "diagnostic center region"
                    )],
                    "sample_radius_pixels": 2
                ],
                "geometry_basis": codexBridgeCenterGeometryBasis(
                    imageWidth: latest.imageWidth,
                    imageHeight: latest.imageHeight
                )
            ],
            "dry_run_center_action": [
                "tool": "act",
                "arguments": [
                    "action": "click",
                    "observation_id": latest.id,
                    "x": latest.imageWidth / 2,
                    "y": latest.imageHeight / 2,
                    "dry_run": true
                ]
            ],
            "pointer_inspection": [
                "tool": "visual_inspection_bundle",
                "arguments": [
                    "source": "pointer",
                    "observation_id": latest.id,
                    "width": 240,
                    "height": 240,
                    "detail_level": "balanced",
                    "include_images": true
                ]
            ]
        ]

        if let older {
            actions["diff_from_previous"] = [
                "tool": "diff_visual_observations",
                "arguments": [
                    "baseline_observation_id": older.id,
                    "current_observation_id": latest.id,
                    "include_crops": true,
                    "include_image": true,
                    "max_regions": 6
                ]
            ]
        }

        let firstActions: [[String: Any]] = [
            actions["inspect_cached_frame"],
            actions["visual_similarity"],
            actions["read_text"],
            actions["coordinate_grid"],
            actions["diff_from_previous"],
            actions["deep_inspect_cached_frame"]
        ].compactMap { action in
            guard let action = action as? [String: Any],
                  let tool = action["tool"] as? String else { return nil }
            return [
                "tool": tool,
                "reason": "recover from the latest cached visual observation without taking another screenshot",
                "arguments": action["arguments"] as? [String: Any] ?? [:]
            ]
        }

        return [
            "available": true,
            "observation_id": latest.id,
            "age_ms": Int(age * 1000),
            "remaining_retention_ms": Int(remainingRetention * 1000),
            "screenshot_file_exists": screenshotFileExists,
            "cache_status": screenshotFileExists ? "ready" : "screenshot_missing",
            "image_size_pixels": [
                "width": Int(latest.imageWidth),
                "height": Int(latest.imageHeight)
            ],
            "display_frame": [
                "x": latest.displayFrame.origin.x,
                "y": latest.displayFrame.origin.y,
                "width": latest.displayFrame.width,
                "height": latest.displayFrame.height
            ],
            "source_sha256": latest.screenshotHash,
            "screenshot": [
                "observation_id": latest.id,
                "path": latest.screenshotPath,
                "sha256": latest.screenshotHash,
                "file_exists": screenshotFileExists,
                "image_size_pixels": [
                    "width": Int(latest.imageWidth),
                    "height": Int(latest.imageHeight)
                ],
                "display_frame": [
                    "x": latest.displayFrame.origin.x,
                    "y": latest.displayFrame.origin.y,
                    "width": latest.displayFrame.width,
                    "height": latest.displayFrame.height
                ]
            ],
            "recommended_actions": actions,
            "recommended_next_steps": firstActions,
            "usage": screenshotFileExists
                ? "Use visual_recovery.recommended_actions after visual/action failures to inspect, search visually similar regions, OCR, probe, grid, or diff the latest cached frame before recapturing."
                : "The latest observation metadata exists but its screenshot file is missing. Run cleanup_observations, then capture a fresh lossless visual_grounding_frame before acting from screenshot coordinates."
        ]
    }
}

extension CompanionManager {
    func codexBridgeHealth() -> [String: Any] {
        refreshAllPermissions()
        return [
            "ok": true,
            "app": "ThisThat",
            "bridge": "codex-local",
            "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            "external_ai_key_required": false,
            "ai_route": "codex_chatgpt_openai",
            "bundle_identifier": Bundle.main.bundleIdentifier ?? "unknown",
            "app_bundle_path": Bundle.main.bundleURL.path,
            "executable_path": Bundle.main.executableURL?.path ?? "",
            "process_identifier": Int(ProcessInfo.processInfo.processIdentifier),
            "permissions": codexBridgePermissions(),
            "interaction_state": codexBridgeInteractionState(),
            "features": [
                "accessibility_tree": true,
                "screen_capture": true,
                "focus_highlight": true,
                "local_visual_index": true,
                "native_detector_available": NativeElementDetector.shared.isAvailable,
                "cua_driver_core": true,
                "external_ai_key_required": false
            ]
        ]
    }

    func codexBridgePermissionPreflight(_ arguments: [String: Any]) -> [String: Any] {
        refreshAllPermissions()

        let requestedPermissions = codexBridgeRequestedPermissionNames(arguments["permissions"])
        let openSettings = codexBridgeBool(arguments["open_settings"], defaultValue: false)
        let requestPrompts = codexBridgeBool(arguments["request_prompts"], defaultValue: false)
        var openedSettings: [String] = []
        var requestedPrompts: [[String: Any]] = []

        if requestPrompts {
            for permission in requestedPermissions {
                switch permission {
                case "accessibility":
                    let destination = WindowPositionManager.requestAccessibilityPermission()
                    requestedPrompts.append([
                        "permission": permission,
                        "presentation": codexBridgePermissionDestinationName(destination)
                    ])
                case "screen_recording":
                    let destination = WindowPositionManager.requestScreenRecordingPermission()
                    requestedPrompts.append([
                        "permission": permission,
                        "presentation": codexBridgePermissionDestinationName(destination)
                    ])
                case "screen_content":
                    requestScreenContentPermission()
                    requestedPrompts.append([
                        "permission": permission,
                        "presentation": "screen_content_capture_request"
                    ])
                default:
                    break
                }
            }
        }

        if openSettings {
            for permission in requestedPermissions {
                switch permission {
                case "accessibility":
                    WindowPositionManager.openAccessibilitySettings()
                    openedSettings.append(permission)
                case "screen_recording":
                    WindowPositionManager.openScreenRecordingSettings()
                    openedSettings.append(permission)
                case "screen_content":
                    WindowPositionManager.openScreenRecordingSettings()
                    openedSettings.append("screen_recording")
                default:
                    break
                }
            }
        }

        refreshAllPermissions()
        let permissions = codexBridgePermissions()
        let missing = requestedPermissions.filter { permission in
            (permissions[permission] as? Bool) != true
        }

        return [
            "ok": true,
            "permissions": permissions,
            "requested_permissions": requestedPermissions,
            "missing_permissions": missing,
            "opened_settings": openedSettings,
            "requested_prompts": requestedPrompts,
            "app_bundle_path": Bundle.main.bundleURL.path,
            "guidance": codexBridgePermissionGuidance(missingPermissions: missing)
        ]
    }

    func codexBridgeHighlightContext() -> [String: Any] {
        guard let context = lastFocusHighlightContext else {
            return [
                "ok": true,
                "has_highlight": false,
                "highlight_history": codexBridgeHighlightHistorySummary(),
                "highlights": focusHighlightHistory.map(codexDictionary(for:)),
                "interaction_state": codexBridgeInteractionState()
            ]
        }

        return [
            "ok": true,
            "has_highlight": true,
            "highlight": codexDictionary(for: context),
            "highlight_history": codexBridgeHighlightHistorySummary(),
            "highlights": focusHighlightHistory.map(codexDictionary(for:)),
            "interaction_state": codexBridgeInteractionState(),
            "recommended_actions": codexBridgeHighlightRecommendedActions(context)
        ]
    }

    private func codexBridgeHighlightHistorySummary() -> [String: Any] {
        [
            "count": focusHighlightHistory.count,
            "limit": 50,
            "order": "newest_first",
            "latest_highlight_id": lastFocusHighlightContext?.id.uuidString as Any? ?? NSNull(),
            "codex_usage": "Use highlights[0] as the latest Control+Shift highlight. If the user painted multiple areas, inspect the highlights array in newest-first order; pass highlight_id or highlight_index to highlight_visual_frame for a specific saved region."
        ]
    }

    private func codexBridgeHighlightFrameRecoveryPlan(
        instruction: String?,
        includeImage: Bool,
        imageFormat: CompanionScreenCaptureImageFormat
    ) -> [[String: Any]] {
        [
            [
                "tool": "get_highlight_context",
                "reason": "Check whether a painted focus highlight exists and whether it is fresh before retrying highlight_visual_frame.",
                "arguments": [:]
            ],
            [
                "tool": "observe_desktop",
                "reason": "Recover current desktop and window context while waiting for the user to paint or refresh the highlight.",
                "arguments": [
                    "force_visual": true,
                    "include_image": false
                ]
            ],
            [
                "tool": "visual_inspection_bundle",
                "reason": "If the user intended a visible region but no highlight exists, establish a fresh visual packet before choosing coordinates.",
                "arguments": [
                    "instruction": instruction ?? "inspect current desktop context after missing highlight",
                    "source": "desktop",
                    "detail_level": "balanced",
                    "include_images": includeImage,
                    "image_format": imageFormat == .png ? "png" : "jpeg"
                ]
            ],
            [
                "tool": "permission_preflight",
                "reason": "If a highlight exists but the crop failed, verify screen capture and accessibility permissions for the signed companion.",
                "arguments": [
                    "permissions": ["accessibility", "screen_recording", "screen_content"],
                    "request_prompts": false,
                    "open_settings": false
                ]
            ]
        ]
    }

    private func codexBridgeHighlightFrameFailure(
        _ message: String,
        hasHighlight: Bool,
        arguments: [String: Any],
        imageFormat: CompanionScreenCaptureImageFormat
    ) -> [String: Any] {
        [
            "ok": false,
            "has_highlight": hasHighlight,
            "error": message,
            "recommended_next_steps": codexBridgeHighlightFrameRecoveryPlan(
                instruction: arguments["instruction"] as? String,
                includeImage: arguments["include_image"] as? Bool ?? true,
                imageFormat: imageFormat
            ),
            "codex_usage": "The highlighted visual frame is not action-ready. Do not guess what 'this area' means from stale or missing highlight state; use recommended_next_steps to recover highlight context, observe the desktop, or verify permissions before acting."
        ]
    }

    func codexBridgeHighlightVisualFrame(_ arguments: [String: Any]) async -> [String: Any] {
        let imageFormat = codexBridgeRequestedImageFormat(arguments)

        guard let context = focusHighlightContext(for: arguments) else {
            return codexBridgeHighlightFrameFailure(
                "No focus highlight is available. Paint a highlight first, then call highlight_visual_frame.",
                hasHighlight: false,
                arguments: arguments,
                imageFormat: imageFormat
            )
        }

        let margin = max(0, min(coerceCGFloat(arguments["margin"]) ?? 48, 500))
        let includeAnnotations = arguments["include_annotations"] as? Bool ?? false

        do {
            let captures = try await CompanionScreenCaptureUtility.captureAllScreensAsJPEG(imageFormat: imageFormat)
            let intersectingCaptures = captures.compactMap { capture -> (capture: CompanionScreenCapture, intersection: CGRect)? in
                let intersection = capture.displayFrame.intersection(context.globalAppKitBoundingRect)
                guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { return nil }
                return (capture, intersection)
            }
            guard let capture = intersectingCaptures.max(by: { lhs, rhs in
                (lhs.intersection.width * lhs.intersection.height) < (rhs.intersection.width * rhs.intersection.height)
            })?.capture else {
                return codexBridgeHighlightFrameFailure(
                    "The current highlight does not intersect any captured display.",
                    hasHighlight: true,
                    arguments: arguments,
                    imageFormat: imageFormat
                )
            }

            let cropGlobalRect = context.globalAppKitBoundingRect
                .insetBy(dx: -margin, dy: -margin)
                .intersection(capture.displayFrame)
            guard !cropGlobalRect.isNull, cropGlobalRect.width > 2, cropGlobalRect.height > 2 else {
                return codexBridgeHighlightFrameFailure(
                    "The highlighted region is too small to crop.",
                    hasHighlight: true,
                    arguments: arguments,
                    imageFormat: imageFormat
                )
            }

            let cropPixelRect = codexScreenshotPixelRect(
                forGlobalRect: cropGlobalRect,
                imageSize: CGSize(
                    width: capture.screenshotWidthInPixels,
                    height: capture.screenshotHeightInPixels
                ),
                displayFrame: capture.displayFrame
            ).integral
            let highlightedGlobalRect = context.globalAppKitBoundingRect.intersection(cropGlobalRect)

            guard let fullImage = CompanionManager.cgImage(from: capture.imageData),
                  let croppedImage = fullImage.cropping(to: cropPixelRect),
                  let cropData = codexBridgeImageRepresentation(for: croppedImage, format: imageFormat) else {
                return codexBridgeHighlightFrameFailure(
                    "Unable to crop highlighted visual frame.",
                    hasHighlight: true,
                    arguments: arguments,
                    imageFormat: imageFormat
                )
            }
            let highlightRectPixels = codexScreenshotPixelRect(
                forGlobalRect: highlightedGlobalRect,
                imageSize: CGSize(width: croppedImage.width, height: croppedImage.height),
                displayFrame: cropGlobalRect
            ).integral
            let highlightCenterPixels = CGPoint(x: highlightRectPixels.midX, y: highlightRectPixels.midY)

            let cropHash = SHA256.hash(data: cropData)
                .map { String(format: "%02x", $0) }
                .joined()
            let cropPerceptualHash = ScreenshotPerceptualHash.perceptualHash(forCGImage: croppedImage)
            let cropURL = try codexBridgeWriteScreenshot(cropData, prefix: "highlight")
            let observationFrame = CodexBridgeObservationStore.shared.record(
                screenshotHash: cropHash,
                perceptualHash: cropPerceptualHash,
                screenshotPath: cropURL.path,
                imageWidth: croppedImage.width,
                imageHeight: croppedImage.height,
                displayFrame: cropGlobalRect,
                capturedAt: Date(),
                sourceWindow: lastFocusHighlightContext?.hoveredWindow.map {
                    CodexBridgeWindowSnapshot(
                        windowID: UInt32($0.windowID ?? 0),
                        ownerName: $0.appName,
                        bundleIdentifier: $0.bundleIdentifier,
                        processIdentifier: $0.processIdentifier,
                        title: $0.windowTitle ?? "",
                        bounds: $0.globalAppKitFrame,
                        isFrontmostOwner: NSWorkspace.shared.frontmostApplication?.processIdentifier == $0.processIdentifier
                    )
                }
            )

            let detected = await NativeElementDetector.shared.detectElements(in: croppedImage)
            let detectorCache = NativeElementDetector.shared.getCachedElements()
            LocalPerceptionTargetCache.shared.update(
                elements: detectorCache.elements,
                imageSize: CGSize(width: croppedImage.width, height: croppedImage.height),
                displayFrame: cropGlobalRect
            )
            let visualTargets = codexBridgeVisualTargets(
                accessibilityMarks: [],
                detectorElements: detectorCache.elements,
                observationID: observationFrame.id,
                imageSize: CGSize(width: croppedImage.width, height: croppedImage.height),
                displayFrame: cropGlobalRect
            )
            CodexBridgeObservationStore.shared.storeVisualTargets(
                visualTargets,
                observationID: observationFrame.id
            )

            let screenshotPayload: [String: Any] = [
                "observation_id": observationFrame.id,
                "path": cropURL.path,
                "sha256": cropHash,
                "perceptual_hash": codexPerceptualHashString(cropPerceptualHash),
                "highlight_rect_pixels": codexDictionary(for: highlightRectPixels),
                "highlight_center_pixels": [
                    "x": highlightCenterPixels.x,
                    "y": highlightCenterPixels.y
                ],
                "image_size_pixels": [
                    "width": croppedImage.width,
                    "height": croppedImage.height
                ],
                "display_frame": codexDictionary(for: cropGlobalRect),
                "coordinate_transform": codexBridgeCoordinateTransform(
                    observationID: observationFrame.id,
                    imageWidth: CGFloat(croppedImage.width),
                    imageHeight: CGFloat(croppedImage.height),
                    displayFrame: cropGlobalRect
                ),
                "source_display_frame": codexDictionary(for: capture.displayFrame),
                "source_crop_pixels": codexDictionary(for: cropPixelRect),
                "captured_at": ISO8601DateFormatter().string(from: observationFrame.capturedAt)
            ]
            let screenPayload: [String: Any] = [
                "observation_id": observationFrame.id,
                "path": cropURL.path,
                "sha256": cropHash,
                "perceptual_hash": codexPerceptualHashString(cropPerceptualHash),
                "highlight_rect_pixels": codexDictionary(for: highlightRectPixels),
                "highlight_center_pixels": [
                    "x": highlightCenterPixels.x,
                    "y": highlightCenterPixels.y
                ],
                "image_size_pixels": [
                    "width": croppedImage.width,
                    "height": croppedImage.height
                ],
                "display_frame": codexDictionary(for: cropGlobalRect),
                "coordinate_transform": codexBridgeCoordinateTransform(
                    observationID: observationFrame.id,
                    imageWidth: CGFloat(croppedImage.width),
                    imageHeight: CGFloat(croppedImage.height),
                    displayFrame: cropGlobalRect
                ),
                "captured_at": ISO8601DateFormatter().string(from: observationFrame.capturedAt)
            ]
            var payload: [String: Any] = [
                "ok": true,
                "has_highlight": true,
                "observation_id": observationFrame.id,
                "highlight": codexDictionary(for: context),
                "screenshot": screenshotPayload,
                "screens": [screenPayload],
                "visual_index": [
                    "element_count": detected.count,
                    "cache_age_ms": detectorCache.cacheAgeMs,
                    "image_size": detectorCache.imageSize,
                    "elements": detectorCache.elements
                ],
                "visual_targets": visualTargets,
                "coordinate_contract": [
                    "observation_id": observationFrame.id,
                    "screenshot_origin": "top_left",
                    "screenshot_units": "pixels",
                    "display_frame_origin": "AppKit global bottom_left",
                    "highlight_rect_pixels": codexDictionary(for: highlightRectPixels),
                    "highlight_center_pixels": [
                        "x": highlightCenterPixels.x,
                        "y": highlightCenterPixels.y
                    ],
                    "coordinate_transform": codexBridgeCoordinateTransform(
                        observationID: observationFrame.id,
                        imageWidth: CGFloat(croppedImage.width),
                        imageHeight: CGFloat(croppedImage.height),
                        displayFrame: cropGlobalRect
                    ),
                    "act_coordinate_options": [
                        "Pass this highlight crop observation_id plus x/y crop pixels.",
                        "Use highlight_center_pixels for a dry-run click/hover into the painted area.",
                        "The bridge maps crop pixels into global AppKit coordinates using the crop display_frame."
                    ]
                ],
                "preferred_actions": [
                    "dry_run_click_highlight_center": [
                        "tool": "act",
                        "arguments": [
                            "action": "click",
                            "observation_id": observationFrame.id,
                            "x": highlightCenterPixels.x,
                            "y": highlightCenterPixels.y,
                            "dry_run": true
                        ]
                    ],
                    "hover_highlight_center": [
                        "tool": "act",
                        "arguments": [
                            "action": "hover",
                            "observation_id": observationFrame.id,
                            "x": highlightCenterPixels.x,
                            "y": highlightCenterPixels.y
                        ]
                    ],
                    "inspect_highlight_region": [
                        "tool": "visual_inspection_bundle",
                        "arguments": [
                            "source": "crop",
                            "observation_id": observationFrame.id,
                            "x": highlightRectPixels.origin.x,
                            "y": highlightRectPixels.origin.y,
                            "width": highlightRectPixels.width,
                            "height": highlightRectPixels.height,
                            "instruction": "inspect the exact painted highlight region"
                        ]
                    ]
                ]
            ]

            if includeAnnotations,
               let annotated = codexBridgeAnnotatedScreenshotPayload(
                screenshotPath: cropURL.path,
                observationID: observationFrame.id,
                visualTargets: visualTargets,
                imageSize: CGSize(width: croppedImage.width, height: croppedImage.height),
                displayFrame: cropGlobalRect
               ) {
                payload["annotated_screenshot"] = annotated
                payload["annotation_usage"] = "Use target ids printed on the annotated highlight image with resolve_target or act."
            }

            return payload
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
    }

    private func focusHighlightContext(for arguments: [String: Any]) -> FocusHighlightContext? {
        if let highlightID = arguments["highlight_id"] as? String,
           !highlightID.isEmpty,
           let context = focusHighlightHistory.first(where: { $0.id.uuidString == highlightID }) {
            return context
        }

        if let highlightIndex = coerceInt(arguments["highlight_index"]),
           highlightIndex >= 0,
           highlightIndex < focusHighlightHistory.count {
            return focusHighlightHistory[highlightIndex]
        }

        return lastFocusHighlightContext
    }

    func codexBridgeListWindows() -> [String: Any] {
        let frontmostApplication = NSWorkspace.shared.frontmostApplication
        let windows = codexBridgeVisibleWindows().map(codexDictionary(for:))

        return [
            "ok": true,
            "frontmost_app": [
                "name": frontmostApplication?.localizedName as Any? ?? NSNull(),
                "bundle_identifier": frontmostApplication?.bundleIdentifier as Any? ?? NSNull(),
                "process_identifier": frontmostApplication.map { Int($0.processIdentifier) } as Any? ?? NSNull()
            ],
            "window_count": windows.count,
            "windows": windows
        ]
    }

    func codexBridgeWindowVisualFrame(_ arguments: [String: Any]) async -> [String: Any] {
        guard let window = codexBridgeSelectWindow(arguments) else {
            return [
                "ok": false,
                "error": "No matching visible window found. Call list_windows first, or pass window_id/app/title."
            ]
        }

        guard let image = CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            CGWindowID(window.windowID),
            [.bestResolution, .boundsIgnoreFraming]
        ) else {
            return [
                "ok": false,
                "error": "Unable to capture window \(window.windowID). Screen Recording permission may be missing or the window may no longer be capturable."
            ]
        }

        let imageFormat = codexBridgeRequestedImageFormat(arguments)
        guard let imageData = codexBridgeImageRepresentation(for: image, format: imageFormat, jpegCompressionQuality: 0.92) else {
            return ["ok": false, "error": "Unable to encode captured window image."]
        }

        do {
            let hash = SHA256.hash(data: imageData)
                .map { String(format: "%02x", $0) }
                .joined()
            let perceptualHash = ScreenshotPerceptualHash.perceptualHash(forCGImage: image)
            let imageURL = try codexBridgeWriteScreenshot(imageData, prefix: "window")
            let observationFrame = CodexBridgeObservationStore.shared.record(
                screenshotHash: hash,
                perceptualHash: perceptualHash,
                screenshotPath: imageURL.path,
                imageWidth: image.width,
                imageHeight: image.height,
                displayFrame: window.bounds,
                capturedAt: Date(),
                sourceWindow: window
            )

            let detected = await NativeElementDetector.shared.detectElements(in: image)
            let detectorCache = NativeElementDetector.shared.getCachedElements()
            LocalPerceptionTargetCache.shared.update(
                elements: detectorCache.elements,
                imageSize: CGSize(width: image.width, height: image.height),
                displayFrame: window.bounds
            )

            let windowAccessibilityMarks = AccessibilityTreeResolver()
                .setOfMarksForTargetApp(hint: window.ownerName) ?? []
            let visualTargets = codexBridgeVisualTargets(
                accessibilityMarks: windowAccessibilityMarks,
                detectorElements: detectorCache.elements,
                observationID: observationFrame.id,
                imageSize: CGSize(width: image.width, height: image.height),
                displayFrame: window.bounds
            )
            CodexBridgeObservationStore.shared.storeVisualTargets(
                visualTargets,
                observationID: observationFrame.id
            )

            let dateFormatter = ISO8601DateFormatter()
            let remainingRetention = max(0, CodexBridgeObservationStore.retentionSeconds - Date().timeIntervalSince(observationFrame.capturedAt))
            let expiresAt = observationFrame.capturedAt.addingTimeInterval(CodexBridgeObservationStore.retentionSeconds)
            let screenshotFileExists = FileManager.default.fileExists(atPath: imageURL.path)
            let cacheStatus = screenshotFileExists ? "ready" : "screenshot_missing"
            let windowScreenshotPayload: [String: Any] = [
                "observation_id": observationFrame.id,
                "path": imageURL.path,
                "sha256": hash,
                "perceptual_hash": codexPerceptualHashString(perceptualHash),
                "image_size_pixels": [
                    "width": image.width,
                    "height": image.height
                ],
                "display_frame": codexDictionary(for: window.bounds),
                "captured_at": dateFormatter.string(from: observationFrame.capturedAt),
                "expires_at": dateFormatter.string(from: expiresAt),
                "remaining_retention_ms": Int(remainingRetention * 1000),
                "screenshot_file_exists": screenshotFileExists,
                "cache_status": cacheStatus,
                "cache_lifecycle": [
                    "retention_seconds": Int(CodexBridgeObservationStore.retentionSeconds),
                    "captured_at": dateFormatter.string(from: observationFrame.capturedAt),
                    "expires_at": dateFormatter.string(from: expiresAt),
                    "age_ms": Int(Date().timeIntervalSince(observationFrame.capturedAt) * 1000),
                    "remaining_retention_ms": Int(remainingRetention * 1000),
                    "screenshot_file_exists": screenshotFileExists,
                    "cache_status": cacheStatus,
                    "codex_usage": "Only use this observation_id for screenshot-pixel actions while cache_status is ready and screenshot_file_exists is true. After expiry or cleanup, recapture a fresh visual frame before acting from pixels."
                ]
            ]

            var payload: [String: Any] = [
                "ok": true,
                "observation_id": observationFrame.id,
                "window": codexDictionary(for: window),
                "screenshot": windowScreenshotPayload,
                "screens": [windowScreenshotPayload],
                "visual_index": [
                    "element_count": detected.count,
                    "accessibility_mark_count": windowAccessibilityMarks.count,
                    "cache_age_ms": detectorCache.cacheAgeMs,
                    "image_size": detectorCache.imageSize,
                    "elements": detectorCache.elements
                ],
                "visual_targets": visualTargets,
                "coordinate_contract": [
                    "observation_id": observationFrame.id,
                    "screenshot_origin": "top_left",
                    "screenshot_units": "pixels",
                    "display_frame_origin": "AppKit global bottom_left",
                    "act_coordinate_options": [
                        "Pass observation_id plus x/y screenshot pixels from this window frame.",
                        "The bridge maps window-frame pixels into global AppKit coordinates using the captured window bounds."
                    ]
                ]
            ]

            if arguments["include_annotations"] as? Bool == true,
               let annotated = codexBridgeAnnotatedScreenshotPayload(
                screenshotPath: imageURL.path,
                observationID: observationFrame.id,
                visualTargets: visualTargets,
                imageSize: CGSize(width: image.width, height: image.height),
                displayFrame: window.bounds
               ) {
                payload["annotated_screenshot"] = annotated
                payload["annotation_usage"] = "Use target ids printed on the annotated window image with resolve_target or act."
            }

            return payload
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
    }

    func codexBridgeActivateWindow(_ arguments: [String: Any]) async -> [String: Any] {
        guard let window = codexBridgeSelectWindow(arguments) else {
            return [
                "ok": false,
                "error": "No matching visible window found. Call list_windows first, or pass window_id/app/title."
            ]
        }

        guard let application = NSRunningApplication(processIdentifier: window.processIdentifier) else {
            return [
                "ok": false,
                "window": codexDictionary(for: window),
                "error": "The selected window owner is no longer running."
            ]
        }

        application.unhide()
        application.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        let raisedWindow = codexBridgeRaiseAccessibilityWindow(
            processIdentifier: window.processIdentifier,
            title: window.title,
            expectedBounds: window.bounds
        )

        let waitMs = max(0, min(arguments["wait_ms"] as? Int ?? 300, 2_000))
        if waitMs > 0 {
            try? await Task.sleep(nanoseconds: UInt64(waitMs) * 1_000_000)
        }

        let frontmost = NSWorkspace.shared.frontmostApplication
        return [
            "ok": true,
            "window": codexDictionary(for: window),
            "activated_app": [
                "name": application.localizedName as Any? ?? NSNull(),
                "bundle_identifier": application.bundleIdentifier as Any? ?? NSNull(),
                "process_identifier": Int(application.processIdentifier)
            ],
            "frontmost_app": [
                "name": frontmost?.localizedName as Any? ?? NSNull(),
                "bundle_identifier": frontmost?.bundleIdentifier as Any? ?? NSNull(),
                "process_identifier": frontmost.map { Int($0.processIdentifier) } as Any? ?? NSNull()
            ],
            "raised_accessibility_window": raisedWindow,
            "settle_wait_ms": waitMs
        ]
    }

    func codexBridgeObserve(
        forceVisual: Bool,
        includeAllScreens: Bool = false,
        includeAnnotations: Bool = false,
        imageFormat: CompanionScreenCaptureImageFormat = .jpeg
    ) async -> [String: Any] {
        refreshAllPermissions()

        var payload: [String: Any] = [
            "ok": true,
            "permissions": codexBridgePermissions(),
            "frontmost_app": NSWorkspace.shared.frontmostApplication?.localizedName ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown",
            "highlight": codexBridgeHighlightContext()["highlight"] ?? NSNull()
        ]

        let resolver = AccessibilityTreeResolver()
        let accessibilityMarks = resolver.setOfMarksForTargetApp(hint: nil)
        if let marks = accessibilityMarks {
            payload["accessibility_marks"] = marks.map {
                [
                    "role": $0.role,
                    "label": $0.label,
                    "center": ["x": $0.center.x, "y": $0.center.y],
                    "frame": codexDictionary(for: $0.frame)
                ]
            }
            payload["accessibility_marks_compact"] = AccessibilityTreeResolver.formatMarks(marks)
        } else {
            payload["accessibility_marks"] = []
            payload["accessibility_warning"] = "No AX marks available for the current target app."
        }

        guard forceVisual else {
            return payload
        }

        do {
            let captures = try await CompanionScreenCaptureUtility.captureAllScreensAsJPEG(imageFormat: imageFormat)
            guard let primary = captures.first else {
                payload["visual_warning"] = "No screen captures returned."
                return payload
            }

            var screenPayloads: [[String: Any]] = []
            for (index, capture) in captures.enumerated() {
                let screenHash = SHA256.hash(data: capture.imageData)
                    .map { String(format: "%02x", $0) }
                    .joined()
                let image = CompanionManager.cgImage(from: capture.imageData)
                let perceptualHash = image.flatMap { ScreenshotPerceptualHash.perceptualHash(forCGImage: $0) }
                let screenURL = try codexBridgeWriteScreenshot(capture.imageData)
                let screenFrame = CodexBridgeObservationStore.shared.record(
                    screenshotHash: screenHash,
                    perceptualHash: perceptualHash,
                    screenshotPath: screenURL.path,
                    imageWidth: capture.screenshotWidthInPixels,
                    imageHeight: capture.screenshotHeightInPixels,
                    displayFrame: capture.displayFrame,
                    capturedAt: capture.captureTimestamp
                )
                var screenPayload = codexBridgeScreenshotPayload(
                    capture: capture,
                    observationID: screenFrame.id,
                    hash: screenHash,
                    perceptualHash: perceptualHash,
                    path: screenURL.path
                )

                if includeAllScreens || index == 0,
                   let image {
                    let detected = await NativeElementDetector.shared.detectElements(in: image)
                    let detectorCache = NativeElementDetector.shared.getCachedElements()
                    if index == 0 {
                        LocalPerceptionTargetCache.shared.update(
                            elements: detectorCache.elements,
                            imageSize: CGSize(width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels),
                            displayFrame: capture.displayFrame
                        )
                    }
                    let visualTargets = codexBridgeVisualTargets(
                        accessibilityMarks: accessibilityMarks ?? [],
                        detectorElements: detectorCache.elements,
                        observationID: screenFrame.id,
                        imageSize: CGSize(width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels),
                        displayFrame: capture.displayFrame
                    )
                    CodexBridgeObservationStore.shared.storeVisualTargets(
                        visualTargets,
                        observationID: screenFrame.id
                    )
                    screenPayload["visual_index"] = [
                        "element_count": detected.count,
                        "cache_age_ms": detectorCache.cacheAgeMs,
                        "image_size": detectorCache.imageSize,
                        "elements": detectorCache.elements
                    ]
                    screenPayload["visual_targets"] = visualTargets
                } else if includeAllScreens {
                    screenPayload["visual_warning"] = "Unable to decode captured image for local visual detection on this screen."
                }

                screenPayloads.append(screenPayload)
            }

            guard let primaryPayload = screenPayloads.first,
                  let primaryObservationID = primaryPayload["observation_id"] as? String else {
                payload["visual_warning"] = "No screen payloads returned."
                return payload
            }
            payload["observation_id"] = primaryObservationID
            payload["screenshot"] = primaryPayload
            payload["screens"] = includeAllScreens ? screenPayloads : [primaryPayload]
            payload["coordinate_contract"] = [
                "observation_id": primaryObservationID,
                "screenshot_origin": "top_left",
                "screenshot_units": "pixels",
                "display_frame_origin": "AppKit global bottom_left",
                "coordinate_transform": codexBridgeCoordinateTransform(
                    observationID: primaryObservationID,
                    imageWidth: CGFloat(primary.screenshotWidthInPixels),
                    imageHeight: CGFloat(primary.screenshotHeightInPixels),
                    displayFrame: primary.displayFrame
                ),
                "act_coordinate_options": [
                    "Preferred for visual targets: pass observation_id plus x/y screenshot pixels.",
                    "Fallback: pass x/y plus image_width/image_height/display_frame from this payload.",
                    "Last resort: pass global_x/global_y in AppKit global coordinates."
                ],
                "pixel_to_global_formula": "global_x = display_frame.x + (x / image_width) * display_frame.width; global_y = display_frame.y + display_frame.height - (y / image_height) * display_frame.height"
            ]

            if let visualTargets = primaryPayload["visual_targets"] as? [String: Any] {
                payload["visual_index"] = primaryPayload["visual_index"] ?? NSNull()
                payload["visual_targets"] = visualTargets
                if includeAnnotations,
                   let screenshotPath = primaryPayload["path"] as? String,
                   let annotated = codexBridgeAnnotatedScreenshotPayload(
                    screenshotPath: screenshotPath,
                    observationID: primaryObservationID,
                    visualTargets: visualTargets,
                    imageSize: CGSize(
                        width: primary.screenshotWidthInPixels,
                        height: primary.screenshotHeightInPixels
                    ),
                    displayFrame: primary.displayFrame
                   ) {
                    payload["annotated_screenshot"] = annotated
                    payload["annotation_usage"] = "Use target ids printed on the annotated image with resolve_target or act. The original screenshot remains available in screenshot.path when an unobstructed image is needed."
                }
            } else {
                payload["visual_warning"] = "Unable to decode captured image for local visual detection."
            }
        } catch {
            payload["visual_warning"] = error.localizedDescription
        }

        return payload
    }

	    func codexBridgeCropObservation(_ arguments: [String: Any]) async -> [String: Any] {
	        guard let frame = CodexBridgeObservationStore.shared.frame(id: arguments["observation_id"] as? String) else {
	            return codexBridgeMissingCachedObservationRecovery(
	                arguments,
	                error: "No matching observation frame is cached. Call visual_grounding_frame first."
	            )
	        }
        guard let x = coerceCGFloat(arguments["x"]),
              let y = coerceCGFloat(arguments["y"]),
              let width = coerceCGFloat(arguments["width"]),
              let height = coerceCGFloat(arguments["height"]) else {
            return ["ok": false, "error": "Crop requires x, y, width, and height in screenshot pixels."]
        }

        let cropRect = CGRect(
            x: max(0, min(x, frame.imageWidth)),
            y: max(0, min(y, frame.imageHeight)),
            width: max(1, min(width, frame.imageWidth - max(0, min(x, frame.imageWidth)))),
            height: max(1, min(height, frame.imageHeight - max(0, min(y, frame.imageHeight))))
        ).integral

        let imageFormat = codexBridgeRequestedImageFormat(arguments)
	        guard let image = NSImage(contentsOfFile: frame.screenshotPath),
	              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
	              let cropped = cgImage.cropping(to: cropRect),
	              let jpegData = codexBridgeImageRepresentation(for: cropped, format: imageFormat) else {
	            return codexBridgeUnavailableCachedScreenshotRecovery(
	                frame,
	                error: "Unable to crop cached observation image."
	            )
	        }

        do {
            let cropURL = try codexBridgeWriteScreenshot(jpegData, prefix: "crop")
            let cropHash = SHA256.hash(data: jpegData)
                .map { String(format: "%02x", $0) }
                .joined()
            let cropPerceptualHash = ScreenshotPerceptualHash.perceptualHash(forCGImage: cropped)
            let cropDisplayFrame = codexScreenshotPixelRectToGlobalRect(
                cropRect,
                imageSize: CGSize(width: frame.imageWidth, height: frame.imageHeight),
                displayFrame: frame.displayFrame
            )
            let observationFrame = CodexBridgeObservationStore.shared.record(
                screenshotHash: cropHash,
                perceptualHash: cropPerceptualHash,
                screenshotPath: cropURL.path,
                imageWidth: cropped.width,
                imageHeight: cropped.height,
                displayFrame: cropDisplayFrame,
                capturedAt: Date(),
                inheritedSource: frame
            )

            let detected = await NativeElementDetector.shared.detectElements(in: cropped)
            let detectorCache = NativeElementDetector.shared.getCachedElements()
            LocalPerceptionTargetCache.shared.update(
                elements: detectorCache.elements,
                imageSize: CGSize(width: cropped.width, height: cropped.height),
                displayFrame: cropDisplayFrame
            )
            let visualTargets = codexBridgeVisualTargets(
                accessibilityMarks: [],
                detectorElements: detectorCache.elements,
                observationID: observationFrame.id,
                imageSize: CGSize(width: cropped.width, height: cropped.height),
                displayFrame: cropDisplayFrame
            )
            CodexBridgeObservationStore.shared.storeVisualTargets(
                visualTargets,
                observationID: observationFrame.id
            )

            let screenshot: [String: Any] = [
                "observation_id": observationFrame.id,
                "path": cropURL.path,
                "sha256": cropHash,
                "perceptual_hash": codexPerceptualHashString(cropPerceptualHash),
                "image_size_pixels": [
                    "width": cropped.width,
                    "height": cropped.height
                ],
                "display_frame": codexDictionary(for: cropDisplayFrame),
                "source_observation_id": frame.id,
                "source_crop_pixels": codexDictionary(for: cropRect),
                "captured_at": ISO8601DateFormatter().string(from: observationFrame.capturedAt)
            ]

            var payload: [String: Any] = [
                "ok": true,
                "source_observation_id": frame.id,
                "observation_id": observationFrame.id,
                "source_sha256": frame.screenshotHash,
                "screenshot": screenshot,
                "screens": [screenshot],
                "crop": [
                    "observation_id": observationFrame.id,
                    "path": cropURL.path,
                    "sha256": cropHash,
                    "perceptual_hash": codexPerceptualHashString(cropPerceptualHash),
                    "source_rect_pixels": codexDictionary(for: cropRect),
                    "image_size_pixels": [
                        "width": cropped.width,
                        "height": cropped.height
                    ],
                    "display_frame": codexDictionary(for: cropDisplayFrame)
                ],
                "visual_index": [
                    "element_count": detected.count,
                    "cache_age_ms": detectorCache.cacheAgeMs,
                    "image_size": detectorCache.imageSize,
                    "elements": detectorCache.elements
                ],
                "visual_targets": visualTargets,
                "coordinate_contract": [
                    "observation_id": observationFrame.id,
                    "screenshot_origin": "top_left",
                    "screenshot_units": "pixels",
                    "display_frame_origin": "AppKit global bottom_left",
                    "coordinate_transform": codexBridgeCoordinateTransform(
                        observationID: observationFrame.id,
                        imageWidth: CGFloat(cropped.width),
                        imageHeight: CGFloat(cropped.height),
                        displayFrame: cropDisplayFrame
                    ),
                    "act_coordinate_options": [
                        "Use this crop observation_id plus x/y crop pixels for visual-only actions inside the crop.",
                        "The bridge maps crop pixels back to the source observation global area using the crop display_frame.",
                        "Use search_visual_targets, read_visual_text, target_visual_frame, coordinate_grid_frame, or tile_visual_observation against this crop observation_id."
                    ]
                ],
                "recommended_next_steps": [
                    [
                        "tool": "search_visual_targets",
                        "reason": "Search local OCR/detector targets inside the crop before taking another screenshot.",
                        "arguments": [
                            "observation_id": observationFrame.id,
                            "query": arguments["query"] as? String ?? "",
                            "max_results": 20
                        ]
                    ],
                    [
                        "tool": "coordinate_grid_frame",
                        "reason": "Overlay crop-local coordinates if the target is visible but not detected.",
                        "arguments": [
                            "observation_id": observationFrame.id,
                            "rows": 6,
                            "columns": 8
                        ]
                    ]
                ]
            ]

            if arguments["include_annotations"] as? Bool == true,
               let annotated = codexBridgeAnnotatedScreenshotPayload(
                screenshotPath: cropURL.path,
                observationID: observationFrame.id,
                visualTargets: visualTargets,
                imageSize: CGSize(width: cropped.width, height: cropped.height),
                displayFrame: cropDisplayFrame
               ) {
                payload["annotated_screenshot"] = annotated
                payload["annotation_usage"] = "Use target ids printed on the annotated crop image with resolve_target or act."
            }

            return payload
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
    }

	    func codexBridgeTileObservation(_ arguments: [String: Any]) -> [String: Any] {
	        guard let frame = CodexBridgeObservationStore.shared.frame(id: arguments["observation_id"] as? String) else {
	            return codexBridgeMissingCachedObservationRecovery(
	                arguments,
	                error: "No matching observation frame is cached. Call visual_grounding_frame, window_visual_frame, highlight_visual_frame, or target_visual_frame first."
	            )
	        }

        let rows = max(1, min(arguments["rows"] as? Int ?? 2, 6))
        let columns = max(1, min(arguments["columns"] as? Int ?? 2, 6))
        let imageFormat = codexBridgeRequestedImageFormat(arguments)
        let includeContactSheet = arguments["include_contact_sheet"] as? Bool ?? false
        let tileCount = rows * columns
        guard tileCount <= 36 else {
            return ["ok": false, "error": "tile_visual_observation supports at most 36 tiles per call. Reduce rows or columns."]
        }

        let overlap = max(0, min(coerceCGFloat(arguments["overlap_pixels"]) ?? 48, 300))
	        guard let image = NSImage(contentsOfFile: frame.screenshotPath),
	              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
	            return codexBridgeUnavailableCachedScreenshotRecovery(
	                frame,
	                error: "Unable to open cached observation image for tiling."
	            )
	        }

        let imageRect = CGRect(x: 0, y: 0, width: frame.imageWidth, height: frame.imageHeight)
        let baseWidth = frame.imageWidth / CGFloat(columns)
        let baseHeight = frame.imageHeight / CGFloat(rows)
        var tiles: [[String: Any]] = []

        do {
            for row in 0..<rows {
                for column in 0..<columns {
                    let baseRect = CGRect(
                        x: CGFloat(column) * baseWidth,
                        y: CGFloat(row) * baseHeight,
                        width: column == columns - 1 ? frame.imageWidth - CGFloat(column) * baseWidth : baseWidth,
                        height: row == rows - 1 ? frame.imageHeight - CGFloat(row) * baseHeight : baseHeight
                    )
                    let tileRect = baseRect
                        .insetBy(dx: -overlap, dy: -overlap)
                        .intersection(imageRect)
                        .integral

                    guard tileRect.width >= 1,
                          tileRect.height >= 1,
                          let cropped = cgImage.cropping(to: tileRect),
                          let jpegData = codexBridgeImageRepresentation(for: cropped, format: imageFormat) else {
                        continue
                    }

                    let tileURL = try codexBridgeWriteScreenshot(jpegData, prefix: "tile")
                    let tileHash = SHA256.hash(data: jpegData)
                        .map { String(format: "%02x", $0) }
                        .joined()
                    let tilePerceptualHash = ScreenshotPerceptualHash.perceptualHash(forCGImage: cropped)
                    let visualMetrics = codexBridgeVisualMetrics(for: cropped)
                    let tileDisplayFrame = codexScreenshotPixelRectToGlobalRect(
                        tileRect,
                        imageSize: CGSize(width: frame.imageWidth, height: frame.imageHeight),
                        displayFrame: frame.displayFrame
                    )
                    let tileFrame = CodexBridgeObservationStore.shared.record(
                        screenshotHash: tileHash,
                        perceptualHash: tilePerceptualHash,
                        screenshotPath: tileURL.path,
                        imageWidth: cropped.width,
                        imageHeight: cropped.height,
                        displayFrame: tileDisplayFrame,
                        capturedAt: Date(),
                        inheritedSource: frame
                    )

                    tiles.append([
                        "row": row,
                        "column": column,
                        "observation_id": tileFrame.id,
                        "path": tileURL.path,
                        "sha256": tileHash,
                        "perceptual_hash": codexPerceptualHashString(tilePerceptualHash),
                        "source_observation_id": frame.id,
                        "source_rect_pixels": codexDictionary(for: tileRect),
                        "visual_metrics": visualMetrics,
                        "image_size_pixels": [
                            "width": cropped.width,
                            "height": cropped.height
                        ],
                        "display_frame": codexDictionary(for: tileDisplayFrame),
                        "coordinate_transform": codexBridgeCoordinateTransform(
                            observationID: tileFrame.id,
                            imageWidth: CGFloat(cropped.width),
                            imageHeight: CGFloat(cropped.height),
                            displayFrame: tileDisplayFrame
                        ),
                        "captured_at": ISO8601DateFormatter().string(from: tileFrame.capturedAt)
                    ])
                }
            }
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }

        var payload: [String: Any] = [
            "ok": true,
            "source_observation_id": frame.id,
            "source_sha256": frame.screenshotHash,
            "rows": rows,
            "columns": columns,
            "overlap_pixels": Int(overlap),
            "tile_count": tiles.count,
            "tiles": tiles,
            "screens": tiles,
            "coordinate_contract": [
                "screenshot_origin": "top_left",
                "screenshot_units": "pixels",
                "display_frame_origin": "AppKit global bottom_left",
                "act_coordinate_options": [
                    "Use the tile observation_id plus x/y tile pixels for visual-only actions inside a tile.",
                    "Each tile display_frame maps tile-local pixels back to the source observation global area."
                ]
            ]
        ]

        if includeContactSheet,
           let contactSheet = try? codexBridgeCreateTileContactSheet(
               tiles: tiles,
               rows: rows,
               columns: columns,
               format: imageFormat
           ) {
            payload["contact_sheet"] = contactSheet
        }

        return payload
    }

	    func codexBridgeProbeVisualObservation(_ arguments: [String: Any]) -> [String: Any] {
	        guard let frame = CodexBridgeObservationStore.shared.frame(id: arguments["observation_id"] as? String) else {
	            return codexBridgeMissingCachedObservationRecovery(
	                arguments,
	                error: "No matching observation frame is cached. Call visual_grounding_frame, window_visual_frame, highlight_visual_frame, target_visual_frame, or tile_visual_observation first."
	            )
	        }
	
	        guard let image = NSImage(contentsOfFile: frame.screenshotPath),
	              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
	            return codexBridgeUnavailableCachedScreenshotRecovery(
	                frame,
	                error: "Unable to open cached observation image for pixel probing."
	            )
	        }

        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let imageWidth = max(1, bitmap.pixelsWide)
        let imageHeight = max(1, bitmap.pixelsHigh)
        let maxPointCount = max(1, min(arguments["max_points"] as? Int ?? 50, 200))
        let maxRegionCount = max(1, min(arguments["max_regions"] as? Int ?? 20, 80))
        let sampleRadius = max(0, min(coerceCGFloat(arguments["sample_radius_pixels"]) ?? 0, 40))
        let points = (arguments["points"] as? [[String: Any]] ?? []).prefix(maxPointCount)
        let regions = (arguments["regions"] as? [[String: Any]] ?? []).prefix(maxRegionCount)

        let pointSamples: [[String: Any]] = points.enumerated().compactMap { index, point -> [String: Any]? in
            guard let xValue = coerceCGFloat(point["x"]),
                  let yValue = coerceCGFloat(point["y"]) else {
                return nil
            }
            let rect = CGRect(
                x: xValue - sampleRadius,
                y: yValue - sampleRadius,
                width: max(1, sampleRadius * 2 + 1),
                height: max(1, sampleRadius * 2 + 1)
            ).intersection(CGRect(x: 0, y: 0, width: CGFloat(imageWidth), height: CGFloat(imageHeight))).integral
            guard !rect.isEmpty else { return nil }
            let color = codexBridgeAverageColor(in: rect, bitmap: bitmap)
            let colorDistribution = codexBridgeColorDistribution(in: rect, bitmap: bitmap)
            let pixelX = max(0, min(imageWidth - 1, Int(round(xValue))))
            let pixelY = max(0, min(imageHeight - 1, Int(round(yValue))))
            return [
                "id": point["id"] as? String ?? "point-\(index)",
                "label": point["label"] as? String ?? "",
                "requested_point_pixels": ["x": xValue, "y": yValue],
                "sample_rect_pixels": codexDictionary(for: rect),
                "clamped_point_pixels": ["x": pixelX, "y": pixelY],
                "color": color,
                "color_distribution": colorDistribution,
                "global_point": codexDictionary(for: codexScreenshotPixelToGlobalScreen(
                    CGPoint(x: CGFloat(pixelX), y: CGFloat(pixelY)),
                    imageSize: CGSize(width: frame.imageWidth, height: frame.imageHeight),
                    displayFrame: frame.displayFrame
                )),
                "preferred_action": [
                    "tool": "act",
                    "arguments": [
                        "action": "click",
                        "observation_id": frame.id,
                        "x": pixelX,
                        "y": pixelY,
                        "dry_run": true
                    ]
                ]
            ]
        }

        let regionSamples: [[String: Any]] = regions.enumerated().compactMap { index, region in
            guard let x = coerceCGFloat(region["x"]),
                  let y = coerceCGFloat(region["y"]),
                  let width = coerceCGFloat(region["width"]),
                  let height = coerceCGFloat(region["height"]) else {
                return nil
            }
            let rect = CGRect(x: x, y: y, width: width, height: height)
                .intersection(CGRect(x: 0, y: 0, width: CGFloat(imageWidth), height: CGFloat(imageHeight)))
                .integral
            guard rect.width >= 1,
                  rect.height >= 1,
                  let cropped = cgImage.cropping(to: rect) else {
                return nil
            }
            return [
                "id": region["id"] as? String ?? "region-\(index)",
                "label": region["label"] as? String ?? "",
                "sample_rect_pixels": codexDictionary(for: rect),
                "center_pixels": ["x": rect.midX, "y": rect.midY],
                "mean_color": codexBridgeAverageColor(in: rect, bitmap: bitmap),
                "color_distribution": codexBridgeColorDistribution(in: rect, bitmap: bitmap),
                "visual_metrics": codexBridgeVisualMetrics(for: cropped),
                "crop_action": [
                    "tool": "crop_visual_observation",
                    "arguments": [
                        "observation_id": frame.id,
                        "x": rect.minX,
                        "y": rect.minY,
                        "width": rect.width,
                        "height": rect.height
                    ]
                ],
                "dry_run_center_action": [
                    "tool": "act",
                    "arguments": [
                        "action": "click",
                        "observation_id": frame.id,
                        "x": rect.midX,
                        "y": rect.midY,
                        "dry_run": true
                    ]
                ]
            ]
        }

        return [
            "ok": true,
            "observation_id": frame.id,
            "source_sha256": frame.screenshotHash,
            "image_size_pixels": [
                "width": imageWidth,
                "height": imageHeight
            ],
            "sample_radius_pixels": sampleRadius,
            "point_sample_count": pointSamples.count,
            "region_sample_count": regionSamples.count,
            "point_samples": pointSamples,
            "region_samples": regionSamples,
            "coordinate_contract": [
                "observation_id": frame.id,
                "screenshot_origin": "top_left",
                "screenshot_units": "pixels",
                "usage": "Use point_samples and region_samples to verify color, dominant palette, luminance spread, contrast, and saliency in visual-only scenes without recapturing the desktop. Dry-run actions are included for coordinates that need validation before mutation."
            ],
            "codex_usage": "Use this for visual state checks in games, CAD, photos, video frames, canvas controls, hover reveals, and post-action verification when OCR/AX labels are weak. Prefer color_distribution.top_colors over mean_color when the region contains multiple colored objects or states."
        ]
    }

	    func codexBridgeFindSimilarVisualRegions(_ arguments: [String: Any]) -> [String: Any] {
	        guard let frame = CodexBridgeObservationStore.shared.frame(id: arguments["observation_id"] as? String) else {
	            return codexBridgeMissingCachedObservationRecovery(
	                arguments,
	                error: "No matching observation frame is cached. Call visual_grounding_frame, window_visual_frame, highlight_visual_frame, target_visual_frame, or tile_visual_observation first."
	            )
	        }
	
	        guard let image = NSImage(contentsOfFile: frame.screenshotPath),
	              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
	            return codexBridgeUnavailableCachedScreenshotRecovery(
	                frame,
	                error: "Unable to open cached observation image for visual similarity search."
	            )
	        }

        let imageRect = CGRect(x: 0, y: 0, width: CGFloat(frame.imageWidth), height: CGFloat(frame.imageHeight))
        let explicitExemplar = codexSimilarityExplicitRect(from: arguments)
        let targetExemplar = codexSimilarityTargetRect(from: arguments, sourceFrame: frame)
        guard let exemplarRect = (explicitExemplar ?? targetExemplar)?
            .intersection(imageRect)
            .integral,
              exemplarRect.width >= 6,
              exemplarRect.height >= 6 else {
            return [
                "ok": false,
                "error": "find_similar_visual_regions requires an exemplar rectangle (x/y/width/height) or a target_id/label from cached visual_targets.",
                "recommended_next_steps": [
                    [
                        "tool": "visual_inspection_bundle",
                        "arguments": [
                            "source": "observation",
                            "observation_id": frame.id,
                            "detail_level": "balanced",
                            "include_images": true
                        ],
                        "reason": "Inspect the cached frame and choose an exemplar region or target before similarity search."
                    ],
                    [
                        "tool": "coordinate_grid_frame",
                        "arguments": ["observation_id": frame.id],
                        "reason": "Use the grid image to identify x/y/width/height for the exemplar region."
                    ]
                ]
            ]
        }

        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let exemplarSignature = codexBridgeVisualSignature(in: exemplarRect, bitmap: bitmap)
        let stridePixels = max(4, min(arguments["stride_pixels"] as? Int ?? Int(max(8, min(exemplarRect.width, exemplarRect.height) / 2)), 240))
        let maxResults = max(1, min(arguments["max_results"] as? Int ?? 20, 100))
        let minSimilarity = max(0.0, min(Double(coerceCGFloat(arguments["minimum_similarity"]) ?? 0.72), 1.0))
        let useFeaturePrint = arguments["use_feature_print"] as? Bool ?? true
        let requestedFeaturePrintRefineLimit = arguments["feature_print_refine_limit"] as? Int ?? max(12, min(maxResults * 2, 24))
        let featurePrintRefineLimit = useFeaturePrint ? max(1, min(requestedFeaturePrintRefineLimit, 16)) : 0
        let includeExemplar = arguments["include_exemplar"] as? Bool ?? false
        let searchRect = (codexSimilaritySearchRect(from: arguments) ?? imageRect)
            .intersection(imageRect)
            .integral

        let candidateWidth = Int(exemplarRect.width)
        let candidateHeight = Int(exemplarRect.height)
        let maxX = Int(searchRect.maxX) - candidateWidth
        let maxY = Int(searchRect.maxY) - candidateHeight
        guard maxX >= Int(searchRect.minX), maxY >= Int(searchRect.minY) else {
            return ["ok": false, "error": "The search area is smaller than the exemplar region."]
        }

        var candidates: [CodexSimilarityCandidate] = []
        let coarseFloor = max(0.0, minSimilarity - (useFeaturePrint ? 0.18 : 0.0))
        let coarseScanStartedAt = Date()
        let coarseScanBudgetSeconds = 2.5
        let coarseCandidateLimit = max(200, min(1600, featurePrintRefineLimit * 80 + maxResults * 20))
        var coarseScanTimedOut = false
        coarseScan: for y in stride(from: Int(searchRect.minY), through: maxY, by: stridePixels) {
            for x in stride(from: Int(searchRect.minX), through: maxX, by: stridePixels) {
                if candidates.count >= coarseCandidateLimit || Date().timeIntervalSince(coarseScanStartedAt) >= coarseScanBudgetSeconds {
                    coarseScanTimedOut = true
                    break coarseScan
                }
                let rect = CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(candidateWidth), height: CGFloat(candidateHeight))
                guard includeExemplar || !rect.intersects(exemplarRect.insetBy(dx: -CGFloat(stridePixels), dy: -CGFloat(stridePixels))) else {
                    continue
                }
                let signature = codexBridgeVisualSignature(in: rect, bitmap: bitmap)
                let similarity = codexBridgeVisualSignatureSimilarity(exemplarSignature, signature)
                guard similarity >= coarseFloor else { continue }
                candidates.append(CodexSimilarityCandidate(
                    rect: rect,
                    coarseScore: similarity,
                    featurePrintScore: nil,
                    finalScore: similarity,
                    method: "color_luminance_signature"
                ))
            }
        }

        let refinedCandidates = codexBridgeRefineSimilarityCandidates(
            candidates,
            exemplarRect: exemplarRect,
            cgImage: cgImage,
            useFeaturePrint: useFeaturePrint,
            refineLimit: featurePrintRefineLimit
        )
        let matches = codexBridgeSuppressOverlappingMatches(
            refinedCandidates.map { candidate in
                codexBridgeSimilarityMatch(
                    id: "similar-0",
                    candidate: candidate,
                    frame: frame,
                    bitmap: bitmap,
                    cgImage: cgImage
                )
            },
            maxResults: maxResults
        )
        var payload: [String: Any] = [
            "ok": true,
            "observation_id": frame.id,
            "source_sha256": frame.screenshotHash,
            "exemplar_rect_pixels": codexDictionary(for: exemplarRect),
            "search_rect_pixels": codexDictionary(for: searchRect),
            "stride_pixels": stridePixels,
            "minimum_similarity": minSimilarity,
            "similarity_method": useFeaturePrint ? "apple_vision_feature_print_refined" : "color_luminance_signature",
            "feature_print_refinement": [
                "requested": useFeaturePrint,
                "candidate_limit": featurePrintRefineLimit,
                "candidate_count": candidates.count,
                "refined_count": refinedCandidates.filter { $0.featurePrintScore != nil }.count,
                "fallback": useFeaturePrint && refinedCandidates.allSatisfy { $0.featurePrintScore == nil }
            ],
            "coarse_scan": [
                "candidate_limit": coarseCandidateLimit,
                "timed_out": coarseScanTimedOut,
                "budget_seconds": coarseScanBudgetSeconds
            ],
            "match_count": matches.count,
            "matches": matches,
            "coordinate_contract": [
                "observation_id": frame.id,
                "screenshot_origin": "top_left",
                "screenshot_units": "pixels",
                "usage": "Use match center_pixels with act dry_run or crop_action before mutating visual-only apps."
            ],
            "codex_usage": "Use this when Codex can identify one visual object, icon, knob, repeated shape, photo detail, game piece, or CAD feature and needs to find other visually similar regions without another screenshot or text label. Apple Vision feature-print refinement improves shape/texture matching when enabled."
        ]

        if matches.isEmpty {
            let denseStride = max(3, stridePixels / 2)
            let relaxedSimilarity = max(0.35, minSimilarity - 0.15)
            payload["zero_match_recovery"] = [
                "likely_causes": [
                    "exemplar crop is too small, too large, or includes background",
                    "minimum_similarity is too strict for this image",
                    "stride_pixels skipped the matching visual region",
                    "the object changed state, rotated, or appears at a different scale"
                ],
                "recommended_adjustments": [
                    "try a tighter exemplar crop around only the visual object",
                    "lower minimum_similarity and use a denser stride",
                    "enable Apple Vision feature-print refinement for shape and texture matching",
                    "use visual_scene_scan or coordinate_grid_frame to choose a better exemplar"
                ]
            ]
            payload["recommended_next_steps"] = [
                [
                    "tool": "find_similar_visual_regions",
                    "reason": "Retry the same exemplar with a lower threshold and denser search so visual-only matches are not skipped.",
                    "arguments": [
                        "observation_id": frame.id,
                        "exemplar_region": codexDictionary(for: exemplarRect),
                        "search_x": searchRect.minX,
                        "search_y": searchRect.minY,
                        "search_width": searchRect.width,
                        "search_height": searchRect.height,
                        "stride_pixels": denseStride,
                        "minimum_similarity": relaxedSimilarity,
                        "use_feature_print": true,
                        "feature_print_refine_limit": max(featurePrintRefineLimit, 16),
                        "max_results": maxResults,
                        "include_exemplar": true
                    ]
                ],
                [
                    "tool": "visual_inspection_bundle",
                    "reason": "Inspect the cached frame with image, OCR, targets, grid, and tiles to pick a better exemplar for games, CAD, photos, or canvas UI.",
                    "arguments": [
                        "source": "observation",
                        "observation_id": frame.id,
                        "detail_level": "deep",
                        "include_images": true,
                        "query": arguments["query"] as? String ?? ""
                    ]
                ],
                [
                    "tool": "coordinate_grid_frame",
                    "reason": "Use a labeled pixel grid to redraw the exemplar rectangle if the object is visible but not detected.",
                    "arguments": [
                        "observation_id": frame.id,
                        "rows": 8,
                        "columns": 12
                    ]
                ],
                [
                    "tool": "probe_visual_observation",
                    "reason": "Sample the exemplar and search area colors/saliency to distinguish true visual state from background noise.",
                    "arguments": [
                        "observation_id": frame.id,
                        "regions": [
                            [
                                "x": exemplarRect.minX,
                                "y": exemplarRect.minY,
                                "width": exemplarRect.width,
                                "height": exemplarRect.height,
                                "label": "similarity exemplar"
                            ],
                            [
                                "x": searchRect.minX,
                                "y": searchRect.minY,
                                "width": min(searchRect.width, exemplarRect.width * 2),
                                "height": min(searchRect.height, exemplarRect.height * 2),
                                "label": "search area sample"
                            ]
                        ],
                        "sample_radius_pixels": 2
                    ]
                ]
            ]
            payload["codex_usage"] = "No similar visual regions were found. Do not recapture immediately; use recommended_next_steps to retry with denser similarity, inspect the cached frame, grid a better exemplar, or probe colors/saliency from the same observation_id."
        }

        return payload
    }

	    func codexBridgeReadVisualText(_ arguments: [String: Any]) async -> [String: Any] {
	        guard let frame = CodexBridgeObservationStore.shared.frame(id: arguments["observation_id"] as? String) else {
	            return codexBridgeMissingCachedObservationRecovery(
	                arguments,
	                error: "No matching observation frame is cached. Call visual_grounding_frame, window_visual_frame, highlight_visual_frame, target_visual_frame, or tile_visual_observation first."
	            )
	        }
	
	        guard let image = NSImage(contentsOfFile: frame.screenshotPath),
	              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
	            return codexBridgeUnavailableCachedScreenshotRecovery(
	                frame,
	                error: "Unable to open cached observation image for OCR."
	            )
	        }

        let query = (arguments["query"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let minimumConfidence = Double(max(0.0, min(coerceCGFloat(arguments["minimum_confidence"]) ?? 0.4, 1.0)))
        let maxResults = max(1, min(arguments["max_results"] as? Int ?? 80, 300))
        let elements = await NativeElementDetector.shared.detectElements(in: cgImage)
        let normalizedQuery = codexNormalizeVisualText(query)

        let textBlocks: [[String: Any]] = elements
            .filter { $0.source == "ocr" && !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .filter { $0.confidence >= minimumConfidence }
            .compactMap { element -> (block: [String: Any], score: Int)? in
                let label = element.label.trimmingCharacters(in: .whitespacesAndNewlines)
                let match = codexVisualTextMatchScore(label: label, normalizedQuery: normalizedQuery)
                guard query.isEmpty || match > 0 else { return nil }

                let index = UUID().uuidString.prefix(8)
                let bbox = element.bbox.integral
                let block: [String: Any] = [
                    "id": "ocr-\(index)",
                    "text": label,
                    "confidence": element.confidence,
                    "source": element.source,
                    "bbox_pixels": codexDictionary(for: bbox),
                    "center_pixels": [
                        "x": element.center.x,
                        "y": element.center.y
                    ],
                    "preferred_action": [
                        "tool": "act",
                        "arguments": [
                            "action": "click",
                            "observation_id": frame.id,
                            "x": element.center.x,
                            "y": element.center.y
                        ]
                    ],
                    "crop_action": [
                        "tool": "crop_visual_observation",
                        "arguments": [
                            "observation_id": frame.id,
                            "x": max(0, bbox.minX - 24),
                            "y": max(0, bbox.minY - 24),
                            "width": min(frame.imageWidth - max(0, bbox.minX - 24), bbox.width + 48),
                            "height": min(frame.imageHeight - max(0, bbox.minY - 24), bbox.height + 48)
                        ]
                    ],
                    "match_score": match
                ]
                return (block, match)
            }
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    let lhsY = coerceCGFloat((lhs.block["center_pixels"] as? [String: Any])?["y"]) ?? 0
                    let rhsY = coerceCGFloat((rhs.block["center_pixels"] as? [String: Any])?["y"]) ?? 0
                    return lhsY < rhsY
                }
                return lhs.score > rhs.score
            }
            .prefix(maxResults)
            .map(\.block)

        return [
            "ok": true,
            "observation_id": frame.id,
            "source_sha256": frame.screenshotHash,
            "query": query,
            "minimum_confidence": minimumConfidence,
            "text_block_count": textBlocks.count,
            "text_blocks": textBlocks,
            "text_plain": textBlocks.compactMap { $0["text"] as? String }.joined(separator: "\n"),
            "coordinate_contract": [
                "observation_id": frame.id,
                "screenshot_origin": "top_left",
                "screenshot_units": "pixels",
                "usage": "Pass a text block preferred_action to act, or use crop_action to inspect the region around text."
            ]
        ]
    }

	    func codexBridgeTargetVisualFrame(_ arguments: [String: Any]) async -> [String: Any] {
	        let observationID = arguments["observation_id"] as? String
	        guard let sourceFrame = CodexBridgeObservationStore.shared.frame(id: observationID) else {
	            return codexBridgeMissingCachedObservationRecovery(
	                arguments,
	                error: "No matching observation frame is cached. Call visual_grounding_frame, window_visual_frame, or highlight_visual_frame first."
	            )
	        }

        let target: [String: Any]?
        if let targetID = arguments["target_id"] as? String, !targetID.isEmpty {
            target = codexBridgeFindVisualTarget(id: targetID, observationID: sourceFrame.id)
        } else if let label = arguments["label"] as? String, !label.isEmpty {
            target = codexBridgeFindVisualTarget(label: label, observationID: sourceFrame.id)
        } else {
            target = nil
        }

        guard let target else {
            return ["ok": false, "error": "target_visual_frame requires a target_id or label that exists in the cached visual_targets for the observation."]
        }

        guard let targetPixelRect = codexBridgeTargetPixelRect(
            target,
            sourceFrame: sourceFrame
        ) else {
            return ["ok": false, "target": target, "error": "The selected target does not include enough coordinate data to crop."]
        }

        let padding = max(0, min(coerceCGFloat(arguments["padding"]) ?? 96, 600))
        let imageRect = CGRect(x: 0, y: 0, width: sourceFrame.imageWidth, height: sourceFrame.imageHeight)
        let cropRect = targetPixelRect
            .insetBy(dx: -padding, dy: -padding)
            .intersection(imageRect)
            .integral

        guard cropRect.width >= 1, cropRect.height >= 1 else {
            return ["ok": false, "target": target, "error": "The selected target crop is empty."]
        }

        let imageFormat = codexBridgeRequestedImageFormat(arguments)
	        guard let image = NSImage(contentsOfFile: sourceFrame.screenshotPath),
	              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
	              let cropped = cgImage.cropping(to: cropRect),
	              let jpegData = codexBridgeImageRepresentation(for: cropped, format: imageFormat) else {
	            var recovery = codexBridgeUnavailableCachedScreenshotRecovery(
	                sourceFrame,
	                error: "Unable to crop target visual frame."
	            )
	            recovery["target"] = target
	            return recovery
	        }

        do {
            let cropHash = SHA256.hash(data: jpegData)
                .map { String(format: "%02x", $0) }
                .joined()
            let cropPerceptualHash = ScreenshotPerceptualHash.perceptualHash(forCGImage: cropped)
            let cropURL = try codexBridgeWriteScreenshot(jpegData, prefix: "target")
            let cropDisplayFrame = codexScreenshotPixelRectToGlobalRect(
                cropRect,
                imageSize: CGSize(width: sourceFrame.imageWidth, height: sourceFrame.imageHeight),
                displayFrame: sourceFrame.displayFrame
            )
            let observationFrame = CodexBridgeObservationStore.shared.record(
                screenshotHash: cropHash,
                perceptualHash: cropPerceptualHash,
                screenshotPath: cropURL.path,
                imageWidth: cropped.width,
                imageHeight: cropped.height,
                displayFrame: cropDisplayFrame,
                capturedAt: Date(),
                inheritedSource: sourceFrame
            )

            let detected = await NativeElementDetector.shared.detectElements(in: cropped)
            let detectorCache = NativeElementDetector.shared.getCachedElements()
            LocalPerceptionTargetCache.shared.update(
                elements: detectorCache.elements,
                imageSize: CGSize(width: cropped.width, height: cropped.height),
                displayFrame: cropDisplayFrame
            )
            let visualTargets = codexBridgeVisualTargets(
                accessibilityMarks: [],
                detectorElements: detectorCache.elements,
                observationID: observationFrame.id,
                imageSize: CGSize(width: cropped.width, height: cropped.height),
                displayFrame: cropDisplayFrame
            )
            CodexBridgeObservationStore.shared.storeVisualTargets(
                visualTargets,
                observationID: observationFrame.id
            )

            var payload: [String: Any] = [
                "ok": true,
                "source_observation_id": sourceFrame.id,
                "observation_id": observationFrame.id,
                "target": target,
                "source_target_rect_pixels": codexDictionary(for: targetPixelRect),
                "screenshot": [
                    "observation_id": observationFrame.id,
                    "path": cropURL.path,
                    "sha256": cropHash,
                    "perceptual_hash": codexPerceptualHashString(cropPerceptualHash),
                    "image_size_pixels": [
                        "width": cropped.width,
                        "height": cropped.height
                    ],
                    "display_frame": codexDictionary(for: cropDisplayFrame),
                    "coordinate_transform": codexBridgeCoordinateTransform(
                        observationID: observationFrame.id,
                        imageWidth: CGFloat(cropped.width),
                        imageHeight: CGFloat(cropped.height),
                        displayFrame: cropDisplayFrame
                    ),
                    "source_observation_id": sourceFrame.id,
                    "source_crop_pixels": codexDictionary(for: cropRect),
                    "captured_at": ISO8601DateFormatter().string(from: observationFrame.capturedAt)
                ],
                "screens": [[
                    "observation_id": observationFrame.id,
                    "path": cropURL.path,
                    "sha256": cropHash,
                    "perceptual_hash": codexPerceptualHashString(cropPerceptualHash),
                    "image_size_pixels": [
                        "width": cropped.width,
                        "height": cropped.height
                    ],
                    "display_frame": codexDictionary(for: cropDisplayFrame),
                    "coordinate_transform": codexBridgeCoordinateTransform(
                        observationID: observationFrame.id,
                        imageWidth: CGFloat(cropped.width),
                        imageHeight: CGFloat(cropped.height),
                        displayFrame: cropDisplayFrame
                    ),
                    "captured_at": ISO8601DateFormatter().string(from: observationFrame.capturedAt)
                ]],
                "visual_index": [
                    "element_count": detected.count,
                    "cache_age_ms": detectorCache.cacheAgeMs,
                    "image_size": detectorCache.imageSize,
                    "elements": detectorCache.elements
                ],
                "visual_targets": visualTargets,
                "coordinate_contract": [
                    "observation_id": observationFrame.id,
                    "screenshot_origin": "top_left",
                    "screenshot_units": "pixels",
                    "display_frame_origin": "AppKit global bottom_left",
                    "coordinate_transform": codexBridgeCoordinateTransform(
                        observationID: observationFrame.id,
                        imageWidth: CGFloat(cropped.width),
                        imageHeight: CGFloat(cropped.height),
                        displayFrame: cropDisplayFrame
                    ),
                    "act_coordinate_options": [
                        "Use this target crop for close visual inspection.",
                        "Pass this target crop observation_id plus x/y crop pixels to act.",
                        "The bridge maps crop pixels into global AppKit coordinates using the crop display_frame."
                    ]
                ]
            ]

            if arguments["include_annotations"] as? Bool == true,
               let annotated = codexBridgeAnnotatedScreenshotPayload(
                screenshotPath: cropURL.path,
                observationID: observationFrame.id,
                visualTargets: visualTargets,
                imageSize: CGSize(width: cropped.width, height: cropped.height),
                displayFrame: cropDisplayFrame
               ) {
                payload["annotated_screenshot"] = annotated
                payload["annotation_usage"] = "Use target ids printed on the target crop image with resolve_target or act."
            }

            return payload
        } catch {
            return ["ok": false, "target": target, "error": error.localizedDescription]
        }
    }

    func codexBridgeWaitForVisualChange(_ arguments: [String: Any]) async -> [String: Any] {
        let timeoutMs = max(250, min(arguments["timeout_ms"] as? Int ?? 5000, 30_000))
        let intervalMs = max(100, min(arguments["interval_ms"] as? Int ?? 250, 2_000))
        let includeObservation = arguments["include_observation"] as? Bool ?? false
        let includeObservationOnTimeout = arguments["include_observation_on_timeout"] as? Bool ?? false
        let includeAnnotations = arguments["include_annotations"] as? Bool ?? false
        let includeAllScreens = arguments["include_all_screens"] as? Bool ?? false
        let imageFormat = codexBridgeRequestedImageFormat(arguments)
        let threshold = max(0, min(arguments["perceptual_threshold"] as? Int ?? ScreenshotPerceptualHash.sameSceneHammingThreshold, 64))
        let baselineFrame = CodexBridgeObservationStore.shared.frame(id: arguments["observation_id"] as? String)
        let baselineHash = arguments["baseline_sha256"] as? String ?? baselineFrame?.screenshotHash
        let baselinePerceptualHash = codexParsePerceptualHash(arguments["baseline_perceptual_hash"] as? String)
            ?? baselineFrame?.perceptualHash

        guard let baselineHash, !baselineHash.isEmpty else {
            return [
                "ok": false,
                "error": "wait_for_visual_change requires baseline_sha256 or observation_id from a prior visual observation."
            ]
        }

        let startedAt = Date()
        var attempts = 0
        var lastHash = baselineHash
        var lastPerceptualHash = baselinePerceptualHash
        var lastPerceptualDistance: Int?
        var lastComparableCapture: CodexBridgeComparableCapture?

        while Int(Date().timeIntervalSince(startedAt) * 1000) <= timeoutMs {
            attempts += 1
            do {
                let currentCapture = try await codexBridgeComparableCapture(
                    matching: baselineFrame,
                    imageFormat: imageFormat
                )
                lastComparableCapture = currentCapture
                let currentHash = SHA256.hash(data: currentCapture.imageData)
                    .map { String(format: "%02x", $0) }
                    .joined()
                lastHash = currentHash
                let currentPerceptualHash = ScreenshotPerceptualHash.perceptualHash(forCGImage: currentCapture.cgImage)
                lastPerceptualHash = currentPerceptualHash
                let perceptualDistance = baselinePerceptualHash.flatMap { baseline in
                    currentPerceptualHash.map {
                        ScreenshotPerceptualHash.hammingDistance(baseline, $0)
                    }
                }
                lastPerceptualDistance = perceptualDistance
                let changed = perceptualDistance.map { $0 > threshold } ?? (currentHash != baselineHash)

                if changed {
                    var result: [String: Any] = [
                        "ok": true,
                        "changed": true,
                        "attempts": attempts,
                        "elapsed_ms": Int(Date().timeIntervalSince(startedAt) * 1000),
                        "baseline_sha256": baselineHash,
                        "current_sha256": currentHash,
                        "baseline_perceptual_hash": codexPerceptualHashString(baselinePerceptualHash),
                        "current_perceptual_hash": codexPerceptualHashString(currentPerceptualHash),
                        "perceptual_distance": perceptualDistance as Any? ?? NSNull(),
                        "perceptual_threshold": threshold,
                        "comparison_mode": perceptualDistance == nil ? "sha256_fallback" : "perceptual_hash",
                        "comparison_region": currentCapture.comparisonRegion,
                        "current_image_size_pixels": [
                            "width": currentCapture.imageWidth,
                            "height": currentCapture.imageHeight
                        ],
                        "current_display_frame": codexDictionary(for: currentCapture.displayFrame)
                    ]
                    if includeObservation {
                        var currentObservationID: String?
                        if baselineFrame != nil && !includeAllScreens {
                            let observationPayload = await codexBridgeObservationPayload(
                                comparableCapture: currentCapture,
                                prefix: "changed",
                                includeAnnotations: includeAnnotations,
                                imageFormat: imageFormat
                            )
                            currentObservationID = observationPayload["observation_id"] as? String
                            result["observation"] = observationPayload
                        } else {
                            let observationPayload = await codexBridgeObserve(
                                forceVisual: true,
                                includeAllScreens: includeAllScreens,
                                includeAnnotations: includeAnnotations,
                                imageFormat: imageFormat
                            )
                            currentObservationID = observationPayload["observation_id"] as? String
                            result["observation"] = observationPayload
                        }
                        result["recommended_next_steps"] = codexBridgeVisualChangeNextSteps(
                            changed: true,
                            baselineObservationID: baselineFrame?.id,
                            currentObservationID: currentObservationID
                        )
                    } else {
                        result["recommended_next_steps"] = codexBridgeVisualChangeNextSteps(
                            changed: true,
                            baselineObservationID: baselineFrame?.id,
                            currentObservationID: nil
                        )
                    }
                    return result
                }
            } catch {
                return [
                    "ok": false,
                    "changed": false,
                    "attempts": attempts,
                    "elapsed_ms": Int(Date().timeIntervalSince(startedAt) * 1000),
                    "error": error.localizedDescription
                ]
            }

            try? await Task.sleep(nanoseconds: UInt64(intervalMs) * 1_000_000)
        }

        var timeoutResult: [String: Any] = [
            "ok": true,
            "changed": false,
            "attempts": attempts,
            "elapsed_ms": Int(Date().timeIntervalSince(startedAt) * 1000),
            "baseline_sha256": baselineHash,
            "last_sha256": lastHash,
            "baseline_perceptual_hash": codexPerceptualHashString(baselinePerceptualHash),
            "last_perceptual_hash": codexPerceptualHashString(lastPerceptualHash),
            "perceptual_distance": lastPerceptualDistance as Any? ?? NSNull(),
            "perceptual_threshold": threshold,
            "comparison_mode": baselinePerceptualHash == nil ? "sha256_fallback" : "perceptual_hash",
            "comparison_region": lastComparableCapture?.comparisonRegion ?? (baselineFrame == nil ? "primary_screen" : "baseline_display_frame"),
            "current_image_size_pixels": lastComparableCapture.map {
                ["width": $0.imageWidth, "height": $0.imageHeight]
            } as Any? ?? NSNull(),
            "current_display_frame": lastComparableCapture.map {
                codexDictionary(for: $0.displayFrame)
            } as Any? ?? NSNull()
        ]

        if includeObservation && includeObservationOnTimeout, let lastComparableCapture {
            let observationPayload: [String: Any]
            if baselineFrame != nil && !includeAllScreens {
                observationPayload = await codexBridgeObservationPayload(
                    comparableCapture: lastComparableCapture,
                    prefix: "unchanged",
                    includeAnnotations: includeAnnotations,
                    imageFormat: imageFormat
                )
            } else {
                observationPayload = await codexBridgeObserve(
                    forceVisual: true,
                    includeAllScreens: includeAllScreens,
                    includeAnnotations: includeAnnotations,
                    imageFormat: imageFormat
                )
            }
            timeoutResult["observation"] = observationPayload
            timeoutResult["observation_reason"] = "timeout_without_visual_change"
            timeoutResult["recommended_next_steps"] = codexBridgeVisualChangeNextSteps(
                changed: false,
                baselineObservationID: baselineFrame?.id,
                currentObservationID: observationPayload["observation_id"] as? String
            )
        } else {
            timeoutResult["recommended_next_steps"] = codexBridgeVisualChangeNextSteps(
                changed: false,
                baselineObservationID: baselineFrame?.id,
                currentObservationID: nil
            )
        }

        return timeoutResult
    }

    private func codexBridgeVisualChangeNextSteps(
        changed: Bool,
        baselineObservationID: String?,
        currentObservationID: String?
    ) -> [[String: Any]] {
        var steps: [[String: Any]] = []
        if let baselineObservationID, let currentObservationID, changed {
            steps.append([
                "tool": "diff_visual_observations",
                "reason": "Localize what changed after the action before deciding the next visual step.",
                "arguments": [
                    "baseline_observation_id": baselineObservationID,
                    "current_observation_id": currentObservationID,
                    "include_crops": false
                ]
            ])
        }
        if let currentObservationID {
            steps.append([
                "tool": "visual_workflow_status",
                "reason": changed
                    ? "Inspect the changed frame and choose the cheapest next visual tool."
                    : "No visual change was detected; inspect the unchanged frame before retrying or choosing a different target.",
                "arguments": ["observation_id": currentObservationID]
            ])
            steps.append([
                "tool": "coordinate_grid_frame",
                "reason": changed
                    ? "Use the current frame's coordinate grid for precise follow-up clicks or drags."
                    : "Recheck the intended target coordinates on the unchanged frame before retrying.",
                "arguments": [
                    "observation_id": currentObservationID,
                    "include_image": true
                ]
            ])
        } else {
            steps.append([
                "tool": "wait_for_visual_change",
                "reason": "Repeat verification with include_observation enabled to recover the current visual frame.",
                "arguments": [
                    "observation_id": baselineObservationID as Any? ?? NSNull(),
                    "include_observation": true,
                    "include_observation_on_timeout": true
                ]
            ])
        }
        return steps
    }

    func codexBridgeDiffVisualObservations(_ arguments: [String: Any]) -> [String: Any] {
        guard let baselineFrame = CodexBridgeObservationStore.shared.frame(id: arguments["baseline_observation_id"] as? String) else {
            return codexBridgeVisualDiffRecovery(
                arguments,
                error: "diff_visual_observations requires baseline_observation_id from a cached visual observation.",
                reason: "baseline_observation_missing_or_expired"
            )
        }
        guard let currentFrame = CodexBridgeObservationStore.shared.frame(id: arguments["current_observation_id"] as? String) else {
            return codexBridgeVisualDiffRecovery(
                arguments,
                error: "diff_visual_observations requires current_observation_id from a cached visual observation. Use wait_for_visual_change with include_observation first when comparing after an action.",
                reason: "current_observation_missing_or_expired"
            )
        }

        guard Int(baselineFrame.imageWidth) == Int(currentFrame.imageWidth),
              Int(baselineFrame.imageHeight) == Int(currentFrame.imageHeight) else {
            return [
                "ok": false,
                "error": "Visual diff requires observations with matching image sizes.",
                "baseline_image_size_pixels": ["width": Int(baselineFrame.imageWidth), "height": Int(baselineFrame.imageHeight)],
                "current_image_size_pixels": ["width": Int(currentFrame.imageWidth), "height": Int(currentFrame.imageHeight)]
            ]
        }

        guard let baselineImage = NSImage(contentsOfFile: baselineFrame.screenshotPath),
              let currentImage = NSImage(contentsOfFile: currentFrame.screenshotPath),
              let baselineCG = baselineImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let currentCG = currentImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return codexBridgeVisualDiffRecovery(
                arguments,
                error: "Unable to load cached observation images for visual diff.",
                reason: "cached_diff_screenshot_unavailable"
            )
        }

        let columns = max(4, min(arguments["columns"] as? Int ?? 32, 96))
        let rows = max(4, min(arguments["rows"] as? Int ?? 18, 72))
        let threshold = max(1, min(coerceCGFloat(arguments["difference_threshold"]) ?? 28, 255))
        let regionPadding = max(0, min(coerceCGFloat(arguments["padding"]) ?? 24, 300))
        let includeCrops = arguments["include_crops"] as? Bool ?? false
        let maxRegions = max(1, min(arguments["max_regions"] as? Int ?? 12, 50))
        let imageFormat = codexBridgeRequestedImageFormat(arguments)

        guard let baselineSampler = codexBridgeRGBABytes(for: baselineCG),
              let currentSampler = codexBridgeRGBABytes(for: currentCG) else {
            return codexBridgeVisualDiffRecovery(
                arguments,
                error: "Unable to sample cached observation images for visual diff.",
                reason: "cached_diff_screenshot_unreadable"
            )
        }

        let imageWidth = min(baselineSampler.width, currentSampler.width)
        let imageHeight = min(baselineSampler.height, currentSampler.height)
        let cellWidth = max(1, imageWidth / columns)
        let cellHeight = max(1, imageHeight / rows)
        var changedCells: [(rect: CGRect, averageDelta: CGFloat)] = []
        var changedCellCount = 0
        var totalCellCount = 0

        for row in 0..<rows {
            for column in 0..<columns {
                let x0 = column * cellWidth
                let y0 = row * cellHeight
                let x1 = column == columns - 1 ? imageWidth : min(imageWidth, x0 + cellWidth)
                let y1 = row == rows - 1 ? imageHeight : min(imageHeight, y0 + cellHeight)
                guard x1 > x0, y1 > y0 else { continue }
                totalCellCount += 1

                let sampleX = [x0, (x0 + x1) / 2, max(x0, x1 - 1)]
                let sampleY = [y0, (y0 + y1) / 2, max(y0, y1 - 1)]
                var totalDelta: CGFloat = 0
                var samples = 0
                for y in sampleY {
                    for x in sampleX {
                        totalDelta += codexBridgePixelDelta(
                            baselineSampler,
                            currentSampler,
                            x: x,
                            y: y
                        )
                        samples += 1
                    }
                }
                let averageDelta = samples > 0 ? totalDelta / CGFloat(samples) : 0
                if averageDelta >= threshold {
                    changedCellCount += 1
                    changedCells.append((
                        rect: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0),
                        averageDelta: averageDelta
                    ))
                }
            }
        }

        let imageRect = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        let changedRegions = codexBridgeVisualDiffComponents(
            changedCells,
            padding: regionPadding,
            imageRect: imageRect
        )
        let cappedChangedRegions = Array(changedRegions.prefix(maxRegions))

        var regions: [[String: Any]] = cappedChangedRegions.enumerated().compactMap { index, changedRegion in
            let regionRect = changedRegion.rect
            guard !regionRect.isNull, regionRect.width > 0, regionRect.height > 0 else { return nil }
            var region: [String: Any] = [
                "id": "diff-\(index)",
                "bbox_pixels": codexDictionary(for: regionRect),
                "changed_cell_count": changedRegion.changedCellCount,
                "mean_delta": changedRegion.meanDelta,
                "max_delta": changedRegion.maxDelta,
                "changed_fraction": totalCellCount > 0 ? Double(changedRegion.changedCellCount) / Double(totalCellCount) : 0,
                "crop_action": [
                    "tool": "crop_visual_observation",
                    "arguments": [
                        "observation_id": currentFrame.id,
                        "x": regionRect.minX,
                        "y": regionRect.minY,
                        "width": regionRect.width,
                        "height": regionRect.height,
                        "image_format": imageFormat.rawValue
                    ]
                ],
                "target_visual_frame_action": [
                    "tool": "crop_visual_observation",
                    "arguments": [
                        "observation_id": currentFrame.id,
                        "x": regionRect.minX,
                        "y": regionRect.minY,
                        "width": regionRect.width,
                        "height": regionRect.height,
                        "image_format": imageFormat.rawValue
                    ]
                ]
            ]

            if includeCrops,
               let cropped = currentCG.cropping(to: regionRect),
               let cropData = codexBridgeImageRepresentation(for: cropped, format: imageFormat, jpegCompressionQuality: 0.94),
               let cropURL = try? codexBridgeWriteScreenshot(cropData, prefix: "diff") {
                let hash = SHA256.hash(data: cropData)
                    .map { String(format: "%02x", $0) }
                    .joined()
                region["crop"] = [
                    "path": cropURL.path,
                    "sha256": hash,
                    "image_format": imageFormat.rawValue,
                    "image_size_pixels": [
                        "width": cropped.width,
                        "height": cropped.height
                    ],
                    "source_rect_pixels": codexDictionary(for: regionRect)
                ]
            }
            return region
        }

        let perceptualDistance = baselineFrame.perceptualHash.flatMap { baseline in
            currentFrame.perceptualHash.map {
                ScreenshotPerceptualHash.hammingDistance(baseline, $0)
            }
        }

        return [
            "ok": true,
            "changed": changedCellCount > 0,
            "baseline_observation_id": baselineFrame.id,
            "current_observation_id": currentFrame.id,
            "baseline_sha256": baselineFrame.screenshotHash,
            "current_sha256": currentFrame.screenshotHash,
            "baseline_perceptual_hash": codexPerceptualHashString(baselineFrame.perceptualHash),
            "current_perceptual_hash": codexPerceptualHashString(currentFrame.perceptualHash),
            "perceptual_distance": perceptualDistance as Any? ?? NSNull(),
            "grid": [
                "rows": rows,
                "columns": columns,
                "changed_cells": changedCellCount,
                "total_cells": totalCellCount,
                "difference_threshold": threshold,
                "connected_region_count": changedRegions.count,
                "returned_region_count": regions.count
            ],
            "changed_fraction": totalCellCount > 0 ? Double(changedCellCount) / Double(totalCellCount) : 0,
            "regions": regions,
            "region_count": regions.count,
            "region_selection": [
                "mode": "connected_changed_components",
                "max_regions": maxRegions,
                "sort_order": ["changed_cell_count", "max_delta", "area"]
            ],
            "recommended_next_steps": codexBridgeVisualDiffNextSteps(
                currentObservationID: currentFrame.id,
                regions: regions,
                changed: changedCellCount > 0
            ),
            "coordinate_contract": [
                "observation_id": currentFrame.id,
                "screenshot_origin": "top_left",
                "screenshot_units": "pixels",
                "usage": "Use a region crop_action to inspect where the screen changed after an action."
            ]
        ]
    }

    private func codexBridgeVisualDiffRecovery(
        _ arguments: [String: Any],
        error: String,
        reason: String
    ) -> [String: Any] {
        let baselineID = arguments["baseline_observation_id"] as? String
        let currentID = arguments["current_observation_id"] as? String
        var steps: [[String: Any]] = [
            [
                "tool": "list_visual_observations",
                "reason": "Recover valid cached baseline/current observation ids before retrying visual diff.",
                "arguments": [
                    "include_recommended_actions": true
                ]
            ]
        ]

        if let baselineID, CodexBridgeObservationStore.shared.frame(id: baselineID) != nil {
            steps.append([
                "tool": "wait_for_visual_change",
                "reason": "Capture or recover a current observation from the valid baseline before retrying diff.",
                "arguments": [
                    "observation_id": baselineID,
                    "include_observation": true,
                    "include_observation_on_timeout": true,
                    "include_image": true,
                    "image_format": "png"
                ]
            ])
        }

        steps.append([
            "tool": "cleanup_observations",
            "reason": "Clean stale cached screenshots and metadata if diff inputs reference expired files.",
            "arguments": [
                "older_than_seconds": 0
            ]
        ])
        steps.append([
            "tool": "visual_grounding_frame",
            "reason": "Capture a fresh lossless visual baseline if the cached diff inputs cannot be recovered.",
            "arguments": [
                "instruction": "capture fresh visual baseline for diff recovery",
                "include_image": true,
                "image_format": "png"
            ]
        ])

        return [
            "ok": false,
            "error": error,
            "recovery_reason": reason,
            "baseline_observation_id": baselineID ?? NSNull(),
            "current_observation_id": currentID ?? NSNull(),
            "recommended_next_steps": steps,
            "codex_usage": "Visual diff failed before comparing pixels. Do not infer visual change from missing or expired frames; recover valid cached observations, run wait_for_visual_change with include_observation, clean stale cache, or capture a fresh lossless visual frame before retrying diff_visual_observations."
        ]
    }

    private func codexBridgeVisualDiffComponents(
        _ changedCells: [(rect: CGRect, averageDelta: CGFloat)],
        padding: CGFloat,
        imageRect: CGRect
    ) -> [(rect: CGRect, changedCellCount: Int, meanDelta: CGFloat, maxDelta: CGFloat)] {
        guard !changedCells.isEmpty else { return [] }

        func cellsTouch(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
            lhs.insetBy(dx: -1, dy: -1).intersects(rhs)
        }

        var visited = Set<Int>()
        var components: [(rect: CGRect, changedCellCount: Int, meanDelta: CGFloat, maxDelta: CGFloat)] = []

        for startIndex in changedCells.indices {
            guard !visited.contains(startIndex) else { continue }

            var queue = [startIndex]
            visited.insert(startIndex)
            var componentRect = changedCells[startIndex].rect
            var deltaSum = CGFloat(0)
            var maxDelta = CGFloat(0)
            var count = 0

            while !queue.isEmpty {
                let currentIndex = queue.removeFirst()
                let currentCell = changedCells[currentIndex]
                componentRect = componentRect.union(currentCell.rect)
                deltaSum += currentCell.averageDelta
                maxDelta = max(maxDelta, currentCell.averageDelta)
                count += 1

                for candidateIndex in changedCells.indices where !visited.contains(candidateIndex) {
                    if cellsTouch(currentCell.rect, changedCells[candidateIndex].rect) {
                        visited.insert(candidateIndex)
                        queue.append(candidateIndex)
                    }
                }
            }

            let paddedRect = componentRect
                .insetBy(dx: -padding, dy: -padding)
                .intersection(imageRect)
                .integral
            guard paddedRect.width > 0, paddedRect.height > 0 else { continue }
            components.append((
                rect: paddedRect,
                changedCellCount: count,
                meanDelta: count > 0 ? deltaSum / CGFloat(count) : 0,
                maxDelta: maxDelta
            ))
        }

        return components.sorted { lhs, rhs in
            if lhs.changedCellCount != rhs.changedCellCount {
                return lhs.changedCellCount > rhs.changedCellCount
            }
            if lhs.maxDelta != rhs.maxDelta {
                return lhs.maxDelta > rhs.maxDelta
            }
            return lhs.rect.width * lhs.rect.height > rhs.rect.width * rhs.rect.height
        }
    }

    private func codexBridgeVisualDiffNextSteps(
        currentObservationID: String,
        regions: [[String: Any]],
        changed: Bool
    ) -> [[String: Any]] {
        var steps: [[String: Any]] = []
        if changed, let firstRegion = regions.first,
           let cropAction = firstRegion["crop_action"] as? [String: Any] {
            steps.append([
                "tool": cropAction["tool"] as? String ?? "crop_visual_observation",
                "reason": "Inspect the highest-signal changed region before the next action.",
                "arguments": cropAction["arguments"] as? [String: Any] ?? [:]
            ])
        }
        steps.append([
            "tool": "visual_workflow_status",
            "reason": changed
                ? "Choose the cheapest next visual tool from the changed observation."
                : "No localized pixel change was detected; inspect the current observation before retrying.",
            "arguments": ["observation_id": currentObservationID]
        ])
        if !changed {
            steps.append([
                "tool": "coordinate_grid_frame",
                "reason": "Recheck target coordinates on the current frame before retrying the action.",
                "arguments": [
                    "observation_id": currentObservationID,
                    "include_image": true
                ]
            ])
        }
        return steps
    }

    func codexBridgeCleanup(_ arguments: [String: Any]) -> [String: Any] {
        let olderThanSeconds = TimeInterval((arguments["older_than_seconds"] as? Int) ?? Int(CodexBridgeObservationStore.retentionSeconds))
        let metadata = CodexBridgeObservationStore.shared.cleanup(olderThan: max(1, olderThanSeconds))
        let files = codexBridgeCleanupTempFiles(olderThan: max(1, olderThanSeconds))
        return [
            "ok": true,
            "older_than_seconds": Int(max(1, olderThanSeconds)),
            "metadata": metadata,
            "files": files
        ]
    }

    func codexBridgeListVisualObservations(_ arguments: [String: Any]) -> [String: Any] {
        let limit = max(1, min(arguments["limit"] as? Int ?? 25, 100))
        let now = Date()
        let dateFormatter = ISO8601DateFormatter()
        let snapshots = CodexBridgeObservationStore.shared.snapshots(limit: limit)
        let observations = snapshots.enumerated().map { index, snapshot -> [String: Any] in
            let frame = snapshot.frame
            let olderFrame = index + 1 < snapshots.count ? snapshots[index + 1].frame : nil
            let latestFrame = snapshots.first?.frame
            let visualTargets = frame.visualTargets
            let axCount = (visualTargets?["accessibility_targets"] as? [[String: Any]])?.count ?? 0
            let detectorCount = (visualTargets?["visual_targets"] as? [[String: Any]])?.count ?? 0
            let firstTargets = visualTargets.map { codexBridgeFlattenedTargets(from: $0) } ?? []
            let age = now.timeIntervalSince(frame.capturedAt)
            let remainingRetention = max(0, CodexBridgeObservationStore.retentionSeconds - age)
            let screenshotFileExists = FileManager.default.fileExists(atPath: frame.screenshotPath)
            let actionabilityReasons = screenshotFileExists && remainingRetention > 0
                ? []
                : [
                    screenshotFileExists ? nil : "screenshot_file_missing",
                    remainingRetention > 0 ? nil : "retention_expired"
                ].compactMap { $0 }
            let actionability = actionabilityReasons.isEmpty ? "actionable" : "unsafe_for_pixel_actions"
            let firstTargetID = firstTargets.first?["id"] as? String
            let firstTargetAction: Any
            let visualSimilarityAction: Any
            if let firstTargetID {
                firstTargetAction = [
                    "tool": "visual_inspection_bundle",
                    "arguments": [
                        "source": "target",
                        "observation_id": frame.id,
                        "target_id": firstTargetID,
                        "detail_level": "balanced",
                        "include_images": true
                    ]
                ]
                visualSimilarityAction = [
                    "tool": "find_similar_visual_regions",
                    "arguments": [
                        "observation_id": frame.id,
                        "target_id": firstTargetID,
                        "max_results": 12,
                        "use_feature_print": true,
                        "feature_print_refine_limit": 30,
                        "include_exemplar": true
                    ]
                ]
            } else {
                firstTargetAction = NSNull()
                visualSimilarityAction = [
                    "tool": "find_similar_visual_regions",
                    "arguments": [
                        "observation_id": frame.id,
                        "exemplar_region": codexBridgeCenterExemplarRegion(
                            imageWidth: frame.imageWidth,
                            imageHeight: frame.imageHeight
                        ),
                        "max_results": 12,
                        "use_feature_print": true,
                        "feature_print_refine_limit": 30,
                        "include_exemplar": true
                    ]
                ]
            }
            let diffFromPreviousAction: Any = olderFrame.map { older in
                [
                    "tool": "diff_visual_observations",
                    "arguments": [
                        "baseline_observation_id": older.id,
                        "current_observation_id": frame.id,
                        "include_crops": true,
                        "include_image": true,
                        "max_regions": 6
                    ]
                ]
            } as Any? ?? NSNull()
            let diffToLatestAction: Any
            if let latestFrame, latestFrame.id != frame.id {
                diffToLatestAction = [
                    "tool": "diff_visual_observations",
                    "arguments": [
                        "baseline_observation_id": frame.id,
                        "current_observation_id": latestFrame.id,
                        "include_crops": true,
                        "include_image": true,
                        "max_regions": 6
                    ]
                ]
            } else {
                diffToLatestAction = NSNull()
            }

            return [
                "observation_id": frame.id,
                "is_latest": snapshot.isLatest,
                "captured_at": dateFormatter.string(from: frame.capturedAt),
                "expires_at": dateFormatter.string(from: frame.capturedAt.addingTimeInterval(CodexBridgeObservationStore.retentionSeconds)),
                "age_ms": Int(age * 1000),
                "remaining_retention_ms": Int(remainingRetention * 1000),
                "source_sha256": frame.screenshotHash,
                "perceptual_hash": codexPerceptualHashString(frame.perceptualHash),
                "path": frame.screenshotPath,
                "screenshot_file_exists": screenshotFileExists,
                "cache_status": screenshotFileExists ? "ready" : "screenshot_missing",
                "actionability": actionability,
                "actionability_reasons": actionabilityReasons,
                "coordinate_usage": actionability == "actionable"
                    ? "This observation_id may be used for screenshot-pixel actions while it remains actionable. Prefer validate_visual_action or act dry_run before mutating."
                    : "Do not use this observation_id for screenshot-pixel actions. Recapture a fresh visual frame or clean stale metadata before clicking, dragging, or typing from pixels.",
                "image_size_pixels": [
                    "width": Int(frame.imageWidth),
                    "height": Int(frame.imageHeight)
                ],
                "display_frame": codexDictionary(for: frame.displayFrame),
                "visual_target_summary": [
                    "target_count": axCount + detectorCount,
                    "accessibility_target_count": axCount,
                    "detector_target_count": detectorCount,
                    "first_targets": firstTargets.prefix(5).map { target in
                        [
                            "id": target["id"] as? String ?? "",
                            "source": target["source"] as? String ?? "",
                            "label": target["label"] as? String ?? ""
                        ]
                    }
                ],
                "recommended_actions": [
                    "inspect_cached_frame": [
                        "tool": "visual_inspection_bundle",
                        "arguments": [
                            "source": "observation",
                            "observation_id": frame.id,
                            "detail_level": "balanced",
                            "include_images": true
                        ]
                    ],
                    "search_targets": [
                        "tool": "search_visual_targets",
                        "arguments": [
                            "observation_id": frame.id,
                            "source": "any",
                            "max_results": 20
                        ]
                    ],
                    "read_text": [
                        "tool": "read_visual_text",
                        "arguments": [
                            "observation_id": frame.id,
                            "max_results": 40
                        ]
                    ],
                    "workflow_status": [
                        "tool": "visual_workflow_status",
                        "arguments": ["observation_id": frame.id]
                    ],
                    "coordinate_grid": [
                        "tool": "coordinate_grid_frame",
                        "arguments": [
                            "observation_id": frame.id,
                            "rows": 8,
                            "columns": 12
                        ]
                    ],
                    "visual_probe": [
                        "tool": "probe_visual_observation",
                        "arguments": [
                            "observation_id": frame.id,
                            "points": [[
                                "x": frame.imageWidth / 2,
                                "y": frame.imageHeight / 2,
                                "label": "center visual state"
                            ]],
                            "regions": [codexBridgeCenterProbeRegion(
                                imageWidth: frame.imageWidth,
                                imageHeight: frame.imageHeight,
                                label: "center visual region"
                            )],
                            "sample_radius_pixels": 2
                        ],
                        "geometry_basis": codexBridgeCenterGeometryBasis(
                            imageWidth: frame.imageWidth,
                            imageHeight: frame.imageHeight
                        )
                    ],
                    "visual_similarity": visualSimilarityAction,
                    "diff_from_previous": diffFromPreviousAction,
                    "diff_to_latest": diffToLatestAction,
                    "pointer_inspection": [
                        "tool": "visual_inspection_bundle",
                        "arguments": [
                            "source": "pointer",
                            "observation_id": frame.id,
                            "width": 240,
                            "height": 240,
                            "detail_level": "balanced",
                            "include_images": true
                        ]
                    ],
                    "tile": [
                        "tool": "tile_visual_observation",
                        "arguments": [
                            "observation_id": frame.id,
                            "rows": 2,
                            "columns": 2,
                            "overlap_pixels": 48
                        ]
                    ],
                    "recover_missing_screenshot": [
                        "tool": "cleanup_observations",
                        "arguments": [
                            "older_than_seconds": 1
                        ]
                    ]
                ],
                "first_target_action": firstTargetAction
            ]
        }
        let actionableObservations = observations.filter { ($0["actionability"] as? String) == "actionable" }
        let latestActionable = actionableObservations.first { ($0["is_latest"] as? Bool) == true } ?? actionableObservations.first
        var unsafeReasons: [String: Int] = [:]
        for observation in observations where (observation["actionability"] as? String) != "actionable" {
            for reason in observation["actionability_reasons"] as? [String] ?? [] {
                unsafeReasons[reason, default: 0] += 1
            }
        }
        let latestActionableID = latestActionable?["observation_id"] as? String
        let recommendedNextSteps: [[String: Any]]
        if let latestActionableID {
            recommendedNextSteps = [
                [
                    "tool": "visual_workflow_status",
                    "reason": "choose the next cached visual tool from the latest actionable observation before taking another screenshot",
                    "arguments": ["observation_id": latestActionableID]
                ],
                [
                    "tool": "visual_inspection_bundle",
                    "reason": "inspect the latest actionable cached frame with image attachments for Codex native vision",
                    "arguments": [
                        "source": "observation",
                        "observation_id": latestActionableID,
                        "detail_level": "balanced",
                        "include_images": true
                    ]
                ],
                [
                    "tool": "coordinate_grid_frame",
                    "reason": "prepare screenshot-pixel coordinates from the latest actionable cached frame before dry-run validation",
                    "arguments": [
                        "observation_id": latestActionableID,
                        "image_format": "png"
                    ]
                ]
            ]
        } else {
            recommendedNextSteps = [
                [
                    "tool": "visual_grounding_frame",
                    "reason": "capture a fresh lossless frame because no cached observation is safe for screenshot-pixel actions",
                    "arguments": [
                        "image_format": "png",
                        "include_image": true
                    ]
                ],
                [
                    "tool": "permission_preflight",
                    "reason": "verify Screen Recording and ScreenCaptureKit permissions if fresh capture fails",
                    "arguments": [
                        "permissions": ["screen_recording", "screen_content"],
                        "request_prompts": true,
                        "open_settings": true
                    ]
                ],
                [
                    "tool": "cleanup_observations",
                    "reason": "remove expired or screenshot-missing cached metadata before retrying visual recovery",
                    "arguments": ["older_than_seconds": 1]
                ]
            ]
        }

        return [
            "ok": true,
            "retention_seconds": Int(CodexBridgeObservationStore.retentionSeconds),
            "observation_count": observations.count,
            "observations": observations,
            "actionability_summary": [
                "actionable_observation_count": actionableObservations.count,
                "unsafe_observation_count": observations.count - actionableObservations.count,
                "latest_actionable_observation_id": (latestActionableID as Any?) ?? NSNull(),
                "latest_actionable_remaining_retention_ms": (latestActionable?["remaining_retention_ms"] as Any?) ?? NSNull(),
                "unsafe_reasons": unsafeReasons,
                "codex_usage": "Use only observations marked actionability:\"actionable\" for screenshot-pixel actions. Treat unsafe_for_pixel_actions frames as metadata for recovery only, not as click/drag coordinate sources."
            ],
            "recommended_next_steps": recommendedNextSteps,
            "usage": "Use this inventory to recover cached observation ids during long visual tasks without taking another screenshot. Only reuse observations marked actionability:\"actionable\" for pixel actions. When multiple frames are cached, use diff_from_previous or diff_to_latest to localize screen changes before choosing the next visual action."
        ]
    }

    func codexBridgeSearchVisualTargets(_ arguments: [String: Any]) -> [String: Any] {
        let observationID = arguments["observation_id"] as? String
        guard let frame = CodexBridgeObservationStore.shared.frame(id: observationID) else {
            return ["ok": false, "error": "No matching observation frame is cached. Call visual_grounding_frame, window_visual_frame, or highlight_visual_frame first."]
        }

        guard let visualTargets = CodexBridgeObservationStore.shared.visualTargets(observationID: frame.id) else {
            return ["ok": false, "observation_id": frame.id, "error": "The cached observation does not include visual targets."]
        }

        let query = (arguments["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = codexNormalizeVisualText(query)
        let sourceFilter = (arguments["source"] as? String ?? "any").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let maxResults = max(1, min(arguments["max_results"] as? Int ?? 20, 100))
        let minimumScore = arguments["minimum_score"] as? Double ?? 0
        let sourceRank: [String: Double] = [
            "accessibility": 0.35,
            "ocr": 0.25,
            "text": 0.25,
            "yolo": 0.15,
            "detector": 0.15,
            "visual": 0.1
        ]

        let matches = codexBridgeFlattenedTargets(from: visualTargets)
            .compactMap { target -> [String: Any]? in
                let source = (target["source"] as? String ?? "visual").lowercased()
                if sourceFilter != "any", sourceFilter != source {
                    if sourceFilter == "visual", source == "accessibility" { return nil }
                    if sourceFilter == "accessibility", source != "accessibility" { return nil }
                    if sourceFilter != "visual", sourceFilter != "accessibility" { return nil }
                }

                let label = target["label"] as? String ?? ""
                let textScore = codexVisualTextMatchScore(label: label, normalizedQuery: normalizedQuery)
                if !query.isEmpty, textScore == 0 { return nil }

                let confidence = target["confidence"] as? Double ?? (source == "accessibility" ? 1 : 0)
                let score = Double(textScore * 100) + confidence * 10 + (sourceRank[source] ?? 0)
                if score < minimumScore { return nil }

                var enriched = target
                enriched["match_score"] = score
                enriched["match_reason"] = query.isEmpty ? "ranked_by_source_and_confidence" : "label_query_match"
                enriched["observation_id"] = frame.id

                if enriched["crop_action"] == nil,
                   let pixelRect = codexBridgeTargetPixelRect(target, sourceFrame: frame) {
                    let cropRect = codexExpandedCropRect(
                        around: pixelRect,
                        imageSize: CGSize(width: frame.imageWidth, height: frame.imageHeight)
                    )
                    enriched["crop_action"] = [
                        "tool": "crop_visual_observation",
                        "arguments": [
                            "observation_id": frame.id,
                            "x": cropRect.origin.x,
                            "y": cropRect.origin.y,
                            "width": cropRect.width,
                            "height": cropRect.height
                        ]
                    ]
                }

                return enriched
            }
            .sorted {
                let lhs = $0["match_score"] as? Double ?? 0
                let rhs = $1["match_score"] as? Double ?? 0
                if lhs == rhs {
                    let lhsLabel = $0["label"] as? String ?? ""
                    let rhsLabel = $1["label"] as? String ?? ""
                    return lhsLabel.localizedCaseInsensitiveCompare(rhsLabel) == .orderedAscending
                }
                return lhs > rhs
            }

        return [
            "ok": true,
            "observation_id": frame.id,
            "source_sha256": frame.screenshotHash,
            "query": query,
            "source": sourceFilter.isEmpty ? "any" : sourceFilter,
            "minimum_score": minimumScore,
            "match_count": matches.count,
            "matches": Array(matches.prefix(maxResults)),
            "coordinate_contract": [
                "observation_id": frame.id,
                "screenshot_origin": "top_left",
                "screenshot_units": "pixels",
                "usage": "Use preferred_action for the selected match, or crop_action to inspect the target before acting."
            ]
        ]
    }

	    func codexBridgeCoordinateGridObservation(_ arguments: [String: Any]) -> [String: Any] {
	        guard let frame = CodexBridgeObservationStore.shared.frame(id: arguments["observation_id"] as? String) else {
	            return codexBridgeMissingCachedObservationRecovery(
	                arguments,
	                error: "No matching observation frame is cached. Call visual_grounding_frame, window_visual_frame, highlight_visual_frame, target_visual_frame, or tile_visual_observation first."
	            )
	        }
	
	        guard let sourceImage = NSImage(contentsOfFile: frame.screenshotPath) else {
	            return codexBridgeUnavailableCachedScreenshotRecovery(
	                frame,
	                error: "Cached screenshot file is no longer available."
	            )
	        }

        let rows = max(2, min(arguments["rows"] as? Int ?? 8, 40))
        let columns = max(2, min(arguments["columns"] as? Int ?? 12, 60))
        let labelEvery = max(1, min(arguments["label_every"] as? Int ?? 2, 10))
        let imageFormat = codexBridgeRequestedImageFormat(arguments)
        let canvasSize = NSSize(width: frame.imageWidth, height: frame.imageHeight)
        let gridImage = NSImage(size: canvasSize)

        gridImage.lockFocus()
        sourceImage.draw(in: NSRect(origin: .zero, size: canvasSize))

        let lineColor = NSColor.systemBlue.withAlphaComponent(0.72)
        let majorLineColor = NSColor.systemYellow.withAlphaComponent(0.86)
        let labelBackground = NSColor.black.withAlphaComponent(0.62)
        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: max(10, min(18, frame.imageWidth / 90)), weight: .semibold),
            .foregroundColor: NSColor.white,
            .backgroundColor: labelBackground
        ]

        for column in 0...columns {
            let x = CGFloat(column) * frame.imageWidth / CGFloat(columns)
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x, y: 0))
            path.line(to: NSPoint(x: x, y: frame.imageHeight))
            (column % labelEvery == 0 ? majorLineColor : lineColor).setStroke()
            path.lineWidth = column % labelEvery == 0 ? 2 : 1
            path.stroke()

            if column % labelEvery == 0 {
                let label = "x\(Int(round(x)))" as NSString
                label.draw(at: NSPoint(x: min(max(2, x + 3), frame.imageWidth - 58), y: frame.imageHeight - 22), withAttributes: labelAttributes)
            }
        }

        for row in 0...rows {
            let yFromTop = CGFloat(row) * frame.imageHeight / CGFloat(rows)
            let y = frame.imageHeight - yFromTop
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 0, y: y))
            path.line(to: NSPoint(x: frame.imageWidth, y: y))
            (row % labelEvery == 0 ? majorLineColor : lineColor).setStroke()
            path.lineWidth = row % labelEvery == 0 ? 2 : 1
            path.stroke()

            if row % labelEvery == 0 {
                let label = "y\(Int(round(yFromTop)))" as NSString
                label.draw(at: NSPoint(x: 4, y: min(max(2, y - 20), frame.imageHeight - 24)), withAttributes: labelAttributes)
            }
        }

        gridImage.unlockFocus()

        guard let tiffData = gridImage.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let imageData = bitmap.representation(
                using: imageFormat.bitmapFileType,
                properties: imageFormat.representationProperties(compressionQuality: 0.9)
              ) else {
            return ["ok": false, "observation_id": frame.id, "error": "Could not encode coordinate grid image."]
        }

        do {
            let gridURL = try codexBridgeWriteScreenshot(imageData, prefix: "grid")
            let hash = SHA256.hash(data: imageData)
                .map { String(format: "%02x", $0) }
                .joined()
            return [
                "ok": true,
                "observation_id": frame.id,
                "source_sha256": frame.screenshotHash,
                "grid_screenshot": [
                    "observation_id": frame.id,
                    "path": gridURL.path,
                    "sha256": hash,
                    "image_format": imageFormat.rawValue,
                    "image_size_pixels": [
                        "width": Int(frame.imageWidth),
                        "height": Int(frame.imageHeight)
                    ]
                ],
                "rows": rows,
                "columns": columns,
                "label_every": labelEvery,
                "cell_size_pixels": [
                    "width": frame.imageWidth / CGFloat(columns),
                    "height": frame.imageHeight / CGFloat(rows)
                ],
                "coordinate_contract": [
                    "observation_id": frame.id,
                    "screenshot_origin": "top_left",
                    "screenshot_units": "pixels",
                    "coordinate_transform": codexBridgeCoordinateTransform(
                        observationID: frame.id,
                        imageWidth: frame.imageWidth,
                        imageHeight: frame.imageHeight,
                        displayFrame: frame.displayFrame
                    ),
                    "usage": "Read x/y labels from the grid image, then call act with this observation_id and screenshot pixel coordinates. Use crop_visual_observation or tile_visual_observation when a cell needs closer inspection."
                ]
            ]
        } catch {
            return ["ok": false, "observation_id": frame.id, "error": error.localizedDescription]
        }
    }

    func codexBridgeVisualWorkflowStatus(_ arguments: [String: Any]) -> [String: Any] {
        guard let frame = CodexBridgeObservationStore.shared.frame(id: arguments["observation_id"] as? String) else {
            return [
                "ok": true,
                "has_observation": false,
                "recommended_next_steps": [[
                    "tool": "visual_grounding_frame",
                    "reason": "Capture a fresh visual frame before resolving visual targets or coordinates.",
                    "arguments": [
                        "instruction": arguments["instruction"] as? String ?? "inspect the current desktop",
                        "include_image": true
                    ]
                ]]
            ]
        }

        let visualTargets = CodexBridgeObservationStore.shared.visualTargets(observationID: frame.id)
        let flattenedTargets = visualTargets.map { codexBridgeFlattenedTargets(from: $0) } ?? []
        let accessibilityCount = (visualTargets?["accessibility_targets"] as? [[String: Any]])?.count ?? 0
        let detectorCount = (visualTargets?["visual_targets"] as? [[String: Any]])?.count ?? 0
        let hasTargets = !flattenedTargets.isEmpty

        var nextSteps: [[String: Any]] = []
        if hasTargets {
            nextSteps.append([
                "tool": "search_visual_targets",
                "reason": "Search cached AX/OCR/detector targets before asking for another screenshot.",
                "arguments": [
                    "observation_id": frame.id,
                    "query": arguments["query"] as? String ?? "",
                    "max_results": 20
                ]
            ])
            nextSteps.append([
                "tool": "target_visual_frame",
                "reason": "Zoom into a specific cached target when the region is dense or ambiguous.",
                "arguments": [
                    "observation_id": frame.id,
                    "target_id": flattenedTargets.first?["id"] as? String ?? ""
                ]
            ])
            nextSteps.append([
                "tool": "find_similar_visual_regions",
                "reason": "Find repeated non-text regions similar to the first cached target using Apple Vision feature-print refinement.",
                "arguments": [
                    "observation_id": frame.id,
                    "target_id": flattenedTargets.first?["id"] as? String ?? "",
                    "max_results": 12,
                    "use_feature_print": true,
                    "feature_print_refine_limit": 30,
                    "include_exemplar": true
                ]
            ])
        } else {
            nextSteps.append([
                "tool": "find_similar_visual_regions",
                "reason": "Use a center exemplar patch to find repeated visual-only regions when AX/OCR targets are unavailable.",
                "arguments": [
                    "observation_id": frame.id,
                    "exemplar_region": codexBridgeCenterExemplarRegion(
                        imageWidth: frame.imageWidth,
                        imageHeight: frame.imageHeight
                    ),
                    "max_results": 12,
                    "use_feature_print": true,
                    "feature_print_refine_limit": 30,
                    "include_exemplar": true
                ]
            ])
        }

        nextSteps.append([
            "tool": "read_visual_text",
            "reason": "Run on-device OCR when visible text or labels matter.",
            "arguments": [
                "observation_id": frame.id,
                "query": arguments["query"] as? String ?? "",
                "max_results": 80
            ]
        ])

        nextSteps.append([
            "tool": "coordinate_grid_frame",
            "reason": "Overlay a labeled pixel grid when the target is visible but not detected.",
            "arguments": [
                "observation_id": frame.id,
                "rows": 8,
                "columns": 12
            ]
        ])

        nextSteps.append([
            "tool": "probe_visual_observation",
            "reason": "Sample exact colors, luminance, and saliency from cached pixels when Codex needs to verify a game/CAD/photo/canvas state without another screenshot.",
            "arguments": [
                "observation_id": frame.id,
                "points": [[
                    "x": frame.imageWidth / 2,
                    "y": frame.imageHeight / 2,
                    "label": "center visual state"
                ]],
                "regions": [codexBridgeCenterProbeRegion(
                    imageWidth: frame.imageWidth,
                    imageHeight: frame.imageHeight,
                    label: "center visual region"
                )],
                "sample_radius_pixels": 2
            ],
            "geometry_basis": codexBridgeCenterGeometryBasis(
                imageWidth: frame.imageWidth,
                imageHeight: frame.imageHeight
            )
        ])

        nextSteps.append([
            "tool": "visual_scene_scan",
            "reason": "Use the MCP scene-scan composite for games, CAD, photos, and dense canvas views that need labeled high-detail tile images plus OCR/target indexing.",
            "arguments": [
                "instruction": arguments["instruction"] as? String ?? "scan this visual scene for actionable details",
                "source": "observation",
                "observation_id": frame.id,
                "query": arguments["query"] as? String ?? "",
                "rows": 3,
                "columns": 3,
                "include_primary_image": true,
                "include_tile_images": true,
                "include_contact_sheet": true,
                "include_tile_index": true
            ]
        ])

        nextSteps.append([
            "tool": "tile_visual_observation",
            "reason": "Use raw tiling when Codex needs only tile images and already has enough local OCR/target context.",
            "arguments": [
                "observation_id": frame.id,
                "rows": 2,
                "columns": 2,
                "overlap_pixels": 48
            ]
        ])

        nextSteps.append([
            "tool": "act",
            "reason": "Validate chosen visual coordinates without mutating the desktop before clicking or dragging.",
            "arguments": [
                "action": "click",
                "observation_id": frame.id,
                "x": Int(max(1, frame.imageWidth / 2)),
                "y": Int(max(1, frame.imageHeight / 2)),
                "dry_run": true
            ]
        ])

        let recommendedOrder = hasTargets
            ? [
                "search_visual_targets",
                "target_visual_frame",
                "find_similar_visual_regions",
                "read_visual_text",
                "coordinate_grid_frame",
                "visual_scene_scan",
                "validate_visual_action",
                "act",
                "wait_for_visual_change"
            ]
            : [
                "probe_visual_observation",
                "visual_scene_scan",
                "coordinate_grid_frame",
                "find_similar_visual_regions",
                "read_visual_text",
                "validate_visual_action",
                "act",
                "wait_for_visual_change"
            ]
        let visualStrategy: [String: Any] = [
            "mode": hasTargets ? "target_guided_cached_frame" : "visual_only_cached_frame",
            "precision_contexts": [
                "games",
                "Fusion 360 / CAD",
                "photos",
                "video frames",
                "canvas tools",
                "tiny icons",
                "color or pixel checks"
            ],
            "recommended_order": recommendedOrder,
            "decision_rules": [
                "Reuse this cached observation_id before taking another screenshot.",
                "Prefer search_visual_targets when cached AX/OCR/detector targets exist.",
                "Use visual_scene_scan with include_contact_sheet for dense or mostly visual scenes.",
                "Use probe_visual_observation for exact color, luminance, saliency, and before/after state checks.",
                "Use coordinate_grid_frame only to read coordinates, then validate with validate_visual_action or act dry_run before mutation.",
                "Use find_similar_visual_regions when one visual exemplar should locate repeated controls, icons, game objects, photo patches, or CAD features."
            ],
            "verification_loop": [
                "validate_visual_action",
                "act with observe_after_visual:true",
                "wait_for_visual_change",
                "diff_visual_observations when the changed region is unclear"
            ],
            "avoid": [
                "continuous screenshot streaming",
                "direct mutating act calls without dry_run validation",
                "using contact-sheet pixels for desktop actions",
                "discarding observation_id between visual follow-up calls"
            ],
            "codex_usage": "Follow recommended_order as a cached visual decision tree. For games, CAD, photos, canvases, tiny icons, or color/pixel work, keep lossless PNG capture and close every mutation with visual-change verification."
        ]

        return [
            "ok": true,
            "has_observation": true,
            "observation_id": frame.id,
            "source_sha256": frame.screenshotHash,
            "image_size_pixels": [
                "width": Int(frame.imageWidth),
                "height": Int(frame.imageHeight)
            ],
            "display_frame": codexDictionary(for: frame.displayFrame),
            "visual_target_summary": [
                "target_count": flattenedTargets.count,
                "accessibility_target_count": accessibilityCount,
                "detector_target_count": detectorCount,
                "first_targets": flattenedTargets.prefix(8).map { target in
                    [
                        "id": target["id"] as? String ?? "",
                        "source": target["source"] as? String ?? "",
                        "label": target["label"] as? String ?? "",
                        "preferred_action": target["preferred_action"] ?? NSNull(),
                        "crop_action": target["crop_action"] ?? NSNull()
                    ]
                }
            ],
            "visual_strategy": visualStrategy,
            "recommended_next_steps": nextSteps,
            "coordinate_contract": [
                "observation_id": frame.id,
                "screenshot_origin": "top_left",
                "screenshot_units": "pixels",
                "coordinate_transform": codexBridgeCoordinateTransform(
                    observationID: frame.id,
                    imageWidth: frame.imageWidth,
                    imageHeight: frame.imageHeight,
                    displayFrame: frame.displayFrame
                ),
                "usage": "Use this status to choose the cheapest next visual tool: cached target search, visual similarity, OCR, coordinate grid, pixel/region probe, high-detail scene scan, raw tiling, or dry-run validation."
            ]
        ]
    }

    func codexBridgePointerStatus(_ arguments: [String: Any]) -> [String: Any] {
        let globalPoint = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(globalPoint) }
        var payload: [String: Any] = [
            "ok": true,
            "global_point": ["x": globalPoint.x, "y": globalPoint.y],
            "screen": screen.map { codexDictionary(for: $0.frame) } ?? NSNull(),
            "frontmost_app": NSWorkspace.shared.frontmostApplication?.localizedName ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown"
        ]

        if let frame = CodexBridgeObservationStore.shared.frame(id: arguments["observation_id"] as? String) {
            let pixelX = ((globalPoint.x - frame.displayFrame.minX) / max(frame.displayFrame.width, 1)) * frame.imageWidth
            let pixelY = ((frame.displayFrame.maxY - globalPoint.y) / max(frame.displayFrame.height, 1)) * frame.imageHeight
            let inside = pixelX >= 0 && pixelY >= 0 && pixelX <= frame.imageWidth && pixelY <= frame.imageHeight
            let clampedX = max(0, min(frame.imageWidth, pixelX))
            let clampedY = max(0, min(frame.imageHeight, pixelY))

            payload["observation_id"] = frame.id
            payload["inside_observation"] = inside
            payload["observation_point"] = [
                "x": pixelX,
                "y": pixelY,
                "clamped_x": clampedX,
                "clamped_y": clampedY
            ]
            payload["coordinate_contract"] = [
                "observation_id": frame.id,
                "screenshot_origin": "top_left",
                "screenshot_units": "pixels",
                "coordinate_transform": codexBridgeCoordinateTransform(
                    observationID: frame.id,
                    imageWidth: frame.imageWidth,
                    imageHeight: frame.imageHeight,
                    displayFrame: frame.displayFrame
                ),
                "usage": "Use observation_point x/y for dry-run validation, hover continuity, or drag start/end planning in the cached visual frame."
            ]
            payload["preferred_actions"] = [
                "dry_run_click_here": [
                    "tool": "act",
                    "arguments": [
                        "action": "click",
                        "observation_id": frame.id,
                        "x": clampedX,
                        "y": clampedY,
                        "dry_run": true
                    ]
                ],
                "hover_here": [
                    "tool": "act",
                    "arguments": [
                        "action": "hover",
                        "observation_id": frame.id,
                        "x": clampedX,
                        "y": clampedY
                    ]
                ]
            ]
        } else {
            payload["inside_observation"] = false
            payload["observation_recovery"] = [
                "reason": "cached_observation_missing_or_expired",
                "requested_observation_id": (arguments["observation_id"] as? String) as Any? ?? NSNull()
            ]
            payload["recommended_next_steps"] = [
                [
                    "tool": "list_visual_observations",
                    "reason": "Recover a usable cached observation_id before mapping the current pointer into screenshot pixels.",
                    "arguments": [
                        "include_recommended_actions": true
                    ]
                ],
                [
                    "tool": "visual_grounding_frame",
                    "reason": "Capture a fresh action-capable visual frame if no cached observation is suitable for pointer grounding.",
                    "arguments": [
                        "instruction": "capture current pointer context for visual grounding",
                        "include_image": true,
                        "image_format": "png"
                    ]
                ]
            ]
            payload["coordinate_contract"] = [
                "usage": "Pass an observation_id from a visual frame to map the current pointer into screenshot pixels."
            ]
            payload["codex_usage"] = "Pointer global coordinates are available, but no cached observation_id was resolved. Do not click from global pointer state alone; recover a cached observation or capture a fresh visual frame, then call pointer_status again before using hover, click, or drag coordinates."
        }

        return payload
    }

    func codexBridgeResolveTarget(_ arguments: [String: Any]) async -> [String: Any] {
        let observationID = arguments["observation_id"] as? String

        if let targetID = arguments["target_id"] as? String,
           let target = codexBridgeFindVisualTarget(id: targetID, observationID: observationID) {
            return [
                "ok": true,
                "source": target["source"] as? String ?? "visual_targets",
                "target": target,
                "preferred_action": target["preferred_action"] ?? NSNull(),
                "crop_action": target["crop_action"] ?? NSNull()
            ]
        }

        if let label = arguments["label"] as? String, !label.isEmpty {
            do {
                var resolutionArguments = arguments
                resolutionArguments["action"] = "click"
                let point = try await codexBridgeResolveActionPoint(resolutionArguments)
                return [
                    "ok": true,
                    "source": "resolver",
                    "label": label,
                    "global_center": ["x": point.x, "y": point.y],
                    "preferred_action": [
                        "tool": "act",
                        "arguments": [
                            "action": "click",
                            "label": label,
                            "app": arguments["app"] as? String ?? ""
                        ]
                    ]
                ]
            } catch {
                if let target = codexBridgeFindVisualTarget(label: label, observationID: observationID) {
                    return [
                        "ok": true,
                        "source": "cached_visual_target",
                        "label": label,
                        "target": target,
                        "preferred_action": target["preferred_action"] ?? NSNull(),
                        "crop_action": target["crop_action"] ?? NSNull()
                    ]
                }

                return codexBridgeResolveTargetRecovery(
                    arguments,
                    error: error.localizedDescription,
                    reason: "label_not_resolved",
                    label: label
                )
            }
        }

        if coerceCGFloat(arguments["x"]) != nil || coerceCGFloat(arguments["global_x"]) != nil {
            do {
                let point = try await codexBridgeResolveActionPoint(arguments)
                var actionArguments: [String: Any] = [
                    "action": "click",
                    "global_x": point.x,
                    "global_y": point.y
                ]
                if let observationID {
                    actionArguments["observation_id"] = observationID
                }
                return [
                    "ok": true,
                    "source": "coordinates",
                    "global_center": ["x": point.x, "y": point.y],
                    "preferred_action": [
                        "tool": "act",
                        "arguments": actionArguments
                    ]
                ]
            } catch {
                return codexBridgeResolveTargetRecovery(
                    arguments,
                    error: error.localizedDescription,
                    reason: "coordinates_not_resolved",
                    label: nil
                )
            }
        }

        return codexBridgeResolveTargetRecovery(
            arguments,
            error: "resolve_target requires target_id, label, x/y, or global_x/global_y",
            reason: "missing_target_description",
            label: nil
        )
    }

    func codexBridgeResolveTargetRecovery(
        _ arguments: [String: Any],
        error: String,
        reason: String,
        label: String?
    ) -> [String: Any] {
        let observationID = arguments["observation_id"] as? String
        var nextSteps: [[String: Any]] = []

        if let observationID, CodexBridgeObservationStore.shared.frame(id: observationID) != nil {
            if let label, !label.isEmpty {
                nextSteps.append([
                    "tool": "search_visual_targets",
                    "reason": "Search cached OCR, accessibility, and detector targets before giving up on the requested label.",
                    "arguments": [
                        "observation_id": observationID,
                        "query": label,
                        "source": "any",
                        "max_results": 20
                    ]
                ])
            }

            nextSteps.append([
                "tool": "visual_inspection_bundle",
                "reason": "Inspect the cached frame with image, OCR, target search, grid, and tile guidance to relocalize the target.",
                "arguments": [
                    "source": "observation",
                    "observation_id": observationID,
                    "query": label ?? arguments["query"] as? String ?? "",
                    "detail_level": "balanced",
                    "include_images": true
                ]
            ])

            nextSteps.append([
                "tool": "coordinate_grid_frame",
                "reason": "Use a labeled pixel grid when the target is visible but target resolution failed.",
                "arguments": [
                    "observation_id": observationID,
                    "rows": 8,
                    "columns": 12,
                    "include_image": true
                ]
            ])
        } else {
            nextSteps.append([
                "tool": "list_visual_observations",
                "reason": "Recover a cached observation_id before resolving target labels or screenshot coordinates.",
                "arguments": [
                    "include_recommended_actions": true
                ]
            ])
            nextSteps.append([
                "tool": "visual_grounding_frame",
                "reason": "Capture a fresh action-capable visual frame because no cached observation was supplied or it expired.",
                "arguments": [
                    "instruction": label.map { "resolve visible target \($0)" } ?? "resolve visible target",
                    "include_image": true,
                    "image_format": "png"
                ]
            ])
        }

        return [
            "ok": false,
            "error": error,
            "recovery_reason": reason,
            "observation_id": observationID ?? NSNull(),
            "label": label ?? NSNull(),
            "recommended_next_steps": nextSteps,
            "codex_usage": "Target resolution failed before action. Do not guess or click from stale labels; use recommended_next_steps to search cached targets, inspect the visual frame, read a coordinate grid, or capture a fresh lossless visual frame before retrying resolve_target or act."
        ]
    }

    func codexBridgeTortureTest(
        iterations: Int,
        includeVisual: Bool = false,
        visualEvery: Int = 25
    ) async -> [String: Any] {
        let clampedIterations = max(1, min(iterations, 500))
        let clampedVisualEvery = max(1, min(visualEvery, 100))
        let start = Date()
        var failures: [[String: Any]] = []
        var stageCounts: [String: Int] = [
            "health": 0,
            "highlight": 0,
            "windows": 0,
            "diagnostics": 0,
            "cleanup": 0,
            "visual_observe": 0
        ]
        var visualSamples: [[String: Any]] = []

        for index in 0..<clampedIterations {
            let health = codexBridgeHealth()
            stageCounts["health", default: 0] += 1
            if (health["ok"] as? Bool) != true {
                failures.append(["iteration": index, "stage": "health", "payload": health])
            }

            if index % 10 == 0 {
                let highlight = codexBridgeHighlightContext()
                stageCounts["highlight", default: 0] += 1
                if (highlight["ok"] as? Bool) != true {
                    failures.append(["iteration": index, "stage": "highlight", "payload": highlight])
                }
            }

            if index % 12 == 0 {
                let windows = codexBridgeListWindows()
                stageCounts["windows", default: 0] += 1
                if (windows["ok"] as? Bool) != true {
                    failures.append(["iteration": index, "stage": "windows", "payload": windows])
                }
            }

            if index % 15 == 0 {
                let diagnostics = CodexBridgeAuditLog.diagnostics(limit: 5)
                stageCounts["diagnostics", default: 0] += 1
                if (diagnostics["ok"] as? Bool) != true {
                    failures.append(["iteration": index, "stage": "diagnostics", "payload": diagnostics])
                }
            }

            if index % 30 == 0 {
                let cleanup = codexBridgeCleanup(["older_than_seconds": 60 * 10])
                stageCounts["cleanup", default: 0] += 1
                if (cleanup["ok"] as? Bool) != true {
                    failures.append(["iteration": index, "stage": "cleanup", "payload": cleanup])
                }
            }

            if includeVisual && index % clampedVisualEvery == 0 {
                let observation = await codexBridgeObserve(
                    forceVisual: true,
                    includeAllScreens: false,
                    includeAnnotations: false
                )
                stageCounts["visual_observe", default: 0] += 1
                if (observation["ok"] as? Bool) != true || observation["observation_id"] == nil {
                    failures.append([
                        "iteration": index,
                        "stage": "visual_observe",
                        "ok": observation["ok"] as? Bool ?? false,
                        "has_observation_id": observation["observation_id"] != nil,
                        "warning": observation["visual_warning"] as? String ?? ""
                    ])
                } else if visualSamples.count < 10 {
                    visualSamples.append([
                        "iteration": index,
                        "observation_id": observation["observation_id"] as Any? ?? NSNull(),
                        "screenshot_sha256": (observation["screenshot"] as? [String: Any])?["sha256"] as Any? ?? NSNull(),
                        "visual_target_count": (observation["visual_targets"] as? [[String: Any]])?.count ?? 0,
                        "recommended_followups": [
                            [
                                "tool": "visual_inspection_bundle",
                                "reason": "inspect the sampled torture-test visual frame without recapturing",
                                "arguments": [
                                    "source": "observation",
                                    "observation_id": observation["observation_id"] as Any? ?? "",
                                    "detail_level": "balanced",
                                    "include_images": true
                                ]
                            ],
                            [
                                "tool": "visual_workflow_status",
                                "reason": "choose the cheapest next visual tool for this sampled frame",
                                "arguments": [
                                    "observation_id": observation["observation_id"] as Any? ?? ""
                                ]
                            ]
                        ]
                    ])
                }
            }
        }

        let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
        let cleanup = codexBridgeCleanup(["older_than_seconds": 60 * 10])
        return [
            "ok": failures.isEmpty,
            "iterations": clampedIterations,
            "include_visual": includeVisual,
            "visual_every": clampedVisualEvery,
            "elapsed_ms": elapsedMs,
            "stage_counts": stageCounts,
            "coverage": [
                "read_only_stages": stageCounts.keys.sorted(),
                "visual_samples_captured": visualSamples.count,
                "failure_count": failures.count,
                "safe_for_real_apps": true,
                "mutating_actions_executed": 0
            ],
            "visual_samples": visualSamples,
            "failures": failures,
            "cleanup": cleanup,
            "recommended_next_steps": failures.isEmpty ? [
                [
                    "tool": "bridge_diagnostics",
                    "reason": "inspect the redacted audit summary after the torture run",
                    "arguments": ["limit": 25]
                ],
                [
                    "tool": "open_visual_test_harness",
                    "reason": "continue from read-only stress into deterministic visual/action validation",
                    "arguments": ["action": "show"]
                ]
            ] : [
                [
                    "tool": "bridge_diagnostics",
                    "reason": "inspect failed route/event history with redacted payloads",
                    "arguments": ["limit": 50]
                ],
                [
                    "tool": "permission_preflight",
                    "reason": "check whether missing macOS permissions caused torture-test failures",
                    "arguments": [:]
                ]
            ],
            "failure_triage": [
                "health": ["likely_causes": ["bridge not ready", "token mismatch"], "recovery_tools": ["bridge_health", "codex_readiness"]],
                "highlight": ["likely_causes": ["no active highlight", "overlay state stale"], "recovery_tools": ["get_highlight_context", "highlight_visual_frame"]],
                "windows": ["likely_causes": ["accessibility permission missing", "window server unavailable"], "recovery_tools": ["permission_preflight", "list_windows"]],
                "diagnostics": ["likely_causes": ["audit log unavailable", "application support permissions"], "recovery_tools": ["bridge_diagnostics"]],
                "cleanup": ["likely_causes": ["temporary screenshot cache locked"], "recovery_tools": ["cleanup_observations", "bridge_diagnostics"]],
                "visual_observe": ["likely_causes": ["screen recording permission missing", "ScreenCaptureKit capture failed"], "recovery_tools": ["permission_preflight", "visual_grounding_frame"]]
            ],
            "codex_usage": "Use coverage and failures to decide whether the bridge is stable enough for live visual/action validation. Visual samples can be inspected directly through their recommended_followups without taking a fresh screenshot."
        ]
    }

    func codexBridgeBeginTask(_ arguments: [String: Any]) -> [String: Any] {
        let goal = arguments["goal"] as? String ?? "Codex desktop task"
        let requestedScopeNames = arguments["approved_scopes"] as? [String] ?? []
        let invalidScopeNames = codexBridgeInvalidSensitiveScopeNames(requestedScopeNames)
        guard invalidScopeNames.isEmpty else {
            return [
                "ok": false,
                "error": "invalid_sensitive_scopes",
                "invalid_scopes": invalidScopeNames,
                "available_sensitive_scopes": CodexBridgeSensitiveScope.allCases.map(\.rawValue)
            ]
        }
        let requestedScopes = requestedScopeNames.compactMap { CodexBridgeSensitiveScope(rawValue: $0.lowercased()) }
        guard codexBridgeConfirmSensitiveScopesIfNeeded(goal: goal, scopes: requestedScopes) else {
            return [
                "ok": false,
                "approval_denied": true,
                "requested_scopes": requestedScopes.map(\.rawValue)
            ]
        }

        let session = CodexBridgeTaskRegistry.shared.begin(
            goal: goal,
            approvedScopes: requestedScopes.map(\.rawValue)
        )
        return [
            "ok": true,
            "task_token": session.token,
            "goal": session.goal,
            "approved_scopes": Array(session.approvedScopes).sorted(),
            "available_sensitive_scopes": CodexBridgeSensitiveScope.allCases.map(\.rawValue)
        ]
    }

    func codexBridgeEndTask(_ arguments: [String: Any]) -> [String: Any] {
        let token = arguments["task_token"] as? String ?? ""
        let ended = CodexBridgeTaskRegistry.shared.end(token: token)
        return ["ok": true, "ended": ended]
    }

    func codexBridgeTaskStatus(_ arguments: [String: Any]) -> [String: Any] {
        let token = arguments["task_token"] as? String ?? ""
        guard let session = CodexBridgeTaskRegistry.shared.session(for: token) else {
            return [
                "ok": false,
                "error": "unknown_task_token",
                "message": "The task token is missing, expired, or already ended.",
                "available_sensitive_scopes": CodexBridgeSensitiveScope.allCases.map(\.rawValue),
                "recommended_next_steps": [[
                    "tool": "begin_task",
                    "reason": "start a new task-scoped approval session before retrying sensitive work",
                    "arguments": [
                        "goal": arguments["goal"] as? String ?? "Codex desktop task",
                        "approved_scopes": []
                    ]
                ]]
            ]
        }

        let now = Date()
        let dateFormatter = ISO8601DateFormatter()
        let age = now.timeIntervalSince(session.createdAt)
        let remaining = max(0, session.expiresAt.timeIntervalSince(now))
        return [
            "ok": true,
            "task_token": session.token,
            "goal": session.goal,
            "approved_scopes": Array(session.approvedScopes).sorted(),
            "available_sensitive_scopes": CodexBridgeSensitiveScope.allCases.map(\.rawValue),
            "created_at": dateFormatter.string(from: session.createdAt),
            "expires_at": dateFormatter.string(from: session.expiresAt),
            "age_ms": Int(age * 1000),
            "remaining_ms": Int(remaining * 1000),
            "recommended_next_steps": [
                [
                    "tool": "approve_task_scopes",
                    "reason": "extend this same task token if the workflow discovers another sensitive category",
                    "arguments": [
                        "task_token": session.token,
                        "goal": session.goal,
                        "approved_scopes": []
                    ]
                ],
                [
                    "tool": "end_task",
                    "reason": "revoke this task token when the desktop task is complete",
                    "arguments": ["task_token": session.token]
                ]
            ],
            "codex_usage": "Call task_status before sensitive multi-step work to confirm the token is still alive and already carries the scopes needed for the next step."
        ]
    }

    func codexBridgeApproveTaskScopes(_ arguments: [String: Any]) -> [String: Any] {
        let token = arguments["task_token"] as? String ?? ""
        let goal = arguments["goal"] as? String
        let requestedScopeNames = arguments["approved_scopes"] as? [String] ?? []
        let invalidScopeNames = codexBridgeInvalidSensitiveScopeNames(requestedScopeNames)
	        guard invalidScopeNames.isEmpty else {
	            return [
	                "ok": false,
	                "error": "invalid_sensitive_scopes",
	                "invalid_scopes": invalidScopeNames,
	                "available_sensitive_scopes": CodexBridgeSensitiveScope.allCases.map(\.rawValue)
	            ]
	        }
	        let requestedScopes = requestedScopeNames.compactMap { CodexBridgeSensitiveScope(rawValue: $0.lowercased()) }
	
	        guard CodexBridgeTaskRegistry.shared.session(for: token) != nil else {
	            return [
	                "ok": false,
	                "error": "unknown_task_token",
	                "message": "Start a task with begin_task before approving additional scopes.",
	                "available_sensitive_scopes": CodexBridgeSensitiveScope.allCases.map(\.rawValue),
	                "recommended_next_steps": [[
	                    "tool": "begin_task",
	                    "reason": "start a new task-scoped approval session because the supplied task token is missing, expired, or already ended",
	                    "arguments": [
	                        "goal": goal ?? "Codex desktop task",
	                        "approved_scopes": requestedScopes.map(\.rawValue)
	                    ]
	                ]],
	                "codex_usage": "The previous task token cannot be extended. Ask once for a fresh task-scoped approval with begin_task, then retry the sensitive workflow with the returned token."
	            ]
	        }
	
	        guard codexBridgeConfirmSensitiveScopesIfNeeded(goal: goal ?? "Codex desktop task", scopes: requestedScopes) else {
            return [
                "ok": false,
                "approval_denied": true,
                "requested_scopes": requestedScopes.map(\.rawValue)
            ]
        }

        guard let session = CodexBridgeTaskRegistry.shared.approveAdditionalScopes(
            token: token,
            goal: goal,
            approvedScopes: requestedScopes.map(\.rawValue)
	        ) else {
	            return [
	                "ok": false,
	                "error": "unknown_task_token",
	                "message": "Task session ended before additional scopes could be approved.",
	                "available_sensitive_scopes": CodexBridgeSensitiveScope.allCases.map(\.rawValue),
	                "recommended_next_steps": [[
	                    "tool": "begin_task",
	                    "reason": "start a new task-scoped approval session because the task ended during scope extension",
	                    "arguments": [
	                        "goal": goal ?? "Codex desktop task",
	                        "approved_scopes": requestedScopes.map(\.rawValue)
	                    ]
	                ]],
	                "codex_usage": "The task ended before additional scopes were approved. Ask once for a fresh task-scoped approval with begin_task, then retry the sensitive workflow with the returned token."
	            ]
	        }

        return [
            "ok": true,
            "task_token": session.token,
            "goal": session.goal,
            "approved_scopes": Array(session.approvedScopes).sorted(),
            "newly_approved_scopes": requestedScopes.map(\.rawValue).sorted(),
            "available_sensitive_scopes": CodexBridgeSensitiveScope.allCases.map(\.rawValue)
        ]
    }

    func codexBridgeAct(_ arguments: [String: Any]) async -> [String: Any] {
        let action = (arguments["action"] as? String ?? "").lowercased()
        let targetApplication = codexBridgeTargetApplication(for: arguments)
        if let invalidScopes = codexBridgeInvalidSensitiveScopesPayload(arguments) {
            return invalidScopes
        }
        let requiredScopes = codexBridgeRequiredSensitiveScopes(for: action, arguments: arguments)
        if let denial = codexBridgeApprovalDenial(requiredScopes: requiredScopes, arguments: arguments) {
            return denial
        }

        do {
            if arguments["dry_run"] as? Bool == true {
                return try await codexBridgeDryRunAction(
                    action: action,
                    arguments: arguments,
                    requiredScopes: requiredScopes
                )
            }

            var executionDetails: [String: Any] = [:]
            if let textContextPreparation = codexBridgePrepareTextTargetContextIfNeeded(
                action: action,
                arguments: arguments,
                targetApplication: targetApplication
            ) {
                if (textContextPreparation["ok"] as? Bool) == false {
                    return textContextPreparation
                }
                executionDetails["target_context"] = textContextPreparation
            }

            switch action {
            case "open_app", "openapp":
                guard let name = arguments["app"] as? String, !name.isEmpty else {
                    return ["ok": false, "error": "open_app requires app"]
                }
                try await ActionExecutor.shared.openApplication(named: name)
                executionDetails["app"] = name
            case "open_url", "openurl":
                guard let url = arguments["url"] as? String, !url.isEmpty else {
                    return ["ok": false, "error": "open_url requires url"]
                }
                try await ActionExecutor.shared.openURL(url, preferredApplicationName: arguments["app"] as? String)
                executionDetails["url_length"] = url.count
                if let app = arguments["app"] as? String, !app.isEmpty {
                    executionDetails["app"] = app
                }
            case "choose_file", "select_file", "choosefile", "selectfile":
                guard let path = arguments["path"] as? String ?? arguments["file_path"] as? String,
                      !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return ["ok": false, "error": "choose_file requires path"]
                }
                let selectionResult = try await ActionExecutor.shared.chooseFileInOpenPanel(
                    atPath: path,
                    activatingTargetApp: targetApplication
                )
                executionDetails["path"] = selectionResult.path
                executionDetails["filename"] = selectionResult.filename
                executionDetails["confirmed_open"] = selectionResult.confirmedOpen
                executionDetails["panel_closed"] = selectionResult.panelClosed
                executionDetails["confirmation_method"] = selectionResult.confirmationMethod
                executionDetails["attempt_count"] = selectionResult.attemptCount
            case "click":
                let point = try await codexBridgeResolveActionPoint(arguments)
                if let preflight = try codexBridgeValidateLiveVisualActionContext(
                    action: action,
                    arguments: arguments,
                    globalPoint: point,
                    targetApplication: targetApplication
                ) {
                    executionDetails["live_visual_preflight"] = preflight
                }
                pointAtBridgeLocation(point)
                try await ActionExecutor.shared.click(atGlobalScreenPoint: point, activatingTargetApp: targetApplication)
                executionDetails["resolved_point"] = codexDictionary(for: point)
            case "right_click", "rightclick":
                let point = try await codexBridgeResolveActionPoint(arguments)
                if let preflight = try codexBridgeValidateLiveVisualActionContext(
                    action: action,
                    arguments: arguments,
                    globalPoint: point,
                    targetApplication: targetApplication
                ) {
                    executionDetails["live_visual_preflight"] = preflight
                }
                pointAtBridgeLocation(point)
                try await ActionExecutor.shared.rightClick(atGlobalScreenPoint: point, activatingTargetApp: targetApplication)
                executionDetails["resolved_point"] = codexDictionary(for: point)
            case "double_click", "doubleclick":
                let point = try await codexBridgeResolveActionPoint(arguments)
                if let preflight = try codexBridgeValidateLiveVisualActionContext(
                    action: action,
                    arguments: arguments,
                    globalPoint: point,
                    targetApplication: targetApplication
                ) {
                    executionDetails["live_visual_preflight"] = preflight
                }
                pointAtBridgeLocation(point)
                try await ActionExecutor.shared.doubleClick(atGlobalScreenPoint: point, activatingTargetApp: targetApplication)
                executionDetails["resolved_point"] = codexDictionary(for: point)
            case "move_mouse", "mousemove", "hover":
                let point = try await codexBridgeResolveActionPoint(arguments)
                if let preflight = try codexBridgeValidateLiveVisualActionContext(
                    action: action,
                    arguments: arguments,
                    globalPoint: point,
                    targetApplication: targetApplication
                ) {
                    executionDetails["live_visual_preflight"] = preflight
                }
                pointAtBridgeLocation(point)
                try await ActionExecutor.shared.moveMouse(toGlobalScreenPoint: point, activatingTargetApp: targetApplication)
                executionDetails["resolved_point"] = codexDictionary(for: point)
            case "drag":
                let startPoint = try await codexBridgeResolveActionPoint(arguments)
                let endPoint = try await codexBridgeResolveDragEndPoint(arguments)
                if let preflight = try codexBridgeValidateLiveVisualActionContext(
                    action: action,
                    arguments: arguments,
                    globalPoint: startPoint,
                    targetApplication: targetApplication
                ) {
                    executionDetails["live_visual_preflight"] = preflight
                }
                let durationMs = arguments["duration_ms"] as? Int ?? 450
                pointAtBridgeLocation(endPoint)
                try await ActionExecutor.shared.drag(
                    fromGlobalScreenPoint: startPoint,
                    toGlobalScreenPoint: endPoint,
                    durationMs: durationMs,
                    activatingTargetApp: targetApplication
                )
                executionDetails["resolved_start_point"] = codexDictionary(for: startPoint)
                executionDetails["resolved_end_point"] = codexDictionary(for: endPoint)
                executionDetails["duration_ms"] = durationMs
            case "type_text", "type":
                guard let text = arguments["text"] as? String else {
                    return ["ok": false, "error": "type_text requires text"]
                }
                try await ActionExecutor.shared.typeText(text, activatingTargetApp: targetApplication)
                executionDetails["text_length"] = text.count
            case "set_value", "setvalue":
                guard let value = arguments["value"] as? String else {
                    return ["ok": false, "error": "set_value requires value"]
                }
                try await ActionExecutor.shared.setFocusedValue(value, activatingTargetApp: targetApplication)
                executionDetails["value_length"] = value.count
            case "press_key", "presskey":
                guard let key = arguments["key"] as? String else {
                    return ["ok": false, "error": "press_key requires key"]
                }
                try await ActionExecutor.shared.pressKey(key, activatingTargetApp: targetApplication)
                executionDetails["key"] = key
            case "hotkey", "keyboard_shortcut", "keyboardshortcut":
                guard let shortcut = arguments["shortcut"] as? String ?? arguments["key"] as? String else {
                    return ["ok": false, "error": "hotkey requires shortcut"]
                }
                try await ActionExecutor.shared.pressKeyboardShortcut(shortcut, activatingTargetApp: targetApplication)
                executionDetails["shortcut"] = shortcut
            case "scroll":
                let direction = arguments["direction"] as? String ?? "down"
                let amount = arguments["amount"] as? Int ?? 3
                let by = arguments["by"] as? String ?? "line"
                try await ActionExecutor.shared.scroll(direction: direction, amount: amount, by: by, activatingTargetApp: targetApplication)
                executionDetails["direction"] = direction
                executionDetails["amount"] = amount
                executionDetails["by"] = by
            default:
                return ["ok": false, "error": "Unsupported action \(action)"]
            }

            if let coordinateDebug = codexBridgeActionCoordinateDebug(arguments) {
                executionDetails["coordinate_debug"] = coordinateDebug
            }

            var result: [String: Any] = [
                "ok": true,
                "action": action,
                "sensitive_scopes_used": requiredScopes.map(\.rawValue),
                "execution": executionDetails
            ]
            if arguments["observe_after"] as? Bool == true {
                let visual = arguments["observe_after_visual"] as? Bool ?? false
                let imageFormat = codexBridgeRequestedImageFormat([
                    "image_format": arguments["observe_after_image_format"] ?? arguments["image_format"] ?? "jpeg"
                ])
                result["after_observation"] = await codexBridgeObserve(
                    forceVisual: visual,
                    includeAllScreens: arguments["observe_after_all_screens"] as? Bool ?? false,
                    imageFormat: imageFormat
                )
            }
            return result
        } catch {
            var failure: [String: Any] = ["ok": false, "action": action, "error": error.localizedDescription]
            if let nsError = error as NSError? {
                for key in ["reason", "observation_id", "expected", "target_app", "top_window", "recommended_next_steps"] {
                    if let value = nsError.userInfo[key] {
                        failure[key] = value
                    }
                }
            }
            return failure
        }
    }

    func codexBridgeValidateAction(_ arguments: [String: Any]) async -> [String: Any] {
        var actionArguments = (arguments["action_payload"] as? [String: Any]) ?? arguments
        actionArguments["dry_run"] = true
        let action = (actionArguments["action"] as? String ?? "").lowercased()

        let dryRun = await codexBridgeAct(actionArguments)
        let observationID = actionArguments["observation_id"] as? String
        var recommendations: [[String: Any]] = []
        let approvalRequired = dryRun["approval_required"] as? Bool == true
        let dryRunOK = dryRun["ok"] as? Bool ?? false
        let missingScopes = dryRun["missing_scopes"] as? [String] ?? []
        let invalidScopes = dryRun["invalid_scopes"] as? [String] ?? []
        let requestedAllScreens = arguments["include_all_screens"] as? Bool == true
            || arguments["observe_after_all_screens"] as? Bool == true
            || actionArguments["include_all_screens"] as? Bool == true
            || actionArguments["observe_after_all_screens"] as? Bool == true
        let requestedImageFormat = arguments["image_format"] as? String
            ?? actionArguments["observe_after_image_format"] as? String
            ?? actionArguments["image_format"] as? String

        if approvalRequired {
            let approvalTool = dryRun["approval_tool"] as? String ?? "begin_task"
            let approvalArguments = dryRun["approval_arguments"] as? [String: Any] ?? [
                "goal": arguments["instruction"] as? String
                    ?? actionArguments["semantic_intent"] as? String
                    ?? "Approve sensitive desktop action",
                "approved_scopes": missingScopes
            ]

            recommendations.append([
                "tool": approvalTool,
                "reason": approvalTool == "begin_task"
                    ? "Ask the user once for task-scoped approval before validating or executing this sensitive action."
                    : "Ask the user once to extend the existing task approval with the newly required sensitive scopes.",
                "arguments": approvalArguments
            ])
            recommendations.append([
                "tool": "validate_visual_action",
                "reason": approvalTool == "begin_task"
                    ? "Retry validation with the returned task token after approval."
                    : "Retry validation with the same task token after approving the additional scopes.",
                "arguments": [
                    "action_payload": actionArguments.merging(["dry_run": false]) { _, new in new },
                    "timeout_ms": arguments["timeout_ms"] as? Int ?? 5000,
                    "interval_ms": arguments["interval_ms"] as? Int ?? 250
                ]
            ])
	        } else if !dryRunOK {
	            if let observationID {
	                let cachedFrame = CodexBridgeObservationStore.shared.frame(id: observationID)
	                if cachedFrame == nil {
	                    recommendations.append([
	                        "tool": "list_visual_observations",
	                        "reason": "The requested observation_id is not cached; inspect the current visual cache before retrying with screenshot coordinates.",
	                        "arguments": ["limit": 5]
	                    ])
	                    recommendations.append([
	                        "tool": "visual_grounding_frame",
	                        "reason": "Capture a fresh action-capable visual frame because the validation baseline is stale or unavailable.",
	                        "arguments": [
	                            "instruction": arguments["instruction"] as? String ?? "refresh stale visual action baseline before retrying validation",
	                            "include_image": true,
	                            "image_format": arguments["image_format"] as? String ?? actionArguments["image_format"] as? String ?? "png"
	                        ]
	                    ])
	                } else {
	                recommendations.append([
	                    "tool": "coordinate_grid_frame",
	                    "reason": "The dry run failed before execution; recheck the target coordinates against the cached visual frame.",
	                    "arguments": [
                        "observation_id": observationID,
                        "rows": 8,
                        "columns": 12,
	                        "include_image": true
	                    ]
	                ])
	                var recoveryCropArguments: [String: Any] = [
	                    "observation_id": observationID,
	                    "x": 0,
	                    "y": 0,
	                    "width": 160,
	                    "height": 160,
	                    "include_image": true,
	                    "image_format": arguments["image_format"] as? String ?? actionArguments["image_format"] as? String ?? "png"
	                ]
	                if let frame = cachedFrame {
	                    let candidateX = coerceCGFloat(actionArguments["x"])
	                        ?? coerceCGFloat(actionArguments["end_x"])
	                        ?? coerceCGFloat(actionArguments["to_x"])
	                        ?? frame.imageWidth / 2
	                    let candidateY = coerceCGFloat(actionArguments["y"])
	                        ?? coerceCGFloat(actionArguments["end_y"])
	                        ?? coerceCGFloat(actionArguments["to_y"])
	                        ?? frame.imageHeight / 2
	                    let cropWidth = min(CGFloat(160), max(CGFloat(1), frame.imageWidth))
	                    let cropHeight = min(CGFloat(160), max(CGFloat(1), frame.imageHeight))
	                    recoveryCropArguments["x"] = max(CGFloat(0), min(candidateX - cropWidth / 2, max(CGFloat(0), frame.imageWidth - cropWidth)))
	                    recoveryCropArguments["y"] = max(CGFloat(0), min(candidateY - cropHeight / 2, max(CGFloat(0), frame.imageHeight - cropHeight)))
	                    recoveryCropArguments["width"] = cropWidth
	                    recoveryCropArguments["height"] = cropHeight
	                }
	                recommendations.append([
	                    "tool": "crop_visual_observation",
	                    "reason": "Inspect a bounded crop near the failed screenshot coordinate before retrying validation.",
	                    "arguments": recoveryCropArguments
	                ])
	                recommendations.append([
	                    "tool": "visual_inspection_bundle",
	                    "reason": "Recover a richer visual packet for the same observation before retrying validation.",
	                    "arguments": [
                        "instruction": arguments["instruction"] as? String ?? "recover visual action validation failure",
                        "source": "observation",
                        "observation_id": observationID,
                        "detail_level": "balanced",
                        "include_images": true
	                    ]
	                ])
	                }
	            } else {
	                recommendations.append([
	                    "tool": "visual_grounding_frame",
                    "reason": "The dry run failed without a cached observation; capture a fresh visual frame before retrying validation.",
                    "arguments": [
                        "instruction": arguments["instruction"] as? String ?? "capture context before retrying desktop action validation",
                        "include_image": true
                    ]
                ])
            }
        } else if let observationID {
            var executeArguments = actionArguments.merging([
                "dry_run": false,
                "observe_after": true,
                "observe_after_visual": true
            ]) { _, new in new }
            if requestedAllScreens {
                executeArguments["observe_after_all_screens"] = true
            }
            if let requestedImageFormat, executeArguments["observe_after_image_format"] == nil {
                executeArguments["observe_after_image_format"] = requestedImageFormat
            }
            var waitArguments: [String: Any] = [
                "observation_id": observationID,
                "timeout_ms": arguments["timeout_ms"] as? Int ?? 5000,
                "interval_ms": arguments["interval_ms"] as? Int ?? 250,
                "include_observation": true
            ]
            if requestedAllScreens {
                waitArguments["include_all_screens"] = true
            }
            if let requestedImageFormat {
                waitArguments["image_format"] = requestedImageFormat
            }
            recommendations.append([
                "tool": "act",
                "reason": "Execute the same action and request an immediate post-action visual observation.",
                "arguments": executeArguments
            ])
            recommendations.append([
                "tool": "wait_for_visual_change",
                "reason": "After execution, verify that the screen changed from the baseline observation.",
                "arguments": waitArguments
            ])
            recommendations.append([
                "tool": "visual_workflow_status",
                "reason": "Before execution, inspect cached visual context and cheaper next visual tools.",
                "arguments": ["observation_id": observationID]
            ])
        } else {
            recommendations.append([
                "tool": "visual_grounding_frame",
                "reason": "Capture a visual observation before using screenshot coordinates for action validation.",
                "arguments": [
                    "instruction": arguments["instruction"] as? String ?? "capture context before validating the desktop action",
                    "include_image": true
                ]
            ])
        }

        return [
            "ok": dryRun["ok"] as? Bool ?? false,
            "action": action,
            "valid": dryRun["ok"] as? Bool ?? false,
            "error": dryRun["error"] as Any? ?? NSNull(),
            "invalid_scopes": invalidScopes,
            "approval_required": approvalRequired,
            "missing_scopes": missingScopes,
            "dry_run_result": dryRun,
            "baseline_observation_id": observationID as Any? ?? NSNull(),
            "recommended_next_steps": recommendations,
            "usage": dryRunOK
                ? "Use this before mutating visual apps. If valid is true, execute the recommended act payload, then use wait_for_visual_change or diff_visual_observations to verify the result."
                : "Validation failed before mutation. Do not execute the action; use recommended_next_steps to relocalize the visual target or recover a fresh observation first."
        ]
    }

    func codexBridgeClipboard(_ arguments: [String: Any]) -> [String: Any] {
        let action = (arguments["action"] as? String ?? "get").lowercased()
        let requiresSensitiveApproval = action == "get" || arguments["is_sensitive"] as? Bool == true
        if requiresSensitiveApproval,
           let denial = codexBridgeApprovalDenial(requiredScopes: [.sensitiveText], arguments: arguments) {
            return denial
        }

        let pasteboard = NSPasteboard.general
        switch action {
        case "get", "read":
            let text = pasteboard.string(forType: .string) ?? ""
            return [
                "ok": true,
                "action": "get",
                "text": text,
                "text_length": text.count,
                "types": (pasteboard.types ?? []).map { $0.rawValue },
                "sensitive_scopes_used": [CodexBridgeSensitiveScope.sensitiveText.rawValue]
            ]
        case "set", "write":
            let text = arguments["text"] as? String ?? ""
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            return [
                "ok": true,
                "action": "set",
                "text_length": text.count,
                "sensitive_scopes_used": requiresSensitiveApproval ? [CodexBridgeSensitiveScope.sensitiveText.rawValue] : []
            ]
        default:
            return ["ok": false, "error": "clipboard action must be get or set"]
        }
    }

    private func codexBridgeDryRunAction(
        action: String,
        arguments: [String: Any],
        requiredScopes: [CodexBridgeSensitiveScope]
    ) async throws -> [String: Any] {
        let coordinateDebug = codexBridgeActionCoordinateDebug(arguments)
        let dryRunTargetContext = codexBridgePrepareTextTargetContextIfNeeded(
            action: action,
            arguments: arguments,
            targetApplication: codexBridgeTargetApplication(for: arguments),
            armRange: false
        )
        if let dryRunTargetContext,
           (dryRunTargetContext["ok"] as? Bool) == false {
            var failure = dryRunTargetContext
            failure["dry_run"] = true
            failure["action"] = action
            failure["would_execute"] = false
            return failure
        }

        switch action {
        case "click", "right_click", "rightclick", "double_click", "doubleclick", "move_mouse", "mousemove", "hover":
            let point = try await codexBridgeResolveActionPoint(arguments)
            let liveVisualPreflight = try codexBridgeValidateLiveVisualActionContext(
                action: action,
                arguments: arguments,
                globalPoint: point,
                targetApplication: codexBridgeTargetApplication(for: arguments)
            )
            var result: [String: Any] = [
                "ok": true,
                "dry_run": true,
                "action": action,
                "would_execute": false,
                "resolved_point": codexDictionary(for: point),
                "sensitive_scopes_required": requiredScopes.map(\.rawValue)
            ]
            if let liveVisualPreflight {
                result["live_visual_preflight"] = liveVisualPreflight
            }
            if let coordinateDebug {
                result["coordinate_debug"] = coordinateDebug
            }
            return result
        case "drag":
            let startPoint = try await codexBridgeResolveActionPoint(arguments)
            let endPoint = try await codexBridgeResolveDragEndPoint(arguments)
            let liveVisualPreflight = try codexBridgeValidateLiveVisualActionContext(
                action: action,
                arguments: arguments,
                globalPoint: startPoint,
                targetApplication: codexBridgeTargetApplication(for: arguments)
            )
            var result: [String: Any] = [
                "ok": true,
                "dry_run": true,
                "action": action,
                "would_execute": false,
                "resolved_start_point": codexDictionary(for: startPoint),
                "resolved_end_point": codexDictionary(for: endPoint),
                "duration_ms": arguments["duration_ms"] as? Int ?? 450,
                "sensitive_scopes_required": requiredScopes.map(\.rawValue)
            ]
            if let liveVisualPreflight {
                result["live_visual_preflight"] = liveVisualPreflight
            }
            if let coordinateDebug {
                result["coordinate_debug"] = coordinateDebug
            }
            return result
        default:
            var result: [String: Any] = [
                "ok": true,
                "dry_run": true,
                "action": action,
                "would_execute": false,
                "message": "Dry run is coordinate-aware for click, hover/move_mouse, and drag. This action passed approval checks but was not executed.",
                "sensitive_scopes_required": requiredScopes.map(\.rawValue)
            ]
            if let coordinateDebug {
                result["coordinate_debug"] = coordinateDebug
            }
            if let dryRunTargetContext {
                result["target_context"] = dryRunTargetContext
            }
            return result
        }
    }

    private func codexBridgeActionCoordinateDebug(_ arguments: [String: Any]) -> [String: Any]? {
        guard let observationID = arguments["observation_id"] as? String,
              let frame = CodexBridgeObservationStore.shared.frame(id: observationID) else {
            return nil
        }

        var inputPoints: [[String: Any]] = []
        if let x = coerceCGFloat(arguments["x"]),
           let y = coerceCGFloat(arguments["y"]) {
            inputPoints.append(["role": "start", "x": x, "y": y])
        }
        if let x = coerceCGFloat(arguments["end_x"] ?? arguments["to_x"]),
           let y = coerceCGFloat(arguments["end_y"] ?? arguments["to_y"]) {
            inputPoints.append(["role": "end", "x": x, "y": y])
        }

        return [
            "observation_id": frame.id,
            "source_sha256": frame.screenshotHash,
            "input_points": inputPoints,
            "allow_out_of_bounds": arguments["allow_out_of_bounds"] as? Bool ?? false,
            "coordinate_transform": codexBridgeCoordinateTransform(
                observationID: frame.id,
                imageWidth: frame.imageWidth,
                imageHeight: frame.imageHeight,
                displayFrame: frame.displayFrame
            ),
            "usage": "Use this to debug visual actions: compare input_points in top-left screenshot pixels with resolved AppKit points and the coordinate_transform used by the bridge."
        ]
    }

    private func codexBridgePermissions() -> [String: Any] {
        [
            "accessibility": hasAccessibilityPermission,
            "screen_recording": hasScreenRecordingPermission,
            "screen_content": hasScreenContentPermission
        ]
    }

    private func codexBridgeBool(_ rawValue: Any?, defaultValue: Bool) -> Bool {
        if let value = rawValue as? Bool {
            return value
        }
        if let value = rawValue as? NSNumber {
            return value.boolValue
        }
        if let value = rawValue as? String {
            switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "1", "on":
                return true
            case "false", "no", "0", "off":
                return false
            default:
                return defaultValue
            }
        }
        return defaultValue
    }

    private func codexBridgeRequestedPermissionNames(_ rawValue: Any?) -> [String] {
        let defaultPermissions = ["accessibility", "screen_recording", "screen_content"]
        guard let values = rawValue as? [String], !values.isEmpty else {
            return defaultPermissions
        }
        let allowed = Set(defaultPermissions)
        let normalized = values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { allowed.contains($0) }
        return normalized.isEmpty ? defaultPermissions : Array(NSOrderedSet(array: normalized)) as? [String] ?? defaultPermissions
    }

    private func codexBridgePermissionDestinationName(
        _ destination: PermissionRequestPresentationDestination
    ) -> String {
        switch destination {
        case .alreadyGranted:
            return "already_granted"
        case .systemPrompt:
            return "system_prompt"
        case .systemSettings:
            return "system_settings"
        }
    }

    private func codexBridgePermissionGuidance(missingPermissions: [String]) -> [String: Any] {
        var steps: [String] = []
        var recommendedNextSteps: [[String: Any]] = []
        let allPermissions = ["accessibility", "screen_recording", "screen_content"]
        let capabilityMap = allPermissions.map { permission in
            codexBridgePermissionBlockedCapability(permission)
        }
        let blockedCapabilities = missingPermissions.map { permission in
            codexBridgePermissionBlockedCapability(permission)
        }
        if missingPermissions.contains("accessibility") {
            steps.append("Enable ThisThat in System Settings > Privacy & Security > Accessibility.")
            recommendedNextSteps.append([
                "tool": "permission_preflight",
                "reason": "open Accessibility privacy settings for the signed companion app",
                "arguments": [
                    "permissions": ["accessibility"],
                    "request_prompts": true,
                    "open_settings": true
                ]
            ])
        }
        if missingPermissions.contains("screen_recording") {
            steps.append("Enable ThisThat in System Settings > Privacy & Security > Screen Recording, then restart ThisThat if macOS asks.")
            recommendedNextSteps.append([
                "tool": "permission_preflight",
                "reason": "open Screen Recording privacy settings for the signed companion app",
                "arguments": [
                    "permissions": ["screen_recording"],
                    "request_prompts": true,
                    "open_settings": true
                ]
            ])
        }
        if missingPermissions.contains("screen_content") {
            steps.append("Allow the ScreenCaptureKit screen-content prompt when ThisThat requests a capture.")
            recommendedNextSteps.append([
                "tool": "permission_preflight",
                "reason": "trigger the ScreenCaptureKit prompt through the signed companion app",
                "arguments": [
                    "permissions": ["screen_content"],
                    "request_prompts": true,
                    "open_settings": false
                ]
            ])
        }

        return [
            "ready": missingPermissions.isEmpty,
            "steps": steps,
            "capability_map": capabilityMap,
            "blocked_capabilities": blockedCapabilities,
            "recommended_next_steps": recommendedNextSteps,
            "retry_after_grant": [
                "tool": "permission_preflight",
                "arguments": [
                    "permissions": ["accessibility", "screen_recording", "screen_content"],
                    "request_prompts": false,
                    "open_settings": false
                ]
            ],
            "manual_setup": [
                "app_name": "ThisThat",
                "bundle_identifier": Bundle.main.bundleIdentifier ?? "unknown",
                "app_bundle_path": Bundle.main.bundleURL.path,
                "settings_path": "System Settings > Privacy & Security",
                "accessibility_path": "System Settings > Privacy & Security > Accessibility",
                "screen_recording_path": "System Settings > Privacy & Security > Screen Recording",
                "codex_usage": "If ThisThat is missing from Accessibility or Screen Recording, add this exact app_bundle_path. Grant permissions to the signed ThisThat companion app, not the Node MCP process or Codex."
            ],
            "notes": [
                "The signed ThisThat menu-bar app owns macOS permissions, not the MCP Node process.",
                "If ThisThat is missing from a privacy list, reveal the built app bundle and add it from Finder."
            ]
        ]
    }

    private func codexBridgePermissionBlockedCapability(_ permission: String) -> [String: Any] {
        switch permission {
        case "accessibility":
            return [
                "permission": permission,
                "blocks": [
                    "accessibility_tree",
                    "window_activation",
                    "native_click_type_scroll_drag",
                    "target_resolution_from_ax"
                ],
                "affected_tools": [
                    "list_windows",
                    "activate_window",
                    "resolve_target",
                    "act",
                    "validate_visual_action"
                ],
                "safe_diagnostic_tools": [
                    "bridge_health",
                    "permission_preflight",
                    "bridge_diagnostics"
                ]
            ]
        case "screen_recording":
            return [
                "permission": permission,
                "blocks": [
                    "desktop_screenshots",
                    "window_visual_frames",
                    "visual_grounding",
                    "visual_diff_and_wait"
                ],
                "affected_tools": [
                    "observe_desktop",
                    "visual_grounding_frame",
                    "annotated_visual_frame",
                    "window_visual_frame",
                    "visual_inspection_bundle",
                    "visual_scene_scan",
                    "wait_for_visual_change",
                    "diff_visual_observations"
                ],
                "degraded_tools": [
                    "crop_visual_observation",
                    "tile_visual_observation",
                    "read_visual_text",
                    "search_visual_targets",
                    "target_visual_frame",
                    "coordinate_grid_frame",
                    "probe_visual_observation",
                    "find_similar_visual_regions",
                    "pointer_status",
                    "list_visual_observations"
                ],
                "degraded_usage": "Cached visual tools may still work only when list_visual_observations marks a frame actionability:\"actionable\" and legacy cache_status=ready with screenshot_file_exists=true. Do not use stale, expired, or screenshot-missing observation coordinates after Screen Recording failures; recapture after permission is granted.",
                "safe_diagnostic_tools": [
                    "bridge_health",
                    "permission_preflight",
                    "list_windows",
                    "bridge_diagnostics"
                ]
            ]
        case "screen_content":
            return [
                "permission": permission,
                "blocks": [
                    "ScreenCaptureKit_first_capture",
                    "high_fidelity_visual_frames"
                ],
                "affected_tools": [
                    "observe_desktop",
                    "visual_grounding_frame",
                    "window_visual_frame",
                    "highlight_visual_frame",
                    "visual_inspection_bundle",
                    "visual_scene_scan"
                ],
                "degraded_tools": [
                    "crop_visual_observation",
                    "tile_visual_observation",
                    "read_visual_text",
                    "search_visual_targets",
                    "target_visual_frame",
                    "coordinate_grid_frame",
                    "probe_visual_observation",
                    "find_similar_visual_regions",
                    "wait_for_visual_change",
                    "diff_visual_observations"
                ],
                "degraded_usage": "First-capture ScreenCaptureKit denial makes high-fidelity visual reasoning unreliable. Use permission_preflight to trigger the signed companion prompt before relying on cached screenshots for games, CAD, photos, or canvas targets.",
                "safe_diagnostic_tools": [
                    "bridge_health",
                    "permission_preflight",
                    "bridge_diagnostics"
                ]
            ]
        default:
            return [
                "permission": permission,
                "blocks": [],
                "affected_tools": [],
                "safe_diagnostic_tools": ["permission_preflight"]
            ]
        }
    }

    private func codexBridgeRequiredSensitiveScopes(
        for action: String,
        arguments: [String: Any]
    ) -> [CodexBridgeSensitiveScope] {
        var scopes: [CodexBridgeSensitiveScope] = []

        if arguments["is_sensitive"] as? Bool == true {
            scopes.append(.sensitiveText)
        }

        if let explicitScopeNames = arguments["sensitive_scopes"] as? [String] {
            scopes.append(contentsOf: explicitScopeNames.compactMap {
                CodexBridgeSensitiveScope(rawValue: $0.lowercased())
            })
        }

        if action == "open_url" || action == "openurl" {
            scopes.append(.openWorldNavigation)
        }

        if let semantic = arguments["semantic_intent"] as? String {
            let lowercasedIntent = semantic.lowercased()
            if codexBridgeSemanticIntentRequiresSendMessage(lowercasedIntent) {
                scopes.append(.sendMessage)
            }
            if codexBridgeSemanticIntentContainsAnyTerm(lowercasedIntent, terms: ["purchase", "buy", "checkout"]) {
                scopes.append(.purchase)
            }
            if codexBridgeSemanticIntentContainsAnyTerm(lowercasedIntent, terms: ["delete", "remove", "trash"]) {
                scopes.append(.deleteOrDestructive)
            }
            if codexBridgeSemanticIntentRequiresSensitiveText(lowercasedIntent) {
                scopes.append(.sensitiveText)
            }
            if codexBridgeSemanticIntentRequiresSecuritySettings(lowercasedIntent) {
                scopes.append(.securitySettings)
            }
            if codexBridgeSemanticIntentContainsAnyTerm(lowercasedIntent, terms: ["bank", "payment", "financial"]) {
                scopes.append(.financial)
            }
        }

        if action == "hotkey" || action == "keyboard_shortcut" || action == "keyboardshortcut" || action == "press_key" || action == "presskey" {
            let keyText = "\(arguments["shortcut"] as? String ?? "") \(arguments["key"] as? String ?? "")".lowercased()
            if keyText.contains("delete") || keyText.contains("backspace") {
                scopes.append(.deleteOrDestructive)
            }
        }

        var seen = Set<CodexBridgeSensitiveScope>()
        return scopes.filter { seen.insert($0).inserted }
    }

    private func codexBridgeSemanticIntentContainsAnyTerm(_ lowercasedIntent: String, terms: [String]) -> Bool {
        let words = Set(lowercasedIntent
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init))
        return terms.contains { words.contains($0) }
    }

    private func codexBridgeSemanticIntentContainsAnyPhrase(_ lowercasedIntent: String, phrases: [String]) -> Bool {
        phrases.contains { lowercasedIntent.contains($0) }
    }

    private func codexBridgeSemanticIntentRequiresSensitiveText(_ lowercasedIntent: String) -> Bool {
        codexBridgeSemanticIntentContainsAnyTerm(lowercasedIntent, terms: [
            "password",
            "passcode",
            "secret",
            "token",
            "credential",
            "credentials"
        ])
        || codexBridgeSemanticIntentContainsAnyPhrase(lowercasedIntent, phrases: [
            "api key",
            "2fa",
            "verification code",
            "one-time code",
            "one time code"
        ])
    }

    private func codexBridgeSemanticIntentRequiresSecuritySettings(_ lowercasedIntent: String) -> Bool {
        codexBridgeSemanticIntentContainsAnyTerm(lowercasedIntent, terms: ["security", "privacy"])
        || codexBridgeSemanticIntentContainsAnyPhrase(lowercasedIntent, phrases: [
            "change password",
            "reset password",
            "update password",
            "password setting",
            "password settings"
        ])
    }

    private func codexBridgeSemanticIntentRequiresSendMessage(_ lowercasedIntent: String) -> Bool {
        let sendMessageTerms = [
            "send",
            "email",
            "e-mail",
            "message",
            "reply",
            "forward",
            "post ",
            "post to",
            "publish",
            "dm",
            "direct message",
            "slack",
            "teams",
            "imessage",
            "sms",
            "text "
        ]
        return sendMessageTerms.contains { lowercasedIntent.contains($0) }
    }

    private func codexBridgeInvalidSensitiveScopesPayload(_ arguments: [String: Any]) -> [String: Any]? {
        guard let explicitScopeNames = arguments["sensitive_scopes"] as? [String] else {
            return nil
        }
        let invalidScopeNames = codexBridgeInvalidSensitiveScopeNames(explicitScopeNames)
        guard !invalidScopeNames.isEmpty else { return nil }
        return [
            "ok": false,
            "error": "invalid_sensitive_scopes",
            "invalid_scopes": invalidScopeNames,
            "available_sensitive_scopes": CodexBridgeSensitiveScope.allCases.map(\.rawValue),
            "message": "Unknown sensitive scope requested. Retry with one of the available_sensitive_scopes values."
        ]
    }

    private func codexBridgeInvalidSensitiveScopeNames(_ rawScopeNames: [String]) -> [String] {
        let allowed = Set(CodexBridgeSensitiveScope.allCases.map(\.rawValue))
        let invalid = rawScopeNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && !allowed.contains($0) }
        return Array(NSOrderedSet(array: invalid)) as? [String] ?? invalid
    }

    private func codexBridgeApprovalDenial(
        requiredScopes: [CodexBridgeSensitiveScope],
        arguments: [String: Any]
    ) -> [String: Any]? {
        guard !requiredScopes.isEmpty else { return nil }

        let session = CodexBridgeTaskRegistry.shared.session(for: arguments["task_token"] as? String)
        let missingScopes = requiredScopes
            .map(\.rawValue)
            .filter { session?.approvedScopes.contains($0) != true }

        guard !missingScopes.isEmpty else { return nil }
        let requestedGoal = arguments["semantic_intent"] as? String ?? "Approve sensitive desktop action"
        let rawTaskToken = (arguments["task_token"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let approvalTool = session == nil ? "begin_task" : "approve_task_scopes"
        var approvalArguments: [String: Any] = [
            "goal": requestedGoal,
            "approved_scopes": missingScopes
        ]
        if session != nil {
            approvalArguments["task_token"] = rawTaskToken
        }
        let retryTemplate = codexBridgeApprovalRetryTemplate(
            arguments: arguments,
            missingScopes: missingScopes,
            rawTaskToken: rawTaskToken,
            hasKnownSession: session != nil
        )

        return [
            "ok": false,
            "approval_required": true,
            "missing_scopes": missingScopes,
            "approval_tool": approvalTool,
            "approval_arguments": approvalArguments,
            "retry_after_approval_template": retryTemplate,
            "recommended_next_steps": [[
                "tool": approvalTool,
                "reason": session == nil
                    ? "Ask the user once for task-scoped approval before retrying this sensitive action."
                    : "Ask the user once to extend this task with the missing sensitive scopes.",
                "arguments": approvalArguments
            ], [
                "tool": retryTemplate["tool"] as? String ?? "act",
                "reason": "After approval, replay the original operation with the approved task token. Sensitive payload values are intentionally omitted from this template.",
                "arguments": retryTemplate["arguments"] as? [String: Any] ?? [:]
            ]],
            "message": session == nil
                ? "Begin a task session with approved_scopes for these sensitive categories before retrying this action."
                : "Approve the missing sensitive scopes on the existing task before retrying this action."
        ]
    }

    private func codexBridgeApprovalRetryTemplate(
        arguments: [String: Any],
        missingScopes: [String],
        rawTaskToken: String,
        hasKnownSession: Bool
    ) -> [String: Any] {
        let action = (arguments["action"] as? String ?? "").lowercased()
        let retryTool: String
        switch action {
        case "get", "read":
            retryTool = "get_clipboard"
        case "set", "write":
            retryTool = "set_clipboard"
        default:
            retryTool = "act"
        }

        let sensitiveKeys = Set([
            "text",
            "value",
            "password",
            "secret",
            "token",
            "api_key",
            "credential",
            "credentials",
            "clipboard_text",
            "url",
            "email",
            "recipient",
            "sender",
            "cc",
            "bcc",
            "subject",
            "body",
            "message",
            "semantic_intent"
        ])
        var retryArguments: [String: Any] = [:]
        var omittedKeys: [String] = []

        for (key, value) in arguments {
            let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normalizedKey == "task_token" {
                continue
            }
            let isSensitiveKey = sensitiveKeys.contains(normalizedKey)
                || normalizedKey.contains("password")
                || normalizedKey.contains("secret")
                || normalizedKey.contains("token")
                || normalizedKey.contains("credential")
                || normalizedKey.contains("email")
                || normalizedKey.contains("recipient")
                || normalizedKey.contains("sender")
                || normalizedKey.contains("subject")
                || normalizedKey.contains("message")

            if isSensitiveKey {
                omittedKeys.append(key)
                if let stringValue = value as? String {
                    retryArguments["\(key)_length"] = stringValue.count
                }
                retryArguments["\(key)_omitted"] = true
            } else {
                retryArguments[key] = value
            }
        }

        if !missingScopes.isEmpty && retryArguments["sensitive_scopes"] == nil {
            retryArguments["sensitive_scopes"] = missingScopes
        }
        retryArguments["task_token"] = hasKnownSession ? rawTaskToken : "<task_token_from_approval>"

        return [
            "tool": retryTool,
            "arguments": retryArguments,
            "sensitive_payload_omitted": !omittedKeys.isEmpty,
            "omitted_argument_keys": omittedKeys.sorted()
        ]
    }

    private func codexBridgeConfirmSensitiveScopesIfNeeded(
        goal: String,
        scopes: [CodexBridgeSensitiveScope]
    ) -> Bool {
        let uniqueScopes = Array(Set(scopes)).sorted { $0.rawValue < $1.rawValue }
        guard !uniqueScopes.isEmpty else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.icon = NSImage(
            systemSymbolName: "lock.shield",
            accessibilityDescription: "ThisThat task approval"
        )
        alert.messageText = "Allow Codex to use sensitive desktop capabilities for this task?"
        alert.informativeText = """
        Task:
        \(goal)

        Requested for this task:
        \(uniqueScopes.map { "- \($0.displayName)" }.joined(separator: "\n"))

        This approval applies only to this Codex task session.
        """
        alert.addButton(withTitle: "Allow Task")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func codexBridgeRunningApplication(named rawName: String?) -> NSRunningApplication? {
        guard let rawName, !rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let query = rawName.lowercased()
        return NSWorkspace.shared.runningApplications.first { app in
            app.localizedName?.lowercased() == query
                || app.bundleIdentifier?.lowercased() == query
                || app.localizedName?.lowercased().contains(query) == true
        }
    }

    private func codexBridgeTargetApplication(for arguments: [String: Any]) -> NSRunningApplication? {
        if let explicitTarget = codexBridgeRunningApplication(named: arguments["app"] as? String) {
            return explicitTarget
        }

        guard codexBridgeActionTargetContext(arguments) != nil,
              let context = lastFocusHighlightContext,
              Date().timeIntervalSince(context.createdAt) < 300,
              let processIdentifier = context.hoveredWindow?.processIdentifier,
              processIdentifier > 0 else {
            return nil
        }

        return NSRunningApplication(processIdentifier: processIdentifier)
    }

    private func codexBridgeActionTargetContext(_ arguments: [String: Any]) -> String? {
        guard let rawContext = arguments["target_context"] as? String else {
            return nil
        }
        let normalized = rawContext
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "_")
            .lowercased()
        switch normalized {
        case "current_highlight", "currentselection", "current_selection":
            return normalized == "currentselection" ? "current_selection" : normalized
        default:
            return nil
        }
    }

    private func codexBridgePrepareTextTargetContextIfNeeded(
        action: String,
        arguments: [String: Any],
        targetApplication: NSRunningApplication?,
        armRange: Bool = true
    ) -> [String: Any]? {
        guard let targetContext = codexBridgeActionTargetContext(arguments) else {
            return nil
        }

        let key = (arguments["key"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:"))
            .lowercased()
        let isTextEditingAction = action == "type_text"
            || action == "type"
            || action == "set_value"
            || action == "setvalue"
            || ((action == "press_key" || action == "presskey") && ["delete", "del", "backspace"].contains(key))
        guard isTextEditingAction else {
            return [
                "ok": false,
                "error": "target_context_requires_text_edit",
                "target_context": targetContext,
                "message": "target_context=current_highlight/current_selection is only valid for type_text, set_value, or delete/backspace actions.",
                "codex_usage": "Do not use target_context for clicks or visual-coordinate actions. Use highlight_visual_frame or visual_inspection_bundle source=highlight to inspect the highlighted region before visual actions."
            ]
        }

        guard let context = lastFocusHighlightContext,
              Date().timeIntervalSince(context.createdAt) < 300 else {
            return [
                "ok": false,
                "error": "highlight_context_unavailable",
                "target_context": targetContext,
                "recommended_next_steps": [[
                    "tool": "get_highlight_context",
                    "reason": "Check whether the user still has a fresh highlighted text range before editing.",
                    "arguments": [:]
                ]],
                "codex_usage": "The saved highlight is missing or stale. Do not type into the currently focused element as a substitute; ask the user to refresh the highlight or inspect context first."
            ]
        }

        guard let selection = context.textSelection,
              let location = selection.selectedTextRangeLocation,
              let length = selection.selectedTextRangeLength,
              location >= 0,
              length > 0 else {
            return [
                "ok": false,
                "error": "highlighted_text_selection_unavailable",
                "target_context": targetContext,
                "highlight_id": context.id.uuidString,
                "recommended_next_steps": [[
                    "tool": "highlight_visual_frame",
                    "reason": "The highlight has no saved text range; inspect the painted region visually before deciding how to edit it.",
                    "arguments": [
                        "instruction": "inspect highlighted region without saved text selection",
                        "include_image": true,
                        "include_annotations": true,
                        "image_format": "png"
                    ]
                ]],
                "codex_usage": "The user highlighted a region, but the companion did not capture a native selected-text range. Do not click and type blindly because that may edit the wrong field."
            ]
        }

        let processIdentifier = targetApplication?.processIdentifier
            ?? context.hoveredWindow?.processIdentifier
            ?? 0
        guard processIdentifier > 0 else {
            return [
                "ok": false,
                "error": "highlight_target_app_unavailable",
                "target_context": targetContext,
                "highlight_id": context.id.uuidString,
                "codex_usage": "The saved highlighted text range exists, but its owning app is no longer available. Refresh the highlight before editing."
            ]
        }

        if armRange {
            ActionExecutor.shared.setPendingTextReplacementRange(
                processIdentifier: processIdentifier,
                location: location,
                length: length
            )
        }

        return [
            "ok": true,
            "target_context": targetContext,
            "highlight_id": context.id.uuidString,
            "target_process_identifier": Int(processIdentifier),
            "selected_text_length": selection.selectedText.count,
            "selected_text_range_location": location,
            "selected_text_range_length": length,
            "text_replacement_range_armed": armRange,
            "text_replacement_range_would_arm": !armRange,
            "codex_usage": armRange
                ? "The saved highlighted text range was armed before the text-edit action. The next type/set/delete operation should replace that range without clicking first."
                : "Dry-run proved the saved highlighted text range can be bound for this text-edit action without arming the replacement range or mutating text."
        ]
    }

    private func codexBridgeVisibleWindows() -> [CodexBridgeWindowSnapshot] {
        let frontmostApplication = NSWorkspace.shared.frontmostApplication
        let runningApplicationsByPID = Dictionary(
            uniqueKeysWithValues: NSWorkspace.shared.runningApplications.map {
                ($0.processIdentifier, $0)
            }
        )

        let ownHarnessWindows = NSApp.windows.compactMap { window -> CodexBridgeWindowSnapshot? in
            guard window.isVisible,
                  window.title.localizedCaseInsensitiveContains("Codex Visual Test Harness"),
                  window.windowNumber > 0 else {
                return nil
            }
            return CodexBridgeWindowSnapshot(
                windowID: UInt32(window.windowNumber),
                ownerName: Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "ThisThat",
                bundleIdentifier: Bundle.main.bundleIdentifier,
                processIdentifier: ProcessInfo.processInfo.processIdentifier,
                title: window.title,
                bounds: window.frame,
                isFrontmostOwner: frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            )
        }

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let rawWindows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        let windowServerSnapshots = rawWindows.compactMap { window -> CodexBridgeWindowSnapshot? in
            let ownerPID = window[kCGWindowOwnerPID as String] as? pid_t ?? 0
            let ownerName = window[kCGWindowOwnerName as String] as? String ?? ""
            let title = window[kCGWindowName as String] as? String ?? ""
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            let alpha = window[kCGWindowAlpha as String] as? Double ?? 1
            let windowID = window[kCGWindowNumber as String] as? UInt32 ?? 0
            let boundsDictionary = window[kCGWindowBounds as String] as? [String: Any] ?? [:]
            let bounds = codexAppKitWindowRect(fromCoreGraphicsBounds: boundsDictionary) ?? .zero
            let runningApplication = runningApplicationsByPID[ownerPID]

            guard layer == 0, alpha > 0.01, bounds.width >= 40, bounds.height >= 40 else {
                return nil
            }
            let isOwnHarnessWindow = runningApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
                && title.localizedCaseInsensitiveContains("Codex Visual Test Harness")
            guard runningApplication?.bundleIdentifier != Bundle.main.bundleIdentifier || isOwnHarnessWindow else {
                return nil
            }

            return CodexBridgeWindowSnapshot(
                windowID: windowID,
                ownerName: ownerName,
                bundleIdentifier: runningApplication?.bundleIdentifier,
                processIdentifier: ownerPID,
                title: title,
                bounds: bounds,
                isFrontmostOwner: ownerPID == frontmostApplication?.processIdentifier
            )
        }
        let ownWindowIDs = Set(ownHarnessWindows.map(\.windowID))
        return ownHarnessWindows + windowServerSnapshots.filter { !ownWindowIDs.contains($0.windowID) }
    }

    private func codexBridgeSelectWindow(_ arguments: [String: Any]) -> CodexBridgeWindowSnapshot? {
        let windows = codexBridgeVisibleWindows()
        if let windowIDNumber = arguments["window_id"] as? NSNumber {
            let targetID = UInt32(truncating: windowIDNumber)
            return windows.first { $0.windowID == targetID }
        }
        if let windowID = arguments["window_id"] as? UInt32 {
            return windows.first { $0.windowID == windowID }
        }

        let appQuery = (arguments["app"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let titleQuery = (arguments["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let matchingWindows = windows.filter { window in
            let appMatches = appQuery.map {
                window.ownerName.lowercased().contains($0)
                    || window.bundleIdentifier?.lowercased().contains($0) == true
            } ?? true
            let titleMatches = titleQuery.map {
                window.title.lowercased().contains($0)
            } ?? true
            return appMatches && titleMatches
        }

        if let frontmostMatch = matchingWindows.first(where: \.isFrontmostOwner) {
            return frontmostMatch
        }
        if let firstMatch = matchingWindows.first {
            return firstMatch
        }
        return windows.first(where: \.isFrontmostOwner) ?? windows.first
    }

    private func codexBridgeRaiseAccessibilityWindow(
        processIdentifier: pid_t,
        title: String,
        expectedBounds: CGRect
    ) -> Bool {
        let appElement = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.25)

        var windowsRef: AnyObject?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement],
              !windows.isEmpty else {
            return false
        }

        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rankedWindows = windows
            .map { element in
                (
                    element: element,
                    score: codexBridgeWindowMatchScore(
                        element,
                        title: normalizedTitle,
                        expectedBounds: expectedBounds
                    )
                )
            }
            .sorted { $0.score > $1.score }

        guard let target = rankedWindows.first?.element else {
            return false
        }

        let raiseResult = AXUIElementPerformAction(target, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, target)
        return raiseResult == .success
    }

    private func codexBridgeWindowMatchScore(
        _ element: AXUIElement,
        title: String,
        expectedBounds: CGRect
    ) -> Double {
        var score = 0.0

        if let axTitle = codexBridgeStringAttribute(kAXTitleAttribute, of: element)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !title.isEmpty {
            if axTitle == title {
                score += 100
            } else if axTitle.contains(title) || title.contains(axTitle) {
                score += 50
            }
        }

        if let axBounds = codexBridgeElementBounds(element) {
            let intersection = axBounds.intersection(expectedBounds)
            if !intersection.isNull {
                let intersectionArea = intersection.width * intersection.height
                let expectedArea = max(expectedBounds.width * expectedBounds.height, 1)
                score += Double(min(1, intersectionArea / expectedArea)) * 40
            }
        }

        return score
    }

    private func codexBridgeStringAttribute(_ attribute: String, of element: AXUIElement) -> String? {
        var valueRef: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &valueRef) == .success else {
            return nil
        }
        return valueRef as? String
    }

    private func codexBridgeElementBounds(_ element: AXUIElement) -> CGRect? {
        var positionRef: AnyObject?
        var sizeRef: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionRef,
              let sizeRef else {
            return nil
        }
        let positionValue = positionRef as! AXValue
        let sizeValue = sizeRef as! AXValue

        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &position),
              AXValueGetValue(sizeValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: position, size: size)
    }

    private func codexAppKitWindowRect(fromCoreGraphicsBounds object: [String: Any]) -> CGRect? {
        guard let coreGraphicsRect = codexRect(from: object) else {
            return nil
        }

        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return coreGraphicsRect
        }

        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displays, &displayCount) == .success else {
            return coreGraphicsRect
        }

        var nsScreenByDisplayID: [CGDirectDisplayID: NSScreen] = [:]
        for screen in NSScreen.screens {
            if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
                nsScreenByDisplayID[screenNumber] = screen
            }
        }

        let bestDisplay = displays
            .compactMap { displayID -> (screen: NSScreen, cgBounds: CGRect, score: CGFloat)? in
                guard let screen = nsScreenByDisplayID[displayID] else { return nil }
                let cgBounds = CGDisplayBounds(displayID)
                let intersection = cgBounds.intersection(coreGraphicsRect)
                let score = max(0, intersection.width) * max(0, intersection.height)
                return (screen, cgBounds, score)
            }
            .max { $0.score < $1.score }

        guard let bestDisplay else {
            return coreGraphicsRect
        }

        let relativeX = coreGraphicsRect.minX - bestDisplay.cgBounds.minX
        let relativeYFromTop = coreGraphicsRect.minY - bestDisplay.cgBounds.minY
        let appKitX = bestDisplay.screen.frame.minX + relativeX
        let appKitY = bestDisplay.screen.frame.maxY - relativeYFromTop - coreGraphicsRect.height
        return CGRect(
            x: appKitX,
            y: appKitY,
            width: coreGraphicsRect.width,
            height: coreGraphicsRect.height
        )
    }

    private func codexBridgeResolveActionPoint(_ arguments: [String: Any]) async throws -> CGPoint {
        if let label = arguments["label"] as? String, !label.isEmpty {
            let targetAppHint = arguments["app"] as? String
            if let resolution = await ElementResolver.shared.resolve(
                label: label,
                visualHintInScreenshotPixels: nil,
                latestCapture: nil,
                targetAppHint: targetAppHint
            ) {
                return resolution.globalScreenPoint
            }
            throw NSError(domain: "CodexBridgeAct", code: 10, userInfo: [
                NSLocalizedDescriptionKey: "Could not resolve label \"\(label)\""
            ])
        }

        if let globalX = coerceCGFloat(arguments["global_x"]),
           let globalY = coerceCGFloat(arguments["global_y"]) {
            return CGPoint(x: globalX, y: globalY)
        }

        if let x = coerceCGFloat(arguments["x"]),
           let y = coerceCGFloat(arguments["y"]) {
            let cachedFrame = CodexBridgeObservationStore.shared.frame(id: arguments["observation_id"] as? String)
            let imageWidth = coerceCGFloat(arguments["image_width"]) ?? cachedFrame?.imageWidth
            let imageHeight = coerceCGFloat(arguments["image_height"]) ?? cachedFrame?.imageHeight
            let displayFrame = (arguments["display_frame"] as? [String: Any]).flatMap(codexRect(from:))
                ?? cachedFrame?.displayFrame

            guard let imageWidth, let imageHeight, let displayFrame else {
                throw NSError(domain: "CodexBridgeAct", code: 12, userInfo: [
                    NSLocalizedDescriptionKey: "Screenshot x/y action needs observation_id or image_width/image_height/display_frame"
                ])
            }
            try codexBridgeValidateScreenshotPoint(
                x: x,
                y: y,
                imageWidth: imageWidth,
                imageHeight: imageHeight,
                label: "Screenshot x/y",
                arguments: arguments
            )
            let globalX = displayFrame.minX + (x / max(imageWidth, 1)) * displayFrame.width
            let globalY = displayFrame.maxY - (y / max(imageHeight, 1)) * displayFrame.height
            return CGPoint(x: globalX, y: globalY)
        }

        throw NSError(domain: "CodexBridgeAct", code: 11, userInfo: [
            NSLocalizedDescriptionKey: "Action needs label, global_x/global_y, or screenshot x/y with image size and display_frame"
        ])
    }

	    private func codexBridgeCoordinateTransform(
	        observationID: String,
	        imageWidth: CGFloat,
	        imageHeight: CGFloat,
        displayFrame: CGRect
    ) -> [String: Any] {
        let safeImageWidth = max(imageWidth, 1)
        let safeImageHeight = max(imageHeight, 1)
        let safeDisplayWidth = max(displayFrame.width, 1)
        let safeDisplayHeight = max(displayFrame.height, 1)
        let globalPointsPerPixelX = displayFrame.width / safeImageWidth
        let globalPointsPerPixelY = displayFrame.height / safeImageHeight
        let pixelsPerGlobalPointX = imageWidth / safeDisplayWidth
        let pixelsPerGlobalPointY = imageHeight / safeDisplayHeight

        return [
            "observation_id": observationID,
            "pixel_origin": "top_left",
            "pixel_units": "image_pixels",
            "global_origin": "AppKit global bottom_left",
            "image_size_pixels": [
                "width": imageWidth,
                "height": imageHeight
            ],
            "display_frame": codexDictionary(for: displayFrame),
            "global_points_per_pixel": [
                "x": globalPointsPerPixelX,
                "y": globalPointsPerPixelY
            ],
            "pixels_per_global_point": [
                "x": pixelsPerGlobalPointX,
                "y": pixelsPerGlobalPointY
            ],
            "retina_scale_estimate": [
                "x": pixelsPerGlobalPointX,
                "y": pixelsPerGlobalPointY
            ],
            "pixel_to_global_formula": [
                "global_x = display_frame.x + x * global_points_per_pixel.x",
                "global_y = display_frame.y + display_frame.height - y * global_points_per_pixel.y"
            ],
            "global_to_pixel_formula": [
                "x = (global_x - display_frame.x) * pixels_per_global_point.x",
                "y = (display_frame.y + display_frame.height - global_y) * pixels_per_global_point.y"
            ],
	            "codex_usage": "Use observation_id plus screenshot x/y whenever possible. This transform documents how the bridge maps top-left image pixels to AppKit global points, including Retina scale and cropped/tiled observation frames."
	        ]
	    }

	    private func codexBridgeMissingCachedObservationRecovery(
	        _ arguments: [String: Any],
	        error: String
	    ) -> [String: Any] {
	        let requestedObservationID = arguments["observation_id"] as? String
	        return [
	            "ok": false,
	            "error": error,
	            "observation_id": requestedObservationID as Any? ?? NSNull(),
	            "recovery_reason": "cached_observation_missing_or_expired",
	            "recommended_next_steps": [
	                [
	                    "tool": "list_visual_observations",
	                    "reason": "Inspect currently cached observation ids before retrying cached-frame visual tools.",
	                    "arguments": ["limit": 5]
	                ],
	                [
	                    "tool": "visual_grounding_frame",
	                    "reason": "Capture a fresh action-capable visual frame because the requested cached observation is unavailable.",
	                    "arguments": [
	                        "instruction": arguments["instruction"] as? String ?? "refresh visual context after cached observation expired",
	                        "include_image": true,
	                        "image_format": arguments["image_format"] as? String ?? "png"
	                    ]
	                ]
	            ],
	            "codex_usage": "Do not reuse stale screenshot coordinates from the missing observation_id. Use list_visual_observations if another cached frame is suitable, otherwise capture a fresh visual_grounding_frame and validate before acting."
	        ]
	    }

	    private func codexBridgeUnavailableCachedScreenshotRecovery(
	        _ frame: CodexBridgeObservationFrame,
	        error: String
	    ) -> [String: Any] {
	        [
	            "ok": false,
	            "error": error,
	            "observation_id": frame.id,
	            "source_sha256": frame.screenshotHash,
	            "recovery_reason": "cached_screenshot_file_unavailable",
	            "recommended_next_steps": [
	                [
	                    "tool": "cleanup_observations",
	                    "reason": "Clean stale cached observation metadata and temporary screenshot files before retrying.",
	                    "arguments": ["older_than_seconds": 0]
	                ],
	                [
	                    "tool": "visual_grounding_frame",
	                    "reason": "Capture a fresh action-capable visual frame because the cached screenshot file cannot be opened.",
	                    "arguments": [
	                        "instruction": "refresh visual context after cached screenshot file became unavailable",
	                        "include_image": true,
	                        "image_format": "png"
	                    ]
	                ]
	            ],
	            "codex_usage": "The observation metadata still exists, but its screenshot bytes are unavailable. Do not retry crop/grid/OCR/probe against this observation_id; clean stale cache and capture a fresh visual frame."
	        ]
	    }

	    private func codexBridgeResolveDragEndPoint(_ arguments: [String: Any]) async throws -> CGPoint {
        if let globalX = coerceCGFloat(arguments["end_global_x"] ?? arguments["to_global_x"]),
           let globalY = coerceCGFloat(arguments["end_global_y"] ?? arguments["to_global_y"]) {
            return CGPoint(x: globalX, y: globalY)
        }

        if let x = coerceCGFloat(arguments["end_x"] ?? arguments["to_x"]),
           let y = coerceCGFloat(arguments["end_y"] ?? arguments["to_y"]) {
            let cachedFrame = CodexBridgeObservationStore.shared.frame(id: arguments["observation_id"] as? String)
            let imageWidth = coerceCGFloat(arguments["image_width"]) ?? cachedFrame?.imageWidth
            let imageHeight = coerceCGFloat(arguments["image_height"]) ?? cachedFrame?.imageHeight
            let displayFrame = (arguments["display_frame"] as? [String: Any]).flatMap(codexRect(from:))
                ?? cachedFrame?.displayFrame

            guard let imageWidth, let imageHeight, let displayFrame else {
                throw NSError(domain: "CodexBridgeAct", code: 13, userInfo: [
                    NSLocalizedDescriptionKey: "Drag end x/y needs observation_id or image_width/image_height/display_frame"
                ])
            }
            try codexBridgeValidateScreenshotPoint(
                x: x,
                y: y,
                imageWidth: imageWidth,
                imageHeight: imageHeight,
                label: "Drag end x/y",
                arguments: arguments
            )
            let globalX = displayFrame.minX + (x / max(imageWidth, 1)) * displayFrame.width
            let globalY = displayFrame.maxY - (y / max(imageHeight, 1)) * displayFrame.height
            return CGPoint(x: globalX, y: globalY)
        }

        throw NSError(domain: "CodexBridgeAct", code: 14, userInfo: [
            NSLocalizedDescriptionKey: "Drag action needs end_x/end_y, to_x/to_y, end_global_x/end_global_y, or to_global_x/to_global_y"
        ])
    }

    private func codexBridgeValidateScreenshotPoint(
        x: CGFloat,
        y: CGFloat,
        imageWidth: CGFloat,
        imageHeight: CGFloat,
        label: String,
        arguments: [String: Any]
    ) throws {
        if arguments["allow_out_of_bounds"] as? Bool == true {
            return
        }
        guard imageWidth > 0, imageHeight > 0 else {
            throw NSError(domain: "CodexBridgeAct", code: 15, userInfo: [
                NSLocalizedDescriptionKey: "\(label) requires a positive image width and height"
            ])
        }
        guard x >= 0, y >= 0, x <= imageWidth, y <= imageHeight else {
            let observationID = arguments["observation_id"] as? String
            let observationHint = observationID.map { " for observation_id \($0)" } ?? ""
            throw NSError(domain: "CodexBridgeAct", code: 16, userInfo: [
                NSLocalizedDescriptionKey: "\(label) is outside the visual frame\(observationHint): x=\(Int(x)), y=\(Int(y)), image_width=\(Int(imageWidth)), image_height=\(Int(imageHeight)). Recheck the observation_id, use coordinate_grid_frame or crop_visual_observation, or pass allow_out_of_bounds only for intentional off-frame actions."
            ])
        }
    }

    private func codexBridgeValidateLiveVisualActionContext(
        action: String,
        arguments: [String: Any],
        globalPoint: CGPoint,
        targetApplication: NSRunningApplication?
    ) throws -> [String: Any]? {
        guard let observationID = arguments["observation_id"] as? String,
              let frame = CodexBridgeObservationStore.shared.frame(id: observationID) else {
            return nil
        }

        let allowStaleObservation = arguments["allow_stale_observation"] as? Bool == true
        let maxAgeSeconds = max(1, min(coerceCGFloat(arguments["max_observation_age_seconds"]) ?? 45, 600))
        let ageSeconds = Date().timeIntervalSince(frame.capturedAt)
        if !allowStaleObservation, ageSeconds > TimeInterval(maxAgeSeconds) {
            throw codexBridgeLiveVisualActionError(
                reason: "stale_observation",
                message: "Refusing \(action) from observation_id \(frame.id) because it is \(Int(ageSeconds))s old. Capture a fresh visual frame or pass allow_stale_observation only for intentional stale-coordinate replay.",
                frame: frame,
                topWindow: codexBridgeTopVisibleWindow(containing: globalPoint),
                targetApplication: targetApplication
            )
        }

        let topWindow = codexBridgeTopVisibleWindow(containing: globalPoint)
        let expectedPID = targetApplication?.processIdentifier ?? frame.sourceProcessIdentifier
        if let expectedPID, let topWindow, topWindow.processIdentifier != expectedPID {
            throw codexBridgeLiveVisualActionError(
                reason: "covered_or_wrong_window",
                message: "Refusing \(action) from observation_id \(frame.id) because the resolved point is currently covered by \(topWindow.ownerName) instead of the captured/target app \(frame.sourceAppName ?? targetApplication?.localizedName ?? "unknown").",
                frame: frame,
                topWindow: topWindow,
                targetApplication: targetApplication
            )
        }

        if let sourceWindowID = frame.sourceWindowID,
           sourceWindowID > 0,
           let topWindow,
           topWindow.windowID != sourceWindowID,
           topWindow.processIdentifier == frame.sourceProcessIdentifier {
            throw codexBridgeLiveVisualActionError(
                reason: "window_changed",
                message: "Refusing \(action) from observation_id \(frame.id) because the app is correct but a different window is now under the resolved point.",
                frame: frame,
                topWindow: topWindow,
                targetApplication: targetApplication
            )
        }

        if let expectedPID, topWindow == nil {
            let frontmost = NSWorkspace.shared.frontmostApplication
            if frontmost?.processIdentifier != expectedPID {
                throw codexBridgeLiveVisualActionError(
                    reason: "target_not_frontmost",
                    message: "Refusing \(action) from observation_id \(frame.id) because no visible target window was found at the resolved point and the target app is not frontmost.",
                    frame: frame,
                    topWindow: nil,
                    targetApplication: targetApplication
                )
            }
        }

        return [
            "ok": true,
            "reason": "matched_live_window",
            "observation_id": frame.id,
            "age_ms": Int(ageSeconds * 1000),
            "max_age_seconds": maxAgeSeconds,
            "resolved_global_point": codexDictionary(for: globalPoint),
            "expected": codexBridgeObservationSourcePayload(frame),
            "top_window": topWindow.map(codexDictionary(for:)) as Any? ?? NSNull(),
            "usage": "The bridge verified that the cached screenshot-coordinate action still maps to the expected live app/window before execution."
        ]
    }

    private func codexBridgeTopVisibleWindow(containing point: CGPoint) -> CodexBridgeWindowSnapshot? {
        codexBridgeVisibleWindows().first { window in
            window.bounds.insetBy(dx: -2, dy: -2).contains(point)
        }
    }

    private func codexBridgeLiveVisualActionError(
        reason: String,
        message: String,
        frame: CodexBridgeObservationFrame,
        topWindow: CodexBridgeWindowSnapshot?,
        targetApplication: NSRunningApplication?
    ) -> NSError {
        NSError(domain: "CodexBridgeAct", code: 17, userInfo: [
            NSLocalizedDescriptionKey: message,
            "reason": reason,
            "observation_id": frame.id,
            "expected": codexBridgeObservationSourcePayload(frame),
            "target_app": [
                "name": targetApplication?.localizedName as Any? ?? NSNull(),
                "bundle_identifier": targetApplication?.bundleIdentifier as Any? ?? NSNull(),
                "process_identifier": targetApplication.map { Int($0.processIdentifier) } as Any? ?? NSNull()
            ],
            "top_window": topWindow.map(codexDictionary(for:)) as Any? ?? NSNull(),
            "recommended_next_steps": [
                [
                    "tool": "activate_window",
                    "reason": "Bring the intended app/window back to the foreground before recapturing.",
                    "arguments": [
                        "app": frame.sourceBundleIdentifier ?? frame.sourceAppName ?? targetApplication?.bundleIdentifier ?? "",
                        "title": frame.sourceWindowTitle ?? ""
                    ]
                ],
                [
                    "tool": "window_visual_frame",
                    "reason": "Capture a fresh action-capable frame for the live target window.",
                    "arguments": [
                        "app": frame.sourceBundleIdentifier ?? frame.sourceAppName ?? targetApplication?.bundleIdentifier ?? "",
                        "title": frame.sourceWindowTitle ?? "",
                        "include_image": true,
                        "image_format": "png"
                    ]
                ]
            ]
        ])
    }

    private func codexBridgeObservationSourcePayload(_ frame: CodexBridgeObservationFrame) -> [String: Any] {
        [
            "observation_id": frame.id,
            "source_window_id": frame.sourceWindowID as Any? ?? NSNull(),
            "source_app_name": frame.sourceAppName as Any? ?? NSNull(),
            "source_bundle_identifier": frame.sourceBundleIdentifier as Any? ?? NSNull(),
            "source_process_identifier": frame.sourceProcessIdentifier.map { Int($0) } as Any? ?? NSNull(),
            "source_window_title": frame.sourceWindowTitle as Any? ?? NSNull(),
            "captured_at": ISO8601DateFormatter().string(from: frame.capturedAt)
        ]
    }

    private func pointAtBridgeLocation(_ point: CGPoint) {
        showCursorOverlayIfNeeded()
        detectedElementScreenLocation = point
        detectedElementDisplayFrame = NSScreen.screens.first { $0.frame.contains(point) }?.frame
        detectedElementBubbleText = "Codex"
    }

    private func coerceCGFloat(_ value: Any?) -> CGFloat? {
        if let number = value as? NSNumber { return CGFloat(truncating: number) }
        if let double = value as? Double { return CGFloat(double) }
        if let int = value as? Int { return CGFloat(int) }
        return nil
    }

    private func coerceInt(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let int = value as? Int { return int }
        if let string = value as? String { return Int(string) }
        return nil
    }

    private func codexBridgeCenterProbeRegion(
        imageWidth: CGFloat,
        imageHeight: CGFloat,
        label: String
    ) -> [String: Any] {
        let safeWidth = max(1, imageWidth)
        let safeHeight = max(1, imageHeight)
        let regionWidth = max(1, min(floor(safeWidth / 2), ceil(safeWidth * 0.2), 240))
        let regionHeight = max(1, min(floor(safeHeight / 2), ceil(safeHeight * 0.2), 240))
        let centerX = safeWidth / 2
        let centerY = safeHeight / 2
        return [
            "x": max(0, floor(centerX - regionWidth / 2)),
            "y": max(0, floor(centerY - regionHeight / 2)),
            "width": regionWidth,
            "height": regionHeight,
            "label": label
        ]
    }

    private func codexBridgeCenterExemplarRegion(
        imageWidth: CGFloat,
        imageHeight: CGFloat
    ) -> [String: Any] {
        let region = codexBridgeCenterProbeRegion(
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            label: "center visual exemplar"
        )
        return [
            "x": region["x"] ?? 0,
            "y": region["y"] ?? 0,
            "width": region["width"] ?? 1,
            "height": region["height"] ?? 1
        ]
    }

    private func codexBridgeCenterGeometryBasis(
        imageWidth: CGFloat,
        imageHeight: CGFloat
    ) -> [String: Any] {
        [
            "image_size_pixels": [
                "width": max(1, Int(imageWidth)),
                "height": max(1, Int(imageHeight))
            ],
            "source": "observation",
            "region_policy": "centered 20 percent of the cached observation, capped at 240 pixels per side"
        ]
    }

    private func codexNormalizeVisualText(_ text: String) -> (full: String, words: Set<String>) {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let words = lower
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { !$0.isEmpty }
        return (lower, Set(words))
    }

    private func codexVisualTextMatchScore(
        label: String,
        normalizedQuery: (full: String, words: Set<String>)
    ) -> Int {
        guard !normalizedQuery.full.isEmpty else { return 1 }
        let normalizedLabel = codexNormalizeVisualText(label)
        if normalizedLabel.full == normalizedQuery.full { return 5 }
        if normalizedLabel.full.contains(normalizedQuery.full) { return 4 }
        if normalizedQuery.full.contains(normalizedLabel.full), normalizedLabel.full.count >= 3 { return 3 }
        let shared = normalizedLabel.words.intersection(normalizedQuery.words).filter { $0.count >= 2 }
        if shared.count == normalizedQuery.words.count, !shared.isEmpty { return 2 }
        return shared.isEmpty ? 0 : 1
    }

    private func codexBridgeRGBABytes(for image: CGImage) -> CodexBridgeRGBASampler? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var bytes = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        let created = bytes.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                    data: baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }

        guard created else { return nil }
        return CodexBridgeRGBASampler(width: width, height: height, bytes: bytes)
    }

    private func codexBridgePixelDelta(
        _ baseline: CodexBridgeRGBASampler,
        _ current: CodexBridgeRGBASampler,
        x: Int,
        y: Int
    ) -> CGFloat {
        let clampedX = max(0, min(x, min(baseline.width, current.width) - 1))
        let clampedY = max(0, min(y, min(baseline.height, current.height) - 1))
        let baselineIndex = (clampedY * baseline.width + clampedX) * 4
        let currentIndex = (clampedY * current.width + clampedX) * 4
        guard baselineIndex + 2 < baseline.bytes.count,
              currentIndex + 2 < current.bytes.count else {
            return 0
        }

        let redDelta = abs(Int(baseline.bytes[baselineIndex]) - Int(current.bytes[currentIndex]))
        let greenDelta = abs(Int(baseline.bytes[baselineIndex + 1]) - Int(current.bytes[currentIndex + 1]))
        let blueDelta = abs(Int(baseline.bytes[baselineIndex + 2]) - Int(current.bytes[currentIndex + 2]))
        return CGFloat(redDelta + greenDelta + blueDelta) / 3.0
    }

    private func codexPerceptualHashString(_ value: UInt64?) -> Any {
        guard let value else { return NSNull() }
        return String(format: "%016llx", value)
    }

    private func codexParsePerceptualHash(_ value: String?) -> UInt64? {
        guard let value else { return nil }
        let normalized = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "")
        return UInt64(normalized, radix: 16)
    }

    private func codexRect(from object: [String: Any]) -> CGRect? {
        guard let x = coerceCGFloat(object["x"]),
              let y = coerceCGFloat(object["y"]),
              let width = coerceCGFloat(object["width"]),
              let height = coerceCGFloat(object["height"]) else {
            return nil
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func codexBridgeWriteScreenshot(_ data: Data, prefix: String = "screenshot") throws -> URL {
        let directory = codexBridgeTempDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o700))],
            ofItemAtPath: directory.path
        )
        _ = codexBridgeCleanupTempFiles(olderThan: CodexBridgeObservationStore.retentionSeconds)
        let url = directory.appendingPathComponent("\(prefix)-\(UUID().uuidString).\(codexBridgeImageFileExtension(for: data))")
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o600))],
            ofItemAtPath: url.path
        )
        return url
    }

    private func codexBridgeImageFileExtension(for data: Data) -> String {
        let bytes = [UInt8](data.prefix(8))
        if bytes.count >= 8,
           bytes[0] == 0x89,
           bytes[1] == 0x50,
           bytes[2] == 0x4e,
           bytes[3] == 0x47,
           bytes[4] == 0x0d,
           bytes[5] == 0x0a,
           bytes[6] == 0x1a,
           bytes[7] == 0x0a {
            return "png"
        }
        return "jpg"
    }

    private func codexBridgeRequestedImageFormat(_ arguments: [String: Any]) -> CompanionScreenCaptureImageFormat {
        guard let raw = arguments["image_format"] as? String else { return .jpeg }
        return CompanionScreenCaptureImageFormat(rawValue: raw.lowercased()) ?? .jpeg
    }

    private func codexBridgeImageRepresentation(
        for image: CGImage,
        format: CompanionScreenCaptureImageFormat,
        jpegCompressionQuality: CGFloat = 0.94
    ) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(
            using: format.bitmapFileType,
            properties: format.representationProperties(compressionQuality: jpegCompressionQuality)
        )
    }

    private func codexBridgeCreateTileContactSheet(
        tiles: [[String: Any]],
        rows: Int,
        columns: Int,
        format: CompanionScreenCaptureImageFormat
    ) throws -> [String: Any]? {
        guard !tiles.isEmpty else { return nil }

        let cellWidth: CGFloat = 260
        let cellHeight: CGFloat = 190
        let labelHeight: CGFloat = 30
        let padding: CGFloat = 8
        let sheetWidth = CGFloat(columns) * cellWidth + CGFloat(columns + 1) * padding
        let sheetHeight = CGFloat(rows) * (cellHeight + labelHeight) + CGFloat(rows + 1) * padding
        let image = NSImage(size: NSSize(width: sheetWidth, height: sheetHeight))
        var tileMap: [[String: Any]] = []

        image.lockFocus()
        NSColor.windowBackgroundColor.setFill()
        NSRect(x: 0, y: 0, width: sheetWidth, height: sheetHeight).fill()

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraphStyle
        ]
        let badgeAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 22, weight: .bold),
            .foregroundColor: NSColor.white
        ]

        for tile in tiles {
            guard let row = tile["row"] as? Int,
                  let column = tile["column"] as? Int,
                  let path = tile["path"] as? String,
                  let tileImage = NSImage(contentsOfFile: path) else {
                continue
            }

            let x = padding + CGFloat(column) * (cellWidth + padding)
            let y = sheetHeight - padding - CGFloat(row + 1) * (cellHeight + labelHeight) - CGFloat(row) * padding
            let imageRect = NSRect(x: x, y: y + labelHeight, width: cellWidth, height: cellHeight)
            let labelRect = NSRect(x: x, y: y, width: cellWidth, height: labelHeight)

            NSColor.black.setFill()
            imageRect.fill()
            let drawRect = codexBridgeAspectFitRect(
                imageSize: tileImage.size,
                boundingRect: imageRect.insetBy(dx: 2, dy: 2)
            )
            tileImage.draw(in: drawRect, from: .zero, operation: .copy, fraction: 1.0)
            NSColor.separatorColor.setStroke()
            NSBezierPath(rect: imageRect).stroke()

            let badgeText = "R\(row) C\(column)"
            let badgeSize = NSString(string: badgeText).size(withAttributes: badgeAttributes)
            let badgeRect = NSRect(
                x: imageRect.minX + 8,
                y: imageRect.maxY - badgeSize.height - 10,
                width: badgeSize.width + 16,
                height: badgeSize.height + 6
            )
            NSColor(calibratedWhite: 0.0, alpha: 0.78).setFill()
            NSBezierPath(roundedRect: badgeRect, xRadius: 5, yRadius: 5).fill()
            NSString(string: badgeText).draw(
                at: NSPoint(x: badgeRect.minX + 8, y: badgeRect.minY + 3),
                withAttributes: badgeAttributes
            )

            let observationID = tile["observation_id"] as? String ?? ""
            let shortID = String(observationID.prefix(8))
            let label = "R\(row) C\(column)  \(shortID)"
            NSString(string: label).draw(in: labelRect.insetBy(dx: 4, dy: 4), withAttributes: labelAttributes)
            tileMap.append([
                "row": row,
                "column": column,
                "observation_id": observationID,
                "label": "R\(row) C\(column)",
                "visual_attachment_label": "visual_scene_scan tile r\(row) c\(column)",
                "source_rect_pixels": tile["source_rect_pixels"] ?? NSNull(),
                "image_size_pixels": tile["image_size_pixels"] ?? NSNull()
            ])
        }
        image.unlockFocus()

        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let data = codexBridgeImageRepresentation(for: cgImage, format: format) else {
            return nil
        }

        let url = try codexBridgeWriteScreenshot(data, prefix: "contact-sheet")
        let hash = SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()

        return [
            "path": url.path,
            "sha256": hash,
            "rows": rows,
            "columns": columns,
            "tile_count": tiles.count,
            "tile_map": tileMap,
            "image_size_pixels": [
                "width": Int(sheetWidth),
                "height": Int(sheetHeight)
            ],
            "visual_attachment_label": "visual_scene_scan contact sheet",
            "usage": "Use the large R/C badges and tile_map to pick tile row/column before inspecting detailed tile images. Contact-sheet pixels are not desktop action coordinates."
        ]
    }

    private func codexBridgeAspectFitRect(imageSize: NSSize, boundingRect: NSRect) -> NSRect {
        guard imageSize.width > 0,
              imageSize.height > 0,
              boundingRect.width > 0,
              boundingRect.height > 0 else {
            return boundingRect
        }

        let scale = min(boundingRect.width / imageSize.width, boundingRect.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return NSRect(
            x: boundingRect.midX - width / 2,
            y: boundingRect.midY - height / 2,
            width: width,
            height: height
        )
    }

    private func codexBridgeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ThisThatBridge", isDirectory: true)
    }

    private func codexBridgeComparableCapture(
        matching baselineFrame: CodexBridgeObservationFrame?,
        imageFormat: CompanionScreenCaptureImageFormat
    ) async throws -> CodexBridgeComparableCapture {
        let captures = try await CompanionScreenCaptureUtility.captureAllScreensAsJPEG(imageFormat: imageFormat)
        guard !captures.isEmpty else {
            throw NSError(
                domain: "ThisThat.CodexBridge",
                code: -20,
                userInfo: [NSLocalizedDescriptionKey: "No screen captures returned while waiting for visual change."]
            )
        }

        guard let baselineFrame else {
            let primary = captures[0]
            guard let image = CompanionManager.cgImage(from: primary.imageData) else {
                throw NSError(
                    domain: "ThisThat.CodexBridge",
                    code: -21,
                    userInfo: [NSLocalizedDescriptionKey: "Unable to decode current primary-screen capture."]
                )
            }
            return CodexBridgeComparableCapture(
                imageData: primary.imageData,
                cgImage: image,
                imageWidth: primary.screenshotWidthInPixels,
                imageHeight: primary.screenshotHeightInPixels,
                displayFrame: primary.displayFrame,
                label: primary.label,
                comparisonRegion: "primary_screen",
                capturedAt: primary.captureTimestamp
            )
        }

        let intersectingCaptures = captures.compactMap { capture -> (capture: CompanionScreenCapture, intersection: CGRect)? in
            let intersection = capture.displayFrame.intersection(baselineFrame.displayFrame)
            guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { return nil }
            return (capture, intersection)
        }
        guard let selected = intersectingCaptures.max(by: { lhs, rhs in
            (lhs.intersection.width * lhs.intersection.height) < (rhs.intersection.width * rhs.intersection.height)
        }) else {
            throw NSError(
                domain: "ThisThat.CodexBridge",
                code: -22,
                userInfo: [NSLocalizedDescriptionKey: "The baseline visual observation no longer intersects a captured display."]
            )
        }

        let capture = selected.0
        let region = selected.1
        guard let fullImage = CompanionManager.cgImage(from: capture.imageData) else {
            throw NSError(
                domain: "ThisThat.CodexBridge",
                code: -23,
                userInfo: [NSLocalizedDescriptionKey: "Unable to decode current display capture."]
            )
        }

        let coversFullDisplay = abs(region.minX - capture.displayFrame.minX) < 0.5
            && abs(region.minY - capture.displayFrame.minY) < 0.5
            && abs(region.width - capture.displayFrame.width) < 0.5
            && abs(region.height - capture.displayFrame.height) < 0.5

        if coversFullDisplay {
            return CodexBridgeComparableCapture(
                imageData: capture.imageData,
                cgImage: fullImage,
                imageWidth: capture.screenshotWidthInPixels,
                imageHeight: capture.screenshotHeightInPixels,
                displayFrame: capture.displayFrame,
                label: capture.label,
                comparisonRegion: "baseline_full_display",
                capturedAt: capture.captureTimestamp
            )
        }

        let imageRect = CGRect(
            x: 0,
            y: 0,
            width: capture.screenshotWidthInPixels,
            height: capture.screenshotHeightInPixels
        )
        let cropRect = codexScreenshotPixelRect(
            forGlobalRect: region,
            imageSize: CGSize(
                width: capture.screenshotWidthInPixels,
                height: capture.screenshotHeightInPixels
            ),
            displayFrame: capture.displayFrame
        ).integral.intersection(imageRect)

        guard cropRect.width >= 1,
              cropRect.height >= 1,
              let cropped = fullImage.cropping(to: cropRect),
              let imageData = codexBridgeImageRepresentation(for: cropped, format: imageFormat) else {
            throw NSError(
                domain: "ThisThat.CodexBridge",
                code: -24,
                userInfo: [NSLocalizedDescriptionKey: "Unable to crop the current capture to the baseline visual region."]
            )
        }

        return CodexBridgeComparableCapture(
            imageData: imageData,
            cgImage: cropped,
            imageWidth: cropped.width,
            imageHeight: cropped.height,
            displayFrame: region,
            label: "current baseline visual region",
            comparisonRegion: "baseline_display_frame",
            capturedAt: capture.captureTimestamp
        )
    }

    private func codexBridgeObservationPayload(
        comparableCapture capture: CodexBridgeComparableCapture,
        prefix: String,
        includeAnnotations: Bool,
        imageFormat: CompanionScreenCaptureImageFormat = .jpeg
    ) async -> [String: Any] {
        do {
            let imageData = codexBridgeImageRepresentation(for: capture.cgImage, format: imageFormat)
                ?? capture.imageData
            let hash = SHA256.hash(data: imageData)
                .map { String(format: "%02x", $0) }
                .joined()
            let perceptualHash = ScreenshotPerceptualHash.perceptualHash(forCGImage: capture.cgImage)
            let imageURL = try codexBridgeWriteScreenshot(imageData, prefix: prefix)
            let observationFrame = CodexBridgeObservationStore.shared.record(
                screenshotHash: hash,
                perceptualHash: perceptualHash,
                screenshotPath: imageURL.path,
                imageWidth: capture.imageWidth,
                imageHeight: capture.imageHeight,
                displayFrame: capture.displayFrame,
                capturedAt: capture.capturedAt
            )

            let screenshot: [String: Any] = [
                "observation_id": observationFrame.id,
                "path": imageURL.path,
                "sha256": hash,
                "perceptual_hash": codexPerceptualHashString(perceptualHash),
                "label": capture.label,
                "comparison_region": capture.comparisonRegion,
                "display_frame": codexDictionary(for: capture.displayFrame),
                "coordinate_transform": codexBridgeCoordinateTransform(
                    observationID: observationFrame.id,
                    imageWidth: CGFloat(capture.imageWidth),
                    imageHeight: CGFloat(capture.imageHeight),
                    displayFrame: capture.displayFrame
                ),
                "image_size_pixels": [
                    "width": capture.imageWidth,
                    "height": capture.imageHeight
                ],
                "captured_at": ISO8601DateFormatter().string(from: capture.capturedAt)
            ]

            let detected = await NativeElementDetector.shared.detectElements(in: capture.cgImage)
            let detectorCache = NativeElementDetector.shared.getCachedElements()
            LocalPerceptionTargetCache.shared.update(
                elements: detectorCache.elements,
                imageSize: CGSize(width: capture.imageWidth, height: capture.imageHeight),
                displayFrame: capture.displayFrame
            )
            let visualTargets = codexBridgeVisualTargets(
                accessibilityMarks: [],
                detectorElements: detectorCache.elements,
                observationID: observationFrame.id,
                imageSize: CGSize(width: capture.imageWidth, height: capture.imageHeight),
                displayFrame: capture.displayFrame
            )
            CodexBridgeObservationStore.shared.storeVisualTargets(
                visualTargets,
                observationID: observationFrame.id
            )

            var payload: [String: Any] = [
                "ok": true,
                "observation_id": observationFrame.id,
                "screenshot": screenshot,
                "screens": [screenshot],
                "visual_index": [
                    "element_count": detected.count,
                    "cache_age_ms": detectorCache.cacheAgeMs,
                    "image_size": detectorCache.imageSize,
                    "elements": detectorCache.elements
                ],
                "visual_targets": visualTargets,
                "coordinate_contract": [
                    "observation_id": observationFrame.id,
                    "screenshot_origin": "top_left",
                    "screenshot_units": "pixels",
                    "display_frame_origin": "AppKit global bottom_left",
                    "coordinate_transform": codexBridgeCoordinateTransform(
                        observationID: observationFrame.id,
                        imageWidth: CGFloat(capture.imageWidth),
                        imageHeight: CGFloat(capture.imageHeight),
                        displayFrame: capture.displayFrame
                    ),
                    "act_coordinate_options": [
                        "Use this matching post-action visual observation for diff_visual_observations.",
                        "Pass observation_id plus x/y screenshot pixels to act for visual-only follow-up actions.",
                        "The bridge maps pixels into the same global AppKit region as the baseline observation."
                    ]
                ]
            ]

            if includeAnnotations,
               let annotated = codexBridgeAnnotatedScreenshotPayload(
                screenshotPath: imageURL.path,
                observationID: observationFrame.id,
                visualTargets: visualTargets,
                imageSize: CGSize(width: capture.imageWidth, height: capture.imageHeight),
                displayFrame: capture.displayFrame
               ) {
                payload["annotated_screenshot"] = annotated
                payload["annotation_usage"] = "Use target ids printed on the matching post-action image with resolve_target or act."
            }

            return payload
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
    }

    private func codexBridgeCleanupTempFiles(olderThan seconds: TimeInterval) -> [String: Any] {
        let directory = codexBridgeTempDirectory()
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return [
                "directory": directory.path,
                "removed": 0,
                "remaining": 0,
                "bytes_remaining": 0
            ]
        }

        let cutoff = Date().addingTimeInterval(-seconds)
        var removed = 0
        var remaining = 0
        var bytesRemaining: Int64 = 0

        for file in files {
            let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let modifiedAt = values?.contentModificationDate ?? .distantPast
            if modifiedAt < cutoff {
                do {
                    try fileManager.removeItem(at: file)
                    removed += 1
                } catch {
                    remaining += 1
                    bytesRemaining += Int64(values?.fileSize ?? 0)
                }
            } else {
                remaining += 1
                bytesRemaining += Int64(values?.fileSize ?? 0)
            }
        }

        return [
            "directory": directory.path,
            "removed": removed,
            "remaining": remaining,
            "bytes_remaining": bytesRemaining
        ]
    }

    private func codexBridgeScreenshotPayload(
        capture: CompanionScreenCapture,
        observationID: String,
        hash: String,
        perceptualHash: UInt64?,
        path: String
    ) -> [String: Any] {
        let dateFormatter = ISO8601DateFormatter()
        let capturedAt = capture.captureTimestamp
        let age = Date().timeIntervalSince(capturedAt)
        let remainingRetention = max(0, CodexBridgeObservationStore.retentionSeconds - age)
        let expiresAt = capturedAt.addingTimeInterval(CodexBridgeObservationStore.retentionSeconds)
        let screenshotFileExists = FileManager.default.fileExists(atPath: path)
        let cacheStatus = screenshotFileExists ? "ready" : "screenshot_missing"
        return [
            "observation_id": observationID,
            "path": path,
            "sha256": hash,
            "perceptual_hash": codexPerceptualHashString(perceptualHash),
            "label": capture.label,
            "is_cursor_screen": capture.isCursorScreen,
            "display_frame": codexDictionary(for: capture.displayFrame),
            "display_size_points": [
                "width": capture.displayWidthInPoints,
                "height": capture.displayHeightInPoints
            ],
            "source_display_size_pixels": [
                "width": capture.sourceDisplayWidthInPixels,
                "height": capture.sourceDisplayHeightInPixels
            ],
            "image_size_pixels": [
                "width": capture.screenshotWidthInPixels,
                "height": capture.screenshotHeightInPixels
            ],
            "is_downsampled": capture.isDownsampled,
            "coordinate_transform": codexBridgeCoordinateTransform(
                observationID: observationID,
                imageWidth: CGFloat(capture.screenshotWidthInPixels),
                imageHeight: CGFloat(capture.screenshotHeightInPixels),
                displayFrame: capture.displayFrame
            ),
            "captured_at": dateFormatter.string(from: capturedAt),
            "expires_at": dateFormatter.string(from: expiresAt),
            "remaining_retention_ms": Int(remainingRetention * 1000),
            "screenshot_file_exists": screenshotFileExists,
            "cache_status": cacheStatus,
            "cache_lifecycle": [
                "retention_seconds": Int(CodexBridgeObservationStore.retentionSeconds),
                "captured_at": dateFormatter.string(from: capturedAt),
                "expires_at": dateFormatter.string(from: expiresAt),
                "age_ms": Int(age * 1000),
                "remaining_retention_ms": Int(remainingRetention * 1000),
                "screenshot_file_exists": screenshotFileExists,
                "cache_status": cacheStatus,
                "codex_usage": "Only use this observation_id for screenshot-pixel actions while cache_status is ready and screenshot_file_exists is true. After expiry or cleanup, recapture a fresh visual frame before acting from pixels."
            ]
        ]
    }

    private func codexBridgeAnnotatedScreenshotPayload(
        screenshotPath: String,
        observationID: String,
        visualTargets: [String: Any],
        imageSize: CGSize,
        displayFrame: CGRect
    ) -> [String: Any]? {
        guard let sourceImage = NSImage(contentsOfFile: screenshotPath) else {
            return nil
        }

        let canvasSize = NSSize(width: imageSize.width, height: imageSize.height)
        let annotatedImage = NSImage(size: canvasSize)
        annotatedImage.lockFocus()
        sourceImage.draw(in: NSRect(origin: .zero, size: canvasSize))

        let targets = codexBridgeFlattenedTargets(from: visualTargets).prefix(120)
        for target in targets {
            guard let id = target["id"] as? String,
                  let rect = codexBridgeAnnotationRect(
                    for: target,
                    imageSize: imageSize,
                    displayFrame: displayFrame
                  ) else {
                continue
            }

            let color = (target["source"] as? String) == "accessibility"
                ? NSColor.systemGreen
                : NSColor.systemOrange
            color.withAlphaComponent(0.92).setStroke()
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 3
            path.stroke()

            let label = id as NSString
            let labelAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 18, weight: .bold),
                .foregroundColor: NSColor.white,
                .backgroundColor: color.withAlphaComponent(0.9)
            ]
            let labelOrigin = NSPoint(
                x: max(0, min(rect.minX, canvasSize.width - 90)),
                y: max(0, min(rect.maxY + 4, canvasSize.height - 24))
            )
            label.draw(at: labelOrigin, withAttributes: labelAttributes)
        }

        annotatedImage.unlockFocus()

        guard let tiffData = annotatedImage.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let jpegData = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else {
            return nil
        }

        do {
            let annotatedURL = try codexBridgeWriteScreenshot(jpegData, prefix: "annotated")
            let hash = SHA256.hash(data: jpegData)
                .map { String(format: "%02x", $0) }
                .joined()
            return [
                "observation_id": observationID,
                "path": annotatedURL.path,
                "sha256": hash,
                "image_size_pixels": [
                    "width": Int(imageSize.width),
                    "height": Int(imageSize.height)
                ],
                "target_count": targets.count,
                "target_ids": targets.compactMap { $0["id"] as? String }
            ]
        } catch {
            return nil
        }
    }

    private func codexBridgeVisualTargets(
        accessibilityMarks: [AccessibilityTreeResolver.ElementMark],
        detectorElements: [[String: Any]],
        observationID: String,
        imageSize: CGSize,
        displayFrame: CGRect
    ) -> [String: Any] {
        let imageRect = CGRect(origin: .zero, size: imageSize)
        let axTargets: [[String: Any]] = accessibilityMarks.prefix(200).enumerated().map { index, mark in
            let pixelRect = codexScreenshotPixelRect(
                forGlobalRect: mark.frame,
                imageSize: imageSize,
                displayFrame: displayFrame
            ).intersection(imageRect).integral
            let hasPixelGrounding = !pixelRect.isNull && pixelRect.width > 0 && pixelRect.height > 0
            let centerPixels = hasPixelGrounding
                ? CGPoint(x: pixelRect.midX, y: pixelRect.midY)
                : codexGlobalScreenToScreenshotPixel(
                    mark.center,
                    imageSize: imageSize,
                    displayFrame: displayFrame
                )
            let labelAction: [String: Any] = [
                "tool": "act",
                "arguments": [
                    "action": "click",
                    "label": mark.label
                ]
            ]
            let pixelAction: [String: Any]? = hasPixelGrounding ? [
                "tool": "act",
                "arguments": [
                    "action": "click",
                    "observation_id": observationID,
                    "x": centerPixels.x,
                    "y": centerPixels.y
                ]
            ] : nil
            let cropRect = hasPixelGrounding
                ? codexExpandedCropRect(around: pixelRect, imageSize: imageSize)
                : .null

            var target: [String: Any] = [
                "id": "ax-\(index)",
                "source": "accessibility",
                "role": mark.role,
                "label": mark.label,
                "global_center": ["x": mark.center.x, "y": mark.center.y],
                "global_frame": codexDictionary(for: mark.frame),
                "preferred_action": pixelAction ?? labelAction,
                "label_action": labelAction
            ]
            if hasPixelGrounding {
                target["bbox_pixels"] = codexDictionary(for: pixelRect)
                target["center_pixels"] = ["x": centerPixels.x, "y": centerPixels.y]
                target["crop_action"] = [
                    "tool": "crop_visual_observation",
                    "arguments": [
                        "observation_id": observationID,
                        "x": cropRect.origin.x,
                        "y": cropRect.origin.y,
                        "width": cropRect.width,
                        "height": cropRect.height
                    ]
                ]
                target["grounding"] = "accessibility_frame_mapped_to_screenshot_pixels"
            } else {
                target["grounding"] = "accessibility_global_center_only"
            }
            return target
        }

        let detectorTargets: [[String: Any]] = detectorElements.prefix(300).enumerated().compactMap { index, element in
            guard let rect = codexPixelRect(fromDetectorElement: element) else { return nil }
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let globalCenter = codexScreenshotPixelToGlobalScreen(
                center,
                imageSize: imageSize,
                displayFrame: displayFrame
            )
            let label = (element["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let cropRect = codexExpandedCropRect(around: rect, imageSize: imageSize)

            return [
                "id": "visual-\(index)",
                "source": element["source"] as? String ?? "visual",
                "label": label,
                "confidence": element["conf"] as? Double ?? 0,
                "bbox_pixels": codexDictionary(for: rect),
                "center_pixels": ["x": center.x, "y": center.y],
                "global_center": ["x": globalCenter.x, "y": globalCenter.y],
                "preferred_action": [
                    "tool": "act",
                    "arguments": [
                        "action": "click",
                        "observation_id": observationID,
                        "x": center.x,
                        "y": center.y
                    ]
                ],
                "crop_action": [
                    "tool": "crop_visual_observation",
                    "arguments": [
                        "observation_id": observationID,
                        "x": cropRect.origin.x,
                        "y": cropRect.origin.y,
                        "width": cropRect.width,
                        "height": cropRect.height
                    ]
                ]
            ]
        }

        return [
            "target_count": axTargets.count + detectorTargets.count,
            "accessibility_targets": axTargets,
            "visual_targets": detectorTargets,
            "usage": "Prefer accessibility_targets when the label matches the task. Use visual_targets preferred_action for visual-only surfaces, and crop_action when a dense region needs closer inspection."
        ]
    }

    private func codexBridgeFindVisualTarget(
        id targetID: String,
        observationID: String?
    ) -> [String: Any]? {
        codexBridgeFlattenedVisualTargets(observationID: observationID).first {
            ($0["id"] as? String) == targetID
        }
    }

    private func codexBridgeFindVisualTarget(
        label rawLabel: String,
        observationID: String?
    ) -> [String: Any]? {
        let query = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return nil }
        return codexBridgeFlattenedVisualTargets(observationID: observationID)
            .filter { target in
                let label = (target["label"] as? String ?? "").lowercased()
                return label == query || label.contains(query) || query.contains(label)
            }
            .sorted { first, second in
                let firstConfidence = first["confidence"] as? Double ?? 0
                let secondConfidence = second["confidence"] as? Double ?? 0
                return firstConfidence > secondConfidence
            }
            .first
    }

    private func codexBridgeFlattenedVisualTargets(observationID: String?) -> [[String: Any]] {
        guard let visualTargets = CodexBridgeObservationStore.shared.visualTargets(observationID: observationID) else {
            return []
        }
        let axTargets = visualTargets["accessibility_targets"] as? [[String: Any]] ?? []
        let detectorTargets = visualTargets["visual_targets"] as? [[String: Any]] ?? []
        return axTargets + detectorTargets
    }

    private func codexBridgeFlattenedTargets(from visualTargets: [String: Any]) -> [[String: Any]] {
        let axTargets = visualTargets["accessibility_targets"] as? [[String: Any]] ?? []
        let detectorTargets = visualTargets["visual_targets"] as? [[String: Any]] ?? []
        return axTargets + detectorTargets
    }

    private func codexBridgeAnnotationRect(
        for target: [String: Any],
        imageSize: CGSize,
        displayFrame: CGRect
    ) -> CGRect? {
        if let bbox = target["bbox_pixels"] as? [String: Any],
           let rect = codexRect(from: bbox) {
            return CGRect(
                x: rect.minX,
                y: imageSize.height - rect.maxY,
                width: rect.width,
                height: rect.height
            )
        }

        if let center = target["center_pixels"] as? [String: Any],
           let x = coerceCGFloat(center["x"]),
           let y = coerceCGFloat(center["y"]) {
            let side: CGFloat = 44
            return CGRect(
                x: max(0, x - side / 2),
                y: max(0, imageSize.height - y - side / 2),
                width: side,
                height: side
            )
        }

        if let center = target["global_center"] as? [String: Any],
           let globalX = coerceCGFloat(center["x"]),
           let globalY = coerceCGFloat(center["y"]) {
            let pixelX = ((globalX - displayFrame.minX) / max(displayFrame.width, 1)) * imageSize.width
            let pixelY = ((displayFrame.maxY - globalY) / max(displayFrame.height, 1)) * imageSize.height
            let side: CGFloat = 44
            return CGRect(
                x: max(0, pixelX - side / 2),
                y: max(0, imageSize.height - pixelY - side / 2),
                width: side,
                height: side
            )
        }

        return nil
    }

    private func codexBridgeTargetPixelRect(
        _ target: [String: Any],
        sourceFrame: CodexBridgeObservationFrame
    ) -> CGRect? {
        if let bbox = target["bbox_pixels"] as? [String: Any],
           let rect = codexRect(from: bbox) {
            return rect.integral
        }

        let imageSize = CGSize(width: sourceFrame.imageWidth, height: sourceFrame.imageHeight)
        let side: CGFloat = 96

        if let center = target["center_pixels"] as? [String: Any],
           let x = coerceCGFloat(center["x"]),
           let y = coerceCGFloat(center["y"]) {
            return CGRect(
                x: x - side / 2,
                y: y - side / 2,
                width: side,
                height: side
            ).intersection(CGRect(origin: .zero, size: imageSize)).integral
        }

        if let center = target["global_center"] as? [String: Any],
           let globalX = coerceCGFloat(center["x"]),
           let globalY = coerceCGFloat(center["y"]) {
            let pixelX = ((globalX - sourceFrame.displayFrame.minX) / max(sourceFrame.displayFrame.width, 1)) * sourceFrame.imageWidth
            let pixelY = ((sourceFrame.displayFrame.maxY - globalY) / max(sourceFrame.displayFrame.height, 1)) * sourceFrame.imageHeight
            return CGRect(
                x: pixelX - side / 2,
                y: pixelY - side / 2,
                width: side,
                height: side
            ).intersection(CGRect(origin: .zero, size: imageSize)).integral
        }

        return nil
    }

    private func codexPixelRect(fromDetectorElement element: [String: Any]) -> CGRect? {
        guard let bbox = element["bbox"] as? [Int], bbox.count == 4 else { return nil }
        let minX = CGFloat(min(bbox[0], bbox[2]))
        let minY = CGFloat(min(bbox[1], bbox[3]))
        let maxX = CGFloat(max(bbox[0], bbox[2]))
        let maxY = CGFloat(max(bbox[1], bbox[3]))
        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        guard rect.width > 0, rect.height > 0 else { return nil }
        return rect
    }

    private func codexExpandedCropRect(around rect: CGRect, imageSize: CGSize) -> CGRect {
        let padding = max(24, min(max(rect.width, rect.height), 180))
        let expanded = rect.insetBy(dx: -padding, dy: -padding)
        let imageRect = CGRect(origin: .zero, size: imageSize)
        return expanded.intersection(imageRect).integral
    }

    private func codexBridgeVisualMetrics(for image: CGImage) -> [String: Any] {
        let bitmap = NSBitmapImageRep(cgImage: image)
        let width = max(1, bitmap.pixelsWide)
        let height = max(1, bitmap.pixelsHigh)
        let sampleColumns = min(32, width)
        let sampleRows = min(32, height)
        var luminanceValues: [Double] = []
        luminanceValues.reserveCapacity(sampleColumns * sampleRows)
        var colorfulnessSum = 0.0

        func sampledCoordinate(index: Int, count: Int, extent: Int) -> Int {
            if count <= 1 { return max(0, extent / 2) }
            return max(0, min(extent - 1, Int(round(Double(index) * Double(extent - 1) / Double(count - 1)))))
        }

        for row in 0..<sampleRows {
            let y = sampledCoordinate(index: row, count: sampleRows, extent: height)
            for column in 0..<sampleColumns {
                let x = sampledCoordinate(index: column, count: sampleColumns, extent: width)
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                    luminanceValues.append(0)
                    continue
                }
                let red = Double(color.redComponent)
                let green = Double(color.greenComponent)
                let blue = Double(color.blueComponent)
                let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
                luminanceValues.append(luminance)
                colorfulnessSum += max(red, green, blue) - min(red, green, blue)
            }
        }

        let sampleCount = max(1, luminanceValues.count)
        let mean = luminanceValues.reduce(0, +) / Double(sampleCount)
        let variance = luminanceValues.reduce(0) { partial, value in
            let delta = value - mean
            return partial + delta * delta
        } / Double(sampleCount)
        var edgeSum = 0.0
        var edgeSamples = 0
        if sampleColumns > 1 || sampleRows > 1 {
            for row in 0..<sampleRows {
                for column in 0..<sampleColumns {
                    let index = row * sampleColumns + column
                    if column + 1 < sampleColumns {
                        edgeSum += abs(luminanceValues[index] - luminanceValues[index + 1])
                        edgeSamples += 1
                    }
                    if row + 1 < sampleRows {
                        edgeSum += abs(luminanceValues[index] - luminanceValues[index + sampleColumns])
                        edgeSamples += 1
                    }
                }
            }
        }
        let contrast = sqrt(variance)
        let edgeDensity = edgeSamples > 0 ? edgeSum / Double(edgeSamples) : 0
        let colorfulness = colorfulnessSum / Double(sampleCount)
        let saliency = min(1.0, contrast * 1.25 + edgeDensity * 1.75 + colorfulness * 0.35)

        return [
            "sample_grid": [
                "columns": sampleColumns,
                "rows": sampleRows
            ],
            "mean_luminance": mean,
            "contrast": contrast,
            "edge_density": edgeDensity,
            "colorfulness": colorfulness,
            "saliency_score": saliency,
            "usage": "Use saliency_score to prioritize visually dense tiles when OCR and target search are weak, such as games, CAD, photos, drawings, and video frames."
        ]
    }

    private func codexBridgeAverageColor(in rect: CGRect, bitmap: NSBitmapImageRep) -> [String: Any] {
        let imageWidth = max(1, bitmap.pixelsWide)
        let imageHeight = max(1, bitmap.pixelsHigh)
        let sampleRect = rect
            .intersection(CGRect(x: 0, y: 0, width: CGFloat(imageWidth), height: CGFloat(imageHeight)))
            .integral
        guard sampleRect.width >= 1, sampleRect.height >= 1 else {
            return [
                "red": 0,
                "green": 0,
                "blue": 0,
                "alpha": 0,
                "hex": "#000000",
                "luminance": 0,
                "sample_count": 0
            ]
        }

        let maxSamples = 256
        let columns = max(1, min(Int(sampleRect.width), 16))
        let rows = max(1, min(Int(ceil(Double(maxSamples) / Double(columns))), min(Int(sampleRect.height), 16)))
        var red = 0.0
        var green = 0.0
        var blue = 0.0
        var alpha = 0.0
        var count = 0

        func sampledCoordinate(index: Int, count: Int, minValue: CGFloat, extent: CGFloat, upperBound: Int) -> Int {
            if count <= 1 {
                return max(0, min(upperBound - 1, Int(round(minValue + extent / 2))))
            }
            let offset = Double(index) * Double(max(0, extent - 1)) / Double(count - 1)
            return max(0, min(upperBound - 1, Int(round(Double(minValue) + offset))))
        }

        for row in 0..<rows {
            let y = sampledCoordinate(index: row, count: rows, minValue: sampleRect.minY, extent: sampleRect.height, upperBound: imageHeight)
            for column in 0..<columns {
                let x = sampledCoordinate(index: column, count: columns, minValue: sampleRect.minX, extent: sampleRect.width, upperBound: imageWidth)
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                red += Double(color.redComponent)
                green += Double(color.greenComponent)
                blue += Double(color.blueComponent)
                alpha += Double(color.alphaComponent)
                count += 1
            }
        }

        guard count > 0 else {
            return [
                "red": 0,
                "green": 0,
                "blue": 0,
                "alpha": 0,
                "hex": "#000000",
                "luminance": 0,
                "sample_count": 0
            ]
        }

        let sampleCount = Double(count)
        let meanRed = red / sampleCount
        let meanGreen = green / sampleCount
        let meanBlue = blue / sampleCount
        let meanAlpha = alpha / sampleCount
        let redByte = max(0, min(255, Int(round(meanRed * 255))))
        let greenByte = max(0, min(255, Int(round(meanGreen * 255))))
        let blueByte = max(0, min(255, Int(round(meanBlue * 255))))
        return [
            "red": meanRed,
            "green": meanGreen,
            "blue": meanBlue,
            "alpha": meanAlpha,
            "red_255": redByte,
            "green_255": greenByte,
            "blue_255": blueByte,
            "hex": String(format: "#%02X%02X%02X", redByte, greenByte, blueByte),
            "luminance": 0.2126 * meanRed + 0.7152 * meanGreen + 0.0722 * meanBlue,
            "sample_count": count
        ]
    }

    private func codexBridgeColorDistribution(in rect: CGRect, bitmap: NSBitmapImageRep) -> [String: Any] {
        let imageWidth = max(1, bitmap.pixelsWide)
        let imageHeight = max(1, bitmap.pixelsHigh)
        let sampleRect = rect
            .intersection(CGRect(x: 0, y: 0, width: CGFloat(imageWidth), height: CGFloat(imageHeight)))
            .integral
        guard sampleRect.width >= 1, sampleRect.height >= 1 else {
            return [
                "sample_count": 0,
                "top_colors": [],
                "luminance_min": 0,
                "luminance_max": 0,
                "luminance_range": 0,
                "usage": "No pixels were available for color distribution."
            ]
        }

        let maxSamples = 1024
        let columns = max(1, min(Int(sampleRect.width), 32))
        let rows = max(1, min(Int(ceil(Double(maxSamples) / Double(columns))), min(Int(sampleRect.height), 32)))
        var buckets: [String: (count: Int, red: Double, green: Double, blue: Double)] = [:]
        var sampleCount = 0
        var luminanceMin = Double.greatestFiniteMagnitude
        var luminanceMax = 0.0

        func sampledCoordinate(index: Int, count: Int, minValue: CGFloat, extent: CGFloat, upperBound: Int) -> Int {
            if count <= 1 {
                return max(0, min(upperBound - 1, Int(round(minValue + extent / 2))))
            }
            let offset = Double(index) * Double(max(0, extent - 1)) / Double(count - 1)
            return max(0, min(upperBound - 1, Int(round(Double(minValue) + offset))))
        }

        func quantizedBucket(red: Double, green: Double, blue: Double) -> String {
            let redBucket = max(0, min(7, Int(floor(red * 8))))
            let greenBucket = max(0, min(7, Int(floor(green * 8))))
            let blueBucket = max(0, min(7, Int(floor(blue * 8))))
            return "\(redBucket)-\(greenBucket)-\(blueBucket)"
        }

        for row in 0..<rows {
            let y = sampledCoordinate(index: row, count: rows, minValue: sampleRect.minY, extent: sampleRect.height, upperBound: imageHeight)
            for column in 0..<columns {
                let x = sampledCoordinate(index: column, count: columns, minValue: sampleRect.minX, extent: sampleRect.width, upperBound: imageWidth)
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let red = Double(color.redComponent)
                let green = Double(color.greenComponent)
                let blue = Double(color.blueComponent)
                let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
                luminanceMin = min(luminanceMin, luminance)
                luminanceMax = max(luminanceMax, luminance)
                sampleCount += 1

                let bucketKey = quantizedBucket(red: red, green: green, blue: blue)
                let existing = buckets[bucketKey] ?? (count: 0, red: 0, green: 0, blue: 0)
                buckets[bucketKey] = (
                    count: existing.count + 1,
                    red: existing.red + red,
                    green: existing.green + green,
                    blue: existing.blue + blue
                )
            }
        }

        guard sampleCount > 0 else {
            return [
                "sample_count": 0,
                "top_colors": [],
                "luminance_min": 0,
                "luminance_max": 0,
                "luminance_range": 0,
                "usage": "No readable pixels were available for color distribution."
            ]
        }

        let topColors = buckets.values
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                let lhsCount = Double(max(lhs.count, 1))
                let rhsCount = Double(max(rhs.count, 1))
                let lhsRed = lhs.red / lhsCount
                let lhsGreen = lhs.green / lhsCount
                let lhsBlue = lhs.blue / lhsCount
                let rhsRed = rhs.red / rhsCount
                let rhsGreen = rhs.green / rhsCount
                let rhsBlue = rhs.blue / rhsCount
                let lhsColorfulness = max(lhsRed, max(lhsGreen, lhsBlue)) - min(lhsRed, min(lhsGreen, lhsBlue))
                let rhsColorfulness = max(rhsRed, max(rhsGreen, rhsBlue)) - min(rhsRed, min(rhsGreen, rhsBlue))
                return lhsColorfulness > rhsColorfulness
            }
            .prefix(6)
            .map { bucket -> [String: Any] in
                let count = max(bucket.count, 1)
                let red = bucket.red / Double(count)
                let green = bucket.green / Double(count)
                let blue = bucket.blue / Double(count)
                let redByte = max(0, min(255, Int(round(red * 255))))
                let greenByte = max(0, min(255, Int(round(green * 255))))
                let blueByte = max(0, min(255, Int(round(blue * 255))))
                return [
                    "hex": String(format: "#%02X%02X%02X", redByte, greenByte, blueByte),
                    "red": red,
                    "green": green,
                    "blue": blue,
                    "red_255": redByte,
                    "green_255": greenByte,
                    "blue_255": blueByte,
                    "count": bucket.count,
                    "fraction": Double(bucket.count) / Double(sampleCount),
                    "luminance": 0.2126 * red + 0.7152 * green + 0.0722 * blue
                ]
            }

        return [
            "sample_count": sampleCount,
            "bucket_count": buckets.count,
            "quantization": "8x8x8_rgb",
            "top_colors": Array(topColors),
            "luminance_min": luminanceMin,
            "luminance_max": luminanceMax,
            "luminance_range": luminanceMax - luminanceMin,
            "usage": "Use top_colors when mean_color hides multiple objects, teams, selected states, heatmaps, CAD materials, or photo regions."
        ]
    }

    private struct CodexVisualSignature {
        let meanRed: Double
        let meanGreen: Double
        let meanBlue: Double
        let meanLuminance: Double
        let luminanceGrid: [Double]
    }

    private struct CodexSimilarityCandidate {
        let rect: CGRect
        let coarseScore: Double
        let featurePrintScore: Double?
        let finalScore: Double
        let method: String
    }

    private func codexBridgeVisualSignature(in rect: CGRect, bitmap: NSBitmapImageRep) -> CodexVisualSignature {
        let imageWidth = max(1, bitmap.pixelsWide)
        let imageHeight = max(1, bitmap.pixelsHigh)
        let sampleRect = rect
            .intersection(CGRect(x: 0, y: 0, width: CGFloat(imageWidth), height: CGFloat(imageHeight)))
            .integral
        let columns = 4
        let rows = 4
        var red = 0.0
        var green = 0.0
        var blue = 0.0
        var luminance = 0.0
        var count = 0
        var grid: [Double] = []
        grid.reserveCapacity(columns * rows)

        func sampledCoordinate(index: Int, count: Int, minValue: CGFloat, extent: CGFloat, upperBound: Int) -> Int {
            if count <= 1 {
                return max(0, min(upperBound - 1, Int(round(minValue + extent / 2))))
            }
            let offset = Double(index) * Double(max(0, extent - 1)) / Double(count - 1)
            return max(0, min(upperBound - 1, Int(round(Double(minValue) + offset))))
        }

        for row in 0..<rows {
            for column in 0..<columns {
                let x = sampledCoordinate(index: column, count: columns, minValue: sampleRect.minX, extent: sampleRect.width, upperBound: imageWidth)
                let y = sampledCoordinate(index: row, count: rows, minValue: sampleRect.minY, extent: sampleRect.height, upperBound: imageHeight)
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                    grid.append(0)
                    continue
                }
                let sampleRed = Double(color.redComponent)
                let sampleGreen = Double(color.greenComponent)
                let sampleBlue = Double(color.blueComponent)
                let sampleLuminance = 0.2126 * sampleRed + 0.7152 * sampleGreen + 0.0722 * sampleBlue
                red += sampleRed
                green += sampleGreen
                blue += sampleBlue
                luminance += sampleLuminance
                count += 1
                grid.append(sampleLuminance)
            }
        }

        let sampleCount = Double(max(1, count))
        return CodexVisualSignature(
            meanRed: red / sampleCount,
            meanGreen: green / sampleCount,
            meanBlue: blue / sampleCount,
            meanLuminance: luminance / sampleCount,
            luminanceGrid: grid
        )
    }

    private func codexBridgeVisualSignatureSimilarity(_ lhs: CodexVisualSignature, _ rhs: CodexVisualSignature) -> Double {
        let colorDelta = (
            abs(lhs.meanRed - rhs.meanRed)
            + abs(lhs.meanGreen - rhs.meanGreen)
            + abs(lhs.meanBlue - rhs.meanBlue)
        ) / 3.0
        let luminanceDelta = abs(lhs.meanLuminance - rhs.meanLuminance)
        let gridDeltaTotal = zip(lhs.luminanceGrid, rhs.luminanceGrid).reduce(0.0) { partial, pair in
            partial + abs(pair.0 - pair.1)
        }
        let gridDelta = gridDeltaTotal / Double(max(1, min(lhs.luminanceGrid.count, rhs.luminanceGrid.count)))
        let weightedDelta = colorDelta * 0.45 + luminanceDelta * 0.20 + gridDelta * 0.35
        return max(0.0, min(1.0, 1.0 - weightedDelta))
    }

    private func codexSimilarityExplicitRect(from arguments: [String: Any]) -> CGRect? {
        if let exemplarRegion = arguments["exemplar_region"] as? [String: Any],
           let rect = codexRect(from: exemplarRegion) {
            return rect
        }
        guard let x = coerceCGFloat(arguments["x"]),
              let y = coerceCGFloat(arguments["y"]),
              let width = coerceCGFloat(arguments["width"]),
              let height = coerceCGFloat(arguments["height"]) else {
            return nil
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func codexSimilaritySearchRect(from arguments: [String: Any]) -> CGRect? {
        guard let x = coerceCGFloat(arguments["search_x"]),
              let y = coerceCGFloat(arguments["search_y"]),
              let width = coerceCGFloat(arguments["search_width"]),
              let height = coerceCGFloat(arguments["search_height"]) else {
            return nil
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func codexSimilarityTargetRect(from arguments: [String: Any], sourceFrame: CodexBridgeObservationFrame) -> CGRect? {
        let target: [String: Any]?
        if let targetID = arguments["target_id"] as? String {
            target = codexBridgeFindVisualTarget(id: targetID, observationID: sourceFrame.id)
        } else if let label = arguments["label"] as? String {
            target = codexBridgeFindVisualTarget(label: label, observationID: sourceFrame.id)
        } else {
            target = nil
        }
        guard let target else {
            return nil
        }
        let padding = max(0, min(coerceCGFloat(arguments["padding"]) ?? 0, 300))
        guard let targetRect = codexBridgeTargetPixelRect(target, sourceFrame: sourceFrame) else {
            return nil
        }
        return targetRect
            .insetBy(dx: -padding, dy: -padding)
            .intersection(CGRect(x: 0, y: 0, width: CGFloat(sourceFrame.imageWidth), height: CGFloat(sourceFrame.imageHeight)))
            .integral
    }

    private func codexBridgeRefineSimilarityCandidates(
        _ candidates: [CodexSimilarityCandidate],
        exemplarRect: CGRect,
        cgImage: CGImage,
        useFeaturePrint: Bool,
        refineLimit: Int
    ) -> [CodexSimilarityCandidate] {
        let coarseRanked = candidates.sorted { $0.coarseScore > $1.coarseScore }
        guard useFeaturePrint,
              let exemplarImage = cgImage.cropping(to: exemplarRect),
              let exemplarFeaturePrint = codexBridgeFeaturePrint(for: exemplarImage) else {
            return coarseRanked
        }

        let refineStartedAt = Date()
        let refineBudgetSeconds = 3.5
        var refinedSet: [CodexSimilarityCandidate] = []
        refinedSet.reserveCapacity(min(refineLimit, coarseRanked.count))
        for candidate in coarseRanked.prefix(refineLimit) {
            guard Date().timeIntervalSince(refineStartedAt) < refineBudgetSeconds else {
                break
            }
            guard let candidateImage = cgImage.cropping(to: candidate.rect),
                  let candidateFeaturePrint = codexBridgeFeaturePrint(for: candidateImage) else {
                refinedSet.append(candidate)
                continue
            }
            var distance = Float.greatestFiniteMagnitude
            do {
                try candidateFeaturePrint.computeDistance(&distance, to: exemplarFeaturePrint)
            } catch {
                refinedSet.append(candidate)
                continue
            }
            let featureScore = 1.0 / (1.0 + Double(max(0, distance)))
            let finalScore = max(0.0, min(1.0, candidate.coarseScore * 0.30 + featureScore * 0.70))
            refinedSet.append(CodexSimilarityCandidate(
                rect: candidate.rect,
                coarseScore: candidate.coarseScore,
                featurePrintScore: featureScore,
                finalScore: finalScore,
                method: "apple_vision_feature_print_refined"
            ))
        }
        let tail = coarseRanked.dropFirst(refinedSet.count)
        return (Array(refinedSet) + Array(tail)).sorted {
            if $0.finalScore != $1.finalScore { return $0.finalScore > $1.finalScore }
            return $0.coarseScore > $1.coarseScore
        }
    }

    private func codexBridgeFeaturePrint(for image: CGImage) -> VNFeaturePrintObservation? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.usesCPUOnly = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
            return request.results?.first as? VNFeaturePrintObservation
        } catch {
            return nil
        }
    }

    private func codexBridgeSimilarityMatch(
        id: String,
        candidate: CodexSimilarityCandidate,
        frame: CodexBridgeObservationFrame,
        bitmap: NSBitmapImageRep,
        cgImage: CGImage
    ) -> [String: Any] {
        let rect = candidate.rect
        var match: [String: Any] = [
            "id": id,
            "similarity_score": candidate.finalScore,
            "coarse_similarity_score": candidate.coarseScore,
            "feature_print_similarity_score": candidate.featurePrintScore ?? NSNull(),
            "similarity_method": candidate.method,
            "bbox_pixels": codexDictionary(for: rect),
            "center_pixels": ["x": rect.midX, "y": rect.midY],
            "mean_color": codexBridgeAverageColor(in: rect, bitmap: bitmap),
            "color_distribution": codexBridgeColorDistribution(in: rect, bitmap: bitmap),
            "crop_action": [
                "tool": "crop_visual_observation",
                "arguments": [
                    "observation_id": frame.id,
                    "x": rect.minX,
                    "y": rect.minY,
                    "width": rect.width,
                    "height": rect.height,
                    "include_image": true
                ]
            ],
            "dry_run_center_action": [
                "tool": "act",
                "arguments": [
                    "action": "click",
                    "observation_id": frame.id,
                    "x": rect.midX,
                    "y": rect.midY,
                    "dry_run": true
                ]
            ]
        ]
        if let cropped = cgImage.cropping(to: rect) {
            match["visual_metrics"] = codexBridgeVisualMetrics(for: cropped)
        }
        return match
    }

    private func codexBridgeSuppressOverlappingMatches(_ candidates: [[String: Any]], maxResults: Int) -> [[String: Any]] {
        var accepted: [[String: Any]] = []
        let sortedCandidates = candidates.sorted {
            ($0["similarity_score"] as? Double ?? 0) > ($1["similarity_score"] as? Double ?? 0)
        }
        for candidate in sortedCandidates {
            guard let candidateRectPayload = candidate["bbox_pixels"] as? [String: Any],
                  let candidateRect = codexRect(from: candidateRectPayload) else {
                continue
            }
            let overlapsExisting = accepted.contains { existing in
                guard let existingRectPayload = existing["bbox_pixels"] as? [String: Any],
                      let existingRect = codexRect(from: existingRectPayload) else {
                    return false
                }
                let intersection = candidateRect.intersection(existingRect)
                let intersectionArea = max(0, intersection.width) * max(0, intersection.height)
                let smallerArea = max(1, min(candidateRect.width * candidateRect.height, existingRect.width * existingRect.height))
                return intersectionArea / smallerArea > 0.45
            }
            if overlapsExisting { continue }
            var renamed = candidate
            renamed["id"] = "similar-\(accepted.count)"
            accepted.append(renamed)
            if accepted.count >= maxResults { break }
        }
        return accepted
    }

    private func codexScreenshotPixelToGlobalScreen(
        _ pixel: CGPoint,
        imageSize: CGSize,
        displayFrame: CGRect
    ) -> CGPoint {
        let x = displayFrame.minX + (pixel.x / max(imageSize.width, 1)) * displayFrame.width
        let y = displayFrame.maxY - (pixel.y / max(imageSize.height, 1)) * displayFrame.height
        return CGPoint(x: x, y: y)
    }

    private func codexGlobalScreenToScreenshotPixel(
        _ point: CGPoint,
        imageSize: CGSize,
        displayFrame: CGRect
    ) -> CGPoint {
        let x = ((point.x - displayFrame.minX) / max(displayFrame.width, 1)) * imageSize.width
        let y = ((displayFrame.maxY - point.y) / max(displayFrame.height, 1)) * imageSize.height
        return CGPoint(
            x: max(0, min(x, imageSize.width)),
            y: max(0, min(y, imageSize.height))
        )
    }

    private func codexScreenshotPixelRectToGlobalRect(
        _ pixelRect: CGRect,
        imageSize: CGSize,
        displayFrame: CGRect
    ) -> CGRect {
        let topLeft = codexScreenshotPixelToGlobalScreen(
            CGPoint(x: pixelRect.minX, y: pixelRect.minY),
            imageSize: imageSize,
            displayFrame: displayFrame
        )
        let bottomRight = codexScreenshotPixelToGlobalScreen(
            CGPoint(x: pixelRect.maxX, y: pixelRect.maxY),
            imageSize: imageSize,
            displayFrame: displayFrame
        )
        return CGRect(
            x: topLeft.x,
            y: bottomRight.y,
            width: max(1, bottomRight.x - topLeft.x),
            height: max(1, topLeft.y - bottomRight.y)
        )
    }

    private func codexScreenshotPixelRect(
        forGlobalRect globalRect: CGRect,
        imageSize: CGSize,
        displayFrame: CGRect
    ) -> CGRect {
        let minX = ((globalRect.minX - displayFrame.minX) / max(displayFrame.width, 1)) * imageSize.width
        let maxX = ((globalRect.maxX - displayFrame.minX) / max(displayFrame.width, 1)) * imageSize.width
        let minY = ((displayFrame.maxY - globalRect.maxY) / max(displayFrame.height, 1)) * imageSize.height
        let maxY = ((displayFrame.maxY - globalRect.minY) / max(displayFrame.height, 1)) * imageSize.height
        return CGRect(
            x: max(0, min(minX, imageSize.width)),
            y: max(0, min(minY, imageSize.height)),
            width: max(1, min(maxX, imageSize.width) - max(0, min(minX, imageSize.width))),
            height: max(1, min(maxY, imageSize.height) - max(0, min(minY, imageSize.height)))
        )
    }

    private func codexDictionary(for context: FocusHighlightContext) -> [String: Any] {
        let ageMs = max(0, Int(Date().timeIntervalSince(context.createdAt) * 1000))
        let staleAfterMs = 10 * 60 * 1000
        return [
            "id": context.id.uuidString,
            "created_at": ISO8601DateFormatter().string(from: context.createdAt),
            "age_ms": ageMs,
            "stale_after_ms": staleAfterMs,
            "is_stale": ageMs > staleAfterMs,
            "bounding_rect": codexDictionary(for: context.globalAppKitBoundingRect),
            "center": ["x": context.center.x, "y": context.center.y],
            "point_count": context.globalAppKitPoints.count,
            "hovered_window": context.hoveredWindow.map(codexDictionary(for:)) ?? NSNull(),
            "intersected_element": context.intersectedElement.map(codexDictionary(for:)) ?? NSNull(),
            "text_selection": context.textSelection.map(codexDictionary(for:)) ?? NSNull(),
            "source_locator": context.sourceLocator?.codexDictionary() ?? NSNull()
        ]
    }

    private func codexBridgeInteractionState() -> [String: Any] {
        let highlightAgeMs: Int? = lastFocusHighlightContext.map {
            max(0, Int(Date().timeIntervalSince($0.createdAt) * 1000))
        }
        let latestHighlightID: Any = (lastFocusHighlightContext?.id.uuidString as Any?) ?? NSNull()
        let latestHighlightAgeMs: Any = (highlightAgeMs as Any?) ?? NSNull()
        return [
            "codex_shortcut": [
                "shortcut": "control+option",
                "event_tap_active": globalCodexShortcutMonitor.isEventTapRunning,
                "pressed": globalCodexShortcutMonitor.isShortcutCurrentlyPressed,
                "requires_accessibility": true,
                "codex_usage": "Use this to confirm the signed companion is listening for the global Codex command while the user works in another app."
            ],
            "focus_highlight": [
                "shortcut": "control+shift+drag",
                "event_tap_active": globalHighlightShortcutMonitor.isEventTapRunning,
                "painting_active": isFocusHighlightActive || globalHighlightShortcutMonitor.isHighlightShortcutCurrentlyPressed,
                "has_saved_highlight": lastFocusHighlightContext != nil,
                "latest_highlight_id": latestHighlightID,
                "latest_highlight_age_ms": latestHighlightAgeMs,
                "saved_highlight_count": focusHighlightHistory.count,
                "saved_highlight_limit": 50,
                "saved_highlight_order": "newest_first",
                "requires_accessibility": true,
                "codex_usage": "If the user says this area or highlighted part, first check has_saved_highlight and latest_highlight_age_ms, then call get_highlight_context or highlight_visual_frame before acting. If several areas were painted, get_highlight_context returns the last 50 highlights in newest-first order."
            ]
        ]
    }

    private func codexBridgeHighlightRecommendedActions(_ context: FocusHighlightContext) -> [String: Any] {
        var actions: [String: Any] = [
            "visual_frame": [
                "tool": "highlight_visual_frame",
                "arguments": [
                    "instruction": "inspect the user's painted highlight",
                    "include_image": true,
                    "image_format": "png"
                ]
            ],
            "dry_run_click_center": [
                "tool": "act",
                "arguments": [
                    "action": "click",
                    "global_x": context.center.x,
                    "global_y": context.center.y,
                    "dry_run": true
                ]
            ],
            "hover_center": [
                "tool": "act",
                "arguments": [
                    "action": "hover",
                    "global_x": context.center.x,
                    "global_y": context.center.y
                ]
            ]
        ]

        if context.textSelection != nil {
            actions["text_selection_usage"] = "For rewrite/delete/replace tasks, use the existing highlighted text selection; do not click first because that may collapse the selected range."
            actions["replace_highlighted_text"] = [
                "tool": "act",
                "arguments": [
                    "action": "type_text",
                    "target_context": "current_highlight",
                    "text": "<replacement text>"
                ],
                "codex_usage": "Replace <replacement text> with the user's requested text. This arms the saved highlighted text range before typing, so Codex does not need to click and risk collapsing the selection."
            ]
            actions["delete_highlighted_text"] = [
                "tool": "act",
                "arguments": [
                    "action": "press_key",
                    "target_context": "current_highlight",
                    "key": "delete"
                ],
                "codex_usage": "Deletes the saved highlighted text range without clicking first."
            ]
        }

        if let window = context.hoveredWindow,
           let windowID = window.windowID {
            actions["focused_window_visual_frame"] = [
                "tool": "window_visual_frame",
                "arguments": [
                    "window_id": windowID,
                    "include_image": true
                ]
            ]
        }

        return actions
    }

    private func codexDictionary(for window: FocusHighlightWindowContext) -> [String: Any] {
        [
            "window_id": window.windowID ?? -1,
            "app_name": window.appName,
            "bundle_identifier": window.bundleIdentifier ?? "",
            "process_identifier": Int(window.processIdentifier),
            "window_title": window.windowTitle ?? "",
            "frame": codexDictionary(for: window.globalAppKitFrame)
        ]
    }

    private func codexDictionary(for element: FocusHighlightElementContext) -> [String: Any] {
        [
            "role": element.role ?? "",
            "title": element.title ?? "",
            "value": element.value ?? "",
            "description": element.description ?? "",
            "frame": element.globalAppKitFrame.map(codexDictionary(for:)) ?? NSNull()
        ]
    }

    private func codexDictionary(for selection: FocusHighlightTextSelectionContext) -> [String: Any] {
        [
            "selected_text": selection.selectedText,
            "focused_element_role": selection.focusedElementRole ?? "",
            "selected_text_range_location": selection.selectedTextRangeLocation ?? -1,
            "selected_text_range_length": selection.selectedTextRangeLength ?? -1,
            "source": selection.source
        ]
    }

    private func codexDictionary(for rect: CGRect) -> [String: Any] {
        [
            "x": rect.origin.x,
            "y": rect.origin.y,
            "width": rect.width,
            "height": rect.height
        ]
    }

    private func codexDictionary(for point: CGPoint) -> [String: Any] {
        [
            "x": point.x,
            "y": point.y
        ]
    }

    private func codexDictionary(for window: CodexBridgeWindowSnapshot) -> [String: Any] {
        [
            "window_id": window.windowID,
            "owner_name": window.ownerName,
            "bundle_identifier": window.bundleIdentifier as Any? ?? NSNull(),
            "process_identifier": Int(window.processIdentifier),
            "title": window.title,
            "bounds": codexDictionary(for: window.bounds),
            "layer": 0,
            "is_frontmost_owner": window.isFrontmostOwner
        ]
    }
}
