/**
 * Where the runner is, as the page keeps it: its URL, http(s)://host[:port]. By default that is
 * 127.0.0.1 on the browser's own machine. A runner started with --host or --url is somewhere
 * else, and its pair link says where.
 */
import { DEFAULT_RUNNER_PORT, DEFAULT_RUNNER_URL } from "@switchyard/kit/protocol"

import { isRecord } from "@/lib/stored"

/** a pairing as the page saves it: the runner's code and its URL */
export type Pairing = { token: string; url: string }

/** a runner's URL as the page keeps it, http(s)://host[:port] as URL writes an origin; null for anything else */
export function runnerUrl(raw: string): string | null {
  let u: URL
  try {
    u = new URL(raw)
  } catch {
    return null
  }
  if (u.protocol !== "http:" && u.protocol !== "https:") return null
  if (u.username || u.password || u.pathname !== "/" || u.search || u.hash) return null
  return u.origin
}

/** the browser's own machine, which a page may always reach and a link may pair with at once */
export function isLoopbackUrl(url: string): boolean {
  const host = new URL(url).hostname
  return host === "localhost" || host === "[::1]" || /^127\.\d+\.\d+\.\d+$/.test(host)
}

/** the runner on 127.0.0.1 at `port`, as an older page saved it and an older link gives it */
function atPort(port: unknown): string | null {
  const n = Number(port)
  return Number.isInteger(n) && n >= 1 && n <= 65535 ? `http://127.0.0.1:${n}` : null
}

/** the saved pairing: `{ token, url }`, or an older page's `{ token, port }` */
export function savedPairing(v: unknown): Pairing | null {
  if (!isRecord(v) || typeof v.token !== "string" || !v.token) return null
  const url = typeof v.url === "string" ? runnerUrl(v.url) : v.port === undefined ? DEFAULT_RUNNER_URL : atPort(v.port)
  return url ? { token: v.token, url } : null
}

/** the pairing a pair link's query asks for: runner= names the runner, an older link's port= one on 127.0.0.1 */
export function linkPairing(q: URLSearchParams): Pairing | null {
  const token = q.get("pair")?.trim()
  if (!token) return null
  const runner = q.get("runner")
  const port = q.get("port")
  const url = runner !== null ? runnerUrl(runner) : port !== null ? atPort(port) : DEFAULT_RUNNER_URL
  return url ? { token, url } : null
}

/** what the pairing field was given: the code alone, for the runner the page knows, or the whole pair link */
export function pastedPairing(text: string, url: string): Pairing | null {
  const s = text.trim()
  if (!s) return null
  let link: URL
  try {
    link = new URL(s)
  } catch {
    // a code is letters, digits, - and _, never an address
    return { token: s, url }
  }
  // the link's query is in its hash: #/sandbox?pair=…
  const hash = link.hash
  return linkPairing(new URLSearchParams(hash.includes("?") ? hash.slice(hash.indexOf("?") + 1) : link.search))
}

/**
 * The runner on the machine this page came from, for a page served over plain http from another
 * machine of the network: the course's dev server there, with a runner started beside it, which
 * listens on that network when its --origin is the course's address. Null for a page on this
 * machine, or on https, as the hosted course is, with no runner beside it
 */
export function servingRunnerUrl(page: string): string | null {
  const u = new URL(page)
  if (u.protocol !== "http:") return null
  const url = `http://${u.hostname}:${DEFAULT_RUNNER_PORT}`
  return isLoopbackUrl(url) ? null : url
}

/**
 * Where what the pairing field was given goes. A link names its runner. A code alone goes to the
 * runner the page knows, or, while that is only the default on the browser's own machine, to the
 * one on the machine that served this page when something answers there: the course and the
 * runner started side by side on one machine, and the course opened on another
 */
export async function fieldPairing(text: string, known: string, page: string, answers: (url: string) => Promise<boolean>): Promise<Pairing | null> {
  const pairing = pastedPairing(text, known)
  if (!pairing || known !== DEFAULT_RUNNER_URL || !/^[\w-]+$/.test(text.trim())) return pairing
  const serving = servingRunnerUrl(page)
  return serving && (await answers(serving)) ? { ...pairing, url: serving } : pairing
}

/**
 * Something answers http at a runner's address. The request is no-cors, so it reads nothing, and
 * it fails only when nothing is there, or nothing answers within `ms`
 */
export async function runnerAnswers(url: string, ms = 1500): Promise<boolean> {
  try {
    await fetch(`${url}/health`, { mode: "no-cors", cache: "no-store", signal: AbortSignal.timeout(ms) })
    return true
  } catch {
    return false
  }
}

/** the runner's socket: ws for an http runner, wss for an https one */
export const socketUrl = (url: string) => `${url.replace(/^http/, "ws")}/`

/** the runner as the page names it: host and port, or the host alone at the scheme's own port */
export const shownHost = (url: string) => new URL(url).host

/** where the learner's browser reaches the sandbox's lesson ports: the runner's machine */
export const portsHost = (url: string) => (isLoopbackUrl(url) ? "localhost" : new URL(url).hostname)

/**
 * The browser refuses this page's socket: a page served over https may not open a plain ws://
 * socket to anywhere but its own machine, as mixed content.
 */
export const blocked = (pageProtocol: string, url: string) => pageProtocol === "https:" && url.startsWith("http:") && !isLoopbackUrl(url)
