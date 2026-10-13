"use strict"
/**
 * The gate in front of VS Code in node 1, and the only way in: port 8090.
 *
 * openvscode-server takes its connection token from a query (?tkn=) once and from a cookie
 * after that. The site frames the editor from another site, and a frame from another site does
 * not send its cookies, so that cookie never comes back. The gate keeps the token in the path
 * instead, http://127.0.0.1:<port>/<token>/, checks it on every request and every WebSocket,
 * and hands VS Code the cookie itself. VS Code takes its base path from x-forwarded-prefix, so
 * every address it makes keeps the token.
 *
 * The workbench in such a frame cannot read that cookie either, and its own connections to the
 * server carry the token only when its page's configuration names it, so the gate writes it into
 * the page as `connectionToken`.
 *
 * VS Code runs in the learner's browser, which draws it with the browser's own fonts. The editor's
 * font is the one VS Code uses on the browser's system, and JetBrains Mono where it has none of
 * them, so the gate serves JetBrains Mono's four faces from the node, at
 * /<token>/switchyard/fonts/, and names them in the workbench page.
 *
 * The token never reaches a log: the gate prints <token> in its place, in its own lines and
 * in VS Code's.
 */
const crypto = require("node:crypto")
const fs = require("node:fs")
const http = require("node:http")
const net = require("node:net")
const path = require("node:path")
const { spawn } = require("node:child_process")

const TOKEN_FILE = "/etc/switchyard/editor-token"
const COOKIE = "vscode-tkn"
const UPSTREAM = { host: "127.0.0.1", port: 8091 }
const PORT = 8090
/**
 * VS Code's server, run as its launcher bin/openvscode-server runs it, as the learner with the
 * learner's groups, docker among them, which spawn's uid and gid alone would drop. The launcher is
 * a shell script that starts node without exec, so a TERM sent to it ends the script alone and VS
 * Code stays, holding its port: the gate runs node itself, through setpriv, which execs it, so the
 * TERM reaches it
 */
const VSCODE = {
  command: "/usr/bin/setpriv",
  args: [
    ...["--reuid", "learner", "--regid", "learner", "--init-groups"],
    "/opt/openvscode-server/node",
    "/opt/openvscode-server/out/server-main.js",
    ...["--host", UPSTREAM.host, "--port", String(UPSTREAM.port)],
    ...["--connection-token-file", TOKEN_FILE, "--extensions-dir", "/opt/vscode-extensions", "--default-folder", "/home/learner/lab"],
    ...["--disable-workspace-trust", "--telemetry-level", "off"],
  ],
  /** what a login as the learner sets */
  env: { HOME: "/home/learner", USER: "learner", LOGNAME: "learner", SHELL: "/usr/bin/zsh" },
}
/** the editor's font, from the node's fonts-jetbrains-mono: the faces the page names, and nothing else */
const FONTS = "/usr/share/fonts/truetype/jetbrains-mono"
const FACES = [
  { file: "JetBrainsMono-Regular.ttf", weight: 400, style: "normal" },
  { file: "JetBrainsMono-Bold.ttf", weight: 700, style: "normal" },
  { file: "JetBrainsMono-Italic.ttf", weight: 400, style: "italic" },
  { file: "JetBrainsMono-BoldItalic.ttf", weight: 700, style: "italic" },
]
/** where the gate serves them, below /<token>; the page names them relative to itself */
const FONT_PATH = "/switchyard/fonts/"
/** hop-by-hop headers, which a proxy never passes on */
const HOP = new Set([
  "connection",
  "keep-alive",
  "proxy-connection",
  "transfer-encoding",
  "upgrade",
  "te",
  "trailer",
  "proxy-authenticate",
  "proxy-authorization",
])

/** what follows /<token> in `url`: "" or "?…" for the token alone, "/…" below it, null for any other address */
function strip(url, token) {
  if (!url.startsWith("/")) return null
  const end = url.slice(1).search(/[/?]/)
  const first = Buffer.from(end < 0 ? url.slice(1) : url.slice(1, end + 1))
  const want = Buffer.from(token)
  if (first.length !== want.length || !crypto.timingSafeEqual(first, want)) return null
  return end < 0 ? "" : url.slice(end + 1)
}

/** the headers VS Code gets: no hop-by-hop or forwarding headers, the token as its cookie, and the base path */
function forward(headers, token) {
  const out = {}
  for (const [k, v] of Object.entries(headers)) {
    if (HOP.has(k) || k === "cookie" || k === "forwarded" || k === "x-original-host" || k.startsWith("x-forwarded-")) continue
    out[k] = v
  }
  const cookies = String(headers.cookie ?? "")
    .split(";")
    .map((c) => c.trim())
    .filter((c) => c && !c.startsWith(`${COOKIE}=`))
  out.cookie = [...cookies, `${COOKIE}=${token}`].join("; ")
  out["x-forwarded-prefix"] = `/${token}`
  return out
}

/** the headers the browser gets: no hop-by-hop headers, and never the token as a cookie */
function respond(headers) {
  const out = {}
  for (const [k, v] of Object.entries(headers)) {
    if (HOP.has(k)) continue
    if (k === "set-cookie") {
      const keep = (Array.isArray(v) ? v : [v]).filter((c) => !c.trim().startsWith(`${COOKIE}=`))
      if (keep.length) out[k] = keep
      continue
    }
    out[k] = v
  }
  return out
}

/**
 * the workbench page with `connectionToken` in its configuration, the JSON VS Code writes into an
 * attribute with &quot; for each "
 */
function withToken(html, token) {
  return html.replace(/(<meta id="vscode-workbench-web-configuration" data-settings=")([^"]*)(")/, (_, open, json, close) => {
    const settings = { ...JSON.parse(json.replace(/&quot;/g, '"')), connectionToken: token }
    return `${open}${JSON.stringify(settings).replace(/"/g, "&quot;")}${close}`
  })
}

/**
 * the workbench page with the editor's font: a face for each file the gate serves, which the
 * editor and the terminal name in their settings. The workbench keeps VS Code's own font, the
 * system's, as a desktop VS Code does
 */
function withFont(html) {
  const faces = FACES.map((f) =>
    [
      '@font-face{font-family:"JetBrains Mono"',
      `src:url("switchyard/fonts/${f.file}") format("truetype")`,
      `font-weight:${f.weight}`,
      `font-style:${f.style}`,
      "font-display:swap}",
    ].join(";"),
  ).join("")
  const preload = `<link rel="preload" href="switchyard/fonts/${FACES[0].file}" as="font" type="font/ttf" crossorigin>`
  return html.replace("</head>", `${preload}<style id="switchyard-font">${faces}</style></head>`)
}

/**
 * the workbench page with the explorer's files at 15 px, where VS Code's 13 read as small beside
 * code at 16, and a browser has no setting for it. VS Code places the explorer's rows 22 px apart,
 * which 15 px fits with its icons; at 16 an icon meets its name
 */
function withExplorer(html) {
  return html.replace("</head>", '<style id="switchyard-explorer">.explorer-folders-view .monaco-list-row{font-size:15px}</style></head>')
}

/** an HTTP server that lets through to VS Code only what is under /<token>/ */
function createGate({ token, upstream, fonts = FONTS }) {
  // where the workbench has loaded since this gate started: a tab, and a frame, whose storage is its own
  const cleared = new Set()
  const server = http.createServer((req, res) => {
    const send = (status, body, headers = {}) => {
      res.writeHead(status, { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store", ...headers })
      res.end(body)
    }
    const rest = strip(req.url ?? "", token)
    if (rest === null) return send(403, "Forbidden\n")
    if (rest === "" || rest.startsWith("?")) return send(302, "", { location: `/${token}/${rest}` })
    // the page's font, from the node's own files: only the faces it names, and never through VS Code
    if (rest.startsWith(FONT_PATH)) {
      const face = FACES.find((f) => f.file === rest.slice(FONT_PATH.length).split("?")[0])
      if (req.method !== "GET" || !face) return send(404, "Not found\n")
      return fs.readFile(path.join(fonts, face.file), (err, data) => {
        if (err) return send(404, "Not found\n")
        res.writeHead(200, { "content-type": "font/ttf", "content-length": String(data.length), "cache-control": "max-age=86400" })
        res.end(data)
      })
    }
    const dest = String(req.headers["sec-fetch-dest"] ?? "document")
    if (req.method === "GET" && (rest === "/" || rest.startsWith("/?")) && (dest === "document" || dest === "iframe") && !cleared.has(dest)) {
      // a new node 1 is a new machine: what the browser kept of the last one's editor (open files, views, state) goes first
      cleared.add(dest)
      return send(200, "<!doctype html><script>location.reload()</script>\n", { "content-type": "text/html; charset=utf-8", "clear-site-data": '"storage"' })
    }
    const page = req.method === "GET" && (rest === "/" || rest.startsWith("/?"))
    const headers = forward(req.headers, token)
    // the workbench page is edited on its way, so it comes as plain bytes
    if (page) headers["accept-encoding"] = "identity"
    const up = http.request({ ...upstream, method: req.method, path: rest, headers }, (r) => {
      if (!page || !String(r.headers["content-type"] ?? "").startsWith("text/html")) {
        res.writeHead(r.statusCode ?? 502, respond(r.headers))
        return r.pipe(res)
      }
      const chunks = []
      r.on("data", (c) => chunks.push(c))
      r.on("end", () => {
        const body = Buffer.from(withExplorer(withFont(withToken(Buffer.concat(chunks).toString("utf8"), token))))
        res.writeHead(r.statusCode ?? 502, { ...respond(r.headers), "content-length": String(body.length) })
        res.end(body)
      })
      r.on("error", () => res.destroy())
    })
    up.on("error", () => {
      if (res.headersSent) return res.destroy()
      send(502, '<!doctype html><meta http-equiv="refresh" content="1"><p>The editor is starting…</p>\n', { "content-type": "text/html; charset=utf-8" })
    })
    req.pipe(up)
  })
  server.on("upgrade", (req, socket, head) => {
    const rest = strip(req.url ?? "", token)
    if (rest === null || !rest.startsWith("/")) {
      socket.end("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
      return
    }
    const up = net.connect(upstream.port, upstream.host, () => {
      const headers = { ...forward(req.headers, token), connection: "Upgrade", upgrade: String(req.headers.upgrade ?? "websocket") }
      const lines = Object.entries(headers).flatMap(([k, v]) => (Array.isArray(v) ? v : [v]).map((x) => `${k}: ${x}`))
      up.write(`${req.method} ${rest} HTTP/1.1\r\n${lines.join("\r\n")}\r\n\r\n`)
      if (head?.length) up.write(head)
      up.pipe(socket)
      socket.pipe(up)
    })
    const end = () => {
      up.destroy()
      socket.destroy()
    }
    up.on("error", end)
    up.on("close", end)
    socket.on("error", end)
    socket.on("close", end)
  })
  return server
}

/** `text` with <token> in the token's place */
const redact = (text, token) => text.split(token).join("<token>")

/** copy a stream to another a line at a time, the token taken out */
function pipeRedacted(from, to, token) {
  let rest = ""
  from.setEncoding("utf8")
  from.on("data", (d) => {
    rest += d
    const lines = rest.split("\n")
    rest = lines.pop() ?? ""
    for (const l of lines) to.write(`${redact(l, token)}\n`)
  })
  from.on("end", () => {
    if (rest) to.write(`${redact(rest, token)}\n`)
  })
}

function main() {
  const token = fs.readFileSync(TOKEN_FILE, "utf8").trim()
  if (!/^[A-Za-z0-9_-]{32}$/.test(token)) {
    console.error(`sandbox-editor: ${TOKEN_FILE} holds no token`)
    process.exit(1)
  }
  const code = spawn(VSCODE.command, VSCODE.args, { stdio: ["ignore", "pipe", "pipe"], env: { ...process.env, ...VSCODE.env } })
  pipeRedacted(code.stdout, process.stdout, token)
  pipeRedacted(code.stderr, process.stderr, token)
  code.on("exit", (status, signal) => process.exit(status ?? (signal ? 1 : 0)))
  for (const sig of ["SIGTERM", "SIGINT"]) process.on(sig, () => code.kill("SIGTERM"))
  const server = createGate({ token, upstream: UPSTREAM })
  server.on("error", (e) => {
    console.error(`sandbox-editor: ${e.message}`)
    code.kill("SIGTERM")
    process.exit(1)
  })
  server.listen(PORT, "0.0.0.0", () => console.log(`sandbox-editor: the gate listens on ${PORT}`))
}

module.exports = { createGate, strip, forward, respond, redact, withToken, withFont, withExplorer, vscode: VSCODE }
if (require.main === module) main()
