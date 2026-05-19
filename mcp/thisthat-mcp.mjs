#!/usr/bin/env node
import { spawn, spawnSync } from "node:child_process";
import { readFile, stat } from "node:fs/promises";
import http from "node:http";
import { isAbsolute, join, resolve } from "node:path";
import process from "node:process";

const BRIDGE_HOST = process.env.THISTHAT_BRIDGE_HOST ?? "127.0.0.1";
const BRIDGE_PORT = Number(process.env.THISTHAT_BRIDGE_PORT ?? "46789");
const BUNDLE_ID = process.env.THISTHAT_BUNDLE_ID ?? "com.milindsoni.thisthat";
const APP_PATH = process.env.THISTHAT_APP_PATH ?? "";
const OPEN_BIN = process.env.THISTHAT_OPEN_BIN ?? "/usr/bin/open";
const START_TIMEOUT_MS = Number(process.env.THISTHAT_START_TIMEOUT_MS ?? "8000");
const BRIDGE_REQUEST_TIMEOUT_MS = Number(process.env.THISTHAT_BRIDGE_REQUEST_TIMEOUT_MS ?? "10000");
const BRIDGE_TOKEN = process.env.THISTHAT_BRIDGE_TOKEN ?? "";
const BRIDGE_TOKEN_FILE = process.env.THISTHAT_BRIDGE_TOKEN_FILE
  ?? join(process.env.HOME ?? "", "Library/Application Support/ThisThat/CodexBridge/bridge-token");
const REPO_ROOT = resolve(new URL("..", import.meta.url).pathname);
const EXPECTED_MCP_PATH = resolve(REPO_ROOT, "mcp/thisthat-mcp.mjs");
const EXPECTED_MCP_CWD = resolve(REPO_ROOT, "mcp");
const CODEX_HOME_DIR = process.env.CODEX_HOME ?? join(process.env.HOME ?? "", ".codex");
const INSTALLED_MCP_PATH = resolve(CODEX_HOME_DIR, "thisthat/mcp/thisthat-mcp.mjs");
const INSTALLED_MCP_CWD = resolve(CODEX_HOME_DIR, "thisthat/mcp");
const ACCEPTED_MCP_PATHS = new Set([EXPECTED_MCP_PATH, INSTALLED_MCP_PATH]);
const ACCEPTED_MCP_CWDS = new Set([EXPECTED_MCP_CWD, INSTALLED_MCP_CWD]);
const THISTHAT_CONFIG_SECTION_NAMES = ["thisthat"];
const PRIMARY_THISTHAT_CONFIG_SECTION = "thisthat";
const DEFAULT_DERIVED_DATA_APP_PATH = join(REPO_ROOT, "build/DerivedData/Build/Products/Debug/ThisThat.app");
const EXPECTED_XCODE_DEVELOPER_DIR = "/Applications/Xcode.app/Contents/Developer";
const LOSSLESS_VISUAL_KEYWORDS = [
  "cad",
  "fusion",
  "fusion 360",
  "game",
  "photo",
  "picture",
  "image",
  "canvas",
  "video",
  "frame",
  "render",
  "3d",
  "model",
  "mesh",
  "texture",
  "sprite",
  "map",
  "diagram",
  "chart",
  "blueprint",
  "toolbar",
  "handle",
  "photoshop",
  "illustrator",
  "figma",
  "blender",
  "maya",
  "sketchup",
  "autocad",
  "solidworks",
  "drawing",
  "pixel",
  "color",
  "tiny",
  "icon",
  "edge",
  "geometry",
  "knob",
  "slider",
  "crosshair",
  "screenshot",
  "visual-only",
  "visual only"
];

const TEMPORAL_VISUAL_KEYWORDS = [
  "animation",
  "animated",
  "animating",
  "motion",
  "moving",
  "move",
  "loading",
  "spinner",
  "progress",
  "transition",
  "redraw",
  "refresh",
  "hover",
  "tooltip",
  "dragging",
  "game",
  "video",
  "frame",
  "timeline",
  "playback",
  "scrub",
  "cad",
  "fusion",
  "canvas"
];

const VISUAL_DOMAIN_PROFILES = [
  {
    domain: "fusion_360",
    priority: 70,
    keywords: ["fusion 360", "fusion", "design workspace", "manufacture workspace", "sketch palette", "browser tree", "timeline", "viewcube", "view cube", "orbit", "constraint", "body", "component", "construction plane"],
    preferred_tools: ["window_visual_frame", "visual_scene_scan", "coordinate_grid_frame", "probe_visual_observation", "find_similar_visual_regions", "wait_for_visual_change", "diff_visual_observations", "computer-use"],
    first_pass: "Use a focused Fusion window or cached viewport, lossless capture, a dense indexed contact-sheet scene scan, coordinate grid, pixel probes, and dry-run validation before manipulating geometry or timeline state.",
    coordinate_strategy: "Treat screenshot pixels as the action contract; inspect the viewport/browser/timeline with scene tiles, then use coordinate_grid_frame for handles, ViewCube controls, timeline nodes, and sketch constraints before drag/click.",
    verification_strategy: "After a Fusion action through Computer Use, request a fresh visual observation, wait_for_visual_change, and diff_visual_observations because geometry selection, constraint highlights, and timeline changes can be subtle.",
    cautions: ["Fusion 360 handles, sketch constraints, timeline markers, and ViewCube controls are sensitive to JPEG artifacts", "do not click from contact-sheet coordinates", "viewport redraws and selection highlights can lag behind the input event", "prefer window_visual_frame over full-desktop capture when palettes or other apps add noise"]
  },
  {
    domain: "cad",
    priority: 50,
    keywords: ["cad", "autocad", "solidworks", "sketchup", "blueprint", "mesh", "model", "3d", "geometry", "viewport", "knob"],
    preferred_tools: ["window_visual_frame", "visual_scene_scan", "coordinate_grid_frame", "probe_visual_observation", "find_similar_visual_regions", "wait_for_visual_change", "computer-use"],
    first_pass: "Use a focused window or cached observation, lossless capture, indexed contact-sheet scene scan, coordinate grid, and dry-run validation before manipulating geometry.",
    coordinate_strategy: "Treat screenshot pixels as the contract; use coordinate_grid_frame for handles/edges, then hand coordinates to Computer Use for drag/click.",
    verification_strategy: "After mutation through Computer Use, request a fresh visual observation, wait_for_visual_change, and diff_visual_observations when the redraw is subtle.",
    cautions: ["small handles and shaded edges are sensitive to JPEG artifacts", "do not click from contact-sheet coordinates", "CAD viewports often redraw after a delay"]
  },
  {
    domain: "game",
    priority: 45,
    keywords: ["game", "sprite", "crosshair", "map", "level", "enemy", "player", "score", "hud"],
    preferred_tools: ["visual_timeline_scan", "visual_scene_scan", "probe_visual_observation", "find_similar_visual_regions", "coordinate_grid_frame", "wait_for_visual_change", "computer-use"],
    first_pass: "Sample bounded keyframes first when motion or hover state may matter, then continue from cached observations instead of streaming screenshots.",
    coordinate_strategy: "Use scene tiles, similarity, and coordinate grids for visual-only pieces; hand the final click or drag to Computer Use from the matching observation.",
    verification_strategy: "Use wait_for_visual_change and pixel probes to confirm HUD, color, sprite, or board-state changes after each visual mutation.",
    cautions: ["animations can invalidate a static screenshot", "do not infer state from stale frames", "game targets may have no AX or OCR labels"]
  },
  {
    domain: "photo",
    priority: 30,
    keywords: ["photo", "picture", "image", "photoshop", "lightroom", "pixel", "color", "texture", "screenshot"],
    preferred_tools: ["visual_scene_scan", "probe_visual_observation", "find_similar_visual_regions", "crop_visual_observation", "coordinate_grid_frame", "wait_for_visual_change", "computer-use"],
    first_pass: "Use lossless capture, crop/scene inspection, exact pixel probes, and visual similarity for objects or regions that have no text label.",
    coordinate_strategy: "Prefer crop-local inspection and exact pixel probes before deciding coordinates on image details.",
    verification_strategy: "Verify edits with region probes, visual diffs, and a lossless post-action observation.",
    cautions: ["mean color can hide multiple objects", "JPEG can change small color decisions", "image editors often use canvas coordinates unrelated to document coordinates"]
  },
  {
    domain: "video",
    priority: 40,
    keywords: ["video", "frame", "timeline", "playback", "scrub", "animation", "animated", "motion"],
    preferred_tools: ["visual_timeline_scan", "diff_visual_observations", "visual_scene_scan", "probe_visual_observation", "coordinate_grid_frame", "wait_for_visual_change", "computer-use"],
    first_pass: "Use bounded timeline sampling to pick the relevant frame before treating the scene as static.",
    coordinate_strategy: "Use a specific cached keyframe observation_id after inspecting the latest relevant frame, then hand the action to Computer Use.",
    verification_strategy: "Compare first/last keyframes or wait for visual change after playback, scrub, or timeline actions.",
    cautions: ["do not use coordinates from an earlier frame after playback moves", "video controls can appear only on hover"]
  },
  {
    domain: "canvas",
    priority: 35,
    keywords: ["canvas", "figma", "illustrator", "drawing", "diagram", "chart", "whiteboard", "toolbar", "slider", "handle", "tiny", "icon"],
    preferred_tools: ["visual_inspection_bundle", "visual_scene_scan", "search_visual_targets", "coordinate_grid_frame", "find_similar_visual_regions", "wait_for_visual_change", "computer-use"],
    first_pass: "Use a bundled visual inspection or indexed scene scan so Codex gets the pixels, OCR, target ids, grid, and tile map together.",
    coordinate_strategy: "Use target ids when present; otherwise use grid/crop coordinates for tiny icons, handles, and canvas affordances before handing action to Computer Use.",
    verification_strategy: "Use a fresh post-action visual observation and visual diff because canvas state often changes without accessible text.",
    cautions: ["toolbar icons may be tiny and unlabeled", "canvas surfaces often have weak AX trees", "hover can reveal the target"]
  }
];

function shellQuote(value) {
  const text = String(value ?? "");
  if (/^[A-Za-z0-9_@%+=:,./-]+$/.test(text)) return text;
  return `'${text.replaceAll("'", "'\\''")}'`;
}

function tomlQuote(value) {
  return `"${String(value ?? "").replaceAll("\\", "\\\\").replaceAll("\"", "\\\"")}"`;
}

function codexConfigPreview({ configPath, appPath, bundleID }) {
  const env = {};
  if (appPath) env.THISTHAT_APP_PATH = appPath;
  if (!appPath && bundleID && bundleID !== BUNDLE_ID) env.THISTHAT_BUNDLE_ID = bundleID;
  const envToml = Object.keys(env).length
    ? `\nenv = { ${Object.entries(env).map(([key, value]) => `${key} = ${tomlQuote(value)}`).join(", ")} }`
    : "";
  const toml = [
    `[mcp_servers.${PRIMARY_THISTHAT_CONFIG_SECTION}]`,
    `command = ${tomlQuote(process.execPath)}`,
    `args = [${tomlQuote(INSTALLED_MCP_PATH)}]`,
    `cwd = ${tomlQuote(INSTALLED_MCP_CWD)}${envToml}`
  ].join("\n");

  return {
    path: configPath,
    section: `mcp_servers.${PRIMARY_THISTHAT_CONFIG_SECTION}`,
    command: process.execPath,
    args: [INSTALLED_MCP_PATH],
    env,
    cwd: INSTALLED_MCP_CWD,
    toml,
    usage: "This is the exact Codex MCP config section the installer writes. Prefer scripts/install-thisthat-mcp.sh --force so the written config is verified automatically."
  };
}

function visualCaptureContextText(args = {}, instruction = args.instruction) {
  const context = [
    instruction,
    args.query,
    args.app,
    args.title,
    args.label,
    args.domain,
    args.context,
    args.source
  ].filter(Boolean).join(" ").toLowerCase();
  return `${context} ${context.replaceAll("_", " ")}`;
}

function shouldUseLosslessVisualCapture(args = {}, instruction = args.instruction) {
  const context = visualCaptureContextText(args, instruction);
  return LOSSLESS_VISUAL_KEYWORDS.some((keyword) => context.includes(keyword));
}

function shouldUseTemporalVisualScan(args = {}, instruction = args.instruction) {
  const context = visualCaptureContextText(args, instruction);
  return TEMPORAL_VISUAL_KEYWORDS.some((keyword) => context.includes(keyword));
}

function resolvedVisualImageFormat(args = {}, instruction = args.instruction) {
  if (args.image_format === "png" || args.image_format === "jpeg") return args.image_format;
  return shouldUseLosslessVisualCapture(args, instruction) ? "png" : undefined;
}

function visualCapturePolicy(args = {}, instruction = args.instruction) {
  const imageFormat = resolvedVisualImageFormat(args, instruction) ?? "jpeg";
  const includeAllScreens = args.include_all_screens === true || args.observe_after_all_screens === true;
  const domainProfile = visualDomainProfile(args, instruction);
  return {
    image_format: imageFormat,
    include_all_screens: includeAllScreens,
    visual_domain: domainProfile.primary_domain,
    caller_requested_image_format: args.image_format ?? null,
    auto_lossless: !args.image_format && imageFormat === "png",
    auto_lossless_keywords: !args.image_format && imageFormat === "png"
      ? LOSSLESS_VISUAL_KEYWORDS.filter((keyword) => visualCaptureContextText(args, instruction).includes(keyword))
      : [],
    codex_usage: imageFormat === "png"
      ? "Lossless PNG capture is being used for precision visual work such as CAD, games, photos, video frames, 3D/modeling, design canvases, tiny toolbar icons, or pixel-level decisions."
      : "JPEG capture is being used for compact general desktop context. Request image_format:\"png\" for precision visual work."
  };
}

function visualDomainProfile(args = {}, instruction = args.instruction) {
  const context = visualCaptureContextText(args, instruction);
  const explicitDomain = typeof args.domain === "string" ? args.domain.toLowerCase().replaceAll("-", "_") : "";
  const explicitProfile = VISUAL_DOMAIN_PROFILES.find((profile) => profile.domain === explicitDomain);
  const matchedProfiles = VISUAL_DOMAIN_PROFILES
    .map((profile) => ({
      ...profile,
      matched_keywords: [
        ...profile.keywords.filter((keyword) => context.includes(keyword)),
        ...(profile.domain === explicitDomain ? [`domain:${profile.domain}`] : [])
      ]
    }))
    .filter((profile) => profile.matched_keywords.length > 0)
    .map((profile) => ({
      ...profile,
      score: profile.matched_keywords.length * 100 + (profile.priority ?? 0) + (profile.domain === explicitDomain ? 10000 : 0)
    }))
    .sort((left, right) => right.score - left.score);
  const primary = matchedProfiles[0] ?? explicitProfile ?? {
    domain: shouldUseLosslessVisualCapture(args, instruction) ? "precision_visual" : "general_desktop",
    matched_keywords: [],
    score: 0,
    preferred_tools: ["search_visual_targets", "read_visual_text", "visual_inspection_bundle", "coordinate_grid_frame", "wait_for_visual_change", "computer-use"],
    first_pass: "Use cached structured targets first, then request a focused visual packet only when the task needs pixels.",
    coordinate_strategy: "Prefer target ids and accessibility coordinates; use screenshot pixels only with an observation_id, then hand the final desktop action to Computer Use.",
    verification_strategy: "Verify mutations with a fresh ThisThat observation or wait_for_visual_change when pixels matter.",
    cautions: ["avoid unnecessary screenshots", "do not mutate from stale visual coordinates"]
  };
  return {
    primary_domain: primary.domain,
    score: primary.score,
    matched_keywords: [...new Set(matchedProfiles.flatMap((profile) => profile.matched_keywords))],
    matched_domains: matchedProfiles.map((profile) => profile.domain),
    explicit_domain_hint: explicitProfile?.domain ?? null,
    preferred_tools: primary.preferred_tools,
    first_pass: primary.first_pass,
    coordinate_strategy: primary.coordinate_strategy,
    verification_strategy: primary.verification_strategy,
    cautions: primary.cautions,
    codex_usage: "Use this profile to choose the visual path before acting; it is a routing hint, not proof that the target is safe to click."
  };
}

function withResolvedVisualImageFormat(args = {}, instruction = args.instruction) {
  const imageFormat = resolvedVisualImageFormat(args, instruction);
  return imageFormat ? { ...args, image_format: imageFormat } : args;
}

const tools = [
  {
    name: "launch_companion",
    description: "Launch the signed ThisThat menu-bar companion app and wait for its local Codex bridge. Defaults to bundle id; pass app_path for a local signed build.",
    inputSchema: {
      type: "object",
      properties: {
        app_path: {
          type: "string",
          description: "Optional absolute path to a signed ThisThat app bundle. Overrides bundle_id and THISTHAT_APP_PATH."
        },
        bundle_id: {
          type: "string",
          description: "Optional app bundle id. Defaults to THISTHAT_BUNDLE_ID or com.milindsoni.thisthat."
        },
        timeout_ms: {
          type: "integer",
          minimum: 1,
          maximum: 30000,
          description: "How long to wait for the companion bridge after launching. Defaults to THISTHAT_START_TIMEOUT_MS."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "bridge_health",
    description: "Check ThisThat companion app permissions and bridge features.",
    inputSchema: {
      type: "object",
      properties: {},
      additionalProperties: false
    }
  },
  {
    name: "bridge_diagnostics",
    description: "Return recent redacted local bridge audit log entries for debugging MCP, visual grounding, permissions, and action failures.",
    inputSchema: {
      type: "object",
      properties: {
        limit: {
          type: "integer",
          minimum: 1,
          maximum: 500,
          description: "Maximum number of recent audit log entries to return. Defaults to 50, max 500."
        },
        include_visual_image: {
          type: "boolean",
          description: "Attach the latest cached visual recovery frame as MCP image content when available. Defaults to false."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "codex_readiness",
    description: "Bridge-independent local doctor for Codex setup: app path, bundle id, Xcode selection, bridge port/token source, and Codex config registration.",
    inputSchema: {
      type: "object",
      properties: {
        app_path: {
          type: "string",
          description: "Optional absolute ThisThat app path to validate instead of THISTHAT_APP_PATH."
        },
        config_path: {
          type: "string",
          description: "Optional Codex config.toml path to inspect. Defaults to CODEX_CONFIG or CODEX_HOME/config.toml."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "permission_preflight",
    description: "Check required macOS permissions and optionally trigger system prompts or open the exact System Settings panes for the signed ThisThat companion.",
    inputSchema: {
      type: "object",
      properties: {
        permissions: {
          type: "array",
          description: "Permission names to check. Defaults to accessibility, screen_recording, and screen_content.",
          items: {
            type: "string",
            enum: ["accessibility", "screen_recording", "screen_content"]
          }
        },
        request_prompts: {
          type: "boolean",
          description: "Ask the companion to trigger native permission prompts where macOS allows it. Defaults to false."
        },
        open_settings: {
          type: "boolean",
          description: "Open the relevant macOS System Settings privacy pane(s). Defaults to false."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "observe_desktop",
    description: "Capture Codex-facing desktop context: AX marks, focus highlight, screenshot metadata, and local visual index. Returns an image when include_image is true.",
    inputSchema: {
      type: "object",
      properties: {
        force_visual: {
          type: "boolean",
          description: "Run screenshot capture and local visual detection. Defaults to true."
        },
        include_image: {
          type: "boolean",
          description: "Attach the captured screenshot as MCP image content. Defaults to true."
        },
        include_all_screens: {
          type: "boolean",
          description: "Attach metadata and images for all displays. Defaults to false; cursor screen remains primary."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Native capture encoding for attached images. Defaults to jpeg; use png for lossless CAD/game/photo/small-icon inspection."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "get_highlight_context",
    description: "Return Ctrl+Shift freeform highlight context, including the latest highlight plus the last 50 saved highlights in newest-first order. Call this first whenever the user says this/that/here, mentions a highlighted/selected/painted/marked area, or asks about a recent ThisThat highlight.",
    inputSchema: {
      type: "object",
      properties: {},
      additionalProperties: false
    }
  },
  {
    name: "highlight_visual_frame",
    description: "Return a focused visual crop around a saved freeform highlight, with local visual targets and a crop-local coordinate contract. Defaults to the latest highlight; pass highlight_id or highlight_index for a specific saved region.",
    inputSchema: {
      type: "object",
      properties: {
        instruction: {
          type: "string",
          description: "What Codex should visually inspect or do inside the highlighted area."
        },
        margin: {
          type: "number",
          description: "Extra AppKit points around the highlight bounding box. Defaults to 48."
        },
        highlight_id: {
          type: "string",
          description: "Specific saved highlight id from get_highlight_context.highlights. Defaults to the latest highlight."
        },
        highlight_index: {
          type: "integer",
          minimum: 0,
          description: "Specific saved highlight index from get_highlight_context.highlights, newest-first. 0 is latest. Defaults to latest."
        },
        include_annotations: {
          type: "boolean",
          description: "Create an annotated copy with target boxes and ids. Defaults to false."
        },
        include_image: {
          type: "boolean",
          description: "Attach the highlight crop as MCP image content. Defaults to true."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Native crop encoding. Defaults to jpeg; use png for lossless highlighted visual detail."
        }
      },
      required: ["instruction"],
      additionalProperties: false
    }
  },
  {
    name: "list_windows",
    description: "Return a read-only inventory of visible desktop windows so Codex can choose the right app/window before heavier visual grounding or actions.",
    inputSchema: {
      type: "object",
      properties: {},
      additionalProperties: false
    }
  },
  {
    name: "visual_grounding_frame",
    description: "Get a fresh screenshot plus local visual index for Codex visual reasoning in games, CAD, images, and canvas apps.",
    inputSchema: {
      type: "object",
      properties: {
        instruction: {
          type: "string",
          description: "What Codex should visually find or reason about in the returned frame."
        },
        include_image: {
          type: "boolean",
          description: "Attach the screenshot as image content. Defaults to true."
        },
        include_all_screens: {
          type: "boolean",
          description: "Attach all display screenshots for multi-monitor visual reasoning. Defaults to false."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Native capture encoding for attached images. Defaults to jpeg; use png for lossless CAD/game/photo/small-icon inspection."
        }
      },
      required: ["instruction"],
      additionalProperties: false
    }
  },
  {
    name: "annotated_visual_frame",
    description: "Get a screenshot copy annotated with target boxes and target ids, plus the original visual_targets map. Use this when pixels matter but Codex needs stable ids for game/CAD/image/canvas targets.",
    inputSchema: {
      type: "object",
      properties: {
        instruction: {
          type: "string",
          description: "What Codex should visually find or reason about in the annotated frame."
        },
        include_image: {
          type: "boolean",
          description: "Attach the annotated screenshot as image content. Defaults to true."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Native capture encoding for the underlying screenshot. Defaults to jpeg; use png when target labels sit over fine visual detail."
        }
      },
      required: ["instruction"],
      additionalProperties: false
    }
  },
  {
    name: "window_visual_frame",
    description: "Capture a specific visible app window as a focused visual frame with its own local visual index and coordinate contract. Use this for games, CAD, image editors, and photo/video work when full-screen context is noisy.",
    inputSchema: {
      type: "object",
      properties: {
        instruction: {
          type: "string",
          description: "What Codex should visually find or reason about in the focused window frame."
        },
        window_id: {
          type: "integer",
          description: "Window id from list_windows. Preferred when available."
        },
        app: {
          type: "string",
          description: "App name or bundle id to select when window_id is unavailable."
        },
        title: {
          type: "string",
          description: "Window title substring to select when window_id is unavailable."
        },
        include_annotations: {
          type: "boolean",
          description: "Create an annotated copy with target boxes and ids. Defaults to false."
        },
        include_image: {
          type: "boolean",
          description: "Attach the window screenshot as MCP image content. Defaults to true."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Native window capture encoding. Defaults to jpeg; use png for lossless CAD/game/photo/small-icon inspection."
        }
      },
      required: ["instruction"],
      additionalProperties: false
    }
  },
  {
    name: "visual_inspection_bundle",
    description: "Build a compact multi-modal vision packet in one call: focused screenshot, annotations, workflow guidance, OCR, target search, coordinate grid, and optional tiles for games, CAD, photos, and canvas apps.",
    inputSchema: {
      type: "object",
      properties: {
        instruction: {
          type: "string",
          description: "What Codex should visually inspect, understand, or prepare to act on. Optional for cached observation/target/crop/pointer sources; a recovery-focused default is used when omitted."
        },
        source: {
          type: "string",
          enum: ["desktop", "window", "highlight", "observation", "target", "crop", "pointer"],
          description: "Where to build the bundle from. Defaults to desktop; use window/highlight to reduce noise, observation to enrich a cached frame, target to zoom into a cached target first, crop to inspect a screenshot rectangle, or pointer to inspect around the current cursor in a cached frame."
        },
        observation_id: {
          type: "string",
          description: "Cached observation id to enrich when source is observation, or source observation id when source is target/crop."
        },
        target_id: {
          type: "string",
          description: "Target id from visual_targets when source is target, such as ax-0 or visual-3."
        },
        label: {
          type: "string",
          description: "Target label to find in cached visual_targets when source is target and target_id is unavailable."
        },
        window_id: {
          type: "integer",
          description: "Window id from list_windows when source is window."
        },
        app: {
          type: "string",
          description: "App name or bundle id when source is window and window_id is unavailable."
        },
        title: {
          type: "string",
          description: "Window title substring when source is window and window_id is unavailable."
        },
        margin: {
          type: "number",
          minimum: 0,
          maximum: 600,
          description: "Extra AppKit points around the painted highlight when source is highlight. Defaults to 48."
        },
        padding: {
          type: "number",
          minimum: 0,
          maximum: 600,
          description: "Extra screenshot pixels around the target when source is target. Defaults to 96, max 600."
        },
        x: {
          type: "number",
          description: "Crop x coordinate in screenshot pixels when source is crop."
        },
        y: {
          type: "number",
          description: "Crop y coordinate in screenshot pixels when source is crop."
        },
        width: {
          type: "number",
          minimum: 1,
          description: "Crop width in screenshot pixels when source is crop, or pointer-centered crop width when source is pointer. Defaults to 240 for pointer."
        },
        height: {
          type: "number",
          minimum: 1,
          description: "Crop height in screenshot pixels when source is crop, or pointer-centered crop height when source is pointer. Defaults to 240 for pointer."
        },
        query: {
          type: "string",
          description: "Optional visible text/object query for OCR and visual target ranking."
        },
        detail_level: {
          type: "string",
          enum: ["fast", "balanced", "deep"],
          description: "How much local visual enrichment to include. fast avoids grid/tiles; balanced includes grid; deep includes grid and tiles. Defaults to balanced."
        },
        include_images: {
          type: "boolean",
          description: "Attach generated image content for the primary frame and selected enrichments. Defaults to true."
        },
        include_all_screens: {
          type: "boolean",
          description: "When source is desktop, include all display screenshots. Defaults to false."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Native encoding for generated bundle images. Defaults to jpeg; use png for lossless CAD/game/photo/small-icon inspection."
        },
        rows: {
          type: "integer",
          minimum: 1,
          maximum: 40,
          description: "Grid/tile rows for balanced/deep detail. Defaults to 8 for grid and 2 for tiles."
        },
        columns: {
          type: "integer",
          minimum: 1,
          maximum: 60,
          description: "Grid/tile columns for balanced/deep detail. Defaults to 12 for grid and 2 for tiles."
        },
        tile_rows: {
          type: "integer",
          minimum: 1,
          maximum: 6,
          description: "Tile rows for deep detail. Defaults to 2 so grid density does not accidentally create too many tile images."
        },
        tile_columns: {
          type: "integer",
          minimum: 1,
          maximum: 6,
          description: "Tile columns for deep detail. Defaults to 2 so grid density does not accidentally create too many tile images."
        },
        max_attached_tile_images: {
          type: "integer",
          minimum: 0,
          maximum: 36,
          description: "Maximum number of deep-mode tile images to attach while preserving metadata for every tile. Defaults to all generated tiles."
        },
        max_results: {
          type: "integer",
          minimum: 1,
          maximum: 100,
          description: "Maximum OCR blocks and visual target matches to return. Defaults to 30, max 100."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "visual_scene_scan",
    description: "Perform an on-demand high-detail visual sweep for games, CAD, photos, and canvas apps: capture once, tile the cached frame, attach tile images, and index each tile with OCR/target search.",
    inputSchema: {
      type: "object",
      properties: {
        instruction: {
          type: "string",
          description: "What Codex should visually understand or locate across the scene. Optional for cached observation/target/crop/pointer sources; a recovery-focused default is used when omitted."
        },
        source: {
          type: "string",
          enum: ["desktop", "window", "highlight", "observation", "target", "crop", "pointer"],
          description: "Where to scan from. Defaults to desktop; use window/highlight/observation/target/crop/pointer to reduce visual noise."
        },
        observation_id: {
          type: "string",
          description: "Cached observation id when source is observation, target, crop, or pointer."
        },
        target_id: {
          type: "string",
          description: "Target id when source is target."
        },
        label: {
          type: "string",
          description: "Target label when source is target and target_id is unavailable."
        },
        window_id: {
          type: "integer",
          description: "Window id from list_windows when source is window."
        },
        app: {
          type: "string",
          description: "App name or bundle id when source is window."
        },
        title: {
          type: "string",
          description: "Window title substring when source is window."
        },
        margin: {
          type: "number",
          minimum: 0,
          maximum: 600,
          description: "Extra AppKit points around the painted highlight when source is highlight. Defaults to 48."
        },
        padding: {
          type: "number",
          minimum: 0,
          maximum: 600,
          description: "Extra screenshot pixels around the target when source is target. Defaults to 96, max 600."
        },
        x: {
          type: "number",
          description: "Crop x coordinate in screenshot pixels when source is crop."
        },
        y: {
          type: "number",
          description: "Crop y coordinate in screenshot pixels when source is crop."
        },
        width: {
          type: "number",
          minimum: 1,
          description: "Crop width in screenshot pixels when source is crop, or pointer crop width when source is pointer."
        },
        height: {
          type: "number",
          minimum: 1,
          description: "Crop height in screenshot pixels when source is crop, or pointer crop height when source is pointer."
        },
        query: {
          type: "string",
          description: "Optional visible text/object query to rank OCR and target matches in every tile."
        },
        rows: {
          type: "integer",
          minimum: 1,
          maximum: 6,
          description: "Tile rows for the scan. Defaults to 3. Use up to 6 for dense visual scenes; combine with max_attached_tile_images to avoid oversized image responses."
        },
        columns: {
          type: "integer",
          minimum: 1,
          maximum: 6,
          description: "Tile columns for the scan. Defaults to 3. Use up to 6 for dense visual scenes; combine with max_attached_tile_images to avoid oversized image responses."
        },
        overlap_pixels: {
          type: "integer",
          minimum: 0,
          maximum: 160,
          description: "Overlap between neighboring tiles. Defaults to 64."
        },
        include_primary_image: {
          type: "boolean",
          description: "Attach the primary scene image. Defaults to true."
        },
        include_tile_images: {
          type: "boolean",
          description: "Attach tile images so Codex can inspect fine details. Defaults to true."
        },
        include_contact_sheet: {
          type: "boolean",
          description: "Attach one labelled overview image containing the generated tiles. Use this for visual-only apps when Codex needs a single map of the scene before inspecting individual tiles. Defaults to false."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Native encoding for primary and tile images. Defaults to jpeg; use png for lossless CAD/game/photo/small-icon inspection."
        },
        max_attached_tile_images: {
          type: "integer",
          minimum: 0,
          maximum: 36,
          description: "Maximum number of tile images to attach while still indexing every tile. Defaults to all generated tiles. Use 0 to return only indexed metadata and the primary image."
        },
        include_tile_index: {
          type: "boolean",
          description: "Run OCR and target search for each tile. Defaults to true."
        },
        max_results_per_tile: {
          type: "integer",
          minimum: 1,
          maximum: 20,
          description: "Maximum OCR blocks and target matches per tile. Defaults to 6."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "visual_timeline_scan",
    description: "Capture a bounded sequence of visual frames for games, video, animations, loading states, hover feedback, or CAD/canvas transitions without continuous screenshot streaming.",
    inputSchema: {
      type: "object",
      properties: {
        instruction: {
          type: "string",
          description: "What Codex should visually track across the sampled frames."
        },
        sample_count: {
          type: "integer",
          minimum: 2,
          maximum: 12,
          description: "Number of frames to sample. Defaults to 3, max 12."
        },
        interval_ms: {
          type: "integer",
          minimum: 100,
          maximum: 5000,
          description: "Delay between frame captures. Defaults to 500ms, max 5000ms."
        },
        include_images: {
          type: "boolean",
          description: "Attach sampled keyframes as MCP image content. Defaults to true."
        },
        max_attached_frames: {
          type: "integer",
          minimum: 0,
          maximum: 12,
          description: "Maximum sampled frame images to attach while preserving metadata for every sample. Defaults to sample_count."
        },
        include_all_screens: {
          type: "boolean",
          description: "Capture all displays for each timeline sample. Defaults to false."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Native frame encoding. Defaults to jpeg; use png for lossless game/CAD/photo/video-frame inspection."
        }
      },
      required: ["instruction"],
      additionalProperties: false
    }
  },
  {
    name: "crop_visual_observation",
    description: "Return an action-capable high-resolution crop from a cached visual observation, with its own observation_id, local visual targets, and coordinate contract for dense CAD, game, image, or canvas regions.",
    inputSchema: {
      type: "object",
      properties: {
        observation_id: {
          type: "string",
          description: "Observation id returned by observe_desktop/visual_grounding_frame. Defaults to the latest cached observation when omitted."
        },
        x: {
          type: "number",
          description: "Crop x coordinate in screenshot pixels, top-left origin."
        },
        y: {
          type: "number",
          description: "Crop y coordinate in screenshot pixels, top-left origin."
        },
        width: {
          type: "number",
          description: "Crop width in screenshot pixels."
        },
        height: {
          type: "number",
          description: "Crop height in screenshot pixels."
        },
        include_image: {
          type: "boolean",
          description: "Attach the cropped image as MCP image content. Defaults to true."
        },
        include_annotations: {
          type: "boolean",
          description: "Create an annotated crop with target boxes and ids. Defaults to false."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Native crop encoding. Defaults to jpeg; use png for lossless crop inspection."
        }
      },
      required: ["x", "y", "width", "height"],
      additionalProperties: false
    }
  },
  {
    name: "tile_visual_observation",
    description: "Split a cached visual observation into overlapping action-capable tiles. Use this for high-detail games, CAD, photos, drawings, and large canvases when a full screenshot is too dense to inspect reliably.",
    inputSchema: {
      type: "object",
      properties: {
        observation_id: {
          type: "string",
          description: "Observation id returned by observe_desktop, visual_grounding_frame, window_visual_frame, highlight_visual_frame, or target_visual_frame."
        },
        rows: {
          type: "integer",
          minimum: 1,
          maximum: 6,
          description: "Number of tile rows. Defaults to 2, max 6."
        },
        columns: {
          type: "integer",
          minimum: 1,
          maximum: 6,
          description: "Number of tile columns. Defaults to 2, max 6."
        },
        overlap_pixels: {
          type: "integer",
          description: "Extra screenshot pixels of overlap around each tile. Defaults to 48, max 300."
        },
        include_image: {
          type: "boolean",
          description: "Attach tile images as MCP image content. Defaults to true."
        },
        include_contact_sheet: {
          type: "boolean",
          description: "Attach one labelled overview image containing the generated tiles. Use this when raw tiling is too dense to inspect as separate images. Defaults to false."
        },
        max_attached_tile_images: {
          type: "integer",
          minimum: 0,
          maximum: 36,
          description: "Maximum number of tile images to attach while still returning metadata for every tile. Defaults to every generated tile. Use with include_contact_sheet for dense visual scenes."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Native tile encoding. Defaults to jpeg; use png for lossless dense visual inspection."
        }
      },
      required: ["observation_id"],
      additionalProperties: false
    }
  },
  {
    name: "read_visual_text",
    description: "Run on-device Apple Vision OCR against a cached visual observation and return structured text blocks with screenshot coordinates, crop actions, and click actions. Use this before asking for more screenshots when text labels matter in games, CAD, photos, PDFs, or image/canvas UIs.",
    inputSchema: {
      type: "object",
      properties: {
        observation_id: {
          type: "string",
          description: "Observation id returned by observe_desktop, visual_grounding_frame, window_visual_frame, highlight_visual_frame, target_visual_frame, or tile_visual_observation."
        },
        query: {
          type: "string",
          description: "Optional text to search for. When omitted, returns OCR text blocks up to max_results."
        },
        minimum_confidence: {
          type: "number",
          minimum: 0,
          maximum: 1,
          description: "Minimum OCR confidence from 0 to 1. Defaults to 0.4."
        },
        max_results: {
          type: "integer",
          minimum: 1,
          maximum: 300,
          description: "Maximum text blocks to return. Defaults to 80, max 300."
        }
      },
      required: ["observation_id"],
      additionalProperties: false
    }
  },
  {
    name: "search_visual_targets",
    description: "Search and rank cached accessibility, OCR, and detector visual targets from a prior observation. Use this to choose an action-ready target in dense games, CAD, image editors, and canvas UIs before zooming or acting.",
    inputSchema: {
      type: "object",
      properties: {
        observation_id: {
          type: "string",
          description: "Observation id returned by observe_desktop, visual_grounding_frame, window_visual_frame, highlight_visual_frame, or target_visual_frame."
        },
        query: {
          type: "string",
          description: "Optional visible label/text/object query. When omitted, returns best ranked targets."
        },
        source: {
          type: "string",
          enum: ["any", "accessibility", "visual", "ocr", "yolo", "detector", "text"],
          description: "Optional target source filter. Defaults to any."
        },
        minimum_score: {
          type: "number",
          minimum: 0,
          maximum: 1,
          description: "Minimum match score to include. Defaults to 0."
        },
        max_results: {
          type: "integer",
          minimum: 1,
          maximum: 100,
          description: "Maximum ranked targets to return. Defaults to 20, max 100."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "target_visual_frame",
    description: "Return a focused crop around a cached visual target id or label, then run local detection on that crop. Use this to zoom into dense CAD, games, image editors, and canvas surfaces without manually calculating crop coordinates.",
    inputSchema: {
      type: "object",
      properties: {
        observation_id: {
          type: "string",
          description: "Source observation id returned by observe_desktop, visual_grounding_frame, window_visual_frame, or highlight_visual_frame."
        },
        target_id: {
          type: "string",
          description: "Target id from visual_targets, such as ax-0 or visual-3."
        },
        label: {
          type: "string",
          description: "Target label to find in cached visual_targets when target_id is unavailable."
        },
        padding: {
          type: "number",
          minimum: 0,
          maximum: 600,
          description: "Extra screenshot pixels around the target. Defaults to 96, max 600."
        },
        include_annotations: {
          type: "boolean",
          description: "Create an annotated target crop with local target boxes and ids. Defaults to false."
        },
        include_image: {
          type: "boolean",
          description: "Attach the target crop as MCP image content. Defaults to true."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Native target-crop encoding. Defaults to jpeg; use png for lossless target inspection."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "coordinate_grid_frame",
    description: "Overlay a labeled pixel coordinate grid on a cached visual observation. Use this when Codex can see the right point in a game, CAD canvas, image, or photo but needs reliable x/y coordinates for act.",
    inputSchema: {
      type: "object",
      properties: {
        observation_id: {
          type: "string",
          description: "Observation id returned by observe_desktop, visual_grounding_frame, window_visual_frame, highlight_visual_frame, target_visual_frame, or tile_visual_observation."
        },
        rows: {
          type: "integer",
          minimum: 1,
          maximum: 40,
          description: "Number of horizontal grid bands. Defaults to 8, max 40."
        },
        columns: {
          type: "integer",
          minimum: 1,
          maximum: 60,
          description: "Number of vertical grid bands. Defaults to 12, max 60."
        },
        label_every: {
          type: "integer",
          minimum: 1,
          maximum: 20,
          description: "Label every N grid lines. Defaults to 2."
        },
        include_image: {
          type: "boolean",
          description: "Attach the coordinate-grid image as MCP image content. Defaults to true."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Encoding for the coordinate-grid overlay. Use png when grid labels sit over fine CAD/game/photo/canvas detail."
        }
      },
      required: ["observation_id"],
      additionalProperties: false
    }
  },
  {
    name: "probe_visual_observation",
    description: "Sample exact pixels and regions from a cached visual observation, returning color, dominant palette, luminance spread, contrast, edge, and saliency metrics. Use this to verify visual state in games, CAD, photos, video frames, canvas controls, and post-action changes without recapturing the screen.",
    inputSchema: {
      type: "object",
      properties: {
        observation_id: {
          type: "string",
          description: "Observation id returned by a visual frame, crop, target frame, highlight frame, or tile."
        },
        points: {
          type: "array",
          description: "Pixel points to sample using screenshot top-left coordinates. Each item may include x, y, id, and label.",
          items: {
            type: "object",
            properties: {
              x: { type: "number" },
              y: { type: "number" },
              id: { type: "string" },
              label: { type: "string" }
            },
            required: ["x", "y"],
            additionalProperties: false
          }
        },
        regions: {
          type: "array",
          description: "Pixel regions to sample using screenshot top-left coordinates. Each item may include x, y, width, height, id, and label.",
          items: {
            type: "object",
            properties: {
              x: { type: "number" },
              y: { type: "number" },
              width: { type: "number" },
              height: { type: "number" },
              id: { type: "string" },
              label: { type: "string" }
            },
            required: ["x", "y", "width", "height"],
            additionalProperties: false
          }
        },
        sample_radius_pixels: {
          type: "number",
          minimum: 0,
          maximum: 40,
          description: "Radius around each point to average. Defaults to 0, max 40."
        },
        max_points: {
          type: "integer",
          minimum: 1,
          maximum: 200,
          description: "Maximum point samples to return. Defaults to 50, max 200."
        },
        max_regions: {
          type: "integer",
          minimum: 1,
          maximum: 80,
          description: "Maximum region samples to return. Defaults to 20, max 80."
        }
      },
      required: ["observation_id"],
      additionalProperties: false
    }
  },
  {
    name: "find_similar_visual_regions",
    description: "Search a cached visual observation for regions similar to an exemplar rectangle or cached target. Use this for repeated icons, game pieces, CAD features, photo details, and other visual-only objects with no text label.",
    inputSchema: {
      type: "object",
      properties: {
        observation_id: {
          type: "string",
          description: "Observation id returned by a visual frame, crop, target frame, highlight frame, or tile."
        },
        x: {
          type: "number",
          description: "Exemplar x coordinate in screenshot pixels, top-left origin."
        },
        y: {
          type: "number",
          description: "Exemplar y coordinate in screenshot pixels, top-left origin."
        },
        width: {
          type: "number",
          description: "Exemplar width in screenshot pixels."
        },
        height: {
          type: "number",
          description: "Exemplar height in screenshot pixels."
        },
        exemplar_region: {
          type: "object",
          description: "Action-ready exemplar rectangle from a recommended visual_similarity step. Equivalent to x/y/width/height in screenshot pixels.",
          properties: {
            x: { type: "number" },
            y: { type: "number" },
            width: { type: "number" },
            height: { type: "number" }
          },
          required: ["x", "y", "width", "height"],
          additionalProperties: false
        },
        target_id: {
          type: "string",
          description: "Optional cached visual target id to use as the exemplar when x/y/width/height are not supplied."
        },
        label: {
          type: "string",
          description: "Optional cached visual target label to use as the exemplar when target_id is unavailable."
        },
        padding: {
          type: "number",
          description: "Extra screenshot pixels around the target exemplar. Defaults to 0, max 300."
        },
        search_x: {
          type: "number",
          description: "Optional search area x coordinate in screenshot pixels."
        },
        search_y: {
          type: "number",
          description: "Optional search area y coordinate in screenshot pixels."
        },
        search_width: {
          type: "number",
          description: "Optional search area width in screenshot pixels."
        },
        search_height: {
          type: "number",
          description: "Optional search area height in screenshot pixels."
        },
        stride_pixels: {
          type: "integer",
          minimum: 4,
          maximum: 240,
          description: "Sliding-window stride. Smaller is more precise but slower. Defaults to half the exemplar size."
        },
        minimum_similarity: {
          type: "number",
          minimum: 0,
          maximum: 1,
          description: "Minimum visual similarity score. Defaults to 0.72."
        },
        use_feature_print: {
          type: "boolean",
          description: "Refine coarse color/luminance matches with Apple Vision feature-print similarity when the signed companion supports it. Defaults to true."
        },
        feature_print_refine_limit: {
          type: "integer",
          minimum: 1,
          maximum: 200,
          description: "Requested coarse candidates to refine with Apple Vision feature prints. The signed companion may cap this to a small bounded budget so visual-only searches do not block the bridge."
        },
        max_results: {
          type: "integer",
          minimum: 1,
          maximum: 100,
          description: "Maximum non-overlapping matches to return. Defaults to 20."
        },
        include_exemplar: {
          type: "boolean",
          description: "Include the original exemplar region in results. Defaults to false."
        }
      },
      required: ["observation_id"],
      additionalProperties: false
    }
  },
  {
    name: "visual_workflow_status",
    description: "Summarize the latest cached visual observation and recommend the cheapest next visual tool: bounded timeline sampling for games/video/loading/hover/animation/CAD redraws, cached target search, visual similarity, OCR, coordinate grid, pixel/region probe, tiling, crop, or dry-run validation. Use this to avoid unnecessary screenshots during complex visual tasks.",
    inputSchema: {
      type: "object",
      properties: {
        observation_id: {
          type: "string",
          description: "Optional observation id. Defaults to the latest cached observation."
        },
        query: {
          type: "string",
          description: "Optional target text/object query to include in recommended search/OCR calls."
        },
        instruction: {
          type: "string",
          description: "Optional task instruction used when no cached observation exists and a fresh visual frame is recommended."
        },
        app: {
          type: "string",
          description: "Optional active app name from list_windows/observe_desktop, used only to improve visual domain routing."
        },
        title: {
          type: "string",
          description: "Optional active window title from list_windows/observe_desktop, used only to improve visual domain routing."
        },
        context: {
          type: "string",
          description: "Optional short visual context hint, such as a visible workspace, document type, or task surface."
        },
        domain: {
          type: "string",
          enum: ["fusion_360", "cad", "game", "photo", "video", "canvas"],
          description: "Optional explicit visual domain hint when Codex already knows the target surface. This routes recommendations without bypassing dry-run validation."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "pointer_status",
    description: "Return the current macOS pointer location and, when given an observation_id, map it into cached screenshot pixels. Use this for hover menus, canvas handles, drag planning, and cursor-screen validation without another screenshot.",
    inputSchema: {
      type: "object",
      properties: {
        observation_id: {
          type: "string",
          description: "Optional observation id to map the current pointer into screenshot x/y pixels."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "list_visual_observations",
    description: "List cached visual observations with age, image size, target counts, and recommended follow-up actions. Use this to recover observation_id values during long visual tasks without recapturing the desktop.",
    inputSchema: {
      type: "object",
      properties: {
        limit: {
          type: "integer",
          minimum: 1,
          maximum: 100,
          description: "Maximum cached observations to return. Defaults to 25, max 100."
        },
        include_recommended_actions: {
          type: "boolean",
          description: "Accepted for native recovery-step compatibility. The bridge currently returns recommended actions with every listed observation."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "wait_for_visual_change",
    description: "Wait for the same visual region as a prior observation to change. Use after clicks, hotkeys, scrolling, page loads, animations, or CAD/game redraws before deciding whether an action worked.",
    inputSchema: {
      type: "object",
      properties: {
        observation_id: {
          type: "string",
          description: "Observation id from observe_desktop/visual_grounding_frame/annotated_visual_frame to use as the baseline."
        },
        baseline_sha256: {
          type: "string",
          description: "Screenshot sha256 from a prior observation. Used when observation_id is unavailable."
        },
        baseline_perceptual_hash: {
          type: "string",
          description: "Perceptual hash from a prior observation. Preferred with baseline_sha256 when observation_id is unavailable."
        },
        perceptual_threshold: {
          type: "integer",
          minimum: 0,
          maximum: 64,
          description: "Hamming distance above which frames count as changed. Defaults to the companion threshold, usually 5."
        },
        timeout_ms: {
          type: "integer",
          minimum: 1,
          maximum: 30000,
          description: "Maximum wait time. Defaults to 5000, max 30000."
        },
        interval_ms: {
          type: "integer",
          minimum: 1,
          maximum: 2000,
          description: "Polling interval. Defaults to 250, min 100."
        },
        include_observation: {
          type: "boolean",
          description: "Return a fresh visual observation after a change is detected. Defaults to false."
        },
        include_observation_on_timeout: {
          type: "boolean",
          description: "When include_observation is true, return the final matching visual region even if no change is detected before timeout. Defaults to false."
        },
        include_annotations: {
          type: "boolean",
          description: "When include_observation is true, include annotated target boxes. Defaults to false."
        },
        include_all_screens: {
          type: "boolean",
          description: "When include_observation is true, include metadata/images for all screens. Defaults to false."
        },
        include_image: {
          type: "boolean",
          description: "When include_observation is true, attach the fresh screenshot as MCP image content. Defaults to false."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Encoding for the returned changed/timeout observation. Use png for lossless game/CAD/photo/canvas verification."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "diff_visual_observations",
    description: "Compare two cached visual observations and locate connected regions where pixels changed. Use after actions in games, CAD, image editors, and visual UIs to inspect changed regions instead of sending another full screenshot.",
    inputSchema: {
      type: "object",
      properties: {
        baseline_observation_id: {
          type: "string",
          description: "Older observation id to compare from."
        },
        current_observation_id: {
          type: "string",
          description: "Newer observation id to compare against."
        },
        rows: {
          type: "integer",
          minimum: 1,
          maximum: 72,
          description: "Diff grid rows. Defaults to 18, max 72."
        },
        columns: {
          type: "integer",
          minimum: 1,
          maximum: 96,
          description: "Diff grid columns. Defaults to 32, max 96."
        },
        difference_threshold: {
          type: "number",
          minimum: 0,
          maximum: 765,
          description: "Average RGB delta for a grid cell to count as changed. Defaults to 28."
        },
        padding: {
          type: "number",
          minimum: 0,
          maximum: 300,
          description: "Pixels of padding around changed region crops. Defaults to 24."
        },
        include_crops: {
          type: "boolean",
          description: "Create and attach crop images for changed regions. Defaults to false."
        },
        max_regions: {
          type: "integer",
          minimum: 1,
          maximum: 50,
          description: "Maximum changed regions to return. Defaults to 12, max 50."
        },
        include_image: {
          type: "boolean",
          description: "Attach changed-region crop images when include_crops is true. Defaults to true."
        },
        image_format: {
          type: "string",
          enum: ["jpeg", "png"],
          description: "Encoding for changed-region crop images. Use png for lossless post-action verification in games, CAD, photos, and canvas apps."
        }
      },
      required: ["baseline_observation_id", "current_observation_id"],
      additionalProperties: false
    }
  },
  {
    name: "cleanup_observations",
    description: "Prune cached visual observation metadata and temporary screenshot/crop files from the local companion.",
    inputSchema: {
      type: "object",
      properties: {
        older_than_seconds: {
          type: "integer",
          minimum: 1,
          maximum: 86400,
          description: "Remove cached items older than this many seconds. Defaults to 600."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "open_visual_test_harness",
    description: "Open, inspect, or close a deterministic local visual test window for safe live validation of OCR, target search, coordinate grids, crops, and dry-run actions before touching real apps.",
    inputSchema: {
      type: "object",
      properties: {
        action: {
          type: "string",
          enum: ["show", "status", "close"],
          description: "Harness action. Defaults to show."
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "run_torture_test",
    description: "Run a safe bridge stress test that repeatedly calls read-only bridge paths without affecting user apps.",
    inputSchema: {
      type: "object",
      properties: {
        iterations: {
          type: "integer",
          minimum: 1,
          maximum: 500,
          description: "Number of safe read-only bridge iterations. Defaults to 100, max 500."
        },
        include_visual: {
          type: "boolean",
          description: "Also exercise safe visual observation periodically. Defaults to false because screen capture is heavier."
        },
        visual_every: {
          type: "integer",
          minimum: 1,
          maximum: 500,
          description: "When include_visual is true, run visual observation every N iterations. Defaults to 25, clamped by the companion."
        }
      },
      additionalProperties: false
    }
  }
];

const removedControlTools = new Set([
  "begin_task",
  "task_status",
  "end_task",
  "approve_task_scopes",
  "get_clipboard",
  "set_clipboard",
  "resolve_target",
  "activate_window",
  "act",
  "validate_visual_action"
]);

const advertisedTools = tools.filter((tool) => !removedControlTools.has(tool.name));
const toolsByName = new Map(advertisedTools.map((tool) => [tool.name, tool]));

function isPlainObject(value) {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function schemaTypeMatches(schemaType, value) {
  const types = Array.isArray(schemaType) ? schemaType : [schemaType].filter(Boolean);
  if (types.length === 0) return true;
  return types.some((type) => {
    if (type === "array") return Array.isArray(value);
    if (type === "object") return isPlainObject(value);
    if (type === "integer") return Number.isInteger(value);
    if (type === "number") return typeof value === "number" && Number.isFinite(value);
    if (type === "string") return typeof value === "string";
    if (type === "boolean") return typeof value === "boolean";
    if (type === "null") return value === null;
    return true;
  });
}

function validateValueAgainstSchema(schema, value, path) {
  if (!schema || value === undefined) return [];
  const errors = [];
  if (!schemaTypeMatches(schema.type, value)) {
    errors.push(`${path} expected ${Array.isArray(schema.type) ? schema.type.join("|") : schema.type}`);
    return errors;
  }

  const companionOwnsEnumValidation = /\.approved_scopes\[\d+\]$|\.sensitive_scopes\[\d+\]$/.test(path);
  if (schema.enum && !schema.enum.includes(value) && !companionOwnsEnumValidation) {
    errors.push(`${path} must be one of ${schema.enum.join(", ")}`);
  }

  if ((schema.type === "number" || schema.type === "integer") && typeof value === "number") {
    if (Number.isFinite(schema.minimum) && value < schema.minimum) {
      errors.push(`${path} must be >= ${schema.minimum}`);
    }
    if (Number.isFinite(schema.maximum) && value > schema.maximum) {
      errors.push(`${path} must be <= ${schema.maximum}`);
    }
  }

  if (schema.type === "array" && Array.isArray(value) && schema.items) {
    value.forEach((item, index) => {
      errors.push(...validateValueAgainstSchema(schema.items, item, `${path}[${index}]`));
    });
  }

  if (schema.type === "object" && isPlainObject(value) && schema.properties) {
    const properties = schema.properties;
    if (schema.additionalProperties === false) {
      for (const key of Object.keys(value)) {
        if (!Object.hasOwn(properties, key)) {
          errors.push(`${path}.${key} is not a supported argument`);
        }
      }
    }
    for (const required of schema.required ?? []) {
      if (!Object.hasOwn(value, required)) {
        errors.push(`${path}.${required} is required`);
      }
    }
    for (const [key, childSchema] of Object.entries(properties)) {
      if (Object.hasOwn(value, key)) {
        errors.push(...validateValueAgainstSchema(childSchema, value[key], `${path}.${key}`));
      }
    }
  }

  return errors;
}

function validateToolArguments(toolName, args) {
  if (removedControlTools.has(toolName)) {
    throw new Error(`Tool ${toolName} was removed from ThisThat. Use ThisThat for highlight/visual context, then use the OpenAI Chrome or Computer Use skill for browser and desktop actions.`);
  }
  const tool = toolsByName.get(toolName);
  if (!tool) {
    throw new Error(`Unknown tool ${toolName}`);
  }
  if (!isPlainObject(args)) {
    throw new Error(`Invalid arguments for ${toolName}: arguments must be an object`);
  }
  const errors = validateValueAgainstSchema(tool.inputSchema, args, "arguments");
  if (toolName === "validate_visual_action" && isPlainObject(args.action_payload)) {
    const actSchema = toolsByName.get("act")?.inputSchema;
    errors.push(...validateValueAgainstSchema(actSchema, args.action_payload, "arguments.action_payload"));
  }
  if (errors.length > 0) {
    throw new Error(`Invalid arguments for ${toolName}: ${errors.slice(0, 8).join("; ")}`);
  }
}

function writeMessage(message) {
  const body = JSON.stringify(message);
  process.stdout.write(`Content-Length: ${Buffer.byteLength(body, "utf8")}\r\n\r\n${body}`);
}

function visualOnlyReplacementStep(step) {
  const originalTool = step?.tool;
  if (!removedControlTools.has(originalTool)) return step;
  if (originalTool === "act" || originalTool === "activate_window" || originalTool === "resolve_target" || originalTool === "validate_visual_action") {
    return {
      tool: "computer-use",
      reason: "ThisThat now provides highlight and visual context only. Use OpenAI Computer Use for desktop input using the visual coordinates, target ids, or screenshots returned here.",
      original_tip_tour_tool: originalTool,
      visual_context: step?.arguments ?? {}
    };
  }
  return null;
}

function sanitizeTextForVisualOnlyProduct(value) {
  return String(value)
    .replaceAll("validate_visual_action or act with dry_run", "coordinate_grid_frame or a focused crop, then use Computer Use")
    .replaceAll("validate_visual_action or act dry_run", "coordinate_grid_frame or a focused crop, then use Computer Use")
    .replaceAll("validate_visual_action", "Computer Use validation")
    .replaceAll("act with dry_run", "Computer Use")
    .replaceAll("call act", "use Computer Use")
    .replaceAll("passed to act", "used with Computer Use")
    .replaceAll("resolve_target", "search_visual_targets or target_visual_frame");
}

function sanitizeResultForVisualOnlyProduct(value, key = "") {
  if (Array.isArray(value)) {
    return value
      .map((item) => sanitizeResultForVisualOnlyProduct(item, key))
      .filter((item) => item !== null && item !== undefined);
  }
  if (!value || typeof value !== "object") {
    return typeof value === "string" ? sanitizeTextForVisualOnlyProduct(value) : value;
  }
  if (removedControlTools.has(value.tool)) {
    return visualOnlyReplacementStep(value);
  }

  const sanitized = {};
  for (const [childKey, childValue] of Object.entries(value)) {
    if (["preferred_action", "validation_action", "execute_action", "dry_run_click_here", "dry_run_center_action"].includes(childKey)) {
      const replacement = visualOnlyReplacementStep(childValue);
      if (replacement) sanitized[`${childKey}_external`] = replacement;
      continue;
    }
    sanitized[childKey] = sanitizeResultForVisualOnlyProduct(childValue, childKey);
  }
  if (key === "recommended_next_steps" && !Array.isArray(value)) {
    return sanitized;
  }
  return sanitized;
}

function textContent(object) {
  return {
    type: "text",
    text: JSON.stringify(sanitizeResultForVisualOnlyProduct(object), null, 2)
  };
}

function toolResult(content, isError = false) {
  return { content, isError };
}

function observationIDOf(observation) {
  return observation?.observation_id ?? observation?.id ?? null;
}

function visualObservationActionability(observation) {
  const reasons = [];
  const cacheStatus = observation?.cache_status ?? observation?.cache_lifecycle?.cache_status ?? null;
  const screenshotExists = observation?.screenshot_file_exists ?? observation?.cache_lifecycle?.screenshot_file_exists;
  const remainingMs = Number(observation?.remaining_retention_ms ?? observation?.cache_lifecycle?.remaining_retention_ms ?? 0);

  if (cacheStatus !== "ready") reasons.push(`cache_status:${cacheStatus ?? "missing"}`);
  if (screenshotExists !== true) reasons.push("screenshot_file_missing");
  if (!Number.isFinite(remainingMs) || remainingMs <= 0) reasons.push("retention_expired");

  return {
    actionability: reasons.length === 0 ? "actionable" : "unsafe_for_pixel_actions",
    actionability_reasons: reasons,
    remaining_retention_ms: Number.isFinite(remainingMs) ? remainingMs : 0
  };
}

function enrichVisualObservationInventory(result) {
  if (!isPlainObject(result) || !Array.isArray(result.observations)) return result;

  const unsafeReasonCounts = {};
  let actionableCount = 0;
  let unsafeCount = 0;
  let latestActionable = null;

  result.observations = result.observations.map((observation) => {
    if (!isPlainObject(observation)) return observation;
    const actionability = visualObservationActionability(observation);
    const enriched = {
      ...observation,
      actionability: actionability.actionability,
      actionability_reasons: actionability.actionability_reasons,
      coordinate_usage: actionability.actionability === "actionable"
        ? "This observation_id may be used for screenshot-pixel actions while it remains actionable. Prefer validate_visual_action or act dry_run before mutating."
        : "Do not use this observation_id for screenshot-pixel actions. Recapture a fresh visual frame or clean stale metadata before clicking, dragging, or typing from pixels."
    };

    if (actionability.actionability === "actionable") {
      actionableCount += 1;
      if (!latestActionable || enriched.is_latest === true) latestActionable = enriched;
    } else {
      unsafeCount += 1;
      for (const reason of actionability.actionability_reasons) {
        unsafeReasonCounts[reason] = (unsafeReasonCounts[reason] ?? 0) + 1;
      }
    }
    return enriched;
  });

  if (!latestActionable) latestActionable = result.observations.find((observation) => observation?.actionability === "actionable") ?? null;
  const latestActionableID = observationIDOf(latestActionable);

  result.actionability_summary = {
    actionable_observation_count: actionableCount,
    unsafe_observation_count: unsafeCount,
    latest_actionable_observation_id: latestActionableID,
    latest_actionable_remaining_retention_ms: latestActionable?.remaining_retention_ms ?? latestActionable?.cache_lifecycle?.remaining_retention_ms ?? null,
    unsafe_reasons: unsafeReasonCounts,
    codex_usage: "Use only observations marked actionability:\"actionable\" for screenshot-pixel actions. Treat unsafe_for_pixel_actions frames as metadata for recovery only, not as click/drag coordinate sources."
  };

  const recommended = [];
  if (latestActionableID) {
    recommended.push(
      {
        tool: "visual_workflow_status",
        reason: "choose the next cached visual tool from the latest actionable observation before taking another screenshot",
        arguments: { observation_id: latestActionableID }
      },
      {
        tool: "visual_inspection_bundle",
        reason: "inspect the latest actionable cached frame with image attachments for Codex native vision",
        arguments: { source: "observation", observation_id: latestActionableID, detail_level: "balanced", include_images: true }
      },
      {
        tool: "coordinate_grid_frame",
        reason: "prepare screenshot-pixel coordinates from the latest actionable cached frame before dry-run validation",
        arguments: { observation_id: latestActionableID, image_format: "png" }
      }
    );
  } else {
    recommended.push(
      {
        tool: "visual_grounding_frame",
        reason: "capture a fresh lossless frame because no cached observation is safe for screenshot-pixel actions",
        arguments: { image_format: "png", include_image: true }
      },
      {
        tool: "permission_preflight",
        reason: "verify Screen Recording and ScreenCaptureKit permissions if fresh capture fails",
        arguments: { permissions: ["screen_recording", "screen_content"], request_prompts: true, open_settings: true }
      },
      {
        tool: "cleanup_observations",
        reason: "remove expired or screenshot-missing cached metadata before retrying visual recovery",
        arguments: { older_than_seconds: 1 }
      }
    );
  }

  result.recommended_next_steps = [
    ...recommended,
    ...(Array.isArray(result.recommended_next_steps) ? result.recommended_next_steps : [])
  ];
  return result;
}

function redactMcpSensitiveString(value) {
  return String(value)
    .replace(/\bBearer\s+[A-Za-z0-9._~+/=-]{8,}/gi, "Bearer [redacted]")
    .replace(/\bBasic\s+[A-Za-z0-9._~+/=-]{8,}/gi, "Basic [redacted]")
    .replace(/\bhttps?:\/\/[^\s"'<>)]*/gi, "[redacted-url]")
    .replace(/\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b/gi, "[redacted-email]")
    .replace(/\b(?:\+?1[\s.-]?)?(?:\([2-9][0-9]{2}\)|[2-9][0-9]{2})[\s.-]?[0-9]{3}[\s.-]?[0-9]{4}\b/g, "[redacted-phone]")
    .replace(/\b(?:\d[ -]?){13,19}\b/g, "[redacted-card]")
    .replace(/\b(password|passcode|secret|token|api[_-]?key|authorization|cookie|credential|client[_-]?secret)\s*[:=]\s*[^\s,;}]+/gi, "$1=[redacted]");
}

function parseLaunchFromErrorMessage(message) {
  const jsonStart = message.indexOf("{");
  if (jsonStart === -1) return null;
  try {
    return JSON.parse(message.slice(jsonStart));
  } catch {
    return null;
  }
}

function redactLaunchResult(launch) {
  if (!launch || typeof launch !== "object") return launch;
  return {
    ...launch,
    error: launch.error ? redactMcpSensitiveString(launch.error) : launch.error ?? null
  };
}

function launchRecoveryContext(reason, launch = null) {
  const developerDir = commandOutput("/usr/bin/xcode-select", ["-p"]);
  const fullXcodeInstalled = commandOutput("/bin/test", ["-d", EXPECTED_XCODE_DEVELOPER_DIR]).ok;
  const fullXcodeSelected = developerDir.stdout === EXPECTED_XCODE_DEVELOPER_DIR;
  const launchMethod = launch?.method ?? (APP_PATH ? "app_path" : "bundle_id");
  const appPath = launch?.app_path ?? APP_PATH ?? "";
  const bundleID = launch?.bundle_id ?? BUNDLE_ID;
  return {
    reason,
    next_tool: "codex_readiness",
    launch: {
      method: launchMethod,
      open_bin: OPEN_BIN,
      app_path: appPath || null,
      bundle_id: launchMethod === "bundle_id" ? bundleID : BUNDLE_ID,
      exit_code: launch?.exit_code ?? null,
      error: redactLaunchResult(launch)?.error ?? null
    },
    bridge: {
      host: BRIDGE_HOST,
      port: BRIDGE_PORT,
      token_source: BRIDGE_TOKEN ? "env" : "file",
      token_file: BRIDGE_TOKEN ? null : BRIDGE_TOKEN_FILE
    },
    xcode: {
      developer_dir: developerDir.stdout || null,
      expected_developer_dir: EXPECTED_XCODE_DEVELOPER_DIR,
      full_xcode_installed: fullXcodeInstalled,
      full_xcode_selected: fullXcodeSelected,
      select_full_xcode_command: fullXcodeSelected
        ? null
        : `sudo xcode-select -s ${EXPECTED_XCODE_DEVELOPER_DIR}`,
      install_xcode_required: !fullXcodeInstalled
    },
    checklist: [
      {
        step: "diagnose_local_state",
        tool: "codex_readiness",
        arguments: appPath ? { app_path: appPath } : {},
        reason: "Validate the installed MCP entry, pinned app path, Xcode selector, bridge token location, and local launch settings without needing the companion bridge."
      },
      {
        step: "pin_signed_app_path",
        command: "./scripts/install-thisthat-mcp.sh --force --app-path <absolute path to ThisThat.app>",
        reason: "Use this when running a local signed build that is not installed under the configured bundle id."
      },
      {
        step: "retry_launch",
        tool: "launch_companion",
        arguments: appPath ? { app_path: appPath } : { bundle_id: bundleID },
        reason: "Start the signed menu-bar companion and wait for the local bridge to become ready."
      },
      {
        step: "verify_permissions",
        tool: "permission_preflight",
        arguments: { request_prompts: false },
        reason: "After launch succeeds, verify Accessibility and Screen Recording before visual or action tools run."
      },
      {
        step: "inspect_bridge",
        tool: "bridge_diagnostics",
        arguments: { limit: 50 },
        reason: "Use this if the companion is visible but bridge-backed tools still fail."
      }
    ]
  };
}

function recommendedNextStepsForRecovery(recovery = null, code = "tool_failed") {
  if (recovery?.checklist?.length) {
    return recovery.checklist.map((step) => ({
      tool: step.tool,
      command: step.command,
      arguments: step.arguments,
      reason: step.reason,
      recovery_step: step.step
    }));
  }
  if (code === "bridge_http_error") {
    return [
      {
        tool: "bridge_diagnostics",
        arguments: { limit: 50, include_visual_image: true },
        reason: "Inspect the latest redacted bridge events and cached visual recovery frame from the signed companion."
      },
      {
        tool: "permission_preflight",
        arguments: { request_prompts: false },
        reason: "Verify macOS Accessibility, Screen Recording, and Screen Content permissions before retrying visual tools."
      },
      {
        tool: "list_visual_observations",
        arguments: { limit: 10 },
        reason: "Recover a cached observation_id if the failed call used stale or missing visual context."
      }
    ];
  }
  return [
    {
      tool: "bridge_diagnostics",
      arguments: { limit: 50, include_visual_image: true },
      reason: "Inspect recent redacted companion events and cached visual recovery before retrying."
    },
    {
      tool: "codex_readiness",
      arguments: APP_PATH ? { app_path: APP_PATH } : {},
      reason: "Check local Codex MCP install, app path, bridge token, and Xcode state."
    }
  ];
}

function enrichBridgeFailureResult(result, toolName) {
  if (!result || typeof result !== "object" || result.ok !== false) return result;
  if (Array.isArray(result.recommended_next_steps) && result.recommended_next_steps.length > 0) return result;
  const errorText = String(result.error ?? result.message ?? "");
  const recoveryCode = /CompanionManager unavailable|bridge unavailable|not ready/i.test(errorText)
    ? "bridge_unavailable"
    : "bridge_http_error";
  return {
    ...result,
    tool: result.tool ?? toolName,
    recovery: result.recovery ?? (recoveryCode === "bridge_unavailable"
      ? launchRecoveryContext(recoveryCode)
      : null),
    recommended_next_steps: recommendedNextStepsForRecovery(
      recoveryCode === "bridge_unavailable" ? launchRecoveryContext(recoveryCode) : null,
      recoveryCode
    ),
    codex_usage: result.codex_usage
      ?? "The companion bridge returned ok:false. Use recommended_next_steps to recover local readiness, relaunch, permissions, diagnostics, or cached visual context before retrying."
  };
}

function codexUsageForResult(result, successUsage) {
  return result?.ok === false && result.codex_usage ? result.codex_usage : successUsage;
}

function toolErrorContent(error, toolName) {
  const rawMessage = error?.message ?? String(error);
  const message = redactMcpSensitiveString(rawMessage);
  const companionLaunchFailed = /Companion launch failed/i.test(rawMessage);
  const bridgeUnavailable = /ThisThat bridge did not become ready|ECONNREFUSED|connect ECONN|Bridge request timed out|socket hang up/i.test(rawMessage);
  const bridgeHTTPError = /Bridge returned HTTP/i.test(rawMessage);
  const code = companionLaunchFailed
    ? "companion_launch_failed"
    : bridgeUnavailable
      ? "bridge_unavailable"
      : bridgeHTTPError
        ? "bridge_http_error"
        : "tool_failed";
  const guidance = companionLaunchFailed
    ? [
      "Verify the signed ThisThat companion can be opened by Finder or with launch_companion.",
      "If using a local build, verify THISTHAT_APP_PATH points to the exact signed ThisThat app bundle Codex should launch.",
      "Run ./scripts/install-thisthat-mcp.sh --force --app-path <absolute path to ThisThat.app> to pin the correct local build.",
      "After launch succeeds, run bridge_health and permission_preflight."
    ]
    : bridgeUnavailable
    ? [
      "Call launch_companion to start the signed ThisThat companion and wait for bridge readiness.",
      "If using a local build, verify THISTHAT_APP_PATH points to the exact signed ThisThat app bundle Codex should launch.",
      "Run bridge_health and permission_preflight after launch succeeds to verify macOS Accessibility and Screen Recording permissions.",
      "If the companion is running but the bridge is unavailable, inspect bridge_diagnostics or restart the companion."
    ]
    : bridgeHTTPError
      ? [
        "Inspect bridge_diagnostics for the companion-side failure.",
        "If the failed tool used visual capture, run permission_preflight to verify Screen Recording and Screen Content permissions.",
        "Retry with a fresh visual_grounding_frame when an observation_id may be stale."
      ]
      : [
        "Inspect bridge_diagnostics for recent companion-side events.",
        "Retry the operation with the smallest relevant visual frame or dry_run when acting on the desktop."
      ];

  const recovery = companionLaunchFailed || bridgeUnavailable
    ? launchRecoveryContext(code, parseLaunchFromErrorMessage(rawMessage))
    : null;

  return {
    ok: false,
    error: code,
    tool: toolName,
    message,
    bridge: {
      host: BRIDGE_HOST,
      port: BRIDGE_PORT,
      bundle_id: BUNDLE_ID,
      app_path: APP_PATH || null
    },
    recovery,
    recommended_next_steps: recommendedNextStepsForRecovery(recovery, code),
    guidance
  };
}

async function readBridgeToken() {
  if (BRIDGE_TOKEN) return BRIDGE_TOKEN;
  try {
    return (await readFile(BRIDGE_TOKEN_FILE, "utf8")).trim();
  } catch {
    return "";
  }
}

async function callBridge(path, { method = "GET", body, timeoutMs = BRIDGE_REQUEST_TIMEOUT_MS } = {}) {
  const payload = body ? JSON.stringify(body) : "";
  const token = await readBridgeToken();
  return new Promise((resolve, reject) => {
    const request = http.request({
      host: BRIDGE_HOST,
      port: BRIDGE_PORT,
      path,
      method,
      headers: {
        "content-type": "application/json",
        "content-length": Buffer.byteLength(payload),
        ...(token ? { "x-thisthat-bridge-token": token } : {})
      },
      timeout: timeoutMs
    }, (response) => {
      let raw = "";
      response.setEncoding("utf8");
      response.on("data", (chunk) => { raw += chunk; });
      response.on("end", () => {
        if (response.statusCode < 200 || response.statusCode >= 300) {
          reject(new Error(`Bridge returned HTTP ${response.statusCode}: ${raw || response.statusMessage || "no response body"}`));
          return;
        }
        try {
          resolve(JSON.parse(raw || "{}"));
        } catch (error) {
          reject(new Error(`Bridge returned non-JSON response: ${error.message}`));
        }
      });
    });
    request.on("timeout", () => {
      request.destroy(new Error(`Bridge request timed out after ${timeoutMs}ms`));
    });
    request.on("error", reject);
    if (payload) request.write(payload);
    request.end();
  });
}

async function validateAppPath(appPath) {
  if (!appPath) return null;
  if (!isAbsolute(appPath)) {
    return `app_path must be an absolute path to a signed .app bundle, found ${JSON.stringify(appPath)}`;
  }
  if (!/\.app$/i.test(appPath)) {
    return `app_path must point to a .app bundle, found ${JSON.stringify(appPath)}`;
  }
  try {
    const stats = await stat(appPath);
    if (!stats.isDirectory()) {
      return `app_path must point to an existing .app directory, found a non-directory path: ${appPath}`;
    }
  } catch (error) {
    return `app_path does not exist or is not readable: ${appPath}. Build/install the signed companion first, or launch by bundle_id if it is installed in /Applications.`;
  }
  const infoPlistPath = join(appPath, "Contents/Info.plist");
  const macOSPath = join(appPath, "Contents/MacOS");
  const [infoStats, macOSStats] = await Promise.all([
    stat(infoPlistPath).catch(() => null),
    stat(macOSPath).catch(() => null)
  ]);
  if (!infoStats?.isFile() || !macOSStats?.isDirectory()) {
    return `app_path must point to a macOS .app bundle containing Contents/Info.plist and Contents/MacOS: ${appPath}`;
  }
  return null;
}

async function livePermissionStatus() {
  const token = await readBridgeToken();
  if (!token) {
    return {
      checked: false,
      ready: false,
      reason: "bridge_token_missing",
      token_source: BRIDGE_TOKEN ? "env" : "file",
      token_file: BRIDGE_TOKEN ? null : BRIDGE_TOKEN_FILE,
      permissions: null,
      missing_permissions: ["accessibility", "screen_recording", "screen_content"],
      setup_command: "./script/open_permission_setup.sh --wait 300 --interval 2 --restart-before-request --restart-after-ready"
    };
  }

  try {
    const result = await callBridge("/permissions", {
      method: "POST",
      timeoutMs: 2500,
      body: {
        permissions: ["accessibility", "screen_recording", "screen_content"],
        request_prompts: false,
        open_settings: false
      }
    });
    const permissions = result.permissions ?? {};
    const missing = Array.isArray(result.missing_permissions)
      ? result.missing_permissions
      : ["accessibility", "screen_recording", "screen_content"].filter((permission) => permissions[permission] !== true);
    return {
      checked: true,
      ready: result.guidance?.ready === true || missing.length === 0,
      reason: missing.length === 0 ? "ready" : "missing_permissions",
      app_bundle_path: result.app_bundle_path ?? null,
      permissions,
      missing_permissions: missing,
      blocked_capabilities: result.guidance?.blocked_capabilities ?? [],
      setup_command: "./script/open_permission_setup.sh --wait 300 --interval 2 --restart-before-request --restart-after-ready",
      retry_after_grant: result.guidance?.retry_after_grant ?? null
    };
  } catch (error) {
    return {
      checked: false,
      ready: false,
      reason: "bridge_permission_check_failed",
      error: redactMcpSensitiveString(error.message),
      permissions: null,
      missing_permissions: ["accessibility", "screen_recording", "screen_content"],
      setup_command: "./script/open_permission_setup.sh --wait 300 --interval 2 --restart-before-request --restart-after-ready"
    };
  }
}

function tccInspectionStatus(appPath) {
  const scriptPath = join(REPO_ROOT, "script", "inspect_tcc_permissions.sh");
  const result = spawnSync(scriptPath, ["--json-only"], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
    env: {
      ...process.env,
      THISTHAT_APP_PATH: appPath || APP_PATH || DEFAULT_DERIVED_DATA_APP_PATH
    }
  });
  const stdout = result.stdout?.trim() ?? "";
  if (result.status !== 0) {
    return {
      checked: false,
      ready: false,
      reason: "tcc_inspection_failed",
      command: "./script/inspect_tcc_permissions.sh",
      status: result.status,
      error: redactMcpSensitiveString(result.stderr?.trim() || stdout || "unknown TCC inspection failure")
    };
  }

  try {
    const parsed = JSON.parse(stdout);
    const databases = Array.isArray(parsed.databases) ? parsed.databases : [];
    return {
      checked: true,
      ready: true,
      reason: databases.some((db) => db.readable === true) ? "readable" : "tcc_databases_not_readable",
      command: "./script/inspect_tcc_permissions.sh",
      app_bundle_path: parsed.app_bundle_path ?? null,
      bundle_identifier: parsed.bundle_identifier ?? null,
      signing_authority: parsed.signing_authority ?? null,
      team_identifier: parsed.team_identifier ?? null,
      databases,
      readable_database_count: databases.filter((db) => db.readable === true).length,
      safe_reset_commands: parsed.safe_reset_commands ?? [],
      notes: parsed.notes ?? []
    };
  } catch (error) {
    return {
      checked: false,
      ready: false,
      reason: "tcc_inspection_json_parse_failed",
      command: "./script/inspect_tcc_permissions.sh",
      error: redactMcpSensitiveString(error.message),
      stdout: redactMcpSensitiveString(stdout)
    };
  }
}

function commandOutput(command, args = []) {
  const result = spawnSync(command, args, {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"]
  });
  return {
    ok: result.status === 0,
    status: result.status,
    stdout: result.stdout?.trim() ?? "",
    stderr: result.stderr?.trim() ?? ""
  };
}

async function fileExists(path) {
  if (!path) return false;
  try {
    await stat(path);
    return true;
  } catch {
    return false;
  }
}

function parseTomlArray(raw) {
  const match = raw?.match?.(/^\[(.*)\]$/s);
  if (!match) return null;
  const values = [];
  const pattern = /"((?:\\.|[^"\\])*)"/g;
  let item;
  while ((item = pattern.exec(match[1])) !== null) {
    values.push(item[1].replace(/\\"/g, "\"").replace(/\\\\/g, "\\"));
  }
  return values;
}

function parseTomlQuotedValue(raw) {
  const match = raw?.match?.(/^"((?:\\.|[^"\\])*)"$/s);
  return match?.[1]?.replace(/\\"/g, "\"").replace(/\\\\/g, "\\") ?? null;
}

function parseTomlInlineTable(raw) {
  const match = raw?.match?.(/^\{\s*(.*)\s*\}$/s);
  if (!match) return null;
  const values = {};
  const pattern = /([A-Za-z_][A-Za-z0-9_]*)\s*=\s*"((?:\\.|[^"\\])*)"/g;
  let item;
  while ((item = pattern.exec(match[1])) !== null) {
    values[item[1]] = item[2].replace(/\\"/g, "\"").replace(/\\\\/g, "\\");
  }
  return values;
}

function extractThisThatConfigSection(configText) {
  const lines = configText.split(/\r?\n/);
  let inSection = false;
  const values = {};

  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;

    if (/^\[.*\]$/.test(trimmed)) {
      inSection = THISTHAT_CONFIG_SECTION_NAMES.some((name) => trimmed === `[mcp_servers.${name}]`);
      continue;
    }

    if (!inSection) continue;
    const pieces = trimmed.split("=");
    if (pieces.length < 2) continue;
    const key = pieces.shift().trim();
    const value = pieces.join("=").trim();
    if (key === "args") {
      values[key] = parseTomlArray(value);
    } else if (key === "env") {
      values[key] = parseTomlInlineTable(value);
    } else {
      values[key] = parseTomlQuotedValue(value);
    }
  }

  return Object.keys(values).length > 0 ? values : null;
}

function countThisThatConfigSections(configText) {
  return configText
    .split(/\r?\n/)
    .filter((line) => THISTHAT_CONFIG_SECTION_NAMES.some((name) => line.trim() === `[mcp_servers.${name}]`))
    .length;
}

function codexConfigDiagnostics(configText, configPath) {
  const sectionCount = countThisThatConfigSections(configText);
  const section = extractThisThatConfigSection(configText);
  if (!section) {
    return {
      path: configPath,
      exists: Boolean(configText),
      has_thisthat_server_entry: false,
      thisthat_section_count: sectionCount,
      mentions_server_binary: configText.includes("thisthat-mcp.mjs"),
      section_valid: false,
      expected_server_path: EXPECTED_MCP_PATH,
      expected_cwd: EXPECTED_MCP_CWD,
      issues: ["missing_thisthat_section"]
    };
  }

  const args = Array.isArray(section.args) ? section.args : [];
  let commandIndex = 0;
  const env_assignments = [];
  const env = { ...(section.env ?? {}) };
  while (/^[A-Za-z_][A-Za-z0-9_]*=/.test(args[commandIndex] ?? "")) {
    const assignment = args[commandIndex];
    env_assignments.push(assignment);
    const equalsIndex = assignment.indexOf("=");
    env[assignment.slice(0, equalsIndex)] = assignment.slice(equalsIndex + 1);
    commandIndex += 1;
  }
  const nodeArg = args[commandIndex] ?? null;
  const serverArg = section.command === "/usr/bin/env" ? args[commandIndex + 1] ?? null : args[commandIndex] ?? null;
  const resolvedServerPath = serverArg ? resolve(serverArg) : null;
  const resolvedCwd = section.cwd ? resolve(section.cwd) : null;
  const issues = [];
  if (sectionCount > 1) issues.push("duplicate_thisthat_sections");
  if (section.command === "/usr/bin/env") {
    if (nodeArg !== "node") issues.push("missing_node_arg");
  } else if (!section.command || !section.command.endsWith("/node")) {
    issues.push("unexpected_command");
  }
  if (!Array.isArray(section.args)) issues.push("missing_args_array");
  if (!ACCEPTED_MCP_PATHS.has(resolvedServerPath)) issues.push("unexpected_server_path");
  if (!ACCEPTED_MCP_CWDS.has(resolvedCwd)) issues.push("unexpected_cwd");

  return {
    path: configPath,
    exists: Boolean(configText),
    has_thisthat_server_entry: true,
    thisthat_section_count: sectionCount,
    mentions_server_binary: configText.includes("thisthat-mcp.mjs"),
    section_valid: issues.length === 0,
    command: section.command ?? null,
    args,
    env_assignments,
    env,
    node_arg: nodeArg,
    server_arg: serverArg,
    resolved_server_path: resolvedServerPath,
    expected_server_path: EXPECTED_MCP_PATH,
    accepted_server_paths: [...ACCEPTED_MCP_PATHS],
    cwd: section.cwd ?? null,
    resolved_cwd: resolvedCwd,
    expected_cwd: EXPECTED_MCP_CWD,
    accepted_cwds: [...ACCEPTED_MCP_CWDS],
    issues
  };
}

async function localCodexReadiness(options = {}) {
  const configuredAppPath = options.app_path || APP_PATH;
  const appPathError = await validateAppPath(configuredAppPath);
  const tokenFileExists = await fileExists(BRIDGE_TOKEN_FILE);
  const developerDir = commandOutput("/usr/bin/xcode-select", ["-p"]);
  const xcodebuild = commandOutput("/usr/bin/xcodebuild", ["-version"]);
  const fullXcodeInstalled = await fileExists(EXPECTED_XCODE_DEVELOPER_DIR);
  const fullXcodeSelected = developerDir.stdout === EXPECTED_XCODE_DEVELOPER_DIR;
  const codexConfigPath = options.config_path
    ?? process.env.CODEX_CONFIG
    ?? join(process.env.CODEX_HOME ?? join(process.env.HOME ?? "", ".codex"), "config.toml");
  const codexConfigText = await readFile(codexConfigPath, "utf8").catch(() => "");
  const codexConfig = codexConfigDiagnostics(codexConfigText, codexConfigPath);
  const livePermissions = await livePermissionStatus();
  const tccDiagnostics = tccInspectionStatus(configuredAppPath || APP_PATH || DEFAULT_DERIVED_DATA_APP_PATH);
  const configPinnedAppPath = codexConfig.env?.THISTHAT_APP_PATH ?? "";
  const configPinnedAppPathError = configPinnedAppPath ? await validateAppPath(configPinnedAppPath) : null;
  const nodeMajor = Number(process.versions.node.split(".")[0]);
  const nodeMajorOk = Number.isFinite(nodeMajor) && nodeMajor >= 20;
  if (configPinnedAppPath) {
    codexConfig.pinned_app_path = configPinnedAppPath;
    codexConfig.pinned_app_path_valid = !configPinnedAppPathError;
    codexConfig.pinned_app_path_error = configPinnedAppPathError;
  }
  const issues = [];

  if (configuredAppPath && appPathError) {
    issues.push({ check: "app_path", detail: appPathError });
  }
  if (!fullXcodeInstalled) {
    issues.push({
      check: "xcode_not_installed",
      detail: `Full Xcode was not found at ${EXPECTED_XCODE_DEVELOPER_DIR}`
    });
  } else if (!fullXcodeSelected) {
    issues.push({
      check: "full_xcode_selected",
      detail: `Selected developer dir: ${developerDir.stdout || developerDir.stderr || "unknown"}`
    });
  }
  if (!xcodebuild.ok) {
    issues.push({
      check: "xcodebuild_available",
      detail: xcodebuild.stderr || xcodebuild.stdout || "xcodebuild failed"
    });
  }
  if (!nodeMajorOk) {
    issues.push({
      check: "node_runtime",
      detail: `Node 20+ is required; current runtime is ${process.version}`
    });
  }
  if (!codexConfig.has_thisthat_server_entry) {
    issues.push({
      check: "codex_config",
      detail: `No [mcp_servers.${PRIMARY_THISTHAT_CONFIG_SECTION}] entry found in ${codexConfigPath}`
    });
  } else if (!codexConfig.section_valid) {
    issues.push({
      check: "codex_config_stale",
      detail: `Installed [mcp_servers.${PRIMARY_THISTHAT_CONFIG_SECTION}] has unexpected values: ${codexConfig.issues.join(", ")}`
    });
  }
  if (configPinnedAppPathError) {
    issues.push({
      check: "codex_config_app_path",
      detail: `Installed [mcp_servers.${PRIMARY_THISTHAT_CONFIG_SECTION}] pins an invalid THISTHAT_APP_PATH: ${configPinnedAppPathError}`
    });
  }
  const recommendedAppPath = configuredAppPath || configPinnedAppPath || DEFAULT_DERIVED_DATA_APP_PATH;
  const configEnvPrefix = codexConfigPath === (process.env.CODEX_CONFIG ?? "")
    ? ""
    : `CODEX_CONFIG=${shellQuote(codexConfigPath)} `;
  const commandPlan = {
    install_xcode: "Install Xcode from the App Store or Apple Developer downloads, then run sudo xcode-select -s /Applications/Xcode.app/Contents/Developer",
    select_full_xcode: `sudo xcode-select -s ${EXPECTED_XCODE_DEVELOPER_DIR}`,
    finalize_local_install: "./script/finalize_local_codex_install.sh",
    permission_setup: "./script/open_permission_setup.sh --wait 300 --interval 2 --restart-before-request --restart-after-ready",
    tcc_inspection: "./script/inspect_tcc_permissions.sh",
    build_signed_app: "./script/build_and_run.sh --verify-live",
    install_mcp: `./scripts/install-thisthat-mcp.sh --force --app-path ${shellQuote(recommendedAppPath)}`,
    verify_installed_mcp: `${configEnvPrefix}npm --prefix ${shellQuote(EXPECTED_MCP_CWD)} run verify:install`,
    live_validation: `THISTHAT_APP_PATH=${shellQuote(recommendedAppPath)} npm --prefix ${shellQuote(EXPECTED_MCP_CWD)} run test:live`,
    full_non_live_gate: "./script/verify_all.sh"
  };
  const configPreview = codexConfigPreview({
    configPath: codexConfigPath,
    appPath: recommendedAppPath,
    bundleID: BUNDLE_ID
  });
  const repairPlan = [];
  if (!fullXcodeInstalled) {
    repairPlan.push({
      id: "install_xcode",
      command: commandPlan.install_xcode,
      reason: "The signed app and live validation require full Xcode to be installed, not only Command Line Tools."
    });
  } else if (!fullXcodeSelected || !xcodebuild.ok) {
    repairPlan.push({
      id: "select_full_xcode",
      command: commandPlan.select_full_xcode,
      reason: "The signed app and live validation require full Xcode, not only Command Line Tools."
    });
  }
  if (issues.length > 0 && nodeMajorOk) {
    repairPlan.push({
      id: "finalize_local_install",
      command: commandPlan.finalize_local_install,
      reason: "After prerequisites are satisfied, run the one-command path that builds, live-verifies, installs the Codex MCP entry, and verifies the installed daemon."
    });
  }
  if (configuredAppPath && appPathError) {
    repairPlan.push({
      id: "build_signed_app",
      command: commandPlan.build_signed_app,
      reason: "The configured app path is invalid; build the signed companion before pinning it into Codex."
    });
  }
  if (!codexConfig.has_thisthat_server_entry || !codexConfig.section_valid || configPinnedAppPathError) {
    repairPlan.push({
      id: "install_mcp",
      command: commandPlan.install_mcp,
      reason: "Install or refresh the Codex MCP entry with the exact signed app bundle Codex should launch."
    });
  }
  repairPlan.push({
    id: "verify_installed_mcp",
    command: commandPlan.verify_installed_mcp,
    reason: "Verify the installed Codex config entry initializes, exposes the current tool schemas, and launches the expected app handoff."
  });
  repairPlan.push({
    id: "permission_setup",
    command: commandPlan.permission_setup,
    reason: "Reveal the signed companion app, trigger macOS privacy prompts, poll until Accessibility, Screen Recording, and ScreenCaptureKit grants are ready, and relaunch the exact signed bundle before live validation."
  });
  repairPlan.push({
    id: "tcc_inspection",
    command: commandPlan.tcc_inspection,
    reason: "If macOS still does not show ThisThat or keeps stale grants, inspect the signed app identity and readable TCC rows without mutating privacy state."
  });
  repairPlan.push({
    id: "live_validation",
    command: commandPlan.live_validation,
    reason: "After the signed app is built and permissions are granted, run the live visual harness against the pinned app."
  });
  const xcodeBlocked = !fullXcodeInstalled || !fullXcodeSelected || !xcodebuild.ok;
  const installBlocked = issues.some((issue) => [
    "app_path",
    "codex_config",
    "codex_config_stale",
    "codex_config_app_path"
  ].includes(issue.check));
  const livePermissionBlocked = issues.length === 0 && livePermissions.ready !== true;
  const readyForLiveValidation = issues.length === 0 && livePermissions.ready === true;
  const nextXcodeCommand = !fullXcodeInstalled
    ? commandPlan.install_xcode
    : commandPlan.select_full_xcode;
  const externalHandoff = {
    status: readyForLiveValidation ? "ready_for_live_validation" : "blocked",
    next_required_external_step: xcodeBlocked
      ? nextXcodeCommand
      : installBlocked
        ? commandPlan.finalize_local_install
        : livePermissionBlocked
          ? commandPlan.permission_setup
          : commandPlan.live_validation,
    operator_commands: [
      {
        id: "install_xcode",
        command: commandPlan.install_xcode,
        required: !fullXcodeInstalled,
        requires_admin: false,
        reason: "macOS signed-app build and live validation require full Xcode to be installed before it can be selected."
      },
      {
        id: "select_full_xcode",
        command: commandPlan.select_full_xcode,
        required: fullXcodeInstalled && (!fullXcodeSelected || !xcodebuild.ok),
        requires_admin: true,
        reason: "macOS signed-app build and live validation require full Xcode selected outside Codex's normal workspace sandbox."
      },
      {
        id: "finalize_local_install",
        command: commandPlan.finalize_local_install,
        required: !xcodeBlocked && installBlocked,
        requires_admin: false,
        reason: "Build and live-verify the signed companion, install the Codex MCP entry, and verify the installed daemon."
      },
      {
        id: "permission_setup",
        command: commandPlan.permission_setup,
        required: livePermissionBlocked,
        requires_admin: false,
        reason: "macOS Accessibility, Screen Recording, and ScreenCaptureKit grants require user approval in System Settings before live desktop vision validation can run."
      },
      {
        id: "tcc_inspection",
        command: commandPlan.tcc_inspection,
        required: livePermissionBlocked && tccDiagnostics.checked === true,
        requires_admin: false,
        reason: "Read-only diagnostic for stale or wrong ThisThat macOS privacy rows before manually resetting TCC entries."
      },
      {
        id: "live_validation",
        command: commandPlan.live_validation,
        required: readyForLiveValidation,
        requires_admin: false,
        reason: "Run the final live visual harness once Xcode, signing, permissions, and Codex registration are ready."
      }
    ],
    codex_instruction: readyForLiveValidation
      ? "Proceed to live visual validation against the pinned signed companion."
      : "Do not claim the product is complete. Run or ask the operator to run next_required_external_step, then call codex_readiness again."
  };

  return {
    ok: true,
    ready_for_live_validation: readyForLiveValidation,
    mcp: {
      server: "thisthat-mcp",
      node: process.execPath,
      node_version: process.version,
      node_major_ok: nodeMajorOk,
      required_node_major: 20,
      cwd: process.cwd()
    },
    companion_launch: {
      bundle_id: BUNDLE_ID,
      app_path: configuredAppPath || null,
      app_path_configured: Boolean(configuredAppPath),
      app_path_valid: configuredAppPath ? !appPathError : null,
      app_path_error: appPathError
    },
    bridge: {
      host: BRIDGE_HOST,
      port: BRIDGE_PORT,
      token_source: BRIDGE_TOKEN ? "env" : "file",
      token_file: BRIDGE_TOKEN ? null : BRIDGE_TOKEN_FILE,
      token_file_exists: BRIDGE_TOKEN ? null : tokenFileExists
    },
    live_permissions: livePermissions,
    tcc_diagnostics: tccDiagnostics,
    xcode: {
      developer_dir: developerDir.stdout || null,
      expected_developer_dir: EXPECTED_XCODE_DEVELOPER_DIR,
      full_xcode_installed: fullXcodeInstalled,
      full_xcode_selected: fullXcodeSelected,
      xcodebuild_available: xcodebuild.ok,
      xcodebuild_version: xcodebuild.ok ? xcodebuild.stdout.split(/\r?\n/)[0] : null,
      error: xcodebuild.ok ? null : xcodebuild.stderr || xcodebuild.stdout || null
    },
    codex_config: codexConfig,
    codex_config_preview: configPreview,
    issues,
    command_plan: commandPlan,
    repair_plan: repairPlan,
    external_handoff: externalHandoff,
    readiness_summary: {
      blocked: !readyForLiveValidation,
      issue_checks: issues.map((issue) => issue.check),
      recommended_app_path: recommendedAppPath,
      live_permissions_ready: livePermissions.ready,
      missing_live_permissions: livePermissions.missing_permissions,
      tcc_diagnostics_checked: tccDiagnostics.checked,
      tcc_diagnostics_reason: tccDiagnostics.reason,
      next_repair_command: externalHandoff.next_required_external_step,
      next_required_external_step: externalHandoff.next_required_external_step
    },
    next_steps: issues.map((issue) => {
      if (issue.check === "xcode_not_installed") {
        return "Install full Xcode from the App Store or Apple Developer downloads, then run: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer";
      }
      if (issue.check === "full_xcode_selected" || issue.check === "xcodebuild_available") {
        return "Select full Xcode with: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer";
      }
      if (issue.check === "node_runtime") {
        return "Install Node 20+ and make sure Codex resolves that node on PATH before installing this MCP.";
      }
      if (issue.check === "app_path") {
        return "Build the signed companion and install the MCP with: ./scripts/install-thisthat-mcp.sh --force --app-path <absolute path to ThisThat.app>";
      }
      if (issue.check === "codex_config" || issue.check === "codex_config_stale") {
        return "Install the MCP with: ./scripts/install-thisthat-mcp.sh --force --app-path <absolute path to ThisThat.app>";
      }
      if (issue.check === "codex_config_app_path") {
        return "Reinstall the MCP with the current signed app path: ./scripts/install-thisthat-mcp.sh --force --app-path <absolute path to ThisThat.app>";
      }
      return issue.detail;
    })
  };
}

async function launchCompanion(options = {}) {
  const appPath = options.app_path || APP_PATH;
  const appPathError = await validateAppPath(appPath);
  if (appPathError) {
    return {
      ok: false,
      error: "invalid_app_path",
      message: appPathError,
      method: "app_path",
      app_path: appPath
    };
  }

  return new Promise((resolve) => {
    const bundleID = options.bundle_id || BUNDLE_ID;
    const args = appPath ? [appPath] : ["-b", bundleID];
    const child = spawn(OPEN_BIN, args, {
      stdio: "ignore",
      detached: true
    });
    child.on("error", (error) => resolve({
      ok: false,
      error: error.message,
      method: appPath ? "app_path" : "bundle_id",
      app_path: appPath || undefined,
      bundle_id: appPath ? undefined : bundleID
    }));
    child.on("exit", (code) => resolve({
      ok: code === 0,
      exit_code: code,
      method: appPath ? "app_path" : "bundle_id",
      app_path: appPath || undefined,
      bundle_id: appPath ? undefined : bundleID
    }));
    child.unref();
  });
}

async function waitForBridge(timeoutMs = START_TIMEOUT_MS) {
  const startedAt = Date.now();
  let lastError = "";
  while (Date.now() - startedAt < timeoutMs) {
    try {
      const health = await callBridge("/health");
      if (health.ok) return health;
      lastError = health.error ?? "bridge returned not ok";
    } catch (error) {
      lastError = error.message;
    }
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  throw new Error(`ThisThat bridge did not become ready: ${lastError}`);
}

async function ensureCompanion() {
  try {
    return await callBridge("/health");
  } catch {
    const launch = await launchCompanion();
    if (!launch.ok) {
      throw new Error(`Companion launch failed during automatic recovery: ${JSON.stringify(launch)}`);
    }
    return await waitForBridge();
  }
}

async function imageContentFromObservation(observation, includeImage) {
  if (!includeImage) return [];
  const screenshots = Array.isArray(observation?.screens)
    ? observation.screens
    : [observation?.screenshot].filter(Boolean);

  const images = [];
  const seen = new Set();
  for (const screenshot of screenshots) {
    const screenshotPath = screenshot?.path;
    if (!screenshotPath || seen.has(screenshotPath)) continue;
    seen.add(screenshotPath);
    images.push(...await imageContentFromPath(screenshotPath, true));
  }
  return images;
}

async function imageContentFromAnnotatedObservation(observation, includeImage) {
  if (!includeImage) return [];
  const annotatedPath = observation?.annotated_screenshot?.path;
  if (annotatedPath) return imageContentFromPath(annotatedPath, true);
  return imageContentFromObservation(observation, true);
}

async function imageContentFromPath(path, includeImage) {
  if (!includeImage || !path) return [];
  try {
    const bytes = await readFile(path);
    if (!isSupportedImageBytes(bytes)) {
      return [textContent({
        ok: false,
        warning: "image_attachment_unavailable",
        path,
        error: "unsupported_or_corrupt_image_bytes",
        codex_usage: "The structured tool result is still usable, but the screenshot bytes could not be attached for native vision. Retry the visual tool to recapture pixels, or continue with returned observation_id, visual targets, OCR, and coordinate metadata."
      })];
    }
    return [{
      type: "image",
      data: bytes.toString("base64"),
      mimeType: detectImageMimeType(bytes, path)
    }];
  } catch (error) {
    return [textContent({
      ok: false,
      warning: "image_attachment_unavailable",
      path,
      error: error.message,
      codex_usage: "The structured tool result is still usable. Retry the visual tool with include_image true if pixels are required, or continue with returned observation_id, visual targets, OCR, and coordinate metadata."
    })];
  }
}

function isSupportedImageBytes(bytes) {
  return isPngBytes(bytes) || isJpegBytes(bytes);
}

function isPngBytes(bytes) {
  return bytes.length >= 8
    && bytes[0] === 0x89
    && bytes[1] === 0x50
    && bytes[2] === 0x4e
    && bytes[3] === 0x47
    && bytes[4] === 0x0d
    && bytes[5] === 0x0a
    && bytes[6] === 0x1a
    && bytes[7] === 0x0a;
}

function isJpegBytes(bytes) {
  return bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;
}

async function labelledImageContentFromPath(path, includeImage, label) {
  if (!includeImage || !path) return [];
  return [
    textContent({
      visual_attachment_label: label.label,
      observation_id: label.observation_id,
      role: label.role,
      row: label.row,
      column: label.column,
      source_rect_pixels: label.source_rect_pixels,
      image_size_pixels: label.image_size_pixels,
      codex_usage: label.codex_usage
    }),
    ...await imageContentFromPath(path, true)
  ];
}

function imageSizePixelsFromFrame(frame) {
  return frame?.image_size_pixels
    ?? frame?.screenshot?.image_size_pixels
    ?? frame?.crop?.image_size_pixels
    ?? frame?.grid_screenshot?.image_size_pixels
    ?? null;
}

function directVisualCoordinateContract(observationID, usage = null) {
  return {
    observation_id: observationID,
    screenshot_origin: "top_left",
    screenshot_units: "pixels",
    usage: usage ?? "Use x/y screenshot pixels with the matching observation_id. Before mutating the desktop, call validate_visual_action or act with dry_run."
  };
}

function directVisualAttachmentOrder(labelledContent) {
  return visualAttachmentOrderFromContent(labelledContent);
}

function attachDirectVisionHandoff(target, {
  mode,
  source,
  instruction,
  observationID,
  imageContent,
  includeImagesRequested = null,
  coordinateContract = null
}) {
  const attachmentOrder = directVisualAttachmentOrder(imageContent);
  target.codex_vision_handoff = codexVisionHandoff({
    mode,
    source,
    instruction,
    observationID,
    imageContent,
    attachmentOrder,
    attachmentBudget: {
      include_images: includeImagesRequested ?? imageContent.length > 0,
      attached_image_count: imageContent.filter((item) => item?.type === "image").length
    },
    coordinateContract
  });
}

async function labelledObservationImageContent(observation, includeImage, {
  label,
  role = "primary",
  annotated = false,
  codex_usage: codexUsage = null
}) {
  if (!includeImage) return [];
  const frames = Array.isArray(observation?.screens) && !annotated
    ? observation.screens
    : [annotated && observation?.annotated_screenshot ? observation.annotated_screenshot : observation?.screenshot].filter(Boolean);
  const content = [];
  const seen = new Set();
  frames.forEach((frame, index) => {
    const path = frame?.path ?? frame?.screenshot?.path;
    if (!path || seen.has(path)) return;
    seen.add(path);
    const frameObservationID = frame?.observation_id ?? observation?.observation_id;
    const frameLabel = frames.length > 1
      ? `${label} screen ${index + 1}${frame?.label ? ` (${frame.label})` : ""}`
      : label;
    content.push({
      frame,
      label: {
        label: frameLabel,
        role: frames.length > 1 ? "screen" : role,
        row: undefined,
        column: index,
        observation_id: frameObservationID,
        source_rect_pixels: frame?.source_rect_pixels,
        image_size_pixels: imageSizePixelsFromFrame(frame),
        codex_usage: codexUsage ?? "This image is a direct visual frame. Use the matching observation_id and screenshot pixels, then validate before acting."
      }
    });
  });

  const labelled = [];
  for (const entry of content) {
    labelled.push(...await labelledImageContentFromPath(entry.frame?.path ?? entry.frame?.screenshot?.path, true, entry.label));
  }

  if (labelled.length === 0) {
    return annotated
      ? imageContentFromAnnotatedObservation(observation, true)
      : imageContentFromObservation(observation, true);
  }
  return labelled;
}

async function sceneScanImageContent(primary, tileEntries, includePrimaryImage, includeTileImages, contactSheet = null, includeContactSheet = false) {
  const content = [];
  const primaryPath = primary?.annotated_screenshot?.path ?? primary?.screenshot?.path;
  const primaryObservationID = visualObservationID(primary);
  content.push(...await labelledImageContentFromPath(primaryPath, includePrimaryImage, {
    label: "visual_scene_scan primary frame",
    role: "primary",
    observation_id: primaryObservationID,
    image_size_pixels: primary?.screenshot?.image_size_pixels,
    codex_usage: "This image is the full source frame. Use primary-frame screenshot pixels with this observation_id for full-scene actions."
  }));

  if (includePrimaryImage && content.length === 0) {
    content.push(...await imageContentFromAnnotatedObservation(primary, true));
  }

  for (const tile of tileEntries) {
    const tilePath = tile?.path ?? tile?.screenshot?.path;
    const row = tile?.row;
    const column = tile?.column;
    content.push(...await labelledImageContentFromPath(tilePath, includeTileImages, {
      label: `visual_scene_scan tile r${row} c${column}`,
      role: "tile",
      row,
      column,
      observation_id: tile?.observation_id,
      source_rect_pixels: tile?.source_rect_pixels,
      image_size_pixels: tile?.image_size_pixels,
      codex_usage: "This image is a tile. Use tile-local pixels with this tile observation_id, or map back to the primary frame with source_rect_pixels."
    }));
  }

  const contactSheetPath = contactSheet?.path ?? contactSheet?.screenshot?.path;
  content.push(...await labelledImageContentFromPath(contactSheetPath, includeContactSheet, {
    label: "visual_scene_scan contact sheet",
    role: "contact_sheet",
    observation_id: primaryObservationID,
    image_size_pixels: contactSheet?.image_size_pixels,
    codex_usage: "This image is a labelled overview of the scene scan tiles. Use it to choose which tile image or ranked tile to inspect next; do not use contact-sheet pixels for desktop actions."
  }));

  return content;
}

async function visualBundlePrimaryImageContent(primary, includeImages) {
  const primaryPath = primary?.annotated_screenshot?.path ?? primary?.screenshot?.path;
  const observationID = visualObservationID(primary);
  const labelled = await labelledImageContentFromPath(primaryPath, includeImages, {
    label: "visual_inspection_bundle primary frame",
    role: "primary",
    observation_id: observationID,
    image_size_pixels: primary?.screenshot?.image_size_pixels,
    codex_usage: "This image is the primary visual-inspection frame. Use primary-frame screenshot pixels with this observation_id unless a crop or tile label says otherwise."
  });
  if (includeImages && labelled.length === 0) {
    return imageContentFromAnnotatedObservation(primary, true);
  }
  return labelled;
}

async function visualBundleGridImageContent(grid, includeImages, observationID, label = "visual_inspection_bundle coordinate grid") {
  return labelledImageContentFromPath(grid?.grid_screenshot?.path, includeImages, {
    label,
    role: "grid",
    observation_id: observationID,
    image_size_pixels: grid?.grid_screenshot?.image_size_pixels,
    codex_usage: "This image is the coordinate grid overlay for the primary visual-inspection frame. Read grid cells visually, then validate actions against the primary observation_id."
  });
}

async function visualBundleTileImageContent(tileEntries, includeImages, maxAttachedTileImages) {
  const content = [];
  const attachedTiles = tileEntries.slice(0, maxAttachedTileImages);
  for (const tile of attachedTiles) {
    const tilePath = tile?.path ?? tile?.screenshot?.path;
    const row = tile?.row;
    const column = tile?.column;
    content.push(...await labelledImageContentFromPath(tilePath, includeImages, {
      label: `visual_inspection_bundle tile r${row} c${column}`,
      role: "tile",
      row,
      column,
      observation_id: tile?.observation_id,
      source_rect_pixels: tile?.source_rect_pixels,
      image_size_pixels: tile?.image_size_pixels,
      codex_usage: "This image is a deep visual-inspection tile. Use tile-local pixels with this tile observation_id, or inspect the full tiles metadata for unattached tiles."
    }));
  }
  return content;
}

async function directTileImageContent(tileEntries, includeImages, maxAttachedTileImages = tileEntries.length) {
  const content = [];
  const attachedTiles = tileEntries.slice(0, Math.max(0, maxAttachedTileImages));
  for (const tile of attachedTiles) {
    const tilePath = tile?.path ?? tile?.screenshot?.path;
    const row = tile?.row;
    const column = tile?.column;
    content.push(...await labelledImageContentFromPath(tilePath, includeImages, {
      label: `tile_visual_observation tile r${row} c${column}`,
      role: "tile",
      row,
      column,
      observation_id: tile?.observation_id,
      source_rect_pixels: tile?.source_rect_pixels,
      image_size_pixels: tile?.image_size_pixels,
      codex_usage: "This image is a direct tile. Use tile-local pixels with this tile observation_id, or map back to the source frame with source_rect_pixels."
    }));
  }
  return content;
}

async function directTileContactSheetContent(contactSheet, includeContactSheet, observationID) {
  const contactSheetPath = contactSheet?.path ?? contactSheet?.screenshot?.path;
  return labelledImageContentFromPath(contactSheetPath, includeContactSheet, {
    label: "tile_visual_observation contact sheet",
    role: "contact_sheet",
    observation_id: observationID,
    image_size_pixels: contactSheet?.image_size_pixels,
    codex_usage: "This image is a labelled overview of raw observation tiles. Use its R/C badges and contact_sheet.tile_map to choose a tile; do not use contact-sheet pixels for desktop actions."
  });
}

function detectImageMimeType(bytes, path = "") {
  if (isPngBytes(bytes)) return "image/png";
  if (isJpegBytes(bytes)) return "image/jpeg";
  if (/\.png$/i.test(path)) return "image/png";
  if (/\.(jpe?g)$/i.test(path)) return "image/jpeg";
  return "image/jpeg";
}

function visualObservationID(payload) {
  return payload?.observation_id
    ?? payload?.screenshot?.observation_id
    ?? (Array.isArray(payload?.screens) ? payload.screens[0]?.observation_id : undefined);
}

async function bridgeVisualFrameForBundle(args, source) {
  if (source === "observation") {
    const observationID = args.observation_id;
    if (!observationID) {
      return { ok: false, error: "visual_inspection_bundle source=observation requires observation_id" };
    }
    const primary = {
      ok: true,
      observation_id: observationID,
      source: "observation",
      codex_visual_instruction: args.instruction,
      codex_usage: "This bundle enriches an existing cached observation without taking a new screenshot."
    };
    return hydrateCachedObservationPrimary(primary, observationID);
  }

  if (source === "target") {
    const observationID = args.observation_id;
    if (!observationID) {
      return { ok: false, error: "visual_inspection_bundle source=target requires observation_id" };
    }
    if (!args.target_id && !args.label) {
      return { ok: false, error: "visual_inspection_bundle source=target requires target_id or label" };
    }
    return callBridge("/target-frame", {
      method: "POST",
      body: {
        observation_id: observationID,
        target_id: args.target_id,
        label: args.label,
        padding: args.padding ?? 96,
        image_format: args.image_format,
        include_annotations: true
      }
    });
  }

  if (source === "crop") {
    const observationID = args.observation_id;
    if (!observationID) {
      return { ok: false, error: "visual_inspection_bundle source=crop requires observation_id" };
    }
    for (const key of ["x", "y", "width", "height"]) {
      if (typeof args[key] !== "number") {
        return { ok: false, error: `visual_inspection_bundle source=crop requires numeric ${key}` };
      }
    }
    return callBridge("/crop", {
      method: "POST",
      body: {
        observation_id: observationID,
        x: args.x,
        y: args.y,
        width: args.width,
        height: args.height,
        query: args.query,
        image_format: args.image_format,
        include_annotations: true
      }
    });
  }

  if (source === "pointer") {
    const observationID = args.observation_id;
    if (!observationID) {
      return { ok: false, error: "visual_inspection_bundle source=pointer requires observation_id" };
    }
    const pointer = await callBridge("/pointer", {
      method: "POST",
      body: { observation_id: observationID }
    });
    const point = pointer?.observation_point;
    const centerX = Number(point?.clamped_x ?? point?.x);
    const centerY = Number(point?.clamped_y ?? point?.y);
    if (!Number.isFinite(centerX) || !Number.isFinite(centerY)) {
      return {
        ok: false,
        source: "pointer",
        observation_id: observationID,
        pointer_status: pointer,
        error: "visual_inspection_bundle source=pointer could not map the pointer into the cached observation"
      };
    }
    const width = Math.max(1, Number(args.width ?? 240));
    const height = Math.max(1, Number(args.height ?? 240));
    const crop = await callBridge("/crop", {
      method: "POST",
      body: {
        observation_id: observationID,
        x: centerX - (width / 2),
        y: centerY - (height / 2),
        width,
        height,
        query: args.query,
        image_format: args.image_format,
        include_annotations: true
      }
    });
    crop.source = "pointer";
    crop.pointer_status = pointer;
    crop.pointer_crop = {
      source_observation_id: observationID,
      center_pixels: { x: centerX, y: centerY },
      requested_size_pixels: { width, height },
      usage: "Use this pointer-centered crop after hover/mouse movement to inspect tooltips, CAD handles, game state, canvas affordances, or photo details without manual crop math."
    };
    crop.codex_usage = "This pointer-centered crop is action-capable. Use its observation_id with OCR, target search, grid, dry-run validation, or crop-local act coordinates.";
    return crop;
  }

  if (source === "highlight") {
    return callBridge("/highlight-frame", {
      method: "POST",
      body: {
        margin: args.margin ?? 48,
        highlight_id: args.highlight_id,
        highlight_index: args.highlight_index,
        image_format: args.image_format,
        include_annotations: true
      }
    });
  }

  if (source === "window") {
    return callBridge("/window-frame", {
      method: "POST",
      body: {
        window_id: args.window_id,
        app: args.app,
        title: args.title,
        image_format: args.image_format,
        include_annotations: true
      }
    });
  }

  return callBridge("/observe", {
    method: "POST",
      body: {
        force_visual: true,
        include_all_screens: args.include_all_screens ?? false,
        image_format: args.image_format,
        include_annotations: true
      }
  });
}

async function hydrateCachedObservationPrimary(primary, observationID) {
  const inventory = await callBridge("/observations", {
    method: "POST",
    body: { limit: 100 }
  });
  const match = Array.isArray(inventory?.observations)
    ? inventory.observations.find((item) => item.observation_id === observationID)
    : null;
  if (!match?.path) {
    primary.observation_inventory = {
      ok: inventory?.ok === true,
      observation_count: inventory?.observation_count ?? 0,
      matched: false,
      warning: "cached_observation_image_unavailable",
      codex_usage: "The bundle can still use OCR, target search, grid, and tiles by observation_id, but the original cached screenshot path was not recovered."
    };
    return primary;
  }

  const screenshot = {
    observation_id: observationID,
    path: match.path,
    sha256: match.source_sha256,
    image_size_pixels: match.image_size_pixels,
    captured_at: match.captured_at,
    age_ms: match.age_ms
  };
  primary.screenshot = screenshot;
  primary.screens = [screenshot];
  primary.observation_inventory = {
    ok: inventory?.ok === true,
    observation_count: inventory?.observation_count ?? 0,
    matched: true,
    visual_target_summary: match.visual_target_summary,
    recommended_actions: match.recommended_actions
  };
  primary.codex_usage = "This bundle enriches an existing cached observation and reattaches its cached screenshot when available. Use workflow, target_search, OCR, grid, and tiles before asking for another screenshot.";
  return primary;
}

function visualBundleRecoveryPlan(args = {}, source = "desktop", primary = {}) {
  const instruction = args.instruction ?? primary.codex_visual_instruction ?? "inspect the current desktop";
  const steps = [];

  steps.push({
    tool: "list_visual_observations",
    reason: "Recover a still-retained cached observation_id before taking a new screenshot.",
    arguments: { limit: 10 }
  });

  if (source === "target" && args.observation_id && !args.target_id && !args.label) {
    steps.push({
      tool: "search_visual_targets",
      reason: "Find a target_id or label in the cached observation, then retry source=target.",
      arguments: {
        observation_id: args.observation_id,
        query: args.query ?? "",
        source: "any",
        max_results: 20
      }
    });
  }

  if (["observation", "target", "crop", "pointer"].includes(source)) {
    steps.push({
      tool: "visual_inspection_bundle",
      reason: "Capture a fresh visual bundle when the referenced observation is missing, expired, or incomplete.",
      arguments: {
        instruction,
        source: "desktop",
        query: args.query,
        detail_level: args.detail_level ?? "balanced",
        include_images: args.include_images ?? true
      }
    });
  }

  if (source === "window") {
    steps.push({
      tool: "list_windows",
      reason: "Refresh window ids/titles before retrying a focused window bundle.",
      arguments: {}
    });
  }

  if (source === "highlight") {
    steps.push({
      tool: "get_highlight_context",
      reason: "Check whether the user still has a painted focus highlight before retrying the highlighted visual bundle.",
      arguments: {}
    });
    steps.push({
      tool: "highlight_visual_frame",
      reason: "Capture the highlighted area directly when the bundled highlight inspection could not produce an observation.",
      arguments: {
        instruction,
        include_image: args.include_images ?? true,
        include_annotations: true,
        margin: args.margin ?? 48
      }
    });
  }

  steps.push({
    tool: "permission_preflight",
    reason: "If visual capture failed unexpectedly, verify the signed companion still has macOS screen and accessibility permissions.",
    arguments: {
      permissions: ["accessibility", "screen_recording", "screen_content"],
      open_settings: false,
      request_prompts: false
    }
  });

  return steps;
}

function cloneAction(action) {
  if (!action || typeof action !== "object") return null;
  return JSON.parse(JSON.stringify(action));
}

function highlightTextSelectionFromContext(context = {}) {
  const highlight = context.highlight ?? {};
  const selection = highlight.text_selection;
  if (!selection || typeof selection !== "object") return null;
  const selectedText = typeof selection.selected_text === "string" ? selection.selected_text : "";
  const rangeLocation = Number(selection.selected_text_range_location);
  const rangeLength = Number(selection.selected_text_range_length);
  return {
    has_selected_text: selectedText.length > 0,
    selected_text_length: selectedText.length,
    selected_text_preview: selectedText.length > 120 ? `${selectedText.slice(0, 120)}...` : selectedText,
    source: selection.source ?? null,
    focused_element_role: selection.focused_element_role ?? null,
    range_known: Number.isFinite(rangeLocation) && rangeLocation >= 0 && Number.isFinite(rangeLength) && rangeLength >= 0,
    selected_text_range_location: Number.isFinite(rangeLocation) ? rangeLocation : null,
    selected_text_range_length: Number.isFinite(rangeLength) ? rangeLength : null
  };
}

function highlightTextWorkflow(context = {}) {
  const selection = highlightTextSelectionFromContext(context);
  if (!selection?.has_selected_text) return null;
  return {
    status: "text_selection_ready",
    selection,
    safe_edit_contract: [
      "Use target_context:\"current_highlight\" for replace, rewrite, delete, or formatting tasks that refer to the painted highlighted text.",
      "Do not click inside the highlighted text before typing; clicking can collapse or move the selected range.",
      "Use dry_run:true first when the task is ambiguous or when another app/window may have taken focus."
    ],
    recommended_actions: {
      dry_run_replacement_binding: {
        tool: "act",
        reason: "Prove the saved highlighted text range can be armed without mutating text.",
        arguments: {
          action: "type_text",
          target_context: "current_highlight",
          text: "",
          dry_run: true
        }
      },
      replace_highlighted_text: {
        tool: "act",
        reason: "Replace the saved highlighted text range without clicking first.",
        arguments: {
          action: "type_text",
          target_context: "current_highlight",
          text: "<replacement text>"
        }
      },
      delete_highlighted_text: {
        tool: "act",
        reason: "Delete the saved highlighted text range without clicking first.",
        arguments: {
          action: "press_key",
          target_context: "current_highlight",
          key: "delete"
        }
      }
    },
    codex_usage: "For highlighted-text edit tasks, use highlight_text_workflow.recommended_actions instead of clicking the screen. Replace the placeholder text with the user-requested replacement before executing."
  };
}

function enrichHighlightContext(context = {}) {
  const enriched = { ...context };
  if (enriched.has_highlight !== true || !enriched.highlight) {
    enriched.codex_usage = "No painted highlight is currently available. If the user says 'this area' or 'the highlighted part', ask them to paint the region again or use observe_desktop/visual_inspection_bundle to establish fresh context before acting.";
    enriched.recommended_next_steps = [
      {
        tool: "observe_desktop",
        reason: "Recover current desktop context while waiting for the user to paint a new highlight.",
        arguments: { force_visual: true, include_image: false }
      }
    ];
    return enriched;
  }

  const highlight = enriched.highlight;
  const isStale = highlight.is_stale === true;
  const historyCount = enriched.highlight_history?.count ?? enriched.highlights?.length ?? 1;
  enriched.codex_usage = isStale
    ? "The painted highlight is stale. Do not treat phrases like 'this area' as action-ready until the user confirms it still applies or repaints the highlight; use visual tools only for recovery or inspection."
    : "The painted highlight is fresh. Treat phrases like 'this area', 'this line', or 'the highlighted part' as referring to this highlight; call highlight_visual_frame before visual actions when pixels matter.";
  if (historyCount > 1) {
    enriched.codex_usage += ` The companion has ${historyCount} saved highlights, newest-first; use highlights[] to reason about multiple painted areas and pass highlight_id or highlight_index to highlight_visual_frame for a specific region.`;
  }
  enriched.recommended_next_steps = isStale
    ? [
        {
          tool: "observe_desktop",
          reason: "Refresh surrounding desktop context before acting on a stale highlight.",
          arguments: { force_visual: true, include_image: false }
        },
        {
          tool: "highlight_visual_frame",
          reason: "Inspect the stale highlight only if the user confirms it still refers to the intended target.",
          arguments: { instruction: "inspect the previously painted highlight", include_image: true, include_annotations: true, image_format: "png" }
        }
      ]
    : [
        {
          tool: "highlight_visual_frame",
          reason: "Capture the user's fresh painted focus region before acting on visual or text context.",
          arguments: { instruction: "inspect the user's painted highlight", include_image: true, include_annotations: true, image_format: "png" }
        }
      ];
  const textWorkflow = highlightTextWorkflow(enriched);
  if (textWorkflow) {
    enriched.highlight_text_workflow = textWorkflow;
    enriched.codex_usage += " If the task is to replace, rewrite, delete, or format the highlighted text, use highlight_text_workflow and target_context:\"current_highlight\" instead of clicking first.";
  }
  return enriched;
}

function highlightFrameRecoveryPlan(args = {}, observation = {}) {
  return [
    {
      tool: "get_highlight_context",
      reason: "Check whether a painted focus highlight exists and whether it is fresh before retrying highlight_visual_frame.",
      arguments: {}
    },
    {
      tool: "observe_desktop",
      reason: "Recover current desktop and window context while waiting for the user to paint or refresh the highlight.",
      arguments: { force_visual: true, include_image: false }
    },
    {
      tool: "visual_inspection_bundle",
      reason: "If the user intended a visible region but no highlight exists, establish a fresh visual packet before choosing coordinates.",
      arguments: {
        instruction: args.instruction ?? "inspect current desktop context after missing highlight",
        source: "desktop",
        detail_level: "balanced",
        include_images: args.include_image ?? true,
        image_format: resolvedVisualImageFormat(args) ?? undefined
      }
    },
    {
      tool: "permission_preflight",
      reason: "If a highlight exists but the crop failed, verify screen capture and accessibility permissions for the signed companion.",
      arguments: {
        permissions: ["accessibility", "screen_recording", "screen_content"],
        request_prompts: false,
        open_settings: false
      }
    }
  ].map((step) => {
    const cleanedArguments = Object.fromEntries(
      Object.entries(step.arguments ?? {}).filter(([, value]) => value !== undefined)
    );
    return { ...step, arguments: cleanedArguments };
  });
}

function windowFrameRecoveryPlan(args = {}, observation = {}) {
  const imageFormat = resolvedVisualImageFormat(args, args.instruction ?? args.app ?? args.title);
  return [
    {
      tool: "list_windows",
      reason: "Refresh visible window ids, app names, and titles before retrying focused window capture.",
      arguments: {}
    },
    {
      tool: "activate_window",
      reason: "Bring the intended app/window forward after refreshing ids, then recapture a focused window frame.",
      arguments: {
        window_id: args.window_id,
        app: args.app,
        title: args.title,
        wait_ms: 300
      }
    },
    {
      tool: "window_visual_frame",
      reason: "Retry focused visual capture with the refreshed window id or app/title.",
      arguments: {
        instruction: args.instruction ?? "recapture focused window visual context",
        window_id: args.window_id,
        app: args.app,
        title: args.title,
        include_image: args.include_image ?? true,
        include_annotations: args.include_annotations ?? false,
        image_format: imageFormat
      }
    },
    {
      tool: "visual_grounding_frame",
      reason: "Fall back to a fresh full visual frame if the window disappeared, moved displays, or cannot be captured directly.",
      arguments: {
        instruction: args.instruction ?? "recover visual context after focused window capture failed",
        include_image: true,
        include_all_screens: true,
        image_format: imageFormat
      }
    },
    {
      tool: "permission_preflight",
      reason: "If no windows can be captured, verify screen capture and accessibility permissions for the signed companion.",
      arguments: {
        permissions: ["accessibility", "screen_recording", "screen_content"],
        request_prompts: false,
        open_settings: false
      }
    }
  ].map((step) => {
    const cleanedArguments = Object.fromEntries(
      Object.entries(step.arguments ?? {}).filter(([, value]) => value !== undefined)
    );
    return { ...step, arguments: cleanedArguments };
  });
}

function desktopVisualFrameRecoveryPlan(args = {}, mode = "visual_grounding_frame") {
  const imageFormat = resolvedVisualImageFormat(args, args.instruction ?? args.query);
  const retryTool = mode === "annotated_visual_frame" ? "annotated_visual_frame" : "visual_grounding_frame";
  return [
    {
      tool: "permission_preflight",
      reason: "Verify Screen Recording, Screen Content, and Accessibility permissions before retrying desktop visual capture.",
      arguments: {
        permissions: ["accessibility", "screen_recording", "screen_content"],
        request_prompts: false,
        open_settings: false
      }
    },
    {
      tool: "list_windows",
      reason: "Check whether a focused app/window target is available so Codex can reduce full-desktop visual noise.",
      arguments: {}
    },
    {
      tool: retryTool,
      reason: "Retry desktop capture after permission or transient ScreenCaptureKit issues are resolved.",
      arguments: {
        instruction: args.instruction ?? "retry desktop visual capture",
        include_image: args.include_image ?? true,
        include_all_screens: args.include_all_screens ?? true,
        image_format: imageFormat
      }
    },
    {
      tool: "bridge_diagnostics",
      reason: "Inspect recent bridge failures and cached visual recovery before trying another desktop capture.",
      arguments: { limit: 50, include_visual_image: true }
    }
  ].map((step) => {
    const cleanedArguments = Object.fromEntries(
      Object.entries(step.arguments ?? {}).filter(([, value]) => value !== undefined)
    );
    return { ...step, arguments: cleanedArguments };
  });
}

function postActionObservationRecoveryPlan(args = {}, result = {}) {
  const imageFormat = args.observe_after_image_format
    ?? resolvedVisualImageFormat(args, args.semantic_intent ?? args.label ?? args.app);
  const steps = [];
  if (args.observation_id) {
    steps.push({
      tool: "wait_for_visual_change",
      reason: "Verify the action from the baseline observation even though the immediate post-action capture was unavailable.",
      arguments: {
        observation_id: args.observation_id,
        timeout_ms: 5000,
        interval_ms: 250,
        include_observation: true,
        include_observation_on_timeout: true,
        image_format: imageFormat
      }
    });
  }
  steps.push({
    tool: "visual_grounding_frame",
    reason: "Capture a fresh action-capable visual frame before planning another desktop mutation.",
    arguments: {
      instruction: args.semantic_intent ?? `verify ${args.action ?? "desktop action"} after missing post-action capture`,
      include_image: true,
      include_all_screens: args.observe_after_all_screens ?? false,
      image_format: imageFormat
    }
  });
  steps.push({
    tool: "bridge_diagnostics",
    reason: "Inspect recent bridge and visual capture failures before retrying another action.",
    arguments: { limit: 50, include_visual_image: true }
  });
  steps.push({
    tool: "permission_preflight",
    reason: "If post-action capture failed, verify Screen Recording, Screen Content, and Accessibility permissions.",
    arguments: {
      permissions: ["accessibility", "screen_recording", "screen_content"],
      request_prompts: false,
      open_settings: false
    }
  });
  return steps.map((step) => {
    const cleanedArguments = Object.fromEntries(
      Object.entries(step.arguments ?? {}).filter(([, value]) => value !== undefined)
    );
    return { ...step, arguments: cleanedArguments };
  });
}

function actionPayloadFromCandidate(candidate) {
  const preferred = cloneAction(candidate?.preferred_action);
  const args = preferred?.arguments;
  if (!args || typeof args !== "object") return null;
  return args;
}

function visualActionVerificationPlan(actionPayload, fallbackObservationID) {
  if (!actionPayload || typeof actionPayload !== "object") return null;
  const baselineObservationID = actionPayload.observation_id ?? fallbackObservationID;
  const executeArguments = {
    ...actionPayload,
    observe_after: true,
    observe_after_visual: true
  };
  const waitArguments = {
    observation_id: baselineObservationID,
    timeout_ms: 5000,
    interval_ms: 250,
    include_observation: true,
    include_observation_on_timeout: true,
    include_annotations: true
  };
  return {
    execute_action: {
      tool: "act",
      arguments: executeArguments
    },
    verify_change_action: baselineObservationID
      ? {
          tool: "wait_for_visual_change",
          arguments: waitArguments
        }
      : null,
    diff_followup_template: {
      tool: "diff_visual_observations",
      arguments: {
        baseline_observation_id: baselineObservationID ?? "<baseline_observation_id>",
        current_observation_id: "<observation_id_from_execute_or_wait>",
        include_crops: true
      }
    },
    usage: "Execute with observe_after_visual, then call wait_for_visual_change against the baseline observation. If it changes, use diff_visual_observations to localize the next visual region."
  };
}

function visualCandidateSummary(kind, candidate) {
  if (!candidate || typeof candidate !== "object") return null;
  const actionPayload = actionPayloadFromCandidate(candidate);
  const rawScore = Number(candidate.match_score ?? candidate.confidence ?? 0);
  return {
    kind,
    id: candidate.id,
    label: candidate.label ?? candidate.text ?? "",
    source: candidate.source ?? kind,
    score: Number.isFinite(rawScore) ? rawScore : 0,
    confidence: candidate.confidence ?? null,
    bbox_pixels: candidate.bbox_pixels ?? null,
    center_pixels: candidate.center_pixels ?? null,
    preferred_action: cloneAction(candidate.preferred_action),
    crop_action: cloneAction(candidate.crop_action),
    validation_action: actionPayload
      ? {
          tool: "validate_visual_action",
          arguments: { action_payload: actionPayload }
        }
      : null
  };
}

function visualCandidateActionKey(candidate) {
  const args = candidate?.preferred_action?.arguments;
  if (!args || typeof args !== "object") return "";
  return JSON.stringify({
    action: args.action,
    observation_id: args.observation_id,
    label: args.label,
    x: args.x,
    y: args.y,
    global_x: args.global_x,
    global_y: args.global_y
  });
}

function sortVisualCandidates(candidates) {
  return candidates
    .filter(Boolean)
    .sort((lhs, rhs) => {
      const lhsScore = Number(lhs.score ?? 0);
      const rhsScore = Number(rhs.score ?? 0);
      if (lhsScore !== rhsScore) return rhsScore - lhsScore;
      const lhsHasAction = lhs.preferred_action ? 1 : 0;
      const rhsHasAction = rhs.preferred_action ? 1 : 0;
      if (lhsHasAction !== rhsHasAction) return rhsHasAction - lhsHasAction;
      return String(lhs.label ?? "").localeCompare(String(rhs.label ?? ""));
    });
}

function visualDecisionPlan(bundle) {
  const capturePolicy = bundle.capture_policy ?? null;
  const targetMatches = Array.isArray(bundle.enrichments?.target_search?.matches)
    ? bundle.enrichments.target_search.matches
    : [];
  const textBlocks = Array.isArray(bundle.enrichments?.ocr?.text_blocks)
    ? bundle.enrichments.ocr.text_blocks
    : [];
  const candidates = sortVisualCandidates([
    ...targetMatches.map((target) => visualCandidateSummary("target", target)),
    ...textBlocks.map((block) => visualCandidateSummary("ocr_text", block))
  ]);
  const bestCandidate = candidates[0] ?? null;
  const secondCandidate = candidates[1] ?? null;
  const ambiguityThreshold = Math.max(2, Math.abs(Number(bestCandidate?.score ?? 0)) * 0.1);
  const ambiguous = Boolean(bestCandidate && secondCandidate)
    && Math.abs(Number(bestCandidate.score ?? 0) - Number(secondCandidate.score ?? 0)) <= ambiguityThreshold
    && visualCandidateActionKey(bestCandidate) !== visualCandidateActionKey(secondCandidate);
  const recommendedNextSteps = [];
  const verificationPlan = visualActionVerificationPlan(
    actionPayloadFromCandidate(bestCandidate),
    bundle.observation_id
  );

  if (ambiguous) {
    for (const candidate of candidates.slice(0, 3)) {
      if (!candidate?.crop_action) continue;
      recommendedNextSteps.push({
        tool: candidate.crop_action.tool ?? "crop_visual_observation",
        reason: `Inspect ambiguous candidate "${candidate.label || candidate.id || "unnamed"}" before choosing an action.`,
        arguments: argumentsWithCapturePolicy(candidate.crop_action.arguments ?? {}, capturePolicy)
      });
    }
    recommendedNextSteps.push({
      tool: "coordinate_grid_frame",
      reason: "Candidates are too close to choose safely from local ranking alone; use the grid or a tighter crop to disambiguate.",
      arguments: {
        observation_id: bundle.observation_id,
        rows: 8,
        columns: 12
      }
    });
  } else if (bestCandidate?.crop_action) {
    recommendedNextSteps.push({
      tool: bestCandidate.crop_action.tool ?? "crop_visual_observation",
      reason: "Inspect the best candidate in a focused crop before acting if the image is dense, ambiguous, or visually important.",
      arguments: argumentsWithCapturePolicy(bestCandidate.crop_action.arguments ?? {}, capturePolicy)
    });
  }

  if (bestCandidate?.validation_action) {
    recommendedNextSteps.push({
      tool: "validate_visual_action",
      reason: ambiguous
        ? "Only dry-run after resolving which ambiguous candidate is correct."
        : "Dry-run the best candidate action before mutating the desktop.",
      arguments: bestCandidate.validation_action.arguments
    });
  }

  if (!ambiguous && bestCandidate?.preferred_action) {
    recommendedNextSteps.push({
      tool: bestCandidate.preferred_action.tool ?? "act",
      reason: "Execute with post-action visual observation only after inspecting/validating the candidate and confirming it matches the requested visual target.",
      arguments: verificationPlan?.execute_action?.arguments ?? bestCandidate.preferred_action.arguments ?? {}
    });
    if (verificationPlan?.verify_change_action) {
      recommendedNextSteps.push({
        tool: "wait_for_visual_change",
        reason: "Verify the visual app actually changed after execution before planning the next step.",
        arguments: verificationPlan.verify_change_action.arguments
      });
    }
  }

  if (!bestCandidate) {
    recommendedNextSteps.push({
      tool: "coordinate_grid_frame",
      reason: "No strong OCR/target candidate was found; use the grid to choose explicit screenshot coordinates.",
      arguments: {
        observation_id: bundle.observation_id,
        rows: 8,
        columns: 12
      }
    });
    recommendedNextSteps.push({
      tool: "tile_visual_observation",
      reason: "Use tiles for games, CAD, photos, or dense canvas regions where full-frame detail is too coarse.",
      arguments: argumentsWithCapturePolicy({
        observation_id: bundle.observation_id,
        rows: 2,
        columns: 2,
        overlap_pixels: 48
      }, capturePolicy)
    });
  }

  return {
    status: bestCandidate ? (ambiguous ? "ambiguous_candidates" : "candidate_ready") : "needs_visual_localization",
    best_candidate: bestCandidate,
    competing_candidates: ambiguous ? candidates.slice(0, 3) : [],
    ambiguity_threshold: bestCandidate ? ambiguityThreshold : null,
    verification_plan: !ambiguous ? verificationPlan : null,
    alternate_candidate_count: Math.max(0, candidates.length - (bestCandidate ? 1 : 0)),
    candidate_sources: {
      target_match_count: targetMatches.length,
      ocr_text_block_count: textBlocks.length
    },
    recommended_next_steps: recommendedNextSteps,
    usage: ambiguous
      ? "Multiple candidates are close enough that Codex should inspect crops or grid coordinates before choosing. Do not execute the preferred action until the visual target is disambiguated."
      : bestCandidate
      ? "Use this plan to crop/validate before acting. It is a visual decision aid, not permission to skip checking the image."
      : "No strong local candidate was found. Use grid/tiles/crops to localize the visual target before acting."
  };
}

function parseVisualAttachmentLabel(item) {
  if (item?.type !== "text" || !item.text?.includes?.("visual_attachment_label")) return null;
  try {
    const parsed = JSON.parse(item.text);
    if (!parsed.visual_attachment_label) return null;
    return {
      label: parsed.visual_attachment_label,
      role: parsed.role,
      row: parsed.row,
      column: parsed.column,
      observation_id: parsed.observation_id,
      source_rect_pixels: parsed.source_rect_pixels,
      image_size_pixels: parsed.image_size_pixels
    };
  } catch {
    return null;
  }
}

function visualAttachmentLabelsFromContent(content = []) {
  const labels = [];
  for (const item of content) {
    const label = parseVisualAttachmentLabel(item);
    if (label) labels.push(label);
  }
  return labels;
}

function visualAttachmentOrderFromContent(content = []) {
  const order = [];
  let current = null;
  for (const item of content) {
    const label = parseVisualAttachmentLabel(item);
    if (label) {
      if (current) order.push(current);
      current = { ...label, image_attached: false };
      continue;
    }
    if (item?.type === "image" && current) {
      current.image_attached = true;
    }
  }
  if (current) order.push(current);
  return order;
}

function visualAttachmentKey(entry = {}) {
  return [
    entry.label ?? "",
    entry.role ?? "",
    entry.observation_id ?? "",
    entry.row ?? "",
    entry.column ?? ""
  ].join("\u0000");
}

function reconcileAttachmentOrder(requestedOrder = [], imageContent = []) {
  const observedOrder = visualAttachmentOrderFromContent(imageContent);
  if (requestedOrder.length === 0) return observedOrder;

  const observedByKey = new Map(observedOrder.map((entry) => [visualAttachmentKey(entry), entry]));
  return requestedOrder.map((entry) => {
    const observed = observedByKey.get(visualAttachmentKey(entry));
    return {
      ...entry,
      ...(observed ?? {}),
      image_attached: observed ? observed.image_attached : false
    };
  });
}

function attachedObservationIDsFromOrder(order = [], role = null) {
  return new Set(order
    .filter((entry) => entry?.image_attached === true && (!role || entry.role === role) && entry.observation_id)
    .map((entry) => entry.observation_id));
}

function imageAttachmentWarningCount(content = []) {
  let count = 0;
  for (const item of content) {
    if (item?.type !== "text" || typeof item.text !== "string") continue;
    try {
      const parsed = JSON.parse(item.text);
      if (parsed?.warning === "image_attachment_unavailable") count += 1;
    } catch {
      // Non-JSON text content is ignored.
    }
  }
  return count;
}

function imageDeliveryStatus({ includeImagesRequested, requestedImageCount, imageCount, warningCount }) {
  if (!includeImagesRequested) return "not_requested";
  if (requestedImageCount === 0 && imageCount === 0 && warningCount === 0) return "no_image_path";
  if (imageCount === requestedImageCount && warningCount === 0) return "complete";
  if (imageCount > 0) return "partial";
  return "unavailable";
}

function normalizedAttachmentBudget(attachmentBudget, {
  imageContent,
  attachmentOrder,
  imageCount
}) {
  const warningCount = imageAttachmentWarningCount(imageContent);
  const requestedImageCount = attachmentBudget?.requested_image_count
    ?? attachmentOrder.length
    ?? imageCount;
  const includeImagesRequested = attachmentBudget?.include_images_requested
    ?? attachmentBudget?.include_images
    ?? (requestedImageCount > 0 || imageCount > 0);

  return {
    ...(attachmentBudget ?? {}),
    include_images_requested: Boolean(includeImagesRequested),
    requested_image_count: requestedImageCount,
    actual_attached_image_count: imageCount,
    attached_image_count: imageCount,
    image_attachment_warning_count: warningCount,
    image_delivery_status: imageDeliveryStatus({
      includeImagesRequested: Boolean(includeImagesRequested),
      requestedImageCount,
      imageCount,
      warningCount
    })
  };
}

function visualDeliveryRecoveryPlan({
  imageDeliveryStatus,
  observationID,
  mode,
  source,
  instruction
}) {
  if (["complete", "not_requested"].includes(imageDeliveryStatus)) return null;
  const steps = [];
  if (observationID) {
    steps.push({
      tool: "visual_workflow_status",
      reason: "Recover from incomplete image delivery using cached visual metadata before asking for another screenshot.",
      arguments: { observation_id: observationID }
    });
    steps.push({
      tool: "list_visual_observations",
      reason: "Inspect cached visual frames and choose a usable observation if this handoff has missing image attachments.",
      arguments: {}
    });
  }
  steps.push({
    tool: "visual_grounding_frame",
    reason: "Recapture pixels because the requested MCP image attachment was not fully delivered.",
    arguments: {
      instruction: instruction ?? `retry ${mode ?? "desktop"} visual capture`,
      include_image: true,
      include_all_screens: true,
      image_format: "png"
    }
  });
  steps.push({
    tool: "bridge_diagnostics",
    reason: "Inspect recent screenshot attachment failures and cached visual recovery state.",
    arguments: { limit: 50, include_visual_image: true }
  });
  return {
    ok: false,
    reason: `image_delivery_${imageDeliveryStatus}`,
    codex_usage: "Do not claim to have visually inspected missing or partially delivered pixels. Use structured targets/OCR only for low-risk reasoning, or run recommended_next_steps to recover image content before visual decisions or desktop mutation.",
    recommended_next_steps: steps
  };
}

function codexVisionHandoff({
  mode,
  source,
  instruction,
  observationID,
  imageContent,
  attachmentOrder = [],
  attachmentBudget = null,
  coordinateContract = null
}) {
  const imageCount = imageContent.filter((item) => item?.type === "image").length;
  const reconciledAttachmentOrder = reconcileAttachmentOrder(attachmentOrder, imageContent);
  const normalizedBudget = normalizedAttachmentBudget(attachmentBudget, {
    imageContent,
    attachmentOrder: reconciledAttachmentOrder,
    imageCount
  });
  const imageDeliveryStatus = normalizedBudget.image_delivery_status;
  const deliveryRecovery = visualDeliveryRecoveryPlan({
    imageDeliveryStatus,
    observationID,
    mode,
    source,
    instruction
  });
  const orderedAttachments = reconciledAttachmentOrder.map((entry) => ({
      label: entry.label,
      role: entry.role,
      row: entry.row,
      column: entry.column,
      observation_id: entry.observation_id,
      source_rect_pixels: entry.source_rect_pixels,
      image_size_pixels: entry.image_size_pixels,
      image_attached: entry.image_attached
    }));
  const labelledAttachments = orderedAttachments;

  return {
    native_vision_provider: "Codex/ChatGPT via MCP image content",
    external_vision_model_required: false,
    mode,
    source,
    instruction,
    observation_id: observationID,
    attached_image_count: imageCount,
    labelled_attachments: labelledAttachments,
    attachment_order: orderedAttachments,
    attachment_budget: normalizedBudget,
    coordinate_contract: coordinateContract,
    recommended_read_order: [
      "Inspect attached MCP image content first using Codex/ChatGPT native vision.",
      "Map each image to observation_id, row/column, or source_rect_pixels using labelled_attachments and attachment_order, and treat image_attached false as unavailable pixels.",
      "Use OCR, target_search, grid, and tile metadata to choose exact screenshot pixels.",
      "Before any mutation, call validate_visual_action or act with dry_run using the matching observation_id."
    ],
    visual_delivery_recovery: deliveryRecovery,
    codex_usage: deliveryRecovery
      ? `This packet is not fully ready for Codex native vision because image_delivery_status is ${imageDeliveryStatus}. Do not call an external visual model; recover MCP image content or rely only on structured metadata for low-risk reasoning.`
      : "This packet is ready for Codex native vision. Do not call an external visual model; use the attached MCP images plus structured coordinates and validation steps."
  };
}

async function enrichVisualInspectionBundle(args) {
  const source = args.source ?? "desktop";
  const instruction = args.instruction ?? `inspect ${source} visual context`;
  const visualArgs = withResolvedVisualImageFormat(args, instruction);
  const detailLevel = args.detail_level ?? "balanced";
  const maxResults = Math.max(1, Math.min(args.max_results ?? 30, 100));
  const includeImages = args.include_images ?? true;
  const primary = await bridgeVisualFrameForBundle(visualArgs, source);
  primary.codex_visual_instruction = instruction;
  primary.codex_usage = source === "observation"
    ? "This is an enriched visual packet for an existing cached frame. Use workflow, target_search, OCR, grid, and tiles before asking for another screenshot."
    : source === "crop"
      ? "This is an enriched visual packet for a crop rectangle. Use crop-local target_search, OCR, grid, and tiles before recapturing the full desktop."
      : source === "pointer"
        ? "This is an enriched visual packet centered on the current pointer inside a cached frame. Use it after hover or mouse movement to inspect dense visual UI without manual crop math."
        : source === "highlight"
          ? "This is an enriched visual packet for the user's painted highlight. Treat it as the user's current focus region; inspect the crop before expanding to full desktop context."
          : source === "window"
            ? "This is an enriched visual packet for one focused app window. Use it to avoid noisy full-desktop context while preserving window-local target actions."
            : "This is a multi-modal visual packet. Inspect the image first, then use target_search/OCR/grid/tiles to choose precise actions without reflexively taking another screenshot.";

  const observationID = visualObservationID(primary);
  if (primary.ok === false || !observationID) {
    const recovery = visualBundleRecoveryPlan(args, source, primary);
    return {
      bundle: {
        ok: false,
        source,
        instruction,
        primary,
        error: primary.error ?? "visual_inspection_bundle could not resolve an observation_id",
        recommended_next_steps: recovery,
        codex_usage: "Use recommended_next_steps to recover a cached observation, refresh target/window ids, capture a fresh bundle, or verify permissions before retrying this visual inspection."
      },
      images: await imageContentFromAnnotatedObservation(primary, includeImages)
    };
  }

  const bundle = {
    ok: true,
    source,
    detail_level: detailLevel,
    instruction,
    query: args.query ?? "",
    capture_policy: visualCapturePolicy(args, instruction),
    observation_id: observationID,
    primary,
    enrichments: {},
    recommended_sequence: [
      "Inspect the primary or annotated image.",
      "Use target_search matches or OCR blocks when a semantic target is available.",
      "Use coordinate_grid when the target is visually obvious but not detected.",
      "Use tiles or crops only for dense regions that need closer inspection.",
      "Before mutating the desktop, call validate_visual_action or act with dry_run."
    ],
    coordinate_contract: {
      observation_id: observationID,
      screenshot_origin: "top_left",
      screenshot_units: "pixels",
      usage: "All preferred actions in this bundle use cached observation coordinates unless a tile/crop-specific observation_id is returned."
    }
  };

  const primaryImages = await visualBundlePrimaryImageContent(primary, includeImages);
  const images = [...primaryImages];

  const [workflow, text, targets] = await Promise.all([
    callBridge("/visual-workflow", {
      method: "POST",
      body: {
        observation_id: observationID,
        query: args.query,
        instruction
      }
    }),
    callBridge("/visual-text", {
      method: "POST",
      body: {
        observation_id: observationID,
        query: args.query,
        minimum_confidence: 0.35,
        max_results: maxResults
      }
    }),
    callBridge("/visual-targets/search", {
      method: "POST",
      body: {
        observation_id: observationID,
        query: args.query,
        source: "any",
        minimum_score: 0,
        max_results: maxResults
      }
    })
  ]);

  bundle.enrichments.workflow = workflow;
  bundle.enrichments.ocr = text;
  bundle.enrichments.target_search = targets;

  if (detailLevel === "balanced" || detailLevel === "deep") {
    const grid = await callBridge("/visual-grid", {
      method: "POST",
      body: {
        observation_id: observationID,
        rows: args.rows ?? 8,
        columns: args.columns ?? 12,
        label_every: 2
      }
    });
    bundle.enrichments.coordinate_grid = grid;
    images.push(...await visualBundleGridImageContent(grid, includeImages, observationID));
  }

  if (detailLevel === "deep") {
    const tileRows = boundedInteger(args.tile_rows, 2, 1, 6);
    const tileColumns = boundedInteger(args.tile_columns, 2, 1, 6);
    const tiles = await callBridge("/tiles", {
      method: "POST",
      body: {
        observation_id: observationID,
        rows: tileRows,
        columns: tileColumns,
        image_format: visualArgs.image_format,
        overlap_pixels: 64
      }
    });
    const tileEntries = Array.isArray(tiles?.tiles) ? tiles.tiles : [];
    const maxAttachedTileImages = boundedInteger(args.max_attached_tile_images, tileEntries.length, 0, 36);
    const attachedTileEntries = selectVisualBundleAttachedTiles(tileEntries, maxAttachedTileImages);
    const attachedTileIDs = new Set(attachedTileEntries.map((tile) => tile.observation_id));
    bundle.enrichments.tiles = {
      ...tiles,
      tiles: tileEntries.map((tile) => ({
        ...tile,
        visual_saliency_score: visualSaliencyScore(tile),
        image_attached: attachedTileIDs.has(tile.observation_id)
      })),
      attachment_budget: {
        include_images: includeImages,
        max_attached_tile_images: maxAttachedTileImages,
        attached_tile_count: attachedTileEntries.length,
        tile_count: tileEntries.length,
        selection: "visual_saliency_first",
        ranking_signals: ["visual_saliency_score"]
      }
    };
    images.push(...await visualBundleTileImageContent(attachedTileEntries, includeImages, attachedTileEntries.length));
  }

  const capturePolicy = bundle.capture_policy ?? visualCapturePolicy(args, instruction);
  bundle.visual_decision = visualDecisionPlan(bundle);
  bundle.recommended_next_steps = [
    ...bundle.visual_decision.recommended_next_steps,
    ...recommendedStepsWithCapturePolicy(workflow?.recommended_next_steps?.slice(0, 4) ?? [], capturePolicy)
  ];
  bundle.codex_usage = "Use visual_decision first: crop or validate its best candidate, then execute only after the attached image supports the action. Fall back to grid/tiles when visual_decision.status is needs_visual_localization.";
  const requestedAttachmentOrder = [
    {
      label: "visual_inspection_bundle primary frame",
      role: "primary",
      observation_id: observationID,
      image_attached: includeImages
    },
    ...(bundle.enrichments.coordinate_grid ? [{
      label: "visual_inspection_bundle coordinate grid",
      role: "grid",
      observation_id: observationID,
      image_attached: includeImages
    }] : []),
    ...((bundle.enrichments.tiles?.tiles ?? []).map((tile) => ({
      label: `visual_inspection_bundle tile r${tile.row} c${tile.column}`,
      role: "tile",
      row: tile.row,
      column: tile.column,
      observation_id: tile.observation_id,
      source_rect_pixels: tile.source_rect_pixels,
      image_attached: Boolean(tile.image_attached)
    })))
  ];
  const actualAttachmentOrder = reconcileAttachmentOrder(requestedAttachmentOrder, images);
  if (bundle.enrichments.tiles?.tiles) {
    const attachedTileIDs = attachedObservationIDsFromOrder(actualAttachmentOrder, "tile");
    bundle.enrichments.tiles.tiles = bundle.enrichments.tiles.tiles.map((tile) => ({
      ...tile,
      image_attached: attachedTileIDs.has(tile.observation_id)
    }));
    if (bundle.enrichments.tiles.attachment_budget) {
      bundle.enrichments.tiles.attachment_budget = {
        ...bundle.enrichments.tiles.attachment_budget,
        attached_tile_count: attachedTileIDs.size
      };
    }
  }
  bundle.codex_vision_handoff = codexVisionHandoff({
    mode: "visual_inspection_bundle",
    source,
    instruction,
    observationID,
    imageContent: images,
    attachmentOrder: actualAttachmentOrder,
    attachmentBudget: bundle.enrichments.tiles?.attachment_budget ?? {
      include_images: includeImages,
      attached_image_count: images.filter((item) => item?.type === "image").length
    },
    coordinateContract: bundle.coordinate_contract
  });

  return { bundle, images };
}

function boundedInteger(value, fallback, min, max) {
  const number = Number(value);
  if (!Number.isFinite(number)) return fallback;
  return Math.max(min, Math.min(Math.trunc(number), max));
}

function argumentsWithCapturePolicy(args = {}, capturePolicy = null) {
  if (!args || typeof args !== "object") return args;
  if (args.image_format || capturePolicy?.image_format !== "png") return args;
  return { ...args, image_format: "png" };
}

function actionWithCapturePolicy(action, capturePolicy = null) {
  if (!action || typeof action !== "object") return action;
  return {
    ...action,
    arguments: argumentsWithCapturePolicy(action.arguments ?? {}, capturePolicy)
  };
}

const VISUAL_IMAGE_FORMAT_TOOLS = new Set([
  "observe_desktop",
  "highlight_visual_frame",
  "visual_grounding_frame",
  "annotated_visual_frame",
  "window_visual_frame",
  "visual_inspection_bundle",
  "visual_scene_scan",
  "visual_timeline_scan",
  "crop_visual_observation",
  "tile_visual_observation",
  "target_visual_frame"
]);

function recommendedStepWithCapturePolicy(step, capturePolicy = null) {
  if (!step || typeof step !== "object") return step;
  if (step.tool === "act") {
    const actionArgs = step.arguments ?? {};
    const nextArgs = { ...actionArgs };
    let changed = false;
    if (capturePolicy?.image_format === "png"
        && actionArgs.observe_after_visual === true
        && !actionArgs.observe_after_image_format) {
      nextArgs.observe_after_image_format = "png";
      changed = true;
    }
    if (capturePolicy?.include_all_screens === true
        && actionArgs.observe_after_visual === true
        && actionArgs.observe_after_all_screens !== true) {
      nextArgs.observe_after_all_screens = true;
      changed = true;
    }
    return changed ? { ...step, arguments: nextArgs } : step;
  }
  if (step.tool === "wait_for_visual_change") {
    const waitArgs = step.arguments ?? {};
    const nextArgs = { ...waitArgs };
    let changed = false;
    if (capturePolicy?.image_format === "png"
        && waitArgs.include_observation === true
        && !waitArgs.image_format) {
      nextArgs.image_format = "png";
      changed = true;
    }
    if (capturePolicy?.include_all_screens === true
        && waitArgs.include_observation === true
        && waitArgs.include_all_screens !== true) {
      nextArgs.include_all_screens = true;
      changed = true;
    }
    return changed ? { ...step, arguments: nextArgs } : step;
  }
  if (!VISUAL_IMAGE_FORMAT_TOOLS.has(step.tool)) return step;
  return {
    ...step,
    arguments: argumentsWithCapturePolicy(step.arguments ?? {}, capturePolicy)
  };
}

function recommendedStepsWithCapturePolicy(steps = [], capturePolicy = null) {
  if (!Array.isArray(steps)) return [];
  return steps.map((step) => recommendedStepWithCapturePolicy(step, capturePolicy));
}

function visualObservationSize(result = {}, args = {}) {
  const size = result?.image_size_pixels
    ?? result?.screenshot?.image_size_pixels
    ?? result?.crop?.image_size_pixels
    ?? args?.image_size_pixels
    ?? null;
  const width = Number(size?.width);
  const height = Number(size?.height);
  if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
    return { width: 100, height: 100, source: "fallback" };
  }
  return {
    width: Math.trunc(width),
    height: Math.trunc(height),
    source: "observation"
  };
}

function visualObservationCenterGeometry(result = {}, args = {}) {
  const size = visualObservationSize(result, args);
  const centerX = Math.max(0, Math.floor(size.width / 2));
  const centerY = Math.max(0, Math.floor(size.height / 2));
  const regionWidth = Math.max(1, Math.min(Math.floor(size.width / 2), Math.ceil(size.width * 0.2), 240));
  const regionHeight = Math.max(1, Math.min(Math.floor(size.height / 2), Math.ceil(size.height * 0.2), 240));
  return {
    size,
    center: { x: centerX, y: centerY },
    region: {
      x: Math.max(0, Math.floor(centerX - regionWidth / 2)),
      y: Math.max(0, Math.floor(centerY - regionHeight / 2)),
      width: regionWidth,
      height: regionHeight
    }
  };
}

function temporalVisualWorkflowStep(args = {}, capturePolicy = null) {
  if (!shouldUseTemporalVisualScan(args, args.instruction ?? args.query)) return null;
  const instruction = args.instruction
    ?? args.query
    ?? "sample the current visual state for bounded temporal changes";
  return {
    tool: "visual_timeline_scan",
    reason: "The request appears to involve motion, hover, loading, video, game, CAD redraw, or canvas transition state; sample bounded keyframes before treating the scene as static.",
    arguments: argumentsWithCapturePolicy({
      instruction,
      sample_count: 3,
      interval_ms: 250,
      include_images: true,
      max_attached_frames: 3
    }, capturePolicy)
  };
}

function addTemporalVisualWorkflowGuidance(result, args = {}, capturePolicy = null) {
  const temporalStep = temporalVisualWorkflowStep(args, capturePolicy);
  if (!temporalStep) return result;
  const existingSteps = Array.isArray(result.recommended_next_steps) ? result.recommended_next_steps : [];
  const hasTimelineStep = existingSteps.some((step) => step?.tool === "visual_timeline_scan");
  result.recommended_next_steps = hasTimelineStep ? existingSteps : [temporalStep, ...existingSteps];
  const matchedKeywords = TEMPORAL_VISUAL_KEYWORDS.filter((keyword) => visualCaptureContextText(args, args.instruction ?? args.query).includes(keyword));
  result.visual_strategy = {
    ...(result.visual_strategy ?? {}),
    temporal_context: {
      recommended: true,
      matched_keywords: matchedKeywords,
      first_tool: "visual_timeline_scan",
      sample_policy: {
        sample_count: temporalStep.arguments.sample_count,
        interval_ms: temporalStep.arguments.interval_ms,
        max_attached_frames: temporalStep.arguments.max_attached_frames,
        image_format: temporalStep.arguments.image_format ?? capturePolicy?.image_format ?? "jpeg"
      },
      followup_order: ["diff_visual_observations when frames change", "visual_scene_scan when frames stay static", "visual_inspection_bundle on the latest relevant frame"],
      codex_usage: "For dynamic visual work, inspect bounded keyframes first, then continue from cached observation ids; do not approximate motion by repeatedly asking for full screenshots."
    }
  };
  return result;
}

function visualDomainRecommendedSteps(result, domainProfile, args = {}, capturePolicy = null) {
  const observationID = result?.observation_id ?? args.observation_id;
  if (!observationID) return [];
  const query = args.query ?? "";
  const instruction = args.instruction ?? args.query ?? `inspect ${domainProfile.primary_domain} visual context`;
  const geometry = visualObservationCenterGeometry(result, args);
  const common = {
    source: "observation",
    observation_id: observationID,
    query,
    include_primary_image: true,
    include_tile_images: true,
    include_contact_sheet: true,
    include_tile_index: true
  };
  const sceneScan = (extra = {}) => ({
    tool: "visual_scene_scan",
    reason: `Run a domain-profiled high-detail scan for ${domainProfile.primary_domain} visual reasoning.`,
    arguments: argumentsWithCapturePolicy({ instruction, ...common, ...extra }, capturePolicy)
  });
  const coordinateGrid = {
    tool: "coordinate_grid_frame",
    reason: "Expose stable screenshot-pixel coordinates for visible targets before dry-run validation.",
    arguments: { observation_id: observationID, rows: 8, columns: 12 }
  };
  const probe = {
    tool: "probe_visual_observation",
    reason: "Sample exact pixels/regions to verify color, contrast, saliency, or state without recapturing.",
    arguments: {
      observation_id: observationID,
      points: [{
        x: geometry.center.x,
        y: geometry.center.y,
        label: `${domainProfile.primary_domain} center state`
      }],
      regions: [{
        ...geometry.region,
        label: `${domainProfile.primary_domain} center region`
      }],
      sample_radius_pixels: 2
    },
    geometry_basis: {
      image_size_pixels: { width: geometry.size.width, height: geometry.size.height },
      source: geometry.size.source
    }
  };
  const dryRun = {
    tool: "act",
    reason: "Dry-run a center click from the cached observation before any real visual mutation.",
    arguments: {
      action: "click",
      observation_id: observationID,
      x: geometry.center.x,
      y: geometry.center.y,
      dry_run: true
    },
    geometry_basis: {
      image_size_pixels: { width: geometry.size.width, height: geometry.size.height },
      source: geometry.size.source
    }
  };
  switch (domainProfile.primary_domain) {
    case "fusion_360":
      return [
        sceneScan({ rows: 5, columns: 5, max_attached_tile_images: 10 }),
        {
          ...coordinateGrid,
          arguments: { observation_id: observationID, rows: 10, columns: 14 },
          reason: "Expose a denser coordinate grid for Fusion 360 viewport handles, sketch constraints, ViewCube controls, and timeline markers."
        },
        probe,
        {
          tool: "find_similar_visual_regions",
          reason: "Use visual similarity for repeated Fusion controls, sketch handles, constraints, bodies, and timeline markers that may not have AX/OCR labels.",
          arguments: { observation_id: observationID, label: query || undefined, max_results: 16, use_feature_print: true, feature_print_refine_limit: 60, include_exemplar: true }
        },
        dryRun
      ];
    case "cad":
      return [sceneScan({ rows: 4, columns: 4, max_attached_tile_images: 8 }), coordinateGrid, probe, dryRun];
    case "game":
      return [
        temporalVisualWorkflowStep(args, capturePolicy) ?? {
          tool: "visual_timeline_scan",
          reason: "Sample bounded game keyframes before acting on animated or changing state.",
          arguments: argumentsWithCapturePolicy({ instruction, sample_count: 3, interval_ms: 250, include_images: true, max_attached_frames: 3 }, capturePolicy)
        },
        sceneScan({ rows: 4, columns: 4, max_attached_tile_images: 8 }),
        probe,
        dryRun
      ];
    case "photo":
      return [sceneScan({ rows: 3, columns: 3, max_attached_tile_images: 6 }), probe, {
        tool: "find_similar_visual_regions",
        reason: "Use visual similarity for repeated image details or objects with no text label.",
        arguments: { observation_id: observationID, label: query || undefined, max_results: 12, use_feature_print: true, feature_print_refine_limit: 48, include_exemplar: true }
      }, dryRun];
    case "video":
      return [
        temporalVisualWorkflowStep(args, capturePolicy) ?? {
          tool: "visual_timeline_scan",
          reason: "Sample bounded video/timeline keyframes before selecting a static frame for action.",
          arguments: argumentsWithCapturePolicy({ instruction, sample_count: 3, interval_ms: 250, include_images: true, max_attached_frames: 3 }, capturePolicy)
        },
        sceneScan({ rows: 3, columns: 3, max_attached_tile_images: 6 }),
        probe,
        dryRun
      ];
    case "canvas":
      return [{
        tool: "visual_inspection_bundle",
        reason: "Bundle screenshot, OCR, targets, grid, and tiles for canvas or toolbar disambiguation.",
        arguments: argumentsWithCapturePolicy({ instruction, source: "observation", observation_id: observationID, query, detail_level: "deep", include_images: true }, capturePolicy)
      }, sceneScan({ rows: 4, columns: 4, max_attached_tile_images: 8 }), coordinateGrid, dryRun];
    default:
      return [];
  }
}

function addVisualDomainWorkflowGuidance(result, args = {}, capturePolicy = null) {
  const domainProfile = visualDomainProfile(args, args.instruction ?? args.query);
  result.visual_strategy = {
    ...(result.visual_strategy ?? {}),
    domain_profile: domainProfile
  };
  const domainSteps = visualDomainRecommendedSteps(result, domainProfile, args, capturePolicy);
  if (domainSteps.length > 0) {
    result.domain_recommended_next_steps = domainSteps;
    const existingSteps = Array.isArray(result.recommended_next_steps) ? result.recommended_next_steps : [];
    const existingKeys = new Set(existingSteps.map((step) => `${step?.tool ?? ""}:${JSON.stringify(step?.arguments ?? {})}`));
    const promotedSteps = domainSteps
      .filter((step) => !existingKeys.has(`${step?.tool ?? ""}:${JSON.stringify(step?.arguments ?? {})}`))
      .map((step) => ({
        ...step,
        domain_profile_promoted: true
      }));
    result.recommended_next_steps = [...promotedSteps, ...existingSteps];
  }
  return result;
}

function tileScanAction(tile, instruction, query, capturePolicy = null) {
  const observationID = tile?.observation_id;
  if (!observationID) return {};
  return {
    inspect_tile: {
      tool: "visual_inspection_bundle",
      arguments: argumentsWithCapturePolicy({
        instruction,
        source: "observation",
        observation_id: observationID,
        query,
        detail_level: "balanced",
        include_images: true
      }, capturePolicy)
    },
    grid_tile: {
      tool: "coordinate_grid_frame",
      arguments: {
        observation_id: observationID,
        rows: 6,
        columns: 8,
        include_image: true
      }
    }
  };
}

function synthesizedCropActionFromMatch(match, tile, capturePolicy = null) {
  if (!match || !tile?.observation_id) return null;
  if (match.crop_action?.arguments) {
    return actionWithCapturePolicy({
      tool: match.crop_action.tool ?? "crop_visual_observation",
      arguments: match.crop_action.arguments
    }, capturePolicy);
  }

  const imageWidth = Number(tile.image_size_pixels?.width);
  const imageHeight = Number(tile.image_size_pixels?.height);
  const bbox = match.bbox_pixels;
  const center = match.center_pixels;
  const padding = 24;

  if (bbox && Number.isFinite(imageWidth) && Number.isFinite(imageHeight)) {
    const x = Math.max(0, Math.floor(Number(bbox.x ?? 0) - padding));
    const y = Math.max(0, Math.floor(Number(bbox.y ?? 0) - padding));
    const right = Math.min(imageWidth, Math.ceil(Number(bbox.x ?? 0) + Number(bbox.width ?? 1) + padding));
    const bottom = Math.min(imageHeight, Math.ceil(Number(bbox.y ?? 0) + Number(bbox.height ?? 1) + padding));
    return {
      tool: "crop_visual_observation",
      arguments: argumentsWithCapturePolicy({
        observation_id: tile.observation_id,
        x,
        y,
        width: Math.max(1, right - x),
        height: Math.max(1, bottom - y),
        include_image: true
      }, capturePolicy)
    };
  }

  if (center && Number.isFinite(imageWidth) && Number.isFinite(imageHeight)) {
    const side = Math.min(180, Math.max(80, Math.min(imageWidth, imageHeight)));
    const x = Math.max(0, Math.min(imageWidth - side, Math.floor(Number(center.x ?? 0) - side / 2)));
    const y = Math.max(0, Math.min(imageHeight - side, Math.floor(Number(center.y ?? 0) - side / 2)));
    return {
      tool: "crop_visual_observation",
      arguments: argumentsWithCapturePolicy({
        observation_id: tile.observation_id,
        x,
        y,
        width: side,
        height: side,
        include_image: true
      }, capturePolicy)
    };
  }

  return null;
}

function sceneScanActionCandidate(rankedTiles, capturePolicy = null) {
  for (const tile of rankedTiles) {
    const match = tile.top_matches?.find?.((candidate) => candidate?.preferred_action?.arguments);
    const actionPayload = match?.preferred_action?.arguments;
    if (!actionPayload) continue;
    return {
      tile: {
        row: tile.row,
        column: tile.column,
        observation_id: tile.observation_id,
        visual_attachment_label: tile.visual_attachment_label,
        source_rect_pixels: tile.source_rect_pixels
      },
      match: {
        id: match.id,
        label: match.label ?? match.text ?? "",
        source: match.source ?? "",
        score: match.match_score ?? match.confidence ?? null,
        bbox_pixels: match.bbox_pixels,
        center_pixels: match.center_pixels
      },
      inspection_action: synthesizedCropActionFromMatch(match, tile, capturePolicy),
      validation_action: {
        tool: "validate_visual_action",
        arguments: {
          action_payload: {
            ...actionPayload,
            dry_run: true
          }
        }
      }
    };
  }
  return null;
}

function selectSceneScanAttachedTiles(tileEntries, rankedTiles, maxAttachedTileImages) {
  if (maxAttachedTileImages <= 0) return [];

  const tileByObservation = new Map(tileEntries.map((tile) => [tile.observation_id, tile]));
  const selected = [];
  const seen = new Set();

  for (const ranked of rankedTiles) {
    const observationID = ranked?.observation_id;
    const tile = tileByObservation.get(observationID);
    if (!tile || seen.has(observationID)) continue;
    selected.push(tile);
    seen.add(observationID);
    if (selected.length >= maxAttachedTileImages) return selected;
  }

  for (const tile of tileEntries) {
    const observationID = tile?.observation_id;
    if (!observationID || seen.has(observationID)) continue;
    selected.push(tile);
    seen.add(observationID);
    if (selected.length >= maxAttachedTileImages) return selected;
  }

  return selected;
}

function visualSaliencyScore(tile = {}) {
  const metrics = tile.visual_metrics ?? {};
  const saliency = Number(metrics.saliency_score);
  if (Number.isFinite(saliency)) return Math.max(0, Math.min(saliency, 1));

  const contrast = Number(metrics.contrast);
  const edgeDensity = Number(metrics.edge_density);
  const colorfulness = Number(metrics.colorfulness);
  const fallback = [
    Number.isFinite(contrast) ? contrast * 1.25 : 0,
    Number.isFinite(edgeDensity) ? edgeDensity * 1.75 : 0,
    Number.isFinite(colorfulness) ? colorfulness * 0.35 : 0
  ].reduce((sum, value) => sum + value, 0);
  return Math.max(0, Math.min(fallback, 1));
}

function selectVisualBundleAttachedTiles(tileEntries = [], maxAttachedTileImages = 0) {
  return [...tileEntries]
    .map((tile, index) => ({
      tile,
      index,
      visual_saliency_score: visualSaliencyScore(tile)
    }))
    .sort((a, b) => {
      if (b.visual_saliency_score !== a.visual_saliency_score) return b.visual_saliency_score - a.visual_saliency_score;
      const rowDelta = Number(a.tile?.row ?? 0) - Number(b.tile?.row ?? 0);
      if (rowDelta !== 0) return rowDelta;
      const columnDelta = Number(a.tile?.column ?? 0) - Number(b.tile?.column ?? 0);
      if (columnDelta !== 0) return columnDelta;
      return a.index - b.index;
    })
    .slice(0, maxAttachedTileImages)
    .map((entry) => entry.tile);
}

async function enrichVisualSceneScan(args) {
  const source = args.source ?? "desktop";
  const instruction = args.instruction ?? `scan ${source} visual scene`;
  const visualArgs = withResolvedVisualImageFormat(args, instruction);
  const includePrimaryImage = args.include_primary_image ?? true;
  const includeTileImages = args.include_tile_images ?? true;
  const includeContactSheet = args.include_contact_sheet ?? false;
  const includeTileIndex = args.include_tile_index ?? true;
  let rows = boundedInteger(args.rows, 3, 1, 6);
  let columns = boundedInteger(args.columns, 3, 1, 6);
  while (rows * columns > 36) {
    if (columns >= rows && columns > 1) columns -= 1;
    else if (rows > 1) rows -= 1;
    else break;
  }
  const maxResultsPerTile = boundedInteger(args.max_results_per_tile, 6, 1, 20);
  const overlapPixels = boundedInteger(args.overlap_pixels, 64, 0, 160);

  const primary = await bridgeVisualFrameForBundle(visualArgs, source);
  primary.codex_visual_instruction = instruction;
  primary.codex_usage = "This is the base frame for a high-detail scene scan. The scan tiles reuse this cached frame instead of streaming repeated screenshots.";

  const observationID = visualObservationID(primary);
  if (primary.ok === false || !observationID) {
    const recovery = visualBundleRecoveryPlan(args, source, primary);
    return {
      scan: {
        ok: false,
        source,
        instruction,
        primary,
        error: primary.error ?? "visual_scene_scan could not resolve an observation_id",
        recommended_next_steps: recovery,
        codex_usage: "Use recommended_next_steps to recover or capture a frame before running a high-detail scene scan."
      },
      images: await imageContentFromAnnotatedObservation(primary, includePrimaryImage)
    };
  }

  const tiles = await callBridge("/tiles", {
    method: "POST",
    body: {
      observation_id: observationID,
      rows,
      columns,
      image_format: visualArgs.image_format,
      overlap_pixels: overlapPixels,
      include_contact_sheet: includeContactSheet
    }
  });

  const tileEntries = Array.isArray(tiles?.tiles) ? tiles.tiles : [];
  const contactSheet = tiles?.contact_sheet
    ? {
      ...tiles.contact_sheet,
      tile_map: Array.isArray(tiles.contact_sheet.tile_map)
        ? tiles.contact_sheet.tile_map
        : tileEntries.map((tile) => ({
          row: tile.row,
          column: tile.column,
          observation_id: tile.observation_id,
          label: `R${tile.row} C${tile.column}`,
          visual_attachment_label: `visual_scene_scan tile r${tile.row} c${tile.column}`,
          source_rect_pixels: tile.source_rect_pixels,
          image_size_pixels: tile.image_size_pixels
        })),
      usage: tiles.contact_sheet.usage
        ?? "Use the large R/C badges and tile_map to pick tile row/column before inspecting detailed tile images. Contact-sheet pixels are not desktop action coordinates."
    }
    : null;
  const tileIndexes = includeTileIndex
    ? await Promise.all(tileEntries.map(async (tile) => {
      const tileObservationID = tile.observation_id;
      const [ocr, targets] = await Promise.all([
        callBridge("/visual-text", {
          method: "POST",
          body: {
            observation_id: tileObservationID,
            query: args.query,
            minimum_confidence: 0.3,
            max_results: maxResultsPerTile
          }
        }),
        callBridge("/visual-targets/search", {
          method: "POST",
          body: {
            observation_id: tileObservationID,
            query: args.query,
            source: "any",
            minimum_score: 0,
            max_results: maxResultsPerTile
          }
        })
      ]);
      return { tile_observation_id: tileObservationID, ocr, targets };
    }))
    : tileEntries.map((tile) => ({ tile_observation_id: tile.observation_id }));

  const indexByObservation = new Map(tileIndexes.map((entry) => [entry.tile_observation_id, entry]));
  const capturePolicy = visualCapturePolicy(args, instruction);
  const tileSummaries = tileEntries.map((tile) => {
    const indexed = indexByObservation.get(tile.observation_id) ?? {};
    const ocrBlocks = indexed.ocr?.text_blocks ?? [];
    const matches = indexed.targets?.matches ?? [];
    return {
      row: tile.row,
      column: tile.column,
      visual_attachment_label: `visual_scene_scan tile r${tile.row} c${tile.column}`,
      observation_id: tile.observation_id,
      source_rect_pixels: tile.source_rect_pixels,
      image_size_pixels: tile.image_size_pixels,
      visual_metrics: tile.visual_metrics,
      text_block_count: indexed.ocr?.text_block_count ?? ocrBlocks.length,
      text_preview: ocrBlocks.slice(0, 3).map((block) => block.text).filter(Boolean),
      target_match_count: indexed.targets?.match_count ?? matches.length,
      top_matches: matches.slice(0, 3),
      recommended_actions: tileScanAction(tile, instruction, args.query, capturePolicy)
    };
  });

  const allRankedTiles = [...tileSummaries]
    .map((tile) => {
      const textSceneScore = args.query ? 0 : tile.text_block_count;
      const baseSceneScore = (tile.target_match_count * 10) + textSceneScore;
      const visualScore = visualSaliencyScore(tile);
      return {
        ...tile,
        visual_saliency_score: visualScore,
        base_scene_score: baseSceneScore,
        scene_score: baseSceneScore > 0 ? baseSceneScore : visualScore
      };
    })
    .sort((a, b) => {
      if (b.scene_score !== a.scene_score) return b.scene_score - a.scene_score;
      if ((a.base_scene_score ?? 0) === 0 && (b.base_scene_score ?? 0) === 0 && (b.visual_saliency_score ?? 0) !== (a.visual_saliency_score ?? 0)) {
        return (b.visual_saliency_score ?? 0) - (a.visual_saliency_score ?? 0);
      }
      if (a.row !== b.row) return a.row - b.row;
      return a.column - b.column;
    });
  const rankedTiles = allRankedTiles.slice(0, 6);
  const actionCandidate = sceneScanActionCandidate(rankedTiles, capturePolicy);
  const maxAttachedTileImages = includeTileImages
    ? boundedInteger(args.max_attached_tile_images, tileEntries.length, 0, 36)
    : 0;
  const attachedTileEntries = selectSceneScanAttachedTiles(tileEntries, allRankedTiles, maxAttachedTileImages);
  const attachedTileIDs = new Set(attachedTileEntries.map((tile) => tile.observation_id));

  const scan = {
    ok: tiles?.ok !== false,
    source,
    instruction,
    query: args.query ?? "",
    capture_policy: capturePolicy,
    observation_id: observationID,
    primary,
    coverage: {
      rows,
      columns,
      overlap_pixels: overlapPixels,
      tile_count: tileEntries.length,
      source_observation_id: observationID
    },
    tiles,
    tile_index_enabled: includeTileIndex,
    tile_summaries: tileSummaries.map((tile) => ({
      ...tile,
      image_attached: attachedTileIDs.has(tile.observation_id)
    })),
    ranked_tiles: rankedTiles,
    best_action_candidate: actionCandidate,
    attachment_budget: {
      include_primary_image: includePrimaryImage,
      include_tile_images: includeTileImages,
      include_contact_sheet: includeContactSheet,
      requested_image_count: (includePrimaryImage ? 1 : 0)
        + (includeContactSheet && contactSheet ? 1 : 0)
        + attachedTileEntries.length,
      max_attached_tile_images: maxAttachedTileImages,
      attached_tile_count: attachedTileEntries.length,
      indexed_tile_count: tileEntries.length,
      ranking_pool_tile_count: allRankedTiles.length,
      visible_ranked_tile_count: rankedTiles.length,
      selection: "ranked_tiles_first",
      ranking_signals: ["target_match_count", "text_block_count", "visual_saliency_score"]
    },
    visual_attachment_order: [
      {
        label: "visual_scene_scan primary frame",
        role: "primary",
        observation_id: observationID,
        image_attached: includePrimaryImage
      },
      ...(contactSheet ? [{
        label: "visual_scene_scan contact sheet",
        role: "contact_sheet",
        observation_id: observationID,
        image_size_pixels: contactSheet.image_size_pixels,
        image_attached: includeContactSheet
      }] : []),
      ...tileEntries.map((tile) => ({
        label: `visual_scene_scan tile r${tile.row} c${tile.column}`,
        role: "tile",
        row: tile.row,
        column: tile.column,
        observation_id: tile.observation_id,
        source_rect_pixels: tile.source_rect_pixels,
        image_attached: attachedTileIDs.has(tile.observation_id)
      }))
    ],
    recommended_next_steps: [
      ...(rankedTiles[0]?.recommended_actions?.inspect_tile ? [{
        tool: "visual_inspection_bundle",
        reason: "Inspect the highest-signal tile with OCR, target search, grid, and action validation before acting.",
        arguments: rankedTiles[0].recommended_actions.inspect_tile.arguments
      }] : []),
      {
        tool: "coordinate_grid_frame",
        reason: "Overlay a grid on the original scene when the target is visible across tile boundaries.",
        arguments: { observation_id: observationID, rows: 8, columns: 12, include_image: true }
      },
      ...(actionCandidate?.inspection_action ? [{
        tool: actionCandidate.inspection_action.tool,
        reason: "Inspect a crop around the top scene-scan target match before validating or acting.",
        arguments: actionCandidate.inspection_action.arguments
      }] : []),
      ...(actionCandidate?.validation_action ? [{
        tool: "validate_visual_action",
        reason: "Dry-run the top scene-scan target match before mutating a visual app.",
        arguments: actionCandidate.validation_action.arguments
      }] : [])
    ],
    coordinate_contract: {
      observation_id: observationID,
      screenshot_origin: "top_left",
      screenshot_units: "pixels",
      usage: "Primary actions use the primary observation_id and full-frame pixels. Tile actions use each tile observation_id and tile-local pixels; source_rect_pixels maps each tile back to the primary frame."
    },
    contact_sheet: contactSheet,
    codex_usage: "Use this for visual-only scenes where full-frame detail is too small. Every tile is indexed in tile_summaries; attached tile images may be capped by attachment_budget and are selected from the full ranked tile pool before row order fallback. Ranking uses target matches, OCR/text density, and visual_saliency_score so non-text scenes such as games, CAD, photos, drawings, and video frames still surface visually dense tiles. When include_contact_sheet is true, first inspect the labelled contact-sheet image for scene layout, use the large R/C badges plus contact_sheet.tile_map to choose a tile, then inspect attached tile images or ranked_tiles for detail. Each attached image is preceded by a visual_attachment_label that maps the pixels to visual_attachment_order and tile_summaries. Inspect attached tile images, use ranked_tiles to choose the best visible tile, then run visual_inspection_bundle or coordinate_grid_frame on that tile before acting."
  };

  const images = await sceneScanImageContent(primary, attachedTileEntries, includePrimaryImage, includeTileImages, contactSheet, includeContactSheet);
  const actualAttachmentOrder = reconcileAttachmentOrder(scan.visual_attachment_order, images);
  const actualAttachedTileIDs = attachedObservationIDsFromOrder(actualAttachmentOrder, "tile");
  scan.visual_attachment_order = actualAttachmentOrder;
  scan.tile_summaries = scan.tile_summaries.map((tile) => ({
    ...tile,
    image_attached: actualAttachedTileIDs.has(tile.observation_id)
  }));
  scan.attachment_budget = {
    ...scan.attachment_budget,
    attached_tile_count: actualAttachedTileIDs.size
  };
  scan.codex_vision_handoff = codexVisionHandoff({
    mode: "visual_scene_scan",
    source,
    instruction,
    observationID,
    imageContent: images,
    attachmentOrder: scan.visual_attachment_order,
    attachmentBudget: scan.attachment_budget,
    coordinateContract: scan.coordinate_contract
  });
  return { scan, images };
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function primaryFrameHash(observation = {}) {
  return observation?.screenshot?.sha256
    ?? observation?.screens?.[0]?.sha256
    ?? observation?.screenshot_hash
    ?? null;
}

function primaryPerceptualHash(observation = {}) {
  return observation?.screenshot?.perceptual_hash
    ?? observation?.screens?.[0]?.perceptual_hash
    ?? observation?.perceptual_hash
    ?? null;
}

function summarizeTimelineSample(observation, index, capturedAtMs) {
  const observationID = visualObservationID(observation);
  return {
    index,
    observation_id: observationID,
    ok: observation?.ok !== false,
    frontmost_app: observation?.frontmost_app ?? null,
    sha256: primaryFrameHash(observation),
    perceptual_hash: primaryPerceptualHash(observation),
    image_size_pixels: imageSizePixelsFromFrame(observation),
    screen_count: Array.isArray(observation?.screens) ? observation.screens.length : (observation?.screenshot ? 1 : 0),
    captured_at_ms: capturedAtMs,
    visual_target_count: observation?.visual_targets?.target_count ?? null,
    text_or_target_summary: {
      accessibility_mark_count: Array.isArray(observation?.accessibility_marks) ? observation.accessibility_marks.length : null,
      visual_index_element_count: observation?.visual_index?.element_count ?? null
    }
  };
}

async function enrichVisualTimelineScan(args) {
  const instruction = args.instruction;
  const sampleCount = boundedInteger(args.sample_count, 3, 2, 12);
  const intervalMs = boundedInteger(args.interval_ms, 500, 100, 5000);
  const includeImages = args.include_images ?? true;
  const maxAttachedFrames = boundedInteger(args.max_attached_frames, sampleCount, 0, 12);
  const visualArgs = withResolvedVisualImageFormat(args, instruction);
  const capturePolicy = visualCapturePolicy(visualArgs, instruction);
  const samples = [];

  for (let index = 0; index < sampleCount; index += 1) {
    const capturedAtMs = Date.now();
    const observation = await callBridge("/observe", {
      method: "POST",
      body: {
        force_visual: true,
        include_all_screens: args.include_all_screens ?? false,
        image_format: visualArgs.image_format
      }
    });
    samples.push({ observation, capturedAtMs });
    if (index < sampleCount - 1) await sleep(intervalMs);
  }

  const summaries = samples.map((sample, index) => summarizeTimelineSample(sample.observation, index, sample.capturedAtMs));
  const uniqueHashes = new Set(summaries.map((sample) => sample.sha256).filter(Boolean));
  const changedSamples = summaries.filter((sample, index) => index > 0 && sample.sha256 && sample.sha256 !== summaries[index - 1]?.sha256);
  const firstObservationID = summaries[0]?.observation_id ?? null;
  const lastObservationID = summaries.at(-1)?.observation_id ?? null;
  const attachedSamples = samples.slice(0, includeImages ? maxAttachedFrames : 0);
  const attachedSampleIndexes = new Set(attachedSamples.map((_, index) => index));
  const images = [];

  for (const [attachedIndex, sample] of attachedSamples.entries()) {
    images.push(...await labelledObservationImageContent(sample.observation, true, {
      label: `visual_timeline_scan frame ${attachedIndex + 1}`,
      role: "timeline_frame",
      codex_usage: "This is a bounded timeline keyframe. Compare it with neighboring timeline frames for animation, game, video, loading, hover, or CAD/canvas state changes; use its observation_id and screenshot pixels only after validation."
    }));
  }

  const attachmentOrder = directVisualAttachmentOrder(images);
  const timeline = {
    ok: samples.every((sample) => sample.observation?.ok !== false),
    instruction,
    capture_policy: capturePolicy,
    sample_count: sampleCount,
    interval_ms: intervalMs,
    duration_ms: Math.max(0, (samples.at(-1)?.capturedAtMs ?? Date.now()) - (samples[0]?.capturedAtMs ?? Date.now())),
    first_observation_id: firstObservationID,
    last_observation_id: lastObservationID,
    samples: summaries.map((sample, index) => ({
      ...sample,
      changed_from_previous: index > 0
        ? Boolean(sample.sha256 && sample.sha256 !== summaries[index - 1]?.sha256)
        : false,
      image_attached: attachedSampleIndexes.has(index)
        && attachmentOrder.some((entry) => entry.label?.startsWith?.(`visual_timeline_scan frame ${index + 1}`) && entry.image_attached === true)
    })),
    change_summary: {
      unique_sha256_count: uniqueHashes.size,
      changed_frame_count: changedSamples.length,
      changed_sample_indexes: changedSamples.map((sample) => sample.index),
      status: changedSamples.length > 0 ? "visual_state_changed" : "no_hash_change_detected"
    },
    attachment_budget: {
      include_images: includeImages,
      requested_image_count: includeImages ? attachedSamples.length : 0,
      max_attached_frames: maxAttachedFrames,
      sampled_frame_count: sampleCount,
      attached_frame_count: attachmentOrder.filter((entry) => entry.image_attached === true).length
    },
    recommended_next_steps: changedSamples.length > 0 && firstObservationID && lastObservationID
      ? [
          {
            tool: "diff_visual_observations",
            reason: "Localize what changed between the first and last timeline samples before acting on an animation, game, video, loading, or CAD/canvas transition.",
            arguments: {
              baseline_observation_id: firstObservationID,
              current_observation_id: lastObservationID,
              include_crops: true,
              include_image: true
            }
          },
          {
            tool: "visual_inspection_bundle",
            reason: "Inspect the latest changed frame with OCR, targets, grid, and action guidance.",
            arguments: argumentsWithCapturePolicy({
              source: "observation",
              observation_id: lastObservationID,
              instruction,
              detail_level: "balanced",
              include_images: true
            }, capturePolicy)
          }
        ]
      : [
          {
            tool: "visual_scene_scan",
            reason: "No frame hash changed during the bounded timeline; inspect the latest static frame in detail instead of streaming screenshots.",
            arguments: argumentsWithCapturePolicy({
              source: "observation",
              observation_id: lastObservationID ?? firstObservationID,
              instruction,
              rows: 3,
              columns: 3,
              include_primary_image: true,
              include_tile_images: true,
              include_contact_sheet: true,
              include_tile_index: true
            }, capturePolicy)
          },
          {
            tool: "wait_for_visual_change",
            reason: "If the user expected motion but the bounded sample was static, wait for a later visual change from the latest frame.",
            arguments: {
              observation_id: lastObservationID ?? firstObservationID,
              timeout_ms: 5000,
              interval_ms: 250,
              include_observation: true,
              include_observation_on_timeout: true,
              image_format: capturePolicy.image_format
            }
          }
        ].filter((step) => step.arguments?.observation_id),
    codex_usage: "Use this for bounded temporal visual context in games, videos, animations, loading states, hover feedback, and CAD/canvas transitions. This is not continuous screenshot streaming; it samples a capped sequence, labels keyframes for Codex native vision, and points follow-up work at cached observations."
  };

  timeline.codex_vision_handoff = codexVisionHandoff({
    mode: "visual_timeline_scan",
    source: "timeline",
    instruction,
    observationID: lastObservationID ?? firstObservationID,
    imageContent: images,
    attachmentOrder,
    attachmentBudget: timeline.attachment_budget,
    coordinateContract: directVisualCoordinateContract(lastObservationID ?? firstObservationID, "Use only the matching timeline frame observation_id for screenshot-pixel actions. For dynamic scenes, diff or inspect the latest frame before mutating.")
  });

  return { timeline, images };
}

async function handleToolCall(name, args = {}) {
  switch (name) {
    case "launch_companion": {
      const launch = await launchCompanion(args);
      if (!launch.ok) {
        const redactedLaunch = redactLaunchResult(launch);
        const errorCode = launch.error === "invalid_app_path"
          ? "invalid_app_path"
          : "companion_launch_failed";
        const recovery = launchRecoveryContext(errorCode, launch);
        return toolResult([textContent({
          ok: false,
          error: errorCode,
          launch: redactedLaunch,
          recovery,
          recommended_next_steps: recommendedNextStepsForRecovery(recovery, errorCode),
          guidance: [
            "Use an absolute path to an existing signed ThisThat app bundle when passing app_path or THISTHAT_APP_PATH.",
            "If launching by bundle id, confirm the signed ThisThat app is installed and has bundle id com.milindsoni.thisthat.",
            "Run ./scripts/install-thisthat-mcp.sh --force --app-path <absolute path to ThisThat.app> to pin the correct local build.",
            "Run permission_preflight after launch succeeds to verify macOS Accessibility and Screen Recording permissions."
          ]
        })], true);
      }
      const health = await waitForBridge(args.timeout_ms ?? START_TIMEOUT_MS);
      return toolResult([textContent({ ok: true, launch, health })]);
    }
    case "bridge_health": {
      const health = await ensureCompanion();
      const result = enrichBridgeFailureResult(health, "bridge_health");
      return toolResult([textContent(result)], result.ok === false);
    }
    case "bridge_diagnostics": {
      await ensureCompanion();
      const result = await callBridge("/diagnostics", {
        method: "POST",
        body: { limit: args.limit ?? 50 }
      });
      result.codex_usage = "Use summary.failure_count, summary.path_counts, and recommended_next_steps to recover from recent bridge, visual, permission, or action failures without reading raw logs line by line.";
      const recoveryObservation = result?.visual_recovery?.available && result.visual_recovery?.screenshot
        ? {
          observation_id: result.visual_recovery.observation_id,
          screenshot: result.visual_recovery.screenshot,
          screens: [result.visual_recovery.screenshot]
        }
        : null;
      const imageContent = recoveryObservation
        ? await labelledObservationImageContent(recoveryObservation, args.include_visual_image ?? false, {
          label: "bridge_diagnostics latest visual recovery frame",
          role: "diagnostics_recovery",
          codex_usage: "This image is the latest cached visual frame available during bridge diagnostics. Inspect it before recapturing or retrying a failed visual workflow."
        })
        : [];
      if (recoveryObservation) {
        attachDirectVisionHandoff(result.visual_recovery, {
          mode: "bridge_diagnostics_visual_recovery",
          source: "bridge_diagnostics",
          instruction: "inspect latest cached diagnostics recovery frame",
          observationID: result.visual_recovery.observation_id,
          imageContent,
          includeImagesRequested: args.include_visual_image ?? false,
          coordinateContract: directVisualCoordinateContract(result.visual_recovery.observation_id, "Use diagnostics recovery screenshot pixels for inspection and validated follow-up actions; prefer recommended_actions before recapturing.")
        });
      }
      return toolResult([textContent(result), ...imageContent], result.ok === false);
    }
    case "codex_readiness": {
      const result = await localCodexReadiness(args);
      return toolResult([textContent(result)], false);
    }
    case "permission_preflight": {
      await ensureCompanion();
      const result = await callBridge("/permissions", {
        method: "POST",
        body: {
          permissions: args.permissions,
          request_prompts: args.request_prompts ?? false,
          open_settings: args.open_settings ?? false
        }
      });
      result.codex_usage = result.guidance?.ready === true
        ? "Permissions are ready for Codex-native visual observation and native visual services through the signed companion app."
        : "Use guidance.recommended_next_steps to trigger prompts or open System Settings through the signed companion app, then run guidance.retry_after_grant.";
      return toolResult([textContent(result)], result.ok === false);
    }
    case "get_highlight_context": {
      await ensureCompanion();
      const context = enrichHighlightContext(await callBridge("/highlight"));
      return toolResult([textContent(context)], context.ok === false);
    }
    case "highlight_visual_frame": {
      await ensureCompanion();
      const imageFormat = resolvedVisualImageFormat(args);
      const observation = await callBridge("/highlight-frame", {
        method: "POST",
        body: {
          margin: args.margin ?? 48,
          highlight_id: args.highlight_id,
          highlight_index: args.highlight_index,
          image_format: imageFormat,
          include_annotations: args.include_annotations ?? false
        }
      });
      observation.codex_visual_instruction = args.instruction;
      observation.capture_policy = visualCapturePolicy(args);
      if (observation.ok === false || observation.has_highlight === false || !visualObservationID(observation)) {
        observation.recommended_next_steps = observation.recommended_next_steps ?? highlightFrameRecoveryPlan(args, observation);
        observation.codex_usage = "The highlighted visual frame is not action-ready. Do not guess what 'this area' means from stale or missing highlight state; use recommended_next_steps to recover highlight context, observe the desktop, or verify permissions before acting.";
        return toolResult([textContent(observation)], true);
      }
      observation.codex_usage = "Use this focused highlight crop for visual reasoning about the user's painted area. For visual-only targets, call act with this observation_id plus x/y pixels from the crop. If include_annotations was true, target ids printed on the image can be passed to resolve_target.";
      const imageContent = await labelledObservationImageContent(observation, args.include_image ?? true, {
        label: args.include_annotations ? "highlight_visual_frame annotated crop" : "highlight_visual_frame crop",
        role: "highlight",
        annotated: args.include_annotations ?? false,
        codex_usage: "This image is the user's painted highlight region. Use highlight-local screenshot pixels with this observation_id, or expand through visual_inspection_bundle source=highlight when context is ambiguous."
      });
      attachDirectVisionHandoff(observation, {
        mode: "highlight_visual_frame",
        source: "highlight",
        instruction: args.instruction,
        observationID: visualObservationID(observation),
        imageContent,
        includeImagesRequested: args.include_image ?? true,
        coordinateContract: directVisualCoordinateContract(visualObservationID(observation), "Use highlight-crop screenshot pixels with this observation_id. Validate before acting.")
      });
      return toolResult([textContent(observation), ...imageContent], observation.ok === false);
    }
    case "list_windows": {
      await ensureCompanion();
      const result = await callBridge("/windows");
      return toolResult([textContent(result)], result.ok === false);
    }
    case "observe_desktop": {
      await ensureCompanion();
      const imageFormat = resolvedVisualImageFormat(args);
      const observation = await callBridge("/observe", {
        method: "POST",
        body: {
          force_visual: args.force_visual ?? true,
          include_all_screens: args.include_all_screens ?? false,
          image_format: imageFormat
        }
      });
      observation.capture_policy = visualCapturePolicy(args);
      observation.codex_usage = "Use this desktop observation as a cached visual frame. Prefer visual_inspection_bundle or visual_scene_scan for complex visual work; direct actions should use the matching observation_id plus screenshot pixels.";
      const imageContent = await labelledObservationImageContent(observation, args.include_image ?? true, {
        label: "observe_desktop visual frame",
        role: "screen",
        codex_usage: "This image is a desktop screen capture. Use the matching observation_id and screenshot pixels, then validate before acting."
      });
      attachDirectVisionHandoff(observation, {
        mode: "observe_desktop",
        source: "desktop",
        instruction: args.instruction,
        observationID: visualObservationID(observation),
        imageContent,
        includeImagesRequested: args.include_image ?? true,
        coordinateContract: directVisualCoordinateContract(visualObservationID(observation))
      });
      return toolResult([textContent(observation), ...imageContent], observation.ok === false);
    }
    case "visual_grounding_frame": {
      await ensureCompanion();
      const imageFormat = resolvedVisualImageFormat(args);
      const observation = await callBridge("/observe", {
        method: "POST",
        body: {
          force_visual: true,
          include_all_screens: args.include_all_screens ?? false,
          image_format: imageFormat
        }
      });
      observation.codex_visual_instruction = args.instruction;
      observation.capture_policy = visualCapturePolicy(args);
      if (observation.ok === false || !visualObservationID(observation)) {
        observation.recommended_next_steps = observation.recommended_next_steps ?? desktopVisualFrameRecoveryPlan(args, "visual_grounding_frame");
        observation.codex_usage = "The desktop visual grounding frame is not action-ready. Do not infer screen state or click from stale context; use recommended_next_steps to verify permissions, refresh windows, retry capture, or inspect diagnostics before acting.";
        return toolResult([textContent(observation)], true);
      }
      observation.codex_usage = "Use the attached screenshot and visual_index to identify the requested target. Prefer AX/local visual elements when they agree with the pixels; otherwise reason over the image. For visual-only targets, call act with observation_id plus screenshot pixel x/y.";
      const imageContent = await labelledObservationImageContent(observation, args.include_image ?? true, {
        label: "visual_grounding_frame screen",
        role: "screen",
        codex_usage: "This image is a visual grounding frame for Codex native vision. Use the matching observation_id and screenshot pixels, then validate before acting."
      });
      attachDirectVisionHandoff(observation, {
        mode: "visual_grounding_frame",
        source: "desktop",
        instruction: args.instruction,
        observationID: visualObservationID(observation),
        imageContent,
        includeImagesRequested: args.include_image ?? true,
        coordinateContract: directVisualCoordinateContract(visualObservationID(observation))
      });
      return toolResult([textContent(observation), ...imageContent], observation.ok === false);
    }
    case "annotated_visual_frame": {
      await ensureCompanion();
      const imageFormat = resolvedVisualImageFormat(args);
      const observation = await callBridge("/observe", {
        method: "POST",
        body: {
          force_visual: true,
          include_all_screens: false,
          image_format: imageFormat,
          include_annotations: true,
          mcp_tool: "annotated_visual_frame"
        }
      });
      observation.codex_visual_instruction = args.instruction;
      observation.capture_policy = visualCapturePolicy(args);
      if (observation.ok === false || !visualObservationID(observation)) {
        observation.recommended_next_steps = observation.recommended_next_steps ?? desktopVisualFrameRecoveryPlan(args, "annotated_visual_frame");
        observation.codex_usage = "The annotated visual frame is not action-ready. Do not use old target ids or stale overlay labels; use recommended_next_steps to verify permissions, refresh windows, retry capture, or inspect diagnostics before acting.";
        return toolResult([textContent(observation)], true);
      }
      observation.codex_usage = "Inspect the annotated screenshot. Use printed target ids with resolve_target, or use the visual_targets preferred_action directly. If overlays obscure detail, call visual_grounding_frame or crop_visual_observation for an unobstructed view.";
      const imageContent = await labelledObservationImageContent(observation, args.include_image ?? true, {
        label: "annotated_visual_frame target overlay",
        role: "annotated",
        annotated: true,
        codex_usage: "This image is an annotated target overlay. Use printed target ids with resolve_target, or use this observation_id with screenshot pixels after validation."
      });
      attachDirectVisionHandoff(observation, {
        mode: "annotated_visual_frame",
        source: "desktop",
        instruction: args.instruction,
        observationID: visualObservationID(observation),
        imageContent,
        includeImagesRequested: args.include_image ?? true,
        coordinateContract: directVisualCoordinateContract(visualObservationID(observation))
      });
      return toolResult([textContent(observation), ...imageContent], observation.ok === false);
    }
    case "window_visual_frame": {
      await ensureCompanion();
      const imageFormat = resolvedVisualImageFormat(args);
      const observation = await callBridge("/window-frame", {
        method: "POST",
        body: {
          window_id: args.window_id,
          app: args.app,
          title: args.title,
          image_format: imageFormat,
          include_annotations: args.include_annotations ?? false
        }
      });
      observation.codex_visual_instruction = args.instruction;
      observation.capture_policy = visualCapturePolicy(args);
      if (observation.ok === false || !visualObservationID(observation)) {
        observation.recommended_next_steps = observation.recommended_next_steps ?? windowFrameRecoveryPlan(args, observation);
        observation.codex_usage = "The focused window frame is not action-ready. Window ids can go stale when apps close, move, or switch spaces; use recommended_next_steps to refresh windows, activate the intended target, recapture, or fall back to a full visual frame before acting.";
        return toolResult([textContent(observation)], true);
      }
      observation.codex_usage = "Use this focused window image for visual reasoning. For visual-only targets, call act with this observation_id plus x/y pixels from the window frame. If include_annotations was true, target ids printed on the image can be passed to resolve_target.";
      const imageContent = await labelledObservationImageContent(observation, args.include_image ?? true, {
        label: args.include_annotations ? "window_visual_frame annotated window" : "window_visual_frame window",
        role: "window",
        annotated: args.include_annotations ?? false,
        codex_usage: "This image is a focused app window. Use window-frame screenshot pixels with this observation_id, then validate before acting."
      });
      attachDirectVisionHandoff(observation, {
        mode: "window_visual_frame",
        source: "window",
        instruction: args.instruction,
        observationID: visualObservationID(observation),
        imageContent,
        includeImagesRequested: args.include_image ?? true,
        coordinateContract: directVisualCoordinateContract(visualObservationID(observation), "Use focused-window screenshot pixels with this observation_id. Validate before acting.")
      });
      return toolResult([textContent(observation), ...imageContent], observation.ok === false);
    }
    case "visual_inspection_bundle": {
      await ensureCompanion();
      const { bundle, images } = await enrichVisualInspectionBundle(args);
      return toolResult([textContent(bundle), ...images], bundle.ok === false);
    }
    case "visual_scene_scan": {
      await ensureCompanion();
      const { scan, images } = await enrichVisualSceneScan(args);
      return toolResult([textContent(scan), ...images], scan.ok === false);
    }
    case "visual_timeline_scan": {
      await ensureCompanion();
      const { timeline, images } = await enrichVisualTimelineScan(args);
      return toolResult([textContent(timeline), ...images], timeline.ok === false);
    }
    case "crop_visual_observation": {
      await ensureCompanion();
      const imageFormat = resolvedVisualImageFormat(args);
      const result = await callBridge("/crop", {
        method: "POST",
        body: {
          ...args,
          image_format: imageFormat
        }
	      });
	      result.capture_policy = visualCapturePolicy(args);
	      result.codex_usage = codexUsageForResult(result, "Use this crop as a first-class visual observation: pass its observation_id to search_visual_targets, read_visual_text, coordinate_grid_frame, tile_visual_observation, validate_visual_action, or act with crop-local x/y pixels.");
      const cropPath = args.include_annotations
        ? result?.annotated_screenshot?.path ?? result?.crop?.path
        : result?.crop?.path;
      const imageContent = await labelledImageContentFromPath(cropPath, args.include_image ?? true, {
        label: args.include_annotations ? "crop_visual_observation annotated crop" : "crop_visual_observation crop",
        role: "crop",
        observation_id: visualObservationID(result),
        source_rect_pixels: result?.source_rect_pixels ?? result?.crop?.source_rect_pixels,
        image_size_pixels: imageSizePixelsFromFrame(result),
        codex_usage: "This image is an action-capable crop. Use crop-local pixels with this crop observation_id, then validate before acting."
      });
      attachDirectVisionHandoff(result, {
        mode: "crop_visual_observation",
        source: "crop",
        instruction: args.instruction,
        observationID: visualObservationID(result),
        imageContent,
        includeImagesRequested: args.include_image ?? true,
        coordinateContract: directVisualCoordinateContract(visualObservationID(result), "Use crop-local screenshot pixels with this crop observation_id. Validate before acting.")
      });
      return toolResult([textContent(result), ...imageContent], result.ok === false);
    }
    case "tile_visual_observation": {
      await ensureCompanion();
      const imageFormat = resolvedVisualImageFormat(args);
      const observation = await callBridge("/tiles", {
        method: "POST",
        body: {
          observation_id: args.observation_id,
          rows: args.rows ?? 2,
          columns: args.columns ?? 2,
          overlap_pixels: args.overlap_pixels ?? 48,
          image_format: imageFormat,
          include_contact_sheet: args.include_contact_sheet ?? false
        }
      });
      if (observation.contact_sheet && !Array.isArray(observation.contact_sheet.tile_map)) {
        const tileEntries = observation.tiles ?? observation.screens ?? [];
        observation.contact_sheet = {
          ...observation.contact_sheet,
          tile_map: tileEntries.map((tile) => ({
            row: tile.row,
            column: tile.column,
            observation_id: tile.observation_id,
            label: `R${tile.row} C${tile.column}`,
            source_rect_pixels: tile.source_rect_pixels,
            image_size_pixels: tile.image_size_pixels
          }))
        };
      }
      observation.capture_policy = visualCapturePolicy(args);
	      observation.codex_usage = codexUsageForResult(observation, "Inspect these overlapping tiles for fine visual detail. Each tile has its own observation_id; for visual-only targets inside a tile, call act with that tile observation_id plus tile-local x/y pixels. When include_contact_sheet is true, first use the contact sheet's R/C badges and contact_sheet.tile_map to choose which tile to inspect.");
      const tileEntries = observation.tiles ?? observation.screens ?? [];
      const maxAttachedTileImages = (args.include_image ?? true)
        ? boundedInteger(args.max_attached_tile_images, tileEntries.length, 0, 36)
        : 0;
      const tileImageContent = await directTileImageContent(tileEntries, args.include_image ?? true, maxAttachedTileImages);
      const contactSheetImageContent = await directTileContactSheetContent(observation.contact_sheet, args.include_contact_sheet ?? false, args.observation_id);
      const imageContent = [...tileImageContent, ...contactSheetImageContent];
      const tileAttachmentOrder = directVisualAttachmentOrder(imageContent);
      const attachedTileIDs = attachedObservationIDsFromOrder(tileAttachmentOrder, "tile");
      const contactSheetAttached = tileAttachmentOrder.some((entry) => entry.role === "contact_sheet" && entry.image_attached === true);
      const markTileAttachment = (tile) => ({
        ...tile,
        image_attached: attachedTileIDs.has(tile.observation_id)
      });
      if (Array.isArray(observation.tiles)) {
        observation.tiles = observation.tiles.map(markTileAttachment);
      }
      if (Array.isArray(observation.screens)) {
        observation.screens = observation.screens.map(markTileAttachment);
      }
      observation.attachment_budget = {
        include_images: args.include_image ?? true,
        include_contact_sheet: args.include_contact_sheet ?? false,
        max_attached_tile_images: maxAttachedTileImages,
        attached_tile_count: attachedTileIDs.size,
        contact_sheet_attached: contactSheetAttached,
        tile_count: observation.tile_count ?? observation.tiles?.length ?? observation.screens?.length ?? 0
      };
      attachDirectVisionHandoff(observation, {
        mode: "tile_visual_observation",
        source: "tiles",
        instruction: args.instruction,
        observationID: args.observation_id,
        imageContent,
        includeImagesRequested: (args.include_image ?? true) || (args.include_contact_sheet ?? false),
        coordinateContract: directVisualCoordinateContract(args.observation_id, "Each tile has its own observation_id and tile-local pixels. Use tile observation ids for tile actions, or map source_rect_pixels back to the source observation.")
      });
      return toolResult([textContent(observation), ...imageContent], observation.ok === false);
    }
    case "read_visual_text": {
      await ensureCompanion();
      const result = await callBridge("/visual-text", {
        method: "POST",
        body: {
          observation_id: args.observation_id,
          query: args.query,
          minimum_confidence: args.minimum_confidence ?? 0.4,
          max_results: args.max_results ?? 80
        }
      });
	      result.codex_usage = codexUsageForResult(result, "Use text_blocks to target visible text without another screenshot. preferred_action clicks the text block; crop_action returns a local crop around it.");
      return toolResult([textContent(result)], result.ok === false);
    }
    case "search_visual_targets": {
      await ensureCompanion();
      const result = await callBridge("/visual-targets/search", {
        method: "POST",
        body: {
          observation_id: args.observation_id,
          query: args.query,
          source: args.source ?? "any",
          minimum_score: args.minimum_score ?? 0,
          max_results: args.max_results ?? 20
        }
      });
	      result.codex_usage = codexUsageForResult(result, "Use matches to select a stable visual target without another screenshot. preferred_action can be passed to act; crop_action can be passed to crop_visual_observation for closer inspection.");
      return toolResult([textContent(result)], result.ok === false);
    }
    case "target_visual_frame": {
      await ensureCompanion();
      const imageFormat = resolvedVisualImageFormat(args);
      const observation = await callBridge("/target-frame", {
        method: "POST",
        body: {
          observation_id: args.observation_id,
          target_id: args.target_id,
        label: args.label,
        padding: args.padding ?? 96,
        image_format: imageFormat,
        include_annotations: args.include_annotations ?? false
      }
      });
	      observation.codex_usage = codexUsageForResult(observation, "Use this target-focused crop for close visual reasoning. For visual-only targets inside the crop, call act with this returned observation_id plus crop-local x/y pixels.");
      observation.capture_policy = visualCapturePolicy(args);
      const imageContent = await labelledObservationImageContent(observation, args.include_image ?? true, {
        label: args.include_annotations ? "target_visual_frame annotated crop" : "target_visual_frame crop",
        role: "target",
        annotated: args.include_annotations ?? false,
        codex_usage: "This image is a target-focused crop. Use crop-local pixels with the returned observation_id, then validate before acting."
      });
      attachDirectVisionHandoff(observation, {
        mode: "target_visual_frame",
        source: "target",
        instruction: args.instruction,
        observationID: visualObservationID(observation),
        imageContent,
        includeImagesRequested: args.include_image ?? true,
        coordinateContract: directVisualCoordinateContract(visualObservationID(observation), "Use target-crop local screenshot pixels with this observation_id. Validate before acting.")
      });
      return toolResult([textContent(observation), ...imageContent], observation.ok === false);
    }
    case "coordinate_grid_frame": {
      await ensureCompanion();
      const result = await callBridge("/visual-grid", {
        method: "POST",
        body: {
          observation_id: args.observation_id,
          rows: args.rows ?? 8,
          columns: args.columns ?? 12,
          label_every: args.label_every ?? 2,
          image_format: args.image_format
        }
      });
	      result.codex_usage = codexUsageForResult(result, "Use the attached grid image to read approximate screenshot x/y coordinates. Then call act with this observation_id and the chosen x/y, preferably with dry_run first for coordinate validation.");
      const imageContent = await visualBundleGridImageContent(result, args.include_image ?? true, result?.grid_screenshot?.observation_id ?? args.observation_id, "coordinate_grid_frame grid");
      attachDirectVisionHandoff(result, {
        mode: "coordinate_grid_frame",
        source: "grid",
        instruction: args.instruction,
        observationID: result?.grid_screenshot?.observation_id ?? args.observation_id,
        imageContent,
        includeImagesRequested: args.include_image ?? true,
        coordinateContract: directVisualCoordinateContract(result?.grid_screenshot?.observation_id ?? args.observation_id, "Use this grid overlay to read x/y screenshot pixels for the source observation_id, then validate before acting.")
      });
      return toolResult([textContent(result), ...imageContent], result.ok === false);
    }
    case "probe_visual_observation": {
      await ensureCompanion();
      const result = await callBridge("/visual-probe", {
        method: "POST",
        body: {
          observation_id: args.observation_id,
          points: args.points ?? [],
          regions: args.regions ?? [],
          sample_radius_pixels: args.sample_radius_pixels ?? 0,
          max_points: args.max_points ?? 50,
          max_regions: args.max_regions ?? 20
        }
      });
	      result.codex_usage = codexUsageForResult(result, "Use point_samples and region_samples to verify exact visual state without another screenshot. Region crop_action can zoom into a sampled area; dry-run actions validate sampled coordinates before mutation.");
      return toolResult([textContent(result)], result.ok === false);
    }
    case "find_similar_visual_regions": {
      await ensureCompanion();
      const result = await callBridge("/visual-similarity", {
        method: "POST",
        body: {
          observation_id: args.observation_id,
          x: args.x,
          y: args.y,
          width: args.width,
          height: args.height,
          exemplar_region: args.exemplar_region,
          target_id: args.target_id,
          label: args.label,
          padding: args.padding,
          search_x: args.search_x,
          search_y: args.search_y,
          search_width: args.search_width,
          search_height: args.search_height,
          stride_pixels: args.stride_pixels,
          minimum_similarity: args.minimum_similarity,
          use_feature_print: args.use_feature_print,
          feature_print_refine_limit: args.feature_print_refine_limit,
          max_results: args.max_results,
          include_exemplar: args.include_exemplar
        }
      });
      result.codex_usage = result.match_count === 0 && result.codex_usage
        ? result.codex_usage
        : codexUsageForResult(result, "Use matches to find repeated visual-only objects without another screenshot. Inspect each match with crop_action, then validate a click/drag using dry_run_center_action before mutation.");
      return toolResult([textContent(result)], result.ok === false);
    }
    case "visual_workflow_status": {
      await ensureCompanion();
      const result = await callBridge("/visual-workflow", {
        method: "POST",
        body: {
          observation_id: args.observation_id,
          query: args.query,
          instruction: args.instruction,
          app: args.app,
          title: args.title,
          context: args.context,
          domain: args.domain
        }
      });
      const capturePolicy = visualCapturePolicy(args, args.instruction ?? args.query);
      result.capture_policy = capturePolicy;
      result.recommended_next_steps = recommendedStepsWithCapturePolicy(result.recommended_next_steps, capturePolicy);
      addVisualDomainWorkflowGuidance(result, args, capturePolicy);
      addTemporalVisualWorkflowGuidance(result, args, capturePolicy);
      result.codex_usage = "Use visual_strategy.recommended_order, visual_strategy.domain_profile, domain_recommended_next_steps, and recommended_next_steps to choose the next visual MCP call without reflexively taking another screenshot: bounded timeline sampling for motion/hover/loading/video/game state, cached target search, visual_similarity, OCR, coordinate grid, pixel/region probe, scene scan, tiling, or dry-run validation. For games, CAD, photos, canvases, tiny icons, and pixel/color checks, preserve lossless capture and close mutations with visual-change verification.";
      return toolResult([textContent(result)], result.ok === false);
    }
    case "pointer_status": {
      await ensureCompanion();
      const result = await callBridge("/pointer", {
        method: "POST",
        body: {
          observation_id: args.observation_id
        }
      });
      result.codex_usage = result.codex_usage
        ?? "Use observation_point to reason about the current cursor inside a cached visual frame, or use preferred_actions for dry-run click validation and hover continuity.";
      return toolResult([textContent(result)], result.ok === false);
    }
    case "list_visual_observations": {
      await ensureCompanion();
      const result = await callBridge("/observations", {
        method: "POST",
        body: {
          limit: args.limit ?? 25,
          include_recommended_actions: args.include_recommended_actions ?? true
        }
      });
      enrichVisualObservationInventory(result);
      result.codex_usage = "Use observations to recover cached observation_id values and continue from recommended_actions: inspect_cached_frame, search_targets, visual_similarity, read_text, workflow_status, coordinate_grid, visual_probe, pointer_inspection, tile, diff_from_previous, diff_to_latest, or first_target_action without another screenshot. Use only observations marked actionability:\"actionable\" for screenshot-pixel actions; unsafe_for_pixel_actions frames require fresh capture, cleanup, or permission recovery before click/drag/type coordinates.";
      return toolResult([textContent(result)], result.ok === false);
    }
    case "wait_for_visual_change": {
      await ensureCompanion();
      const requestedTimeoutMs = args.timeout_ms ?? 5000;
      const bridgeTimeoutMs = Math.max(BRIDGE_REQUEST_TIMEOUT_MS, requestedTimeoutMs + 5000);
      const result = await callBridge("/wait-visual-change", {
        method: "POST",
        body: {
          observation_id: args.observation_id,
          baseline_sha256: args.baseline_sha256,
          baseline_perceptual_hash: args.baseline_perceptual_hash,
          perceptual_threshold: args.perceptual_threshold,
          timeout_ms: requestedTimeoutMs,
          interval_ms: args.interval_ms ?? 250,
          include_observation: args.include_observation ?? false,
          include_observation_on_timeout: args.include_observation_on_timeout ?? false,
          include_annotations: args.include_annotations ?? false,
          include_all_screens: args.include_all_screens ?? false,
          image_format: resolvedVisualImageFormat(args)
        },
        timeoutMs: bridgeTimeoutMs
      });
      result.capture_policy = visualCapturePolicy(args);
      result.recommended_next_steps = recommendedStepsWithCapturePolicy(result.recommended_next_steps, result.capture_policy);
      const imageContent = result?.observation
        ? await labelledObservationImageContent(result.observation, args.include_image ?? false, {
          label: result.changed === false ? "wait_for_visual_change timeout observation" : "wait_for_visual_change current observation",
          role: result.changed === false ? "timeout" : "current",
          annotated: args.include_annotations ?? false,
          codex_usage: result.changed === false
            ? "This image is the final unchanged frame from the visual wait. Use it to recover coordinates, inspect overlays, or validate that the prior action missed before trying another mutation."
            : "This image is the changed frame detected by the visual wait. Compare it with the baseline observation_id or call diff_visual_observations before planning the next action."
        })
        : [];
      if (result?.observation) {
        attachDirectVisionHandoff(result.observation, {
          mode: result.changed === false ? "visual_change_timeout_observation" : "visual_change_current_observation",
          source: result.changed === false ? "visual_wait_timeout" : "visual_wait",
          instruction: result.changed === false ? "inspect unchanged visual state" : "inspect changed visual state",
          observationID: visualObservationID(result.observation),
          imageContent,
          includeImagesRequested: args.include_image ?? false,
          coordinateContract: directVisualCoordinateContract(visualObservationID(result.observation), "Use visual-wait screenshot pixels only for verification, diffing, coordinate recovery, or validated follow-up actions.")
        });
        result.current_visual_handoff = result.observation.codex_vision_handoff;
      }
      return toolResult([textContent(result), ...imageContent], result.ok === false);
    }
    case "diff_visual_observations": {
      await ensureCompanion();
      const result = await callBridge("/visual-diff", {
        method: "POST",
        body: {
          baseline_observation_id: args.baseline_observation_id,
          current_observation_id: args.current_observation_id,
          rows: args.rows ?? 18,
          columns: args.columns ?? 32,
          difference_threshold: args.difference_threshold ?? 28,
          padding: args.padding ?? 24,
          include_crops: args.include_crops ?? false,
          max_regions: args.max_regions ?? 12,
          image_format: args.image_format
        }
      });
      result.codex_usage = codexUsageForResult(result, "Use regions to inspect where the screen changed. Each region crop_action targets the current observation and can be passed to crop_visual_observation.");
      const imageContent = [];
      if ((args.include_image ?? true) && (args.include_crops ?? false)) {
        for (const [index, region] of (Array.isArray(result?.regions) ? result.regions : []).entries()) {
          if (!region?.crop?.path) continue;
          imageContent.push(...await labelledImageContentFromPath(region.crop.path, true, {
            label: `diff_visual_observations changed region ${region.id ?? index}`,
            role: "changed_region",
            column: index,
            observation_id: args.current_observation_id,
            source_rect_pixels: region.crop.source_rect_pixels ?? region.bbox_pixels,
            image_size_pixels: region.crop.image_size_pixels,
            codex_usage: "This image is a changed-region crop from the current observation. Inspect it before choosing a follow-up action, and use the matching crop_action or validate_visual_action before mutating again."
          }));
        }
      }
      const attachmentOrder = visualAttachmentOrderFromContent(imageContent);
      const diffRegions = Array.isArray(result?.regions) ? result.regions : [];
      result.visual_attachment_order = attachmentOrder;
      result.changed_regions_visual_handoff = codexVisionHandoff({
        mode: "visual_diff_changed_regions",
        source: "visual_diff",
        instruction: "inspect changed visual regions",
        observationID: args.current_observation_id,
        imageContent,
        attachmentOrder,
        attachmentBudget: {
          include_images: (args.include_image ?? true) && (args.include_crops ?? false),
          requested_image_count: (args.include_crops ?? false) ? diffRegions.length : 0
        },
        coordinateContract: result.coordinate_contract ?? directVisualCoordinateContract(args.current_observation_id, "Use changed-region source_rect_pixels in the current observation. Inspect crop pixels first, then validate any follow-up mutation.")
      });
      result.changed_regions_visual_delivery_recovery = result.changed_regions_visual_handoff.visual_delivery_recovery;
      return toolResult([textContent(result), ...imageContent], result.ok === false);
    }
    case "cleanup_observations": {
      await ensureCompanion();
      const result = await callBridge("/cleanup", {
        method: "POST",
        body: { older_than_seconds: args.older_than_seconds ?? 600 }
      });
      return toolResult([textContent(result)], result.ok === false);
    }
    case "open_visual_test_harness": {
      await ensureCompanion();
      const result = await callBridge("/visual-test-harness", {
        method: "POST",
        body: { action: args.action ?? "show" }
      });
      return toolResult([textContent(result)], result.ok === false);
    }
    case "run_torture_test": {
      await ensureCompanion();
      const iterations = args.iterations ?? 100;
      const result = await callBridge("/torture-test", {
        method: "POST",
        body: {
          iterations,
          include_visual: args.include_visual ?? false,
          visual_every: args.visual_every ?? 25
        },
        timeoutMs: Math.max(BRIDGE_REQUEST_TIMEOUT_MS, 30_000 + (iterations * 250))
      });
      return toolResult([textContent(result)], result.ok === false);
    }
    default:
      return toolResult([textContent({ ok: false, error: `Unknown tool ${name}` })], true);
  }
}

async function handleMessage(message) {
  if (!message.id && message.method?.startsWith("notifications/")) return;

  try {
    if (message.method === "initialize") {
      writeMessage({
        jsonrpc: "2.0",
        id: message.id,
        result: {
          protocolVersion: message.params?.protocolVersion ?? "2025-06-18",
          capabilities: { tools: { listChanged: false } },
          serverInfo: { name: "thisthat-mcp", version: "0.1.0" }
        }
      });
    } else if (message.method === "tools/list") {
      writeMessage({ jsonrpc: "2.0", id: message.id, result: { tools: advertisedTools } });
    } else if (message.method === "tools/call") {
      const toolName = message.params?.name;
      const toolArguments = message.params?.arguments ?? {};
      validateToolArguments(toolName, toolArguments);
      const result = await handleToolCall(toolName, toolArguments);
      writeMessage({ jsonrpc: "2.0", id: message.id, result });
    } else {
      writeMessage({
        jsonrpc: "2.0",
        id: message.id,
        error: { code: -32601, message: `Method not found: ${message.method}` }
      });
    }
  } catch (error) {
    writeMessage({
      jsonrpc: "2.0",
      id: message.id,
      result: toolResult([textContent(toolErrorContent(error, message.params?.name ?? message.method))], true)
    });
  }
}

let inputBuffer = Buffer.alloc(0);

process.stdin.on("data", (chunk) => {
  inputBuffer = Buffer.concat([inputBuffer, chunk]);

  while (inputBuffer.length > 0) {
    const headerEnd = inputBuffer.indexOf("\r\n\r\n");
    if (headerEnd === -1) {
      const newlineEnd = inputBuffer.indexOf("\n");
      if (newlineEnd === -1) return;

      const line = inputBuffer.subarray(0, newlineEnd).toString("utf8").trim();
      inputBuffer = inputBuffer.subarray(newlineEnd + 1);
      if (!line) continue;
      try {
        void handleMessage(JSON.parse(line));
      } catch {
        continue;
      }
      continue;
    }

    const headerText = inputBuffer.subarray(0, headerEnd).toString("utf8");
    const contentLengthHeader = headerText
      .split(/\r?\n/)
      .map((line) => line.split(":"))
      .find(([name]) => name?.trim().toLowerCase() === "content-length");
    const contentLength = Number(contentLengthHeader?.slice(1).join(":").trim());
    if (!Number.isFinite(contentLength) || contentLength < 0) {
      inputBuffer = inputBuffer.subarray(headerEnd + 4);
      continue;
    }

    const bodyStart = headerEnd + 4;
    const bodyEnd = bodyStart + contentLength;
    if (inputBuffer.length < bodyEnd) return;

    const body = inputBuffer.subarray(bodyStart, bodyEnd).toString("utf8");
    inputBuffer = inputBuffer.subarray(bodyEnd);

    try {
      void handleMessage(JSON.parse(body));
    } catch {
      continue;
    }
  }
});
