/**
 * Local WebSocket server the web app talks to. Listens on 127.0.0.1 only, checks the
 * Host and Origin headers, and requires the pairing token before anything else.
 */
import crypto from "node:crypto"
import http from "node:http"
import { type WebSocket, WebSocketServer } from "ws"

import { type ClientMsg, PROTOCOL, type ServerMsg } from "../src/learn/engine/protocol"
import type { Sandbox, Shell } from "./sandbox"

export interface ServerOptions {
  port: number
  token: string
  /** extra allowed browser origins besides localhost */
  origins: string[]
  version: string
  /** tear the sandbox down after this long with no app connected (0 = never) */
  idleMinutes: number
}

const LOCAL_ORIGIN = /^https?:\/\/(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$/

function sameToken(a: string, b: string) {
  const x = Buffer.from(a)
  const y = Buffer.from(b)
  return x.length === y.length && crypto.timingSafeEqual(x, y)
}

export function startServer(sandbox: Sandbox, opts: ServerOptions, log: (s: string) => void) {
  const clients = new Set<WebSocket>()
  const recentLogs: string[] = []
  let idleTimer: ReturnType<typeof setTimeout> | undefined

  const broadcast = (m: ServerMsg) => {
    const s = JSON.stringify(m)
    for (const c of clients) if (c.readyState === c.OPEN) c.send(s)
  }
  sandbox.on("info", (sandbox) => broadcast({ t: "sandbox", sandbox }))
  const logLine = (line: string) => {
    log(line)
    recentLogs.push(line)
    if (recentLogs.length > 50) recentLogs.shift()
    broadcast({ t: "log", line })
  }

  const originOk = (origin: string | undefined) => !origin || LOCAL_ORIGIN.test(origin) || opts.origins.includes(origin.replace(/\/$/, ""))
  const hostOk = (host: string | undefined) => !!host && new RegExp(`^(localhost|127\\.0\\.0\\.1|\\[::1\\]):${opts.port}$`).test(host)

  const server = http.createServer((req, res) => {
    // a tiny health endpoint; everything else happens over the WebSocket
    if (req.url === "/health" && hostOk(req.headers.host)) {
      res.writeHead(200, { "Content-Type": "application/json", "Cache-Control": "no-store" })
      res.end(JSON.stringify({ ok: true, name: "switchyard-runner", version: opts.version, protocol: PROTOCOL }))
      return
    }
    res.writeHead(404)
    res.end()
  })

  const wss = new WebSocketServer({ noServer: true, maxPayload: 4 * 1024 * 1024 })
  server.on("upgrade", (req, socket, head) => {
    if (!hostOk(req.headers.host) || !originOk(req.headers.origin)) {
      log(`Refused a connection from origin ${req.headers.origin ?? "(none)"}. Allow it with --origin ${req.headers.origin ?? ""}`)
      socket.write("HTTP/1.1 403 Forbidden\r\nConnection: close\r\n\r\n")
      socket.destroy()
      return
    }
    wss.handleUpgrade(req, socket, head, (ws) => wss.emit("connection", ws, req))
  })

  wss.on("connection", (ws: WebSocket, req: http.IncomingMessage) => {
    let authed = false
    let shell: Shell | null = null
    let shellStarting = false
    const pendingInput: string[] = []
    const send = (m: ServerMsg) => ws.readyState === ws.OPEN && ws.send(JSON.stringify(m))
    const authTimer = setTimeout(() => !authed && ws.close(4001, "no hello"), 5000)

    const reply = async (id: number, fn: () => Promise<unknown>) => {
      try {
        send({ t: "result", id, ok: true, data: (await fn()) ?? null })
      } catch (e) {
        send({ t: "result", id, ok: false, error: (e as Error).message })
      }
    }

    ws.on("message", async (raw) => {
      let m: ClientMsg
      try {
        m = JSON.parse(String(raw)) as ClientMsg
      } catch {
        return
      }
      if (!authed) {
        if (m.t !== "hello" || typeof m.token !== "string" || !sameToken(m.token, opts.token)) {
          send({ t: "denied", reason: "The pairing code does not match this runner. Copy the code it printed when it started." })
          ws.close(4003, "denied")
          return
        }
        if (m.protocol !== PROTOCOL) {
          send({ t: "denied", reason: `This runner speaks protocol ${PROTOCOL}, the app speaks ${m.protocol}. Update the runner.` })
          ws.close(4004, "protocol")
          return
        }
        authed = true
        clearTimeout(authTimer)
        clients.add(ws)
        clearTimeout(idleTimer)
        log(`App connected (${req.headers.origin ?? "no origin"})`)
        send({ t: "welcome", protocol: PROTOCOL, version: opts.version, sandbox: sandbox.info })
        for (const l of recentLogs.slice(-10)) send({ t: "log", line: l })
        sandbox.ensure().catch((e: Error) => logLine(`Sandbox failed to start: ${e.message}`))
        return
      }

      switch (m.t) {
        case "term.start": {
          if (shell || shellStarting) return
          shellStarting = true
          try {
            shell = await sandbox.openShell(m.cols, m.rows)
            shell.on("data", (data: string) => send({ t: "term.data", data }))
            shell.on("exit", (code: number) => {
              shell = null
              send({ t: "term.exit", code })
            })
            for (const d of pendingInput.splice(0)) shell.write(d)
          } catch (e) {
            send({ t: "term.data", data: `\r\n\x1b[31mCould not open a shell: ${(e as Error).message}\x1b[0m\r\n` })
            send({ t: "term.exit", code: 1 })
          } finally {
            shellStarting = false
          }
          return
        }
        case "term.input":
          if (shell) shell.write(m.data)
          else if (shellStarting) pendingInput.push(m.data)
          return
        case "term.resize":
          shell?.resize(m.cols, m.rows)
          return
        case "exec":
          return reply(m.id, () => sandbox.exec(m.cmd, m.timeoutMs))
        case "write":
          return reply(m.id, () => sandbox.write(m.path, m.content, m.mode))
        case "reset":
          return reply(m.id, async () => {
            logLine(m.mode === "hard" ? "Recreating the sandbox" : "Resetting the sandbox")
            await sandbox.reset(m.mode)
          })
      }
    })

    ws.on("close", () => {
      clearTimeout(authTimer)
      shell?.close()
      if (!clients.delete(ws)) return
      log("App disconnected")
      if (!clients.size && opts.idleMinutes > 0) {
        idleTimer = setTimeout(() => {
          logLine(`No app connected for ${opts.idleMinutes} min; removing the sandbox`)
          sandbox.destroy().catch(() => {})
        }, opts.idleMinutes * 60_000)
      }
    })
  })

  return new Promise<http.Server>((resolve, reject) => {
    server.once("error", reject)
    server.listen(opts.port, "127.0.0.1", () => resolve(server))
  })
}
