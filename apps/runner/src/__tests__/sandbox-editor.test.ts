import { afterAll, beforeAll, describe, expect, it } from "bun:test"
import fs from "node:fs"
import http from "node:http"
import { createRequire } from "node:module"
import net from "node:net"
import os from "node:os"
import path from "node:path"

interface Gate {
  createGate(o: { token: string; upstream: { host: string; port: number }; fonts?: string }): http.Server
  redact(text: string, token: string): string
  vscode: { command: string; args: string[]; env: Record<string, string> }
}
const gate = createRequire(import.meta.url)("../../../../sandboxes/linux/files/usr/local/lib/sandbox/sandbox-editor.cjs") as Gate

const TOKEN = "t0K3n_-".repeat(5).slice(0, 32)
/** what VS Code was asked, in order */
const seen: { url: string; headers: http.IncomingHttpHeaders }[] = []
const upstream = http.createServer((req, res) => {
  seen.push({ url: req.url ?? "", headers: req.headers })
  res.writeHead(200, { "content-type": "text/plain", "set-cookie": [`vscode-tkn=${TOKEN}; Path=/`, "vscode.nls.locale=en; Path=/"] })
  res.end("vscode")
})
upstream.on("upgrade", (req, socket) => {
  seen.push({ url: req.url ?? "", headers: req.headers })
  socket.end("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
})
let server: http.Server
let port = 0

const listen = (s: http.Server | net.Server) => new Promise<number>((r) => s.listen(0, "127.0.0.1", () => r((s.address() as net.AddressInfo).port)))

beforeAll(async () => {
  const up = await listen(upstream)
  server = gate.createGate({ token: TOKEN, upstream: { host: "127.0.0.1", port: up } })
  port = await listen(server)
})
afterAll(() => {
  server.close()
  upstream.close()
})

/** a GET, as a page's script makes it unless `sec-fetch-dest` says otherwise */
function get(p: string, headers: Record<string, string> = {}, to = port) {
  return new Promise<{ status: number; headers: http.IncomingHttpHeaders; body: string }>((resolve, reject) => {
    const req = http.request({ host: "127.0.0.1", port: to, path: p, headers: { "sec-fetch-dest": "empty", ...headers } }, (res) => {
      let body = ""
      res.setEncoding("utf8")
      res.on("data", (d) => (body += d))
      res.on("end", () => resolve({ status: res.statusCode ?? 0, headers: res.headers, body }))
    })
    req.on("error", reject)
    req.end()
  })
}

/** a WebSocket handshake on a raw socket: the gate's answer, up to its close */
function upgrade(p: string) {
  return new Promise<string>((resolve, reject) => {
    const s = net.connect(port, "127.0.0.1", () =>
      s.write(
        `GET ${p} HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n`,
      ),
    )
    let got = ""
    s.setEncoding("utf8")
    s.on("data", (d) => (got += d))
    s.on("close", () => resolve(got))
    s.on("error", reject)
  })
}

describe("the editor's gate", () => {
  it("refuses every address but the token's, and never asks VS Code", async () => {
    seen.length = 0
    for (const p of ["/", "/x/", `/${TOKEN.slice(0, -1)}/`, `/${TOKEN}x/`, `/x${TOKEN}/`, `/x/${TOKEN}/`, `//${TOKEN}/`])
      expect((await get(p)).status).toBe(403)
    expect(seen).toEqual([])
  })

  it("sends the token without its slash on to the workbench, the query kept", async () => {
    const bare = await get(`/${TOKEN}`)
    expect(bare.status).toBe(302)
    expect(bare.headers.location).toBe(`/${TOKEN}/`)
    const folder = await get(`/${TOKEN}?folder=/root/lab/a`)
    expect(folder.status).toBe(302)
    expect(folder.headers.location).toBe(`/${TOKEN}/?folder=/root/lab/a`)
  })

  it("clears what the browser kept of an earlier node 1, once for a tab and once for a frame", async () => {
    for (const dest of ["document", "iframe"]) {
      const first = await get(`/${TOKEN}/?folder=/root/lab`, { "sec-fetch-dest": dest })
      expect(first.headers["clear-site-data"]).toBe('"storage"')
      expect(first.headers["cache-control"]).toBe("no-store")
      expect(first.body).toContain("location.reload()")
      expect((await get(`/${TOKEN}/?folder=/root/lab`, { "sec-fetch-dest": dest })).body).toBe("vscode")
    }
  })

  it("hands VS Code the token as its cookie and the base path, and nothing that names another host", async () => {
    seen.length = 0
    const r = await get(`/${TOKEN}/static/x.js?v=1`, {
      cookie: "vscode.nls.locale=en",
      "x-forwarded-host": "elsewhere.example",
      forwarded: "host=elsewhere.example",
      "x-original-host": "elsewhere.example",
    })
    expect(r.status).toBe(200)
    expect(seen[0]?.url).toBe("/static/x.js?v=1")
    expect(seen[0]?.headers.cookie).toBe(`vscode.nls.locale=en; vscode-tkn=${TOKEN}`)
    expect(seen[0]?.headers["x-forwarded-prefix"]).toBe(`/${TOKEN}`)
    expect(seen[0]?.headers.host).toBe(`127.0.0.1:${port}`)
    for (const h of ["x-forwarded-host", "forwarded", "x-original-host"]) expect(seen[0]?.headers[h]).toBeUndefined()
    // the browser never gets the token as a cookie
    expect(r.headers["set-cookie"]).toEqual(["vscode.nls.locale=en; Path=/"])
  })

  it("lets a WebSocket through with the token only", async () => {
    seen.length = 0
    expect(await upgrade("/x/socket")).toStartWith("HTTP/1.1 403")
    expect(seen).toEqual([])
    expect(await upgrade(`/${TOKEN}/socket?reconnectionToken=r`)).toStartWith("HTTP/1.1 101")
    expect(seen[0]?.url).toBe("/socket?reconnectionToken=r")
    expect(seen[0]?.headers.cookie).toBe(`vscode-tkn=${TOKEN}`)
  })

  it("says the editor is starting while VS Code does not answer yet", async () => {
    const gone = net.createServer()
    const dead = await listen(gone)
    gone.close()
    const early = gate.createGate({ token: TOKEN, upstream: { host: "127.0.0.1", port: dead } })
    const at = await listen(early)
    try {
      const r = await get(`/${TOKEN}/static/x.js`, {}, at)
      expect(r.status).toBe(502)
      expect(r.body).toContain('http-equiv="refresh"')
    } finally {
      early.close()
    }
  })

  it("takes the token out of every line it logs", () => {
    expect(gate.redact(`GET /${TOKEN}/x for ${TOKEN}`, TOKEN)).toBe("GET /<token>/x for <token>")
  })

  // VS Code's launcher is a shell script that runs node without exec: a TERM to it ended the script
  // and left VS Code holding 8091, so every restart added a VS Code that could not listen
  it("runs VS Code's node itself, as the learner with the learner's groups, which a stop ends, not the launcher script", () => {
    expect(gate.vscode.command).toBe("/usr/bin/setpriv")
    expect(gate.vscode.args.slice(0, 7)).toEqual([
      "--reuid",
      "learner",
      "--regid",
      "learner",
      "--init-groups",
      "/opt/openvscode-server/node",
      "/opt/openvscode-server/out/server-main.js",
    ])
    expect(gate.vscode.env).toEqual({ HOME: "/home/learner", USER: "learner", LOGNAME: "learner", SHELL: "/usr/bin/zsh" })
    expect(gate.vscode.args).toContain("--connection-token-file")
    expect(gate.vscode.args.join(" ")).toContain("--host 127.0.0.1 --port 8091")
    expect(gate.vscode.args.join(" ")).toContain("--default-folder /home/learner/lab")
  })
})

describe("the workbench page", () => {
  /** the page as openvscode-server writes it: its configuration as JSON in an attribute, with &quot; for " */
  const page = (settings: object) =>
    `<!doctype html><html><head><meta id="vscode-workbench-web-configuration" data-settings="${JSON.stringify(settings).replace(/"/g, "&quot;")}"></head><body></body></html>`
  const SETTINGS = { folderUri: { scheme: "vscode-remote", path: "/root/lab" }, productConfiguration: { nameShort: "code" } }
  /** what VS Code was asked for its page, with the headers it got */
  const asked: http.IncomingHttpHeaders[] = []
  /** every address VS Code was asked for */
  const urls: string[] = []
  const vscode = http.createServer((req, res) => {
    urls.push(req.url ?? "")
    if (req.url === "/" || req.url?.startsWith("/?")) {
      asked.push(req.headers)
      res.writeHead(200, { "content-type": "text/html; charset=utf-8" })
      return res.end(page(SETTINGS))
    }
    res.writeHead(200, { "content-type": "text/plain" })
    res.end("vscode")
  })
  let front: http.Server
  let at = 0
  let fonts = ""
  beforeAll(async () => {
    fonts = fs.mkdtempSync(path.join(os.tmpdir(), "sy-fonts-"))
    fs.writeFileSync(path.join(fonts, "JetBrainsMono-Bold.ttf"), "bold")
    fs.writeFileSync(path.join(fonts, "other.ttf"), "other")
    const up = await listen(vscode)
    front = gate.createGate({ token: TOKEN, upstream: { host: "127.0.0.1", port: up }, fonts })
    at = await listen(front)
  })
  afterAll(() => {
    front.close()
    vscode.close()
    fs.rmSync(fonts, { recursive: true })
  })

  it("hands the workbench its connection token, which a frame from another site gets no cookie for", async () => {
    const r = await get(`/${TOKEN}/?folder=/root/lab`, { "accept-encoding": "gzip, br" }, at)
    expect(r.status).toBe(200)
    const attr = r.body.match(/<meta id="vscode-workbench-web-configuration" data-settings="([^"]*)">/)?.[1] ?? ""
    expect(JSON.parse(attr.replace(/&quot;/g, '"'))).toEqual({ ...SETTINGS, connectionToken: TOKEN })
    expect(Number(r.headers["content-length"])).toBe(Buffer.byteLength(r.body))
    // asked for plain bytes, which the gate can edit
    expect(asked.at(-1)?.["accept-encoding"]).toBe("identity")
  })

  it("passes every other answer through as it came", async () => {
    const r = await get(`/${TOKEN}/static/out/x.js`, { "accept-encoding": "gzip" }, at)
    expect(r.body).toBe("vscode")
  })

  it("names the editor's font in the page, its four faces from the gate, and leaves the workbench in VS Code's own", async () => {
    const r = await get(`/${TOKEN}/?folder=/root/lab`, {}, at)
    const head = r.body.slice(0, r.body.indexOf("</head>"))
    expect(head).toContain('<link rel="preload" href="switchyard/fonts/JetBrainsMono-Regular.ttf" as="font" type="font/ttf" crossorigin>')
    for (const [face, weight, style] of [
      ["Regular", 400, "normal"],
      ["Bold", 700, "normal"],
      ["Italic", 400, "italic"],
      ["BoldItalic", 700, "italic"],
    ])
      expect(head).toContain(
        `@font-face{font-family:"JetBrains Mono";src:url("switchyard/fonts/JetBrainsMono-${face}.ttf") format("truetype");font-weight:${weight};font-style:${style};font-display:swap}`,
      )
    expect(head).not.toContain(".monaco-workbench")
    expect(Number(r.headers["content-length"])).toBe(Buffer.byteLength(r.body))
  })

  it("draws the explorer's files at 15 px, in the rows VS Code keeps 22 px apart", async () => {
    const r = await get(`/${TOKEN}/?folder=/root/lab`, {}, at)
    const head = r.body.slice(0, r.body.indexOf("</head>"))
    expect(head).toContain('<style id="switchyard-explorer">.explorer-folders-view .monaco-list-row{font-size:15px}</style>')
    expect(Number(r.headers["content-length"])).toBe(Buffer.byteLength(r.body))
  })

  it("serves the font's faces from the node, nothing else under their address, and never asks VS Code for them", async () => {
    urls.length = 0
    const bold = await get(`/${TOKEN}/switchyard/fonts/JetBrainsMono-Bold.ttf?v=1`, {}, at)
    expect(bold.status).toBe(200)
    expect(bold.headers["content-type"]).toBe("font/ttf")
    expect(bold.body).toBe("bold")
    // a face the node lacks, a file that is not a face, a way out of the folder, and the folder itself
    for (const p of ["JetBrainsMono-Regular.ttf", "other.ttf", "../fonts/JetBrainsMono-Bold.ttf", ""])
      expect(`${p} ${(await get(`/${TOKEN}/switchyard/fonts/${p}`, {}, at)).status}`).toBe(`${p} 404`)
    expect((await get("/x/switchyard/fonts/JetBrainsMono-Bold.ttf", {}, at)).status).toBe(403)
    expect(urls).toEqual([])
  })
})
