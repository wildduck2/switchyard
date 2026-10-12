# Sandbox Add-ons Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One Linux sandbox machine whose Docker and Rust are add-ons the learner switches on and off on the sandbox page. They install live into the running nodes, and the runner keeps them in snapshots. A course asks before it turns on the add-ons it needs.

**Architecture:**
- An add-on is a folder beside its profile, `sandboxes/linux/addons/<name>/`, with an install script and a remove script.
- The runner installs and removes add-ons in running nodes through `docker exec`. It keeps the learner's wanted set in `~/.config/switchyard/settings.json`.
- A new sandbox starts from a snapshot image of the wanted set, one image level per add-on.
- The kit parses add-ons and a content level's `addons`.
- The site shows the switches, asks before a course turns an add-on on, and names a course's sandbox with its add-ons.
- `extends`, the per-course Rust profile and Docker in the base go.

**Tech Stack:**
- Bun 1.3 and TypeScript for the runner and the kit.
- React 19, Vite and Tailwind 4 for the site, with duck-ui components.
- The Docker Engine API, through the runner's own client.
- POSIX sh scripts in Ubuntu 26.04 nodes.
- Playwright for screenshots.

**Spec:** `docs/superpowers/specs/2026-10-12-sandbox-addons-design.md`. It changes `docs/superpowers/specs/2026-10-11-linux-sandbox-design.md`, whose Plan 1 Tasks 1 to 8 are done and whose Tasks 9 to 11 this plan replaces.

## Global Constraints

**Process**
- Tests live in a `__tests__/` folder beside the code they test.
- Before each commit, the gate runs (lint, typecheck, test, check, build): `zsh <scratch>/gate.sh <scratch>/gate-<task>.log`. It must print `gate exit: 0`.
- Commit messages are written to a file and committed with `git commit -F`. Subjects read `<area>: <sentence>`, as the history does.
- Host Docker is touched only through the runner, which builds the profile images, and by `docker exec`/`docker cp` into our own nodes. Nothing is pulled or run on the host by hand.

**Add-ons**
- Add-on names are lowercase letters, digits and dashes (`^[a-z][a-z0-9-]*$`). A name matches its folder and is unique across every profile.
- Add-on scripts run as `sh -ec`, as root, with:
  - `SANDBOX_CACHE=/var/cache/switchyard/<name>`;
  - `SANDBOX_ADDON_HASH=<the add-on's hash>`;
  - `PATH=/usr/local/lib/sandbox:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`;
  - `DEBIAN_FRONTEND=noninteractive`;
  - `HOME=/root`.

**Volumes and images**
- The named volumes are `switchyard-build-cache`, `switchyard-mirror` and `switchyard-addons`. `switchyard-addons` is mounted at `/var/cache/switchyard` in nodes and level builds. No other named volume is ours.
- Image labels: `dev.switchyard=image`, `dev.switchyard.profile=<profile>`, and `dev.switchyard.addons=<names, sorted, comma-separated>`, which is empty on a base image.
- Image tags: `switchyard-sandbox-<profile>:<12 hex>`.

**Settings**
- The file is `~/.config/switchyard/settings.json`, or `$XDG_CONFIG_HOME/switchyard/settings.json` when that is set.
- Its shape: `{ "addons": { "<profile>": ["<name>", …] } }`.
- It is written through a temporary file and a rename, with mode 0600, and other keys are kept.

**Protocol 4**
- `SandboxReq.addons?`, `ProfileInfo.addons`, `SandboxInfo.addons?` and `AddonStatus`.
- The error codes `unknown-addon` and `addon-failed`.
- The client message `{ t: "addons", id, profile, addons }`.
- The server message `{ t: "wanted", wanted }`, and `wanted` in `welcome`.

**Pinned versions**
- Docker: Engine 29.8.1, containerd.io 2.3.5, buildx 0.37.1, Compose 5.5.1, and Docker's VS Code extension 0.18.0.
- Rust: rustup 1.29.1 and Rust 1.99.0; nightly-2026-10-11 with Miri; wasmtime 49.0.2; cargo-semver-checks 0.51.0; cargo-expand 1.0.127; cbindgen 0.29.4; mini-redis 0.4.1.

**Copy, exactly**
- Add-on status lines: "Installs when the sandbox starts", "Installing on node N…", "On · <version>", "Removing…".
- The question: "Turn on <Title>?", or for several, "Turn on Docker and Rust?".
- The switch: "Turn on what a course needs without asking".
- The start stage: "Add <Title> to the <Profile> image".
- The Docker error: "Docker is not installed. Turn on the Docker add-on on the sandbox page."
- The catalog's sandbox name: "Linux with Rust".

**Clean**
- Nothing is left over: no dead code, and no orphan images, containers, volumes or cache folders.
- Host Docker data that is not ours is listed for the owner and never touched.

**Content and commits**
- No usernames, home paths or tokens. `<scratch>` stands for the session's scratch folder.
- The editor token and the pairing code never reach a log, a capture or a commit.

## Review Focus

1. **A switch flipped while an install runs.** The learner turns Rust on, then off before it finishes. Expected: the install ends, the add-on comes off again, and the status settles on nothing wanted, with no error. Test: Task 5, "an add-on turned off mid-install ends up removed".
2. **A failure on node 2 of 3.** Expected:
   - node 1's copy is removed and node 3 never gets it;
   - the add-on is no longer wanted and shows its error;
   - the sandbox stays ready.

   Test: Task 5, "a failure on node 2 takes the add-on off every node and leaves the sandbox ready".
3. **Two pages changing the set at once.** Expected: the last set asked for wins, and both pages hear it through `wanted`. Test: Task 5, "the last set asked for wins, and every page hears it".
4. **A settings file a person edited, or a crash cut short.** It may be bad JSON, a list that is not one, or names the repo no longer has. Expected: it reads as nothing wanted, or with those names dropped. It never crashes the runner, and the next save writes a good file. Test: Task 4, "a broken file reads as nothing wanted, and the next save mends it".
5. **A level build failing for a reason outside its script**, such as the engine refusing the commit or a full disk. Expected:
   - the start fails as a failed script does;
   - the add-on is no longer wanted and keeps the error;
   - "Try again" starts the machine without it.

   Test: Task 6, "a level whose commit the engine refuses fails the start and drops the add-on".

## File map

**Kit**
- Create `packages/kit/src/addon.ts`: `parseAddon`, `Addon` and `ADDON_NAME` (Task 1).
- Modify `packages/kit/cli/fs.ts`: `readProfiles` reads each profile's add-ons (Task 2). `extends` goes (Task 6).
- Modify `packages/kit/src/profile.ts`: `extends`, `profileExtends` and `parent` go (Task 6).
- Modify `packages/kit/src/compiler/sandbox.ts`, `packages/kit/src/types.ts` and `packages/kit/src/protocol.ts`: `addons` in content (Task 3), and protocol 4 (Task 5).

**Runner**
- Create `apps/runner/src/addons.ts`: the loaded add-on, its hash, the overlap check, and the scripts' environment (Task 4). The cache sweep joins it (Task 6).
- Create `apps/runner/src/settings.ts`: the wanted sets on disk (Task 4).
- Create `apps/runner/src/snapshots.ts`: snapshot levels and their tags (Task 6).
- Create `apps/runner/src/verify-addons.ts`: verify's exact sets and the learner's back (Task 13).
- Modify `apps/runner/src/profiles.ts`: add-ons on each profile (Task 4); `parent` goes (Task 6).
- Modify `apps/runner/src/sandbox.ts`: live install and removal, status, memory and resets (Task 5); snapshots and the sweep (Task 6).
- Modify `apps/runner/src/server.ts`, `apps/runner/src/messages.ts` and `apps/runner/src/index.ts`: the `addons` message, `wanted`, and the settings store (Task 5).
- Modify `apps/runner/src/verify.ts`: the settings folder (Task 5), and each lesson's exact add-ons (Task 13).

**Sandboxes**
- Modify `sandboxes/linux/profile.yaml` and its files (Task 7):
  - no Docker in the base;
  - the helpers `packages` and `stash`, and `vsix remove`;
  - the editor's settings as `vscode/linux.json`, merged by `sandbox-editor restart`.
- Modify the editor's gate and `vscode/linux.json`: the site's font and sizes (Task 8).
- Create `sandboxes/linux/addons/docker/` and `sandboxes/linux/manifest.sh`, the clean test (Task 9).
- Create `sandboxes/linux/addons/rust/`, and delete `sandboxes/rust/` (Task 10).

**Content**
- The Rust course's `course.yaml`: its sandbox is Linux with Rust (Task 10).
- Its getting-started lessons and exam: the outputs captured again, `the-editor` rewritten for VS Code, and VS Code wherever the course said Neovim (Task 14).

**Web**
- Modify `apps/web/src/sandbox/runner-client.ts`, `requirement.ts`, `sandbox-gate.tsx` and `setup.ts`, and create `apps/web/src/sandbox/addon-pref.ts` (Task 11).
- Modify `apps/web/vite/courses.ts`, `apps/web/src/vite-env.d.ts` and `apps/web/src/pages/catalog.tsx`: add-ons in `virtual:courses`, and the catalog's sandbox name (Task 11).
- Create `apps/web/src/ui/switch/` and `apps/web/src/sandbox/addons-panel.tsx` (Task 12).
- Modify `apps/web/src/pages/sandbox.tsx`, `sandbox-status.tsx` and `setup-progress.tsx`: the add-ons panel and the Start button; the profile cards go (Task 12).

**Docs**
- Modify `docs/sandboxes.md` and `docs/authoring.md`, and add a note to the Rust spec's header (Task 15).

**Checked, not changed**
- The images, containers, volumes and caches on the machine, from a fresh runner (Task 16).

---

### Task 1: The kit reads `addon.yaml`

**Files:**
- Create: `packages/kit/src/addon.ts`
- Test: `packages/kit/src/__tests__/addon.test.ts`

**Interfaces:**
- Produces:
  - `interface Addon { name; title; description; install; remove; files?; ready: { run; timeout }; reset?; memory? }`;
  - `const ADDON_NAME: RegExp`;
  - `function parseAddon(src: string, file: string): Addon`, which throws `ContentError`.

- [ ] **Step 1: Write the failing test**

```ts
import { describe, expect, it } from "bun:test"

import { parseAddon } from "../addon"

const DOCKER = `
name: docker
title: Docker
description: Docker Engine, Buildx and Compose in every node.
install: packages install docker-ce
remove: packages remove docker-ce
files: files/
ready: { run: "docker version --format '{{.Server.Version}}'", timeout: 90 }
reset: docker system prune -af
memory: 3072
`

describe("parseAddon", () => {
  it("reads every key", () => {
    expect(parseAddon(DOCKER, "a.yaml")).toEqual({
      name: "docker",
      title: "Docker",
      description: "Docker Engine, Buildx and Compose in every node.",
      install: "packages install docker-ce",
      remove: "packages remove docker-ce",
      files: "files/",
      ready: { run: "docker version --format '{{.Server.Version}}'", timeout: 90 },
      reset: "docker system prune -af",
      memory: 3072,
    })
  })
  it("leaves out what the file leaves out, and waits 60 seconds by default", () => {
    const a = parseAddon("name: rust\ntitle: Rust\ndescription: d\ninstall: x\nremove: y\nready: { run: rustc --version }\n", "a.yaml")
    expect(a).toEqual({ name: "rust", title: "Rust", description: "d", install: "x", remove: "y", ready: { run: "rustc --version", timeout: 60 } })
  })
  it("needs both scripts and a ready check", () => {
    expect(() => parseAddon(DOCKER.replace(/^remove:.*$/m, ""), "a.yaml")).toThrow('missing "remove"')
    expect(() => parseAddon(DOCKER.replace(/^install:.*$/m, ""), "a.yaml")).toThrow('missing "install"')
    expect(() => parseAddon(DOCKER.replace(/^ready:.*$/m, ""), "a.yaml")).toThrow('"ready" must be { run, timeout }')
  })
  it("refuses a key it does not know, at the top and in ready", () => {
    expect(() => parseAddon(`${DOCKER}requires: [linux]\n`, "a.yaml")).toThrow('unknown key "requires"')
    expect(() => parseAddon(DOCKER.replace("timeout: 90", "timeout: 90, every: 5"), "a.yaml")).toThrow('ready: unknown key "every"')
  })
  it("refuses a bad name, timeout or memory", () => {
    expect(() => parseAddon(DOCKER.replace("name: docker", "name: Docker"), "a.yaml")).toThrow("lowercase letters, digits and dashes")
    expect(() => parseAddon(DOCKER.replace("timeout: 90", "timeout: 0"), "a.yaml")).toThrow('"ready.timeout"')
    expect(() => parseAddon(DOCKER.replace("memory: 3072", "memory: 64"), "a.yaml")).toThrow('"memory"')
  })
})
```

- [ ] **Step 2: Run it to see it fail**

Run: `bun test packages/kit/src/__tests__/addon.test.ts`
Expected: FAIL, because `Cannot find module '../addon'`.

- [ ] **Step 3: Write `packages/kit/src/addon.ts`**

```ts
/**
 * Add-ons: `sandboxes/<profile>/addons/<name>/addon.yaml` says how to install something into the
 * running nodes of that profile and how to take it off them again. The runner only installs
 * add-ons it finds in the repo, so a page names an add-on, never a script.
 */
import { ContentError } from "./compiler/errors"
import { type Obj, str, yamlAt } from "./compiler/yaml"

export interface Addon {
  name: string
  title: string
  description: string
  /** sh script that installs it, as root */
  install: string
  /** sh script that undoes every change `install` made; the runner deletes the add-on's files first */
  remove: string
  /** folder next to addon.yaml whose tree is copied to / before `install` */
  files?: string
  /** exits 0 once the add-on works, printing its version */
  ready: { run: string; timeout: number }
  /** run on every node by a soft reset, before the profile's own */
  reset?: string
  /** MiB per node it needs, when that is more than the profile's */
  memory?: number
}

export const ADDON_NAME = /^[a-z][a-z0-9-]*$/
const KEYS = new Set(["name", "title", "description", "install", "remove", "files", "ready", "reset", "memory"])
const READY_KEYS = new Set(["run", "timeout"])

const whole = (v: unknown, min: number, max: number): v is number => typeof v === "number" && Number.isInteger(v) && v >= min && v <= max

export function parseAddon(src: string, file: string): Addon {
  const o = yamlAt(src, file, 1)
  for (const k of Object.keys(o)) if (!KEYS.has(k)) throw new ContentError(file, null, `unknown key "${k}"`)
  const name = str(o, "name", file, null)
  if (!ADDON_NAME.test(name)) throw new ContentError(file, null, `name "${name}" must be lowercase letters, digits and dashes`)
  const r = o.ready
  if (!r || typeof r !== "object" || Array.isArray(r)) throw new ContentError(file, null, `"ready" must be { run, timeout }`)
  for (const k of Object.keys(r)) if (!READY_KEYS.has(k)) throw new ContentError(file, null, `ready: unknown key "${k}"`)
  const timeout = (r as Obj).timeout ?? 60
  if (!whole(timeout, 1, 600)) throw new ContentError(file, null, `"ready.timeout" must be a whole number of seconds from 1 to 600`)
  if (o.memory !== undefined && !whole(o.memory, 128, 65_536)) throw new ContentError(file, null, `"memory" must be a whole number of MiB from 128 to 65536`)
  const files = str(o, "files", file, null, false)
  const reset = str(o, "reset", file, null, false)
  return {
    name,
    title: str(o, "title", file, null),
    description: str(o, "description", file, null),
    install: str(o, "install", file, null),
    remove: str(o, "remove", file, null),
    ...(files ? { files } : {}),
    ready: { run: str(r as Obj, "run", file, null), timeout },
    ...(reset ? { reset } : {}),
    ...(o.memory !== undefined ? { memory: o.memory as number } : {}),
  }
}
```

- [ ] **Step 4: Run it to see it pass**

Run: `bun test packages/kit/src/__tests__/addon.test.ts`
Expected: PASS, 5 tests.

- [ ] **Step 5: Export it, gate, commit**

Add `"./addon": "./src/addon.ts"` to the `exports` in `packages/kit/package.json`, beside `"./profile"`. Then run:

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t1.log
git add packages/kit/src/addon.ts packages/kit/src/__tests__/addon.test.ts packages/kit/package.json
git commit -F <scratch>/msg-t1.txt   # kit: an add-on is an addon.yaml beside its profile, with its install, its remove and its ready check
```

### Task 2: Each profile carries its add-ons

**Files:**
- Modify: `packages/kit/cli/fs.ts`
- Test: `packages/kit/cli/__tests__/fs.test.ts`

**Interfaces:**
- Consumes: `parseAddon`, `Addon` (Task 1).
- Produces:
  - `type AddonEntry = Addon & { dir: string }`;
  - `type ProfileEntry = Profile & { dir: string; addons: AddonEntry[] }`;
  - `readProfiles(root): Map<string, ProfileEntry>`, with each profile's add-ons sorted by name.

- [ ] **Step 1: Write the failing tests**, appended to `packages/kit/cli/__tests__/fs.test.ts`. It already imports `afterEach`, `fs`, `os`, `path` and `readProfiles`:

```ts
describe("add-ons", () => {
  const PROFILE = (name: string) =>
    `name: ${name}\ntitle: ${name}\ndescription: d\nbase: ubuntu:26.04\nprepare: "true"\nentrypoint: [sleep, infinity]\nshell: [bash]\nready: { run: "true" }\nreset: "true"\n`
  const ADDON = (name: string) => `name: ${name}\ntitle: ${name}\ndescription: d\ninstall: "true"\nremove: "true"\nready: { run: "true" }\n`
  let root = ""
  afterEach(() => {
    if (root) fs.rmSync(root, { recursive: true, force: true })
    root = ""
  })
  /** a repo with these profiles and, for each, these add-on folders and their addon.yaml */
  function repo(profiles: Record<string, Record<string, string>>) {
    root = fs.mkdtempSync(path.join(os.tmpdir(), "sy-addons-"))
    for (const [p, addons] of Object.entries(profiles)) {
      fs.mkdirSync(path.join(root, "sandboxes", p), { recursive: true })
      fs.writeFileSync(path.join(root, "sandboxes", p, "profile.yaml"), PROFILE(p))
      for (const [folder, yaml] of Object.entries(addons)) {
        fs.mkdirSync(path.join(root, "sandboxes", p, "addons", folder), { recursive: true })
        fs.writeFileSync(path.join(root, "sandboxes", p, "addons", folder, "addon.yaml"), yaml)
      }
    }
    return root
  }

  it("reads a profile's add-ons, sorted, each with its folder", () => {
    const r = repo({ linux: { rust: ADDON("rust"), docker: ADDON("docker") } })
    const addons = readProfiles(r).get("linux")?.addons ?? []
    expect(addons.map((a) => a.name)).toEqual(["docker", "rust"])
    expect(addons[0].dir).toBe(path.join(r, "sandboxes", "linux", "addons", "docker"))
  })
  it("gives a profile without an addons folder none", () => {
    expect(readProfiles(repo({ linux: {} })).get("linux")?.addons).toEqual([])
  })
  it("refuses an add-on whose name is not its folder's", () => {
    expect(() => readProfiles(repo({ linux: { docker: ADDON("dock") } }))).toThrow('name "dock" must match its folder "docker"')
  })
  it("refuses a name two profiles share", () => {
    expect(() => readProfiles(repo({ a: { docker: ADDON("docker") }, b: { docker: ADDON("docker") } }))).toThrow(
      'the add-on name "docker" is taken by the a profile\'s',
    )
  })
})
```

- [ ] **Step 2: Run them to see them fail**

Run: `bun test packages/kit/cli/__tests__/fs.test.ts`
Expected: FAIL. `addons` is undefined, so the first test gets `[]` against `["docker", "rust"]`, and the refusals do not throw.

- [ ] **Step 3: Read the add-ons in `packages/kit/cli/fs.ts`**

Change the imports, and add the types and `readAddons` above `readProfiles`:

```ts
import { type Addon, parseAddon } from "../src/addon"
import { type Profile, parseProfile, profileExtends } from "../src/profile"

export type AddonEntry = Addon & { dir: string }
export type ProfileEntry = Profile & { dir: string; addons: AddonEntry[] }

/** a profile's add-ons, `addons/<name>/addon.yaml` in its folder, sorted by name */
function readAddons(root: string, dir: string): AddonEntry[] {
  const base = path.join(dir, "addons")
  if (!fs.existsSync(base)) return []
  const out: AddonEntry[] = []
  for (const d of fs.readdirSync(base, { withFileTypes: true })) {
    const file = path.join(base, d.name, "addon.yaml")
    if (!d.isDirectory() || !fs.existsSync(file)) continue
    const rel = path.relative(root, file)
    const a = parseAddon(fs.readFileSync(file, "utf8"), rel)
    if (a.name !== d.name) throw new Error(`${rel}: name "${a.name}" must match its folder "${d.name}"`)
    out.push({ ...a, dir: path.join(base, d.name) })
  }
  return out.sort((a, b) => (a.name < b.name ? -1 : 1))
}
```

In `readProfiles`:
- its return type and `done` become `Map<string, ProfileEntry>`;
- `load` returns `ProfileEntry`;
- `const out = { ...p, dir: f.dir }` becomes `const out: ProfileEntry = { ...p, dir: f.dir, addons: readAddons(root, f.dir) }`.

Before the final `return`, add the check that names are unique:

```ts
  // a page names an add-on without its profile in places, such as a lesson's link, so a name means one add-on
  const owner = new Map<string, string>()
  for (const p of [...done.values()].sort((a, b) => (a.name < b.name ? -1 : 1)))
    for (const a of p.addons) {
      const other = owner.get(a.name)
      if (other) throw new Error(`${path.relative(root, path.join(a.dir, "addon.yaml"))}: the add-on name "${a.name}" is taken by the ${other} profile's`)
      owner.set(a.name, p.name)
    }
```

- [ ] **Step 4: Run them to see them pass**

Run: `bun test packages/kit/cli/__tests__/fs.test.ts`
Expected: PASS, the 4 new tests with the file's earlier ones.

- [ ] **Step 5: Gate, commit**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t2.log
git add packages/kit/cli/fs.ts packages/kit/cli/__tests__/fs.test.ts
git commit -F <scratch>/msg-t2.txt   # kit: a profile's add-ons are read with it, each named after its folder and no name taken twice
```

### Task 3: Content names the add-ons it needs

**Files:**
- Modify: `packages/kit/src/compiler/sandbox.ts`, `packages/kit/src/types.ts`, `packages/kit/src/protocol.ts:12-17`
- Modify: `apps/web/vite/courses.ts:40` and `packages/kit/cli/switchyard.ts:15`, where the limits are built (they get `addons` for free from `ProfileEntry`)
- Test: `packages/kit/src/compiler/__tests__/sandbox.test.ts`

**Interfaces:**
- Consumes: `ADDON_NAME` (Task 1), `ProfileEntry.addons` (Task 2).
- Produces:
  - `ProfileLimits = ReadonlyMap<string, { nodes: { max: number }; addons?: readonly { name: string }[] }>`;
  - `SandboxSpec` with `addons?: string[]`;
  - `SandboxReq` with `addons?: string[]`, sorted, with no repeats, and absent when empty.

- [ ] **Step 1: Write the failing tests**, appended inside the `describe` of `packages/kit/src/compiler/__tests__/sandbox.test.ts`:

```ts
  const L = new Map([
    ["linux", { nodes: { max: 3 }, addons: [{ name: "docker" }, { name: "rust" }] }],
    ["docker", { nodes: { max: 3 } }],
  ])
  it("adds add-ons up down the levels, sorted, on the same profile", () => {
    const c = mergeSandbox(null, { profile: "linux", addons: ["rust"] }, L, "f", 1)
    expect(c).toEqual({ profile: "linux", nodes: 1, addons: ["rust"] })
    expect(mergeSandbox(c, { addons: ["docker", "rust"] }, L, "f", 2)).toEqual({ profile: "linux", nodes: 1, addons: ["docker", "rust"] })
    expect(mergeSandbox(c, { nodes: 2 }, L, "f", 2)).toEqual({ profile: "linux", nodes: 2, addons: ["rust"] })
  })
  it("starts again from a profile a level switches to", () => {
    const c = mergeSandbox(null, { profile: "linux", addons: ["rust"] }, L, "f", 1)
    expect(mergeSandbox(c, { profile: "docker" }, L, "f", 2)).toEqual({ profile: "docker", nodes: 1 })
  })
  it("refuses an add-on the profile does not have", () => {
    expect(() => mergeSandbox(null, { profile: "linux", addons: ["go"] }, L, "f", 3)).toThrow('f:3: "linux" has no add-on "go". Known: docker, rust')
    expect(() => mergeSandbox(null, { profile: "docker", addons: ["rust"] }, L, "f", 3)).toThrow('"docker" has no add-on "rust". Known: none')
  })
  it("parses a list of add-on names", () => {
    expect(parseSandboxSpec({ profile: "linux", addons: ["rust"] }, "f", 1)).toEqual({ profile: "linux", addons: ["rust"] })
    expect(() => parseSandboxSpec({ addons: "rust" }, "f", 1)).toThrow('"addons" must be a list of add-on names such as [rust]')
    expect(() => parseSandboxSpec({ addons: ["Rust"] }, "f", 1)).toThrow('"addons"')
  })
```

- [ ] **Step 2: Run them to see them fail**

Run: `bun test packages/kit/src/compiler/__tests__/sandbox.test.ts`
Expected: FAIL. `parseSandboxSpec` refuses `addons` with `unknown key "addons"`.

- [ ] **Step 3: Add `addons` to the types**

In `packages/kit/src/types.ts`:

```ts
export type SandboxSpec = "none" | { profile?: string; nodes?: number; memory?: number; addons?: string[] }
```

In `packages/kit/src/protocol.ts`, add to `SandboxReq`, after `memory?`:

```ts
  /** the profile's add-ons it needs on, sorted; absent when it needs none */
  addons?: string[]
```

- [ ] **Step 4: Parse and merge them in `packages/kit/src/compiler/sandbox.ts`**

```ts
import { ADDON_NAME } from "../addon"

/** what the compiler needs to know about each profile in sandboxes/ */
export type ProfileLimits = ReadonlyMap<string, { nodes: { max: number }; addons?: readonly { name: string }[] }>

const KEYS = new Set(["profile", "nodes", "memory", "addons"])
```

In `parseSandboxSpec`, after the `memory` block:

```ts
  if (o.addons !== undefined) {
    if (!Array.isArray(o.addons) || !o.addons.every((x) => typeof x === "string" && ADDON_NAME.test(x)))
      throw new ContentError(file, line, `sandbox: "addons" must be a list of add-on names such as [rust]`)
    spec.addons = o.addons as string[]
  }
```

In `mergeSandbox`, replace the last two lines:

```ts
  const memory = spec.memory ?? inherit?.memory
  const known = limits.addons?.map((a) => a.name) ?? []
  for (const a of spec.addons ?? [])
    if (!known.includes(a)) throw new ContentError(file, line, `"${profile}" has no add-on "${a}". Known: ${known.join(", ") || "none"}`)
  // add-ons add up down the levels while the profile stays the same
  const addons = [...new Set([...(inherit?.addons ?? []), ...(spec.addons ?? [])])].sort()
  return { profile, nodes, ...(memory === undefined ? {} : { memory }), ...(addons.length ? { addons } : {}) }
```

- [ ] **Step 5: Run them to see them pass, then the kit's suite**

Run: `bun test packages/kit/src/compiler/__tests__/sandbox.test.ts && bun run --cwd packages/kit test`
Expected: PASS, with nothing else failing. No course names `addons` yet, so every compiled requirement is as before.

- [ ] **Step 6: Gate, commit**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t3.log
git add packages/kit/src/compiler/sandbox.ts packages/kit/src/types.ts packages/kit/src/protocol.ts packages/kit/src/compiler/__tests__/sandbox.test.ts
git commit -F <scratch>/msg-t3.txt   # kit: a course, module or lesson names the add-ons it needs, and they add up down the levels
```

### Task 4: The runner loads add-ons and keeps the wanted sets

**Files:**
- Create: `apps/runner/src/addons.ts`, `apps/runner/src/settings.ts`
- Modify: `apps/runner/src/profiles.ts`
- Test: `apps/runner/src/__tests__/addons.test.ts`, `apps/runner/src/__tests__/settings.test.ts`

**Interfaces:**
- Consumes: `AddonEntry`, `ProfileEntry` (Task 2).
- Produces, in `addons.ts`:
  - `interface LoadedAddon { addon: Addon; profile: string; dir: string; files: ProfileFile[]; hash: string }`;
  - `ADDON_CACHE = { volume: "switchyard-addons", path: "/var/cache/switchyard" }`;
  - `addonHash(a, files): string`;
  - `checkOverlap(profile, addons)`, which throws;
  - `addonEnv(la): string[]`;
  - `installScript(la): string`.
- Produces, in `profiles.ts`: `LoadedProfile.addons: LoadedAddon[]`, sorted by name.
- Produces, in `settings.ts`:
  - `type Wanted = Record<string, string[]>`;
  - `interface WantedStore { load(): Wanted; save(w: Wanted): void }`;
  - `configDir()`;
  - `fileStore(file?)`;
  - `memoryStore(init?)`, which also has `saved: Wanted[]`;
  - `dropUnknown(w, profiles): Wanted`.

- [ ] **Step 1: Write the failing add-on tests**, `apps/runner/src/__tests__/addons.test.ts`:

```ts
import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { addonEnv, installScript } from "../addons"
import { loadProfiles } from "../profiles"

const PROFILE = `name: linux
title: Linux
description: The machine.
base: ubuntu:26.04
prepare: "true"
files: files/
entrypoint: [sleep, infinity]
shell: [bash]
ready: { run: "true" }
reset: "true"
`
const TOOL = `name: tool
title: Tool
description: A tool.
install: echo installing
remove: echo removing
files: files/
ready: { run: tool --version }
`
let root = ""
afterEach(() => {
  if (root) fs.rmSync(root, { recursive: true, force: true })
  root = ""
})

/** a repo with the linux profile, its files, and the tool add-on with these files */
function repo(addon = TOOL, files: Record<string, string> = { "etc/tool.conf": "on" }, profileFiles: Record<string, string> = { "etc/motd": "hi" }) {
  root ||= fs.mkdtempSync(path.join(os.tmpdir(), "sy-addon-"))
  const write = (dir: string, all: Record<string, string>) => {
    for (const [name, content] of Object.entries(all)) {
      fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true })
      fs.writeFileSync(path.join(dir, name), content)
    }
  }
  const p = path.join(root, "sandboxes", "linux")
  write(p, { "profile.yaml": PROFILE, "addons/tool/addon.yaml": addon })
  write(path.join(p, "files"), profileFiles)
  write(path.join(p, "addons", "tool", "files"), files)
  return loadProfiles(root)
}
const tool = (profiles: ReturnType<typeof loadProfiles>) => {
  const la = profiles.get("linux")?.addons[0]
  if (!la) throw new Error("the tool add-on is missing")
  return la
}

it("loads a profile's add-ons with their files", () => {
  const la = tool(repo())
  expect(la.profile).toBe("linux")
  expect(la.addon.title).toBe("Tool")
  expect(la.files.map((f) => f.name)).toEqual(["etc/tool.conf"])
})
it("hashes an add-on's install and files, not its title", () => {
  const before = tool(repo()).hash
  expect(tool(repo(TOOL.replace("title: Tool", "title: The tool"))).hash).toBe(before)
  expect(tool(repo(TOOL.replace("echo installing", "echo installing v2"))).hash).not.toBe(before)
  expect(tool(repo(TOOL, { "etc/tool.conf": "off" })).hash).not.toBe(before)
})
it("refuses add-on files that land on the profile's", () => {
  expect(() => repo(TOOL, { "etc/motd": "mine" })).toThrow("/etc/motd is also the linux profile's")
})
it("names its cache, its hash and the helpers' folder to its scripts", () => {
  const la = tool(repo())
  expect(addonEnv(la)).toEqual([
    "SANDBOX_CACHE=/var/cache/switchyard/tool",
    `SANDBOX_ADDON_HASH=${la.hash}`,
    "PATH=/usr/local/lib/sandbox:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
    "DEBIAN_FRONTEND=noninteractive",
    "HOME=/root",
  ])
})
it("runs the install between the cache's time mark and the sweep of the downloads it did not use", () => {
  expect(installScript(tool(repo())).split("\n")).toEqual([
    'mkdir -p "$SANDBOX_CACHE/files" && touch "$SANDBOX_CACHE/.start"',
    "echo installing",
    'find "$SANDBOX_CACHE/files" -type f ! -newer "$SANDBOX_CACHE/.start" -delete',
    'rm -f "$SANDBOX_CACHE/.start"',
  ])
})
```

- [ ] **Step 2: Write the failing settings tests**, `apps/runner/src/__tests__/settings.test.ts`:

```ts
import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { dropUnknown, fileStore } from "../settings"

let dir = ""
afterEach(() => {
  if (dir) fs.rmSync(dir, { recursive: true, force: true })
  dir = ""
})
const file = () => {
  dir ||= fs.mkdtempSync(path.join(os.tmpdir(), "sy-settings-"))
  return path.join(dir, "switchyard", "settings.json")
}
const write = (f: string, text: string) => {
  fs.mkdirSync(path.dirname(f), { recursive: true })
  fs.writeFileSync(f, text)
}

it("reads a missing file as nothing wanted", () => {
  expect(fileStore(file()).load()).toEqual({})
})
it("saves the wanted sets beside the file's other keys, readable by the learner only", () => {
  const f = file()
  write(f, '{ "theme": "dark" }')
  fileStore(f).save({ linux: ["docker"] })
  expect(JSON.parse(fs.readFileSync(f, "utf8"))).toEqual({ theme: "dark", addons: { linux: ["docker"] } })
  expect(fs.statSync(f).mode & 0o777).toBe(0o600)
  expect(fileStore(f).load()).toEqual({ linux: ["docker"] })
})
it("a broken file reads as nothing wanted, and the next save mends it", () => {
  const f = file()
  for (const text of ["{ not json", "[]", '{ "addons": [] }', '{ "addons": "docker" }']) {
    write(f, text)
    expect(fileStore(f).load()).toEqual({})
  }
  write(f, '{ "addons": { "linux": "rust", "docker": ["x"] } }')
  expect(fileStore(f).load()).toEqual({ docker: ["x"] })
  write(f, "{ not json")
  fileStore(f).save({ linux: ["rust"] })
  expect(JSON.parse(fs.readFileSync(f, "utf8"))).toEqual({ addons: { linux: ["rust"] } })
})
it("drops profiles and add-ons the repo no longer has, and repeats", () => {
  const profiles = new Map([["linux", { addons: [{ addon: { name: "docker" } }, { addon: { name: "rust" } }] }]])
  expect(dropUnknown({ linux: ["rust", "go", "docker", "rust"], debian: ["rust"] }, profiles)).toEqual({ linux: ["docker", "rust"] })
  expect(dropUnknown({ linux: ["go"] }, profiles)).toEqual({})
})
```

- [ ] **Step 3: Run them to see them fail**

Run: `bun test apps/runner/src/__tests__/addons.test.ts apps/runner/src/__tests__/settings.test.ts`
Expected: FAIL, because `Cannot find module '../addons'` and `'../settings'`.

- [ ] **Step 4: Write `apps/runner/src/addons.ts`**

```ts
/**
 * The add-ons of the repo's profiles, as the runner installs them: each with its files, a hash of
 * its install and files, and the environment its scripts run in.
 */
import crypto from "node:crypto"

import type { Addon } from "@switchyard/kit/addon"
import type { ProfileFile } from "./profiles"

export interface LoadedAddon {
  addon: Addon
  /** the profile it belongs to */
  profile: string
  dir: string
  files: ProfileFile[]
  /** sha256 over `install` and every file, sorted by name; first 12 hex chars */
  hash: string
}

/**
 * The volume add-ons keep their downloads and stashes in, a folder per add-on, mounted in every
 * node and level build. It is never part of an image, so turning an add-on on again downloads
 * nothing it has fetched before.
 */
export const ADDON_CACHE = { volume: "switchyard-addons", path: "/var/cache/switchyard" }

export function addonHash(a: Addon, files: ProfileFile[]): string {
  const h = crypto.createHash("sha256")
  h.update(`${a.install}\0`)
  for (const f of [...files].sort((x, y) => (x.name < y.name ? -1 : x.name > y.name ? 1 : 0))) {
    h.update(`${f.name}\0${f.mode.toString(8)}\0${f.content.length}\0`)
    h.update(f.content)
  }
  return h.digest("hex").slice(0, 12)
}

/** no add-on's files may land where the profile's or another add-on's do: removing them would delete those */
export function checkOverlap(profile: { name: string; files: ProfileFile[] }, addons: LoadedAddon[]) {
  const owner = new Map<string, string>(profile.files.map((f) => [f.name, `the ${profile.name} profile`]))
  for (const la of addons)
    for (const f of la.files) {
      const other = owner.get(f.name)
      if (other) throw new Error(`${la.dir}: the ${la.addon.name} add-on's /${f.name} is also ${other}'s`)
      owner.set(f.name, `the ${la.addon.name} add-on`)
    }
}

/** the environment an add-on's scripts run with */
export function addonEnv(la: LoadedAddon): string[] {
  return [
    `SANDBOX_CACHE=${ADDON_CACHE.path}/${la.addon.name}`,
    `SANDBOX_ADDON_HASH=${la.hash}`,
    "PATH=/usr/local/lib/sandbox:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
    "DEBIAN_FRONTEND=noninteractive",
    "HOME=/root",
  ]
}

/**
 * `install` between a time mark and a sweep: the downloads in $SANDBOX_CACHE/files that the install
 * did not touch are ones no version of the add-on uses now, as the base's build does with its own
 */
export function installScript(la: LoadedAddon): string {
  return [
    'mkdir -p "$SANDBOX_CACHE/files" && touch "$SANDBOX_CACHE/.start"',
    la.addon.install,
    'find "$SANDBOX_CACHE/files" -type f ! -newer "$SANDBOX_CACHE/.start" -delete',
    'rm -f "$SANDBOX_CACHE/.start"',
  ].join("\n")
}
```

The test of overlaps expects `/etc/motd is also the linux profile's`, which this message contains.

- [ ] **Step 5: Load the add-ons in `apps/runner/src/profiles.ts`**

```ts
import type { AddonEntry } from "@switchyard/kit/fs"
import { addonHash, checkOverlap, type LoadedAddon } from "./addons"
```

Add `addons: LoadedAddon[]` to `LoadedProfile`, after `files`, with the comment `/** the profile's add-ons, sorted by name */`. Add `loadAddon` above `loadProfiles`:

```ts
function loadAddon(profile: string, e: AddonEntry): LoadedAddon {
  const { dir, ...addon } = e
  const files = addon.files ? readFiles(path.resolve(dir, addon.files)) : []
  return { addon, profile, dir, files, hash: addonHash(addon, files) }
}
```

In `loadProfiles`, `const { dir, ...profile } = r` becomes `const { dir, addons: entries, ...profile } = r`. After `files`, add:

```ts
    const addons = entries.map((e) => loadAddon(profile.name, e))
    checkOverlap({ name: profile.name, files }, addons)
```

Then add `addons` to the `lp` literal.

- [ ] **Step 6: Write `apps/runner/src/settings.ts`**

```ts
/**
 * What the learner has on: the add-ons wanted per profile, in settings.json beside runner.json.
 * The file is the learner's as much as the runner's, so a broken one reads as nothing wanted and
 * the next save writes it whole again, with every other key it had.
 */
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

/** the add-on names wanted, per profile */
export type Wanted = Record<string, string[]>

export interface WantedStore {
  load(): Wanted
  save(w: Wanted): void
}

/** ~/.config/switchyard, or $XDG_CONFIG_HOME/switchyard */
export const configDir = () => path.join(process.env.XDG_CONFIG_HOME ?? path.join(os.homedir(), ".config"), "switchyard")

const isNames = (v: unknown): v is string[] => Array.isArray(v) && v.every((x) => typeof x === "string")

/** the file as an object, or {} when it is missing or is not one */
function readObject(file: string): Record<string, unknown> {
  try {
    const v = JSON.parse(fs.readFileSync(file, "utf8")) as unknown
    return v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : {}
  } catch {
    return {}
  }
}

export function fileStore(file = path.join(configDir(), "settings.json")): WantedStore {
  return {
    load() {
      const a = readObject(file).addons
      if (!a || typeof a !== "object" || Array.isArray(a)) return {}
      return Object.fromEntries(Object.entries(a).filter((e): e is [string, string[]] => isNames(e[1])))
    },
    save(w) {
      fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 })
      // a rename is whole: a crash leaves the old file or the new one, never half of one
      const tmp = `${file}.${process.pid}.tmp`
      fs.writeFileSync(tmp, `${JSON.stringify({ ...readObject(file), addons: w }, null, 2)}\n`, { mode: 0o600 })
      fs.renameSync(tmp, file)
    },
  }
}

/** a store in memory: the tests', and the default of a Sandbox made without one */
export function memoryStore(init: Wanted = {}): WantedStore & { saved: Wanted[] } {
  let now = structuredClone(init)
  const saved: Wanted[] = []
  return {
    saved,
    load: () => structuredClone(now),
    save(w) {
      now = structuredClone(w)
      saved.push(structuredClone(w))
    },
  }
}

/** the sets with only the profiles and add-ons the repo has, each sorted once; a set left empty goes */
export function dropUnknown(w: Wanted, profiles: ReadonlyMap<string, { addons: readonly { addon: { name: string } }[] }>): Wanted {
  const out: Wanted = {}
  for (const [p, names] of Object.entries(w)) {
    const known = new Set(profiles.get(p)?.addons.map((a) => a.addon.name))
    const keep = [...new Set(names.filter((n) => known.has(n)))].sort()
    if (keep.length) out[p] = keep
  }
  return out
}
```

- [ ] **Step 7: Run them to see them pass, then the runner's suite**

Run: `bun test apps/runner/src/__tests__/addons.test.ts apps/runner/src/__tests__/settings.test.ts && bun run --cwd apps/runner test`
Expected: PASS, with 5 add-on tests and 4 settings tests, and every earlier runner test still passing.

- [ ] **Step 8: Gate, commit**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t4.log
git add apps/runner/src/addons.ts apps/runner/src/settings.ts apps/runner/src/profiles.ts apps/runner/src/__tests__/addons.test.ts apps/runner/src/__tests__/settings.test.ts
git commit -F <scratch>/msg-t4.txt   # runner: each profile's add-ons load with their files and hash, and the wanted sets live in settings.json
```

### Task 5: Add-ons go on and off live, and every page hears it (protocol 4)

**Files:**
- Modify: `packages/kit/src/protocol.ts`
- Modify: `apps/runner/src/sandbox.ts`, `apps/runner/src/server.ts`, `apps/runner/src/messages.ts`, `apps/runner/src/index.ts:62,149`, `apps/runner/src/verify.ts:41`
- Modify: `apps/runner/src/__tests__/fake-docker.ts`
- Test: `apps/runner/src/__tests__/addon-repo.ts` and `apps/runner/src/__tests__/sandbox-addons.test.ts` (new), `apps/runner/src/__tests__/messages.test.ts`, `apps/runner/src/__tests__/server.test.ts`

**Interfaces:**
- Consumes:
  - Task 3: `SandboxReq.addons`.
  - Task 4: `LoadedAddon`, `ADDON_CACHE`, `addonEnv`, `installScript`, `Wanted`, `WantedStore`, `memoryStore`, `fileStore`, `configDir` and `dropUnknown`.
- Produces, in the protocol:
  - `PROTOCOL = 4`;
  - `AddonInfo { name, title, description }` and `ProfileInfo.addons: AddonInfo[]`;
  - `AddonStatus { name, state, node?, version?, error? }` and `SandboxInfo.addons?: AddonStatus[]`;
  - the error codes `"unknown-addon"` and `"addon-failed"`;
  - `ClientMsg` `{ t: "addons"; id; profile; addons: string[] }`;
  - `ServerMsg` `{ t: "wanted"; wanted }`, and `wanted` in `welcome`.
- Produces, on `Sandbox`:
  - a 5th constructor parameter, `store: WantedStore = memoryStore()`;
  - `wanted(): Wanted`;
  - `setAddons(profile, names): Promise<SandboxInfo>`;
  - the event `"wanted"`, with the sets.
- Produces, private, for Task 6: `installed`, `versions`, `failed`, `profileOf`, `setWanted`, `dropAddon`, `reconcileNow`, `waitAddonReady` and `execStream`.
- Produces, in the fake engine:
  - `execs: FakeExec[]`;
  - `onExec(e)`, which returns `{ out?, code? }`, or a promise of it;
  - the update route, which records `update <container name> <Memory>`.

- [ ] **Step 1: Teach the fake engine execs of their own and live updates**

In `apps/runner/src/__tests__/fake-docker.ts`, add the type after `Container`:

```ts
/** one exec: its command, its environment and, once it ran, its exit status */
export interface FakeExec {
  Id: string
  container: string
  Cmd: string[]
  Env: string[]
  code?: number
}
```

Add these fields after `execOut`:

```ts
  /** every exec, in order */
  execs: FakeExec[] = []
  /** what an exec prints and exits with; by default `execOut` and 0 */
  onExec: (e: FakeExec) => { out?: string; code?: number } | Promise<{ out?: string; code?: number }> = () => ({})
```

Replace the exec route, `if (method === "POST" && what === "exec") return json({ Id: c.Id }, 201)`, with these two routes:

```ts
      if (method === "POST" && what === "exec") {
        const e: FakeExec = { Id: newId(), container: c.Id, Cmd: body.Cmd as string[], Env: (body.Env ?? []) as string[] }
        this.execs.push(e)
        return json({ Id: e.Id }, 201)
      }
      if (method === "POST" && what === "update") {
        Object.assign(c.body.HostConfig as object, body)
        this.events.push(`update ${c.name} ${body.Memory}`)
        return json({ Warnings: [] })
      }
```

Replace the two exec routes at the end with:

```ts
    if (method === "POST" && parts[0] === "exec" && parts[2] === "start") {
      const e = this.execs.find((x) => x.Id === parts[1])
      if (!e) throw new DockerError(404, `No such exec: ${parts[1]}`)
      const r = await this.onExec(e)
      e.code = r.code ?? 0
      return new Response(frame(r.out ?? `${this.execOut}\n`))
    }
    if (method === "GET" && parts[0] === "exec" && parts[2] === "json") return json({ ExitCode: this.execs.find((x) => x.Id === parts[1])?.code ?? 0 })
```

- [ ] **Step 2: Write the failing tests.** First a repo the add-on tests share, `apps/runner/src/__tests__/addon-repo.ts`:

```ts
/**
 * A repo of its own for the runner's tests: the linux profile, and its docker and rust add-ons,
 * each with a file of its own and scripts that name it. Each call writes a new one; `cleanRepos`
 * removes them.
 */
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { type LoadedProfile, loadProfiles } from "../profiles"

export const DIGEST = `sha256:${"f".repeat(64)}`
export const LINUX = `name: linux
title: Linux
description: The machine.
base: ubuntu:26.04@${DIGEST}
prepare: echo linux
entrypoint: [sleep, infinity]
shell: [bash]
volumes: [/var/lib/docker]
resources: { memory: 2048, cpus: 2 }
nodes: { default: 1, max: 3 }
ready: { run: echo base }
reset: echo profile-reset
`
/** an add-on whose scripts name it, so a test can tell its execs apart, and whose ready check gives up after a second; `extra` adds lines */
export const addon = (name: string, extra = "") => `name: ${name}
title: ${name[0].toUpperCase()}${name.slice(1)}
description: The ${name} add-on.
install: echo install-${name}
remove: echo remove-${name}
files: files/
ready: { run: echo ready-${name}, timeout: 1 }
reset: echo reset-${name}
${extra}`

const roots: string[] = []
export function cleanRepos() {
  for (const r of roots.splice(0)) fs.rmSync(r, { recursive: true, force: true })
}

/**
 * the repo, loaded as the runner loads it: `linux` replaces the profile, `extra` adds lines to an
 * add-on, `conf` replaces an add-on's file, and `others` adds profiles
 */
export function addonRepo(
  opts: { linux?: string; extra?: Record<string, string>; conf?: Record<string, string>; others?: Record<string, string> } = {},
): Map<string, LoadedProfile> {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "sy-repo-"))
  roots.push(root)
  const write = (rel: string, text: string) => {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true })
    fs.writeFileSync(path.join(root, rel), text)
  }
  write("sandboxes/linux/profile.yaml", opts.linux ?? LINUX)
  for (const name of ["docker", "rust"]) {
    write(`sandboxes/linux/addons/${name}/addon.yaml`, addon(name, opts.extra?.[name]))
    write(`sandboxes/linux/addons/${name}/files/etc/${name}.conf`, opts.conf?.[name] ?? name)
  }
  for (const [name, yaml] of Object.entries(opts.others ?? {})) write(`sandboxes/${name}/profile.yaml`, yaml)
  return loadProfiles(root)
}

export function linuxOf(profiles: Map<string, LoadedProfile>) {
  const lp = profiles.get("linux")
  if (!lp) throw new Error("the linux profile is missing")
  return lp
}
```

Then the tests, `apps/runner/src/__tests__/sandbox-addons.test.ts`:

```ts
import { afterEach, expect, it } from "bun:test"

import { Sandbox, SandboxError } from "../sandbox"
import { memoryStore, type Wanted, type WantedStore } from "../settings"
import { addonRepo, cleanRepos } from "./addon-repo"
import { FakeDocker, readTar } from "./fake-docker"

afterEach(cleanRepos)

function setup(init: Wanted = {}, docker = new FakeDocker(), profiles = addonRepo(), store: WantedStore & { saved?: Wanted[] } = memoryStore(init)) {
  const logs: string[] = []
  const sandbox = new Sandbox(docker, profiles, {}, (l) => logs.push(l), store)
  const heard: Wanted[] = []
  sandbox.on("wanted", (w: Wanted) => heard.push(w))
  return { docker, logs, sandbox, store, heard }
}

/** the execs that ran an add-on's script, removed its files or reset a node, as "node<N> <what>" */
const ran = (d: FakeDocker) =>
  d.execs.flatMap((e) => {
    const node = `node${d.containers.get(e.container)?.Labels["dev.switchyard.node"]}`
    // after `timeout -s KILL <secs>`
    const cmd = e.Cmd.slice(4).join(" ")
    const what = /echo ((?:install|remove|reset)-[a-z]+|profile-reset)/.exec(cmd)?.[1] ?? (cmd.startsWith("rm -f -- ") ? cmd : null)
    return what ? [`${node} ${what}`] : []
  })
const scriptOf = (e: { Cmd: string[] }) => e.Cmd.join(" ")
const until = async (ok: () => boolean) => {
  for (let i = 0; i < 400 && !ok(); i++) await Bun.sleep(5)
  expect(ok()).toBe(true)
}
/** an install of `name` that waits until the test lets it go */
function hold(docker: FakeDocker, name: string) {
  let release = () => {}
  const held = new Promise<void>((r) => (release = r))
  docker.onExec = async (e) => {
    if (scriptOf(e).includes(`install-${name}`)) await held
    return {}
  }
  return () => release()
}

it("names each profile's add-ons to the pages", () => {
  const { sandbox } = setup()
  expect(sandbox.profilesInfo()).toEqual([
    {
      name: "linux",
      title: "Linux",
      maxNodes: 3,
      addons: [
        { name: "docker", title: "Docker", description: "The docker add-on." },
        { name: "rust", title: "Rust", description: "The rust add-on." },
      ],
    },
  ])
})

it("installs an add-on turned on in a running sandbox on each node in turn, its files first, its output in the log", async () => {
  const { docker, logs, sandbox, store } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  const filesFirst: boolean[] = []
  docker.onExec = (e) => {
    if (!scriptOf(e).includes("install-docker")) return {}
    const files = docker.containers.get(e.container)?.archives.flatMap((a) => readTar(a)) ?? []
    filesFirst.push(files.some((f) => f.name === "etc/docker.conf" && f.content === "docker"))
    return { out: "Setting up docker-ce\n" }
  }
  const info = await sandbox.setAddons("linux", ["docker"])
  expect(ran(docker)).toEqual(["node1 install-docker", "node2 install-docker"])
  expect(filesFirst).toEqual([true, true])
  expect(info.addons).toEqual([{ name: "docker", state: "ready", version: "1.0" }])
  expect(store.saved).toEqual([{ linux: ["docker"] }])
  expect(logs).toContain("Installing Docker on node 1")
  expect(logs).toContain("Setting up docker-ce")
  expect(logs).toContain("Docker ready on node 2 (1.0)")
})

it("runs an add-on's scripts with its cache, its hash and the helpers on the PATH", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.setAddons("linux", ["rust"])
  const install = docker.execs.find((e) => scriptOf(e).includes("install-rust"))
  expect(install?.Env).toContain("SANDBOX_CACHE=/var/cache/switchyard/rust")
  expect(install?.Env.some((v) => /^SANDBOX_ADDON_HASH=[0-9a-f]{12}$/.test(v))).toBe(true)
  expect(install?.Env).toContain("PATH=/usr/local/lib/sandbox:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
  expect(install?.Cmd.slice(4, 6)).toEqual(["sh", "-ec"])
})

it("mounts the add-ons' cache in every node of a profile that has add-ons", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  for (const n of [1, 2]) {
    const host = docker.byName(`switchyard-linux-${n}`)?.body.HostConfig as { Mounts?: object[] }
    expect(host.Mounts).toEqual([{ Type: "volume", Source: "switchyard-addons", Target: "/var/cache/switchyard" }])
  }
})

it("takes an add-on turned off off each node in turn: its files, then its remove script", async () => {
  const { docker, sandbox } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  docker.execs.length = 0
  const info = await sandbox.setAddons("linux", [])
  expect(ran(docker)).toEqual(["node1 rm -f -- /etc/docker.conf", "node1 remove-docker", "node2 rm -f -- /etc/docker.conf", "node2 remove-docker"])
  expect(info.addons).toEqual([])
  expect(sandbox.wanted()).toEqual({})
})

it("a failure on node 2 takes the add-on off every node and leaves the sandbox ready", async () => {
  const { docker, sandbox, heard } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 3 })
  docker.onExec = (e) =>
    scriptOf(e).includes("install-rust") && docker.containers.get(e.container)?.name === "switchyard-linux-2" ? { out: "E: Unable to fetch\n", code: 100 } : {}
  const err = await sandbox.setAddons("linux", ["rust"]).catch((e: unknown) => e)
  const why = "Installing Rust on node 2 failed (exit 100):\nE: Unable to fetch"
  expect(err).toBeInstanceOf(SandboxError)
  expect((err as SandboxError).code).toBe("addon-failed")
  expect((err as SandboxError).message).toBe(why)
  expect(ran(docker)).toEqual([
    "node1 install-rust",
    "node2 install-rust",
    "node1 rm -f -- /etc/rust.conf",
    "node1 remove-rust",
    "node2 rm -f -- /etc/rust.conf",
    "node2 remove-rust",
  ])
  expect(sandbox.wanted()).toEqual({})
  expect(heard.at(-1)).toEqual({})
  expect(sandbox.info.phase).toBe("ready")
  expect(sandbox.info.addons).toEqual([{ name: "rust", state: "failed", error: why }])
})

it("an add-on turned off mid-install ends up removed", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const release = hold(docker, "rust")
  const on = sandbox.setAddons("linux", ["rust"])
  await until(() => sandbox.info.addons?.[0]?.state === "installing")
  expect(sandbox.info.addons).toEqual([{ name: "rust", state: "installing", node: 1 }])
  const off = sandbox.setAddons("linux", [])
  release()
  await on
  await off
  expect(ran(docker)).toEqual(["node1 install-rust", "node1 rm -f -- /etc/rust.conf", "node1 remove-rust"])
  expect(sandbox.info.addons).toEqual([])
  expect(sandbox.wanted()).toEqual({})
})

it("the last set asked for wins, and every page hears it", async () => {
  const { docker, sandbox, heard } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await Promise.all([sandbox.setAddons("linux", ["docker"]), sandbox.setAddons("linux", ["rust"])])
  expect(heard).toEqual([{ linux: ["docker"] }, { linux: ["rust"] }])
  expect(sandbox.wanted()).toEqual({ linux: ["rust"] })
  expect(ran(docker)).toEqual(["node1 install-rust"])
  expect(sandbox.info.addons).toEqual([{ name: "rust", state: "ready", version: "1.0" }])
})

it("runs commands on a node while an add-on installs, without waiting for the install", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const release = hold(docker, "rust")
  const on = sandbox.setAddons("linux", ["rust"])
  await until(() => sandbox.info.addons?.[0]?.state === "installing")
  expect((await sandbox.exec("echo hi")).code).toBe(0)
  release()
  await on
})

it("a start brings its nodes to the add-ons the learner has on", async () => {
  const { sandbox } = setup({ linux: ["docker"] })
  const info = await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(info.addons).toEqual([{ name: "docker", state: "ready", version: "1.0" }])
})

it("a lesson's start turns its add-ons on and never turns one off", async () => {
  const { sandbox, store } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1, addons: ["rust"] })
  expect(sandbox.wanted()).toEqual({ linux: ["docker", "rust"] })
  expect(store.saved).toEqual([{ linux: ["docker", "rust"] }])
  expect(sandbox.info.addons?.map((a) => a.state)).toEqual(["ready", "ready"])
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(sandbox.wanted()).toEqual({ linux: ["docker", "rust"] })
})

it("refuses an add-on or a profile it does not have, and changes nothing", async () => {
  const { sandbox, store, heard } = setup({ linux: ["docker"] })
  const asks: [() => Promise<unknown>, string, string][] = [
    [() => sandbox.setAddons("linux", ["docker", "go"]), "unknown-addon", 'The Linux sandbox has no "go" add-on. Start the runner again with "bunx switchyard-runner@latest" to get the current add-ons.'],
    [() => sandbox.ensure({ profile: "linux", nodes: 1, addons: ["go"] }), "unknown-addon", 'The Linux sandbox has no "go" add-on. Start the runner again with "bunx switchyard-runner@latest" to get the current add-ons.'],
    [() => sandbox.setAddons("debian", []), "unknown-profile", 'This runner has no "debian" sandbox. Start it again with "bunx switchyard-runner@latest" to get the current profiles.'],
  ]
  for (const [ask, code, message] of asks) {
    const err = (await ask().catch((e: unknown) => e)) as SandboxError
    expect(err.code).toBe(code)
    expect(err.message).toBe(message)
  }
  expect(sandbox.wanted()).toEqual({ linux: ["docker"] })
  expect(store.saved).toEqual([])
  expect(heard).toEqual([])
})

it("forgets the add-ons and profiles in settings that the repo no longer has", () => {
  const { sandbox } = setup({ linux: ["go", "rust"], debian: ["rust"] })
  expect(sandbox.wanted()).toEqual({ linux: ["rust"] })
})

it("keeps the set when settings.json cannot be written, and says so", async () => {
  const store = {
    load: () => ({}),
    save: () => {
      throw new Error("EACCES: permission denied")
    },
  }
  const { sandbox, logs } = setup({}, new FakeDocker(), addonRepo(), store)
  await sandbox.setAddons("linux", ["docker"])
  expect(sandbox.wanted()).toEqual({ linux: ["docker"] })
  expect(logs).toContain("Could not save the add-ons you turned on: EACCES: permission denied")
})

it("raises every node's memory, live, before installing an add-on that needs more", async () => {
  const { docker, sandbox } = setup({}, new FakeDocker(), addonRepo({ extra: { rust: "memory: 3072\n" } }))
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  const updatesSeen: string[] = []
  docker.onExec = (e) => {
    if (scriptOf(e).includes("install-rust")) updatesSeen.push(docker.events.filter((x) => x.startsWith("update ")).join(", "))
    return {}
  }
  await sandbox.setAddons("linux", ["rust"])
  const both = `update switchyard-linux-1 ${3072 * 1024 * 1024}, update switchyard-linux-2 ${3072 * 1024 * 1024}`
  expect(updatesSeen).toEqual([both, both])
  expect(sandbox.info.memory).toBe(3072)
})

it("gives a new sandbox the memory of the add-ons that are on", async () => {
  const { docker, sandbox } = setup({ linux: ["rust"] }, new FakeDocker(), addonRepo({ extra: { rust: "memory: 3072\n" } }))
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect((docker.byName("switchyard-linux-1")?.body.HostConfig as { Memory: number }).Memory).toBe(3072 * 1024 * 1024)
  expect(docker.events.filter((e) => e.startsWith("update "))).toEqual([])
})

it("a node added after toggles gets exactly the add-ons that are on", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.setAddons("linux", ["docker", "rust"])
  await sandbox.setAddons("linux", ["rust"])
  docker.execs.length = 0
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  expect(ran(docker)).toEqual(["node2 install-rust"])
})

it("a soft reset runs the add-ons' resets on each node, in name order, before the profile's", async () => {
  const { docker, sandbox } = setup({ linux: ["docker", "rust"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  docker.execs.length = 0
  await sandbox.reset("soft")
  expect(ran(docker)).toEqual(["node1 reset-docker", "node1 reset-rust", "node1 profile-reset"])
})
```

Append to the `describe` in `apps/runner/src/__tests__/messages.test.ts`:

```ts
  it("takes a profile's add-ons by name, as a set to have or in a start's request", () => {
    expect(p(j({ t: "addons", id: 7, profile: "linux", addons: ["docker", "rust"] }))).toEqual({ t: "addons", id: 7, profile: "linux", addons: ["docker", "rust"] })
    expect(p(j({ t: "addons", id: 7, profile: "linux", addons: [] }))).toEqual({ t: "addons", id: 7, profile: "linux", addons: [] })
    expect(p(j({ t: "sandbox.ensure", id: 1, req: { profile: "linux", nodes: 1, addons: ["rust"] } }))).toEqual({
      t: "sandbox.ensure",
      id: 1,
      req: { profile: "linux", nodes: 1, addons: ["rust"] },
    })
    for (const addons of ["docker", [1], ["Docker"], ["a b"], ["../x"]]) {
      expect(p(j({ t: "addons", id: 7, profile: "linux", addons }))).toBeNull()
      expect(p(j({ t: "sandbox.ensure", id: 1, req: { profile: "linux", nodes: 1, addons } }))).toBeNull()
    }
    expect(p(j({ t: "addons", id: 7, profile: "Linux", addons: [] }))).toBeNull()
  })
```

In `apps/runner/src/__tests__/server.test.ts`, give both fake sandboxes `wanted: () => ({}),` after `profilesInfo`, and add:

```ts
it("tells every page the wanted add-ons when it connects and whenever they change, and passes a page's set on", async () => {
  const asked: [string, string[]][] = []
  const sandbox = Object.assign(new EventEmitter(), {
    info: STOPPED,
    profilesInfo: () => [],
    wanted: () => ({ linux: ["docker"] }),
    setAddons: async (profile: string, addons: string[]) => {
      asked.push([profile, addons])
      return STOPPED
    },
    openShell: async () => {
      throw new Error("no shell")
    },
    exec: async () => ({ code: 0, stdout: "", stderr: "" }),
  }) as unknown as Sandbox
  const port = await freePort()
  const server = startServer(sandbox, { port, token: "t", origins: [], version: "0", idleMinutes: 0 }, () => {})
  const got: ServerMsg[] = []
  const ws = new WebSocket(`ws://127.0.0.1:${port}/`)
  ws.onmessage = (e) => got.push(JSON.parse(String(e.data)) as ServerMsg)
  const until = async (ok: () => boolean) => {
    for (let i = 0; i < 400 && !ok(); i++) await Bun.sleep(5)
    expect(ok()).toBe(true)
  }
  try {
    await new Promise((r) => (ws.onopen = r))
    ws.send(JSON.stringify({ t: "hello", token: "t", protocol: PROTOCOL }))
    await until(() => got.some((m) => m.t === "welcome"))
    expect(got.find((m) => m.t === "welcome")).toMatchObject({ wanted: { linux: ["docker"] } })
    sandbox.emit("wanted", { linux: [] })
    await until(() => got.some((m) => m.t === "wanted"))
    expect(got.find((m) => m.t === "wanted")).toEqual({ t: "wanted", wanted: { linux: [] } })
    ws.send(JSON.stringify({ t: "addons", id: 9, profile: "linux", addons: ["rust"] }))
    await until(() => got.some((m) => m.t === "result" && m.id === 9))
    expect(asked).toEqual([["linux", ["rust"]]])
  } finally {
    ws.close()
    server.stop(true)
  }
})
```

- [ ] **Step 3: Run them to see them fail**

Run: `bun test apps/runner/src/__tests__/sandbox-addons.test.ts apps/runner/src/__tests__/messages.test.ts apps/runner/src/__tests__/server.test.ts`
Expected: FAIL. `sandbox.setAddons is not a function`, `profilesInfo()` has no `addons`, `parseClientMsg` answers `null` for `addons`, and `welcome` has no `wanted`.

- [ ] **Step 4: Protocol 4**, in `packages/kit/src/protocol.ts`:
  - `PROTOCOL` becomes `4`.
  - `ProfileInfo` gains `addons: AddonInfo[]`, with `AddonInfo` above it:

    ```ts
    /** an add-on a profile offers, as the sandbox page lists it */
    export interface AddonInfo {
      name: string
      title: string
      description: string
    }
    ```

  - `AddonStatus` goes after `SetupStep`:

    ```ts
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
    ```

  - `SandboxInfo` gains, after `setup`:

    ```ts
      /** the add-ons of the sandbox's profile that are wanted, on a node, or failed */
      addons?: AddonStatus[]
    ```

  - `ErrorCode` becomes `"profile-mismatch" | "needs-recreate" | "unknown-profile" | "too-many-nodes" | "unknown-addon" | "addon-failed"`.
  - `ClientMsg` gains `| { t: "addons"; id: number; profile: string; addons: string[] }`.
  - In `ServerMsg`, `welcome` gains `wanted: Record<string, string[]>`, and a new member follows it: `| { t: "wanted"; wanted: Record<string, string[]> }`.

- [ ] **Step 5: The runner's messages**, in `apps/runner/src/messages.ts`:

```ts
import { ADDON_NAME } from "@switchyard/kit/addon"

/** add-on names, as many as a profile could have */
const names = (v: unknown): v is string[] => Array.isArray(v) && v.length <= 32 && v.every((x) => text(x) && ADDON_NAME.test(x))
const profileName = (v: unknown): v is string => text(v) && /^[a-z][a-z0-9-]*$/.test(v)
```

`sandboxReq` checks `profileName(r.profile)` in place of its own test, adds `!opt(r.addons, names)` to the refusals, and returns `clean({ profile: r.profile, nodes: r.nodes, memory: r.memory, addons: r.addons })`. Add a case:

```ts
    case "addons":
      return id(m.id) && profileName(m.profile) && names(m.addons) ? { t: "addons", id: m.id, profile: m.profile, addons: m.addons } : null
```

- [ ] **Step 6: The sandbox**, in `apps/runner/src/sandbox.ts`.

Imports: add `AddonStatus` to the protocol types, and:

```ts
import { ADDON_CACHE, addonEnv, installScript, type LoadedAddon } from "./addons"
import { dropUnknown, memoryStore, type Wanted, type WantedStore } from "./settings"
```

Fields, after `queue`:

```ts
  /** the add-ons the learner wants on, per profile, as settings.json keeps them */
  private wantedSet: Wanted
  /** the add-ons each node has: those its image had, and those installed in it since */
  private installed = new Map<number, Set<string>>()
  /** what each add-on's ready check printed */
  private versions = new Map<string, string>()
  /** why an add-on's last install failed, until it is turned on again */
  private failed = new Map<string, string>()
  /** the add-on going on or coming off a node now */
  private busy: { name: string; node: number; removing: boolean } | null = null
  /** add-ons are going on or coming off, which a node's terminal and commands need not wait for */
  private reconciling = false
```

The constructor takes the store and reads it:

```ts
  constructor(
    private docker: Docker,
    private profiles: Map<string, LoadedProfile>,
    private overrides: Overrides,
    private print: (line: string) => void,
    private store: WantedStore = memoryStore(),
  ) {
    super()
    this.wantedSet = dropUnknown(store.load(), profiles)
  }
```

`profilesInfo` names the add-ons, and `wanted` follows it:

```ts
  profilesInfo(): ProfileInfo[] {
    return [...this.profiles.values()].map(({ profile: p, addons }) => ({
      name: p.name,
      title: p.title,
      maxNodes: p.nodes.max,
      addons: addons.map(({ addon: x }) => ({ name: x.name, title: x.title, description: x.description })),
    }))
  }

  /** the add-ons wanted on, per profile */
  wanted(): Wanted {
    return structuredClone(this.wantedSet)
  }
```

`publish` adds `addons: this.addonInfo(),` after `setup`.

`ensureNow`'s first lines become:

```ts
    const lp = this.checkAddons(req.profile, req.addons ?? [])
    const p = lp.profile
```

In `ensureNow`, `this.lastReq = req` and the early return become:

```ts
    // without its add-ons: a recreate starts what is on then, and turns nothing back on
    this.lastReq = { ...req, addons: undefined }
    // a lesson's add-ons go on, and stay on: a start never turns one off
    const have = this.wantedSet[p.name] ?? []
    const more = (req.addons ?? []).filter((x) => !have.includes(x))
    if (more.length) {
      for (const x of more) this.failed.delete(x)
      this.setWanted(p.name, [...have, ...more])
    }
    if (this.active && this.nodes.size >= count && this.info.phase === "ready") {
      await this.reconcileNow()
      return this.info
    }
```

In the `if (plan)` block, the cache volume is made and `this.active` gets the add-ons' memory:

```ts
        if (lp.addons.length) await this.docker.json("POST", "/volumes/create", { body: { Name: ADDON_CACHE.volume, Labels: { [LABEL]: "cache" } } })
        // the add-ons that are on get their memory from the start, so none has to raise it
        const on = new Set(this.wantedSet[p.name] ?? [])
        const need = Math.max(memory, ...lp.addons.filter((x) => on.has(x.addon.name)).map((x) => x.addon.memory ?? 0))
        this.active = { lp, image, network, mirror, memory: need, cpus: this.overrides.cpus ?? p.resources.cpus, ports: [], startedAt: Date.now() }
```

The `try` ends with `this.endStages()` and `this.publish({})`, without its `return`. After the `catch`:

```ts
    // after the start, outside it: an add-on that fails to go on leaves the sandbox running
    await this.reconcileNow()
    return this.info
```

In `createNode`, `HostConfig` gains, after `PortBindings`:

```ts
        // the add-ons' downloads and stashes, shared by the nodes and kept between sandboxes
        ...(a.lp.addons.length ? { Mounts: [{ Type: "volume", Source: ADDON_CACHE.volume, Target: ADDON_CACHE.path }] } : {}),
```

After `this.nodes.set(n, …)` in `createNode`:

```ts
    // a new node has what its image has
    this.installed.set(n, new Set())
```

`execRaw` takes the environment as a fourth parameter, `env = ["HOME=/root"]`, and sends `Env: env`.

`node()` waits for the queue only when no add-on is going on or coming off:

```ts
  private async node(n = 1) {
    // add-ons go on while the learner works: only a start or a reset holds a node back
    if (!this.reconciling) await this.queue
```

The soft reset's per-node function becomes:

```ts
            [...this.nodes].map(async ([n, { id }]) => {
              // the add-ons' resets first, in name order: Docker's needs its daemon, which the profile's spares
              for (const la of a.lp.addons) {
                if (!la.addon.reset || !this.installed.get(n)?.has(la.addon.name)) continue
                const r = await this.execRaw(id, ["sh", "-c", la.addon.reset], 120_000, addonEnv(la))
                if (r.code !== 0) this.log(`Node ${n}: the ${la.addon.title} reset finished with exit ${r.code}`)
              }
              const r = await this.execRaw(id, ["sh", "-c", a.lp.profile.reset], 120_000)
              if (r.code !== 0) this.log(`Node ${n}: reset finished with exit ${r.code}`)
            }),
```

`removeNode` adds `this.installed.delete(n)` after `this.nodeInfo.delete(n)`. `teardown` adds `this.versions.clear()` after `this.active = null`.

The new methods, after `ensureNow`:

```ts
  private profileOf(name: string): LoadedProfile {
    const lp = this.profiles.get(name)
    if (!lp)
      throw new SandboxError(
        `This runner has no "${name}" sandbox. Start it again with "bunx switchyard-runner@latest" to get the current profiles.`,
        "unknown-profile",
      )
    return lp
  }

  /** the profile, once every name is one of its add-ons */
  private checkAddons(profile: string, names: readonly string[]): LoadedProfile {
    const lp = this.profileOf(profile)
    for (const n of names)
      if (!lp.addons.some((a) => a.addon.name === n))
        throw new SandboxError(
          `The ${lp.profile.title} sandbox has no "${n}" add-on. Start the runner again with "bunx switchyard-runner@latest" to get the current add-ons.`,
          "unknown-addon",
        )
    return lp
  }

  /** keep the profile's set, in settings.json as well, and tell every page */
  private setWanted(profile: string, names: readonly string[]) {
    this.wantedSet = dropUnknown({ ...this.wantedSet, [profile]: [...names] }, this.profiles)
    try {
      this.store.save(this.wantedSet)
    } catch (e) {
      // the set holds until the runner stops, and the switches still work
      this.log(`Could not save the add-ons you turned on: ${(e as Error).message}`)
    }
    this.emit("wanted", this.wanted())
    this.publish()
  }

  /**
   * The add-ons the profile should have on. Every page hears the set at once; a running sandbox
   * of the profile then gets it, after any start or reset in progress. Answers once the nodes have it.
   */
  async setAddons(profile: string, names: string[]): Promise<SandboxInfo> {
    this.checkAddons(profile, names)
    for (const n of names) this.failed.delete(n)
    this.setWanted(profile, names)
    return this.serial(async () => {
      await this.reconcileNow()
      return this.info
    })
  }

  /**
   * Bring every node to the wanted set, a step at a time: removals first, then installs, by name
   * and then node. The set is read again before each step, so one asked for meanwhile counts from
   * the next step. An install that fails takes its add-on off again; the first failure is thrown
   * once the nodes match the set.
   */
  private async reconcileNow() {
    const a = this.active
    let step = a && this.nextStep(a)
    if (!a || !step) return
    let failure: SandboxError | undefined
    this.reconciling = true
    try {
      for (; step; step = this.nextStep(a)) {
        const { la, n, remove } = step
        if (remove) {
          await this.removeFrom(la, n)
          continue
        }
        try {
          await this.installOn(la, n)
        } catch (e) {
          // no longer wanted: the steps that follow take it off every node that has it
          const err = this.dropAddon(a.lp.profile.name, la, (e as Error).message)
          failure ??= err
        }
      }
    } finally {
      this.reconciling = false
      this.busy = null
      this.publish()
    }
    if (failure) throw failure
  }

  /** an add-on that would not go on: its error is logged and kept as its status, and it is no longer wanted. Returns the error to throw */
  private dropAddon(profile: string, la: LoadedAddon, why: string): SandboxError {
    this.log(why)
    this.failed.set(la.addon.name, why)
    this.setWanted(profile, (this.wantedSet[profile] ?? []).filter((x) => x !== la.addon.name))
    return new SandboxError(why, "addon-failed")
  }

  /** the next add-on to take off or put on a node, or null when every node has the set */
  private nextStep(a: Active): { la: LoadedAddon; n: number; remove: boolean } | null {
    const want = new Set(this.wantedSet[a.lp.profile.name] ?? [])
    const nodes = [...this.nodes.keys()].sort((x, y) => x - y)
    for (const la of a.lp.addons)
      for (const n of nodes) if (!want.has(la.addon.name) && this.installed.get(n)?.has(la.addon.name)) return { la, n, remove: true }
    for (const la of a.lp.addons)
      for (const n of nodes) if (want.has(la.addon.name) && !this.installed.get(n)?.has(la.addon.name)) return { la, n, remove: false }
    return null
  }

  private mark(n: number, name: string, on: boolean) {
    const set = this.installed.get(n) ?? new Set<string>()
    if (on) set.add(name)
    else set.delete(name)
    this.installed.set(n, set)
  }

  /** an add-on onto one node: the memory it needs, its files, its install with the output in the log, then its ready check */
  private async installOn(la: LoadedAddon, n: number) {
    const id = this.nodes.get(n)?.id
    if (!id) throw new SandboxError(`Node ${n} is not running`)
    const { name, title } = la.addon
    this.busy = { name, node: n, removing: false }
    // marked before it starts, so a failed install's leftovers come off like the rest
    this.mark(n, name, true)
    this.publish()
    this.log(`Installing ${title} on node ${n}`)
    await this.raiseMemory(la.addon.memory)
    if (la.files.length) {
      await this.docker.buffer("PUT", `/containers/${id}/archive?path=/`, { raw: tarFiles(la.files), contentType: "application/x-tar" })
    }
    const r = await this.execStream(id, ["sh", "-ec", installScript(la)], addonEnv(la), 3_600_000)
    if (r.code !== 0) throw new Error(`Installing ${title} on node ${n} failed (exit ${r.code}):\n${r.tail}`)
    const version = await this.waitAddonReady(la, id)
    this.versions.set(name, version)
    this.busy = null
    this.publish()
    this.log(`${title} ready on node ${n} (${version})`)
  }

  /** an add-on off one node: its files, then its remove script. A remove that fails is logged, and the add-on is off */
  private async removeFrom(la: LoadedAddon, n: number) {
    const { name, title } = la.addon
    const id = this.nodes.get(n)?.id
    this.busy = { name, node: n, removing: true }
    this.publish()
    this.log(`Removing ${title} from node ${n}`)
    try {
      if (!id) return
      if (la.files.length) await this.execRaw(id, ["rm", "-f", "--", ...la.files.map((f) => `/${f.name}`)], 30_000)
      const r = await this.execStream(id, ["sh", "-ec", la.addon.remove], addonEnv(la), 1_800_000)
      if (r.code !== 0) this.log(`Removing ${title} from node ${n} finished with exit ${r.code}`)
    } catch (e) {
      this.log(`Could not remove ${title} from node ${n}: ${(e as Error).message}`)
    } finally {
      this.mark(n, name, false)
      this.busy = null
      this.publish()
    }
  }

  /** every node's memory limit up to `need` MiB, live, when it is lower; never down */
  private async raiseMemory(need: number | undefined) {
    const a = this.running
    if (!need || need <= a.memory) return
    for (const { id } of this.nodes.values()) {
      await this.docker.json("POST", `/containers/${id}/update`, { body: { Memory: need * 1024 * 1024, MemorySwap: need * 1024 * 1024 * 2 } })
    }
    a.memory = need
    this.log(`Each node now has ${need} MiB of memory`)
  }

  /** an add-on's ready check until it passes, as a node's own is; what it printed is the add-on's version */
  private async waitAddonReady(la: LoadedAddon, id: string): Promise<string> {
    const { ready, title } = la.addon
    const until = Date.now() + ready.timeout * 1000
    let last = ""
    while (Date.now() < until) {
      const r = await this.execRaw(id, ["sh", "-c", ready.run], 10_000, addonEnv(la)).catch(() => null)
      if (r?.code === 0) return r.stdout.trim()
      last = (r?.stderr || r?.stdout || "").trim().split("\n").slice(-3).join(" ")
      await sleep(500)
    }
    throw new Error(`${title} did not become ready within ${ready.timeout} s.${last ? ` ${last}` : ""}`)
  }

  /**
   * Run a command on a node with its output going to the log a line at a time, as a build's
   * does: an install can download and compile for many minutes. Returns its exit status and its
   * last five lines.
   */
  private async execStream(container: string, cmd: string[], env: string[], timeoutMs: number) {
    const secs = Math.max(1, Math.ceil(timeoutMs / 1000))
    const ex = await this.docker.json<{ Id: string }>("POST", `/containers/${container}/exec`, {
      body: { AttachStdout: true, AttachStderr: true, Tty: false, WorkingDir: "/root", Env: env, Cmd: ["timeout", "-s", "KILL", String(secs), ...cmd] },
    })
    const res = await this.docker.request("POST", `/exec/${ex.Id}/start`, { body: { Detach: false, Tty: false }, timeoutMs: timeoutMs + 5000 })
    const tail: string[] = []
    const line = (l: string) => {
      this.log(l)
      tail.push(l)
      if (tail.length > 5) tail.shift()
    }
    const stream = streamDemux()
    if (res.body) for await (const chunk of res.body as unknown as AsyncIterable<Uint8Array>) for (const l of stream.push(chunk)) line(l)
    for (const l of stream.rest()) line(l)
    const info = await this.docker.json<{ ExitCode: number }>("GET", `/exec/${ex.Id}/json`)
    return { code: info.ExitCode, tail: tail.join("\n") }
  }

  /** each add-on of the sandbox's profile that is wanted, on a node, or failed, and where it is */
  private addonInfo(): AddonStatus[] | undefined {
    const lp = this.active?.lp ?? (this.lastReq ? this.profiles.get(this.lastReq.profile) : undefined)
    if (!lp) return undefined
    const want = new Set(this.wantedSet[lp.profile.name] ?? [])
    const nodes = [...this.nodes.keys()]
    const out: AddonStatus[] = []
    for (const { addon: x } of lp.addons) {
      const on = nodes.filter((n) => this.installed.get(n)?.has(x.name)).length
      const busy = this.busy?.name === x.name ? this.busy : null
      const error = this.failed.get(x.name)
      if (busy) out.push({ name: x.name, state: busy.removing ? "removing" : "installing", node: busy.node })
      else if (want.has(x.name)) {
        const version = this.versions.get(x.name)
        out.push(nodes.length && on === nodes.length ? { name: x.name, state: "ready", ...(version ? { version } : {}) } : { name: x.name, state: "waiting" })
      } else if (on) out.push({ name: x.name, state: "removing" })
      else if (error) out.push({ name: x.name, state: "failed", error })
    }
    return out
  }
```

- [ ] **Step 7: The server, the runner's entry and verify**

In `apps/runner/src/server.ts`:
- after the `sandbox.on("info", …)` block: `sandbox.on("wanted", (wanted: Record<string, string[]>) => broadcast({ t: "wanted", wanted }))`;
- `welcome` sends `wanted: sandbox.wanted()` after `sandbox`;
- a case after `"reset"`: `case "addons": return void reply(ws, m.id, () => sandbox.setAddons(m.profile, m.addons))`.

In `apps/runner/src/index.ts`:
- line 62 becomes `const dir = configDir()`;
- line 149 becomes `const sandbox = new Sandbox(docker, profiles, overrides, log, fileStore())`;
- import `configDir` and `fileStore` from `./settings`, and drop the `os` import, which nothing else uses.

In `apps/runner/src/verify.ts`:
- line 41 becomes `const tokenFile = path.join(configDir(), "runner.json")`;
- import `configDir` from `./settings`, and drop the `os` import.

- [ ] **Step 8: Run them to see them pass, then the runner's suite**

Run: `bun test apps/runner/src/__tests__/sandbox-addons.test.ts apps/runner/src/__tests__/messages.test.ts apps/runner/src/__tests__/server.test.ts && bun run --cwd apps/runner test`
Expected: PASS. That is 18 new sandbox tests, the new message test and the new server test, and every earlier runner test still passing.

- [ ] **Step 9: Gate, commit, restart the runner**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t5.log
git add packages/kit/src/protocol.ts apps/runner/src
git commit -F <scratch>/msg-t5.txt   # runner: add-ons go on and off running nodes one at a time, and every page hears the set (protocol 4)
```

The site on :5173 now speaks protocol 4. Restart the runner from the checkout so the two match; its start removes the old sandbox's containers.

### Task 6: Snapshots of the add-ons that are on, the image sweep, and `extends` goes

**Files:**
- Create: `apps/runner/src/snapshots.ts`
- Modify: `apps/runner/src/sandbox.ts`, `apps/runner/src/addons.ts`, `apps/runner/src/profiles.ts`
- Modify: `packages/kit/src/profile.ts`, `packages/kit/cli/fs.ts`
- Modify: `apps/runner/src/__tests__/fake-docker.ts`
- Test:
  - `apps/runner/src/__tests__/snapshots.test.ts` (new);
  - `apps/runner/src/__tests__/images.test.ts` (rewritten);
  - `apps/runner/src/__tests__/addons.test.ts` and `apps/runner/src/__tests__/profiles.test.ts`;
  - `packages/kit/src/__tests__/profile.test.ts` and `packages/kit/cli/__tests__/fs.test.ts`.

**Interfaces:**
- Consumes:
  - Task 4: `LoadedAddon`, `ADDON_CACHE`, `addonEnv` and `installScript`.
  - Task 5: `installed`, `versions`, `dropAddon`, `waitAddonReady` and `reconcileNow`; the fake engine's `execs` and `onExec`; `addon-repo.ts`.
- Produces:
  - `snapshots.ts`: `interface Level { addon: LoadedAddon; from: string; tag: string; names: string[] }`, `snapshotOf(lp, names): Level[]` and `snapshotTag(lp, names): string`.
  - `addons.ts`: `cacheSweep(keep: readonly string[], dir?: string): string[]`.
  - The kit: `Profile.base: string`, which is required. `extends` and `profileExtends` go, and `parseProfile(src, file)` refuses a key it does not know.
  - The runner: `LoadedProfile { profile, dir, files, addons, hash }`, without `from` and `parent`, and `profileHash(p, files)`.
  - The fake engine: `history`, `failCommit(ref)`, and `Config.Entrypoint` on the images it commits.

- [ ] **Step 1: Teach the fake engine to keep every container, to refuse a commit, and to keep an image's entrypoint**

In `apps/runner/src/__tests__/fake-docker.ts`, `Image.Config` gains `Entrypoint?: string[]`:

```ts
  Config: { Env: string[]; Volumes: Record<string, object>; Labels: Record<string, string>; Entrypoint?: string[] }
```

Add these fields after `onExec`:

```ts
  /** every container ever created, removed ones too, in order */
  history: Container[] = []
  /** why the engine refuses to commit this image, or null to commit it */
  failCommit: (ref: string) => string | null = () => null
```

In the `/containers/create` route, after `this.containers.set(c.Id, c)`, add `this.history.push(c)`. The commit route becomes:

```ts
    if (method === "POST" && url.pathname === "/commit") {
      const c = this.containers.get(q.get("container") ?? "")
      if (!c) throw new DockerError(404, "No such container")
      const ref = `${q.get("repo")}:${q.get("tag")}`
      const why = this.failCommit(ref)
      if (why) throw new DockerError(500, why)
      const img = this.addImage(ref, body.Labels as Record<string, string>, body.Volumes as Record<string, object>, this.find(c.Image)?.Id)
      img.Config.Env = body.Env as string[]
      img.Config.Entrypoint = body.Entrypoint as string[]
      this.events.push(`commit ${ref}`)
      return json({ Id: img.Id }, 201)
    }
```

- [ ] **Step 2: Write the failing tests**

`apps/runner/src/__tests__/snapshots.test.ts`:

```ts
import { afterEach, expect, it } from "bun:test"

import { imageTag, type LoadedProfile } from "../profiles"
import { snapshotOf, snapshotTag } from "../snapshots"
import { addonRepo, cleanRepos, LINUX, linuxOf } from "./addon-repo"

afterEach(cleanRepos)

const tags = (lp: LoadedProfile, names: string[]) => snapshotOf(lp, names).map((l) => l.tag)

it("gives the profile alone no levels, and its own image", () => {
  const lp = linuxOf(addonRepo())
  expect(snapshotOf(lp, [])).toEqual([])
  expect(snapshotTag(lp, [])).toBe(imageTag(lp))
})

it("puts a level per add-on on the one below, in name order, whatever order they are asked in", () => {
  const lp = linuxOf(addonRepo())
  const levels = snapshotOf(lp, ["rust", "docker"])
  expect(levels.map((l) => [l.addon.addon.name, l.names])).toEqual([
    ["docker", ["docker"]],
    ["rust", ["docker", "rust"]],
  ])
  expect(levels.map((l) => l.from)).toEqual([imageTag(lp), levels[0].tag])
  for (const l of levels) expect(l.tag).toMatch(/^switchyard-sandbox-linux:[0-9a-f]{12}$/)
  expect(snapshotTag(lp, ["rust", "docker"])).toBe(levels[1].tag)
})

it("gives Rust alone a level of its own, apart from Rust on Docker", () => {
  const lp = linuxOf(addonRepo())
  expect(tags(lp, ["rust"])).not.toEqual(tags(lp, ["docker", "rust"]).slice(1))
})

it("changes a level's tag, and the tags above it, with its add-on's hash, and every tag with the profile's", () => {
  const both = ["docker", "rust"]
  const now = tags(linuxOf(addonRepo()), both)
  const rust = tags(linuxOf(addonRepo({ conf: { rust: "rust 2" } })), both)
  const docker = tags(linuxOf(addonRepo({ conf: { docker: "docker 2" } })), both)
  const base = tags(linuxOf(addonRepo({ linux: LINUX.replace("echo linux", "echo linux 2") })), both)
  expect([rust[0] === now[0], rust[1] === now[1]]).toEqual([true, false])
  expect([docker[0] === now[0], docker[1] === now[1]]).toEqual([false, false])
  expect([base[0] === now[0], base[1] === now[1]]).toEqual([false, false])
})
```

Append to `apps/runner/src/__tests__/addons.test.ts`, and add `cacheSweep` to its import from `../addons`:

```ts
it("sweeps the cache folders of add-ons the repo no longer has, and nothing else", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sy-cache-"))
  try {
    for (const d of ["docker/files", "rust", "go/files", "old"]) fs.mkdirSync(path.join(dir, d), { recursive: true })
    fs.writeFileSync(path.join(dir, "notes.txt"), "kept")
    expect(Bun.spawnSync(cacheSweep(["docker", "rust"], dir)).exitCode).toBe(0)
    expect(fs.readdirSync(dir).sort()).toEqual(["docker", "notes.txt", "rust"])
    // a node that never mounted the cache has no folder to sweep
    expect(Bun.spawnSync(cacheSweep([], path.join(dir, "none"))).exitCode).toBe(0)
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
})
```

Replace `apps/runner/src/__tests__/images.test.ts` with:

```ts
import { afterEach, expect, it } from "bun:test"

import type { SandboxInfo } from "@switchyard/kit/protocol"

import { imageTag, type LoadedProfile } from "../profiles"
import { Sandbox, type SandboxError } from "../sandbox"
import { memoryStore, type Wanted } from "../settings"
import { snapshotOf } from "../snapshots"
import { addonRepo, cleanRepos, DIGEST, LINUX, linuxOf } from "./addon-repo"
import { FakeDocker, readTar } from "./fake-docker"

afterEach(cleanRepos)

/** the Docker course's machine: a profile with no add-ons */
const DOCKER = `name: docker
title: Docker Engine
description: The Docker course's machine.
base: docker:dind
prepare: echo docker
entrypoint: [sleep, infinity]
shell: [bash]
ready: { run: echo docker }
reset: "true"
`

function setup(wanted: Wanted = {}, profiles = addonRepo(), docker = new FakeDocker()) {
  const logs: string[] = []
  const sandbox = new Sandbox(docker, profiles, {}, (l) => logs.push(l), memoryStore(wanted))
  return { docker, logs, sandbox, profiles }
}

/** the linux profile's image, then the level of each of these add-ons, in name order */
function tags(profiles: Map<string, LoadedProfile>, names: string[]) {
  const lp = linuxOf(profiles)
  return [imageTag(lp), ...snapshotOf(lp, names).map((l) => l.tag)]
}
const builds = (d: FakeDocker) => d.events.filter((e) => /^(pull|build|commit) /.test(e))
const removed = (d: FakeDocker) => d.events.filter((e) => e.startsWith("rmi "))
const imageOf = (d: FakeDocker, n: number) => d.byName(`switchyard-linux-${n}`)?.Image
/** the error a promise fails with, or null */
const failure = (p: Promise<unknown>) =>
  p.then(
    () => null,
    (e: unknown) => e as SandboxError,
  )

/** every state the sandbox published while `run` ran */
async function watch(sandbox: Sandbox, run: () => Promise<unknown>) {
  const seen: SandboxInfo[] = []
  const on = (i: SandboxInfo) => seen.push(i)
  sandbox.on("info", on)
  try {
    await run()
  } finally {
    sandbox.off("info", on)
  }
  return seen
}
const stages = (i: SandboxInfo | undefined) => i?.setup?.map((s) => `${s.id} | ${s.label} | ${s.state}`)

it("pulls the base image by its digest, then builds the profile's image", async () => {
  const { docker, sandbox, profiles } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(builds(docker)).toEqual([`pull ubuntu@${DIGEST}`, `build ubuntu@${DIGEST}`, `commit ${tags(profiles, [])[0]}`])
  expect(sandbox.info.phase).toBe("ready")
})

it("commits the profile's image with its entrypoint, its volumes and labels that name no add-ons", async () => {
  const { docker, sandbox, profiles } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const img = docker.find(tags(profiles, [])[0])
  expect(img?.Config.Entrypoint).toEqual(["sleep", "infinity"])
  expect(img?.Config.Volumes).toEqual({ "/var/lib/docker": {} })
  expect(img?.Config.Labels).toEqual({ "dev.switchyard": "image", "dev.switchyard.profile": "linux", "dev.switchyard.addons": "" })
})

it("builds a level for each add-on that is on, in name order, each on the one below, and starts the nodes on the top one", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["rust", "docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const [base, withDocker, withBoth] = tags(profiles, ["docker", "rust"])
  expect(builds(docker)).toEqual([
    `pull ubuntu@${DIGEST}`,
    `build ubuntu@${DIGEST}`,
    `commit ${base}`,
    `build ${base}`,
    `commit ${withDocker}`,
    `build ${withDocker}`,
    `commit ${withBoth}`,
  ])
  expect(imageOf(docker, 1)).toBe(withBoth)
})

it("builds a level from the add-on's files and install, with its cache and environment, and commits none of the build's settings", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker", "rust"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const [base, withDocker, withBoth] = tags(profiles, ["docker", "rust"])
  const builder = docker.history.find((c) => c.Labels["dev.switchyard"] === "builder" && c.Image === base)
  if (!builder) throw new Error("the Docker level was not built")
  expect(builder.body.Entrypoint).toEqual(["sh", "-ec"])
  expect((builder.body.Cmd as string[])[0]).toContain("echo install-docker")
  expect(builder.body.Env).toContain("SANDBOX_CACHE=/var/cache/switchyard/docker")
  expect((builder.body.HostConfig as { Mounts: object[] }).Mounts).toEqual([{ Type: "volume", Source: "switchyard-addons", Target: "/var/cache/switchyard" }])
  expect(builder.archives.flatMap((a) => readTar(a)).map((f) => f.name)).toEqual(["etc/docker.conf"])
  // what a node runs: the profile's entrypoint, environment and volumes, none of the build's
  const img = docker.find(withDocker)
  expect(img?.Config.Entrypoint).toEqual(["sleep", "infinity"])
  expect(img?.Config.Env).toEqual(["PATH=/usr/bin:/bin"])
  expect(img?.Config.Volumes).toEqual({ "/var/lib/docker": {} })
  expect(img?.Config.Labels).toEqual({ "dev.switchyard": "image", "dev.switchyard.profile": "linux", "dev.switchyard.addons": "docker" })
  expect(docker.find(withBoth)?.Config.Labels["dev.switchyard.addons"]).toBe("docker,rust")
  // the build containers go, with their anonymous volumes
  expect([...docker.containers.values()].filter((c) => c.Labels["dev.switchyard"] === "builder")).toEqual([])
})

it("starts from a snapshot that is there without building or installing, once its add-ons' ready checks pass", async () => {
  const { docker, sandbox } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.destroy()
  docker.events = []
  docker.execs.length = 0
  const info = await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(builds(docker)).toEqual([])
  const cmds = docker.execs.map((e) => e.Cmd.join(" "))
  expect(cmds.some((c) => c.includes("echo ready-docker"))).toBe(true)
  expect(cmds.some((c) => c.includes("echo install-docker"))).toBe(false)
  expect(info.addons).toEqual([{ name: "docker", state: "ready", version: "1.0" }])
})

it("builds only the levels above the highest one that is there", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.setAddons("linux", ["docker", "rust"])
  await sandbox.destroy()
  docker.events = []
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const [, withDocker, withBoth] = tags(profiles, ["docker", "rust"])
  expect(builds(docker)).toEqual([`build ${withDocker}`, `commit ${withBoth}`])
})

it("recreates a sandbox from the snapshot of what is on then", async () => {
  const { docker, sandbox, profiles } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.setAddons("linux", ["rust"])
  docker.events = []
  await sandbox.reset("hard")
  const [base, withRust] = tags(profiles, ["rust"])
  expect(builds(docker)).toEqual([`build ${base}`, `commit ${withRust}`])
  expect(imageOf(docker, 1)).toBe(withRust)
  expect(sandbox.info.addons).toEqual([{ name: "rust", state: "ready", version: "1.0" }])
})

it("a level whose commit the engine refuses fails the start and drops the add-on", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker", "rust"] })
  const [, withDocker, withBoth] = tags(profiles, ["docker", "rust"])
  docker.failCommit = (ref) => (ref === withBoth ? "write /var/lib/docker/overlay2: no space left on device" : null)
  const err = await failure(sandbox.ensure({ profile: "linux", nodes: 1 }))
  const why = "Adding Rust to the Linux image failed: write /var/lib/docker/overlay2: no space left on device"
  expect(err?.code).toBe("addon-failed")
  expect(err?.message).toBe(why)
  expect(sandbox.info.phase).toBe("error")
  expect(sandbox.wanted()).toEqual({ linux: ["docker"] })
  expect(sandbox.info.addons).toEqual([
    { name: "docker", state: "waiting" },
    { name: "rust", state: "failed", error: why },
  ])
  // Try again: the machine starts without it, on the level that was built
  docker.failCommit = () => null
  docker.events = []
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(builds(docker)).toEqual([])
  expect(imageOf(docker, 1)).toBe(withDocker)
})

it("a level whose install fails names the add-on, marks its stage and drops it", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker"] })
  docker.exitFor = (image) => (image === tags(profiles, [])[0] ? 1 : 0)
  const err = await failure(sandbox.ensure({ profile: "linux", nodes: 1 }))
  expect(err?.code).toBe("addon-failed")
  expect(err?.message).toBe("Adding Docker to the Linux image failed (exit 1):\nE: failed")
  expect(stages(sandbox.info)).toEqual([
    "pull | Download ubuntu:26.04 | done",
    "build:linux | Build the Linux image | done",
    "addon:docker | Add Docker to the Linux image | failed",
    "node:1 | Start node 1 | waiting",
  ])
  expect(sandbox.wanted()).toEqual({})
})

it("a failed build of the profile's image keeps the add-ons wanted, and leaves the stages after it waiting", async () => {
  const { docker, sandbox } = setup({ linux: ["docker"] })
  docker.exitFor = (image) => (image === `ubuntu@${DIGEST}` ? 1 : 0)
  await expect(sandbox.ensure({ profile: "linux", nodes: 1 })).rejects.toThrow("Preparing the Linux image failed (exit 1):\nE: failed")
  expect(sandbox.info.phase).toBe("error")
  expect(stages(sandbox.info)).toEqual([
    "pull | Download ubuntu:26.04 | done",
    "build:linux | Build the Linux image | failed",
    "addon:docker | Add Docker to the Linux image | waiting",
    "node:1 | Start node 1 | waiting",
  ])
  expect(sandbox.wanted()).toEqual({ linux: ["docker"] })
})

it("fails a start whose snapshot has an add-on that never gets ready, and starts without it the next time", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker"] })
  docker.onExec = (e) => (e.Cmd.join(" ").includes("echo ready-docker") ? { out: "Cannot connect to the Docker daemon\n", code: 1 } : {})
  const err = await failure(sandbox.ensure({ profile: "linux", nodes: 1 }))
  expect(err?.code).toBe("addon-failed")
  expect(err?.message).toBe("Docker did not become ready within 1 s. Cannot connect to the Docker daemon")
  expect(sandbox.wanted()).toEqual({})
  docker.onExec = () => ({})
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(imageOf(docker, 1)).toBe(tags(profiles, [])[0])
})

it("takes an add-on turned off since the start off each node the sandbox grows by", async () => {
  const { docker, sandbox } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.setAddons("linux", [])
  docker.execs.length = 0
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  const node2 = docker.execs.filter((e) => docker.containers.get(e.container)?.name === "switchyard-linux-2").map((e) => e.Cmd.join(" "))
  expect(node2.some((c) => c.includes("echo remove-docker"))).toBe(true)
  expect(sandbox.info.addons).toEqual([])
})

it("drops an add-on that never gets ready on a node the sandbox grows by, and takes it off the nodes that stay", async () => {
  const { docker, sandbox } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  docker.execs.length = 0
  docker.onExec = (e) =>
    e.Cmd.join(" ").includes("echo ready-docker") && docker.containers.get(e.container)?.name === "switchyard-linux-2"
      ? { out: "Cannot connect to the Docker daemon\n", code: 1 }
      : {}
  const err = await failure(sandbox.ensure({ profile: "linux", nodes: 2 }))
  expect(err?.code).toBe("addon-failed")
  expect(docker.byName("switchyard-linux-2")).toBeUndefined()
  const node1 = docker.execs.filter((e) => docker.containers.get(e.container)?.name === "switchyard-linux-1").map((e) => e.Cmd.join(" "))
  expect(node1.some((c) => c.includes("echo remove-docker"))).toBe(true)
  expect(sandbox.wanted()).toEqual({})
  expect(sandbox.info.phase).toBe("ready")
})

it("rebuilds the profile's image and its levels when the profile changes, and removes the old ones, the top first", async () => {
  const first = setup({ linux: ["docker"] })
  await first.sandbox.ensure({ profile: "linux", nodes: 1 })
  await first.sandbox.destroy()
  const old = tags(first.profiles, ["docker"])
  const next = setup({ linux: ["docker"] }, addonRepo({ linux: LINUX.replace("echo linux", "echo linux 2") }), first.docker)
  first.docker.events = []
  await next.sandbox.ensure({ profile: "linux", nodes: 1 })
  const now = tags(next.profiles, ["docker"])
  expect(builds(first.docker)).toEqual([`build ubuntu@${DIGEST}`, `commit ${now[0]}`, `build ${now[0]}`, `commit ${now[1]}`])
  expect(removed(first.docker)).toEqual([`rmi ${old[1]}`, `rmi ${old[0]}`])
})

it("keeps each profile's image and the levels of the add-ons that are on, and removes every other sandbox image", async () => {
  const profiles = addonRepo({ others: { docker: DOCKER } })
  const { docker, sandbox } = setup({ linux: ["rust"] }, profiles)
  const course = profiles.get("docker")
  if (!course) throw new Error("the docker profile is missing")
  docker.addImage(imageTag(course), { "dev.switchyard": "image", "dev.switchyard.profile": "docker" })
  // the Debian Rust image, whose profile the repo no longer has, and a snapshot of a set that is not on
  docker.addImage("switchyard-sandbox-rust:576b6f8c8afa", { "dev.switchyard": "image", "dev.switchyard.profile": "rust" })
  docker.addImage("switchyard-sandbox-linux:0123456789ab", { "dev.switchyard": "image", "dev.switchyard.profile": "linux", "dev.switchyard.addons": "docker" })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(removed(docker).sort()).toEqual(["rmi switchyard-sandbox-linux:0123456789ab", "rmi switchyard-sandbox-rust:576b6f8c8afa"])
  for (const t of [imageTag(course), ...tags(profiles, ["rust"])]) expect(docker.find(t)).toBeDefined()
})

it("sweeps when the runner starts, and not when an add-on is turned on or off", async () => {
  const { docker, sandbox, profiles } = setup({ linux: ["docker"] })
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.setAddons("linux", ["rust"])
  expect(removed(docker)).toEqual([])
  await sandbox.destroy()
  const [base, withDocker] = tags(profiles, ["docker"])
  await setup({ linux: ["rust"] }, profiles, docker).sandbox.removeStale()
  expect(removed(docker)).toEqual([`rmi ${withDocker}`])
  expect(docker.find(base)).toBeDefined()
})

it("sweeps the add-ons' cache in node 1 after a start, keeping the folder of every add-on the repo has", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  const sweeps = docker.execs.filter((e) => e.Cmd.includes("/var/cache/switchyard"))
  expect(sweeps.map((e) => docker.containers.get(e.container)?.name)).toEqual(["switchyard-linux-1"])
  expect(sweeps[0]?.Cmd.slice(-3)).toEqual(["/var/cache/switchyard", "docker", "rust"])
})

it("gives node 1 the editor's port on 127.0.0.1 and a new token, in a file only root reads", async () => {
  const { docker, logs, sandbox } = setup({}, addonRepo({ linux: `${LINUX}editor: { port: 8090 }\n` }))
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  const editor = sandbox.info.editor
  if (!editor) throw new Error("the sandbox has no editor")
  expect(editor.token).toMatch(/^[A-Za-z0-9_-]{32}$/)
  const node1 = docker.byName("switchyard-linux-1")
  const node2 = docker.byName("switchyard-linux-2")
  if (!node1 || !node2) throw new Error("the sandbox has no second node")
  expect(node1.archives.flatMap((a) => readTar(a))).toEqual([{ name: "etc/switchyard/editor-token", mode: 0o600, content: editor.token }])
  expect((node1.body.HostConfig as { PortBindings: object }).PortBindings).toEqual({ "8090/tcp": [{ HostIp: "127.0.0.1", HostPort: String(editor.port) }] })
  // never in the environment, the container's settings or the log
  expect(JSON.stringify(node1.body)).not.toContain(editor.token)
  expect(logs.join("\n")).not.toContain(editor.token)
  expect(node2.archives).toEqual([])
  expect((node2.body.HostConfig as { PortBindings: object }).PortBindings).toEqual({})
  // a recreated sandbox refuses the old address
  await sandbox.reset("hard")
  expect(sandbox.info.editor?.token).toMatch(/^[A-Za-z0-9_-]{32}$/)
  expect(sandbox.info.editor?.token).not.toBe(editor.token)
  await sandbox.destroy()
})

it("reports a first start as stages with their times, a level per add-on among them, and never says stopped on the way", async () => {
  const { sandbox } = setup({ linux: ["docker", "rust"] })
  const seen = await watch(sandbox, () => sandbox.ensure({ profile: "linux", nodes: 1 }))
  const last = seen.at(-1)
  expect(last?.phase).toBe("ready")
  expect(stages(last)).toEqual([
    "pull | Download ubuntu:26.04 | done",
    "build:linux | Build the Linux image | done",
    "addon:docker | Add Docker to the Linux image | done",
    "addon:rust | Add Rust to the Linux image | done",
    "node:1 | Start node 1 | done",
  ])
  for (const s of last?.setup ?? []) expect(s.endedAt).toBeGreaterThanOrEqual(s.startedAt ?? Number.NaN)
  // each stage was the active one, in turn, and said so as the sandbox's message
  const labels = ["Download ubuntu:26.04", "Build the Linux image", "Add Docker to the Linux image", "Add Rust to the Linux image", "Start node 1"]
  const active = seen.flatMap((i) => i.setup?.filter((s) => s.state === "active").map((s) => s.label) ?? [])
  expect([...new Set(active)]).toEqual(labels)
  expect([...new Set(seen.slice(0, -1).map((i) => i.message))]).toEqual(labels)
  expect([...new Set(seen.slice(0, -1).map((i) => i.phase))]).toEqual(["building", "starting"])
})

it("lists only the stages a start needs", async () => {
  const { sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.destroy()
  expect(sandbox.info.setup).toBeUndefined()
  await sandbox.setAddons("linux", ["rust"])
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(stages(sandbox.info)).toEqual(["addon:rust | Add Rust to the Linux image | done", "node:1 | Start node 1 | done"])
})

it("lists only the new nodes when a running sandbox grows", async () => {
  const { sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.ensure({ profile: "linux", nodes: 3 })
  expect(stages(sandbox.info)).toEqual(["node:2 | Start node 2 | done", "node:3 | Start node 3 | done"])
  await sandbox.destroy()
})

it("goes from resetting straight to a recreate's stages, never through stopped", async () => {
  const { sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  const seen = await watch(sandbox, () => sandbox.reset("hard"))
  expect(seen.map((i) => i.phase)).not.toContain("stopped")
  expect(seen[0]?.phase).toBe("resetting")
  expect(stages(seen.at(-1))).toEqual(["node:1 | Start node 1 | done"])
  await sandbox.destroy()
})

it("tells whoever listens for log every line it prints, the builds' output among them, so a page can show the build", async () => {
  const { logs, sandbox } = setup({ linux: ["docker"] })
  const heard: string[] = []
  sandbox.on("log", (l: string) => heard.push(l))
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  expect(heard).toEqual(logs)
  expect(heard).toContain("Preparing the Linux sandbox image")
  expect(heard).toContain("Adding Docker to the Linux image")
  // what FakeDocker's builds print
  expect(heard).toContain("step")
})
```

In `packages/kit/src/__tests__/profile.test.ts`:
- The import becomes `import { parsePorts, parseProfile } from "../profile"`.
- Delete everything from `const LINUX = ` down to the end of `describe("extends", …)`, and put this in its place:

```ts
describe("keys", () => {
  it("refuses a key it does not know, such as extends, which add-ons replaced", () => {
    expect(() => parseProfile(`${base}extends: linux\n`, "p.yaml")).toThrow('unknown key "extends"')
    expect(() => parseProfile(`${base}addons: [rust]\n`, "p.yaml")).toThrow('unknown key "addons"')
  })
})
```

In `packages/kit/cli/__tests__/fs.test.ts`:
- Delete the `LAYER` helper and the three tests of `extends`: "parses a profile after the one it extends", "refuses a chain that loops" and "refuses a parent that is not in sandboxes/".
- Add this test in their place, in `describe("readProfiles")`:

```ts
  it("reads every profile in sandboxes/, sorted by name", () => {
    const got = readProfiles(repo({ zbase: BASE("zbase"), abase: BASE("abase") }))
    expect([...got.keys()]).toEqual(["abase", "zbase"])
    expect(got.get("abase")).toMatchObject({ base: "ubuntu:26.04", nodes: { default: 1, max: 3 }, shell: ["bash"], addons: [] })
  })
```

In `apps/runner/src/__tests__/profiles.test.ts`:
- The imports become:

```ts
import { expect, it } from "bun:test"
import path from "node:path"

import { findProfileRoot, findRoot } from "@switchyard/kit/fs"
import { type LoadedProfile, loadProfiles, profileHash } from "../profiles"
```

- Every `profileHash(…, d.from)` loses its last argument, in "hashes the recipe and the files" and in "hashes the volumes a profile keeps".
- Delete `let tmp`, its `afterEach`, `load`, `BASE`, `LAYER`, and the test "builds a layer on its base's image, so a change to the base changes the layer's tag". `get` stays.
- The linux test's first lines become:

```ts
it("loads the linux base: Ubuntu by its digest, privileged with its own Docker on a volume, VS Code in node 1", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const p = l.profile
  expect(p.base).toBe("ubuntu:26.04@sha256:f144425ff09be612d6d9ad965196e9cdc23dae1f42110a8a11a3e9a8198759f7")
  expect(p.entrypoint).toEqual(["/usr/local/bin/sandbox-dockerd", "supervise"])
```

- [ ] **Step 3: Run them to see them fail**

Run: `bun test apps/runner/src/__tests__/snapshots.test.ts apps/runner/src/__tests__/images.test.ts apps/runner/src/__tests__/addons.test.ts apps/runner/src/__tests__/profiles.test.ts packages/kit/src/__tests__/profile.test.ts packages/kit/cli/__tests__/fs.test.ts`

Expected: FAIL.
- `snapshots.test.ts` and `images.test.ts` cannot find `../snapshots`.
- `addons.test.ts` has no export named `cacheSweep`.
- "hashes the recipe and the files" fails: `profileHash` takes the base from its missing third argument.
- The kit's keys test fails: the parser answers `a profile has "base" or "extends", not both`, and takes `addons` without a word.
- The new `fs.test.ts` test passes already. It pins the order that Step 4's flat loop must keep.

- [ ] **Step 4: The kit: `base` is required and `extends` goes**

In `packages/kit/src/profile.ts`, the header comment's second paragraph goes, and the comment ends: `What a course adds to a profile's machine is an add-on beside it (addon.ts).` In `Profile`, `extends` goes and `base` becomes:

```ts
  /** the image the profile starts from, pinned by digest */
  base: string
```

`profileExtends` goes. Add the known keys after `whole`:

```ts
const KEYS = new Set([
  "name",
  "title",
  "description",
  "base",
  "prepare",
  "files",
  "entrypoint",
  "privileged",
  "shell",
  "workdir",
  "resources",
  "nodes",
  "ports",
  "volumes",
  "editor",
  "ready",
  "reset",
  "stop",
  "mirror",
  "services",
])
```

`parseProfile` becomes:

```ts
/** Parse a profile.yaml */
export function parseProfile(src: string, file: string): Profile {
  const o = yamlAt(src, file, 1)
  for (const k of Object.keys(o)) if (!KEYS.has(k)) throw new ContentError(file, null, `unknown key "${k}"`)
  const name = str(o, "name", file, null)
  if (!/^[a-z][a-z0-9-]*$/.test(name)) throw new ContentError(file, null, `name "${name}" must be lowercase letters, digits and dashes`)
  if (list(o, "services").length) throw new ContentError(file, null, "services are not supported yet")
  const res = (o.resources ?? {}) as Obj
  const nodes = (o.nodes ?? {}) as Obj
  const ready = (o.ready ?? {}) as Obj
  const n = {
    default: num(nodes, "default", file, 1, whole(1, MAX_NODES), `a whole number from 1 to ${MAX_NODES}`),
    max: num(nodes, "max", file, 1, whole(1, MAX_NODES), `a whole number from 1 to ${MAX_NODES}`),
  }
  if (n.default > n.max) throw new ContentError(file, null, `nodes.default (${n.default}) is above nodes.max (${n.max})`)
  const ports = portsOf(o, file)
  const editor = o.editor === undefined ? undefined : editorOf(o, file)
  if (editor && ports.includes(editor.port)) throw new ContentError(file, null, `"editor.port" ${editor.port} is also in "ports"`)
  return {
    name,
    title: str(o, "title", file, null),
    description: str(o, "description", file, null),
    base: str(o, "base", file, null),
    prepare: str(o, "prepare", file, null, false),
    files: str(o, "files", file, null, false) || undefined,
    entrypoint: strings(o, "entrypoint", file),
    privileged: o.privileged === true,
    shell: strings(o, "shell", file),
    workdir: str(o, "workdir", file, null, false) || "/root",
    resources: {
      memory: num(res, "memory", file, 2048, whole(128, 65536), "a whole number of MiB from 128 to 65536"),
      cpus: num(res, "cpus", file, 2, (x) => x > 0 && x <= 64, "a number of CPUs from 0 to 64"),
    },
    nodes: n,
    ports,
    volumes: volumesOf(o, file),
    ...(editor ? { editor } : {}),
    ready: {
      run: str(ready, "run", file, null),
      timeout: num(ready, "timeout", file, 60, whole(1, 600), "a whole number of seconds from 1 to 600"),
    },
    reset: str(o, "reset", file, null),
    stop: str(o, "stop", file, null, false) || undefined,
    mirror: o.mirror === true,
  }
}
```

In `packages/kit/cli/fs.ts`, the import becomes `import { type Profile, parseProfile } from "../src/profile"`, and `readProfiles` becomes a flat loop:

```ts
/** Every profile in `sandboxes/`, keyed by name and sorted by it, each with its add-ons */
export function readProfiles(root: string): Map<string, ProfileEntry> {
  const base = path.join(root, "sandboxes")
  const out = new Map<string, ProfileEntry>()
  const folders = fs.existsSync(base) ? fs.readdirSync(base, { withFileTypes: true }) : []
  for (const d of folders.sort((a, b) => (a.name < b.name ? -1 : 1))) {
    const file = path.join(base, d.name, "profile.yaml")
    if (!d.isDirectory() || !fs.existsSync(file)) continue
    const rel = path.relative(root, file)
    const p = parseProfile(fs.readFileSync(file, "utf8"), rel)
    if (p.name !== d.name) throw new Error(`${rel}: name "${p.name}" must match its folder "${d.name}"`)
    const dir = path.join(base, d.name)
    out.set(p.name, { ...p, dir, addons: readAddons(root, dir) })
  }
  // a page names an add-on without its profile in places, such as a lesson's link, so a name means one add-on
  const owner = new Map<string, string>()
  for (const p of out.values())
    for (const a of p.addons) {
      const other = owner.get(a.name)
      if (other) throw new Error(`${path.relative(root, path.join(a.dir, "addon.yaml"))}: the add-on name "${a.name}" is taken by the ${other} profile's`)
      owner.set(a.name, p.name)
    }
  return out
}
```

- [ ] **Step 5: The runner's profiles have no parents**

In `apps/runner/src/profiles.ts`:
- The header comment says: `The sandbox profiles in this repo, with the files each one copies into its image, its add-ons, and a hash of the whole recipe.`
- The imports from the kit become `import { type AddonEntry, readProfiles } from "@switchyard/kit/fs"`.
- `LoadedProfile` loses `from` and `parent`:

```ts
export interface LoadedProfile {
  profile: Profile
  dir: string
  files: ProfileFile[]
  /** the profile's add-ons, sorted by name */
  addons: LoadedAddon[]
  hash: string
}
```

- `profileHash` hashes the base where it hashed `from`, which was the same string for a profile without a parent. So the linux image keeps its tag:

```ts
/** sha256 over the base image, prepare, entrypoint, volumes and every file (sorted by name); first 12 hex chars */
export function profileHash(p: Profile, files: ProfileFile[]): string {
  const h = crypto.createHash("sha256")
  h.update(`${p.base}\0${p.prepare}\0${JSON.stringify(p.entrypoint)}\0`)
```

  The rest of the function stays.
- `loadProfiles` becomes:

```ts
/** the repo's profiles, each with its files, its add-ons and its hash */
export function loadProfiles(root: string): Map<string, LoadedProfile> {
  const out = new Map<string, LoadedProfile>()
  for (const [name, { dir, addons: entries, ...profile }] of readProfiles(root)) {
    const files = profile.files ? readFiles(path.resolve(dir, profile.files)) : []
    const addons = entries.map((e) => loadAddon(profile.name, e))
    checkOverlap({ name: profile.name, files }, addons)
    out.set(name, { profile, dir, files, addons, hash: profileHash(profile, files) })
  }
  return out
}
```

- [ ] **Step 6: Snapshot levels, and the cache sweep**

`apps/runner/src/snapshots.ts`:

```ts
/**
 * Snapshots: the image a start runs is the profile's image with the add-ons that are on, one
 * image level per add-on, in name order, each built on the one below. A level's tag hashes the
 * image below it and its add-on's hash, so a change to the profile or to an add-on rebuilds that
 * level and every one above it, and Rust alone is a level of its own, apart from Rust on Docker.
 */
import crypto from "node:crypto"

import type { LoadedAddon } from "./addons"
import { imageTag, type LoadedProfile } from "./profiles"

export interface Level {
  addon: LoadedAddon
  /** the image it is built on: the profile's, or the level below */
  from: string
  tag: string
  /** the add-ons in it, this one included, in name order */
  names: string[]
}

/** the levels of the snapshot with these add-ons on, the lowest first; none for the profile alone */
export function snapshotOf(lp: LoadedProfile, names: readonly string[]): Level[] {
  const levels: Level[] = []
  let from = imageTag(lp)
  for (const la of lp.addons) {
    if (!names.includes(la.addon.name)) continue
    const hash = crypto.createHash("sha256").update(`${from}\0${la.addon.name}\0${la.hash}`).digest("hex").slice(0, 12)
    const tag = `switchyard-sandbox-${lp.profile.name}:${hash}`
    levels.push({ addon: la, from, tag, names: [...(levels.at(-1)?.names ?? []), la.addon.name] })
    from = tag
  }
  return levels
}

/** the image a start with these add-ons on runs */
export const snapshotTag = (lp: LoadedProfile, names: readonly string[]) => snapshotOf(lp, names).at(-1)?.tag ?? imageTag(lp)
```

Append to `apps/runner/src/addons.ts`:

```ts
/**
 * The command that deletes, in a node, the cache folders of add-ons the repo no longer has: the
 * volume outlives them, and nothing else would. The folders of the add-ons in `keep` stay.
 */
export function cacheSweep(keep: readonly string[], dir = ADDON_CACHE.path): string[] {
  const script = 'cd "$1" 2>/dev/null || exit 0; shift; for d in *; do [ -d "$d" ] || continue; case " $* " in *" $d "*) ;; *) rm -rf -- "$d" ;; esac; done'
  return ["sh", "-c", script, "sh", dir, ...keep]
}
```

- [ ] **Step 7: The sandbox builds snapshots and sweeps the images no start needs**

In `apps/runner/src/sandbox.ts`, the imports from the runner's own modules become:

```ts
import { ADDON_CACHE, addonEnv, cacheSweep, installScript, type LoadedAddon } from "./addons"
import { type Docker, DockerError, demux, imageRef, pullParams, type RawStream, refName, streamDemux, tarFiles } from "./docker"
import { editorHostPort, newEditorToken, portFree } from "./editor"
import { imageTag, type LoadedProfile, type ProfileFile } from "./profiles"
import { dropUnknown, memoryStore, type Wanted, type WantedStore } from "./settings"
import { type Level, snapshotOf, snapshotTag } from "./snapshots"
```

`Active` gains, after `image`:

```ts
  /** the add-ons in the image the nodes start from, in name order */
  addons: string[]
```

`ImagePlan` and its comment are replaced by:

```ts
/**
 * what a start must do before its nodes can run: the base image to pull, if any; whether to build
 * the profile's image; the add-on levels to build on it; and the add-ons the image will hold
 */
type ImagePlan = { pull: string | null; base: boolean; levels: Level[]; names: string[] }

/** a build container's recipe: the image below, what runs with which cache, and the image it becomes */
interface BuildSpec {
  from: string
  tag: string
  /** the add-ons the image holds */
  names: readonly string[]
  script: string
  env: string[]
  cache: { volume: string; path: string }
  files: ProfileFile[]
}
```

`removeStale`'s comment becomes `remove nodes, builders, caches and networks left behind by earlier runs, and the images no start needs`, and it ends with `await this.sweepImages()`.

In `ensureNow`:
- the plan asks for the wanted add-ons: `const plan = fresh ? await this.planImage(lp, this.wantedSet[p.name] ?? []) : null`;
- the stages before the nodes' become:

```ts
        ...(plan?.pull ? [waiting("pull", `Download ${refName(plan.pull)}`)] : []),
        ...(plan?.base ? [waiting(`build:${p.name}`, `Build the ${p.title} image`)] : []),
        ...(plan?.levels ?? []).map(({ addon: { addon: x } }) => waiting(`addon:${x.name}`, `Add ${x.title} to the ${p.title} image`)),
```

- in the `if (plan)` block, the `this.active` literal gains `addons: plan.names` after `image`;
- after the `for` loop that starts the nodes, before `this.endStages()`:

```ts
      // the add-ons' cache outlives them: the folders of ones the repo no longer has go
      const first = this.nodes.get(1)
      if (plan && lp.addons.length && first) {
        const keep = [...this.profiles.values()].flatMap((x) => x.addons.map((y) => y.addon.name))
        await this.execRaw(first.id, cacheSweep(keep), 60_000).catch(() => {})
      }
```

- the `catch` becomes:

```ts
    } catch (e) {
      this.endStages(true)
      // a failed first start leaves nothing behind; a failed scale-up keeps the nodes that work, with the add-ons wanted now
      if (fresh) await this.teardown()
      else {
        for (const n of added) await this.removeNode(n)
        await this.reconcileNow().catch(() => {})
      }
      this.publish(fresh ? { phase: "error", message: (e as Error).message } : {})
      throw e
    }
```

Replace `planImage`, `prepareImage`, `build` and `removeOldImages` with:

```ts
  /**
   * What a start of the profile with these add-ons on needs that this machine does not have: the
   * levels above the highest one it has, and the profile's image when it has none of them. Only
   * the base image is ever pulled.
   */
  private async planImage(lp: LoadedProfile, names: readonly string[]): Promise<ImagePlan> {
    const all = snapshotOf(lp, names)
    let have = all.length
    while (have > 0 && !(await this.hasImage(all[have - 1].tag))) have--
    const base = have === 0 && !(await this.hasImage(imageTag(lp)))
    const pull = base && !(await this.hasImage(imageRef(lp.profile.base))) ? lp.profile.base : null
    return { pull, base, levels: all.slice(have), names: all.at(-1)?.names ?? [] }
  }

  /** pull and build what the plan says, the profile's image first and then each level, and return the image the nodes run */
  private async prepareImage(lp: LoadedProfile, plan: ImagePlan) {
    if (plan.pull) {
      this.stage("pull", "building")
      await this.pullBase(plan.pull)
    }
    if (plan.base) {
      this.stage(`build:${lp.profile.name}`, "building")
      await this.build(lp)
    }
    for (const level of plan.levels) {
      this.stage(`addon:${level.addon.addon.name}`, "building")
      await this.buildLevel(lp, level)
    }
    const image = snapshotTag(lp, plan.names)
    if (plan.base || plan.levels.length) await this.sweepImages(image)
    return image
  }

  /** the profile's own image, on its base image */
  private async build(lp: LoadedProfile) {
    const p = lp.profile
    this.log(`Preparing the ${p.title} sandbox image`)
    const r = await this.buildImage(lp, {
      from: imageRef(p.base),
      tag: imageTag(lp),
      names: [],
      script: p.prepare,
      env: [`SWITCHYARD_CACHE=${BUILD_CACHE.path}`],
      cache: BUILD_CACHE,
      files: lp.files,
    })
    if (r) throw new Error(`Preparing the ${p.title} image failed (exit ${r.code}):\n${r.tail}`)
  }

  /**
   * One snapshot level: the add-on's install on the level below. A level that fails, for its
   * script or for the engine, fails the start, and the add-on is no longer wanted and keeps the
   * error, so that the next start runs without it.
   */
  private async buildLevel(lp: LoadedProfile, level: Level) {
    const la = level.addon
    const what = `Adding ${la.addon.title} to the ${lp.profile.title} image`
    this.log(what)
    let why: string
    try {
      const r = await this.buildImage(lp, {
        from: level.from,
        tag: level.tag,
        names: level.names,
        script: installScript(la),
        env: addonEnv(la),
        cache: ADDON_CACHE,
        files: la.files,
      })
      if (!r) return
      why = `${what} failed (exit ${r.code}):\n${r.tail}`
    } catch (e) {
      // the engine's own failure, such as a commit it refuses or a full disk
      why = `${what} failed: ${(e as Error).message}`
    }
    throw this.dropAddon(lp.profile.name, la, why)
  }

  /**
   * Build one of the profile's images: a container of the image below runs `script` with a cache
   * mounted and its output in the log, and is committed with the profile's entrypoint and volumes
   * and the add-ons it holds. Answers null once the image is committed, or the script's exit
   * status and last lines when it failed. The container goes either way, with its anonymous volumes.
   */
  private async buildImage(lp: LoadedProfile, b: BuildSpec): Promise<{ code: number; tail: string } | null> {
    const p = lp.profile
    const below = await this.docker.json<{ Config: { Env?: string[]; Volumes?: Record<string, object> } }>("GET", `/images/${encodeURIComponent(b.from)}/json`)
    await this.docker.json("POST", "/volumes/create", { body: { Name: b.cache.volume, Labels: { [LABEL]: "cache" } } })
    const tmp = await this.docker.json<{ Id: string }>("POST", "/containers/create", {
      body: {
        Image: b.from,
        Entrypoint: ["sh", "-ec"],
        Cmd: [b.script],
        Env: b.env,
        Labels: { [LABEL]: "builder" },
        HostConfig: { Mounts: [{ Type: "volume", Source: b.cache.volume, Target: b.cache.path }] },
      },
    })
    try {
      if (b.files.length) {
        await this.docker.buffer("PUT", `/containers/${tmp.Id}/archive?path=/`, { raw: tarFiles(b.files), contentType: "application/x-tar" })
      }
      await this.docker.buffer("POST", `/containers/${tmp.Id}/start`)
      const following = this.follow(tmp.Id).catch(() => {})
      // a first build downloads every tool it installs, which takes a long time on a slow link
      const wait = await this.docker.json<{ StatusCode: number }>("POST", `/containers/${tmp.Id}/wait`, { timeoutMs: 3_600_000 })
      await following
      if (wait.StatusCode !== 0) {
        const logs = demux(await this.docker.buffer("GET", `/containers/${tmp.Id}/logs?stdout=1&stderr=1&tail=20`))
        return { code: wait.StatusCode, tail: (logs.stdout + logs.stderr).trim().split("\n").slice(-5).join("\n") }
      }
      const [repo, version] = b.tag.split(":")
      await this.docker.buffer(
        "POST",
        `/commit?container=${tmp.Id}&repo=${encodeURIComponent(repo)}&tag=${version}&comment=${encodeURIComponent("switchyard sandbox")}`,
        {
          body: {
            Entrypoint: p.entrypoint,
            Cmd: [],
            Env: below.Config.Env ?? [],
            WorkingDir: "/root",
            Volumes: { ...(below.Config.Volumes ?? {}), ...Object.fromEntries(p.volumes.map((v) => [v, {}])) },
            Labels: { [LABEL]: "image", [`${LABEL}.profile`]: p.name, [`${LABEL}.addons`]: b.names.join(",") },
          },
        },
      )
      this.log(`Built ${b.tag}`)
      return null
    } finally {
      await this.docker.buffer("DELETE", `/containers/${tmp.Id}?force=1&v=1`).catch(() => {})
    }
  }

  /**
   * Remove the sandbox images no start needs: all but each profile's own image, the levels of the
   * add-ons that are on, and the image of the running sandbox or of the one starting (`also`).
   * The engine refuses an image a container uses or another image is built on, so each pass
   * removes what it can and a chain goes from the top down; what it still refuses goes on a later sweep.
   */
  private async sweepImages(also?: string) {
    const keep = new Set([...(also ? [also] : []), ...(this.active ? [this.active.image] : [])])
    for (const lp of this.profiles.values()) {
      keep.add(imageTag(lp))
      for (const l of snapshotOf(lp, this.wantedSet[lp.profile.name] ?? [])) keep.add(l.tag)
    }
    const filters = encodeURIComponent(JSON.stringify({ label: [`${LABEL}=image`] }))
    for (;;) {
      const images = await this.docker.json<{ Id: string; RepoTags?: string[] }[]>("GET", `/images/json?filters=${filters}`).catch(() => [])
      const stale = images.filter((i) => !i.RepoTags?.some((t) => keep.has(t)))
      let gone = 0
      for (const img of stale) {
        await this.docker.buffer("DELETE", `/images/${img.Id}`).then(
          () => gone++,
          () => {},
        )
      }
      if (!gone || gone === stale.length) return
    }
  }
```

In `createNode`, a new node has what its image has: `this.installed.set(n, new Set())` becomes `this.installed.set(n, new Set(a.addons))`.

`waitReady` starts with `const a = this.running` and `const p = a.lp.profile`. After its `mkdir`, it waits for the add-ons the node's image has:

```ts
        await this.execRaw(id, ["mkdir", "-p", p.workdir], 5000)
        // the add-ons its image has: one that never gets ready fails the start, and is no longer wanted
        for (const la of a.lp.addons) {
          if (!this.installed.get(n)?.has(la.addon.name)) continue
          const version = await this.waitAddonReady(la, id).catch((e: Error) => {
            throw this.dropAddon(p.name, la, e.message)
          })
          this.versions.set(la.addon.name, version)
        }
```

- [ ] **Step 8: Run them to see them pass, then the suites**

Run: `bun test apps/runner/src/__tests__/snapshots.test.ts apps/runner/src/__tests__/images.test.ts apps/runner/src/__tests__/addons.test.ts apps/runner/src/__tests__/profiles.test.ts packages/kit/src/__tests__/profile.test.ts packages/kit/cli/__tests__/fs.test.ts && bun run --cwd apps/runner test && bun run --cwd packages/kit test`

Expected: PASS, with:
- 4 snapshot tests, 23 image tests and 6 add-on tests;
- every Task 5 add-on test still passing on snapshots. For example, a start with Docker on now builds Docker's level, and its nodes run it without an install.

Then check that nothing names what went:

Run: `git grep -n -E 'profileExtends|removeOldImages|\.parent\b|extends:' -- packages apps ':!*.md' ':!**/__tests__/**'`
Expected: no output.

- [ ] **Step 9: Gate, commit, restart the runner**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t6.log
git add packages/kit/src/profile.ts packages/kit/cli/fs.ts packages/kit/src/__tests__/profile.test.ts packages/kit/cli/__tests__/fs.test.ts apps/runner/src
git commit -F <scratch>/msg-t6.txt   # runner: a start runs a snapshot of the add-ons that are on, one image level each, the images no start needs are swept, and extends goes
```

Restart the runner from the checkout. Its start sweeps the images, and it keeps:
- the linux image, whose tag is unchanged;
- the Docker course's image;
- the Debian Rust image, until Task 10 removes its profile.

Then check: `docker image ls --filter label=dev.switchyard=image --format '{{.Repository}}:{{.Tag}} {{.Size}}'`. Expected: one image for each of `docker`, `linux` and `rust`.

### Task 7: The base without Docker, and the helpers add-ons use

**Files:**
- Modify: `sandboxes/linux/profile.yaml`:
  - the description;
  - `prepare` without Docker, with `zstd`, and without the Debian Rust image's leftovers in the build cache.
- Modify: `sandboxes/linux/files/usr/local/bin/sandbox-dockerd`, `sandbox-ready`, `sandbox-reset` and `sandbox-editor`.
- Modify: `sandboxes/linux/files/usr/local/lib/sandbox/vsix`.
- Create: `sandboxes/linux/files/usr/local/lib/sandbox/packages` and `sandboxes/linux/files/usr/local/lib/sandbox/stash`, mode 755.
- Move: `sandboxes/linux/files/root/.openvscode-server/data/Machine/settings.json` to `sandboxes/linux/files/usr/local/share/sandbox/vscode/linux.json`, without `docker.lsp.telemetry`.
- Delete: `sandboxes/linux/files/etc/docker/daemon.default.json`. The Docker add-on brings it back in Task 9.
- Modify: `sandboxes/linux/files/etc/switchyard/motd` and `sandboxes/linux/files/etc/profile.d/switchyard.sh`.
- Test: `apps/runner/src/__tests__/profiles.test.ts`.
- Scratch, not committed: `<scratch>/scripts/t7-node.sh`.

**Interfaces:**
- Consumes:
  - the scripts' environment from Task 4: `SANDBOX_CACHE`, `SANDBOX_ADDON_HASH`, and `PATH` with `/usr/local/lib/sandbox` first;
  - Task 6's linux test, which checks `p.base`.
- Produces, for the add-ons of Tasks 9 and 10:
  - `packages install PACKAGE...` and `packages remove PACKAGE...`;
  - `stash save PATH...` and `stash restore PATH...`. `restore` exits 1 when there is no stash for `SANDBOX_ADDON_HASH`, or when it is broken;
  - `vsix URL SHA-256 [NAME]`, as before, and `vsix remove ID`;
  - `get URL SHA-256 [NAME]`, unchanged.
- Produces, about `sandbox-dockerd`:
  - `supervise` starts `dockerd` once it exists and `/run/sandbox-dockerd.stopped` does not;
  - `sandbox-dockerd start` clears that file and waits until Docker answers;
  - `/run/sandbox-dockerd.pid` exists only in a running node, never in a level build.
- Produces, about the editor:
  - `sandbox-editor restart` merges `/usr/local/share/sandbox/vscode/*.json`, in name order, into VS Code's machine settings, and starts VS Code again. It does nothing in a node without a token, a level build included;
  - an add-on's VS Code settings go in `/usr/local/share/sandbox/vscode/<name>.json`.

- [ ] **Step 1: Write the failing tests** in `apps/runner/src/__tests__/profiles.test.ts`.

The linux test's title says what the volume is for now:

```ts
it("loads the linux base: Ubuntu by its digest, privileged with a volume for Docker's data, VS Code in node 1", () => {
```

After that test, add:

```ts
it("builds the linux base without Docker, which its add-on installs, and says so when a Docker command runs", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  expect(l.profile.prepare).not.toMatch(/docker-ce|download\.docker\.com|docker\.docker/)
  expect(l.profile.prepare).toMatch(/ zstd /)
  expect(l.files.map((f) => f.name).filter((n) => n.startsWith("etc/docker/"))).toEqual([])
  // a PATH with no dockerd on it, as in a node before the add-on is on; nothing else runs before the check
  const script = path.join(l.dir, l.profile.files ?? "", "usr/local/bin/sandbox-dockerd")
  for (const cmd of ["restart", "stop", "start", "reload", "status", "config-reset", "logs"]) {
    const r = Bun.spawnSync(["/bin/sh", script, cmd], { env: { PATH: "/nonexistent" }, stdout: "pipe", stderr: "pipe" })
    expect(`${cmd} ${r.exitCode} ${r.stderr.toString().trim()}`).toBe(`${cmd} 1 Docker is not installed. Turn on the Docker add-on on the sandbox page.`)
  }
})
```

In "ships the linux base's commands executable, and its settings as JSON":
- the list of 755 files gains `"usr/local/lib/sandbox/packages"` and `"usr/local/lib/sandbox/stash"`, after `get`;
- the two `json(...)` checks at the end become:

```ts
  const settings = json("usr/local/share/sandbox/vscode/linux.json")
  expect(settings).toMatchObject({
    "workbench.startupEditor": "none",
    "editor.formatOnSave": true,
    "terminal.integrated.defaultProfile.linux": "bash",
    "remote.autoForwardPorts": false,
  })
  // Docker's settings are its add-on's, and VS Code's machine settings are what sandbox-editor merges
  expect(Object.keys(settings)).not.toContain("docker.lsp.telemetry")
  expect(file("root/.openvscode-server/data/Machine/settings.json")).toBeUndefined()
```

In "writes the linux base's scripts and its prepare as plain sh", the expected list becomes:

```ts
  expect(scripts).toEqual([
    "etc/profile.d/switchyard.sh",
    "root/.bashrc",
    "usr/local/bin/sandbox-dockerd",
    "usr/local/bin/sandbox-editor",
    "usr/local/bin/sandbox-ready",
    "usr/local/bin/sandbox-reset",
    "usr/local/lib/sandbox/get",
    "usr/local/lib/sandbox/packages",
    "usr/local/lib/sandbox/stash",
    "usr/local/lib/sandbox/vsix",
  ])
```

- [ ] **Step 2: Run them to see them fail**

Run: `bun test apps/runner/src/__tests__/profiles.test.ts`

Expected: FAIL in three tests:
- "builds the linux base without Docker…": `prepare` still matches `docker-ce`;
- "ships the linux base's commands…": `usr/local/lib/sandbox/packages undefined`, where it wants `755`;
- "writes the linux base's scripts…": the list lacks `packages` and `stash`.

- [ ] **Step 3: Write the base's scripts**

`sandboxes/linux/files/usr/local/bin/sandbox-dockerd` becomes:

```sh
#!/bin/sh
# The entrypoint of a Switchyard sandbox node. It sets the node up as a machine that boots would
# be, keeps VS Code running in node 1, and runs dockerd once the Docker add-on has installed it,
# restarting it on request, so lessons can change daemon.json without killing the node.
#
#   sandbox-dockerd supervise      the container's entrypoint
#   sandbox-dockerd restart        restart dockerd and wait until it answers
#   sandbox-dockerd stop           stop dockerd and keep it stopped, like systemctl stop docker
#   sandbox-dockerd start          start it again after stop, and wait until it answers
#   sandbox-dockerd reload         send SIGHUP to dockerd (reloads the options that allow it)
#   sandbox-dockerd status         running, starting, stopped or failed, like systemctl status docker
#   sandbox-dockerd config-reset   restore the default daemon.json; restart only if it changed
#   sandbox-dockerd logs [n]       the last n lines of the daemon log (default 50)
#
# Like systemd's start limit, a dockerd that exits within seconds of starting three times in a
# row is left stopped and marked failed, so start and restart report a broken daemon.json in a
# few seconds instead of waiting for a daemon that never comes.
set -u
CONF=/etc/docker/daemon.json
DEFAULT=/etc/docker/daemon.default.json
LOG=/var/log/dockerd.log
# this script's pid as the entrypoint: sandbox-reset spares the processes below it
PIDFILE=/run/sandbox-dockerd.pid
# while this file exists, supervise does not start dockerd again
HOLD=/run/sandbox-dockerd.stopped
# set with HOLD when dockerd kept exiting as it started
FAILED=/run/sandbox-dockerd.failed

wait_ready() {
  i=0
  while [ "$i" -lt 120 ]; do
    docker info >/dev/null 2>&1 && return 0
    if [ -e "$FAILED" ]; then
      echo "dockerd exited as it started, three times. See: sandbox-dockerd logs" >&2
      return 1
    fi
    i=$((i + 1))
    sleep 0.5
  done
  echo "dockerd did not come back within 60 s. See: sandbox-dockerd logs" >&2
  return 1
}

# stop the running dockerd and wait until its process is gone. A daemon can hang while
# shutting down (a swarm manager without a leader does), so it is killed after 20 s.
halt() {
  pid=$(cat /var/run/docker.pid 2>/dev/null)
  kill -HUP "$(cat "$PIDFILE")" || return 1
  i=0
  while [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; do
    i=$((i + 1))
    [ "$i" -eq 40 ] && kill -KILL "$pid" 2>/dev/null
    sleep 0.5
  done
}

# what a machine that boots has and a container lacks, set up as the docker:dind image's
# entrypoint does: the kernel's security filesystem, where dockerd finds its security modules; a
# cgroup of their own for the node's processes, so its containers can have cgroups with
# controllers; and mounts that propagate, as under systemd. The Docker add-on cannot add them to
# a running node, so every node has them from its start
nest() {
  if [ -d /sys/kernel/security ] && ! mountpoint -q /sys/kernel/security; then
    mount -t securityfs none /sys/kernel/security || echo "Could not mount /sys/kernel/security" >&2
  fi
  if [ -f /sys/fs/cgroup/cgroup.controllers ]; then
    mkdir -p /sys/fs/cgroup/init
    # a process in the root group makes the write fail: they move first, and again if an exec
    # arrived in between
    for i in 1 2 3; do
      xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null
      sed -e 's/ / +/g' -e 's/^/+/' </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control 2>/dev/null && break
    done
  fi
  mount --make-rshared /
}

# legacy iptables when the engine that runs this node put rules of that kind in its network
# namespace, so the two never split the rules between them. Before each start of dockerd, since
# iptables comes with the Docker add-on
pick_iptables() {
  for f in /proc/net/ip_tables_names /proc/net/ip6_tables_names /proc/net/arp_tables_names; do
    if [ -n "$(cat "$f" 2>/dev/null)" ]; then
      update-alternatives --quiet --set iptables /usr/sbin/iptables-legacy
      update-alternatives --quiet --set ip6tables /usr/sbin/ip6tables-legacy
      break
    fi
  done
}

case "${1:-}" in
  restart | stop | start | reload | status | config-reset | logs)
    if ! command -v dockerd >/dev/null; then
      echo "Docker is not installed. Turn on the Docker add-on on the sandbox page." >&2
      exit 1
    fi
    ;;
esac

case "${1:-}" in
  supervise)
    nest
    # overlayfs cannot stack on the node's own overlay root, so a rootless daemon's data root,
    # ~/.local/share/docker, would not work there: homes live on a tmpfs, with what the image had
    if ! mountpoint -q /home; then
      tar -C /home -cf /run/homes.tar . && mount -t tmpfs -o size=1g,mode=755 tmpfs /home && tar -C /home -xf /run/homes.tar
      rm -f /run/homes.tar
    fi
    echo $$ >"$PIDFILE"
    rm -f "$HOLD" "$FAILED"
    # node 1, the one the runner gives a token, runs VS Code, as this script's own child, so a
    # reset keeps it
    [ -f /etc/switchyard/editor-token ] && LANG=C.UTF-8 sandbox-editor supervise >>/var/log/sandbox-editor.log 2>&1 </dev/null &
    child=""
    stop=0
    # asked: this exit was requested by stop or restart, so it is not a failure
    asked=0
    fails=0
    trap 'stop=1; [ -n "$child" ] && kill -TERM "$child" 2>/dev/null' TERM INT
    trap 'asked=1; [ -n "$child" ] && kill -TERM "$child" 2>/dev/null' HUP
    while [ "$stop" -eq 0 ]; do
      # no dockerd until the Docker add-on installs it, and none while stop holds it
      if [ -e "$HOLD" ] || ! command -v dockerd >/dev/null; then
        sleep 0.5
        continue
      fi
      # both come with the add-on: the default configuration, and iptables
      [ -f "$CONF" ] || cp "$DEFAULT" "$CONF"
      pick_iptables
      started=$(date +%s)
      # the pid file of a dockerd that died would keep the next one from starting
      rm -f /var/run/docker.pid
      dockerd >>"$LOG" 2>&1 &
      child=$!
      # wait returns early when a trapped signal arrives; keep waiting for the child itself
      while kill -0 "$child" 2>/dev/null; do wait "$child"; done
      child=""
      if [ "$asked" -eq 0 ] && [ $(($(date +%s) - started)) -lt 5 ]; then fails=$((fails + 1)); else fails=0; fi
      asked=0
      if [ "$fails" -ge 3 ]; then
        touch "$HOLD" "$FAILED"
        fails=0
      fi
      [ "$stop" -eq 0 ] && sleep 0.5
    done
    ;;
  restart)
    rm -f "$HOLD" "$FAILED"
    halt || exit 1
    wait_ready
    ;;
  stop)
    touch "$HOLD"
    rm -f "$FAILED"
    halt
    ;;
  start)
    rm -f "$HOLD" "$FAILED"
    wait_ready
    ;;
  reload)
    kill -HUP "$(cat /var/run/docker.pid)"
    ;;
  status)
    if docker info >/dev/null 2>&1; then
      echo "running, pid $(cat /var/run/docker.pid)"
    elif [ -e "$FAILED" ]; then
      echo "failed: dockerd exited as it started. See: sandbox-dockerd logs"
      exit 3
    elif [ -e "$HOLD" ]; then
      echo stopped
      exit 3
    else
      echo starting
      exit 3
    fi
    ;;
  config-reset)
    if ! cmp -s "$DEFAULT" "$CONF"; then
      cp "$DEFAULT" "$CONF"
      exec "$0" restart
    fi
    ;;
  logs)
    tail -n "${2:-50}" "$LOG"
    ;;
  *)
    echo "usage: sandbox-dockerd supervise|restart|stop|start|reload|status|config-reset|logs [n]" >&2
    exit 2
    ;;
esac
```

What changed, and why:
- **sshd and the GitHub API stand-in go**, with the `github-api` subcommand. The Docker course's own machine has them, and the second plan decides where they go next.
- **The iptables choice moves out of `nest`** into `pick_iptables`, which runs before each start, since iptables comes with the add-on.
- **The loop waits for a `dockerd`.** It copies `daemon.json` before each start, since the default comes with the add-on too.
- **Every Docker subcommand says what to do** while there is no `dockerd`.

`sandboxes/linux/files/usr/local/bin/sandbox-ready` becomes:

```sh
#!/bin/sh
# passes once, in node 1, VS Code answers behind its gate, and at once in the other nodes; prints
# nothing, so the profile's ready command says what the node runs. An add-on has a ready check of
# its own, which the runner runs after this one
sandbox-editor status >/dev/null
```

`sandboxes/linux/files/usr/local/bin/sandbox-reset` becomes:

```sh
#!/bin/sh
# The base's soft reset, run on every node after the add-ons' own resets. It ends every process a
# lesson started; empties /root/lab and /tmp; and in node 1 starts VS Code again, so the browser
# forgets the old one's open files, terminals and layout.
set -u
# VS Code stops first, so the sweep below takes its terminals and what they ran, and it holds
# nothing in /tmp while that is emptied
sandbox-editor stop
# every process but PID 1, the entrypoint's tree (the editor's supervisor, and dockerd and
# containerd while the Docker add-on is on), the exec roots `docker exec` starts with no parent
# here (the terminals, and the shell that runs this reset), and this script with what it runs.
# Without the entrypoint's pid nothing matches it, so nothing is killed
ep=$(cat /run/sandbox-dockerd.pid 2>/dev/null)
ps -e -o pid=,ppid= | awk -v ep="${ep:-0}" -v self="$$" '
  { up[$1] = $2 }
  END {
    for (p in up) {
      if (p == 1 || p == self || up[p] == 0 || up[p] == self) continue
      q = p
      for (i = 0; i < 64 && (q in up) && q != ep; i++) q = up[q]
      if (q != ep) print p
    }
  }' | xargs -r kill -9 2>/dev/null
# mounts a lesson made in the folders emptied next
awk '$2 ~ "^/(root/lab|tmp)(/|$)" {print $2}' /proc/mounts | sort -r | xargs -r -n1 umount -l
find /root/lab /tmp -mindepth 1 -delete 2>/dev/null
mkdir -p /root/lab
sandbox-editor start
```

Its first twelve lines, Docker's, become the Docker add-on's `reset` in Task 9.

In `sandboxes/linux/files/usr/local/bin/sandbox-editor`, the first line of the usage says what the command does first:

```sh
#   sandbox-editor              merge VS Code's settings, then run it and the gate in front of it until VS Code exits
```

Its `""` case becomes:

```sh
  "")
    # the machine's settings: the base's and each add-on's, in name order, so an add-on turned
    # on or off changes them when VS Code starts again
    m=/root/.openvscode-server/data/Machine
    mkdir -p "$m"
    jq -s add /usr/local/share/sandbox/vscode/*.json >"$m/settings.json.new" && mv "$m/settings.json.new" "$m/settings.json"
    exec /opt/openvscode-server/node /usr/local/lib/sandbox/sandbox-editor.cjs
    ;;
```

Create `sandboxes/linux/files/usr/local/lib/sandbox/packages`, mode 755:

```sh
#!/bin/sh
# packages install PACKAGE...: installs Ubuntu packages with apt, its downloads kept in
# $SANDBOX_CACHE/apt, so an add-on turned on again downloads none of them. The package lists are
# fetched first, and dropped after unless they were there already.
# packages remove PACKAGE...: purges the ones installed, held ones too, and then what only they
# pulled in.
set -eu
case "${1:-}" in
  install)
    shift
    cache=${SANDBOX_CACHE:?}/apt
    mkdir -p "$cache/partial"
    had=
    for f in /var/lib/apt/lists/*_Packages*; do
      [ -e "$f" ] && had=1
      break
    done
    apt-get update -q
    apt-get install -y -q --no-install-recommends -o Dir::Cache::archives="$cache/" "$@"
    # packages no longer in the lists leave the cache
    apt-get autoclean -q -o Dir::Cache::archives="$cache/"
    [ -n "$had" ] || rm -rf /var/lib/apt/lists/*
    ;;
  remove)
    shift
    # only the ones dpkg knows: purging a package that was never installed is an error
    set -- $(dpkg-query -W -f='${Package} ${db:Status-Status}\n' "$@" 2>/dev/null | awk '$2 != "not-installed" {print $1}')
    [ "$#" -gt 0 ] || exit 0
    apt-mark unhold "$@" >/dev/null
    apt-get purge -y -q --allow-change-held-packages "$@"
    apt-get autoremove -y -q --purge
    ;;
  *)
    echo "usage: packages install|remove PACKAGE..." >&2
    exit 2
    ;;
esac
```

A purge drops the packages' records from dpkg's status file and apt's `extended_states`. Both come back byte for byte as they were, which the manifest in Task 9 checks.

Create `sandboxes/linux/files/usr/local/lib/sandbox/stash`, mode 755:

```sh
#!/bin/sh
# stash save PATH...: packs the paths into $SANDBOX_CACHE/stash-$SANDBOX_ADDON_HASH.tar.zst and
# deletes the stashes of the add-on's other versions, so an install restores in seconds what it
# built once, on every node and in every snapshot.
# stash restore PATH...: unpacks those paths from this version's stash, after checking it. It
# fails when there is none, or when it is broken, so the install builds them again.
set -eu
f=${SANDBOX_CACHE:?}/stash-${SANDBOX_ADDON_HASH:?}.tar.zst
# the paths as tar keeps them, relative to /, one a line
paths() { for p in "$@"; do printf '%s\n' "${p#/}"; done; }
case "${1:-}" in
  save)
    shift
    mkdir -p "$SANDBOX_CACHE"
    paths "$@" | tar -C / --zstd -cf "$f.part" -T -
    mv "$f.part" "$f"
    find "$SANDBOX_CACHE" -maxdepth 1 -name 'stash-*.tar.zst*' ! -name "${f##*/}" -delete
    ;;
  restore)
    shift
    [ -s "$f" ] || exit 1
    zstd -tq "$f"
    paths "$@" | tar -C / --zstd -xf "$f" -T -
    ;;
  *)
    echo "usage: stash save|restore PATH..." >&2
    exit 2
    ;;
esac
```

tar keeps file times to the second, as an image does. A path whose times matter, such as Miri's `rust-src`, gets whole seconds before it is stashed (Task 10).

`sandboxes/linux/files/usr/local/lib/sandbox/vsix` becomes:

```sh
#!/bin/sh
# vsix URL SHA-256 [NAME]: installs a pinned VS Code extension where VS Code in node 1 looks for
# its extensions, /opt/vscode-extensions.
# vsix remove ID: removes the extension with that ID, such as docker.docker, if it is there.
set -eu
code() { /opt/openvscode-server/bin/openvscode-server --extensions-dir /opt/vscode-extensions "$@"; }
if [ "${1:-}" = remove ]; then
  # the CLI takes it out of extensions.json and leaves its folder for VS Code's next start, and
  # it fails for an ID that is not installed
  if code --list-extensions | grep -qixF "$2"; then code --uninstall-extension "$2" >/dev/null; fi
  find /opt/vscode-extensions -mindepth 1 -maxdepth 1 -type d -iname "$2-[0-9]*" -exec rm -rf {} +
  exit 0
fi
f=$(/usr/local/lib/sandbox/get "$@")
code --install-extension "$f"
```

That the CLI leaves the folder, and fails for an ID that is not installed, was seen in a node: `--uninstall-extension docker.docker` printed `successfully uninstalled` and left `docker.docker-0.18.0/`. A second run exited 1 with `Extension 'docker.docker' is not installed.`

- [ ] **Step 4: Write the profile, its settings and its text**

In `sandboxes/linux/profile.yaml`, the description becomes:

```yaml
description: >-
  Ubuntu 26.04 with Git, VS Code and the everyday tools: the machine every course's sandbox is
  built on, with add-ons for Docker and Rust. Nothing you do here touches your machine.
```

`prepare` becomes:

```yaml
prepare: |
  # downloads go to this profile's folder of the runner's build cache ($SWITCHYARD_CACHE), so the
  # next build fetches only what changed; the end of prepare drops what this build did not use
  export SANDBOX_CACHE="${SWITCHYARD_CACHE:-/tmp/cache}/linux" PATH="/usr/local/lib/sandbox:$PATH" DEBIAN_FRONTEND=noninteractive
  mkdir -p "$SANDBOX_CACHE/apt/partial" "$SANDBOX_CACHE/files" && touch /tmp/build-start
  echo "Dir::Cache::archives \"$SANDBOX_CACHE/apt/\";" >/etc/apt/apt.conf.d/99-sandbox-cache
  # nothing a package sets up starts as a service, here or when a lesson or an add-on installs one
  # in a node: the entrypoint starts what the machine runs
  printf '#!/bin/sh\nexit 101\n' >/usr/sbin/policy-rc.d && chmod 755 /usr/sbin/policy-rc.d
  # the image's own user goes: the machine starts with root alone, so the first user a lesson
  # adds gets 1000, as on a fresh server
  if id ubuntu >/dev/null 2>&1; then userdel ubuntu && rm -rf /home/ubuntu; fi
  echo "Updating Ubuntu's package lists"
  apt-get update -q
  # GNU coreutils in place of the Rust ones 26.04 ships, so ls, cp and the rest behave and print
  # as the lessons show them. APT's solver removes nothing it was not asked to, so the switch
  # names the Rust ones' removal (the trailing -), and they are protected, so it has to allow that
  echo "Installing GNU coreutils"
  apt-get install -y -q --no-install-recommends --allow-remove-essential coreutils-from-gnu coreutils-from-uutils-
  # zstd packs the add-ons' stashes
  echo "Installing the everyday tools"
  apt-get install -y -q --no-install-recommends \
    ca-certificates curl wget git jq nano vim neovim less tree htop procps psmisc iproute2 iputils-ping \
    bind9-dnsutils netcat-openbsd rsync unzip zip xz-utils zstd file python3 bash-completion
  # the pinned download for this machine's architecture, with its SHA-256
  case $(uname -m) in
    aarch64) a=arm64 vs=36d9c14036489b63de84ebace837fcacf7e60e669a0dc715802c5443684ea4dc ;;
    x86_64) a=x64 vs=b433bf4f0227321a7014d8460d10a8f958adc0f45aa79bd889e84e65e8f88363 ;;
    *) echo "No pinned downloads for $(uname -m)" >&2; exit 1 ;;
  esac
  echo "Installing VS Code (openvscode-server 1.109.5)"
  f=$(get "https://github.com/gitpod-io/openvscode-server/releases/download/openvscode-server-v1.109.5/openvscode-server-v1.109.5-linux-$a.tar.gz" "$vs")
  mkdir -p /opt/openvscode-server
  tar -xzf "$f" -C /opt/openvscode-server --strip-components=1 --no-same-owner
  # no extension gallery: nothing installs or updates itself from the internet, and the pinned
  # extensions the base and its add-ons install are all there is
  jq 'del(.extensionsGallery)' /opt/openvscode-server/product.json >/tmp/product.json
  cat /tmp/product.json >/opt/openvscode-server/product.json && rm /tmp/product.json
  echo "Installing the YAML extension"
  vsix https://open-vsx.org/api/redhat/vscode-yaml/1.25.0/file/redhat.vscode-yaml-1.25.0.vsix \
    2a833480d9754d83afb64df758c50735201d759b53cdb29be7b7a8114dca2ae4
  # what installing it logged: VS Code starts logs of its own in each node
  rm -rf /root/.openvscode-server/data/logs
  mkdir -p /root/lab
  # what this build did not use leaves the cache: packages no longer in the lists, and downloads
  # it did not touch
  apt-get autoclean -q
  find "$SANDBOX_CACHE/files" -type f ! -newer /tmp/build-start -delete
  rm -rf /var/lib/apt/lists/* /etc/apt/apt.conf.d/99-sandbox-cache /tmp/build-start
  # the Debian Rust image's leftovers in the build cache, which nothing builds from any more: its
  # apt folder, and its downloads by name, since the Docker course's downloads share that folder
  if [ -n "${SWITCHYARD_CACHE:-}" ] && [ -d "$SWITCHYARD_CACHE/apt" ]; then
    echo "Removing the Debian Rust image's packages from the build cache"
    rm -rf "$SWITCHYARD_CACHE/apt"
  fi
  [ -z "${SWITCHYARD_CACHE:-}" ] || find "$SWITCHYARD_CACHE/files" -maxdepth 1 -type f \( -name rustup-init \
    -o -name 'wasmtime-v49.0.2-*' -o -name 'cargo-semver-checks-*' -o -name 'nvim-linux-*' -o -name 'mini.nvim-*' \) \
    -print -delete 2>/dev/null || true
  # built without the runner's cache, the downloads were in the image itself
  [ -n "${SWITCHYARD_CACHE:-}" ] || rm -rf "$SANDBOX_CACHE"
```

The rest of `profile.yaml` stays as it is: `files`, `entrypoint`, `privileged`, `shell`, `workdir`, `resources`, `nodes`, `ports`, `volumes`, `mirror`, `editor`, `ready` and `reset`.

Move the settings, and delete Docker's default configuration from the base:

```bash
mkdir -p sandboxes/linux/files/usr/local/share/sandbox/vscode
git mv sandboxes/linux/files/root/.openvscode-server/data/Machine/settings.json sandboxes/linux/files/usr/local/share/sandbox/vscode/linux.json
git rm -q sandboxes/linux/files/etc/docker/daemon.default.json
```

`git mv` leaves no empty folder behind in git. Check on disk that `sandboxes/linux/files/root/.openvscode-server` and `sandboxes/linux/files/etc/docker` are gone. If either is still there, remove it with `rmdir` on each empty folder, deepest first.

`sandboxes/linux/files/usr/local/share/sandbox/vscode/linux.json` becomes:

```json
{
  "workbench.startupEditor": "none",
  "workbench.welcomePage.walkthroughs.openOnInstall": false,
  "window.autoDetectColorScheme": true,
  "editor.formatOnSave": true,
  "files.autoSave": "afterDelay",
  "terminal.integrated.defaultProfile.linux": "bash",
  "terminal.integrated.profiles.linux": { "bash": { "path": "/bin/bash", "args": ["-l"] } },
  "remote.autoForwardPorts": false,
  "extensions.ignoreRecommendations": true,
  "chat.disableAIFeatures": true,
  "redhat.telemetry.enabled": false
}
```

`sandboxes/linux/files/etc/switchyard/motd` becomes:

```text
Switchyard sandbox: Ubuntu 26.04 and VS Code.
Nothing here touches your machine.
Work in /root/lab. Reset it from the app.
```

In `sandboxes/linux/files/etc/profile.d/switchyard.sh`, there are no layers now, so the comment `# once per terminal: a layer replaces the motd with its own` becomes `# once per terminal`.

- [ ] **Step 5: Run the tests to see them pass**

Run: `bun test apps/runner/src/__tests__/profiles.test.ts && bun run --cwd apps/runner test`
Expected: PASS. `/bin/sh` runs the base's `sandbox-dockerd` seven times and prints the message each time.

Run: `git grep -n -E 'github-api|sshd|docker\.lsp|data/Machine/settings' -- sandboxes/linux apps/runner/src`
Expected: one line, the test's check that `root/.openvscode-server/data/Machine/settings.json` is gone. `docker.lsp` comes back in Task 9, in the Docker add-on's own file.

- [ ] **Step 6: Gate and commit**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t7.log
git add -A sandboxes/linux apps/runner/src/__tests__/profiles.test.ts
git commit -F <scratch>/msg-t7.txt   # sandboxes: the linux base runs without Docker, which its add-on installs, and gives add-ons their helpers: packages, stash and vsix remove
git log -1 --stat
```

Expected: `gate exit: 0`. The commit holds:
- the four scripts and the three helpers;
- the profile, the motd and `switchyard.sh`;
- the settings' move to `linux.json`;
- the deleted `daemon.default.json`;
- the test.

- [ ] **Step 7: Build the base, and check a node from the inside**

The base's hash changed, so the next start builds it. Check the disk first.

Run: `df -h /System/Volumes/Data`
Expected: at least 3 GB available. The build makes about 1.5 GB of layers, and the sweep then removes the old linux image. With less, stop and say how much is free.

Restart the runner from the checkout. Its start removes every sandbox container.

The runner speaks protocol 4 since Task 5 and denies `<scratch>/ensure.ts`, which speaks 3. Create `<scratch>/sy.ts`, which talks to the runner as the site does. It reads the runner's token from `runner.json` and never prints it:

```ts
// Talks to the local runner as the site does, protocol 4, and prints what it says.
//   bun sy.ts ensure <profile> <nodes> [addon,...]   start a sandbox, or add nodes and add-ons
//   bun sy.ts addons <profile> [addon,...]           the add-ons a profile has on; none turns them all off
//   bun sy.ts reset soft|hard                        reset the sandbox; hard starts it again from its image
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

const [cmd = "", a1 = "", a2 = "", a3 = ""] = process.argv.slice(2)
const list = (s: string) => (s ? s.split(",") : [])
const token = (JSON.parse(fs.readFileSync(path.join(os.homedir(), ".config/switchyard/runner.json"), "utf8")) as { token: string }).token
const started = Date.now()
const t = () => `${((Date.now() - started) / 1000).toFixed(0)}s`
const request =
  cmd === "ensure"
    ? { t: "sandbox.ensure", id: 1, req: { profile: a1, nodes: Number(a2 || 1), ...(a3 ? { addons: list(a3) } : {}) }, replace: true }
    : cmd === "addons"
      ? { t: "addons", id: 1, profile: a1, addons: list(a2) }
      : cmd === "reset"
        ? { t: "reset", id: 1, mode: a1 }
        : null
if (!request) {
  console.log("usage: bun sy.ts ensure <profile> <nodes> [addons] | addons <profile> [addons] | reset soft|hard")
  process.exit(2)
}
type Status = { name: string; state: string; node?: number; version?: string; error?: string }
const status = (a: Status) => `${a.name}:${a.state}${a.node ? `@${a.node}` : ""}${a.version ? ` ${a.version}` : ""}${a.error ? ` (${a.error.split("\n")[0]})` : ""}`
const ws = new WebSocket("ws://127.0.0.1:4839/", { headers: { Origin: "http://localhost:4839" } } as unknown as string[])
const send = (m: unknown) => ws.send(JSON.stringify(m))
let last = ""
ws.addEventListener("open", () => send({ t: "hello", token, protocol: 4 }))
ws.addEventListener("message", (ev) => {
  const m = JSON.parse(String(ev.data))
  if (m.t === "welcome") send(request)
  else if (m.t === "sandbox" || m.t === "wanted") {
    const s = m.sandbox
    const line =
      m.t === "wanted" ? `wanted ${JSON.stringify(m.wanted)}` : `${s?.phase} ${s?.message ?? ""} ${(s?.addons ?? []).map(status).join(" ")}`.trim()
    if (line !== last) console.log(`${t()} ${line}`)
    last = line
  } else if (m.t === "result" && m.id === 1) {
    console.log(`${t()} ${m.ok ? "ok" : `failed: ${m.error}${m.code ? ` (${m.code})` : ""}`}`)
    ws.close(1000)
    process.exit(m.ok ? 0 : 1)
  } else if (m.t === "denied") {
    console.log(`denied: ${m.reason}`)
    process.exit(1)
  }
})
ws.addEventListener("error", () => {
  console.log("cannot reach the runner")
  process.exit(1)
})
```

Run, in the background: `bun <scratch>/sy.ts ensure linux 1 ><scratch>/t7-ensure.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t7-ensure.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 900 && cat <scratch>/t7-ensure.log`
Expected:
- the phases of a build, then `<n>s ready`, and the last line `<n>s ok`;
- the build's lines in `<scratch>/runner.log` include `Installing the YAML extension`, and nothing that installs Docker.

The Debian Rust image's leftovers come off on this build only.

Run: `grep -E "Removing the Debian Rust|rustup-init|wasmtime-v49|cargo-semver-checks-|nvim-linux-|mini\.nvim-" <scratch>/runner.log | tail -n 8`
Expected: either the removal lines, or nothing because the Docker course's last build had already dropped those downloads. Both are fine.

Create `<scratch>/scripts/t7-node.sh`:

```sh
# Task 7's checks in node 1 of the linux base: no Docker, the add-ons' helpers, VS Code's settings
set -u
echo "dockerd: $(command -v dockerd || echo none)"
sandbox-dockerd status; echo "status exit $?"
sandbox-ready; echo "ready exit $?"
export SANDBOX_CACHE=/tmp/t7 SANDBOX_ADDON_HASH=aaaaaaaaaaaa
packages install hello >/dev/null 2>&1; echo "install exit $?"
hello
ls /tmp/t7/apt | grep -c '^hello_'
ls /var/lib/apt/lists | grep -c Packages
packages remove hello >/dev/null 2>&1; echo "remove exit $?"
dpkg-query -W hello 2>&1
packages remove hello; echo "again exit $?"
mkdir -p /opt/t7/a && echo one >/opt/t7/a/f
stash save /opt/t7 && rm -r /opt/t7 && stash restore /opt/t7 && cat /opt/t7/a/f
SANDBOX_ADDON_HASH=bbbbbbbbbbbb stash save /opt/t7 && ls /tmp/t7 | grep stash
SANDBOX_ADDON_HASH=cccccccccccc stash restore /opt/t7; echo "no stash exit $?"
rm -r /opt/t7 /tmp/t7
vsix remove docker.docker; echo "vsix remove exit $?"
ls /opt/vscode-extensions
jq -c '{start: ."workbench.startupEditor", docker: has("docker.lsp.telemetry")}' /root/.openvscode-server/data/Machine/settings.json
dpkg-query -W 'docker*' 'containerd*' 2>&1
```

Run: `docker cp <scratch>/scripts/t7-node.sh switchyard-linux-1:/tmp/t7-node.sh && docker exec switchyard-linux-1 sh /tmp/t7-node.sh`
Expected, line by line:

```text
dockerd: none
Docker is not installed. Turn on the Docker add-on on the sandbox page.
status exit 1
ready exit 0
install exit 0
Hello, world!
1
0
remove exit 0
dpkg-query: no packages found matching hello
again exit 0
one
stash-bbbbbbbbbbbb.tar.zst
no stash exit 1
vsix remove exit 0
extensions.json
redhat.vscode-yaml-1.25.0
{"start":"none","docker":false}
dpkg-query: no packages found matching docker*
dpkg-query: no packages found matching containerd*
```

Then check what is left:

Run: `docker image ls --filter label=dev.switchyard=image --format '{{.Repository}}:{{.Tag}}'`
Expected: one image each for `docker`, `linux` and `rust`. The linux image is the new one: its tag is the one `<scratch>/runner.log` names in `Built …`.

### Task 8: VS Code in the site's font and sizes

VS Code runs in the learner's browser, which draws it with the browser's fonts. The site uses JetBrains Mono everywhere, at 13 px in its code editor and its terminal, and the terminal's lines are 1.25 high. The browser may not have JetBrains Mono, so the editor's gate serves it from the node and names it in the workbench page.

**Files:**
- Modify: `sandboxes/linux/files/usr/local/lib/sandbox/sandbox-editor.cjs`: the font's route, and the font in the page.
- Modify: `sandboxes/linux/files/usr/local/share/sandbox/vscode/linux.json`: the editor's and the terminal's font and sizes.
- Modify: `sandboxes/linux/profile.yaml`: Ubuntu's `fonts-jetbrains-mono`.
- Test: `apps/runner/src/__tests__/sandbox-editor.test.ts` and `apps/runner/src/__tests__/profiles.test.ts`.
- Scratch, not committed: `<scratch>/pw/t8-font.ts`.

**Interfaces:**
- Consumes: Task 7's `linux.json` and the settings merge.
- Produces:
  - `createGate({ token, upstream, fonts? })`, where `fonts` is the folder the faces are read from;
  - `withFont(html)`;
  - the route `GET /<token>/switchyard/fonts/<file>`, for the four faces only.

The faces come from Ubuntu's `fonts-jetbrains-mono` (2.304+ds-6, no dependencies). It installs static TrueType files in `/usr/share/fonts/truetype/jetbrains-mono/`, among them `JetBrainsMono-Regular.ttf`, `-Bold.ttf`, `-Italic.ttf` and `-BoldItalic.ttf`.

VS Code's server sends its page with `style-src 'self' 'unsafe-inline'` and `font-src 'self' blob:`, which were seen in a node's headers. An inline `<style>` and a font from the page's own origin are allowed.

- [ ] **Step 1: Write the failing tests**

In `apps/runner/src/__tests__/sandbox-editor.test.ts`:

The imports gain `fs`, `os` and `path`:

```ts
import { afterAll, beforeAll, describe, expect, it } from "bun:test"
import fs from "node:fs"
import http from "node:http"
import { createRequire } from "node:module"
import net from "node:net"
import os from "node:os"
import path from "node:path"
```

`Gate`'s `createGate` takes the font folder:

```ts
  createGate(o: { token: string; upstream: { host: string; port: number }; fonts?: string }): http.Server
```

In `describe("the workbench page")`:
- the `vscode` server keeps every address it is asked for;
- the gate reads its faces from a folder of the test's own. That folder has one of the four faces, and a file that is not a face.

```ts
  /** every address VS Code was asked for */
  const urls: string[] = []
  const vscode = http.createServer((req, res) => {
    urls.push(req.url ?? "")
    if (req.url === "/" || req.url?.startsWith("/?")) {
      asked.push(req.headers)
      res.writeHead(200, { "content-type": "text/html; charset=utf-8" })
      return res.end(page(SETTINGS))
    }
    res.writeHead(200, { "content-type": "text/plain" })
    res.end("vscode")
  })
  let front: http.Server
  let at = 0
  let fonts = ""
  beforeAll(async () => {
    fonts = fs.mkdtempSync(path.join(os.tmpdir(), "sy-fonts-"))
    fs.writeFileSync(path.join(fonts, "JetBrainsMono-Bold.ttf"), "bold")
    fs.writeFileSync(path.join(fonts, "other.ttf"), "other")
    const up = await listen(vscode)
    front = gate.createGate({ token: TOKEN, upstream: { host: "127.0.0.1", port: up }, fonts })
    at = await listen(front)
  })
  afterAll(() => {
    front.close()
    vscode.close()
    fs.rmSync(fonts, { recursive: true })
  })
```

Then, after "passes every other answer through as it came":

```ts
  it("names the site's font in the page: its four faces from the gate, and the whole workbench in it", async () => {
    const r = await get(`/${TOKEN}/?folder=/root/lab`, {}, at)
    const head = r.body.slice(0, r.body.indexOf("</head>"))
    expect(head).toContain('<link rel="preload" href="switchyard/fonts/JetBrainsMono-Regular.ttf" as="font" type="font/ttf" crossorigin>')
    for (const [face, weight, style] of [
      ["Regular", 400, "normal"],
      ["Bold", 700, "normal"],
      ["Italic", 400, "italic"],
      ["BoldItalic", 700, "italic"],
    ])
      expect(head).toContain(
        `@font-face{font-family:"JetBrains Mono";src:url("switchyard/fonts/JetBrainsMono-${face}.ttf") format("truetype");font-weight:${weight};font-style:${style};font-display:swap}`,
      )
    expect(head).toContain('.monaco-workbench{font-family:"JetBrains Mono",monospace!important}')
    expect(Number(r.headers["content-length"])).toBe(Buffer.byteLength(r.body))
  })

  it("serves the font's faces from the node, nothing else under their address, and never asks VS Code for them", async () => {
    urls.length = 0
    const bold = await get(`/${TOKEN}/switchyard/fonts/JetBrainsMono-Bold.ttf?v=1`, {}, at)
    expect(bold.status).toBe(200)
    expect(bold.headers["content-type"]).toBe("font/ttf")
    expect(bold.body).toBe("bold")
    // a face the node lacks, a file that is not a face, a way out of the folder, and the folder itself
    for (const p of ["JetBrainsMono-Regular.ttf", "other.ttf", "../fonts/JetBrainsMono-Bold.ttf", ""])
      expect(`${p} ${(await get(`/${TOKEN}/switchyard/fonts/${p}`, {}, at)).status}`).toBe(`${p} 404`)
    expect((await get("/x/switchyard/fonts/JetBrainsMono-Bold.ttf", {}, at)).status).toBe(403)
    expect(urls).toEqual([])
  })
```

In `apps/runner/src/__tests__/profiles.test.ts`, in "ships the linux base's commands executable, and its settings as JSON", after the `docker.lsp.telemetry` check:

```ts
  // the site's font and sizes; the editor's gate serves the font, which Ubuntu's package installs
  expect(settings).toMatchObject({
    "editor.fontFamily": "'JetBrains Mono', monospace",
    "editor.fontSize": 13,
    "terminal.integrated.fontFamily": "'JetBrains Mono', monospace",
    "terminal.integrated.fontSize": 13,
    "terminal.integrated.lineHeight": 1.25,
  })
  expect(l.profile.prepare).toMatch(/ fonts-jetbrains-mono$/m)
```

- [ ] **Step 2: Run them to see them fail**

Run: `bun test apps/runner/src/__tests__/sandbox-editor.test.ts apps/runner/src/__tests__/profiles.test.ts`

Expected: FAIL in three tests:
- "names the site's font in the page…": the head has no `<link rel="preload"`;
- "serves the font's faces…": the gate asks VS Code for the Bold face, and it comes back as `text/plain`, not `font/ttf`;
- "ships the linux base's commands…": `editor.fontFamily` is missing.

- [ ] **Step 3: Serve the font and name it in the page**

In `sandboxes/linux/files/usr/local/lib/sandbox/sandbox-editor.cjs`:

The header comment gains a paragraph before the one about the log:

```js
 * VS Code runs in the learner's browser, which draws it with the browser's own fonts. The site's
 * font is JetBrains Mono, so the gate serves its four faces from the node, at
 * /<token>/switchyard/fonts/, and names them in the workbench page.
 *
```

`path` joins the requires, after `net`:

```js
const path = require("node:path")
```

After `PORT`:

```js
/** the site's font, from the node's fonts-jetbrains-mono: the faces the page names, and nothing else */
const FONTS = "/usr/share/fonts/truetype/jetbrains-mono"
const FACES = [
  { file: "JetBrainsMono-Regular.ttf", weight: 400, style: "normal" },
  { file: "JetBrainsMono-Bold.ttf", weight: 700, style: "normal" },
  { file: "JetBrainsMono-Italic.ttf", weight: 400, style: "italic" },
  { file: "JetBrainsMono-BoldItalic.ttf", weight: 700, style: "italic" },
]
/** where the gate serves them, below /<token>; the page names them relative to itself */
const FONT_PATH = "/switchyard/fonts/"
```

After `withToken`:

```js
/**
 * the workbench page with the site's font: a face for each file the gate serves, and the whole
 * workbench in it. The editor and the terminal take it from their settings
 */
function withFont(html) {
  const faces = FACES.map((f) =>
    [
      '@font-face{font-family:"JetBrains Mono"',
      `src:url("switchyard/fonts/${f.file}") format("truetype")`,
      `font-weight:${f.weight}`,
      `font-style:${f.style}`,
      "font-display:swap}",
    ].join(";"),
  ).join("")
  const preload = `<link rel="preload" href="switchyard/fonts/${FACES[0].file}" as="font" type="font/ttf" crossorigin>`
  return html.replace("</head>", `${preload}<style id="switchyard-font">${faces}.monaco-workbench{font-family:"JetBrains Mono",monospace!important}</style></head>`)
}
```

`createGate` takes the folder. Its route comes right after the redirect of the bare token:

```js
function createGate({ token, upstream, fonts = FONTS }) {
```

```js
    if (rest === "" || rest.startsWith("?")) return send(302, "", { location: `/${token}/${rest}` })
    // the page's font, from the node's own files: only the faces it names, and never through VS Code
    if (rest.startsWith(FONT_PATH)) {
      const face = FACES.find((f) => f.file === rest.slice(FONT_PATH.length).split("?")[0])
      if (req.method !== "GET" || !face) return send(404, "Not found\n")
      return fs.readFile(path.join(fonts, face.file), (err, data) => {
        if (err) return send(404, "Not found\n")
        res.writeHead(200, { "content-type": "font/ttf", "content-length": String(data.length), "cache-control": "max-age=86400" })
        res.end(data)
      })
    }
```

The page gets the font as well as the token:

```js
        const body = Buffer.from(withFont(withToken(Buffer.concat(chunks).toString("utf8"), token)))
```

The exports gain `withFont`:

```js
module.exports = { createGate, strip, forward, respond, redact, withToken, withFont }
```

`linux.json` gains the font and sizes after `editor.formatOnSave`, and the terminal's after its profiles:

```json
{
  "workbench.startupEditor": "none",
  "workbench.welcomePage.walkthroughs.openOnInstall": false,
  "window.autoDetectColorScheme": true,
  "editor.formatOnSave": true,
  "editor.fontFamily": "'JetBrains Mono', monospace",
  "editor.fontSize": 13,
  "files.autoSave": "afterDelay",
  "terminal.integrated.defaultProfile.linux": "bash",
  "terminal.integrated.profiles.linux": { "bash": { "path": "/bin/bash", "args": ["-l"] } },
  "terminal.integrated.fontFamily": "'JetBrains Mono', monospace",
  "terminal.integrated.fontSize": 13,
  "terminal.integrated.lineHeight": 1.25,
  "remote.autoForwardPorts": false,
  "extensions.ignoreRecommendations": true,
  "chat.disableAIFeatures": true,
  "redhat.telemetry.enabled": false
}
```

In `prepare`, the font goes in right after VS Code is unpacked and its gallery is gone, before the YAML extension:

```yaml
  # the site's font, which the editor's gate serves to the browser VS Code runs in
  echo "Installing JetBrains Mono"
  apt-get install -y -q --no-install-recommends fonts-jetbrains-mono
```

- [ ] **Step 4: Run them to see them pass**

Run: `bun test apps/runner/src/__tests__/sandbox-editor.test.ts apps/runner/src/__tests__/profiles.test.ts && bun run --cwd apps/runner test`
Expected: PASS, with 11 tests in `sandbox-editor.test.ts`: 7 for the gate and 4 for the page.

- [ ] **Step 5: Gate and commit**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t8.log
git add sandboxes/linux apps/runner/src/__tests__/sandbox-editor.test.ts apps/runner/src/__tests__/profiles.test.ts
git commit -F <scratch>/msg-t8.txt   # sandboxes: VS Code draws in the site's font and sizes, JetBrains Mono at 13 px, which the editor's gate serves from the node
git log -1 --stat
```

Expected: `gate exit: 0`.

- [ ] **Step 6: Check the font in a browser**

The base changed again, so it builds again. Run `df -h /System/Volumes/Data` first. Expected: at least 3 GB available.

Restart the runner from the checkout.

Run, in the background: `bun <scratch>/sy.ts ensure linux 1 ><scratch>/t8-ensure.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t8-ensure.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 900 && cat <scratch>/t8-ensure.log`
Expected: the build's phases, then `<n>s ok`. The runner log has `Installing JetBrains Mono`.

Create `<scratch>/pw/t8-font.ts`. It reads node 1's token and prints only what the page computed, never the token:

```ts
// Task 8: VS Code in node 1 draws in the site's font. Prints what the page computed, never the token.
import { execFileSync } from "node:child_process"
import { chromium } from "playwright"

const node = "switchyard-linux-1"
const token = execFileSync("docker", ["exec", node, "cat", "/etc/switchyard/editor-token"]).toString().trim()
const port = execFileSync("docker", ["port", node, "8090"]).toString().trim().split("\n")[0].split(":").pop()
const shots = process.argv[2]
const browser = await chromium.launch()
for (const scheme of ["light", "dark"] as const) {
  const page = await browser.newPage({ colorScheme: scheme, viewport: { width: 1280, height: 800 } })
  const faces: string[] = []
  page.on("response", (r) => {
    if (r.url().includes("/switchyard/fonts/")) faces.push(`${r.status()} ${r.url().split("/").pop()}`)
  })
  await page.goto(`http://127.0.0.1:${port}/${token}/?folder=/root/lab`)
  await page.waitForSelector(".monaco-workbench .part.sidebar", { timeout: 90_000 })
  const got = await page.evaluate(async () => ({
    loaded: (await document.fonts.load('13px "JetBrains Mono"')).length,
    workbench: getComputedStyle(document.querySelector(".monaco-workbench") as Element).fontFamily,
  }))
  console.log(scheme, JSON.stringify(got), [...new Set(faces)].join(", "))
  await page.screenshot({ path: `${shots}/t8-vscode-${scheme}.png` })
  await page.close()
}
await browser.close()
```

Run: `mkdir -p <scratch>/shots && bun <scratch>/pw/t8-font.ts <scratch>/shots 2>&1 | sed -E 's/[A-Za-z0-9_-]{32,}/<secret>/g'`

Expected: for each of `light` and `dark`:
- `"loaded":1`;
- `"workbench":"\"JetBrains Mono\", monospace"`;
- `200 JetBrainsMono-Regular.ttf`, and a `200` for every other face the page asked for.

Then look at both screenshots: the sidebar, the status bar and the welcome text are in JetBrains Mono, and the icons are still icons.

### Task 9: The Docker add-on, and the test that turning it off leaves the machine as it was

**Files:**
- Create: `sandboxes/linux/addons/docker/addon.yaml`.
- Create: `sandboxes/linux/addons/docker/files/etc/docker/daemon.default.json`, the base's until Task 7.
- Create: `sandboxes/linux/addons/docker/files/usr/local/share/sandbox/vscode/docker.json`.
- Create: `sandboxes/linux/manifest.sh`, the clean test. The loaders read only `profile.yaml`, `addon.yaml` and the `files/` folders, so they ignore it, and it never ships in an image.
- Test: `apps/runner/src/__tests__/profiles.test.ts`.
- Scratch, not committed: `<scratch>/scripts/t9-on.sh`, `<scratch>/scripts/t9-reset.sh` and `<scratch>/scripts/t9-off.sh`.

**Interfaces:**
- Consumes:
  - Task 4: `LoadedProfile.addons`, and the scripts' environment;
  - Task 5: `install` and `remove` run with `sh -ec`, and `reset` with `sh -c`, before the profile's;
  - Task 6: a level is the add-on's `install` in a build container, which has no entrypoint running;
  - Task 7:
    - `packages install` and `packages remove`, and `vsix URL SHA-256` and `vsix remove ID`;
    - `get URL SHA-256 NAME`;
    - `sandbox-dockerd`: the entrypoint starts `dockerd` once it exists and `/run/sandbox-dockerd.stopped` does not, and a node's start deletes that file;
    - `sandbox-dockerd start` deletes it and waits until Docker answers;
    - `/run/sandbox-dockerd.pid` exists only in a running node;
    - `sandbox-editor restart`.
- Produces:
  - the `docker` add-on of `linux`, titled `Docker`;
  - `sandboxes/linux/manifest.sh`, run as root in a node, prints one sorted line per file. Task 10 and Task 16 run it the same way.

- [ ] **Step 1: Write the failing tests** in `apps/runner/src/__tests__/profiles.test.ts`.

Task 6 left the file without `fs`. Import it again, above `import path from "node:path"`:

```ts
import fs from "node:fs"
```

Move `syntax` out of the test "writes the linux base's scripts and its prepare as plain sh…" to the file's top level, under the imports, unchanged:

```ts
/** `sh -n`: the exit status and what it said, or "0" for a script that parses */
const syntax = (args: string[]) => {
  const r = Bun.spawnSync(["sh", "-n", ...args], { stdout: "pipe", stderr: "pipe" })
  return `${r.exitCode} ${r.stderr.toString().trim()}`.trim()
}
```

Then append:

```ts
it("gives the linux base the Docker add-on: the pinned engine and extension, held, and its two files", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const d = l.addons.find((a) => a.addon.name === "docker")
  if (!d) throw new Error("the docker add-on is missing")
  expect(d.profile).toBe("linux")
  expect(d.hash).toMatch(/^[0-9a-f]{12}$/)
  expect(d.addon.title).toBe("Docker")
  expect(d.addon.ready).toEqual({ run: "docker version --format '{{.Server.Version}}'", timeout: 90 })
  expect(d.addon.memory).toBeUndefined()
  expect(d.addon.install).toContain("docker-ce=5:29.8.1-$v docker-ce-cli=5:29.8.1-$v containerd.io=2.3.5-$v")
  expect(d.addon.install).toContain("docker-buildx-plugin=0.37.1-$v docker-compose-plugin=5.5.1-$v")
  expect(d.addon.install).toContain("apt-mark hold docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin")
  expect(d.addon.install).toContain("/0.18.0/file/docker.docker-0.18.0@linux-$a.vsix")
  expect(d.addon.remove).toContain("packages remove docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin")
  expect(d.addon.remove).toContain("vsix remove docker.docker")
  expect(d.addon.reset).toContain("docker image prune -f")
  expect(d.files.map((f) => `${f.name} ${f.mode.toString(8)}`)).toEqual([
    "etc/docker/daemon.default.json 644",
    "usr/local/share/sandbox/vscode/docker.json 644",
  ])
  const json = (name: string) => JSON.parse(new TextDecoder().decode(d.files.find((f) => f.name === name)?.content ?? new Uint8Array()))
  expect(json("etc/docker/daemon.default.json")).toEqual({ hosts: ["unix:///var/run/docker.sock"], "registry-mirrors": ["http://mirror:5000"] })
  expect(json("usr/local/share/sandbox/vscode/docker.json")).toEqual({ "docker.lsp.telemetry": "off" })
})

it("writes every add-on's scripts as plain sh and its settings as JSON, and the clean test skips the folders that change on their own", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  expect(l.addons.map((a) => a.addon.name)).toEqual(["docker"])
  for (const la of l.addons) {
    const a = la.addon
    const scripts = { install: a.install, remove: a.remove, reset: a.reset ?? "", ready: a.ready.run }
    for (const [what, script] of Object.entries(scripts))
      expect(`${a.name} ${what}: ${syntax(["-c", `set -e\n${script}`])}`).toBe(`${a.name} ${what}: 0`)
    for (const f of la.files.filter((f) => f.mode === 0o755 || f.name.endsWith(".sh")))
      expect(`${f.name}: ${syntax([path.join(la.dir, a.files ?? "", f.name)])}`).toBe(`${f.name}: 0`)
    for (const f of la.files.filter((f) => f.name.endsWith(".json")))
      expect(() => JSON.parse(new TextDecoder().decode(f.content))).not.toThrow()
  }
  const manifest = path.join(l.dir, "manifest.sh")
  expect(syntax([manifest])).toBe("0")
  const text = fs.existsSync(manifest) ? fs.readFileSync(manifest, "utf8") : ""
  expect([...text.matchAll(/-path (\S+)/g)].map((m) => m[1])).toEqual([
    "/proc",
    "/sys",
    "/dev",
    "/run",
    "/tmp",
    "/var/log",
    "/var/cache",
    "/var/lib/apt/lists",
    "/root/.openvscode-server",
    "/root/lab",
    "/var/lib/docker",
  ])
  expect(text).toContain("-name *-old -o -regex /etc/[^/]*-")
})
```

- [ ] **Step 2: Run them to see them fail**

Run: `bun test apps/runner/src/__tests__/profiles.test.ts`
Expected: FAIL, 2 tests:
- the Docker test throws `the docker add-on is missing`;
- the add-ons test gets `[]` where it wants `["docker"]`.

- [ ] **Step 3: Write the add-on**

`sandboxes/linux/addons/docker/files/etc/docker/daemon.default.json`, the base's file from before Task 7:

```json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
```

`sandboxes/linux/addons/docker/files/usr/local/share/sandbox/vscode/docker.json`:

```json
{
  "docker.lsp.telemetry": "off"
}
```

`sandboxes/linux/addons/docker/addon.yaml`:

```yaml
name: docker
title: Docker
description: >-
  Docker Engine 29.8.1 with Buildx and Compose in every node, and Docker's extension for VS Code.
install: |
  # dockerd waits until its packages are all in place: the entrypoint starts it once this file
  # goes. A level build runs no entrypoint, and a node deletes the file as it starts
  touch /run/sandbox-dockerd.stopped
  # Docker's own apt repository, its key checked against the SHA-256 pinned here
  # (fingerprint 9DC858229FC7DD38854AE2D88D81803C0EBFCD88)
  key=$(get https://download.docker.com/linux/ubuntu/gpg 1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570 docker.asc)
  install -m 644 "$key" /etc/apt/keyrings/docker.asc
  printf '%s\n' 'Types: deb' 'URIs: https://download.docker.com/linux/ubuntu' 'Suites: resolute' 'Components: stable' \
    'Signed-By: /etc/apt/keyrings/docker.asc' >/etc/apt/sources.list.d/docker.sources
  echo "Installing Docker Engine 29.8.1"
  v=1~ubuntu.26.04~resolute
  packages install docker-ce=5:29.8.1-$v docker-ce-cli=5:29.8.1-$v containerd.io=2.3.5-$v \
    docker-buildx-plugin=0.37.1-$v docker-compose-plugin=5.5.1-$v
  # held, so an upgrade in a node keeps the versions the lessons were written with
  apt-mark hold docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin >/dev/null
  case $(uname -m) in
    aarch64) a=arm64 sum=ba096e6a084d359fd5ad039154885cd05bafdeb1e8fbe2cedd4c20dae8e6b107 ;;
    x86_64) a=x64 sum=8df8ddd95ec8278190973fe95e6ad8fcb9418d0daab65b105786510fc4625938 ;;
    *) echo "No pinned downloads for $(uname -m)" >&2; exit 1 ;;
  esac
  echo "Installing Docker's VS Code extension 0.18.0"
  vsix "https://open-vsx.org/api/docker/docker/linux-$a/0.18.0/file/docker.docker-0.18.0@linux-$a.vsix" "$sum"
  # a running node starts dockerd now, and waits until it answers; VS Code starts again, with the
  # extension and its setting
  if [ -e /run/sandbox-dockerd.pid ]; then sandbox-dockerd start; fi
  sandbox-editor restart
remove: |
  # dockerd stops while its command is still there; an install that failed early left none
  if command -v dockerd >/dev/null; then sandbox-dockerd stop; fi
  packages remove docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  rm -f /etc/apt/keyrings/docker.asc /etc/apt/sources.list.d/docker.sources
  # what dockerd and containerd mounted, the deepest first, and then their state, sockets and log.
  # A mount a parent's lazy unmount already took fails its own, which must not stop the remove:
  # what is still mounted makes the find below fail, and that one does stop it
  awk '$2 ~ "^/(var/lib/docker|run/docker|run/containerd)/" {print $2}' /proc/mounts | sort -r | xargs -r -n1 umount -l 2>/dev/null || true
  find /var/lib/docker -mindepth 1 -delete
  rm -rf /etc/docker /var/lib/containerd /run/docker /run/containerd /run/docker.sock /run/docker.pid \
    /var/log/dockerd.log /root/.docker
  # the group docker-ce made, which purging it leaves, and the folders its socket's links were in,
  # which no unit of the base has
  if getent group docker >/dev/null; then groupdel docker; fi
  rmdir /etc/systemd/system/sockets.target.wants /var/lib/systemd/deb-systemd-helper-enabled/sockets.target.wants 2>/dev/null || true
  # the entrypoint starts dockerd again once a later install brings it back
  rm -f /run/sandbox-dockerd.stopped /run/sandbox-dockerd.failed
  vsix remove docker.docker
  sandbox-editor restart
files: files/
ready: { run: "docker version --format '{{.Server.Version}}'", timeout: 90 }
reset: |
  # Docker's default configuration first, so what follows cleans the default data root, and a
  # daemon that a broken daemon.json kept from starting comes back
  sandbox-dockerd config-reset >/dev/null 2>&1
  sandbox-dockerd start >/dev/null
  docker ps -aq | xargs -r docker rm -f >/dev/null 2>&1
  docker volume ls -q | xargs -r docker volume rm -f >/dev/null 2>&1
  docker network prune -f >/dev/null 2>&1
  docker builder prune -af >/dev/null 2>&1
  docker buildx history rm --all >/dev/null 2>&1
  # only the images no tag names: the ones lessons pulled stay, so the next lesson does not
  # download them again
  docker image prune -f >/dev/null 2>&1
```

Why the install holds `dockerd`: the entrypoint's loop starts `dockerd` as soon as the binary exists. apt unpacks `docker-ce` before it configures `iptables`, whose alternatives `dockerd` needs. A `dockerd` started in between exits at once, and three such exits leave it marked failed.

Why `remove` clears the hold: `sandbox-dockerd stop` sets it. Left behind, it would keep the next install's `dockerd` from starting.

- [ ] **Step 4: Write the clean test**, `sandboxes/linux/manifest.sh`, mode 644:

```sh
#!/bin/sh
# The add-ons' clean test (the add-ons spec, section 3): every file in this node outside the
# folders that change on their own, one line each, with its type, mode, owner and group, and the
# SHA-256 of its content or where a link points. A list taken before an add-on goes on and one
# taken after it comes off again must be the same. Not part of the image: copy it into a node and
# run it there as root. Without -e: a file that vanishes as find walks says so on stderr, and the
# list goes on.
set -uf
# the folders that change on their own: the kernel's, /run and /tmp; logs and caches, the
# add-ons' downloads among them; apt's package lists; dpkg's and the account files' backups; what
# VS Code writes as it runs; the learner's folder; and the node's volume
prune='( -path /proc -o -path /sys -o -path /dev -o -path /run -o -path /tmp -o -path /var/log
  -o -path /var/cache -o -path /var/lib/apt/lists -o -name *-old -o -regex /etc/[^/]*-
  -o -path /root/.openvscode-server -o -path /root/lab -o -path /var/lib/docker ) -prune -o'
{
  # shellcheck disable=SC2086 # the words of the expression, which set -f keeps from globbing
  find / $prune -printf 'm\t%p\t%y %m %u:%g %l\n'
  # shellcheck disable=SC2086
  find / $prune -type f -exec sha256sum {} + | sed 's/^\([0-9a-f]*\)  /h\t\1\t/'
} | awk -F '\t' '$1 == "m" { m[$2] = $3; next } { h[$3] = $2 } END { for (p in m) print p, m[p] h[p] }' | LC_ALL=C sort
```

- [ ] **Step 5: Run the tests to see them pass**

Run: `bun test apps/runner/src/__tests__/profiles.test.ts`
Expected: PASS.

- [ ] **Step 6: Gate and commit**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t9.log
git add sandboxes/linux/addons/docker sandboxes/linux/manifest.sh apps/runner/src/__tests__/profiles.test.ts
git commit -F <scratch>/msg-t9.txt   # sandboxes: Docker is an add-on of the linux base, which installs it into the running nodes and takes it off them again
```

- [ ] **Step 7: Start the base, and take the manifest before Docker**

The runner holds the profiles it loaded, so restart it from the checkout. Its start removes every sandbox container. The base's hash did not change, so the next start builds nothing.

Run, in the background: `bun <scratch>/sy.ts ensure linux 1 ><scratch>/t9-ensure.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t9-ensure.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 300 && tail -n 2 <scratch>/t9-ensure.log`
Expected: `<n>s ready`, then `<n>s ok`, with no build phase.

Run: `docker cp sandboxes/linux/manifest.sh switchyard-linux-1:/tmp/manifest.sh && docker exec switchyard-linux-1 sh /tmp/manifest.sh ><scratch>/t9-before.txt && wc -l <scratch>/t9-before.txt`
Expected: tens of thousands of lines, and no error.

- [ ] **Step 8: Turn Docker on in the running node, and use it**

Check the disk first. Run: `df -h /System/Volumes/Data`
Expected: at least 2 GB available. The install downloads about 100 MB, and the snapshot in Step 11 adds a level of a few hundred MB.

Run, in the background: `bun <scratch>/sy.ts addons linux docker ><scratch>/t9-on.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t9-on.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 900 && cat <scratch>/t9-on.log`
Expected:
- `wanted {"linux":["docker"]}`;
- `docker:installing@1`;
- `docker:ready 29.8.1`;
- and the last line `<n>s ok`.

The install's lines are in `<scratch>/runner.log`, from `Installing Docker Engine 29.8.1` to `Installing Docker's VS Code extension 0.18.0`.

Create `<scratch>/scripts/t9-on.sh`:

```sh
# Task 9's checks in node 1 with Docker on: the pinned packages, held; the mirror; a container of
# an image built FROM scratch, whose one file is the static tini Docker ships; the daemon's
# controls; the extension and its setting
set -u
docker version --format '{{.Server.Version}} {{.Client.Version}}'
dpkg-query -W -f='${Package} ${Version}\n' docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin | sort
apt-mark showhold
docker info --format '{{.RegistryConfig.Mirrors}}'
d=$(mktemp -d)
cp /usr/sbin/docker-init "$d/tini"
printf 'FROM scratch\nCOPY tini /tini\nENTRYPOINT ["/tini", "--version"]\n' >"$d/Dockerfile"
docker build -q -t t9-scratch "$d" >/dev/null && docker run --name t9-left t9-scratch
sandbox-dockerd restart; echo "restart exit $?"
sandbox-dockerd status | cut -d, -f1
ls /opt/vscode-extensions
jq -c '{start: ."workbench.startupEditor", docker: ."docker.lsp.telemetry"}' /root/.openvscode-server/data/Machine/settings.json
```

Run: `docker cp <scratch>/scripts/t9-on.sh switchyard-linux-1:/tmp/t9-on.sh && docker exec switchyard-linux-1 sh /tmp/t9-on.sh`
Expected, line by line:

```text
29.8.1 29.8.1
containerd.io 2.3.5-1~ubuntu.26.04~resolute
docker-buildx-plugin 0.37.1-1~ubuntu.26.04~resolute
docker-ce 5:29.8.1-1~ubuntu.26.04~resolute
docker-ce-cli 5:29.8.1-1~ubuntu.26.04~resolute
docker-compose-plugin 5.5.1-1~ubuntu.26.04~resolute
containerd.io
docker-buildx-plugin
docker-ce
docker-ce-cli
docker-compose-plugin
[http://mirror:5000/]
tini version 0.19.0 - git.de40ad0
restart exit 0
running
docker.docker-0.18.0
extensions.json
redhat.vscode-yaml-1.25.0
{"start":"none","docker":"off"}
```

- [ ] **Step 9: A soft reset runs Docker's reset**

The container `t9-left` from Step 8 has exited and is still there.

Run, in the background: `bun <scratch>/sy.ts reset soft ><scratch>/t9-soft.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t9-soft.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 300 && tail -n 1 <scratch>/t9-soft.log`
Expected: `<n>s ok`.

Create `<scratch>/scripts/t9-reset.sh`:

```sh
# after a soft reset: no containers or volumes, and the tagged image kept
docker ps -aq | wc -l
docker volume ls -q | wc -l
docker image ls --format '{{.Repository}}'
```

Run: `docker cp <scratch>/scripts/t9-reset.sh switchyard-linux-1:/tmp/t9-reset.sh && docker exec switchyard-linux-1 sh /tmp/t9-reset.sh`
Expected:

```text
0
0
t9-scratch
```

- [ ] **Step 10: Turn Docker off, and compare the manifests**

Run, in the background: `bun <scratch>/sy.ts addons linux ><scratch>/t9-off.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t9-off.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 300 && cat <scratch>/t9-off.log`
Expected:
- `wanted {"linux":[]}`;
- a line with `docker:removing@1`;
- then a `ready` line that names no add-on;
- and the last line `<n>s ok`.

Create `<scratch>/scripts/t9-off.sh`:

```sh
# Task 9's checks in node 1 after Docker comes off: no Docker, an empty volume, no group, no
# extension, the base's settings, and the message the Docker commands give
set -u
which docker dockerd containerd; echo "which exit $?"
ls -A /var/lib/docker | wc -l
getent group docker; echo "group exit $?"
ls /opt/vscode-extensions
jq -c '{start: ."workbench.startupEditor", docker: has("docker.lsp.telemetry")}' /root/.openvscode-server/data/Machine/settings.json
sandbox-dockerd status; echo "status exit $?"
```

Run: `docker cp <scratch>/scripts/t9-off.sh switchyard-linux-1:/tmp/t9-off.sh && docker exec switchyard-linux-1 sh /tmp/t9-off.sh`
Expected:

```text
which exit 1
0
group exit 2
extensions.json
redhat.vscode-yaml-1.25.0
{"start":"none","docker":false}
Docker is not installed. Turn on the Docker add-on on the sandbox page.
status exit 1
```

The reset emptied `/tmp`, so copy the clean test in again.

Run: `docker cp sandboxes/linux/manifest.sh switchyard-linux-1:/tmp/manifest.sh && docker exec switchyard-linux-1 sh /tmp/manifest.sh ><scratch>/t9-after.txt && diff <scratch>/t9-before.txt <scratch>/t9-after.txt`
Expected: no output, and exit 0.

A line in the diff is a change `remove` missed. Make `remove` undo it, then run the tests, the gate and Steps 7 to 10 again, and commit the fix:

```bash
git commit -F <scratch>/msg-t9-fix.txt   # sandboxes: turning Docker off also undoes <what the line showed>
```

- [ ] **Step 11: On again from the cache, then a snapshot that starts in seconds**

Run, in the background: `bun <scratch>/sy.ts addons linux docker ><scratch>/t9-again.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t9-again.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 600 && tail -n 1 <scratch>/t9-again.log`
Expected: `<n>s ok`, in less time than Step 8 took.

Run: `grep -E 'Need to get' <scratch>/runner.log | tail -n 2`
Expected: two lines. Step 8's ends `Need to get <size> of archives.`, and this one's `Need to get 0 B/<size> of archives.`: apt took every package from the add-on's cache.

A hard reset starts the sandbox again, and the start builds the snapshot of what is on.

Run, in the background: `bun <scratch>/sy.ts reset hard ><scratch>/t9-hard1.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t9-hard1.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 900 && tail -n 1 <scratch>/t9-hard1.log`
Expected: `<n>s ok`.

Run: `grep -c 'Adding Docker to the Linux image' <scratch>/runner.log; docker image ls --filter label=dev.switchyard.addons=docker --format '{{.Repository}}:{{.Tag}}'; docker exec switchyard-linux-1 docker version --format '{{.Server.Version}}'`
Expected: `1`, one `switchyard-sandbox-linux:<12 hex>` image, and `29.8.1`.

Run, in the background: `bun <scratch>/sy.ts reset hard ><scratch>/t9-hard2.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t9-hard2.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 300 && tail -n 1 <scratch>/t9-hard2.log; grep -c 'Adding Docker to the Linux image' <scratch>/runner.log`
Expected:
- `<n>s ok`, with `<n>` under 60, where the first hard reset took minutes;
- still `1`: the second start built nothing.

- [ ] **Step 12: Say the add-on's size, turn it off, and leave nothing behind**

Run: `docker history --format '{{.Size}}' "$(docker image ls --filter label=dev.switchyard.addons=docker --format '{{.Repository}}:{{.Tag}}')" | head -n 1`
Expected: the Docker level's own layer, a few hundred MB, such as `390MB`.

Add its size, rounded to tens of MB, to the end of the description in `sandboxes/linux/addons/docker/addon.yaml`: `About <N> MB on disk.` The hash covers `install` and the files only, so the snapshot stays.

Turn Docker off again, as nothing was wanted before this task:

Run, in the background: `bun <scratch>/sy.ts addons linux ><scratch>/t9-last.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t9-last.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 300 && tail -n 1 <scratch>/t9-last.log`
Expected: `<n>s ok`.

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t9b.log
git add sandboxes/linux/addons/docker/addon.yaml
git commit -F <scratch>/msg-t9b.txt   # sandboxes: the Docker add-on says how much disk it takes
```

Restart the runner. Its start removes the sandbox's container and sweeps the images no start needs, the Docker level among them, since nothing is on.

Run: `docker image ls --filter label=dev.switchyard=image --format '{{.Repository}}:{{.Tag}} [{{.Label "dev.switchyard.addons"}}]'`
Expected: one image each for `docker`, `linux` and `rust`, each with `[]`.

Run: `docker volume ls --filter name=switchyard --format '{{.Name}}'`
Expected: `switchyard-addons`, `switchyard-build-cache` and `switchyard-mirror`.

### Task 10: The Rust add-on, and the Rust course moves onto it

**Files:**
- Create: `sandboxes/linux/addons/rust/addon.yaml`.
- Move, unchanged, from `sandboxes/rust/files/` to `sandboxes/linux/addons/rust/files/`:
  - `opt/sy-crates/Cargo.toml`, `Cargo.lock` and `src/lib.rs`;
  - `root/.gdbinit` and `root/.lldbinit`;
  - `usr/local/bin/sy-build`, `sy-lint`, `sy-run` and `sy-test`.
- Create: `sandboxes/linux/addons/rust/files/etc/profile.d/rust.sh` and `sandboxes/linux/addons/rust/files/usr/local/share/sandbox/vscode/rust.json`.
- Delete: `sandboxes/rust/`, with its `profile.yaml`, its `etc/profile.d/switchyard.sh` and Neovim's `root/.config/nvim/init.lua`.
- Modify: `courses/rust/course.yaml`, its `sandbox:` line.
- Test: `apps/runner/src/__tests__/profiles.test.ts`.
- Scratch, not committed: `<scratch>/scripts/t10-on.sh`, `<scratch>/scripts/t10-off.sh` and `<scratch>/scripts/t10-miri.sh`.

**Interfaces:**
- Consumes:
  - Task 3: the compiler checks a level's `addons` against its profile's add-ons;
  - Task 4: the scripts' environment, with `HOME=/root` and `/usr/local/lib/sandbox` first on the `PATH`;
  - Task 5: an add-on's `memory` raises the nodes' limit before its install;
  - Task 6: the runner's start removes the images of profiles the repo no longer has;
  - Task 7: `packages`, `stash`, `vsix`, `get` and `sandbox-editor restart`;
  - Task 9: `sandboxes/linux/manifest.sh`, and the test "writes every add-on's scripts as plain sh…".
- Produces:
  - the `rust` add-on of `linux`, titled `Rust`, with `memory: 2560`;
  - the Rust course on `{ profile: linux, addons: [rust], nodes: 1 }`, whose node is `switchyard-linux-1`;
  - the toolchains on the `PATH` through links in `/usr/local/bin`, named in `/usr/local/share/sandbox/cargo-bin`, as before.

- [ ] **Step 1: Write the failing tests** in `apps/runner/src/__tests__/profiles.test.ts`

- Delete the test "loads the rust profile, with the grading helpers".
- In "writes every add-on's scripts as plain sh and its settings as JSON…", the names become `["docker", "rust"]`.
- Append:

```ts
it("gives the linux base the Rust add-on in place of the rust profile: the pinned toolchains and tools, a stash, the graders and VS Code's Rust settings", () => {
  const m = loadProfiles(findRoot(import.meta.dir))
  expect(m.has("rust")).toBe(false)
  const r = get(m, "linux").addons.find((a) => a.addon.name === "rust")
  if (!r) throw new Error("the rust add-on is missing")
  expect(r.addon.title).toBe("Rust")
  expect(r.addon.memory).toBe(2560)
  expect(r.addon.ready).toEqual({ run: "rustc --version | cut -d' ' -f2", timeout: 120 })
  expect(r.addon.install).toContain("rustup/archive/1.29.1/")
  expect(r.addon.install).toContain("--default-toolchain 1.99.0")
  expect(r.addon.install).toContain("toolchain install --no-self-update nightly-2026-10-11")
  expect(r.addon.install).toContain("if stash restore $keep; then")
  expect(r.addon.install).toContain("stash save $keep")
  expect(r.addon.install).not.toMatch(/nvim|neovim/i)
  expect(r.addon.remove).toContain("rm -rf /root/.rustup /root/.cargo /root/.cache/miri")
  expect(r.addon.reset).toContain("rustup override unset --path")
  expect(r.files.map((f) => `${f.name} ${f.mode.toString(8)}`)).toEqual([
    "etc/profile.d/rust.sh 644",
    "opt/sy-crates/Cargo.lock 644",
    "opt/sy-crates/Cargo.toml 644",
    "opt/sy-crates/src/lib.rs 644",
    "root/.gdbinit 644",
    "root/.lldbinit 644",
    "usr/local/bin/sy-build 755",
    "usr/local/bin/sy-lint 755",
    "usr/local/bin/sy-run 755",
    "usr/local/bin/sy-test 755",
    "usr/local/share/sandbox/vscode/rust.json 644",
  ])
  const settings = r.files.find((f) => f.name === "usr/local/share/sandbox/vscode/rust.json")
  expect(JSON.parse(new TextDecoder().decode(settings?.content ?? new Uint8Array()))).toEqual({
    "rust-analyzer.server.path": "/root/.cargo/bin/rust-analyzer",
    "rust-analyzer.check.command": "clippy",
    "[rust]": { "editor.defaultFormatter": "rust-lang.rust-analyzer" },
    "[toml]": { "editor.defaultFormatter": "tamasfe.even-better-toml" },
  })
})
```

- [ ] **Step 2: Run them to see them fail**

Run: `bun test apps/runner/src/__tests__/profiles.test.ts`
Expected: FAIL, 2 tests:
- the Rust test, where `m.has("rust")` is `true`;
- the add-ons test, which gets `["docker"]` where it wants `["docker", "rust"]`.

- [ ] **Step 3: Move the Rust files into the add-on, and delete the rust profile**

```bash
mkdir -p sandboxes/linux/addons/rust/files/root sandboxes/linux/addons/rust/files/usr/local
git mv sandboxes/rust/files/opt sandboxes/linux/addons/rust/files/opt
git mv sandboxes/rust/files/root/.gdbinit sandboxes/rust/files/root/.lldbinit sandboxes/linux/addons/rust/files/root/
git mv sandboxes/rust/files/usr/local/bin sandboxes/linux/addons/rust/files/usr/local/bin
git rm -q -r sandboxes/rust
```

Run: `git status --short sandboxes | sort; /bin/ls sandboxes`
Expected:
- nine renames into `sandboxes/linux/addons/rust/files/`;
- `D` for `sandboxes/rust/profile.yaml`, `sandboxes/rust/files/etc/profile.d/switchyard.sh` and `sandboxes/rust/files/root/.config/nvim/init.lua`;
- and the folders `docker` and `linux`.

Create `sandboxes/linux/addons/rust/files/etc/profile.d/rust.sh`, mode 644:

```sh
# The Rust add-on's shell setup: rustup's commands, Cargo's, and what cargo install adds
export PATH="$HOME/.cargo/bin:$PATH"
```

Create `sandboxes/linux/addons/rust/files/usr/local/share/sandbox/vscode/rust.json`:

```json
{
  "rust-analyzer.server.path": "/root/.cargo/bin/rust-analyzer",
  "rust-analyzer.check.command": "clippy",
  "[rust]": { "editor.defaultFormatter": "rust-lang.rust-analyzer" },
  "[toml]": { "editor.defaultFormatter": "tamasfe.even-better-toml" }
}
```

What each setting is for:
- **`rust-analyzer.server.path`:** the extension runs the toolchain's own server, through rustup's proxy, not the copy in its VSIX. The server is then the compiler's version.
- **`rust-analyzer.check.command`:** clippy's lints show beside rustc's errors as you save.
- **The formatters:** rustfmt, through rust-analyzer, for Rust files, and Taplo, through Even Better TOML, for `Cargo.toml`.

- [ ] **Step 4: Write the add-on**, `sandboxes/linux/addons/rust/addon.yaml`:

```yaml
name: rust
title: Rust
description: >-
  Rust 1.99.0 with rustup and Cargo, the nightly with Miri, the tools and crates the course uses,
  and rust-analyzer, CodeLLDB and Even Better TOML for VS Code.
install: |
  echo "Installing the compilers, debuggers and libraries the course uses"
  packages install build-essential pkg-config libssl-dev gdb lldb valgrind musl-tools ripgrep
  # bindgen loads libclang and clang's own headers, from the LLVM release Ubuntu's lldb comes from,
  # without the static libraries in libclang-dev that bindgen never loads
  llvm=$(dpkg-query -W -f '${Depends}' lldb | sed -n 's/.*lldb-\([0-9][0-9]*\).*/\1/p')
  [ -n "$llvm" ] || { echo "Could not tell which LLVM release Ubuntu's lldb is" >&2; exit 1; }
  packages install "libclang1-$llvm" "libclang-common-$llvm-dev"
  # the pinned downloads for this machine's architecture, each with its SHA-256
  case $(uname -m) in
    aarch64) t=aarch64 a=arm64 \
      ru=15f6e4ce9f583b929c996c91562bad6d4454f3281de858b02cdfdef615fac433 \
      wt=ca14988c6da3d92512bd9c3bad6cbd06b1f5743b6911a9e709f1a6fa30637d7f \
      sc=58531fa492d237c71b97d113a6d2a36209d96105956569cd0406aa66226ac928 \
      ra=15fa4fd8fae141b0faeea72ad3bbcf870b8dc3ab568da7413c7c4be75e1ff8c1 \
      cl=0887f67d440554617894266f80706b700907c36b95e6e49d23b95a0e05318101 ;;
    x86_64) t=x86_64 a=x64 \
      ru=dda7234360b7f578ca8b0ddcb80145646fa61a67c1720a5abc7051b35c9fcb71 \
      wt=a4d6e9e3a5a60f527cf7793d674c48930c80c2e8977995b8a275cad3254b9322 \
      sc=cacadafaa5cd27ae6d05a74a103266917ebab4c5e43c898360e177d4fbf06a65 \
      ra=fb8db7cf9f3a8a17ba5a873fad70d650ad32900a8a8465489c2d98fdc389681c \
      cl=1cd7f386598022b51a5b93b9ffa23e812b23f519cfe1833384ec4bef4bfd1be1 ;;
    *) echo "There is no Rust add-on for $(uname -m)" >&2; exit 1 ;;
  esac
  gh=https://github.com
  export PATH=/root/.cargo/bin:$PATH
  # what the first install builds, kept in the add-on's stash: rustup's and Cargo's homes, Miri's
  # sysroot and the two downloaded programs. Every later install, on any node and in any snapshot,
  # restores them in seconds
  keep="/root/.rustup /root/.cargo /root/.cache/miri /usr/local/bin/wasmtime /usr/local/bin/cargo-semver-checks"
  if stash restore $keep; then
    echo "Restored Rust 1.99.0, the nightly with Miri and the tools from the add-on's stash"
  else
    # nothing a broken stash half unpacked stays in the way
    rm -rf $keep
    w=$(mktemp -d)
    # Rust: rustup from its pinned release, then the course's toolchain with its components and the
    # musl and WASI targets. rustup checks every component against the release's manifest
    echo "Installing Rust 1.99.0 with rustup 1.29.1"
    f=$(get "https://static.rust-lang.org/rustup/archive/1.29.1/$t-unknown-linux-gnu/rustup-init" $ru)
    install -m 755 "$f" "$w/rustup-init"
    "$w/rustup-init" -y -q --no-modify-path --profile minimal --default-toolchain 1.99.0 \
      -c rustfmt -c clippy -c rust-src -c rust-analyzer -c llvm-tools -t $t-unknown-linux-musl -t wasm32-wasip2
    # rustup stays the pinned release: no command updates it on its own
    rustup set auto-self-update disable
    # one compile job per GiB the node can still use, so building the tools below never runs it
    # out of memory. A node's limit is its cgroup's; a level build has none
    m=$(awk '/^MemAvailable/ { print int($2 / 1024) }' /proc/meminfo)
    l=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo max)
    if [ "$l" != max ] && [ $((l / 1048576)) -lt "$m" ]; then m=$((l / 1048576)); fi
    j=$((m / 1024))
    export CARGO_BUILD_JOBS=$((j < 1 ? 1 : j > $(nproc) ? $(nproc) : j))
    # Miri runs on nightly only: one pinned nightly, installed under the name "nightly" so that
    # `cargo +nightly miri test` works as Miri's own docs say, and its sysroot built now
    echo "Installing the nightly toolchain with Miri"
    rustup -q toolchain install --no-self-update nightly-2026-10-11 --profile minimal -c miri -c rust-src
    mv /root/.rustup/toolchains/nightly-2026-10-11-$t-unknown-linux-gnu /root/.rustup/toolchains/nightly-$t-unknown-linux-gnu
    mv /root/.rustup/update-hashes/nightly-2026-10-11-$t-unknown-linux-gnu /root/.rustup/update-hashes/nightly-$t-unknown-linux-gnu
    # Miri's sysroot is keyed on a hash that includes the times of the nightly's rust-src files.
    # The stash and the snapshots keep file times to the second, so their fractions go now, or the
    # first `miri run` after a restore sees another hash and builds the sysroot again
    find "$(rustc +nightly --print sysroot)/lib/rustlib/src" -exec touch -h -d "@$(date +%s)" {} +
    cargo +nightly miri setup >/dev/null
    # tools: wasmtime and cargo-semver-checks from their pinned releases; cargo-expand, cbindgen
    # and the Tokio tutorial's mini-redis built from crates.io at pinned versions
    echo "Installing wasmtime, cargo-semver-checks, cargo-expand, cbindgen and mini-redis"
    f=$(get "$gh/bytecodealliance/wasmtime/releases/download/v49.0.2/wasmtime-v49.0.2-$t-linux.tar.xz" $wt)
    tar -xJf "$f" --strip-components=1 -C /usr/local/bin "wasmtime-v49.0.2-$t-linux/wasmtime"
    f=$(get "$gh/obi1kenobi/cargo-semver-checks/releases/download/v0.51.0/cargo-semver-checks-$t-unknown-linux-gnu.tar.gz" $sc)
    tar -xzf "$f" -C /usr/local/bin cargo-semver-checks
    for crate in cargo-expand@1.0.127 cbindgen@0.29.4 mini-redis@0.4.1; do
      CARGO_TARGET_DIR=$w/target cargo install -q --locked "$crate"
    done
    # the course's crates, fetched now so that builds work offline (Cargo.lock pins them)
    echo "Fetching the crates the course uses"
    cargo fetch -q --locked --manifest-path /opt/sy-crates/Cargo.toml
    rm -rf "$w"
    echo "Keeping Rust in the add-on's stash"
    stash save $keep
  fi
  # every rustup proxy and installed tool on the PATH a check runs with, which has no login shell,
  # and the one VS Code runs with; the list tells the reset which programs are the install's
  for b in /root/.cargo/bin/*; do ln -sf "$b" /usr/local/bin/; done
  ls /root/.cargo/bin >/usr/local/share/sandbox/cargo-bin
  rustup completions bash >/usr/share/bash-completion/completions/rustup
  rustup completions bash cargo >/usr/share/bash-completion/completions/cargo
  # VS Code's Rust extensions, pinned: rust-analyzer's client (the server is the toolchain's),
  # CodeLLDB for the debugger, and Even Better TOML for Cargo.toml
  echo "Installing the rust-analyzer, CodeLLDB and Even Better TOML extensions"
  vsix "https://open-vsx.org/api/rust-lang/rust-analyzer/linux-$a/0.3.3073/file/rust-lang.rust-analyzer-0.3.3073@linux-$a.vsix" $ra
  vsix "$gh/vadimcn/codelldb/releases/download/v1.12.3/codelldb-linux-$a.vsix" $cl codelldb-1.12.3-linux-$a.vsix
  vsix https://open-vsx.org/api/tamasfe/even-better-toml/0.21.2/file/tamasfe.even-better-toml-0.21.2.vsix \
    f3dc44f1c551edef397a79f0f8c5db4066c6a547e210b5c3cec4400bf173b008
  sandbox-editor restart
remove: |
  # the links on the PATH, by the list the install wrote, the completions and the two programs
  if [ -f /usr/local/share/sandbox/cargo-bin ]; then
    while read -r b; do rm -f "/usr/local/bin/$b"; done </usr/local/share/sandbox/cargo-bin
  fi
  rm -f /usr/local/share/sandbox/cargo-bin /usr/local/bin/wasmtime /usr/local/bin/cargo-semver-checks \
    /usr/share/bash-completion/completions/rustup /usr/share/bash-completion/completions/cargo
  # the toolchains, Cargo's home, Miri's sysroot, what the graders built, and the crates' folder,
  # whose files the runner has deleted
  rm -rf /root/.rustup /root/.cargo /root/.cache/miri /var/cache/sy-grade /opt/sy-crates
  # the packages, libclang among them when lldb says which release it is
  set -- build-essential pkg-config libssl-dev gdb lldb valgrind musl-tools ripgrep
  llvm=$(dpkg-query -W -f '${Depends}' lldb 2>/dev/null | sed -n 's/.*lldb-\([0-9][0-9]*\).*/\1/p')
  [ -z "$llvm" ] || set -- "$@" "libclang1-$llvm" "libclang-common-$llvm-dev"
  packages remove "$@"
  vsix remove rust-lang.rust-analyzer
  vsix remove vadimcn.vscode-lldb
  vsix remove tamasfe.even-better-toml
  sandbox-editor restart
files: files/
ready: { run: "rustc --version | cut -d' ' -f2", timeout: 120 }
reset: |
  # what the graders built
  find /var/cache/sy-grade -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null
  # the overrides rustup keeps for folders in /root/lab and /tmp, which the base's reset empties
  # after this one, and for folders already gone
  rustup override list 2>/dev/null | awk '$1 ~ "^/(root/lab|tmp)(/|$)" {print $1}' | while read -r d; do
    rustup override unset --path "$d" >/dev/null 2>&1
  done
  rustup override unset --nonexistent >/dev/null 2>&1
  # programs the learner installed with cargo install; the install's own stay
  for b in /root/.cargo/bin/*; do grep -qx "${b##*/}" /usr/local/share/sandbox/cargo-bin || rm -f "$b"; done
memory: 2560
```

What moved from the old Rust layer, and what changed:
- **The same pinned downloads and the same steps,** from Plan 1's Ubuntu Rust layer.
- **apt goes through `packages`,** which keeps its downloads in the add-on's cache.
- **The stash:** the first install keeps what it built, and every later one restores it.
- **The compile jobs** follow the node's memory limit as well as the machine's, since a live install runs inside a node.
- **The work folder** is a `mktemp -d` folder, not a fixed path in `/tmp`, which is the learner's.
- **The settings** are a file of their own, which `sandbox-editor restart` merges, instead of a `jq` merge in the install.
- **The reset** unsets the overrides for `/root/lab` and `/tmp` itself. It runs before the base's reset, so those folders are still there and `--nonexistent` alone would miss them.
- **The memory,** 2560 MiB, stays until spike L4 measures a node with VS Code, rust-analyzer and a build.

- [ ] **Step 5: Move the course onto the add-on**

In `courses/rust/course.yaml`, `sandbox: { profile: rust, nodes: 1 }` becomes:

```yaml
sandbox: { profile: linux, addons: [rust], nodes: 1 }
```

The course's text still says Neovim until Task 14 rewrites it.

- [ ] **Step 6: Run the tests and the check to see them pass**

Run: `bun test apps/runner/src/__tests__/profiles.test.ts && bun run check`
Expected: PASS, and the check compiles every course with no error.

Run: `git grep -n -E 'profile: rust|sandboxes/rust|nvim/init\.lua' -- ':!docs'`
Expected: no output.

- [ ] **Step 7: Gate and commit**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t10.log
git add -A sandboxes courses/rust/course.yaml apps/runner/src/__tests__/profiles.test.ts
git commit -F <scratch>/msg-t10.txt   # sandboxes: Rust is an add-on of the linux base, the Rust course runs on it, and the Debian rust profile goes
```

- [ ] **Step 8: The runner sweeps the Debian Rust image**

Restart the runner from the checkout. Its start removes every sandbox container, and its sweep removes the image of the `rust` profile, which the repo no longer has.

Run: `docker image ls --filter label=dev.switchyard=image --format '{{.Repository}}:{{.Tag}}'`
Expected: one image for `docker` and one for `linux`, and none for `rust`.

- [ ] **Step 9: Start the base, and take the manifest before Rust**

Run, in the background: `bun <scratch>/sy.ts ensure linux 1 ><scratch>/t10-ensure.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t10-ensure.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 300 && tail -n 1 <scratch>/t10-ensure.log`
Expected: `<n>s ok`.

Run: `docker cp sandboxes/linux/manifest.sh switchyard-linux-1:/tmp/manifest.sh && docker exec switchyard-linux-1 sh /tmp/manifest.sh ><scratch>/t10-before.txt && wc -l <scratch>/t10-before.txt`
Expected: tens of thousands of lines, and no error.

- [ ] **Step 10: Turn Rust on in the running node: the first install builds everything**

Check the disk first. Run: `df -h /System/Volumes/Data`
Expected: at least 8 GB available. The toolchains take about 2 GB in the node, the stash and the downloads about 1 GB, and the snapshot in Step 12 about 2 GB. With less, stop and say how much is free.

Run, in the background: `bun <scratch>/sy.ts addons linux rust ><scratch>/t10-on.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t10-on.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 3600 && cat <scratch>/t10-on.log`
Expected:
- `wanted {"linux":["rust"]}`;
- `rust:installing@1`;
- `rust:ready 1.99.0`;
- the last line `<n>s ok`, after many minutes: this install builds what later ones restore.

Run: `docker inspect -f '{{.HostConfig.Memory}}' switchyard-linux-1; grep -c 'Keeping Rust in the add-on' <scratch>/runner.log`
Expected: `2684354560`, which is 2560 MiB, raised before the install; and `1`.

Create `<scratch>/scripts/t10-on.sh`:

```sh
# Task 10's checks in node 1 with Rust on: the toolchains, the tools, the graders on a new
# project, the extensions and the settings, and the stash
set -u
rustc --version | cut -d' ' -f2
command -v rustc cargo rustup
rustup toolchain list
cargo +nightly miri --version >/dev/null && echo "miri ok"
wasmtime --version | cut -d' ' -f2
cargo semver-checks --version
cargo expand --version
cbindgen --version
command -v mini-redis-server mini-redis-cli
cd /root/lab && cargo new -q t10 && sy-build t10 && sy-run t10
/opt/openvscode-server/bin/openvscode-server --extensions-dir /opt/vscode-extensions --list-extensions --show-versions 2>/dev/null | sort
jq -c '{start: ."workbench.startupEditor", ra: ."rust-analyzer.check.command"}' /root/.openvscode-server/data/Machine/settings.json
ls /var/cache/switchyard/rust | grep -c '^stash-[0-9a-f]*\.tar\.zst$'
```

Run: `docker cp <scratch>/scripts/t10-on.sh switchyard-linux-1:/tmp/t10-on.sh && docker exec switchyard-linux-1 sh /tmp/t10-on.sh`
Expected, line by line, with `<arch>` the node's (`aarch64` on this Mac):

```text
1.99.0
/usr/local/bin/rustc
/usr/local/bin/cargo
/usr/local/bin/rustup
1.99.0-<arch>-unknown-linux-gnu (active, default)
nightly-<arch>-unknown-linux-gnu
miri ok
49.0.2
cargo-semver-checks 0.51.0
cargo-expand 1.0.127
cbindgen 0.29.4
/usr/local/bin/mini-redis-server
/usr/local/bin/mini-redis-cli
ok
Hello, world!
redhat.vscode-yaml@1.25.0
rust-lang.rust-analyzer@0.3.3073
tamasfe.even-better-toml@0.21.2
vadimcn.vscode-lldb@1.12.3
{"start":"none","ra":"clippy"}
1
```

`rustup toolchain list` may say `(default)` alone, as rustup 1.29 words it: that is the same toolchain.

- [ ] **Step 11: Turn Rust off, and compare the manifests**

Run, in the background: `bun <scratch>/sy.ts addons linux ><scratch>/t10-off.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t10-off.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 600 && cat <scratch>/t10-off.log`
Expected: `wanted {"linux":[]}`, a line with `rust:removing@1`, and the last line `<n>s ok`.

Create `<scratch>/scripts/t10-off.sh`:

```sh
# Task 10's checks in node 1 after Rust comes off: no toolchain, no extension, the base's settings
set -u
which rustc cargo rustup gcc; echo "which exit $?"
/opt/openvscode-server/bin/openvscode-server --extensions-dir /opt/vscode-extensions --list-extensions 2>/dev/null
jq -c '{start: ."workbench.startupEditor", ra: has("rust-analyzer.check.command")}' /root/.openvscode-server/data/Machine/settings.json
```

Run: `docker cp <scratch>/scripts/t10-off.sh switchyard-linux-1:/tmp/t10-off.sh && docker exec switchyard-linux-1 sh /tmp/t10-off.sh`
Expected:

```text
which exit 1
redhat.vscode-yaml
{"start":"none","ra":false}
```

Run: `docker exec switchyard-linux-1 sh /tmp/manifest.sh ><scratch>/t10-after.txt && diff <scratch>/t10-before.txt <scratch>/t10-after.txt`
Expected: no output, and exit 0.

A line in the diff is a change `remove` missed. Make `remove` undo it, then run the tests, the gate and Steps 9 to 11 again, and commit the fix:

```bash
git commit -F <scratch>/msg-t10-fix.txt   # sandboxes: turning Rust off also undoes <what the line showed>
```

- [ ] **Step 12: On again from the stash, and a snapshot whose Miri needs no new sysroot**

Run, in the background: `bun <scratch>/sy.ts addons linux rust ><scratch>/t10-again.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t10-again.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 1200 && tail -n 1 <scratch>/t10-again.log; grep -c 'Restored Rust 1.99.0' <scratch>/runner.log`
Expected: `<n>s ok`, in a few minutes where Step 10 took many; and `1`.

Run, in the background: `bun <scratch>/sy.ts reset hard ><scratch>/t10-hard1.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t10-hard1.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 1800 && tail -n 1 <scratch>/t10-hard1.log; grep -c 'Adding Rust to the Linux image' <scratch>/runner.log; grep -c 'Restored Rust 1.99.0' <scratch>/runner.log`
Expected: `<n>s ok`; `1`; and `2`, because the level's build restored the stash too.

Create `<scratch>/scripts/t10-miri.sh`:

```sh
# Miri in a node started from the snapshot: its sysroot is the stashed one, so no build of it
set -u
cd /root/lab && cargo new -q t10m && cd t10m || exit 1
cargo +nightly miri run 2>&1 | grep -c -i 'sysroot'
cargo +nightly miri run 2>/dev/null
```

Run: `docker cp <scratch>/scripts/t10-miri.sh switchyard-linux-1:/tmp/t10-miri.sh && docker exec switchyard-linux-1 sh /tmp/t10-miri.sh`
Expected: `0`, then `Hello, world!`.

Run, in the background: `bun <scratch>/sy.ts reset hard ><scratch>/t10-hard2.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t10-hard2.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 300 && tail -n 1 <scratch>/t10-hard2.log; grep -c 'Adding Rust to the Linux image' <scratch>/runner.log`
Expected: `<n>s ok`, with `<n>` under 90; and still `1`.

- [ ] **Step 13: Say the add-on's size, and keep Rust on**

Run: `docker history --format '{{.Size}}' "$(docker image ls --filter label=dev.switchyard.addons=rust --format '{{.Repository}}:{{.Tag}}')" | head -n 1; docker exec switchyard-linux-1 ls -l /var/cache/switchyard/rust`
Expected: the Rust level's own layer, about 2 GB; and the stash, `stash-<12 hex>.tar.zst`, with its size.

Add the level's size, rounded to tenths of a GB, to the end of the description in `sandboxes/linux/addons/rust/addon.yaml`: `About <N> GB on disk.` The hash covers `install` and the files only, so the snapshot stays.

Rust stays on: Tasks 13 and 14 verify the Rust lessons on it.

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t10b.log
git add sandboxes/linux/addons/rust/addon.yaml
git commit -F <scratch>/msg-t10b.txt   # sandboxes: the Rust add-on says how much disk it takes
```

Restart the runner, so the page shows the new description.

Run: `docker image ls --filter label=dev.switchyard=image --format '{{.Repository}}:{{.Tag}} [{{.Label "dev.switchyard.addons"}}]'`
Expected: the `docker` profile's image, the linux base with `[]`, and the Rust level with `[rust]`.

### Task 11: A lesson asks before it turns on its add-ons, and the site names them

**Files:**
- Modify: `apps/web/src/sandbox/requirement.ts`, `apps/web/src/sandbox/setup.ts`
- Create: `apps/web/src/sandbox/addon-pref.ts`
- Modify: `apps/web/src/sandbox/runner-client.ts`
- Replace: `apps/web/src/sandbox/sandbox-gate.tsx`
- Modify: `apps/web/vite/courses.ts:77`, `apps/web/src/vite-env.d.ts:9`, `apps/web/src/pages/catalog.tsx:68`
- Test: `apps/web/src/sandbox/__tests__/requirement.test.ts`, `apps/web/src/sandbox/__tests__/setup.test.ts`, `apps/web/src/sandbox/__tests__/addon-pref.test.ts` (new)

**Interfaces:**
- Consumes:
  - Task 3: `SandboxReq.addons`.
  - Task 5: `AddonInfo`, `ProfileInfo.addons`, `AddonStatus`, `SandboxInfo.addons`, the error code `"addon-failed"`, the client message `{ t: "addons", id, profile, addons }`, and the server's `{ t: "wanted", wanted }` and `welcome.wanted`.
- Produces:
  - in `requirement.ts`: `AddonNeed`, `addonNeed(req, sb, wanted)`, `machineReq(req)`, `listOf(titles)`, `addonQuestion(addons)`, `addonBanner(need, o, title)`, `firstLine(error)` and `sandboxName(req, profiles)`;
  - in `addon-pref.ts`: `autoAddons()`, `setAutoAddons(on)` and `useAutoAddons()`;
  - in `runner-client.ts`: `RunnerState.wanted: Record<string, string[]>` and `runner.setAddons(profile, names): Promise<SandboxInfo>`;
  - in `virtual:courses`: `profiles[].addons: { name: string; title: string }[]`.

The gate keeps one rule the runner relies on: a start never carries the lesson's add-ons. `ensure` with `addons` turns them on, and only the learner turns them on here, through the question, the auto switch or the sandbox page.

- [ ] **Step 1: Write the failing tests**

Append to `apps/web/src/sandbox/__tests__/requirement.test.ts`, and change its imports:

```ts
import { describe, expect, it } from "bun:test"
import { type AddonStatus, STOPPED } from "@switchyard/kit/protocol"
import { addonBanner, addonNeed, addonQuestion, failureFor, listOf, machineReq, needFor, sandboxName } from "../requirement"
```

```ts
describe("a lesson's add-ons", () => {
  const RUST = { profile: "linux", nodes: 1, addons: ["rust"] }
  const linux = (state: AddonStatus["state"], extra: { node?: number; version?: string; error?: string } = {}) => ({ ...running("linux", 1), addons: [{ name: "rust", state, ...extra }] })

  it("asks for the ones the learner has not turned on, a stopped sandbox included", () => {
    expect(addonNeed(RUST, STOPPED, {})).toEqual({ kind: "missing", names: ["rust"] })
    expect(addonNeed(RUST, running("docker", 1), { linux: ["docker"] })).toEqual({ kind: "missing", names: ["rust"] })
    expect(addonNeed({ ...RUST, addons: ["docker", "rust"] }, STOPPED, { linux: ["docker"] })).toEqual({ kind: "missing", names: ["rust"] })
  })

  it("leaves a start to the machine, and waits while they go on a running one", () => {
    expect(addonNeed(RUST, STOPPED, { linux: ["rust"] })).toEqual({ kind: "ok" })
    expect(addonNeed(RUST, linux("waiting"), { linux: ["rust"] })).toEqual({ kind: "installing", names: ["rust"] })
    expect(addonNeed(RUST, linux("installing", { node: 1 }), { linux: ["rust"] })).toEqual({ kind: "installing", names: ["rust"] })
    expect(addonNeed(RUST, linux("ready", { version: "1.99.0" }), { linux: ["rust"] })).toEqual({ kind: "ok" })
  })

  it("shows a failed install instead of asking again, so it never turns on in a loop", () => {
    expect(addonNeed(RUST, linux("failed", { error: "boom" }), {})).toEqual({ kind: "failed", name: "rust", error: "boom" })
  })

  it("needs nothing for a lesson without add-ons", () => {
    expect(addonNeed({ profile: "linux", nodes: 1 }, STOPPED, {})).toEqual({ kind: "ok" })
    expect(addonNeed(null, STOPPED, {})).toEqual({ kind: "ok" })
  })

  it("starts the machine without them, since only the learner turns them on", () => {
    expect(machineReq({ profile: "linux", nodes: 2, memory: 4096, addons: ["rust"] })).toEqual({ profile: "linux", nodes: 2, memory: 4096 })
    expect(machineReq({ profile: "linux", nodes: 1, addons: ["rust"] })).toEqual({ profile: "linux", nodes: 1 })
    // the machine's need is the same with add-ons or without: they never ask for a start or a switch
    expect(needFor(RUST, running("linux", 1))).toEqual({ kind: "ok" })
    expect(needFor(RUST, STOPPED)).toEqual({ kind: "start" })
  })
})

describe("the words for add-ons", () => {
  const T = (n: string) => ({ docker: "Docker", rust: "Rust" })[n] ?? n

  it("lists titles the way a sentence does", () => {
    expect(listOf(["Rust"])).toBe("Rust")
    expect(listOf(["Docker", "Rust"])).toBe("Docker and Rust")
    expect(listOf(["Docker", "Go", "Rust"])).toBe("Docker, Go and Rust")
  })

  it("asks with each add-on's own description, which says its size", () => {
    expect(addonQuestion([{ title: "Rust", description: "Rust 1.99.0. About 2.4 GB on disk." }])).toEqual({
      title: "Turn on Rust?",
      text: "Rust 1.99.0. About 2.4 GB on disk. It stays on until you turn it off on the sandbox page.",
    })
    expect(addonQuestion([{ title: "Docker", description: "D." }, { title: "Rust", description: "R." }])).toEqual({
      title: "Turn on Docker and Rust?",
      text: "D. R. They stay on until you turn them off on the sandbox page.",
    })
  })

  it("says what the lesson cannot check while they are off, going on, or failed", () => {
    const quiet = { declined: false, error: null }
    expect(addonBanner({ kind: "missing", names: ["rust"] }, quiet, T)).toBeNull()
    expect(addonBanner({ kind: "missing", names: ["rust"] }, { declined: true, error: null }, T)).toEqual({
      text: "This lesson uses Rust, which is off. Tasks that use it cannot be checked yet.",
      button: "Turn on Rust",
    })
    expect(addonBanner({ kind: "installing", names: ["docker", "rust"] }, quiet, T)).toEqual({
      text: "Turning on Docker and Rust. Tasks that use them can be checked once they are on.",
    })
    expect(addonBanner({ kind: "failed", name: "rust", error: "Installing Rust on node 2 failed (exit 100):\nE: Unable to fetch" }, quiet, T)).toEqual({
      text: "Rust did not turn on. Installing Rust on node 2 failed (exit 100). The sandbox page has the rest of its output.",
      button: "Try again",
    })
    expect(addonBanner({ kind: "missing", names: ["rust"] }, { declined: false, error: "The sandbox connection closed." }, T)).toEqual({
      text: "Rust did not turn on. The sandbox connection closed.",
      button: "Try again",
    })
    expect(addonBanner({ kind: "ok" }, { declined: true, error: "x" }, T)).toBeNull()
  })

  it("names a course's sandbox with its add-ons", () => {
    const P = [{ name: "linux", title: "Linux", addons: [{ name: "docker", title: "Docker" }, { name: "rust", title: "Rust" }] }]
    expect(sandboxName({ profile: "linux", nodes: 1, addons: ["rust"] }, P)).toBe("Linux with Rust")
    expect(sandboxName({ profile: "linux", nodes: 1, addons: ["docker", "rust"] }, P)).toBe("Linux with Docker and Rust")
    expect(sandboxName({ profile: "linux", nodes: 1 }, P)).toBe("Linux")
    expect(sandboxName({ profile: "gone", nodes: 1 }, P)).toBe("gone")
    expect(sandboxName(null, P)).toBe("No sandbox")
  })
})
```

Append inside `describe("the sandbox page from a lesson", …)` in `apps/web/src/sandbox/__tests__/setup.test.ts`, which already has `queryOf` and `LESSON`:

```ts
  it("carries the lesson's add-ons there", () => {
    const href = lessonSandboxHref({ profile: "linux", nodes: 1, addons: ["rust"] }, LESSON)
    expect(href.startsWith("#/sandbox?profile=linux&nodes=1&addons=rust&back=")).toBe(true)
    expect(sandboxReqFromQuery(queryOf(href))).toEqual({ profile: "linux", nodes: 1, addons: ["rust"] })
    expect(sandboxReqFromQuery(new URLSearchParams({ profile: "linux", addons: "rust,docker,rust" }))).toEqual({ profile: "linux", nodes: 1, addons: ["docker", "rust"] })
    expect(sandboxReqFromQuery(new URLSearchParams({ profile: "linux", addons: "" }))).toEqual({ profile: "linux", nodes: 1 })
  })

  it("takes no sandbox from add-ons named wrong", () => {
    expect(sandboxReqFromQuery(new URLSearchParams({ profile: "linux", addons: "Rust" }))).toBeNull()
    expect(sandboxReqFromQuery(new URLSearchParams({ profile: "linux", addons: "rust;rm" }))).toBeNull()
    expect(sandboxReqFromQuery(new URLSearchParams({ profile: "linux", addons: Array.from({ length: 33 }, (_, i) => `a${i}`).join(",") }))).toBeNull()
  })
```

Create `apps/web/src/sandbox/__tests__/addon-pref.test.ts`. The module reads the storage when it loads, so the stand-in goes first and the module is imported after it:

```ts
import { expect, it } from "bun:test"

const store = new Map<string, string>()
let refuse = false
const guard = () => {
  if (refuse) throw new DOMException("The storage is off", "SecurityError")
}
const storage = {
  getItem(k: string) {
    guard()
    return store.get(k) ?? null
  },
  setItem(k: string, v: string) {
    guard()
    store.set(k, v)
  },
  removeItem(k: string) {
    guard()
    store.delete(k)
  },
}
Object.defineProperty(globalThis, "localStorage", { value: storage, configurable: true })
const { autoAddons, setAutoAddons } = await import("../addon-pref")

it("keeps the learner's choice in this browser", () => {
  expect(autoAddons()).toBe(false)
  setAutoAddons(true)
  expect(store.get("switchyard.addons.auto")).toBe("on")
  expect(autoAddons()).toBe(true)
  setAutoAddons(false)
  expect(store.has("switchyard.addons.auto")).toBe(false)
  expect(autoAddons()).toBe(false)
})

it("holds the choice for the page when the browser refuses to store it", () => {
  refuse = true
  setAutoAddons(true)
  expect(autoAddons()).toBe(true)
  refuse = false
})
```

- [ ] **Step 2: Run them to see them fail**

Run: `bun test apps/web/src/sandbox/__tests__/requirement.test.ts apps/web/src/sandbox/__tests__/setup.test.ts apps/web/src/sandbox/__tests__/addon-pref.test.ts`
Expected: FAIL. `requirement.test.ts` stops on `Export named 'addonBanner' not found`, `addon-pref.test.ts` on `Cannot find module '../addon-pref'`, and `setup.test.ts` fails its two new tests: the link has no `addons`, and `sandboxReqFromQuery` ignores them.

- [ ] **Step 3: The add-on words and needs, in `apps/web/src/sandbox/requirement.ts`**

Change the import, and add below `failureFor`:

```ts
import type { SandboxInfo, SandboxReq } from "@switchyard/kit/protocol"
```

```ts
/** what a lesson's add-ons lack */
export type AddonNeed =
  | { kind: "ok" }
  /** the lesson's and not the learner's: the gate asks, or turns them on */
  | { kind: "missing"; names: string[] }
  /** on their way into a running sandbox */
  | { kind: "installing"; names: string[] }
  /** the last install of one failed, and it is off again */
  | { kind: "failed"; name: string; error: string }

/**
 * A lesson's add-ons against the learner's set for its profile and the running sandbox. A failed
 * one comes first, so a failure shows instead of turning on again in a loop. Missing ones are
 * asked for before anything else, a start included, so a start builds them into the sandbox's
 * image. The status of an add-on is the sandbox's, whatever profile runs: names are unique.
 */
export function addonNeed(req: SandboxReq | null, sb: SandboxInfo, wanted: Record<string, string[]>): AddonNeed {
  const names = req?.addons ?? []
  if (!req || !names.length) return { kind: "ok" }
  const status = (name: string) => sb.addons?.find((a) => a.name === name)
  for (const name of names) {
    const a = status(name)
    if (a?.state === "failed") return { kind: "failed", name, error: a.error ?? "" }
  }
  const want = wanted[req.profile] ?? []
  const missing = names.filter((n) => !want.includes(n))
  if (missing.length) return { kind: "missing", names: missing }
  // a start in progress shows its own stages; a running sandbox of the profile gets them live
  if (sb.phase !== "ready" || sb.profile !== req.profile) return { kind: "ok" }
  const coming = names.filter((n) => status(n)?.state !== "ready")
  return coming.length ? { kind: "installing", names: coming } : { kind: "ok" }
}

/** what a start asks of the runner: never the add-ons, which a start would turn on unasked */
export function machineReq(req: SandboxReq): SandboxReq {
  return req.memory === undefined ? { profile: req.profile, nodes: req.nodes } : { profile: req.profile, nodes: req.nodes, memory: req.memory }
}

/** "Rust", "Docker and Rust", "Docker, Go and Rust" */
export function listOf(titles: readonly string[]): string {
  return titles.length < 2 ? (titles[0] ?? "") : `${titles.slice(0, -1).join(", ")} and ${titles[titles.length - 1]}`
}

/** the question before a lesson turns add-ons on, with their descriptions, which say their size */
export function addonQuestion(addons: readonly { title: string; description: string }[]): { title: string; text: string } {
  const one = addons.length === 1
  const stays = one ? "It stays on until you turn it off on the sandbox page." : "They stay on until you turn them off on the sandbox page."
  return { title: `Turn on ${listOf(addons.map((a) => a.title))}?`, text: [...addons.map((a) => a.description), stays].join(" ") }
}

/** an error's first line, as a sentence: the runner's add-on errors go on with the install's output */
export const firstLine = (s: string) => s.split("\n")[0].replace(/:$/, ".")

/**
 * The line over a lesson for its add-ons, and its button: none while they are on, or while the
 * question is open or its answer is on its way.
 */
export function addonBanner(
  need: AddonNeed,
  o: { declined: boolean; error: string | null },
  title: (name: string) => string,
): { text: string; button?: string } | null {
  if (need.kind === "ok") return null
  if (need.kind === "failed")
    return { text: `${title(need.name)} did not turn on. ${firstLine(need.error)} The sandbox page has the rest of its output.`, button: "Try again" }
  const names = listOf(need.names.map(title))
  const one = need.names.length === 1
  if (o.error) return { text: `${names} did not turn on. ${o.error}`, button: "Try again" }
  if (need.kind === "installing") return { text: `Turning on ${names}. Tasks that use ${one ? "it" : "them"} can be checked once ${one ? "it is" : "they are"} on.` }
  if (o.declined)
    return { text: `This lesson uses ${names}, which ${one ? "is" : "are"} off. Tasks that use ${one ? "it" : "them"} cannot be checked yet.`, button: `Turn on ${names}` }
  return null
}

/** a requirement's sandbox as the site names it: "Linux with Rust" */
export function sandboxName(
  req: SandboxReq | null,
  profiles: readonly { name: string; title: string; addons?: readonly { name: string; title: string }[] }[],
): string {
  if (!req) return "No sandbox"
  const p = profiles.find((x) => x.name === req.profile)
  const addons = (req.addons ?? []).map((n) => p?.addons?.find((a) => a.name === n)?.title ?? n)
  const title = p?.title ?? req.profile
  return addons.length ? `${title} with ${listOf(addons)}` : title
}
```

- [ ] **Step 4: Links carry the add-ons, in `apps/web/src/sandbox/setup.ts`**

Above `lessonSandboxHref`:

```ts
/** a profile's or an add-on's name: the runner's own rule */
const NAME = /^[a-z][a-z0-9-]*$/
```

In `lessonSandboxHref`, after the `memory` line:

```ts
  if (req.addons?.length) q.set("addons", req.addons.join(","))
```

Replace `sandboxReqFromQuery` with:

```ts
/** the sandbox a lesson asked the page for, or null when the query names none or names it wrong: the runner's own limits */
export function sandboxReqFromQuery(q: URLSearchParams): SandboxReq | null {
  const profile = q.get("profile") ?? ""
  const nodes = Number(q.get("nodes") ?? "1")
  const memory = q.has("memory") ? Number(q.get("memory")) : undefined
  const addons = [...new Set((q.get("addons") ?? "").split(",").filter(Boolean))].sort()
  if (!NAME.test(profile)) return null
  if (!Number.isInteger(nodes) || nodes < 1 || nodes > 9) return null
  if (memory !== undefined && (!Number.isInteger(memory) || memory < 128 || memory > 65_536)) return null
  if (addons.length > 32 || !addons.every((a) => NAME.test(a))) return null
  const req: SandboxReq = memory === undefined ? { profile, nodes } : { profile, nodes, memory }
  return addons.length ? { ...req, addons } : req
}
```

The 33 names in the test are 33 distinct names, so the set does not shrink them below the limit.

- [ ] **Step 5: The auto switch, `apps/web/src/sandbox/addon-pref.ts`**

```ts
/**
 * The learner's choice to have a lesson turn on the add-ons it needs without asking. It is kept in
 * this browser; the sandbox page's switch and the gate's checkbox are the one setting.
 */
import { useSyncExternalStore } from "react"

const KEY = "switchyard.addons.auto"
const listeners = new Set<() => void>()

function read(): boolean {
  try {
    return localStorage.getItem(KEY) === "on"
  } catch {
    return false
  }
}

let auto = read()

export function autoAddons(): boolean {
  return auto
}

export function setAutoAddons(on: boolean) {
  auto = on
  try {
    if (on) localStorage.setItem(KEY, "on")
    else localStorage.removeItem(KEY)
  } catch {
    // a browser that refuses storage keeps the choice for this page
  }
  for (const l of listeners) l()
}

function subscribe(l: () => void) {
  listeners.add(l)
  return () => {
    listeners.delete(l)
  }
}

export function useAutoAddons(): boolean {
  return useSyncExternalStore(subscribe, autoAddons, () => false)
}
```

- [ ] **Step 6: Run the tests to see them pass**

Run: `bun test apps/web/src/sandbox/__tests__/requirement.test.ts apps/web/src/sandbox/__tests__/setup.test.ts apps/web/src/sandbox/__tests__/addon-pref.test.ts`
Expected: PASS, every test, the earlier ones included.

- [ ] **Step 7: The client hears the wanted sets and changes them, in `apps/web/src/sandbox/runner-client.ts`**

`RunnerState` gains, after `sandbox`:

```ts
  /** the add-ons the learner has on, per profile: the runner's settings, the same in every page */
  wanted: Record<string, string[]>
```

The initial state gains `wanted: {}` after `sandbox: STOPPED`. In `onMessage`, `welcome`'s `set` gains `wanted: m.wanted`, and a case follows `"sandbox"`:

```ts
      case "wanted":
        this.set({ wanted: m.wanted })
        break
```

After `startAgain`:

```ts
  /**
   * The add-ons the profile should have on. The runner saves the set and tells every page at once;
   * the answer comes once the running nodes have it, which can take as long as an install.
   */
  setAddons(profile: string, addons: string[]) {
    return this.request<SandboxInfo>((id) => ({ t: "addons", id, profile, addons }), 3_600_000)
  }
```

- [ ] **Step 8: The gate asks first, in `apps/web/src/sandbox/sandbox-gate.tsx`**

Replace the file with:

```tsx
import { createContext, type ReactNode, useEffect, useRef, useState } from "react"

import { Button } from "@/ui/button"
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/ui/alert-dialog"
import { Checkbox } from "@/ui/checkbox"
import { Label } from "@/ui/label"
import type { SandboxReq } from "@switchyard/kit/protocol"
import { setAutoAddons, useAutoAddons } from "./addon-pref"
import { type AddonNeed, addonBanner, addonNeed, addonQuestion, failureFor, machineReq, type Need, needFor } from "./requirement"
import { type RunnerError, runner, useRunner } from "./runner-client"

/** the sandbox the page around a block needs: null = none, undefined = not inside a lesson or exam */
export const SandboxReqContext = createContext<SandboxReq | null | undefined>(undefined)

interface Ask {
  title: string
  text: string
  action: string
  replace: boolean
  /** the action turns the lesson's add-ons on, in place of starting the sandbox */
  turnOn?: boolean
}

/**
 * Brings the sandbox in line with what a lesson or exam needs. It asks first for the add-ons the
 * lesson uses and the learner has not turned on, so a start that follows builds them into the
 * sandbox's image; with the learner's switch on, it turns them on without asking, once per
 * requirement. Then it starts the sandbox when nothing runs, and asks before anything that removes
 * the learner's work (another profile, more memory) or adds nodes.
 *
 * `quiet` leaves a failed start, and the add-ons' installs and failures, to the page around the
 * gate, which shows them with their stages and log: the sandbox page. The banner then says only
 * what nothing else there does, the gate's own requests failing and a question the learner put off.
 */
export function SandboxGate({ req, quiet = false, children }: { req: SandboxReq | null; quiet?: boolean; children?: ReactNode }) {
  // not the logs: the gate has nothing to do for a line of them
  const s = useRunner((x) => ({ status: x.status, sandbox: x.sandbox, profiles: x.profiles, wanted: x.wanted }))
  const connected = s.status === "connected"
  const need: Need = connected ? needFor(req, s.sandbox) : { kind: "ok" }
  const addon: AddonNeed = connected ? addonNeed(req, s.sandbox, s.wanted) : { kind: "ok" }
  const auto = useAutoAddons()
  const [ask, setAsk] = useState<Ask | null>(null)
  const [declined, setDeclined] = useState(false)
  const [addonsDeclined, setAddonsDeclined] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [addonError, setAddonError] = useState<string | null>(null)
  const inFlight = useRef(false)
  const turning = useRef(false)
  /** the requirement whose add-ons were turned on without asking: once, so one turned off elsewhere is asked for */
  const autoDone = useRef("")
  const key = req ? JSON.stringify(req) : ""
  const missing = addon.kind === "missing" ? addon.names.join(",") : ""
  const title = (name: string) => s.profiles.find((p) => p.name === name)?.title ?? name
  const addonInfo = (name: string) => s.profiles.flatMap((p) => p.addons).find((a) => a.name === name) ?? { name, title: name, description: "" }
  const recreate = (memory: number): Ask => ({
    title: "Recreate the sandbox with more memory?",
    text: `This module needs ${memory} MiB per node${s.sandbox.memory ? `, and the running sandbox has ${s.sandbox.memory} MiB` : ""}. Recreating removes everything in the sandbox.`,
    action: "Recreate",
    replace: true,
  })

  const ensure = (replace: boolean) => {
    if (!req || inFlight.current) return
    inFlight.current = true
    setError(null)
    runner
      .ensure(machineReq(req), replace)
      .catch((e: RunnerError) => {
        if (e.code === "needs-recreate") setAsk(recreate(req.memory ?? 0))
        // another start got there first; the switch is asked for once it reports its profile
        else if (e.code !== "profile-mismatch") setError(e.message)
      })
      .finally(() => {
        inFlight.current = false
      })
  }

  /** the lesson's add-ons on, beside what the learner has on */
  const turnOn = () => {
    if (!req?.addons || turning.current) return
    turning.current = true
    setAddonError(null)
    runner
      .setAddons(req.profile, [...new Set([...(s.wanted[req.profile] ?? []), ...req.addons])].sort())
      // a failed install is the add-on's status, with its error, which the banner shows
      .catch((e: RunnerError) => {
        if (e.code !== "addon-failed") setAddonError(e.message)
      })
      .finally(() => {
        turning.current = false
      })
  }

  // biome-ignore lint/correctness/useExhaustiveDependencies: a new requirement clears the last answers and errors
  useEffect(() => {
    setDeclined(false)
    setAddonsDeclined(false)
    setError(null)
    setAddonError(null)
  }, [key])

  // a start from elsewhere, such as "Try again" in the dock or on the sandbox page, answers this
  // gate's error too: once the sandbox fits, the error is an old one, and it would stop the next start
  useEffect(() => {
    if (need.kind === "ok") setError(null)
  }, [need.kind])

  // the same for add-ons turned on from the sandbox page
  useEffect(() => {
    if (addon.kind === "ok") setAddonError(null)
  }, [addon.kind])

  // biome-ignore lint/correctness/useExhaustiveDependencies: react to what changed, not to every render
  useEffect(() => {
    if (addon.kind !== "missing" || addonsDeclined || addonError || ask || turning.current) return
    if (auto && autoDone.current !== key) {
      autoDone.current = key
      turnOn()
      return
    }
    setAsk({ ...addonQuestion(addon.names.map(addonInfo)), action: "Turn on", replace: false, turnOn: true })
  }, [missing, key, addonsDeclined, addonError, ask, auto])

  // biome-ignore lint/correctness/useExhaustiveDependencies: react to what changed, not to every render
  useEffect(() => {
    if (!req || declined || error) return
    // the add-ons are answered first, so a start builds them into the sandbox's image
    if (missing && !addonsDeclined && !addonError) return
    if (need.kind === "start") ensure(false)
    if (need.kind === "switch")
      setAsk({
        title: `Switch the sandbox to ${title(req.profile)}?`,
        text: `This lesson uses ${title(req.profile)}. Switching removes the current ${title(need.from)} sandbox and everything in it.`,
        action: "Switch",
        replace: true,
      })
    if (need.kind === "grow")
      setAsk({
        title: `This module uses ${req.nodes} nodes. Add ${need.add}?`,
        text: `Each node is a separate machine in your sandbox${s.sandbox.memory ? ` with up to ${s.sandbox.memory} MiB of memory` : ""}. What you have on the running nodes stays.`,
        action: `Add ${need.add}`,
        replace: false,
      })
    if (need.kind === "memory") setAsk(recreate(need.memory))
  }, [need.kind, key, declined, error, missing, addonsDeclined, addonError])

  /** the one line over the lesson: a failed start, a question put off, or where its add-ons are */
  const banner = (r: SandboxReq): { text: string; button?: string; onClick: () => void } | null => {
    const failed = failureFor(need, error, s.sandbox.message)
    if (failed && !(quiet && need.kind === "failed")) return { text: `The sandbox did not start: ${failed}`, button: "Try again", onClick: () => ensure(false) }
    if (declined && need.kind !== "ok" && need.kind !== "failed")
      return { text: pendingText(need, r, title), button: "Set up the sandbox", onClick: () => setDeclined(false) }
    if (quiet && (addon.kind === "failed" || addon.kind === "installing")) return null
    const line = addonBanner(addon, { declined: addonsDeclined, error: addonError }, (n) => addonInfo(n).title)
    return line && { ...line, onClick: turnOn }
  }
  const line = req && banner(req)

  return (
    <SandboxReqContext.Provider value={req}>
      <AlertDialog
        open={!!ask}
        onOpenChange={(open) => {
          // "Not now", Escape or a click outside; the action closes the dialog itself
          if (open) return
          if (ask?.turnOn) setAddonsDeclined(true)
          else setDeclined(true)
          setAsk(null)
        }}
      >
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>{ask?.title}</AlertDialogTitle>
            <AlertDialogDescription>{ask?.text}</AlertDialogDescription>
          </AlertDialogHeader>
          {ask?.turnOn && (
            <div className="flex items-center gap-2">
              <Checkbox id="addons-auto" checked={auto} onCheckedChange={(v) => setAutoAddons(v === true)} />
              <Label htmlFor="addons-auto" className="cursor-pointer font-normal">
                Turn on what a course needs without asking
              </Label>
            </div>
          )}
          <AlertDialogFooter>
            <AlertDialogCancel>Not now</AlertDialogCancel>
            <AlertDialogAction
              className={ask?.replace ? "bg-destructive text-white hover:bg-destructive/90" : undefined}
              onClick={(e) => {
                // the dialog's own close would count as "Not now"
                e.preventDefault()
                const a = ask
                setAsk(null)
                if (a?.turnOn) turnOn()
                else ensure(!!a?.replace)
              }}
            >
              {ask?.action}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
      {line && (
        <div className="not-prose mb-6 flex flex-wrap items-center gap-x-3 gap-y-2 rounded-lg border border-dashed px-3 py-2.5 text-sm">
          <span className="min-w-0 flex-1 text-muted-foreground">{line.text}</span>
          {line.button && (
            <Button variant="outline" size="sm" onClick={line.onClick}>
              {line.button}
            </Button>
          )}
        </div>
      )}
      {children}
    </SandboxReqContext.Provider>
  )
}

function pendingText(need: Need, req: SandboxReq, title: (name: string) => string) {
  if (need.kind === "switch")
    return `This lesson uses ${title(req.profile)}, and the sandbox runs ${title(need.from)}. Tasks cannot be checked until it switches.`
  if (need.kind === "grow")
    return `This module uses ${req.nodes} nodes, and the sandbox has ${req.nodes - need.add}. Tasks on the other nodes cannot be checked yet.`
  if (need.kind === "memory") return `This module needs ${need.memory} MiB per node. Tasks may fail until the sandbox is recreated with more memory.`
  return "The sandbox is not running."
}
```

One behaviour changes beyond the add-ons, on the dialog's action. The action used to let the dialog close itself, which runs `onOpenChange(false)` and so counted every accepted question as declined: a switch the learner accepted showed "Tasks cannot be checked until it switches" while it ran. The action now calls `e.preventDefault()` and closes the dialog through `setAsk(null)`, so only "Not now", Escape and a click outside decline.

- [ ] **Step 9: The catalog names the add-ons**

In `apps/web/vite/courses.ts`, the `profiles` line becomes:

```ts
    const profiles = [...readProfiles(root).values()].map(({ name, title, description, nodes, addons }) => ({
      name,
      title,
      description,
      maxNodes: nodes.max,
      addons: addons.map((a) => ({ name: a.name, title: a.title })),
    }))
```

In `apps/web/src/vite-env.d.ts`, the `profiles` type becomes:

```ts
  /** the sandbox profiles in sandboxes/, with their add-ons */
  export const profiles: { name: string; title: string; description: string; maxNodes: number; addons: { name: string; title: string }[] }[]
```

In `apps/web/src/pages/catalog.tsx`, line 68 becomes `const sandbox = sandboxName(course.sandbox, profiles)`, with `import { sandboxName } from "@/sandbox/requirement"`.

- [ ] **Step 10: Check the web app's suite and types**

Run: `bun run --cwd apps/web test 2>&1 | tail -n 4 && bun run --cwd apps/web typecheck && bun run --cwd apps/web lint`
Expected: every test passes, `tsc` prints nothing, and biome reports no errors. The catalog's card for the Rust course, which names `addons: [rust]` since Task 10, is checked in Task 12's screenshots: it reads "Linux with Rust".

- [ ] **Step 11: Gate, commit**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t11.log
git add apps/web/src/sandbox/requirement.ts apps/web/src/sandbox/setup.ts apps/web/src/sandbox/addon-pref.ts apps/web/src/sandbox/runner-client.ts \
  apps/web/src/sandbox/sandbox-gate.tsx apps/web/vite/courses.ts apps/web/src/vite-env.d.ts apps/web/src/pages/catalog.tsx \
  apps/web/src/sandbox/__tests__/requirement.test.ts apps/web/src/sandbox/__tests__/setup.test.ts apps/web/src/sandbox/__tests__/addon-pref.test.ts
git commit -F <scratch>/msg-t11.txt   # web: a lesson asks before it turns on the add-ons it uses, or turns them on itself when the learner said so, and the catalog names them
```

### Task 12: The sandbox page switches add-ons on and off, and starts the machine

**Files:**
- Create: `apps/web/src/ui/switch/switch.tsx` and `apps/web/src/ui/switch/index.ts`, duck-ui's Switch
- Create: `apps/web/src/sandbox/addons-panel.tsx`
- Modify: `apps/web/src/sandbox/sandbox-status.tsx:11` (`Tone` is exported), `apps/web/src/sandbox/setup-progress.tsx:18` (`LogStream` is exported)
- Modify: `apps/web/src/pages/sandbox.tsx`: the Profiles section and `ProfileCard` go; step 3 gets a Start button; the machine card says what the machine is and which add-ons are on
- Test: `apps/web/src/sandbox/__tests__/addons-panel.test.ts` (new)
- Scratch, not committed: `<scratch>/pw/t12-addons.ts`

**Interfaces:**
- Consumes:
  - Task 5: `ProfileInfo.addons`, `AddonStatus`, `SandboxInfo.addons`;
  - Task 11: `RunnerState.wanted`, `runner.setAddons`, `firstLine` from `requirement.ts`, and `useAutoAddons` and `setAutoAddons` from `addon-pref.ts`.
- Produces: `MACHINE = "linux"`, `addonLine(status, wanted, running)`, `switched(wanted, name, on)` and `AddonsPanel`, in `apps/web/src/sandbox/addons-panel.tsx`.

- [ ] **Step 1: Write the failing test**, `apps/web/src/sandbox/__tests__/addons-panel.test.ts`:

```ts
import { describe, expect, it } from "bun:test"

import { addonLine, switched } from "../addons-panel"

describe("an add-on's line on the sandbox page", () => {
  it("says where it is, in the page's own words", () => {
    expect(addonLine(undefined, true, false)).toEqual({ text: "Installs when the sandbox starts", tone: "off" })
    expect(addonLine({ name: "rust", state: "waiting" }, true, false)).toEqual({ text: "Installs when the sandbox starts", tone: "off" })
    expect(addonLine({ name: "rust", state: "waiting" }, true, true)).toEqual({ text: "Installing…", tone: "busy" })
    expect(addonLine({ name: "rust", state: "installing", node: 2 }, true, true)).toEqual({ text: "Installing on node 2…", tone: "busy" })
    expect(addonLine({ name: "docker", state: "ready", version: "29.8.1" }, true, true)).toEqual({ text: "On · 29.8.1", tone: "ok" })
    expect(addonLine({ name: "docker", state: "removing" }, false, true)).toEqual({ text: "Removing…", tone: "busy" })
  })

  it("shows a failed install's first line, and nothing for one that is off", () => {
    const error = "Installing Rust on node 1 failed (exit 1):\nE: Unable to fetch"
    expect(addonLine({ name: "rust", state: "failed", error }, false, true)).toEqual({ text: "Installing Rust on node 1 failed (exit 1).", tone: "bad" })
    expect(addonLine(undefined, false, true)).toBeNull()
  })
})

describe("the set a switch asks for", () => {
  it("adds or takes away its own add-on, and keeps the others, in name order", () => {
    expect(switched(["rust"], "docker", true)).toEqual(["docker", "rust"])
    expect(switched(["docker", "rust"], "docker", false)).toEqual(["rust"])
    expect(switched(["rust"], "rust", true)).toEqual(["rust"])
    expect(switched([], "rust", false)).toEqual([])
  })
})
```

- [ ] **Step 2: Run it to see it fail**

Run: `bun test apps/web/src/sandbox/__tests__/addons-panel.test.ts`
Expected: FAIL with `Cannot find module '../addons-panel'`.

- [ ] **Step 3: Copy duck-ui's Switch into `apps/web/src/ui/switch/`**

The other components in `apps/web/src/ui/` are duck-ui's registry sources (`packages/registry-ui/src/<name>/`), formatted by this repo's biome. `apps/web/src/ui/switch/switch.tsx` is its `switch/switch.tsx`; `toDirection` is already in `apps/web/src/ui/direction/direction.libs.ts`:

```tsx
"use client"

import { cn } from "@gentleduck/libs/cn"
import { checkersStylePattern } from "@gentleduck/motion/variants"
import { useSvgIndicator } from "@gentleduck/primitives/checkers"
import { useDirection } from "@gentleduck/primitives/direction"
import * as React from "react"
import { toDirection } from "../direction/direction.libs"

const Switch = React.forwardRef<
  HTMLInputElement,
  Omit<React.HTMLProps<HTMLInputElement>, "ref"> & {
    indicator?: React.ReactElement
    checkedIndicator?: React.ReactElement
    onCheckedChange?: (checked: boolean) => void
  }
>(({ className, indicator, checkedIndicator, onChange, onCheckedChange, dir, style, ...props }, ref) => {
  const direction = useDirection(toDirection(dir))
  const { indicatorReady, checkedIndicatorReady, inputStyle, SvgIndicator } = useSvgIndicator({
    checkedIndicator,
    indicator,
  })

  return (
    <>
      <input
        className={cn(
          checkersStylePattern({
            indicatorState:
              indicatorReady && checkedIndicatorReady
                ? "both"
                : indicatorReady
                  ? "indicatorReady"
                  : checkedIndicatorReady
                    ? "checkedIndicatorReady"
                    : "default",
            type: "switch",
          }),
          "transition-all transition-discrete duration-[200ms,150ms] ease-(--gentleduck-motion-ease)",
          "[&:before,&:after]:transition-gpu [&:before,&:after]:duration-[inherit] [&:before,&:after]:ease-[inherit] [&:before,&:after]:will-change-[inherit]",
          "[&[dir=ltr]:checked]:after:translate-x-full [&[dir=ltr]]:after:translate-x-0",
          "[&[dir=rtl]:checked]:after:-translate-x-full [&[dir=rtl]]:after:translate-x-0",
          "[&[dir=ltr]:checked]:after:origin-right [&[dir=ltr]:not(:checked)]:after:origin-left",
          "[&[dir=rtl]:checked]:after:origin-left [&[dir=rtl]:not(:checked)]:after:origin-right",
          "active:after:scale-x-125 active:after:scale-y-110",
          className,
        )}
        onChange={(e) => {
          onChange?.(e)
          onCheckedChange?.(e.target.checked)
        }}
        aria-checked={props.checked}
        ref={ref}
        role="switch"
        dir={direction}
        style={{ ...style, ...inputStyle }}
        type="checkbox"
        {...props}
        data-slot="switch"
      />
      <SvgIndicator className="sr-only" />
    </>
  )
})
Switch.displayName = "Switch"

export { Switch }
```

`apps/web/src/ui/switch/index.ts`:

```ts
export { Switch } from "./switch"
```

Run: `bunx biome check --write apps/web/src/ui/switch && git diff --stat -- apps/web/src/ui/switch`
Expected: biome reports no errors. The files are new, so `git diff` prints nothing; what biome changed, if anything, is its own formatting.

- [ ] **Step 4: The panel, `apps/web/src/sandbox/addons-panel.tsx`**

First export what it reuses. In `apps/web/src/sandbox/sandbox-status.tsx`, line 11 becomes `export type Tone = "ok" | "busy" | "off" | "bad"`. In `apps/web/src/sandbox/setup-progress.tsx`, line 18 becomes `export function LogStream({ label, failed = false }: { label: string; failed?: boolean }) {`.

```tsx
/**
 * The sandbox page's add-ons: a switch for each add-on of the machine, where it is, and the
 * runner's output while one goes on or comes off. Every page shows the same switches, since the
 * set is the runner's and it tells every page when it changes.
 */
import type { AddonStatus, ProfileInfo } from "@switchyard/kit/protocol"
import { useState } from "react"

import { cn } from "@/lib/utils"
import { Label } from "@/ui/label"
import { Switch } from "@/ui/switch"
import { setAutoAddons, useAutoAddons } from "./addon-pref"
import { firstLine } from "./requirement"
import { type RunnerError, runner, useRunner } from "./runner-client"
import { StatusDot, type Tone } from "./sandbox-status"
import { LogStream } from "./setup-progress"

/** the machine every course's sandbox builds on: the page starts it and lists its add-ons */
export const MACHINE = "linux"

/** an add-on's line under its description: where it is, or nothing while it is off */
export function addonLine(a: AddonStatus | undefined, wanted: boolean, running: boolean): { text: string; tone: Tone } | null {
  if (a?.state === "installing") return { text: `Installing on node ${a.node ?? 1}…`, tone: "busy" }
  if (a?.state === "removing") return { text: "Removing…", tone: "busy" }
  if (a?.state === "ready") return { text: a.version ? `On · ${a.version}` : "On", tone: "ok" }
  if (a?.state === "failed") return { text: firstLine(a.error ?? "The install failed."), tone: "bad" }
  if (!wanted) return null
  // wanted and not on every node: a running sandbox gets it next, a stopped one when it starts
  return running ? { text: "Installing…", tone: "busy" } : { text: "Installs when the sandbox starts", tone: "off" }
}

/** the set a switch asks for: the add-ons on now, with its own turned on or off */
export const switched = (wanted: readonly string[], name: string, on: boolean) =>
  [...new Set(on ? [...wanted, name] : wanted.filter((n) => n !== name))].sort()

export function AddonsPanel() {
  const s = useRunner((x) => ({ profiles: x.profiles, sandbox: x.sandbox, wanted: x.wanted }))
  const auto = useAutoAddons()
  const [error, setError] = useState<string | null>(null)
  // the running sandbox's add-ons, or the machine's while a profile without any runs, or none does
  const p: ProfileInfo | undefined =
    s.profiles.find((x) => x.name === s.sandbox.profile && x.addons.length > 0) ?? s.profiles.find((x) => x.name === MACHINE)
  if (!p?.addons.length) return null
  const wanted = s.wanted[p.name] ?? []
  const running = s.sandbox.profile === p.name && s.sandbox.phase !== "stopped" && s.sandbox.phase !== "error"
  // an add-on's name is unique across the profiles, so a status names this profile's add-on
  const status = (name: string) => s.sandbox.addons?.find((a) => a.name === name)
  const busy = s.sandbox.addons?.find((a) => a.state === "installing" || a.state === "removing")
  const title = (name: string) => p.addons.find((a) => a.name === name)?.title ?? name
  const set = (name: string, on: boolean) => {
    setError(null)
    runner
      .setAddons(p.name, switched(wanted, name, on))
      // a failed install shows on its row
      .catch((e: RunnerError) => {
        if (e.code !== "addon-failed") setError(e.message)
      })
  }
  return (
    <section aria-labelledby="addons-title" className="flex flex-col gap-4 rounded-xl border bg-card p-5">
      <div className="flex flex-col gap-1">
        <h2 id="addons-title" className="font-semibold">
          Add-ons
        </h2>
        <p className="text-sm leading-6 text-muted-foreground">
          What the {p.title} sandbox has on besides its own tools. An add-on goes into every node when you switch it on, and comes off again when you
          switch it off.
        </p>
      </div>
      <ul className="flex flex-col divide-y">
        {p.addons.map((a) => {
          const line = addonLine(status(a.name), wanted.includes(a.name), running)
          return (
            <li key={a.name} className="flex items-start gap-4 py-3 first:pt-0 last:pb-0">
              <Switch
                id={`addon-${a.name}`}
                checked={wanted.includes(a.name)}
                onCheckedChange={(on) => set(a.name, on)}
                className="mt-0.5 shrink-0"
              />
              <div className="flex min-w-0 flex-col gap-1">
                <Label htmlFor={`addon-${a.name}`} className="w-fit cursor-pointer font-medium">
                  {a.title}
                </Label>
                <p className="text-sm leading-6 text-muted-foreground">{a.description}</p>
                {line && (
                  <p role="status" className={cn("flex items-center gap-2 text-sm", line.tone === "bad" ? "text-destructive" : "text-muted-foreground")}>
                    <StatusDot tone={line.tone} />
                    {line.text}
                  </p>
                )}
              </div>
            </li>
          )
        })}
      </ul>
      {busy && (
        <div className="flex h-[320px] flex-col overflow-hidden rounded-lg border">
          <LogStream label={busy.state === "installing" ? `Installing ${title(busy.name)} on node ${busy.node ?? 1}…` : `Removing ${title(busy.name)}…`} />
        </div>
      )}
      <div className="flex items-center gap-4 border-t pt-4">
        <Switch id="addons-auto-switch" checked={auto} onCheckedChange={setAutoAddons} className="shrink-0" />
        <Label htmlFor="addons-auto-switch" className="cursor-pointer font-normal">
          Turn on what a course needs without asking
        </Label>
      </div>
      {error && <p className="text-sm text-destructive">{error}</p>}
    </section>
  )
}
```

- [ ] **Step 5: Run the test to see it pass**

Run: `bun test apps/web/src/sandbox/__tests__/addons-panel.test.ts`
Expected: PASS, 3 tests.

- [ ] **Step 6: The page, in `apps/web/src/pages/sandbox.tsx`**

Imports:
- drop `RepeatIcon` from the `lucide-react` list;
- drop `import { cn } from "@/lib/utils"` and `import { Badge } from "@/ui/badge"`, which only `ProfileCard` used;
- `import type { ProfileInfo, SandboxReq }` becomes `import type { SandboxReq }`;
- add `import { AddonsPanel, MACHINE } from "@/sandbox/addons-panel"`.

In `Steps`, step 3's stopped branch:

```tsx
        {sb.sandbox.phase === "stopped" ? (
          wanted ? (
            <p className="text-sm leading-6 text-muted-foreground">Starting the {wanted} sandbox…</p>
          ) : (
            <StartMachine />
          )
        ) : (
```

Add after `Steps`:

```tsx
/** with no lesson's sandbox on its way, a start of the machine, with the add-ons switched on below */
function StartMachine() {
  const sb = useSandboxState()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const title = sb.profiles.find((p) => p.name === MACHINE)?.title ?? MACHINE
  const start = () => {
    setBusy(true)
    setError(null)
    runner
      .ensure({ profile: MACHINE, nodes: 1 })
      .catch((e: RunnerError) => setError(e.message))
      .finally(() => setBusy(false))
  }
  return (
    <div className="flex flex-col gap-3">
      <p className="text-sm leading-6 text-muted-foreground">
        No sandbox runs yet. A lesson starts the one it needs, or start the {title} machine now, with the add-ons switched on below.
      </p>
      <Button variant="outline" size="sm" className="w-fit" loading={busy} icon={<PlayIcon />} onClick={start}>
        Start
      </Button>
      {error && <p className="text-sm text-destructive">{error}</p>}
    </div>
  )
}
```

In `Machine`, after `const { nodes, editor } = sb.sandbox`:

```tsx
  const description = described.find((d) => d.name === sb.sandbox.profile)?.description
  const on = (sb.sandbox.addons ?? []).filter((a) => a.state === "ready")
  const addonTitle = (name: string) => sb.profile?.addons.find((a) => a.name === name)?.title ?? name
```

The header block gains the description under the detail:

```tsx
        <p className="text-sm text-muted-foreground">{sb.detail}</p>
        {description && <p className="max-w-3xl text-sm leading-6 text-muted-foreground">{description}</p>}
```

The facts gain a row after `Profile`'s:

```tsx
          {!!sb.profile?.addons.length && (
            <>
              <dt className="text-muted-foreground">Add-ons</dt>
              <dd>{on.length ? on.map((a) => [addonTitle(a.name), a.version].filter(Boolean).join(" ")).join(", ") : "none on"}</dd>
            </>
          )}
```

The nodes table's last header, `Engine`, becomes `Runs`: the cell holds what the profile's ready check printed, Docker's version in the Docker profile and `Ubuntu 26.04` in the machine.

In `SandboxPage`, the Profiles section (`{sb.status === "connected" && sb.profiles.length > 0 && ( <section …> … </section> )}`) becomes:

```tsx
      {sb.status === "connected" && <AddonsPanel />}
```

Delete `ProfileCard` and its doc comment, from `/** one sandbox profile the runner offers` to the end of the file.

Run: `git grep -n -E 'ProfileCard|RepeatIcon|Switch to this profile|one of the profiles below' -- apps/web/src; bun run --cwd apps/web typecheck && bun run --cwd apps/web lint && bun run --cwd apps/web test 2>&1 | tail -n 3`
Expected: no `git grep` output, `tsc` prints nothing, biome reports no errors, and every test passes.

- [ ] **Step 7: Look at the page, the catalog and a lesson's question, in both themes**

Rust is on since Task 10, and Docker is off. The site on :5173 is the dev server, which has these changes already. Count the stash's restores so far:

Run: `/usr/bin/grep -c 'Restored Rust 1.99.0' <scratch>/runner.log`
Expected: a count; note it.

Create `<scratch>/pw/t12-addons.ts`:

```ts
// Task 12: the sandbox page's add-ons in both themes and on a phone, the catalog's name for the
// Rust course, Docker on and off from its switch, and a Rust lesson's question: declined, then
// turned on from its banner, then turned on by itself with the auto switch. Screens go to <shots>.
// Never prints the pairing code.
//   bun <scratch>/pw/t12-addons.ts <shots>
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { chromium, type Page } from "playwright"

const shots = process.argv[2]
const code = (JSON.parse(fs.readFileSync(path.join(os.homedir(), ".config/switchyard/runner.json"), "utf8")) as { token: string }).token
const scrub = (s: string) => s.split(code).join("<secret>")
const SITE = "http://localhost:5173"
const LESSON = `${SITE}/#/learn/rust/getting-started/hello-cargo`
const AUTO = "Turn on what a course needs without asking"
const MIN = 60_000
const t0 = Date.now()
const say = (s: string) => console.log(`${Math.round((Date.now() - t0) / 1000)}s ${scrub(s)}`)

const toggle = (page: Page, title: string) => page.getByRole("switch", { name: title, exact: true })
const statusOf = (page: Page, title: string) => page.locator("li", { has: toggle(page, title) }).getByRole("status")
/** an add-on's switch and its status line, as the page shows them */
async function row(page: Page, title: string) {
  const status = statusOf(page, title)
  return `${title}: ${(await toggle(page, title).isChecked()) ? "on" : "off"} | ${(await status.count()) ? await status.innerText() : "-"}`
}
/** wait until an add-on's status line matches, or until it is gone */
async function until(page: Page, title: string, text: RegExp | null, ms: number) {
  if (text) await statusOf(page, title).filter({ hasText: text }).waitFor({ timeout: ms })
  else await statusOf(page, title).waitFor({ state: "detached", timeout: ms })
  say(await row(page, title))
}
async function sandboxPage(page: Page) {
  await page.goto(`${SITE}/#/sandbox?pair=${code}`)
  await page.getByRole("heading", { name: "Add-ons" }).waitFor({ timeout: 2 * MIN })
}

const browser = await chromium.launch()
try {
  for (const scheme of ["light", "dark"] as const) {
    const ctx = await browser.newContext({ viewport: { width: 1440, height: 1000 }, colorScheme: scheme })
    await ctx.addInitScript(() => localStorage.setItem("switchyard.terminal", "closed"))
    const page = await ctx.newPage()
    await sandboxPage(page)
    await page.getByRole("heading", { name: "Sandbox ready" }).waitFor({ timeout: 2 * MIN })
    say(`${scheme}: ${await row(page, "Docker")}; ${await row(page, "Rust")}`)
    const addons = page.locator("dt", { hasText: /^Add-ons$/ }).locator("xpath=following-sibling::dd[1]")
    say(`${scheme}: the machine card's add-ons: ${await addons.innerText()}`)
    await page.screenshot({ path: `${shots}/t12-sandbox-${scheme}.png`, fullPage: true })
    await page.setViewportSize({ width: 390, height: 900 })
    say(`${scheme}: wider than a phone: ${await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth)}`)
    await page.screenshot({ path: `${shots}/t12-sandbox-${scheme}-phone.png`, fullPage: true })
    await page.setViewportSize({ width: 1440, height: 1000 })
    await page.goto(`${SITE}/#/`)
    await page.getByText("Linux with Rust").first().waitFor({ timeout: MIN })
    say(`${scheme}: "Linux with Rust" in the catalog: ${await page.getByText("Linux with Rust").count()}`)
    await page.screenshot({ path: `${shots}/t12-catalog-${scheme}.png` })
    await ctx.close()
  }

  const ctx = await browser.newContext({ viewport: { width: 1440, height: 1000 }, colorScheme: "dark" })
  await ctx.addInitScript(() => localStorage.setItem("switchyard.terminal", "closed"))
  const page = await ctx.newPage()
  await sandboxPage(page)

  // Docker on, with the runner's output under the list while it installs, then off again
  await toggle(page, "Docker").click()
  await until(page, "Docker", /^Installing on node 1…$/, MIN)
  const panel = page.getByRole("region", { name: "Add-ons" })
  say(`the output under the list: ${await panel.getByRole("log", { name: "The runner's output" }).count()}`)
  await page.screenshot({ path: `${shots}/t12-docker-installing.png`, fullPage: true })
  await until(page, "Docker", /^On · 29\.8\.1$/, 15 * MIN)
  await toggle(page, "Docker").click()
  await until(page, "Docker", null, 10 * MIN)

  // Rust off; a Rust lesson asks, "Not now" leaves the banner, and its button turns Rust on
  await toggle(page, "Rust").click()
  await until(page, "Rust", null, 10 * MIN)
  await page.goto(LESSON)
  const dialog = page.getByRole("alertdialog")
  await dialog.waitFor({ timeout: MIN })
  say(`the question: ${(await dialog.innerText()).replace(/\s+/g, " ")}`)
  await page.screenshot({ path: `${shots}/t12-question.png` })
  await dialog.getByRole("button", { name: "Not now" }).click()
  await page.getByText("This lesson uses Rust, which is off. Tasks that use it cannot be checked yet.").waitFor({ timeout: MIN })
  say("declined: the banner says Rust is off")
  await page.screenshot({ path: `${shots}/t12-declined.png` })
  await page.getByRole("button", { name: "Turn on Rust" }).click()
  const turning = page.getByText("Turning on Rust. Tasks that use it can be checked once it is on.")
  await turning.waitFor({ timeout: MIN })
  say("turned on: the banner says it is turning on")
  await page.screenshot({ path: `${shots}/t12-turning-on.png` })
  await turning.waitFor({ state: "detached", timeout: 30 * MIN })
  say("Rust is on, and the banner is gone")

  // with the auto switch on, the lesson turns Rust on without asking
  await sandboxPage(page)
  await toggle(page, AUTO).click()
  await toggle(page, "Rust").click()
  await until(page, "Rust", null, 10 * MIN)
  await page.goto(LESSON)
  await turning.waitFor({ timeout: MIN })
  say(`auto: questions asked: ${await page.getByRole("alertdialog").count()}`)
  await turning.waitFor({ state: "detached", timeout: 30 * MIN })
  say("auto: Rust is on")
  await sandboxPage(page)
  await toggle(page, AUTO).click()
  say(`${await row(page, "Docker")}; ${await row(page, "Rust")}; auto ${(await toggle(page, AUTO).isChecked()) ? "on" : "off"}`)
  await ctx.close()
  console.log("done")
} catch (e) {
  console.log("FAILED:", scrub(e instanceof Error ? e.message : String(e)))
} finally {
  await browser.close()
}
```

Run, in the background: `mkdir -p <scratch>/shots && bun <scratch>/pw/t12-addons.ts <scratch>/shots ><scratch>/t12-pw.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t12-pw.log '^(done|FAILED)' 3600 && cat <scratch>/t12-pw.log`
Expected, in order:
- for `light`, then `dark`: `Docker: off | -; Rust: on | On · 1.99.0`, `the machine card's add-ons: Rust 1.99.0`, `wider than a phone: false` and `"Linux with Rust" in the catalog: 1`;
- `Docker: on | Installing on node 1…`, `the output under the list: 1`, `Docker: on | On · 29.8.1` and `Docker: off | -`;
- `Rust: off | -`, then `the question: Turn on Rust? <Rust's description> It stays on until you turn it off on the sandbox page. Turn on what a course needs without asking Not now Turn on`;
- `declined: the banner says Rust is off`, `turned on: the banner says it is turning on` and `Rust is on, and the banner is gone`;
- `Rust: off | -`, `auto: questions asked: 0` and `auto: Rust is on`;
- `Docker: off | -; Rust: on | On · 1.99.0; auto off`, then `done`.

Run: `/usr/bin/grep -c 'Restored Rust 1.99.0' <scratch>/runner.log`
Expected: two more than the count noted before the script: both turn-ons restored the stash.

Then look at every screenshot in `<scratch>/shots/t12-*`:
- the sandbox page: the machine card with its description and `Add-ons Rust 1.99.0`; under it the Add-ons card, with a switch, title, description and status line per add-on, and the auto switch under a rule; no Profiles section; both themes legible, and on the phone nothing runs off the screen;
- `t12-docker-installing.png`: "Installing on node 1…" on Docker's row, and the runner's output in a box under the list;
- the question, the declined banner and the turning-on banner, each in the lesson's own layout;
- the catalog's Rust card, whose meta line ends `Linux with Rust`.

A screenshot that shows something else is a defect: fix it, run the tests and Step 7 again.

- [ ] **Step 8: Gate, commit**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t12.log
git add apps/web/src/ui/switch apps/web/src/sandbox/addons-panel.tsx apps/web/src/sandbox/sandbox-status.tsx apps/web/src/sandbox/setup-progress.tsx \
  apps/web/src/pages/sandbox.tsx apps/web/src/sandbox/__tests__/addons-panel.test.ts
git commit -F <scratch>/msg-t12.txt   # web: the sandbox page switches the machine's add-ons on and off and shows each one's state, and starts the machine; the profile cards go
```

### Task 13: Verify runs each lesson with exactly its add-ons, and puts the learner's back

**Files:**
- Create: `apps/runner/src/verify-addons.ts`
- Modify: `apps/runner/src/verify.ts`: the welcome's sets, a set before each start, the learner's sets back at the end
- Test: `apps/runner/src/__tests__/verify-addons.test.ts` (new)

**Interfaces:**
- Consumes:
  - Task 3: `SandboxReq.addons`;
  - Task 5: `welcome.wanted`, the client message `{ t: "addons", id, profile, addons }`, and `sandbox.ensure`'s rule that it adds a request's add-ons and never takes one away.
- Produces: `addonSets(set, learner): { exact(req): Promise<void>; restore(): Promise<void> }` in `apps/runner/src/verify-addons.ts`.

A start adds the add-ons its request names and keeps the others, so a learner's Docker would stay on while verify runs a Rust lesson, and a check that passes only because Docker is there would pass. Verify sets each lesson's add-ons exactly before it starts the lesson's sandbox, and at the end puts back the set the learner had for every profile it changed. A verify stopped with Ctrl-C leaves the last lesson's set; the sandbox page's switches put it back.

- [ ] **Step 1: Write the failing test**, `apps/runner/src/__tests__/verify-addons.test.ts`:

```ts
import { describe, expect, it } from "bun:test"

import { addonSets } from "../verify-addons"

describe("verify's add-ons", () => {
  it("sets each lesson's exact add-ons, then puts back the learner's for every profile it changed", async () => {
    const calls: string[] = []
    const sets = addonSets(
      async (profile, addons) => {
        calls.push(`${profile}: ${addons.join(",")}`)
      },
      { linux: ["docker"] },
    )
    await sets.exact({ profile: "linux", nodes: 1, addons: ["rust"] })
    await sets.exact({ profile: "linux", nodes: 1 })
    await sets.exact({ profile: "linux", nodes: 2 })
    await sets.exact({ profile: "docker", nodes: 3 })
    await sets.restore()
    expect(calls).toEqual(["linux: rust", "linux: ", "linux: docker"])
  })

  it("leaves a learner's set alone when the lessons ask for the same, and takes names in any order", async () => {
    const calls: string[] = []
    const sets = addonSets(
      async (profile, addons) => {
        calls.push(`${profile}: ${addons.join(",")}`)
      },
      { linux: ["docker", "rust"] },
    )
    await sets.exact({ profile: "linux", nodes: 1, addons: ["rust", "docker"] })
    await sets.restore()
    expect(calls).toEqual([])
  })

  it("puts the learner's set back after a set that failed to go on", async () => {
    const calls: string[] = []
    const sets = addonSets(
      async (profile, addons) => {
        calls.push(`${profile}: ${addons.join(",")}`)
        if (addons.includes("rust")) throw new Error("Installing Rust on node 1 failed (exit 1)")
      },
      {},
    )
    await expect(sets.exact({ profile: "linux", nodes: 1, addons: ["rust"] })).rejects.toThrow("Installing Rust")
    await sets.restore()
    expect(calls).toEqual(["linux: rust", "linux: "])
  })
})
```

The third test is the runner's own rule seen from verify: a failed install takes the add-on out of the set (Task 5's `dropAddon`), and the restore still names the profile, because verify cannot know how far the runner got.

- [ ] **Step 2: Run it to see it fail**

Run: `bun test apps/runner/src/__tests__/verify-addons.test.ts`
Expected: FAIL with `Cannot find module '../verify-addons'`.

- [ ] **Step 3: Write `apps/runner/src/verify-addons.ts`**

```ts
/**
 * Verify's add-ons. A start adds the add-ons its request names and keeps the others, so verify
 * sets each lesson's exactly before it starts the lesson's sandbox: a check must not pass because
 * the learner left Docker on. At the end, every profile whose set verify changed gets the
 * learner's back.
 */
import type { SandboxReq } from "@switchyard/kit/protocol"

type SetAddons = (profile: string, addons: string[]) => Promise<unknown>

const sorted = (names: string[]) => [...new Set(names)].sort()
const same = (a: string[], b: string[]) => a.join(",") === b.join(",")

export function addonSets(set: SetAddons, learner: Record<string, string[]>) {
  /** what each profile has on now, as far as verify knows: the learner's until verify sets one */
  const now = new Map<string, string[]>()
  const has = (profile: string) => now.get(profile) ?? sorted(learner[profile] ?? [])
  const put = async (profile: string, addons: string[]) => {
    if (same(has(profile), addons)) return
    // a set that fails may have half gone on, so it counts as changed either way
    now.set(profile, addons)
    await set(profile, addons)
  }
  return {
    exact: (req: SandboxReq) => put(req.profile, sorted(req.addons ?? [])),
    async restore() {
      for (const profile of [...now.keys()].sort()) await put(profile, sorted(learner[profile] ?? []))
    },
  }
}
```

- [ ] **Step 4: Run the test to see it pass**

Run: `bun test apps/runner/src/__tests__/verify-addons.test.ts`
Expected: PASS, 3 tests. If the third fails on `["linux: rust"]`, `put` records the set after `set` resolves; it must record it before.

- [ ] **Step 5: Verify uses it, in `apps/runner/src/verify.ts`**

Import it with the other local imports:

```ts
import { addonSets } from "./verify-addons"
```

Under `let sandbox: SandboxInfo | null = null`:

```ts
/** the learner's add-ons when verify connected, which it puts back at the end */
let learner: Record<string, string[]> = {}
```

In the message handler, the welcome takes them:

```ts
  else if (m.t === "welcome") {
    sandbox = m.sandbox
    learner = m.wanted
    welcomed()
  } else if (m.t === "sandbox") sandbox = m.sandbox
```

`ensure` sets the lesson's add-ons before the start, and says them:

```ts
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
```

After `await welcome`:

```ts
const sets = addonSets((profile, addons) => {
  process.stdout.write(c.dim(`${profile}'s add-ons: ${addons.length ? addons.join(", ") : "none"}\n`))
  return call((id) => ({ t: "addons", id, profile, addons }))
}, learner)
```

At the end, before the summary line:

```ts
try {
  await sets.restore()
} catch (e) {
  console.log(`${c.red("FAIL")}  putting your add-ons back: ${(e as Error).message}`)
  failed++
}
console.log(`\n${passed} passed, ${failed} failed, ${skipped} skipped`)
```

`ensure` is called inside the item's `try`, so a lesson whose add-on fails to install is a `FAIL … the sandbox did not start: Installing Rust on node 1 failed (exit 1): …`, as a profile that fails to build is.

Run: `bun run --cwd apps/runner typecheck && bun run --cwd apps/runner test 2>&1 | tail -n 3 && bunx biome check apps/runner/src`
Expected: `tsc` prints nothing, every runner test passes, and biome reports no errors.

- [ ] **Step 6: Run it on a Rust lesson while the learner has Docker and Rust on**

Rust is on since Task 10 and Docker is off. Turn Docker on as the learner would.

Run, in the background: `bun <scratch>/sy.ts addons linux docker,rust ><scratch>/t13-learner.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t13-learner.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 1200 && tail -n 2 <scratch>/t13-learner.log`
Expected: `<n>s ready  docker:ready 29.8.1 rust:ready 1.99.0`, then `<n>s ok`.

Run, in the background: `bun run verify rust/getting-started/hello-cargo 2>&1 | grep -v -i -E "pair|code|token" ><scratch>/verify-t13.log`
Then: `python3 <scratch>/waitlog.py <scratch>/verify-t13.log 'passed, [0-9]+ failed' 2400 && cat <scratch>/verify-t13.log`
Expected, in order:
- `starting linux with 1 node and rust…`, then `linux's add-ons: rust`;
- an `ok` line for every task of the lesson that has a solution, and no `FAIL`;
- `linux's add-ons: docker, rust`;
- `<n> passed, 0 failed, <m> skipped`.

Run: `ruby -rjson -e 'puts JSON.generate(JSON.parse(File.read(File.expand_path("~/.config/switchyard/settings.json")))["addons"])'`
Expected: `{"linux":["docker","rust"]}`.

Run: `/usr/bin/grep -E '(Installing|Removing) Docker (on|from) node 1$' <scratch>/runner.log | tail -n 3`
Expected: `Installing Docker on node 1` for Step 6's first command, `Removing Docker from node 1` for the verify's first start, and `Installing Docker on node 1` for its restore.

Then leave Docker off again, as the next task expects:

Run, in the background: `bun <scratch>/sy.ts addons linux rust ><scratch>/t13-back.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t13-back.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 1200 && tail -n 2 <scratch>/t13-back.log`
Expected: `<n>s ready  rust:ready 1.99.0`, then `<n>s ok`.

- [ ] **Step 7: Gate, commit**

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t13.log
git add apps/runner/src/verify-addons.ts apps/runner/src/verify.ts apps/runner/src/__tests__/verify-addons.test.ts
git commit -F <scratch>/msg-t13.txt   # runner: verify runs each lesson with exactly the add-ons it names, and puts the learner's back when it is done
```

### Task 14: The Rust lessons on Linux with the Rust add-on

**Files:** as the old plan's Task 10 lists them:
- `courses/rust/modules/getting-started/what-rust-is.md`, `hello-cargo.md`, `rustup-and-toolchains.md` and `exam.yaml`;
- `courses/rust/modules/getting-started/the-editor.md`, rewritten for VS Code;
- `courses/rust/course.yaml`, `docs-and-dependencies.md` and `guessing-game.md`.

**Interfaces:**
- Consumes:
  - Linux with the Rust add-on on (Task 10), with VS Code in node 1 and the add-on's three extensions: rust-analyzer (with `clippy` on save), CodeLLDB and Even Better TOML;
  - the base's editor settings, `files.autoSave: afterDelay` and `editor.formatOnSave: true`, in `sandboxes/linux/files/root/.openvscode-server/data/Machine/settings.json`;
  - `<scratch>/sy.ts` (Task 7), and `verify` with protocol 4 and each lesson's exact add-ons (Task 13).
- Produces: the course's text. The task ids `rename-calc`, `make-visits-mutable` and `format-shapes` stay, with their checks, and so does a learner's progress on them.

This task is the old plan's Task 10, "The Rust lessons on the new sandbox", in `docs/superpowers/plans/2026-10-11-linux-sandbox.md`. It runs on the machine this plan builds. Read that task whole before starting. Its steps, scripts, line lists and `Expected:` lines hold as written, apart from the changes below. The old plan's Task 11, on the docs, is replaced by this plan's Task 15.

- [ ] **Step 1: Make the old task fit this machine**

Make these changes as you work through the old task. They are all the differences:

1. **Every `switchyard-rust-1` becomes `switchyard-linux-1`.** That covers:
   - the usage lines and the `docker cp`/`docker exec` of `rust-os-capture.sh` (Step 1);
   - `const NODE = "switchyard-rust-1"` in `editor-capture.ts` (Step 4);
   - the first item of Step 8's fix procedure.
2. **The fresh node in Step 1.** A hard reset starts node 1 again from the Rust level's image, which is where a learner's first node starts from. It replaces the old step's `docker ps -a --filter name=switchyard-rust-` check and its `sandbox-e2e.ts build rust Rust` run:

   Run: `docker ps --filter name=switchyard-linux-1 --format '{{.Names}} {{.Status}}'`
   Expected: `switchyard-linux-1 Up <time>`. Rust is on and Docker off since Task 13.

   Run, in the background: `bun <scratch>/sy.ts reset hard ><scratch>/t14-fresh.log 2>&1`
   Then: `python3 <scratch>/waitlog.py <scratch>/t14-fresh.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 1200 && tail -n 2 <scratch>/t14-fresh.log`
   Expected: `<n>s ready  rust:ready 1.99.0`, then `<n>s ok`.
3. **The site's link in `editor-capture.ts`.** `#/sandbox?profile=rust&nodes=1&pair=${code}` becomes `#/sandbox?profile=linux&nodes=1&addons=rust&pair=${code}`.
4. **The extensions in Step 4's `versions` part.** In place of "the five extensions of Task 9", expect the four that Task 10's Step 10 listed:
   - `redhat.vscode-yaml@1.25.0`;
   - `rust-lang.rust-analyzer@0.3.3073`;
   - `tamasfe.even-better-toml@0.21.2`;
   - `vadimcn.vscode-lldb@1.12.3`.

   Docker's extension comes with the Docker add-on, which is off.
5. **The editor lesson's extensions (Step 5).** "and YAML and Docker, which every sandbox has" becomes "and YAML, which every sandbox has". The lesson says Docker's extension comes with the Docker add-on, and only if the lesson mentions Docker at all.
6. **`sandboxNotes` (Step 6).**
   - "Tasks run in a Rust sandbox on your machine" becomes "Tasks run in the Linux sandbox on your machine, with its Rust add-on on".
   - "Neovim in the Editor tab" becomes "VS Code in the Editor tab", as the old step says.
   - Rust's version, the crates and the reset sentence stay.
7. **The screenshots** come out in the fonts of Task 8: JetBrains Mono at 13 px in the editor and the terminal. A screenshot in another font means the gate's font is not loading. That is a defect in Task 8's work, so fix it there, not here.
8. **The commits** keep the old task's messages:
   - "rust: the outputs that depend on the machine, captured again on the Ubuntu sandbox";
   - "rust: the editor lesson teaches VS Code with rust-analyzer and CodeLLDB, and the course says VS Code where it said Neovim";
   - and a fix from Step 8, `rust: <what the new sandbox needed>`.

   Each one is made after the gate, from a message file with `-F`.

- [ ] **Step 2: Run the old task's Steps 1–8 with these changes**

Every `Expected:` line in them is compared with what ran. Step 8 runs `bun run verify rust` and `bun run verify --negative rust`.

Expected:
- every `verify` line shows `starting linux with 1 node and rust…`;
- `linux's add-ons: …` lines appear only if the learner's set differs from `[rust]`. After Task 13 it does not differ, so there are none.

- [ ] **Step 3: No Neovim left in the course**

Run: `git grep -n -i -E 'neovim|nvim|telescope|neo-tree|:w\b|<leader>' -- courses/rust`
Expected: no output. One hit in a quotation of the Book or the Reference is the only exception, and the lesson must say why it is there.

### Task 15: The docs say what a sandbox is now

**Files:**
- Modify: `docs/sandboxes.md`:
  - rewritten: the intro, Profile format, How images are prepared, Nodes and networking, Docker Hub cache, sandbox-dockerd, Reset, Protocol, Security, and Adding a profile;
  - new: Add-ons, The base machine and The editor.
- Modify: `docs/authoring.md`: `addons` in Sandbox requirements, and a task's `folder`.
- Modify: `docs/superpowers/specs/2026-10-11-rust-course-design.md`: one note in its header.
- Scratch, not committed: `<scratch>/scripts/doc-anchors.py`.

**Interfaces:**
- Consumes, as the repo has them after Task 14:
  - the add-on format (Task 1) and the scripts' environment (Task 4);
  - the live install and removal, the statuses, memory, resets, `addon-failed` and protocol 4 (Task 5);
  - the snapshot levels, their tags and labels, the stage "Add <Title> to the <Profile> image", and the sweeps (Task 6);
  - the base without Docker, `packages`, `stash`, `vsix`, `get`, and `sandbox-editor restart` with `/usr/local/share/sandbox/vscode/*.json` (Task 7);
  - the editor's fonts (Task 8);
  - the Docker and Rust add-ons (Tasks 9 and 10);
  - the site's switches and question (Tasks 11 and 12);
  - verify's exact add-ons (Task 13).
- Produces: documentation only.

This task replaces the old plan's Task 11. The old plan wrote about layers, which this plan removed in Task 6. The Rust spec's header promised a rewrite of its §3 and §4. This task keeps that promise with a note: the spec is a record of what was decided then, and `docs/sandboxes.md` is the reference.

- [ ] **Step 1: Read what the earlier tasks settled**

Run:
```sh
ruby -ryaml -rjson -e 'y = YAML.load_file(ARGV[0]); puts y["description"], JSON.generate(y["resources"]), JSON.generate(y["nodes"]), JSON.generate(y["ready"]), JSON.generate(y["editor"]), JSON.generate(y["volumes"])' sandboxes/linux/profile.yaml
for a in docker rust; do ruby -ryaml -rjson -e 'y = YAML.load_file(ARGV[0]); puts y["title"], y["description"], JSON.generate(y["ready"]), JSON.generate(y["memory"]), JSON.generate(y["files"])' sandboxes/linux/addons/$a/addon.yaml; echo '----'; done
/bin/ls sandboxes/linux/files/usr/local/lib/sandbox sandboxes/linux/files/usr/local/share/sandbox/vscode
```
Expected:
- `linux`:
  - the description of Task 7;
  - `{"memory":2048,"cpus":2}`, `{"default":1,"max":3}` and the `ready` with `Ubuntu $VERSION_ID`;
  - `{"port":8090}` and `["/var/lib/docker"]`.
- `docker`: `Docker`; its description, ending with its size; the `ready` that prints the server version; `null`; and `"files/"`.
- `rust`: `Rust`; its description, ending `About <N> GB on disk.`; `{"run":"rustc --version | cut -d' ' -f2","timeout":120}`; `2560`; and `"files/"`.
- the helpers `get`, `packages`, `stash` and `vsix`; then `linux.json`.

A value below that differs from this output takes the repo's value.

- [ ] **Step 2: Write the anchor check and watch it fail**

Create `<scratch>/scripts/doc-anchors.py`:

```python
# doc-anchors.py FILE...: every Markdown link to a heading, in the same file (#anchor) or in a
# sibling (other.md#anchor), names a heading that is there, by GitHub's slug for it
import os
import re
import sys


def prose(path):
    """The file's lines outside fenced code: a fence closes on a line of as many backticks or more."""
    fence = 0
    for line in open(path, encoding="utf-8"):
        f = re.match(r"(`{3,})", line)
        if f:
            n = len(f.group(1))
            if not fence:
                fence = n
            elif n >= fence and not line.strip().strip("`"):
                fence = 0
            continue
        if not fence:
            yield line


def slugs(path):
    out = set()
    for line in prose(path):
        h = re.match(r"#{1,6} (.+)", line)
        if h:
            s = re.sub(r"[^\w\- ]", "", h.group(1).strip().lower())
            out.add(s.replace(" ", "-"))
    return out


bad = 0
for f in sys.argv[1:]:
    for line in prose(f):
        for target, anchor in re.findall(r"\]\(([^)#\s]*)#([^)\s]+)\)", line):
            if "://" in target:
                continue
            path = os.path.join(os.path.dirname(f), target) if target else f
            if not os.path.isfile(path) or anchor not in slugs(path):
                print(f"{f}: no heading for {target}#{anchor}")
                bad += 1
print("anchors ok" if not bad else f"{bad} broken")
```

Run: `printf '# A\n\n[x](#b) [y](#a)\n' ><scratch>/anchor-probe.md && python3 -I <scratch>/scripts/doc-anchors.py <scratch>/anchor-probe.md`
Expected: `<scratch>/anchor-probe.md: no heading for #b`, then `1 broken`.

Run: `python3 -I <scratch>/scripts/doc-anchors.py docs/sandboxes.md docs/authoring.md`
Expected: `anchors ok`. Today's links all land, so the check reads GitHub's slugs as GitHub does.

- [ ] **Step 3: Rewrite `docs/sandboxes.md`**

Each block below replaces a whole section, from its heading up to the next heading named. Running the runner and Windows stay as they are.

Replace everything before `## Running the runner` with:

````markdown
# Sandboxes

A sandbox is where a learner's commands run: one to nine containers ("nodes") on the learner's own machine, started by the runner (`apps/runner`) from a **profile** in `sandboxes/`. The web app never runs anything itself. It talks to the runner over a WebSocket on `127.0.0.1` and asks for a profile by name.

```
browser ──ws://127.0.0.1:4839──▶ runner (Bun) ──Docker API──▶ switchyard-linux-1  (node1)
   │                                                      ├──▶ switchyard-linux-2  (node2)
   │                                                      └──  network switchyard-linux
   └──http://127.0.0.1:8090/<token>/──▶ VS Code in node 1, behind its gate
```

Every node is a whole Linux machine. The `linux` profile is that machine: Ubuntu 26.04 with Git, the everyday tools and, in node 1, VS Code in the browser ([The base machine](#the-base-machine)). **Add-ons** put more on it: Docker and Rust today ([Add-ons](#add-ons)). The learner switches them on and off on the Sandbox page. They go into the running nodes, and a lesson asks before it turns on one it needs. The `docker` profile, which the Docker course uses, is built on its own from `docker:dind`.

Courses say which profile and add-ons they need (see [authoring.md](authoring.md#sandbox-requirements)). The runner only starts profiles and add-ons it finds in the repo, so a page can never name an image, a script, a command to build with or a mount.

````

Replace `## Profile format` up to `## How images are prepared` with:

````markdown
## Profile format

`sandboxes/<name>/profile.yaml`. The base machine, `linux`, with every field but `stop`, its `prepare` cut short:

```yaml
name: linux                      # lowercase letters, digits and dashes; what courses ask for
title: Linux                     # shown in the app
description: >-                  # shown on the Sandbox page
  Ubuntu 26.04 with Git, VS Code and the everyday tools: the machine every course's sandbox is
  built on, with add-ons for Docker and Rust. Nothing you do here touches your machine.
# the image it is built from, pinned by its digest
base: ubuntu:26.04@sha256:f144425ff09be612d6d9ad965196e9cdc23dae1f42110a8a11a3e9a8198759f7
prepare: |                       # shell run once, in a container from `base`, to build the image
  export SANDBOX_CACHE="${SWITCHYARD_CACHE:-/tmp/cache}/linux" PATH="/usr/local/lib/sandbox:$PATH" DEBIAN_FRONTEND=noninteractive
  …
  apt-get install -y -q --no-install-recommends \
    ca-certificates curl wget git jq nano vim …
  …
files: files/                    # optional: this folder's tree is copied to / before `prepare` runs
entrypoint: [/usr/local/bin/sandbox-dockerd, supervise]   # what each node runs
privileged: true                 # default false
shell: [bash, -l]                # the terminal's command
workdir: /root/lab               # the learner's folder, created when a node is ready; default /root
resources: { memory: 2048, cpus: 2 }   # per node; defaults 2048 MiB and 2 CPUs
nodes: { default: 1, max: 3 }    # 1 to 9; defaults 1 and 1
ports: [8080-8089]               # node 1 ports published on the learner's 127.0.0.1
volumes: [/var/lib/docker]       # folders each node keeps on a volume of its own
mirror: true                     # run a Docker Hub cache beside the nodes; default false
editor: { port: 8090 }           # VS Code in node 1, behind a gate on this port
ready:
  run: sandbox-ready && . /etc/os-release && echo "Ubuntu $VERSION_ID"   # a node is ready when this exits 0
  timeout: 90                    # seconds; default 60, at most 600
reset: sandbox-reset             # soft reset, run on every node
```

The output of `ready.run` is shown beside each node in the app: `Ubuntu 26.04` here. `services` is reserved and rejected for now, and so is any key the runner does not know.

A profile's add-ons are the folders in `sandboxes/<name>/addons/` (see [Add-ons](#add-ons)).

`volumes` are folders each node keeps outside its own filesystem. Each is an anonymous volume, made with the node and removed with it, so a recreate starts them empty and nothing is left behind. The base keeps Docker's data root on one for the Docker add-on: dockerd cannot keep its overlay storage on the node's own overlay root. They become the image's volumes, as `VOLUME` would make them, so changing them rebuilds the image.

`editor.port` is where VS Code's gate listens in node 1 (see [The editor](#the-editor)). It must not also be in `ports` (`"editor.port" 8090 is also in "ports"`).

`stop` (optional; the base has none) runs on every node just before the node is removed. It is for what would keep a node from being removed. Removing a node kills all its processes at once. A process that exits after the NFS server it hard-mounts is gone waits for that server forever, so its node cannot be removed. The Docker profile's `stop`, and its `reset`, first remove the containers that use NFS volumes, while their servers still answer:

```yaml
stop: |
  docker ps -q --filter volume=media | xargs -r docker rm -f
```

Errors in `stop` are ignored, and it gets 10 seconds. Do not use `/sys/fs/nfs/*/shutdown` for this: on Docker Desktop's 6.12 kernel, writing it while a client was waiting crashed the whole VM.

## Add-ons

An add-on is something a profile's machine can have on or off: `sandboxes/<profile>/addons/<name>/addon.yaml`, plus a `files/` folder if it brings files. The Rust add-on, its scripts cut short:

```yaml
name: rust                       # lowercase letters, digits and dashes; matches its folder, and no
                                 # other profile's add-on has it
title: Rust                      # shown in the app
description: >-                  # shown beside its switch, and in a lesson's question
  Rust 1.99.0 with rustup and Cargo, the nightly with Miri, the tools and crates the course uses,
  and rust-analyzer, CodeLLDB and Even Better TOML for VS Code. About <N> GB on disk.
install: |                       # puts it on a node
  echo "Installing the compilers, debuggers and libraries the course uses"
  packages install build-essential gdb lldb …
  …
remove: |                        # takes it off again, leaving the node as it was before install
  …
files: files/                    # optional: copied to / before install runs
ready:
  run: rustc --version | cut -d' ' -f2   # on when this exits 0; its output is the version shown
  timeout: 120                   # seconds; default 60
reset: |                         # optional: runs on every node at a soft reset
  …
memory: 2560                     # optional: MiB per node it needs
```

**The scripts** run on every node as root, under `sh -ec`, with:
- `SANDBOX_CACHE=/var/cache/switchyard/<name>`, the add-on's folder of its cache;
- `SANDBOX_ADDON_HASH`, a hash of `install` and the files, which changes when either does;
- `PATH` with `/usr/local/lib/sandbox` first, for the base's helpers;
- `DEBIAN_FRONTEND=noninteractive` and `HOME=/root`.

The base's helpers, for an add-on's scripts:

| Helper | |
| --- | --- |
| `packages install PACKAGE...` | installs Ubuntu's packages, with apt's downloads kept in the add-on's cache |
| `packages remove PACKAGE...` | removes them, and the packages that came only with them |
| `get URL SHA-256 [NAME]` | downloads a file once into the cache, checks it against the SHA-256 every time, and prints its path |
| `vsix URL SHA-256 [NAME]` | gets a VS Code extension the same way and installs it into `/opt/vscode-extensions` |
| `vsix remove ID` | removes an extension |
| `stash save PATH...` | keeps those folders, as they are now, in the cache under `SANDBOX_ADDON_HASH` |
| `stash restore PATH...` | puts them back; exits 1 when there is no stash for this hash, or it is broken |
| `sandbox-editor restart` | merges `/usr/local/share/sandbox/vscode/*.json` into VS Code's settings and starts VS Code again |

`remove` must leave the node as it was before `install`. `sandboxes/linux/manifest.sh` lists every file of a node outside the folders that change on their own, with its type, mode, owner and a hash of its content. The list taken before `install` and the one taken after `remove` must be the same.

**On and off.** Each profile's set of add-ons that are on is kept in `~/.config/switchyard/settings.json` (or under `$XDG_CONFIG_HOME`), as `{ "addons": { "linux": ["rust"] } }`, so it outlives the runner. The file is written whole through a rename, and keys the runner does not know stay. A change to the set goes to every node of a running sandbox of that profile, one add-on and one node at a time. While it does:
- the status of each add-on, on the Sandbox page and in the sandbox state, is `waiting`, `installing` (on node `n`), `ready` (with the version `ready.run` printed), `removing` or `failed`;
- an add-on that needs more `memory` than the nodes have raises it on the running nodes first;
- a failed `install` takes the add-on off every node it reached, takes it out of the set, and leaves the sandbox up. Its status is `failed`, with the script's last lines, until the learner tries again;
- a node added later gets the add-ons that are on.

A start's request may name add-ons too. They are added to the set, and none is taken away. The Sandbox page turns add-ons on and off with a switch each. A lesson whose sandbox needs one that is off asks the learner first ("Turn on Rust?"), unless they switched on "Turn on what a course needs without asking". `bun run verify` sets each lesson's add-ons exactly before it runs the lesson, and puts the learner's set back at the end.

### Snapshots

A new sandbox starts from an image that already has its add-ons: the profile's image, then one **level** per add-on that is on, in name order, each built on the one below. A level is built by a container from the image below. The container gets the add-on's files and runs its `install`, with the add-ons' cache mounted. The result is committed as `switchyard-sandbox-<profile>:<hash>`, labelled `dev.switchyard.addons=<names>`. The hash covers the image below, `install` and the files. A start that has to build a level shows it as a step, "Add Rust to the Linux image". An unchanged add-on reuses its level, and a changed one rebuilds its level and every level above it.

Turning an add-on on in a running sandbox installs it live and builds no image. The next start builds the level once.

### The add-ons' cache

The volume `switchyard-addons` is mounted at `/var/cache/switchyard` in every node and level build, and each add-on keeps its downloads and its stash in its folder there. It outlives the nodes and the runner, so an add-on downloads once per machine, and a second install restores the stash in place of building again. After a start, the runner removes the folders of add-ons the repo no longer has. `docker volume rm switchyard-addons` empties it.

````

Replace `## How images are prepared` up to `## Nodes and networking` (its `### The build cache` included) with:

````markdown
## How images are prepared

The first time a profile starts, the runner:

1. pulls `base`, by its digest, if it is not there,
2. creates a container from it, copies the `files` tree into it with each file's mode, and runs `prepare` under `sh -c` with `set -e`,
3. commits the result as `switchyard-sandbox-<name>:<hash>`, with the profile's `entrypoint` and `volumes`, the base image's environment and volumes, and labels that name the profile,
4. builds the levels of the add-ons that are on (see [Snapshots](#snapshots)).

The tag is the first 12 hex characters of a SHA-256 over `base`, `prepare`, `entrypoint`, `volumes` (when there are any) and every file's path, mode and content. Editing any of them gives a new tag, so the next start rebuilds the image and its levels. An unchanged profile reuses the image it built before. Changing any other field, such as `ready`, `reset`, `shell` or `nodes`, rebuilds nothing.

When the runner starts, it removes every sandbox image except each profile's current image and the levels of the add-ons that are on. An image a container still uses stays until a later start.

A failing `prepare` or `install` stops the start and shows its last lines in the app. A build gets an hour. The app shows each step of a start with its time, and the build's output as it runs (see [Protocol](#protocol)).

### The build cache

Every rebuild would download each tool again, so the build container gets a volume, `switchyard-build-cache`, mounted at the path in `$SWITCHYARD_CACHE` (`/var/cache/switchyard`). A volume is never part of a committed image, so what `prepare` keeps there costs the image nothing.

The base keeps its downloads in `$SWITCHYARD_CACHE/linux`, which its `prepare` names in `SANDBOX_CACHE` on its first line:

- apt keeps each package it downloads in `$SANDBOX_CACHE/apt`, through a line `prepare` writes to `/etc/apt/apt.conf.d/` and removes at the end;
- `get` and `vsix` keep theirs in `$SANDBOX_CACHE/files`.

The end of `prepare` runs `apt-get autoclean`, which drops the packages Ubuntu no longer lists. It removes the files this build did not use, and the package lists, so the cache does not grow with every version and the image has no package index. A build that stops halfway leaves what it fetched, and the next one starts from there. Built without the runner, with no `$SWITCHYARD_CACHE`, the downloads go to `/tmp/cache` and leave the image at the end.

The Docker profile, built on its own, uses the volume's top level instead:

- `/etc/apk/cache` links to `$SWITCHYARD_CACHE/apk`, so `apk add` keeps each package it downloads (and is run without `--no-cache`);
- `fetch <url>` downloads a release archive once into `$SWITCHYARD_CACHE/files` and prints the cached copy's path, which is still checked against its published checksum on every build;
- each GitHub action is kept under `$SWITCHYARD_CACHE/actions/<commit>`.

The end of its `prepare` runs `apk cache clean`, removes the files and actions this build did not use, and removes the `/etc/apk/cache` link.

`docker volume rm switchyard-build-cache` empties the cache.

````

In `## Nodes and networking`, replace two sentences:
- `- Only node 1 publishes ports, and only on `127.0.0.1`. A port already in use on the machine is skipped with a log line.` becomes `- Only node 1 publishes ports, and only on `127.0.0.1`: the profile's `ports`, and the editor's. A port in `ports` that is already in use on the machine is skipped with a log line; the editor's moves to a free one.`
- `Everything a learner creates lives inside the nodes, so resetting or removing them cleans up completely and nothing touches the containers and images already on the machine.` becomes `Everything a learner creates lives inside the nodes and their volumes, which go with them, so resetting or removing them cleans up completely and nothing touches the containers and images already on the machine.`

In `## Docker Hub cache`, `The profile points its engines at the cache; the Docker profile's `daemon.default.json` has `"registry-mirrors": ["http://mirror:5000"]`.` becomes `The profile points its engines at the cache: the Docker add-on's `daemon.default.json`, and the Docker profile's, have `"registry-mirrors": ["http://mirror:5000"]`.`

Insert this section between `## Docker Hub cache` and `## sandbox-dockerd`:

````markdown
## The base machine

`sandboxes/linux` is Ubuntu 26.04 as a learner would find a server they log in to as root:

- Git, curl, jq, Vim, nano, tree, htop, rsync, Python 3 and the network tools (`ip`, `ping`, `dig`, `nc`). It has GNU coreutils in place of uutils, the Rust rewrite Ubuntu 26.04 ships, so `ls`, `cp` and the rest print what the lessons show.
- VS Code, in node 1 (see [The editor](#the-editor)).
- No Docker until the Docker add-on is on: `docker` says `Docker is not installed. Turn on the Docker add-on on the sandbox page.`
- root alone: the image's `ubuntu` user is removed, so the first user a lesson adds gets UID 1000.
- No services that start by themselves: `policy-rc.d` keeps apt from starting what a package sets up, at build time and when a lesson or an add-on installs one. The entrypoint starts what the machine runs.

A login shell shows root as `learner@node1`, has bash completion, and prints `/etc/switchyard/motd` once per terminal.

The base's commands:

| Command | |
| --- | --- |
| `sandbox-ready` | exits 0, printing nothing, once the node's Docker answers (when the Docker add-on is on) and, in node 1, VS Code answers |
| `sandbox-reset` | the base's soft reset (see [Reset](#reset)) |
| `sandbox-editor` | VS Code in node 1 (see [The editor](#the-editor)) |
| `sandbox-dockerd` | the node's Docker Engine, once the Docker add-on is on (see [sandbox-dockerd](#sandbox-dockerd)) |
| `/usr/local/lib/sandbox/get`, `packages`, `stash`, `vsix` | the add-ons' helpers (see [Add-ons](#add-ons)) |

````

In `## sandbox-dockerd`:
- The first paragraph, `The Docker profile's nodes run `sandbox-dockerd supervise` (from `sandboxes/docker/files/usr/local/bin/`) instead of the stock entrypoint. It starts `sshd`, keeps `dockerd` running and restarts it on request, so lessons can change `/etc/docker/daemon.json` without killing the node:`, becomes `The base's nodes run `sandbox-dockerd supervise` (from `sandboxes/linux/files/usr/local/bin/`), and the Docker profile's run their own copy (from `sandboxes/docker/files/usr/local/bin/`). It keeps `dockerd` running and restarts it on request, so lessons can change `/etc/docker/daemon.json` without killing the node. In the base, it starts `dockerd` once the Docker add-on has installed it, and in node 1 it keeps VS Code running. It also starts `sshd` where the image has it, as the Docker profile's does:`
- `` `sandbox-lan` describes the network `` at the start of the paragraph after the table's notes becomes `` In the Docker profile, `sandbox-lan` describes the network ``.
- The last paragraph, from `The daemon listens on a plain Unix socket`, becomes:

````markdown
The daemon listens on a plain Unix socket with no TLS, because a node is reachable only from its own network. dockerd starts its own containerd, whose socket is under `/var/run/docker/containerd/`. That socket must not be linked from `/run/containerd/containerd.sock`: dockerd takes a socket there for an external containerd and then never starts its own. In the Docker profile, a wrapper at `/usr/local/sbin/ctr` points `ctr` at it through `CONTAINERD_ADDRESS`, so `ctr` works without `-a`. The Docker add-on's reset and the Docker profile's start with `config-reset` and `start`, so a soft reset also brings back a stopped or failed daemon, undoes daemon configuration changes, and cleans the default data root even when a lesson moved it.
````

Insert this section between `## sandbox-dockerd` and `## Reset`:

````markdown
## The editor

A profile with `editor: { port: <n> }` runs VS Code (openvscode-server 1.109.5) in node 1. The app shows it in the sandbox panel's **Editor** tab, in a browser tab of its own, and from **Open in the editor** on a task that names a `folder` (see [authoring.md](authoring.md#lessons)). The base has `editor: { port: 8090 }`.

```
browser ──http://127.0.0.1:<port>/<token>/──▶ node 1 :8090, the gate ──▶ 127.0.0.1:8091, VS Code
```

- **Address.** The runner publishes the gate's port on the learner's `127.0.0.1`, at the same number when it is free and at a free one otherwise. It sends the port and the token in the sandbox state. VS Code is at `http://127.0.0.1:<port>/<token>/`. `?folder=/root/lab/<project>` opens a folder, and the app adds `payload=[["skipWelcome","true"]]` so the welcome page does not cover it. `/<token>/version` answers without starting the workbench, which is how `sandbox-ready` tells that VS Code is up.
- **Token.** 24 random bytes, new each time node 1 is created. The runner writes it to `/etc/switchyard/editor-token` (mode 0600) before the node starts, never into the environment, the container's settings or the log.
- **Gate.** `/usr/local/lib/sandbox/sandbox-editor.cjs`, run by the Node.js inside openvscode-server, listens on the profile's port. It passes on to VS Code, on `127.0.0.1:8091`, only what is under `/<token>/`; anything else, page or WebSocket, gets 403. VS Code's own check takes the token from a cookie, which a browser does not send to a frame on another site. So the gate keeps the token in the path, hands VS Code the cookie itself, and never sets it in the browser. It writes the workbench page with the token VS Code needs to connect from the site's frame. It writes `<token>` in place of the token in VS Code's log, `/var/log/sandbox-editor.log`. The first page load after it starts clears what the browser kept for the last VS Code (`Clear-Site-Data: "storage"`), so a new node 1, or a reset, opens on a clean editor. The gate also serves the site's font, JetBrains Mono, which the editor and its terminal use at 13 px.
- **Extensions.** Installed into `/opt/vscode-extensions`, each pinned by version and SHA-256, with `vsix`. VS Code has no extension gallery (`extensionsGallery` is removed from its `product.json`), so nothing installs or updates itself. The base has Red Hat's YAML. The Docker add-on adds Docker's extension, and the Rust add-on adds rust-analyzer, CodeLLDB and Even Better TOML.
- **Settings.** `/usr/local/share/sandbox/vscode/linux.json` holds the base's settings, and an add-on brings its own as `<name>.json` beside it. `sandbox-editor restart` merges them in name order into `/root/.openvscode-server/data/Machine/settings.json`, which is what every learner starts from. The base's include format on save, autosave after a delay (which never formats, so only an explicit save does), `bash -l` in VS Code's terminals, the browser's light or dark, and the font. What a learner changes in VS Code's settings stays in their browser until the next clean editor.

`sandbox-dockerd supervise` starts `sandbox-editor supervise` in node 1, the one node with a token, which keeps VS Code and the gate running. For lessons, add-ons and resets:

| Command | |
| --- | --- |
| `sandbox-editor status` | `running`, `starting`, `stopped`, or `none` in a node without an editor; exits 3 for `starting` and `stopped` |
| `sandbox-editor stop` | stop VS Code and keep it stopped |
| `sandbox-editor start` | start it again after `stop`, and wait until it answers |
| `sandbox-editor restart` | merge the settings, then stop and start; does nothing in a node without a token |

````

Replace `## Reset` up to `## Protocol` with:

````markdown
## Reset

- **Reset** (soft) runs, on every node, the `reset` of each add-on that is on, in name order, then the profile's. Pulled images stay, so nothing downloads again.
  - The base's, `sandbox-reset`, ends every process a lesson started. It leaves the node's own (dockerd, containerd, the editor's supervisor) and the shells of the open terminals. It unmounts what a lesson mounted under `/root/lab` and `/tmp`, and empties both. In node 1 it starts VS Code again, so the browser opens on a clean editor.
  - The Docker add-on's puts back Docker's default `daemon.json` and starts the engine if a lesson stopped it. Then it removes every container, volume, network, build cache and build record, and the images no tag names.
  - The Rust add-on's empties the graders' copies of the learner's projects, and unsets `rustup override`s for folders the reset empties or that are gone. It removes what `cargo install` added, keeping the tools the add-on installed.
  - The Docker profile's, which is not on the base, removes every container, network, volume and build cache, and leaves swarm mode. It removes what was made by hand below Docker: runc containers, containerd namespaces other than `moby`, processes in their own PID namespaces, network namespaces and veth pairs, mounts under `/root/lab` and `/mnt`, and cgroups. It deletes what the networking lessons made on the node itself: macvlan, ipvlan, VLAN and dummy links, routes other than the kernel's and the default, `DOCKER-USER` rules, and nftables tables Docker does not own. It restores the image's users and groups, removes the client's `config.json` and contexts, empties `/root/lab`, restores `daemon.json`, and gives the default bridge back its default subnet.
- **Recreate** (hard) throws every node away with its volumes, pulled images included, and starts the last requested sandbox again, from the snapshot of the add-ons that are on.

The app asks before either. `bun run verify` soft-resets before each lesson and exam. `--negative` also recreates the sandbox once at the start, and soft-resets before every item.

````

Replace `## Protocol` up to `## Security` with:

````markdown
## Protocol

The app and the runner exchange JSON messages over one WebSocket. The types are in `packages/kit/src/protocol.ts`; the current version is **4**. Version 4 added add-ons: their message, their statuses, and the sets that are on. A runner refuses an app of another version with `denied`.

| From the app | |
| --- | --- |
| `hello {token, protocol}` | the first message: the pairing code and protocol version |
| `sandbox.ensure {id, req, replace?}` | start, grow or (with `replace`) recreate the sandbox for `req = {profile, nodes, memory?, addons?}`; `addons` are added to the profile's set |
| `addons {id, profile, addons}` | the profile's add-ons that are on, as a whole set; the answer comes once every running node has it |
| `term.start {term, node, cols, rows}` | open the shell on a node (`term` is `node1` to `node9`) |
| `term.input`, `term.resize`, `term.close` | drive that terminal |
| `exec {id, cmd, node?, timeoutMs?}` | run `sh -c cmd` on a node, for setup and checks |
| `write {id, path, content, mode?, node?}` | write a file on a node, for exercises |
| `reset {id, mode}` | `soft` or `hard` |

| From the runner | |
| --- | --- |
| `welcome {protocol, version, profiles, sandbox, wanted}` | after a good `hello`: the profiles it offers with their add-ons (`{name, title, description}`), the sandbox state, and each profile's set |
| `denied {reason}` | bad pairing code or protocol version; the socket closes |
| `sandbox {sandbox}` | the sandbox state changed: phase, message, profile, memory, nodes, ports, `editor`, `setup` and `addons` |
| `wanted {wanted}` | a profile's set changed, from this page or another |
| `log {line}` | a runner log line, shown while a sandbox starts or an add-on goes on or off |
| `term.data`, `term.exit` | terminal output and exit |
| `result {id, ok, data \| error, code?}` | the answer to a request with an `id` |

The sandbox phase is one of `starting`, `building`, `ready`, `resetting`, `error` or `stopped`. Add-ons go on and off while it is `ready`.

An `ensure` the runner cannot do without losing work fails with `profile-mismatch` or `needs-recreate`. The app then asks the learner before sending it again with `replace: true`. `too-many-nodes` means the request exceeds the profile's `nodes.max`. `unknown-profile` and `unknown-addon` mean the runner is older than the app. `addon-failed` means an install failed: the add-on is off again, and its status says why.

`addons` lists each add-on's status, `{name, state, node?, version?, error?}`, with `state` one of `waiting`, `installing`, `ready`, `removing` or `failed`.

`setup` lists the steps of the start in progress, or of the last one, until the sandbox is removed. Each is `{id, label, state, startedAt?, endedAt?}`, with `state` one of `waiting`, `active`, `done` or `failed`:

| `id` | `label` | |
| --- | --- | --- |
| `pull` | `Download ubuntu:26.04` | the base image, when the start builds the profile's image and the base is not on the machine |
| `build:<profile>` | `Build the Linux image` | the profile's image, when the start builds it |
| `addon:<name>` | `Add Rust to the Linux image` | one per level the start builds, in name order |
| `node:<n>` | `Start node 1` | one per node it adds; node 1's includes the network and the Docker Hub cache |

The phase is `building` while the start pulls or builds, and `starting` while it starts nodes, with the active step's label as `message`. A recreate goes from `resetting` straight to those, never through `stopped`. The app shows the steps with their times, and the `log` lines under them as they come.

`editor {port, token}` is there when the profile has an editor: VS Code's port on the learner's `127.0.0.1`, and the token its address needs (see [The editor](#the-editor)).

````

Replace `## Security` up to `## Windows` with:

````markdown
## Security

- The runner listens on `127.0.0.1` only.
- Before upgrading a connection it checks that the `Host` header names the runner itself, which blocks DNS rebinding, and that the `Origin` is localhost or one passed with `--origin`.
- The first message must carry the pairing code, compared in constant time. The code is stored in `~/.config/switchyard/runner.json` (or under `$XDG_CONFIG_HOME`), and `--new-token` replaces it.
- The browser sends profile and add-on names, node numbers and commands to run inside the nodes. It never picks an image, a script, a mount or a container option. An add-on's scripts come from the repo.
- VS Code is published on the learner's `127.0.0.1` only, and its gate answers only under the token's path. The token reaches only a paired page, in the sandbox state. It is never on `/health`, in the environment or in a log (see [The editor](#the-editor)).
- In the Docker profile, the ssh keys between nodes are made when the image is built, so each machine gets its own and none is in the repo. Only key logins are accepted, and the private key never leaves the image.
- Every node is **privileged**, the base's and the Docker profile's alike, which a Docker Engine inside a container needs. A privileged container can reach the host kernel, so treat the sandbox as an isolated workspace, not a security boundary against hostile code.
- With no app connected for `--idle` minutes (default 60), the runner removes the sandbox.

Chrome asks once before a public site may talk to `127.0.0.1`. Safari blocks `ws://` from `https://` pages, so Safari users should run the app locally.

````

Replace `## Adding a profile` to the end of the file with:

````markdown
## Adding an add-on

1. Create `sandboxes/linux/addons/<name>/addon.yaml`, plus a `files/` folder if it brings files: its VS Code settings go in `files/usr/local/share/sandbox/vscode/<name>.json`. Install with the base's helpers, so downloads land in the add-on's cache and are checked. Keep what a first install builds with `stash save`, and start with `stash restore`, as the Rust add-on does.
2. Write `remove` to undo `install` exactly. Check it in node 1: copy `sandboxes/linux/manifest.sh` in, run it before switching the add-on on and again after switching it off, and `diff` the two lists. Every line that differs is something `remove` left behind or took away.
3. Restart the runner. The Sandbox page lists the add-on with a switch.
4. Name it in a course, module or lesson with `sandbox: { profile: linux, addons: [<name>] }`, then run `bun run check` and `bun run verify <course>`.

## Adding a profile

1. Create `sandboxes/<name>/profile.yaml` from an image of its own (`base`), as the Docker profile does, plus a `files/` folder if the image needs files. A course that needs only more tools on the Linux machine needs an add-on instead.
2. Restart the runner. The first start builds the image, and the Sandbox page offers the profile to lessons that name it.
3. Point a course, module or lesson at it with `sandbox: { profile: <name> }`, then run `bun run check` and `bun run verify <course>`.
````

Run: `git grep -n -i -E 'neovim|nvim|init\.lua|termdebug|extends|layer|version is \*\*[23]' -- docs/sandboxes.md`
Expected: no output. "layer" appears nowhere: the image's levels are "levels".

- [ ] **Step 4: `addons` and a task's `folder` in `docs/authoring.md`**

In `## Sandbox requirements`, the table gains a row after `{ memory: 4096 }`:

```markdown
| `{ profile: linux, addons: [rust] }` | the Linux machine with these add-ons on; the app asks the learner before it turns one on |
```

The paragraph after the table, `Switching profile starts again from that profile's defaults instead of inheriting the other profile's numbers.`, gains: ` A level's `addons` add to the ones it inherits, and none can take one away; switching profile starts again without them. An add-on must be one of the profile's, and the compiler names the ones it has when it is not.`

The paragraph that starts `In the app, a lesson that needs a sandbox starts one if none is running.` gains at its end: ` A lesson whose add-ons are off asks before it turns them on, before any start or switch, so the sandbox starts with them. While they install, its tasks that need them cannot be checked, and a banner says so.`

In `## course.yaml`, line 40's comment, `# or "none"; see Sandbox requirements`, stays. The example becomes `sandbox: { profile: linux, addons: [rust], nodes: 1 }` only if the file's example course is the Rust one. Read lines 28–60 first and leave the example as it is when it is the Docker course's.

After the paragraph that starts `Use `within` for a state that takes a while to settle`, and before `**Exercise**:`, insert:

```markdown
`folder:` names the project a task works in, an absolute path in the sandbox such as `/root/lab/guessing_game`. In a sandbox with an editor, the task then has **Open in the editor**, which opens VS Code on that folder (see [sandboxes.md](sandboxes.md#the-editor)).
```

- [ ] **Step 5: A note in the Rust spec's header**

In `docs/superpowers/specs/2026-10-11-rust-course-design.md`, after the header's last note, add:

```markdown
> **Since 2026-10-12** the course runs on the Linux sandbox with its Rust add-on, and teaches VS Code in place of Neovim. §3's base and privileges and all of §4 are superseded: `docs/sandboxes.md` describes the machine and its add-ons, and `docs/superpowers/specs/2026-10-12-sandbox-addons-design.md` says why. The rest of this spec stands.
```

Run: `sed -n '1,15p' docs/superpowers/specs/2026-10-11-rust-course-design.md`
Expected: the header's notes, with the new one last and the same `>` form as the others. A header whose notes use another form takes that form.

- [ ] **Step 6: Check the links, then the gate, then commit**

Run: `python3 -I <scratch>/scripts/doc-anchors.py docs/sandboxes.md docs/authoring.md`
Expected: `anchors ok`.

Run: `git grep -n -E '\]\(sandboxes\.md#|\]\(#' -- docs/sandboxes.md docs/authoring.md | wc -l`
Expected: a count above 10, so the check above had links to read.

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t15.log
git add docs/sandboxes.md docs/authoring.md docs/superpowers/specs/2026-10-11-rust-course-design.md
git commit -F <scratch>/msg-t15.txt   # docs: a sandbox is the Linux machine with add-ons the learner switches, protocol 4, and the editor
```

### Task 16: Nothing left over: code, images, containers, volumes and caches

**Files:** none planned. A check that finds something left over gets its fix in the file it names, with the gate and a commit of its own.

**Interfaces:**
- Consumes: everything before it. In particular:
  - the image sweep at the runner's start and the cache sweep after a start (Task 6);
  - the base's one-time cleanup of the Debian Rust image's downloads (Task 7);
  - `sandboxes/linux/manifest.sh` (Task 9).
- Produces: a machine with only what the add-ons need, and a list of what is not ours for the owner.

The earlier tasks remove what they replace, each in its own commit. This task checks the whole result once more, from a fresh runner, as the spec's §11 lists it.

- [ ] **Step 1: No removed name is left in the code, the content or the docs**

Run: `git grep -n -i -E 'nvim|neovim|trixie|init\.lua|sandboxes/rust|switchyard-rust|sandbox-rust|profile: rust\b|ProfileCard|Switch to this profile|profileExtends' -- ':!docs/superpowers'`
Expected: only the base's cleanup in `sandboxes/linux/profile.yaml`, whose `find` names the old downloads (`nvim-linux-*`, `mini.nvim-*`). It stays: every learner's build cache still holds them until their runner builds the base once.

Run: `git grep -n -i -w -E 'layers?|extends|parent' -- packages/kit/src packages/kit/cli apps/runner/src ':!apps/runner/src/__tests__/fake-docker.ts'`
Expected: no output. The fake engine keeps an image's `Parent`, as the engine does, which is why it is left out.

Run: `ruby -ryaml -e 'print YAML.load_file(ARGV[0])["prepare"]' sandboxes/linux/profile.yaml | /usr/bin/grep -c -i -E 'docker-ce|containerd|download\.docker\.com'; /bin/ls sandboxes/linux/files/etc/docker sandboxes/rust 2>&1`
Expected: `0`, then `No such file or directory` for both folders.

Run: `git grep -n -E '^sandbox:.*profile: (docker|linux)' -- courses/rust courses/docker/course.yaml`
Expected: `courses/rust/course.yaml:13:sandbox: { profile: linux, addons: [rust], nodes: 1 }`, and the Docker course's own line, which stays on the `docker` profile until its own plan.

- [ ] **Step 2: A fresh runner sweeps the images**

Restart the runner from the checkout. Its start removes every sandbox container, then every sandbox image no start needs. Then start the machine, which waits for the runner to answer:

Run, in the background: `bun <scratch>/sy.ts ensure linux 1 ><scratch>/t16-ensure.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t16-ensure.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 600 && tail -n 2 <scratch>/t16-ensure.log; grep -v -i -E "pair|code|token" <scratch>/runner.log | tail -n 12`
Expected: `<n>s ready  rust:ready 1.99.0`, then `<n>s ok`. The node starts from Rust's level, so no install runs. The runner's lines show the start, and no error.

Run: `docker image ls --filter label=dev.switchyard=image --format '{{.Repository}}:{{.Tag}} [{{.Label "dev.switchyard.addons"}}] {{.Size}}' | sort`
Expected:
- `switchyard-sandbox-linux:<12 hex> [] <size>`, the base;
- `switchyard-sandbox-linux:<12 hex> [rust] <size>`, Rust's level, since Rust is on;
- `switchyard-sandbox-docker:<12 hex> [] <size>`, if the Docker course's profile was ever built on this machine;
- nothing else: no Docker level, since Docker is off, and no image of the old `rust` profile.

Run: `docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}' | /usr/bin/grep -E '^(debian|switchyard-sandbox-rust)'`
Expected: `debian:trixie-slim <id>`, or nothing if it is gone already.

When it is there, run: `docker ps -a --filter ancestor=debian:trixie-slim --format '{{.Names}} {{.Image}}'`
Expected: no output, since no profile builds from it any more.

Then run: `docker image rm debian:trixie-slim`
Expected: `Untagged: debian:trixie-slim…`, then `Deleted: sha256:…` lines. A container in the `ancestor` output means someone else uses the image: leave it, and name the container in the final message.

Run: `docker image ls --filter dangling=true --filter label=dev.switchyard --format '{{.ID}} {{.CreatedSince}}'`
Expected: no output. No build of ours left an untagged image behind.

- [ ] **Step 3: Containers and volumes**

Run: `docker ps -a --filter label=dev.switchyard --format '{{.Names}} {{.Status}}' | sort`
Expected: `switchyard-linux-1 Up …` and `switchyard-linux-mirror Up …`, nothing else: no build container, and nothing exited.

Run: `docker volume ls --format '{{.Name}}' | /usr/bin/grep -E '^switchyard'; docker volume ls --filter label=dev.switchyard --format '{{.Name}}' | sort`
Expected: `switchyard-addons`, `switchyard-build-cache` and `switchyard-mirror` from each command, and nothing else.

Run: `docker volume ls --filter dangling=true --format '{{.Name}}' | /usr/bin/grep -v -E '^switchyard-(addons|build-cache|mirror)$'`
Expected: only named volumes of the owner's other projects, which are not ours and stay untouched. A name of 64 hex characters may be a node's volume left behind. Run `docker volume inspect --format '{{.Name}} {{.CreatedAt}}' <name>` on it. Put the result in the final message for the owner, and do not remove it.

- [ ] **Step 4: The add-ons' cache holds only the add-ons the repo has**

Run: `docker exec switchyard-linux-1 ls /var/cache/switchyard; docker exec switchyard-linux-1 du -sh /var/cache/switchyard/docker /var/cache/switchyard/rust`
Expected: `docker` and `rust`, then a size for each. The Docker one is its apt downloads and the extension. The Rust one is its downloads and the stash, about 1 GB.

Run: `df -h /System/Volumes/Data | tail -n 1`
Expected: a line with the free space. Put the number in the final message beside the image sizes from Step 2.

- [ ] **Step 5: The machine is the base when its add-ons are off**

Rust's own test in Task 10 compared the manifests around a remove. This step checks the base the learner gets with no add-on on: a node of the base image, with Rust's level not in the way.

Run, in the background: `bun <scratch>/sy.ts addons linux ><scratch>/t16-off.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t16-off.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 1200 && tail -n 2 <scratch>/t16-off.log`
Expected: `<n>s ready`, with no add-on on the line, then `<n>s ok`.

Run: `docker exec switchyard-linux-1 sh -c 'command -v docker rustc cargo; ls /opt/vscode-extensions; ls /usr/local/share/sandbox/vscode'`
Expected: the `docker` command that says to turn the add-on on (`/usr/local/bin/docker`), no `rustc` or `cargo`, the YAML extension's folder alone, and `linux.json` alone.

Then turn Rust back on, as the learner had it:

Run, in the background: `bun <scratch>/sy.ts addons linux rust ><scratch>/t16-on.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/t16-on.log '^([0-9]+s (ok|failed)|denied|cannot reach)' 1800 && tail -n 2 <scratch>/t16-on.log`
Expected: `<n>s ready  rust:ready 1.99.0`, then `<n>s ok`, from the stash.

- [ ] **Step 6: A fix, if a step found one**

A check that found something left over is fixed in the file it names. If that is code, run the gate first, then commit the fix alone:

```bash
set -o pipefail && zsh <scratch>/gate.sh <scratch>/gate-t16.log
git commit -F <scratch>/msg-t16.txt   # <area>: <what was left over>
```

With nothing to fix, this task makes no commit.
