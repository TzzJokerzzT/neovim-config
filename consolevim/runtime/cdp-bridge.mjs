#!/usr/bin/env node
// Zero-dependency Chrome DevTools Protocol (CDP) bridge for consolevim.
// Connects to Chromium/Brave remote debugging endpoint, resolves Source Maps
// (including Vite/Next.js/Astro bundles), and streams browser console events
// as NDJSON to Neovim's embedded vim.uv server.

import net from "node:net";
import path from "node:path";

function parseArgs(argv) {
  const out = {
    cdpHost: "127.0.0.1",
    cdpPort: 9222,
    cvHost: "127.0.0.1",
    cvPort: 0,
    workspace: process.cwd(),
    urlFilter: "",
  };
  for (let i = 0; i < argv.length; i += 1) {
    const k = argv[i];
    const v = argv[i + 1];
    if (k === "--cdp-host" && v) out.cdpHost = v;
    else if (k === "--cdp-port" && v) out.cdpPort = Number(v);
    else if (k === "--cv-host" && v) out.cvHost = v;
    else if (k === "--cv-port" && v) out.cvPort = Number(v);
    else if (k === "--workspace" && v) out.workspace = v;
    else if (k === "--url-filter" && v) out.urlFilter = v;
  }
  return out;
}

const B64_MAP = new Map();
const B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
for (let i = 0; i < B64_CHARS.length; i += 1) {
  B64_MAP.set(B64_CHARS[i], i);
}

function decodeVlq(segment) {
  const vals = [];
  let i = 0;
  while (i < segment.length) {
    let result = 0;
    let shift = 0;
    let cont = true;
    while (cont && i < segment.length) {
      const digit = B64_MAP.get(segment[i]);
      i += 1;
      if (digit === undefined) return vals;
      cont = (digit & 32) !== 0;
      result |= (digit & 31) << shift;
      shift += 5;
    }
    const neg = (result & 1) === 1;
    const mag = result >> 1;
    vals.push(neg ? -mag : mag);
  }
  return vals;
}

export function parseSourceMap(raw) {
  const sources = (raw.sources || []).map((s) => {
    if (raw.sourceRoot && !s.startsWith("http") && !s.startsWith("/")) {
      return `${raw.sourceRoot.replace(/\/$/, "")}/${s}`;
    }
    return s;
  });
  const lines = [];
  let prevSrc = 0;
  let prevOrigLine = 0;
  let prevOrigCol = 0;
  const lineStrs = (raw.mappings || "").split(";");
  for (let gl = 0; gl < lineStrs.length; gl += 1) {
    const segs = lineStrs[gl] ? lineStrs[gl].split(",") : [];
    let genCol = 0;
    const entries = [];
    for (const seg of segs) {
      const vals = decodeVlq(seg);
      if (vals.length >= 1) {
        genCol += vals[0];
        const e = { genCol };
        if (vals.length >= 4) {
          prevSrc += vals[1];
          prevOrigLine += vals[2];
          prevOrigCol += vals[3];
          e.sourceIdx = prevSrc;
          e.origLine = prevOrigLine + 1;
          e.origCol = prevOrigCol;
        }
        entries.push(e);
      }
    }
    lines.push(entries);
  }
  return { sources, lines };
}

export function lookupOriginal(parsed, genLine1Based, genCol0Based) {
  const entries = parsed?.lines?.[genLine1Based - 1];
  if (!entries || entries.length === 0) return null;
  let lo = 0;
  let hi = entries.length - 1;
  let match = entries[0];
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (entries[mid].genCol <= genCol0Based) {
      match = entries[mid];
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  if (match.sourceIdx === undefined) return null;
  const src = parsed.sources[match.sourceIdx];
  if (!src) return null;
  return { source: src, line: match.origLine, col: match.origCol };
}

export function isInternalOrVendorUrl(url) {
  if (!url || typeof url !== "string") return true;
  const lower = url.toLowerCase();
  if (
    lower.startsWith("devtools://") ||
    lower.startsWith("chrome://") ||
    lower.startsWith("chrome-extension://") ||
    lower.startsWith("edge://") ||
    lower.startsWith("brave://") ||
    lower.startsWith("about:") ||
    lower.startsWith("extensions::")
  ) {
    return true;
  }
  if (
    lower.includes("/node_modules/") ||
    lower.includes("node_modules_") ||
    lower.includes("next_dist") ||
    lower.includes("__nextjs") ||
    lower.includes("react-dom") ||
    lower.includes("react_dom") ||
    lower.includes("webpack/runtime") ||
    lower.includes("turbopack/runtime") ||
    lower.includes("hot-reloader") ||
    lower.includes("app-index")
  ) {
    return true;
  }
  return false;
}

function collectCallFrames(stackTrace) {
  const out = [];
  let cur = stackTrace;
  while (cur) {
    if (Array.isArray(cur.callFrames)) {
      for (const f of cur.callFrames) {
        out.push(f);
      }
    }
    cur = cur.parent;
  }
  return out;
}

export async function resolveUserFrame(stackTrace, scripts, fallbackUrl = null, fallbackLine = null, fallbackCol = 0) {
  const frames = collectCallFrames(stackTrace);
  const resolvedList = [];
  let firstUser = null;

  for (const frame of frames) {
    let file = frame?.url || null;
    let line = frame ? (frame.lineNumber || 0) + 1 : null;
    let col = frame ? (frame.columnNumber || 0) : 0;
    let mapped = false;

    if (frame?.scriptId && scripts && scripts.has(frame.scriptId)) {
      const sc = scripts.get(frame.scriptId);
      const parsed = await sc.mapPromise;
      if (parsed && line) {
        const orig = lookupOriginal(parsed, line, col);
        if (orig) {
          file = orig.source;
          line = orig.line;
          col = orig.col;
          mapped = true;
        }
      }
    }

    const fnName = frame?.functionName || "<anonymous>";
    if (file) {
      resolvedList.push(`  at ${fnName} (${file}:${line ?? "?"}:${col ?? 0})`);
    }
    const isUser = mapped ? !isInternalOrVendorUrl(file) : file && !isInternalOrVendorUrl(file);
    if (!firstUser && isUser) {
      firstUser = { file, line, col };
    }
  }

  const chosen =
    firstUser ||
    (frames[0]
      ? {
          file: frames[0].url || fallbackUrl,
          line: (frames[0].lineNumber || 0) + 1,
          col: frames[0].columnNumber || 0,
        }
      : { file: fallbackUrl, line: fallbackLine, col: fallbackCol });

  // If frames[0] was mapped but vendor-only, prefer its mapped source over raw url when no user frame was found
  if (!firstUser && resolvedList.length > 0 && frames[0]?.scriptId && scripts?.has(frames[0].scriptId)) {
    const parsed = await scripts.get(frames[0].scriptId).mapPromise;
    if (parsed && frames[0].lineNumber !== undefined) {
      const orig = lookupOriginal(parsed, (frames[0].lineNumber || 0) + 1, frames[0].columnNumber || 0);
      if (orig) {
        chosen.file = orig.source;
        chosen.line = orig.line;
        chosen.col = orig.col;
      }
    }
  }

  return {
    file: chosen.file,
    line: chosen.line,
    col: chosen.col,
    stack: resolvedList.slice(0, 15).join("\n"),
  };
}

function decodeNodeString(node) {
  if (!node || node.type !== "string") return null;
  try {
    return JSON.parse(node.preview);
  } catch {
    return node.preview;
  }
}

export function cleanConsoleArgs(nodes) {
  if (!Array.isArray(nodes) || nodes.length === 0) {
    return { args: [], preview: "" };
  }

  const firstStr = decodeNodeString(nodes[0]);
  if (firstStr !== null && /%[csdoOif]/.test(firstStr)) {
    let argIdx = 1;
    const extraNodes = [];
    const formatted = firstStr.replace(/%([csdoOif%])/g, (match, spec) => {
      if (spec === "%") return "%";
      if (argIdx >= nodes.length) return match;
      const argNode = nodes[argIdx++];
      if (spec === "c") {
        // Skip CSS style argument consumed by Chrome %c directive
        return "";
      }
      if (spec === "s") {
        const s = decodeNodeString(argNode);
        return s !== null ? s : argNode.preview;
      }
      extraNodes.push(argNode);
      return argNode.preview;
    });

    const trimmedFmt = formatted.trim();
    const remaining = nodes.slice(argIdx);
    const cleanedArgs = [];
    if (trimmedFmt !== "") {
      cleanedArgs.push({ type: "string", preview: JSON.stringify(trimmedFmt) });
    }
    for (const n of extraNodes) cleanedArgs.push(n);
    for (const n of remaining) cleanedArgs.push(n);

    const preview = cleanedArgs
      .map((n) => {
        const s = decodeNodeString(n);
        return s !== null ? s : n.preview;
      })
      .join(" ")
      .replace(/\r?\n/g, " ")
      .slice(0, 96);

    return { args: cleanedArgs.length > 0 ? cleanedArgs : nodes, preview };
  }

  const preview = nodes
    .map((n) => {
      const s = decodeNodeString(n);
      return s !== null ? s : n.preview;
    })
    .join(" ")
    .replace(/\r?\n/g, " ")
    .slice(0, 96);

  return { args: nodes, preview };
}

function remoteObjectToNode(obj) {
  if (!obj) return { type: "undefined", preview: "undefined" };
  if (obj.type === "undefined") return { type: "undefined", preview: "undefined" };
  if (obj.subtype === "null") return { type: "null", preview: "null" };
  if (obj.type === "string") return { type: "string", preview: JSON.stringify(String(obj.value ?? "")) };
  if (obj.type === "number" || obj.type === "boolean") return { type: obj.type, preview: String(obj.value) };
  if (obj.type === "bigint") return { type: "bigint", preview: obj.description || `${obj.unserializableValue || "0"}n` };
  if (obj.type === "function") return { type: "function", preview: obj.description ? obj.description.split("\n")[0] : "fn ()" };
  const preview = obj.description || obj.className || obj.type || "{...}";
  return { type: obj.subtype || obj.type || "object", preview, objectId: obj.objectId };
}

async function expandRemoteObject(cdpCall, obj, depth = 0) {
  const node = remoteObjectToNode(obj);
  if (!obj?.objectId || depth >= 4) return node;
  try {
    const res = await cdpCall("Runtime.getProperties", {
      objectId: obj.objectId,
      ownProperties: true,
      generatePreview: false,
    });
    const children = [];
    const props = (res?.result || []).filter((p) => p.enumerable && p.value && p.value.type !== "function");
    if (obj.subtype === "array") {
      props.sort((a, b) => {
        const na = Number(a.name);
        const nb = Number(b.name);
        if (Number.isFinite(na) && Number.isFinite(nb)) return na - nb;
        return String(a.name).localeCompare(String(b.name));
      });
    }
    for (const p of props.slice(0, 40)) {
      children.push({
        key: p.name,
        value: await expandRemoteObject(cdpCall, p.value, depth + 1),
      });
    }
    if (children.length > 0) node.children = children;
  } catch {}
  return node;
}

class NeovimClient {
  constructor(host, port) {
    this.host = host;
    this.port = port;
    this.socket = null;
    this.connected = false;
    this.queue = [];
    this.connect();
  }

  connect() {
    this.socket = net.createConnection({ host: this.host, port: this.port });
    this.socket.setNoDelay(true);
    this.socket.on("connect", () => {
      this.connected = true;
      while (this.queue.length > 0) {
        this.socket.write(this.queue.shift());
      }
    });
    this.socket.on("error", () => {
      this.connected = false;
    });
    this.socket.on("close", () => {
      this.connected = false;
    });
  }

  send(obj) {
    const line = JSON.stringify(obj) + "\n";
    if (this.connected && this.socket) {
      this.socket.write(line);
    } else {
      this.queue.push(line);
    }
  }
}

async function loadSourceMap(scriptUrl, sourceMapUrl) {
  if (!sourceMapUrl) return null;
  try {
    if (sourceMapUrl.startsWith("data:application/json")) {
      const b64 = sourceMapUrl.split(";base64,")[1];
      if (!b64) return null;
      const json = JSON.parse(Buffer.from(b64, "base64").toString("utf8"));
      return parseSourceMap(json);
    }
    const resolved = new URL(sourceMapUrl, scriptUrl).toString();
    const res = await fetch(resolved);
    if (!res.ok) return null;
    const json = await res.json();
    return parseSourceMap(json);
  } catch {
    return null;
  }
}

async function attachTarget(target, opts, nv) {
  const ws = new WebSocket(target.webSocketDebuggerUrl);
  const scripts = new Map(); // scriptId -> { url, sourceMapPromise }
  const pending = new Map();
  let nextMsgId = 1;
  const sessionId = `browser-${target.id}`;

  function cdpCall(method, params = {}) {
    return new Promise((resolve, reject) => {
      const id = nextMsgId++;
      pending.set(id, { resolve, reject });
      ws.send(JSON.stringify({ id, method, params }));
    });
  }

  ws.addEventListener("open", async () => {
    nv.send({
      type: "session_start",
      session_id: sessionId,
      source: "browser",
      cwd: opts.workspace,
      title: target.title || target.url,
      ts: Date.now(),
    });
    await cdpCall("Runtime.enable");
    await cdpCall("Debugger.enable");
  });

  ws.addEventListener("message", async (ev) => {
    let msg;
    try {
      msg = JSON.parse(String(ev.data));
    } catch {
      return;
    }
    if (msg.id && pending.has(msg.id)) {
      const { resolve, reject } = pending.get(msg.id);
      pending.delete(msg.id);
      if (msg.error) reject(new Error(msg.error.message));
      else resolve(msg.result);
      return;
    }

    if (msg.method === "Debugger.scriptParsed" && msg.params) {
      const { scriptId, url, sourceMapURL } = msg.params;
      if (url) {
        let mapPromise = Promise.resolve(null);
        if (sourceMapURL) {
          mapPromise = loadSourceMap(url, sourceMapURL);
        } else if (/^https?:\/\/.+\.js(\?.*)?$/.test(url) && !url.includes("node_modules_")) {
          const cleanUrl = url.split("?")[0];
          mapPromise = loadSourceMap(url, `${cleanUrl}.map`);
        }
        scripts.set(scriptId, { url, mapPromise });
      }
      return;
    }

    if (msg.method === "Runtime.consoleAPICalled" && msg.params) {
      const { type, args, stackTrace, timestamp } = msg.params;
      const loc = await resolveUserFrame(stackTrace, scripts);

      const rawNodes = [];
      for (const a of args || []) {
        rawNodes.push(await expandRemoteObject(cdpCall, a, 0));
      }
      const { args: cleanedArgs, preview } = cleanConsoleArgs(rawNodes);

      nv.send({
        type: "log",
        session_id: sessionId,
        source: "browser",
        level: type === "warning" ? "warn" : type || "log",
        file: loc.file,
        line: loc.line,
        col: loc.col,
        preview,
        args: cleanedArgs,
        stack: loc.stack || undefined,
        ts: timestamp || Date.now(),
      });
      return;
    }

    if (msg.method === "Runtime.exceptionThrown" && msg.params?.exceptionDetails) {
      const d = msg.params.exceptionDetails;
      const loc = await resolveUserFrame(
        d.stackTrace,
        scripts,
        d.url || null,
        (d.lineNumber || 0) + 1,
        d.columnNumber || 0
      );

      const errText = d.exception?.description || d.text || "Uncaught exception";
      nv.send({
        type: "error",
        session_id: sessionId,
        source: "browser",
        level: "error",
        file: loc.file,
        line: loc.line,
        col: loc.col,
        preview: errText.split("\n")[0].slice(0, 96),
        message: errText,
        stack: loc.stack || errText,
        args: [{ type: "error", preview: errText }],
        ts: msg.params.timestamp || Date.now(),
      });
    }
  });

  return ws;
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  if (!opts.cvPort) {
    console.error("consolevim cdp-bridge: --cv-port is required");
    process.exit(1);
  }
  const nv = new NeovimClient(opts.cvHost, opts.cvPort);
  const attached = new Set();

  async function pollTargets() {
    try {
      const res = await fetch(`http://${opts.cdpHost}:${opts.cdpPort}/json/list`);
      if (!res.ok) return;
      const targets = await res.json();
      for (const t of targets) {
        if (t.type !== "page" || !t.webSocketDebuggerUrl) continue;
        const turl = String(t.url || "");
        if (
          turl.startsWith("devtools://") ||
          turl.startsWith("chrome://") ||
          turl.startsWith("chrome-extension://") ||
          turl.startsWith("edge://") ||
          turl.startsWith("brave://") ||
          turl.startsWith("about:")
        ) {
          continue;
        }
        if (opts.urlFilter && !turl.includes(opts.urlFilter)) continue;
        if (attached.has(t.id)) continue;
        attached.add(t.id);
        const ws = await attachTarget(t, opts, nv);
        ws.addEventListener("close", () => attached.delete(t.id));
      }
    } catch {}
  }

  await pollTargets();
  setInterval(pollTargets, 2000);
}

// Run main only when invoked directly as CLI script
const isMain = process.argv[1] && path.resolve(process.argv[1]) === new URL(import.meta.url).pathname;
if (isMain) {
  main();
}
