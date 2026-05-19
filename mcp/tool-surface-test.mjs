#!/usr/bin/env node
import { spawn } from "node:child_process";
import process from "node:process";

const expectedTools = [
  "launch_companion",
  "bridge_health",
  "bridge_diagnostics",
  "codex_readiness",
  "permission_preflight",
  "observe_desktop",
  "get_highlight_context",
  "highlight_visual_frame",
  "list_windows",
  "visual_grounding_frame",
  "annotated_visual_frame",
  "window_visual_frame",
  "visual_inspection_bundle",
  "visual_scene_scan",
  "visual_timeline_scan",
  "crop_visual_observation",
  "tile_visual_observation",
  "read_visual_text",
  "search_visual_targets",
  "target_visual_frame",
  "coordinate_grid_frame",
  "probe_visual_observation",
  "find_similar_visual_regions",
  "visual_workflow_status",
  "pointer_status",
  "list_visual_observations",
  "wait_for_visual_change",
  "diff_visual_observations",
  "cleanup_observations",
  "open_visual_test_harness",
  "run_torture_test"
];

const requiredSchemas = new Map([
  ["launch_companion", ["app_path", "bundle_id", "timeout_ms"]],
  ["bridge_diagnostics", ["limit", "include_visual_image"]],
  ["codex_readiness", ["app_path", "config_path"]],
  ["permission_preflight", ["permissions", "request_prompts", "open_settings"]],
  ["highlight_visual_frame", ["instruction", "include_image", "include_annotations", "image_format"]],
  ["visual_grounding_frame", ["instruction", "include_image", "include_all_screens", "image_format"]],
  ["window_visual_frame", ["instruction", "window_id", "app", "title", "include_image", "image_format"]],
  ["visual_inspection_bundle", ["instruction", "source", "observation_id", "target_id", "label", "window_id", "app", "title", "margin", "padding", "x", "y", "width", "height", "detail_level", "include_images", "include_all_screens", "image_format", "query", "rows", "columns", "tile_rows", "tile_columns", "max_attached_tile_images", "max_results"]],
  ["visual_scene_scan", ["instruction", "source", "observation_id", "target_id", "label", "window_id", "app", "title", "margin", "padding", "x", "y", "width", "height", "query", "rows", "columns", "overlap_pixels", "include_primary_image", "include_tile_images", "include_contact_sheet", "image_format", "max_attached_tile_images", "include_tile_index", "max_results_per_tile"]],
  ["visual_timeline_scan", ["instruction", "sample_count", "interval_ms", "include_images", "max_attached_frames", "include_all_screens", "image_format"]],
  ["crop_visual_observation", ["observation_id", "x", "y", "width", "height", "include_image", "include_annotations", "image_format"]],
  ["tile_visual_observation", ["observation_id", "rows", "columns", "overlap_pixels", "include_image", "include_contact_sheet", "max_attached_tile_images", "image_format"]],
  ["read_visual_text", ["observation_id", "query", "minimum_confidence", "max_results"]],
  ["search_visual_targets", ["observation_id", "query", "source", "minimum_score", "max_results"]],
  ["target_visual_frame", ["observation_id", "target_id", "label", "padding", "include_image", "include_annotations", "image_format"]],
  ["coordinate_grid_frame", ["observation_id", "rows", "columns", "label_every", "include_image", "image_format"]],
  ["probe_visual_observation", ["observation_id", "points", "regions", "sample_radius_pixels", "max_points", "max_regions"]],
  ["find_similar_visual_regions", ["observation_id", "x", "y", "width", "height", "exemplar_region", "target_id", "label", "padding", "search_x", "search_y", "search_width", "search_height", "stride_pixels", "minimum_similarity", "use_feature_print", "feature_print_refine_limit", "max_results", "include_exemplar"]],
  ["visual_workflow_status", ["observation_id", "query", "instruction", "app", "title", "context", "domain"]],
  ["pointer_status", ["observation_id"]],
  ["list_visual_observations", ["limit", "include_recommended_actions"]],
  ["wait_for_visual_change", ["observation_id", "baseline_sha256", "baseline_perceptual_hash", "perceptual_threshold", "timeout_ms", "interval_ms", "include_observation", "include_observation_on_timeout", "include_annotations", "include_all_screens", "include_image", "image_format"]],
  ["diff_visual_observations", ["baseline_observation_id", "current_observation_id", "rows", "columns", "difference_threshold", "padding", "include_crops", "include_image", "image_format", "max_regions"]],
  ["cleanup_observations", ["older_than_seconds"]],
  ["open_visual_test_harness", ["action"]],
  ["run_torture_test", ["iterations", "include_visual", "visual_every"]]
]);

const requiredSchemaRequiredFields = new Map([
  ["highlight_visual_frame", ["instruction"]],
  ["visual_grounding_frame", ["instruction"]],
  ["annotated_visual_frame", ["instruction"]],
  ["window_visual_frame", ["instruction"]],
  ["visual_timeline_scan", ["instruction"]],
  ["crop_visual_observation", ["x", "y", "width", "height"]],
  ["tile_visual_observation", ["observation_id"]],
  ["read_visual_text", ["observation_id"]],
  ["coordinate_grid_frame", ["observation_id"]],
  ["probe_visual_observation", ["observation_id"]],
  ["find_similar_visual_regions", ["observation_id"]],
  ["diff_visual_observations", ["baseline_observation_id", "current_observation_id"]]
]);

const child = spawn(process.execPath, ["./thisthat-mcp.mjs"], {
  cwd: new URL(".", import.meta.url),
  stdio: ["pipe", "pipe", "inherit"]
});

let nextId = 1;
let buffer = Buffer.alloc(0);
const pending = new Map();

child.stdout.on("data", (chunk) => {
  buffer = Buffer.concat([buffer, chunk]);
  while (true) {
    const headerEnd = buffer.indexOf("\r\n\r\n");
    if (headerEnd === -1) {
      const newlineEnd = buffer.indexOf("\n");
      if (newlineEnd === -1) return;
      const line = buffer.subarray(0, newlineEnd).toString("utf8").trim();
      buffer = buffer.subarray(newlineEnd + 1);
      if (!line) continue;
      const message = JSON.parse(line);
      const resolver = pending.get(message.id);
      if (resolver) {
        pending.delete(message.id);
        resolver(message);
      }
      continue;
    }
    const header = buffer.subarray(0, headerEnd).toString("utf8");
    const length = Number(header.split(/\r?\n/).find((line) => line.toLowerCase().startsWith("content-length:"))?.split(":").slice(1).join(":").trim());
    const bodyStart = headerEnd + 4;
    const bodyEnd = bodyStart + length;
    if (buffer.length < bodyEnd) return;
    const message = JSON.parse(buffer.subarray(bodyStart, bodyEnd).toString("utf8"));
    buffer = buffer.subarray(bodyEnd);
    const resolver = pending.get(message.id);
    if (resolver) {
      pending.delete(message.id);
      resolver(message);
    }
  }
});

function request(method, params = {}) {
  const id = nextId++;
  const body = JSON.stringify({ jsonrpc: "2.0", id, method, params });
  child.stdin.write(`${body}\n`);
  return new Promise((resolve) => pending.set(id, resolve));
}

async function expectInvalidArguments(name, args, expectedMessage) {
  const response = await request("tools/call", {
    name,
    arguments: args
  });
  const payloadText = response.result?.content?.find?.((item) => item.type === "text")?.text;
  if (response.result?.isError !== true || !payloadText?.includes?.("Invalid arguments")) {
    throw new Error(`${name} accepted invalid arguments ${JSON.stringify(args)}`);
  }
  if (!payloadText.includes(expectedMessage)) {
    throw new Error(`${name} invalid-argument response did not include ${JSON.stringify(expectedMessage)}: ${payloadText}`);
  }
}

try {
  const init = await request("initialize", {
    protocolVersion: "2025-06-18",
    capabilities: {},
    clientInfo: { name: "tool-surface-test", version: "0.1.0" }
  });
  if (init.result?.serverInfo?.name !== "thisthat-mcp") {
    throw new Error("initialize did not return thisthat-mcp server info");
  }

  const response = await request("tools/list");
  const tools = response.result?.tools ?? [];
  const names = tools.map((tool) => tool.name);
  const duplicateNames = names.filter((name, index) => names.indexOf(name) !== index);
  if (duplicateNames.length > 0) {
    throw new Error(`Duplicate tools: ${duplicateNames.join(", ")}`);
  }

  const missing = expectedTools.filter((name) => !names.includes(name));
  const unexpected = names.filter((name) => !expectedTools.includes(name));
  if (missing.length > 0 || unexpected.length > 0) {
    throw new Error(`Tool surface mismatch. Missing: ${missing.join(", ") || "none"}. Unexpected: ${unexpected.join(", ") || "none"}.`);
  }

  for (const tool of tools) {
    if (tool.inputSchema?.type !== "object") {
      throw new Error(`${tool.name} schema must be an object`);
    }
    if (tool.inputSchema?.additionalProperties !== false) {
      throw new Error(`${tool.name} must disallow unknown top-level arguments`);
    }
    if (!tool.description || tool.description.length < 20) {
      throw new Error(`${tool.name} needs a useful description`);
    }
  }

  for (const [toolName, propertyNames] of requiredSchemas) {
    const tool = tools.find((candidate) => candidate.name === toolName);
    const properties = tool?.inputSchema?.properties ?? {};
    for (const propertyName of propertyNames) {
      if (!Object.hasOwn(properties, propertyName)) {
        throw new Error(`${toolName} is missing schema property ${propertyName}`);
      }
    }
  }

  for (const [toolName, requiredFields] of requiredSchemaRequiredFields) {
    const tool = tools.find((candidate) => candidate.name === toolName);
    const required = tool?.inputSchema?.required ?? [];
    for (const requiredField of requiredFields) {
      if (!required.includes(requiredField)) {
        throw new Error(`${toolName} is missing required schema field ${requiredField}`);
      }
    }
  }

  const highlightContextProperties = tools.find((tool) => tool.name === "get_highlight_context")?.inputSchema?.properties ?? {};
  if (Object.keys(highlightContextProperties).length !== 0) {
    throw new Error("get_highlight_context must not accept arguments");
  }

  const sceneScan = tools.find((tool) => tool.name === "visual_scene_scan");
  const sceneScanMaxAttachedTiles = sceneScan?.inputSchema?.properties?.max_attached_tile_images?.maximum;
  if (sceneScanMaxAttachedTiles !== 36) {
    throw new Error("visual_scene_scan max_attached_tile_images must allow all 36 dense-sweep tiles");
  }
  if (sceneScan?.inputSchema?.properties?.margin?.maximum !== 600 || sceneScan?.inputSchema?.properties?.padding?.maximum !== 600 || sceneScan?.inputSchema?.properties?.width?.minimum !== 1 || sceneScan?.inputSchema?.properties?.height?.minimum !== 1) {
    throw new Error("visual_scene_scan must bound highlight, target, and crop source controls");
  }
  const visualInspectionBundle = tools.find((tool) => tool.name === "visual_inspection_bundle");
  if (visualInspectionBundle?.inputSchema?.required?.includes?.("instruction")) {
    throw new Error("visual_inspection_bundle must allow cached-observation recovery calls without instruction");
  }
  if (visualInspectionBundle?.inputSchema?.properties?.padding?.maximum !== 600 || visualInspectionBundle?.inputSchema?.properties?.rows?.maximum !== 40 || visualInspectionBundle?.inputSchema?.properties?.columns?.maximum !== 60 || visualInspectionBundle?.inputSchema?.properties?.max_results?.maximum !== 100) {
    throw new Error("visual_inspection_bundle must bound crop, grid, and enrichment payload controls");
  }
  if (sceneScan?.inputSchema?.required?.includes?.("instruction")) {
    throw new Error("visual_scene_scan must allow cached-observation recovery calls without instruction");
  }
  const timelineScan = tools.find((tool) => tool.name === "visual_timeline_scan");
  if (timelineScan?.inputSchema?.properties?.sample_count?.maximum !== 12 || timelineScan?.inputSchema?.properties?.interval_ms?.maximum !== 5000 || timelineScan?.inputSchema?.properties?.max_attached_frames?.maximum !== 12) {
    throw new Error("visual_timeline_scan must bound temporal sampling and image attachment controls");
  }
  const visualWorkflowStatus = tools.find((tool) => tool.name === "visual_workflow_status");
  if (!visualWorkflowStatus?.description?.includes("bounded timeline sampling")) {
    throw new Error("visual_workflow_status description must advertise bounded timeline sampling for dynamic visual tasks");
  }
  const workflowDomains = visualWorkflowStatus?.inputSchema?.properties?.domain?.enum ?? [];
  for (const domain of ["fusion_360", "cad", "game", "photo", "video", "canvas"]) {
    if (!workflowDomains.includes(domain)) {
      throw new Error(`visual_workflow_status domain enum is missing ${domain}`);
    }
  }
  const tileVisual = tools.find((tool) => tool.name === "tile_visual_observation");
  if (tileVisual?.inputSchema?.properties?.rows?.maximum !== 6 || tileVisual?.inputSchema?.properties?.columns?.maximum !== 6) {
    throw new Error("tile_visual_observation must expose 6x6 dense tiling to match visual_scene_scan");
  }
  const targetVisualFrame = tools.find((tool) => tool.name === "target_visual_frame");
  if (targetVisualFrame?.inputSchema?.properties?.padding?.maximum !== 600) {
    throw new Error("target_visual_frame must bound target crop padding");
  }
  const coordinateGridFrame = tools.find((tool) => tool.name === "coordinate_grid_frame");
  if (coordinateGridFrame?.inputSchema?.properties?.rows?.maximum !== 40 || coordinateGridFrame?.inputSchema?.properties?.columns?.maximum !== 60 || coordinateGridFrame?.inputSchema?.properties?.label_every?.maximum !== 20) {
    throw new Error("coordinate_grid_frame must bound grid density controls");
  }
  const bridgeDiagnostics = tools.find((tool) => tool.name === "bridge_diagnostics");
  if (bridgeDiagnostics?.inputSchema?.properties?.limit?.maximum !== 500) {
    throw new Error("bridge_diagnostics must bound diagnostic log payload size");
  }
  const readVisualText = tools.find((tool) => tool.name === "read_visual_text");
  if (readVisualText?.inputSchema?.properties?.minimum_confidence?.minimum !== 0 || readVisualText?.inputSchema?.properties?.minimum_confidence?.maximum !== 1 || readVisualText?.inputSchema?.properties?.max_results?.maximum !== 300) {
    throw new Error("read_visual_text must bound OCR confidence and result payload controls");
  }
  const searchVisualTargets = tools.find((tool) => tool.name === "search_visual_targets");
  if (searchVisualTargets?.inputSchema?.properties?.minimum_score?.minimum !== 0 || searchVisualTargets?.inputSchema?.properties?.minimum_score?.maximum !== 1 || searchVisualTargets?.inputSchema?.properties?.max_results?.maximum !== 100) {
    throw new Error("search_visual_targets must bound target score and result payload controls");
  }
  const probeVisualObservation = tools.find((tool) => tool.name === "probe_visual_observation");
  if (probeVisualObservation?.inputSchema?.properties?.sample_radius_pixels?.maximum !== 40 || probeVisualObservation?.inputSchema?.properties?.max_points?.maximum !== 200 || probeVisualObservation?.inputSchema?.properties?.max_regions?.maximum !== 80) {
    throw new Error("probe_visual_observation must bound pixel probe payload controls");
  }
  const listVisualObservations = tools.find((tool) => tool.name === "list_visual_observations");
  if (listVisualObservations?.inputSchema?.properties?.limit?.maximum !== 100) {
    throw new Error("list_visual_observations must bound cached observation inventory size");
  }

  const imageFormatTools = [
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
    "target_visual_frame",
    "coordinate_grid_frame",
    "wait_for_visual_change",
    "diff_visual_observations"
  ];
  for (const toolName of imageFormatTools) {
    const propertyName = "image_format";
    const enumValues = tools.find((tool) => tool.name === toolName)?.inputSchema?.properties?.[propertyName]?.enum ?? [];
    if (enumValues.length !== 2 || !enumValues.includes("jpeg") || !enumValues.includes("png")) {
      throw new Error(`${toolName}.${propertyName} must restrict image encoding to jpeg/png`);
    }
  }

  const permissionEnums = tools.find((tool) => tool.name === "permission_preflight")?.inputSchema?.properties?.permissions?.items?.enum ?? [];
  for (const permission of ["accessibility", "screen_recording", "screen_content"]) {
    if (!permissionEnums.includes(permission)) {
      throw new Error(`permission_preflight permissions enum is missing ${permission}`);
    }
  }

  await expectInvalidArguments("observe_desktop", { force_visual: true, extra: true }, "arguments.extra is not a supported argument");
  await expectInvalidArguments("visual_grounding_frame", { instruction: "inspect", image_format: "webp" }, "arguments.image_format must be one of jpeg, png");
  await expectInvalidArguments("coordinate_grid_frame", { observation_id: "obs-1", image_format: "webp" }, "arguments.image_format must be one of jpeg, png");
  await expectInvalidArguments("diff_visual_observations", { baseline_observation_id: "obs-1", current_observation_id: "obs-2", image_format: "webp" }, "arguments.image_format must be one of jpeg, png");
  await expectInvalidArguments("bridge_diagnostics", { limit: 501 }, "arguments.limit must be <= 500");
  await expectInvalidArguments("visual_inspection_bundle", { source: "target", padding: 601 }, "arguments.padding must be <= 600");
  await expectInvalidArguments("visual_inspection_bundle", { source: "observation", rows: 41 }, "arguments.rows must be <= 40");
  await expectInvalidArguments("visual_inspection_bundle", { source: "observation", max_results: 101 }, "arguments.max_results must be <= 100");
  await expectInvalidArguments("visual_scene_scan", { source: "highlight", margin: 601 }, "arguments.margin must be <= 600");
  await expectInvalidArguments("visual_scene_scan", { source: "target", padding: 601 }, "arguments.padding must be <= 600");
  await expectInvalidArguments("visual_scene_scan", { source: "crop", width: 0 }, "arguments.width must be >= 1");
  await expectInvalidArguments("visual_timeline_scan", { instruction: "watch animation", sample_count: 13 }, "arguments.sample_count must be <= 12");
  await expectInvalidArguments("visual_timeline_scan", { instruction: "watch animation", interval_ms: 99 }, "arguments.interval_ms must be >= 100");
  await expectInvalidArguments("target_visual_frame", { padding: 601 }, "arguments.padding must be <= 600");
  await expectInvalidArguments("coordinate_grid_frame", { observation_id: "obs-1", columns: 61 }, "arguments.columns must be <= 60");
  await expectInvalidArguments("coordinate_grid_frame", { observation_id: "obs-1", label_every: 21 }, "arguments.label_every must be <= 20");
  await expectInvalidArguments("tile_visual_observation", { observation_id: "obs-1", rows: 7 }, "arguments.rows must be <= 6");
  await expectInvalidArguments("read_visual_text", { observation_id: "obs-1", minimum_confidence: 1.1 }, "arguments.minimum_confidence must be <= 1");
  await expectInvalidArguments("read_visual_text", { observation_id: "obs-1", max_results: 301 }, "arguments.max_results must be <= 300");
  await expectInvalidArguments("search_visual_targets", { minimum_score: -0.1 }, "arguments.minimum_score must be >= 0");
  await expectInvalidArguments("search_visual_targets", { max_results: 101 }, "arguments.max_results must be <= 100");
  await expectInvalidArguments("probe_visual_observation", { observation_id: "obs-1", sample_radius_pixels: 41 }, "arguments.sample_radius_pixels must be <= 40");
  await expectInvalidArguments("probe_visual_observation", { observation_id: "obs-1", max_points: 201 }, "arguments.max_points must be <= 200");
  await expectInvalidArguments("probe_visual_observation", { observation_id: "obs-1", max_regions: 81 }, "arguments.max_regions must be <= 80");
  await expectInvalidArguments("list_visual_observations", { limit: 101 }, "arguments.limit must be <= 100");
  await expectInvalidArguments("wait_for_visual_change", { observation_id: "obs-1", timeout_ms: 60000 }, "arguments.timeout_ms must be <= 30000");
  await expectInvalidArguments("run_torture_test", { iterations: 501 }, "arguments.iterations must be <= 500");

  console.log(JSON.stringify({
    ok: true,
    server: init.result.serverInfo,
    tool_count: names.length,
    tools: names
  }, null, 2));
} finally {
  child.kill();
}
