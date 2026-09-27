/**
 * Wire protocol between the web app and the local sandbox runner (runner/).
 * JSON messages over one WebSocket on 127.0.0.1.
 */

export const PROTOCOL = 1
export const DEFAULT_RUNNER_PORT = 4839

export interface ExecResult {
  code: number
  stdout: string
  stderr: string
  timedOut?: boolean
}

export type SandboxPhase = "starting" | "building" | "ready" | "resetting" | "error" | "stopped"

export interface SandboxInfo {
  phase: SandboxPhase
  message?: string
  container?: string
  image?: string
  /** Docker Engine version inside the sandbox */
  engine?: string
  /** sandbox ports published on the learner's 127.0.0.1 */
  ports: number[]
  startedAt?: number
}

export type ClientMsg =
  | { t: "hello"; token: string; protocol: number }
  | { t: "term.start"; cols: number; rows: number }
  | { t: "term.input"; data: string }
  | { t: "term.resize"; cols: number; rows: number }
  | { t: "exec"; id: number; cmd: string; timeoutMs?: number }
  | { t: "write"; id: number; path: string; content: string; mode?: number }
  | { t: "reset"; id: number; mode: "soft" | "hard" }

export type ServerMsg =
  | { t: "welcome"; protocol: number; version: string; sandbox: SandboxInfo }
  | { t: "denied"; reason: string }
  | { t: "sandbox"; sandbox: SandboxInfo }
  | { t: "log"; line: string }
  | { t: "term.data"; data: string }
  | { t: "term.exit"; code: number }
  | { t: "result"; id: number; ok: true; data: unknown }
  | { t: "result"; id: number; ok: false; error: string }
