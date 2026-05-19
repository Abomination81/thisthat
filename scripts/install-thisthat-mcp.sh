#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MCP_BIN="$ROOT_DIR/mcp/thisthat-mcp.mjs"
MCP_PROBE_BIN="$ROOT_DIR/mcp/thisthat-probe-mcp.mjs"
THISTHAT_SKILL_DIR="$ROOT_DIR/skills/thisthat"
CODEX_HOME_DIR="${CODEX_HOME:-$HOME/.codex}"
AGENTS_HOME_DIR="${AGENTS_HOME:-$(dirname "$CODEX_HOME_DIR")/.agents}"
CONFIG_FILE="${CODEX_CONFIG:-${CODEX_HOME:-$HOME/.codex}/config.toml}"
CODEX_BUNDLED_NODE="/Applications/Codex.app/Contents/Resources/node"
INSTALLED_MCP_DIR="$CODEX_HOME_DIR/thisthat/mcp"
INSTALLED_MCP_BIN="$INSTALLED_MCP_DIR/thisthat-mcp.mjs"
INSTALLED_MCP_PROBE_BIN="$INSTALLED_MCP_DIR/thisthat-probe-mcp.mjs"
FORCE=0
APP_PATH="${THISTHAT_APP_PATH:-}"
BUNDLE_ID="${THISTHAT_BUNDLE_ID:-}"
ALLOW_MISSING_APP_PATH=0
VERIFY_INSTALL=1

usage() {
  echo "usage: $0 [--force] [--app-path /absolute/path/ThisThat.app] [--allow-missing-app-path] [--bundle-id com.example.ThisThat] [--skip-verify]"
  echo "Installs the thisthat MCP server in \${CODEX_CONFIG:-\${CODEX_HOME:-\$HOME/.codex}/config.toml}"
  echo "By default the installer verifies the written config without launching the real companion."
}

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --force)
      FORCE=1
      shift
      ;;
    --app-path)
      if [[ -z "${2:-}" ]]; then
        echo "--app-path requires an absolute .app path" >&2
        exit 2
      fi
      APP_PATH="$2"
      shift 2
      ;;
    --allow-missing-app-path)
      ALLOW_MISSING_APP_PATH=1
      shift
      ;;
    --skip-verify)
      VERIFY_INSTALL=0
      shift
      ;;
    --bundle-id)
      if [[ -z "${2:-}" ]]; then
        echo "--bundle-id requires a bundle identifier" >&2
        exit 2
      fi
      BUNDLE_ID="$2"
      shift 2
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -n "$APP_PATH" && "$APP_PATH" != /* ]]; then
  echo "--app-path must be absolute: $APP_PATH" >&2
  exit 2
fi
if [[ -n "$APP_PATH" && "$APP_PATH" != *.app ]]; then
  echo "--app-path must point to a .app bundle: $APP_PATH" >&2
  exit 2
fi
if [[ -n "$APP_PATH" && ! -d "$APP_PATH" && "$ALLOW_MISSING_APP_PATH" -ne 1 ]]; then
  echo "--app-path does not exist: $APP_PATH" >&2
  echo "Build the app first or pass --allow-missing-app-path for a prebuild Codex config." >&2
  exit 2
fi
if [[ -n "$APP_PATH" && -d "$APP_PATH" ]]; then
  if [[ ! -f "$APP_PATH/Contents/Info.plist" || ! -d "$APP_PATH/Contents/MacOS" ]]; then
    echo "--app-path must point to a macOS .app bundle containing Contents/Info.plist and Contents/MacOS: $APP_PATH" >&2
    exit 2
  fi
fi

toml_string() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  printf '"%s"' "$value"
}

if [[ -n "${CODEX_NODE_BIN:-}" ]]; then
  NODE_BIN="$CODEX_NODE_BIN"
elif [[ -n "${CODEX_HOME:-}" || -n "${CODEX_CONFIG:-}" ]] && command -v node >/dev/null 2>&1; then
  NODE_BIN="$(command -v node)"
elif [[ -x "$CODEX_BUNDLED_NODE" ]]; then
  NODE_BIN="$CODEX_BUNDLED_NODE"
elif command -v node >/dev/null 2>&1; then
  NODE_BIN="$(command -v node)"
else
  echo "node is required for the thisthat MCP server" >&2
  exit 1
fi
if [[ ! -x "$NODE_BIN" ]]; then
  echo "Configured node executable is not runnable: $NODE_BIN" >&2
  exit 1
fi
NODE_MAJOR="$("$NODE_BIN" -e 'const major = Number(process.versions.node.split(".")[0]); if (!Number.isFinite(major)) process.exit(2); process.stdout.write(String(major));' 2>/dev/null || true)"
NODE_VERSION="$("$NODE_BIN" -v 2>/dev/null || true)"
if [[ -z "$NODE_MAJOR" || "$NODE_MAJOR" -lt 20 ]]; then
  echo "Node 20+ is required for the thisthat MCP server; found ${NODE_VERSION:-unknown}" >&2
  echo "Install Node 20+ and make sure Codex resolves that node on PATH before installing this MCP." >&2
  exit 1
fi

if [[ ! -f "$MCP_BIN" ]]; then
  echo "MCP server not found: $MCP_BIN" >&2
  exit 1
fi
if [[ ! -f "$MCP_PROBE_BIN" ]]; then
  echo "MCP probe server not found: $MCP_PROBE_BIN" >&2
  exit 1
fi

if [[ ! -f "$THISTHAT_SKILL_DIR/SKILL.md" ]]; then
  echo "ThisThat skill not found: $THISTHAT_SKILL_DIR/SKILL.md" >&2
  exit 1
fi

mkdir -p "$(dirname "$CONFIG_FILE")"
chmod +x "$MCP_BIN"

install_stable_mcp_binary() {
  mkdir -p "$INSTALLED_MCP_DIR"
  cp "$MCP_BIN" "$INSTALLED_MCP_BIN"
  cp "$MCP_PROBE_BIN" "$INSTALLED_MCP_PROBE_BIN"
  chmod +x "$INSTALLED_MCP_BIN"
  chmod +x "$INSTALLED_MCP_PROBE_BIN"
  echo "Installed stable no-spaces MCP server in $INSTALLED_MCP_BIN"
  echo "Installed stable no-spaces MCP probe server in $INSTALLED_MCP_PROBE_BIN"
}

install_thisthat_skill() {
  mkdir -p "$CODEX_HOME_DIR/skills/thisthat"
  cp "$THISTHAT_SKILL_DIR/SKILL.md" "$CODEX_HOME_DIR/skills/thisthat/SKILL.md"
  echo "Installed ThisThat skill in $CODEX_HOME_DIR/skills/thisthat"

  local plugin_skill_paths=(
    "$CODEX_HOME_DIR/plugins/thisthat/skills/thisthat/SKILL.md"
    "$CODEX_HOME_DIR/local-marketplaces/thisthat/plugins/thisthat/skills/thisthat/SKILL.md"
    "$CODEX_HOME_DIR/plugins/cache/thisthat/thisthat/dc902811/skills/thisthat/SKILL.md"
  )
  for plugin_skill_path in "${plugin_skill_paths[@]}"; do
    if [[ -f "$plugin_skill_path" ]]; then
      cp "$THISTHAT_SKILL_DIR/SKILL.md" "$plugin_skill_path"
      echo "Refreshed ThisThat plugin skill in $plugin_skill_path"
    fi
  done
}

refresh_plugin_mcp_json() {
  local app_path="$1"
  local env_json
  env_json=$(plugin_env_json "$app_path")
  local plugin_mcp_paths=(
    "$CODEX_HOME_DIR/plugins/thisthat/.mcp.json"
    "$CODEX_HOME_DIR/local-marketplaces/thisthat/plugins/thisthat/.mcp.json"
    "$CODEX_HOME_DIR/plugins/cache/thisthat/thisthat/dc902811/.mcp.json"
  )

  for plugin_mcp_path in "${plugin_mcp_paths[@]}"; do
    if [[ "$plugin_mcp_path" == "$CODEX_HOME_DIR/plugins/thisthat/.mcp.json" ]]; then
      mkdir -p "$(dirname "$plugin_mcp_path")"
    fi
    if [[ -d "$(dirname "$plugin_mcp_path")" ]]; then
      cat > "$plugin_mcp_path" <<EOF
{
  "mcpServers": {
    "thisthat": {
      "command": "$NODE_BIN",
      "args": ["$INSTALLED_MCP_BIN"],
      "cwd": "$INSTALLED_MCP_DIR",
      "startup_timeout_sec": 30,
      "tool_timeout_sec": 120,
      "enabled_tools": [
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
      ],
      "env": $env_json
    },
    "thisthat_probe": {
      "command": "$NODE_BIN",
      "args": ["$INSTALLED_MCP_PROBE_BIN"],
      "cwd": "$INSTALLED_MCP_DIR",
      "startup_timeout_sec": 30,
      "tool_timeout_sec": 120,
      "env": $env_json
    }
  }
}
EOF
      echo "Refreshed ThisThat plugin MCP definition in $plugin_mcp_path"
    fi
  done
}

install_personal_plugin() {
  local plugin_dir="$CODEX_HOME_DIR/plugins/thisthat"
  local plugin_json_dir="$plugin_dir/.codex-plugin"
  local marketplace_dir="$AGENTS_HOME_DIR/plugins"
  local marketplace_file="$marketplace_dir/marketplace.json"

  mkdir -p "$plugin_json_dir" "$plugin_dir/skills/thisthat" "$marketplace_dir"
  cp "$THISTHAT_SKILL_DIR/SKILL.md" "$plugin_dir/skills/thisthat/SKILL.md"

  cat > "$plugin_json_dir/plugin.json" <<'EOF'
{
  "name": "thisthat",
  "version": "0.1.0",
  "description": "Local macOS visual context bridge for Codex, backed by the signed ThisThat companion app.",
  "author": {
    "name": "David Sapper"
  },
  "homepage": "https://github.com/dsapper78/thisthat",
  "repository": "https://github.com/dsapper78/thisthat",
  "license": "MIT",
  "keywords": [
    "macos",
    "mcp",
    "computer-use",
    "accessibility",
    "screen-capture",
    "codex",
    "thisthat"
  ],
  "mcpServers": "./.mcp.json",
  "skills": "./skills/",
  "interface": {
    "displayName": "ThisThat",
    "shortDescription": "Let Codex understand Control+Shift highlights and visual desktop context",
    "longDescription": "ThisThat exposes a local MCP server that launches the signed ThisThat menu-bar companion, reads highlight and visual context, runs readiness checks and torture tests, and hands precise visual context to Codex. Browser actions should route through Chrome; native actions should route through Computer Use.",
    "developerName": "David Sapper",
    "category": "Coding",
    "capabilities": [
      "Interactive",
      "Read",
      "Write"
    ],
    "websiteURL": "https://github.com/dsapper78/thisthat",
    "privacyPolicyURL": "https://openai.com/policies/privacy-policy/",
    "termsOfServiceURL": "https://openai.com/policies/terms-of-use/",
    "defaultPrompt": "Use ThisThat to inspect Control+Shift highlights and visual Mac context before routing actions through Chrome or Computer Use.",
    "brandColor": "#2563EB",
    "screenshots": []
  }
}
EOF

  MARKETPLACE_FILE="$marketplace_file" "$NODE_BIN" <<'NODE'
const { readFileSync, writeFileSync, existsSync, mkdirSync, copyFileSync } = require("node:fs");
const { dirname } = require("node:path");
const file = process.env.MARKETPLACE_FILE;
mkdirSync(dirname(file), { recursive: true });
const entry = {
  name: "thisthat",
  source: {
    source: "local",
    path: "./.codex/plugins/thisthat"
  },
  policy: {
    installation: "AVAILABLE",
    authentication: "ON_INSTALL"
  },
  category: "Coding"
};
let doc = {
  name: "personal-local",
  interface: { displayName: "Personal Local Plugins" },
  plugins: []
};
if (existsSync(file)) {
  try {
    doc = JSON.parse(readFileSync(file, "utf8"));
  } catch (error) {
    copyFileSync(file, `${file}.bak.${Date.now()}`);
  }
}
doc.name ||= "personal-local";
doc.interface ||= {};
doc.interface.displayName ||= "Personal Local Plugins";
doc.plugins = Array.isArray(doc.plugins) ? doc.plugins : [];
const existing = doc.plugins.findIndex((plugin) => plugin?.name === "thisthat");
if (existing >= 0) {
  doc.plugins[existing] = { ...doc.plugins[existing], ...entry };
} else {
  doc.plugins.push(entry);
}
writeFileSync(file, `${JSON.stringify(doc, null, 2)}\n`);
NODE

  echo "Installed canonical personal ThisThat plugin in $plugin_dir"
  echo "Registered canonical personal marketplace entry in $marketplace_file"
}

plugin_env_json() {
  local app_path="$1"
  printf '{'
  local wrote=0
  if [[ -n "$app_path" ]]; then
    printf '\n        "THISTHAT_APP_PATH": "%s"' "$app_path"
    wrote=1
  fi
  if [[ -n "$BUNDLE_ID" ]]; then
    if [[ "$wrote" -eq 1 ]]; then
      printf ','
    fi
    printf '\n        "THISTHAT_BUNDLE_ID": "%s"' "$BUNDLE_ID"
    wrote=1
  fi
  if [[ "$wrote" -eq 1 ]]; then
    printf '\n      '
  fi
  printf '}'
}

if [[ -f "$CONFIG_FILE" ]] && grep -Eq '^\[mcp_servers\.(thisthat|thisthat_probe)(\..*)?\]' "$CONFIG_FILE"; then
  if [[ "$FORCE" -ne 1 ]]; then
    VERIFY_LOG="$(mktemp)"
    if CODEX_CONFIG="$CONFIG_FILE" "$NODE_BIN" "$ROOT_DIR/mcp/verify-codex-install.mjs" >/dev/null 2>"$VERIFY_LOG"; then
      rm -f "$VERIFY_LOG"
      install_thisthat_skill
      echo "thisthat MCP entry already exists and verifies in $CONFIG_FILE"
      echo "run $0 --force to refresh it"
      exit 0
    fi
    echo "thisthat MCP entry already exists in $CONFIG_FILE but did not verify" >&2
    cat "$VERIFY_LOG" >&2
    rm -f "$VERIFY_LOG"
    echo "run $0 --force to refresh it" >&2
    exit 1
  fi

  cp "$CONFIG_FILE" "$CONFIG_FILE.bak.$(date +%Y%m%d%H%M%S)"
  awk '
    BEGIN { skip = 0 }
    /^\[mcp_servers\.thisthat(\..*)?\]$/ { skip = 1; next }
    /^\[mcp_servers\.thisthat_probe(\..*)?\]$/ { skip = 1; next }
    /^\[/ && skip == 1 { skip = 0 }
    skip == 0 { print }
  ' "$CONFIG_FILE" > "$CONFIG_FILE.tmp"
  mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
fi

install_stable_mcp_binary

write_mcp_server_block() {
  local server_name="$1"
  cat >> "$CONFIG_FILE" <<EOF

[mcp_servers.$server_name]
command = $(toml_string "$NODE_BIN")
args = [$(toml_string "$INSTALLED_MCP_BIN")]
cwd = $(toml_string "$INSTALLED_MCP_DIR")
enabled = true
required = false
startup_timeout_sec = 30
tool_timeout_sec = 120
enabled_tools = ["launch_companion", "bridge_health", "bridge_diagnostics", "codex_readiness", "permission_preflight", "observe_desktop", "get_highlight_context", "highlight_visual_frame", "list_windows", "visual_grounding_frame", "annotated_visual_frame", "window_visual_frame", "visual_inspection_bundle", "visual_scene_scan", "visual_timeline_scan", "crop_visual_observation", "tile_visual_observation", "read_visual_text", "search_visual_targets", "target_visual_frame", "coordinate_grid_frame", "probe_visual_observation", "find_similar_visual_regions", "visual_workflow_status", "pointer_status", "list_visual_observations", "wait_for_visual_change", "diff_visual_observations", "cleanup_observations", "open_visual_test_harness", "run_torture_test"]
EOF

  if [[ -n "$APP_PATH" || -n "$BUNDLE_ID" ]]; then
    ENV_LINES=()
    if [[ -n "$APP_PATH" ]]; then
      ENV_LINES+=("THISTHAT_APP_PATH = $(toml_string "$APP_PATH")")
    fi
    if [[ -n "$BUNDLE_ID" ]]; then
      ENV_LINES+=("THISTHAT_BUNDLE_ID = $(toml_string "$BUNDLE_ID")")
    fi
    ENV_TOML="{ "
    for index in "${!ENV_LINES[@]}"; do
      if [[ "$index" -gt 0 ]]; then
        ENV_TOML+=", "
      fi
      ENV_TOML+="${ENV_LINES[$index]}"
    done
    ENV_TOML+=" }"
    printf 'env = %s\n' "$ENV_TOML" >> "$CONFIG_FILE"
  fi
}

write_mcp_server_block "thisthat"

cat >> "$CONFIG_FILE" <<EOF

[mcp_servers.thisthat_probe]
command = $(toml_string "$NODE_BIN")
args = [$(toml_string "$INSTALLED_MCP_PROBE_BIN")]
cwd = $(toml_string "$INSTALLED_MCP_DIR")
enabled = true
required = false
startup_timeout_sec = 30
tool_timeout_sec = 120
EOF

if [[ -n "$APP_PATH" || -n "$BUNDLE_ID" ]]; then
  ENV_LINES=()
  if [[ -n "$APP_PATH" ]]; then
    ENV_LINES+=("THISTHAT_APP_PATH = $(toml_string "$APP_PATH")")
  fi
  if [[ -n "$BUNDLE_ID" ]]; then
    ENV_LINES+=("THISTHAT_BUNDLE_ID = $(toml_string "$BUNDLE_ID")")
  fi
  ENV_TOML="{ "
  for index in "${!ENV_LINES[@]}"; do
    if [[ "$index" -gt 0 ]]; then
      ENV_TOML+=", "
    fi
    ENV_TOML+="${ENV_LINES[$index]}"
  done
  ENV_TOML+=" }"
  printf 'env = %s\n' "$ENV_TOML" >> "$CONFIG_FILE"
fi

echo "Installed thisthat MCP in $CONFIG_FILE"

install_thisthat_skill
install_personal_plugin
refresh_plugin_mcp_json "$APP_PATH"

if [[ "$ALLOW_MISSING_APP_PATH" -eq 1 && -n "$APP_PATH" && ! -d "$APP_PATH" ]]; then
  echo "Skipped install verification because --allow-missing-app-path was used for a missing app bundle."
  echo "After building, run: CODEX_CONFIG=$(toml_string "$CONFIG_FILE") npm --prefix $(toml_string "$ROOT_DIR/mcp") run verify:install"
  exit 0
fi

if [[ "$VERIFY_INSTALL" -eq 1 ]]; then
  echo "Verifying installed thisthat MCP entry..."
  CODEX_CONFIG="$CONFIG_FILE" "$NODE_BIN" "$ROOT_DIR/mcp/verify-codex-install.mjs" >/dev/null
  echo "Verified installed thisthat MCP entry."
else
  echo "Skipped install verification. Run: CODEX_CONFIG=$(toml_string "$CONFIG_FILE") npm --prefix $(toml_string "$ROOT_DIR/mcp") run verify:install"
fi

echo "Restart Codex, then call launch_companion or codex_readiness from the thisthat MCP."
if [[ -n "$APP_PATH" ]]; then
  echo "Live validation command: THISTHAT_APP_PATH=$(toml_string "$APP_PATH") npm --prefix $(toml_string "$ROOT_DIR/mcp") run test:live"
fi
