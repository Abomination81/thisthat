#!/usr/bin/env node
import { readFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, "..");
const mcpPath = resolve(root, "mcp/thisthat-mcp.mjs");
const bridgePath = resolve(root, "ThisThat/LocalCodexBridgeServer.swift");

const [mcpSource, bridgeSource] = await Promise.all([
  readFile(mcpPath, "utf8"),
  readFile(bridgePath, "utf8")
]);

function uniqueSorted(values) {
  return [...new Set(values)].sort();
}

function findMatchingParen(source, openParenIndex) {
  let depth = 0;
  let quote = null;
  let escaped = false;
  for (let index = openParenIndex; index < source.length; index += 1) {
    const char = source[index];
    if (quote) {
      if (escaped) {
        escaped = false;
      } else if (char === "\\") {
        escaped = true;
      } else if (char === quote) {
        quote = null;
      }
      continue;
    }
    if (char === "\"" || char === "'" || char === "`") {
      quote = char;
      continue;
    }
    if (char === "(") depth += 1;
    if (char === ")") {
      depth -= 1;
      if (depth === 0) return index;
    }
  }
  return -1;
}

function mcpBridgeCalls(source) {
  const calls = [];
  for (const match of source.matchAll(/callBridge\(\s*["']([^"']+)["']/g)) {
    const openParen = source.indexOf("(", match.index);
    const closeParen = findMatchingParen(source, openParen);
    const callSource = closeParen === -1
      ? source.slice(match.index, match.index + 500)
      : source.slice(match.index, closeParen + 1);
    const method = callSource.match(/\bmethod\s*:\s*["']([A-Z]+)["']/)?.[1] ?? "GET";
    calls.push({ method, path: match[1], key: `${method} ${match[1]}` });
  }
  return calls;
}

const mcpRouteCalls = mcpBridgeCalls(mcpSource);
const mcpRoutes = uniqueSorted(mcpRouteCalls.map((route) => route.path));
const mcpMethodRoutes = uniqueSorted(mcpRouteCalls.map((route) => route.key));

const swiftRouteCases = [...bridgeSource.matchAll(/case\s+([^\n:]+):/g)]
  .flatMap((match) => [...match[1].matchAll(/\("([A-Z]+)",\s*"([^"]+)"\)/g)]
    .map((routeMatch) => ({
      method: routeMatch[1],
      path: routeMatch[2]
    })));
const swiftRoutes = uniqueSorted(swiftRouteCases.map((route) => route.path));
const swiftMethodRoutes = uniqueSorted(swiftRouteCases.map((route) => `${route.method} ${route.path}`));

const expectedMcpRoutes = [
  "/cleanup",
  "/crop",
  "/diagnostics",
  "/health",
  "/highlight",
  "/highlight-frame",
  "/observe",
  "/observations",
  "/permissions",
  "/pointer",
  "/target-frame",
  "/tiles",
  "/torture-test",
  "/visual-diff",
  "/visual-grid",
  "/visual-probe",
  "/visual-similarity",
  "/visual-targets/search",
  "/visual-test-harness",
  "/visual-text",
  "/visual-workflow",
  "/wait-visual-change",
  "/window-frame",
  "/windows"
];

const expectedMcpMethodRoutes = [
  "GET /health",
  "GET /highlight",
  "GET /windows",
  "POST /cleanup",
  "POST /crop",
  "POST /diagnostics",
  "POST /highlight-frame",
  "POST /observe",
  "POST /observations",
  "POST /permissions",
  "POST /pointer",
  "POST /target-frame",
  "POST /tiles",
  "POST /torture-test",
  "POST /visual-diff",
  "POST /visual-grid",
  "POST /visual-probe",
  "POST /visual-similarity",
  "POST /visual-targets/search",
  "POST /visual-test-harness",
  "POST /visual-text",
  "POST /visual-workflow",
  "POST /wait-visual-change",
  "POST /window-frame"
];

const requiredCompositeRoutes = [
  "/observe",
  "/observations",
  "/crop",
  "/pointer",
  "/highlight-frame",
  "/target-frame",
  "/window-frame",
  "/visual-workflow",
  "/visual-text",
  "/visual-targets/search",
  "/visual-grid",
  "/tiles"
];

const missingFromSwift = mcpRoutes.filter((route) => !swiftRoutes.includes(route));
const missingFromMcp = swiftRoutes.filter((route) => !mcpRoutes.includes(route));
const unexpectedMcpRoutes = mcpRoutes.filter((route) => !expectedMcpRoutes.includes(route));
const missingExpectedMcpRoutes = expectedMcpRoutes.filter((route) => !mcpRoutes.includes(route));
const unsupportedMcpMethodRoutes = mcpMethodRoutes.filter((route) => !swiftMethodRoutes.includes(route));
const unexpectedMcpMethodRoutes = mcpMethodRoutes.filter((route) => !expectedMcpMethodRoutes.includes(route));
const missingExpectedMcpMethodRoutes = expectedMcpMethodRoutes.filter((route) => !mcpMethodRoutes.includes(route));
const missingCompositeRoutes = requiredCompositeRoutes.filter((route) => !mcpRoutes.includes(route));

if (missingFromSwift.length > 0
  || missingFromMcp.length > 0
  || unexpectedMcpRoutes.length > 0
  || missingExpectedMcpRoutes.length > 0
  || unsupportedMcpMethodRoutes.length > 0
  || unexpectedMcpMethodRoutes.length > 0
  || missingExpectedMcpMethodRoutes.length > 0
  || missingCompositeRoutes.length > 0) {
  throw new Error(JSON.stringify({
    ok: false,
    error: "Bridge route contract mismatch",
    missing_from_swift_bridge: missingFromSwift,
    missing_from_mcp_client: missingFromMcp,
    unexpected_mcp_routes: unexpectedMcpRoutes,
    missing_expected_mcp_routes: missingExpectedMcpRoutes,
    unsupported_mcp_method_routes: unsupportedMcpMethodRoutes,
    unexpected_mcp_method_routes: unexpectedMcpMethodRoutes,
    missing_expected_mcp_method_routes: missingExpectedMcpMethodRoutes,
    missing_visual_inspection_bundle_routes: missingCompositeRoutes
  }, null, 2));
}

const compositeBody = mcpSource.slice(
  mcpSource.indexOf("async function bridgeVisualFrameForBundle"),
  mcpSource.indexOf("async function handleToolCall")
);
for (const route of requiredCompositeRoutes) {
  if (!compositeBody.includes(`callBridge("${route}"`)) {
    throw new Error(`visual_inspection_bundle composite path does not call ${route}`);
  }
}

console.log(JSON.stringify({
  ok: true,
  mcp_route_count: mcpRoutes.length,
  swift_route_count: swiftRoutes.length,
  mcp_method_route_count: mcpMethodRoutes.length,
  swift_method_route_count: swiftMethodRoutes.length,
  routes: mcpRoutes,
  method_routes: mcpMethodRoutes,
  visual_inspection_bundle_routes: requiredCompositeRoutes
}, null, 2));
