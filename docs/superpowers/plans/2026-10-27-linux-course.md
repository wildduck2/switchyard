# Linux Course Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship `courses/linux-and-networking` (44 modules, 321 lessons, nine parts) on the `linux`
profile. The terminal opens Bash, a lab machine runs systemd, and six add-ons install as the learner
reaches them.

**Architecture:** Phase A changes the platform once, adding a `shell` key to the sandbox request
that runs from the compiler through the runner to the dock. It then proves the lab machine in a
throwaway container and builds the first two add-ons, `linux-shell` and `linux-lab`. Phases B to G
write the modules part by part. Each part starts with the add-on or spike it first needs. Each
module is captured in this plan's own capture nodes, never in the runner's sandbox, and committed
once. One runner verify over the whole course comes at the end.

**Tech Stack:** Bun 1.3, TypeScript, React 19, xterm.js, Docker Engine API, Ubuntu 26.04 (snapshot
2026-10-12), systemd-nspawn, QEMU (TCG), the kit compiler, Codex for exam drafts.

**Spec:** `docs/superpowers/specs/2026-10-27-linux-course-design.md`. The places a lesson runs
(§5), the lab machine, the add-on table, the reset, how lessons are written (§6), the module table
(§7), LPIC coverage (§8) and the open items (§10) are defined there and not repeated here.
`courses/linux-and-networking/course.yaml` is the module and lesson list, and `coverage.md` assigns
every LPIC item and command to its lesson.

## Global Constraints

- Work only in the worktree `.claude/worktrees/lesson-addons` on `feat/linux-course`. Never touch
  the main checkout, `courses/sql`, the runner on :4839, or any `switchyard-linux-*` container,
  network or volume: they are the SQL session's.
- The `linux` profile (`sandboxes/linux/profile.yaml`, its `files/`) does not change. The course's
  needs go into add-ons under `sandboxes/linux/addons/linux-*`.
- No subagents and no workflows (the user's rule). Codex drafts exams through the existing exam
  pipeline, as for the Git course.
- One commit per task, with `git commit -q -F <file> -- <paths>`. Write the message file with a
  unique name in the scratchpad, then read the commit back with `git log -1`.
- The gate is `bun run lint && bun run typecheck && bun run test && bun run check && bun run build`.
  It writes to a log in the scratchpad and is chained with `&&` before the commit, never piped into
  `tail`. If runner tests fail on file modes, run the scratchpad's `modes.py` first, because
  Syncthing resets modes.
- Every kit change leaves the Docker, Git, Rust and SQL courses compiling as before (`bun run check`).
- Captures, smoke tests and exam checks run in this plan's capture nodes: `sy-linux-cap-1` to
  `sy-linux-cap-3` on the Docker network `sy-linux-cap`. They are made by the scratchpad's
  `capnode.sh` (Task 5) and carry no `dev.switchyard` label, so no runner ever removes them. Remove
  them at the end of each phase. Capture scripts are copied into the node and run from the file
  there; never use `sh -s <`.
- Before any download or image build over 500 MB, check `df -h /System/Volumes/Data`.
- Restarting the runner, and any `bun run verify`, replaces the runner the SQL session uses, so it
  is agreed with the user first. So is every push, publish and deploy.
- §5's rule binds every lesson. Accounts, `/etc`, packages, units, services, scheduled jobs,
  locales and firewall rules change only in the lab machine or the VM. Kernel-global work goes
  only in the VM. Topologies in the node live wholly inside namespaces.
- Checks compare stdout only and assert invariants, never counts, sizes, addresses or times. They
  wait for readiness, never `sleep` a fixed time, and print the state they found when they give up.
- Output is real, captured in a capture node, the lab machine or the VM. `…` trims output and never
  hides the line the lesson is about. Every command, field and line of output shown is explained.
- Every command block a learner runs is fenced `runnable`. A block that runs in the lab machine
  comes after the lesson's `lab`, and the prose says which machine each block runs on.
- Typed solutions never open an editor, a pager or a full-screen program: use `man -P cat`,
  `systemctl --no-pager` and `top -bn1`. They never `export` anything a later module would inherit.
  They never put `!` inside double quotes, because interactive Bash expands history there.
- No add-on may be larger than the SQL add-on, about 1.5 GB on disk. One that is gets split by
  module.
- No check needs the internet. Content uses they/them and shows no real usernames, author paths or
  tokens.

## Review Focus

1. **A learner opens a Bash lesson while a zsh terminal from the Docker course is open on the same
   node.** The dock shows the Bash terminal, and a block's Run types into it, never into zsh.
   Pinned in Task 3.
2. **A course asks for a shell the node does not list in `/etc/shells`**, or does not have. The
   terminal opens the profile's shell, never an error and never an unlisted program. Pinned in
   Task 2.
3. **A reset arrives while the lab machine is still booting.** It leaves no `systemd-nspawn`
   process, no overlay mount, no `ve-lab*` link and no namespace, and the next `lab` boots. Pinned
   in Task 6.
4. **An add-on installs while the lab machine runs**, which changes its lower layer underneath it.
   The next boot is clean and has the new packages. Pinned in Task 4 (spike) and Task 6.
5. **In a two-node module, node 2 starts after node 1's machine has booted.** `lab1` and `lab2`
   still reach each other by name. Pinned in Task 6.

---

## File structure

| File | Responsibility |
| --- | --- |
| `packages/kit/src/protocol.ts` | `SandboxReq.shell`, `SHELL_NAME`, `term.start.shell`, `termId(node, shell?)`, `nodeOfTerm`, `shellOfTerm` |
| `packages/kit/src/types.ts` | `SandboxSpec` gains `shell` |
| `packages/kit/src/compiler/sandbox.ts` | parses `shell`, inherits it within one profile |
| `docs/authoring.md` | the `shell` key |
| `apps/runner/src/messages.ts` | validates `term.start.shell` against the term id |
| `apps/runner/src/sandbox.ts` | `startCommand(p, home, shell?)`, `openShell(n, cols, rows, shell?)` |
| `apps/runner/src/server.ts` | passes the shell through |
| `apps/runner/src/verify.ts` | opens each item's terminal with its `req.shell` |
| `apps/web/src/sandbox/terms.ts` | sends the shell named by the term id |
| `apps/web/src/sandbox/runner-client.ts` | `setShell()`, and `run()` types into the current shell's terminal |
| `apps/web/src/sandbox/terminal-dock.tsx` | tabs and focus use `termId(node, req?.shell)` |
| `sandboxes/linux/addons/linux-shell/` | Vim as `vi`/`vim`, shell tools, the node-side reset |
| `sandboxes/linux/addons/linux-lab/` | systemd, nspawn, the machine's services, `lab` |
| `sandboxes/linux/addons/linux-system/`, `linux-net/`, `linux-services/`, `linux-vm/` | the later parts' tools |
| `courses/linux-and-networking/tools/coverage.ts` | regenerates the command table and checks a module's coverage |
| `courses/linux-and-networking/course.yaml`, `coverage.md` | outline, add-on lines, coverage |
| `courses/linux-and-networking/modules/<module>/<lesson>.md`, `exam.yaml`, `shared/` | lessons, exams, fixtures |
| `courses/linux-and-networking/diagrams/*.tsx`, `names.json` | diagrams |

---

## Phase A: platform, the lab machine, the first add-ons

### Task 1: `shell` in the sandbox request

**Files:**
- Modify: `packages/kit/src/protocol.ts`, `packages/kit/src/types.ts`, `packages/kit/src/compiler/sandbox.ts`, `docs/authoring.md`
- Test: `packages/kit/src/compiler/__tests__/sandbox.test.ts`, `packages/kit/src/__tests__/protocol.test.ts`

**Interfaces:**
- Produces:
  - `export const SHELL_NAME = /^[a-z][a-z0-9-]*$/`.
  - `SandboxReq.shell?: string`, set only when a level sets it.
  - `termId(node: number, shell?: string): string`, giving `node1` or `node1-bash`.
  - `nodeOfTerm(term: string): number | null`, which accepts both forms.
  - `shellOfTerm(term: string): string | null`.
  - `term.start` gains `shell?: string`.
  - In `sandbox.ts`, `KEYS` gains `"shell"`.

- [ ] **Step 1: Write the failing tests**

```ts
// sandbox.test.ts
test("a shell inherits down the levels of one profile", () => {
  const course = mergeSandbox(null, { profile: "linux", shell: "bash" }, profiles, "c.yaml", 1)
  expect(mergeSandbox(course, { nodes: 2 }, profiles, "c.yaml", 2)).toEqual({ profile: "linux", nodes: 2, shell: "bash" })
})
test("switching profile drops the shell", () => {
  const course = mergeSandbox(null, { profile: "linux", shell: "bash" }, profiles, "c.yaml", 1)
  expect(mergeSandbox(course, { profile: "other" }, profiles, "c.yaml", 2)).not.toHaveProperty("shell")
})
test("a shell is a command name, not a path", () => {
  expect(() => parseSandboxSpec({ shell: "/bin/bash" }, "c.yaml", 1)).toThrow('sandbox: "shell" must be a shell name such as bash')
})
// protocol.test.ts
test("terminal ids carry the shell when there is one", () => {
  expect(termId(1)).toBe("node1")
  expect(termId(2, "bash")).toBe("node2-bash")
  expect(nodeOfTerm("node2-bash")).toBe(2)
  expect(shellOfTerm("node2-bash")).toBe("bash")
  expect(shellOfTerm("node1")).toBeNull()
  for (const bad of ["node1-", "node1-Bash", "node0-bash", "node1-/bin/sh"]) expect(nodeOfTerm(bad)).toBeNull()
})
```

Use the test files' existing `profiles` fixture, adding a second profile `other` if it has none.

- [ ] **Step 2: Run the tests and see them fail**

Run: `bun test packages/kit/src/compiler/__tests__/sandbox.test.ts packages/kit/src/__tests__/protocol.test.ts`
Expected: FAIL. The failures name the unknown key "shell", and `shellOfTerm` is undefined.

- [ ] **Step 3: Implement**

Parse `shell` the way `profile` is parsed, with `SHELL_NAME` and the message above. In
`mergeSandbox`, use `const shell = spec.shell ?? inherit?.shell` and spread it like `memory`.
`nodeOfTerm` matches `^node([1-9])(?:-([a-z][a-z0-9-]*))?$`. In `docs/authoring.md`'s sandbox keys,
add one paragraph: `shell` names the login shell the dock's terminals open; the node must list it in
`/etc/shells`, otherwise the terminal opens the profile's shell; and each shell gets its own
terminal per node.

- [ ] **Step 4: Run the tests, then every course's check**

Run: the same `bun test`, then `bun run check`.
Expected: PASS, with every course's module and lesson counts as before.

- [ ] **Step 5: Commit** `kit: a sandbox can name the shell its terminals open`

### Task 2: The runner opens the requested shell

**Files:**
- Modify: `apps/runner/src/messages.ts`, `apps/runner/src/server.ts`, `apps/runner/src/sandbox.ts`, `apps/runner/src/verify.ts`
- Test: `apps/runner/src/__tests__/messages.test.ts`, `apps/runner/src/__tests__/sandbox.test.ts`

**Interfaces:**
- Consumes: `SHELL_NAME`, `termId`, `shellOfTerm` (Task 1).
- Produces:
  - `startCommand(p: Profile, home: string, shell?: string): string`.
  - `shellExec(p: Profile, a: Account, session: string, shell?: string)`.
  - `Sandbox.openShell(n: number, cols: number, rows: number, shell?: string): Promise<Shell>`.
  - verify's `terminal(node: number, shell?: string)`.

- [ ] **Step 1: Write the failing tests**

```ts
// messages.test.ts
test("term.start takes a shell that matches its term id", () => {
  const ok = parseClientMsg(JSON.stringify({ t: "term.start", term: "node1-bash", node: 1, cols: 80, rows: 24, shell: "bash" }))
  expect(ok).toEqual({ t: "term.start", term: "node1-bash", node: 1, cols: 80, rows: 24, shell: "bash" })
  for (const m of [
    { term: "node1", shell: "bash" }, { term: "node1-bash" }, { term: "node1-bash", shell: "zsh" }, { term: "node1-x", shell: "/bin/x" },
  ]) expect(parseClientMsg(JSON.stringify({ t: "term.start", node: 1, cols: 80, rows: 24, ...m }))).toBeNull()
})
// sandbox.test.ts
test("a requested shell runs only when /etc/shells lists it, else the profile's shell", () => {
  const cmd = startCommand(profile, "/home/learner", "bash")
  expect(cmd).toContain(`s=$(command -v 'bash')`)
  expect(cmd).toContain(`grep -qxF "$s" /etc/shells`)
  expect(cmd.endsWith(startCommand(profile, "/home/learner").replace(/^cd '\/home\/learner'; /, ""))).toBe(true)
})
```

- [ ] **Step 2: Run them and see them fail**

Run: `bun test apps/runner/src/__tests__/messages.test.ts apps/runner/src/__tests__/sandbox.test.ts`
Expected: FAIL. `shell` is dropped from the message, and `startCommand` takes no shell.

- [ ] **Step 3: Implement**

With a shell, `startCommand` puts this before the existing profile-shell line:
`s=$(command -v '<shell>'); if [ -n "$s" ] && grep -qxF "$s" /etc/shells; then exec "$s" -l; fi;`
- `openShell` passes the shell to `shellExec` and then to `startCommand`.
- `startTerm` in `server.ts` passes `m.shell`.
- `messages.ts` rejects a shell that fails `SHELL_NAME` or differs from `shellOfTerm(term)`.
- In `verify.ts`, `terminal(node, shell)` uses `termId(node, shell)` and sends `shell`. Every
  caller passes the item's `req.shell`.

- [ ] **Step 4: Run the runner's tests**

Run: `bun test` from `apps/runner` (the worktree guard refuses `bun run --cwd`).
Expected: PASS.

- [ ] **Step 5: Commit** `runner: a terminal opens the shell the lesson names, when the node lists it`

### Task 3: The web app opens the lesson's shell

**Files:**
- Modify: `apps/web/src/sandbox/terms.ts`, `apps/web/src/sandbox/runner-client.ts`, `apps/web/src/sandbox/terminal-dock.tsx`
- Test: `apps/web/src/sandbox/__tests__/terms.test.ts`, `apps/web/src/sandbox/__tests__/runner-client.test.ts`

**Interfaces:**
- Consumes: `termId`, `nodeOfTerm` and `shellOfTerm` (Task 1).
- Produces: `RunnerClient.setShell(shell: string | undefined): void`. `RunnerClient.run(cmd, node)`
  types into `termId(node, this.shell)`.

- [ ] **Step 1: Write the failing tests**

```ts
// terms.test.ts
test("a shell's terminal starts with that shell", () => {
  // with node 1 ready, as the file's other start tests set it up
  terms.start("node1-bash", 80, 24)
  expect(sent.at(-1)).toEqual({ t: "term.start", term: "node1-bash", node: 1, cols: 80, rows: 24, shell: "bash" })
})
// runner-client.test.ts
test("Run types into the current lesson's shell, and back into the profile's after", () => {
  client.setShell("bash")
  client.run("ls")
  expect(inputs().at(-1)?.term).toBe("node1-bash")
  client.setShell(undefined)
  client.run("ls")
  expect(inputs().at(-1)?.term).toBe("node1")
})
```

- [ ] **Step 2: Run them and see them fail**

Run: `bun test apps/web/src/sandbox/__tests__/terms.test.ts apps/web/src/sandbox/__tests__/runner-client.test.ts`
Expected: FAIL. `shell` is missing from `term.start`, and `setShell` is not a function.

- [ ] **Step 3: Implement**

- `Terms.start` adds `shell` when `shellOfTerm(term)` returns one.
- In the dock, `const shell = req?.shell`. The dock uses `termId(node, shell)` for its tabs, `pick`
  and focus, and an effect calls `runner.setShell(shell)` when the shell changes.
- A Docker lesson sets `undefined`, so its zsh terminal (`node1`) is the one shown and run into.
  The Bash terminal stays open behind it.

- [ ] **Step 4: Run the web tests, then the gate**

Run: `bun test` from `apps/web`, then the gate.
Expected: PASS.

- [ ] **Step 5: Commit** `web: the dock opens the shell a lesson names, a terminal per shell`

### Task 4: Spike: the lab machine

No product code. The deliverable is §10's first item, answered in the design.

- [ ] **Step 1: The spike containers.** Check disk space.
  - Pick the runner's newest image labelled `dev.switchyard=image` whose `dev.switchyard.addons`
    includes `docker`, so dockerd runs beside the machine.
  - Start `sy-lab-spike-1` and `sy-lab-spike-2` from it, privileged, on a new network
    `sy-lab-spike`, with the image's own entrypoint.
  - Use no `dev.switchyard` label.
- [ ] **Step 2: Packages.** In node 1, run `apt -s install systemd systemd-container dbus`. It must
  show no `Remv` line. Then install them with the image's `packages install`.
- [ ] **Step 3: A prototype `lab`** (scratchpad `lab.sh`, copied in and run from the file). It:
  - mounts an overlay with `lowerdir=/` and the upper and work dirs on a tmpfs at `/run/lab`;
  - in the upper layer, removes `/usr/sbin/policy-rc.d`, sets every account's shell to
    `/usr/bin/bash`, and disables every unit enabled outside the stock Ubuntu set (Docker's
    included);
  - bind-mounts `~/lab`;
  - boots with `systemd-nspawn --boot --machine=lab1 --network-veth`, with the host end
    `ve-lab1` at `10.200.1.1/24` and the machine at `.2`;
  - waits for `systemctl is-system-running --wait` inside the machine;
  - opens a shell with `nsenter --all --target <leader> runuser -l learner`.
- [ ] **Step 4: Measure and confirm, recording each result:**
  - time from boot to `running` or `degraded`, with ten seconds as the bar, and which units fail;
  - `journalctl`, `networkctl`, `loginctl` and a transient timer (`systemd-run --on-active=1`);
  - a disabled service, such as `ssh`, starting with `systemctl start`;
  - cgroups working while dockerd runs beside the machine;
  - the prompt `learner@lab1:~$`;
  - from `lab2`, after a route through node 1's address, `ping -c1 10.200.1.2`, and the same from
    `lab1` to `lab2`;
  - a stop: `kill -TERM` to nspawn, then the `cgroup.kill` fallback, the unmount and an empty
    `/run/lab`, after which nothing from the list in Review Focus 3 remains;
  - a reset during boot leaving nothing either;
  - `apt install` of a package in node 1 while the machine runs, then stop and boot, with the next
    boot clean and the package present.
- [ ] **Step 5: Record and clean up.**
  - Replace §10's first item in the design with what was measured and decided, and correct §5's
    lab machine section wherever the spike contradicts it.
  - Remove the spike containers and network.
  - If the machine cannot boot or cannot be stopped cleanly, stop the plan here and bring the
    result to the user, because §5 rests on it.
- [ ] **Step 6: Commit** `docs: the lab machine spike's results`, with the spike's numbers in the message.

### Task 5: `linux-shell`, capture nodes, and the course's coverage tool

**Files:**
- Create: `sandboxes/linux/addons/linux-shell/addon.yaml`
- Create: `courses/linux-and-networking/tools/coverage.ts`
- Test: `courses/linux-and-networking/tools/__tests__/coverage.test.ts`
- Modify: `courses/linux-and-networking/course.yaml` (course `sandbox:` line), `coverage.md` (command table), `courses/linux-and-networking/package.json` (a `test` script)
- Scratchpad (not committed): `capnode.sh`, `inventory.sh`; `verify-exam.py` taught a `--node` option

**Interfaces:**
- Produces:
  - The add-on name `linux-shell`.
  - `bun tools/coverage.ts commands <inventory.txt>` rewrites the command table in `coverage.md`
    and exits 1 on a program with no row.
  - `bun tools/coverage.ts check <module>` lists every `coverage.md` row owned by a lesson of
    `<module>` whose item does not appear in that lesson's Markdown, and exits 1 if any are
    missing.
  - `capnode.sh <n> <addon>...` (re)creates `sy-linux-cap-1..n` with those add-ons installed.

- [ ] **Step 1: Failing tests for `coverage.ts`**

They work on a fixture `coverage.md` and a fixture lesson folder in a temp dir, never the real
course:
- `check` reports `109.2: /etc/hosts` when the owning lesson never mentions `/etc/hosts`, and
  reports nothing once it does.
- `commands` exits 1 and names `newprog` when the inventory has a program with no row.

- [ ] **Step 2: Run, fail, implement, pass**

Run: `bun test courses/linux-and-networking/tools/__tests__/coverage.test.ts`
Port the rules of the scratchpad's `cmdmap.py` (one owner or one exclusion reason per program,
refusing the unknown). `coverage.md`'s existing tables are the data. Nothing is re-derived from
LPI's pages.

- [ ] **Step 3: The add-on**

Packages: `tmux screen shellcheck bc gawk bzip2 cpio acl attr plocate`. Prove them with `apt -s`
first: no `Remv` line.
- **install:** `update-alternatives --set vi /usr/bin/vim.basic` and the same for `vim`, `view` and
  `ex`.
- **remove:** the packages, and `update-alternatives --auto` for the four.
- **ready:** `readlink -f /etc/alternatives/vim` must print `/usr/bin/vim.basic`.
- **reset:**
  - copies `/etc/skel/.bashrc`, `.profile` and `.bash_logout` over the learner's;
  - removes `~/.bash_history`, `~/.inputrc`, `~/.vimrc`, `~/.vim`, `~/.viminfo`, `~/.tmux.conf`,
    `~/.screenrc`, `~/.nanorc`, `~/.selected_editor`, `~/.ssh` and `~/.gnupg`, and gives back
    ownership;
  - runs `ip -all netns delete`.
- The description says what it holds and that it stays after the course, as the other add-ons'
  descriptions do.

- [ ] **Step 4: Capture nodes and the inventory**

`capnode.sh` starts each node from the runner's base image (the tag `imageTag()` in
`apps/runner/src/profiles.ts` gives the profile, which carries no add-on). It applies each add-on
the way `apps/runner/src/addons.ts` does (its files, then its `install`), then runs `start.d`.
- `inventory.sh` lists `package: programs` for `/usr/bin` and `/usr/sbin`. Run it in a bare node,
  then in a node with `linux-shell`.
- Run `coverage.ts commands` on both, and give every new program a row.
- Teach `verify-exam.py` a `--node` option (default `switchyard-linux-1`); this plan always passes
  `sy-linux-cap-1`.

- [ ] **Step 5: Smoke test in `sy-linux-cap-1`**
  - `vi --version | head -1` begins `VIM - Vi IMproved`.
  - `ip netns add t1` and an edited `~/.bashrc` are both gone after the reset.
  - The reset run twice ends in the same state.
- [ ] **Step 6: The course line**

`sandbox: { profile: linux, nodes: 1, shell: bash, addons: [linux-shell] }`, and the comment above
it says that each module adds the rest as they are built.

- [ ] **Step 7: Check, gate, commit**

Run: `bun ../../packages/kit/cli/switchyard.ts check .` from the course folder, then the gate.
Commit: `linux: the linux-shell add-on, Bash in the course's terminal, and the coverage tool`

### Task 6: `linux-lab`

**Files:**
- Create: `sandboxes/linux/addons/linux-lab/addon.yaml`, `sandboxes/linux/addons/linux-lab/files/usr/local/bin/lab`

**Interfaces:**
- Consumes: Task 4's measured procedure.
- Produces the add-on name `linux-lab` and the command `lab`:
  - `lab` boots if needed and opens a login shell as `learner`.
  - `lab boot` is idempotent and waits for the machine.
  - `lab run <command...>` runs `sh -c` as root in the machine; it prints the command's stdout and
    stderr and exits with its status.
  - `lab stop` shuts the machine down and discards it.
  - The machine is `lab$N`, where `N` comes from the node's hostname `node$N`, on `10.200.$N.0/24`.

- [ ] **Step 1: The add-on.**
  - Packages: `systemd systemd-container dbus cron anacron at rsyslog logrotate chrony
    openssh-server`, proved with `apt -s`.
  - Install `systemd-resolved` only if Task 4 found the machine needs it, and only after a
    throwaway node shows that the node's `/etc/resolv.conf` survives the install.
  - **reset:** `lab stop`.
  - **ready:** `command -v systemd-nspawn`.
  - **memory:** what Task 4 measured, if it is above the profile's 2048.
- [ ] **Step 2: `lab`**, from Task 4's prototype, adding:
  - On every boot, a route to `10.200.$M.0/24` through `node$M` for each other node that
    `getent hosts` resolves.
  - An `/etc/hosts` in the upper layer naming `lab1` to `lab3`.
  - A route added again on each `lab` call, so a node that started later gets it.
- [ ] **Step 3: Smoke tests in `sy-linux-cap-1` and `-2` (`capnode.sh 2 linux-shell linux-lab`)**
  - `lab run systemctl is-system-running --wait` prints `running` or `degraded` within ten
    seconds, and `degraded` lists only the units Task 4 accepted.
  - `lab run 'id -un'` prints `root`, and `lab` gives the prompt `learner@lab1:~$`.
  - On node 2, `lab run 'ping -c1 -W2 lab1 >/dev/null && echo ok'` prints `ok`, after node 1's
    machine booted first (Review Focus 5).
  - A reset fired one second into `lab boot` leaves `pgrep -c systemd-nspawn` at `0`, `findmnt
    /run/lab` empty, `ip -o link show type veth` empty and `ip netns` empty. The next `lab boot`
    succeeds (Review Focus 3).
  - With the machine running, `capnode.sh`'s add-on step installs `linux-shell` again. Then
    `lab stop; lab run 'command -v tmux'` prints `/usr/bin/tmux` (Review Focus 4).
- [ ] **Step 4: Gate and commit** `linux: the linux-lab add-on, systemd in a machine booted from the node's own files`

---

## The Module procedure

Each module task runs these steps with its own inputs. Per the user's rule, there is no runner
verify per module, but captures and smoke tests run as the module is written.

- **L1 Sources.**
  - Read the `coverage.md` rows for the module's lessons, and the LPI objective pages behind them
    (fetched into the scratchpad's `lpi-raw/`).
  - Read the man pages from a capture node with `man -P cat`, and the module's pages from §3's
    sources at the snapshot's versions.
- **L2 Add-ons.** Give the module its `sandbox:` line from its task: add-ons, nodes, memory.
  `capnode.sh` makes nodes with exactly those.
- **L3 Capture.**
  - One script per lesson in the scratchpad, copied into the node and run there.
  - Lab machine blocks go through `lab run`, or through the typed `lab` shell when the prompt
    matters. VM blocks go through the VM's console script (Task 16).
  - Fixtures come from `shared/` scripts, as the Git course's do.
- **L4 Lessons.**
  - One Markdown file per lesson, with frontmatter as the Git course's: `id`, `title`, `summary`,
    `minutes`, `objectives`, `sources` (LPI's objective page beside the manuals), `resources`.
  - Each lesson teaches every item `coverage.md` gives it, with quizzes or command questions, and
    tasks or exercises graded by checks.
  - A lesson that needs a kernel feature in the node (WireGuard, nftables, netem, IPVS, Geneve)
    says so in its opening. Its setup prints a clear line when the feature is missing.
- **L5 Diagrams.** Components in `diagrams/`, registered in `names.json` and used with
  ```` ```diagram <name> ````. Every topology, packet path and stack the module builds gets one.
- **L6 Exam.**
  - `codex-exam.sh <module> "<title>"` drafts `exam.yaml` from `exam-brief.md`: 40 questions and 3
    practical tasks. Draft two or three modules ahead.
  - `python3 -I verify-exam.py <module> --node sy-linux-cap-1` runs both passes.
- **L7 Smoke-test the tasks.**
  - For each task: run the setup twice, and the second run must change nothing. Every check must
    fail before the solution and pass after it.
  - Grep the module's solutions for `vim`, `less`, `man ` without `-P`, `top` without `-b`, and
    `export`. In a lab or VM task, the first command must be `lab`/`lab run` or the VM's.
- **L8 Coverage.** `bun tools/coverage.ts check <module>` must report nothing.
- **L9 Check, gate, commit.** Run the course's check, then the gate. Commit
  `linux: <Module title>, a new module: <what it teaches, its labs, the exam>`.

At the end of each phase, remove the capture nodes and anything they left: containers, the
network, and any VM images in the scratchpad.

## Phase B: The shell and Shell scripting

Every module has `linux-shell` from the course line. Unless a task says otherwise, it runs in the
node.

### Task 7: Module 1, `getting-started`
No add-on beyond the course's. Diagrams: the terminal, the shell and the kernel, and a command line
split into words. This module settles the lesson conventions: reread its first lesson against a Git
course lesson before going on.

### Task 8: Module 2, `the-command-line`
Diagrams: the shell's expansion order, and how a command name is looked up. `startup-files` edits
dotfiles that the `linux-shell` reset puts back. Its tasks check the file, never a fresh shell's
behaviour.

### Task 9: Module 3, `files-and-directories`
Diagrams: the directory tree against FHS, and an inode with its links. `copying-files` uses
`ssh localhost` with a command and opens no login shell (§5, Bash in the terminal).

### Task 10: Module 4, `users-and-permissions`
Add-ons: `linux-lab`. Accounts, groups, `sudo` and `su` run in the lab machine; permission bits and
`umask` run on files in `~/lab` in the node. Diagrams: the permission bits, and how a login reads
`/etc/passwd`, `/etc/shadow` and `/etc/group`. This is the course's first lab machine lesson, so it
introduces `lab`. First run `chattr +i` and `setfacl` on a file in `~/lab` (§10, what overlayfs
allows). If either is refused, those lessons work in a directory under `/home/learner/.local/share`,
an ext4 volume, and §10 records which.

### Task 11: Module 5, `text-processing`
Diagrams: file descriptors and a pipeline.

### Task 12: Module 6, `patterns-and-structured-text`
Diagram: a regular expression matching step by step.

### Task 13: Module 7, `editors-and-terminals`
Vim through `linux-shell`. Tasks grade the files that editing sessions leave, never keystrokes.
Diagrams: Vim's modes, and tmux's sessions, windows and panes.

### Task 14: Modules 8 and 9, `scripting-basics` and `scripting-in-depth`
Two commits, one per module. ShellCheck runs on every script the lessons write. Diagrams: an
`if`/`case` flow, and a function's scope and exit status.

### Task 15: Module 10, `automation`
Add-ons: `linux-lab`. cron, anacron, `at` and `logger` run in the lab machine, and `a-real-script`
runs in the node. Diagram: cron's fields and the environment a job gets.

## Phase C: The system

### Task 16: Spike: the VM, and `linux-vm`
- [ ] §10's second item. Measure an x86_64 Ubuntu 26.04 cloud image under TCG with the node at
  4096 MiB, on this Mac. The bar is a boot to a login prompt in 90 seconds or less. If it misses,
  build a kernel-and-busybox image for the boot and kernel lessons.
- [ ] Confirm that SeaBIOS and OVMF both boot, that `-kernel` boots a cross-built kernel, and that
  `mac80211_hwsim` loads. Choose and pin the RH-family image.
- [ ] The add-on:
  - QEMU, OVMF, and images pinned by SHA-256 in the build cache;
  - a `vm` command: `vm boot`, `vm run <cmd>` over a serial console or SSH with the learner's key,
    `vm console` and `vm stop`;
  - reset: stop QEMU and discard the qcow2 overlay;
  - smoke tests: boot, run a command, reset, and boot again clean.
- [ ] Record the results in §10. Commit `linux: the linux-vm add-on and the VM spike's results`.

### Task 17: `linux-system`
Packages from §5's table, proved with `apt -s`. The build tools are `gcc make libc6-dev` and the
others the lessons use, never `build-essential`. Before choosing for `cryptography` and
`isolation-from-scratch`, check whether Task 5's bare-base inventory has `gpg`, `openssl` and
`capsh`. Anything missing joins this add-on. Run the inventory and `coverage.ts commands`, then
smoke-test. Commit `linux: the linux-system add-on`.

### Task 18: Module 11, `processes`
Add-ons: `linux-system`, `linux-lab`. `resource-limits` runs in the lab machine. Diagrams: the
process tree and its states, and signals.

### Task 19: Module 12, `inside-a-process`
Add-ons: `linux-system`, `linux-vm`. Core dumps run in the VM. Diagrams: a process's memory map,
and the dynamic linker's search.

### Task 20: Module 13, `software-and-packages`
Add-ons: `linux-lab`, `linux-system`, `docker`. The lessons run in the lab machine. RPM
distributions are Docker containers in the node, pulled once into the capture node and never in a
check. Diagram: apt, dpkg and the repository index.

### Task 21: Module 14, `systemd`
Add-ons: `linux-lab`. Diagrams: a unit's dependency graph, and the cgroup tree under
`systemd-cgls`.

### Task 22: Module 15, `logs`
Add-ons: `linux-lab`. Diagram: journald, rsyslog and the files they write.

### Task 23: Module 16, `boot-and-recovery`
Add-ons: `linux-vm`, with `memory: 4096`. Diagram: firmware, then GRUB, the kernel, the initramfs
and systemd.

### Task 24: Module 17, `kernel-and-hardware`
Add-ons: `linux-vm`, `linux-system`, with `memory: 4096`. Kernels are cross-built in the node and
booted in the VM. Diagrams: the kernel's subsystems, and udev's event path.

### Task 25: Module 18, `performance-and-capacity`
Add-ons: `linux-system`, `linux-lab`, `linux-vm`, with `memory: 4096`. `sar` history comes from
the lab machine; swap, perf and BPF run in the VM. Diagram: the USE method across CPU, memory,
disk and network.

### Task 26: Module 19, `time-locales-and-desktops`
Add-ons: `linux-lab`, `linux-system`, `linux-vm`. The clock runs in the VM, X11 runs as Xvfb, and
the desktop items come from captured settings and screenshots, as §4 says. Diagram: system time,
the RTC and NTP.

## Phase D: Storage and Security

### Task 27: Module 20, `disks-and-filesystems`
Add-ons: `linux-vm`, with `memory: 4096`. Diagram: the storage stack from block device to mount.

### Task 28: Module 21, `advanced-storage`
Add-ons: `linux-vm`, with `memory: 4096`. Diagrams: LVM's PVs, VGs and LVs, RAID levels, and
LUKS's layers.

### Task 29: Module 22, `backup-and-recovery`
Add-ons: `linux-system`, `linux-vm`. Diagram: full, differential and incremental backups over a
week.

### Task 30: Module 23, `system-security`
Add-ons: `linux-lab`, `linux-system`, `linux-vm`. PAM and logins run in the lab machine; auditd,
AppArmor and SELinux run in the VM (the RH-family image for SELinux). Diagram: a PAM stack.

### Task 31: Module 24, `cryptography`
Add-ons: whatever Task 17 settled. Diagrams: symmetric against public-key encryption, and a
signature check.

### Task 32: Module 25, `isolation-from-scratch`
Add-ons: whatever Task 17 settled. The Docker course is linked and never re-taught. Diagram: the
namespaces, cgroups and capabilities a container is built from.

## Phase E: Networking

### Task 33: `linux-net`, and what the node's kernel has
- [ ] Read the node's kernel config for §10's list. A lesson whose feature is absent moves to the
  VM, and §7's table says so.
- [ ] The add-on, from §5's table. Packages go into the node, where the lab machine also finds
  them. NetworkManager's and netplan's installs are proved first in a throwaway node, to show that
  the node's `/etc/resolv.conf` and `/etc/hosts` survive.
- [ ] Run the inventory and `coverage.ts commands`, then smoke-test.
- [ ] Commit `linux: the linux-net add-on`.

### Task 34: Module 26, `how-networks-work`
Add-ons: `linux-net`. Diagrams: the layers and their packets, and an Ethernet frame.

### Task 35: Module 27, `addressing`
Add-ons: `linux-net`. Diagram: a subnet's address, mask and range.

### Task 36: Module 28, `interfaces-and-configuration`
Add-ons: `linux-net`, `linux-lab`. networkd, NetworkManager, netplan and ifupdown run in the lab
machine. Diagram: where each configuration system writes.

### Task 37: Module 29, `routing`
Add-ons: `linux-net`. FRR's daemons run inside the namespaces. Diagrams: a lookup through the
routing table, and the OSPF areas the lab builds.

### Task 38: Module 30, `virtual-networks`
Add-ons: `linux-net`, `linux-vm`. Wireless runs in the VM. Diagrams: bridge, VLAN, bond, VXLAN.

### Task 39: Module 31, `tcp-and-traffic`
Add-ons: `linux-net`. Diagrams: the TCP state machine, and a `tc` qdisc tree.

### Task 40: Module 32, `network-troubleshooting`
Add-ons: `linux-net`. Diagram: the troubleshooting method from link to application.

## Phase F: Network services

### Task 41: `linux-services`, and which packages Ubuntu 26.04 still has
- [ ] Prove §10's package list with `apt -s` against the snapshot. Each missing package is taught
  from its configuration and from captured output, and its lesson says so. Write the result into
  §10.
- [ ] Find which build step put `pebble` into the image (§10).
- [ ] The add-on, from §5's table, with debconf preseeded for Postfix and slapd.
- [ ] If its size is over 1.5 GB, split it by module, and update §5's table and the modules'
  lines.
- [ ] Smoke test: every service in the lab machine starts with `systemctl start` and stops cleanly.
- [ ] Commit `linux: the linux-services add-on`.

### Task 42: Module 33, `dns`
`sandbox: { nodes: 2 }`, with `linux-net`, `linux-lab` and `linux-services`. The secondary runs on
`lab2`. Diagrams: a recursive lookup from a local root down, and a zone transfer.

### Task 43: Module 34, `dhcp-and-autoconfiguration`
`linux-net`, `linux-lab`, `linux-services`. The clients are namespaces inside the lab machine.
Diagram: DORA, then SLAAC.

### Task 44: Module 35, `web-servers-and-proxies`
`linux-net`, `linux-lab`, `linux-services`. Diagram: client, proxy, load balancer, backends.

### Task 45: Module 36, `tls-and-certificates`
`linux-net`, `linux-lab`, `linux-services`, with ACME from the local server. Diagrams: a TLS 1.3
handshake, and a certificate chain.

### Task 46: Module 37, `file-sharing`
`sandbox: { nodes: 2 }`, with `linux-net`, `linux-lab` and `linux-services`. If Task 33 found no
`NFSD`, the NFS server lessons move to the VM. Diagram: NFS and SMB between two machines.

### Task 47: Module 38, `email`
`sandbox: { nodes: 2 }`, with `linux-net`, `linux-lab` and `linux-services`. Diagram: MUA, MSA,
MTA, MDA and IMAP.

### Task 48: Module 39, `directory-services`
`sandbox: { nodes: 2 }`, with `linux-net`, `linux-lab` and `linux-services`. Diagram: the LDAP tree
and an SSSD login.

## Phase G: Securing networks and the capstone

### Task 49: Module 40, `ssh`
`sandbox: { nodes: 2 }`, with `linux-net` and `linux-lab`. Diagrams: a key exchange, and port
forwarding.

### Task 50: Module 41, `firewalls`
`linux-net`, `linux-lab`, `linux-services`. ufw and firewalld run in the lab machine; nftables
topologies run in its namespaces. Diagram: netfilter's hooks.

### Task 51: Module 42, `nat-and-routers`
`linux-net`. Diagram: SNAT and DNAT through conntrack.

### Task 52: Module 43, `tunnels-and-vpns`
`sandbox: { nodes: 2 }`, with `linux-net`, `linux-lab` and `linux-services`. Diagram:
site-to-site WireGuard over the two nodes.

### Task 53: Module 44, `capstone`
`sandbox: { nodes: 3 }`, with `linux-net`, `linux-lab`, `linux-services` and `linux-system`.
Diagram: the network the learner designs.

## Verify and release

### Task 54: Verify the course
- [ ] Ask the user when the runner can be taken; it is the SQL session's. Then start the runner
  from this branch.
- [ ] Run `bun run verify linux-and-networking`, then `--negative`, one run at a time. Read only
  the FAIL and WEAK lines.
- [ ] Fix every failure, with one commit per module (`linux: <module>: …`). Verify runs every
  lesson in one sandbox with a reset between lessons, so it is also §5's reset test. A check that
  fails only after an earlier lesson ran points at that add-on's reset, and the fix goes there.
- [ ] Give the runner back to how it was.

### Task 55: Release
- [ ] Ask the user first; merging and publishing are theirs to time. Merge `feat/lesson-addons`
  and this branch into `feat/platform-v2` once the SQL session allows it.
- [ ] `course.yaml`: `status: published`. Run the gate and commit `linux: published`.
- [ ] Release the runner, which carries the new add-ons and the shell key, and deploy the site, as
  the Rust plan's Task 49 does.

### Task 56: Wrap up
- [ ] Update the roadmap memory.
- [ ] Remove the scratch folders, the capture nodes, the spike containers and the VM images this
  plan made. Confirm none remain with `docker ps -a`, `docker network ls` and `docker images`.
