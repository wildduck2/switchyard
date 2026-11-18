/**
 * Browser side of the sandbox runner connection. One shared WebSocket to the runner, on 127.0.0.1
 * or at the address its pair link gave, used by the terminals (one per node), task checks and resets.
 */
import { useRef, useSyncExternalStore } from "react"

import type { ExecResult } from "@switchyard/kit/grading"
import {
  type ClientMsg,
  DEFAULT_RUNNER_URL,
  type ErrorCode,
  PROTOCOL,
  type ProfileInfo,
  STOPPED,
  type SandboxInfo,
  type SandboxReq,
  type ServerMsg,
  termId,
} from "@switchyard/kit/protocol"

import { shallowEqual } from "@/lib/shallow"
import { saveNode } from "./dock-node"
import { editorStore } from "./editor"
import { asksFirst, nodeReadyIn, pairingChange, sandboxReady } from "./runner-state"
import { blocked, type Pairing, savedPairing, socketUrl } from "./runner-url"
import { terminalFocus } from "./terminal-focus"
import { Terms } from "./terms"

/** `blocked` is a runner the browser will not let this page reach: a plain one elsewhere, from a page on https */
type RunnerStatus = "unpaired" | "connecting" | "connected" | "offline" | "denied" | "blocked"

export interface RunnerState {
  status: RunnerStatus
  /** the runner's URL: http://127.0.0.1:4839 unless a pair link named another */
  url: string
  paired: boolean
  /** a pair link to a runner on another machine, waiting for the learner's yes */
  offer?: Pairing
  version?: string
  profiles: ProfileInfo[]
  sandbox: SandboxInfo
  /** the add-ons the learner has on, per profile: the runner's settings, the same in every page */
  wanted: Record<string, string[]>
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

function readJson<T>(key: string): T | null {
  try {
    return JSON.parse(localStorage.getItem(key) ?? "null") as T | null
  } catch {
    return null
  }
}

function readSaved(): Pairing | null {
  return savedPairing(readJson<unknown>(STORE))
}

type Pending = { resolve: (v: unknown) => void; reject: (e: Error) => void; timer: ReturnType<typeof setTimeout> }

export class RunnerClient {
  private ws: WebSocket | null = null
  private saved = readSaved()
  private listeners = new Set<() => void>()
  private pending = new Map<number, Pending>()
  private nextId = 1
  private retry = 0
  private retryTimer: ReturnType<typeof setTimeout> | undefined
  private terms = new Terms(
    (m) => this.send(m),
    (n) => this.nodeReady(n),
  )

  state: RunnerState = {
    status: this.saved ? "connecting" : "unpaired",
    url: this.saved?.url ?? DEFAULT_RUNNER_URL,
    paired: !!this.saved,
    profiles: [],
    sandbox: STOPPED,
    wanted: {},
    logs: [],
  }

  constructor() {
    if (typeof window === "undefined") return
    if (this.saved) queueMicrotask(() => this.connect())
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "visible" && this.saved && !this.ws) this.connect()
    })
    // The runner's pair link opens in a tab of its own. Pairing there pairs this tab too, so a
    // learner who came from a lesson watches their sandbox start where they were. A null key is
    // the whole storage cleared.
    window.addEventListener("storage", (e) => {
      if (e.key !== STORE && e.key !== null) return
      const theirs = readSaved()
      const change = pairingChange(this.saved, theirs)
      if (change === "pair" && theirs) this.pair(theirs.token, theirs.url)
      if (change === "unpair") this.unpair()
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
  pair(token: string, url = this.state.url) {
    this.set({ offer: undefined })
    if (this.saved?.token === token.trim() && this.saved.url === url && this.ws) return
    // another runner: the sandbox this page knows, its editor's token too, is the last one's
    const another = url !== this.state.url ? { status: "connecting" as const, sandbox: STOPPED } : {}
    this.saved = { token: token.trim(), url }
    localStorage.setItem(STORE, JSON.stringify(this.saved))
    this.set({ paired: true, url, deniedReason: undefined, ...another })
    this.disconnect()
    this.connect()
  }
  /** a pair link or a pasted one: a runner on this machine pairs at once, one elsewhere waits for the learner's yes */
  offer(p: Pairing) {
    if (asksFirst(p, this.saved)) this.set({ offer: p })
    else this.pair(p.token, p.url)
  }
  declineOffer() {
    this.set({ offer: undefined })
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
    // the browser would refuse the socket every time, so the page says why and stops trying
    if (blocked(window.location.protocol, this.saved.url)) {
      this.set({ status: "blocked" })
      return
    }
    this.set({ status: this.state.status === "connected" ? "connected" : "connecting" })
    let ws: WebSocket
    try {
      ws = new WebSocket(socketUrl(this.saved.url))
    } catch {
      this.scheduleRetry()
      return
    }
    this.ws = ws
    const { token } = this.saved
    ws.onopen = () => this.send({ t: "hello", token, protocol: PROTOCOL })
    ws.onmessage = (e) => this.onMessage(JSON.parse(String(e.data)) as ServerMsg)
    ws.onclose = (ev) => {
      // a socket this page let go of, for another runner or none: disconnect() did what follows
      if (this.ws !== ws) return
      this.ws = null
      this.dropped()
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
    if (!ws) return
    this.ws = null
    this.dropped()
    ws.close()
  }
  /** the socket is gone: its terminals are cut off, and what was asked of it gets no answer */
  private dropped() {
    this.terms.disconnected()
    for (const p of this.pending.values()) {
      clearTimeout(p.timer)
      p.reject(new RunnerError("The sandbox connection closed."))
    }
    this.pending.clear()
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
        this.set({ status: "connected", version: m.version, profiles: m.profiles, sandbox: m.sandbox, wanted: m.wanted, deniedReason: undefined })
        const saved = readJson<SandboxReq>(REQ_STORE)
        if (saved && m.sandbox.phase === "stopped") this.ensure(saved).catch((e: Error) => this.log(`The sandbox did not start: ${e.message}`))
        this.terms.sandbox(m.sandbox)
        break
      }
      case "denied":
        this.set({ status: "denied", deniedReason: m.reason })
        break
      case "sandbox": {
        this.set({ sandbox: m.sandbox })
        this.terms.sandbox(m.sandbox)
        break
      }
      case "wanted":
        this.set({ wanted: m.wanted })
        break
      case "log":
        this.log(m.line)
        break
      case "term.data":
        this.terms.data(m.term, m.data)
        break
      case "term.exit":
        this.terms.exit(m.term)
        break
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
    return sandboxReady(this.state)
  }
  nodeReady(node: number) {
    return nodeReadyIn(this.state, node)
  }
  /**
   * Start the sandbox or add nodes, and install the add-ons it lacks; `replace` recreates a sandbox
   * that does not fit. The answer can wait for an image build or a live install: an hour, at most.
   */
  ensure(req: SandboxReq, replace = false) {
    localStorage.setItem(REQ_STORE, JSON.stringify(req))
    return this.request<SandboxInfo>((id) => ({ t: "sandbox.ensure", id, req, ...(replace ? { replace } : {}) }), 3_600_000)
  }
  /** start the last sandbox asked for again: "Try again" after a start failed */
  startAgain() {
    const req = readJson<SandboxReq>(REQ_STORE)
    return req ? this.ensure(req) : Promise.reject(new RunnerError("No sandbox has been asked for yet."))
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
    // a recreate builds the image again when the last lesson's add-ons have no snapshot of their own
    return this.request<void>((id) => ({ t: "reset", id, mode }), mode === "hard" ? 3_600_000 : 180_000).catch((e: Error) => {
      this.log(`${mode === "hard" ? "Recreating" : "Resetting"} the sandbox failed: ${e.message}`)
      throw e
    })
  }

  /* ---------- terminals: one per node and shell ---------- */
  /** the shell the open lesson names, which Run types into; undefined for the profile's */
  private shell: string | undefined
  setShell(shell: string | undefined) {
    this.shell = shell
  }
  onData(term: string, l: (d: string) => void) {
    return this.terms.onData(term, l)
  }
  buffer(term: string) {
    return this.terms.buffer(term)
  }
  clearBuffer(term: string) {
    this.terms.clear(term)
  }
  startTerminal(term: string, cols?: number, rows?: number) {
    this.terms.start(term, cols, rows)
  }
  /** a view of `term` was made: its session starts, unless the last one exited and waits for Enter */
  attachTerminal(term: string, cols: number, rows: number) {
    this.terms.attach(term, cols, rows)
  }
  input(term: string, data: string) {
    this.terms.input(term, data)
  }
  resize(term: string, cols: number, rows: number) {
    this.terms.resize(term, cols, rows)
  }
  /** type a command into a node's shell, the one the lesson names, and run it; the learner's next keys go there too */
  run(cmd: string, node = 1) {
    // the dock shows the terminal Run types into, the editor going behind it; kept here and not left
    // to the dock, because a closed dock opens only after this event and would miss it
    saveNode(node)
    editorStore.hide()
    window.dispatchEvent(new CustomEvent("switchyard:terminal", { detail: { node } }))
    const term = termId(node, this.shell)
    terminalFocus.ask(term)
    // Ctrl-U clears whatever is half typed, then the command; a shell that cannot open yet gets it when it does
    this.terms.type(term, `\x15${cmd.replace(/\n/g, "\r")}\r`)
  }
}

export const runner = new RunnerClient()

/**
 * Read from the runner's state. The selector may build an object: what it returns is compared
 * shallowly, so a component re-renders only when what it reads changes, and not for every line of
 * log the runner sends.
 */
export function useRunner<T>(select: (s: RunnerState) => T): T {
  const cache = useRef<{ state: RunnerState; select: (s: RunnerState) => T; value: T } | null>(null)
  return useSyncExternalStore(runner.subscribe, () => {
    const state = runner.getState()
    const c = cache.current
    // a selector reading a prop is a new one when the prop changes, so it is part of the key
    if (c && c.state === state && c.select === select) return c.value
    const value = select(state)
    cache.current = { state, select, value: c && shallowEqual(c.value, value) ? c.value : value }
    return cache.current.value
  })
}
