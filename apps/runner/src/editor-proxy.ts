/**
 * VS Code through the runner. The gate in front of VS Code is published on this machine's
 * 127.0.0.1 only, so the runner passes everything under /<editor token>/ on to it, and a page on
 * another machine reaches the editor at the runner's own address.
 *
 * Host is kept as the browser sent it. VS Code makes the address its page connects back to from
 * Host, and the gate drops x-forwarded-host, so a kept Host brings the page back to the runner.
 */
import crypto from "node:crypto"
import type { ServerWebSocket } from "bun"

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

/** whether `pathname` is /<token> or below it, the token compared in constant time */
export function underToken(pathname: string, token: string | undefined): boolean {
  if (!token) return false
  const end = pathname.indexOf("/", 1)
  const first = Buffer.from(end < 0 ? pathname.slice(1) : pathname.slice(1, end))
  const want = Buffer.from(token)
  return first.length === want.length && crypto.timingSafeEqual(first, want)
}

/** `headers` without hop-by-hop ones, nor those `drop` names */
function passed(headers: Headers, drop: (name: string) => boolean = () => false): Headers {
  const out = new Headers()
  headers.forEach((value, name) => {
    if (!HOP.has(name) && name !== "set-cookie" && !drop(name)) out.append(name, value)
  })
  for (const cookie of headers.getSetCookie()) out.append("set-cookie", cookie)
  return out
}

/**
 * A request to the editor, sent on to the gate at `upstream` (http://127.0.0.1:<port>) and its
 * answer brought back as it is: a compressed body stays compressed and a redirect is passed on.
 * The runner frames the body itself, so the gate's content-length is not passed.
 */
export async function proxyRequest(req: Request, upstream: string): Promise<Response> {
  const url = new URL(req.url)
  const body = req.method === "GET" || req.method === "HEAD" ? undefined : req.body
  let res: Response
  try {
    res = await fetch(`${upstream}${url.pathname}${url.search}`, {
      method: req.method,
      headers: passed(req.headers),
      body,
      redirect: "manual",
      decompress: false,
      duplex: "half",
    } as RequestInit)
  } catch {
    return new Response("The editor does not answer.\n", { status: 502, headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store" } })
  }
  return new Response(res.body, { status: res.status, statusText: res.statusText, headers: passed(res.headers, (name) => name === "content-length") })
}

/** a browser's socket to the editor, and the one the runner opens to the gate for it */
export interface Tunnel {
  /** ws://127.0.0.1:<port>/<path and query> */
  target: string
  /** the browser's headers: Host, Origin and the cookies among them */
  headers: Headers
  upstream?: WebSocket
  /** what the browser sent before the gate's side opened */
  queue: (string | Uint8Array)[]
  /** the browser's side has closed */
  closed: boolean
}

/** the tunnel for a browser's socket to the editor at `upstream` (ws://127.0.0.1:<port>) */
export function tunnelFor(req: Request, upstream: string): Tunnel {
  const url = new URL(req.url)
  // the runner's own socket to the gate has its own key, version and extensions
  return {
    target: `${upstream}${url.pathname}${url.search}`,
    headers: passed(req.headers, (name) => name.startsWith("sec-websocket-")),
    queue: [],
    closed: false,
  }
}

/** a code a socket's client may close with; the browser's other codes, such as 1001 for a closed tab, close the gate's side normally */
const clientCode = (code: number) => (code === 1000 || (code >= 3000 && code <= 4999) ? code : 1000)
/** a code the runner may close the browser's side with; anything else, such as 1006 for a gate that went away, is 1011 */
const serverCode = (code: number) => (code === 1000 || (code >= 3000 && code <= 4999) ? code : 1011)

/** open the gate's side of a browser's socket, which has just opened */
export function openTunnel(ws: ServerWebSocket<{ tunnel: Tunnel }>) {
  const t = ws.data.tunnel
  const up = new WebSocket(t.target, { headers: Object.fromEntries(t.headers.entries()) } as unknown as string[])
  up.binaryType = "arraybuffer"
  t.upstream = up
  up.onopen = () => {
    if (t.closed) return up.close(1000)
    for (const m of t.queue) up.send(m)
    t.queue = []
  }
  up.onmessage = (e) => ws.send(typeof e.data === "string" ? e.data : new Uint8Array(e.data as ArrayBuffer))
  up.onclose = (e) => {
    if (!t.closed) ws.close(serverCode(e.code), e.reason)
  }
}

/** a message from the browser: on to the gate, or queued until the gate's side opens */
export function tunnelMessage(ws: ServerWebSocket<{ tunnel: Tunnel }>, message: string | Buffer) {
  const t = ws.data.tunnel
  const m = typeof message === "string" ? message : new Uint8Array(message)
  if (t.upstream?.readyState === WebSocket.OPEN) t.upstream.send(m)
  else t.queue.push(m)
}

/** the browser closed its side: close the gate's */
export function closeTunnel(ws: ServerWebSocket<{ tunnel: Tunnel }>, code: number, reason: string) {
  const t = ws.data.tunnel
  t.closed = true
  t.queue = []
  if (t.upstream?.readyState === WebSocket.OPEN) t.upstream.close(clientCode(code), reason)
}
