# Rust Course Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the `rust` course ("Rust from zero to pro", 35 modules, 234 lessons) on Switchyard, with VS Code and rust-analyzer in the sandbox, graded by tests the learner never sees.

**Architecture:** Phase A adds what the course needs to the platform (a per-check timeout, module references that skip code, an `editor` profile key, the editor's token and port in the runner, an Editor tab and Rust in the exercise editor) and builds the `rust` sandbox profile, running the spec's six spikes on it. Phases B to F write the modules in order, one commit each, with every console block captured in the sandbox, and run `verify` once per phase. The last tasks publish the course, release the runner and deploy the site.

**Tech Stack:** Bun 1.3, TypeScript 5.9, React 19, CodeMirror 6 (`@codemirror/lang-rust`), Docker Engine API, Debian trixie, rustup, Rust 1.99.0, openvscode-server 1.109.5, rust-analyzer, CodeLLDB.

**Spec:** `docs/superpowers/specs/2026-10-11-rust-course-design.md`. Module lessons and objectives (§2), the profile (§3), the editor (§4), grading (§5), platform changes (§6), spikes (§7) and the coverage map (§9) are defined there and not repeated here.

## Global Constraints

- Rust 1.99.0, edition 2024, for everything learners run. One pinned nightly only for Miri and `cargo expand`.
- openvscode-server 1.109.5, rust-analyzer extension 0.4.3079, CodeLLDB 1.12.3. Every download is pinned and checked against a SHA-256 before use.
- No subagents and no workflows. One commit per task, with `git commit -F <message file>`; read the message back with `git log -1`.
- The gate is `bun run lint && bun run typecheck && bun run test && bun run check && bun run build`, written to a log file in the scratchpad, and its exit status is read from `$?`, never through a pipe into `tail`.
- Checks compare standard output only. Rust checks use the helpers (`sy-test`, `sy-build`, `sy-lint`, `sy-run`) with `expect: ok` or an exact line. No check matches a duration, a size that varies, or a count that depends on sandbox state.
- A check gets 30 seconds unless it sets `timeout` (1 to 300). Any check that compiles sets `timeout` from spike B1's measurements.
- Lesson output is real: captured in the `rust` sandbox with the pinned toolchain. Long output may be trimmed with `…`, never invented.
- Content uses they/them, and never shows usernames, home paths, other projects, real tokens or the editor's token.
- Host: temporary files go to the scratchpad, never `/tmp`. Check `df -h /System/Volumes/Data` before any download or image build over 500 MB. Docker Desktop's VM resources are not changed. Containers are removed with `docker rm -f -v`.
- Never two `verify` runs or captures at once. The runner reads profiles at start, so it is restarted after any profile change.
- The Docker course compiles to the same output after every kit change.

## Review Focus

1. **A project folder that already exists when the learner presses Set up** must be kept as it is. Pinned in the Module procedure (step M6): every project setup runs twice in the node, and the second run must leave the folder unchanged.
2. **The editor's port is busy on the learner's machine.** The runner must pick a free port and report it. Pinned in Task 4 (`editorHostPort` test).
3. **A check that times out in the middle of `sy-test`** must leave nothing in the learner's folder. Pinned in Task 6 step 9.
4. **Cargo's `[[bin]]` and `[[package]]`, and Rust's `[[0]]`**, in code fences, inline code and kit code fields must not break the build. Pinned in Task 2's tests.
5. **A recreated sandbox** must refuse the old editor URL. Pinned in Task 4 (a new token per node 1) and Task 7 step 4 (the old token is refused).

---

## File structure

| File | Responsibility |
| --- | --- |
| `packages/kit/src/types.ts` | `Check.timeout`, `TaskItem.folder` |
| `packages/kit/src/compiler/items.ts` | validates `timeout` and `folder` |
| `packages/kit/src/grading.ts` | `checkTimeoutMs()`, used by the site and `verify` |
| `packages/kit/src/compiler/refs.ts` | module references expanded in prose only |
| `packages/kit/src/compiler/blocks.ts` | exports `ITEM_LANGS` beside `BLOCK_LANGS` |
| `packages/kit/src/profile.ts` | the `editor` key |
| `packages/kit/src/protocol.ts` | `SandboxInfo.editor` |
| `apps/runner/src/sandbox.ts` | editor token, port and `SandboxInfo.editor` |
| `apps/runner/src/editor.ts` | `freePort()`, `editorHostPort()` (new) |
| `apps/runner/src/verify.ts` | checks run with `checkTimeoutMs()` |
| `apps/web/src/blocks/checks.tsx` | checks run with `checkTimeoutMs()` |
| `apps/web/src/blocks/code-editor.tsx` | Rust language |
| `apps/web/src/blocks/task.tsx` | "Open in the editor" for tasks with `folder` |
| `apps/web/src/sandbox/editor.ts` | `editorUrl()`, `openEditor()` (new) |
| `apps/web/src/sandbox/terminal-dock.tsx` | the Editor tab |
| `sandboxes/rust/profile.yaml` | the `rust` profile |
| `sandboxes/rust/files/usr/local/bin/sy-node` | node 1's supervisor: keeps the editor running |
| `sandboxes/rust/files/usr/local/bin/sy-test`, `sy-build`, `sy-lint`, `sy-run` | grading helpers |
| `sandboxes/rust/files/root/.openvscode-server/data/Machine/settings.json` | VS Code machine settings |
| `sandboxes/rust/files/opt/sy-crates/Cargo.toml` | every crate version the course uses |
| `courses/rust/course.yaml` | the outline: 35 modules, 234 lessons |
| `courses/rust/modules/<module>/<lesson>.md`, `exam.yaml` | lessons and exams |
| `courses/rust/diagrams/*.tsx`, `names.json` | diagrams |

---

## Phase A: platform and sandbox

### Task 1: A timeout per check

**Files:**
- Modify: `packages/kit/src/types.ts` (interface `Check`)
- Modify: `packages/kit/src/compiler/items.ts` (function `checks`)
- Modify: `packages/kit/src/grading.ts`
- Modify: `apps/web/src/blocks/checks.tsx:27`
- Modify: `apps/runner/src/verify.ts:262`
- Test: `packages/kit/test/items.test.ts` (new), `packages/kit/test/grading.test.ts`

**Interfaces:**
- Produces: `Check.timeout?: number` (seconds); `checkTimeoutMs(check: Pick<Check, "timeout">): number`; `CHECK_TIMEOUT_S = 30`.

- [ ] **Step 1: Write the failing tests**

`packages/kit/test/items.test.ts`:

```ts
import { describe, expect, it } from "bun:test"

import { compileTask } from "../src/compiler/items"

const task = (check: Record<string, unknown>, extra: Record<string, unknown> = {}) =>
  compileTask({ id: "t", title: "T", goal: "G", checks: [{ name: "c", run: "true", ...check }], ...extra }, "lesson.md", 1)

describe("check timeout", () => {
  it("keeps a whole number of seconds from 1 to 300", () => {
    expect(task({ timeout: 120 }).checks[0].timeout).toBe(120)
    expect(task({ timeout: 1 }).checks[0].timeout).toBe(1)
    expect(task({ timeout: 300 }).checks[0].timeout).toBe(300)
  })
  it("leaves it out when the check does not set it", () => {
    expect(task({}).checks[0].timeout).toBeUndefined()
  })
  for (const bad of [0, 301, 1.5, "60", -5])
    it(`refuses ${JSON.stringify(bad)}`, () => {
      expect(() => task({ timeout: bad })).toThrow('check "c": "timeout" must be a whole number of seconds from 1 to 300')
    })
})
```

In `packages/kit/test/grading.test.ts`, add `checkTimeoutMs` to the import from `../src/grading` and append:

```ts
describe("checkTimeoutMs", () => {
  it("gives a check 30 seconds unless it sets timeout", () => {
    expect(checkTimeoutMs({})).toBe(30_000)
    expect(checkTimeoutMs({ timeout: 120 })).toBe(120_000)
  })
})
```

- [ ] **Step 2: Run them and see them fail**

Run: `cd packages/kit && bun test test/items.test.ts test/grading.test.ts`
Expected: FAIL. `timeout` comes back undefined, and `checkTimeoutMs` is not exported.

- [ ] **Step 3: Implement**

`types.ts`, in `interface Check` after `within`:

```ts
  /** seconds one run of the check may take before it fails as timed out (default 30, at most 300) */
  timeout?: number
```

`items.ts`: add `import { MAX_EXEC_MS } from "../protocol"` and, in `checks()` after `secs("within", 120)`:

```ts
    if (co.timeout !== undefined) {
      const v = co.timeout
      const max = MAX_EXEC_MS / 1000
      if (typeof v !== "number" || !Number.isInteger(v) || v < 1 || v > max)
        throw new ContentError(file, line, `check "${check.name}": "timeout" must be a whole number of seconds from 1 to ${max}`)
      check.timeout = v
    }
```

`grading.ts`, after `RETRY_MS`:

```ts
/** how long one run of a check may take when it does not say */
export const CHECK_TIMEOUT_S = 30

/** one run of a check may take this long: its `timeout`, or 30 s */
export function checkTimeoutMs(check: Pick<Check, "timeout">): number {
  return (check.timeout ?? CHECK_TIMEOUT_S) * 1000
}
```

`checks.tsx:27`: `runner.exec(cmd, { node: c.node ?? node, timeoutMs: checkTimeoutMs(c) })`, importing `checkTimeoutMs` from `@switchyard/kit/grading`.

`verify.ts:262`: `exec(cmd, ch.node ?? node, checkTimeoutMs(ch))`, importing it beside `runCheck`.

- [ ] **Step 4: Run the tests and the gate**

Run: `cd packages/kit && bun test`, then the gate (Global Constraints).
Expected: all pass; gate exit 0.

- [ ] **Step 5: Commit**

`kit, web, runner: a check can set its own timeout, from 1 to 300 seconds, 30 when it does not`

### Task 2: Module references skip code

**Files:**
- Modify: `packages/kit/src/compiler/blocks.ts:9-18` (export `ITEM_LANGS`)
- Modify: `packages/kit/src/compiler/refs.ts`
- Test: `packages/kit/test/refs.test.ts` (new)

**Interfaces:**
- Consumes: `BLOCK_LANGS` from `blocks.ts`.
- Produces: `ITEM_LANGS: ReadonlySet<string>`; `expandModuleRefs()` keeps its signature.

- [ ] **Step 1: Record the Docker course's compiled output**

Run: `bun run build` (web), then copy `apps/web/dist` to `<scratch>/dist-before-refs` with `rsync -a`.

- [ ] **Step 2: Write the failing tests**

`packages/kit/test/refs.test.ts`:

```ts
import { describe, expect, it } from "bun:test"

import { expandModuleRefs } from "../src/compiler/refs"

const numbers = new Map([["ownership", 3], ["testing", 14]])
const md = (s: string) => expandModuleRefs(s, "m/lesson.md", numbers)
const yml = (s: string) => expandModuleRefs(s, "m/exam.yaml", numbers)

describe("module references", () => {
  it("expands prose", () => {
    expect(md("See [[ownership]].")).toBe("See Module 3.")
  })
  it("skips inline code", () => {
    expect(md("Add a `[[bin]]` table, as [[testing]] shows.")).toBe("Add a `[[bin]]` table, as Module 14 shows.")
    expect(md("``a `[[bin]]` b`` and [[ownership]]")).toBe("``a `[[bin]]` b`` and Module 3")
  })
  it("skips code fences of every language that is not a kit block", () => {
    const src = "```toml\n[[bin]]\nname = \"x\"\n```\n```rust\nlet a = [[0]];\n```\n~~~console\n[[package]]\n~~~"
    expect(md(src)).toBe(src)
  })
  it("expands callout and diagram prose but not their inline code", () => {
    expect(md("```tip\nSee [[ownership]], not `[[bin]]`.\n```")).toBe("```tip\nSee Module 3, not `[[bin]]`.\n```")
    expect(md("```diagram x\nAs in [[testing]].\n```")).toBe("```diagram x\nAs in Module 14.\n```")
  })
  it("skips a code fence nested in a callout", () => {
    const src = "````warning\nRead [[ownership]].\n```toml\n[[bin]]\n```\n````"
    expect(md(src)).toBe("````warning\nRead Module 3.\n```toml\n[[bin]]\n```\n````")
  })
  it("expands the prose fields of kit items and skips their code fields", () => {
    const src = [
      "```task",
      "id: t",
      "goal: Like [[ownership]], add `[[bin]]`.",
      "checks:",
      "  - name: As in [[testing]]",
      "    run: |",
      "      grep -c '[[bin]]' Cargo.toml",
      "    expect: \"[[bin]]\"",
      "solution: |",
      "  printf '[[bin]]\\n' >> Cargo.toml",
      "hints:",
      "  - See [[testing]].",
      "```",
    ].join("\n")
    expect(md(src)).toBe(src.replace("Like [[ownership]]", "Like Module 3").replace("As in [[testing]]", "As in Module 14").replace("See [[testing]].", "See Module 14."))
  })
  it("treats a whole .yaml file as kit YAML", () => {
    const src = "title: \"[[ownership]] exam\"\npractical:\n  tasks:\n    - id: p\n      setup: |\n        echo '[[bin]]'\n      goal: See [[testing]]."
    expect(yml(src)).toBe(src.replace("[[ownership]] exam", "Module 3 exam").replace("See [[testing]].", "See Module 14."))
  })
  it("still reports unknown modules in prose, with the line", () => {
    expect(() => md("one\nSee [[nope]].")).toThrow("names no module")
  })
})
```

- [ ] **Step 3: Run them and see them fail**

Run: `cd packages/kit && bun test test/refs.test.ts`
Expected: FAIL in every test that has code; the prose test passes.

- [ ] **Step 4: Implement**

`blocks.ts`: after `const ITEMS = …`, add `export const ITEM_LANGS: ReadonlySet<string> = ITEMS`.

`refs.ts`, replacing the body of `expandModuleRefs` (keep the doc comment, add the paragraph below to it):

```ts
import { BLOCK_LANGS, ITEM_LANGS } from "./blocks"
import { ContentError } from "./errors"

const REF = /\[\[([a-z0-9][a-z0-9-]*)\]\]/g
const FENCE = /^\s*(`{3,}|~{3,})\s*([^\s`]*)/
/** keys of kit items, exams and outlines whose values are commands, files or patterns */
const CODE_KEY = /^(\s*)(- )?(run|expect|match|setup|before|solution|starter|accept|pattern|not):(.*)$/
const SPAN = /(`+).+?\1/g

/** applies `f` to the parts of a line outside inline code spans */
function outsideCode(line: string, f: (text: string) => string): string {
  let out = ""
  let last = 0
  for (const m of line.matchAll(SPAN)) {
    out += f(line.slice(last, m.index)) + m[0]
    last = (m.index ?? 0) + m[0].length
  }
  return out + f(line.slice(last))
}

type Fence = { char: string; len: number; kind: "code" | "prose" | "yaml" }

const opens = (line: string): Fence | null => {
  const m = FENCE.exec(line)
  if (!m) return null
  const lang = m[2]
  const kind = ITEM_LANGS.has(lang) ? "yaml" : BLOCK_LANGS.has(lang) ? "prose" : "code"
  return { char: m[1][0], len: m[1].length, kind }
}

const closes = (line: string, f: Fence) => {
  const m = FENCE.exec(line)
  return !!m && m[1][0] === f.char && m[1].length >= f.len && !m[2] && line.trim() === m[1]
}

export function expandModuleRefs(src: string, file: string, numbers: ReadonlyMap<string, number>, lenient = false, self?: string): string {
  if (!src.includes("[[")) return src
  const expand = (text: string, line: number) =>
    text.replace(REF, (_, id: string) => {
      if (id === self && !lenient) {
        throw new ContentError(file, line, `[[${id}]] is the module this file is already in; write "this module's …" instead`)
      }
      const n = numbers.get(id)
      if (n !== undefined) return `Module ${n}`
      if (lenient) return "Module ?"
      throw new ContentError(file, line, `[[${id}]] names no module in course.yaml`)
    })
  const prose = (line: string, n: number) => outsideCode(line, (t) => expand(t, n))
  // YAML: the column of a code key whose value goes on in the more indented lines below it
  let codeAt: number | null = null
  const yaml = (line: string, n: number) => {
    const indent = line.length - line.trimStart().length
    if (codeAt !== null) {
      if (!line.trim() || indent > codeAt) return line
      codeAt = null
    }
    const k = CODE_KEY.exec(line)
    if (k) {
      const rest = k[4].trim()
      if (!rest || rest.startsWith("|") || rest.startsWith(">")) codeAt = k[1].length + (k[2] ? 2 : 0)
      return line
    }
    return prose(line, n)
  }
  if (/\.ya?ml$/.test(file)) return src.split("\n").map((line, i) => yaml(line, i + 1)).join("\n")
  const stack: Fence[] = []
  return src
    .split("\n")
    .map((line, i) => {
      const top = stack.at(-1)
      if (top && closes(line, top)) {
        stack.pop()
        codeAt = null
        return line
      }
      if (top?.kind === "code") return line
      if (!top || top.kind === "prose") {
        const f = opens(line)
        if (f) {
          stack.push(f)
          return line
        }
        return prose(line, i + 1)
      }
      return yaml(line, i + 1)
    })
    .join("\n")
}
```

Comment paragraph to add: "References are expanded in prose only. Rust (`[[0]]`) and Cargo's TOML (`[[bin]]`, `[[package]]`) use double brackets, so code fences other than kit blocks, inline code, and the code fields of kit items, exams and outlines are left as they are."

- [ ] **Step 5: Run the tests**

Run: `cd packages/kit && bun test`
Expected: PASS.

- [ ] **Step 6: Prove the Docker course is unchanged**

Run: `bun run build`, then `python3 -I <scratch>/treediff.py <scratch>/dist-before-refs apps/web/dist`.
Expected: no file differs. Then delete `<scratch>/dist-before-refs` with Python `shutil.rmtree`.

- [ ] **Step 7: Gate and commit**

`kit: module references are expanded in prose only, never in code fences, inline code or the code fields of kit blocks, because Rust and Cargo's TOML use double brackets; the Docker course compiles to the same output`

### Task 3: The `editor` profile key, `SandboxInfo.editor` and `TaskItem.folder`

**Files:**
- Modify: `packages/kit/src/profile.ts`, `packages/kit/src/protocol.ts`, `packages/kit/src/types.ts`, `packages/kit/src/compiler/items.ts`
- Test: `packages/kit/test/profile.test.ts`, `packages/kit/test/items.test.ts`

**Interfaces:**
- Produces: `Profile.editor?: { port: number }`; `SandboxInfo.editor?: { port: number; token: string }`; `TaskItem.folder?: string` (an absolute path in the sandbox).

- [ ] **Step 1: Write the failing tests**

Append to `profile.test.ts` (it already builds profiles from YAML; reuse its minimal valid profile string as `base`, adding keys to it):

```ts
describe("editor", () => {
  it("reads the editor's port", () => {
    expect(parseProfile(`${base}\nports: [8080-8089]\neditor: { port: 8090 }`, "p.yaml").editor).toEqual({ port: 8090 })
  })
  it("has no editor unless it says so", () => {
    expect(parseProfile(base, "p.yaml").editor).toBeUndefined()
  })
  it("refuses a port that ports already publishes", () => {
    expect(() => parseProfile(`${base}\nports: [8080-8090]\neditor: { port: 8090 }`, "p.yaml")).toThrow('"editor.port" 8090 is also in "ports"')
  })
  for (const bad of ["{ port: 0 }", "{ port: 70000 }", "{ port: 80.5 }", "{}", "8090"])
    it(`refuses editor: ${bad}`, () => {
      expect(() => parseProfile(`${base}\neditor: ${bad}`, "p.yaml")).toThrow('"editor" must be { port: N }')
    })
})
```

Append to `items.test.ts`:

```ts
describe("task folder", () => {
  it("keeps an absolute path", () => {
    expect(task({}, { folder: "/root/lab/minigrep" }).folder).toBe("/root/lab/minigrep")
  })
  for (const bad of ["lab/minigrep", "/root/lab/../etc", ""])
    it(`refuses ${JSON.stringify(bad)}`, () => {
      expect(() => task({}, { folder: bad })).toThrow('"folder" must be an absolute path without ".."')
    })
})
```

- [ ] **Step 2: Run them and see them fail**

Run: `cd packages/kit && bun test test/profile.test.ts test/items.test.ts`
Expected: FAIL (`editor` and `folder` are ignored).

- [ ] **Step 3: Implement**

`profile.ts`, in `interface Profile` after `ports`:

```ts
  /** VS Code in node 1: openvscode-server listens on this port inside the node, and the runner publishes it on 127.0.0.1 */
  editor?: { port: number }
```

and in `parseProfile`, before `return`:

```ts
  const portList = parsePorts(ports as string | (string | number)[])
  let editor: { port: number } | undefined
  if (o.editor !== undefined) {
    const e = o.editor as Obj
    const p = e && typeof e === "object" && !Array.isArray(e) ? e.port : undefined
    if (typeof p !== "number" || !whole(1, 65535)(p)) throw new ContentError(file, null, `"editor" must be { port: N }, N a whole number from 1 to 65535`)
    if (portList.includes(p)) throw new ContentError(file, null, `"editor.port" ${p} is also in "ports"`)
    editor = { port: p }
  }
```

returning `ports: portList,` and `...(editor ? { editor } : {}),`.

`protocol.ts`, in `interface SandboxInfo` after `ports`:

```ts
  /** VS Code in node 1, when the profile has one: its port on the learner's 127.0.0.1 and the token it wants */
  editor?: { port: number; token: string }
```

`types.ts`, in `interface TaskItem` after `setup`:

```ts
  /** the project folder the task works in, opened by the Editor tab: an absolute path in the sandbox */
  folder?: string
```

`items.ts`, in `compileTask`, after `setup`:

```ts
    ...folder(o, file, line),
```

with, beside `optional()`:

```ts
/** `folder:` on a task */
function folder(o: Obj, file: string, line: number | null): { folder?: string } {
  if (o.folder === undefined) return {}
  const v = o.folder
  if (typeof v !== "string" || !v.startsWith("/") || v.split("/").includes(".."))
    throw new ContentError(file, line, `"folder" must be an absolute path without ".."`)
  return { folder: v }
}
```

- [ ] **Step 4: Run the tests, the gate, commit**

Run: `cd packages/kit && bun test`, then the gate.
Commit: `kit: profiles can run an editor in node 1, the sandbox info carries its port and token, and a task can name its project folder`

### Task 4: The runner starts the editor's side

**Files:**
- Create: `apps/runner/src/editor.ts`
- Modify: `apps/runner/src/sandbox.ts` (`Active`, `createNode`, `publish`)
- Test: `apps/runner/test/editor.test.ts` (new)

**Interfaces:**
- Consumes: `Profile.editor`, `SandboxInfo.editor` (Task 3); `tarFiles()` from `docker.ts`.
- Produces: `freePort(): Promise<number>`; `portFree(port: number): Promise<boolean>` (moved from `sandbox.ts`); `editorHostPort(port, free?, pick?): Promise<number>`; `newEditorToken(): string`; the token file `/etc/switchyard/editor-token` (mode 0600) in node 1.

- [ ] **Step 1: Write the failing tests**

`apps/runner/test/editor.test.ts`:

```ts
import { describe, expect, it } from "bun:test"
import net from "node:net"

import { editorHostPort, freePort, newEditorToken, portFree } from "../src/editor"

describe("editor port", () => {
  it("keeps the profile's port when it is free", async () => {
    expect(await editorHostPort(8090, async () => true, async () => 5555)).toBe(8090)
  })
  it("picks another port when the profile's is busy", async () => {
    expect(await editorHostPort(8090, async () => false, async () => 5555)).toBe(5555)
  })
  it("finds a port that is really free, and sees a busy one", async () => {
    const p = await freePort()
    expect(p).toBeGreaterThan(0)
    expect(await portFree(p)).toBe(true)
    const s = net.createServer().listen(p, "127.0.0.1")
    await new Promise((r) => s.once("listening", r))
    expect(await portFree(p)).toBe(false)
    s.close()
  })
})

describe("editor token", () => {
  it("is 32 URL-safe characters, new every time", () => {
    const a = newEditorToken()
    expect(a).toMatch(/^[A-Za-z0-9_-]{32}$/)
    expect(newEditorToken()).not.toBe(a)
  })
})
```

- [ ] **Step 2: Run and see it fail**

Run: `cd apps/runner && bun test test/editor.test.ts`
Expected: FAIL, `../src/editor` does not exist.

- [ ] **Step 3: Implement**

`apps/runner/src/editor.ts`:

```ts
/**
 * VS Code in node 1 (profiles with `editor`): the port it is published on and the token it wants.
 * The token is new for every node 1, so a recreated sandbox refuses the old address.
 */
import crypto from "node:crypto"
import net from "node:net"

/** whether nothing listens on `port` on 127.0.0.1 */
export function portFree(port: number) {
  return new Promise<boolean>((resolve) => {
    const s = net.createServer()
    s.once("error", () => resolve(false))
    s.once("listening", () => s.close(() => resolve(true)))
    s.listen(port, "127.0.0.1")
  })
}

/** a port on 127.0.0.1 that nothing listens on, chosen by the system */
export function freePort() {
  return new Promise<number>((resolve, reject) => {
    const s = net.createServer()
    s.once("error", reject)
    s.listen(0, "127.0.0.1", () => {
      const { port } = s.address() as net.AddressInfo
      s.close(() => resolve(port))
    })
  })
}

/** the profile's own port when it is free, so the address stays the same; any free port otherwise */
export async function editorHostPort(port: number, free = portFree, pick = freePort): Promise<number> {
  return (await free(port)) ? port : pick()
}

/** 24 random bytes, 32 characters once encoded */
export const newEditorToken = () => crypto.randomBytes(24).toString("base64url")
```

`sandbox.ts`:
- delete its own `portFree` and import `editorHostPort, newEditorToken, portFree` from `./editor`;
- `interface Active`: add `/** VS Code in node 1: host port and token */ editor?: { port: number; token: string }`;
- `publish()`: add `editor: a?.editor,` after `ports`;
- `createNode()`: in the `if (first)` block, after the ports loop:

```ts
      if (p.editor) {
        a.editor = { port: await editorHostPort(p.editor.port), token: newEditorToken() }
        this.log(`The editor will be on 127.0.0.1:${a.editor.port}`)
      }
```

and build the bindings from both:

```ts
    const bindings: Record<string, { HostIp: string; HostPort: string }[]> = Object.fromEntries(
      ports.map((x) => [`${x}/tcp`, [{ HostIp: "127.0.0.1", HostPort: String(x) }]]),
    )
    if (first && p.editor && a.editor) bindings[`${p.editor.port}/tcp`] = [{ HostIp: "127.0.0.1", HostPort: String(a.editor.port) }]
```

using `ExposedPorts: Object.fromEntries(Object.keys(bindings).map((k) => [k, {}]))` and `PortBindings: bindings`. After the container is created and before it starts:

```ts
    if (first && a.editor) {
      // a file, not an environment variable, so the token never shows in the learner's `env`
      await this.docker.buffer("PUT", `/containers/${created.Id}/archive?path=/`, {
        raw: tarFiles([{ name: "etc/switchyard/editor-token", content: a.editor.token, mode: 0o600 }]),
        contentType: "application/x-tar",
      })
    }
```

- [ ] **Step 4: Run the tests and the gate**

Run: `cd apps/runner && bun test`, then the gate.
Expected: PASS.

- [ ] **Step 5: Commit**

`runner: profiles with an editor get a new token for every node 1, written to a file in the node, and the editor's port on 127.0.0.1, the profile's own or a free one`

### Task 5: The Editor tab and Rust in the exercise editor

**Files:**
- Create: `apps/web/src/sandbox/editor.ts`, `apps/web/src/sandbox/editor.test.ts`
- Modify: `apps/web/src/sandbox/terminal-dock.tsx`, `apps/web/src/blocks/task.tsx`, `apps/web/src/blocks/code-editor.tsx`, `apps/web/package.json`
- Test: `apps/web/src/blocks/code-editor.test.ts` (new)

**Interfaces:**
- Consumes: `SandboxInfo.editor` (Task 3), `TaskItem.folder` (Task 3).
- Produces: `editorUrl(e: { port: number; token: string }, folder?: string): string`; `openEditor(folder?: string): void`, which dispatches `switchyard:editor` with `{ folder }`; `language(lang: string): Extension` exported from `code-editor.tsx`.

- [ ] **Step 1: Add the dependency**

Run: `cd apps/web && bun add @codemirror/lang-rust`
Expected: `package.json` gains `"@codemirror/lang-rust"`; `bun.lock` changes.

- [ ] **Step 2: Write the failing tests**

`apps/web/src/sandbox/editor.test.ts`:

```ts
import { describe, expect, it } from "bun:test"

import { editorUrl } from "./editor"

describe("editorUrl", () => {
  it("points at 127.0.0.1 with the token", () => {
    expect(editorUrl({ port: 8090, token: "abc" })).toBe("http://127.0.0.1:8090/?tkn=abc")
  })
  it("opens a folder", () => {
    expect(editorUrl({ port: 5555, token: "abc" }, "/root/lab/minigrep")).toBe("http://127.0.0.1:5555/?tkn=abc&folder=%2Froot%2Flab%2Fminigrep")
  })
})
```

`apps/web/src/blocks/code-editor.test.ts`:

```ts
import { describe, expect, it } from "bun:test"
import { LanguageSupport } from "@codemirror/language"

import { language } from "./code-editor"

describe("language", () => {
  it("highlights Rust", () => {
    for (const l of ["rust", "rs"]) {
      const ext = language(l)
      expect(ext).toBeInstanceOf(LanguageSupport)
      expect((ext as LanguageSupport).language.name).toBe("rust")
    }
  })
})
```

- [ ] **Step 3: Run them and see them fail**

Run: `cd apps/web && bun test src/sandbox/editor.test.ts src/blocks/code-editor.test.ts`
Expected: FAIL (`./editor` missing; `language` not exported).

- [ ] **Step 4: Implement**

`apps/web/src/sandbox/editor.ts`:

```ts
/** VS Code in node 1, for profiles that have it */

/** the editor's address on the learner's machine, opening `folder` when given */
export function editorUrl(e: { port: number; token: string }, folder?: string): string {
  const u = new URL(`http://127.0.0.1:${e.port}/`)
  u.searchParams.set("tkn", e.token)
  if (folder) u.searchParams.set("folder", folder)
  return u.href
}

/** ask the sandbox dock to show the editor, on `folder` when given */
export function openEditor(folder?: string) {
  window.dispatchEvent(new CustomEvent("switchyard:editor", { detail: { folder } }))
}
```

`code-editor.tsx`: `import { rust } from "@codemirror/lang-rust"`, export `language`, and add before `default`:

```ts
    case "rust":
    case "rs":
      return rust() as LanguageSupport
```

`terminal-dock.tsx`:
- state: `const [view, setView] = useState<"term" | "editor">("term")`, `const [folder, setFolder] = useState<string>()`, `const [opened, setOpened] = useState(false)`; `const editor = sb.state.sandbox.editor`; `const showEditor = view === "editor" && !!editor`;
- `pick(n)` and the `switchyard:terminal` handler also call `setView("term")`;
- a second effect listens for `switchyard:editor`: `setFolder(detail.folder ?? folder)`, `setOpened(true)`, `setView("editor")`;
- the tablist renders when `nodes.length > 1 || editor`, with the node tabs (`aria-selected={!showEditor && n === node}`) and, when `editor`, one more tab:

```tsx
              <button
                type="button"
                role="tab"
                aria-selected={showEditor}
                onClick={() => {
                  setOpened(true)
                  setView("editor")
                }}
                className={cn(
                  "rounded px-2 py-0.5 text-xs text-muted-foreground transition-colors hover:text-foreground",
                  showEditor && "bg-background text-foreground shadow-sm",
                )}
              >
                Editor
              </button>
```

- while `showEditor`, the toolbar adds, before "Open the sandbox page":

```tsx
            <IconAction label="Open the editor in a new tab" onClick={() => editor && window.open(editorUrl(editor, folder), "_blank", "noopener")}>
              <AppWindowIcon className="size-3.5" />
            </IconAction>
```

- the ready body keeps the terminal and the editor mounted and hides the one not shown:

```tsx
        <div className="relative min-h-0 flex-1">
          <div className={cn("absolute inset-0", showEditor && "invisible")}>
            <Suspense fallback={<div className="h-full bg-card" />}>
              <Terminal key={`${node}:${epoch}`} node={node} />
            </Suspense>
          </div>
          {editor && opened && (
            <iframe
              title="VS Code"
              src={editorUrl(editor, folder)}
              allow="clipboard-read; clipboard-write; local-network-access"
              className={cn("absolute inset-0 size-full border-0 bg-background", !showEditor && "invisible")}
            />
          )}
        </div>
```

`task.tsx`: when `item.folder && sb.state.sandbox.editor`, render beside the setup button:

```tsx
          <Button variant="outline" size="sm" onClick={() => openEditor(item.folder)}>
            <CodeIcon className="size-3.5" />
            Open in the editor
          </Button>
```

- [ ] **Step 5: Run the tests and the gate**

Run: `cd apps/web && bun test`, then the gate.
Expected: PASS.

- [ ] **Step 6: Commit**

`web: an Editor tab beside the terminals for sandboxes with VS Code, with a new-tab link and "Open in the editor" on tasks that name a folder; Rust in the exercise editor`

### Task 6: The `rust` sandbox profile, with spikes T1, B1, D1, U1 and E2

**Files:**
- Create: `sandboxes/rust/profile.yaml`
- Create: `sandboxes/rust/files/usr/local/bin/{sy-node,sy-test,sy-build,sy-lint,sy-run}` (mode 755)
- Create: `sandboxes/rust/files/root/.openvscode-server/data/Machine/settings.json`
- Create: `sandboxes/rust/files/opt/sy-crates/Cargo.toml`, `sandboxes/rust/files/opt/sy-crates/src/lib.rs`
- Create: `sandboxes/rust/files/etc/profile.d/switchyard.sh`
- Test: `apps/runner/test/profiles.test.ts` (already loads every profile; it must load `rust`)
- Modify: `docs/superpowers/specs/2026-10-11-rust-course-design.md` §7 (results)

**Interfaces:**
- Consumes: `editor` (Task 3), the token file (Task 4).
- Produces: the commands `sy-test`, `sy-build`, `sy-lint`, `sy-run` (spec §5); `/run/sy-node.pid`; the container `switchyard-rust-1`; the crate set in `/opt/sy-crates/Cargo.toml` that lessons may use offline.

- [ ] **Step 1: Check the disk**

Run: `df -h /System/Volumes/Data`
Expected: at least 8 GiB free. Otherwise stop and free space (prune the build cache volume's stale files, never other projects' data).

- [ ] **Step 2: Resolve the pins**

For each download, fetch the published checksum where one exists, else download once into a new folder in the scratchpad and hash it (`shasum -a 256`). Record version, URL and SHA-256 for both `aarch64` and `x86_64`:
- `rustup-init` from `https://static.rust-lang.org/rustup/archive/<version>/<triple>/rustup-init` (checksum: the `.sha256` beside it);
- openvscode-server `v1.109.5` release tarballs `openvscode-server-v1.109.5-linux-{arm64,x64}.tar.gz`;
- rust-analyzer `0.4.3079` VSIX for `linux-arm64` and `linux-x64` from Open VSX (`https://open-vsx.org/api/rust-lang/rust-analyzer/<target>/0.4.3079/file/rust-lang.rust-analyzer-0.4.3079@<target>.vsix`, checksum from the `.sha256` endpoint);
- CodeLLDB `v1.12.3` `codelldb-linux-{arm64,x64}.vsix` from its GitHub release;
- Even Better TOML (`tamasfe.even-better-toml`), latest version on Open VSX;
- wasmtime, cargo-semver-checks and cbindgen: latest releases whose assets cover both architectures; cargo-expand is built with `cargo install --locked --version <latest>`;
- the nightly for Miri: the newest `nightly-YYYY-MM-DD` on or after 2026-10-01 whose manifest has `miri` and `rust-src` for both triples.

- [ ] **Step 3: Write the crate manifest**

`files/opt/sy-crates/Cargo.toml` lists, at the newest versions whose `rust-version` is at most 1.99: `rand`, `serde` (derive), `serde_json`, `toml`, `thiserror`, `anyhow`, `clap` (derive), `clap_complete`, `clap_mangen`, `tokio` (full), `tokio-util` (rt), `tokio-stream`, `bytes`, `futures`, `tracing`, `tracing-subscriber` (env-filter), `log`, `env_logger`, `rayon`, `proptest`, `criterion`, `syn` (full), `quote`, `proc-macro2`, `trybuild`, `tempfile`, `assert_cmd`, `predicates`, `cc`, `libc`, `dhat`, `crossbeam`, `parking_lot`, `once_cell`, `regex`, `itertools`, `bindgen`, `wasm-bindgen`, `walkdir`, `indicatif`, `anstream`, `ctrlc`, `signal-hook`, `directories`, `cargo_metadata`. `src/lib.rs` is empty. `prepare` runs `cargo fetch` and `cargo build --tests` on it so that both the downloads and a build of every crate are in the image (spike B1 decides whether the build stays).

- [ ] **Step 4: Write `profile.yaml`**

```yaml
name: rust
title: Rust
description: >-
  Rust 1.99.0 with rustup, Cargo and the course's crates, and VS Code with rust-analyzer in your
  browser. Nothing you build here touches your machine.
base: debian:trixie-slim
prepare: |
  c=${SWITCHYARD_CACHE:-/tmp/cache}
  mkdir -p "$c/files" "$c/apt" /etc/switchyard && touch /tmp/build-start
  fetch() { # URL [SHA-256]: a cached, checked copy; a stalled download resumes
    f=$c/files/${1##*/}
    [ -s "$f" ] || { curl -fsSL --retry 5 --retry-all-errors --speed-limit 1024 --speed-time 60 -C - -o "$f.part" "$1" && mv "$f.part" "$f"; }
    [ -z "${2:-}" ] || echo "$2  $f" | sha256sum -c --quiet || { rm -f "$f"; exit 1; }
    touch "$f" && echo "$f"
  }
  apt-get update -qq && apt-get install -y -qq --no-install-recommends -o Dir::Cache::archives="$c/apt" \
    ca-certificates curl git jq python3 rsync nano less procps iproute2 build-essential pkg-config \
    gdb lldb valgrind musl-tools libssl-dev >/dev/null
  case $(uname -m) in aarch64) t=aarch64-unknown-linux-gnu v=arm64 ;; *) t=x86_64-unknown-linux-gnu v=x64 ;; esac
  # … rustup-init, toolchains, components, targets, nightly + miri setup, editor, VSIXs, tools, crates:
  # one `fetch URL SHA` per pin from step 2, chosen by $v / $t
  find "$c/files" -mindepth 1 -maxdepth 1 ! -newer /tmp/build-start -exec rm -rf {} +
  rm -f /tmp/build-start
  [ -n "$SWITCHYARD_CACHE" ] || rm -rf "$c"
files: files/
entrypoint: [/usr/local/bin/sy-node]
shell: [bash, -l]
workdir: /root/lab
resources: { memory: 4096, cpus: 2 }
nodes: { default: 1, max: 1 }
ports: [8080-8089]
editor: { port: 8090 }
ready:
  run: curl -fsS -o /dev/null http://127.0.0.1:8090/version && rustc --version | cut -d' ' -f2
  timeout: 60
reset: |
  sup=$(cat /run/sy-node.pid 2>/dev/null)
  # every process but PID 1, exec roots (the terminals, and the exec running this reset),
  # this shell, its children and the editor's supervisor; the editor dies and comes back clean
  for d in /proc/[0-9]*; do
    p=${d#/proc/}
    case " 1 $$ $sup " in *" $p "*) continue ;; esac
    pp=$(sed -n 's/^PPid:[[:space:]]*//p' "$d/status" 2>/dev/null) || continue
    [ "$pp" = 0 ] || [ "$pp" = $$ ] || kill -9 "$p" 2>/dev/null
  done
  find /root/lab -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  rm -rf /root/.openvscode-server/data/User/workspaceStorage /root/.openvscode-server/data/User/History /var/cache/sy-grade
  true
```

The `# …` line in `prepare` stands for the concrete `fetch`/install lines written from step 2's table, in this order: rustup (`rustup-init -y --no-modify-path --profile minimal --default-toolchain 1.99.0`, then `rustup component add rustfmt clippy rust-src rust-analyzer llvm-tools`, `rustup target add <musl triple> wasm32-wasip2`, `rustup toolchain install <nightly> --profile minimal -c miri rust-src`, `cargo +<nightly> miri setup`); links from `/usr/local/bin` to every proxy in `/root/.cargo/bin` (exec'd checks get no login shell); openvscode-server into `/opt/openvscode-server`; the VSIXs with `--install-extension <file> --extensions-dir /opt/vscode-extensions`; the tools into `/usr/local/bin`; `cargo fetch` and the build of `/opt/sy-crates`.

- [ ] **Step 5: Write the supervisor and settings**

`files/usr/local/bin/sy-node`:

```sh
#!/bin/sh
# Node 1's main process: keeps VS Code running for the Editor tab, and restarts it when it
# exits (reset kills it to clear its state). The runner writes the token before the node starts.
echo $$ > /run/sy-node.pid
export HOME=/root PATH=/root/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
mkdir -p /root/lab
while :; do
  if [ -s /etc/switchyard/editor-token ]; then
    /opt/openvscode-server/bin/openvscode-server --host 0.0.0.0 --port 8090 \
      --connection-token-file /etc/switchyard/editor-token --default-folder /root/lab \
      --extensions-dir /opt/vscode-extensions --telemetry-level off >>/var/log/editor.log 2>&1
  fi
  sleep 1
done
```

`settings.json`:

```json
{
  "rust-analyzer.server.path": "/root/.cargo/bin/rust-analyzer",
  "rust-analyzer.check.command": "clippy",
  "rust-analyzer.inlayHints.typeHints.enable": true,
  "rust-analyzer.inlayHints.parameterHints.enable": true,
  "editor.formatOnSave": true,
  "[rust]": { "editor.defaultFormatter": "rust-lang.rust-analyzer" },
  "telemetry.telemetryLevel": "off",
  "workbench.startupEditor": "none",
  "workbench.tips.enabled": false,
  "security.workspace.trust.enabled": false,
  "update.mode": "none",
  "extensions.autoCheckUpdates": false,
  "extensions.autoUpdate": false
}
```

`files/etc/profile.d/switchyard.sh`: `export PATH="$HOME/.cargo/bin:$PATH"`, and a prompt like the Docker profile's.

- [ ] **Step 6: Write the grading helpers**

`sy-test`:

```sh
#!/bin/sh
# sy-test [dir]: run the test file on standard input against the project in dir, in a copy of it,
# so the learner's folder is never written to. Prints ok, or what failed.
dir=$(cd "${1:-.}" 2>/dev/null && pwd -P) || { echo "There is no folder ${1:-.}"; exit 1; }
root=$(cd "$dir" && cargo locate-project --workspace --message-format plain --offline 2>/dev/null) || { echo "There is no Cargo.toml in $dir"; exit 1; }
root=${root%/Cargo.toml}
pkg=$(cd "$dir" && cargo pkgid --offline 2>/dev/null | sed 's/.*[/#]\([^@#]*\)[@#].*/\1/')
key=$(printf %s "$root" | sha256sum | cut -c1-16)
work=/var/cache/sy-grade/$key
mkdir -p "$work/copy" "$work/target"
rsync -a --delete --exclude /target "$root/" "$work/copy/"
rel=${dir#"$root"}
mkdir -p "$work/copy$rel/tests" && cat > "$work/copy$rel/tests/zz_grade.rs"
out=$(cd "$work/copy$rel" && CARGO_TARGET_DIR=$work/target cargo test --offline --quiet --message-format short -p "$pkg" --test zz_grade 2>&1)
if [ $? -eq 0 ]; then echo ok; exit 0; fi
# failing tests with their messages, or the build's first errors
printf '%s\n' "$out" | awk '/^---- /{p=1} /^failures:$/{if(p)exit} p' | head -40 | grep . ||
  printf '%s\n' "$out" | grep -E '(^|: )error' | head -20
exit 1
```

`sy-build`:

```sh
#!/bin/sh
# sy-build [dir]: build the project; prints ok, or its error codes on one line ("error" for one without a code)
cd "${1:-.}" 2>/dev/null || { echo "There is no folder ${1:-.}"; exit 1; }
codes=$(cargo build --offline --message-format=json 2>/dev/null | jq -r '
  select(.reason == "compiler-message" and .message.level == "error")
  | select(.message.message | test("^aborting due to|^could not compile") | not)
  | .message.code.code // "error"' | sort -u | tr '\n' ' ')
[ -z "$codes" ] && { echo ok; exit 0; }
echo "${codes% }"; exit 1
```

`sy-lint`:

```sh
#!/bin/sh
# sy-lint [dir]: clippy with warnings as errors, then rustfmt; prints ok, or the lints and files that fail
cd "${1:-.}" 2>/dev/null || { echo "There is no folder ${1:-.}"; exit 1; }
lints=$(cargo clippy --offline --all-targets --message-format=json -- -D warnings 2>/dev/null | jq -r '
  select(.reason == "compiler-message" and (.message.level == "error" or .message.level == "warning"))
  | .message.code.code // empty' | sort -u)
files=$(cargo fmt --check -- -l 2>/dev/null | sed "s|^$(pwd -P)/||" | sort -u)
[ -z "$lints$files" ] && { echo ok; exit 0; }
printf '%s\n' $lints $files; exit 1
```

`sy-run`:

```sh
#!/bin/sh
# sy-run [dir] [args...]: build quietly, then run the program; prints only its standard output
d=.
[ $# -gt 0 ] && [ -d "$1" ] && { d=$1; shift; }
cd "$d" || exit 1
cargo build --offline --quiet 2>/dev/null || { echo "build failed: $(sy-build .)"; exit 1; }
exec cargo run --offline --quiet -- "$@" 2>/dev/null
```

- [ ] **Step 7: Build the image and start the sandbox (spike T1)**

Restart the runner (profiles are read at start): stop the background runner task, start `bun run runner > <scratch>/runner.log 2>&1` in the background. Start the sandbox with a script in the scratchpad that reads the pairing token from `~/.config/switchyard/runner.json`, sends `hello` and `sandbox.ensure {profile: "rust", nodes: 1}`, and waits for the result. Record the build's duration and `docker image inspect -f '{{.Size}}' <tag>`. Fetch every amd64 pin once into a new scratchpad folder and check its SHA-256; delete the folder afterwards.
Expected: phase `ready`; the ready line prints `1.99.0`.

- [ ] **Step 8: Spikes B1, D1, U1, E2**

In node 1 (`docker cp` a script in, run it from the file):
- B1: a project using serde, tokio and clap: time `cargo test` cold and warm, and `sy-test` on it cold and warm; read peak memory from `/sys/fs/cgroup/memory.peak` with VS Code open on the project and rust-analyzer indexed (open the editor URL in Playwright Chromium). Set `resources.memory` to peak × 1.25 rounded up to 512 MiB; keep or drop the prebuilt `/opt/sy-crates` build by whether it brings a cold `sy-test` under 120 s.
- D1: `rust-gdb -batch -ex 'break main' -ex run -ex bt target/debug/<bin>` stops at the breakpoint; CodeLLDB launches the same binary from VS Code.
- U1: `cargo +<nightly> miri test`, `cargo expand` and `cargo semver-checks --baseline-root <older copy>` succeed offline.
- E2: open the Markdown preview and rust-analyzer's "View Syntax Tree" in VS Code; in Playwright's network log, no request leaves 127.0.0.1.

- [ ] **Step 9: Pin the Review Focus cases for grading**

In node 1: a project whose grading test sleeps 40 s, run as `timeout -s KILL 5 sy-test p < slow.rs`. Expected: `p/tests` has no `zz_grade.rs`, `git -C p status --porcelain` is empty. A compile-fail project: `sy-build p` prints `E0382`. A clippy failure: `sy-lint p` prints `clippy::needless_return`.

- [ ] **Step 10: Record the results and commit**

Add each spike's result to the spec's §7 (date, numbers, decision). Run `bun test` in `apps/runner` (profiles test) and the gate.
Commit: `sandbox: the rust profile: Debian with Rust 1.99.0, a nightly for Miri, VS Code with rust-analyzer and CodeLLDB, the course's crates and the grading helpers; spikes T1, B1, D1, U1 and E2`

### Task 7: Spike E1, the Editor tab in browsers

**Files:**
- Modify: `docs/superpowers/specs/2026-10-11-rust-course-design.md` §7 (result)
- Possibly modify: `sandboxes/rust/files/usr/local/bin/sy-node`, `apps/web/src/sandbox/terminal-dock.tsx` (the fallbacks)

- [ ] **Step 1: Serve the site and open it in three engines**

Start the web dev server. With Playwright (Chromium, Firefox and WebKit; `df` first, the browsers are about 400 MB), pair with the runner, open a lesson of a course whose sandbox is `rust` (a scratch lesson in a draft course), open the Editor tab. Chromium runs with `--ip-address-space-overrides=127.0.0.1:<dev port>=public` so the page counts as public, as the live site does.

- [ ] **Step 2: Observe**

For each engine: the iframe loads VS Code; the token cookie is kept (the page is `localhost`, the frame `127.0.0.1`: a third-party frame); a file opens and rust-analyzer shows a diagnostic.
Expected: VS Code works in all three, or a clear failure per engine.

- [ ] **Step 3: Apply the fallback if one fails**

Cookie refused: start openvscode-server with `--without-connection-token` behind `--server-base-path /<token>` and make `editorUrl()` put the token in the path (update its test first). Frame refused by headers: the runner proxies the editor and drops them. Otherwise: the Editor tab shows only the new-tab link in that browser.

- [ ] **Step 4: The old token is refused**

Recreate the sandbox; request the old URL with `curl`. Expected: 403 (or the server's error page), not the workbench.

- [ ] **Step 5: Record and commit**

`docs: spike E1, VS Code in the Editor tab in Chromium, Firefox and WebKit` (plus any fallback code, with its tests).

### Task 8: The course skeleton

**Files:**
- Create: `courses/rust/course.yaml`, `courses/rust/package.json`, `courses/rust/tsconfig.json`, `courses/rust/diagrams/names.json` (via `new:course`)

- [ ] **Step 1: Scaffold**

Run: `bun run new:course rust`, then `bun install`.

- [ ] **Step 2: Write the outline**

`course.yaml`: `id: rust`, `title: Rust from zero to pro`, `status: draft`, `order: 2`, a tagline, `level: Beginner to advanced`, a description built on doc.rust-lang.org, `sandbox: { profile: rust, nodes: 1 }`, `sandboxNotes`, course resources (the Book, Rust by Example, the Reference, std, the Cargo book, the Rustonomicon, the Async Book, the Tokio tutorial, the API Guidelines, the Performance Book, the Rust Playground, This Week in Rust, Rustlings, Exercism's Rust track, Comprehensive Rust), and all 35 modules from spec §1 and §2 with `part`, `title`, `outcome` and every lesson's `id`, `title` and `objective` exactly as the spec words them.

- [ ] **Step 3: Check and commit**

Run: `bun run check` and the gate. Lessons not yet written are reported as outline-only, as in the Docker course's history.
Commit: `rust: the course outline, 35 modules and 234 lessons from the spec, as a draft`

---

## The Module procedure

Each module task (9 to 47) runs these steps with its own inputs.

- **M1 Sources.** Download the pages the module's lessons cite (the Book and the other books at the versions shipped with Rust 1.99.0, from their repositories), each into a new folder in the scratchpad, and read them. Note every section the coverage map gives this module.
- **M2 Capture.** Write the module's example code and commands as one shell script in the scratchpad, `docker cp` it into `switchyard-rust-1`, run it there from the file (`docker exec switchyard-rust-1 sh /root/cap.sh`), and keep the output. Projects live under `/root/lab`. Never `sh -s <` a script with a heredoc.
- **M3 Lessons.** One Markdown file per lesson, frontmatter as the Docker course's (`id`, `title`, `summary`, `minutes`, `objectives`, `sources`, `resources`). Every command, flag, field and line of output that matters is explained with its real output. Compiler errors are shown verbatim and their codes linked to the error index. Each lesson has quizzes or command questions and hands-on work: tasks graded by the helpers, or exercises with `lang: rust`. Project tasks set `folder:`.
- **M4 Diagrams.** The module's diagrams as components in `courses/rust/diagrams/`, registered in `names.json`, used with ```` ```diagram <name> ````.
- **M5 Exam.** `exam.yaml`: at least 20 questions (15 drawn), 20 minutes, pass at 80%, and 2 to 4 practical tasks (a checklist for self-checked work).
- **M6 Smoke-test the tasks.** In node 1, for each task: run its setup twice (the second run must change nothing), run every check (all must fail), run the solution, run every check (all must pass). Fix what does not.
- **M7 Check.** `bun run check` for the course, then the gate.
- **M8 Commit.** `rust: <Module title>, a new module: <what it teaches, the projects, the exam>`.

At the end of each phase, run `bun run verify rust/<module>` for each module of the phase, then `bun run verify --negative` scoped the same way, one run at a time, and fix every failure before the next phase.

---

## Phase B: foundations

### Task 9: Module 1, `getting-started`
Inputs: Book ch. 1–2, App. D; the rustup book; rustc's `--explain`. Projects: `hello` (rustc only), `hello_cargo`, `guessing_game` (the Book's crate version of `rand`). Diagrams: the toolchain map (rustup, proxies, rustc, Cargo, std, crates.io). The `the-editor` lesson grades edits the learner makes in VS Code (rename, quick fix) by the files they leave. Settles the lesson conventions; reread one finished lesson against the Docker course's before going on.

### Task 10: Module 2, `common-concepts`
Inputs: Book ch. 3, App. A–B; Reference: lexical structure, expressions, integer overflow, casts. Exercises with `lang: rust` for overflow and conversions. Diagram: integer types and their ranges.

### Task 11: Module 3, `ownership`
Inputs: Book ch. 4; Reference: memory model, borrow rules (via error index E0499, E0502, E0505, E0506, E0597, E0515, E0106, E0382). Diagrams: stack and heap of a `String`, a move, borrows over time (NLL). Compile-fail tasks use `sy-build`.

### Task 12: Module 4, `structs-and-methods`
Inputs: Book ch. 5, App. C; std::fmt. Project: `rectangles`. Diagram: struct layout and method receivers.

### Task 13: Module 5, `enums-and-patterns`
Inputs: Book ch. 6 and 19; Reference: patterns. Diagram: an enum's layout with its discriminant; where patterns appear.

### Task 14: Module 6, `modules-and-crates`
Inputs: Book ch. 7; Reference: crates and source files, modules, use declarations, visibility, names and preludes. Project: `restaurant`. Diagram: the module tree against the file tree. TOML fences with `[[bin]]` exercise Task 2.

### Task 15: Module 7, `collections`
Inputs: Book ch. 8; std::collections, std::string, std::vec, std::hash. Diagrams: `Vec` growth, a `String`'s UTF-8 bytes, a `HashMap`'s buckets.

### Task 16: Module 8, `error-handling`
Inputs: Book ch. 9; std::error, std::panic; thiserror and anyhow docs. Diagram: `?` and `From` along a call chain.

### Task 17: Verify phase B
Run `verify` and `verify --negative` for modules 1–8, one at a time. Fix and commit fixes per module (`rust: <module>: …`).

## Phase C: abstraction, testing and Cargo

### Task 18: Module 9, `generics-and-traits`
Inputs: Book ch. 10.1–10.2; std::convert, std::cmp, std::default, std::str::FromStr; Reference: generics, traits, implementations, coherence. Diagram: monomorphization.

### Task 19: Module 10, `lifetimes`
Inputs: Book ch. 10.3; Reference: lifetime elision, trait and lifetime bounds. Diagram: borrow regions in `longest`.

### Task 20: Module 11, `closures-and-iterators`
Inputs: Book ch. 13; std::iter; Reference: closure types. A `loops-vs-iterators` task compares `--emit asm` outputs by an invariant (both loops vectorize or neither does), never by timing. Diagram: an iterator pipeline pulled by `collect`.

### Task 21: Module 12, `smart-pointers`
Inputs: Book ch. 15; std::boxed, std::rc, std::cell, std::sync::{OnceLock, LazyLock}, std::borrow::Cow; Reference: destructors. Diagrams: `Rc` counts, a cycle and `Weak`.

### Task 22: Module 13, `trait-objects-and-advanced-traits`
Inputs: Book ch. 18 and 20.2–20.4; Reference: trait objects, dyn compatibility, associated items, the never type. Diagram: a vtable and a fat pointer.

### Task 23: Module 14, `testing`
Inputs: Book ch. 11; rustdoc book: documentation tests; rustc book: tests, instrumentation-based coverage; proptest book; tempfile, assert_cmd. Diagram: where unit, integration and doc tests live and how `cargo test` builds each.

### Task 24: Module 15, `project-minigrep`
Inputs: Book ch. 12 and 13.3. Project: `minigrep`, carried across all six lessons (each setup creates it as the previous lesson left it, only when missing).

### Task 25: Module 16, `cargo-in-depth`
Inputs: Book ch. 14; the Cargo book (profiles, specifying dependencies, overriding dependencies, resolver, features, workspaces, build scripts, registries, source replacement, config, environment variables, external tools, SemVer). The sandbox's own registry for publishing: a local registry served from node 1 (a git index over `git daemon` or `file://`, with `cargo publish --registry sy`). Diagram: the resolver's choice of versions and feature unification.

### Task 26: Verify phase C
As Task 17, for modules 9–16.

## Phase D: concurrency, async and macros

### Task 27: Module 17, `concurrency`
Inputs: Book ch. 16; std::thread, std::sync, std::sync::atomic, std::sync::mpsc; Nomicon: concurrency, atomics; rayon docs. Checks assert results and invariants, never interleavings or timings. Diagram: `Arc<Mutex<T>>` across threads; acquire and release.

### Task 28: Module 18, `async-fundamentals`
Inputs: Book ch. 17; Async Book parts 1–2; std::future, std::task, std::pin. Project: a small executor (`build-an-executor`). Diagram: an `async fn` as a state machine; poll and wake.

### Task 29: Module 19, `tokio`
Inputs: the Tokio tutorial and topics (bridging, graceful shutdown, tracing, testing); tokio, tokio-util, bytes docs. Project: the tutorial's mini-redis-style server on port 8080. Time-dependent tests use `tokio::time::pause`. Diagram: the runtime's workers and tasks.

### Task 30: Module 20, `project-web-server`
Inputs: Book ch. 21. Project: `hello` server on 127.0.0.1:8080, carried across lessons; checks use `curl` from the node.

### Task 31: Module 21, `declarative-macros`
Inputs: Book ch. 20.5; Reference: macros by example, follow-set ambiguity; the Little Book of Rust Macros (resource). `cargo expand` from the nightly (spike U1).

### Task 32: Module 22, `procedural-macros`
Inputs: Book ch. 20.5; Reference: procedural macros; syn, quote, proc-macro2, trybuild docs. Project: a workspace with a `proc-macro` crate.

### Task 33: Verify phase D
As Task 17, for modules 17–22.

## Phase E: the language in depth

### Task 34: Module 23, `types-and-layout`
Inputs: Reference: type layout, dynamically sized types, type coercions, casts, constant evaluation; Nomicon: data layout, type conversions; std::mem. Checks print sizes and alignments that the language guarantees (`repr(C)`, `Option<&T>`), never `repr(Rust)` sizes the compiler may change. Diagram: padding in `repr(C)` against reordered `repr(Rust)`.

### Task 35: Module 24, `advanced-lifetimes`
Inputs: Nomicon: ownership chapters; Reference: subtyping and variance, destructors, temporaries; Edition Guide 2024: tail expression and `if let` scopes, RPIT capture. Diagram: the variance table.

### Task 36: Module 25, `unsafe-rust`
Inputs: Book ch. 20.1; Reference: unsafety, behaviour considered undefined, inline assembly; Nomicon: uninitialized memory, implementing Vec; Miri's README. Inline assembly examples for both `aarch64` and `x86_64`, chosen by `cfg`. Diagram: Stacked Borrows' stack for one location.

### Task 37: Module 26, `ffi`
Inputs: Nomicon: FFI; Reference: external blocks, ABI, linkage; cc, cbindgen, bindgen docs. `bindgen` lesson's task is `optional: true` (libclang is installed on demand by the task's setup, or not at all).

### Task 38: Module 27, `editions-and-stability`
Inputs: the Edition Guide (all of it); Book App. E and G; the Cargo book's rust-version; the Unstable Book's introduction. A project per edition, migrated with `cargo fix --edition`.

### Task 39: Verify phase E
As Task 17, for modules 23–27.

## Phase F: tooling, production and capstones

### Task 40: Module 28, `tooling`
Inputs: rustfmt docs; the Clippy book; rustc book: lints, codegen options, JSON output, check-cfg, remap, exploit mitigations; rustdoc book; log and tracing docs. The `debugging` lesson is self-checked (a checklist) plus a graded `rust-gdb -batch` task.

### Task 41: Module 29, `performance`
Inputs: the Rust Performance Book (all of it); Cargo book: profiles, timings; rustc book: PGO; criterion, dhat docs. Checks grade allocation counts from a counting global allocator, profile settings, and the absence of `panic_bounds_check` calls in the emitted assembly.

### Task 42: Module 30, `api-design`
Inputs: the API Guidelines (all of it); the Cargo book's SemVer compatibility; cargo-semver-checks. Projects: a small library reworked lesson by lesson.

### Task 43: Module 31, `cli-and-io`
Inputs: the Command Line Book (all of it); std::io, std::fs, std::path, std::process, std::env; clap, clap_complete, clap_mangen, serde, toml, ctrlc docs. Signal tasks send `SIGINT` with `kill -INT` from the check.

### Task 44: Module 32, `wasm-and-no-std`
Inputs: rustc book: platform support, targets; the Embedded Book's introduction; Nomicon: beneath std; wasmtime docs; wasm-bindgen guide. `wasm-in-the-browser` is shown in `console` blocks with an `optional` task; `embedded-overview` is a checklist.

### Task 45: Module 33, `capstone-cli`
A written spec for a tool (a log query CLI over JSON lines files), carried across the six lessons; the grading tests cover the spec's examples, exit codes and `--help`.

### Task 46: Module 34, `capstone-async-service`
A key-value server spec (a line protocol over TCP on 127.0.0.1:8080 with an append-only log), carried across the six lessons; integration tests start the real server.

### Task 47: Module 35, `capstone-unsafe`
A ring buffer (or the structure the spec's first lesson names) with unsafe internals, a hand-written `Arc`, Miri runs and a C test program built with `cc`.

### Task 48: Verify phase F
As Task 17, for modules 28–35, then `bun run verify rust` over the whole course once more.

## Release

### Task 49: Publish the course, release the runner, deploy the site
- [ ] `course.yaml`: `status: published`; gate; commit `rust: published`.
- [ ] Runner: bump `apps/runner/package.json` to the next minor version, build, check that the package's file list includes `sandboxes/rust`, publish with `npm publish` from `apps/runner`, and confirm with `npm view switchyard-runner version --prefer-online`.
- [ ] Site: `vercel deploy --prod --scope gentleduck` from the repo root; compare the live files with the local build with `livecheck.py`; open the course on the live site.
- [ ] Commit: `runner: <version> with the rust profile`.

### Task 50: Wrap up
- [ ] Update the memory roadmap (the Rust course done, next courses), remove scratch folders this plan created, and confirm no orphan containers, images or volumes the plan created remain (`docker ps -a`, `docker images`, `docker volume ls` filtered by the `dev.switchyard` label).
