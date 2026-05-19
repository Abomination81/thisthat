#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const pptxgen = require("pptxgenjs");
const sharp = require("sharp");

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(__dirname, "..");
const outDir = path.join(root, "outputs", "thisthat-visual-audit");
const assetDir = path.join(outDir, "assets");
fs.mkdirSync(assetDir, { recursive: true });

const pptx = new pptxgen();
pptx.layout = "LAYOUT_WIDE";
pptx.author = "Codex";
pptx.subject = "ThisThat frontend visual audit";
pptx.title = "ThisThat Visual Audit";
pptx.company = "ThisThat";
pptx.lang = "en-US";
pptx.theme = {
  headFontFace: "Aptos Display",
  bodyFontFace: "Aptos",
  lang: "en-US"
};
pptx.defineLayout({ name: "CUSTOM_WIDE", width: 13.333, height: 7.5 });
pptx.layout = "CUSTOM_WIDE";
pptx.margin = 0;

const C = {
  bg: "0B0D10",
  panel: "151922",
  panel2: "1E2430",
  ink: "F5F7FA",
  muted: "AAB4C0",
  faint: "657080",
  line: "2B3442",
  blue: "4F8EF7",
  cyan: "4DE3FF",
  green: "4CE49B",
  amber: "FFB224",
  red: "FF5C66",
  purple: "9B6DFF"
};

function addBg(slide) {
  slide.background = { color: C.bg };
}

function addTitle(slide, kicker, title, subtitle) {
  slide.addText(kicker.toUpperCase(), {
    x: 0.55, y: 0.35, w: 3.7, h: 0.24,
    fontFace: "Aptos", fontSize: 7.5, bold: true,
    color: C.cyan, charSpace: 1.1, margin: 0
  });
  slide.addText(title, {
    x: 0.52, y: 0.67, w: 8.2, h: 0.55,
    fontFace: "Aptos Display", fontSize: 24, bold: true,
    color: C.ink, margin: 0
  });
  if (subtitle) {
    slide.addText(subtitle, {
      x: 0.55, y: 1.18, w: 8.5, h: 0.28,
      fontSize: 9.5, color: C.muted, margin: 0
    });
  }
}

function card(slide, x, y, w, h, opts = {}) {
  slide.addShape(pptx.ShapeType.roundRect, {
    x, y, w, h,
    rectRadius: 0.08,
    fill: { color: opts.fill ?? C.panel },
    line: { color: opts.line ?? C.line, transparency: 0 },
    transparency: opts.transparency ?? 0
  });
}

function pill(slide, text, x, y, w, color = C.blue) {
  slide.addShape(pptx.ShapeType.roundRect, {
    x, y, w, h: 0.26, rectRadius: 0.08,
    fill: { color, transparency: 8 },
    line: { color, transparency: 0 }
  });
  slide.addText(text, {
    x: x + 0.08, y: y + 0.055, w: w - 0.16, h: 0.11,
    fontSize: 6.5, bold: true, color: C.ink, margin: 0,
    fit: "shrink"
  });
}

function text(slide, value, x, y, w, h, opts = {}) {
  slide.addText(value, {
    x, y, w, h,
    fontFace: opts.fontFace ?? "Aptos",
    fontSize: opts.size ?? 9,
    bold: opts.bold ?? false,
    color: opts.color ?? C.ink,
    margin: opts.margin ?? 0.03,
    breakLine: opts.breakLine ?? false,
    fit: "shrink",
    valign: opts.valign ?? "top"
  });
}

function bulletList(slide, items, x, y, w, h, opts = {}) {
  const runs = [];
  for (const item of items) {
    runs.push({ text: item, options: { bullet: { indent: 10 }, breakLine: true } });
  }
  slide.addText(runs, {
    x, y, w, h, fontSize: opts.size ?? 8.5, color: opts.color ?? C.muted,
    margin: 0.02, breakLine: false, fit: "shrink"
  });
}

function codeRef(slide, file, x, y, w) {
  text(slide, file, x, y, w, 0.18, { size: 6.3, color: C.faint, fontFace: "Aptos Mono" });
}

function addBrandMark(slide, x, y, size) {
  slide.addShape(pptx.ShapeType.arc, {
    x, y, w: size, h: size, adjustPoint: 0.25,
    line: { color: C.cyan, width: 2.2, transparency: 0 },
    rotate: 0
  });
  slide.addShape(pptx.ShapeType.line, {
    x: x + size * 0.14, y: y + size * 0.5, w: size * 0.72, h: 0,
    line: { color: C.blue, width: 2.2, beginArrowType: "none", endArrowType: "triangle" }
  });
  slide.addShape(pptx.ShapeType.line, {
    x: x + size * 0.5, y: y + size * 0.14, w: 0, h: size * 0.72,
    line: { color: C.green, width: 2.2, beginArrowType: "none", endArrowType: "triangle" }
  });
}

function addSurfaceSlide(surface) {
  const slide = pptx.addSlide();
  addBg(slide);
  addTitle(slide, "Current visual surface", surface.title, surface.subtitle);
  card(slide, 0.55, 1.68, 4.1, 4.78, { fill: C.panel });
  text(slide, "What exists now", 0.82, 1.95, 1.7, 0.25, { size: 10, bold: true });
  bulletList(slide, surface.exists, 0.84, 2.35, 3.35, 1.5);
  text(slide, "ThisThat redesign questions", 0.82, 4.12, 2.8, 0.25, { size: 10, bold: true });
  bulletList(slide, surface.questions, 0.84, 4.52, 3.55, 1.36, { color: C.ink });
  card(slide, 5.0, 1.68, 7.75, 4.78, { fill: C.panel2 });
  surface.draw(slide, 5.25, 1.95, 7.25, 4.25);
  codeRef(slide, surface.file, 0.58, 6.82, 11.8);
}

function drawPanelMock(slide, x, y, w, h) {
  card(slide, x, y, w, h, { fill: "11161E" });
  addBrandMark(slide, x + 0.24, y + 0.22, 0.48);
  text(slide, "ThisThat", x + 0.9, y + 0.22, 2.5, 0.25, { size: 13, bold: true });
  text(slide, "Ready for Codex", x + 0.9, y + 0.53, 2.6, 0.18, { size: 7.5, color: C.muted });
  pill(slide, "Local MCP", x + w - 1.3, y + 0.28, 0.92, C.green);
  for (let i = 0; i < 3; i++) {
    card(slide, x + 0.32, y + 1.02 + i * 0.58, w - 0.64, 0.42, { fill: i === 0 ? "1B2A22" : "171D26" });
    text(slide, ["Accessibility", "Screen Recording", "Screen Content"][i], x + 0.62, y + 1.14 + i * 0.58, 2.2, 0.14, { size: 7.4, bold: true });
    pill(slide, i === 0 ? "Granted" : "Grant", x + w - 1.18, y + 1.11 + i * 0.58, 0.62, i === 0 ? C.green : C.amber);
  }
  card(slide, x + 0.32, y + 2.96, w - 0.64, 0.76, { fill: "151F31" });
  text(slide, "Highlight an area for Codex", x + 0.62, y + 3.14, 2.6, 0.16, { size: 8.3, bold: true });
  text(slide, "Hold Control + Shift, then drag over the thing you mean.", x + 0.62, y + 3.38, 3.2, 0.16, { size: 6.8, color: C.muted });
}

function drawHighlightMock(slide, x, y, w, h) {
  slide.addShape(pptx.ShapeType.rect, { x, y, w, h, fill: { color: "101827" }, line: { color: C.line } });
  for (let i = 0; i < 5; i++) {
    slide.addShape(pptx.ShapeType.rect, { x: x + 0.35, y: y + 0.35 + i * 0.52, w: 2.4 + i * 0.35, h: 0.22, fill: { color: "334155" }, line: { color: "334155" } });
  }
  slide.addShape(pptx.ShapeType.rect, {
    x: x + 0.9, y: y + 1.0, w: 4.2, h: 2.15,
    fill: { color: C.blue, transparency: 88 },
    line: { color: C.blue, width: 2, dash: "dash" }
  });
  slide.addShape(pptx.ShapeType.line, { x: x + 2.2, y: y + 2.12, w: 1.8, h: -0.65, line: { color: C.cyan, width: 1.5, dash: "dash" } });
  text(slide, "highlight crop + OCR + JSON", x + 4.25, y + 0.45, 2.25, 0.22, { size: 9, bold: true });
  pill(slide, "latest.md", x + 4.25, y + 0.92, 0.78, C.blue);
  pill(slide, "latest.png", x + 5.12, y + 0.92, 0.8, C.green);
  pill(slide, "v3 payload", x + 6.02, y + 0.92, 0.9, C.purple);
}

function drawApprovalMock(slide, x, y, w, h) {
  card(slide, x + 0.7, y + 0.52, w - 1.4, h - 1.0, { fill: "20242D", line: "3A4252" });
  text(slide, "Allow Codex to use sensitive desktop capabilities for this task?", x + 1.0, y + 0.86, w - 2.0, 0.46, { size: 13, bold: true });
  text(slide, "Task:", x + 1.0, y + 1.55, 0.5, 0.16, { size: 8, bold: true, color: C.muted });
  text(slide, "Find images, attach them to Gmail, then send.", x + 1.0, y + 1.82, w - 2.0, 0.28, { size: 8.3, color: C.ink });
  text(slide, "Requested for this task:", x + 1.0, y + 2.35, 2.4, 0.2, { size: 8, bold: true, color: C.muted });
  bulletList(slide, ["Open websites", "Send email or messages", "Use sensitive text"], x + 1.15, y + 2.65, 3.6, 0.82);
  pill(slide, "Cancel", x + w - 2.55, y + h - 0.92, 0.82, "4B5563");
  pill(slide, "Allow Task", x + w - 1.55, y + h - 0.92, 1.0, C.blue);
}

function drawHarnessMock(slide, x, y, w, h) {
  card(slide, x, y, w, h, { fill: "121821" });
  text(slide, "CODEX-VISION-ANCHOR", x + 0.28, y + 0.28, 3.0, 0.22, { size: 12, bold: true, fontFace: "Aptos Mono" });
  pill(slide, "HARNESS READY", x + w - 1.45, y + 0.28, 1.1, C.green);
  card(slide, x + 0.3, y + 0.85, 3.2, 2.65, { fill: "0E1723" });
  text(slide, "CAD GRID 42", x + 0.55, y + 1.05, 1.2, 0.16, { size: 8, bold: true });
  slide.addShape(pptx.ShapeType.line, { x: x + 0.74, y: y + 2.7, w: 2.25, h: -1.05, line: { color: C.amber, width: 2.3 } });
  slide.addShape(pptx.ShapeType.ellipse, { x: x + 2.65, y: y + 1.45, w: 0.28, h: 0.28, fill: { color: C.red }, line: { color: C.red } });
  text(slide, "GAME TARGET ALPHA", x + 0.74, y + 1.38, 1.95, 0.14, { size: 6.8, bold: true });
  card(slide, x + 3.75, y + 0.85, 3.2, 2.65, { fill: "16202B" });
  slide.addShape(pptx.ShapeType.rect, { x: x + 4.08, y: y + 1.16, w: 1.15, h: 0.75, fill: { color: "2266D7" }, line: { color: "9FD4FF" } });
  text(slide, "PHOTO PATCH BLUE", x + 4.1, y + 2.05, 1.7, 0.16, { size: 7.5, bold: true });
  text(slide, "FUSION KNOB 13", x + 4.1, y + 2.5, 1.35, 0.16, { size: 7.5, bold: true });
  pill(slide, "SAFE BUTTON", x + 4.1, y + 3.0, 1.1, C.green);
}

function drawDetectionMock(slide, x, y, w, h) {
  slide.addShape(pptx.ShapeType.rect, { x, y, w, h, fill: { color: "080B10" }, line: { color: C.line } });
  const boxes = [
    [0.45, 0.55, 1.65, 0.68, C.green, "AX button"],
    [2.7, 0.85, 1.95, 0.78, C.cyan, "OCR text"],
    [1.15, 2.1, 2.3, 0.92, C.red, "visual target"],
    [4.45, 2.35, 1.8, 0.75, C.purple, "candidate"]
  ];
  for (const [bx, by, bw, bh, color, label] of boxes) {
    slide.addShape(pptx.ShapeType.rect, { x: x + bx, y: y + by, w: bw, h: bh, fill: { color, transparency: 90 }, line: { color, width: 2 } });
    pill(slide, label, x + bx, y + by - 0.27, Math.min(1.1, bw), color);
  }
}

function drawCursorMock(slide, x, y, w, h) {
  slide.addShape(pptx.ShapeType.rect, { x, y, w, h, fill: { color: "0E1118" }, line: { color: C.line } });
  slide.addShape(pptx.ShapeType.line, { x: x + 1.0, y: y + 3.5, w: 4.8, h: -2.5, line: { color: C.blue, width: 2.0, transparency: 45, dash: "dash" } });
  slide.addShape(pptx.ShapeType.triangle, { x: x + 3.55, y: y + 1.75, w: 0.5, h: 0.64, fill: { color: C.blue }, line: { color: "FFFFFF", width: 1.2 }, rotate: 22 });
  card(slide, x + 4.1, y + 1.43, 2.35, 0.72, { fill: "111827", line: C.blue });
  text(slide, "Pointing at target", x + 4.35, y + 1.65, 1.55, 0.14, { size: 8, bold: true });
  text(slide, "shown only during Control + Shift or explicit target pointing", x + 0.55, y + 0.42, 4.6, 0.18, { size: 8, color: C.muted });
}

function drawPalette(slide, x, y, w, h) {
  const colors = [
    ["Background", C.bg], ["Surface", C.panel], ["Surface 2", C.panel2],
    ["Blue", C.blue], ["Cyan", C.cyan], ["Green", C.green],
    ["Amber", C.amber], ["Red", C.red], ["Purple", C.purple]
  ];
  colors.forEach((entry, i) => {
    const cx = x + (i % 3) * (w / 3);
    const cy = y + Math.floor(i / 3) * 0.82;
    slide.addShape(pptx.ShapeType.roundRect, { x: cx, y: cy, w: 0.55, h: 0.42, rectRadius: 0.04, fill: { color: entry[1] }, line: { color: "FFFFFF", transparency: 80 } });
    text(slide, entry[0], cx + 0.68, cy + 0.03, 1.2, 0.16, { size: 7.2, bold: true });
    text(slide, `#${entry[1]}`, cx + 0.68, cy + 0.22, 1.2, 0.12, { size: 6.2, color: C.faint, fontFace: "Aptos Mono" });
  });
}

async function assetEntries() {
  const files = [];
  function walk(dir) {
    for (const name of fs.readdirSync(dir)) {
      const full = path.join(dir, name);
      const stat = fs.statSync(full);
      if (stat.isDirectory()) walk(full);
      else if (/\.(png|jpe?g|svg)$/i.test(name)) files.push(full);
    }
  }
  walk(path.join(root, "ThisThat", "Assets.xcassets"));
  const entries = [];
  for (const file of files) {
    let png = file;
    if (/\.svg$/i.test(file)) {
      png = path.join(assetDir, path.basename(file).replace(/\.svg$/i, ".png"));
      await sharp(file).resize({ width: 720, height: 420, fit: "inside" }).png().toFile(png);
    }
    const meta = await sharp(png).metadata().catch(() => ({}));
    entries.push({
      file,
      png,
      name: path.relative(path.join(root, "ThisThat", "Assets.xcassets"), file),
      width: meta.width ?? 0,
      height: meta.height ?? 0
    });
  }
  return entries.sort((a, b) => a.name.localeCompare(b.name));
}

function addImageFit(slide, imagePath, x, y, w, h) {
  slide.addImage({ path: imagePath, x, y, w, h, sizing: { type: "contain", x, y, w, h } });
}

const surfaces = [
  {
    title: "Menu-Bar Companion Panel",
    subtitle: "Primary app surface: permissions, bridge status, highlight settings, dev tools.",
    file: "ThisThat/CompanionPanelView.swift",
    exists: ["Dark utility panel", "ThisThat naming", "permission rows", "highlight handoff settings", "developer toggles"],
    questions: ["Rename all visible copy to ThisThat", "Should bridge/dev controls be hidden by default?", "Create a stronger first-run identity moment"],
    draw: drawPanelMock
  },
  {
    title: "Control+Shift Highlight Handoff",
    subtitle: "The core product gesture: point at a region, generate crop + metadata for Codex.",
    file: "ThisThat/OverlayWindow.swift + ThisThat/CompanionManager.swift",
    exists: ["Freeform painted region", "dashed blue crop overlay", "latest.md/json/png", "OCR and coordinate metadata"],
    questions: ["Make the highlight feel like ThisThat, not a debug box", "Clarify when a handoff is ready", "Use a distinct cursor/selection language"],
    draw: drawHighlightMock
  },
  {
    title: "Transient Cursor / Pointing Overlay",
    subtitle: "Shown during highlight or explicit target pointing; otherwise native cursor stays primary.",
    file: "ThisThat/OverlayWindow.swift + ThisThat/DesignSystem.swift",
    exists: ["Large blue/white arrow", "speech bubble", "trail animations", "legacy waveform/spinner hidden"],
    questions: ["Replace arrow with simpler ThisThat reticle?", "Keep motion minimal and precise", "Remove remaining voice-era affordances visually"],
    draw: drawCursorMock
  },
  {
    title: "Sensitive Task Approval",
    subtitle: "Task-scoped permission gate for email, passwords, destructive actions, purchases, etc.",
    file: "ThisThat/CodexBridgeIntrospection.swift",
    exists: ["NSAlert-style modal", "task text", "requested scopes", "Cancel / Allow Task"],
    questions: ["Use ThisThat icon and product language", "Make scopes compact but unmistakable", "Avoid cartoon/legacy graphics"],
    draw: drawApprovalMock
  },
  {
    title: "Safe Visual Test Harness",
    subtitle: "Deterministic visual surface for testing OCR, crops, grids, CAD-like targets, games, images.",
    file: "ThisThat/CodexVisualTestHarness.swift",
    exists: ["CAD GRID 42", "GAME TARGET ALPHA", "PHOTO PATCH BLUE", "FUSION KNOB 13", "SAFE BUTTON"],
    questions: ["Keep as dev-only", "Rename harness text to ThisThat", "Make it obviously a test lab, not product UI"],
    draw: drawHarnessMock
  },
  {
    title: "Detection / Grounding Overlay",
    subtitle: "Developer visual debugging surface for AX, OCR, and local candidate boxes.",
    file: "ThisThat/DetectionOverlayView.swift",
    exists: ["Neon green/cyan/pink boxes", "candidate labels", "debug color coding"],
    questions: ["Keep visible only in developer mode", "Reduce visual noise", "Align colors with final ThisThat palette"],
    draw: drawDetectionMock
  }
];

async function main() {
  const assets = await assetEntries();

  let slide = pptx.addSlide();
  addBg(slide);
  addBrandMark(slide, 0.65, 0.62, 0.9);
  text(slide, "ThisThat", 1.76, 0.62, 3.1, 0.5, { size: 28, bold: true, fontFace: "Aptos Display" });
  text(slide, "Point at anything. Let Codex understand it.", 1.78, 1.13, 4.4, 0.27, { size: 12, color: C.muted });
  text(slide, "Frontend Visual Audit", 0.68, 2.14, 7.6, 0.74, { size: 33, bold: true, fontFace: "Aptos Display" });
  text(slide, "Inventory of current visible surfaces inherited from ThisThat, grouped so we can decide the new ThisThat identity, interaction language, and cleanup targets.", 0.72, 3.04, 7.3, 0.72, { size: 12.2, color: C.muted });
  card(slide, 8.7, 0.75, 3.55, 5.55, { fill: C.panel });
  text(slide, "Current surface count", 9.05, 1.15, 2.2, 0.2, { size: 10, bold: true });
  [
    ["6", "primary UI surfaces"],
    [`${assets.length}`, "bundled visual assets"],
    ["3", "handoff files per highlight"],
    ["1", "new product name"]
  ].forEach(([n, label], i) => {
    text(slide, n, 9.05, 1.65 + i * 0.88, 0.65, 0.38, { size: 21, bold: true, color: [C.cyan, C.green, C.blue, C.purple][i] });
    text(slide, label, 9.85, 1.77 + i * 0.88, 1.7, 0.18, { size: 8.5, color: C.muted });
  });

  slide = pptx.addSlide();
  addBg(slide);
  addTitle(slide, "Decision map", "What Exists Today", "Each row is a visual system that needs a ThisThat decision.");
  const rows = [
    ["Menu-bar companion", "User-facing", "Rename + simplify"],
    ["Highlight brush", "Core gesture", "Make iconic"],
    ["Cursor overlay", "Transient", "Tone down / reticle?"],
    ["Approval modal", "Trust gate", "Make serious"],
    ["Visual test harness", "Dev-only", "Keep hidden"],
    ["Detection overlay", "Dev-only", "Reduce neon"],
    ["Generated handoff files", "Codex-facing", "Keep compact"],
    ["Image assets / icons", "Brand", "Replace"]
  ];
  rows.forEach((r, i) => {
    const y = 1.65 + i * 0.52;
    card(slide, 0.7, y, 11.9, 0.38, { fill: i % 2 ? "101620" : C.panel });
    text(slide, r[0], 0.95, y + 0.1, 3.3, 0.12, { size: 7.8, bold: true });
    pill(slide, r[1], 5.0, y + 0.065, 1.15, r[1] === "Dev-only" ? C.amber : C.blue);
    text(slide, r[2], 7.0, y + 0.1, 3.3, 0.12, { size: 7.8, color: C.muted });
  });

  for (const surface of surfaces) addSurfaceSlide(surface);

  slide = pptx.addSlide();
  addBg(slide);
  addTitle(slide, "Design system", "Current Color And Component Language", "The existing palette is competent but still reads as inherited Codex/ThisThat utility UI.");
  card(slide, 0.65, 1.65, 5.35, 4.7, { fill: C.panel });
  drawPalette(slide, 0.95, 2.05, 4.7, 3.0);
  card(slide, 6.35, 1.65, 5.95, 4.7, { fill: C.panel2 });
  text(slide, "Visual reset opportunities", 6.7, 1.95, 2.5, 0.25, { size: 11, bold: true });
  bulletList(slide, [
    "Move from ThisThat utility copy to ThisThat pointing language.",
    "Use one recognisable mark: a paired this/that reticle, not a mascot.",
    "Reserve bright colors for selection, approval, and debug state.",
    "Keep default UI quiet; make the highlight gesture feel precise."
  ], 6.8, 2.45, 4.8, 1.6, { size: 9 });
  codeRef(slide, "ThisThat/DesignSystem.swift", 0.68, 6.82, 6.8);

  slide = pptx.addSlide();
  addBg(slide);
  addTitle(slide, "Assets", "Bundled Image And Icon Inventory", "These are the visual files currently shipping in Assets.xcassets.");
  let x = 0.7, y0 = 1.55, cellW = 2.1, cellH = 1.35;
  assets.slice(0, 15).forEach((asset, i) => {
    const cx = x + (i % 5) * 2.45;
    const cy = y0 + Math.floor(i / 5) * 1.72;
    card(slide, cx, cy, cellW, cellH, { fill: C.panel });
    addImageFit(slide, asset.png, cx + 0.12, cy + 0.12, cellW - 0.24, 0.78);
    text(slide, asset.name.replace(/\.(png|jpe?g|svg)$/i, ""), cx + 0.12, cy + 1.0, cellW - 0.24, 0.22, { size: 5.8, color: C.muted });
    text(slide, `${asset.width}x${asset.height}`, cx + 0.12, cy + 1.2, cellW - 0.24, 0.1, { size: 5.5, color: C.faint });
  });
  if (assets.length > 15) {
    text(slide, `+ ${assets.length - 15} more assets in the source inventory`, 0.75, 6.95, 4.0, 0.16, { size: 7, color: C.faint });
  }

  slide = pptx.addSlide();
  addBg(slide);
  addTitle(slide, "Rename plan", "ThisThat Visual Rename Checklist", "Recommended order before changing implementation behavior again.");
  const checklist = [
    ["1", "Brand shell", "App icon, menu-bar icon, panel header, About/readme/plugin name."],
    ["2", "Core gesture", "Highlight overlay, handoff copy, latest file names, generated markdown schema."],
    ["3", "Trust surfaces", "Sensitive approval modal, permission setup copy, first-run state."],
    ["4", "Dev-only surfaces", "Harness, detection overlay, diagnostics, torture-test language."],
    ["5", "Compatibility", "Keep old ThisThat config/folder aliases while writing new ThisThat paths."]
  ];
  checklist.forEach(([n, head, body], i) => {
    const yy = 1.62 + i * 0.86;
    slide.addShape(pptx.ShapeType.ellipse, { x: 0.82, y: yy, w: 0.38, h: 0.38, fill: { color: C.blue }, line: { color: C.blue } });
    text(slide, n, 0.96, yy + 0.09, 0.1, 0.1, { size: 8, bold: true, color: "FFFFFF" });
    text(slide, head, 1.45, yy + 0.02, 2.4, 0.16, { size: 10, bold: true });
    text(slide, body, 1.45, yy + 0.29, 8.8, 0.2, { size: 8.2, color: C.muted });
  });

  const output = path.join(outDir, "ThisThat-Frontend-Visual-Audit.pptx");
  await pptx.writeFile({ fileName: output });
  const manifest = {
    output,
    created_at: new Date().toISOString(),
    surfaces: surfaces.map((s) => ({ title: s.title, file: s.file })),
    assets: assets.map((a) => ({ name: a.name, width: a.width, height: a.height, file: a.file }))
  };
  fs.writeFileSync(path.join(outDir, "visual-audit-manifest.json"), JSON.stringify(manifest, null, 2));
  console.log(JSON.stringify({ ok: true, output, asset_count: assets.length, slide_count: pptx._slides.length }, null, 2));
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
