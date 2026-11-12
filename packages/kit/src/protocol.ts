/**
 * Wire protocol between the web app and the sandbox runner (apps/runner).
 * JSON messages over one WebSocket, on 127.0.0.1 unless the runner was started on a network.
 */

export const PROTOCOL = 7
export const DEFAULT_RUNNER_PORT = 4839
/** where the page looks for the runner unless its pairing names another address */
export const DEFAULT_RUNNER_URL = `http://127.0.0.1:${DEFAULT_RUNNER_PORT}`
/** the longest one exec may run; setup scripts get all of it, since they may pull images or download tools */
export const MAX_EXEC_MS = 300_000

/** what a lesson, module or course needs; resolved by the compiler, never an image or a command */
export interface SandboxReq {
  profile: string
  nodes: number
  /** MiB per node; raises the profile default */
  memory?: number
  /** the profile's add-ons it needs on, sorted; absent when it needs none */
  addons?: string[]
  /** the login shell its terminals open in place of the profile's; absent for the profile's own */
  shell?: string
}

/** the shells a course may ask its terminals for: names, never paths, and never an account's */
export const SHELLS: readonly string[] = ["bash", "dash", "fish", "ksh", "mksh", "sh", "tcsh", "zsh"]
export const isShell = (v: unknown): v is string => typeof v === "string" && SHELLS.includes(v)

export interface ExecResult {
  code: number
  stdout: string
  stderr: string
  timedOut?: boolean
}

export type SandboxPhase = "starting" | "building" | "ready" | "resetting" | "error" | "stopped"

/** an add-on a profile offers, as the sandbox page lists it */
export interface AddonInfo {
  name: string
  title: string
  description: string
}

export interface ProfileInfo {
  name: string
  title: string
  maxNodes: number
  addons: AddonInfo[]
}

export interface NodeInfo {
  n: number
  container: string
  phase: SandboxPhase
  /** engine version inside the node, from the profile's ready check */
  engine?: string
}

/** one stage of a sandbox's start, as the runner reports it */
export interface SetupStep {
  /** "pull", "build:<profile>" or "node:<n>" */
  id: string
  label: string
  state: "waiting" | "active" | "done" | "failed"
  /** milliseconds since the epoch, on the runner's clock */
  startedAt?: number
  endedAt?: number
}

/** where an add-on of the sandbox's profile is: wanted and not on every node yet, going on, on, coming off, or failed */
export interface AddonStatus {
  name: string
  state: "waiting" | "installing" | "ready" | "removing" | "failed"
  /** the node it is going on or coming off */
  node?: number
  /** what its ready check printed */
  version?: string
  /** why its last install failed */
  error?: string
}

export interface SandboxInfo {
  phase: SandboxPhase
  message?: string
  profile: string | null
  /** MiB per node */
  memory?: number
  nodes: NodeInfo[]
  /** node 1's ports, published on the runner's machine: on 127.0.0.1, or on the address it listens on */
  ports: number[]
  /** VS Code in node 1: its port on the learner's 127.0.0.1 and the token its address needs; sent only to paired pages */
  editor?: { port: number; token: string }
  startedAt?: number
  /** the stages of the start in progress or the last one, failed or done, until the sandbox is removed */
  setup?: SetupStep[]
  /** the add-ons of the sandbox's profile that are wanted, on a node, or failed */
  addons?: AddonStatus[]
}

export type ErrorCode = "profile-mismatch" | "needs-recreate" | "unknown-profile" | "too-many-nodes" | "unknown-addon" | "addon-failed"

export type ClientMsg =
  | { t: "hello"; token: string; protocol: number }
  | { t: "sandbox.ensure"; id: number; req: SandboxReq; replace?: boolean }
  | { t: "term.start"; term: string; node: number; cols: number; rows: number; shell?: string }
  | { t: "term.input"; term: string; data: string }
  | { t: "term.resize"; term: string; cols: number; rows: number }
  | { t: "term.close"; term: string }
  | { t: "exec"; id: number; cmd: string; node?: number; timeoutMs?: number }
  | { t: "write"; id: number; path: string; content: string; mode?: number; node?: number }
  | { t: "reset"; id: number; mode: "soft" | "hard" }
  | { t: "addons"; id: number; profile: string; addons: string[] }

export type ServerMsg =
  | { t: "welcome"; protocol: number; version: string; profiles: ProfileInfo[]; sandbox: SandboxInfo; wanted: Record<string, string[]> }
  | { t: "wanted"; wanted: Record<string, string[]> }
  | { t: "denied"; reason: string }
  | { t: "sandbox"; sandbox: SandboxInfo }
  | { t: "log"; line: string }
  | { t: "term.data"; term: string; data: string }
  | { t: "term.exit"; term: string; code: number }
  | { t: "result"; id: number; ok: true; data: unknown }
  | { t: "result"; id: number; ok: false; error: string; code?: ErrorCode }

/**
 * a terminal per node and shell, all of them the profile's user's, with root sudo away in them:
 * node<n> opens the profile's shell, node<n>-<shell> the one a course asks for
 */
export const termId = (node: number, shell?: string) => (shell ? `node${node}-${shell}` : `node${node}`)
const termParts = (term: string): { node: number; shell: string | null } | null => {
  const m = /^node([1-9])(?:-([a-z]+))?$/.exec(term)
  if (!m || (m[2] !== undefined && !isShell(m[2]))) return null
  return { node: Number(m[1]), shell: m[2] ?? null }
}
export const nodeOfTerm = (term: string): number | null => termParts(term)?.node ?? null
export const shellOfTerm = (term: string): string | null => termParts(term)?.shell ?? null

export const STOPPED: SandboxInfo = { phase: "stopped", profile: null, nodes: [], ports: [] }
