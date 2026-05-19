//
//  CodexVisualTestHarness.swift
//  ThisThat
//
//  Deterministic visual surface for live MCP validation. This gives Codex a
//  safe target for OCR, visual target search, crops, coordinate grids, and
//  dry-run actions without touching the user's real apps or documents.
//

import AppKit
import SwiftUI

@MainActor
final class CodexVisualTestHarness {
    static let shared = CodexVisualTestHarness()

    private var window: NSWindow?
    private let title = "ThisThat Visual Test Harness"

    func show() -> [String: Any] {
        let window = existingOrNewWindow()
        window.center()
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)

        return [
            "ok": true,
            "window_title": title,
            "window_number": window.windowNumber,
            "frame": codexDictionary(for: window.frame),
            "expected_markers": [
                "CODEX-VISION-ANCHOR",
                "CAD GRID 42",
                "PHOTO PATCH BLUE",
                "GAME TARGET ALPHA",
                "CANVAS CROSSHAIR",
                "TINY ICON B7",
                "FUSION KNOB 13",
                "SLIDER HANDLE 88",
                "SAFE BUTTON"
            ],
            "validation_targets": [
                [
                    "marker": "CODEX-VISION-ANCHOR",
                    "challenge": "large OCR anchor",
                    "primary_tool": "read_visual_text",
                    "expected_capability": "recover deterministic text from the harness window"
                ],
                [
                    "marker": "TINY ICON B7",
                    "challenge": "tiny visual target",
                    "primary_tool": "visual_scene_scan",
                    "expected_capability": "find and zoom a small target that may be missed in a full-frame screenshot"
                ],
                [
                    "marker": "CANVAS CROSSHAIR",
                    "challenge": "canvas coordinate target",
                    "primary_tool": "coordinate_grid_frame",
                    "expected_capability": "map crosshair pixels into action-safe screenshot coordinates"
                ],
                [
                    "marker": "GAME TARGET ALPHA",
                    "challenge": "pixel color and saliency probe",
                    "primary_tool": "probe_visual_observation",
                    "expected_capability": "sample exact color and region metrics from a visual-only target without recapturing the screen"
                ],
                [
                    "marker": "PHOTO PATCH BLUE",
                    "challenge": "repeated non-text visual patch",
                    "primary_tool": "find_similar_visual_regions",
                    "expected_capability": "find repeated visual-only regions from one exemplar patch without text labels or another screenshot"
                ],
                [
                    "marker": "FUSION KNOB 13",
                    "challenge": "CAD knob geometry",
                    "primary_tool": "visual_inspection_bundle",
                    "expected_capability": "inspect nonstandard CAD-style control geometry before hover or drag"
                ],
                [
                    "marker": "SLIDER HANDLE 88",
                    "challenge": "drag endpoint geometry",
                    "primary_tool": "validate_visual_action",
                    "expected_capability": "dry-run drag start and end points before moving a slider handle"
                ],
                [
                    "marker": "SAFE BUTTON",
                    "challenge": "harmless visual mutation",
                    "primary_tool": "act",
                    "expected_capability": "execute one safe click and verify the visual count changes"
                ]
            ],
            "failure_triage": [
                [
                    "step": 1,
                    "tool": "window_visual_frame",
                    "failure_signal": "No harness observation_id, missing MCP image attachment, or wrong window title.",
                    "likely_causes": [
                        "The harness window was not frontmost or visible.",
                        "Screen Recording permission is missing for the signed companion.",
                        "Window selection by title failed."
                    ],
                    "recovery_tools": [
                        [
                            "tool": "open_visual_test_harness",
                            "arguments": ["action": "show"]
                        ],
                        [
                            "tool": "permission_preflight",
                            "arguments": ["permissions": ["screen_recording"], "request_prompts": false]
                        ],
                        [
                            "tool": "list_windows",
                            "arguments": [:] as [String: Any]
                        ]
                    ]
                ],
                [
                    "step": 2,
                    "tool": "read_visual_text",
                    "failure_signal": "CODEX-VISION-ANCHOR is absent or OCR text blocks are empty.",
                    "likely_causes": [
                        "OCR/Vision indexing did not run for the cached observation.",
                        "The wrong observation_id was passed from step 1.",
                        "The screenshot was captured before the harness finished drawing."
                    ],
                    "recovery_tools": [
                        [
                            "tool": "visual_inspection_bundle",
                            "arguments": [
                                "source": "observation",
                                "observation_id": "<window_visual_frame.observation_id>",
                                "query": "CODEX-VISION-ANCHOR",
                                "detail_level": "balanced",
                                "include_images": true
                            ] as [String: Any]
                        ],
                        [
                            "tool": "window_visual_frame",
                            "arguments": ["instruction": "recapture the visual test harness window", "title": title, "include_image": true, "include_annotations": true] as [String: Any]
                        ]
                    ]
                ],
                [
                    "step": 3,
                    "tool": "search_visual_targets",
                    "failure_signal": "SAFE BUTTON is not present in ranked matches or has no preferred_action.",
                    "likely_causes": [
                        "Accessibility or local detector targets were not merged into the cached visual index.",
                        "The query was too narrow for the available labels.",
                        "The harness observation is stale."
                    ],
                    "recovery_tools": [
                        [
                            "tool": "search_visual_targets",
                            "arguments": ["observation_id": "<window_visual_frame.observation_id>", "query": "button", "source": "any", "max_results": 50] as [String: Any]
                        ],
                        [
                            "tool": "read_visual_text",
                            "arguments": ["observation_id": "<window_visual_frame.observation_id>", "query": "SAFE BUTTON", "max_results": 20] as [String: Any]
                        ]
                    ]
                ],
                [
                    "step": 4,
                    "tool": "coordinate_grid_frame",
                    "failure_signal": "Grid image is missing, unlabeled, or uses the wrong observation_id.",
                    "likely_causes": [
                        "Coordinate-grid rendering failed.",
                        "The cached observation expired before grid generation.",
                        "The image handoff lost the observation coordinate mapping."
                    ],
                    "recovery_tools": [
                        [
                            "tool": "list_visual_observations",
                            "arguments": ["limit": 10]
                        ],
                        [
                            "tool": "coordinate_grid_frame",
                            "arguments": ["observation_id": "<window_visual_frame.observation_id>", "rows": 8, "columns": 12, "include_image": true] as [String: Any]
                        ]
                    ]
                ],
                [
                    "step": 5,
                    "tool": "visual_scene_scan",
                    "failure_signal": "Tiny target is not indexed, tile images are missing, or attachment_order does not match tiles.",
                    "likely_causes": [
                        "Tile generation failed or used the wrong source observation.",
                        "Tile OCR/search did not run.",
                        "Codex image handoff labels do not map tiles to row/column coordinates."
                    ],
                    "recovery_tools": [
                        [
                            "tool": "tile_visual_observation",
                            "arguments": ["observation_id": "<window_visual_frame.observation_id>", "rows": 3, "columns": 3, "include_image": true] as [String: Any]
                        ],
                        [
                            "tool": "visual_scene_scan",
                            "arguments": ["source": "observation", "observation_id": "<window_visual_frame.observation_id>", "query": "TINY ICON B7", "rows": 3, "columns": 3, "include_tile_index": true, "max_attached_tile_images": 9] as [String: Any]
                        ]
                    ]
                ],
                [
                    "step": 6,
                    "tool": "validate_visual_action",
                    "failure_signal": "Dry run is invalid, lacks coordinate_debug, or recommends execution after failed validation.",
                    "likely_causes": [
                        "Target coordinates are outside the cached frame.",
                        "The target_id belongs to a stale observation.",
                        "Coordinate transform metadata is missing."
                    ],
                    "recovery_tools": [
                        [
                            "tool": "coordinate_grid_frame",
                            "arguments": ["observation_id": "<window_visual_frame.observation_id>", "rows": 8, "columns": 12, "include_image": true] as [String: Any]
                        ],
                        [
                            "tool": "visual_inspection_bundle",
                            "arguments": ["source": "observation", "observation_id": "<window_visual_frame.observation_id>", "query": "SAFE BUTTON", "detail_level": "balanced", "include_images": true] as [String: Any]
                        ]
                    ]
                ],
                [
                    "step": 7,
                    "tool": "act",
                    "failure_signal": "Safe click fails, mutates the wrong target, or omits post-action observation.",
                    "likely_causes": [
                        "Accessibility permission is missing.",
                        "The action used stale coordinates.",
                        "The request omitted observe_after_visual."
                    ],
                    "recovery_tools": [
                        [
                            "tool": "permission_preflight",
                            "arguments": ["permissions": ["accessibility"], "request_prompts": false]
                        ],
                        [
                            "tool": "validate_visual_action",
                            "arguments": ["action_payload": ["action": "click", "observation_id": "<window_visual_frame.observation_id>", "target_id": "<SAFE BUTTON target id>", "dry_run": true] as [String: Any]]
                        ]
                    ]
                ],
                [
                    "step": 8,
                    "tool": "wait_for_visual_change",
                    "failure_signal": "No visual change detected after the safe click or no current observation is returned.",
                    "likely_causes": [
                        "The click did not hit SAFE BUTTON.",
                        "The baseline observation_id was wrong.",
                        "Visual-change threshold or timeout was too strict."
                    ],
                    "recovery_tools": [
                        [
                            "tool": "diff_visual_observations",
                            "arguments": ["baseline_observation_id": "<window_visual_frame.observation_id>", "current_observation_id": "<act.after_observation.observation_id>", "include_crops": true, "include_image": true] as [String: Any]
                        ],
                        [
                            "tool": "bridge_diagnostics",
                            "arguments": ["limit": 50]
                        ]
                    ]
                ]
            ],
            "debug_recipe": [
                [
                    "step": 1,
                    "tool": "window_visual_frame",
                    "goal": "capture the harness window as the baseline observation",
                    "arguments_template": [
                        "instruction": "capture the visual test harness window",
                        "title": title,
                        "include_image": true,
                        "include_annotations": true
                    ]
                ],
                [
                    "step": 2,
                    "tool": "read_visual_text",
                    "goal": "prove OCR can recover the deterministic anchor",
                    "arguments_template": [
                        "observation_id": "<window_visual_frame.observation_id>",
                        "query": "CODEX-VISION-ANCHOR",
                        "max_results": 20
                    ]
                ],
                [
                    "step": 3,
                    "tool": "search_visual_targets",
                    "goal": "prove cached target search can find the safe mutation target",
                    "arguments_template": [
                        "observation_id": "<window_visual_frame.observation_id>",
                        "query": "SAFE BUTTON",
                        "source": "any",
                        "max_results": 20
                    ]
                ],
                [
                    "step": 4,
                    "tool": "coordinate_grid_frame",
                    "goal": "prove screenshot-pixel coordinates are visible for canvas and slider work",
                    "arguments_template": [
                        "observation_id": "<window_visual_frame.observation_id>",
                        "rows": 8,
                        "columns": 12,
                        "include_image": true
                    ]
                ],
                [
                    "step": 5,
                    "tool": "visual_scene_scan",
                    "goal": "prove dense tile scan can inspect tiny, canvas, CAD, photo, and game-like targets",
                    "arguments_template": [
                        "source": "observation",
                        "observation_id": "<window_visual_frame.observation_id>",
                        "query": "TINY ICON B7",
                        "rows": 3,
                        "columns": 3,
                        "include_primary_image": true,
                        "include_tile_images": true,
                        "include_contact_sheet": true,
                        "include_tile_index": true,
                        "max_attached_tile_images": 9
                    ]
                ],
                [
                    "step": 6,
                    "tool": "validate_visual_action",
                    "goal": "prove visual action coordinates dry-run before mutation",
                    "arguments_template": [
                        "action_payload": [
                            "action": "click",
                            "observation_id": "<window_visual_frame.observation_id>",
                            "label": "SAFE BUTTON",
                            "dry_run": true
                        ],
                        "timeout_ms": 1500,
                        "interval_ms": 150
                    ]
                ],
                [
                    "step": 7,
                    "tool": "act",
                    "goal": "perform one harmless mutation against the safe button",
                    "arguments_template": [
                        "action": "click",
                        "observation_id": "<window_visual_frame.observation_id>",
                        "label": "SAFE BUTTON",
                        "observe_after": true,
                        "observe_after_visual": true,
                        "semantic_intent": "safe harness validation click"
                    ]
                ],
                [
                    "step": 8,
                    "tool": "wait_for_visual_change",
                    "goal": "verify the safe button click changed the harness visual state",
                    "arguments_template": [
                        "observation_id": "<window_visual_frame.observation_id>",
                        "timeout_ms": 2000,
                        "include_observation": true,
                        "include_observation_on_timeout": true
                    ]
                ]
            ],
            "recommended_next_steps": [
                [
                    "tool": "window_visual_frame",
                    "reason": "Capture the deterministic harness window without inspecting user documents."
                ],
                [
                    "tool": "read_visual_text",
                    "reason": "Verify OCR can recover the known harness markers."
                ],
                [
                    "tool": "search_visual_targets",
                    "reason": "Verify visual target ranking can find SAFE BUTTON or GAME TARGET ALPHA."
                ],
                [
                    "tool": "coordinate_grid_frame",
                    "reason": "Verify coordinate grounding on a stable visual frame."
                ],
                [
                    "tool": "probe_visual_observation",
                    "reason": "Verify pixel color, luminance, and region saliency probes on cached visual frames."
                ],
                [
                    "tool": "find_similar_visual_regions",
                    "reason": "Verify repeated non-text visual regions can be found from one exemplar patch."
                ],
                [
                    "tool": "visual_scene_scan",
                    "reason": "Verify dense visual sweep can find tiny, canvas, CAD, photo, and game-like markers."
                ],
                [
                    "tool": "validate_visual_action",
                    "reason": "Dry-run click and drag coordinates before mutating the harness."
                ]
            ]
        ]
    }

    func close() -> [String: Any] {
        window?.close()
        window = nil
        return ["ok": true, "closed": true, "window_title": title]
    }

    func status() -> [String: Any] {
        [
            "ok": true,
            "window_title": title,
            "visible": window?.isVisible == true,
            "window_number": window?.windowNumber ?? -1,
            "frame": window.map { codexDictionary(for: $0.frame) } ?? NSNull()
        ]
    }

    private func existingOrNewWindow() -> NSWindow {
        if let window {
            return window
        }

        let content = CodexVisualTestHarnessView()
        let hostingView = NSHostingView(rootView: content)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.contentView = hostingView
        window.minSize = NSSize(width: 760, height: 520)
        window.isReleasedWhenClosed = false
        window.level = .floating
        self.window = window
        return window
    }

    private func codexDictionary(for rect: CGRect) -> [String: Any] {
        [
            "x": rect.origin.x,
            "y": rect.origin.y,
            "width": rect.width,
            "height": rect.height
        ]
    }
}

private struct CodexVisualTestHarnessView: View {
    @State private var safeClickCount = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: 0) {
                leftPanel
                Divider()
                rightPanel
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .background(Color(red: 0.08, green: 0.09, blue: 0.10))
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("CODEX-VISION-ANCHOR")
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                Text("Deterministic local scene for ThisThat MCP visual validation")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.72))
            }
            Spacer()
            Text("HARNESS READY")
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundColor(.black)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(red: 0.46, green: 0.95, blue: 0.68))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .padding(24)
        .background(Color(red: 0.12, green: 0.14, blue: 0.16))
    }

    private var leftPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("CAD GRID 42")
                .font(.system(size: 18, weight: .bold, design: .monospaced))
                .foregroundColor(.white)

            ZStack {
                GridBackground()
                    .stroke(Color(red: 0.40, green: 0.72, blue: 1.0).opacity(0.55), lineWidth: 1)
                Path { path in
                    path.move(to: CGPoint(x: 46, y: 210))
                    path.addLine(to: CGPoint(x: 240, y: 72))
                    path.addLine(to: CGPoint(x: 346, y: 232))
                    path.closeSubpath()
                }
                .stroke(Color(red: 0.94, green: 0.78, blue: 0.32), lineWidth: 4)
                Circle()
                    .fill(Color(red: 0.96, green: 0.32, blue: 0.28))
                    .frame(width: 32, height: 32)
                    .position(x: 286, y: 116)
                Text("GAME TARGET ALPHA")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(8)
                    .background(Color.black.opacity(0.72))
                    .position(x: 180, y: 35)
                Path { path in
                    path.move(to: CGPoint(x: 302, y: 170))
                    path.addLine(to: CGPoint(x: 350, y: 170))
                    path.move(to: CGPoint(x: 326, y: 146))
                    path.addLine(to: CGPoint(x: 326, y: 194))
                }
                .stroke(Color(red: 0.42, green: 1.0, blue: 0.72), lineWidth: 3)
                Text("CANVAS CROSSHAIR")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(red: 0.42, green: 1.0, blue: 0.72))
                    .position(x: 294, y: 210)
                Text("TINY ICON B7")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundColor(.black)
                    .frame(width: 58, height: 18)
                    .background(Color(red: 0.98, green: 0.92, blue: 0.28))
                    .position(x: 45, y: 34)
            }
            .frame(height: 270)
            .background(Color(red: 0.05, green: 0.07, blue: 0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 12) {
                Button(action: {
                    safeClickCount += 1
                }) {
                    VStack(spacing: 2) {
                        Text("SAFE BUTTON")
                            .font(.system(size: 16, weight: .bold))
                        Text("CLICKS \(safeClickCount)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .foregroundColor(.black)
                    .frame(width: 168, height: 44)
                    .background(
                        safeClickCount.isMultiple(of: 2)
                            ? Color(red: 0.52, green: 0.92, blue: 0.58)
                            : Color(red: 0.40, green: 0.76, blue: 1.0)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("SAFE BUTTON")
                .accessibilityValue("CLICKS \(safeClickCount)")

                Text("DO NOT SEND")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 168, height: 44)
                    .background(Color(red: 0.80, green: 0.18, blue: 0.22))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var rightPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("PHOTO PATCH BLUE")
                .font(.system(size: 18, weight: .bold, design: .monospaced))
                .foregroundColor(.white)

            HStack(spacing: 12) {
                Color(red: 0.10, green: 0.36, blue: 0.94)
                    .frame(width: 92, height: 92)
                Color(red: 0.94, green: 0.80, blue: 0.20)
                    .frame(width: 92, height: 92)
                Color(red: 0.90, green: 0.22, blue: 0.42)
                    .frame(width: 92, height: 92)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                metricRow(label: "OCR", value: "TEXT BLOCKS 7")
                metricRow(label: "VISION", value: "TARGETS 5")
                metricRow(label: "GRID", value: "ROWS 8 COLS 12")
                metricRow(label: "MODE", value: "SAFE DRY RUN")
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("FUSION KNOB 13")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.35), lineWidth: 10)
                        .frame(width: 92, height: 92)
                    Circle()
                        .trim(from: 0.0, to: 0.68)
                        .stroke(Color(red: 0.42, green: 0.78, blue: 1.0), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-115))
                        .frame(width: 92, height: 92)
                    Circle()
                        .fill(Color(red: 0.92, green: 0.34, blue: 0.30))
                        .frame(width: 12, height: 12)
                        .offset(x: 27, y: -28)
                }
                .frame(width: 116, height: 102)

                VStack(alignment: .leading, spacing: 5) {
                    Text("SLIDER HANDLE 88")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.9))
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(0.18))
                            .frame(height: 8)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(red: 0.48, green: 0.96, blue: 0.60))
                            .frame(width: 232, height: 8)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white)
                            .frame(width: 14, height: 34)
                            .offset(x: 226, y: 0)
                    }
                    .frame(width: 286, height: 38)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Spacer()

            Text("Use this window to prove visual grounding before acting on real games, Fusion 360, photos, or canvas-heavy apps.")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white.opacity(0.74))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 360, alignment: .topLeading)
    }

    private func metricRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(.white.opacity(0.68))
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
            Spacer()
        }
        .padding(10)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct GridBackground: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step: CGFloat = 24

        var x = rect.minX
        while x <= rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
            x += step
        }

        var y = rect.minY
        while y <= rect.maxY {
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
            y += step
        }

        return path
    }
}
