# Rust Course Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the `rust` course ("Rust from zero to pro", 35 modules, 234 lessons) on Switchyard, with Neovim and rust-analyzer in the sandbox, graded by tests the learner never sees.

**Architecture:** Phase A adds what the course needs to the platform (a per-check timeout, module references that skip code, an `editor` profile key, the editor as a terminal session in node 1, an Editor tab and Rust in the exercise editor) and builds the `rust` sandbox profile, running the spec's five spikes on it. Neovim replaced VS Code after Tasks 3 to 5 had shipped it; Task 6 makes the change. Phases B to F write the modules in order, one commit each, with every console block captured in the sandbox, and run `verify` once per phase. The last tasks publish the course, release the runner and deploy the site.

**Tech Stack:** Bun 1.3, TypeScript 5.9, React 19, CodeMirror 6 (`@codemirror/lang-rust`), Docker Engine API, Debian trixie, rustup, Rust 1.99.0, Neovim 0.12.6, mini.nvim 0.18.0, rust-analyzer, xterm.js.

**Spec:** `docs/superpowers/specs/2026-10-11-rust-course-design.md`. Module lessons and objectives (§2), the profile (§3), the editor (§4), grading (§5), platform changes (§6), spikes (§7) and the coverage map (§9) are defined there and not repeated here.

## Global Constraints

- Rust 1.99.0, edition 2024, for everything learners run. One pinned nightly only for Miri and `cargo expand`.
- Neovim 0.12.6 and mini.nvim 0.18.0; rust-analyzer from the 1.99.0 toolchain. Every download is pinned and checked against a SHA-256 before use.
- No subagents and no workflows. One commit per task, with `git commit -F <message file>`; read the message back with `git log -1`.
- The gate is `bun run lint && bun run typecheck && bun run test && bun run check && bun run build`, written to a log file in the scratchpad, and its exit status is read from `$?`, never through a pipe into `tail`.
- Checks compare standard output only. Rust checks use the helpers (`sy-test`, `sy-build`, `sy-lint`, `sy-run`) with `expect: ok` or an exact line. No check matches a duration, a size that varies, or a count that depends on sandbox state.
- A check gets 30 seconds unless it sets `timeout` (1 to 300). Any check that compiles sets `timeout` from spike B1's measurements.
- Lesson output is real: captured in the `rust` sandbox with the pinned toolchain. Long output may be trimmed with `…`, never invented.
- Content uses they/them, and never shows usernames, home paths, other projects, or real tokens.
- Host: temporary files go to the scratchpad, never `/tmp`. Check `df -h /System/Volumes/Data` before any download or image build over 500 MB. Docker Desktop's VM resources are not changed. Containers are removed with `docker rm -f -v`.
- Never two `verify` runs or captures at once. The runner reads profiles at start, so it is restarted after any profile change.
- The Docker course compiles to the same output after every kit change.
- Every command block a learner runs in the sandbox is fenced with `runnable` (```console runnable, ```sh runnable); a block without it has no Run button (docs/authoring.md).

## Review Focus

1. **A project folder that already exists when the learner presses Set up** must be kept as it is. Pinned in the Module procedure (step M6): every project setup runs twice in the node, and the second run must leave the folder unchanged.
2. **The learner opens another project while the editor is still starting**: the start and the close cross. It must end with one session, on the last folder asked for. Pinned in Task 6 (a close while the shell opens; a restart once the old session has exited).
3. **A check that times out in the middle of `sy-test`** must leave nothing in the learner's folder. Pinned in Task 7 step 6.
4. **Cargo's `[[bin]]` and `[[package]]`, and Rust's `[[0]]`**, in code fences, inline code and kit code fields must not break the build. Pinned in Task 2's tests.
5. **The editor's view goes away and comes back** (the dock hidden and shown): Neovim's screen and the modes it set (mouse, focus reports) must survive, or saving on focus loss stops without a word. Pinned in Task 6 (one xterm per term, kept) and Task 7 step 7.

---

## File structure

| File | Responsibility |
| --- | --- |
| `packages/kit/src/types.ts` | `Check.timeout`, `TaskItem.folder` |
| `packages/kit/src/compiler/items.ts` | validates `timeout` and `folder` |
| `packages/kit/src/grading.ts` | `checkTimeoutMs()`, used by the site and `verify` |
| `packages/kit/src/compiler/refs.ts` | module references expanded in prose only |
| `packages/kit/src/compiler/blocks.ts` | exports `ITEM_LANGS` beside `BLOCK_LANGS` |
| `packages/kit/src/profile.ts` | the `editor` key: the editor's command |
| `packages/kit/src/protocol.ts` | `SandboxInfo.editor`, the `editor` term and its folder |
| `apps/runner/src/sandbox.ts` | the editor's session in node 1, `SandboxInfo.editor` |
| `apps/runner/src/server.ts` | a terminal closed while it opens |
| `apps/runner/src/verify.ts` | checks run with `checkTimeoutMs()` |
| `apps/web/src/blocks/checks.tsx` | checks run with `checkTimeoutMs()` |
| `apps/web/src/blocks/code-editor.tsx` | Rust language |
| `apps/web/src/blocks/task.tsx` | "Open in the editor" for tasks with `folder` |
| `apps/web/src/sandbox/editor.ts` | `openEditor()` (new) |
| `apps/web/src/sandbox/terms.ts` | terminal sessions: output, starts, the editor's folder and restarts (new) |
| `apps/web/src/sandbox/terminal.tsx` | one xterm per term, kept across mounts |
| `apps/web/src/sandbox/terminal-dock.tsx` | the Editor tab |
| `sandboxes/rust/profile.yaml` | the `rust` profile |
| `sandboxes/rust/files/usr/local/bin/sy-test`, `sy-build`, `sy-lint`, `sy-run` | grading helpers |
| `sandboxes/rust/files/root/.config/nvim/init.lua` | Neovim's configuration |
| `sandboxes/rust/files/root/.gdbinit`, `.lldbinit` | debuggers that work under a container's seccomp filter |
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

### Task 6: Neovim replaces VS Code in kit, runner and web

On 2026-10-11, after Tasks 3 to 5 had shipped VS Code's pieces, the owner chose Neovim. The editor becomes a terminal session in node 1, the term `editor`, so the token, the published port and the frame go away. Task 3's `TaskItem.folder` and Task 5's `openEditor(folder)`, the "Open in the editor" button and Rust in the exercise editor stay.

**Files:**
- Modify: `packages/kit/src/profile.ts`, `packages/kit/src/protocol.ts`; tests in `packages/kit/src/__tests__/profile.test.ts`, `protocol.test.ts`
- Modify: `apps/runner/src/messages.ts`, `apps/runner/src/sandbox.ts`, `apps/runner/src/server.ts`; tests in `apps/runner/src/__tests__/messages.test.ts`, `sandbox.test.ts` (new), `server.test.ts`
- Delete: `apps/runner/src/editor.ts`, `apps/runner/src/__tests__/editor.test.ts` (`portFree` goes back into `sandbox.ts`)
- Create: `apps/web/src/sandbox/terms.ts`, `apps/web/src/sandbox/__tests__/terms.test.ts`
- Modify: `apps/web/src/sandbox/runner-client.ts`, `terminal.tsx`, `terminal-dock.tsx`, `editor.ts`
- Delete: `apps/web/src/sandbox/__tests__/editor.test.ts`

**Interfaces:**
- Consumes: `TaskItem.folder` (Task 3); `openEditor(folder?)` and the `switchyard:editor` event (Task 5).
- Produces: `Profile.editor?: string[]` (a command, like `shell`); `SandboxInfo.editor?: true`; `EDITOR_TERM = "editor"`, with `nodeOfTerm("editor") === 1`; `term.start` may carry `folder` (absolute, the editor only); `startCommand(p: Profile, editor?: { folder?: string }): string` and `Sandbox.openShell(n, cols, rows, editor?: { folder?: string })` in the runner; `Terms` in the web app, with `editorFolder(folder: string)`.

- [ ] **Step 1: kit tests (RED)**

`profile.test.ts`, replacing the `editor` block:

```ts
describe("editor", () => {
  it("reads the editor's command", () => {
    expect(parseProfile(`${base}editor: [nvim]`, "p.yaml").editor).toEqual(["nvim"])
  })
  it("has no editor unless it says so", () => {
    expect(parseProfile(base, "p.yaml").editor).toBeUndefined()
  })
  for (const bad of ["nvim", "[]", "{ port: 8090 }", "[nvim, 1]"])
    it(`refuses editor: ${bad}`, () => {
      expect(() => parseProfile(`${base}editor: ${bad}`, "p.yaml")).toThrow('"editor" must be a list of strings')
    })
})
```

`protocol.test.ts`: `nodeOfTerm(EDITOR_TERM)` is 1, and `"editor "`, `"Editor"` map to null.

Run: `bun run --cwd packages/kit test`
Expected: FAIL (the command is read as `{ port }`, `EDITOR_TERM` is not exported).

- [ ] **Step 2: kit (GREEN)**

`profile.ts`: `editor?: string[]`, parsed with `strings(o, "editor", file)` when present; the port checks go. `protocol.ts`: `SandboxInfo.editor?: true`; `term.start` gains `folder?: string`; `EDITOR_TERM`; `nodeOfTerm` maps it to 1.

Run: `bun run --cwd packages/kit test`
Expected: PASS.

- [ ] **Step 3: runner tests (RED)**

`messages.test.ts`: accepts `{ t: "term.start", term: "editor", node: 1, cols: 80, rows: 24, folder: "/root/lab/minigrep" }` as is, and the editor without a folder; rejects the editor on node 2, a relative folder, a folder on a node's terminal, a folder that is not a string, and one with a NUL.

`sandbox.test.ts` (new), on a profile parsed from YAML with `shell: [bash, -l]`, `workdir: /root/lab`, `editor: [nvim]`:

```ts
it("starts a node's shell in $HOME", () => {
  expect(startCommand(p)).toBe("cd /root; if command -v 'bash' >/dev/null 2>&1; then exec 'bash' '-l'; else exec sh -l; fi")
})
it("starts the editor in its folder, or the workdir when the folder is gone", () => {
  expect(startCommand(p, { folder: "/root/lab/it's" })).toBe("cd '/root/lab/it'\\''s' 2>/dev/null || cd '/root/lab' 2>/dev/null || cd /root; exec 'nvim'")
  expect(startCommand(p, {})).toBe("cd '/root/lab' 2>/dev/null || cd /root; exec 'nvim'")
})
```

`server.test.ts`: on a fake sandbox whose `openShell` waits, a `term.close` that arrives while the editor opens closes the shell once it has opened, and the app gets `{ t: "term.exit", term: "editor", code: 0 }`. An `exec` sent after the close, answered by the fake, proves the server read the close first.

Run: `bun run --cwd apps/runner test`
Expected: FAIL (the editor term is refused, `startCommand` is not exported, the late shell stays open).

- [ ] **Step 4: runner (GREEN)**

- `messages.ts`: `term.start` requires `nodeOfTerm(term) === node`; `folder` is allowed on the editor only: absolute, at most 4096 characters, no NUL.
- `sandbox.ts`: `startCommand` as tested; `openShell` takes `editor?: { folder?: string }` and refuses it (`SandboxError`) on a profile without an editor; `SandboxInfo.editor` is `true` when the profile has one; the token, the port, the published binding and the token file go; `portFree` comes back from `editor.ts`, which is deleted with its test.
- `server.ts`: `startTerm` passes `{ folder }` for the editor term; a session's `closing` set holds terms closed while they opened, and the shell that opens for one is closed at once with a `term.exit`.

Run: `bun run --cwd apps/runner test`
Expected: PASS.

- [ ] **Step 5: web tests (RED)**

`terms.test.ts` drives `new Terms(send, ready)` and reads what it sends:
- a node's shell starts only once its node is ready, with the size its view asked for;
- the editor starts on node 1 with the folder from `editorFolder()`;
- `editorFolder()` with another folder while the editor runs sends `term.close`, drops the old session's late output, and once its `term.exit` arrives starts the editor on the new folder after a terminal reset (`\x1bc`);
- the same folder again sends nothing;
- an editor that exits on its own resets the terminal and says "the editor closed, press Enter to open it again"; Enter starts it again;
- a node's shell that exits says "shell exited, press Enter for a new one";
- a session whose node is gone from the sandbox ends with a line saying so.

Run: `bun run --cwd apps/web test`
Expected: FAIL (`terms.ts` does not exist).

- [ ] **Step 6: web (GREEN)**

- `terms.ts`: the terminal half of `RunnerClient`, moved out and keyed by term id, with the editor's folder and restart; `RunnerClient` holds one and passes it the runner's `sandbox`, `term.data` and `term.exit` messages and the connection's close.
- `terminal.tsx`: `Terminal({ term })`. One xterm per term, made on first use and kept for the page's life; a view that mounts again takes the same xterm, so the screen and the modes a full-screen program set (mouse reports, focus reports, the alternate screen) survive hiding the dock. `macOptionClickForcesSelection` lets Option-drag select text while Neovim has the mouse. Focus follows `switchyard:terminal` with `{ node }` or `{ term }`.
- `terminal-dock.tsx`: the Editor tab shows `<Terminal term={EDITOR_TERM} />`, made on first use and kept behind the node's terminal; "Open in the editor" calls `runner.editorFolder(folder)`; showing the editor starts its session if it is not running and focuses it; the new-tab link and the frame go; "Clear the screen" calls `runner.clearBuffer(term)` instead of remounting.
- `editor.ts`: only `openEditor()` stays; its old test goes.

Run: `bun run --cwd apps/web test`
Expected: PASS.

- [ ] **Step 7: Gate and commit**

Run the gate (Global Constraints). Expected: `gate exit: 0`.
Commit: `platform: Neovim replaces VS Code: a profile names its editor's command, the runner runs it as a terminal session in node 1, and the Editor tab is a terminal on it`

### Task 7: The `rust` sandbox profile with Neovim, spikes T1, B1, D1, U1 and E1

**Files:**
- Create: `sandboxes/rust/profile.yaml`
- Create: `sandboxes/rust/files/usr/local/bin/{sy-test,sy-build,sy-lint,sy-run}` (mode 755)
- Create: `sandboxes/rust/files/root/.config/nvim/init.lua`, `sandboxes/rust/files/root/.gdbinit`, `sandboxes/rust/files/root/.lldbinit`
- Create: `sandboxes/rust/files/opt/sy-crates/{Cargo.toml,Cargo.lock,src/lib.rs}`, `sandboxes/rust/files/etc/profile.d/switchyard.sh`
- Test: `apps/runner/src/__tests__/profiles.test.ts` (it loads every profile; it must load `rust` with its editor and helpers)
- Modify: `docs/superpowers/specs/2026-10-11-rust-course-design.md` §7 (results)

**Interfaces:**
- Consumes: `Profile.editor` and the `editor` term (Task 6).
- Produces: the commands `sy-test`, `sy-build`, `sy-lint`, `sy-run` (spec §5); the container `switchyard-rust-1`; the crate set in `/opt/sy-crates` that lessons may use offline; Neovim's configuration that the `the-editor` lesson teaches.

- [ ] **Step 1: Check the disk**

Run: `df -h /System/Volumes/Data`
Expected: at least 6 GiB free (a commit peaks at about 2.3 times the image). Otherwise stop and free space (the build cache volume's stale files, never other projects' data).

- [ ] **Step 2: The pins**

Every download is fetched with the profile's `get()` and checked against its SHA-256, per architecture:

| What | aarch64 | x86_64 |
| --- | --- | --- |
| rustup-init 1.29.1 | `15f6e4ce…` (from its `.sha256`) | `dda72343…` |
| Neovim v0.12.6, `nvim-linux-{arm64,x86_64}.tar.gz` | `8f1f64a0bdb97247034038c3823c6cbad5bdf9ecd5751b85494b71c3ee04c815` | `474430d53e6264f6d6dd18db42d6dc9df3a1b56ca9e88a325bbf860e1a811d87` |
| mini.nvim v0.18.0, the tag's source tarball | `7efe0d5650d7d4692ee8cafe900c542b6ea760cef3e20d1db435c99e6022c6b4` (one file for both) | |
| wasmtime v49.0.2 | `ca14988c…` | `a4d6e9e3…` |
| cargo-semver-checks v0.51.0 | `58531fa4…` | `cacadafa…` |

Rust 1.99.0 and `nightly-2026-10-11` (installed as `nightly`) come through rustup; cargo-expand 1.0.127, cbindgen 0.29.4 and mini-redis 0.4.1 through `cargo install --locked`. The full digests live in `profile.yaml`.

- [ ] **Step 3: The profile**

`profile.yaml` keeps what the VS Code version had for Rust (apt packages, rustup with rustfmt, clippy, rust-src, rust-analyzer and llvm-tools, the musl and `wasm32-wasip2` targets, the nightly with Miri, the tools, `cargo fetch` of `/opt/sy-crates`, links from `/usr/local/bin` to the proxies) and changes:
- apt adds `ripgrep` (the picker's text search);
- Neovim's tarball unpacks into `/usr/local` (`--strip-components=1`); mini.nvim into `/root/.local/share/nvim/site/pack/sy/start/mini.nvim`;
- before `cargo +nightly miri setup`, the nightly's `rust-src` files get whole-second times (`touch -h -d @<now>`): an image commit keeps times to the second, Miri's sysroot hash includes them, and a hash that changes makes Miri rebuild the sysroot over a lower layer, which overlayfs refuses;
- `entrypoint: [sleep, infinity]` (the runner's init is PID 1); no ports for the editor; `editor: [nvim]`;
- `ready.run: rustc --version | cut -d' ' -f2`;
- `reset` first kills `nvim` (`pkill -KILL -x nvim`), so the editor's session ends and the Editor tab offers a new one, then every other process but PID 1, the exec roots and itself; it empties `/root/lab`, `/tmp` and `/var/cache/sy-grade`, and removes binaries `cargo install` added.

`init.lua` implements spec §4: rust-analyzer through `vim.lsp.config`/`vim.lsp.enable` with root markers `{ "Cargo.lock", "Cargo.toml" }` and `check.command = "clippy"`; inlay hints; diagnostics as virtual text; `gd` for the definition beside the default LSP keys; `:w` formats through rust-analyzer, autosave (on focus loss, on leaving a buffer, and on exit, which a closing session's SIGHUP triggers) does not; mini.nvim's completion (Tab and Shift-Tab move in the menu, Enter accepts), files (opened on the start folder when Neovim starts with no file), pick and extra (`<Space>f` files, `<Space>/` text, `<Space>b` buffers, `<Space>d` diagnostics, `<Space>s` symbols, `<Space>h` help), clue, statusline, icons (`ascii`) and pairs (no `'` pairs in Rust, for lifetimes); `<Space>w` for `Ctrl-W`; mouse on; no swap files; `:Termdebug` runs `rust-gdb`.

`.gdbinit` and `.lldbinit` leave address space randomization on: a container's seccomp filter refuses the `personality` call, so gdb warns on every run and lldb refuses to launch.

`profiles.test.ts`: the `rust` profile loads with `editor: ["nvim"]`, `workdir: /root/lab`, and its files include the four helpers and `init.lua`.

Run: `bun run --cwd apps/runner test`
Expected: PASS.

- [ ] **Step 4: Build the image and start the sandbox (spike T1)**

Restart the runner (profiles are read at start). Start the sandbox with `<scratch>/ensure.ts` (pairs, sends `sandbox.ensure {profile: "rust", nodes: 1}` and waits). Record the build's duration and `docker image inspect -f '{{.Size}}' <tag>`. Remove the previous `switchyard-sandbox-rust` image afterwards.
Expected: phase `ready`; the ready line prints `1.99.0`.

- [ ] **Step 5: Spikes B1, D1, U1**

In node 1 (`docker cp` a script in, run it from the file):
- B1: the terminal numbers stand (cold `sy-test` 16 s, so no prebuilt grading cache). The Docker VM here has 1.926 GiB, less than a node may use, so measure Neovim with rust-analyzer indexed on a serde, tokio and clap project, and a cold build of it, each alone, from `memory.peak`. Set `resources.memory` to their sum × 1.25, rounded up to 512 MiB.
- D1: `rust-gdb -batch` and `rust-lldb -b` stop at `main.rs:4` and show the locals; `:Termdebug` (headless Neovim driving `rust-gdb`) stops at the same line.
- U1: `cargo +nightly miri run` reports the use after free, `cargo +nightly miri test`, `cargo expand` and `cargo semver-checks --baseline-root <older copy>` succeed offline; the musl and WASI builds, bindgen, cbindgen and mini-redis work.

- [ ] **Step 6: Pin the Review Focus cases for grading**

In node 1: a project whose grading test sleeps 40 s, run as `timeout -s KILL 5 sy-test p < slow.rs`. Expected: `p/tests` has no `zz_grade.rs`, `git -C p status --porcelain` is empty. A compile-fail project: `sy-build p` prints `E0382`. A clippy failure: `sy-lint p` prints `clippy::needless_return`. `sy-test` prints `ok` for a passing test, the failing test's message for a failing one, and the build's error for one that does not compile.

- [ ] **Step 7: Spike E1, the Editor tab in browsers**

Serve the site (`bun run dev`), and with Playwright in Chromium, Firefox and WebKit (`df` first; Firefox and WebKit are about 400 MB) open the sandbox page paired with the runner, open the Editor tab, and for each engine check: Neovim draws its screen, with the explorer on `/root/lab`; a file with a type error shows rust-analyzer's diagnostic; a mouse click moves the cursor; text typed in insert mode is on disk after the page takes the focus (focus reports); `:set background?` shows what the terminal answered; `<Space>w` then `v` splits the window. Then: "Open in the editor" for another folder restarts Neovim there, and a soft reset ends the session with "the editor closed".
Expected: all of it in all three engines, or a clear failure per engine and the fallback applied.

- [ ] **Step 8: Record the results and commit**

Add each spike's result to the spec's §7 (date, numbers, decision). Run `bun run --cwd apps/runner test` and the gate.
Commit: `sandbox: the rust profile: Debian with Rust 1.99.0, a nightly for Miri, Neovim with rust-analyzer, the course's crates and the grading helpers; spikes T1, B1, D1, U1 and E1`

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
Inputs: Book ch. 1–2, App. D; the rustup book; rustc's `--explain`. Projects: `hello` (rustc only), `hello_cargo`, `guessing_game` (the Book's crate version of `rand`). Diagrams: the toolchain map (rustup, proxies, rustc, Cargo, std, crates.io). The `the-editor` lesson grades edits the learner makes in Neovim (rename, code action) by the files they leave. Settles the lesson conventions; reread one finished lesson against the Docker course's before going on.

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

## Coverage additions

### Task 51: The measured gaps, module by module
A diff of the course against the Book (108 leaves), the Reference (119), the Nomicon (61) and the
edition guide (53), with a second matcher on every candidate, left seven absences at the course's own
level. One lesson each for the five that carry a lesson's worth of work, a section each for the two
that don't, questions in each module's exam, and the lesson ids in `course.yaml`:

- [x] `advanced-lifetimes/generic-associated-types`: `type Item<'a>`, the lending iterator `Iterator`
  can't express, `where Self: 'a`, GAT bounds, and how an async trait method desugars into one.
- [x] `concurrency/a-mutex-by-hand`: an `AtomicU32` and `park`/`unpark` under an `UnsafeCell`, its
  `Send`/`Sync` impls, and what `std`'s adds (poisoning, the futex fast path).
- [~] `performance/the-global-allocator`: dropped. Ruling: the audit's identifier grep missed
  `performance/heap-allocations`, which already builds a counting `GlobalAlloc` over `System`,
  reads `Layout`, the default `realloc` and `alloc_zeroed`, the re-entrance warning and the
  one-allocator rule, and ends by swapping in a bump allocator. Writing the lesson would have
  duplicated 1418 lines of it. Cost if wrong: `realloc` accounting gets one less worked example.
- [x] `performance/simd-and-target-features`: autovectorization in the emitted assembly,
  `std::arch::aarch64` intrinsics, `is_aarch64_feature_detected!`, `#[target_feature]`, `target-cpu`,
  and `std::simd` on nightly.
- [x] `testing/fuzzing-and-model-checking`: a fuzz harness built by hand over `arbitrary`, `loom` over
  a lock-free structure, and what `cargo-fuzz` and `kani` need (clang/LLVM, CBMC), named not shown —
  the node has no clang, so nothing in the lesson shows output it did not produce.
- [x] `tooling/debugging`: two sections on `#[debugger_visualizer]` and `#[collapse_debuginfo]`.
- [x] `wasm-and-no-std/no-std-libraries`: a section on `#[used]`, kept statics and the `#[lang]` items
  beneath `std`; `common-concepts/expressions-and-syntax`: the shebang and byte-order-mark lines of
  the Reference's input format.
- [ ] Verify each new item with the runner, positive and negative, and the four modules' exams.

---

## Part 9: Applications

A new part, "Applications", between "Tooling and production" and the capstones: the three domains
the course names but never teaches. Each module follows the course's shape — one project carried
across its lessons, a diagram, quizzes, an `exam.yaml` with a practical, and every console block
from a real capture in the node.

The sandbox work is Task 52 and lands once for all four modules.

### Task 52: The add-on

- [x] `sy-crates`: axum, axum-extra, tower, tower-http, reqwest (rustls), sqlx (SQLite and
  PostgreSQL), rusqlite, diesel, nom, pest, pest_derive, uuid, chrono with `serde`. 409 → 496
  packages, lock regenerated in the node against Rust 1.99.
- [x] Packages `sqlite3 postgresql postgresql-client`, and `sqlx-cli@0.9.0` without its MySQL driver.
- [x] `start.d/postgres`: the cluster under `/var/lib/sy-postgres`, the learner its superuser, on
  127.0.0.1:5432, idempotent; reset drops the lesson's databases and remakes `learner`; remove stops
  it through `pg_ctl`.
- [x] Probe in the node: every crate links, and sqlx reaches PostgreSQL 18.6.
- [x] `profiles.test.ts` pins the three `start.d`/registry files and both services.

### Task 53: Module 36, `web-services`

Project `paste`, carried across eight lessons: `from-sockets-to-a-router`, `extractors-and-responses`,
`state-and-shared-data`, `errors-as-responses`, `middleware-and-layers`, `clients-and-serde`,
`auth-and-headers`, `testing-a-service`. Picks up from `[[project-web-server]]`'s hand-written
server. Diagram: listener → router → layers → extractor → handler → response. Everything on
127.0.0.1.

### Task 54: Module 37, `databases`

Seven lessons on SQLite, then one real server: `sql-from-rust`, `queries-checked-at-compile-time`,
`migrations`, `transactions-and-isolation`, `relations-and-queries`, `a-real-server`,
`other-drivers`. Diagram: pool → connection → transaction against the borrow rules.

### Task 55: Module 38, `parsing`

Six lessons, the project being a parser for the `--where` filter language of `logq`, the tool
`[[capstone-cli]]` builds: `by-hand`, `the-regex-crate`, `combinators-with-nom`, `errors-and-spans`,
`precedence-and-recursion`, `pest-and-grammars`. Diagram: bytes → tokens → AST with spans.

### Task 56: Module 39, `capstone-web-service`

Six lessons tying the three together: a REST API over SQLite whose filter endpoint takes the `logq`
query language. `spec-and-design`, `storage-layer`, `http-layer`, `the-query-endpoint`,
`observability-and-limits`, `tests-and-release`.

- [ ] Each module: lessons written from real captures, committed one per lesson, gate green.
- [ ] `course.yaml`: the new part and its four modules; each module an `exam.yaml`.
- [ ] Verify each new module with the runner, positive and negative, and its exam.
