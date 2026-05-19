# ThisThat MCP

ThisThat is the visual companion layer for Codex on macOS. It no longer owns broad desktop actions or browser automation. Use it to observe, crop, index, OCR, compare, and ground the screen; use OpenAI Chrome for browser actions and OpenAI Computer Use for native app actions.

ThisThat is based on TipTour's pointer/highlighter work. TipTour explored a Gemini-style AI pointer assistant and required a Gemini API key. ThisThat keeps the local pointing and visual-context layer, removes the Gemini API requirement, and makes Codex/ChatGPT the reasoning layer. This project is independent and is not affiliated with Google, Gemini, DeepMind, OpenAI, or Codex.

## Architecture

```mermaid
flowchart LR
  Codex["Codex"] --> MCP["thisthat MCP stdio server"]
  MCP --> Bridge["token-protected localhost bridge"]
  Bridge --> App["signed ThisThat.app menu-bar companion"]
  App --> Highlight["Control+Shift highlighter"]
  App --> Vision["ScreenCaptureKit + local OCR/detection"]
  Codex --> Chrome["OpenAI Chrome skill"]
  Codex --> ComputerUse["OpenAI Computer Use skill"]
```

The MCP server can launch the signed companion. The companion writes a per-run bridge token to `~/Library/Application Support/ThisThat/CodexBridge/bridge-token`, and MCP requests include that token in `X-ThisThat-Bridge-Token`.

## Visual Model

ThisThat avoids Gemini-style continuous screenshot streaming. Codex receives structured observations and image attachments only when it asks for them.

- `get_highlight_context` returns the latest Control+Shift highlight, history metadata, age, staleness, window/app context, text-selection context, and a `source_locator` when available.
- `source_locator` is best-effort provenance metadata. It can include exact browser page URLs, inferred highlighted asset/link URLs, Finder selected file paths, native document paths/URLs exposed by macOS Accessibility, and confidence/method notes so Codex can distinguish exact sources from visual-only regions.
- `highlight_visual_frame` returns a focused crop around the painted region.
- `observe_desktop`, `visual_grounding_frame`, `annotated_visual_frame`, and `window_visual_frame` provide broader screen/window frames.
- `visual_inspection_bundle` is the first-call tool for difficult visual tasks. It can combine screenshot, target search, OCR, grid, crops, tiles, and visual recommendations in one packet.
- `visual_scene_scan` and `visual_timeline_scan` handle dense or moving visual surfaces such as games, Fusion 360, video, photo editors, and canvas UIs.
- `crop_visual_observation`, `tile_visual_observation`, `target_visual_frame`, `coordinate_grid_frame`, `probe_visual_observation`, and `find_similar_visual_regions` let Codex inspect details without recapturing the whole desktop.
- `wait_for_visual_change` and `diff_visual_observations` verify that a later Chrome or Computer Use action changed the expected pixels.

Precision visual contexts automatically prefer PNG capture when the instruction mentions CAD/Fusion, games, photos, images, canvas tools, video, 3D/modeling, tiny icons, pixel/color work, or similar visual-first work.

## Public Tool Surface

- `launch_companion`
- `bridge_health`
- `bridge_diagnostics`
- `codex_readiness`
- `permission_preflight`
- `observe_desktop`
- `get_highlight_context`
- `highlight_visual_frame`
- `list_windows`
- `visual_grounding_frame`
- `annotated_visual_frame`
- `window_visual_frame`
- `visual_inspection_bundle`
- `visual_scene_scan`
- `visual_timeline_scan`
- `crop_visual_observation`
- `tile_visual_observation`
- `read_visual_text`
- `search_visual_targets`
- `target_visual_frame`
- `coordinate_grid_frame`
- `probe_visual_observation`
- `find_similar_visual_regions`
- `visual_workflow_status`
- `pointer_status`
- `list_visual_observations`
- `wait_for_visual_change`
- `diff_visual_observations`
- `cleanup_observations`
- `open_visual_test_harness`
- `run_torture_test`

The old public tools `act`, `validate_visual_action`, `resolve_target`, `activate_window`, clipboard mutation, and task-scoped approval are removed. The MCP also no longer includes the Gemini Worker, Gemini Live voice loop, or Chromium/CDP coordinate resolver in the product contract.

## Routing Guidance For Codex

Use ThisThat when the user refers to:

- a Control+Shift highlight
- “this”, “that”, “the highlighted area”, or a painted region
- visual-only UI in games, Fusion 360, CAD, image editors, photos, canvas tools, videos, or unlabeled controls
- pixel, color, geometry, crop, OCR, coordinate, visual diff, or screen-change verification

After ThisThat identifies the target, route actions to:

- OpenAI Chrome for browser navigation, clicks, typing, page inspection, uploads, and Gmail/browser work.
- OpenAI Computer Use for native macOS app input, pointer actions, keyboard actions, and visual-coordinate interaction outside Chrome.

## Tests

```bash
node mcp/tool-surface-test.mjs
node mcp/verify-codex-install.mjs
```

Live visual testing should use `open_visual_test_harness` and `run_torture_test` before touching real applications.
