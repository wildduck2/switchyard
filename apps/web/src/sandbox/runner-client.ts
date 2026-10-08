/**
 * Browser side of the sandbox runner connection. One shared WebSocket to the runner on
 * 127.0.0.1, used by the terminals (one per node), task checks and resets.
 */
import { useSyncExternalStore } from "react"

import type { ExecResult } from "@switchyard/kit/grading"
import {
  type ClientMsg,
  DEFAULT_RUNNER_PORT,
  type ErrorCode,
  nodeOfTerm,
  PROTOCOL,
  type ProfileInfo,
  STOPPED,
  type SandboxInfo,
  type SandboxReq,
  type ServerMsg,
  termId,
} from "@switchyard/kit/protocol"

type RunnerStatus = "unpaired" | "connecting" | "connected" | "offline" | "denied"

export interface RunnerState {
  status: RunnerStatus
  port: number
  paired: boolean
  version?: string
  profiles: ProfileInfo[]
  sandbox: SandboxInfo
  deniedReason?: string
  logs: string[]
}

/** a failed request, with the runner's error code when it sent one */
export class RunnerError extends Error {
  readonly code?: ErrorCode
  constructor(message: string, code?: ErrorCode) {
    super(message)
    this.name = "RunnerError"
    this.code = code
  }
}

const STORE = "switchyard.runner"
/** the last requirement asked for, so a restarted runner comes back with the same sandbox */
const REQ_STORE = "switchyard.runner.req"
const MAX_BUFFER = 256 * 1024

interface Saved {
  port: number
  token: string
}

function readJson<T>(key: string): T | null {
  try {
    return JSON.parse(localStorage.getItem(key) ?? "null") as T | null
  } catch {
    return null
  }
}

function readSaved(): Saved | null {
  const s = readJson<Saved>(STORE)
  return s?.token ? s : null
}

type Pending = { resolve: (v: unknown) => void; reject: (e: Error) => void; timer: ReturnType<typeof setTimeout> }

interface Term {
  /** a shell is open on the runner */
  started: boolean
  /** a view wants this shell; it starts once the node is ready */
  wanted: boolean
  size: { cols: number; rows: number }
  /** recent output, replayed when a terminal view mounts */
  buffer: string
  listeners: Set<(d: string) => void>
}

class RunnerClient {
  private ws: WebSocket | null = null
  private saved = readSaved()
  private listeners = new Set<() => void>()
  private pending = new Map<number, Pending>()
  private nextId = 1
  private retry = 0
  private retryTimer: ReturnType<typeof setTimeout> | undefined
  private terms = new Map<number, Term>()

  state: RunnerState = {
    status: this.saved ? "connecting" : "unpaired",
    port: this.saved?.port ?? DEFAULT_RUNNER_PORT,
    paired: !!this.saved,
    profiles: [],
    sandbox: STOPPED,
    logs: [],
  }

  constructor() {
    if (typeof window === "undefined") return
    if (this.saved) queueMicrotask(() => this.connect())
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "visible" && this.saved && !this.ws) this.connect()
    })
  }

  /* ---------- store plumbing ---------- */
  subscribe = (l: () => void) => {
    this.listeners.add(l)
    return () => this.listeners.delete(l)
  }
  getState = () => this.state
  private set(patch: Partial<RunnerState>) {
    this.state = { ...this.state, ...patch }
    for (const l of this.listeners) l()
  }
  private log(line: string) {
    // matches what the runner replays on connect, so a page that opens mid-build keeps all of it
    this.set({ logs: [...this.state.logs.slice(-399), line] })
  }

  /* ---------- pairing ---------- */
  pair(token: string, port = DEFAULT_RUNNER_PORT) {
    if (this.saved?.token === token.trim() && this.saved.port === port && this.ws) return
    this.saved = { token: token.trim(), port }
    localStorage.setItem(STORE, JSON.stringify(this.saved))
    this.set({ paired: true, port, deniedReason: undefined })
    this.disconnect()
    this.connect()
  }
  unpair() {
    localStorage.removeItem(STORE)
    this.saved = null
    this.disconnect()
    this.set({ status: "unpaired", paired: false })
  }

  /* ---------- connection ---------- */
  connect() {
    if (!this.saved || this.ws) return
    clearTimeout(this.retryTimer)
    this.set({ status: this.state.status === "connected" ? "connected" : "connecting" })
    let ws: WebSocket
    try {
      ws = new WebSocket(`ws://127.0.0.1:${this.saved.port}/`)
    } catch {
      this.scheduleRetry()
      return
    }
    this.ws = ws
    const { token } = this.saved
    ws.onopen = () => this.send({ t: "hello", token, protocol: PROTOCOL })
    ws.onmessage = (e) => this.onMessage(JSON.parse(String(e.data)) as ServerMsg)
    ws.onclose = (ev) => {
      if (this.ws === ws) this.ws = null
      for (const t of this.terms.values()) t.started = false
      for (const p of this.pending.values()) {
        clearTimeout(p.timer)
        p.reject(new RunnerError("The sandbox connection closed."))
      }
      this.pending.clear()
      // a runner on another protocol version closes with 4004
      if (ev.code === 4004)
        this.set({
          status: "denied",
          // only reached when the close arrived without the runner's own reason, which carries the
          // two version numbers and so can name the side that is behind; this one cannot
          deniedReason:
            this.state.deniedReason ??
            'The runner speaks another protocol version. Start it again with "bunx switchyard-runner@latest", or reload this page if the runner is the newer one.',
        })
      if (this.state.status === "denied") return
      this.set({ status: "offline" })
      this.scheduleRetry()
    }
  }
  disconnect() {
    clearTimeout(this.retryTimer)
    const ws = this.ws
    this.ws = null
    ws?.close()
  }
  private scheduleRetry() {
    if (!this.saved) return
    const delay = Math.min(10_000, 1000 * 2 ** this.retry++)
    this.retryTimer = setTimeout(() => {
      if (document.visibilityState === "visible") this.connect()
      else this.scheduleRetry()
    }, delay)
  }
  private send(m: ClientMsg) {
    if (this.ws?.readyState === WebSocket.OPEN) this.ws.send(JSON.stringify(m))
  }

  private onMessage(m: ServerMsg) {
    switch (m.t) {
      case "welcome": {
        this.retry = 0
        this.set({ status: "connected", version: m.version, profiles: m.profiles, sandbox: m.sandbox, deniedReason: undefined })
        const saved = readJson<SandboxReq>(REQ_STORE)
        if (saved && m.sandbox.phase === "stopped") this.ensure(saved).catch((e: Error) => this.log(`The sandbox did not start: ${e.message}`))
        this.startWanted()
        break
      }
      case "denied":
        this.set({ status: "denied", deniedReason: m.reason })
        break
      case "sandbox": {
        this.set({ sandbox: m.sandbox })
        for (const [node, t] of this.terms) {
          if (t.started && !m.sandbox.nodes.some((n) => n.n === node)) {
            t.started = false
            this.emit(node, `\r\n\x1b[2m[node ${node} was removed]\x1b[0m\r\n`)
          }
        }
        this.startWanted()
        break
      }
      case "log":
        this.log(m.line)
        break
      case "term.data": {
        const node = nodeOfTerm(m.term)
        if (node !== null && this.terms.has(node)) this.emit(node, m.data)
        break
      }
      case "term.exit": {
        const node = nodeOfTerm(m.term)
        const t = node === null ? undefined : this.terms.get(node)
        if (node === null || !t?.started) return
        t.started = false
        this.emit(node, "\r\n\x1b[2m[shell exited, press Enter for a new one]\x1b[0m\r\n")
        break
      }
      case "result": {
        const p = this.pending.get(m.id)
        if (!p) return
        this.pending.delete(m.id)
        clearTimeout(p.timer)
        if (m.ok) p.resolve(m.data)
        else p.reject(new RunnerError(m.error, m.code))
        break
      }
    }
  }

  private request<T>(build: (id: number) => ClientMsg, timeoutMs: number): Promise<T> {
    if (this.state.status !== "connected") return Promise.reject(new RunnerError("The sandbox is not connected."))
    const id = this.nextId++
    return new Promise<T>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id)
        reject(new RunnerError("The sandbox did not answer in time."))
      }, timeoutMs + 5000)
      this.pending.set(id, { resolve: resolve as (v: unknown) => void, reject, timer })
      this.send(build(id))
    })
  }

  /* ---------- sandbox API ---------- */
  get ready() {
    return this.state.status === "connected" && this.state.sandbox.phase === "ready"
  }
  nodeReady(node: number) {
    return this.ready && this.state.sandbox.nodes.some((n) => n.n === node && n.phase === "ready")
  }
  /** start the sandbox or add nodes; `replace` recreates a sandbox that does not fit */
  ensure(req: SandboxReq, replace = false) {
    localStorage.setItem(REQ_STORE, JSON.stringify(req))
    return this.request<SandboxInfo>((id) => ({ t: "sandbox.ensure", id, req, ...(replace ? { replace } : {}) }), 600_000)
  }
  exec(cmd: string, { node = 1, timeoutMs = 30_000 }: { node?: number; timeoutMs?: number } = {}) {
    return this.request<ExecResult>((id) => ({ t: "exec", id, cmd, node, timeoutMs }), timeoutMs)
  }
  writeFile(path: string, content: string, { mode = 0o644, node = 1 }: { mode?: number; node?: number } = {}) {
    return this.request<void>((id) => ({ t: "write", id, path, content, mode, node }), 15_000)
  }
  reset(mode: "soft" | "hard") {
    // A soft reset that fails leaves no trace of itself anywhere else: the runner puts the phase
    // back the way it was in a finally, so nothing is published, and every caller of this drops
    // the rejection. Without this line the sandbox is simply not reset and nothing says so.
    return this.request<void>((id) => ({ t: "reset", id, mode }), 180_000).catch((e: Error) => {
      this.log(`${mode === "hard" ? "Recreating" : "Resetting"} the sandbox failed: ${e.message}`)
      throw e
    })
  }

  /* ---------- terminals, one per node ---------- */
  private term(node: number) {
    let t = this.terms.get(node)
    if (!t) {
      t = { started: false, wanted: false, size: { cols: 100, rows: 30 }, buffer: "", listeners: new Set() }
      this.terms.set(node, t)
    }
    return t
  }
  private emit(node: number, d: string) {
    const t = this.term(node)
    t.buffer = (t.buffer + d).slice(-MAX_BUFFER)
    for (const l of t.listeners) l(d)
  }
  /** open the shells views asked for on nodes that are ready now */
  private startWanted() {
    for (const [node, t] of this.terms) if (t.wanted && !t.started) this.startTerminal(node)
  }

  onData(node: number, l: (d: string) => void) {
    const t = this.term(node)
    t.listeners.add(l)
    return () => {
      t.listeners.delete(l)
    }
  }
  buffer(node: number) {
    return this.terms.get(node)?.buffer ?? ""
  }
  clearBuffer(node: number) {
    this.term(node).buffer = ""
  }
  startTerminal(node: number, cols?: number, rows?: number) {
    const t = this.term(node)
    t.wanted = true
    if (cols && rows) t.size = { cols, rows }
    if (t.started || !this.nodeReady(node)) return
    t.started = true
    this.send({ t: "term.start", term: termId(node), node, ...t.size })
  }
  input(node: number, data: string) {
    const t = this.term(node)
    if (!t.started) {
      if (data === "\r") this.startTerminal(node)
      return
    }
    this.send({ t: "term.input", term: termId(node), data })
  }
  resize(node: number, cols: number, rows: number) {
    const t = this.term(node)
    // bash redraws its prompt on every SIGWINCH, so only send real changes
    if (cols === t.size.cols && rows === t.size.rows && t.started) return
    t.size = { cols, rows }
    if (t.started) this.send({ t: "term.resize", term: termId(node), cols, rows })
  }
  /** type a command into a node's shell and run it */
  run(cmd: string, node = 1) {
    window.dispatchEvent(new CustomEvent("switchyard:terminal", { detail: { node } }))
    this.startTerminal(node)
    // Ctrl-U clears whatever is half typed, then the command
    this.input(node, `\x15${cmd.replace(/\n/g, "\r")}\r`)
  }
}

export const runner = new RunnerClient()

export function useRunner<T>(select: (s: RunnerState) => T): T {
  return useSyncExternalStore(runner.subscribe, () => select(runner.getState()))
}
