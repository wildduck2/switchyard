/**
 * Browser side of the sandbox runner connection. One shared WebSocket to the runner on
 * 127.0.0.1, used by the terminal, task checks and resets.
 */
import { useSyncExternalStore } from "react"

import type { ExecResult } from "@switchyard/kit/grading"
import { type ClientMsg, DEFAULT_RUNNER_PORT, PROTOCOL, type ProfileInfo, STOPPED, type SandboxInfo, type ServerMsg, termId } from "@switchyard/kit/protocol"

export type RunnerStatus = "unpaired" | "connecting" | "connected" | "offline" | "denied"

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

const STORE = "switchyard.runner"
const MAX_BUFFER = 256 * 1024
/** the one terminal this client opens until pages ask for nodes themselves */
const TERM = termId(1)

interface Saved {
  port: number
  token: string
}

function readSaved(): Saved | null {
  try {
    const s = JSON.parse(localStorage.getItem(STORE) ?? "null") as Saved | null
    return s?.token ? s : null
  } catch {
    return null
  }
}

type Pending = { resolve: (v: unknown) => void; reject: (e: Error) => void; timer: ReturnType<typeof setTimeout> }

class RunnerClient {
  private ws: WebSocket | null = null
  private saved = readSaved()
  private listeners = new Set<() => void>()
  private dataListeners = new Set<(d: string) => void>()
  private pending = new Map<number, Pending>()
  private nextId = 1
  private retry = 0
  private retryTimer: ReturnType<typeof setTimeout> | undefined
  private termStarted = false
  private termSize = { cols: 100, rows: 30 }
  private termWanted = false
  /** recent terminal output, replayed when a terminal view mounts */
  buffer = ""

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
    ws.onopen = () => this.send({ t: "hello", token: this.saved!.token, protocol: PROTOCOL })
    ws.onmessage = (e) => this.onMessage(JSON.parse(String(e.data)) as ServerMsg)
    ws.onclose = () => {
      this.ws = null
      this.termStarted = false
      for (const p of this.pending.values()) {
        clearTimeout(p.timer)
        p.reject(new Error("The sandbox connection closed."))
      }
      this.pending.clear()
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
      case "welcome":
        this.retry = 0
        this.set({ status: "connected", version: m.version, profiles: m.profiles, sandbox: m.sandbox, deniedReason: undefined })
        this.request((id) => ({ t: "sandbox.ensure", id, req: { profile: "docker", nodes: 1 } }), 600_000).catch((e: Error) =>
          this.set({ logs: [...this.state.logs.slice(-199), `The sandbox did not start: ${e.message}`] }),
        )
        if (this.termWanted) this.startTerminal()
        break
      case "denied":
        this.set({ status: "denied", deniedReason: m.reason })
        break
      case "sandbox": {
        const wasReady = this.state.sandbox.phase === "ready"
        this.set({ sandbox: m.sandbox })
        if (m.sandbox.phase === "ready" && !wasReady && this.termWanted) {
          this.termStarted = false
          this.startTerminal()
        }
        break
      }
      case "log":
        this.set({ logs: [...this.state.logs.slice(-199), m.line] })
        break
      case "term.data":
        if (m.term !== TERM) return
        this.buffer = (this.buffer + m.data).slice(-MAX_BUFFER)
        for (const l of this.dataListeners) l(m.data)
        break
      case "term.exit":
        if (m.term !== TERM) return
        this.termStarted = false
        this.emitData("\r\n\x1b[2m[shell exited, press Enter for a new one]\x1b[0m\r\n")
        break
      case "result": {
        const p = this.pending.get(m.id)
        if (!p) return
        this.pending.delete(m.id)
        clearTimeout(p.timer)
        if (m.ok) p.resolve(m.data)
        else p.reject(new Error(m.error))
        break
      }
    }
  }

  private emitData(d: string) {
    this.buffer = (this.buffer + d).slice(-MAX_BUFFER)
    for (const l of this.dataListeners) l(d)
  }

  private request<T>(build: (id: number) => ClientMsg, timeoutMs: number): Promise<T> {
    if (this.state.status !== "connected") return Promise.reject(new Error("The sandbox is not connected."))
    const id = this.nextId++
    return new Promise<T>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id)
        reject(new Error("The sandbox did not answer in time."))
      }, timeoutMs + 5000)
      this.pending.set(id, { resolve: resolve as (v: unknown) => void, reject, timer })
      this.send(build(id))
    })
  }

  /* ---------- sandbox API ---------- */
  get ready() {
    return this.state.status === "connected" && this.state.sandbox.phase === "ready"
  }
  exec(cmd: string, timeoutMs = 30_000) {
    return this.request<ExecResult>((id) => ({ t: "exec", id, cmd, timeoutMs }), timeoutMs)
  }
  writeFile(path: string, content: string, mode = 0o644) {
    return this.request<void>((id) => ({ t: "write", id, path, content, mode }), 15_000)
  }
  reset(mode: "soft" | "hard") {
    return this.request<void>((id) => ({ t: "reset", id, mode }), 180_000)
  }

  /* ---------- terminal ---------- */
  onData(l: (d: string) => void) {
    this.dataListeners.add(l)
    return () => {
      this.dataListeners.delete(l)
    }
  }
  startTerminal(cols = this.termSize.cols, rows = this.termSize.rows) {
    this.termWanted = true
    this.termSize = { cols, rows }
    if (this.termStarted || !this.ready) return
    this.termStarted = true
    this.send({ t: "term.start", term: TERM, node: 1, cols, rows })
  }
  input(data: string) {
    if (!this.termStarted) {
      if (data === "\r") this.startTerminal()
      return
    }
    this.send({ t: "term.input", term: TERM, data })
  }
  resize(cols: number, rows: number) {
    // bash redraws its prompt on every SIGWINCH, so only send real changes
    if (cols === this.termSize.cols && rows === this.termSize.rows && this.termStarted) return
    this.termSize = { cols, rows }
    if (this.termStarted) this.send({ t: "term.resize", term: TERM, cols, rows })
  }
  /** type a command into the shell and run it */
  run(cmd: string) {
    window.dispatchEvent(new CustomEvent("switchyard:terminal"))
    this.startTerminal()
    // Ctrl-U clears whatever is half typed, then the command
    this.input(`\x15${cmd.replace(/\n/g, "\r")}\r`)
  }
  clearBuffer() {
    this.buffer = ""
  }
}

export const runner = new RunnerClient()

export function useRunner<T>(select: (s: RunnerState) => T): T {
  return useSyncExternalStore(runner.subscribe, () => select(runner.getState()))
}
