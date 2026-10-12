# A learner account with sudo in the Linux sandbox: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The Linux sandbox works as the user `learner`, with passwordless `sudo`, a User/Admin terminal switch, VS Code and the Rust and Docker add-ons on the learner, and the Rust course's paths in `/home/learner`.

**Architecture:** A profile names its user with a new `user` field (kit). The runner runs a profile's terminal, checks and workdir as that user, writes files as root and gives the user what lands in their home, and opens a second terminal per node as root (protocol 5, `term.start.as`). The web dock shows a User/Admin switch where the profile has a user. The base image makes the account, sudo, the prompts and VS Code's server the learner's; the add-ons install into the learner's home with `runuser`.

**Tech Stack:** TypeScript on Bun (kit, runner, web with React), POSIX shell in the image, Ubuntu 26.04, openvscode-server, rustup.

**Spec:** `docs/superpowers/specs/2026-10-12-learner-and-sudo-design.md`

## Global Constraints

- The learner: the user `learner`, uid 1000, home `/home/learner`, shell bash, in `sudo` and `docker`.
- `sudo` needs no password: `/etc/sudoers.d/learner` is `learner ALL=(ALL:ALL) NOPASSWD: ALL`, mode 440. `sudo -i` opens a root shell.
- The lab is `~/lab`, which is `/home/learner/lab`, owned by the learner.
- The prompts are Ubuntu's: `learner@node1:~/lab$` and `root@node1:~#`. The rule that shows root as `learner` goes.
- User opens a login shell as the learner in `~`. Admin opens a login shell as root in `/root`.
- VS Code's server runs as the learner; its gate runs as root.
- What runs as whom: terminal User → learner; terminal Admin → root; `exec` → learner; `write` → root, then owned by the learner under `/home/learner`; the profile's `workdir` → created by the learner; add-on scripts, the reset, readiness, the sweep → root.
- `term.start` gains `as: "user" | "root"`, the profile info gains `user`, and the protocol becomes version 5.
- A profile without `user`, such as `docker`, runs everything as root, as now, and its terminal has no switch.
- Rust: `~/.rustup`, `~/.cargo`, `~/.cache/miri` in the learner's home, made with `runuser -u learner --`; the links in `/usr/local/bin` stay; `/var/cache/sy-grade` belongs to the learner; `rust-analyzer.server.path` is `/home/learner/.cargo/bin/rust-analyzer`.
- Docker: the learner uses `docker` through the `docker` group; `sudo sandbox-dockerd restart` controls the daemon, and without root `sandbox-dockerd` says to use `sudo`; the remove also deletes the learner's `~/.docker`.
- Both add-ons pass the clean test: on and then off, the machine is as it was, byte for byte.
- The Rust course: `/root/lab` becomes `/home/learner/lab` in commands and checks, and `~/lab` in prose.
- Not in this plan: the Docker course on the learner, a password for `sudo`, more than one learner account, a root password.
- Process: every test in a `__tests__/` folder beside the code; before each commit the gate `zsh <scratch>/gate.sh <log>` (lint, typecheck, test, check, build) prints `gate exit: 0`; commit messages go through a file and `git commit -F`.
- Host Docker: no image is run or pulled on the host; the runner builds the images; commands go into the sandbox's own nodes with `docker exec`.
- The learner's link is metered: the Rust add-on must not download its toolchains again for the move to `/home/learner` (the stash seed, Task 6).
- Nothing is pushed or published.

## Review Focus

1. **A `write` into folders that do not exist yet in the learner's home:** every folder it makes, and the file, are the learner's, not root's. Test: Task 3, `WRITE_SCRIPT` "gives the owner every folder it made".
2. **A `write` path that climbs out of the home with `..`:** nothing outside the home changes owner. Test: Task 3, `ownerOf` and the sandbox write test with `/home/learner/../../etc/x`.
3. **An Admin choice kept in the browser, then a profile without a user, or a garbled kept value:** the dock opens the User terminal and shows no switch. Test: Task 4, `dockAs` and `savedAs`.
4. **Several root-path stashes of earlier versions, and a half-written `.part`:** the newest complete one seeds the install, moved to `/home/learner`; this version's own and the `.part` are skipped. Test: Task 6, `stash.test.ts`.
5. **`sandbox-dockerd restart` typed by the learner without `sudo`:** it says to use `sudo` and changes nothing. Test: Task 5, `learner.test.ts`.

## Files

- `packages/kit/src/profile.ts` — the `user` field (Task 1)
- `packages/kit/src/protocol.ts` — protocol 5, `TermAs`, term ids per account, `ProfileInfo.user` (Task 2)
- `apps/runner/src/accounts.ts` (new) — whom a command runs as: `accountOf`, `accountEnv`, `ownerOf`, `WRITE_SCRIPT` (Tasks 2, 3)
- `apps/runner/src/messages.ts`, `server.ts`, `sandbox.ts`, `verify.ts` — terminals, exec, write and the workdir as the account (Tasks 2, 3)
- `apps/runner/src/__tests__/fake-docker.ts` — an exec's `User` and `WorkingDir` (Task 3)
- `apps/web/src/sandbox/dock-tabs.ts` (new), `dock-user.ts` (new), `terminal-user.tsx` (new), `terminal-dock.tsx`, `terms.ts`, `apps/web/src/pages/sandbox.tsx` — the switch (Tasks 2, 4)
- `sandboxes/linux/profile.yaml` and `sandboxes/linux/files/**` — the account, sudo, prompts, VS Code, reset, dockerd (Task 5)
- `sandboxes/linux/files/usr/local/lib/sandbox/stash`, `sandboxes/linux/addons/{rust,docker}/**` — the add-ons on the learner (Task 6)
- `courses/rust/**` — the paths (Task 7)
- `docs/sandboxes.md`, `docs/authoring.md` — the field, the protocol, the stages, sudo (Tasks 1, 2, 3, 5)

---

### Task 1: The profile's `user`

**Files:**
- Modify: `packages/kit/src/profile.ts`
- Modify: `docs/sandboxes.md` (Profile format)
- Test: `packages/kit/src/__tests__/profile.test.ts`

**Interfaces:**
- Produces: `Profile.user?: string` (an account name, never `root`); `Profile.workdir` defaults to `/home/<user>` when `user` is set, else `/root`.

- [ ] **Step 1: Write the failing test** — append to `profile.test.ts`:

```ts
describe("user", () => {
  const bare = base.replace("workdir: /root/lab\n", "")
  it("works as the account it names, in that account's home unless a workdir says otherwise", () => {
    const p = parseProfile(`${bare}user: learner`, "p.yaml")
    expect(p.user).toBe("learner")
    expect(p.workdir).toBe("/home/learner")
    expect(parseProfile(`${base}user: learner`, "p.yaml").workdir).toBe("/root/lab")
  })
  it("is root's without one", () => {
    const p = parseProfile(bare, "p.yaml")
    expect(p).not.toHaveProperty("user")
    expect(p.workdir).toBe("/root")
  })
  it("refuses root, and anything that is not an account name", () => {
    for (const bad of ["root", "Learner", "1learner", "[learner]", '"a b"', '""', "learner!"])
      expect(() => parseProfile(`${bare}user: ${bad}`, "p.yaml")).toThrow(/"user" must be an account name other than root/)
  })
})
```

- [ ] **Step 2: Run it** — `bun test packages/kit/src/__tests__/profile.test.ts`. Expected: FAIL, `unknown key "user"`.

- [ ] **Step 3: Implement** — in `profile.ts`, add to `Profile` above `workdir`, and reword `workdir`'s comment:

```ts
  /** the account the learner works as, its home /home/<user>; root when absent */
  user?: string
  /** the learner's working folder, created as the profile's user when a node is ready; shells start in $HOME */
  workdir: string
```

Add `"user",` after `"shell",` in `KEYS`. Add before `parseProfile`:

```ts
/** `user`: an account name other than root, or none */
function userOf(o: Obj, file: string): string | undefined {
  const u = o.user
  if (u === undefined) return undefined
  if (typeof u !== "string" || u === "root" || !/^[a-z][a-z0-9_-]{0,31}$/.test(u))
    throw new ContentError(file, null, `"user" must be an account name other than root, like learner`)
  return u
}
```

In `parseProfile`, before the `return`: `const user = userOf(o, file)`; in the returned object, after `shell`:

```ts
    ...(user ? { user } : {}),
    workdir: str(o, "workdir", file, null, false) || (user ? `/home/${user}` : "/root"),
```

- [ ] **Step 4: Run it** — same command. Expected: PASS.

- [ ] **Step 5: Docs** — in `docs/sandboxes.md`, the `workdir:` line's comment becomes `# the learner's folder, made when a node is ready; default the user's home, or /root`, and after the paragraph that follows the block add:

```md
`user` names the account the learner works as, such as `learner` in the Linux profile: an account name other than `root`, whose home is `/home/<user>`. The terminal, a lesson's checks and setup steps, and the `workdir` are that user's; the profile's own scripts, its reset and readiness, and its add-ons run as root. The terminal then has a User/Admin switch, Admin being a root shell. A profile without `user`, such as Docker, runs everything as root.
```

- [ ] **Step 6: Gate and commit**

```bash
set -o pipefail; zsh <scratch>/gate.sh <scratch>/gate-t1.log > <scratch>/gate-t1.out; grep 'gate exit' <scratch>/gate-t1.out
git add packages/kit/src/profile.ts packages/kit/src/__tests__/profile.test.ts docs/sandboxes.md
git commit -F <scratch>/msg-t1.txt   # "kit: a profile names the account the learner works as, in its home, and runs as root without one"
```

Expected: `gate exit: 0`.

### Task 2: Terminals as the user or as root (protocol 5)

**Files:**
- Modify: `packages/kit/src/protocol.ts`
- Create: `apps/runner/src/accounts.ts`
- Modify: `apps/runner/src/messages.ts`, `apps/runner/src/server.ts`, `apps/runner/src/sandbox.ts`, `apps/runner/src/verify.ts`
- Modify: `apps/web/src/sandbox/terms.ts`
- Modify: `docs/sandboxes.md` (Protocol)
- Test: `packages/kit/src/__tests__/protocol.test.ts`, `apps/runner/src/__tests__/{messages,server,sandbox}.test.ts`, `apps/runner/src/__tests__/accounts.test.ts` (new), `apps/runner/src/__tests__/sandbox-user.test.ts` (new), `apps/web/src/sandbox/__tests__/terms.test.ts`

**Interfaces:**
- Consumes: `Profile.user` (Task 1).
- Produces: `PROTOCOL = 5`; `type TermAs = "user" | "root"`; `termId(node: number, as: TermAs = "user"): string` (`node<n>` or `node<n>-root`); `nodeOfTerm(term): number | null`; `asOfTerm(term): TermAs`; `ProfileInfo.user?: string`; `ClientMsg term.start {term, node, as, cols, rows}`; `interface Account { user: string; home: string }`, `ROOT`, `accountOf(p: Profile, as: TermAs = "user"): Account`, `accountEnv(a: Account): string[]`; `startCommand(p: Profile, home: string): string`; `shellExec(p: Profile, a: Account, session: string)`; `Sandbox.openShell(n, cols, rows, as: TermAs = "user")`.

- [ ] **Step 1: Write the failing tests**

`protocol.test.ts`, import `asOfTerm` too, and add:

```ts
it("gives root's terminal on a node an id of its own", () => {
  expect(termId(2)).toBe("node2")
  expect(termId(2, "user")).toBe("node2")
  expect(termId(2, "root")).toBe("node2-root")
  expect(nodeOfTerm("node2-root")).toBe(2)
  expect(asOfTerm("node2-root")).toBe("root")
  expect(asOfTerm("node2")).toBe("user")
  for (const bad of ["node2-admin", "node2-root ", "node-root", "node0-root", "node2-rootx"]) expect(nodeOfTerm(bad)).toBeNull()
})
```

`messages.test.ts`: add `as: "user"` to every `term.start` that must parse (the accept test, and the folder test, whose expected object gains `as: "user"`), and add:

```ts
  it("opens root's shell under root's id only, and the user's under theirs", () => {
    expect(p(j({ t: "term.start", term: "node1-root", node: 1, as: "root", cols: 80, rows: 24 }))).toEqual({
      t: "term.start",
      term: "node1-root",
      node: 1,
      as: "root",
      cols: 80,
      rows: 24,
    })
    expect(p(j({ t: "term.start", term: "node1", node: 1, as: "root", cols: 80, rows: 24 }))).toBeNull()
    expect(p(j({ t: "term.start", term: "node1-root", node: 1, as: "user", cols: 80, rows: 24 }))).toBeNull()
    expect(p(j({ t: "term.start", term: "node1", node: 1, as: "admin", cols: 80, rows: 24 }))).toBeNull()
    expect(p(j({ t: "term.start", term: "node1", node: 1, cols: 80, rows: 24 }))).toBeNull()
  })
```

`server.test.ts`: in "closes a terminal that was closed while it opened", send `as: "user"` and expect `[[1, 80, 24, "user"]]`. Add a test, after it, that sends `{ t: "term.start", term: "node1-root", node: 1, as: "root", cols: 80, rows: 24 }` to the same kind of fake sandbox and expects `calls` to equal `[[1, 80, 24, "root"]]` (the same scaffolding: `freePort`, `startServer`, `hello`, `until`).

`accounts.test.ts` (new):

```ts
import { describe, expect, it } from "bun:test"

import { parseProfile } from "@switchyard/kit/profile"

import { accountEnv, accountOf, ROOT } from "../accounts"

const profile = (extra = "") =>
  parseProfile(
    `name: linux\ntitle: Linux\ndescription: L.\nbase: ubuntu\nprepare: "true"\nentrypoint: [sleep, infinity]\nshell: [bash, -l]\nready: { run: "true" }\nreset: "true"\n${extra}`,
    "p.yaml",
  )

describe("accountOf", () => {
  it("is the profile's user in their home, and root when root is asked for", () => {
    const p = profile("user: learner\n")
    expect(accountOf(p)).toEqual({ user: "learner", home: "/home/learner" })
    expect(accountOf(p, "user")).toEqual({ user: "learner", home: "/home/learner" })
    expect(accountOf(p, "root")).toEqual(ROOT)
  })
  it("is root for a profile without a user", () => {
    expect(accountOf(profile())).toEqual({ user: "root", home: "/root" })
    expect(accountOf(profile(), "root")).toEqual(ROOT)
  })
})

it("sets what a login sets", () => {
  expect(accountEnv({ user: "learner", home: "/home/learner" })).toEqual(["HOME=/home/learner", "USER=learner", "LOGNAME=learner"])
})
```

`sandbox.test.ts`: the existing test becomes `startCommand(p, "/root")` → `"cd '/root'; if command -v 'bash' >/dev/null 2>&1; then exec 'bash' '-l'; else exec sh -l; fi"`, and add (import `shellExec`):

```ts
it("opens a terminal as its account, in its home, with what a login sets", () => {
  const e = shellExec(p, { user: "learner", home: "/home/learner" }, "abc")
  expect(e).toMatchObject({ Tty: true, AttachStdin: true, User: "learner", WorkingDir: "/home/learner" })
  expect(e.Env).toEqual(["TERM=xterm-256color", "LANG=C.UTF-8", "HOME=/home/learner", "USER=learner", "LOGNAME=learner", "SWITCHYARD_SESSION=abc"])
  expect(e.Cmd).toEqual(["sh", "-c", startCommand(p, "/home/learner")])
})
```

`sandbox-user.test.ts` (new):

```ts
import { afterEach, expect, it } from "bun:test"

import { Sandbox } from "../sandbox"
import { memoryStore } from "../settings"
import { addonRepo, cleanRepos, LINUX } from "./addon-repo"
import { FakeDocker } from "./fake-docker"

/** the linux profile as the learner's */
const LEARNER = `${LINUX}user: learner\nworkdir: /home/learner/lab\n`

afterEach(cleanRepos)

function setup(linux = LEARNER) {
  const docker = new FakeDocker()
  const sandbox = new Sandbox(docker, addonRepo({ linux }), {}, () => {}, memoryStore({}))
  return { docker, sandbox }
}

it("tells the app the account a profile's terminals run as, and nothing for one that runs as root", () => {
  expect(setup().sandbox.profilesInfo().find((p) => p.name === "linux")?.user).toBe("learner")
  expect(setup(LINUX).sandbox.profilesInfo().find((p) => p.name === "linux")).not.toHaveProperty("user")
})
```

`terms.test.ts`: every expected `term.start` gains `as: "user"`, and add:

```ts
  it("starts root's terminal as root", () => {
    const { terms, sent } = setup()
    terms.attach("node1-root", 90, 20)
    expect(sent).toEqual([{ t: "term.start", term: "node1-root", node: 1, as: "root", cols: 90, rows: 20 }])
  })
```

- [ ] **Step 2: Run them** — `bun test packages/kit/src/__tests__/protocol.test.ts apps/runner/src/__tests__/messages.test.ts apps/runner/src/__tests__/server.test.ts apps/runner/src/__tests__/accounts.test.ts apps/runner/src/__tests__/sandbox.test.ts apps/runner/src/__tests__/sandbox-user.test.ts apps/web/src/sandbox/__tests__/terms.test.ts`. Expected: FAIL (no `asOfTerm`, no `../accounts`, no `shellExec`, no `as`).

- [ ] **Step 3: Implement**

`protocol.ts`: `export const PROTOCOL = 5`; `ProfileInfo` gains

```ts
  /** the account its terminals and checks run as, when it is not root: the dock then offers a root terminal too */
  user?: string
```

before `ClientMsg` add

```ts
/** whose shell a terminal is: the profile's user (root where it names none), or root */
export type TermAs = "user" | "root"
```

`term.start` becomes `{ t: "term.start"; term: string; node: number; as: TermAs; cols: number; rows: number }`, and the term helpers become

```ts
/** a terminal per node and account: node<n> is the profile's user's, node<n>-root root's */
export const termId = (node: number, as: TermAs = "user") => (as === "root" ? `node${node}-root` : `node${node}`)
export const nodeOfTerm = (term: string): number | null => {
  const m = /^node([1-9])(-root)?$/.exec(term)
  return m ? Number(m[1]) : null
}
export const asOfTerm = (term: string): TermAs => (term.endsWith("-root") ? "root" : "user")
```

`accounts.ts` (new):

```ts
/**
 * Accounts: whom a node runs a command as. A profile that names a user runs the learner's
 * terminal, checks and setup steps as that user, in /home/<user>; root runs the rest, and the
 * terminal the dock's switch opens as root. A profile without one runs everything as root.
 */
import type { Profile } from "@switchyard/kit/profile"
import type { TermAs } from "@switchyard/kit/protocol"

export interface Account {
  user: string
  home: string
}

export const ROOT: Account = { user: "root", home: "/root" }

/** the profile's user, in their home; root where it names none, or where root is asked for */
export function accountOf(p: Profile, as: TermAs = "user"): Account {
  return as === "user" && p.user ? { user: p.user, home: `/home/${p.user}` } : ROOT
}

/** what a login sets for the account, which docker exec does not */
export const accountEnv = (a: Account) => [`HOME=${a.home}`, `USER=${a.user}`, `LOGNAME=${a.user}`]
```

`messages.ts`: import `asOfTerm` and `type TermAs`; add `const termAs = (v: unknown): v is TermAs => v === "user" || v === "root"`; the `term.start` case becomes

```ts
    case "term.start":
      // a node's shell, on its own node, as the account its id names
      if (!term(m.term) || !node(m.node) || nodeOfTerm(m.term) !== m.node || !termAs(m.as) || asOfTerm(m.term) !== m.as || !size(m.cols) || !size(m.rows))
        return null
      return { t: "term.start", term: m.term, node: m.node, as: m.as, cols: m.cols, rows: m.rows }
```

`server.ts`: `startTerm(ws, term: string, node: number, as: TermAs, cols: number, rows: number)` calls `sandbox.openShell(node, cols, rows, as)`, and the dispatch passes `m.as`.

`sandbox.ts`: import `{ type Account, accountEnv, accountOf }` from `./accounts` and `type TermAs` from the protocol;

```ts
/** what a terminal runs in a node: the profile's shell in the account's home, or sh when the shell is missing */
export function startCommand(p: Profile, home: string): string {
  return `cd ${quote(home)}; if command -v ${quote(p.shell[0])} >/dev/null 2>&1; then exec ${p.shell.map(quote).join(" ")}; else exec sh -l; fi`
}

/** the exec that opens a terminal: a TTY, as the account, in its home, with what a login sets */
export function shellExec(p: Profile, a: Account, session: string) {
  return {
    AttachStdin: true,
    AttachStdout: true,
    AttachStderr: true,
    Tty: true,
    User: a.user,
    WorkingDir: a.home,
    Env: ["TERM=xterm-256color", "LANG=C.UTF-8", ...accountEnv(a), `SWITCHYARD_SESSION=${session}`],
    Cmd: ["sh", "-c", startCommand(p, a.home)],
  }
}
```

`openShell(n: number, cols: number, rows: number, as: TermAs = "user")` posts `{ body: shellExec(p, accountOf(p, as), session) }` in place of its inline body; `profilesInfo` adds `...(p.user ? { user: p.user } : {}),` after `addons`.

`verify.ts`: `send({ t: "term.start", term, node, as: "user", cols: 160, rows: 50 })`, and the guard typed before a solution becomes `"/bin/pwd >/dev/null 2>&1 || cd\r"` (home, whoever's it is).

`apps/web/src/sandbox/terms.ts`: import `asOfTerm`; `this.send({ t: "term.start", term, node, as: asOfTerm(term), ...t.size })`.

- [ ] **Step 4: Run them** — same command. Expected: PASS.

- [ ] **Step 5: Docs** — `docs/sandboxes.md` Protocol: the version is **5**; the rows become

```md
| `term.start {term, node, as, cols, rows}` | open a terminal on a node, as `user` (the profile's user, root where it names none) or `root`; `term` is `node<n>` or `node<n>-root` to match |
| `exec {id, cmd, node?, timeoutMs?}` | run `sh -c cmd` on a node as the profile's user, in their home, for setup and checks |
| `write {id, path, content, mode?, node?}` | write a file on a node as root, for exercises; under the user's home, the file and the folders it made become the user's |
```

and `welcome`'s row says the profiles carry their `user`.

- [ ] **Step 6: Gate and commit** — gate as in Task 1 (`gate-t2`), then `git add` the files above and commit: "protocol 5: a terminal opens as the profile's user or as root, each with an id of its own, and the app learns which profiles have a user".

### Task 3: Checks, setup files and the workdir as the user

**Files:**
- Modify: `apps/runner/src/accounts.ts`, `apps/runner/src/sandbox.ts`
- Modify: `apps/runner/src/__tests__/fake-docker.ts`
- Modify: `docs/authoring.md` (after the task block)
- Test: `apps/runner/src/__tests__/accounts.test.ts`, `apps/runner/src/__tests__/sandbox-user.test.ts`

**Interfaces:**
- Consumes: `Account`, `ROOT`, `accountOf`, `accountEnv` (Task 2).
- Produces: `ownerOf(file: string, a: Account): string` (the user, or `""`); `WRITE_SCRIPT: string` (`sh -c WRITE_SCRIPT sh FILE CONTENT MODE OWNER`); `execRaw(container, cmd, timeoutMs, env = ["HOME=/root"], account: Account = ROOT)`; `FakeExec.User`, `FakeExec.WorkingDir`.

- [ ] **Step 1: Write the failing tests**

`accounts.test.ts`, import `ownerOf` and `WRITE_SCRIPT` and `node:fs`, `node:os`, `node:path`:

```ts
describe("ownerOf", () => {
  const learner = { user: "learner", home: "/home/learner" }
  it("gives the user what is in their home, and nothing outside it", () => {
    expect(ownerOf("/home/learner/lab/a.rs", learner)).toBe("learner")
    expect(ownerOf("/home/learner/.bashrc", learner)).toBe("learner")
    expect(ownerOf("/etc/motd", learner)).toBe("")
    expect(ownerOf("/home/learner", learner)).toBe("")
    expect(ownerOf("/home/learnerx/a", learner)).toBe("")
  })
  it("follows .. before it decides, so no path climbs out of the home and takes the user along", () => {
    expect(ownerOf("/home/learner/../../etc/x", learner)).toBe("")
    expect(ownerOf("/home/learner/lab/../a", learner)).toBe("learner")
  })
  it("gives root nothing to change", () => {
    expect(ownerOf("/root/lab/a", ROOT)).toBe("")
  })
})

describe("WRITE_SCRIPT", () => {
  // run on this machine, with a chown on the PATH that logs what it is asked to do
  function run(rel: string, owner: string) {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "sy-write-"))
    try {
      fs.mkdirSync(path.join(root, "bin"))
      fs.mkdirSync(path.join(root, "lab"))
      fs.writeFileSync(path.join(root, "bin/chown"), `#!/bin/sh\necho "chown $*" >>"${root}/log"\n`, { mode: 0o755 })
      const file = path.join(root, rel)
      const r = Bun.spawnSync(["/bin/sh", "-c", WRITE_SCRIPT, "sh", file, "hi", "600", owner], { env: { PATH: `${root}/bin:/usr/bin:/bin` } })
      const log = fs.existsSync(path.join(root, "log")) ? fs.readFileSync(path.join(root, "log"), "utf8").trim().split("\n") : []
      return {
        code: r.exitCode,
        content: fs.readFileSync(file, "utf8"),
        mode: (fs.statSync(file).mode & 0o777).toString(8),
        chowns: log.map((l) => l.split(root).join("<root>")),
      }
    } finally {
      fs.rmSync(root, { recursive: true, force: true })
    }
  }
  it("gives the owner the file, when its folder was there", () => {
    expect(run("lab/a.txt", "learner")).toEqual({ code: 0, content: "hi", mode: "600", chowns: ["chown -R learner: <root>/lab/a.txt"] })
  })
  it("gives the owner every folder it made, from the highest one down", () => {
    expect(run("lab/a/b/c.txt", "learner").chowns).toEqual(["chown -R learner: <root>/lab/a"])
  })
  it("changes no owner without one", () => {
    expect(run("lab/a/b/c.txt", "")).toEqual({ code: 0, content: "hi", mode: "600", chowns: [] })
  })
})
```

`sandbox-user.test.ts`, import `WRITE_SCRIPT` from `../accounts`, and add:

```ts
/** the execs whose command has `what` in it */
const execsOf = (d: FakeDocker, what: string) => d.execs.filter((e) => e.Cmd.join(" ").includes(what))

it("runs a lesson's checks as the profile's user, in their home, with what a login sets", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.exec("echo check")
  const [e] = execsOf(docker, "echo check")
  expect(e).toMatchObject({ User: "learner", WorkingDir: "/home/learner" })
  expect(e.Env).toEqual(["HOME=/home/learner", "USER=learner", "LOGNAME=learner"])
})

it("runs a lesson's checks as root for a profile without a user", async () => {
  const { docker, sandbox } = setup(LINUX)
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.exec("echo check")
  expect(execsOf(docker, "echo check")[0]).toMatchObject({ User: "root", WorkingDir: "/root" })
})

it("makes the workdir as the user, and runs readiness and the reset as root", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(execsOf(docker, "mkdir -p /home/learner/lab")[0]).toMatchObject({ User: "learner" })
  expect(execsOf(docker, "echo base")[0]).toMatchObject({ User: "root" })
  await sandbox.reset("soft")
  expect(execsOf(docker, "echo profile-reset")[0]).toMatchObject({ User: "root" })
})

it("writes as root, and gives the user what it writes in their home, and nothing a .. takes out of it", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.write("/home/learner/lab/a/main.rs", "fn main() {}")
  await sandbox.write("/etc/motd", "hi", { mode: 0o600 })
  await sandbox.write("/home/learner/../../etc/x", "hi")
  const writes = docker.execs.filter((e) => e.Cmd.includes(WRITE_SCRIPT))
  expect(writes.map((e) => [e.User, ...e.Cmd.slice(-4)])).toEqual([
    ["root", "/home/learner/lab/a/main.rs", "fn main() {}", "644", "learner"],
    ["root", "/etc/motd", "hi", "600", ""],
    ["root", "/etc/x", "hi", "644", ""],
  ])
})
```

- [ ] **Step 2: Run them** — `bun test apps/runner/src/__tests__/accounts.test.ts apps/runner/src/__tests__/sandbox-user.test.ts`. Expected: FAIL (no `ownerOf`, no `WRITE_SCRIPT`; execs have no `User`).

- [ ] **Step 3: Implement**

`accounts.ts`, import `path from "node:path"`, and add:

```ts
/** whom a file written at `file` goes to: the account, under its home; "" elsewhere, and for root */
export function ownerOf(file: string, a: Account): string {
  if (a.user === "root") return ""
  return path.posix.normalize(file).startsWith(`${a.home}/`) ? a.user : ""
}

/**
 * What `write` runs as root: sh -c WRITE_SCRIPT sh FILE CONTENT MODE OWNER. It makes the file's
 * folder, writes the file and sets its mode; with an owner, the file, or the highest folder it
 * made with everything in it, goes to that account, so nothing it leaves in a home is root's.
 */
export const WRITE_SCRIPT = [
  'top=$1 d=$(dirname "$1")',
  'while [ ! -e "$d" ]; do top=$d d=$(dirname "$d"); done',
  'mkdir -p "$(dirname "$1")" && printf %s "$2" > "$1" && chmod "$3" "$1" || exit',
  '[ -z "$4" ] || chown -R "$4": "$top"',
].join("\n")
```

`fake-docker.ts`: `FakeExec` gains `User: string` and `WorkingDir: string`, recorded as `User: (body.User ?? "") as string, WorkingDir: (body.WorkingDir ?? "") as string`.

`sandbox.ts`: import `ownerOf`, `ROOT`, `WRITE_SCRIPT` and `path from "node:path"`;

```ts
  private async execRaw(container: string, cmd: string[], timeoutMs: number, env = ["HOME=/root"], account: Account = ROOT): Promise<ExecResult> {
```

with `User: account.user, WorkingDir: account.home` in its body; `waitReady`'s workdir line becomes

```ts
        // the learner's folder is theirs
        const a = accountOf(p)
        await this.execRaw(id, ["mkdir", "-p", p.workdir], 5000, accountEnv(a), a)
```

`exec`:

```ts
  /** run a shell command on a node (checks, setup scripts) as the profile's user, in their home */
  async exec(cmd: string, opts: { node?: number; timeoutMs?: number } = {}) {
    const id = await this.node(opts.node)
    const a = accountOf(this.running.lp.profile)
    return this.execRaw(id, ["sh", "-c", cmd], Math.min(opts.timeoutMs ?? 30_000, MAX_EXEC_MS), accountEnv(a), a)
  }
```

`write` (its comment gains "as root, so a setup can write anywhere; under the profile's user's home, what it makes is the user's"):

```ts
    const id = await this.node(opts.node)
    const f = path.posix.normalize(file)
    const mode = (opts.mode ?? 0o644).toString(8)
    const owner = ownerOf(f, accountOf(this.running.lp.profile))
    const r = await this.execRaw(id, ["sh", "-c", WRITE_SCRIPT, "sh", f, content, mode, owner], 10_000)
    if (r.code !== 0) throw new Error(`Could not write ${file}: ${r.stderr.trim() || `exit ${r.code}`}`)
```

- [ ] **Step 4: Run them** — same command. Expected: PASS.

- [ ] **Step 5: Docs** — in `docs/authoring.md`, after the task example:

```md
Checks and `setup` run as the profile's user, in their home: `learner` in `/home/learner` in the Linux profile, root in `/root` in the Docker profile. A step that needs root says `sudo`, which asks for no password in the sandbox. Exercise files are written as root, and those under the user's home become the user's.
```

- [ ] **Step 6: Gate and commit** — gate (`gate-t3`); commit: "runner: a lesson's checks and the workdir are the profile's user's, and a file written under their home is theirs with every folder it made".

### Task 4: The User/Admin switch

**Files:**
- Create: `apps/web/src/sandbox/dock-tabs.ts`, `apps/web/src/sandbox/dock-user.ts`, `apps/web/src/sandbox/terminal-user.tsx`
- Modify: `apps/web/src/sandbox/terminal-dock.tsx`, `apps/web/src/pages/sandbox.tsx:311`
- Test: `apps/web/src/sandbox/__tests__/dock-user.test.ts` (new), `apps/web/src/sandbox/__tests__/terminal-user.test.tsx` (new)

**Interfaces:**
- Consumes: `TermAs`, `termId(node, as)`, `ProfileInfo.user` (Task 2).
- Produces: `savedAs(store?): TermAs`, `saveAs(as, store?)`, `dockAs(user: string | undefined, picked: TermAs): TermAs`; `TerminalUser({ user, as, onPick })`; `TAB_CLASS`, `TAB_ON`.

- [ ] **Step 1: Write the failing tests**

`dock-user.test.ts`:

```ts
import { describe, expect, it } from "bun:test"

import { memoryStore } from "@/lib/__tests__/memory-store"
import { dockAs, saveAs, savedAs } from "../dock-user"

describe("the dock's account", () => {
  it("is the user's until the learner picks root's, then the one picked, after a reload too", () => {
    const s = memoryStore()
    expect(savedAs(s)).toBe("user")
    saveAs("root", s)
    expect(savedAs(s)).toBe("root")
    saveAs("user", s)
    expect(savedAs(s)).toBe("user")
  })

  it("is the user's when what was kept is not an account", () => {
    const s = memoryStore()
    for (const bad of ["admin", "ROOT", "", "1"]) {
      s.map.set("switchyard.terminal.as", bad)
      expect(savedAs(s)).toBe("user")
    }
  })

  it("is root's only on a profile with a user to switch from", () => {
    expect(dockAs("learner", "root")).toBe("root")
    expect(dockAs("learner", "user")).toBe("user")
    expect(dockAs(undefined, "root")).toBe("user")
  })
})
```

`terminal-user.test.tsx`:

```tsx
import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { TerminalUser } from "../terminal-user"

describe("TerminalUser", () => {
  it("offers the user's shell and root's, and marks the one the terminal runs", () => {
    const html = renderToStaticMarkup(<TerminalUser user="learner" as="root" onPick={() => {}} />)
    expect(html).toContain('role="radiogroup"')
    expect(html).toMatch(/aria-checked="false"[^>]*title="A terminal as learner"[^>]*>User</)
    expect(html).toMatch(/aria-checked="true"[^>]*title="A terminal as root"[^>]*>Admin</)
  })
})
```

- [ ] **Step 2: Run them** — `bun test apps/web/src/sandbox/__tests__/dock-user.test.ts apps/web/src/sandbox/__tests__/terminal-user.test.tsx`. Expected: FAIL (modules missing).

- [ ] **Step 3: Implement**

`dock-tabs.ts`:

```ts
/** the look of the dock's tabs and of the switch beside them: muted, the one picked raised */
export const TAB_CLASS = "h-7 rounded px-2.5 text-sm text-muted-foreground transition-colors hover:text-foreground"
export const TAB_ON = "bg-background text-foreground shadow-sm"
```

`dock-user.ts`:

```ts
/** Whose shell the dock's terminal is, kept in this browser so a reload opens the same one */
import type { TermAs } from "@switchyard/kit/protocol"

import { browserStore, type Store } from "@/lib/stored"

const KEY = "switchyard.terminal.as"

export function savedAs(store: Store = browserStore): TermAs {
  return store.getItem(KEY) === "root" ? "root" : "user"
}

export function saveAs(as: TermAs, store: Store = browserStore): void {
  store.setItem(KEY, as)
}

/** the terminal the dock opens: the one picked on a profile with a user, the profile's own shell on one without */
export function dockAs(user: string | undefined, picked: TermAs): TermAs {
  return user ? picked : "user"
}
```

`terminal-user.tsx`:

```tsx
import type { TermAs } from "@switchyard/kit/protocol"

import { cn } from "@/lib/utils"
import { TAB_CLASS, TAB_ON } from "./dock-tabs"

const CHOICES: { as: TermAs; label: string }[] = [
  { as: "user", label: "User" },
  { as: "root", label: "Admin" },
]

/** the dock's User/Admin switch: whose shell its terminal is, the profile's user's or root's */
export function TerminalUser({ user, as, onPick }: { user: string; as: TermAs; onPick: (as: TermAs) => void }) {
  return (
    <div role="radiogroup" aria-label="Terminal account" className="me-1 flex items-center gap-0.5 rounded-md bg-muted/60 p-0.5">
      {CHOICES.map((c) => (
        <button
          key={c.as}
          type="button"
          role="radio"
          aria-checked={as === c.as}
          title={`A terminal as ${c.as === "root" ? "root" : user}`}
          onClick={() => onPick(c.as)}
          className={cn(TAB_CLASS, as === c.as && TAB_ON)}
        >
          {c.label}
        </button>
      ))}
    </div>
  )
}
```

`terminal-dock.tsx`: drop its own `TAB_CLASS`/`TAB_ON` for `import { TAB_CLASS, TAB_ON } from "./dock-tabs"`; import `type TermAs`, `dockAs`, `saveAs`, `savedAs` and `TerminalUser`; then

```tsx
  const [picked, setPicked] = useState<TermAs>(() => savedAs())
  const user = sb.profile?.user
  const as = dockAs(user, picked)
  const term = termId(node, as)
  const pickAs = (a: TermAs) => {
    setPicked(a)
    saveAs(a)
  }
```

"Run" on a code block types into the user's terminal, so `onRun` also does `setPicked("user")` and `saveAs("user")`. The `ms-auto` group starts with `{user && !showEditor && <TerminalUser user={user} as={as} onPick={pickAs} />}`; the Clear button calls `runner.clearBuffer(term)`; the terminal is `<Terminal key={term} term={term} />`.

`pages/sandbox.tsx:311`: `description="Empties the sandbox and the lab folder on every node. What the profile keeps between resets, like pulled images, stays."`

- [ ] **Step 4: Run them** — same command. Expected: PASS.

- [ ] **Step 5: Gate and commit** — gate (`gate-t4`); commit: "web: the dock's User/Admin switch opens the profile's user's terminal or root's, kept across reloads, where the profile has a user".

### Task 5: The base: the learner, sudo, the prompts and VS Code as the learner

**Files:**
- Modify: `sandboxes/linux/profile.yaml`
- Modify: `sandboxes/linux/files/usr/local/bin/{sandbox-editor,sandbox-reset,sandbox-dockerd}`, `sandboxes/linux/files/usr/local/lib/sandbox/{sandbox-editor.cjs,vsix}`, `sandboxes/linux/files/etc/profile.d/switchyard.sh`, `sandboxes/linux/files/etc/switchyard/motd`, `sandboxes/linux/manifest.sh`
- Modify: `docs/sandboxes.md` (Stages, sandbox-dockerd)
- Test: `apps/runner/src/__tests__/learner.test.ts` (new), `apps/runner/src/__tests__/profiles.test.ts`, `apps/runner/src/__tests__/sandbox-editor.test.ts`

**Interfaces:**
- Consumes: `Profile.user` (Task 1); the runner running checks as the user (Task 3).
- Produces: the account `learner` (uid 1000, groups `sudo`, `docker`), the group `docker` in the base, `~/.hushlogin` and `~/.cache` the learner's, `/opt/vscode-extensions` and `/home/learner/lab` the learner's; `vsix` running VS Code's CLI as the learner; `sandbox-dockerd` refusing daemon control without root.

- [ ] **Step 1: Write the failing tests**

`learner.test.ts`:

```ts
import { expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { findRoot } from "@switchyard/kit/fs"
import type { Profile } from "@switchyard/kit/profile"

import { loadProfiles } from "../profiles"

const linux = () => {
  const lp = loadProfiles(findRoot(import.meta.dir)).get("linux")
  if (!lp) throw new Error("the linux profile is missing")
  return lp
}
/** the profile's prepare as one script: its stages' scripts, in order */
const prepareScript = (p: Profile) => (typeof p.prepare === "string" ? p.prepare : p.prepare.map((s) => s.run).join("\n"))
const text = (name: string) => new TextDecoder().decode(linux().files.find((f) => f.name === name)?.content ?? new Uint8Array())
const fileAt = (name: string) => path.join(linux().dir, linux().profile.files ?? "", name)

it("works as the learner, in their lab", () => {
  expect(linux().profile.user).toBe("learner")
  expect(linux().profile.workdir).toBe("/home/learner/lab")
})

it("makes the learner, with a sudo that asks no password, and the docker group before Docker comes", () => {
  const s = prepareScript(linux().profile)
  expect(s).toContain(" manpages sudo ")
  expect(s).toContain("groupadd --system docker")
  expect(s).toContain("useradd --create-home --uid 1000 --shell /bin/bash --groups sudo,docker learner")
  expect(s).toContain("printf 'learner ALL=(ALL:ALL) NOPASSWD: ALL\\n' >/etc/sudoers.d/learner")
  expect(s).toContain("chmod 440 /etc/sudoers.d/learner")
  expect(s).toContain("install -d -o learner -g learner /home/learner/lab")
})

it("leaves no trace of root's lab in the base", () => {
  const l = linux()
  for (const f of l.files) expect(`${f.name} ${new TextDecoder().decode(f.content).includes("/root/lab")}`).toBe(`${f.name} false`)
  expect(prepareScript(l.profile)).not.toContain("/root/lab")
})

it("prompts as Ubuntu does, with whoever is at it", () => {
  const r = Bun.spawnSync(["/bin/sh", "-c", '. "$1"; printf %s "$PS1"', "sh", fileAt("etc/profile.d/switchyard.sh")], {
    env: { PATH: "/usr/bin:/bin", SWITCHYARD_MOTD: "1" },
  })
  expect(r.stdout.toString()).toBe("\\[\\e[01;32m\\]\\u@\\h\\[\\e[00m\\]:\\[\\e[01;34m\\]\\w\\[\\e[00m\\]\\$ ")
})

// these tests run as a user, never root: as root the script would go on to control a daemon
it.skipIf(process.getuid?.() === 0)("tells the learner to use sudo to control Docker's daemon", () => {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "sy-dockerd-"))
  try {
    fs.writeFileSync(path.join(bin, "dockerd"), "#!/bin/sh\n", { mode: 0o755 })
    for (const cmd of ["restart", "stop", "start", "reload", "config-reset", "supervise"]) {
      const r = Bun.spawnSync(["/bin/sh", fileAt("usr/local/bin/sandbox-dockerd"), cmd], { env: { PATH: `${bin}:/usr/bin:/bin` }, stderr: "pipe" })
      expect(`${r.exitCode} ${r.stderr.toString().trim()}`).toBe(`1 sandbox-dockerd ${cmd} needs root: sudo sandbox-dockerd ${cmd}`)
    }
  } finally {
    fs.rmSync(bin, { recursive: true, force: true })
  }
})

it("runs VS Code's extension CLI as the learner, and leaves its list theirs", () => {
  const vsix = text("usr/local/lib/sandbox/vsix")
  expect(vsix).toContain("runuser -u learner -- /opt/openvscode-server/bin/openvscode-server --extensions-dir /opt/vscode-extensions")
  expect(vsix).toContain('mv "$l.new" "$l" && chown learner: "$l"')
  expect(prepareScript(linux().profile)).toContain("install -d -o learner -g learner /opt/vscode-extensions")
})

it("starts VS Code's server with the token and the machine's settings the learner's", () => {
  const editor = text("usr/local/bin/sandbox-editor")
  expect(editor).toContain('chown learner: "$TOKEN"')
  expect(editor).toContain("runuser -u learner -- sh -c 'm=$HOME/.openvscode-server/data/Machine")
})

it("empties the learner's lab on a reset, and gives it back to them", () => {
  const reset = text("usr/local/bin/sandbox-reset")
  expect(reset).toContain("find /home/learner/lab /tmp -mindepth 1 -delete")
  expect(reset).toContain("install -d -o learner -g learner /home/learner/lab")
})
```

`profiles.test.ts`: the linux base test expects `p.workdir` `/home/learner/lab` and `p.user` `learner`; the clean test's prune list has `/home/learner/.openvscode-server` and `/home/learner/lab` in place of root's.

`sandbox-editor.test.ts`: the fixture type is `vscode: { command: string; args: string[]; env: Record<string, string> }`, and the launch test becomes

```ts
  it("runs VS Code's node itself, as the learner with the learner's groups, which a stop ends, not the launcher script", () => {
    expect(gate.vscode.command).toBe("/usr/bin/setpriv")
    expect(gate.vscode.args.slice(0, 7)).toEqual([
      "--reuid",
      "learner",
      "--regid",
      "learner",
      "--init-groups",
      "/opt/openvscode-server/node",
      "/opt/openvscode-server/out/server-main.js",
    ])
    expect(gate.vscode.env).toEqual({ HOME: "/home/learner", USER: "learner", LOGNAME: "learner", SHELL: "/bin/bash" })
    expect(gate.vscode.args).toContain("--connection-token-file")
    expect(gate.vscode.args.join(" ")).toContain("--host 127.0.0.1 --port 8091")
    expect(gate.vscode.args.join(" ")).toContain("--default-folder /home/learner/lab")
  })
```

- [ ] **Step 2: Run them** — `bun test apps/runner/src/__tests__/learner.test.ts apps/runner/src/__tests__/profiles.test.ts apps/runner/src/__tests__/sandbox-editor.test.ts`. Expected: FAIL.

- [ ] **Step 3: Implement**

`profile.yaml`, system stage: the `userdel` comment becomes `# the image's own user goes, so the learner below is 1000, the first user a fresh server's installer makes`; `sudo` joins the tools after `manpages`; after the tools' install:

```sh
      # the learner: uid 1000, in sudo, which asks them for no password in their own sandbox, and in
      # docker, made here so a terminal opened before the Docker add-on comes on can use it: a
      # process has only the groups it started with. Their .hushlogin keeps bash's sudo hint quiet,
      # and their .cache is theirs before an add-on puts anything in it
      groupadd --system docker
      useradd --create-home --uid 1000 --shell /bin/bash --groups sudo,docker learner
      printf 'learner ALL=(ALL:ALL) NOPASSWD: ALL\n' >/etc/sudoers.d/learner
      chmod 440 /etc/sudoers.d/learner
      runuser -u learner -- sh -c 'touch ~/.hushlogin && mkdir -p ~/.cache'
```

Editor stage: before the first `vsix`, `# VS Code runs as the learner, and rewrites its list of extensions as it runs` + `install -d -o learner -g learner /opt/vscode-extensions`; the last line becomes `rm -rf /home/learner/.openvscode-server/data/logs`. Tidy stage: `install -d -o learner -g learner /home/learner/lab` in place of `mkdir -p /root/lab`. The profile's fields gain `user: learner` above `workdir: /home/learner/lab`.

`sandbox-editor`, the `""` case:

```sh
  "")
    # VS Code runs as the learner: the token is theirs to read, and the machine's settings, the
    # base's and each add-on's in name order, go in their data folder, so an add-on turned on or
    # off changes them when VS Code starts again
    chown learner: "$TOKEN"
    runuser -u learner -- sh -c 'm=$HOME/.openvscode-server/data/Machine && mkdir -p "$m" &&
      jq -s add /usr/local/share/sandbox/vscode/*.json >"$m/settings.json.new" && mv "$m/settings.json.new" "$m/settings.json"'
    exec /opt/openvscode-server/node /usr/local/lib/sandbox/sandbox-editor.cjs
    ;;
```

`sandbox-editor.cjs`:

```js
/**
 * VS Code's server, run as its launcher bin/openvscode-server runs it, as the learner with the
 * learner's groups, docker among them, which spawn's uid and gid alone would drop. The launcher is
 * a shell script that starts node without exec, so a TERM sent to it ends the script alone and VS
 * Code stays, holding its port: the gate runs node itself, through setpriv, which execs it, so the
 * TERM reaches it
 */
const VSCODE = {
  command: "/usr/bin/setpriv",
  args: [
    ...["--reuid", "learner", "--regid", "learner", "--init-groups"],
    "/opt/openvscode-server/node",
    "/opt/openvscode-server/out/server-main.js",
    ...["--host", UPSTREAM.host, "--port", String(UPSTREAM.port)],
    ...["--connection-token-file", TOKEN_FILE, "--extensions-dir", "/opt/vscode-extensions", "--default-folder", "/home/learner/lab"],
    ...["--disable-workspace-trust", "--telemetry-level", "off"],
  ],
  /** what a login as the learner sets */
  env: { HOME: "/home/learner", USER: "learner", LOGNAME: "learner", SHELL: "/bin/bash" },
}
```

and `main` spawns with `{ stdio: ["ignore", "pipe", "pipe"], env: { ...process.env, ...VSCODE.env } }`.

`vsix`:

```sh
# VS Code's extension CLI, as the learner, whose VS Code rewrites the list as it runs
code() { runuser -u learner -- /opt/openvscode-server/bin/openvscode-server --extensions-dir /opt/vscode-extensions "$@"; }
```

`tidy`'s last line becomes `jq -cj '…' "$l" >"$l.new" && mv "$l.new" "$l" && chown learner: "$l"`; the install at the end:

```sh
if [ -f "$1" ]; then f=$1; else f=$(/usr/local/lib/sandbox/get "$@"); fi
# the learner's CLI reads a copy in a folder of theirs: the download's, or the one an add-on packed
# its own extension in, may be root's alone
t=$(runuser -u learner -- mktemp -d)
trap 'rm -rf "$t"' EXIT
cp "$f" "$t/${f##*/}"
code --install-extension "$t/${f##*/}"
tidy
```

`sandbox-reset`: the comment says it empties `~/lab, the learner's lab folder, and /tmp`; the mounts line matches `"^/(home/learner/lab|tmp)(/|$)"`; `find /home/learner/lab /tmp -mindepth 1 -delete 2>/dev/null`; `install -d -o learner -g learner /home/learner/lab` in place of `mkdir -p /root/lab`.

`sandbox-dockerd`: the `/home` tmpfs block in `supervise` goes (its comment with it); after the "Docker is not installed" check:

```sh
# the daemon is the machine's: the learner controls it with sudo
case "${1:-}" in
  supervise | restart | stop | start | reload | config-reset)
    if [ "$(id -u)" != 0 ]; then
      echo "sandbox-dockerd $1 needs root: sudo sandbox-dockerd $*" >&2
      exit 1
    fi
    ;;
esac
```

`etc/profile.d/switchyard.sh`:

```sh
# Switchyard sandbox shell setup
# Ubuntu's colored prompt, for every user: learner@node1:~/lab$ and root@node1:~#
export PS1='\[\e[01;32m\]\u@\h\[\e[00m\]:\[\e[01;34m\]\w\[\e[00m\]\$ '
alias ll='ls -la'
if [ -n "$BASH_VERSION" ] && [ -f /usr/share/bash-completion/bash_completion ]; then . /usr/share/bash-completion/bash_completion; fi
# once per terminal, the learner's: root's shells, from the Admin terminal or sudo -i, start bare
if [ -z "$SWITCHYARD_MOTD" ] && [ "$(id -u)" != 0 ] && [ -f /etc/switchyard/motd ]; then
  export SWITCHYARD_MOTD=1
  printf '\033[2m%s\033[0m\n\n' "$(cat /etc/switchyard/motd)"
fi
```

`etc/switchyard/motd` line 3: `Work in ~/lab. Reset it from the app.`

`manifest.sh`: `-path /home/learner/.openvscode-server -o -path /home/learner/lab` in place of root's two.

- [ ] **Step 4: Run them** — same command. Expected: PASS.

- [ ] **Step 5: Docs** — `docs/sandboxes.md`: the stages example's last line is `install -d -o learner -g learner /home/learner/lab`; after the sandbox-dockerd table: "In the Linux profile, where the learner is not root, `restart`, `stop`, `start`, `reload` and `config-reset` need `sudo`; without root they say so and change nothing."

- [ ] **Step 6: Gate and commit** — gate (`gate-t5`); commit: "sandboxes: the Linux base works as the learner, with sudo that asks no password, Ubuntu's prompts, VS Code's server and extensions theirs, and the docker group from the start".

### Task 6: The add-ons on the learner

**Files:**
- Modify: `sandboxes/linux/files/usr/local/lib/sandbox/stash`
- Modify: `sandboxes/linux/addons/rust/addon.yaml`, `sandboxes/linux/addons/rust/files/usr/local/share/sandbox/vscode/rust.json`
- Move: `sandboxes/linux/addons/rust/files/root/.gdbinit` and `.lldbinit` to `sandboxes/linux/addons/rust/files/home/learner/` (content unchanged)
- Modify: `sandboxes/linux/addons/docker/addon.yaml`
- Test: `apps/runner/src/__tests__/stash.test.ts` (new), `apps/runner/src/__tests__/profiles.test.ts`

**Interfaces:**
- Consumes: the account and `/home/learner/.cache` (Task 5); `vsix` as the learner (Task 5).
- Produces: `stash seed SED` (unpacks the newest complete stash of another version, its names changed by GNU tar's `--transform SED`; exit 1 when there is none); the Rust toolchains in `/home/learner`; the Rust ready check `runuser -u learner -- rustc --version | cut -d' ' -f2`.

- [ ] **Step 1: Write the failing tests**

`stash.test.ts`:

```ts
import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { findRoot } from "@switchyard/kit/fs"

const STASH = path.join(findRoot(import.meta.dir), "sandboxes/linux/files/usr/local/lib/sandbox/stash")
const roots: string[] = []
afterEach(() => {
  for (const r of roots.splice(0)) fs.rmSync(r, { recursive: true, force: true })
})

/** an add-on cache holding these stashes, each so many seconds old, and `stash seed` run on it with a tar and a zstd that log what they are asked */
function seedFrom(stashes: Record<string, number>) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "sy-stash-"))
  roots.push(root)
  const bin = path.join(root, "bin")
  const cache = path.join(root, "cache")
  fs.mkdirSync(bin)
  fs.mkdirSync(cache)
  for (const tool of ["tar", "zstd"]) fs.writeFileSync(path.join(bin, tool), `#!/bin/sh\necho "${tool} $*" >>"${root}/log"\n`, { mode: 0o755 })
  const now = Date.now() / 1000
  for (const [name, age] of Object.entries(stashes)) {
    fs.writeFileSync(path.join(cache, name), "x")
    fs.utimesSync(path.join(cache, name), now - age, now - age)
  }
  const r = Bun.spawnSync(["/bin/sh", STASH, "seed", "s,^root/,home/learner/,"], {
    env: { PATH: `${bin}:/usr/bin:/bin`, SANDBOX_CACHE: cache, SANDBOX_ADDON_HASH: "new" },
    stderr: "pipe",
  })
  const log = fs.existsSync(path.join(root, "log")) ? fs.readFileSync(path.join(root, "log"), "utf8").trim().split("\n") : []
  return { code: r.exitCode, log: log.map((l) => l.split(cache).join("<cache>")) }
}

it("seeds from the newest complete stash of another version, its names changed as asked", () => {
  expect(seedFrom({ "stash-old.tar.zst": 300, "stash-older.tar.zst": 600, "stash-new.tar.zst": 10, "stash-newest.tar.zst.part": 5 })).toEqual({
    code: 0,
    log: ["zstd -tq <cache>/stash-old.tar.zst", "tar -C / --zstd --transform s,^root/,home/learner/, -xf <cache>/stash-old.tar.zst"],
  })
})

it("fails with no stash of another version, so the install builds everything", () => {
  expect(seedFrom({ "stash-new.tar.zst": 10, "stash-newest.tar.zst.part": 5 }).code).toBe(1)
  expect(seedFrom({}).code).toBe(1)
})
```

`profiles.test.ts`, the Rust test: `ready` is `{ run: "runuser -u learner -- rustc --version | cut -d' ' -f2", timeout: 120 }`; `install` contains `--default-toolchain none`, `toolchain install --no-self-update 1.99.0`, `toolchain install --no-self-update nightly-2026-10-11`, `stash seed 's,^root/,home/learner/,'`, `if stash restore $keep; then`, `stash save $keep`, `install -d -o learner -g learner /var/cache/sy-grade`; `remove` contains `rm -rf /home/learner/.rustup /home/learner/.cargo /home/learner/.cache/miri`; the files list has `home/learner/.gdbinit 644` and `home/learner/.lldbinit 644` after `etc/profile.d/rust.sh 644`; `rust-analyzer.server.path` is `/home/learner/.cargo/bin/rust-analyzer`. The Docker test: `remove` contains ` /root/.docker /home/learner/.docker` and not `groupdel`.

- [ ] **Step 2: Run them** — `bun test apps/runner/src/__tests__/stash.test.ts apps/runner/src/__tests__/profiles.test.ts`. Expected: FAIL.

- [ ] **Step 3: Implement**

`stash`: the header gains

```sh
# stash seed SED: unpacks the newest complete stash of another version of the add-on, its names
# changed by the tar transform SED, so the install that follows downloads only what changed. It
# fails when there is none, or when it is broken.
```

and a case before `*)`:

```sh
  seed)
    o=$(ls -t "$SANDBOX_CACHE"/stash-*.tar.zst 2>/dev/null | grep -vxF "$f" | head -n 1)
    [ -n "$o" ] || exit 1
    zstd -tq "$o"
    tar -C / --zstd --transform "$2" -xf "$o"
    ;;
```

with the usage line `usage: stash save|restore PATH... | stash seed SED`.

Rust `install`, from `gh=…` to the extensions (the packages, the pinned sums and the extensions stay as they are):

```sh
  gh=https://github.com
  # rustup, Cargo and Miri are the learner's, in their home as on a workstation: every step that
  # makes or runs them runs as the learner, whose rustup root cannot use
  h=/home/learner
  export PATH=$h/.cargo/bin:$PATH
  as_learner() { runuser -u learner -- "$@"; }
  # what the first install builds, kept in the add-on's stash: rustup's and Cargo's homes, Miri's
  # sysroot and the two downloaded programs. Every later install, on any node and in any snapshot,
  # restores them in seconds
  keep="$h/.rustup $h/.cargo $h/.cache/miri /usr/local/bin/wasmtime /usr/local/bin/cargo-semver-checks"
  if stash restore $keep; then
    echo "Restored Rust 1.99.0, the nightly with Miri and the tools from the add-on's stash"
  else
    # nothing a broken stash half unpacked stays in the way
    rm -rf $keep
    # an earlier version's stash, from when Rust was root's, moved into the learner's home: each
    # step below then finds what it would download, and fetches only what changed
    if stash seed 's,^root/,home/learner/,'; then
      echo "Starting from the stash of an earlier version of the add-on"
      for p in $h/.rustup $h/.cargo $h/.cache/miri; do [ ! -e "$p" ] || chown -R learner: "$p"; done
    else
      rm -rf $keep
    fi
    w=$(as_learner mktemp -d)
    # Rust: rustup from its pinned release, then the course's toolchain with its components and the
    # musl and WASI targets. rustup checks every component against the release's manifest
    if [ ! -x $h/.cargo/bin/rustup ]; then
      echo "Installing rustup 1.29.1"
      f=$(get "https://static.rust-lang.org/rustup/archive/1.29.1/$t-unknown-linux-gnu/rustup-init" $ru)
      install -m 755 "$f" "$w/rustup-init"
      as_learner "$w/rustup-init" -y -q --no-modify-path --profile minimal --default-toolchain none
    fi
    echo "Installing Rust 1.99.0"
    as_learner rustup -q toolchain install --no-self-update 1.99.0 --profile minimal \
      -c rustfmt -c clippy -c rust-src -c rust-analyzer -c llvm-tools -t $t-unknown-linux-musl -t wasm32-wasip2
    as_learner rustup default 1.99.0
    # rustup stays the pinned release: no command updates it on its own
    as_learner rustup set auto-self-update disable
    # one compile job per GiB … (unchanged: m, l, j, CARGO_BUILD_JOBS)
    # Miri runs on nightly only: one pinned nightly, installed under the name "nightly" so that
    # `cargo +nightly miri test` works as Miri's own docs say, and its sysroot built now
    if ! as_learner rustc +nightly --version 2>/dev/null | grep -qF "(6f5da406b 2026-10-10)"; then
      echo "Installing the nightly toolchain with Miri"
      rm -rf $h/.rustup/toolchains/nightly-$t-unknown-linux-gnu $h/.rustup/update-hashes/nightly-$t-unknown-linux-gnu
      as_learner rustup -q toolchain install --no-self-update nightly-2026-10-11 --profile minimal -c miri -c rust-src
      mv $h/.rustup/toolchains/nightly-2026-10-11-$t-unknown-linux-gnu $h/.rustup/toolchains/nightly-$t-unknown-linux-gnu
      mv $h/.rustup/update-hashes/nightly-2026-10-11-$t-unknown-linux-gnu $h/.rustup/update-hashes/nightly-$t-unknown-linux-gnu
      # (the comment on Miri's sysroot hash and file times, unchanged)
      find "$(as_learner rustc +nightly --print sysroot)/lib/rustlib/src" -exec touch -h -d "@$(date +%s)" {} +
    fi
    as_learner cargo +nightly miri setup >/dev/null
    # tools: … (the comment unchanged)
    echo "Installing wasmtime, cargo-semver-checks, cargo-expand, cbindgen and mini-redis"
    case $(wasmtime --version 2>/dev/null) in
      "wasmtime 49.0.2"*) ;;
      *)
        f=$(get "$gh/bytecodealliance/wasmtime/releases/download/v49.0.2/wasmtime-v49.0.2-$t-linux.tar.xz" $wt)
        tar -xJf "$f" --strip-components=1 -C /usr/local/bin "wasmtime-v49.0.2-$t-linux/wasmtime"
        ;;
    esac
    case $(cargo-semver-checks --version 2>/dev/null) in
      "cargo-semver-checks 0.51.0") ;;
      *)
        f=$(get "$gh/obi1kenobi/cargo-semver-checks/releases/download/v0.51.0/cargo-semver-checks-$t-unknown-linux-gnu.tar.gz" $sc)
        tar -xzf "$f" -C /usr/local/bin cargo-semver-checks
        ;;
    esac
    for crate in cargo-expand@1.0.127 cbindgen@0.29.4 mini-redis@0.4.1; do
      as_learner cargo install --list | grep -qxF "${crate%@*} v${crate#*@}:" ||
        as_learner env CARGO_TARGET_DIR="$w/target" cargo install -q --locked "$crate"
    done
    # the course's crates, fetched now so that builds work offline (Cargo.lock pins them)
    echo "Fetching the crates the course uses"
    as_learner cargo fetch -q --locked --offline --manifest-path /opt/sy-crates/Cargo.toml 2>/dev/null ||
      as_learner cargo fetch -q --locked --manifest-path /opt/sy-crates/Cargo.toml
    rm -rf "$w"
    echo "Keeping Rust in the add-on's stash"
    stash save $keep
  fi
  # what the graders build, and the debuggers' settings the add-on's files put in the learner's
  # home, are the learner's
  install -d -o learner -g learner /var/cache/sy-grade
  chown learner: $h/.gdbinit $h/.lldbinit
  # every rustup proxy and installed tool on the PATH a check runs with, which has no login shell,
  # and the one VS Code runs with; the list tells the reset which programs are the install's
  for b in $h/.cargo/bin/*; do ln -sf "$b" /usr/local/bin/; done
  ls $h/.cargo/bin >/usr/local/share/sandbox/cargo-bin
  as_learner rustup completions bash >/usr/share/bash-completion/completions/rustup
  as_learner rustup completions bash cargo >/usr/share/bash-completion/completions/cargo
```

Rust `remove`: `rm -rf /home/learner/.rustup /home/learner/.cargo /home/learner/.cache/miri /var/cache/sy-grade /opt/sy-crates`. Rust `ready`: `{ run: "runuser -u learner -- rustc --version | cut -d' ' -f2", timeout: 120 }`. Rust `reset`:

```sh
  # what the graders built
  find /var/cache/sy-grade -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null
  # the overrides the learner's rustup keeps for folders in ~/lab and /tmp, which the base's reset
  # empties after this one, and for folders already gone
  runuser -u learner -- rustup override list 2>/dev/null | awk '$1 ~ "^/(home/learner/lab|tmp)(/|$)" {print $1}' | while read -r d; do
    runuser -u learner -- rustup override unset --path "$d" >/dev/null 2>&1 </dev/null
  done
  runuser -u learner -- rustup override unset --nonexistent >/dev/null 2>&1
  # programs the learner installed with cargo install; the install's own stay
  for b in /home/learner/.cargo/bin/*; do grep -qx "${b##*/}" /usr/local/share/sandbox/cargo-bin || rm -f "$b"; done
```

`git mv sandboxes/linux/addons/rust/files/root/.gdbinit sandboxes/linux/addons/rust/files/home/learner/.gdbinit` and the same for `.lldbinit`. `rust.json`: `"rust-analyzer.server.path": "/home/learner/.cargo/bin/rust-analyzer"`.

Docker `remove`: `/root/.docker /home/learner/.docker` end the `rm -rf` list; the `groupdel` line goes, and its comment becomes `# the folders its socket's links were in, which no unit of the base has. The group docker is the base's, made before docker-ce, which keeps it`.

- [ ] **Step 4: Run them** — same command. Expected: PASS.

- [ ] **Step 5: Gate and commit** — gate (`gate-t6`); `git add` the files and the moves; commit: "sandboxes: the Rust add-on installs into the learner's home, seeded from root's old stash so nothing is downloaded again, and Docker's leaves the docker group to the base".

### Task 7: The Rust course's paths

**Files:**
- Modify: every file `git grep -l /root -- courses/rust` lists (lessons, exams, shared scripts)
- Script (not committed): `<scratch>/learner-paths.py`

**Interfaces:**
- Consumes: the lab at `/home/learner/lab` (Task 5).
- Produces: no `/root` left in `courses/rust`.

- [ ] **Step 1: Write the transform** — `<scratch>/learner-paths.py`:

```python
# The Rust course's paths, moved from root's home to the learner's: /home/learner in commands,
# checks, setups and outputs, ~/ in prose. Prints each file it changed, with its count of lines.
# Usage: python3 -I learner-paths.py FILE...
import re
import sys

PROSE_KEYS = {"title", "goal", "hints", "name", "question", "text", "explain", "why", "intro",
              "description", "note", "objective", "outcome", "tagline", "options", "correct"}
KEYED = {"task", "quiz", "command", "exercise", ""}
PROSE_FENCES = {"mistakes"}
KEY = re.compile(r"^(\s*(?:-\s+)?)([A-Za-z_][\w-]*):(\s|$)")
FENCE = re.compile(r"^\s*```([a-z-]*)\s*$")
BLOCK = re.compile(r"^[|>][-+0-9]*\s*(#.*)?$")


def absolute(s):
    return re.sub(r"/root\b", "/home/learner", s)


def prose(s):
    s = s.replace("file:///root/", "file:///home/learner/")
    s = re.sub(r"/root/(?=lab\b|\.[A-Za-z])", "~/", s)
    return re.sub(r"/root\b", "/home/learner", s)


class Keyed:
    """YAML a line at a time: a line takes the kind of the key it is under, found by column, and a
    block scalar's lines keep their key's kind to its end"""

    def __init__(self):
        self.stack = []
        self.block = None

    def line(self, s):
        if not s.strip():
            return s
        indent = len(s) - len(s.lstrip())
        if self.block is not None and indent > self.block[0]:
            return prose(s) if self.block[1] else absolute(s)
        self.block = None
        m = KEY.match(s)
        if m:
            col = m.start(2)
            while self.stack and self.stack[-1][0] >= col:
                self.stack.pop()
            kind = m.group(2) in PROSE_KEYS
            self.stack.append((col, kind))
            if BLOCK.match(s[m.end():].strip()):
                self.block = (col, kind)
            return prose(s) if kind else absolute(s)
        while self.stack and self.stack[-1][0] > indent:
            self.stack.pop()
        return prose(s) if self.stack and self.stack[-1][1] else absolute(s)


def markdown(lines):
    out, fence, keyed = [], None, None
    for s in lines:
        m = FENCE.match(s)
        if fence is None and m:
            fence = m.group(1)
            keyed = Keyed() if fence in KEYED else None
            out.append(s)
        elif fence is not None and m and m.group(1) == "":
            fence = None
            out.append(s)
        elif fence is None:
            out.append(prose(s))
        elif keyed is not None:
            out.append(keyed.line(s))
        else:
            out.append(prose(s) if fence in PROSE_FENCES else absolute(s))
    return out


for name in sys.argv[1:]:
    with open(name, encoding="utf-8") as f:
        lines = f.read().split("\n")
    if name.endswith(".md"):
        new = markdown(lines)
    elif name.endswith((".yaml", ".yml")):
        k = Keyed()
        new = [k.line(s) for s in lines]
    else:
        new = [absolute(s) for s in lines]
    changed = sum(a != b for a, b in zip(lines, new))
    if changed:
        with open(name, "w", encoding="utf-8") as f:
            f.write("\n".join(new))
        print(f"{changed:4d} {name}")
```

- [ ] **Step 2: Run it and read the result**

```bash
python3 -I <scratch>/learner-paths.py $(git grep -l /root -- courses/rust)
git grep -n /root -- courses/rust            # Expected: nothing
git diff --stat -- courses/rust               # 28 files
git diff -U0 -- courses/rust | grep '^+' | grep '~/' | head -40   # prose: goals, hints, names, mistakes
git diff -U0 -- courses/rust | grep '^+' | grep -E 'run:|setup:|^\+\s*cd ' | head -40   # commands: /home/learner
```

Expected: no `/root` left; prose lines read `~/lab`, `~/.cargo`, `~/.rustup`; commands, checks, setups and outputs read `/home/learner/…`. A line in the wrong kind is fixed by hand.

- [ ] **Step 3: Check the course compiles** — `bun run check`. Expected: exit 0.

- [ ] **Step 4: Gate and commit** — gate (`gate-t7`); `git add courses/rust`; commit: "courses: the Rust course works in the learner's lab, /home/learner in commands, checks and outputs and ~/lab in its prose".

### Task 8: Build it, and check it in node 1

No new code: the image, the add-ons and the first lesson, checked in a running sandbox. Every finding that needs a change goes back to the task that owns the file, with a test, and is committed on its own.

- [ ] **Step 1: Room and the runner** — `df -h /System/Volumes/Data` shows more than 5 GB free. Restart the runner on `:4839` (the runner holds the profile) and wait for `Listening` after the restart's marker.

- [ ] **Step 2: Build** — ensure the `linux` sandbox with the Rust add-on through the runner's socket (`<scratch>/sy.ts`, speaking protocol 5). Expected: the system, editor and tidy stages build; the Rust level's log has "Starting from the stash of an earlier version of the add-on" and no "Installing rustup 1.29.1".

- [ ] **Step 3: The account** — in node 1:

```bash
docker exec switchyard-linux-1 id learner                      # uid=1000(learner) gid=1000(learner) groups=1000(learner),27(sudo),<n>(docker)
docker exec -u learner switchyard-linux-1 sudo -n true; echo $?   # 0
docker exec -u learner switchyard-linux-1 sh -c 'apt-get install -y -q htop 2>&1 | tail -1'   # a Permission denied line
docker exec switchyard-linux-1 stat -c '%a %U' /etc/sudoers.d/learner   # 440 root
```

- [ ] **Step 4: The terminals, the writes and VS Code** — through `sy.ts`: a User terminal shows `learner@node1:~$`, and `sudo -i` in it shows `root@node1:~#` with no motd; an Admin terminal shows `root@node1:~#`; `write` of `/home/learner/lab/w/a/b.txt` leaves `w`, `a` and `b.txt` the learner's (`stat -c %U`); `ps -o user= -C node` lists `learner` for VS Code's server, and its `/proc/<pid>/status` `Groups:` line has the docker group.

- [ ] **Step 5: Docker** — with a User terminal opened before the Docker add-on goes on, turn it on; then in that same terminal `docker ps` prints the header line. `sandbox-dockerd restart` without sudo says to use sudo.

- [ ] **Step 6: Rust as the learner** — through `exec` (the learner): `cd ~/lab && cargo new -q t1 && cd t1 && sy-build .`, then `find /home/learner/lab /var/cache/sy-grade -user root` prints nothing. `bun run verify rust/getting-started/hello-cargo` passes (output filtered as the runner's logs are).

- [ ] **Step 7: The clean test** — for each add-on: copy `manifest.sh` into node 1, take the list as root, turn the add-on on, then off, take it again: the two lists are the same.

- [ ] **Step 8: No orphans** — `docker image ls` and `docker volume ls` show no image or volume of ours that no profile, stage or level uses. Commit nothing unless a step found a defect.

---

## Self-review

- **Spec coverage:** the account, sudo, the lab, the prompts (Task 5); the switch (Tasks 2, 4); VS Code as the learner (Task 5); what runs as whom (Tasks 2, 3); protocol 5 (Task 2); the profile's `user` and a profile without one (Tasks 1, 2, 3); the base's account, sudo, editor, reset and shell setup (Task 5); Rust and Docker on the learner, the clean test (Tasks 6, 8); the Rust course (Task 7); every "in a node" test (Task 8); the order (this plan before the add-ons plan's Task 13).
- **Placeholders:** none; the Rust install's two unchanged comments and the job-count lines are named, not elided in meaning.
- **Types:** `TermAs`, `termId(node, as)`, `asOfTerm`, `Account`, `accountOf`, `accountEnv`, `ownerOf`, `WRITE_SCRIPT`, `startCommand(p, home)`, `shellExec`, `savedAs`/`saveAs`/`dockAs`, `TerminalUser` are each defined once and used with the same signatures.
- **Review Focus:** each line has its test in its owning task.
