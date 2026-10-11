import type { ExecResult } from "./protocol"
import type { Check, CommandItem, ExerciseItem, QuizItem } from "./types"

export type { ExecResult }

/** the mode an exercise's file is written with: shell scripts are executable */
export function exerciseFileMode(item: Pick<ExerciseItem, "lang" | "file">) {
  return item.lang === "shell" || item.file.endsWith(".sh") ? 0o755 : 0o644
}

/** trim, drop a leading "$ " prompt, collapse runs of whitespace */
export function normalizeCommand(s: string) {
  return s
    .trim()
    .replace(/^\$\s*/, "")
    .replace(/\s+/g, " ")
}

export function gradeCommand(item: CommandItem, input: string) {
  const n = normalizeCommand(input)
  if (!n) return false
  if (item.accept.some((a) => normalizeCommand(a) === n)) return true
  return !!item.pattern && new RegExp(item.pattern).test(n)
}

export function correctIndexes(item: QuizItem) {
  return item.options.flatMap((o, i) => (o.correct ? [i] : []))
}

/** `selected` holds indexes into item.options (not the shuffled order) */
export function gradeQuiz(item: QuizItem, selected: number[]) {
  const want = correctIndexes(item)
  const got = [...new Set(selected)].sort((a, b) => a - b)
  return want.length === got.length && want.every((v, i) => v === got[i])
}

/** CRLF to LF, strip trailing spaces on each line, trim the whole thing */
export function normalizeOutput(s: string) {
  return s
    .replace(/\r\n?/g, "\n")
    .split("\n")
    .map((l) => l.replace(/\s+$/, ""))
    .join("\n")
    .trim()
}

export interface CheckOutcome {
  ok: boolean
  /** short reason shown to the learner when it fails */
  reason?: string
  got?: string
}

export function evaluateCheck(check: Check, res: ExecResult): CheckOutcome {
  if (res.timedOut) return { ok: false, reason: "The check timed out." }
  const out = normalizeOutput(res.stdout)
  if (check.exit !== undefined && res.code !== check.exit) {
    return { ok: false, reason: `Exit code ${res.code}, expected ${check.exit}.`, got: out || normalizeOutput(res.stderr) }
  }
  if (check.expect !== undefined) {
    return out === normalizeOutput(check.expect)
      ? { ok: true }
      : { ok: false, reason: "The output is not what the check expects.", got: out || normalizeOutput(res.stderr) }
  }
  if (check.match !== undefined) {
    const re = new RegExp(`^(?:${check.match})$`)
    return re.test(out) ? { ok: true } : { ok: false, reason: "The output does not match what the check expects.", got: out || normalizeOutput(res.stderr) }
  }
  if (check.exit === undefined && res.code !== 0) return { ok: false, reason: `Exit code ${res.code}.`, got: normalizeOutput(res.stderr) || out }
  return { ok: true }
}

/** how long a check with `within` waits before running again */
export const RETRY_MS = 2000

/** how long one run of a check may take when it does not say */
export const CHECK_TIMEOUT_S = 30

/** one run of a check may take this long: its `timeout`, or 30 s */
export function checkTimeoutMs(check: Pick<Check, "timeout">): number {
  return (check.timeout ?? CHECK_TIMEOUT_S) * 1000
}

const pause = (ms: number) => new Promise<void>((r) => setTimeout(r, ms))

/**
 * Run a check: after `wait` seconds, once, or with `within`, again every 2 s while it fails, until it passes or
 * `within` seconds have gone by. Returns the last outcome; an error from `exec` is thrown, not retried.
 */
export async function runCheck(
  check: Check,
  exec: (cmd: string) => Promise<ExecResult>,
  clock: { sleep: (ms: number) => Promise<void>; now: () => number } = { sleep: pause, now: Date.now },
): Promise<CheckOutcome> {
  if (check.wait) await clock.sleep(check.wait * 1000)
  const until = clock.now() + (check.within ?? 0) * 1000
  for (;;) {
    const out = evaluateCheck(check, await exec(check.run))
    if (out.ok || clock.now() + RETRY_MS > until) return out
    await clock.sleep(RETRY_MS)
  }
}

/** deterministic shuffle, so an item keeps its order across renders and reloads */
export function seededOrder(n: number, seed: string) {
  let h = 2166136261
  for (let i = 0; i < seed.length; i++) h = Math.imul(h ^ seed.charCodeAt(i), 16777619)
  const rand = () => {
    h = Math.imul(h ^ (h >>> 15), 2246822507)
    h = Math.imul(h ^ (h >>> 13), 3266489909)
    h ^= h >>> 16
    return (h >>> 0) / 4294967296
  }
  const a = Array.from({ length: n }, (_, i) => i)
  for (let i = n - 1; i > 0; i--) {
    const j = Math.floor(rand() * (i + 1))
    ;[a[i], a[j]] = [a[j], a[i]]
  }
  return a
}
