// SPDX-License-Identifier: GPL-3.0-or-later
// QuickJS prelude for television plugins. It mirrors the desktop prelude
// (compat/ypm_extensions_core/lib/plugins/prelude.dart) but every host call is
// synchronous: a fetch blocks in the host until the response arrives, which
// lets the same interpreter thread run an entire plugin call. The host pumps
// timers from C while no Promise job is ready.
enum TVPluginPrelude {
    static let source = #"""
(() => {
"use strict";
const g = globalThis;
const raw = g.__host;
delete g.__host;

const sync = (op, args) => {
  const r = raw(op, JSON.stringify(args === undefined ? null : args));
  return r === undefined ? undefined : JSON.parse(r);
};

const fmt = (v) => {
  if (typeof v === "string") return v;
  if (v instanceof Error) return v.stack ? `${v.name}: ${v.message}\n${v.stack}` : String(v);
  try { const s = JSON.stringify(v); return s === undefined ? String(v) : s; } catch { return String(v); }
};
const log = (level) => (...a) => {
  try { sync("log", { level, message: a.map(fmt).join(" ") }); } catch {}
};
g.console = Object.freeze({
  log: log("log"), info: log("info"), warn: log("warn"), error: log("error"), debug: log("debug"),
});

// ── base64 ──
const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
g.btoa = (input) => {
  const s = String(input);
  let out = "";
  for (let i = 0; i < s.length; i += 3) {
    const a = s.charCodeAt(i) & 255;
    const b = i + 1 < s.length ? s.charCodeAt(i + 1) & 255 : -1;
    const c = i + 2 < s.length ? s.charCodeAt(i + 2) & 255 : -1;
    out += B64[a >> 2] + B64[((a & 3) << 4) | (b < 0 ? 0 : b >> 4)];
    out += b < 0 ? "=" : B64[((b & 15) << 2) | (c < 0 ? 0 : c >> 6)];
    out += c < 0 ? "=" : B64[c & 63];
  }
  return out;
};
g.atob = (input) => {
  const s = String(input).replace(/[^A-Za-z0-9+/=]/g, "");
  let out = "", buf = 0, bits = 0;
  for (let i = 0; i < s.length; i++) {
    const ch = s[i];
    if (ch === "=") break;
    const v = B64.indexOf(ch);
    if (v < 0) continue;
    buf = (buf << 6) | v; bits += 6;
    if (bits >= 8) { bits -= 8; out += String.fromCharCode((buf >> bits) & 255); }
  }
  return out;
};
const bytesToB64 = (u8) => {
  let s = "";
  for (let i = 0; i < u8.length; i += 0x8000) s += String.fromCharCode.apply(null, u8.subarray(i, i + 0x8000));
  return g.btoa(s);
};
const b64ToBytes = (b64) => {
  const s = g.atob(b64);
  const u8 = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) u8[i] = s.charCodeAt(i);
  return u8;
};
const asBytes = (v) => {
  if (v instanceof Uint8Array) return v;
  if (v instanceof ArrayBuffer) return new Uint8Array(v);
  if (ArrayBuffer.isView(v)) return new Uint8Array(v.buffer, v.byteOffset, v.byteLength);
  throw new TypeError("expected bytes");
};

// ── timers（宿主在 Promise 任务排空后触发）──
const timers = new Map();
let timerSeq = 0;
const addTimer = (fn, ms, args, repeat) => {
  if (typeof fn !== "function") throw new TypeError("callback must be a function");
  const id = ++timerSeq;
  ms = Math.max(0, Number(ms) || 0);
  timers.set(id, { fn, args });
  sync("timer", { id, ms, repeat });
  return id;
};
g.setTimeout = (fn, ms, ...a) => addTimer(fn, ms, a, false);
g.setInterval = (fn, ms, ...a) => addTimer(fn, ms, a, true);
g.clearTimeout = g.clearInterval = (id) => { if (timers.delete(id)) { try { sync("clearTimer", { id }); } catch {} } };

// ── TextEncoder / TextDecoder ──
class TextEncoder {
  get encoding() { return "utf-8"; }
  encode(str = "") {
    str = String(str);
    const out = [];
    for (let i = 0; i < str.length; i++) {
      let c = str.charCodeAt(i);
      if (c >= 0xd800 && c < 0xdc00 && i + 1 < str.length) {
        const d = str.charCodeAt(i + 1);
        if (d >= 0xdc00 && d < 0xe000) { c = 0x10000 + ((c - 0xd800) << 10) + (d - 0xdc00); i++; }
        else c = 0xfffd;
      } else if (c >= 0xd800 && c < 0xe000) c = 0xfffd;
      if (c < 0x80) out.push(c);
      else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 63));
      else if (c < 0x10000) out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
      else out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
    }
    return new Uint8Array(out);
  }
}
class TextDecoder {
  constructor(label = "utf-8") {
    if (!/^utf-?8$/i.test(String(label))) throw new RangeError(`unsupported encoding: ${label}`);
  }
  get encoding() { return "utf-8"; }
  decode(buf) {
    if (buf === undefined) return "";
    const b = asBytes(buf);
    let s = "";
    for (let i = 0; i < b.length;) {
      const c = b[i];
      let cp = 0xfffd, n = 1;
      if (c < 0x80) cp = c;
      else if (c >= 0xc2 && c < 0xe0 && (b[i + 1] & 0xc0) === 0x80) { cp = ((c & 31) << 6) | (b[i + 1] & 63); n = 2; }
      else if (c >= 0xe0 && c < 0xf0 && (b[i + 1] & 0xc0) === 0x80 && (b[i + 2] & 0xc0) === 0x80) {
        cp = ((c & 15) << 12) | ((b[i + 1] & 63) << 6) | (b[i + 2] & 63); n = 3;
        if (cp < 0x800 || (cp >= 0xd800 && cp < 0xe000)) cp = 0xfffd;
      } else if (c >= 0xf0 && c < 0xf5 && (b[i + 1] & 0xc0) === 0x80 && (b[i + 2] & 0xc0) === 0x80 && (b[i + 3] & 0xc0) === 0x80) {
        cp = ((c & 7) << 18) | ((b[i + 1] & 63) << 12) | ((b[i + 2] & 63) << 6) | (b[i + 3] & 63); n = 4;
        if (cp < 0x10000 || cp > 0x10ffff) cp = 0xfffd;
      }
      s += String.fromCodePoint(cp);
      i += n;
    }
    return s;
  }
}
g.TextEncoder = TextEncoder;
g.TextDecoder = TextDecoder;

// ── URL / URLSearchParams ──
const formEncode = (s) => encodeURIComponent(s).replace(/[!'()~]/g, (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase()).replace(/%20/g, "+");
const formDecode = (s) => { s = s.replace(/\+/g, " "); try { return decodeURIComponent(s); } catch { return s; } };
class URLSearchParams {
  constructor(init = "") {
    this._list = [];
    if (init instanceof URLSearchParams) this._list = init._list.map((e) => [...e]);
    else if (Array.isArray(init)) for (const [k, v] of init) this.append(k, v);
    else if (init && typeof init === "object") for (const k of Object.keys(init)) this.append(k, init[k]);
    else this._parse(String(init));
  }
  _parse(s) {
    this._list = [];
    if (s.startsWith("?")) s = s.slice(1);
    for (const part of s.split("&")) {
      if (!part) continue;
      const i = part.indexOf("=");
      this._list.push(i < 0 ? [formDecode(part), ""] : [formDecode(part.slice(0, i)), formDecode(part.slice(i + 1))]);
    }
  }
  _changed() { if (this._url) this._url._search = this._list.length ? "?" + this.toString() : ""; }
  get size() { return this._list.length; }
  append(k, v) { this._list.push([String(k), String(v)]); this._changed(); }
  set(k, v) {
    k = String(k);
    const i = this._list.findIndex((e) => e[0] === k);
    if (i < 0) this._list.push([k, String(v)]);
    else { this._list[i][1] = String(v); this._list = this._list.filter((e, j) => j <= i || e[0] !== k); }
    this._changed();
  }
  get(k) { const e = this._list.find((e) => e[0] === String(k)); return e ? e[1] : null; }
  getAll(k) { return this._list.filter((e) => e[0] === String(k)).map((e) => e[1]); }
  has(k) { return this._list.some((e) => e[0] === String(k)); }
  delete(k) { this._list = this._list.filter((e) => e[0] !== String(k)); this._changed(); }
  sort() { this._list.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0)); this._changed(); }
  forEach(cb, t) { for (const [k, v] of this._list) cb.call(t, v, k, this); }
  *entries() { for (const e of this._list) yield [e[0], e[1]]; }
  *keys() { for (const e of this._list) yield e[0]; }
  *values() { for (const e of this._list) yield e[1]; }
  [Symbol.iterator]() { return this.entries(); }
  toString() { return this._list.map(([k, v]) => formEncode(k) + "=" + formEncode(v)).join("&"); }
}
g.URLSearchParams = URLSearchParams;

const ABS = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/(?:([^:@/?#]*)(?::([^@/?#]*))?@)?(\[[^\]]*\]|[^:/?#]*)(?::(\d*))?([^?#]*)(\?[^#]*)?(#.*)?$/;
const OPAQUE = /^([a-zA-Z][a-zA-Z0-9+.-]*:)([^?#]*)(\?[^#]*)?(#.*)?$/;
const DEFAULT_PORT = { "http:": "80", "https:": "443", "ws:": "80", "wss:": "443" };
const dotSegments = (path) => {
  const out = [];
  for (const seg of path.split("/").slice(1)) {
    if (seg === "..") { if (out.length) out.pop(); }
    else if (seg !== ".") out.push(seg);
  }
  const last = path.split("/").pop();
  if (last === "." || last === "..") out.push("");
  return "/" + out.join("/");
};
class URL {
  constructor(input, base) {
    input = String(input).trim();
    let m = ABS.exec(input);
    if (!m && base !== undefined) {
      const b = base instanceof URL ? base : new URL(base);
      if (input.startsWith("//")) m = ABS.exec(b.protocol + input);
      else {
        let path = b.pathname, search = b.search, hash = "", rest = input;
        const h = rest.indexOf("#");
        if (h >= 0) { hash = rest.slice(h); rest = rest.slice(0, h); }
        if (rest !== "") {
          const q = rest.indexOf("?");
          const p = q >= 0 ? rest.slice(0, q) : rest;
          search = q >= 0 ? rest.slice(q) : "";
          if (p.startsWith("/")) path = p;
          else if (p !== "") path = path.slice(0, path.lastIndexOf("/") + 1) + p;
        }
        m = ABS.exec(b.origin + dotSegments(path) + search + hash);
        if (m) { m[2] = b.username; m[3] = b.password; }
      }
    }
    if (m) {
      this._protocol = m[1].toLowerCase();
      this._username = m[2] || ""; this._password = m[3] || "";
      this._hostname = (m[4] || "").toLowerCase();
      this._port = m[5] && m[5] !== DEFAULT_PORT[this._protocol] ? m[5] : "";
      this._pathname = dotSegments(m[6] || "/");
      this._search = m[7] && m[7] !== "?" ? m[7] : "";
      this._hash = m[8] && m[8] !== "#" ? m[8] : "";
      this._opaque = false;
    } else if ((m = OPAQUE.exec(input)) && base === undefined) {
      this._protocol = m[1].toLowerCase();
      this._username = this._password = this._hostname = this._port = "";
      this._pathname = m[2]; this._search = m[3] || ""; this._hash = m[4] || "";
      this._opaque = true;
    } else throw new TypeError(`Invalid URL: ${input}`);
    this._params = new URLSearchParams(this._search);
    this._params._url = this;
  }
  get protocol() { return this._protocol; }
  set protocol(v) { this._protocol = String(v).replace(/:?$/, ":").toLowerCase(); }
  get username() { return this._username; }
  set username(v) { this._username = String(v); }
  get password() { return this._password; }
  set password(v) { this._password = String(v); }
  get hostname() { return this._hostname; }
  set hostname(v) { this._hostname = String(v).toLowerCase(); }
  get port() { return this._port; }
  set port(v) { v = String(v); this._port = v === DEFAULT_PORT[this._protocol] ? "" : v; }
  get host() { return this._hostname + (this._port ? ":" + this._port : ""); }
  set host(v) { const [h, p = ""] = String(v).split(":"); this.hostname = h; this.port = p; }
  get origin() { return this._opaque ? "null" : this._protocol + "//" + this.host; }
  get pathname() { return this._pathname; }
  set pathname(v) { v = String(v); this._pathname = v.startsWith("/") ? v : "/" + v; }
  get search() { return this._search; }
  set search(v) { v = String(v); this._search = v === "" || v === "?" ? "" : v.startsWith("?") ? v : "?" + v; this._params._parse(this._search); }
  get searchParams() { return this._params; }
  get hash() { return this._hash; }
  set hash(v) { v = String(v); this._hash = v === "" || v === "#" ? "" : v.startsWith("#") ? v : "#" + v; }
  get href() {
    if (this._opaque) return this._protocol + this._pathname + this._search + this._hash;
    const auth = this._username || this._password ? this._username + (this._password ? ":" + this._password : "") + "@" : "";
    return this._protocol + "//" + auth + this.host + this._pathname + this._search + this._hash;
  }
  set href(v) { const u = new URL(v); Object.assign(this, u); this._params._url = this; }
  toString() { return this.href; }
  toJSON() { return this.href; }
  static canParse(u, b) { try { new URL(u, b); return true; } catch { return false; } }
}
g.URL = URL;

// ── AbortController ──
const abortError = (reason) => {
  if (reason !== undefined) return reason;
  const e = new Error("This operation was aborted");
  e.name = "AbortError";
  return e;
};
class AbortSignal {
  constructor() { this.aborted = false; this.reason = undefined; this.onabort = null; this._fns = []; }
  addEventListener(type, fn) { if (type === "abort" && typeof fn === "function") this._fns.push(fn); }
  removeEventListener(type, fn) { this._fns = this._fns.filter((f) => f !== fn); }
  throwIfAborted() { if (this.aborted) throw this.reason; }
  _abort(reason) {
    if (this.aborted) return;
    this.aborted = true;
    this.reason = abortError(reason);
    const ev = { type: "abort", target: this };
    for (const fn of [...this._fns, this.onabort]) if (typeof fn === "function") try { fn.call(this, ev); } catch (e) { console.error(e); }
  }
  static abort(reason) { const s = new AbortSignal(); s._abort(reason); return s; }
  static timeout(ms) {
    const s = new AbortSignal();
    g.setTimeout(() => { const e = new Error("The operation timed out"); e.name = "TimeoutError"; s._abort(e); }, ms);
    return s;
  }
}
class AbortController {
  constructor() { this.signal = new AbortSignal(); }
  abort(reason) { this.signal._abort(reason); }
}
g.AbortSignal = AbortSignal;
g.AbortController = AbortController;

// ── fetch（同步宿主，语义与异步 fetch 一致）──
class Headers {
  constructor(init) {
    this._m = new Map();
    this._cookies = [];
    if (init instanceof Headers) init.forEach((v, k) => this.append(k, v));
    else if (Array.isArray(init)) for (const [k, v] of init) this.append(k, v);
    else if (init && typeof init === "object") for (const k of Object.keys(init)) this.append(k, init[k]);
  }
  append(k, v) {
    k = String(k).toLowerCase(); v = String(v);
    // Foundation can fold multiple Set-Cookie fields. Keep the comma in Expires.
    if (k === "set-cookie") this._cookies.push(...v.split(/,\s*(?=[!#$%&'*+.^_`|~0-9A-Za-z-]+=)/));
    const o = this._m.get(k);
    this._m.set(k, o === undefined ? v : o + ", " + v);
  }
  set(k, v) { k = String(k).toLowerCase(); if (k === "set-cookie") this._cookies = [String(v)]; this._m.set(k, String(v)); }
  get(k) { const v = this._m.get(String(k).toLowerCase()); return v === undefined ? null : v; }
  getSetCookie() { return [...this._cookies]; }
  has(k) { return this._m.has(String(k).toLowerCase()); }
  delete(k) { k = String(k).toLowerCase(); if (k === "set-cookie") this._cookies = []; this._m.delete(k); }
  forEach(cb, t) { for (const [k, v] of this._m) cb.call(t, v, k, this); }
  entries() { return this._m.entries(); }
  keys() { return this._m.keys(); }
  values() { return this._m.values(); }
  [Symbol.iterator]() { return this._m.entries(); }
}
g.Headers = Headers;

class Response {
  constructor(meta) {
    this.status = meta.status;
    this.statusText = meta.statusText || "";
    this.ok = meta.status >= 200 && meta.status < 300;
    this.url = meta.url || "";
    this.redirected = !!meta.redirected;
    this.headers = new Headers();
    for (const [k, v] of meta.headers || []) this.headers.append(k, v);
    this._body = meta.body || "";
    this.bodyUsed = false;
  }
  _take() {
    if (this.bodyUsed) throw new TypeError("Body has already been consumed");
    this.bodyUsed = true;
    return b64ToBytes(this._body);
  }
  text() {
    try { return Promise.resolve(new TextDecoder().decode(this._take())); } catch (e) { return Promise.reject(e); }
  }
  json() {
    try { return Promise.resolve(JSON.parse(new TextDecoder().decode(this._take()))); } catch (e) { return Promise.reject(e); }
  }
  bytes() {
    try { return Promise.resolve(this._take()); } catch (e) { return Promise.reject(e); }
  }
  arrayBuffer() {
    try { return Promise.resolve(this._take().buffer); } catch (e) { return Promise.reject(e); }
  }
  clone() { throw new TypeError("Response.clone is not supported"); }
}
g.Response = Response;

g.fetch = (input, init = {}) => {
  try {
    const url = input instanceof URL ? input.href : typeof input === "string" ? input : String(input && input.url || input);
    const method = String(init.method || "GET").toUpperCase();
    const headers = new Headers(init.headers);
    let body = init.body, bodyBase64;
    if (body === undefined || body === null) body = undefined;
    else if (body instanceof URLSearchParams) {
      if (!headers.has("content-type")) headers.set("content-type", "application/x-www-form-urlencoded;charset=UTF-8");
      body = body.toString();
    } else if (body instanceof ArrayBuffer || ArrayBuffer.isView(body)) {
      bodyBase64 = bytesToB64(asBytes(body)); body = undefined;
    } else if (typeof body !== "string") body = String(body);
    const signal = init.signal;
    if (signal && signal.aborted) return Promise.reject(signal.reason);
    const meta = sync("fetch", {
      url, method, headers: [...headers], body, bodyBase64,
      redirect: init.redirect === "manual" || init.redirect === "error" ? init.redirect : "follow",
    });
    if (meta && meta.error) {
      const e = new Error(String(meta.error));
      if (meta.code) e.code = String(meta.code);
      return Promise.reject(e);
    }
    return Promise.resolve(new Response(meta));
  } catch (e) {
    return Promise.reject(e);
  }
};

// ── host ──
const info = sync("info");
const unsupported = (name) => () => {
  const e = new Error(`host.${name} is not supported on Apple TV`);
  e.code = "unsupported";
  throw e;
};
const hostObject = Object.freeze({
  platform: "tvos",
  arch: info.arch || "arm64",
  dir: info.dir || "",
  dataDir: info.dataDir || "",
  pid: info.pid || 0,
  storage: Object.freeze({
    get: (key) => sync("storage.get", { key: String(key) }),
    set: (key, value) => { sync("storage.set", { key: String(key), value: value === undefined ? null : value }); },
    remove: (key) => { sync("storage.remove", { key: String(key) }); },
  }),
  cache: Object.freeze({
    invalidate: (paths) => {
      let out;
      if (paths === undefined) out = null;
      else if (typeof paths === "string") out = [paths];
      else if (Array.isArray(paths) && paths.every((x) => typeof x === "string")) out = [...paths];
      else throw new TypeError("host.cache.invalidate expects no argument, a string, or an array of strings");
      sync("cache.invalidate", { paths: out });
    },
  }),
  files: Object.freeze({
    write: (name, data) => sync("files.write", typeof data === "string"
      ? { name: String(name), text: data }
      : { name: String(name), base64: bytesToB64(asBytes(data)) }),
    read: (name) => { const b = sync("files.read", { name: String(name) }); return typeof b === "string" ? b64ToBytes(b) : null; },
    readText: (name) => { const t = sync("files.read", { name: String(name), as: "text" }); return typeof t === "string" ? t : null; },
    url: (name) => sync("files.url", { name: String(name) }) ?? null,
    remove: (name) => { sync("files.remove", { name: String(name) }); },
  }),
  language: () => "zh-CN",
  t: (text) => String(text),
  setting: (key) => { const v = sync("setting", { key: String(key) }); return v === null ? undefined : v; },
  openURL: (url) => { try { sync("openURL", { url: String(url) }); } catch {} },
  player: Object.freeze({
    current: () => Promise.resolve(sync("player.current", {})),
    lyrics: () => Promise.resolve(null),
    control: (action, arg) => {
      try { return Promise.resolve(sync("player.control", { action: String(action || ""), arg })); }
      catch (e) { return Promise.reject(e); }
    },
    play: () => hostObject.player.control("play"),
    pause: () => hostObject.player.control("pause"),
    queue: () => Promise.resolve(sync("player.queue", {})),
  }),
  ui: Object.freeze({
    toast: (text) => { try { sync("ui.toast", { text: String(text) }); } catch {} },
    dialog: (options) => Promise.resolve(true),
    registerHomeCards: () => Promise.resolve(),
    registerMenuActions: () => Promise.resolve(),
    setNowPlayingBanner: () => Promise.resolve(),
  }),
  theme: Object.freeze({
    getTokens: () => Promise.resolve({}),
    setOverrides: () => Promise.resolve(),
  }),
  crypto: Object.freeze({
    md5: (text) => sync("md5", { text: String(text) }),
    aesEcbEncrypt: (key, text) => sync("aesEcbEncrypt", { key: String(key), text: String(text) }),
  }),
  signInPrompt: (args) => sync("signInPrompt", args || {}),
  waitForRedirect: unsupported("waitForRedirect"),
  webSignIn: () => Promise.reject(Object.assign(new Error("Sign-in windows are not available on Apple TV"), { code: "unsupported" })),
  spawn: unsupported("spawn"),
  ipc: Object.freeze({ connect: () => Promise.reject(Object.assign(new Error("IPC is not available on Apple TV"), { code: "unsupported" })) }),
  removeDataDir: unsupported("removeDataDir"),
});
g.host = hostObject;

// ── 宿主驱动入口 ──
const fire = (id) => {
  const t = timers.get(id);
  if (!t) return;
  try { t.fn.apply(undefined, t.args); } catch (e) { console.error(e); }
};
g.__tvResult = (s) => { raw("result", String(s)); };
Object.defineProperty(g, "__tv", { value: Object.freeze({ fire }) });
})();
"""#
}
