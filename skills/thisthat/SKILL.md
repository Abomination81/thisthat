---
name: thisthat
description: "Use when the user refers to a ThisThat highlight, Control+Shift highlight, painted area, marked region, selected area, or says this/that while a recent ThisThat highlight may exist."
---

# ThisThat

ThisThat is the local macOS highlight and visual-context bridge. Use it to understand what the user painted with Control+Shift and to route the resulting task to the strongest available control surface.

## First Step For Highlight References

When the user says any of the following, call the ThisThat MCP highlight context tool before acting:

- "this", "that", "here", "the highlighted area", "the selected area", "the marked thing"
- "I highlighted", "I selected", "Control+Shift", "ThisThat"
- requests involving a visible region in a non-DOM surface such as a game, Fusion/CAD, canvas, image, photo, video, or toolbar

Do not guess what the user meant from old conversation context. Fetch the latest highlight context first, then inspect the highlight visually if pixels matter.

## Routing

After reading the highlight context:

- If `source_locator` includes an exact `page_url`, `file_path`, `document_path`, `document_url`, or `selected_file_paths`, prefer that source before visual inference. Treat `inferred_urls` and `inferred_file_paths` as hints that should be verified with the stronger downstream tool.
- If the highlight is in Chrome or a web app, prefer the Chrome skill for DOM/page actions, logged-in Gmail, forms, uploads, and browser navigation.
- If the task is in another Mac app and direct app control is needed, prefer Computer Use for UI actions.
- If the target is visual-only, canvas-like, image-heavy, game-like, CAD-like, or ambiguous, use ThisThat visual tools first: `highlight_visual_frame`, `visual_inspection_bundle`, `visual_scene_scan`, `coordinate_grid_frame`, crops, probes, OCR, and visual diff tools.
- ThisThat no longer performs browser or desktop actions. Use it to understand the highlighted/visual target, then use OpenAI Chrome for browser actions or OpenAI Computer Use for native desktop input.

## Practical Workflow

1. Get the latest highlight context.
2. Check freshness, `source_locator`, app/window, bounds, OCR/AX text, and saved highlight history.
3. If the task is text replacement inside the painted selection, use `target_context:"current_highlight"` rather than clicking first.
4. If visual reasoning is needed, request a lossless PNG highlight or window frame.
5. Route browser tasks through Chrome, non-browser app tasks through Computer Use, and visual-only targeting through ThisThat visual tools.
6. Validate stale or coordinate-based actions before execution, then verify with a post-action observation or the stronger downstream tool.

## Important Limits

ThisThat cannot silently inject a Browser-style annotation into the next user message through public MCP alone. MCP tools are request/response. Treat this skill as the reminder layer that makes highlight fetching automatic when the user references a highlighted region.
