/**
 * Content check for course authors: runs every task's solution in the sandbox and
 * confirms its checks pass. Needs a running runner (bun run runner).
 *
 *   bun run verify                 all courses
 *   bun run verify docker/m01      one module
 *   bun run verify docker/m01 ps-demo   one item
 *   bun run verify --negative      checks must fail on a fresh sandbox (catches checks that always pass)
 *
 * Tasks are typed into a real terminal session, so interactive solutions
 * (docker run -it …, then commands, then exit) work too.
 */
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import WebSocket from "ws"

import { compileExam, compileLesson, expandIncludes } from "@switchyard/kit/compiler"
import { evaluateCheck } from "@switchyard/kit/grading"
import { type ClientMsg, DEFAULT_RUNNER_PORT, type ExecResult, PROTOCOL, type ServerMsg } from "@switchyard/kit/protocol-v1"
import type { Check, ExerciseItem, TaskItem } from "@switchyard/kit/types"

const root = path.resolve(import.meta.dirname, "../../../courses")
const args = process.argv.slice(2)
const negative = args.includes("--negative")
const [scope = "", only = ""] = args.filter((a) => !a.startsWith("--"))
const port = Number(process.env.RUNNER_PORT ?? DEFAULT_RUNNER_PORT)
const token = (JSON.parse(fs.readFileSync(path.join(process.env.XDG_CONFIG_HOME ?? path.join(os.homedir(), ".config"), "switchyard/runner.json"), "utf8")) as { token: string }).token

const c = { green: (s: string) => `\x1b[32m${s}\x1b[0m`, red: (s: string) => `\x1b[31m${s}\x1b[0m`, dim: (s: string) => `\x1b[2m${s}\x1b[0m` }

/* ---------- runner connection ---------- */
const ws = new WebSocket(`ws://127.0.0.1:${port}/`, { headers: { Origin: `http://localhost:${port}` } })
let nextId = 1
const pending = new Map<number, { resolve: (v: unknown) => void; reject: (e: Error) => void }>()
let term = ""
let readyResolve: () => void
const ready = new Promise<void>((r) => (readyResolve = r))
const send = (m: ClientMsg) => ws.send(JSON.stringify(m))
ws.on("message", (raw) => {
  const m = JSON.parse(String(raw)) as ServerMsg
  if (m.t === "result") {
    const p = pending.get(m.id)
    pending.delete(m.id)
    if (m.ok) p?.resolve(m.data)
    else p?.reject(new Error(m.error))
  } else if (m.t === "term.data") term += m.data
  else if ((m.t === "welcome" || m.t === "sandbox") && m.sandbox.phase === "ready") readyResolve()
  else if (m.t === "denied") {
    console.error(c.red(m.reason))
    process.exit(1)
  }
})
ws.on("open", () => send({ t: "hello", token, protocol: PROTOCOL }))
ws.on("error", (e) => {
  console.error(c.red(`Cannot reach the runner on 127.0.0.1:${port}: ${e.message}. Start it with bun run runner.`))
  process.exit(1)
})
const call = <T>(build: (id: number) => ClientMsg) =>
  new Promise<T>((resolve, reject) => {
    const id = nextId++
    pending.set(id, { resolve: resolve as (v: unknown) => void, reject })
    send(build(id))
  })
const exec = (cmd: string, timeoutMs = 60_000) => call<ExecResult>((id) => ({ t: "exec", id, cmd, timeoutMs }))
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

let marker = 0
/** type lines into the shell and wait until they have all run */
async function type(script: string, timeoutMs = 120_000) {
  // type every line, comments and blank lines included: inside a heredoc they are content (a #! line, say)
  const lines = script.replace(/\s+$/, "").split("\n")
  for (const l of lines) {
    send({ t: "term.input", data: `${l}\r` })
    await sleep(l.includes(" -it ") ? 1500 : 250)
  }
  const tag = `__verify_${++marker}__`
  send({ t: "term.input", data: `echo ${tag}\r` })
  const until = Date.now() + timeoutMs
  while (Date.now() < until) {
    if (new RegExp(`(^|[\\n\\r])${tag}\\r?\\n`).test(term)) return
    await sleep(200)
  }
  throw new Error("the solution did not finish in time")
}

async function runChecks(checks: Check[]) {
  const failures: string[] = []
  for (const ch of checks) {
    if (ch.wait) await sleep(ch.wait * 1000)
    const res = await exec(ch.run, 30_000)
    const out = evaluateCheck(ch, res)
    if (!out.ok) failures.push(`${ch.name}: ${out.reason ?? ""}${out.got ? `\n        got: ${out.got.split("\n").join("\n             ")}` : ""}`)
  }
  return failures
}

/* ---------- collect items ---------- */
type Item = { where: string; item: TaskItem | ExerciseItem }
const items: Item[] = []
for (const course of fs.readdirSync(root)) {
  const cdir = path.join(root, course)
  if (!fs.existsSync(path.join(cdir, "modules"))) continue
  for (const mod of fs.readdirSync(path.join(cdir, "modules"))) {
    const mdir = path.join(cdir, "modules", mod)
    if (!fs.statSync(mdir).isDirectory() || (scope && !`${course}/${mod}`.startsWith(scope))) continue
    for (const f of fs.readdirSync(mdir).sort()) {
      const full = path.join(mdir, f)
      if (!f.endsWith(".md") && f !== "exam.yaml") continue
      const src = expandIncludes(fs.readFileSync(full, "utf8"), full, (p) => fs.readFileSync(p, "utf8"))
      if (f.endsWith(".md")) {
        const l = compileLesson(src, full)
        for (const b of l.blocks) if (b.kind === "task" || b.kind === "exercise") items.push({ where: `${course}/${mod}/${l.id}`, item: b })
      } else if (f === "exam.yaml") {
        for (const t of compileExam(src, full).practical.tasks) items.push({ where: `${course}/${mod}/exam`, item: t })
      }
    }
  }
}

/* ---------- run ---------- */
await ready
send({ t: "term.start", cols: 160, rows: 50 })
await sleep(1500)
let passed = 0
let failed = 0
let skipped = 0
let lastWhere = ""
for (const { where, item } of items) {
  if (only && item.id !== only) continue
  const label = `${where} › ${item.id}`
  if (!item.solution && !negative) {
    skipped++
    console.log(`${c.dim("skip")}  ${label} ${c.dim("(no solution to run)")}`)
    continue
  }
  if (negative) {
    await call((id) => ({ t: "reset", id, mode: "soft" }))
    if (item.kind === "exercise") await call((id) => ({ t: "write", id, path: item.file, content: item.starter, mode: 0o755 }))
    if (item.kind === "exercise" && item.before) await exec(item.before, 60_000)
    // a task's setup is what the learner's "prepare" button does, so it is part of the untouched state
    if (item.kind === "task" && item.setup) await exec(item.setup, 120_000)
    const failures = await runChecks(item.checks)
    if (failures.length) {
      passed++
      console.log(`${c.green("ok")}    ${label} ${c.dim(`(${failures.length} of ${item.checks.length} checks fail untouched)`)}`)
    } else {
      failed++
      console.log(`${c.red("WEAK")}  ${label}: every check passes before the learner does anything`)
    }
    continue
  }
  try {
    // reset once per lesson: later tasks may build on earlier ones, as they do for a learner
    if (where !== lastWhere) await call((id) => ({ t: "reset", id, mode: "soft" }))
    lastWhere = where
    if (item.setup) await exec(item.setup, 120_000)
    if (item.kind === "exercise") {
      await call((id) => ({ t: "write", id, path: item.file, content: item.solution!, mode: item.file.endsWith(".sh") ? 0o755 : 0o644 }))
      if (item.before) await exec(item.before, 60_000)
    } else {
      await type(item.solution ?? "")
    }
    const failures = await runChecks(item.checks)
    if (failures.length) {
      failed++
      console.log(`${c.red("FAIL")}  ${label}`)
      for (const f of failures) console.log(`      ${f}`)
    } else {
      passed++
      console.log(`${c.green("ok")}    ${label}`)
    }
  } catch (e) {
    failed++
    console.log(`${c.red("FAIL")}  ${label}: ${(e as Error).message}`)
  }
}
console.log(`\n${passed} passed, ${failed} failed, ${skipped} skipped`)
ws.close()
process.exit(failed ? 1 : 0)
