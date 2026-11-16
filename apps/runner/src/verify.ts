/**
 * Content check for course authors: runs every task's solution in the sandbox and
 * confirms its checks pass. Needs a running runner (bun run runner).
 *
 *   bun run verify                      all courses
 *   bun run verify docker               one course
 *   bun run verify docker/storage       one module (an old id from its aliases works too)
 *   bun run verify docker/storage/bind-mounts  one lesson, or …/exam for the module's exam
 *   bun run verify docker/storage vol   one item
 *   bun run verify --negative           checks must fail on a fresh sandbox (catches checks that always pass)
 *
 * Tasks are typed into a real terminal session, so interactive solutions
 * (docker run -it …, then commands, then exit) work too.
 */
import fs from "node:fs"
import path from "node:path"

import { buildAliasMap, resolveModule } from "@switchyard/kit/aliases"
import { buildExam, buildLesson, readOutline } from "@switchyard/kit/build"
import { dirFs, findRoot, readProfiles } from "@switchyard/kit/fs"
import { checkTimeoutMs, exerciseFileMode, runCheck } from "@switchyard/kit/grading"
import {
  type ClientMsg,
  DEFAULT_RUNNER_PORT,
  type ExecResult,
  MAX_EXEC_MS,
  PROTOCOL,
  type SandboxInfo,
  type SandboxReq,
  type ServerMsg,
  termId,
} from "@switchyard/kit/protocol"
import type { Check, ExerciseItem, TaskItem } from "@switchyard/kit/types"
import { atPromptEnd, PLAIN_PROMPT, plain } from "./prompt"
import { configDir } from "./settings"
import { settleAfter } from "./typing"
import { addonSets } from "./verify-addons"

const repo = findRoot(import.meta.dir)
const args = process.argv.slice(2)
const negative = args.includes("--negative")
const [scope = "", only = ""] = args.filter((a) => !a.startsWith("--"))
const port = Number(process.env.RUNNER_PORT ?? DEFAULT_RUNNER_PORT)
const tokenFile = path.join(configDir(), "runner.json")

const c = { green: (s: string) => `\x1b[32m${s}\x1b[0m`, red: (s: string) => `\x1b[31m${s}\x1b[0m`, dim: (s: string) => `\x1b[2m${s}\x1b[0m` }
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

let token: string
try {
  token = (JSON.parse(fs.readFileSync(tokenFile, "utf8")) as { token: string }).token
} catch {
  console.error(c.red(`No pairing code in ${tokenFile}. Start the runner once with bun run runner.`))
  process.exit(1)
}

/* ---------- collect items ---------- */
/** a task or exercise with the sandbox its lesson or exam needs, and the exam practical's own setup */
type Item = { where: string; req: SandboxReq; item: TaskItem | ExerciseItem; start?: string }
const items: Item[] = []
const profiles = readProfiles(repo)
const [scopeCourse = "", scopeModule = "", scopeLesson = ""] = scope.split("/")
for (const folder of fs.readdirSync(path.join(repo, "courses")).sort()) {
  const dir = path.join(repo, "courses", folder)
  if (!fs.existsSync(path.join(dir, "course.yaml")) || (scopeCourse && folder !== scopeCourse)) continue
  const cfs = dirFs(dir)
  const env = { folder, prefix: `courses/${folder}`, profiles }
  const src = readOutline(cfs, env)
  const course = src.course
  const mid = scopeModule && (resolveModule(buildAliasMap([course]), course.id, scopeModule) ?? scopeModule)
  if (mid && !course.modules.some((m) => m.id === mid)) {
    console.error(c.red(`${course.id} has no module "${scopeModule}".`))
    process.exit(1)
  }
  const mod = course.modules.find((m) => m.id === mid)
  if (scopeLesson && scopeLesson !== "exam" && !mod?.lessons.some((l) => l.id === scopeLesson)) {
    console.error(c.red(`${course.id}/${mid} has no lesson "${scopeLesson}".`))
    process.exit(1)
  }
  for (const m of course.modules) {
    if (mid && m.id !== mid) continue
    for (const l of m.lessons) {
      if (!l.ready || !l.sandbox || (scopeLesson && l.id !== scopeLesson)) continue
      for (const b of buildLesson(src, `${m.id}/${l.id}`, cfs, env).blocks)
        if (b.kind === "task" || b.kind === "exercise") items.push({ where: `${course.id}/${m.id}/${l.id}`, req: l.sandbox, item: b })
    }
    if (m.hasExam && m.sandbox && (!scopeLesson || scopeLesson === "exam")) {
      const { practical } = buildExam(src, m.id, cfs, env)
      for (const t of practical.tasks) items.push({ where: `${course.id}/${m.id}/exam`, req: m.sandbox, item: t, start: practical.setup })
    }
  }
}

/* ---------- runner connection ---------- */
const ws = new WebSocket(`ws://127.0.0.1:${port}/`, { headers: { Origin: `http://localhost:${port}` } } as unknown as string[])
let nextId = 1
const pending = new Map<number, { resolve: (v: unknown) => void; reject: (e: Error) => void }>()
/** terminal output per term id */
const terms = new Map<string, string>()
let sandbox: SandboxInfo | null = null
/** the learner's add-ons when verify connected, which it puts back at the end */
let learner: Record<string, string[]> = {}
let welcomed: () => void
const welcome = new Promise<void>((r) => (welcomed = r))

const send = (m: ClientMsg) => ws.send(JSON.stringify(m))
ws.addEventListener("message", (ev) => {
  const m = JSON.parse(String(ev.data)) as ServerMsg
  if (m.t === "result") {
    const p = pending.get(m.id)
    pending.delete(m.id)
    if (m.ok) p?.resolve(m.data)
    else p?.reject(new Error(m.error))
  } else if (m.t === "term.data") terms.set(m.term, (terms.get(m.term) ?? "") + m.data)
  else if (m.t === "term.exit") terms.delete(m.term)
  else if (m.t === "welcome") {
    sandbox = m.sandbox
    learner = m.wanted
    welcomed()
  } else if (m.t === "sandbox") sandbox = m.sandbox
  else if (m.t === "denied") {
    console.error(c.red(m.reason))
    process.exit(1)
  }
})
ws.addEventListener("open", () => send({ t: "hello", token, protocol: PROTOCOL }))
ws.addEventListener("error", () => {
  console.error(c.red(`Cannot reach the runner on 127.0.0.1:${port}. Start it with bun run runner.`))
  process.exit(1)
})
ws.addEventListener("close", (ev) => {
  if (ev.code !== 1000) {
    console.error(c.red(`The runner closed the connection (${ev.code} ${ev.reason}).`))
    process.exit(1)
  }
})

const call = <T>(build: (id: number) => ClientMsg) =>
  new Promise<T>((resolve, reject) => {
    const id = nextId++
    pending.set(id, { resolve: resolve as (v: unknown) => void, reject })
    send(build(id))
  })
const exec = (cmd: string, node = 1, timeoutMs = 60_000) => call<ExecResult>((id) => ({ t: "exec", id, cmd, node, timeoutMs }))
const reset = () => call((id) => ({ t: "reset", id, mode: "soft" }))

/** run a start, setup or before script; says how it failed, if it did, since the checks after it then fail for that reason */
async function prep(what: string, script: string, node: number): Promise<string[]> {
  const r = await exec(script, node, MAX_EXEC_MS)
  if (r.timedOut) return [`its ${what} ran out of time (${MAX_EXEC_MS / 60_000} minutes)`]
  if (r.code !== 0) return [`its ${what} exited ${r.code}: ${(r.stderr || r.stdout).trim().split("\n").at(-1) ?? ""}`]
  return []
}

/** open the node's terminal, in the shell the item's sandbox names, once; later calls reuse it */
async function terminal(node: number, shell?: string) {
  const term = termId(node, shell)
  if (terms.has(term)) return term
  terms.set(term, "")
  send({ t: "term.start", term, node, cols: 160, rows: 50, ...(shell ? { shell } : {}) })
  await settle(term, 30_000)
  send({ t: "term.input", term, data: PLAIN_PROMPT })
  await atPrompt(term, 10_000)
  return term
}

/** wait until the terminal has been quiet for a moment and ends in a prompt */
async function settle(term: string, maxMs: number) {
  const until = Date.now() + maxMs
  let last = terms.get(term) ?? ""
  let quietSince = Date.now()
  await sleep(300)
  while (Date.now() < until) {
    await sleep(100)
    const now = terms.get(term) ?? ""
    if (now !== last) {
      last = now
      quietSince = Date.now()
      continue
    }
    const quiet = Date.now() - quietSince
    if ((quiet >= 500 && atPromptEnd(now)) || quiet >= 3000) return
  }
}

/** the shell is sitting at a prompt, so nothing is running in it */
const idlePrompt = (term: string) => atPromptEnd(terms.get(term) ?? "")

/** bring a node's shell back to a prompt before typing a solution into it.
 *
 * There is one terminal per node for the whole run, so a solution that ran out of time leaves its
 * command still running. Without this, the next task's lines are typed into that busy shell, queue
 * behind it unseen, and never produce a prompt - so every later task on the node fails with "the
 * solution did not finish in time" for no defect of its own, and the failure list stops being a
 * list of independent defects. Interrupt the stuck command; if the shell cannot be brought back,
 * replace it. Costs nothing when the shell is already idle, which is the normal case. */
async function reclaim(node: number, shell?: string) {
  const term = await terminal(node, shell)
  if (idlePrompt(term)) return term
  for (let attempt = 0; attempt < 2; attempt++) {
    send({ t: "term.input", term, data: "\u0003" })
    await atPrompt(term, 10_000)
    if (idlePrompt(term)) return term
  }
  send({ t: "term.close", term })
  terms.delete(term)
  return await terminal(node, shell)
}

/** wait until the shell is back at its prompt and quiet, for as long as the last command takes */
async function atPrompt(term: string, maxMs: number) {
  const until = Date.now() + maxMs
  let last = terms.get(term) ?? ""
  let quietSince = Date.now()
  while (Date.now() < until) {
    await sleep(100)
    const now = terms.get(term) ?? ""
    if (now !== last) {
      last = now
      quietSince = Date.now()
    } else if (Date.now() - quietSince >= 500 && atPromptEnd(now)) return
  }
}

const interactive = /\s-(it|ti)\b|\s-i\s+-t\b|\s-t\s+-i\b/

let marker = 0
/** where the last solution's output starts in its terminal, for showing it when its checks fail */
let typed = { term: "", from: 0 }

/** the last lines the last solution's terminal showed: whether its commands found what setup made */
function typedTail(lines = 12) {
  const out = plain((terms.get(typed.term) ?? "").slice(typed.from)).replace(/\r/g, "")
  // without verify's own end marker and the bare prompts around it
  const shown = out.split("\n").filter((l) => l.trim() !== "" && !/__verify_\d+__|^%?\s*\$\s*$/.test(l))
  return shown.slice(-lines)
}

/** type lines into a node's shell, the one the item's sandbox names, and wait until they have all run */
async function type(node: number, shell: string | undefined, script: string, timeoutMs = 300_000) {
  const term = await reclaim(node, shell)
  typed = { term, from: (terms.get(term) ?? "").length }
  // A shell whose working directory was deleted under it - by a later lesson's setup clearing the
  // directory an earlier solution had cd'd into - keeps answering, and the `pwd` BUILTIN still
  // reports the old path because it reads $PWD, so nothing looks wrong. Every getcwd() fails
  // though: Compose refuses the project with "getwd: no such file or directory", and the CLI's
  // plugin discovery comes up empty, so `docker mcp ...` silently degrades into plain `docker` and
  // reports "unknown flag: --name". Both were full-run-only failures on tasks that pass alone,
  // which is exactly what reclaim() above exists to prevent. `/bin/pwd` is the external binary and
  // does call getcwd, so it detects what the builtin hides; the cd runs only when it is really
  // broken, leaving a task that builds on an earlier task's cd alone.
  send({ t: "term.input", term, data: "/bin/pwd >/dev/null 2>&1 || cd\r" })
  await atPrompt(term, timeoutMs)
  // type every line, comments and blank lines included: inside a heredoc they are content (a #! line, say)
  const lines = script.replace(/\s+$/, "").split("\n")
  const runsSudo = settleAfter(lines)
  for (const [i, l] of lines.entries()) {
    send({ t: "term.input", term, data: `${l}\r` })
    // an interactive container may pull an image first; wait for its prompt before typing on
    if (interactive.test(l)) await settle(term, 90_000)
    // wait for each line's own prompt before typing the next, not a fixed pause: a line whose
    // command runs longer than the pause (a `ping -c 50`, a build, a `wait-for`) still holds the
    // terminal when the next line is typed, which silently drops the `cap`s and checks that follow.
    // sudo is the sharpest case - it reads the next lines into its command's terminal and loses them
    // (typing.ts) - and a vm reboot can keep the terminal busy two minutes, so the wait runs as long
    // as the solution has. atPromptEnd matches a bare prompt too, so a line that never prints settles.
    else if (runsSudo[i]) await atPrompt(term, timeoutMs)
    else await atPrompt(term, timeoutMs)
  }
  // a command that reads the terminal while it runs, as the dev container CLI does, would swallow
  // a line typed ahead of it, so the marker waits for the prompt
  await atPrompt(term, timeoutMs)
  const tag = `__verify_${++marker}__`
  send({ t: "term.input", term, data: `echo ${tag}\r` })
  const until = Date.now() + timeoutMs
  const done = new RegExp(`(^|[\\n\\r])${tag}\\r?\\n`)
  while (Date.now() < until) {
    if (done.test(plain(terms.get(term) ?? ""))) return
    await sleep(200)
  }
  throw new Error("the solution did not finish in time")
}

/** run each check on its node, or the item's */
async function runChecks(checks: Check[], node: number) {
  const failures: string[] = []
  for (const ch of checks) {
    const out = await runCheck(ch, (cmd) => exec(cmd, ch.node ?? node, checkTimeoutMs(ch)))
    if (!out.ok) failures.push(`${ch.name}: ${out.reason ?? ""}${out.got ? `\n        got: ${out.got.split("\n").join("\n             ")}` : ""}`)
  }
  return failures
}

/** start the module's sandbox with exactly its add-ons, replacing whatever runs, and wait for every node */
let current = ""
async function ensure(req: SandboxReq) {
  const key = JSON.stringify(req)
  if (key === current && sandbox?.phase === "ready") return
  const addons = req.addons?.length ? ` and ${req.addons.join(", ")}` : ""
  process.stdout.write(c.dim(`starting ${req.profile} with ${req.nodes} node${req.nodes === 1 ? "" : "s"}${addons}…\n`))
  await sets.exact(req)
  await call((id) => ({ t: "sandbox.ensure", id, req, replace: true }))
  current = key
}

/* ---------- run ---------- */
await welcome
const sets = addonSets((profile, addons) => {
  process.stdout.write(c.dim(`${profile}'s add-ons: ${addons.length ? addons.join(", ") : "none"}\n`))
  return call((id) => ({ t: "addons", id, profile, addons }))
}, learner)
let passed = 0
let failed = 0
let skipped = 0
let lastWhere = ""
let recreated = false
for (const { where, req, item, start } of items) {
  if (only && item.id !== only) continue
  const label = `${where} › ${item.id}`
  const node = item.node ?? 1
  if (!item.solution && !negative) {
    skipped++
    console.log(`${c.dim("skip")}  ${label} ${c.dim("(no solution to run)")}`)
    continue
  }
  try {
    await ensure(req)
  } catch (e) {
    failed++
    console.log(`${c.red("FAIL")}  ${label}: the sandbox did not start: ${(e as Error).message}`)
    continue
  }
  if (negative) {
    // a fresh daemon once: checks may read `docker events`, which a soft reset keeps
    if (!recreated) await call((id) => ({ t: "reset", id, mode: "hard" }))
    recreated = true
    await reset()
    const notes = start ? await prep("start", start, node) : []
    if (item.kind === "exercise") await call((id) => ({ t: "write", id, path: item.file, content: item.starter, mode: exerciseFileMode(item), node }))
    if (item.kind === "exercise" && item.before) notes.push(...(await prep("before step", item.before, node)))
    // a task's setup is what the learner's "prepare" button does, so it is part of the untouched state
    if (item.kind === "task" && item.setup) notes.push(...(await prep("setup", item.setup, node)))
    const failures = await runChecks(item.checks, node)
    if (failures.length) {
      passed++
      console.log(`${c.green("ok")}    ${label} ${c.dim(`(${failures.length} of ${item.checks.length} checks fail untouched)`)}`)
    } else {
      failed++
      console.log(`${c.red("WEAK")}  ${label}: every check passes before the learner does anything`)
    }
    for (const n of notes) console.log(`      ${c.dim(n)}`)
    continue
  }
  try {
    // reset once per lesson: later tasks may build on earlier ones, as they do for a learner
    // and start an exam's practical the way its start button does
    const notes: string[] = []
    if (where !== lastWhere) {
      await reset()
      if (start) notes.push(...(await prep("start", start, node)))
    }
    lastWhere = where
    if (item.setup) notes.push(...(await prep("setup", item.setup, node)))
    // items without a solution were skipped above
    const solution = item.solution ?? ""
    if (item.kind === "exercise") {
      await call((id) => ({ t: "write", id, path: item.file, content: solution, mode: exerciseFileMode(item), node }))
      if (item.before) notes.push(...(await prep("before step", item.before, node)))
    } else {
      await type(node, req.shell, solution)
    }
    const failures = await runChecks(item.checks, node)
    if (failures.length) {
      failed++
      console.log(`${c.red("FAIL")}  ${label}`)
      for (const n of notes) console.log(`      ${c.dim(n)}`)
      for (const f of failures) console.log(`      ${f}`)
      // a check that finds nothing where the solution worked - a folder gone between setup and the
      // checks - is told apart from a solution that never found it by what the terminal showed
      if (item.kind !== "exercise") {
        console.log(`      ${c.dim("the solution's terminal ended with:")}`)
        for (const l of typedTail()) console.log(`        ${c.dim(l)}`)
      }
    } else {
      passed++
      console.log(`${c.green("ok")}    ${label}`)
    }
  } catch (e) {
    failed++
    console.log(`${c.red("FAIL")}  ${label}: ${(e as Error).message}`)
  }
}
try {
  await sets.restore()
} catch (e) {
  console.log(`${c.red("FAIL")}  putting your add-ons back: ${(e as Error).message}`)
  failed++
}
console.log(`\n${passed} passed, ${failed} failed, ${skipped} skipped`)
ws.close(1000)
process.exit(failed ? 1 : 0)
