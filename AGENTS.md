# ThisThat - Agent Instructions

## Product Direction

ThisThat is a Codex-native macOS visual companion:

- The signed menu-bar app owns macOS permissions, Control+Shift highlighting, ScreenCaptureKit capture, local OCR/detection, visual caches, diagnostics, and the visual test harness.
- The local MCP daemon speaks stdio to Codex and bridges to the companion over localhost with a per-run token.
- Codex/ChatGPT/OpenAI is the AI planner and vision consumer.
- Browser actions belong to the OpenAI Chrome skill.
- General desktop actions belong to OpenAI Computer Use.

Do not reconnect ThisThat to Gemini, Qwen, external vision/planning models, microphone permission, audio streaming, screenshot streaming, Chromium/CDP browser control, clipboard mutation, task approvals, or native action execution as public MCP behavior.

## Visual Grounding Contract

Prefer layered observation over continuous screenshots:

1. Return compact structured state first: windows, focused app, AX labels, OCR blocks, detector targets, bounds, coordinate transforms, and cached observation ids.
2. Return screenshots only when Codex asks for visual grounding, inspection, crop, tile, timeline sampling, diff, or verification.
3. Attach images to MCP responses with labels and `codex_vision_handoff` metadata so Codex can map each image back to observation ids, source rectangles, rows/columns, and screenshot-pixel coordinates.
4. Use lossless PNG automatically for precision visual contexts: games, Fusion/CAD, photos, canvas tools, tiny icons, pixel/color checks, and visual diffs.
5. Failed or stale visual operations must return recovery guidance instead of encouraging guesses.
6. For games, video, loading states, animations, hover feedback, and CAD/canvas transitions, route through `visual_workflow_status` and bounded temporal sampling through `visual_timeline_scan`.

## Key Files

| File | Purpose |
|------|---------|
| `ThisThat/ThisThatApp.swift` | Menu-bar app entry and app delegate startup. |
| `ThisThat/CompanionManager.swift` | Central app state for permissions, highlighter, local visual grounding, Codex bridge state, and legacy quarantine. |
| `ThisThat/CompanionPanelView.swift` | Menu-bar panel showing permission state, Codex MCP status, toggles, and diagnostics entry points. |
| `ThisThat/LocalCodexBridgeServer.swift` | Token-protected visual bridge used by the MCP daemon. |
| `ThisThat/CodexBridgeIntrospection.swift` | Visual bridge implementation: observations, frames, OCR/search/grid/probe/similarity/diff, readiness, diagnostics, and torture harness routes. |
| `ThisThat/CodexBridgeAuditLog.swift` | Redacted local JSONL diagnostics and recovery summaries. |
| `ThisThat/CodexVisualTestHarness.swift` | Deterministic safe visual harness for proving visual grounding without touching real apps. |
| `ThisThat/CompanionScreenCaptureUtility.swift` | ScreenCaptureKit capture with multi-display and PNG/JPEG support. |
| `ThisThat/AccessibilityTreeResolver.swift` | macOS AX tree walking and label/bounds extraction. |
| `ThisThat/ElementResolver.swift` | Local-first visual/AX resolver retained for internal visual metadata only. |
| `ThisThat/NativeElementDetector.swift` | On-device CoreML/Vision detection and OCR. |
| `ThisThat/LocalPerceptionTargetCache.swift` | Local visual target cache shared by overlay, resolver, and bridge observations. |
| `ThisThat/FocusHighlightContext.swift` | Freeform highlight context model used by MCP highlight tools. |
| `ThisThat/ScreenshotPerceptualHash.swift` | Visual-change hashing and diff support. |
| `mcp/thisthat-mcp.mjs` | Codex-facing MCP daemon, visual tool schemas, image attachments, launch/readiness, and bridge dispatch. |
| `mcp/tool-surface-test.mjs` | Public MCP launch-surface test. |
| `mcp/bridge-route-contract-test.mjs` | MCP-to-Swift visual route contract test. |
| `script/finalize_local_codex_install.sh` | Local setup: build/live-verify, install MCP, verify Codex config. |
| `CODEX_MCP.md` | User-facing MCP architecture and tool documentation. |

## Verification

Use the strongest available gate for the change:

```bash
node --check mcp/thisthat-mcp.mjs
node mcp/tool-surface-test.mjs
node mcp/bridge-route-contract-test.mjs
npm --prefix mcp test
```

Live completion requires full Xcode and a signed app:

```bash
./script/finalize_local_codex_install.sh
```

## Do Not

- Do not expose broad desktop-control tools from ThisThat.
- Do not add a generic `control_computer` tool to this MCP.
- Do not re-add `act`, `validate_visual_action`, `resolve_target`, `activate_window`, clipboard, or task approval tools to the public MCP surface.
- Do not make ThisThat responsible for Gmail/browser workflows when Chrome is available.
- Do not reintroduce Gemini API-key UI, Worker credential routes, microphone permission, audio streaming, or screenshot streaming.
