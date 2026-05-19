#!/usr/bin/env node
import { access, chmod, mkdtemp, readFile, stat, writeFile } from "node:fs/promises";
import { constants } from "node:fs";
import { spawn } from "node:child_process";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import process from "node:process";

const configPath = process.env.CODEX_CONFIG
  ?? `${process.env.CODEX_HOME ?? `${process.env.HOME}/.codex`}/config.toml`;
const repoRoot = resolve(new URL("..", import.meta.url).pathname);
const expectedServerPath = resolve(repoRoot, "mcp/thisthat-mcp.mjs");
const expectedCwd = resolve(repoRoot, "mcp");
const codexHomeDir = process.env.CODEX_HOME ?? `${process.env.HOME}/.codex`;
const installedServerPath = resolve(codexHomeDir, "thisthat/mcp/thisthat-mcp.mjs");
const installedCwd = resolve(codexHomeDir, "thisthat/mcp");
const acceptedServerPaths = new Set([expectedServerPath, installedServerPath]);
const acceptedCwds = new Set([expectedCwd, installedCwd]);
const thisthatSectionNames = ["thisthat"];
const primaryThisThatSectionName = "thisthat";
const requiredTools = [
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

const requiredSchemaProperties = new Map([
  ["launch_companion", ["app_path", "bundle_id", "timeout_ms"]],
  ["bridge_diagnostics", ["limit", "include_visual_image"]],
  ["codex_readiness", ["app_path", "config_path"]],
  ["permission_preflight", ["permissions", "request_prompts", "open_settings"]],
  ["observe_desktop", ["force_visual", "include_image", "include_all_screens", "image_format"]],
  ["highlight_visual_frame", ["instruction", "include_image", "include_annotations", "image_format"]],
  ["visual_grounding_frame", ["instruction", "include_image", "include_all_screens", "image_format"]],
  ["annotated_visual_frame", ["instruction", "include_image", "image_format"]],
  ["window_visual_frame", ["instruction", "window_id", "app", "title", "include_image", "include_annotations", "image_format"]],
  ["visual_inspection_bundle", ["instruction", "source", "observation_id", "target_id", "label", "window_id", "app", "title", "margin", "padding", "x", "y", "width", "height", "query", "detail_level", "include_images", "include_all_screens", "image_format", "rows", "columns", "tile_rows", "tile_columns", "max_attached_tile_images", "max_results"]],
  ["visual_scene_scan", ["instruction", "source", "observation_id", "target_id", "label", "window_id", "app", "title", "margin", "padding", "x", "y", "width", "height", "query", "rows", "columns", "overlap_pixels", "include_primary_image", "include_tile_images", "include_contact_sheet", "image_format", "max_attached_tile_images", "include_tile_index", "max_results_per_tile"]],
  ["visual_timeline_scan", ["instruction", "sample_count", "interval_ms", "include_images", "max_attached_frames", "include_all_screens", "image_format"]],
  ["target_visual_frame", ["observation_id", "target_id", "label", "padding", "include_image", "include_annotations", "image_format"]],
  ["crop_visual_observation", ["observation_id", "x", "y", "width", "height", "include_image", "include_annotations", "image_format"]],
  ["tile_visual_observation", ["observation_id", "rows", "columns", "overlap_pixels", "include_image", "include_contact_sheet", "max_attached_tile_images", "image_format"]],
  ["read_visual_text", ["observation_id", "query", "minimum_confidence", "max_results"]],
  ["search_visual_targets", ["observation_id", "query", "source", "minimum_score", "max_results"]],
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

function verifySchemaProperties(toolByName) {
  for (const [toolName, properties] of requiredSchemaProperties.entries()) {
    const tool = toolByName.get(toolName);
    const schemaProperties = tool?.inputSchema?.properties ?? {};
    for (const property of properties) {
      if (!Object.hasOwn(schemaProperties, property)) {
        throw new Error(`Configured MCP tool ${toolName} is missing schema property ${property}`);
      }
    }
  }
}

function verifySchemaRequiredFields(toolByName) {
  for (const [toolName, requiredFields] of requiredSchemaRequiredFields.entries()) {
    const required = toolByName.get(toolName)?.inputSchema?.required ?? [];
    for (const requiredField of requiredFields) {
      if (!required.includes(requiredField)) {
        throw new Error(`Configured MCP tool ${toolName} is missing required schema field ${requiredField}`);
      }
    }
  }
}

function verifyToolShapeConstraints(tools, toolByName) {
  for (const tool of tools) {
    if (tool.inputSchema?.type !== "object") {
      throw new Error(`Configured MCP tool ${tool.name} schema must be an object`);
    }
    if (tool.inputSchema?.additionalProperties !== false) {
      throw new Error(`Configured MCP tool ${tool.name} must disallow unknown top-level arguments`);
    }
    if (!tool.description || tool.description.length < 20) {
      throw new Error(`Configured MCP tool ${tool.name} needs a useful description`);
    }
  }

  const highlightContextProperties = toolByName.get("get_highlight_context")?.inputSchema?.properties ?? {};
  if (Object.keys(highlightContextProperties).length !== 0) {
    throw new Error("Configured get_highlight_context must not accept arguments");
  }

  const visualSceneScan = toolByName.get("visual_scene_scan");
  if (visualSceneScan?.inputSchema?.properties?.max_attached_tile_images?.maximum !== 36) {
    throw new Error("Configured visual_scene_scan max_attached_tile_images must allow all 36 dense-sweep tiles");
  }
  if (visualSceneScan?.inputSchema?.properties?.margin?.maximum !== 600 || visualSceneScan?.inputSchema?.properties?.padding?.maximum !== 600 || visualSceneScan?.inputSchema?.properties?.width?.minimum !== 1 || visualSceneScan?.inputSchema?.properties?.height?.minimum !== 1) {
    throw new Error("Configured visual_scene_scan must bound highlight, target, and crop source controls");
  }
  if (visualSceneScan?.inputSchema?.required?.includes?.("instruction")) {
    throw new Error("Configured visual_scene_scan must allow cached-observation recovery calls without instruction");
  }

  const visualTimelineScan = toolByName.get("visual_timeline_scan");
  if (visualTimelineScan?.inputSchema?.properties?.sample_count?.maximum !== 12 || visualTimelineScan?.inputSchema?.properties?.interval_ms?.maximum !== 5000 || visualTimelineScan?.inputSchema?.properties?.max_attached_frames?.maximum !== 12) {
    throw new Error("Configured visual_timeline_scan must bound temporal sampling and image attachment controls");
  }
  const visualWorkflowStatus = toolByName.get("visual_workflow_status");
  if (!visualWorkflowStatus?.description?.includes("bounded timeline sampling")) {
    throw new Error("Configured visual_workflow_status must advertise bounded timeline sampling for dynamic visual tasks");
  }
  const workflowDomains = visualWorkflowStatus?.inputSchema?.properties?.domain?.enum ?? [];
  for (const domain of ["fusion_360", "cad", "game", "photo", "video", "canvas"]) {
    if (!workflowDomains.includes(domain)) {
      throw new Error(`Configured visual_workflow_status domain enum is missing ${domain}`);
    }
  }

  const visualInspectionBundle = toolByName.get("visual_inspection_bundle");
  if (visualInspectionBundle?.inputSchema?.required?.includes?.("instruction")) {
    throw new Error("Configured visual_inspection_bundle must allow cached-observation recovery calls without instruction");
  }
  if (visualInspectionBundle?.inputSchema?.properties?.padding?.maximum !== 600 || visualInspectionBundle?.inputSchema?.properties?.rows?.maximum !== 40 || visualInspectionBundle?.inputSchema?.properties?.columns?.maximum !== 60 || visualInspectionBundle?.inputSchema?.properties?.max_results?.maximum !== 100) {
    throw new Error("Configured visual_inspection_bundle must bound crop, grid, and enrichment payload controls");
  }

  const tileVisualObservation = toolByName.get("tile_visual_observation");
  if (tileVisualObservation?.inputSchema?.properties?.rows?.maximum !== 6 || tileVisualObservation?.inputSchema?.properties?.columns?.maximum !== 6) {
    throw new Error("Configured tile_visual_observation must expose 6x6 dense tiling");
  }

  const targetVisualFrame = toolByName.get("target_visual_frame");
  if (targetVisualFrame?.inputSchema?.properties?.padding?.maximum !== 600) {
    throw new Error("Configured target_visual_frame must bound target crop padding");
  }

  const coordinateGridFrame = toolByName.get("coordinate_grid_frame");
  if (coordinateGridFrame?.inputSchema?.properties?.rows?.maximum !== 40 || coordinateGridFrame?.inputSchema?.properties?.columns?.maximum !== 60 || coordinateGridFrame?.inputSchema?.properties?.label_every?.maximum !== 20) {
    throw new Error("Configured coordinate_grid_frame must bound grid density controls");
  }

  const waitForVisualChange = toolByName.get("wait_for_visual_change");
  if (waitForVisualChange?.inputSchema?.properties?.timeout_ms?.maximum !== 30000 || waitForVisualChange?.inputSchema?.properties?.interval_ms?.maximum !== 2000) {
    throw new Error("Configured wait_for_visual_change must bound visual wait timing controls");
  }

  const bridgeDiagnostics = toolByName.get("bridge_diagnostics");
  if (bridgeDiagnostics?.inputSchema?.properties?.limit?.maximum !== 500) {
    throw new Error("Configured bridge_diagnostics must bound diagnostic log payload size");
  }

  const readVisualText = toolByName.get("read_visual_text");
  if (readVisualText?.inputSchema?.properties?.minimum_confidence?.minimum !== 0 || readVisualText?.inputSchema?.properties?.minimum_confidence?.maximum !== 1 || readVisualText?.inputSchema?.properties?.max_results?.maximum !== 300) {
    throw new Error("Configured read_visual_text must bound OCR confidence and result payload controls");
  }

  const searchVisualTargets = toolByName.get("search_visual_targets");
  if (searchVisualTargets?.inputSchema?.properties?.minimum_score?.minimum !== 0 || searchVisualTargets?.inputSchema?.properties?.minimum_score?.maximum !== 1 || searchVisualTargets?.inputSchema?.properties?.max_results?.maximum !== 100) {
    throw new Error("Configured search_visual_targets must bound target score and result payload controls");
  }

  const probeVisualObservation = toolByName.get("probe_visual_observation");
  if (probeVisualObservation?.inputSchema?.properties?.sample_radius_pixels?.maximum !== 40 || probeVisualObservation?.inputSchema?.properties?.max_points?.maximum !== 200 || probeVisualObservation?.inputSchema?.properties?.max_regions?.maximum !== 80) {
    throw new Error("Configured probe_visual_observation must bound pixel probe payload controls");
  }

  const listVisualObservations = toolByName.get("list_visual_observations");
  if (listVisualObservations?.inputSchema?.properties?.limit?.maximum !== 100) {
    throw new Error("Configured list_visual_observations must bound cached observation inventory size");
  }

  const runTortureTest = toolByName.get("run_torture_test");
  if (runTortureTest?.inputSchema?.properties?.iterations?.maximum !== 500 || runTortureTest?.inputSchema?.properties?.visual_every?.minimum !== 1) {
    throw new Error("Configured run_torture_test must bound stress-test load controls");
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
    const enumValues = toolByName.get(toolName)?.inputSchema?.properties?.[propertyName]?.enum ?? [];
    if (enumValues.length !== 2 || !enumValues.includes("jpeg") || !enumValues.includes("png")) {
      throw new Error(`Configured ${toolName}.${propertyName} must restrict image encoding to jpeg/png`);
    }
  }

  const permissionEnums = toolByName.get("permission_preflight")?.inputSchema?.properties?.permissions?.items?.enum ?? [];
  for (const permission of ["accessibility", "screen_recording", "screen_content"]) {
    if (!permissionEnums.includes(permission)) {
      throw new Error(`Configured permission_preflight permissions enum is missing ${permission}`);
    }
  }

}

function parseTomlArray(raw) {
  const match = raw.match(/^\[(.*)\]$/s);
  if (!match) return null;
  const values = [];
  const pattern = /"((?:\\.|[^"\\])*)"/g;
  let item;
  while ((item = pattern.exec(match[1])) !== null) {
    values.push(item[1].replace(/\\"/g, "\"").replace(/\\\\/g, "\\"));
  }
  return values;
}

function parseQuotedValue(raw) {
  const match = raw.match(/^"((?:\\.|[^"\\])*)"$/s);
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

function extractThisThatSection(configText) {
  const lines = configText.split(/\r?\n/);
  let inSection = false;
  const values = {};

  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;

    if (/^\[.*\]$/.test(trimmed)) {
      inSection = thisthatSectionNames.some((name) => trimmed === `[mcp_servers.${name}]`);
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
      values[key] = parseQuotedValue(value);
    }
  }

  return Object.keys(values).length > 0 ? values : null;
}

function countThisThatSections(configText) {
  return configText
    .split(/\r?\n/)
    .filter((line) => thisthatSectionNames.some((name) => line.trim() === `[mcp_servers.${name}]`))
    .length;
}

function writeMessage(child, id, method, params = {}) {
  const body = JSON.stringify({ jsonrpc: "2.0", id, method, params });
  child.stdin.write(`Content-Length: ${Buffer.byteLength(body, "utf8")}\r\n\r\n${body}`);
}

function waitForMessage(child, id, timeoutMs = 3000) {
  let buffer = Buffer.alloc(0);
  return new Promise((resolvePromise, reject) => {
    const timeout = setTimeout(() => {
      cleanup();
      reject(new Error(`Timed out waiting for MCP response ${id}`));
    }, timeoutMs);

    function cleanup() {
      clearTimeout(timeout);
      child.stdout.off("data", onData);
      child.off("exit", onExit);
    }

    function onExit(code) {
      cleanup();
      reject(new Error(`MCP process exited before response ${id} with code ${code}`));
    }

    function onData(chunk) {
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
          if (message.id === id) {
            cleanup();
            resolvePromise(message);
            return;
          }
          continue;
        }
        const header = buffer.subarray(0, headerEnd).toString("utf8");
        const length = Number(
          header
            .split(/\r?\n/)
            .find((line) => line.toLowerCase().startsWith("content-length:"))
            ?.split(":")
            .slice(1)
            .join(":")
            .trim()
        );
        const bodyStart = headerEnd + 4;
        const bodyEnd = bodyStart + length;
        if (buffer.length < bodyEnd) return;
        const message = JSON.parse(buffer.subarray(bodyStart, bodyEnd).toString("utf8"));
        buffer = buffer.subarray(bodyEnd);
        if (message.id === id) {
          cleanup();
          resolvePromise(message);
          return;
        }
      }
    }

    child.stdout.on("data", onData);
    child.on("exit", onExit);
  });
}

async function verifyConfiguredServer(section, envAssignmentMap) {
  const tempDir = await mkdtemp(join(tmpdir(), "thisthat-install-"));
  const fakeOpenPath = join(tempDir, "fake-open.sh");
  const fakeOpenLog = join(tempDir, "fake-open-args.txt");
  await writeFile(fakeOpenPath, "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$THISTHAT_FAKE_OPEN_LOG\"\nexit 0\n");
  await chmod(fakeOpenPath, 0o755);

  const child = spawn(section.command, section.args, {
    cwd: section.cwd,
    env: {
      ...process.env,
      ...(section.env ?? {}),
      THISTHAT_OPEN_BIN: fakeOpenPath,
      THISTHAT_FAKE_OPEN_LOG: fakeOpenLog,
      THISTHAT_START_TIMEOUT_MS: "100",
      THISTHAT_BRIDGE_PORT: "9"
    },
    stdio: ["pipe", "pipe", "pipe"]
  });

  let stderr = "";
  child.stderr.on("data", (chunk) => {
    stderr += chunk.toString("utf8");
  });

  try {
    writeMessage(child, 1, "initialize", {
      protocolVersion: "2025-06-18",
      capabilities: {},
      clientInfo: { name: "verify-codex-install", version: "0.1.0" }
    });
    const init = await waitForMessage(child, 1);
    if (init.result?.serverInfo?.name !== "thisthat-mcp") {
      throw new Error("Configured MCP did not initialize as thisthat-mcp");
    }

    writeMessage(child, 2, "tools/list");
    const tools = await waitForMessage(child, 2);
    const listedTools = tools.result?.tools ?? [];
    const toolNames = listedTools.map((tool) => tool.name);
    const toolByName = new Map(listedTools.map((tool) => [tool.name, tool]));
    for (const required of requiredTools) {
      if (!toolNames.includes(required)) {
        throw new Error(`Configured MCP is missing required tool ${required}`);
      }
    }
    verifySchemaProperties(toolByName);
    verifyToolShapeConstraints(listedTools, toolByName);
    verifySchemaRequiredFields(toolByName);

    writeMessage(child, 3, "tools/call", {
      name: "launch_companion",
      arguments: { timeout_ms: 100 }
    });
    const launch = await waitForMessage(child, 3, 2000);
    if (!launch.result?.content?.some?.((item) => item.type === "text")) {
      throw new Error("Configured launch_companion did not return a structured MCP tool result");
    }
    const launchArgs = (await readFile(fakeOpenLog, "utf8")).trim().split(/\r?\n/).filter(Boolean);
    const configuredAppPath = envAssignmentMap.get("THISTHAT_APP_PATH");
    const configuredBundleId = envAssignmentMap.get("THISTHAT_BUNDLE_ID") ?? "com.milindsoni.thisthat";
    const expectedLaunchArgs = configuredAppPath ? [configuredAppPath] : ["-b", configuredBundleId];
    if (JSON.stringify(launchArgs) !== JSON.stringify(expectedLaunchArgs)) {
      throw new Error(`Configured launch_companion used open args ${JSON.stringify(launchArgs)}, expected ${JSON.stringify(expectedLaunchArgs)}`);
    }

    writeMessage(child, 4, "tools/call", {
      name: "codex_readiness",
      arguments: { config_path: configPath }
    });
    const readiness = await waitForMessage(child, 4, 2000);
    const readinessText = readiness.result?.content?.find?.((item) => item.type === "text")?.text;
    const readinessPayload = readinessText ? JSON.parse(readinessText) : null;
    if (readinessPayload?.codex_config?.has_thisthat_server_entry !== true) {
      throw new Error("Configured codex_readiness did not recognize the installed thisthat entry");
    }
    if (readinessPayload.codex_config.section_valid !== true) {
      throw new Error(`Configured codex_readiness reported a stale thisthat entry: ${JSON.stringify(readinessPayload.codex_config.issues ?? [])}`);
    }
    if (!acceptedServerPaths.has(readinessPayload.codex_config.resolved_server_path)) {
      throw new Error(`Configured codex_readiness resolved server path ${JSON.stringify(readinessPayload.codex_config.resolved_server_path)}, expected one of ${JSON.stringify([...acceptedServerPaths])}`);
    }
    if (!acceptedCwds.has(readinessPayload.codex_config.resolved_cwd)) {
      throw new Error(`Configured codex_readiness resolved cwd ${JSON.stringify(readinessPayload.codex_config.resolved_cwd)}, expected one of ${JSON.stringify([...acceptedCwds])}`);
    }
    if (readinessPayload.issues?.some?.((issue) => issue.check === "codex_config_stale")) {
      throw new Error("Configured codex_readiness surfaced codex_config_stale for the installed MCP entry");
    }

    return {
      ok: true,
      server: init.result.serverInfo,
      tool_count: toolNames.length,
      required_tools: requiredTools,
      required_tools_present: true,
      required_schema_properties: Object.fromEntries(requiredSchemaProperties),
      required_schema_properties_present: true,
      required_schema_required_fields: Object.fromEntries(requiredSchemaRequiredFields),
      required_schema_required_fields_present: true,
      schema_shape_constraints_present: true,
      launch_handoff: {
        open_bin: fakeOpenPath,
        open_args: launchArgs,
        method: configuredAppPath ? "app_path" : "bundle_id"
      },
      readiness: {
        config_detected: readinessPayload.codex_config.has_thisthat_server_entry,
        section_valid: readinessPayload.codex_config.section_valid,
        resolved_server_path: readinessPayload.codex_config.resolved_server_path,
        resolved_cwd: readinessPayload.codex_config.resolved_cwd,
        ready_for_live_validation: readinessPayload.ready_for_live_validation
      }
    };
  } finally {
    child.kill();
    if (stderr.trim()) {
      process.stderr.write(stderr);
    }
  }
}

async function main() {
  const configText = await readFile(configPath, "utf8");
  const sectionCount = countThisThatSections(configText);
  if (sectionCount > 1) {
    throw new Error(`Duplicate ThisThat MCP entries found in ${configPath}; run scripts/install-thisthat-mcp.sh --force to rewrite a single [mcp_servers.${primaryThisThatSectionName}] entry`);
  }
  const section = extractThisThatSection(configText);
  if (!section) {
    throw new Error(`No [mcp_servers.${primaryThisThatSectionName}] entry found in ${configPath}`);
  }

  const command = section.command;
  const args = section.args;
  const cwd = section.cwd ? resolve(section.cwd) : null;
  if (command !== "/usr/bin/env" && !command?.endsWith?.("/node")) {
    throw new Error(`Expected command to be an absolute node binary, found ${JSON.stringify(command)}`);
  }
  if (!Array.isArray(args)) {
    throw new Error(`Expected args array, found ${JSON.stringify(args)}`);
  }
  const envAssignments = [];
  const envAssignmentMap = new Map(Object.entries(section.env ?? {}));
  let commandIndex = 0;
  while (/^[A-Za-z_][A-Za-z0-9_]*=/.test(args[commandIndex] ?? "")) {
    const assignment = args[commandIndex];
    envAssignments.push(assignment);
    const equalsIndex = assignment.indexOf("=");
    envAssignmentMap.set(assignment.slice(0, equalsIndex), assignment.slice(equalsIndex + 1));
    commandIndex += 1;
  }
  const nodeArg = args[commandIndex];
  const serverArg = command === "/usr/bin/env" ? args[commandIndex + 1] : args[commandIndex];
  if (command === "/usr/bin/env" && nodeArg !== "node") {
    throw new Error(`Expected /usr/bin/env args to include node before "${expectedServerPath}", found ${JSON.stringify(args)}`);
  }
  if (!acceptedServerPaths.has(resolve(serverArg ?? ""))) {
    throw new Error(`Expected args to include one of ${JSON.stringify([...acceptedServerPaths])}, found ${JSON.stringify(args)}`);
  }
  for (const assignment of envAssignments) {
    const key = assignment.split("=")[0];
    if (!["THISTHAT_APP_PATH", "THISTHAT_BUNDLE_ID"].includes(key)) {
      throw new Error(`Unexpected MCP env assignment ${JSON.stringify(assignment)}`);
    }
  }
  if (envAssignmentMap.has("THISTHAT_APP_PATH")) {
    const appPath = envAssignmentMap.get("THISTHAT_APP_PATH");
    if (!appPath.startsWith("/")) {
      throw new Error(`THISTHAT_APP_PATH must be absolute, found ${JSON.stringify(appPath)}`);
    }
    if (!appPath.endsWith(".app")) {
      throw new Error(`THISTHAT_APP_PATH must point to a .app bundle, found ${JSON.stringify(appPath)}`);
    }
    const appStats = await stat(appPath).catch(() => null);
    if (!appStats?.isDirectory()) {
      throw new Error(`THISTHAT_APP_PATH does not exist or is not a directory: ${appPath}`);
    }
    const [infoStats, macOSStats] = await Promise.all([
      stat(join(appPath, "Contents/Info.plist")).catch(() => null),
      stat(join(appPath, "Contents/MacOS")).catch(() => null)
    ]);
    if (!infoStats?.isFile() || !macOSStats?.isDirectory()) {
      throw new Error(`THISTHAT_APP_PATH is not a valid macOS .app bundle with Contents/Info.plist and Contents/MacOS: ${appPath}`);
    }
  }
  if (!acceptedCwds.has(cwd)) {
    throw new Error(`Expected cwd one of ${JSON.stringify([...acceptedCwds])}, found ${JSON.stringify(section.cwd)}`);
  }

  await access(serverArg, constants.R_OK);
  await access(dirname(serverArg), constants.R_OK);
  const serverVerification = await verifyConfiguredServer({ command, args, cwd, env: section.env }, envAssignmentMap);

  console.log(JSON.stringify({
    ok: true,
    config_path: configPath,
    command,
    args,
    env_assignments: envAssignments,
    cwd,
    server: serverVerification.server,
    tool_count: serverVerification.tool_count,
    required_tools: serverVerification.required_tools,
    required_schema_properties: serverVerification.required_schema_properties,
    required_schema_required_fields: serverVerification.required_schema_required_fields,
    schema_shape_constraints_present: serverVerification.schema_shape_constraints_present,
    launch_handoff: serverVerification.launch_handoff,
    readiness: serverVerification.readiness
  }, null, 2));
}

main().catch((error) => {
  console.error(`verify-codex-install failed: ${error.message}`);
  process.exit(1);
});
