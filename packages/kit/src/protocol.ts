/**
 * Wire protocol between the web app and the local sandbox runner (apps/runner).
 * JSON messages over one WebSocket on 127.0.0.1.
 */

export const PROTOCOL = 5
export const DEFAULT_RUNNER_PORT = 4839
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
}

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
  /** the account its terminals and checks run as, when it is not root: the dock then offers a root terminal too */
  user?: string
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
  /** node 1 ports published on the learner's 127.0.0.1 */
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

/** whose shell a terminal is: the profile's user (root where it names none), or root */
export type TermAs = "user" | "root"

export type ClientMsg =
  | { t: "hello"; token: string; protocol: number }
  | { t: "sandbox.ensure"; id: number; req: SandboxReq; replace?: boolean }
  | { t: "term.start"; term: string; node: number; as: TermAs; cols: number; rows: number }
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

/** a terminal per node and account: node<n> is the profile's user's, node<n>-root root's */
export const termId = (node: number, as: TermAs = "user") => (as === "root" ? `node${node}-root` : `node${node}`)
export const nodeOfTerm = (term: string): number | null => {
  const m = /^node([1-9])(-root)?$/.exec(term)
  return m ? Number(m[1]) : null
}
export const asOfTerm = (term: string): TermAs => (term.endsWith("-root") ? "root" : "user")

export const STOPPED: SandboxInfo = { phase: "stopped", profile: null, nodes: [], ports: [] }
