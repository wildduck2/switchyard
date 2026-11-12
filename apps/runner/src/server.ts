/**
 * The WebSocket server the web app talks to. Listens on 127.0.0.1 unless told otherwise, checks
 * the Host and Origin headers before upgrading, and requires the pairing token before anything
 * else.
 */
import crypto from "node:crypto"
import type { Server, ServerWebSocket } from "bun"

import { nodeOfTerm, PROTOCOL, type ServerMsg } from "@switchyard/kit/protocol"
import { hostOk as hostIn, loopbackHosts } from "./address"
import { closeTunnel, openTunnel, proxyRequest, type Tunnel, tunnelFor, tunnelMessage, underToken } from "./editor-proxy"
import { parseClientMsg } from "./messages"
import { type Sandbox, SandboxError, type Shell } from "./sandbox"

export interface ServerOptions {
  port: number
  /** the address to listen on (default 127.0.0.1) */
  host?: string
  /** PEM files to serve https and wss from */
  tls?: { cert: string; key: string }
  /** whether a request's Host header names this runner (default: its loopback names at `port`) */
  hostOk?: (host: string | null) => boolean
  token: string
  /** extra allowed browser origins besides localhost */
  origins: string[]
  version: string
  /** tear the sandbox down after this long with no app connected (0 = never) */
  idleMinutes: number
}

interface Session {
  origin: string | null
  authed: boolean
  authTimer?: ReturnType<typeof setTimeout>
  /** open terminals by term id */
  shells: Map<string, Shell>
  starting: Set<string>
  /** terminals closed while they were opening: each is closed as soon as it opens */
  closing: Set<string>
  /** input typed while a terminal is still opening */
  pending: Map<string, string[]>
}

/** what a socket carries: the app's own session, or a tunnel to the editor */
type SocketData = Session | { tunnel: Tunnel }
type TunnelSocket = ServerWebSocket<{ tunnel: Tunnel }>

const LOCAL_ORIGIN = /^https?:\/\/(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$/

/** a header's value fit for the runner's log: printable, and not too long */
const printable = (s: string) => s.replace(/[^\x20-\x7e]/g, "?").slice(0, 200)

/** no Origin (a CLI such as verify), a local page, or an origin the learner allowed */
export function originOk(origin: string | null, allowed: string[]): boolean {
  return !origin || LOCAL_ORIGIN.test(origin) || allowed.includes(origin.replace(/\/$/, ""))
}

/**
 * What to tell someone whose app and runner disagree about the protocol.
 *
 * The two numbers say which side is behind, so the message names that side instead of telling
 * everyone to update everything: an old runner has to be restarted, and an app older than the
 * runner is a stale browser tab, which are opposite fixes and only one of them works.
 */
export function protocolAdvice(appProtocol: number): string {
  const fix =
    appProtocol > PROTOCOL ? 'Stop the runner and start it again with "bunx switchyard-runner@latest".' : "Reload the page to get the app this runner expects."
  return `This runner speaks protocol ${PROTOCOL}, the app speaks ${appProtocol}. ${fix}`
}

function sameToken(a: string, b: string) {
  const x = Buffer.from(a)
  const y = Buffer.from(b)
  return x.length === y.length && crypto.timingSafeEqual(x, y)
}

export function startServer(sandbox: Sandbox, opts: ServerOptions, log: (s: string) => void): Server<SocketData> {
  const clients = new Set<ServerWebSocket<Session>>()
  // Enough to cover a whole image prepare, because that output is now the thing a page shows
  // while it waits, and a browser that opens or reloads mid-build should see what has happened
  // rather than the last handful of lines.
  const RECENT_LOGS = 400
  const recentLogs: string[] = []
  let idleTimer: ReturnType<typeof setTimeout> | undefined

  const send = (ws: ServerWebSocket<Session>, m: ServerMsg) => {
    if (ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(m))
  }
  const broadcast = (m: ServerMsg) => {
    for (const ws of clients) send(ws, m)
  }
  sandbox.on("info", (info: typeof sandbox.info) => {
    broadcast({ t: "sandbox", sandbox: info })
    // terminals on nodes that are gone
    for (const ws of clients) {
      for (const [term, shell] of ws.data.shells) {
        if (!info.nodes.some((n) => n.n === nodeOfTerm(term))) {
          ws.data.shells.delete(term)
          shell.close()
        }
      }
    }
  })
  sandbox.on("wanted", (wanted: Record<string, string[]>) => broadcast({ t: "wanted", wanted }))
  // a line every page gets: sent to those connected, and kept for one that connects later
  const remember = (line: string) => {
    recentLogs.push(line)
    if (recentLogs.length > RECENT_LOGS) recentLogs.shift()
    broadcast({ t: "log", line })
  }
  const logLine = (line: string) => {
    log(line)
    remember(line)
  }
  // what the sandbox logs, an image's prepare among it: its own logger has printed it already
  sandbox.on("log", remember)

  const reply = async (ws: ServerWebSocket<Session>, id: number, fn: () => Promise<unknown>) => {
    try {
      send(ws, { t: "result", id, ok: true, data: (await fn()) ?? null })
    } catch (e) {
      const code = e instanceof SandboxError ? e.code : undefined
      send(ws, { t: "result", id, ok: false, error: (e as Error).message, ...(code ? { code } : {}) })
    }
  }

  const startTerm = async (ws: ServerWebSocket<Session>, term: string, node: number, cols: number, rows: number, named?: string) => {
    const s = ws.data
    if (s.shells.has(term) || s.starting.has(term)) return
    s.starting.add(term)
    try {
      const shell = await sandbox.openShell(node, cols, rows, named)
      if (ws.readyState !== WebSocket.OPEN) return shell.close()
      if (s.closing.has(term)) {
        // the app closed it while it opened, and may already be waiting to open another
        shell.close()
        return send(ws, { t: "term.exit", term, code: 0 })
      }
      s.shells.set(term, shell)
      shell.onData((data) => send(ws, { t: "term.data", term, data }))
      shell.onExit((code) => {
        if (s.shells.get(term) === shell) s.shells.delete(term)
        send(ws, { t: "term.exit", term, code })
      })
      for (const d of s.pending.get(term) ?? []) shell.write(d)
    } catch (e) {
      send(ws, { t: "term.data", term, data: `\r\n\x1b[31mCould not open a shell: ${(e as Error).message}\x1b[0m\r\n` })
      send(ws, { t: "term.exit", term, code: 1 })
    } finally {
      s.starting.delete(term)
      s.closing.delete(term)
      s.pending.delete(term)
    }
  }

  const onMessage = (ws: ServerWebSocket<Session>, raw: string | Buffer) => {
    const m = parseClientMsg(raw)
    if (!m) return
    const s = ws.data
    if (!s.authed) {
      if (m.t !== "hello" || !sameToken(m.token, opts.token)) {
        send(ws, { t: "denied", reason: "The pairing code does not match this runner. Copy the code it printed when it started." })
        ws.close(4003, "denied")
        return
      }
      if (m.protocol !== PROTOCOL) {
        send(ws, { t: "denied", reason: protocolAdvice(m.protocol) })
        ws.close(4004, "protocol")
        return
      }
      s.authed = true
      clearTimeout(s.authTimer)
      clients.add(ws)
      clearTimeout(idleTimer)
      log(`App connected (${s.origin ?? "no origin"})`)
      send(ws, { t: "welcome", protocol: PROTOCOL, version: opts.version, profiles: sandbox.profilesInfo(), sandbox: sandbox.info, wanted: sandbox.wanted() })
      for (const line of recentLogs) send(ws, { t: "log", line })
      return
    }

    switch (m.t) {
      case "sandbox.ensure":
        return void reply(ws, m.id, () => sandbox.ensure(m.req, m.replace))
      case "term.start":
        return void startTerm(ws, m.term, m.node, m.cols, m.rows, m.shell)
      case "term.input": {
        const shell = s.shells.get(m.term)
        if (shell) shell.write(m.data)
        else if (s.starting.has(m.term)) s.pending.set(m.term, [...(s.pending.get(m.term) ?? []), m.data])
        return
      }
      case "term.resize":
        return s.shells.get(m.term)?.resize(m.cols, m.rows)
      case "term.close": {
        if (s.starting.has(m.term)) s.closing.add(m.term)
        const shell = s.shells.get(m.term)
        s.shells.delete(m.term)
        return shell?.close()
      }
      case "exec":
        return void reply(ws, m.id, () => sandbox.exec(m.cmd, { node: m.node, timeoutMs: m.timeoutMs }))
      case "write":
        return void reply(ws, m.id, () => sandbox.write(m.path, m.content, { mode: m.mode, node: m.node }))
      case "reset":
        return void reply(ws, m.id, async () => {
          logLine(m.mode === "hard" ? "Recreating the sandbox" : "Resetting the sandbox")
          await sandbox.reset(m.mode)
        })
      case "addons":
        return void reply(ws, m.id, () => sandbox.setAddons(m.profile, m.addons))
    }
  }

  const onClose = (ws: ServerWebSocket<Session>) => {
    const s = ws.data
    clearTimeout(s.authTimer)
    for (const shell of s.shells.values()) shell.close()
    s.shells.clear()
    if (!clients.delete(ws)) return
    log("App disconnected")
    if (!clients.size && opts.idleMinutes > 0) {
      idleTimer = setTimeout(() => {
        logLine(`No app connected for ${opts.idleMinutes} min; removing the sandbox`)
        sandbox.destroy().catch(() => {})
      }, opts.idleMinutes * 60_000)
    }
  }

  const hostOk = opts.hostOk ?? ((host: string | null) => hostIn(host, loopbackHosts(opts.port)))

  return Bun.serve<SocketData>({
    hostname: opts.host ?? "127.0.0.1",
    port: opts.port,
    tls: opts.tls && { cert: Bun.file(opts.tls.cert), key: Bun.file(opts.tls.key) },
    fetch(req, server) {
      const url = new URL(req.url)
      const host = req.headers.get("host")
      const upgrade = req.headers.get("upgrade")?.toLowerCase() === "websocket"
      // VS Code, under its token: the origin check is not for it, since its own page, on the
      // runner's origin, opens these sockets
      const editor = sandbox.info.editor
      if (editor && underToken(url.pathname, editor.token)) {
        if (!hostOk(host)) return new Response("Forbidden", { status: 403 })
        if (!upgrade) return proxyRequest(req, `http://127.0.0.1:${editor.port}`)
        if (server.upgrade(req, { data: { tunnel: tunnelFor(req, `ws://127.0.0.1:${editor.port}`) } })) return undefined
        return new Response("Upgrade failed", { status: 400 })
      }
      if (url.pathname === "/health" && hostOk(host)) {
        return Response.json({ ok: true, name: "switchyard-runner", version: opts.version, protocol: PROTOCOL }, { headers: { "Cache-Control": "no-store" } })
      }
      if (upgrade && url.pathname === "/") {
        const origin = req.headers.get("origin")
        if (!hostOk(host)) {
          const name = printable(host ?? "")
          log(
            `Refused a connection for host ${name || "(none)"}. If that is this machine, start the runner with --url ${opts.tls ? "https" : "http"}://${name}`,
          )
          return new Response("Forbidden", { status: 403 })
        }
        if (!originOk(origin, opts.origins)) {
          log(`Refused a connection from origin ${printable(origin ?? "(none)")}. Allow it with --origin ${printable(origin ?? "")}`)
          return new Response("Forbidden", { status: 403 })
        }
        const data: Session = { origin, authed: false, shells: new Map(), starting: new Set(), closing: new Set(), pending: new Map() }
        if (server.upgrade(req, { data })) return undefined
        return new Response("Upgrade failed", { status: 400 })
      }
      return new Response(null, { status: 404 })
    },
    websocket: {
      maxPayloadLength: 4 * 1024 * 1024,
      open(ws) {
        if ("tunnel" in ws.data) return openTunnel(ws as TunnelSocket)
        const app = ws as ServerWebSocket<Session>
        app.data.authTimer = setTimeout(() => !app.data.authed && app.close(4001, "no hello"), 5000)
      },
      message(ws, m) {
        if ("tunnel" in ws.data) return tunnelMessage(ws as TunnelSocket, m)
        onMessage(ws as ServerWebSocket<Session>, m)
      },
      close(ws, code, reason) {
        if ("tunnel" in ws.data) return closeTunnel(ws as TunnelSocket, code, reason)
        onClose(ws as ServerWebSocket<Session>)
      },
    },
  })
}
