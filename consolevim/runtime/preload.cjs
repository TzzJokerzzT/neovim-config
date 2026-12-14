// Zero-dependency consolevim preload hook for Node.js and Bun.
// Captures console.* calls + uncaught errors with exact caller location,
// safe deep serialization, and non-blocking NDJSON streaming to Neovim.

"use strict";

const crypto = require("crypto");
const fs = require("fs");
const moduleMod = require("module");
const net = require("net");
const os = require("os");
const path = require("path");

if (globalThis.__CONSOLEVIM_PRELOAD_ACTIVE__) {
  return;
}
globalThis.__CONSOLEVIM_PRELOAD_ACTIVE__ = true;

const isBun = typeof globalThis.Bun !== "undefined";
const sourceKind = isBun ? "bun" : "node";
const sessionId = `${sourceKind}-${process.pid}-${Date.now()}`;

const MAX_DEPTH = 4;
const MAX_KEYS = 40;
const MAX_ARRAY = 50;
const MAX_STRING = 400;
const MAX_PREVIEW = 96;

let inHook = false;
let socket = null;
let connected = false;
let failedForever = false;
let pendingWrites = 0;
const queue = [];

function sha256Prefix16(str) {
  return crypto.createHash("sha256").update(str.replace(/\/$/, "")).digest("hex").slice(0, 16);
}

function discoveryDirs() {
  const dirs = [];
  if (process.env.CONSOLEVIM_DISCOVERY_DIR) {
    dirs.push(process.env.CONSOLEVIM_DISCOVERY_DIR);
  }
  if (process.env.XDG_RUNTIME_DIR) {
    dirs.push(path.join(process.env.XDG_RUNTIME_DIR, "nvim", "consolevim"));
  }
  const uid = typeof process.getuid === "function" ? process.getuid() : "user";
  dirs.push(path.join(os.tmpdir(), `consolevim-${uid}`));
  dirs.push(path.join(os.tmpdir(), "consolevim"));
  return dirs;
}

function readJsonSafe(filePath) {
  try {
    if (!fs.existsSync(filePath)) return null;
    const raw = fs.readFileSync(filePath, "utf8");
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

function resolveEndpoint() {
  if (process.env.CONSOLEVIM_PORT) {
    const port = Number(process.env.CONSOLEVIM_PORT);
    if (Number.isFinite(port) && port > 0) {
      return {
        host: process.env.CONSOLEVIM_HOST || "127.0.0.1",
        port,
      };
    }
  }

  const dirs = discoveryDirs();
  let cur = path.resolve(process.env.CONSOLEVIM_WORKSPACE || process.cwd());
  while (true) {
    const hash = sha256Prefix16(cur);
    for (const dir of dirs) {
      const info = readJsonSafe(path.join(dir, `${hash}.json`));
      if (info && info.port) {
        return { host: info.host || "127.0.0.1", port: Number(info.port) };
      }
    }
    const parent = path.dirname(cur);
    if (parent === cur) break;
    cur = parent;
  }

  for (const dir of dirs) {
    const info = readJsonSafe(path.join(dir, "latest.json"));
    if (info && info.port) {
      return { host: info.host || "127.0.0.1", port: Number(info.port) };
    }
  }
  return null;
}

function refreshRefState() {
  if (!socket) return;
  if (pendingWrites > 0 || queue.length > 0) {
    if (typeof socket.ref === "function") socket.ref();
  } else if (typeof socket.unref === "function") {
    socket.unref();
  }
}

function flushQueue() {
  if (!socket || !connected || failedForever) return;
  while (queue.length > 0) {
    const line = queue.shift();
    pendingWrites += 1;
    refreshRefState();
    try {
      socket.write(line, () => {
        pendingWrites = Math.max(0, pendingWrites - 1);
        refreshRefState();
      });
    } catch {
      pendingWrites = Math.max(0, pendingWrites - 1);
      failedForever = true;
      queue.length = 0;
      refreshRefState();
      break;
    }
  }
}

function ensureSocket() {
  if (socket || failedForever) return;
  const endpoint = resolveEndpoint();
  if (!endpoint) {
    failedForever = true;
    return;
  }

  try {
    socket = net.createConnection({ host: endpoint.host, port: endpoint.port });
    socket.setNoDelay(true);
    if (typeof socket.unref === "function") {
      socket.unref();
    }
    socket.on("connect", () => {
      connected = true;
      enqueueRaw({
        type: "session_start",
        session_id: sessionId,
        source: sourceKind,
        cwd: process.cwd(),
        pid: process.pid,
        title: process.argv.slice(1).join(" "),
        ts: Date.now(),
      });
      flushQueue();
    });
    socket.on("error", () => {
      failedForever = true;
      connected = false;
      queue.length = 0;
      pendingWrites = 0;
      try {
        socket.destroy();
      } catch {}
    });
    socket.on("close", () => {
      connected = false;
      pendingWrites = 0;
      queue.length = 0;
    });
  } catch {
    failedForever = true;
  }
}

function enqueueRaw(obj) {
  if (failedForever) return;
  let encoded;
  try {
    encoded = JSON.stringify(obj) + "\n";
  } catch {
    return;
  }
  queue.push(encoded);
  if (!socket) {
    ensureSocket();
  }
  refreshRefState();
  flushQueue();
}

function truncateStr(str, maxLen) {
  if (str.length <= maxLen) return str;
  return str.slice(0, maxLen - 3) + "...";
}

function serializeValue(val, depth, seen) {
  if (val === null) return { type: "null", preview: "null" };
  const t = typeof val;
  if (t === "undefined") return { type: "undefined", preview: "undefined" };
  if (t === "boolean" || t === "number") return { type: t, preview: String(val) };
  if (t === "bigint") return { type: "bigint", preview: `${val.toString()}n` };
  if (t === "symbol") return { type: "symbol", preview: val.toString() };
  if (t === "function") {
    const fname = val.name ? `fn ${val.name}()` : "fn ()";
    return { type: "function", preview: fname };
  }
  if (t === "string") {
    return { type: "string", preview: JSON.stringify(truncateStr(val, MAX_STRING)) };
  }

  if (seen.has(val)) {
    return { type: "circular", preview: "[Circular]" };
  }

  if (val instanceof Date) {
    return { type: "date", preview: isNaN(val.getTime()) ? "Invalid Date" : val.toISOString() };
  }
  if (val instanceof RegExp) {
    return { type: "regexp", preview: val.toString() };
  }
  if (val instanceof Error) {
    return {
      type: "error",
      preview: `${val.name || "Error"}: ${val.message || ""}`,
      stack: val.stack || "",
    };
  }

  if (depth >= MAX_DEPTH) {
    if (Array.isArray(val)) return { type: "array", preview: `Array(${val.length})` };
    return { type: "object", preview: "{...}" };
  }

  seen.add(val);
  try {
    if (Array.isArray(val)) {
      const len = val.length;
      const limit = Math.min(len, MAX_ARRAY);
      const children = [];
      const parts = [];
      for (let i = 0; i < limit; i += 1) {
        const child = serializeValue(val[i], depth + 1, seen);
        children.push({ key: String(i), value: child });
        if (i < 4) parts.push(child.preview);
      }
      if (len > limit) {
        children.push({ key: "...", value: { type: "meta", preview: `${len - limit} more items` } });
      }
      const suffix = len > 4 ? ", ..." : "";
      return {
        type: "array",
        preview: `[${parts.join(", ")}${suffix}]`,
        children,
      };
    }

    if (val instanceof Map) {
      const children = [];
      let idx = 0;
      for (const [mk, mv] of val.entries()) {
        if (idx >= MAX_KEYS) break;
        children.push({
          key: serializeValue(mk, depth + 1, seen).preview,
          value: serializeValue(mv, depth + 1, seen),
        });
        idx += 1;
      }
      return { type: "map", preview: `Map(${val.size})`, children };
    }

    if (val instanceof Set) {
      const children = [];
      let idx = 0;
      for (const sv of val.values()) {
        if (idx >= MAX_KEYS) break;
        children.push({ key: String(idx), value: serializeValue(sv, depth + 1, seen) });
        idx += 1;
      }
      return { type: "set", preview: `Set(${val.size})`, children };
    }

    const keys = Object.keys(val);
    const limit = Math.min(keys.length, MAX_KEYS);
    const children = [];
    const parts = [];
    for (let i = 0; i < limit; i += 1) {
      const k = keys[i];
      let childVal;
      try {
        childVal = serializeValue(val[k], depth + 1, seen);
      } catch (err) {
        childVal = { type: "error", preview: `[Throws: ${err && err.message ? err.message : "error"}]` };
      }
      children.push({ key: k, value: childVal });
      if (i < 3) parts.push(`${k}: ${childVal.preview}`);
    }
    if (keys.length > limit) {
      children.push({ key: "...", value: { type: "meta", preview: `${keys.length - limit} more keys` } });
    }
    const ctor = val.constructor && val.constructor.name && val.constructor.name !== "Object" ? `${val.constructor.name} ` : "";
    const suffix = keys.length > 3 ? ", ..." : "";
    return {
      type: "object",
      preview: `${ctor}{ ${parts.join(", ")}${suffix} }`,
      children,
    };
  } finally {
    seen.delete(val);
  }
}

function formatPreview(serializedArgs) {
  if (!serializedArgs || serializedArgs.length === 0) return "";
  const joined = serializedArgs
    .map((node) => {
      if (node.type === "string") {
        try {
          return JSON.parse(node.preview);
        } catch {
          return node.preview;
        }
      }
      return node.preview;
    })
    .join(" ")
    .replace(/\r?\n/g, " ");
  return truncateStr(joined, MAX_PREVIEW);
}

function captureCallerLocation(skipExtra) {
  const prevPrepare = Error.prepareStackTrace;
  let frames = null;
  try {
    const holder = {};
    Error.prepareStackTrace = (_, stack) => stack;
    Error.captureStackTrace(holder, captureCallerLocation);
    frames = holder.stack;
  } catch {
    frames = null;
  } finally {
    Error.prepareStackTrace = prevPrepare;
  }

  if (Array.isArray(frames)) {
    for (let i = skipExtra || 0; i < frames.length; i += 1) {
      const f = frames[i];
      if (!f || typeof f.getFileName !== "function") continue;
      let file = f.getFileName();
      if (!file) continue;
      if (file.startsWith("node:") || file.startsWith("bun:") || file === __filename) continue;
      if (file.startsWith("file://")) {
        try {
          file = new URL(file).pathname;
        } catch {}
      }
      let line = f.getLineNumber() || 1;
      let col = f.getColumnNumber() || 1;

      if (typeof moduleMod.findSourceMap === "function") {
        try {
          const sm = moduleMod.findSourceMap(file);
          if (sm && typeof sm.findEntry === "function") {
            const entry = sm.findEntry(Math.max(0, line - 1), Math.max(0, col - 1));
            if (entry && entry.originalSource) {
              let orig = entry.originalSource;
              if (orig.startsWith("file://")) {
                try {
                  orig = new URL(orig).pathname;
                } catch {}
              }
              file = orig;
              line = (entry.originalLine || 0) + 1;
              col = (entry.originalColumn || 0) + 1;
            }
          }
        } catch {}
      }

      return { file, line, col };
    }
  }

  // Fallback for runtimes where CallSite array is unavailable
  const err = new Error();
  const lines = String(err.stack || "").split("\n");
  for (const l of lines) {
    if (l.includes(__filename) || l.includes("node:internal") || l.includes("bun:")) continue;
    const m = l.match(/\(([^():]+):(\d+):(\d+)\)/) || l.match(/at\s+([^():\s]+):(\d+):(\d+)/);
    if (m) {
      return { file: m[1], line: Number(m[2]), col: Number(m[3]) };
    }
  }
  return { file: null, line: null, col: null };
}

const LEVELS = ["log", "info", "warn", "error", "debug", "dir", "table", "trace"];

for (const level of LEVELS) {
  const original = console[level];
  if (typeof original !== "function") continue;
  console[level] = function (...args) {
    if (!inHook) {
      inHook = true;
      try {
        const loc = captureCallerLocation(0);
        const serialized = args.map((a) => serializeValue(a, 0, new WeakSet()));
        enqueueRaw({
          type: "log",
          session_id: sessionId,
          source: sourceKind,
          level,
          file: loc.file,
          line: loc.line,
          col: loc.col,
          preview: formatPreview(serialized),
          args: serialized,
          ts: Date.now(),
        });
      } catch {
        // Never disrupt application execution
      } finally {
        inHook = false;
      }
    }
    return original.apply(this, args);
  };
}

process.on("uncaughtExceptionMonitor", (err) => {
  if (inHook) return;
  inHook = true;
  try {
    const loc = captureCallerLocation(0);
    const serialized = [serializeValue(err, 0, new WeakSet())];
    enqueueRaw({
      type: "error",
      session_id: sessionId,
      source: sourceKind,
      level: "error",
      file: loc.file,
      line: loc.line,
      col: loc.col,
      name: err && err.name ? String(err.name) : "Error",
      message: err && err.message ? String(err.message) : String(err),
      preview: truncateStr(`${err && err.name ? err.name : "Error"}: ${err && err.message ? err.message : err}`, MAX_PREVIEW),
      stack: err && err.stack ? String(err.stack) : "",
      args: serialized,
      ts: Date.now(),
    });
  } catch {
  } finally {
    inHook = false;
  }
});

process.on("unhandledRejection", (reason) => {
  if (inHook) return;
  inHook = true;
  try {
    const err = reason instanceof Error ? reason : new Error(String(reason));
    const serialized = [serializeValue(err, 0, new WeakSet())];
    enqueueRaw({
      type: "error",
      session_id: sessionId,
      source: sourceKind,
      level: "error",
      preview: truncateStr(`UnhandledRejection: ${err.message}`, MAX_PREVIEW),
      name: "UnhandledRejection",
      message: err.message,
      stack: err.stack || "",
      args: serialized,
      ts: Date.now(),
    });
  } catch {
  } finally {
    inHook = false;
  }
});

ensureSocket();
