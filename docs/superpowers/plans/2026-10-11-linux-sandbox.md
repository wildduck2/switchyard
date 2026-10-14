# The Sandbox Machine Implementation Plan (plan 1 of 2)

> **Since 2026-10-12:** Tasks 1 to 8 are done. Tasks 9 to 11 are replaced by [the add-ons plan](./2026-10-12-sandbox-addons.md): Rust is an add-on there (its Task 10), its Task 14 runs this plan's Task 10 with the changes it lists, and its Task 15 writes the docs in place of this plan's Task 11.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. The owner asked for no subagents, so this plan runs natively, with superpowers:executing-plans.

**Goal:** Every sandbox becomes one Linux machine: `sandboxes/linux` (Ubuntu 26.04 with its own Docker Engine 29.8.1, Git and VS Code), the Rust course as a layer on it, VS Code back in the site, and a first start that shows its stages and its log as they happen.

**Architecture:** The kit learns `extends` and `volumes`. The runner resolves a chain of profiles, builds a missing base image before its layer with the prepare-and-commit steps it already has, removes the images a build replaced (the layer's first), and reports a start as stages in `SandboxInfo.setup`. In node 1, a small gate in front of openvscode-server puts the token in the path, so the site's Editor tab can frame VS Code across sites. The web gets the Editor tab back as an iframe, a header Editor button, and a sandbox page and dock that show the stages and the live log.

**Tech Stack:** Bun 1.3, TypeScript, React 19, Tailwind v4, duck-ui, the Docker Engine API over its Unix socket, Ubuntu 26.04 ("resolute"), Docker CE 29.8.1, openvscode-server 1.109.5, rust-analyzer 0.3.3073, CodeLLDB 1.12.3, Playwright 1.63 (end to end, from the scratchpad).

**Spec:** `docs/superpowers/specs/2026-10-11-linux-sandbox-design.md`. This plan covers §1–§4, the Rust layer of §5, and the parts of §6–§8 they need. The Docker course's move (§5, second half) is plan 2, written once this one has landed.

**Spikes:** L1, L2 and L3 ran while this plan was written. Their answers are in the spec's §7 and in the Global Constraints below. L4 (the Rust node's memory peak) runs in Task 9, and L5 (the image sizes) in Tasks 8 and 9.

## Global Constraints

- Ubuntu: `ubuntu:26.04@sha256:f144425ff09be612d6d9ad965196e9cdc23dae1f42110a8a11a3e9a8198759f7`.
- Docker, from Docker's apt repository: `docker-ce=5:29.8.1-1~ubuntu.26.04~resolute`, `docker-ce-cli=5:29.8.1-1~ubuntu.26.04~resolute`, `containerd.io=2.3.5-1~ubuntu.26.04~resolute`, `docker-buildx-plugin=0.37.1-1~ubuntu.26.04~resolute`, `docker-compose-plugin=5.5.1-1~ubuntu.26.04~resolute`, held with `apt-mark hold`.
- Docker's apt key: `https://download.docker.com/linux/ubuntu/gpg`, SHA-256 `1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570`, fingerprint `9DC858229FC7DD38854AE2D88D81803C0EBFCD88`, kept at `/etc/apt/keyrings/docker.asc`.
- openvscode-server v1.109.5: arm64 `36d9c14036489b63de84ebace837fcacf7e60e669a0dc715802c5443684ea4dc`, x64 `b433bf4f0227321a7014d8460d10a8f958adc0f45aa79bd889e84e65e8f88363`.
- Base extensions (Open VSX): Red Hat YAML 1.25.0 `2a833480d9754d83afb64df758c50735201d759b53cdb29be7b7a8114dca2ae4`; Docker 0.18.0 arm64 `ba096e6a084d359fd5ad039154885cd05bafdeb1e8fbe2cedd4c20dae8e6b107`, x64 `8df8ddd95ec8278190973fe95e6ad8fcb9418d0daab65b105786510fc4625938`.
- Rust extensions: rust-analyzer 0.3.3073 (Open VSX) arm64 `15fa4fd8fae141b0faeea72ad3bbcf870b8dc3ab568da7413c7c4be75e1ff8c1`, x64 `fb8db7cf9f3a8a17ba5a873fad70d650ad32900a8a8465489c2d98fdc389681c`; CodeLLDB 1.12.3 (its GitHub release) arm64 `0887f67d440554617894266f80706b700907c36b95e6e49d23b95a0e05318101`, x64 `1cd7f386598022b51a5b93b9ffa23e812b23f519cfe1833384ec4bef4bfd1be1`; Even Better TOML 0.21.2 `f3dc44f1c551edef397a79f0f8c5db4066c6a547e210b5c3cec4400bf173b008`.
- Rust's own pins do not change: rustup 1.29.1, Rust 1.99.0, nightly-2026-10-11, wasmtime v49.0.2, cargo-semver-checks v0.51.0, cargo-expand 1.0.127, cbindgen 0.29.4, mini-redis 0.4.1. Neovim and mini.nvim, and their pins, go.
- Every download is pinned and checked against its SHA-256 before use. `extensionsGallery` is removed from openvscode-server's `product.json`, so no extension updates itself or installs from a gallery.
- The base runs GNU coreutils (`coreutils-from-gnu`; 26.04 ships uutils by default). `ls --version` prints `ls (GNU coreutils) 9.7`.
- The editor: the gate listens on port 8090 in node 1, VS Code on 127.0.0.1:8091 behind it. The token is 24 random bytes in base64url (32 characters), new for every node 1, written to `/etc/switchyard/editor-token` with mode 0600. It is never in the environment, a log, `/health`, a capture or a commit. The gate's own log prints `<token>` in its place.
- `PROTOCOL` becomes 3 in Task 3. Task 4's `setup` is part of the same version, since no runner ships between them.
- Each profile keeps its build downloads under `$SWITCHYARD_CACHE/<profile>`, and prunes only its own folder.
- A profile has `base` or `extends`, never both. A layer inherits `entrypoint`, `privileged`, `shell`, `workdir`, `resources`, `nodes`, `ports`, `volumes`, `mirror`, `editor`, `ready`, `reset` and `stop`.
- The Docker profile is untouched by this plan, and its image hash stays `74764852fce3` after every task.
- Tests live in a `__tests__/` folder beside the code they test.
- No subagents and no workflows. One commit per task, except Tasks 8, 9 and 10, which have two (Task 10 a third if verify needs a fix), each with `git commit -F <message file>` after `set -o pipefail`, read back with `git log -1`.
- The gate is `zsh <scratch>/gate.sh <log>`: lint, typecheck, test, check and build, its exit status taken from `$?`, never through a pipe.
- Host: temporary files go to the scratchpad, never `/tmp`. Run `df -h /System/Volumes/Data` before any download or image build over 500 MB. Docker Desktop's VM is never changed. Our containers are removed with `docker rm -f -v`. Never run two verifies or captures at once.
- The runner on :4839 reads profiles when it starts, so it is restarted after every profile change, and only that runner. Its pairing code is never printed; its logs are read through `grep -v -i -E "pair|code|token"`. A restart removes every sandbox container, and goes:
  1. `kill $(lsof -nP -iTCP:4839 -sTCP:LISTEN -t)`;
  2. in the background (the Bash tool's `run_in_background`), `bun apps/runner/src/index.ts --idle 0 >><scratch>/runner.log 2>&1`;
  3. `python3 <scratch>/waitlog.py <scratch>/runner.log Listening 60`, which prints the matching line or `timeout`;
  4. `grep -v -i -E "pair|code|token" <scratch>/runner.log | tail -n 5`.
- Content uses they/them and never shows usernames, home paths, other projects or real tokens: `<user>`, `~`, `<scratch>` stand in for them.

## Review Focus

1. **A retry after a layer's build failed** must build only the layer, not the base again. Pinned in Task 2 (a failed Rust build, then a start that builds Rust alone).
2. **A reset or recreate while the Editor tab is open** must leave the tab on a working editor: a soft reset restarts VS Code behind the same address, and a recreate changes the token. Pinned in Task 6 (the frame is made again after a soft reset, and a new token gives a new address).
3. **The editor's address without its trailing slash** (`/<token>` or `/<token>?folder=…`) must reach VS Code, with the query kept. Pinned in Task 5 (both redirect to `/<token>/`).
4. **An old base that another layer's old image is still built on** must stay while that image does, and go once that layer is built again. Pinned in Task 2 (the engine's 409, then the sweep after the Docker layer's build).
5. **The Debian Rust image and every other image a build replaced** must not be left on the learner's disk. Pinned in Task 2 (the old `switchyard-sandbox-rust:576b6f8c8afa` is removed by the first build of the new chain).

---

## File structure

| File | Responsibility |
| --- | --- |
| `packages/kit/src/profile.ts` | `base` or `extends`, `volumes`, `editor: { port }`, inheritance from a parent profile |
| `packages/kit/cli/fs.ts` | `readProfiles()`: resolves chains, refuses loops and unknown parents |
| `packages/kit/src/protocol.ts` | protocol 3: `SandboxInfo.editor: { port, token }`, `SandboxInfo.setup`, `SetupStep`; the editor's term goes |
| `apps/runner/src/profiles.ts` | `LoadedProfile.from` and `.parent`, the hash over what an image is built from, `imageTag()` |
| `apps/runner/src/docker.ts` | `imageRef()`, `pullParams()`, `refName()`: references pinned by digest |
| `apps/runner/src/sandbox.ts` | the image plan, building a chain, the sweep, setup stages, the editor's port and token |
| `apps/runner/src/editor.ts` | the editor's host port and token (new) |
| `apps/runner/src/messages.ts`, `server.ts` | a terminal is a node's shell only |
| `apps/runner/src/__tests__/fake-docker.ts` | an engine in memory for the image tests (new) |
| `sandboxes/linux/profile.yaml` | the base machine (new) |
| `sandboxes/linux/files/usr/local/bin/sandbox-dockerd` | dockerd, and in node 1 the editor, kept running |
| `sandboxes/linux/files/usr/local/bin/sandbox-ready`, `sandbox-reset`, `sandbox-editor` | the base's ready check, its reset, and the editor's supervisor |
| `sandboxes/linux/files/usr/local/lib/sandbox/sandbox-editor.cjs` | the gate in front of VS Code |
| `sandboxes/linux/files/usr/local/lib/sandbox/get`, `vsix` | a pinned, checked download; an extension's install |
| `sandboxes/linux/files/etc/...`, `root/...` | the prompt, the motd, Docker's default config, VS Code's machine settings |
| `sandboxes/rust/profile.yaml` | the Rust layer: `extends: linux` |
| `sandboxes/rust/files/usr/local/share/sandbox/vscode-rust.json` | the Rust layer's VS Code settings |
| `sandboxes/rust/files/etc/profile.d/rust.sh`, `sandboxes/rust/files/etc/switchyard/motd` | the Rust layer's shell setup and its motd |
| `apps/web/src/sandbox/editor.ts` | the editor's address and the dock's editor state |
| `apps/web/src/sandbox/editor-frame.tsx` | the iframe (new) |
| `apps/web/src/sandbox/setup.ts` | the setup flow's steps, times and the lesson link (new) |
| `apps/web/src/sandbox/setup-steps.tsx` | the numbered steps and the stages (new) |
| `apps/web/src/sandbox/setup-progress.tsx` | the stages above the live log (new) |
| `apps/web/src/pages/sandbox.tsx` | the sandbox page, redesigned |
| `apps/web/src/sandbox/terminal-dock.tsx` | the Editor tab, the new-tab link, the stages while starting |
| `apps/web/src/sandbox/runner-client.ts`, `runner-state.ts` | start again, the remembered sandbox, pairing across tabs |
| `apps/web/src/app/shell.tsx` | the header's Editor button, the sandbox page's query |
| `courses/rust/modules/getting-started/the-editor.md` | the lesson, for VS Code |
| `courses/rust/course.yaml`, the other getting-started lessons and their `exam.yaml` | outputs captured again on Ubuntu, and VS Code where the course said Neovim |
| `docs/sandboxes.md` | the profile format, layers, the base machine, the editor and protocol 3 |
| `docs/authoring.md` | a task's `folder` |
| `docs/superpowers/specs/2026-10-11-rust-course-design.md`, `docs/superpowers/plans/2026-10-11-rust-course.md` | the Rust spec's §3 and §4 for the new machine; the Rust plan's header and the editor lines of its Tasks 9 and 40 |

---

## Task 1: Profiles that extend another

**Files:**
- Modify: `packages/kit/src/profile.ts` (interface `Profile`, `parseProfile`)
- Modify: `packages/kit/cli/fs.ts` (`readProfiles`)
- Modify: `apps/runner/src/profiles.ts`
- Modify: `apps/runner/src/sandbox.ts:232-246` (`prepareImage` builds from `lp.from`)
- Modify: `turbo.json` (`test` reads `sandboxes/**`)
- Test: `packages/kit/src/__tests__/profile.test.ts`, `packages/kit/cli/__tests__/fs.test.ts` (new), `apps/runner/src/__tests__/profiles.test.ts`

**Interfaces:**
- Produces: `Profile.base?: string`; `Profile.extends?: string`; `Profile.volumes: string[]`; `parseProfile(src: string, file: string, parent?: Profile): Profile`; `profileExtends(src: string, file: string): string | undefined`; `readProfiles(root)` resolves chains and returns a Map sorted by name; `LoadedProfile.from: string`; `LoadedProfile.parent?: LoadedProfile`; `profileHash(p: Profile, files: ProfileFile[], from: string): string`; `imageTag(lp: Pick<LoadedProfile, "profile" | "hash">): string`.

- [ ] **Step 1: Write the failing kit tests**

Append to `packages/kit/src/__tests__/profile.test.ts`, and add `profileExtends` to the import from `../profile`:

```ts
const LINUX = `name: linux
title: Linux
description: The machine.
base: ubuntu:26.04@sha256:${"a".repeat(64)}
prepare: echo base
files: files/
entrypoint: [/usr/local/bin/sandbox-dockerd, supervise]
privileged: true
shell: [bash, -l]
workdir: /root/lab
resources: { memory: 2048, cpus: 2 }
nodes: { default: 1, max: 3 }
ports: [8080-8081]
volumes: [/var/lib/docker]
mirror: true
editor: [code]
ready: { run: sandbox-ready, timeout: 90 }
reset: sandbox-reset
stop: sandbox-stop
`
const LAYER = `name: rust
title: Rust
description: Rust on the machine.
extends: linux
prepare: echo rust
`
const linux = () => parseProfile(LINUX, "sandboxes/linux/profile.yaml")
const layer = (more = "") => parseProfile(LAYER + more, "sandboxes/rust/profile.yaml", linux())

describe("extends", () => {
  it("takes every setting it leaves out from the profile it extends", () => {
    const parent = linux()
    const p = layer()
    for (const k of ["entrypoint", "privileged", "shell", "workdir", "resources", "nodes", "ports", "volumes", "mirror", "editor", "ready", "reset", "stop"] as const)
      expect(p[k]).toEqual(parent[k])
    expect(p).toMatchObject({ name: "rust", title: "Rust", description: "Rust on the machine.", extends: "linux", prepare: "echo rust" })
    expect(p.base).toBeUndefined()
    expect(p.files).toBeUndefined()
  })
  it("keeps what it sets itself, key by key", () => {
    const p = layer(`nodes: { max: 1 }
resources: { memory: 3072 }
ready: { run: rustc --version }
reset: sandbox-reset && echo rust
ports: []
mirror: false
privileged: false
`)
    expect(p.nodes).toEqual({ default: 1, max: 1 })
    expect(p.resources).toEqual({ memory: 3072, cpus: 2 })
    expect(p.ready).toEqual({ run: "rustc --version", timeout: 90 })
    expect(p.reset).toBe("sandbox-reset && echo rust")
    expect(p.ports).toEqual([])
    expect(p.mirror).toBe(false)
    expect(p.privileged).toBe(false)
  })
  it("refuses a profile with both base and extends", () => {
    expect(() => layer("base: ubuntu:26.04\n")).toThrow('a profile has "base" or "extends", not both')
  })
  it("needs the profile it extends, parsed first", () => {
    expect(() => parseProfile(LAYER, "p.yaml")).toThrow('"extends: linux" needs the linux profile')
    expect(() => parseProfile(LAYER, "p.yaml", parseProfile(base, "p.yaml"))).toThrow('"extends: linux" needs the linux profile')
  })
  it("needs a base when it extends nothing", () => {
    expect(() => parseProfile(LINUX.replace(/^base: .*\n/m, ""), "p.yaml")).toThrow(/missing "base"/)
  })
  it("says which profile a file extends before it is parsed", () => {
    expect(profileExtends(LAYER, "p.yaml")).toBe("linux")
    expect(profileExtends(LINUX, "p.yaml")).toBeUndefined()
  })
})

describe("volumes", () => {
  it("keeps each path once, and has none unless it says so", () => {
    expect(parseProfile(`${base}volumes: [/var/lib/docker, /var/lib/docker, /srv/data]`, "p.yaml").volumes).toEqual(["/var/lib/docker", "/srv/data"])
    expect(parseProfile(base, "p.yaml").volumes).toEqual([])
  })
  for (const bad of ["/var/lib/docker", "[var/lib/docker]", "[/]", "[/var/lib/docker/]", "[5]"])
    it(`refuses volumes: ${bad}`, () => {
      expect(() => parseProfile(`${base}volumes: ${bad}`, "p.yaml")).toThrow('"volumes" must be a list of absolute paths, like [/var/lib/docker]')
    })
})
```

Create `packages/kit/cli/__tests__/fs.test.ts`:

```ts
import { afterEach, describe, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { readProfiles } from "../fs"

let tmp = ""
afterEach(() => {
  if (tmp) fs.rmSync(tmp, { recursive: true, force: true })
  tmp = ""
})

/** a repo holding these profile.yaml files, by folder */
function repo(profiles: Record<string, string>) {
  tmp = fs.mkdtempSync(path.join(os.tmpdir(), "sy-profiles-"))
  for (const [folder, yaml] of Object.entries(profiles)) {
    fs.mkdirSync(path.join(tmp, "sandboxes", folder), { recursive: true })
    fs.writeFileSync(path.join(tmp, "sandboxes", folder, "profile.yaml"), yaml)
  }
  return tmp
}

const head = (name: string) => `name: ${name}\ntitle: ${name}\ndescription: ${name}.\nprepare: "true"\n`
const BASE = (name: string) => `${head(name)}base: ubuntu:26.04\nentrypoint: [sleep, infinity]\nshell: [bash]\nnodes: { default: 1, max: 3 }\nready: { run: "true" }\nreset: "true"\n`
const LAYER = (name: string, parent: string) => `${head(name)}extends: ${parent}\n`

describe("readProfiles", () => {
  it("parses a profile after the one it extends, whatever order their folders are in", () => {
    const got = readProfiles(repo({ alayer: LAYER("alayer", "zbase"), zbase: BASE("zbase") }))
    expect([...got.keys()]).toEqual(["alayer", "zbase"])
    expect(got.get("alayer")).toMatchObject({ extends: "zbase", nodes: { default: 1, max: 3 }, shell: ["bash"] })
  })
  it("refuses a chain that loops", () => {
    expect(() => readProfiles(repo({ a: LAYER("a", "b"), b: LAYER("b", "a") }))).toThrow('sandboxes/a/profile.yaml: "extends" makes a loop: a → b → a')
  })
  it("refuses a parent that is not in sandboxes/", () => {
    expect(() => readProfiles(repo({ a: LAYER("a", "nope") }))).toThrow('sandboxes/a/profile.yaml: "extends: nope" names no profile in sandboxes/')
  })
  it("still wants a profile's name to match its folder", () => {
    expect(() => readProfiles(repo({ a: BASE("b") }))).toThrow('sandboxes/a/profile.yaml: name "b" must match its folder "a"')
  })
})
```

- [ ] **Step 2: Run them and see them fail**

Run: `bun run --cwd packages/kit test src/__tests__/profile.test.ts cli/__tests__/fs.test.ts`
Expected: FAIL. `profileExtends` is not exported, `extends` is ignored (`missing "base"` for every layer), and `volumes` is undefined.

- [ ] **Step 3: Implement the profile**

`packages/kit/src/profile.ts`. Add to the header comment:

```ts
 *
 * A profile starts from an image (`base`) or from another profile (`extends`). One that extends
 * another is built on that profile's image and takes every setting it leaves out from it.
```

In `interface Profile`, replace `base: string` with these two, and add `volumes` after `ports`:

```ts
  /** the image the profile starts from, pinned by digest; a profile that extends another has `extends` instead */
  base?: string
  /** the profile this one is built on: its image, and every setting this one leaves out */
  extends?: string
```

```ts
  /** paths each node keeps on a volume of its own, such as dockerd's data root, which overlayfs cannot hold */
  volumes: string[]
```

Replace `parseProfile` with this, and add the three helpers above it:

```ts
/** which profile a profile.yaml extends, read before the file is parsed, so that its parent can be parsed first */
export function profileExtends(src: string, file: string): string | undefined {
  return str(yamlAt(src, file, 1), "extends", file, null, false) || undefined
}

/** `ports`: a list like [8080-8089, 9090], or none */
function portsOf(o: Obj, file: string): number[] {
  const spec = o.ports ?? []
  if (typeof spec !== "string" && !Array.isArray(spec)) throw new ContentError(file, null, `"ports" must be a list like [8080-8089, 9090]`)
  return parsePorts(spec as string | (string | number)[])
}

/** `volumes`: absolute paths, each kept once */
function volumesOf(o: Obj, file: string): string[] {
  const v = o.volumes ?? []
  if (!Array.isArray(v) || !v.every((x) => typeof x === "string" && /^\/[^\0]*[^/\0]$/.test(x)))
    throw new ContentError(file, null, `"volumes" must be a list of absolute paths, like [/var/lib/docker]`)
  return [...new Set(v as string[])]
}

/**
 * Parse a profile.yaml. One with `extends` needs the profile it names as `parent`, parsed
 * already: every setting it leaves out is the parent's.
 */
export function parseProfile(src: string, file: string, parent?: Profile): Profile {
  const o = yamlAt(src, file, 1)
  const name = str(o, "name", file, null)
  if (!/^[a-z][a-z0-9-]*$/.test(name)) throw new ContentError(file, null, `name "${name}" must be lowercase letters, digits and dashes`)
  if (list(o, "services").length) throw new ContentError(file, null, "services are not supported yet")
  const ext = str(o, "extends", file, null, false) || undefined
  if (ext && o.base !== undefined) throw new ContentError(file, null, `a profile has "base" or "extends", not both`)
  if (ext && parent?.name !== ext) throw new ContentError(file, null, `"extends: ${ext}" needs the ${ext} profile`)
  const from = ext ? parent : undefined
  // a setting the profile leaves out is its parent's, when it has one
  const or = <K extends keyof Profile>(k: K, parse: () => Profile[K]): Profile[K] => (o[k] === undefined && from ? from[k] : parse())
  const res = (o.resources ?? {}) as Obj
  const nodes = (o.nodes ?? {}) as Obj
  const ready = (o.ready ?? {}) as Obj
  const n = {
    default: num(nodes, "default", file, from?.nodes.default ?? 1, whole(1, MAX_NODES), `a whole number from 1 to ${MAX_NODES}`),
    max: num(nodes, "max", file, from?.nodes.max ?? 1, whole(1, MAX_NODES), `a whole number from 1 to ${MAX_NODES}`),
  }
  if (n.default > n.max) throw new ContentError(file, null, `nodes.default (${n.default}) is above nodes.max (${n.max})`)
  const editor = o.editor === undefined ? from?.editor : strings(o, "editor", file)
  return {
    name,
    title: str(o, "title", file, null),
    description: str(o, "description", file, null),
    ...(ext ? { extends: ext } : { base: str(o, "base", file, null) }),
    prepare: str(o, "prepare", file, null, false),
    files: str(o, "files", file, null, false) || undefined,
    entrypoint: or("entrypoint", () => strings(o, "entrypoint", file)),
    privileged: or("privileged", () => o.privileged === true),
    shell: or("shell", () => strings(o, "shell", file)),
    workdir: str(o, "workdir", file, null, false) || from?.workdir || "/root",
    resources: {
      memory: num(res, "memory", file, from?.resources.memory ?? 2048, whole(128, 65536), "a whole number of MiB from 128 to 65536"),
      cpus: num(res, "cpus", file, from?.resources.cpus ?? 2, (x) => x > 0 && x <= 64, "a number of CPUs from 0 to 64"),
    },
    nodes: n,
    ports: or("ports", () => portsOf(o, file)),
    volumes: or("volumes", () => volumesOf(o, file)),
    ...(editor ? { editor } : {}),
    ready: {
      run: str(ready, "run", file, null, !from) || (from?.ready.run ?? ""),
      timeout: num(ready, "timeout", file, from?.ready.timeout ?? 60, whole(1, 600), "a whole number of seconds from 1 to 600"),
    },
    reset: str(o, "reset", file, null, !from) || (from?.reset ?? ""),
    stop: str(o, "stop", file, null, false) || from?.stop || undefined,
    mirror: or("mirror", () => o.mirror === true),
  }
}
```

- [ ] **Step 4: Implement the loader**

`packages/kit/cli/fs.ts`: import `profileExtends` beside `parseProfile`, and replace `readProfiles`:

```ts
/**
 * Every profile in `sandboxes/`, keyed by name and sorted by it. A profile that extends another
 * is parsed after it, with the settings it leaves out taken from it.
 */
export function readProfiles(root: string): Map<string, Profile & { dir: string }> {
  const base = path.join(root, "sandboxes")
  const found = new Map<string, { rel: string; dir: string; src: string; parent?: string }>()
  if (fs.existsSync(base))
    for (const d of fs.readdirSync(base, { withFileTypes: true })) {
      const file = path.join(base, d.name, "profile.yaml")
      if (!d.isDirectory() || !fs.existsSync(file)) continue
      const rel = path.relative(root, file)
      const src = fs.readFileSync(file, "utf8")
      found.set(d.name, { rel, dir: path.join(base, d.name), src, parent: profileExtends(src, rel) })
    }
  const done = new Map<string, Profile & { dir: string }>()
  const load = (folder: string, chain: string[]): Profile & { dir: string } => {
    const have = done.get(folder)
    if (have) return have
    const f = found.get(folder)
    if (!f) throw new Error(`no profile in sandboxes/${folder}`)
    if (chain.includes(folder)) throw new Error(`${f.rel}: "extends" makes a loop: ${[...chain.slice(chain.indexOf(folder)), folder].join(" → ")}`)
    if (f.parent && !found.has(f.parent)) throw new Error(`${f.rel}: "extends: ${f.parent}" names no profile in sandboxes/`)
    const parent = f.parent ? load(f.parent, [...chain, folder]) : undefined
    const p = parseProfile(f.src, f.rel, parent)
    if (p.name !== folder) throw new Error(`${f.rel}: name "${p.name}" must match its folder "${folder}"`)
    const out = { ...p, dir: f.dir }
    done.set(folder, out)
    return out
  }
  for (const folder of [...found.keys()].sort()) load(folder, [])
  return new Map([...done].sort(([a], [b]) => (a < b ? -1 : 1)))
}
```

- [ ] **Step 5: Run the kit tests**

Run: `bun run --cwd packages/kit test`
Expected: PASS, every test, the old ones included.

- [ ] **Step 6: Write the failing runner tests**

`apps/runner/src/__tests__/profiles.test.ts`. Import `fs`, `os`, `afterEach`, `imageTag` and `type LoadedProfile`, then change the three calls in "hashes the recipe and the files" to pass `d.from` as the third argument (`profileHash(d.profile, d.files, d.from)`, and the same in each `expect`). Append:

```ts
let tmp = ""
afterEach(() => {
  if (tmp) fs.rmSync(tmp, { recursive: true, force: true })
  tmp = ""
})

/** write these profile.yaml files into a repo of their own and load it as the runner does */
function load(profiles: Record<string, string>) {
  tmp ||= fs.mkdtempSync(path.join(os.tmpdir(), "sy-chain-"))
  for (const [name, yaml] of Object.entries(profiles)) {
    fs.mkdirSync(path.join(tmp, "sandboxes", name), { recursive: true })
    fs.writeFileSync(path.join(tmp, "sandboxes", name, "profile.yaml"), yaml)
  }
  return loadProfiles(tmp)
}

const get = (m: Map<string, LoadedProfile>, name: string) => {
  const lp = m.get(name)
  if (!lp) throw new Error(`the ${name} profile is missing`)
  return lp
}

const BASE = `name: linux\ntitle: Linux\ndescription: The machine.\nbase: ubuntu:26.04\nprepare: echo one\nentrypoint: [sleep, infinity]\nshell: [bash]\nready: { run: "true" }\nreset: "true"\n`
const LAYER = `name: rust\ntitle: Rust\ndescription: Rust.\nextends: linux\nprepare: echo rust\n`

it("builds a layer on its base's image, so a change to the base changes the layer's tag", () => {
  const a = load({ linux: BASE, rust: LAYER })
  const base = get(a, "linux")
  const layer = get(a, "rust")
  expect(base.from).toBe("ubuntu:26.04")
  expect(layer.from).toBe(imageTag(base))
  expect(layer.parent).toBe(base)
  const b = load({ linux: BASE.replace("echo one", "echo two") })
  expect(get(b, "linux").hash).not.toBe(base.hash)
  expect(get(b, "rust").hash).not.toBe(layer.hash)
  expect(imageTag(layer)).toBe(`switchyard-sandbox-rust:${layer.hash}`)
})

it("hashes the volumes a profile keeps, and leaves a profile without any as it was", () => {
  const d = get(loadProfiles(findRoot(import.meta.dir)), "docker")
  expect(profileHash({ ...d.profile, volumes: ["/var/lib/docker"] }, d.files, d.from)).not.toBe(d.hash)
  expect(profileHash({ ...d.profile, volumes: [] }, d.files, d.from)).toBe(d.hash)
})
```

- [ ] **Step 7: Run them and see them fail**

Run: `bun run --cwd apps/runner test src/__tests__/profiles.test.ts`
Expected: FAIL. `imageTag` is not exported and `d.from` is undefined.

- [ ] **Step 8: Implement the runner's loading**

`apps/runner/src/profiles.ts`:

```ts
export interface LoadedProfile {
  profile: Profile
  dir: string
  files: ProfileFile[]
  /** what the image is built from: the base image's reference, or the parent profile's image tag */
  from: string
  /** the profile this one extends, loaded */
  parent?: LoadedProfile
  hash: string
}

/** sha256 over what the image is built from, prepare, entrypoint, volumes and every file (sorted by name); first 12 hex chars */
export function profileHash(p: Profile, files: ProfileFile[], from: string): string {
  const h = crypto.createHash("sha256")
  h.update(`${from}\0${p.prepare}\0${JSON.stringify(p.entrypoint)}\0`)
  // only when there are any, so a profile without volumes keeps the hash it had before they existed
  if (p.volumes.length) h.update(`volumes\0${JSON.stringify(p.volumes)}\0`)
  for (const f of [...files].sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))) {
    h.update(`${f.name}\0${f.mode.toString(8)}\0${f.content.length}\0`)
    h.update(f.content)
  }
  return h.digest("hex").slice(0, 12)
}

/** the tag of a profile's image: its name and its hash */
export const imageTag = (lp: Pick<LoadedProfile, "profile" | "hash">) => `switchyard-sandbox-${lp.profile.name}:${lp.hash}`

/** the repo's profiles, each with its files and hash; a layer's hash covers its parent's, through `from` */
export function loadProfiles(root: string): Map<string, LoadedProfile> {
  const read = readProfiles(root)
  const out = new Map<string, LoadedProfile>()
  const load = (name: string): LoadedProfile => {
    const have = out.get(name)
    if (have) return have
    const r = read.get(name)
    if (!r) throw new Error(`no profile named ${name}`)
    const { dir, ...profile } = r
    const parent = profile.extends ? load(profile.extends) : undefined
    const files = profile.files ? readFiles(path.resolve(dir, profile.files)) : []
    const from = parent ? imageTag(parent) : (profile.base ?? "")
    const lp: LoadedProfile = { profile, dir, files, from, parent, hash: profileHash(profile, files, from) }
    out.set(name, lp)
    return lp
  }
  for (const name of read.keys()) load(name)
  return new Map([...out].sort(([a], [b]) => (a < b ? -1 : 1)))
}
```

`apps/runner/src/sandbox.ts`, in `prepareImage`: `const tag = imageTag(lp)`, and `lp.from` in place of `p.base` in its four places (the two inspects, `pullBase`, and the builder's `Image`). Import `imageTag` beside `LoadedProfile`. A profile with `base` builds exactly as before; Task 2 teaches it the chains.

`turbo.json`: give `test` the inputs `check` has, so a change under `sandboxes/` runs the runner's tests again:

```json
    "test": { "dependsOn": ["^typecheck"], "inputs": ["$TURBO_DEFAULT$", "$TURBO_ROOT$/sandboxes/**"] },
```

- [ ] **Step 9: Run the runner tests and check the shipped hashes**

Run: `bun run --cwd apps/runner test`, then
`bun -e 'const {loadProfiles}=await import(process.cwd()+"/apps/runner/src/profiles.ts");const {findRoot}=await import(process.cwd()+"/packages/kit/cli/fs.ts");for (const [n,l] of loadProfiles(findRoot(process.cwd()))) console.log(n,l.hash)'`
Expected: PASS; then `docker 74764852fce3` and `rust 576b6f8c8afa`, the hashes both had before.

- [ ] **Step 10: Run the gate and commit**

Run: `zsh <scratch>/gate.sh <scratch>/gate-l1.log`
Expected: `gate exit: 0`.

Commit message: `kit, runner: a profile can extend another, inheriting what it leaves out, and keep paths on volumes of their own`

## Task 2: The runner builds a chain, base first, and sweeps what it replaced

**Files:**
- Modify: `apps/runner/src/docker.ts` (after `tarFiles`)
- Modify: `apps/runner/src/sandbox.ts` (`ensureNow`, `prepareImage`, `removeOldImages`, `pullBase`; new `planImage`, `hasImage`, `build`)
- Create: `apps/runner/src/__tests__/fake-docker.ts`
- Test: `apps/runner/src/__tests__/docker.test.ts`, `apps/runner/src/__tests__/images.test.ts` (new)

**Interfaces:**
- Consumes: `LoadedProfile.from`, `LoadedProfile.parent`, `imageTag()` (Task 1).
- Produces: `imageRef(ref: string): string`; `pullParams(ref: string): { fromImage: string; tag: string }`; `refName(ref: string): string`; in `Sandbox`, `type ImagePlan = { pull: string | null; build: LoadedProfile[] }`, `planImage(lp): Promise<ImagePlan>`, `prepareImage(lp, plan): Promise<string>`; `FakeDocker` with `events`, `images`, `containers`, `exitFor`, `addImage()`, `find()`, `byName()`, and `readTar()`, `frame()` for tests.

- [ ] **Step 1: Write the failing reference tests**

In `apps/runner/src/__tests__/docker.test.ts`, change the import to `import { demux, imageRef, pullParams, refName, streamDemux } from "../docker"` and append:

```ts
describe("image references", () => {
  test("pull a digest by the digest, and a tag by the tag", () => {
    expect(pullParams("ubuntu:26.04@sha256:abc")).toEqual({ fromImage: "ubuntu", tag: "sha256:abc" })
    expect(pullParams("docker:dind")).toEqual({ fromImage: "docker", tag: "dind" })
    expect(pullParams("ghcr.io/distribution/distribution:3")).toEqual({ fromImage: "ghcr.io/distribution/distribution", tag: "3" })
    expect(pullParams("registry:5000/x")).toEqual({ fromImage: "registry:5000/x", tag: "latest" })
  })
  test("find an image pinned by digest by its digest alone", () => {
    expect(imageRef("ubuntu:26.04@sha256:abc")).toBe("ubuntu@sha256:abc")
    expect(imageRef("registry:5000/ubuntu:26.04@sha256:abc")).toBe("registry:5000/ubuntu@sha256:abc")
    expect(imageRef("docker:dind")).toBe("docker:dind")
  })
  test("name an image in the log without its digest", () => {
    expect(refName("ubuntu:26.04@sha256:abc")).toBe("ubuntu:26.04")
    expect(refName("docker:dind")).toBe("docker:dind")
  })
})
```

- [ ] **Step 2: Write the engine in memory**

Create `apps/runner/src/__tests__/fake-docker.ts`:

```ts
/**
 * A Docker Engine in memory, for the runner's image tests: the routes a sandbox uses to pull,
 * build, commit, sweep and start, with the engine's refusals. An image a container uses, or one
 * another image was committed on, is refused removal with 409, as the classic store does.
 * `events` records what the engine was asked to do, in order.
 */
import { Docker, DockerError, type RequestOpts } from "../docker"

interface Image {
  Id: string
  refs: string[]
  Parent?: string
  Config: { Env: string[]; Volumes: Record<string, object>; Labels: Record<string, string> }
}

interface Container {
  Id: string
  name: string
  Image: string
  Labels: Record<string, string>
  body: Record<string, unknown>
  archives: Uint8Array[]
  Running: boolean
}

/** one frame of Docker's multiplexed stream: the stream, three zero bytes, the size, the payload */
export function frame(text: string, stream = 1) {
  const payload = new TextEncoder().encode(text)
  const out = new Uint8Array(8 + payload.length)
  out[0] = stream
  new DataView(out.buffer).setUint32(4, payload.length)
  out.set(payload, 8)
  return out
}

/** the files in a ustar archive, as tarFiles writes them */
export function readTar(buf: Uint8Array) {
  const out: { name: string; mode: number; content: string }[] = []
  const text = (from: number, len: number) => new TextDecoder().decode(buf.subarray(from, from + len)).replace(/\0.*$/s, "")
  for (let at = 0; at + 512 <= buf.length && buf[at] !== 0; ) {
    const size = Number.parseInt(text(at + 124, 12).trim(), 8)
    out.push({ name: text(at, 100), mode: Number.parseInt(text(at + 100, 8).trim(), 8), content: text(at + 512, size) })
    at += 512 + Math.ceil(size / 512) * 512
  }
  return out
}

let next = 0
const newId = () => (++next).toString(16).padStart(64, "0")

export class FakeDocker extends Docker {
  events: string[] = []
  images = new Map<string, Image>()
  containers = new Map<string, Container>()
  networks = new Set<string>()
  /** the exit status of a build whose container runs this image */
  exitFor: (image: string) => number = () => 0
  /** what a node's ready check prints */
  execOut = "1.0"

  addImage(ref: string, labels: Record<string, string> = {}, volumes: Record<string, object> = {}, parent?: string) {
    const img: Image = { Id: `sha256:${newId()}`, refs: [ref], Parent: parent, Config: { Env: ["PATH=/usr/bin:/bin"], Volumes: volumes, Labels: labels } }
    this.images.set(img.Id, img)
    return img
  }

  find(ref: string) {
    return [...this.images.values()].find((i) => i.Id === ref || i.refs.includes(ref))
  }

  byName(name: string) {
    return [...this.containers.values()].find((c) => c.name === name)
  }

  override async request(method: string, p: string, opts: RequestOpts = {}): Promise<Response> {
    const url = new URL(`http://docker${p}`)
    const parts = url.pathname.split("/").slice(1).map(decodeURIComponent)
    const q = url.searchParams
    const body = (opts.body ?? {}) as Record<string, unknown>
    const json = (v: unknown, status = 200) => new Response(JSON.stringify(v), { status })
    const done = (status = 204) => new Response(null, { status })

    if (method === "GET" && url.pathname === "/images/json") {
      const want = ((JSON.parse(q.get("filters") ?? "{}") as { label?: string[] }).label ?? []).map((l) => l.split("="))
      const match = (i: Image) => want.every(([k, v]) => (v === undefined ? k in i.Config.Labels : i.Config.Labels[k] === v))
      return json([...this.images.values()].filter(match).map((i) => ({ Id: i.Id, RepoTags: i.refs.filter((r) => !r.includes("@")) })))
    }
    if (method === "GET" && parts[0] === "images" && parts[2] === "json") {
      const img = this.find(parts[1])
      if (!img) throw new DockerError(404, `No such image: ${parts[1]}`)
      return json({ Id: img.Id, Config: img.Config })
    }
    if (method === "POST" && url.pathname === "/images/create") {
      const tag = q.get("tag") ?? "latest"
      const ref = `${q.get("fromImage")}${tag.startsWith("sha256:") ? "@" : ":"}${tag}`
      this.events.push(`pull ${ref}`)
      this.addImage(ref)
      return new Response(`${JSON.stringify({ status: `Pulled ${ref}` })}\n`)
    }
    if (method === "DELETE" && parts[0] === "images") {
      const img = this.find(parts[1])
      if (!img) throw new DockerError(404, `No such image: ${parts[1]}`)
      if ([...this.images.values()].some((i) => i.Parent === img.Id)) throw new DockerError(409, "image has dependent child images")
      if ([...this.containers.values()].some((c) => this.find(c.Image)?.Id === img.Id)) throw new DockerError(409, "image is being used by a container")
      this.images.delete(img.Id)
      this.events.push(`rmi ${img.refs[0]}`)
      return json([{ Deleted: img.Id }])
    }
    if (method === "POST" && url.pathname === "/volumes/create") return json({}, 201)
    if (method === "GET" && url.pathname === "/containers/json") return json([])
    if (method === "POST" && url.pathname === "/containers/create") {
      const c: Container = {
        Id: newId(),
        name: q.get("name") ?? "",
        Image: String(body.Image),
        Labels: (body.Labels ?? {}) as Record<string, string>,
        body,
        archives: [],
        Running: false,
      }
      this.containers.set(c.Id, c)
      this.events.push(c.Labels["dev.switchyard"] === "builder" ? `build ${c.Image}` : `create ${c.name}`)
      return json({ Id: c.Id }, 201)
    }
    if (parts[0] === "containers") {
      const c = this.containers.get(parts[1])
      if (!c) throw new DockerError(404, `No such container: ${parts[1]}`)
      const what = parts[2]
      if (method === "PUT" && what === "archive") {
        c.archives.push(new Uint8Array(opts.raw as Uint8Array))
        return done(200)
      }
      if (method === "POST" && what === "start") {
        c.Running = true
        return done()
      }
      if (method === "GET" && what === "logs") return new Response(frame(q.get("follow") ? "step\n" : "E: failed\n"))
      if (method === "POST" && what === "wait") return json({ StatusCode: this.exitFor(c.Image) })
      if (method === "GET" && what === "json") return json({ State: { Running: c.Running, ExitCode: 0 } })
      if (method === "POST" && what === "exec") return json({ Id: c.Id }, 201)
      if (method === "DELETE" && !what) {
        this.containers.delete(c.Id)
        return done()
      }
    }
    if (method === "POST" && url.pathname === "/commit") {
      const c = this.containers.get(q.get("container") ?? "")
      if (!c) throw new DockerError(404, "No such container")
      const ref = `${q.get("repo")}:${q.get("tag")}`
      const img = this.addImage(ref, body.Labels as Record<string, string>, body.Volumes as Record<string, object>, this.find(c.Image)?.Id)
      img.Config.Env = body.Env as string[]
      this.events.push(`commit ${ref}`)
      return json({ Id: img.Id }, 201)
    }
    if (method === "POST" && parts[0] === "exec" && parts[2] === "start") return new Response(frame(`${this.execOut}\n`))
    if (method === "GET" && parts[0] === "exec" && parts[2] === "json") return json({ ExitCode: 0 })
    if (method === "GET" && url.pathname === "/networks") return json([])
    if (method === "GET" && parts[0] === "networks") {
      if (!this.networks.has(parts[1])) throw new DockerError(404, `network ${parts[1]} not found`)
      return json({ Name: parts[1] })
    }
    if (method === "POST" && url.pathname === "/networks/create") {
      this.networks.add(String(body.Name))
      return json({ Id: String(body.Name) }, 201)
    }
    if (method === "DELETE" && parts[0] === "networks") {
      this.networks.delete(parts[1])
      return done()
    }
    throw new Error(`FakeDocker: no route for ${method} ${p}`)
  }
}
```

- [ ] **Step 3: Write the failing image tests**

Create `apps/runner/src/__tests__/images.test.ts`:

```ts
import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { imageTag, type LoadedProfile, loadProfiles } from "../profiles"
import { Sandbox } from "../sandbox"
import { FakeDocker } from "./fake-docker"

const DIGEST = `sha256:${"f".repeat(64)}`
const LINUX = `name: linux
title: Linux
description: The machine.
base: ubuntu:26.04@${DIGEST}
prepare: echo linux
entrypoint: [sleep, infinity]
shell: [bash]
volumes: [/var/lib/docker]
nodes: { default: 1, max: 3 }
ready: { run: "true" }
reset: "true"
`
const RUST = `name: rust
title: Rust
description: Rust on the machine.
extends: linux
prepare: echo rust
`
const DOCKER = `name: docker
title: Docker
description: Docker on the machine.
extends: linux
prepare: echo docker
`

let tmp = ""
afterEach(() => {
  if (tmp) fs.rmSync(tmp, { recursive: true, force: true })
  tmp = ""
})

/** write these profiles into a repo of their own (over what is there) and load it as the runner does */
function load(profiles: Record<string, string>) {
  tmp ||= fs.mkdtempSync(path.join(os.tmpdir(), "sy-images-"))
  for (const [name, yaml] of Object.entries(profiles)) {
    fs.mkdirSync(path.join(tmp, "sandboxes", name), { recursive: true })
    fs.writeFileSync(path.join(tmp, "sandboxes", name, "profile.yaml"), yaml)
  }
  return loadProfiles(tmp)
}

function setup(profiles = load({ linux: LINUX, rust: RUST }), docker = new FakeDocker()) {
  const logs: string[] = []
  const sandbox = new Sandbox(docker, profiles, {}, (l) => logs.push(l))
  return { docker, logs, sandbox, profiles }
}

const tag = (profiles: Map<string, LoadedProfile>, name: string) => {
  const lp = profiles.get(name)
  if (!lp) throw new Error(`the ${name} profile is missing`)
  return imageTag(lp)
}
const builds = (d: FakeDocker) => d.events.filter((e) => /^(pull|build|commit) /.test(e))
const removed = (d: FakeDocker) => d.events.filter((e) => e.startsWith("rmi "))

it("pulls the base image by its digest, then builds the base's image and the layer's on it", async () => {
  const { docker, sandbox, profiles } = setup()
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  const linux = tag(profiles, "linux")
  const rust = tag(profiles, "rust")
  expect(builds(docker)).toEqual([`pull ubuntu@${DIGEST}`, `build ubuntu@${DIGEST}`, `commit ${linux}`, `build ${linux}`, `commit ${rust}`])
  expect(sandbox.info.phase).toBe("ready")
})

it("commits each image with its profile's label and the volumes it keeps", async () => {
  const { docker, sandbox, profiles } = setup()
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  const img = docker.find(tag(profiles, "rust"))
  expect(img?.Config.Volumes).toEqual({ "/var/lib/docker": {} })
  expect(img?.Config.Labels).toEqual({ "dev.switchyard": "image", "dev.switchyard.profile": "rust" })
})

it("after the layer's build fails, starting again builds only the layer", async () => {
  const { docker, sandbox, profiles } = setup()
  const linux = tag(profiles, "linux")
  docker.exitFor = (image) => (image === linux ? 1 : 0)
  await expect(sandbox.ensure({ profile: "rust", nodes: 1 })).rejects.toThrow(/Preparing the Rust image failed \(exit 1\)/)
  expect(sandbox.info.phase).toBe("error")
  docker.exitFor = () => 0
  docker.events = []
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  expect(builds(docker)).toEqual([`build ${linux}`, `commit ${tag(profiles, "rust")}`])
})

it("rebuilds the layer when its base changes, and removes the old images, the layer's first", async () => {
  const first = setup()
  await first.sandbox.ensure({ profile: "rust", nodes: 1 })
  await first.sandbox.destroy()
  const old = { linux: tag(first.profiles, "linux"), rust: tag(first.profiles, "rust") }
  const next = setup(load({ linux: LINUX.replace("echo linux", "echo linux 2") }), first.docker)
  first.docker.events = []
  await next.sandbox.ensure({ profile: "rust", nodes: 1 })
  const linux = tag(next.profiles, "linux")
  expect(builds(first.docker)).toEqual([`build ubuntu@${DIGEST}`, `commit ${linux}`, `build ${linux}`, `commit ${tag(next.profiles, "rust")}`])
  expect(removed(first.docker)).toEqual([`rmi ${old.rust}`, `rmi ${old.linux}`])
})

it("keeps an old base while another layer's image is built on it, and removes it once that layer is built again", async () => {
  const a = setup(load({ linux: LINUX, rust: RUST, docker: DOCKER }))
  await a.sandbox.ensure({ profile: "rust", nodes: 1 })
  await a.sandbox.ensure({ profile: "docker", nodes: 1 }, true)
  await a.sandbox.destroy()
  const old = { linux: tag(a.profiles, "linux"), docker: tag(a.profiles, "docker") }
  const b = setup(load({ linux: LINUX.replace("echo linux", "echo linux 2") }), a.docker)
  await b.sandbox.ensure({ profile: "rust", nodes: 1 })
  // the old Docker image is built on the old base, so the engine refuses to remove the base
  expect(a.docker.find(old.linux)).toBeDefined()
  await b.sandbox.ensure({ profile: "docker", nodes: 1 }, true)
  expect(a.docker.find(old.docker)).toBeUndefined()
  expect(a.docker.find(old.linux)).toBeUndefined()
  await b.sandbox.destroy()
})

it("removes the image an older profile left, such as the Debian Rust image", async () => {
  const { docker, sandbox } = setup()
  docker.addImage("switchyard-sandbox-rust:576b6f8c8afa", { "dev.switchyard": "image", "dev.switchyard.profile": "rust" })
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  expect(removed(docker)).toContain("rmi switchyard-sandbox-rust:576b6f8c8afa")
})

it("pulls and builds nothing when every image is there", async () => {
  const { docker, sandbox } = setup()
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  await sandbox.destroy()
  docker.events = []
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  expect(builds(docker)).toEqual([])
})
```

- [ ] **Step 4: Run them and see them fail**

Run: `bun run --cwd apps/runner test src/__tests__/docker.test.ts src/__tests__/images.test.ts`
Expected: FAIL. `pullParams` is not exported; the first image test pulls `ubuntu:26.04@sha256:…` as `fromImage=ubuntu`, `tag=26.04@sha256:…`, and a layer's start tries to pull its parent's tag instead of building it.

- [ ] **Step 5: Implement the references**

`apps/runner/src/docker.ts`, after `tarFiles`:

```ts
/** the reference the engine finds an image by: a tag beside a digest is dropped, since the digest decides */
export const imageRef = (ref: string) => (ref.includes("@") ? ref.replace(/:[^/:@]+@/, "@") : ref)

/** `fromImage` and `tag` for POST /images/create: a digest goes in `tag` */
export function pullParams(ref: string): { fromImage: string; tag: string } {
  const r = imageRef(ref)
  const at = r.indexOf("@")
  if (at >= 0) return { fromImage: r.slice(0, at), tag: r.slice(at + 1) }
  const m = /^(.*):([^/:]+)$/.exec(r)
  return m ? { fromImage: m[1], tag: m[2] } : { fromImage: r, tag: "latest" }
}

/** an image's name for the log, without its digest: ubuntu:26.04 */
export const refName = (ref: string) => ref.split("@")[0]
```

- [ ] **Step 6: Implement the chain in the sandbox**

`apps/runner/src/sandbox.ts`. Import `imageRef, pullParams, refName` from `./docker`. Above `class Sandbox`:

```ts
/** what a start must do before its nodes can run: the base image to pull, if any, and the images to build, the base's first */
type ImagePlan = { pull: string | null; build: LoadedProfile[] }
```

In `ensureNow`: `const image = await this.prepareImage(lp, await this.planImage(lp))`.

Replace `prepareImage`, `removeOldImages` and `pullBase` with:

```ts
  /**
   * The images a profile's start needs that are not on this machine: from the profile down its
   * chain to the first image that is there. Only a chain's own base image is ever pulled; a
   * parent profile's image is built.
   */
  private async planImage(lp: LoadedProfile): Promise<ImagePlan> {
    const build: LoadedProfile[] = []
    for (let x: LoadedProfile | undefined = lp; x; x = x.parent) {
      if (await this.hasImage(imageTag(x))) break
      build.unshift(x)
    }
    const root = build[0]
    const pull = root && !root.parent && !(await this.hasImage(imageRef(root.from))) ? root.from : null
    return { pull, build }
  }

  private hasImage(ref: string) {
    return this.docker.json("GET", `/images/${encodeURIComponent(ref)}/json`).then(
      () => true,
      () => false,
    )
  }

  /** pull and build what the plan says, the base first, and return the profile's image */
  private async prepareImage(lp: LoadedProfile, plan: ImagePlan) {
    if (plan.pull) await this.pullBase(plan.pull)
    for (const x of plan.build) await this.build(x)
    if (plan.build.length) await this.removeOldImages(lp)
    return imageTag(lp)
  }

  /** build one profile's image on what it starts from: the base image, or its parent profile's image */
  private async build(x: LoadedProfile) {
    const p = x.profile
    const tag = imageTag(x)
    const from = x.parent ? x.from : imageRef(x.from)
    this.log(`Preparing the ${p.title} sandbox image`)
    const base = await this.docker.json<{ Config: { Env?: string[]; Volumes?: Record<string, object> } }>("GET", `/images/${encodeURIComponent(from)}/json`)
    await this.docker.json("POST", "/volumes/create", { body: { Name: BUILD_CACHE.volume, Labels: { [LABEL]: "cache" } } })
    const tmp = await this.docker.json<{ Id: string }>("POST", `/containers/create`, {
      body: {
        Image: from,
        Entrypoint: ["sh", "-c"],
        Cmd: [`set -e\n${p.prepare}`],
        Env: [`SWITCHYARD_CACHE=${BUILD_CACHE.path}`],
        Labels: { [LABEL]: "builder" },
        HostConfig: { Mounts: [{ Type: "volume", Source: BUILD_CACHE.volume, Target: BUILD_CACHE.path }] },
      },
    })
    try {
      if (x.files.length) {
        await this.docker.buffer("PUT", `/containers/${tmp.Id}/archive?path=/`, { raw: tarFiles(x.files), contentType: "application/x-tar" })
      }
      await this.docker.buffer("POST", `/containers/${tmp.Id}/start`)
      const following = this.follow(tmp.Id).catch(() => {})
      // a first build downloads every tool the profile installs, which takes a long time on a slow link
      const wait = await this.docker.json<{ StatusCode: number }>("POST", `/containers/${tmp.Id}/wait`, { timeoutMs: 3_600_000 })
      await following
      if (wait.StatusCode !== 0) {
        const logs = demux(await this.docker.buffer("GET", `/containers/${tmp.Id}/logs?stdout=1&stderr=1&tail=20`))
        const tail = (logs.stdout + logs.stderr).trim().split("\n").slice(-5).join("\n")
        throw new Error(`Preparing the ${p.title} image failed (exit ${wait.StatusCode}):\n${tail}`)
      }
      const [repo, version] = tag.split(":")
      await this.docker.buffer(
        "POST",
        `/commit?container=${tmp.Id}&repo=${encodeURIComponent(repo)}&tag=${version}&comment=${encodeURIComponent("switchyard sandbox")}`,
        {
          body: {
            Entrypoint: p.entrypoint,
            Cmd: [],
            Env: base.Config.Env ?? [],
            WorkingDir: "/root",
            Volumes: { ...(base.Config.Volumes ?? {}), ...Object.fromEntries(p.volumes.map((v) => [v, {}])) },
            Labels: { [LABEL]: "image", [`${LABEL}.profile`]: p.name },
          },
        },
      )
      this.log(`Built ${tag}`)
    } finally {
      await this.docker.buffer("DELETE", `/containers/${tmp.Id}?force=1&v=1`).catch(() => {})
    }
  }

  /**
   * Remove what earlier builds left: for the profile and each profile under it, every image but
   * the current one. The layer goes first, so that the base an old layer was built on is free to
   * go after it. An image a container uses, or (on the classic image store) one another image is
   * built on, stays: the engine refuses, and the next build of that layer tries again.
   */
  private async removeOldImages(lp: LoadedProfile) {
    for (let x: LoadedProfile | undefined = lp; x; x = x.parent) {
      const keep = imageTag(x)
      const filters = JSON.stringify({ label: [`${LABEL}=image`, `${LABEL}.profile=${x.profile.name}`] })
      const images = await this.docker.json<{ Id: string; RepoTags?: string[] }[]>("GET", `/images/json?filters=${encodeURIComponent(filters)}`).catch(() => [])
      for (const img of images) {
        if (img.RepoTags?.includes(keep)) continue
        await this.docker.buffer("DELETE", `/images/${img.Id}`).catch(() => {})
      }
    }
  }

  private async pullBase(ref: string) {
    const { fromImage, tag } = pullParams(ref)
    this.log(`Pulling ${refName(ref)} (first run only)`)
    let lastStatus = ""
    await this.docker.progress("POST", `/images/create?fromImage=${encodeURIComponent(fromImage)}&tag=${encodeURIComponent(tag)}`, {}, (o) => {
      const s = String(o.status ?? "")
      if (s && s !== lastStatus && !o.progressDetail) this.log(s)
      lastStatus = s
    })
  }
```

- [ ] **Step 7: Run the runner tests**

Run: `bun run --cwd apps/runner test`
Expected: PASS, every test.

- [ ] **Step 8: Run the gate and commit**

Run: `zsh <scratch>/gate.sh <scratch>/gate-l2.log`
Expected: `gate exit: 0`.

Commit message: `runner: build a missing base before its layer, pull bases by digest, and remove every image a build replaced, the layer's first`

## Task 3: VS Code's port and token, and no more editor terminal (protocol 3)

**Files:**
- Modify: `packages/kit/src/profile.ts` (`Profile.editor`, new `editorOf`, `parseProfile`)
- Modify: `packages/kit/src/protocol.ts` (`PROTOCOL`, `SandboxInfo.editor`, `term.start`, `termId`, `nodeOfTerm`; `EDITOR_TERM` goes)
- Create: `apps/runner/src/editor.ts`
- Modify: `apps/runner/src/sandbox.ts` (imports, `Active`, `publish`, `createNode`, `startCommand`, `openShell`)
- Modify: `apps/runner/src/messages.ts`, `apps/runner/src/server.ts:9,110,115,168`
- Modify: `sandboxes/rust/profile.yaml:108-115` (`editor: [nvim]` and the reset's Neovim lines go)
- Modify: `apps/web/src/sandbox/terms.ts`, `apps/web/src/sandbox/runner-client.ts:3,270,293-296`, `apps/web/src/sandbox/terminal-dock.tsx`, `apps/web/src/sandbox/terminal.tsx:64-66,88,110`
- Test: `packages/kit/src/__tests__/profile.test.ts`, `packages/kit/src/__tests__/protocol.test.ts`, `apps/runner/src/__tests__/editor.test.ts` (new), `apps/runner/src/__tests__/images.test.ts`, `apps/runner/src/__tests__/messages.test.ts`, `apps/runner/src/__tests__/server.test.ts`, `apps/runner/src/__tests__/sandbox.test.ts`, `apps/runner/src/__tests__/profiles.test.ts`, `apps/web/src/sandbox/__tests__/terms.test.ts`

**Interfaces:**
- Consumes: `parseProfile(src, file, parent?)` and the `LINUX` fixture (Task 1); `FakeDocker`, `readTar`, `setup`, `load`, `LINUX`, `RUST` in `images.test.ts` (Task 2).
- Produces: `Profile.editor?: { port: number }`; `PROTOCOL = 3`; `SandboxInfo.editor?: { port: number; token: string }`; `ClientMsg` `term.start` is `{ t, term, node, cols, rows }`; `nodeOfTerm(term)` knows `node1`…`node9` only; `EDITOR_TERM` no longer exists; `apps/runner/src/editor.ts` exports `portFree(port)`, `freePort()`, `editorHostPort(port, free?, pick?)`, `newEditorToken()`; `startCommand(p: Profile): string`; `Sandbox.openShell(n, cols, rows)`.

- [ ] **Step 1: Write the failing kit tests**

`packages/kit/src/__tests__/profile.test.ts`: in the `LINUX` fixture from Task 1, change `editor: [code]` to `editor: { port: 8090 }`. Replace the whole `describe("editor", …)` block with:

```ts
describe("editor", () => {
  it("reads the port VS Code's gate listens on in node 1", () => {
    expect(parseProfile(`${base}editor: { port: 8090 }`, "p.yaml").editor).toEqual({ port: 8090 })
  })
  it("has no editor unless it says so", () => {
    expect(parseProfile(base, "p.yaml").editor).toBeUndefined()
  })
  for (const bad of ["[nvim]", "8090", "{ port: 0 }", "{ port: 70000 }", "{ port: 8090.5 }", '{ port: "8090" }', "{ port: 8090, host: x }"])
    it(`refuses editor: ${bad}`, () => {
      expect(() => parseProfile(`${base}editor: ${bad}`, "p.yaml")).toThrow('"editor" must be { port: <number> }')
    })
  it("refuses a port the profile also publishes as one of its ports", () => {
    expect(() => parseProfile(`${base}ports: [8080-8090]\neditor: { port: 8090 }`, "p.yaml")).toThrow('"editor.port" 8090 is also in "ports"')
  })
})
```

`packages/kit/src/__tests__/protocol.test.ts`: import `{ nodeOfTerm, termId }` only, and replace the test "runs the editor on node 1" with:

```ts
it("has no terminal but the nodes'", () => {
  for (const t of ["editor", "node0", "node10", "Node1"]) expect(nodeOfTerm(t)).toBeNull()
})
```

- [ ] **Step 2: Run them and see them fail**

Run: `bun run --cwd packages/kit test src/__tests__/profile.test.ts src/__tests__/protocol.test.ts`
Expected: FAIL. `editor: { port: 8090 }` is refused with `"editor" must be a list of strings`, `[nvim]` is accepted, and `nodeOfTerm("editor")` is 1.

- [ ] **Step 3: Implement the kit's side**

`packages/kit/src/profile.ts`. In `interface Profile`, replace the `editor` field:

```ts
  /** VS Code in node 1: the port its gate listens on, published on the learner's 127.0.0.1 */
  editor?: { port: number }
```

Above `parseProfile`, beside `portsOf`:

```ts
/** `editor`: { port } and nothing else, the port a whole number from 1 to 65535 */
function editorOf(o: Obj, file: string): { port: number } {
  const e = o.editor
  const keys = e && typeof e === "object" && !Array.isArray(e) ? Object.keys(e) : []
  const port = keys.length === 1 && keys[0] === "port" ? (e as Obj).port : undefined
  if (typeof port !== "number" || !Number.isInteger(port) || port < 1 || port > 65535) throw new ContentError(file, null, `"editor" must be { port: <number> }`)
  return { port }
}
```

In `parseProfile`, replace the `const editor = …` line with these three, and the returned `ports: or("ports", () => portsOf(o, file)),` with `ports,`:

```ts
  const ports = or("ports", () => portsOf(o, file))
  const editor = o.editor === undefined ? from?.editor : editorOf(o, file)
  if (editor && ports.includes(editor.port)) throw new ContentError(file, null, `"editor.port" ${editor.port} is also in "ports"`)
```

`packages/kit/src/protocol.ts`:

```ts
export const PROTOCOL = 3
```

In `SandboxInfo`, replace the `editor` field:

```ts
  /** VS Code in node 1: its port on the learner's 127.0.0.1 and the token its address needs; sent only to paired pages */
  editor?: { port: number; token: string }
```

In `ClientMsg`, replace the `term.start` member and its comment:

```ts
  | { t: "term.start"; term: string; node: number; cols: number; rows: number }
```

Replace the three lines from `/** one terminal per node, and the editor's…` through `nodeOfTerm`:

```ts
/** one terminal per node */
export const termId = (node: number) => `node${node}`
export const nodeOfTerm = (term: string): number | null => (/^node[1-9]$/.test(term) ? Number(term.slice(4)) : null)
```

- [ ] **Step 4: Run the kit tests**

Run: `bun run --cwd packages/kit test`
Expected: PASS, every test.

- [ ] **Step 5: Write the failing runner tests**

Create `apps/runner/src/__tests__/editor.test.ts`:

```ts
import { describe, expect, it } from "bun:test"
import net from "node:net"

import { editorHostPort, freePort, newEditorToken, portFree } from "../editor"

describe("editor port", () => {
  it("keeps the profile's port when it is free", async () => {
    expect(
      await editorHostPort(
        8090,
        async () => true,
        async () => 5555,
      ),
    ).toBe(8090)
  })
  it("picks another port when the profile's is busy", async () => {
    expect(
      await editorHostPort(
        8090,
        async () => false,
        async () => 5555,
      ),
    ).toBe(5555)
  })
  it("finds a port that is really free, and sees a busy one", async () => {
    const p = await freePort()
    expect(p).toBeGreaterThan(0)
    expect(await portFree(p)).toBe(true)
    const s = net.createServer().listen(p, "127.0.0.1")
    await new Promise((r) => s.once("listening", r))
    expect(await portFree(p)).toBe(false)
    expect(await editorHostPort(p)).not.toBe(p)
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

Append to `apps/runner/src/__tests__/images.test.ts`, importing `readTar` beside `FakeDocker`:

```ts
it("gives node 1 the editor's port on 127.0.0.1 and a new token, in a file only root reads", async () => {
  const { docker, logs, sandbox } = setup(load({ linux: `${LINUX}editor: { port: 8090 }\n`, rust: RUST }))
  await sandbox.ensure({ profile: "linux", nodes: 2 })
  const editor = sandbox.info.editor
  if (!editor) throw new Error("the sandbox has no editor")
  expect(editor.token).toMatch(/^[A-Za-z0-9_-]{32}$/)
  const node1 = docker.byName("switchyard-linux-1")
  const node2 = docker.byName("switchyard-linux-2")
  expect(node1?.archives.flatMap((a) => readTar(a))).toEqual([{ name: "etc/switchyard/editor-token", mode: 0o600, content: editor.token }])
  expect((node1?.body.HostConfig as { PortBindings: object }).PortBindings).toEqual({ "8090/tcp": [{ HostIp: "127.0.0.1", HostPort: String(editor.port) }] })
  // never in the environment, the container's settings or the log
  expect(JSON.stringify(node1?.body)).not.toContain(editor.token)
  expect(logs.join("\n")).not.toContain(editor.token)
  expect(node2?.archives).toEqual([])
  expect((node2?.body.HostConfig as { PortBindings: object }).PortBindings).toEqual({})
  // a recreated sandbox refuses the old address
  await sandbox.reset("hard")
  expect(sandbox.info.editor?.token).toMatch(/^[A-Za-z0-9_-]{32}$/)
  expect(sandbox.info.editor?.token).not.toBe(editor.token)
  await sandbox.destroy()
})
```

`apps/runner/src/__tests__/messages.test.ts`: replace the test "takes the editor on node 1, and a folder for the editor only" with:

```ts
  it("opens a shell on its own node only, with nothing but its size", () => {
    expect(p(j({ t: "term.start", term: "editor", node: 1, cols: 80, rows: 24 }))).toBeNull()
    expect(p(j({ t: "term.start", term: "node1", node: 2, cols: 80, rows: 24 }))).toBeNull()
    expect(p(j({ t: "term.start", term: "node1", node: 1, cols: 80, rows: 24, folder: "/root/lab/a" }))).toEqual({
      t: "term.start",
      term: "node1",
      node: 1,
      cols: 80,
      rows: 24,
    })
  })
```

`apps/runner/src/__tests__/server.test.ts`: import `{ PROTOCOL, type ServerMsg, STOPPED }` only. In "closes a terminal that was closed while it opened…", start and close `node1` with no folder:

```ts
    send({ t: "term.start", term: "node1", node: 1, cols: 80, rows: 24 })
    await until(() => !!opened)
    expect(calls).toEqual([[1, 80, 24]])
    send({ t: "term.close", term: "node1" })
```

and expect `[{ t: "term.exit", term: "node1", code: 0 }]` at its end. Append a guard, which passes already: `/health` answers anyone on the machine, so it must never carry the sandbox's state, and with it the token:

```ts
it("says nothing of the sandbox on /health, so no page that is not paired learns the editor's token", async () => {
  const sandbox = Object.assign(new EventEmitter(), {
    info: { ...STOPPED, phase: "ready", profile: "linux", editor: { port: 8090, token: "tok".repeat(11) } },
    profilesInfo: () => [],
    openShell: async () => {
      throw new Error("no shell")
    },
    exec: async () => ({ code: 0, stdout: "", stderr: "" }),
  }) as unknown as Sandbox
  const port = await freePort()
  const server = startServer(sandbox, { port, token: "t", origins: [], version: "0", idleMinutes: 0 }, () => {})
  try {
    const res = await fetch(`http://127.0.0.1:${port}/health`)
    expect(res.status).toBe(200)
    const text = await res.text()
    expect(JSON.parse(text)).toMatchObject({ ok: true, protocol: PROTOCOL })
    expect(text).not.toContain("tok")
  } finally {
    server.stop(true)
  }
})
```

`apps/runner/src/__tests__/sandbox.test.ts`: drop `editor: [nvim]` from the fixture, make its description `Rust.`, and delete the test "starts the editor in its folder, or in the workdir when the folder is gone".

`apps/runner/src/__tests__/profiles.test.ts`: in "loads the rust profile, with its editor and the grading helpers", delete `expect(r.profile.editor).toEqual(["nvim"])` and rename it "loads the rust profile, with the grading helpers".

- [ ] **Step 6: Run them and see them fail**

Run: `bun run --cwd apps/runner test`
Expected: FAIL. `../editor` does not exist; the image test finds no `editor` on the sandbox's info and no token in node 1; `term.start` keeps its `folder`; `EDITOR_TERM` is not exported, so `messages.ts` and `server.ts` fail to load.

- [ ] **Step 7: Implement the runner's side**

Create `apps/runner/src/editor.ts`:

```ts
/**
 * VS Code in node 1, for profiles with `editor`: the port it is published on and the token it
 * wants. The token is new for every node 1, so a recreated sandbox refuses the old address.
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

`apps/runner/src/sandbox.ts`:
- Drop `import net from "node:net"` and the local `portFree`; add `import { editorHostPort, newEditorToken, portFree } from "./editor"`.
- In `interface Active`, after `ports`:

```ts
  /** VS Code in node 1: its port on 127.0.0.1 and its token */
  editor?: { port: number; token: string }
```

- In `publish`: `editor: a?.editor,`.
- In `createNode`, inside `if (first) { … }` after the ports loop:

```ts
      if (p.editor) {
        a.editor = { port: await editorHostPort(p.editor.port), token: newEditorToken() }
        this.log(`The editor will be on 127.0.0.1:${a.editor.port}`)
      }
```

  after the `bindings` declaration:

```ts
    if (first && p.editor && a.editor) bindings[`${p.editor.port}/tcp`] = [{ HostIp: "127.0.0.1", HostPort: String(a.editor.port) }]
```

  and between `this.publish()` and the start:

```ts
    if (first && a.editor) {
      // a file, not an environment variable, so the token never shows in the learner's `env` or in `docker inspect`
      const token = { name: "etc/switchyard/editor-token", content: new TextEncoder().encode(a.editor.token), mode: 0o600 }
      await this.docker.buffer("PUT", `/containers/${created.Id}/archive?path=/`, { raw: tarFiles([token]), contentType: "application/x-tar" })
    }
```

- Replace `startCommand` and its comment:

```ts
/** what a terminal runs in a node: the profile's shell in $HOME, or sh when the shell is missing */
export function startCommand(p: Profile): string {
  return `cd /root; if command -v ${quote(p.shell[0])} >/dev/null 2>&1; then exec ${p.shell.map(quote).join(" ")}; else exec sh -l; fi`
}
```

- `openShell`: comment `/** interactive shell with a TTY on a node */`, signature `async openShell(n: number, cols: number, rows: number): Promise<Shell>`, delete the `if (editor && !p.editor) throw …` line, and `const start = startCommand(p)`.

`apps/runner/src/messages.ts`: import `{ type ClientMsg, MAX_EXEC_MS, nodeOfTerm, type SandboxReq }`, delete the `folder` validator and its comment, and replace the `term.start` case:

```ts
    case "term.start":
      // a node's shell, on its own node
      if (!term(m.term) || !node(m.node) || nodeOfTerm(m.term) !== m.node || !size(m.cols) || !size(m.rows)) return null
      return { t: "term.start", term: m.term, node: m.node, cols: m.cols, rows: m.rows }
```

`apps/runner/src/server.ts`: import `{ nodeOfTerm, PROTOCOL, type ServerMsg }` from the protocol; `startTerm` loses its `folder` parameter, opens `sandbox.openShell(node, cols, rows)`, and the `term.start` case calls `startTerm(ws, m.term, m.node, m.cols, m.rows)`.

`sandboxes/rust/profile.yaml`: delete `editor: [nvim]`, and at the top of `reset` the two comment lines and `pkill -KILL -x nvim || true`; the next comment starts `# every process but PID 1` instead of `# then every process but PID 1`. Neither key is in the image's hash, which stays `576b6f8c8afa`.

- [ ] **Step 8: Run the runner tests**

Run: `bun run --cwd apps/runner test`
Expected: PASS, every test.

- [ ] **Step 9: Update the web's terminal tests**

`apps/web/src/sandbox/__tests__/terms.test.ts`:
- import `{ type ClientMsg, type SandboxInfo, STOPPED }`; in `setup`, `terms.onData("node1", (d) => seen.push(d))`.
- delete the tests "starts the editor on node 1, in the folder it was given", "restarts the editor on another folder once the old session has exited", "keeps the editor running when the folder is the same", "says so when the editor closes, and opens it again on Enter" and "opens an editor that exited again on the folder Open in the editor asks for".
- replace "leaves the editor closed through the sandbox's updates and new views until Enter, as after a soft reset" with:

```ts
  it("leaves a shell that exited closed through the sandbox's updates and new views until Enter", () => {
    const { terms, sent, seen } = setup()
    terms.attach("node1", 80, 24)
    // the shell exits, the sandbox says it is ready again, and the dock makes its views again
    terms.exit("node1")
    terms.sandbox(sandbox([1]))
    terms.attach("node1", 80, 24)
    expect(sent).toHaveLength(1)
    expect(seen.at(-1)).toContain("shell exited, press Enter for a new one")
    terms.input("node1", "x")
    expect(sent).toHaveLength(1)
    terms.input("node1", "\r")
    expect(sent.at(-1)).toEqual({ t: "term.start", term: "node1", node: 1, cols: 80, rows: 24 })
  })
```

- in "forgets the output and blanks the views on clear", use `"node1"` for `EDITOR_TERM`.

- [ ] **Step 10: Run them and see them fail**

Run: `bun run --cwd apps/web test`
Expected: FAIL. `terms.ts` imports `EDITOR_TERM`, which the protocol no longer exports.

- [ ] **Step 11: Take the editor terminal out of the web**

`apps/web/src/sandbox/terms.ts`:
- The header comment's first sentence: `one session per term, a node's shell, with the output it has had and when to start it.`
- Import `{ type ClientMsg, nodeOfTerm, type SandboxInfo }`; delete `RESET`, and `folder` and `restart` from `interface Term`, and `editorFolder` with its comment.
- `start` sends `this.send({ t: "term.start", term, node, ...t.size })`.
- Replace `data`, `exit`, `sandbox` and `disconnected`:

```ts
  data(term: string, d: string) {
    if (this.terms.has(term)) this.emit(term, d)
  }

  exit(term: string) {
    const t = this.terms.get(term)
    if (!t?.started) return
    t.started = false
    t.closed = true
    this.emit(term, note("shell exited, press Enter for a new one"))
  }

  /** sessions on nodes that are gone end; the ones views want start on nodes that are ready, unless they exited */
  sandbox(info: SandboxInfo) {
    for (const [term, t] of this.terms) {
      const node = nodeOfTerm(term)
      if (!t.started || info.nodes.some((n) => n.n === node)) continue
      t.started = false
      this.emit(term, note(`node ${node} was removed`))
    }
    for (const [term, t] of this.terms) if (t.wanted && !t.started && !t.closed) this.start(term)
  }

  /** the connection closed, and every session with it */
  disconnected() {
    for (const t of this.terms.values()) t.started = false
  }
```

`apps/web/src/sandbox/runner-client.ts`: the header comment says `used by the terminals (one per node), task checks and resets.`; the section comment `/* ---------- terminals: one per node ---------- */`; delete `editorFolder` and its comment.

`apps/web/src/sandbox/terminal-dock.tsx`:
- Import `{ type ProfileInfo, termId }` from the protocol.
- Delete the `TerminalDock` comment's paragraph that begins "A profile with an editor adds an Editor tab".
- Delete `view`, `opened`, `editor`, `showEditor` and `showTheEditor`; `pick` keeps `setTab(n)` and `saveTab(n)` only.
- The "Run" listener reads `CustomEvent<{ node?: number }>`, and loses `if (d?.term === EDITOR_TERM) return` and `setView("term")`.
- Delete the two effects commented "Open in the editor" on a task… and the editor's session starts….
- The tablist shows for more than one node only:

```tsx
        {nodes.length > 1 && (
          <div role="tablist" aria-label="Nodes" className="flex items-center gap-0.5 rounded-md bg-muted/60 p-0.5">
            {nodes.map((n) => (
              <button
                key={n}
                type="button"
                role="tab"
                aria-selected={n === node}
                onClick={() => pick(n)}
                className={cn(TAB_CLASS, "font-mono", n === node && TAB_ON)}
              >
                node{n}
              </button>
            ))}
          </div>
        )}
```

- "Clear the screen" shows always (drop `!showEditor &&`).
- The ready body holds the node's terminal alone:

```tsx
      {sb.ready ? (
        <div className="relative min-h-0 flex-1">
          <div className="absolute inset-0">
            <Suspense fallback={<div className="h-full bg-card" />}>
              <Terminal key={node} term={termId(node)} />
            </Suspense>
          </div>
        </div>
```

`apps/web/src/sandbox/terminal.tsx`, comments only: line 64 `modes a full-screen program set: a terminal editor's mouse and focus reports, the alternate screen.`; line 66 `reports goes a terminal editor's save on losing focus.`; line 88 `// Option-drag selects text on a Mac while a program such as vim has the mouse; Shift-drag does elsewhere`; line 110 ``/** xterm.js view onto a node's shell (`node1`…) */``.

`apps/web/src/blocks/task.tsx` stays: its "Open in the editor" shows only when `sandbox.editor` is set, and no profile has an editor until Task 8.

- [ ] **Step 12: Run the web tests, then the gate**

Run: `bun run --cwd apps/web test`
Expected: PASS, every test.

Run: `git grep -n -E "EDITOR_TERM|editorFolder" -- apps packages`
Expected: no output.

Run: `zsh <scratch>/gate.sh <scratch>/gate-l3.log`
Expected: `gate exit: 0`.

In `<scratch>/ensure.ts`, say `protocol: 3` in its hello, and print `editor port <n>` when the result has an editor, never its token.

- [ ] **Step 13: Commit**

Commit message: `kit, runner, web: VS Code's port and a token for every node 1 come back, and the editor's terminal session goes (protocol 3)`

- [ ] **Step 14: Restart the runner and start a sandbox through it**

From this commit on, the site in `bun run dev` speaks protocol 3, and the runner on :4839 speaks 2 until it restarts. Restart it, as the Global Constraints say:
1. `kill $(lsof -nP -iTCP:4839 -sTCP:LISTEN -t)`;
2. in the background (the Bash tool's `run_in_background`), `bun apps/runner/src/index.ts --idle 0 >><scratch>/runner.log 2>&1`;
3. `python3 <scratch>/waitlog.py <scratch>/runner.log Listening 60`, which prints the matching line or `timeout`;
4. `grep -v -i -E "pair|code|token" <scratch>/runner.log | tail -n 5`.

Run: `bun <scratch>/ensure.ts rust >><scratch>/ensure-l3.log 2>&1; grep -v -i -E "pair|code|token" <scratch>/ensure-l3.log | tail -n 3`
Expected: `starting` lines, then `<n>s ready; editor no; phase ready; engine 1.99.0`. No profile has an editor until Task 8.

Run: `docker image ls switchyard-sandbox-rust --format '{{.Tag}}'`
Expected: `576b6f8c8afa` alone. Neither `editor` nor `reset` is in the image's hash, so the start reused the Rust image.

## Task 4: A start reports its stages

**Files:**
- Modify: `packages/kit/src/protocol.ts` (`SetupStep`, `SandboxInfo.setup`)
- Modify: `apps/runner/src/sandbox.ts` (`setup`, `stage`, `endStages`, `publish`, `ensureNow`, `prepareImage`, `reset`, `destroy`)
- Test: `apps/runner/src/__tests__/images.test.ts`

**Interfaces:**
- Consumes: `planImage`, `ImagePlan`, `prepareImage(lp, plan)`, `refName()` (Task 2); `setup`, `load`, `tag`, `LINUX`, `RUST` in `images.test.ts` (Task 2).
- Produces: `interface SetupStep { id: string; label: string; state: "waiting" | "active" | "done" | "failed"; startedAt?: number; endedAt?: number }`; `SandboxInfo.setup?: SetupStep[]`. Step ids are `pull`, `build:<profile>` and `node:<n>`; labels are `Download <image>`, `Build the <Title> image` and `Start node <n>`. A start publishes the phase `building` while it pulls or builds and `starting` while it starts nodes, with the active stage's label as `message`; it never publishes `stopped` on the way, a recreate included.

- [ ] **Step 1: Write the failing tests**

Append to `apps/runner/src/__tests__/images.test.ts`, importing `type SandboxInfo` from `@switchyard/kit/protocol`:

```ts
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

it("reports a first start as stages with their times, and never says stopped on the way", async () => {
  const { sandbox } = setup()
  const seen = await watch(sandbox, () => sandbox.ensure({ profile: "rust", nodes: 1 }))
  const last = seen.at(-1)
  expect(last?.phase).toBe("ready")
  expect(stages(last)).toEqual([
    "pull | Download ubuntu:26.04 | done",
    "build:linux | Build the Linux image | done",
    "build:rust | Build the Rust image | done",
    "node:1 | Start node 1 | done",
  ])
  for (const s of last?.setup ?? []) expect(s.endedAt).toBeGreaterThanOrEqual(s.startedAt ?? Number.NaN)
  // each stage was the active one, in turn, and said so as the sandbox's message
  const active = seen.flatMap((i) => i.setup?.filter((s) => s.state === "active").map((s) => s.label) ?? [])
  expect([...new Set(active)]).toEqual(["Download ubuntu:26.04", "Build the Linux image", "Build the Rust image", "Start node 1"])
  expect([...new Set(seen.slice(0, -1).map((i) => i.message))]).toEqual(["Download ubuntu:26.04", "Build the Linux image", "Build the Rust image", "Start node 1"])
  expect([...new Set(seen.slice(0, -1).map((i) => i.phase))]).toEqual(["building", "starting"])
})

it("lists only the stages a start needs", async () => {
  const { sandbox } = setup()
  await sandbox.ensure({ profile: "linux", nodes: 1 })
  await sandbox.destroy()
  expect(sandbox.info.setup).toBeUndefined()
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  expect(stages(sandbox.info)).toEqual(["build:rust | Build the Rust image | done", "node:1 | Start node 1 | done"])
})

it("marks the stage that failed, and leaves the ones after it waiting", async () => {
  const { docker, sandbox, profiles } = setup()
  const linux = tag(profiles, "linux")
  docker.exitFor = (image) => (image === linux ? 1 : 0)
  await expect(sandbox.ensure({ profile: "rust", nodes: 1 })).rejects.toThrow(/Preparing the Rust image failed/)
  expect(sandbox.info.phase).toBe("error")
  expect(stages(sandbox.info)).toEqual([
    "pull | Download ubuntu:26.04 | done",
    "build:linux | Build the Linux image | done",
    "build:rust | Build the Rust image | failed",
    "node:1 | Start node 1 | waiting",
  ])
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
  await sandbox.ensure({ profile: "rust", nodes: 1 })
  const seen = await watch(sandbox, () => sandbox.reset("hard"))
  expect(seen.map((i) => i.phase)).not.toContain("stopped")
  expect(seen[0]?.phase).toBe("resetting")
  expect(stages(seen.at(-1))).toEqual(["node:1 | Start node 1 | done"])
  await sandbox.destroy()
})
```

- [ ] **Step 2: Run them and see them fail**

Run: `bun run --cwd apps/runner test src/__tests__/images.test.ts`
Expected: FAIL. `setup` is undefined on every info, the phase between the image and node 1 is `stopped`, and a recreate publishes `stopped` after its teardown.

- [ ] **Step 3: Add the stages to the protocol**

`packages/kit/src/protocol.ts`, above `SandboxInfo`:

```ts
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
```

In `SandboxInfo`, after `startedAt`:

```ts
  /** the stages of the start in progress or the last one, failed or done, until the sandbox is removed */
  setup?: SetupStep[]
```

- [ ] **Step 4: Report the stages from the sandbox**

`apps/runner/src/sandbox.ts`: import `type SetupStep` from the protocol. In the class, after `status`:

```ts
  /** the stages of the start in progress or the last one */
  private setup: SetupStep[] = []
```

In `publish`, after `startedAt`:

```ts
      // copies: a stage changes after it is sent
      setup: this.setup.length ? this.setup.map((s) => ({ ...s })) : undefined,
```

After `publish`:

```ts
  /** finish the active stage and start `id`'s, and say so as the sandbox's phase and message */
  private stage(id: string, phase: SandboxPhase) {
    const next = this.setup.find((s) => s.id === id)
    if (!next || next.state === "active") return
    const now = Date.now()
    for (const s of this.setup) if (s.state === "active") Object.assign(s, { state: "done", endedAt: now })
    Object.assign(next, { state: "active", startedAt: now })
    this.publish({ phase, message: next.label })
  }

  /** the start ended: its active stage is done, or failed */
  private endStages(failed = false) {
    const now = Date.now()
    for (const s of this.setup) if (s.state === "active") Object.assign(s, { state: failed ? "failed" : "done", endedAt: now })
  }
```

In `ensureNow`, replace everything from `const fresh = !this.active` to the end of the method:

```ts
    const fresh = !this.active
    const added: number[] = []
    try {
      const plan = fresh ? await this.planImage(lp) : null
      const waiting = (id: string, label: string): SetupStep => ({ id, label, state: "waiting" })
      this.setup = [
        ...(plan?.pull ? [waiting("pull", `Download ${refName(plan.pull)}`)] : []),
        ...(plan?.build ?? []).map((x) => waiting(`build:${x.profile.name}`, `Build the ${x.profile.title} image`)),
        ...Array.from({ length: Math.max(0, count - this.nodes.size) }, (_, i) => this.nodes.size + 1 + i).map((n) => waiting(`node:${n}`, `Start node ${n}`)),
      ]
      if (plan) {
        const image = await this.prepareImage(lp, plan)
        // the network and the Docker Hub cache are part of starting node 1
        this.stage("node:1", "starting")
        const network = await this.ensureNetwork(p.name)
        const mirror = p.mirror ? await this.startMirror(p.name, network) : undefined
        this.active = { lp, image, network, mirror, memory, cpus: this.overrides.cpus ?? p.resources.cpus, ports: [], startedAt: Date.now() }
      }
      for (let n = this.nodes.size + 1; n <= count; n++) {
        added.push(n)
        this.stage(`node:${n}`, "starting")
        await this.createNode(n)
        await this.waitReady(n)
      }
      this.endStages()
      this.publish({})
      return this.info
    } catch (e) {
      this.endStages(true)
      // a failed first start leaves nothing behind; a failed scale-up keeps the nodes that work
      if (fresh) await this.teardown()
      else for (const n of added) await this.removeNode(n)
      this.publish(fresh ? { phase: "error", message: (e as Error).message } : {})
      throw e
    }
```

In `prepareImage`, stage the pull and each build:

```ts
  private async prepareImage(lp: LoadedProfile, plan: ImagePlan) {
    if (plan.pull) {
      this.stage("pull", "building")
      await this.pullBase(plan.pull)
    }
    for (const x of plan.build) {
      this.stage(`build:${x.profile.name}`, "building")
      await this.build(x)
    }
    if (plan.build.length) await this.removeOldImages(lp)
    return imageTag(lp)
  }
```

In `reset`, the hard branch goes straight from its teardown to the start:

```ts
      const req = this.lastReq
      this.publish({ phase: "resetting", message: "Recreating the sandbox" })
      await this.teardown()
      // straight on to the start's own stages, so the app never sees a stopped sandbox on the way
      if (!req) {
        this.setup = []
        this.publish({})
        return
      }
      await this.ensureNow(req, true)
      this.log("Sandbox recreated from scratch")
```

In `destroy`, clear the stages before publishing:

```ts
    return this.serial(async () => {
      await this.teardown()
      this.setup = []
      this.publish({})
    })
```

- [ ] **Step 5: Run the runner tests**

Run: `bun run --cwd apps/runner test`
Expected: PASS, every test.

- [ ] **Step 6: Run the gate and commit**

Run: `zsh <scratch>/gate.sh <scratch>/gate-l4.log`
Expected: `gate exit: 0`.

Commit message: `kit, runner: a start reports its stages, each with its times, and never says stopped on the way`

- [ ] **Step 7: Restart the runner and watch a start's steps**

The runner's code changed. Restart it, as the Global Constraints say:
1. `kill $(lsof -nP -iTCP:4839 -sTCP:LISTEN -t)`;
2. in the background (the Bash tool's `run_in_background`), `bun apps/runner/src/index.ts --idle 0 >><scratch>/runner.log 2>&1`;
3. `python3 <scratch>/waitlog.py <scratch>/runner.log Listening 60`, which prints the matching line or `timeout`;
4. `grep -v -i -E "pair|code|token" <scratch>/runner.log | tail -n 5`.

Run: `bun <scratch>/ensure.ts rust >><scratch>/ensure-l4.log 2>&1; grep -v -i -E "pair|code|token" <scratch>/ensure-l4.log | tail -n 2`
Expected: `<n>s starting Start node 1`, then `<n>s ready; editor no; phase ready; engine 1.99.0`. The Rust image is there, so the start has one step, `node:1`, and its label is the message.

## Task 5: The gate in front of VS Code

**Files:**
- Create: `sandboxes/linux/files/usr/local/lib/sandbox/sandbox-editor.cjs`
- Create: `sandboxes/linux/files/usr/local/bin/sandbox-editor` (mode 0755)
- Test: `apps/runner/src/__tests__/sandbox-editor.test.ts` (new)

**Interfaces:**
- Consumes: the token file `/etc/switchyard/editor-token` the runner writes (Task 3).
- Produces: `sandbox-editor` (no arguments): reads the token, runs openvscode-server on 127.0.0.1:8091 and the gate on 0.0.0.0:8090, and exits with VS Code. `sandbox-editor.cjs` exports `createGate({ token, upstream: { host, port } }): http.Server`, `strip(url, token): string | null`, `forward(headers, token)`, `respond(headers)` and `redact(text, token): string`. The editor's address is `http://127.0.0.1:<port>/<token>/`, and `http://127.0.0.1:<port>/<token>/version` answers without starting the workbench.

The test lives with the runner's tests: a `__tests__` folder under `files/` would be copied into the image. `sandboxes/linux/` has no `profile.yaml` until Task 8, and the loader skips a folder without one.

- [ ] **Step 1: Write the failing test**

Create `apps/runner/src/__tests__/sandbox-editor.test.ts`:

```ts
import { afterAll, beforeAll, describe, expect, it } from "bun:test"
import http from "node:http"
import { createRequire } from "node:module"
import net from "node:net"

interface Gate {
  createGate(o: { token: string; upstream: { host: string; port: number } }): http.Server
  redact(text: string, token: string): string
}
const gate = createRequire(import.meta.url)("../../../../sandboxes/linux/files/usr/local/lib/sandbox/sandbox-editor.cjs") as Gate

const TOKEN = "t0K3n_-".repeat(5).slice(0, 32)
/** what VS Code was asked, in order */
const seen: { url: string; headers: http.IncomingHttpHeaders }[] = []
const upstream = http.createServer((req, res) => {
  seen.push({ url: req.url ?? "", headers: req.headers })
  res.writeHead(200, { "content-type": "text/plain", "set-cookie": [`vscode-tkn=${TOKEN}; Path=/`, "vscode.nls.locale=en; Path=/"] })
  res.end("vscode")
})
upstream.on("upgrade", (req, socket) => {
  seen.push({ url: req.url ?? "", headers: req.headers })
  socket.end("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
})
let server: http.Server
let port = 0

const listen = (s: http.Server | net.Server) => new Promise<number>((r) => s.listen(0, "127.0.0.1", () => r((s.address() as net.AddressInfo).port)))

beforeAll(async () => {
  const up = await listen(upstream)
  server = gate.createGate({ token: TOKEN, upstream: { host: "127.0.0.1", port: up } })
  port = await listen(server)
})
afterAll(() => {
  server.close()
  upstream.close()
})

/** a GET, as a page's script makes it unless `sec-fetch-dest` says otherwise */
function get(p: string, headers: Record<string, string> = {}, to = port) {
  return new Promise<{ status: number; headers: http.IncomingHttpHeaders; body: string }>((resolve, reject) => {
    const req = http.request({ host: "127.0.0.1", port: to, path: p, headers: { "sec-fetch-dest": "empty", ...headers } }, (res) => {
      let body = ""
      res.setEncoding("utf8")
      res.on("data", (d) => (body += d))
      res.on("end", () => resolve({ status: res.statusCode ?? 0, headers: res.headers, body }))
    })
    req.on("error", reject)
    req.end()
  })
}

/** a WebSocket handshake on a raw socket: the gate's answer, up to its close */
function upgrade(p: string) {
  return new Promise<string>((resolve, reject) => {
    const s = net.connect(port, "127.0.0.1", () =>
      s.write(`GET ${p} HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n`),
    )
    let got = ""
    s.setEncoding("utf8")
    s.on("data", (d) => (got += d))
    s.on("close", () => resolve(got))
    s.on("error", reject)
  })
}

describe("the editor's gate", () => {
  it("refuses every address but the token's, and never asks VS Code", async () => {
    seen.length = 0
    for (const p of ["/", "/x/", `/${TOKEN.slice(0, -1)}/`, `/${TOKEN}x/`, `/x${TOKEN}/`, `/x/${TOKEN}/`, `//${TOKEN}/`]) expect((await get(p)).status).toBe(403)
    expect(seen).toEqual([])
  })

  it("sends the token without its slash on to the workbench, the query kept", async () => {
    const bare = await get(`/${TOKEN}`)
    expect(bare.status).toBe(302)
    expect(bare.headers.location).toBe(`/${TOKEN}/`)
    const folder = await get(`/${TOKEN}?folder=/root/lab/a`)
    expect(folder.status).toBe(302)
    expect(folder.headers.location).toBe(`/${TOKEN}/?folder=/root/lab/a`)
  })

  it("clears what the browser kept of an earlier node 1, once for a tab and once for a frame", async () => {
    for (const dest of ["document", "iframe"]) {
      const first = await get(`/${TOKEN}/?folder=/root/lab`, { "sec-fetch-dest": dest })
      expect(first.headers["clear-site-data"]).toBe('"storage"')
      expect(first.headers["cache-control"]).toBe("no-store")
      expect(first.body).toContain("location.reload()")
      expect((await get(`/${TOKEN}/?folder=/root/lab`, { "sec-fetch-dest": dest })).body).toBe("vscode")
    }
  })

  it("hands VS Code the token as its cookie and the base path, and nothing that names another host", async () => {
    seen.length = 0
    const r = await get(`/${TOKEN}/static/x.js?v=1`, {
      cookie: "vscode.nls.locale=en",
      "x-forwarded-host": "elsewhere.example",
      forwarded: "host=elsewhere.example",
      "x-original-host": "elsewhere.example",
    })
    expect(r.status).toBe(200)
    expect(seen[0]?.url).toBe("/static/x.js?v=1")
    expect(seen[0]?.headers.cookie).toBe(`vscode.nls.locale=en; vscode-tkn=${TOKEN}`)
    expect(seen[0]?.headers["x-forwarded-prefix"]).toBe(`/${TOKEN}`)
    expect(seen[0]?.headers.host).toBe(`127.0.0.1:${port}`)
    for (const h of ["x-forwarded-host", "forwarded", "x-original-host"]) expect(seen[0]?.headers[h]).toBeUndefined()
    // the browser never gets the token as a cookie
    expect(r.headers["set-cookie"]).toEqual(["vscode.nls.locale=en; Path=/"])
  })

  it("lets a WebSocket through with the token only", async () => {
    seen.length = 0
    expect(await upgrade("/x/socket")).toStartWith("HTTP/1.1 403")
    expect(seen).toEqual([])
    expect(await upgrade(`/${TOKEN}/socket?reconnectionToken=r`)).toStartWith("HTTP/1.1 101")
    expect(seen[0]?.url).toBe("/socket?reconnectionToken=r")
    expect(seen[0]?.headers.cookie).toBe(`vscode-tkn=${TOKEN}`)
  })

  it("says the editor is starting while VS Code does not answer yet", async () => {
    const gone = net.createServer()
    const dead = await listen(gone)
    gone.close()
    const early = gate.createGate({ token: TOKEN, upstream: { host: "127.0.0.1", port: dead } })
    const at = await listen(early)
    try {
      const r = await get(`/${TOKEN}/static/x.js`, {}, at)
      expect(r.status).toBe(502)
      expect(r.body).toContain('http-equiv="refresh"')
    } finally {
      early.close()
    }
  })

  it("takes the token out of every line it logs", () => {
    expect(gate.redact(`GET /${TOKEN}/x for ${TOKEN}`, TOKEN)).toBe("GET /<token>/x for <token>")
  })
})
```

- [ ] **Step 2: Run it and see it fail**

Run: `bun run --cwd apps/runner test src/__tests__/sandbox-editor.test.ts`
Expected: FAIL: `Cannot find module '../../../../sandboxes/linux/files/usr/local/lib/sandbox/sandbox-editor.cjs'`.

- [ ] **Step 3: Write the gate**

Create `sandboxes/linux/files/usr/local/lib/sandbox/sandbox-editor.cjs`:

```js
"use strict"
/**
 * The gate in front of VS Code in node 1, and the only way in: port 8090.
 *
 * openvscode-server takes its connection token from a query (?tkn=) once and from a cookie
 * after that. The site frames the editor from another site, and a frame from another site does
 * not send its cookies, so that cookie never comes back. The gate keeps the token in the path
 * instead, http://127.0.0.1:<port>/<token>/, checks it on every request and every WebSocket,
 * and hands VS Code the cookie itself. VS Code takes its base path from x-forwarded-prefix, so
 * every address it makes keeps the token.
 *
 * The token never reaches a log: the gate prints <token> in its place, in its own lines and
 * in VS Code's.
 */
const crypto = require("node:crypto")
const fs = require("node:fs")
const http = require("node:http")
const net = require("node:net")
const { spawn } = require("node:child_process")

const TOKEN_FILE = "/etc/switchyard/editor-token"
const COOKIE = "vscode-tkn"
const UPSTREAM = { host: "127.0.0.1", port: 8091 }
const PORT = 8090
/** hop-by-hop headers, which a proxy never passes on */
const HOP = new Set(["connection", "keep-alive", "proxy-connection", "transfer-encoding", "upgrade", "te", "trailer", "proxy-authenticate", "proxy-authorization"])

/** what follows /<token> in `url`: "" or "?…" for the token alone, "/…" below it, null for any other address */
function strip(url, token) {
  if (!url.startsWith("/")) return null
  const end = url.slice(1).search(/[/?]/)
  const first = Buffer.from(end < 0 ? url.slice(1) : url.slice(1, end + 1))
  const want = Buffer.from(token)
  if (first.length !== want.length || !crypto.timingSafeEqual(first, want)) return null
  return end < 0 ? "" : url.slice(end + 1)
}

/** the headers VS Code gets: no hop-by-hop or forwarding headers, the token as its cookie, and the base path */
function forward(headers, token) {
  const out = {}
  for (const [k, v] of Object.entries(headers)) {
    if (HOP.has(k) || k === "cookie" || k === "forwarded" || k === "x-original-host" || k.startsWith("x-forwarded-")) continue
    out[k] = v
  }
  const cookies = String(headers.cookie ?? "")
    .split(";")
    .map((c) => c.trim())
    .filter((c) => c && !c.startsWith(`${COOKIE}=`))
  out.cookie = [...cookies, `${COOKIE}=${token}`].join("; ")
  out["x-forwarded-prefix"] = `/${token}`
  return out
}

/** the headers the browser gets: no hop-by-hop headers, and never the token as a cookie */
function respond(headers) {
  const out = {}
  for (const [k, v] of Object.entries(headers)) {
    if (HOP.has(k)) continue
    if (k === "set-cookie") {
      const keep = (Array.isArray(v) ? v : [v]).filter((c) => !c.trim().startsWith(`${COOKIE}=`))
      if (keep.length) out[k] = keep
      continue
    }
    out[k] = v
  }
  return out
}

/** an HTTP server that lets through to VS Code only what is under /<token>/ */
function createGate({ token, upstream }) {
  // where the workbench has loaded since this gate started: a tab, and a frame, whose storage is its own
  const cleared = new Set()
  const server = http.createServer((req, res) => {
    const send = (status, body, headers = {}) => {
      res.writeHead(status, { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store", ...headers })
      res.end(body)
    }
    const rest = strip(req.url ?? "", token)
    if (rest === null) return send(403, "Forbidden\n")
    if (rest === "" || rest.startsWith("?")) return send(302, "", { location: `/${token}/${rest}` })
    const dest = String(req.headers["sec-fetch-dest"] ?? "document")
    if (req.method === "GET" && (rest === "/" || rest.startsWith("/?")) && (dest === "document" || dest === "iframe") && !cleared.has(dest)) {
      // a new node 1 is a new machine: what the browser kept of the last one's editor (open files, views, state) goes first
      cleared.add(dest)
      return send(200, "<!doctype html><script>location.reload()</script>\n", { "content-type": "text/html; charset=utf-8", "clear-site-data": '"storage"' })
    }
    const up = http.request({ ...upstream, method: req.method, path: rest, headers: forward(req.headers, token) }, (r) => {
      res.writeHead(r.statusCode ?? 502, respond(r.headers))
      r.pipe(res)
    })
    up.on("error", () => {
      if (res.headersSent) return res.destroy()
      send(502, '<!doctype html><meta http-equiv="refresh" content="1"><p>The editor is starting…</p>\n', { "content-type": "text/html; charset=utf-8" })
    })
    req.pipe(up)
  })
  server.on("upgrade", (req, socket, head) => {
    const rest = strip(req.url ?? "", token)
    if (rest === null || !rest.startsWith("/")) {
      socket.end("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
      return
    }
    const up = net.connect(upstream.port, upstream.host, () => {
      const headers = { ...forward(req.headers, token), connection: "Upgrade", upgrade: String(req.headers.upgrade ?? "websocket") }
      const lines = Object.entries(headers).flatMap(([k, v]) => (Array.isArray(v) ? v : [v]).map((x) => `${k}: ${x}`))
      up.write(`${req.method} ${rest} HTTP/1.1\r\n${lines.join("\r\n")}\r\n\r\n`)
      if (head?.length) up.write(head)
      up.pipe(socket)
      socket.pipe(up)
    })
    const end = () => {
      up.destroy()
      socket.destroy()
    }
    up.on("error", end)
    up.on("close", end)
    socket.on("error", end)
    socket.on("close", end)
  })
  return server
}

/** `text` with <token> in the token's place */
const redact = (text, token) => text.split(token).join("<token>")

/** copy a stream to another a line at a time, the token taken out */
function pipeRedacted(from, to, token) {
  let rest = ""
  from.setEncoding("utf8")
  from.on("data", (d) => {
    rest += d
    const lines = rest.split("\n")
    rest = lines.pop() ?? ""
    for (const l of lines) to.write(`${redact(l, token)}\n`)
  })
  from.on("end", () => {
    if (rest) to.write(`${redact(rest, token)}\n`)
  })
}

function main() {
  const token = fs.readFileSync(TOKEN_FILE, "utf8").trim()
  if (!/^[A-Za-z0-9_-]{32}$/.test(token)) {
    console.error(`sandbox-editor: ${TOKEN_FILE} holds no token`)
    process.exit(1)
  }
  const code = spawn(
    "/opt/openvscode-server/bin/openvscode-server",
    [
      ...["--host", UPSTREAM.host, "--port", String(UPSTREAM.port)],
      ...["--connection-token-file", TOKEN_FILE, "--extensions-dir", "/opt/vscode-extensions", "--default-folder", "/root/lab"],
      ...["--disable-workspace-trust", "--telemetry-level", "off"],
    ],
    { stdio: ["ignore", "pipe", "pipe"] },
  )
  pipeRedacted(code.stdout, process.stdout, token)
  pipeRedacted(code.stderr, process.stderr, token)
  code.on("exit", (status, signal) => process.exit(status ?? (signal ? 1 : 0)))
  for (const sig of ["SIGTERM", "SIGINT"]) process.on(sig, () => code.kill("SIGTERM"))
  const server = createGate({ token, upstream: UPSTREAM })
  server.on("error", (e) => {
    console.error(`sandbox-editor: ${e.message}`)
    code.kill("SIGTERM")
    process.exit(1)
  })
  server.listen(PORT, "0.0.0.0", () => console.log(`sandbox-editor: the gate listens on ${PORT}`))
}

module.exports = { createGate, strip, forward, respond, redact }
if (require.main === module) main()
```

Create `sandboxes/linux/files/usr/local/bin/sandbox-editor`, and `chmod 755` it:

```sh
#!/bin/sh
# VS Code behind its gate, in node 1; sandbox-dockerd keeps it running
exec /opt/openvscode-server/node /usr/local/lib/sandbox/sandbox-editor.cjs "$@"
```

- [ ] **Step 4: Run the test**

Run: `bun run --cwd apps/runner test src/__tests__/sandbox-editor.test.ts`
Expected: PASS, 7 tests.

- [ ] **Step 5: Run the gate and commit**

Run: `zsh <scratch>/gate.sh <scratch>/gate-l5.log`
Expected: `gate exit: 0`.

Commit message: `sandboxes: a gate in front of VS Code takes its token in the path, so the site can frame it from another site`

## Task 6: The editor in the site

**Files:**
- Modify: `apps/web/src/sandbox/editor.ts` (rewritten)
- Create: `apps/web/src/sandbox/editor-frame.tsx`
- Modify: `apps/web/src/sandbox/runner-state.ts` (`dockView`)
- Modify: `apps/web/src/sandbox/terminal-dock.tsx`
- Modify: `apps/web/src/app/shell.tsx`
- Test: `apps/web/src/sandbox/__tests__/editor.test.ts`, `apps/web/src/sandbox/__tests__/editor-frame.test.tsx`, `apps/web/src/sandbox/__tests__/runner-state.test.ts`

**Interfaces:**
- Consumes: `SandboxInfo.editor?: { port: number; token: string }` (Task 3), sent only to paired pages; the gate's address `http://127.0.0.1:<port>/<token>/` (Task 5).
- Produces:
  - `type EditorInfo = NonNullable<SandboxInfo["editor"]>`
  - `editorUrl(e: EditorInfo, folder?: string): string`
  - `interface EditorView { shown: boolean; opened: boolean; folder?: string }`
  - `createEditorStore()` → `{ get(): EditorView; subscribe(l): () => void; show(folder?: string): void; hide(): void }`; `editorStore`; `useEditor(): EditorView`
  - `openEditor(folder?: string): void`: shows the editor and fires `switchyard:editor`, which opens the dock
  - `EditorFrame({ editor, folder })`, `EditorTabLink({ editor, folder })`
  - `dockView(s: { status: RunnerState["status"]; sandbox: { phase: SandboxPhase } }): "work" | "progress" | "idle"`. Task 7 builds the dock's body on it.

No profile has an editor until Task 8, so the tab, the frame and the header button first show there. Task 8's browser check covers the tab and the frame, and Task 9's, on a Rust lesson, the header button.

- [ ] **Step 1: Write the failing tests**

Create `apps/web/src/sandbox/__tests__/editor.test.ts`:

```ts
import { describe, expect, it } from "bun:test"

import { createEditorStore, editorUrl } from "../editor"

const E = { port: 8090, token: "t0K3n_-".repeat(5).slice(0, 32) }

describe("editorUrl", () => {
  it("puts the token first in the path, then the folder and VS Code's skipped welcome in the query", () => {
    const u = new URL(editorUrl(E, "/root/lab/editor_tour"))
    expect(u.origin).toBe("http://127.0.0.1:8090")
    expect(u.pathname).toBe(`/${E.token}/`)
    expect(u.searchParams.get("folder")).toBe("/root/lab/editor_tour")
    expect(JSON.parse(u.searchParams.get("payload") ?? "")).toEqual([["skipWelcome", "true"]])
    // never VS Code's own ?tkn=, which trades the token for a cookie a frame on another site is not sent
    expect(u.searchParams.has("tkn")).toBe(false)
  })

  it("leaves the folder to VS Code when given none", () => {
    expect(new URL(editorUrl(E)).searchParams.has("folder")).toBe(false)
  })

  it("is a new address when a recreate gives the editor a new token", () => {
    expect(editorUrl({ ...E, token: "a".repeat(32) }, "/root/lab")).not.toBe(editorUrl(E, "/root/lab"))
  })
})

describe("the editor store", () => {
  it("makes the frame on first use, and keeps it behind the terminals after", () => {
    const s = createEditorStore()
    expect(s.get()).toEqual({ shown: false, opened: false })
    s.show()
    expect(s.get()).toEqual({ shown: true, opened: true })
    s.hide()
    expect(s.get()).toEqual({ shown: false, opened: true })
  })

  it("keeps its folder when shown without one, and moves to a new one", () => {
    const s = createEditorStore()
    s.show("/root/lab/a")
    s.hide()
    s.show()
    expect(s.get().folder).toBe("/root/lab/a")
    s.show("/root/lab/b")
    expect(s.get()).toEqual({ shown: true, opened: true, folder: "/root/lab/b" })
  })

  it("tells its listeners of each change, and only of a change", () => {
    const s = createEditorStore()
    let calls = 0
    const off = s.subscribe(() => calls++)
    s.hide()
    s.show()
    s.show()
    s.show("/root/lab/a")
    s.hide()
    s.hide()
    expect(calls).toBe(3)
    off()
    s.show()
    expect(calls).toBe(3)
  })
})
```

Create `apps/web/src/sandbox/__tests__/editor-frame.test.tsx`:

```tsx
import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { TooltipProvider } from "@/ui/tooltip"
import { editorUrl } from "../editor"
import { EditorFrame, EditorTabLink } from "../editor-frame"

const E = { port: 8090, token: "t0K3n_-".repeat(5).slice(0, 32) }
const FOLDER = "/root/lab/editor_tour"
/** the address as React writes it into an attribute */
const attr = (s: string) => s.replaceAll("&", "&amp;")

describe("EditorFrame", () => {
  it("frames VS Code on the editor's address, with the clipboard and the local network allowed", () => {
    const html = renderToStaticMarkup(<EditorFrame editor={E} folder={FOLDER} />)
    expect(html).toContain('title="VS Code"')
    expect(html).toContain(`src="${attr(editorUrl(E, FOLDER))}"`)
    expect(html).toContain('allow="clipboard-read; clipboard-write; local-network-access"')
  })
})

describe("EditorTabLink", () => {
  it("opens the frame's own address in a tab of its own, and tells that tab nothing of the site", () => {
    // the app wraps every page in a TooltipProvider; a tooltip refuses to render without one
    const html = renderToStaticMarkup(
      <TooltipProvider>
        <EditorTabLink editor={E} folder={FOLDER} />
      </TooltipProvider>,
    )
    expect(html).toContain(`href="${attr(editorUrl(E, FOLDER))}"`)
    expect(html).toContain('target="_blank"')
    expect(html).toContain('rel="noreferrer"')
    expect(html).toContain('aria-label="Open the editor in a new tab"')
  })
})
```

In `apps/web/src/sandbox/__tests__/runner-state.test.ts`, import `dockView` beside `nodeReadyIn` and `sandboxReady`, and append:

```ts
describe("dockView", () => {
  // the frame and the terminals live in the work view, so a reset takes them away and brings them back new:
  // a terminal on a new shell, and VS Code loaded again on the token the sandbox has now
  it("holds the work only while the sandbox is ready", () => {
    expect(dockView(state({}))).toBe("work")
    for (const phase of ["resetting", "building", "starting", "error"] as const) expect(dockView(state({ phase }))).toBe("progress")
    expect(dockView(state({ phase: "stopped" }))).toBe("idle")
    expect(dockView(state({ status: "offline", phase: "resetting" }))).toBe("idle")
  })
})
```

- [ ] **Step 2: Run them and see them fail**

Run: `bun run --cwd apps/web test`
Expected: FAIL. `createEditorStore`, `editorUrl`, `EditorFrame`, `EditorTabLink` and `dockView` are not exported.

- [ ] **Step 3: The address, the store and the opener**

Replace `apps/web/src/sandbox/editor.ts`:

```ts
/** VS Code in node 1, for sandboxes whose profile has an editor */
import { useSyncExternalStore } from "react"

import type { SandboxInfo } from "@switchyard/kit/protocol"

export type EditorInfo = NonNullable<SandboxInfo["editor"]>

/**
 * The editor's address on the learner's machine, opening `folder` when given.
 *
 * The token is the path's first part. The gate in front of VS Code checks it there and serves VS
 * Code under it, so the page needs no cookie, which a browser does not send a frame on another site.
 */
export function editorUrl(e: EditorInfo, folder?: string): string {
  const q = new URLSearchParams()
  if (folder) q.set("folder", folder)
  // VS Code's welcome page would cover the files on every first load
  q.set("payload", JSON.stringify([["skipWelcome", "true"]]))
  return `http://127.0.0.1:${e.port}/${e.token}/?${q}`
}

/** what the dock does with the editor */
export interface EditorView {
  /** the dock shows the editor rather than a terminal */
  shown: boolean
  /** the frame exists: it is made on first use, then kept behind the terminals */
  opened: boolean
  /** the folder the frame is on; none is VS Code's default, the lab folder */
  folder?: string
}

export function createEditorStore() {
  let view: EditorView = { shown: false, opened: false }
  const listeners = new Set<() => void>()
  const set = (next: EditorView) => {
    view = next
    for (const l of listeners) l()
  }
  return {
    get: () => view,
    subscribe(l: () => void) {
      listeners.add(l)
      return () => {
        listeners.delete(l)
      }
    },
    /** show the editor; a folder moves the frame to it, none keeps the one it has */
    show(folder?: string) {
      const next = { shown: true, opened: true, folder: folder ?? view.folder }
      if (!view.shown || next.folder !== view.folder) set(next)
    },
    /** back to the terminals; the editor stays as it was behind them */
    hide() {
      if (view.shown) set({ ...view, shown: false })
    },
  }
}

export const editorStore = createEditorStore()

export function useEditor(): EditorView {
  return useSyncExternalStore(editorStore.subscribe, editorStore.get)
}

/** show the editor in the dock, on `folder` when given; the shell opens the dock if it is closed */
export function openEditor(folder?: string) {
  editorStore.show(folder)
  window.dispatchEvent(new Event("switchyard:editor"))
}
```

- [ ] **Step 4: The frame and the new-tab link**

Create `apps/web/src/sandbox/editor-frame.tsx`:

```tsx
import { AppWindowIcon } from "lucide-react"

import { Button } from "@/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/ui/tooltip"
import { type EditorInfo, editorUrl } from "./editor"

/**
 * VS Code in node 1, in a frame. The clipboard is allowed for copy and paste inside the editor, and
 * the local network for a page from the web to load the editor from 127.0.0.1, which Chrome asks
 * the learner to allow.
 */
export function EditorFrame({ editor, folder }: { editor: EditorInfo; folder?: string }) {
  return (
    <iframe
      title="VS Code"
      src={editorUrl(editor, folder)}
      allow="clipboard-read; clipboard-write; local-network-access"
      className="size-full border-0 bg-background"
    />
  )
}

/** the same address in a browser tab of its own, for a browser that refuses the frame */
export function EditorTabLink({ editor, folder }: { editor: EditorInfo; folder?: string }) {
  return (
    <Tooltip>
      <TooltipTrigger asChild>
        <Button asChild variant="ghost" size="icon-sm" className="size-7 text-muted-foreground">
          <a href={editorUrl(editor, folder)} target="_blank" rel="noreferrer" aria-label="Open the editor in a new tab">
            <AppWindowIcon className="size-3.5" />
          </a>
        </Button>
      </TooltipTrigger>
      <TooltipContent>Open the editor in a new tab</TooltipContent>
    </Tooltip>
  )
}
```

- [ ] **Step 5: What the dock's body holds**

`apps/web/src/sandbox/runner-state.ts`, with `import type { SandboxPhase } from "@switchyard/kit/protocol"` under the first import:

```ts
/**
 * What the sandbox dock's body holds. The work, its terminals and the editor, shows only while the
 * sandbox is ready: a reset or a recreate takes it away and brings it back new, so a terminal starts
 * on a new shell and the editor loads again, on the token the sandbox has now. `progress` is a start
 * or a reset under way, or one that failed; `idle` is everything else.
 */
export function dockView(s: { status: RunnerState["status"]; sandbox: { phase: SandboxPhase } }): "work" | "progress" | "idle" {
  if (s.status !== "connected" || s.sandbox.phase === "stopped") return "idle"
  return s.sandbox.phase === "ready" ? "work" : "progress"
}
```

- [ ] **Step 6: Run the web tests**

Run: `bun run --cwd apps/web test`
Expected: PASS, every test.

- [ ] **Step 7: The Editor tab, the frame and the new-tab link in the dock**

`apps/web/src/sandbox/terminal-dock.tsx`, on Task 3's version. Add the imports:

```tsx
import { editorStore, useEditor } from "./editor"
import { EditorFrame, EditorTabLink } from "./editor-frame"
import { dockView } from "./runner-state"
```

In the `TerminalDock` comment, after its first line, add the paragraph:

```tsx
 * A profile with an editor adds an Editor tab: VS Code in node 1, in a frame made on first use and
 * then kept behind the terminals, so going back to it finds the open files as they were.
```

In the component, after `const sb = useSandboxState()`:

```tsx
  const ed = useEditor()
  const view = dockView(sb)
  const editor = sb.sandbox.editor
  const showEditor = ed.shown && !!editor
```

`pick` and the "Run" listener each end with `editorStore.hide()` after `saveTab(n)`: picking a node, or running a command on one, goes back to the terminals.

Replace the tablist (`{nodes.length > 1 && (…)}`) with:

```tsx
        {nodes.length > 1 || editor ? (
          <div role="tablist" aria-label={editor ? "Terminal and editor" : "Nodes"} className="flex items-center gap-0.5 rounded-md bg-muted/60 p-0.5">
            {nodes.length > 1 ? (
              nodes.map((n) => (
                <button
                  key={n}
                  type="button"
                  role="tab"
                  aria-selected={!showEditor && n === node}
                  onClick={() => pick(n)}
                  className={cn(TAB_CLASS, "font-mono", !showEditor && n === node && TAB_ON)}
                >
                  node{n}
                </button>
              ))
            ) : (
              <button type="button" role="tab" aria-selected={!showEditor} onClick={() => pick(node)} className={cn(TAB_CLASS, !showEditor && TAB_ON)}>
                Terminal
              </button>
            )}
            {editor && (
              <button type="button" role="tab" aria-selected={showEditor} onClick={() => editorStore.show()} className={cn(TAB_CLASS, showEditor && TAB_ON)}>
                Editor
              </button>
            )}
          </div>
        ) : null}
```

Replace the "Clear the screen" action with:

```tsx
          {showEditor && editor ? (
            <EditorTabLink editor={editor} folder={ed.folder} />
          ) : (
            <IconAction label="Clear the screen" onClick={() => runner.clearBuffer(termId(node))}>
              <EraserIcon className="size-3.5" />
            </IconAction>
          )}
```

Replace the body's first two branches, from `{sb.ready ? (` through `<LogStream … />`, with:

```tsx
      {view === "work" ? (
        <div className="relative min-h-0 flex-1">
          <div className={cn("absolute inset-0", showEditor && "invisible")}>
            <Suspense fallback={<div className="h-full bg-card" />}>
              <Terminal key={node} term={termId(node)} />
            </Suspense>
          </div>
          {/* invisible, not unmounted, when a terminal shows: VS Code keeps its files and its language servers' state */}
          {editor && ed.opened && (
            <div className={cn("absolute inset-0", !showEditor && "invisible")}>
              <EditorFrame editor={editor} folder={ed.folder} />
            </div>
          )}
        </div>
      ) : view === "progress" ? (
        <LogStream message={failed ? sb.detail : sb.sandbox.message} failed={failed} />
```

The `guide` branch and the one-line fallback after it stay.

- [ ] **Step 8: The shell opens the dock for the editor, and the header gets its button**

`apps/web/src/app/shell.tsx`:
- Import `CodeXmlIcon` beside the panel icons; `openEditor` from `@/sandbox/editor`; `useRunner` beside `runner` from `@/sandbox/runner-client`; `sandboxReady` from `@/sandbox/runner-state`.
- In `useTerminalOpen`, the effect listens for both events:

```tsx
  // "Run" on a code block, and opening the editor, open the dock
  useEffect(() => {
    const on = () => {
      setPref(true)
      savePref(true)
    }
    window.addEventListener("switchyard:terminal", on)
    window.addEventListener("switchyard:editor", on)
    return () => {
      window.removeEventListener("switchyard:terminal", on)
      window.removeEventListener("switchyard:editor", on)
    }
  }, [])
```

- In `AppShell`, after `const sb = useSandboxStatus()`:

```tsx
  const editorReady = useRunner((s) => sandboxReady(s) && !!s.sandbox.editor)
```

- In the header, before the terminal's toggle:

```tsx
            {terminal && editorReady && (
              <Button variant="ghost" size="icon" onClick={() => openEditor()} aria-label="Open the editor">
                <CodeXmlIcon />
              </Button>
            )}
```

`apps/web/src/blocks/task.tsx` stays as it is: "Open in the editor" calls `openEditor(item.folder)`, which now shows the editor on that folder and opens the dock when it is closed.

- [ ] **Step 9: Run the web tests, then the gate**

Run: `bun run --cwd apps/web test`
Expected: PASS, every test.

Run: `zsh <scratch>/gate.sh <scratch>/gate-l6.log`
Expected: `gate exit: 0`.

- [ ] **Step 10: Commit**

Commit message: `web: VS Code comes back as the dock's Editor tab, in a frame on the token's address, with a new-tab link and a header button`

## Task 7: The first run, live

**Files:**
- Create: `apps/web/src/sandbox/setup.ts`, `apps/web/src/sandbox/setup-steps.tsx`, `apps/web/src/sandbox/setup-progress.tsx`
- Modify: `apps/web/src/sandbox/runner-state.ts` (`Pairing`, `pairingChange`), `apps/web/src/sandbox/requirement.ts` (`failureFor`)
- Modify: `apps/web/src/sandbox/runner-client.ts` (`startAgain`, the `storage` listener)
- Modify: `apps/web/src/sandbox/sandbox-status.tsx` (`RunnerCommand`, `PairForm`)
- Modify: `apps/web/src/sandbox/sandbox-gate.tsx` (`quiet`, optional `children`, `failureFor`, a profile mismatch)
- Modify: `apps/web/src/pages/sandbox.tsx` (rewritten)
- Modify: `apps/web/src/sandbox/terminal-dock.tsx`, `apps/web/src/blocks/checks.tsx`, `apps/web/src/app/shell.tsx`
- Test: `apps/web/src/sandbox/__tests__/setup.test.ts`, `apps/web/src/sandbox/__tests__/setup-steps.test.tsx`, `apps/web/src/sandbox/__tests__/runner-state.test.ts`, `apps/web/src/sandbox/__tests__/requirement.test.ts`

**Interfaces:**
- Consumes: `SetupStep` and `SandboxInfo.setup` (Task 4); `SandboxInfo.editor` (Task 3); `dockView`, `editorUrl`, `openEditor`, `editorStore`, `useEditor`, `EditorFrame`, `EditorTabLink` (Task 6); `clock` and `useNow` from `@/lib/time`; `Collapse` from `@/ui/collapse`; `setQuery` and `parse` from `@/app/router`.
- Produces:
  - `type StepState = SetupStep["state"]`; `interface SetupView { runner: StepState; pair: StepState; sandbox: StepState }`
  - `setupView(s: { status: RunnerState["status"]; sandbox: { phase: SandboxPhase } }): SetupView`
  - `stepTime(s: SetupStep, now: number): string | undefined`
  - `lessonSandboxHref(req: SandboxReq | null | undefined, back: string): string`; `sandboxReqFromQuery(q: URLSearchParams): SandboxReq | null`; `backHref(q: URLSearchParams): string | null`
  - `SetupItem({ n, state, title, summary, children })`, `SetupStages({ steps, now, className? })`, `SetupProgress()`
  - `type Pairing = { port: number; token: string }`; `pairingChange(mine: Pairing | null, theirs: Pairing | null): "pair" | "unpair" | null`
  - `failureFor(need: Need, error: string | null, message?: string): string | null`
  - `runner.startAgain(): Promise<SandboxInfo>`
  - `RunnerCommand()`, `PairForm()`
  - `SandboxPage({ query }: { query: URLSearchParams })`; `SandboxGate({ req, quiet = false, children? })`; `TerminalDock({ onClose?, className?, guide = true, req? })`

The sandbox page, by the runner's state, once this task is done:

| Runner | 1. Start the runner | 2. Pair this browser | 3. Start the sandbox |
|---|---|---|---|
| unpaired | open: the command | open: the code's field | waiting |
| connecting, offline (paired) | open: the command, and "nothing answers yet" | done, with "Forget the pairing" | waiting |
| denied | done | failed: the reason, the code's field | waiting |
| connected, sandbox stopped | done | done | open: "Starting the Rust sandbox…", or what starts one |
| connected, building or starting | done | done | open: the stages with their times, the log under them |
| connected, error | done | done | failed: the error and "Try again" above the stages and the log |
| connected, ready | the page leads with the machine instead, and stays on it through a reset, a recreate or a switch | | |

A saved pairing shows "Looking for the runner on 127.0.0.1:4839…" until the runner first answers, so a runner that is up never flashes the steps on the way to the machine.

- [ ] **Step 1: Write the failing tests**

Create `apps/web/src/sandbox/__tests__/setup.test.ts`:

```ts
import { describe, expect, it } from "bun:test"

import type { SandboxPhase } from "@switchyard/kit/protocol"
import type { RunnerState } from "../runner-client"
import { backHref, lessonSandboxHref, sandboxReqFromQuery, setupView, stepTime } from "../setup"

const at = (status: RunnerState["status"], phase: SandboxPhase = "stopped") => {
  const v = setupView({ status, sandbox: { phase } })
  return `${v.runner} ${v.pair} ${v.sandbox}`
}

describe("setupView", () => {
  it("opens the step the learner is on, for every state of the runner", () => {
    expect(at("unpaired")).toBe("active active waiting")
    expect(at("connecting")).toBe("active done waiting")
    expect(at("offline")).toBe("active done waiting")
    expect(at("denied")).toBe("done failed waiting")
    expect(at("connected")).toBe("done done active")
    for (const phase of ["building", "starting", "resetting"] as const) expect(at("connected", phase)).toBe("done done active")
    expect(at("connected", "ready")).toBe("done done done")
    expect(at("connected", "error")).toBe("done done failed")
  })
})

describe("stepTime", () => {
  const T0 = 1_700_000_000_000

  it("is a stage's time as m:ss, rounded up, and the time so far for the one under way", () => {
    expect(stepTime({ id: "pull", label: "", state: "done", startedAt: T0, endedAt: T0 + 60_500 }, T0 + 99_000)).toBe("1:01")
    expect(stepTime({ id: "build:rust", label: "", state: "active", startedAt: T0 }, T0 + 5_200)).toBe("0:06")
    expect(stepTime({ id: "node:1", label: "", state: "waiting" }, T0)).toBeUndefined()
  })
})

describe("the sandbox page from a lesson", () => {
  const LESSON = "#/learn/rust/getting-started/the-editor"
  const queryOf = (href: string) => new URLSearchParams(href.split("?")[1] ?? "")

  it("carries the lesson's sandbox there, and the way back", () => {
    const href = lessonSandboxHref({ profile: "rust", nodes: 1, memory: 3072 }, LESSON)
    expect(href.startsWith("#/sandbox?")).toBe(true)
    expect(sandboxReqFromQuery(queryOf(href))).toEqual({ profile: "rust", nodes: 1, memory: 3072 })
    expect(backHref(queryOf(href))).toBe(LESSON)
  })

  it("is the bare page outside a lesson's sandbox", () => {
    expect(lessonSandboxHref(undefined, LESSON)).toBe("#/sandbox")
    expect(lessonSandboxHref(null, LESSON)).toBe("#/sandbox")
  })

  it("never leads back anywhere but a lesson or an exam of the site", () => {
    const back = (b: string) => backHref(new URLSearchParams({ profile: "rust", back: b }))
    for (const bad of ["javascript:alert(1)", "https://example.com/#/learn/a/b/c", "//example.com", "#/learn/rust", "#/learn/rust/m/l?x=1", "#/sandbox"])
      expect(back(bad)).toBeNull()
    expect(back("#/learn/docker/compose/exam")).toBe("#/learn/docker/compose/exam")
    expect(queryOf(lessonSandboxHref({ profile: "rust", nodes: 1 }, "#/learn/rust")).has("back")).toBe(false)
  })

  it("takes no sandbox from a query that names it wrong", () => {
    const req = (o: Record<string, string>) => sandboxReqFromQuery(new URLSearchParams(o))
    expect(req({})).toBeNull()
    expect(req({ profile: "Rust" })).toBeNull()
    for (const nodes of ["0", "10", "1.5", "two", ""]) expect(req({ profile: "rust", nodes })).toBeNull()
    for (const memory of ["64", "70000", "2048.5", ""]) expect(req({ profile: "rust", memory })).toBeNull()
    expect(req({ profile: "rust" })).toEqual({ profile: "rust", nodes: 1 })
  })
})
```

Create `apps/web/src/sandbox/__tests__/setup-steps.test.tsx`:

```tsx
import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import type { SetupStep } from "@switchyard/kit/protocol"
import { SetupItem, SetupStages } from "../setup-steps"

describe("SetupItem", () => {
  it("folds a done step to its title and what it found", () => {
    const html = renderToStaticMarkup(
      <ol>
        <SetupItem n={1} state="done" title="Start the runner" summary="Runner 0.5.0 on 127.0.0.1:4839">
          <p>the command</p>
        </SetupItem>
      </ol>,
    )
    expect(html).toContain("Runner 0.5.0 on 127.0.0.1:4839")
    expect(html).toContain('Start the runner<span class="sr-only">, done</span>')
    expect(html).not.toContain("the command")
  })

  it("shows what a step asks for while it is the one to do, under its number", () => {
    const html = renderToStaticMarkup(
      <ol>
        <SetupItem n={2} state="active" title="Pair this browser" summary="This browser is paired with the runner.">
          <p>the form</p>
        </SetupItem>
      </ol>,
    )
    expect(html).toContain("<p>the form</p>")
    expect(html).toContain(">2</span>")
    expect(html).toContain('Pair this browser<span class="sr-only">, in progress</span>')
    expect(html).not.toContain("is paired")
  })

  it("keeps a failed step open, so what went wrong and the way out show", () => {
    const html = renderToStaticMarkup(
      <ol>
        <SetupItem n={2} state="failed" title="Pair this browser" summary="">
          <p>the reason</p>
        </SetupItem>
      </ol>,
    )
    expect(html).toContain("<p>the reason</p>")
    expect(html).toContain('Pair this browser<span class="sr-only">, failed</span>')
  })
})

describe("SetupStages", () => {
  const T0 = 1_700_000_000_000
  const steps: SetupStep[] = [
    { id: "pull", label: "Download ubuntu:26.04", state: "done", startedAt: T0, endedAt: T0 + 60_500 },
    { id: "build:linux", label: "Build the Linux image", state: "done", startedAt: T0 + 60_500, endedAt: T0 + 65_700 },
    { id: "build:rust", label: "Build the Rust image", state: "active", startedAt: T0 + 65_700 },
    { id: "node:1", label: "Start node 1", state: "waiting" },
  ]

  it("lists the stages in order, each with its time and its state in words", () => {
    const html = renderToStaticMarkup(<SetupStages steps={steps} now={T0 + 68_200} />)
    const at = (s: string) => html.indexOf(s)
    expect(at("Download ubuntu:26.04")).toBeLessThan(at("Build the Linux image"))
    expect(at("Build the Linux image")).toBeLessThan(at("Build the Rust image"))
    expect(at("Build the Rust image")).toBeLessThan(at("Start node 1"))
    // 60.5 s and 5.2 s, rounded up, and 2.5 s so far for the one under way
    for (const t of [">1:01<", ">0:06<", ">0:03<"]) expect(html).toContain(t)
    expect(html).toContain('Download ubuntu:26.04<span class="sr-only">, done</span>')
    expect(html).toContain('Build the Rust image<span class="sr-only">, in progress</span>')
    expect(html).toContain('Start node 1<span class="sr-only">, not started</span>')
  })

  it("names a failed stage as failed", () => {
    const failed: SetupStep = { id: "build:rust", label: "Build the Rust image", state: "failed", startedAt: T0, endedAt: T0 + 4_000 }
    const html = renderToStaticMarkup(<SetupStages steps={[failed]} now={T0 + 99_000} />)
    expect(html).toContain('Build the Rust image<span class="sr-only">, failed</span>')
    expect(html).toContain(">0:04<")
  })
})
```

In `apps/web/src/sandbox/__tests__/runner-state.test.ts`, import `pairingChange` beside `dockView`, `nodeReadyIn` and `sandboxReady`, and append:

```ts
describe("pairingChange", () => {
  const a = { port: 4839, token: "aaaa" }

  it("pairs this tab with what another tab saved, and forgets what another tab forgot", () => {
    expect(pairingChange(null, a)).toBe("pair")
    expect(pairingChange(a, { ...a, token: "bbbb" })).toBe("pair")
    expect(pairingChange(a, { ...a, port: 4840 })).toBe("pair")
    expect(pairingChange(a, { ...a })).toBeNull()
    expect(pairingChange(a, null)).toBe("unpair")
    expect(pairingChange(null, null)).toBeNull()
  })
})
```

In `apps/web/src/sandbox/__tests__/requirement.test.ts`, import `failureFor` beside `needFor`, and append:

```ts
it("names a failure until the sandbox fits, wherever it was started from", () => {
  expect(failureFor({ kind: "failed" }, null, "Preparing the Rust image failed (exit 1)")).toBe("Preparing the Rust image failed (exit 1)")
  expect(failureFor({ kind: "failed" }, null)).toBe("The sandbox could not start.")
  expect(failureFor({ kind: "start" }, "The sandbox did not answer in time.")).toBe("The sandbox did not answer in time.")
  expect(failureFor({ kind: "start" }, null)).toBeNull()
  // "Try again" in the dock or on the sandbox page started it, so a lesson's banner goes with it
  expect(failureFor({ kind: "ok" }, "The sandbox did not answer in time.")).toBeNull()
})
```

- [ ] **Step 2: Run them and see them fail**

Run: `bun run --cwd apps/web test`
Expected: FAIL. `../setup` and `../setup-steps` do not exist, and `pairingChange` and `failureFor` are not exported.

- [ ] **Step 3: The steps, pure**

Create `apps/web/src/sandbox/setup.ts`:

```ts
/**
 * The sandbox page's steps, pure: which step the learner is on, how long a start's stages take,
 * and the page's address from a lesson, which carries the lesson's sandbox and the way back.
 */
import type { SandboxPhase, SandboxReq, SetupStep } from "@switchyard/kit/protocol"

import { clock } from "@/lib/time"
import type { RunnerState } from "./runner-client"

export type StepState = SetupStep["state"]

/** the sandbox page's three steps: start the runner, pair this browser, start the sandbox */
export interface SetupView {
  runner: StepState
  pair: StepState
  sandbox: StepState
}

/**
 * Where the learner is in the three steps. Unpaired, the first two are both to do, since the
 * runner prints the code the second needs. Paired but not answered, the runner is what to start,
 * and it stays so while the page retries. A runner that refused the pairing was reached, so only
 * the pairing failed. Connected, the sandbox's own phase decides the last.
 */
export function setupView(s: { status: RunnerState["status"]; sandbox: { phase: SandboxPhase } }): SetupView {
  if (s.status === "unpaired") return { runner: "active", pair: "active", sandbox: "waiting" }
  if (s.status === "denied") return { runner: "done", pair: "failed", sandbox: "waiting" }
  if (s.status !== "connected") return { runner: "active", pair: "done", sandbox: "waiting" }
  const p = s.sandbox.phase
  return { runner: "done", pair: "done", sandbox: p === "ready" ? "done" : p === "error" ? "failed" : "active" }
}

/**
 * How long a stage took, or has taken so far, as m:ss; nothing for one not started. The runner
 * and the page share the machine, so the runner's clock and `now` agree.
 */
export function stepTime(s: SetupStep, now: number): string | undefined {
  return s.startedAt === undefined ? undefined : clock((s.endedAt ?? now) - s.startedAt)
}

/** a lesson or an exam, by its address in the site: the only place the sandbox page leads back to */
const BACK = /^#\/learn\/[\w-]+\/[\w-]+\/[\w-]+$/

/** the sandbox page, set up for a lesson's sandbox, with the way back to `back`, the lesson's address */
export function lessonSandboxHref(req: SandboxReq | null | undefined, back: string): string {
  if (!req) return "#/sandbox"
  const q = new URLSearchParams({ profile: req.profile, nodes: String(req.nodes) })
  if (req.memory) q.set("memory", String(req.memory))
  if (BACK.test(back)) q.set("back", back)
  return `#/sandbox?${q}`
}

/** the sandbox a lesson asked the page for, or null when the query names none or names it wrong: the runner's own limits */
export function sandboxReqFromQuery(q: URLSearchParams): SandboxReq | null {
  const profile = q.get("profile") ?? ""
  const nodes = Number(q.get("nodes") ?? "1")
  const memory = q.has("memory") ? Number(q.get("memory")) : undefined
  if (!/^[a-z][a-z0-9-]*$/.test(profile)) return null
  if (!Number.isInteger(nodes) || nodes < 1 || nodes > 9) return null
  if (memory !== undefined && (!Number.isInteger(memory) || memory < 128 || memory > 65_536)) return null
  return memory === undefined ? { profile, nodes } : { profile, nodes, memory }
}

/** the lesson the page was opened from: always an address inside the site, never a link elsewhere */
export function backHref(q: URLSearchParams): string | null {
  const b = q.get("back")
  return b && BACK.test(b) ? b : null
}
```

- [ ] **Step 4: The numbered steps and the stages**

Create `apps/web/src/sandbox/setup-steps.tsx`:

```tsx
import { CheckIcon, CircleCheckIcon, CircleDashedIcon, CircleXIcon, LoaderCircleIcon, XIcon } from "lucide-react"
import type { ReactNode } from "react"

import { cn } from "@/lib/utils"
import { Collapse } from "@/ui/collapse"
import type { SetupStep } from "@switchyard/kit/protocol"
import { type StepState, stepTime } from "./setup"

/** a step's state in words, for a screen reader: the icon and the colour say it to everyone else */
const SAY: Record<StepState, string> = { waiting: "not started", active: "in progress", done: "done", failed: "failed" }

/**
 * One numbered step of the sandbox page, in the style of duck-ui's docs steps: a number on a line
 * down the side, the list being `<ol className="ms-4 border-s">`. What the step asks for shows
 * while it is the one to do, or has failed; a done step folds to its title and a line saying what
 * it found. Both slide, so nothing under them jumps.
 */
export function SetupItem({ n, state, title, summary, children }: { n: number; state: StepState; title: string; summary: ReactNode; children: ReactNode }) {
  return (
    <li className="relative ps-8 pb-8 last:pb-0">
      <span
        aria-hidden
        className={cn(
          "absolute -start-[18px] -top-1 flex size-9 items-center justify-center rounded-full border-4 border-background font-mono text-sm font-medium transition-colors",
          state === "waiting" && "bg-muted text-muted-foreground",
          state === "active" && "bg-foreground text-background",
          state === "done" && "bg-success text-background",
          state === "failed" && "bg-destructive text-background",
        )}
      >
        {state === "done" ? <CheckIcon className="size-4" /> : state === "failed" ? <XIcon className="size-4" /> : n}
      </span>
      <h3 className={cn("flex min-h-7 items-center text-base font-semibold", state === "waiting" && "text-muted-foreground")}>
        {title}
        <span className="sr-only">{`, ${SAY[state]}`}</span>
      </h3>
      <Collapse open={state === "done"}>
        <p className="text-sm text-muted-foreground">{summary}</p>
      </Collapse>
      <Collapse open={state === "active" || state === "failed"}>
        <div className="flex flex-col gap-3 pt-3">{children}</div>
      </Collapse>
    </li>
  )
}

/** a start's stages in order, each with how long it took or has taken so far */
export function SetupStages({ steps, now, className }: { steps: SetupStep[]; now: number; className?: string }) {
  return (
    <ol className={cn("flex flex-col gap-1.5 text-sm", className)}>
      {steps.map((s) => (
        <li key={s.id} className="flex items-center gap-2.5">
          {s.state === "active" ? (
            <LoaderCircleIcon className="size-4 shrink-0 animate-spin text-muted-foreground" />
          ) : s.state === "done" ? (
            <CircleCheckIcon className="size-4 shrink-0 text-success" />
          ) : s.state === "failed" ? (
            <CircleXIcon className="size-4 shrink-0 text-destructive" />
          ) : (
            <CircleDashedIcon className="size-4 shrink-0 text-muted-foreground/50" />
          )}
          <span className={cn("min-w-0 flex-1 truncate", s.state === "waiting" && "text-muted-foreground")}>
            {s.label}
            <span className="sr-only">{`, ${SAY[s.state]}`}</span>
          </span>
          <span className="font-mono text-xs tabular-nums text-muted-foreground">{stepTime(s, now)}</span>
        </li>
      ))}
    </ol>
  )
}
```

- [ ] **Step 5: Pairing across tabs, and a failure that goes once the sandbox fits**

Append to `apps/web/src/sandbox/runner-state.ts`:

```ts
/** a pairing as the page saves it */
export type Pairing = { port: number; token: string }

/**
 * What another tab's change to the saved pairing means for this one: pair with what it saved, as
 * when the learner opened the runner's pair link in a new tab; forget the runner, as when they told
 * that tab to; or nothing, when this tab has it already.
 */
export function pairingChange(mine: Pairing | null, theirs: Pairing | null): "pair" | "unpair" | null {
  if (!theirs) return mine ? "unpair" : null
  return mine?.token === theirs.token && mine.port === theirs.port ? null : "pair"
}
```

Append to `apps/web/src/sandbox/requirement.ts`:

```ts
/**
 * The failure a lesson's banner names: the gate's own request's error, or the runner's failed
 * start. Nothing once the sandbox fits the lesson, wherever it was started again from.
 */
export function failureFor(need: Need, error: string | null, message?: string): string | null {
  if (need.kind === "ok") return null
  return error ?? (need.kind === "failed" ? (message ?? "The sandbox could not start.") : null)
}
```

- [ ] **Step 6: Run the web tests**

Run: `bun run --cwd apps/web test`
Expected: PASS, every test.

- [ ] **Step 7: The runner client starts again, and pairs from another tab**

`apps/web/src/sandbox/runner-client.ts`: import `pairingChange` beside `nodeReadyIn` and `sandboxReady`. In the constructor, after the `visibilitychange` listener:

```ts
    // The runner's pair link opens in a tab of its own. Pairing there pairs this tab too, so a
    // learner who came from a lesson watches their sandbox start where they were. A null key is
    // the whole storage cleared.
    window.addEventListener("storage", (e) => {
      if (e.key !== STORE && e.key !== null) return
      const theirs = readSaved()
      const change = pairingChange(this.saved, theirs)
      if (change === "pair" && theirs) this.pair(theirs.token, theirs.port)
      if (change === "unpair") this.unpair()
    })
```

After `ensure`:

```ts
  /** start the last sandbox asked for again: "Try again" after a start failed */
  startAgain() {
    const req = readJson<SandboxReq>(REQ_STORE)
    return req ? this.ensure(req) : Promise.reject(new RunnerError("No sandbox has been asked for yet."))
  }
```

`pair` saves the same string the other tab saved, and a `storage` event fires only for a change, so two tabs never answer each other back and forth.

- [ ] **Step 8: The progress view, shared by the page and the dock**

Create `apps/web/src/sandbox/setup-progress.tsx`. `LogStream` moves here from `terminal-dock.tsx` unchanged but for its first prop: `message?: string` becomes `label: string`, shown as it is.

```tsx
import { RotateCcwIcon } from "lucide-react"
import { useEffect, useRef, useState } from "react"

import { useNow } from "@/lib/time"
import { Button } from "@/ui/button"
import { runner, useRunner } from "./runner-client"
import { CopyButton, StatusDot, useRunnerLogs } from "./sandbox-status"
import { SetupStages } from "./setup-steps"

/**
 * The runner's log while a sandbox is being prepared, or after it failed to be.
 *
 * There is no terminal to show yet, and pulling the base image and building the nodes is the
 * slowest thing the runner does, so the output is the only thing that says what is taking the
 * time. It follows the tail unless the reader has scrolled up to look at something. On a failure
 * it stays, because that is when the output matters most and is worth sending to someone.
 */
function LogStream({ label, failed = false }: { label: string; failed?: boolean }) {
  const lines = useRunnerLogs()
  const box = useRef<HTMLDivElement>(null)
  const stick = useRef(true)
  useEffect(() => {
    const el = box.current
    if (el && stick.current && lines.length) el.scrollTop = el.scrollHeight
  }, [lines])
  return (
    <div className="flex min-h-0 flex-1 flex-col">
      <div className="flex shrink-0 items-center gap-2 border-b ps-3 pe-1.5 py-1 text-xs text-muted-foreground">
        <StatusDot tone={failed ? "bad" : "busy"} />
        <span className="truncate">{label}</span>
        {lines.length > 0 && <CopyButton text={lines.join("\n")} label="Copy the log" className="ms-auto" />}
      </div>
      {/*
       * role="log" is the one made for this: it carries aria-live="polite" implicitly, so arriving
       * lines are announced without interrupting, and it marks the region as a running record
       * rather than a block of text. tabIndex makes it scrollable from the keyboard, which a
       * scrolling box holding no focusable element otherwise is not.
       */}
      <div
        ref={box}
        role="log"
        // biome-ignore lint/a11y/noNoninteractiveTabindex: a box that scrolls and holds nothing focusable is unreachable by keyboard without it
        tabIndex={0}
        aria-label="The runner's output"
        onScroll={() => {
          const el = box.current
          if (el) stick.current = el.scrollHeight - el.scrollTop - el.clientHeight < 24
        }}
        className="min-h-0 flex-1 overflow-auto p-3 outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset"
      >
        <pre className="font-mono text-xs leading-relaxed whitespace-pre-wrap break-all text-muted-foreground">
          {lines.length ? lines.join("\n") : "Waiting for the runner's first line…"}
        </pre>
      </div>
    </div>
  )
}

/**
 * A start under way, or the last one if it failed: its stages with their times, then the runner's
 * log under them as the build prints it. A failure leads with its error and "Try again". A reset
 * has no stages of its own, so the log's header says what it does.
 */
export function SetupProgress() {
  const s = useRunner((x) => ({ phase: x.sandbox.phase, message: x.sandbox.message, setup: x.sandbox.setup }))
  const failed = s.phase === "error"
  // a soft reset keeps the last start's stages, all done, and they are not what happens now
  const stages = s.phase === "resetting" ? undefined : s.setup
  const now = useNow(!!stages?.some((x) => x.state === "active"))
  const [error, setError] = useState<string | null>(null)
  const again = () => {
    setError(null)
    runner.startAgain().catch((e: Error) => setError(e.message))
  }
  return (
    <div className="flex min-h-0 flex-1 flex-col">
      {failed && (
        <div role="alert" className="flex shrink-0 flex-wrap items-center gap-x-3 gap-y-2 border-b px-3 py-2.5 text-sm">
          <span className="min-w-0 flex-1 text-destructive">{error ?? s.message ?? "The sandbox could not start."}</span>
          <Button variant="outline" size="sm" onClick={again}>
            <RotateCcwIcon />
            Try again
          </Button>
        </div>
      )}
      {stages && <SetupStages steps={stages} now={now} className="shrink-0 border-b px-3 py-2.5" />}
      <LogStream label={stages || failed ? "Runner output" : (s.message ?? "Preparing the sandbox")} failed={failed} />
    </div>
  )
}
```

- [ ] **Step 9: The command and the code's field, each on its own**

`apps/web/src/sandbox/sandbox-status.tsx`: replace `ConnectSteps` with the two pieces it is made of, exported, and `ConnectSteps` composing them. `Step` and `CommandLine` stay.

```tsx
/** the one-line command that starts the runner, with its copy button */
export function RunnerCommand() {
  const origin = typeof window !== "undefined" ? window.location.origin : ""
  const local = /^https?:\/\/(localhost|127\.0\.0\.1)/.test(origin)
  return <CommandLine text={local ? "bunx switchyard-runner" : `bunx switchyard-runner --origin ${origin}`} />
}

/** the pairing code's field */
export function PairForm() {
  const port = useRunner((x) => x.port)
  const [code, setCode] = useState("")
  return (
    <form
      className="flex gap-2"
      onSubmit={(e) => {
        e.preventDefault()
        if (code.trim()) runner.pair(code.trim(), port || DEFAULT_RUNNER_PORT)
        setCode("")
      }}
    >
      <Input value={code} onChange={(e) => setCode(e.currentTarget.value)} placeholder="Pairing code" className="h-9 font-mono" aria-label="Pairing code" />
      <Button type="submit" disabled={!code.trim()}>
        <PlugZapIcon />
        Pair
      </Button>
    </form>
  )
}

/** the one-line runner command and the pairing code field */
export function ConnectSteps({ compact = false }: { compact?: boolean }) {
  return (
    <ol className={cn("flex flex-col gap-4 text-sm", compact && "gap-3")}>
      <li className="flex gap-3">
        <Step n={1} />
        <div className="flex min-w-0 flex-1 flex-col gap-2">
          <p className="leading-6">Have Docker running on your machine, then start the runner. It downloads on first use and needs Bun 1.3 or newer.</p>
          <RunnerCommand />
        </div>
      </li>
      <li className="flex gap-3">
        <Step n={2} />
        <div className="flex min-w-0 flex-1 flex-col gap-2">
          <p className="leading-6">Open the pair link it prints, or paste the pairing code here.</p>
          <PairForm />
        </div>
      </li>
    </ol>
  )
}
```

- [ ] **Step 10: The gate leaves a failed start to the page, and waits out a mismatch**

`apps/web/src/sandbox/sandbox-gate.tsx`: import `failureFor` beside `needFor`. The doc comment and the signature:

```tsx
/**
 * Brings the sandbox in line with what a lesson or exam needs: starts it when nothing
 * runs, and asks before anything that removes the learner's work (another profile, more
 * memory) or adds nodes.
 *
 * `quiet` leaves a failed start to the page around the gate, which shows it with its stages and
 * log: the sandbox page. The banner then says only what nothing else there does, the gate's own
 * request failing and a question the learner put off.
 */
export function SandboxGate({ req, quiet = false, children }: { req: SandboxReq | null; quiet?: boolean; children?: ReactNode }) {
```

In `ensure`, a profile mismatch is no error: the client's own start of the last sandbox, on a runner that restarted, or another tab got there first, and the gate asks to switch once that sandbox reports its profile.

```tsx
      .catch((e: RunnerError) => {
        if (e.code === "needs-recreate") setAsk(recreate(req.memory ?? 0))
        // another start got there first; the switch is asked for once it reports its profile
        else if (e.code !== "profile-mismatch") setError(e.message)
      })
```

After the effect that clears on a new requirement:

```tsx
  // a start from elsewhere, such as "Try again" in the dock or on the sandbox page, answers this
  // gate's error too: once the sandbox fits, the error is an old one, and it would stop the next start
  useEffect(() => {
    if (need.kind === "ok") setError(null)
  }, [need.kind])
```

Replace `const failed = …` and the banner's condition:

```tsx
  const failed = failureFor(need, error, s.sandbox.message)
  const pending = declined && need.kind !== "ok" && need.kind !== "failed"
  const banner = (failed && !(quiet && need.kind === "failed")) || pending
```

```tsx
      {banner && req && (
```

- [ ] **Step 11: The sandbox page**

Replace `apps/web/src/pages/sandbox.tsx` with:

```tsx
import { ArrowLeftIcon, LaptopIcon, LayersIcon, LockKeyholeIcon, PlayIcon, RepeatIcon, RotateCcwIcon, ShieldCheckIcon, Trash2Icon, UnplugIcon } from "lucide-react"
import { useState } from "react"
import { profiles as described } from "virtual:courses"

import { parse } from "@/app/router"
import { getCourse } from "@/content"
import { cn } from "@/lib/utils"
import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/ui/table"
import type { ProfileInfo, SandboxReq } from "@switchyard/kit/protocol"
import { type RunnerError, runner } from "@/sandbox/runner-client"
import { Confirm } from "@/blocks/confirm"
import { editorUrl, openEditor } from "@/sandbox/editor"
import { SandboxGate } from "@/sandbox/sandbox-gate"
import { PairForm, RunnerCommand, StatusDot, useRunnerLogs, useSandboxState } from "@/sandbox/sandbox-status"
import { backHref, sandboxReqFromQuery, setupView } from "@/sandbox/setup"
import { SetupProgress } from "@/sandbox/setup-progress"
import { SetupItem } from "@/sandbox/setup-steps"
import { TerminalDock } from "@/sandbox/terminal-dock"

/** 8080,8081,…,8089,9090 → "8080-8089, 9090" */
function portRanges(ports: number[]) {
  const sorted = [...ports].sort((a, b) => a - b)
  const out: string[] = []
  for (let i = 0; i < sorted.length; i++) {
    let j = i
    while (j + 1 < sorted.length && sorted[j + 1] === sorted[j] + 1) j++
    out.push(j > i ? `${sorted[i]}-${sorted[j]}` : String(sorted[i]))
    i = j
  }
  return out.join(", ")
}

const FACTS = [
  {
    icon: LaptopIcon,
    title: "Runs on your machine",
    text: "The runner is a small Bun program. It starts sandboxes with your Docker and talks to this page, nothing else.",
  },
  {
    icon: LayersIcon,
    title: "Apart from your own work",
    text: "Every node is a container with its own filesystem and network. Nothing you do there touches your files or your containers.",
  },
  { icon: RotateCcwIcon, title: "Clean after every session", text: "Reset empties the sandbox. Stopping the runner removes it entirely." },
  { icon: LockKeyholeIcon, title: "Local and paired", text: "It listens on 127.0.0.1 only and answers pages that know the pairing code it prints." },
]

/** the runner's whole log, folded away: it reads the log itself, so a line of it renders only this */
function RunnerLog() {
  const lines = useRunnerLogs()
  if (!lines.length) return null
  return (
    <details className="text-sm">
      <summary className="cursor-pointer text-muted-foreground">Runner log</summary>
      {/* the scroll lives on the section, not the pre: without something focusable there
          is no way to read past the visible 48 lines with a keyboard */}
      <section
        // biome-ignore lint/a11y/noNoninteractiveTabindex: see above — this is the scroll container
        tabIndex={0}
        aria-label="The runner's log"
        className="mt-2 max-h-48 overflow-auto rounded-md bg-muted/60 outline-none focus-visible:ring-2 focus-visible:ring-ring"
      >
        <pre className="p-2 font-mono text-xs leading-relaxed text-muted-foreground">{lines.join("\n")}</pre>
      </section>
    </details>
  )
}

/** the way back to the lesson or the exam the learner came from, by its title */
function BackLink({ href }: { href: string }) {
  const { route } = parse(href, "")
  const module = route.page === "lesson" || route.page === "exam" ? getCourse(route.course)?.modules.find((m) => m.id === route.module) : undefined
  const title =
    route.page === "lesson" ? module?.lessons.find((l) => l.id === route.lesson)?.title : route.page === "exam" && module ? `${module.title} exam` : undefined
  return (
    <a
      href={href}
      aria-label={`Back to ${title ?? "the lesson"}`}
      className="inline-flex w-fit items-center gap-1.5 text-sm text-muted-foreground transition-colors hover:text-foreground"
    >
      <ArrowLeftIcon className="size-4" />
      {title ?? "Back to the lesson"}
    </a>
  )
}

/** the three steps to a running sandbox: each folds to a line once it is done */
function Steps({ req }: { req: SandboxReq | null }) {
  const sb = useSandboxState()
  const v = setupView(sb)
  // a profile this runner does not have never starts, and the gate's banner says why
  const wanted = req ? sb.profiles.find((p) => p.name === req.profile)?.title : undefined
  return (
    <ol className="ms-4 border-s">
      <SetupItem
        n={1}
        state={v.runner}
        title="Start the runner"
        summary={sb.version ? `Runner ${sb.version} on 127.0.0.1:${sb.port}` : `The runner answers on 127.0.0.1:${sb.port}`}
      >
        <p className="text-sm leading-6 text-muted-foreground">
          Have Docker running on your machine, then start the runner. It downloads on first use and needs Bun 1.3 or newer.
        </p>
        <RunnerCommand />
        {/* paired already, so the runner is what is missing; it says so through every retry, connecting or offline */}
        {sb.paired && (
          <p className="text-sm leading-6 text-muted-foreground">Nothing answers on 127.0.0.1:{sb.port} yet. This page connects by itself once the runner is up.</p>
        )}
      </SetupItem>
      <SetupItem
        n={2}
        state={v.pair}
        title="Pair this browser"
        summary={
          <>
            This browser is paired with the runner.{" "}
            <button type="button" onClick={() => runner.unpair()} className="font-medium underline underline-offset-4 hover:text-foreground">
              Forget the pairing
            </button>
          </>
        }
      >
        <p className="text-sm leading-6 text-muted-foreground">Open the pair link the runner prints, in this tab or a new one, or paste its pairing code here.</p>
        {sb.status === "denied" && <p className="text-sm text-destructive">{sb.detail}</p>}
        <PairForm />
      </SetupItem>
      <SetupItem n={3} state={v.sandbox} title="Start the sandbox" summary={sb.detail}>
        {sb.sandbox.phase === "stopped" ? (
          <p className="text-sm leading-6 text-muted-foreground">
            {wanted ? `Starting the ${wanted} sandbox…` : "No sandbox runs yet. A lesson starts the one it needs, or start one of the profiles below."}
          </p>
        ) : (
          <div className="flex h-[420px] flex-col overflow-hidden rounded-xl border bg-card">
            <SetupProgress />
          </div>
        )}
      </SetupItem>
    </ol>
  )
}

/** the running sandbox: what it is, its nodes, ports and editor, what can be done to it, and its terminal */
function Machine() {
  const sb = useSandboxState()
  // a reset that fails is otherwise silent: the sandbox is not reset and the button looks like it
  // worked, so the message goes next to the button that was pressed
  const [resetError, setResetError] = useState<string | null>(null)
  const doReset = (mode: "soft" | "hard") =>
    runner.reset(mode).then(
      () => setResetError(null),
      (e: Error) => setResetError(e.message),
    )
  const { nodes, editor } = sb.sandbox
  const busy = sb.sandbox.phase === "resetting" || sb.sandbox.phase === "starting" || sb.sandbox.phase === "building"
  // while the terminal's place shows the progress and its log, the card's copy of the log is the same lines twice
  const streaming = busy || sb.sandbox.phase === "error"
  return (
    <section className="grid gap-4 lg:grid-cols-[1fr_1.1fr]">
      <div className="flex min-w-0 flex-col gap-4 self-start rounded-xl border bg-card p-5">
        <div className="flex items-center gap-2">
          <StatusDot tone={sb.tone} />
          <h2 className="font-semibold">{sb.label}</h2>
        </div>
        <p className="text-sm text-muted-foreground">{sb.detail}</p>
        <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-sm">
          <dt className="text-muted-foreground">Runner</dt>
          <dd>
            {sb.version} on 127.0.0.1:{sb.port}
          </dd>
          {sb.profile && (
            <>
              <dt className="text-muted-foreground">Profile</dt>
              <dd>{sb.profile.title}</dd>
            </>
          )}
          {sb.sandbox.memory && (
            <>
              <dt className="text-muted-foreground">Memory</dt>
              <dd>{sb.sandbox.memory} MiB per node</dd>
            </>
          )}
          <dt className="text-muted-foreground">Ports on localhost</dt>
          <dd>{sb.sandbox.ports.length ? <span className="font-mono text-[13px]">{portRanges(sb.sandbox.ports)}</span> : "none published"}</dd>
          {editor && (
            <>
              <dt className="text-muted-foreground">Editor</dt>
              <dd className="flex flex-wrap items-center gap-x-3 gap-y-1">
                VS Code in node 1
                <button
                  type="button"
                  onClick={() => openEditor()}
                  disabled={!sb.ready}
                  className="font-medium underline underline-offset-4 disabled:no-underline disabled:opacity-50"
                >
                  Open
                </button>
                <a href={editorUrl(editor)} target="_blank" rel="noreferrer" className="font-medium underline underline-offset-4">
                  Open in a new tab
                </a>
              </dd>
            </>
          )}
        </dl>
        {nodes.length > 0 && (
          <Table className="text-sm">
            <TableHeader>
              <TableRow>
                <TableHead>Node</TableHead>
                <TableHead>Container</TableHead>
                <TableHead>State</TableHead>
                <TableHead>Engine</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {nodes.map((n) => (
                <TableRow key={n.n}>
                  <TableCell className="font-mono text-[13px]">node{n.n}</TableCell>
                  <TableCell className="max-w-40 truncate font-mono text-[13px]">{n.container}</TableCell>
                  <TableCell>{n.phase}</TableCell>
                  <TableCell className="text-muted-foreground">{n.engine ?? "starting"}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
        <div className="flex flex-wrap gap-2">
          <Confirm
            title="Reset the sandbox?"
            description="Empties the sandbox and /root/lab on every node. What the profile keeps between resets, like pulled images, stays."
            action="Reset"
            onConfirm={() => doReset("soft")}
          >
            <Button variant="outline" disabled={!sb.ready}>
              <RotateCcwIcon />
              Reset
            </Button>
          </Confirm>
          <Confirm
            title="Recreate the sandbox?"
            description="Deletes every node with everything in it and starts fresh ones."
            action="Recreate"
            destructive
            onConfirm={() => doReset("hard")}
          >
            <Button variant="outline" disabled={busy}>
              <Trash2Icon />
              Recreate
            </Button>
          </Confirm>
          <Button variant="ghost" className="text-muted-foreground" onClick={() => runner.unpair()}>
            <UnplugIcon />
            Forget this runner
          </Button>
        </div>
        {resetError && <p className="text-sm text-destructive">{resetError} The sandbox is as it was, and the runner log below has what it printed.</p>}
        {!streaming && <RunnerLog />}
      </div>
      <div className="h-[460px] overflow-hidden rounded-xl border">
        <TerminalDock guide={false} />
      </div>
    </section>
  )
}

export function SandboxPage({ query }: { query: URLSearchParams }) {
  const sb = useSandboxState()
  const req = sandboxReqFromQuery(query)
  const back = req ? backHref(query) : null
  // Until the runner first answers, a saved pairing shows one line rather than the steps: a runner
  // that is up answers within a moment, and the steps would flash by on the way to the machine.
  const [answered, setAnswered] = useState(sb.status !== "connecting")
  if (sb.status !== "connecting" && !answered) setAnswered(true)
  // Once the sandbox has been ready here the page stays on the machine: a reset, a recreate or a
  // switch shows its progress in the terminal's place instead of sending the page back to the steps.
  const [seen, setSeen] = useState(sb.ready)
  if (sb.ready && !seen) setSeen(true)
  const machine = sb.status === "connected" && seen && sb.sandbox.phase !== "stopped"
  return (
    <div className="mx-auto flex w-full max-w-5xl flex-col gap-8 px-5 py-10 md:px-8">
      <header className="flex flex-col gap-3">
        {back && <BackLink href={back} />}
        <h1 className="text-3xl font-semibold tracking-tight">Sandbox</h1>
        <p className="max-w-2xl text-base leading-7 text-muted-foreground">
          Tasks and exams run against real systems in a sandbox on your machine. Lessons ask for the kind of sandbox they need, and everything you create in it
          stays inside and disappears when you reset.
        </p>
      </header>

      <div>
        {/* a lesson's sandbox starts once the runner answers, and the page asks before it replaces another */}
        <SandboxGate req={req} quiet>
          {!answered ? (
            <p className="text-sm text-muted-foreground">Looking for the runner on 127.0.0.1:{sb.port}…</p>
          ) : machine ? (
            <Machine />
          ) : (
            <Steps req={req} />
          )}
        </SandboxGate>
      </div>

      {sb.status === "connected" && sb.profiles.length > 0 && (
        <section className="flex flex-col gap-3">
          <h2 className="text-lg font-semibold">Profiles</h2>
          <div className="grid gap-4 md:grid-cols-2">
            {sb.profiles.map((p) => (
              <ProfileCard
                key={p.name}
                profile={p}
                running={sb.sandbox.profile}
                busy={sb.sandbox.phase === "starting" || sb.sandbox.phase === "building" || sb.sandbox.phase === "resetting"}
              />
            ))}
          </div>
        </section>
      )}

      <section className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {FACTS.map((f) => (
          <div key={f.title} className="flex flex-col gap-2 rounded-xl border p-4">
            <f.icon className="size-4 text-muted-foreground" />
            <h3 className="text-sm font-semibold">{f.title}</h3>
            <p className="text-sm leading-6 text-muted-foreground">{f.text}</p>
          </div>
        ))}
      </section>

      <section className="flex items-start gap-3 rounded-xl border border-dashed p-4 text-sm">
        <ShieldCheckIcon className="mt-0.5 size-4 shrink-0 text-muted-foreground" />
        <p className="leading-6 text-muted-foreground">
          Each profile says what its sandbox can do on your machine, and nodes are capped at the profile's CPUs and memory (change with{" "}
          <code className="font-mono">--cpus</code> and <code className="font-mono">--memory</code>). The runner is the{" "}
          <code className="font-mono">switchyard-runner</code> package on npm and works through your own Docker, so only run a copy you trust.
        </p>
      </section>
    </div>
  )
}

/** one sandbox profile the runner offers, with a button to start it or switch to it */
function ProfileCard({ profile, running, busy }: { profile: ProfileInfo; running: string | null; busy: boolean }) {
  const [error, setError] = useState<string | null>(null)
  const active = running === profile.name
  const description = described.find((d) => d.name === profile.name)?.description
  const start = (replace: boolean) => {
    setError(null)
    runner.ensure({ profile: profile.name, nodes: 1 }, replace).catch((e: RunnerError) => setError(e.message))
  }
  return (
    <div className={cn("flex flex-col gap-3 rounded-xl border p-4", active && "border-success/30")}>
      <div className="flex items-center gap-2">
        <h3 className="font-semibold">{profile.title}</h3>
        <span className="font-mono text-xs text-muted-foreground">{profile.name}</span>
        {active && (
          <Badge variant="outline" className="ms-auto border-success/30 bg-success/10 text-success">
            Running
          </Badge>
        )}
      </div>
      {description && <p className="text-sm leading-6 text-muted-foreground">{description}</p>}
      <p className="text-xs text-muted-foreground">
        Up to {profile.maxNodes} node{profile.maxNodes === 1 ? "" : "s"}
      </p>
      {!active &&
        (running ? (
          <Confirm
            title={`Switch the sandbox to ${profile.title}?`}
            description="Switching removes the running sandbox and everything in it."
            action="Switch"
            destructive
            onConfirm={() => start(true)}
          >
            <Button variant="outline" size="sm" className="w-fit" disabled={busy}>
              <RepeatIcon />
              Switch to this profile
            </Button>
          </Confirm>
        ) : (
          <Button variant="outline" size="sm" className="w-fit" disabled={busy} onClick={() => start(false)}>
            <PlayIcon />
            Start
          </Button>
        ))}
      {error && <p className="text-sm text-destructive">{error}</p>}
    </div>
  )
}
```

`portRanges`, `FACTS`, `RunnerLog`, `ProfileCard`, the FACTS grid and the security note are the old page's, word for word.

- [ ] **Step 12: The dock, a lesson's links and the shell**

`apps/web/src/sandbox/terminal-dock.tsx`:
- `LogStream` and its comment are gone from here (Step 8 moved them). React's import drops `useRef`; the `./sandbox-status` import drops `CopyButton`. Import `type SandboxReq` beside `type ProfileInfo` from the protocol, `{ SetupProgress } from "./setup-progress"` and `{ lessonSandboxHref } from "./setup"`. Delete `const failed`.
- At the end of the `TerminalDock` comment:

```tsx
 *
 * `req` is the sandbox of the lesson around the dock: "Open the sandbox page" carries it there, so
 * the page starts that sandbox and leads back to the lesson.
```

- The signature: `export function TerminalDock({ onClose, className, guide = true, req }: { onClose?: () => void; className?: string; guide?: boolean; req?: SandboxReq | null })`.
- The progress branch shows the stages and the log: `) : view === "progress" ? (` is followed by `<SetupProgress />` in place of `<LogStream … />`.
- "Open the sandbox page":

```tsx
          <IconAction label="Open the sandbox page" onClick={() => (window.location.hash = lessonSandboxHref(req, window.location.hash.split("?")[0]))}>
            <ExternalLinkIcon className="size-3.5" />
          </IconAction>
```

`apps/web/src/blocks/checks.tsx`: `SandboxNotice` reads the lesson's sandbox from the gate around it, before its early return, and links with it. Import `useContext` beside `useState`, `SandboxReqContext` from `@/sandbox/sandbox-gate` and `lessonSandboxHref` from `@/sandbox/setup`.

```tsx
export function SandboxNotice({ node = 1 }: { node?: number }) {
  const sb = useSandboxStatus()
  const up = useSandboxReady(node)
  const req = useContext(SandboxReqContext)
  if (up) return null
```

```tsx
      <a href={lessonSandboxHref(req, window.location.hash.split("?")[0])} className="font-medium underline underline-offset-4">
```

`apps/web/src/app/shell.tsx`:
- Import `setQuery` in place of `clearQuery` from `@/app/router`, and `lessonSandboxHref` from `@/sandbox/setup`.
- `case "sandbox": return <SandboxPage query={query} />`
- The pairing effect keeps the rest of the address:

```tsx
  // #/sandbox?pair=TOKEN pairs this browser with the runner
  useEffect(() => {
    const pair = query.get("pair")
    if (pair) {
      runner.pair(pair, Number(query.get("port")) || DEFAULT_RUNNER_PORT)
      // the code leaves the address; a lesson's sandbox and the way back stay
      setQuery({ pair: null, port: null })
    }
  }, [query])
```

- The header's sandbox status button carries the lesson too: `onClick={() => (window.location.hash = lessonSandboxHref(req, window.location.hash.split("?")[0]))}`.
- Both docks get the page's sandbox: `<TerminalDock onClose={() => setOpen(false)} req={req} />`.

- [ ] **Step 13: Run the web tests, then the gate**

Run: `bun run --cwd apps/web test`
Expected: PASS, every test.

Run: `zsh <scratch>/gate.sh <scratch>/gate-l7.log`
Expected: `gate exit: 0`.

- [ ] **Step 14: Watch the flow in a browser**

The runner on :4839 runs Task 4's code, and the user's dev server serves this tree on :5173. The runner is shared with the user's own browser, so the check never confirms a switch: when the runner already runs another profile's sandbox, the page asks, and the question is left unanswered when the browser closes.

Create `<scratch>/pw/setup-flow.ts`:

```ts
// The sandbox page from a lesson: unpaired, then paired from the runner's link in a second tab,
// then whatever the runner's sandbox does next, dark and light. It never confirms a switch.
//   bun <scratch>/pw/setup-flow.ts <out dir>
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { chromium } from "playwright"

const out = process.argv[2]
fs.mkdirSync(out, { recursive: true })
// read, never printed
const code = (JSON.parse(fs.readFileSync(path.join(os.homedir(), ".config/switchyard/runner.json"), "utf8")) as { token: string }).token
const LESSON = "#/learn/rust/getting-started/the-editor"
const from = `http://localhost:5173/#/sandbox?${new URLSearchParams({ profile: "rust", nodes: "1", back: LESSON })}`
const browser = await chromium.launch()
for (const scheme of ["dark", "light"] as const) {
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 1000 }, colorScheme: scheme, deviceScaleFactor: 2 })
  const a = await ctx.newPage()
  await a.goto(from)
  await a.getByRole("heading", { name: "Start the runner, in progress" }).waitFor()
  console.log(scheme, "back link:", await a.getByRole("link", { name: /^Back to / }).textContent())
  await a.screenshot({ path: `${out}/${scheme}-1-unpaired.png`, fullPage: true })
  // the runner's pair link, opened in a tab of its own as a terminal opens it
  const b = await ctx.newPage()
  await b.goto(`http://localhost:5173/#/sandbox?pair=${code}`)
  await a.getByRole("heading", { name: "Pair this browser, done" }).waitFor({ timeout: 15_000 })
  console.log(scheme, "paired from the other tab")
  const asked = a.getByRole("alertdialog")
  await asked.or(a.getByRole("heading", { name: /^(Start the sandbox, in progress|Sandbox ready)$/ })).first().waitFor({ timeout: 30_000 })
  await a.screenshot({ path: `${out}/${scheme}-2-paired.png`, fullPage: true })
  if (await asked.isVisible()) console.log(scheme, "another profile's sandbox runs: the page asks before switching")
  else {
    await a.getByRole("heading", { name: "Sandbox ready" }).waitFor({ timeout: 300_000 })
    console.log(scheme, "machine:", (await a.locator("dl").first().innerText()).replace(/\s+/g, " "))
    await a.screenshot({ path: `${out}/${scheme}-3-ready.png`, fullPage: true })
  }
  await ctx.close()
}
await browser.close()
```

Run: `bun <scratch>/pw/setup-flow.ts <scratch>/shots/setup-flow`
Expected, for each scheme: `back link: The editor`, `paired from the other tab`, then a machine line naming `Profile Rust`, or, when the runner already ran another profile's sandbox, the line saying the page asks. Read every screenshot:
- `1-unpaired`: steps 1 and 2 open, their numbers filled, step 3 greyed; the back link above the title.
- `2-paired`: steps 1 and 2 folded to a line each under a green check, step 3 open on the stages and the log (the Rust image exists, so its one stage is "Start node 1"), or the machine.
- `3-ready`: the machine with its terminal, and the Profiles below.
- No text under 12px, and the two themes alike but for their colours.

Task 8 catches a real build's stages, image by image.

- [ ] **Step 15: Commit**

Commit message: `web: the sandbox page walks through the runner, the pairing and the start, with the start's stages and log live, and a lesson's links carry its sandbox and the way back`

## Task 8: The base machine, `sandboxes/linux`

**Files:**
- Create: `sandboxes/linux/profile.yaml`
- Create, mode 0755: `sandboxes/linux/files/usr/local/bin/sandbox-dockerd`, `sandboxes/linux/files/usr/local/bin/sandbox-ready`, `sandboxes/linux/files/usr/local/bin/sandbox-reset`, `sandboxes/linux/files/usr/local/lib/sandbox/get`, `sandboxes/linux/files/usr/local/lib/sandbox/vsix`
- Modify: `sandboxes/linux/files/usr/local/bin/sandbox-editor` (Task 5's one line gets its subcommands)
- Create: `sandboxes/linux/files/etc/docker/daemon.default.json`, `sandboxes/linux/files/etc/profile.d/switchyard.sh`, `sandboxes/linux/files/etc/switchyard/motd`, `sandboxes/linux/files/root/.bashrc`, `sandboxes/linux/files/root/.openvscode-server/data/Machine/settings.json`
- Test: `apps/runner/src/__tests__/profiles.test.ts`
- Scratch, not committed: `<scratch>/pw/sandbox-e2e.ts` (Task 9 runs it again for Rust), `<scratch>/scripts/linux-node-check.sh`

**Interfaces:**
- Consumes: `base`, `volumes`, `loadProfiles`, `LoadedProfile.from` and `.parent`, and the `get(m, name)` helper in `profiles.test.ts` (Task 1). The build (Task 2): `sh -c "set -e\n<prepare>"` in the base image, with the profile's files already in place and `SWITCHYARD_CACHE=/var/cache/switchyard` on the volume `switchyard-build-cache`; every line it prints goes to the runner's log; the commit keeps the entrypoint, the base's `Env`, `WorkingDir /root` and the volumes. `editor: { port }` and the token file `/etc/switchyard/editor-token`, mode 0600, written to node 1 only before it starts (Task 3). The stages `pull`, `build:linux` and `node:1` (Task 4). `sandbox-editor.cjs`, the gate on 8090 in front of VS Code on 127.0.0.1:8091, and `sandbox-editor` with no arguments (Task 5). The dock's tabs `Terminal` and `Editor` and the frame `title="VS Code"`, made again after a soft reset (Task 6). The sandbox page: the steps, the stages, the live log (`role="log"`, "The runner's output"), the machine card ("VS Code in node 1", "Open in a new tab"), the confirm "Reset the sandbox?", and `#/sandbox?pair=` (Task 7).
- Produces:
  - the `linux` profile, built as `switchyard-sandbox-linux:<hash>`;
  - `sandbox-ready`: exits 0, printing nothing, once the node's Docker answers and, in node 1, VS Code answers behind its gate;
  - `sandbox-reset`: the base's soft reset; a layer's `reset` runs it first, then its own steps;
  - `sandbox-editor status|start|stop|restart|supervise`; `status` prints `running`, `starting`, `stopped` or `none` (no editor in this node), and exits 3 for `starting` and `stopped`;
  - `/usr/local/lib/sandbox/get URL SHA256 [NAME]` (prints the path of a checked copy in `$SANDBOX_CACHE/files`) and `/usr/local/lib/sandbox/vsix URL SHA256 [NAME]` (installs it into `/opt/vscode-extensions`). A layer's `prepare` sets `SANDBOX_CACHE=${SWITCHYARD_CACHE:-/tmp/cache}/<profile>` and puts `/usr/local/lib/sandbox` on its `PATH`, as the base's does;
  - VS Code in `/opt/openvscode-server`, its extensions in `/opt/vscode-extensions`, and its machine settings in `/root/.openvscode-server/data/Machine/settings.json`, which a layer merges its own into;
  - `/etc/switchyard/motd`, the three lines a login shell prints first, which a layer replaces with its own.

Nothing here can run on the Mac: the scripts are checked for their syntax and modes by the test, and for what they do by a real build, a browser and a check run inside the node (Steps 7–12). Each check prints what it found and the plan says what to expect, so a difference is read, not guessed at.

- [ ] **Step 1: Write the failing tests**

Append to `apps/runner/src/__tests__/profiles.test.ts`:

```ts
it("loads the linux base: Ubuntu by its digest, privileged with its own Docker on a volume, VS Code in node 1", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const p = l.profile
  expect(l.from).toBe("ubuntu:26.04@sha256:f144425ff09be612d6d9ad965196e9cdc23dae1f42110a8a11a3e9a8198759f7")
  expect(l.parent).toBeUndefined()
  expect(p.entrypoint).toEqual(["/usr/local/bin/sandbox-dockerd", "supervise"])
  expect(p.privileged).toBe(true)
  expect(p.shell).toEqual(["bash", "-l"])
  expect(p.workdir).toBe("/root/lab")
  expect(p.volumes).toEqual(["/var/lib/docker"])
  expect(p.mirror).toBe(true)
  expect(p.editor).toEqual({ port: 8090 })
  expect(p.nodes).toEqual({ default: 1, max: 3 })
  expect(p.resources).toEqual({ memory: 2048, cpus: 2 })
  expect(p.ports).toEqual(Array.from({ length: 10 }, (_, i) => 8080 + i))
  expect(p.ready.run).toStartWith("sandbox-ready && ")
  expect(p.reset).toBe("sandbox-reset")
  expect(p.stop).toBeUndefined()
})

it("ships the linux base's commands executable, and its settings as JSON", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  const file = (name: string) => l.files.find((f) => f.name === name)
  for (const name of [
    "usr/local/bin/sandbox-dockerd",
    "usr/local/bin/sandbox-editor",
    "usr/local/bin/sandbox-ready",
    "usr/local/bin/sandbox-reset",
    "usr/local/lib/sandbox/get",
    "usr/local/lib/sandbox/vsix",
  ])
    expect(`${name} ${file(name)?.mode.toString(8)}`).toBe(`${name} 755`)
  for (const name of ["usr/local/lib/sandbox/sandbox-editor.cjs", "etc/profile.d/switchyard.sh", "etc/switchyard/motd", "root/.bashrc"])
    expect(`${name} ${file(name)?.mode.toString(8)}`).toBe(`${name} 644`)
  const json = (name: string) => JSON.parse(new TextDecoder().decode(file(name)?.content ?? new Uint8Array()))
  expect(json("etc/docker/daemon.default.json")).toEqual({ hosts: ["unix:///var/run/docker.sock"], "registry-mirrors": ["http://mirror:5000"] })
  expect(json("root/.openvscode-server/data/Machine/settings.json")).toMatchObject({
    "workbench.startupEditor": "none",
    "editor.formatOnSave": true,
    "terminal.integrated.defaultProfile.linux": "bash",
    "remote.autoForwardPorts": false,
  })
})

it("writes the linux base's scripts and its prepare as plain sh, which is dash in the image", () => {
  const l = get(loadProfiles(findRoot(import.meta.dir)), "linux")
  /** `sh -n`: the exit status and what it said, or "0" for a script that parses */
  const syntax = (args: string[]) => {
    const r = Bun.spawnSync(["sh", "-n", ...args], { stdout: "pipe", stderr: "pipe" })
    return `${r.exitCode} ${r.stderr.toString().trim()}`.trim()
  }
  const scripts = l.files.filter((f) => f.mode === 0o755 || f.name.endsWith(".sh") || f.name === "root/.bashrc").map((f) => f.name)
  expect(scripts).toEqual([
    "etc/profile.d/switchyard.sh",
    "root/.bashrc",
    "usr/local/bin/sandbox-dockerd",
    "usr/local/bin/sandbox-editor",
    "usr/local/bin/sandbox-ready",
    "usr/local/bin/sandbox-reset",
    "usr/local/lib/sandbox/get",
    "usr/local/lib/sandbox/vsix",
  ])
  for (const name of scripts) expect(`${name}: ${syntax([path.join(l.dir, l.profile.files ?? "", name)])}`).toBe(`${name}: 0`)
  expect(syntax(["-c", `set -e\n${l.profile.prepare}`])).toBe("0")
})
```

- [ ] **Step 2: Run them and see them fail**

Run: `bun run --cwd apps/runner test src/__tests__/profiles.test.ts`
Expected: FAIL, the three new tests, each with `the linux profile is missing`: `sandboxes/linux/` holds only Task 5's files and no `profile.yaml`, so the loader skips it.

- [ ] **Step 3: Write the profile**

Create `sandboxes/linux/profile.yaml`:

```yaml
name: linux
title: Linux
description: >-
  Ubuntu 26.04 with its own Docker Engine 29.8.1, Git and VS Code: the machine every course's
  sandbox is built on. Nothing you do here touches your machine.
base: ubuntu:26.04@sha256:f144425ff09be612d6d9ad965196e9cdc23dae1f42110a8a11a3e9a8198759f7
prepare: |
  # downloads go to this profile's folder of the runner's build cache ($SWITCHYARD_CACHE), so the
  # next build fetches only what changed; the end of prepare drops what this build did not use
  export SANDBOX_CACHE="${SWITCHYARD_CACHE:-/tmp/cache}/linux" PATH="/usr/local/lib/sandbox:$PATH" DEBIAN_FRONTEND=noninteractive
  mkdir -p "$SANDBOX_CACHE/apt/partial" "$SANDBOX_CACHE/files" && touch /tmp/build-start
  echo "Dir::Cache::archives \"$SANDBOX_CACHE/apt/\";" >/etc/apt/apt.conf.d/99-sandbox-cache
  # nothing a package sets up starts as a service, here or when a lesson installs one in a node:
  # the entrypoint starts what the machine runs
  printf '#!/bin/sh\nexit 101\n' >/usr/sbin/policy-rc.d && chmod 755 /usr/sbin/policy-rc.d
  # the image's own user goes: the machine starts with root alone, so the first user a lesson
  # adds gets 1000, as on a fresh server
  if id ubuntu >/dev/null 2>&1; then userdel ubuntu && rm -rf /home/ubuntu; fi
  echo "Updating Ubuntu's package lists"
  apt-get update -q
  # GNU coreutils in place of the Rust ones 26.04 ships, so ls, cp and the rest behave and print
  # as the lessons show them. The Rust ones are protected, so the switch has to allow that
  echo "Installing GNU coreutils"
  apt-get install -y -q --no-install-recommends --allow-remove-essential coreutils-from-gnu
  echo "Installing the everyday tools"
  apt-get install -y -q --no-install-recommends \
    ca-certificates curl wget git jq nano vim neovim less tree htop procps psmisc iproute2 iputils-ping \
    bind9-dnsutils netcat-openbsd rsync unzip zip xz-utils file python3 bash-completion
  # Docker's own apt repository, its key checked against the SHA-256 pinned here
  # (fingerprint 9DC858229FC7DD38854AE2D88D81803C0EBFCD88)
  key=$(get https://download.docker.com/linux/ubuntu/gpg 1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570 docker.asc)
  install -D -m 644 "$key" /etc/apt/keyrings/docker.asc
  printf '%s\n' 'Types: deb' 'URIs: https://download.docker.com/linux/ubuntu' 'Suites: resolute' 'Components: stable' \
    'Signed-By: /etc/apt/keyrings/docker.asc' >/etc/apt/sources.list.d/docker.sources
  echo "Installing Docker Engine 29.8.1"
  apt-get update -q
  v=1~ubuntu.26.04~resolute
  apt-get install -y -q --no-install-recommends docker-ce=5:29.8.1-$v docker-ce-cli=5:29.8.1-$v containerd.io=2.3.5-$v \
    docker-buildx-plugin=0.37.1-$v docker-compose-plugin=5.5.1-$v
  # held, so an upgrade in a node keeps the versions the lessons were written with
  apt-mark hold docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  # the pinned downloads for this machine's architecture, each with its SHA-256
  case $(uname -m) in
    aarch64) a=arm64 \
      vs=36d9c14036489b63de84ebace837fcacf7e60e669a0dc715802c5443684ea4dc \
      dk=ba096e6a084d359fd5ad039154885cd05bafdeb1e8fbe2cedd4c20dae8e6b107 ;;
    x86_64) a=x64 \
      vs=b433bf4f0227321a7014d8460d10a8f958adc0f45aa79bd889e84e65e8f88363 \
      dk=8df8ddd95ec8278190973fe95e6ad8fcb9418d0daab65b105786510fc4625938 ;;
    *) echo "No pinned downloads for $(uname -m)" >&2; exit 1 ;;
  esac
  echo "Installing VS Code (openvscode-server 1.109.5)"
  f=$(get "https://github.com/gitpod-io/openvscode-server/releases/download/openvscode-server-v1.109.5/openvscode-server-v1.109.5-linux-$a.tar.gz" "$vs")
  mkdir -p /opt/openvscode-server
  tar -xzf "$f" -C /opt/openvscode-server --strip-components=1 --no-same-owner
  # no extension gallery: nothing installs or updates itself from the internet, and the pinned
  # extensions below are all there is
  jq 'del(.extensionsGallery)' /opt/openvscode-server/product.json >/tmp/product.json
  cat /tmp/product.json >/opt/openvscode-server/product.json && rm /tmp/product.json
  echo "Installing the YAML and Docker extensions"
  vsix https://open-vsx.org/api/redhat/vscode-yaml/1.25.0/file/redhat.vscode-yaml-1.25.0.vsix \
    2a833480d9754d83afb64df758c50735201d759b53cdb29be7b7a8114dca2ae4
  vsix "https://open-vsx.org/api/docker/docker/linux-$a/0.18.0/file/docker.docker-0.18.0@linux-$a.vsix" "$dk"
  # what installing them logged: VS Code starts logs of its own in each node
  rm -rf /root/.openvscode-server/data/logs
  mkdir -p /root/lab
  # what this build did not use leaves the cache: packages no longer in the lists, and downloads
  # it did not touch
  apt-get autoclean -q
  find "$SANDBOX_CACHE/files" -type f ! -newer /tmp/build-start -delete
  rm -rf /var/lib/apt/lists/* /etc/apt/apt.conf.d/99-sandbox-cache /tmp/build-start
  # built without the runner's cache, the downloads were in the image itself
  [ -n "${SWITCHYARD_CACHE:-}" ] || rm -rf "$SANDBOX_CACHE"
files: files/
entrypoint: [/usr/local/bin/sandbox-dockerd, supervise]
privileged: true
shell: [bash, -l]
workdir: /root/lab
resources: { memory: 2048, cpus: 2 }
nodes: { default: 1, max: 3 }
ports: [8080-8089]
volumes: [/var/lib/docker]
mirror: true
editor: { port: 8090 }
ready:
  run: sandbox-ready && . /etc/os-release && echo "Ubuntu $VERSION_ID"
  timeout: 90
reset: sandbox-reset
```

The order matters in three places. `apt-get autoclean` runs while the lists are still there: without them it would take every package for obsolete. The gallery goes before the extensions install, so installing them never reaches the internet. And `get` and `vsix` read `SANDBOX_CACHE` and are found on `PATH`, both from the first line.

- [ ] **Step 4: Write the download helpers**

Create `sandboxes/linux/files/usr/local/lib/sandbox/get`, and `chmod 755` it:

```sh
#!/bin/sh
# get URL SHA-256 [NAME]: prints the path of a copy of URL in $SANDBOX_CACHE/files, checked
# against SHA-256 and downloaded when it is missing or stale. A download that stalls for a minute
# is retried, and one a build left unfinished goes on where it stopped. NAME names the copy when
# the URL's last part says too little.
set -eu
dir=${SANDBOX_CACHE:?}/files
mkdir -p "$dir"
f=$dir/${3:-${1##*/}}
if [ -s "$f" ] && ! echo "$2  $f" | sha256sum -c --status; then rm -f "$f"; fi
if [ ! -s "$f" ]; then
  echo "Downloading ${f##*/}" >&2
  curl -fsSL --retry 5 --retry-all-errors --speed-limit 1024 --speed-time 60 -C - -o "$f.part" "$1"
  mv "$f.part" "$f"
fi
if ! echo "$2  $f" | sha256sum -c --status; then
  echo "$1 does not match its SHA-256" >&2
  rm -f "$f"
  exit 1
fi
# used by this build, so the prune at the end of prepare keeps it
touch "$f"
echo "$f"
```

Create `sandboxes/linux/files/usr/local/lib/sandbox/vsix`, and `chmod 755` it:

```sh
#!/bin/sh
# vsix URL SHA-256 [NAME]: installs a pinned VS Code extension where VS Code in node 1 looks for
# its extensions, /opt/vscode-extensions
set -eu
f=$(/usr/local/lib/sandbox/get "$@")
/opt/openvscode-server/bin/openvscode-server --extensions-dir /opt/vscode-extensions --install-extension "$f"
```

- [ ] **Step 5: Write the daemon's supervisor**

Create `sandboxes/linux/files/usr/local/bin/sandbox-dockerd`, and `chmod 755` it. It is the Docker profile's, with three changes: `nest` does what the `docker:dind` image's entrypoint did before dockerd, since Ubuntu has no such entrypoint; sshd and github-api start as this script's own children, so a reset, which ends every process outside its tree, keeps them; and node 1 runs the editor.

```sh
#!/bin/sh
# Runs dockerd inside a Switchyard sandbox node and restarts it on request, so lessons can
# change daemon.json without killing the node.
#
#   sandbox-dockerd supervise      the container's entrypoint; also keeps VS Code running in
#                                  node 1, and starts sshd and github-api where a layer has them
#   sandbox-dockerd restart        restart dockerd and wait until it answers
#   sandbox-dockerd stop           stop dockerd and keep it stopped, like systemctl stop docker
#   sandbox-dockerd start          start it again after stop, and wait until it answers
#   sandbox-dockerd reload         send SIGHUP to dockerd (reloads the options that allow it)
#   sandbox-dockerd status         running, starting, stopped or failed, like systemctl status docker
#   sandbox-dockerd config-reset   restore the default daemon.json; restart only if it changed
#   sandbox-dockerd logs [n]       the last n lines of the daemon log (default 50)
#   sandbox-dockerd github-api     start the GitHub API stand-in that act's workflows use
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
# controllers; mounts that propagate, as under systemd; and legacy iptables when the engine that
# runs this node put rules of that kind in its network namespace, so the two never split the
# rules between them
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
  for f in /proc/net/ip_tables_names /proc/net/ip6_tables_names /proc/net/arp_tables_names; do
    if [ -n "$(cat "$f" 2>/dev/null)" ]; then
      update-alternatives --quiet --set iptables /usr/sbin/iptables-legacy
      update-alternatives --quiet --set ip6tables /usr/sbin/ip6tables-legacy
      break
    fi
  done
}

case "${1:-}" in
  supervise)
    [ -f "$CONF" ] || cp "$DEFAULT" "$CONF"
    nest
    # overlayfs cannot stack on the node's own overlay root, so a rootless daemon's data root,
    # ~/.local/share/docker, would not work there: homes live on a tmpfs, with what the image had
    if ! mountpoint -q /home; then
      tar -C /home -cf /run/homes.tar . && mount -t tmpfs -o size=1g,mode=755 tmpfs /home && tar -C /home -xf /run/homes.tar
      rm -f /run/homes.tar
    fi
    echo $$ >"$PIDFILE"
    rm -f "$HOLD" "$FAILED"
    # each as this script's own child, so a reset keeps them: sshd lets the nodes run commands
    # on each other (ssh node2 docker info), github-api stands in for GitHub's API, and node 1,
    # the one the runner gives a token, runs VS Code
    [ -x /usr/sbin/sshd ] && mkdir -p /run/sshd && /usr/sbin/sshd -D -E /var/log/sshd.log &
    command -v github-api >/dev/null && command -v node >/dev/null && github-api >>/var/log/github-api.log 2>&1 </dev/null &
    [ -f /etc/switchyard/editor-token ] && LANG=C.UTF-8 sandbox-editor supervise >>/var/log/sandbox-editor.log 2>&1 </dev/null &
    child=""
    stop=0
    # asked: this exit was requested by stop or restart, so it is not a failure
    asked=0
    fails=0
    trap 'stop=1; [ -n "$child" ] && kill -TERM "$child" 2>/dev/null' TERM INT
    trap 'asked=1; [ -n "$child" ] && kill -TERM "$child" 2>/dev/null' HUP
    while [ "$stop" -eq 0 ]; do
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
      while [ "$stop" -eq 0 ] && [ -e "$HOLD" ]; do sleep 0.5; done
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
  github-api)
    # in its own session, so it outlives the shell that started it
    command -v node >/dev/null && setsid github-api >>/var/log/github-api.log 2>&1 </dev/null &
    ;;
  *)
    echo "usage: sandbox-dockerd supervise|restart|stop|start|reload|status|config-reset|logs [n]|github-api" >&2
    exit 2
    ;;
esac
```

Create `sandboxes/linux/files/etc/docker/daemon.default.json`, the Docker profile's:

```json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
```

- [ ] **Step 6: Give `sandbox-editor` its subcommands**

Replace `sandboxes/linux/files/usr/local/bin/sandbox-editor` (Task 5's), keeping its mode 0755:

```sh
#!/bin/sh
# VS Code behind its gate, in node 1, the one node the runner writes a token to.
#
#   sandbox-editor              run VS Code and the gate in front of it until VS Code exits
#   sandbox-editor supervise    keep them running; sandbox-dockerd supervise starts this in node 1
#   sandbox-editor status       running, starting, stopped, or none in a node without an editor
#   sandbox-editor stop         stop VS Code and keep it stopped
#   sandbox-editor start        start it again after stop, and wait until it answers
#   sandbox-editor restart      stop, then start
set -u
TOKEN=/etc/switchyard/editor-token
LOG=/var/log/sandbox-editor.log
PIDFILE=/run/sandbox-editor.pid
# while this file exists, supervise does not start VS Code again
HOLD=/run/sandbox-editor.stopped

# true while VS Code answers through the gate. The token goes to curl on its input, never in its
# arguments, where any process could read it
answers() {
  printf 'url = "http://127.0.0.1:8090/%s/version"\n' "$(cat "$TOKEN")" | curl -fsS -m 5 -o /dev/null -K - 2>/dev/null
}

case "${1:-}" in
  "")
    exec /opt/openvscode-server/node /usr/local/lib/sandbox/sandbox-editor.cjs
    ;;
  supervise)
    rm -f "$HOLD"
    while :; do
      while [ -e "$HOLD" ]; do sleep 0.5; done
      "$0" >>"$LOG" 2>&1 </dev/null &
      echo $! >"$PIDFILE"
      wait $!
      rm -f "$PIDFILE"
      sleep 1
    done
    ;;
  status)
    if [ ! -f "$TOKEN" ]; then
      echo none
    elif answers; then
      echo running
    elif [ -e "$HOLD" ]; then
      echo stopped
      exit 3
    else
      echo starting
      exit 3
    fi
    ;;
  stop)
    [ -f "$TOKEN" ] || exit 0
    touch "$HOLD"
    # a start supervise began just before the hold has written its pid by now
    sleep 1
    pid=$(cat "$PIDFILE" 2>/dev/null) || exit 0
    kill -TERM "$pid" 2>/dev/null || exit 0
    i=0
    while kill -0 "$pid" 2>/dev/null; do
      i=$((i + 1))
      # the gate ends with VS Code; one that hangs goes after 10 s, VS Code with it
      if [ "$i" -eq 20 ]; then
        pkill -KILL -P "$pid"
        kill -KILL "$pid" 2>/dev/null
      fi
      sleep 0.5
    done
    ;;
  start)
    [ -f "$TOKEN" ] || exit 0
    rm -f "$HOLD"
    i=0
    until answers; do
      i=$((i + 1))
      if [ "$i" -ge 120 ]; then
        echo "VS Code did not answer within 60 s. See: $LOG" >&2
        exit 1
      fi
      sleep 0.5
    done
    ;;
  restart)
    "$0" stop && exec "$0" start
    ;;
  *)
    echo "usage: sandbox-editor [supervise|status|stop|start|restart]" >&2
    exit 2
    ;;
esac
```

`$!` is VS Code's gate itself: the background `"$0"` runs this script with no arguments, which `exec`s the gate in the same process. The gate stops VS Code when it gets `SIGTERM` and exits with it (Task 5).

- [ ] **Step 7: Write the ready check and the reset**

Create `sandboxes/linux/files/usr/local/bin/sandbox-ready`, and `chmod 755` it:

```sh
#!/bin/sh
# passes once this node's Docker answers and, in node 1, VS Code answers behind its gate;
# prints nothing, so the profile's ready command says what the node runs
docker info >/dev/null 2>&1 || exit 1
sandbox-editor status >/dev/null
```

Create `sandboxes/linux/files/usr/local/bin/sandbox-reset`, and `chmod 755` it:

```sh
#!/bin/sh
# The base's soft reset, run on every node; a layer's reset runs it first, then its own steps.
# It puts back Docker's default configuration and empties it, keeping the images lessons pulled;
# ends every process a lesson started; empties /root/lab and /tmp; and in node 1 starts VS Code
# again, so the browser forgets the old one's open files, terminals and layout.
set -u
# the default daemon.json first, so what follows cleans the default data root, and a daemon that
# a broken daemon.json kept from starting comes back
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
# VS Code stops first, so the sweep below takes its terminals and what they ran, and it holds
# nothing in /tmp while that is emptied
sandbox-editor stop
# every process but PID 1, the entrypoint's tree (dockerd, containerd, the editor's supervisor,
# sshd), the exec roots `docker exec` starts with no parent here (the terminals, and the shell
# that runs this reset), and this script with what it runs. Without the entrypoint's pid nothing
# matches it, so nothing is killed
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

The sweep and its exceptions:
- **PID 1** is tini (`Init: true`).
- **The entrypoint's tree** is everything below `sandbox-dockerd supervise`, found by walking each process's parents up to the pid in `/run/sandbox-dockerd.pid`.
- **Exec roots** have parent 0: `docker exec` starts them from outside the node's PID namespace.
- **This script and its children** are the pipeline doing the work. `ps` takes its list before `xargs` starts any `kill`.
- **A lesson's process** is a child of an exec root, or was reparented to PID 1 when its parent ended (`setsid`, `nohup`, a stopped VS Code's terminals). Its walk ends at 0 without meeting the entrypoint, so it goes.

The Rust reset's rule, every process whose parent is not 0, would kill dockerd and VS Code here. The walk spares them by their root.

- [ ] **Step 8: Write the shell's setup and VS Code's settings**

Create `sandboxes/linux/files/etc/profile.d/switchyard.sh`:

```sh
# Switchyard sandbox shell setup
# root is "learner" at the prompt; another user, such as one a lesson creates, shows as itself
if [ "$(id -u)" = 0 ]; then
  export PS1='\[\e[1;32m\]learner@\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
  export HISTFILE=/root/.bash_history
else
  export PS1='\[\e[1;32m\]\u@\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
fi
alias ll='ls -la'
if [ -n "$BASH_VERSION" ] && [ -f /usr/share/bash-completion/bash_completion ]; then . /usr/share/bash-completion/bash_completion; fi
# once per terminal: a layer replaces the motd with its own
if [ -z "$SWITCHYARD_MOTD" ] && [ -f /etc/switchyard/motd ]; then
  export SWITCHYARD_MOTD=1
  printf '\033[2m%s\033[0m\n\n' "$(cat /etc/switchyard/motd)"
fi
```

Create `sandboxes/linux/files/etc/switchyard/motd`, short lines, so a narrow terminal does not wrap them mid-word:

```text
Switchyard sandbox: Ubuntu 26.04, Docker and VS Code.
Nothing here touches your machine.
Work in /root/lab. Reset it from the app.
```

Create `sandboxes/linux/files/root/.bashrc`. Ubuntu's own sets `PS1` after `/etc/profile.d` has run, so a login shell would lose the prompt above:

```sh
# ~/.bashrc: the sandbox's own. It sets no prompt: /etc/profile.d/switchyard.sh does
case $- in *i*) ;; *) return ;; esac
HISTCONTROL=ignoreboth
HISTSIZE=5000
HISTFILESIZE=10000
shopt -s histappend checkwinsize
[ -x /usr/bin/dircolors ] && eval "$(dircolors -b)"
alias ls='ls --color=auto'
alias grep='grep --color=auto'
```

Create `sandboxes/linux/files/root/.openvscode-server/data/Machine/settings.json`. VS Code in a browser keeps the user's own settings in the browser, so these are the defaults every learner starts from:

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
  "redhat.telemetry.enabled": false,
  "docker.lsp.telemetry": "off"
}
```

What each setting is for:
- **`terminal.integrated.profiles.linux`:** VS Code's terminals run `bash -l`, so they get the prompt and the motd, as the site's terminals do.
- **`window.autoDetectColorScheme`:** the editor follows the browser's light or dark.
- **`files.autoSave` and `editor.formatOnSave`:** VS Code formats only on an explicit save (Ctrl+S), never on an autosave. That is what the editor lesson teaches (Task 10).

- [ ] **Step 9: Run the tests, check the shipped hashes, and run the gate**

Run: `bun run --cwd apps/runner test src/__tests__/profiles.test.ts`
Expected: PASS, every test.

Run: `bun -e 'const {loadProfiles}=await import(process.cwd()+"/apps/runner/src/profiles.ts");const {findRoot}=await import(process.cwd()+"/packages/kit/cli/fs.ts");for (const [n,l] of loadProfiles(findRoot(process.cwd()))) console.log(n,l.hash)'`
Expected: `docker 74764852fce3`, then `linux` with a hash of its own, then `rust 576b6f8c8afa`. Neither the Docker nor the Rust profile changed.

Run: `zsh <scratch>/gate.sh <scratch>/gate-l8.log`
Expected: `gate exit: 0`.

- [ ] **Step 10: Commit**

Commit message: `sandboxes: the Linux base, Ubuntu 26.04 with its own Docker Engine and VS Code in node 1, that every course's sandbox builds on`

- [ ] **Step 11: Build it through the sandbox page, and open VS Code**

Run: `df -h /System/Volumes/Data`
Expected: at least 6Gi available. The first build downloads about 400 MB, and the image takes about 2 GB. With less, stop and tell the owner. Never free space by removing anything this plan did not make.

Restart the runner, so it reads the new profile. The restart removes every sandbox container, the user's included:

Run: `kill $(lsof -nP -iTCP:4839 -sTCP:LISTEN -t)`
Then, in the background (the Bash tool's `run_in_background`): `bun apps/runner/src/index.ts --idle 0 >><scratch>/runner.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/runner.log Listening 60`
Expected: the `Listening` line, read through the filter: `grep -v -i -E "pair|code|token" <scratch>/runner.log | tail -n 5`.

Create `<scratch>/pw/sandbox-e2e.ts`:

```ts
// A profile's sandbox from the sandbox page: its first start, stage by stage with the live log,
// then VS Code in the dock's Editor tab and in a tab of its own, dark and light; given `reset`,
// a soft reset with the Editor tab open; given `editor`, the running sandbox's VS Code in the
// Editor tab and in a tab of its own, in the browser engine named last. It never prints the
// pairing code or the editor's token.
//   bun <scratch>/pw/sandbox-e2e.ts build <profile> <Title> <out dir>
//   bun <scratch>/pw/sandbox-e2e.ts reset <profile> <Title> <out dir>
//   bun <scratch>/pw/sandbox-e2e.ts editor <profile> <Title> <out dir> firefox|webkit
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { chromium, firefox, type Page, webkit } from "playwright"

const engines = { chromium, firefox, webkit }
const [mode, profile, title, out, engine = "chromium"] = process.argv.slice(2)
if (!["build", "reset", "editor"].includes(mode) || !profile || !title || !out || !(engine in engines))
  throw new Error("usage: sandbox-e2e.ts build|reset|editor <profile> <Title> <out dir> [chromium|firefox|webkit]")
fs.mkdirSync(out, { recursive: true })
// read, never printed
const code = (JSON.parse(fs.readFileSync(path.join(os.homedir(), ".config/switchyard/runner.json"), "utf8")) as { token: string }).token
const secrets = [code]
/** a message with the pairing code and the editor's token taken out */
const scrub = (s: string) => secrets.reduce((t, x) => t.split(x).join("<secret>"), s)
const PAGE = `http://localhost:5173/#/sandbox?profile=${profile}&nodes=1&pair=${code}`
const browser = await engines[engine as keyof typeof engines].launch()

/** a context in `scheme`, paired by the runner's link, on the sandbox page for one node of the profile */
async function open(scheme: "dark" | "light") {
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 1000 }, colorScheme: scheme, deviceScaleFactor: 2 })
  const page = await ctx.newPage()
  await page.goto(PAGE)
  // another profile's sandbox runs: dark switches it, light leaves it as it is
  const asked = page.getByRole("alertdialog", { name: `Switch the sandbox to ${title}?` })
  const going = page.getByRole("heading", { name: /^(Start the sandbox, in progress|Sandbox ready)$/ })
  await asked.or(going).first().waitFor({ timeout: 30_000 })
  if (await asked.isVisible()) {
    console.log(scheme, "another profile's sandbox ran:", scheme === "dark" ? "switched" : "left as it was")
    await asked.getByRole("button", { name: scheme === "dark" ? "Switch" : "Not now" }).click()
  }
  return { ctx, page }
}

/** a stage of the start, by its label and what the list says of it */
const stage = (page: Page, label: string, state: string) =>
  page
    .getByRole("listitem")
    .filter({ hasText: new RegExp(`^${label}, ${state}`) })
    .first()

/** every stage the page lists, as "<label>, <state>", once each */
async function stages(page: Page) {
  const texts = await page
    .getByRole("listitem")
    .filter({ hasText: /^(Download \S+|Build the \w+ image|Start node \d), / })
    .allTextContents()
  return [...new Set(texts.map((t) => t.match(/^.*?, (in progress|done|not started|failed)/)?.[0] ?? t))].join(" | ")
}

const logLines = async (page: Page) => (await page.getByRole("log", { name: "The runner's output" }).first().innerText()).split("\n").filter(Boolean).length

/** the dock's Editor tab, once VS Code is up in it: its theme and whether a Welcome tab opened */
async function workbench(page: Page, what: string, shot: string) {
  await page.getByRole("tab", { name: "Editor" }).click()
  const frame = page.frameLocator('iframe[title="VS Code"]')
  const wb = frame.locator(".monaco-workbench")
  await wb.waitFor({ timeout: 120_000 })
  await frame.locator(".part.statusbar").waitFor({ timeout: 60_000 })
  await frame.locator(".explorer-folders-view").waitFor({ timeout: 60_000 })
  const theme = (await wb.getAttribute("class"))?.split(" ").find((c) => c === "vs" || c === "vs-dark" || c.startsWith("hc-"))
  const welcome = await frame.locator(".tabs-container .tab", { hasText: "Welcome" }).count()
  console.log(`${what} workbench: ${theme}, welcome tabs: ${welcome}`)
  await page.screenshot({ path: `${out}/${shot}`, fullPage: true })
}

try {
  if (mode === "build") {
    const t0 = Date.now()
    const dark = await open("dark")
    const building = stage(dark.page, `Build the ${title} image`, "in progress")
    const ready = dark.page.getByRole("heading", { name: "Sandbox ready" })
    await building.or(ready).first().waitFor({ timeout: 300_000 })
    if (await building.isVisible()) {
      // enough of the build's log to see it stream
      await dark.page.waitForFunction(() => (document.querySelector('[role="log"] pre')?.textContent ?? "").split("\n").length > 15, null, {
        timeout: 300_000,
      })
      console.log("dark stages:", await stages(dark.page))
      console.log("dark mid-build:", await logLines(dark.page), "log lines")
      await dark.page.screenshot({ path: `${out}/dark-1-building.png`, fullPage: true })
      const light = await open("light")
      await stage(light.page, `Build the ${title} image`, "in progress").waitFor({ timeout: 60_000 })
      console.log("light mid-build:", await logLines(light.page), "log lines")
      await light.page.screenshot({ path: `${out}/light-1-building.png`, fullPage: true })
      await light.ctx.close()
    } else console.log(`the ${title} image was there already: no build to watch`)
    await ready.waitFor({ timeout: 3_600_000 })
    console.log(`ready after ${Math.round((Date.now() - t0) / 1000)} s`)
    console.log("stages at the end:", await stages(dark.page))
    console.log("machine:", (await dark.page.locator("dl").first().innerText()).replace(/\s+/g, " "))
    await dark.page.screenshot({ path: `${out}/dark-2-ready.png`, fullPage: true })
    const href = (await dark.page.getByRole("link", { name: "Open in a new tab" }).getAttribute("href")) ?? ""
    const token = href.match(/^http:\/\/127\.0\.0\.1:\d+\/([A-Za-z0-9_-]{32})\//)?.[1]
    if (token) secrets.push(token)
    console.log("new-tab link:", /^http:\/\/127\.0\.0\.1:\d+\/[A-Za-z0-9_-]{32}\/(\?.*)?$/.test(href))
    await workbench(dark.page, "dark", "dark-3-editor.png")
    const tab = await dark.ctx.newPage()
    await tab.goto(href)
    await tab.locator(".monaco-workbench").waitFor({ timeout: 120_000 })
    await tab.screenshot({ path: `${out}/dark-4-tab.png` })
    const bare = await fetch(`${new URL(href).origin}/`)
    const version = await fetch(new URL("version", href))
    console.log("gate:", bare.status, version.status)
    await dark.ctx.close()
    const light = await open("light")
    await light.page.getByRole("heading", { name: "Sandbox ready" }).waitFor({ timeout: 60_000 })
    await light.page.screenshot({ path: `${out}/light-2-ready.png`, fullPage: true })
    await workbench(light.page, "light", "light-3-editor.png")
    await light.ctx.close()
  } else if (mode === "editor") {
    const { ctx, page } = await open("dark")
    await page.getByRole("heading", { name: "Sandbox ready" }).waitFor({ timeout: 120_000 })
    const href = (await page.getByRole("link", { name: "Open in a new tab" }).getAttribute("href")) ?? ""
    const token = href.match(/^http:\/\/127\.0\.0\.1:\d+\/([A-Za-z0-9_-]{32})\//)?.[1]
    if (token) secrets.push(token)
    await workbench(page, `${engine}, dark`, `${engine}-1-editor.png`)
    const tab = await ctx.newPage()
    await tab.goto(href)
    await tab.locator(".monaco-workbench").waitFor({ timeout: 120_000 })
    await tab.screenshot({ path: `${out}/${engine}-2-tab.png` })
    console.log(`${engine} tab: workbench`)
    await ctx.close()
  } else {
    const { ctx, page } = await open("dark")
    await page.getByRole("heading", { name: "Sandbox ready" }).waitFor({ timeout: 120_000 })
    await workbench(page, "before the reset, dark", "reset-1-before.png")
    const before = await page.locator('iframe[title="VS Code"]').elementHandle()
    await page.getByRole("button", { name: "Reset", exact: true }).first().click()
    await page.getByRole("alertdialog", { name: "Reset the sandbox?" }).getByRole("button", { name: "Reset" }).click()
    const t0 = Date.now()
    // the frame goes with the old VS Code, and a new one loads the new
    await page.waitForFunction((e) => !e?.isConnected, before, { timeout: 180_000 })
    await page.getByRole("heading", { name: "Sandbox ready" }).waitFor({ timeout: 180_000 })
    console.log(`reset took ${Math.round((Date.now() - t0) / 1000)} s`)
    await workbench(page, "after the reset, dark", "reset-2-after.png")
    console.log("cannot reconnect:", await page.frameLocator('iframe[title="VS Code"]').getByText(/cannot reconnect/i).count())
    await ctx.close()
  }
  console.log("done")
} catch (e) {
  console.log("FAILED:", scrub(e instanceof Error ? e.message : String(e)))
} finally {
  await browser.close()
}
```

Run, in the background: `bun <scratch>/pw/sandbox-e2e.ts build linux Linux <scratch>/shots/linux ><scratch>/linux-e2e.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/linux-e2e.log '^(done|FAILED)' 580`, again each time it prints `timeout`. A first build takes up to half an hour.
Then: `cat <scratch>/linux-e2e.log`
Expected:
- `dark stages: Download ubuntu:26.04, done | Build the Linux image, in progress | Start node 1, not started`. There is no download stage when the host already has the base image.
- `dark mid-build:` and `light mid-build:`, each with more than 15 log lines.
- `ready after <n> s`, then `stages at the end:` with every stage `done`.
- A `machine:` line naming `Profile Linux`, `Memory 2048 MiB per node`, `Ports on localhost 8080–8089`, and `Editor VS Code in node 1 Open Open in a new tab`.
- `new-tab link: true` and `gate: 403 200`.
- `dark workbench: vs-dark, welcome tabs: 0`, then `light workbench: vs, welcome tabs: 0`, then `done`.

Run: `grep -v -i -E "pair|code|token" <scratch>/runner.log | /usr/bin/grep -E "Pulling|Preparing|Built|ready \("`
Expected: `Preparing the Linux sandbox image`, `Built switchyard-sandbox-linux:<hash>` (the hash from Step 9), and `Node 1 ready (Linux Ubuntu 26.04)`. A `Pulling ubuntu:26.04` line comes first when the base image was not there.

Read every screenshot in `<scratch>/shots/linux`:
- `dark-1-building`, `light-1-building`: step 3 open on the stages. The download is done or absent, the build is in progress with its time running, node 1 is not started, and apt's lines stream below.
- `dark-2-ready`, `light-2-ready`: the machine card (Profile Linux; Editor, VS Code in node 1, with Open and Open in a new tab). Beside it, the terminal shows the motd in dim text and the prompt `learner@node1:~$`.
- `dark-3-editor`, `light-3-editor`: VS Code in the dock in the page's theme, the Explorer on `LAB`, and no Welcome tab.
- `dark-4-tab`: VS Code in a tab of its own.

Open the same VS Code in Firefox and WebKit, as the spec's §3 asks. Both engines come with the Playwright in `<scratch>/pw`, and the sandbox from the build still runs:

Run: `bun <scratch>/pw/sandbox-e2e.ts editor linux Linux <scratch>/shots/linux firefox ><scratch>/linux-e2e-firefox.log 2>&1; cat <scratch>/linux-e2e-firefox.log`
Expected: `firefox, dark workbench: vs-dark, welcome tabs: 0`, then `firefox tab: workbench`, then `done`.

Run: `bun <scratch>/pw/sandbox-e2e.ts editor linux Linux <scratch>/shots/linux webkit ><scratch>/linux-e2e-webkit.log 2>&1; cat <scratch>/linux-e2e-webkit.log`
Expected: `webkit, dark workbench: vs-dark, welcome tabs: 0`, then `webkit tab: workbench`, then `done`.

Read `firefox-1-editor`, `firefox-2-tab`, `webkit-1-editor` and `webkit-2-tab`: VS Code as in Chromium's shots. When an engine leaves the Editor tab empty but its own tab works, the new-tab link is that engine's way in: record it as a ruling, with the engine and what the tab showed, and go on. When its own tab fails too, stop and report it, since the gate then does not work in that engine.

- [ ] **Step 12: Check the machine from the inside, then reset it with the editor open**

Create `<scratch>/scripts/linux-node-check.sh`:

```sh
# The base machine from the inside: Ubuntu with GNU coreutils, its own Docker through the Docker
# Hub cache, VS Code behind its gate, then what a reset left. Run it in node 1:
#   docker cp <scratch>/scripts/linux-node-check.sh switchyard-linux-1:/run/sy-check.sh
#   docker exec switchyard-linux-1 sh /run/sy-check.sh before
#   (reset from the app)
#   docker exec switchyard-linux-1 sh /run/sy-check.sh after
# It never prints the editor's token: curl reads it on its input, grep from the file.
set -u
say() { printf '%s: %s\n' "$1" "$2"; }
tok=/etc/switchyard/editor-token
# the gate's answer to a path below the token
gate() { printf 'url = "http://127.0.0.1:8090/%s%s"\n' "$(cat "$tok")" "$1" | curl -s -m 10 -o /dev/null -w '%{http_code}' -K -; }
code() { curl -s -m 10 -o /dev/null -w '%{http_code}' "$1"; }
case ${1:-} in
  before)
    . /etc/os-release
    say os "Ubuntu $VERSION_ID"
    say ls "$(ls --version | head -n1)"
    say "user ubuntu" "$(id ubuntu >/dev/null 2>&1 && echo there || echo gone)"
    say prompt "$(bash -lic 'case $PS1 in *learner@*) echo learner ;; *) echo other ;; esac' 2>/dev/null </dev/null | tail -n1)"
    say docker "$(docker version -f '{{.Client.Version}} {{.Server.Version}}')"
    say buildx "$(docker buildx version | cut -d' ' -f2)"
    say compose "$(docker compose version --short)"
    say held "$(apt-mark showhold | sort | tr '\n' ' ')"
    say store "$(docker info -f '{{.DriverStatus}}')"
    say mirror "$(docker info -f '{{.RegistryConfig.Mirrors}}')"
    say iptables "$(iptables --version)"
    d=$(mktemp -d)
    echo hello >"$d/f"
    printf 'FROM scratch\nCOPY f /f\n' >"$d/Dockerfile"
    docker build -q -t sy-check "$d" >/dev/null && say build ok
    docker pull -q busybox:1.37 >/dev/null && say pull ok
    docker run -d --name sy-web -p 8085:80 busybox:1.37 sh -c 'mkdir -p /w && echo hello >/w/index.html && exec httpd -f -p 80 -h /w' >/dev/null
    web="" i=0
    while [ -z "$web" ] && [ "$i" -lt 20 ]; do
      web=$(curl -fsS -m 2 http://127.0.0.1:8085/ 2>/dev/null)
      i=$((i + 1))
      [ -n "$web" ] || sleep 0.5
    done
    say web "${web:-no answer after 10 s}"
    say nat "$(docker run --rm busybox:1.37 wget -q -T 10 -O - "http://$(getent hosts mirror | awk '{print $1}'):5000/v2/" 2>&1)"
    say token "$(stat -c %a "$tok") $(tr -d '\n' <"$tok" | wc -c)"
    say editor "$(sandbox-editor status) $(gate /version)"
    say "no token" "$(code http://127.0.0.1:8090/)"
    say "VS Code without its gate" "$(code http://127.0.0.1:8091/)"
    say extensions "$(/opt/openvscode-server/bin/openvscode-server --extensions-dir /opt/vscode-extensions --list-extensions --show-versions 2>/dev/null | sort | tr '\n' ' ')"
    say gallery "$(jq 'has("extensionsGallery")' /opt/openvscode-server/product.json)"
    say "token in the editor's log" "$(grep -c -F -f "$tok" /var/log/sandbox-editor.log)"
    say pids "$(cat /var/run/docker.pid) $(cat /run/sandbox-editor.pid)"
    # what the reset must take away: a file, a mount, a container, a volume, a network and a process of its own
    echo planted >/root/lab/planted
    mkdir -p /root/lab/mnt /tmp/sy && mount -t tmpfs none /root/lab/mnt && echo planted >/tmp/sy/f
    docker volume create sy-vol >/dev/null && docker network create sy-net >/dev/null
    cp /usr/bin/sleep /run/sy-planted && setsid /run/sy-planted 3600 </dev/null >/dev/null 2>&1 &
    say planted "$(ls /root/lab | tr '\n' ' ')$(docker ps -q | wc -l) $(docker volume ls -q | wc -l) $(docker network ls -q -f name=sy-net | wc -l)"
    ;;
  after)
    say containers "$(docker ps -aq | wc -l)"
    say volumes "$(docker volume ls -q | wc -l)"
    say networks "$(docker network ls --format '{{.Name}}' | sort | tr '\n' ' ')"
    say images "$(docker image ls --format '{{.Repository}}:{{.Tag}}' | sort | tr '\n' ' ')"
    say "build cache" "$(docker system df --format '{{.Type}} {{.TotalCount}}' | awk '/^Build Cache/ {print $3}')"
    say lab "$(ls -A /root/lab | wc -l) files, $(grep -c ' /root/lab' /proc/mounts) mounts"
    say tmp "$([ -e /tmp/sy ] && echo kept || echo gone)"
    say "planted process" "$(pgrep -x sy-planted >/dev/null && echo alive || echo gone)"
    say dockerd "$(sandbox-dockerd status | cut -d, -f1)"
    say pids "$(cat /var/run/docker.pid) $(cat /run/sandbox-editor.pid)"
    say editor "$(sandbox-editor status) $(gate /version)"
    say "token in the editor's log" "$(grep -c -F -f "$tok" /var/log/sandbox-editor.log)"
    ;;
  *) echo "usage: sy-check.sh before|after" >&2 ;;
esac
```

Run: `docker cp <scratch>/scripts/linux-node-check.sh switchyard-linux-1:/run/sy-check.sh && docker exec switchyard-linux-1 sh /run/sy-check.sh before`
Expected:
- `os: Ubuntu 26.04`, `ls: ls (GNU coreutils) 9.7`, `user ubuntu: gone`, `prompt: learner`
- `docker: 29.8.1 29.8.1`, `buildx: v0.37.1`, `compose: 5.5.1`
- `held: containerd.io docker-buildx-plugin docker-ce docker-ce-cli docker-compose-plugin`
- `store: [[driver-type io.containerd.snapshotter.v1]]`, `mirror: [http://mirror:5000/]`
- `iptables:` either `(nf_tables)` or `(legacy)`, for the record: `nest` chooses legacy only when the engine that runs the node left legacy rules
- `build: ok`, `pull: ok`, `web: hello`, `nat: {}`
- `token: 600 32`, `editor: running 200`, `no token: 403`, `VS Code without its gate: 403`
- `extensions: docker.docker@0.18.0 redhat.vscode-yaml@1.25.0`, `gallery: false`, `token in the editor's log: 0`
- `pids:` two numbers, then `planted: mnt planted 1 1 1`

Run: `bun <scratch>/pw/sandbox-e2e.ts reset linux Linux <scratch>/shots/linux`
Expected: `before the reset, dark workbench: vs-dark, welcome tabs: 0`, `reset took <n> s`, `after the reset, dark workbench: vs-dark, welcome tabs: 0`, `cannot reconnect: 0`, `done`. `reset-2-after` shows VS Code back in the dock, with no dialog over it.

Run: `docker exec switchyard-linux-1 sh /run/sy-check.sh after`
Expected:
- `containers: 0`, `volumes: 0`, `networks: bridge host none`
- `images: busybox:1.37 sy-check:latest`: the reset keeps the images that have a name
- `build cache: 0`, `lab: 0 files, 0 mounts`, `tmp: gone`, `planted process: gone`
- `dockerd: running`
- `pids:` dockerd's the same as before, the editor's a new one
- `editor: running 200`, `token in the editor's log: 0`

- [ ] **Step 13: Measure the image and say its size (spike L5)**

Run: `docker image ls switchyard-sandbox-linux --format '{{.Tag}} {{.Size}}'`
Expected: one line, the hash from Step 9 and the size Docker reports.

In `sandboxes/linux/profile.yaml`, end the description with the size, rounded to one decimal: `It takes about <size> GB of disk.` The description is not part of the image's hash, so the image stays as it is.

Run: `zsh <scratch>/gate.sh <scratch>/gate-l8b.log`
Expected: `gate exit: 0`.

Commit message: `sandboxes: the Linux base says how much disk it takes, as its first build measured`. A fix that Steps 11–12 needed goes in this commit too, and the message names it.

Restart the runner with the restart in Step 11, so the site gets the new description. That removes the Linux sandbox.

Run: `docker ps -a --filter label=switchyard --format '{{.Names}}'`
Expected: no `switchyard-linux-` container.

## Task 9: Rust as a layer on the base (spikes L4 and L5)

**Files:**
- Modify: `sandboxes/rust/profile.yaml` (all of it: `extends: linux`, the prepare without Neovim, the editor's extensions, the reset and ready on the base's)
- Delete: `sandboxes/rust/files/root/.config/nvim/init.lua`, `sandboxes/rust/files/etc/profile.d/switchyard.sh`
- Create: `sandboxes/rust/files/etc/profile.d/rust.sh`, `sandboxes/rust/files/etc/switchyard/motd`, `sandboxes/rust/files/usr/local/share/sandbox/vscode-rust.json`
- Test: `apps/runner/src/__tests__/profiles.test.ts`
- Scratch, not committed: `<scratch>/pw/rust-editor.ts`, `<scratch>/scripts/rust-node-check.sh`, `<scratch>/scripts/l4.sh`

**Interfaces:**
- Consumes: `extends`, the inherited settings, `LoadedProfile.parent` and `.from`, `imageTag`, and `get(m, name)` in `profiles.test.ts` (Task 1). The chain build, and the sweep that removes `switchyard-sandbox-rust:576b6f8c8afa` once the new chain is built (Task 2). The stages (Task 4). The header's `Open the editor` button and a task's `Open in the editor` (Task 6). The base (Task 8): `get` and `vsix` in `/usr/local/lib/sandbox`, which read `SANDBOX_CACHE`; `sandbox-ready`; `sandbox-reset`; `sandbox-editor status|restart`; VS Code's machine settings at `/root/.openvscode-server/data/Machine/settings.json`; `/etc/switchyard/motd`; `<scratch>/pw/sandbox-e2e.ts`.
- Produces: the `rust` profile, built as `switchyard-sandbox-rust:<hash>` from `switchyard-sandbox-linux:<hash>`. In node 1, VS Code runs rust-analyzer with the toolchain's own server (`/root/.cargo/bin/rust-analyzer`) and `clippy` as its check, CodeLLDB, and Even Better TOML. The `sy-*` graders and `/opt/sy-crates` are as before. `<scratch>/pw/rust-editor.ts` drives the editor from a Rust lesson; Task 10 reuses its helpers.

- [ ] **Step 1: Write the failing test**

In `apps/runner/src/__tests__/profiles.test.ts`, replace the test "loads the rust profile, with the grading helpers" (Task 3's name for it) with:

```ts
it("loads the rust profile as a layer on the linux base, with the grading helpers and VS Code's Rust settings", () => {
  const m = loadProfiles(findRoot(import.meta.dir))
  const r = get(m, "rust")
  const p = r.profile
  expect(p.extends).toBe("linux")
  expect(r.parent).toBe(get(m, "linux"))
  expect(r.from).toBe(imageTag(get(m, "linux")))
  // the base's, inherited
  expect(p.entrypoint).toEqual(["/usr/local/bin/sandbox-dockerd", "supervise"])
  expect(p.privileged).toBe(true)
  expect(p.volumes).toEqual(["/var/lib/docker"])
  expect(p.mirror).toBe(true)
  expect(p.editor).toEqual({ port: 8090 })
  expect(p.workdir).toBe("/root/lab")
  // its own
  expect(p.nodes).toEqual({ default: 1, max: 1 })
  expect(p.resources.memory % 512).toBe(0)
  expect(p.ready.run).toStartWith("sandbox-ready && ")
  expect(p.reset).toStartWith("sandbox-reset\n")
  expect(p.prepare).not.toMatch(/nvim|neovim/i)
  expect(r.files.map((f) => `${f.name} ${f.mode.toString(8)}`)).toEqual([
    "etc/profile.d/rust.sh 644",
    "etc/switchyard/motd 644",
    "opt/sy-crates/Cargo.lock 644",
    "opt/sy-crates/Cargo.toml 644",
    "opt/sy-crates/src/lib.rs 644",
    "root/.gdbinit 644",
    "root/.lldbinit 644",
    "usr/local/bin/sy-build 755",
    "usr/local/bin/sy-lint 755",
    "usr/local/bin/sy-run 755",
    "usr/local/bin/sy-test 755",
    "usr/local/share/sandbox/vscode-rust.json 644",
  ])
  const settings = JSON.parse(new TextDecoder().decode(r.files.find((f) => f.name === "usr/local/share/sandbox/vscode-rust.json")?.content))
  expect(settings).toMatchObject({ "rust-analyzer.server.path": "/root/.cargo/bin/rust-analyzer", "rust-analyzer.check.command": "clippy" })
  // plain sh, which is dash in the image
  for (const [name, script] of [
    ["prepare", `set -e\n${p.prepare}`],
    ["reset", p.reset ?? ""],
  ]) {
    const sh = Bun.spawnSync(["sh", "-n", "-c", script], { stdout: "pipe", stderr: "pipe" })
    expect(`${name}: ${sh.exitCode} ${sh.stderr.toString().trim()}`.trim()).toBe(`${name}: 0`)
  }
})
```

- [ ] **Step 2: Run it and see it fail**

Run: `bun run --cwd apps/runner test src/__tests__/profiles.test.ts`
Expected: FAIL, the new test only: `expect(received).toBe(expected)` with `"linux"` expected and `undefined` received, since the Rust profile still has `base: debian:trixie-slim`.

- [ ] **Step 3: Write the layer's files**

Delete `sandboxes/rust/files/root/.config/nvim/init.lua` and `sandboxes/rust/files/etc/profile.d/switchyard.sh` (with `git rm`; the `nvim` and `.config` folders go with them). The base's `switchyard.sh` sets the prompt and prints the motd.

Create `sandboxes/rust/files/etc/profile.d/rust.sh`:

```sh
# The Rust layer's shell setup: rustup's commands, Cargo's, and what cargo install adds
export PATH="$HOME/.cargo/bin:$PATH"
```

Create `sandboxes/rust/files/etc/switchyard/motd`, which replaces the base's:

```text
Switchyard sandbox: Rust 1.99.0, VS Code and Docker.
Nothing here touches your machine.
Work in /root/lab. Reset it from the app.
```

Create `sandboxes/rust/files/usr/local/share/sandbox/vscode-rust.json`, the Rust settings that `prepare` merges into the base's:

```json
{
  "rust-analyzer.server.path": "/root/.cargo/bin/rust-analyzer",
  "rust-analyzer.check.command": "clippy",
  "[rust]": { "editor.defaultFormatter": "rust-lang.rust-analyzer" },
  "[toml]": { "editor.defaultFormatter": "tamasfe.even-better-toml" }
}
```

What each setting is for:
- **`rust-analyzer.server.path`:** the extension runs the toolchain's own server, through rustup's proxy, not the copy in its VSIX. The server is then the version of the compiler.
- **`rust-analyzer.check.command`:** clippy's lints show beside rustc's errors as you save, as with Neovim.
- **The formatters:** rustfmt, through rust-analyzer, for Rust files, and Taplo, through Even Better TOML, for `Cargo.toml`.

- [ ] **Step 4: Write the profile**

Replace `sandboxes/rust/profile.yaml` with:

```yaml
name: rust
title: Rust
description: >-
  Rust 1.99.0 with rustup and Cargo, the crates the course uses, and VS Code with rust-analyzer,
  on the Linux machine with its own Docker. Nothing you build here touches your machine.
extends: linux
prepare: |
  # downloads go to this profile's folder of the runner's build cache ($SWITCHYARD_CACHE), so the
  # next build fetches only what changed; the end of prepare drops what this build did not use
  export SANDBOX_CACHE="${SWITCHYARD_CACHE:-/tmp/cache}/rust" PATH="/usr/local/lib/sandbox:$PATH" DEBIAN_FRONTEND=noninteractive
  mkdir -p "$SANDBOX_CACHE/apt/partial" "$SANDBOX_CACHE/files" /usr/local/share/sandbox && touch /tmp/build-start
  echo "Dir::Cache::archives \"$SANDBOX_CACHE/apt/\";" >/etc/apt/apt.conf.d/99-sandbox-cache
  # the Debian image's packages, from before each profile had a folder of its own in the cache.
  # Nothing else used that folder. The old shared files folder is the Docker profile's too, and
  # goes when that profile moves to a folder of its own
  [ -z "${SWITCHYARD_CACHE:-}" ] || rm -rf "$SWITCHYARD_CACHE/apt"
  echo "Updating Ubuntu's package lists"
  apt-get update -q
  echo "Installing the compilers, debuggers and libraries the course uses"
  apt-get install -y -q --no-install-recommends \
    build-essential pkg-config libssl-dev gdb lldb valgrind musl-tools ripgrep
  # bindgen loads libclang and clang's own headers, from the LLVM release Ubuntu's lldb comes from,
  # without the static libraries in libclang-dev that bindgen never loads
  llvm=$(dpkg-query -W -f '${Depends}' lldb | sed -n 's/.*lldb-\([0-9][0-9]*\).*/\1/p')
  [ -n "$llvm" ] || { echo "Could not tell which LLVM release Ubuntu's lldb is" >&2; exit 1; }
  apt-get install -y -q --no-install-recommends "libclang1-$llvm" "libclang-common-$llvm-dev"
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
    *) echo "There is no Rust sandbox for $(uname -m)" >&2; exit 1 ;;
  esac
  gh=https://github.com
  # Rust: rustup from its pinned release, then the course's toolchain with its components and the
  # musl and WASI targets. rustup checks every component against the release's manifest
  echo "Installing Rust 1.99.0 with rustup 1.29.1"
  f=$(get "https://static.rust-lang.org/rustup/archive/1.29.1/$t-unknown-linux-gnu/rustup-init" $ru)
  install -m 755 "$f" /tmp/rustup-init
  /tmp/rustup-init -y -q --no-modify-path --profile minimal --default-toolchain 1.99.0 \
    -c rustfmt -c clippy -c rust-src -c rust-analyzer -c llvm-tools -t $t-unknown-linux-musl -t wasm32-wasip2
  rm /tmp/rustup-init
  export PATH=/root/.cargo/bin:$PATH
  # rustup stays the pinned release: no command updates it on its own
  rustup set auto-self-update disable
  # one compile job per GiB of free memory, so building the tools below never runs Docker's VM
  # out of memory; this only applies while the image is built
  j=$(awk '/^MemAvailable/ { print int($2 / 1048576) }' /proc/meminfo)
  export CARGO_BUILD_JOBS=$(( j < 1 ? 1 : j > $(nproc) ? $(nproc) : j ))
  # Miri runs on nightly only: one pinned nightly, installed under the name "nightly" so that
  # `cargo +nightly miri test` works as Miri's own docs say, and its sysroot built now
  echo "Installing the nightly toolchain with Miri"
  rustup -q toolchain install --no-self-update nightly-2026-10-11 --profile minimal -c miri -c rust-src
  mv /root/.rustup/toolchains/nightly-2026-10-11-$t-unknown-linux-gnu /root/.rustup/toolchains/nightly-$t-unknown-linux-gnu
  mv /root/.rustup/update-hashes/nightly-2026-10-11-$t-unknown-linux-gnu /root/.rustup/update-hashes/nightly-$t-unknown-linux-gnu
  # Miri's sysroot is keyed on a hash that includes the times of the nightly's rust-src files. The
  # image keeps file times to the second, so their fractions go now, or the first `miri run` in a
  # node sees another hash and rebuilds the sysroot over the image's copy, which overlayfs refuses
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
    CARGO_TARGET_DIR=/tmp/cargo-install cargo install -q --locked "$crate"
  done
  rm -rf /tmp/cargo-install
  # every rustup proxy and installed tool on the PATH a check runs with, which has no login shell,
  # and the one VS Code runs with
  for b in /root/.cargo/bin/*; do ln -sf "$b" /usr/local/bin/; done
  ls /root/.cargo/bin > /usr/local/share/sandbox/cargo-bin
  rustup completions bash > /usr/share/bash-completion/completions/rustup
  rustup completions bash cargo > /usr/share/bash-completion/completions/cargo
  # the course's crates, fetched now so that builds work offline (Cargo.lock pins them)
  echo "Fetching the crates the course uses"
  cargo fetch -q --locked --manifest-path /opt/sy-crates/Cargo.toml
  # VS Code's Rust extensions, pinned: rust-analyzer's client (the server is the toolchain's),
  # CodeLLDB for the debugger, and Even Better TOML for Cargo.toml
  echo "Installing the rust-analyzer, CodeLLDB and Even Better TOML extensions"
  vsix "https://open-vsx.org/api/rust-lang/rust-analyzer/linux-$a/0.3.3073/file/rust-lang.rust-analyzer-0.3.3073@linux-$a.vsix" $ra
  vsix "$gh/vadimcn/codelldb/releases/download/v1.12.3/codelldb-linux-$a.vsix" $cl codelldb-1.12.3-linux-$a.vsix
  vsix https://open-vsx.org/api/tamasfe/even-better-toml/0.21.2/file/tamasfe.even-better-toml-0.21.2.vsix \
    f3dc44f1c551edef397a79f0f8c5db4066c6a547e210b5c3cec4400bf173b008
  rm -rf /root/.openvscode-server/data/logs
  # the Rust settings on top of the base's
  m=/root/.openvscode-server/data/Machine/settings.json
  jq -s '.[0] * .[1]' "$m" /usr/local/share/sandbox/vscode-rust.json >/tmp/settings.json
  cat /tmp/settings.json >"$m" && rm /tmp/settings.json
  mkdir -p /root/lab
  # what this build did not use leaves the cache: packages no longer in the lists, and downloads
  # it did not touch
  apt-get autoclean -q
  find "$SANDBOX_CACHE/files" -type f ! -newer /tmp/build-start -delete
  rm -rf /var/lib/apt/lists/* /etc/apt/apt.conf.d/99-sandbox-cache /tmp/build-start
  # built without the runner's cache, the downloads were in the image itself
  [ -n "${SWITCHYARD_CACHE:-}" ] || rm -rf "$SANDBOX_CACHE"
files: files/
resources: { memory: 2560 }
nodes: { default: 1, max: 1 }
ready:
  run: sandbox-ready && rustc --version | cut -d' ' -f2
  timeout: 120
reset: |
  sandbox-reset
  # the Rust layer's own: what the checks built, directory overrides (rustup override set) that
  # name folders the reset emptied, and programs installed with cargo install; the image's stay
  find /var/cache/sy-grade -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
  rustup override unset --nonexistent >/dev/null 2>&1 || true
  for b in /root/.cargo/bin/*; do grep -qx "${b##*/}" /usr/local/share/sandbox/cargo-bin || rm -f "$b"; done
  mkdir -p /root/lab
```

What the layer leaves to the base: the entrypoint, the privileges, the shell, the workdir, the ports, the volume, the Docker Hub cache, the editor and `cpus`. `memory: 2560` is today's value until spike L4 measures the node (Step 11). The reset's process sweep, `/root/lab`, `/tmp` and the editor's restart are `sandbox-reset`'s.

- [ ] **Step 5: Run the tests, check the hashes, and run the gate**

Run: `bun run --cwd apps/runner test src/__tests__/profiles.test.ts`
Expected: PASS, every test.

Run: `bun run --cwd apps/runner test`
Expected: PASS, every test.

Run: `bun -e 'const {loadProfiles}=await import(process.cwd()+"/apps/runner/src/profiles.ts");const {findRoot}=await import(process.cwd()+"/packages/kit/cli/fs.ts");for (const [n,l] of loadProfiles(findRoot(process.cwd()))) console.log(n,l.hash)'`
Expected: `docker 74764852fce3`, then `linux` with Task 8's hash, then `rust` with a hash other than `576b6f8c8afa`.

Run: `git grep -n -i -E "nvim|neovim" -- sandboxes/rust`
Expected: no output. (The base installs `neovim` as one of its everyday terminal editors; the Rust layer no longer sets one up.)

Run: `zsh <scratch>/gate.sh <scratch>/gate-l9.log`
Expected: `gate exit: 0`.

- [ ] **Step 6: Commit**

Commit message: `sandboxes: Rust becomes a layer on the Linux base, with rust-analyzer, CodeLLDB and Even Better TOML in VS Code in place of Neovim`

- [ ] **Step 7: Build the layer through the sandbox page**

Restart the runner with the restart in Global Constraints. It reads the new profile, and it removes every sandbox container, so nothing uses the old Rust image any more.
Expected: the `Listening` line.

Run: `df -h /System/Volumes/Data` and `docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' | /usr/bin/grep -E '^switchyard-sandbox-(linux|rust):'`
Expected: Task 8's `switchyard-sandbox-linux:<hash>` and the old `switchyard-sandbox-rust:576b6f8c8afa` (4.9 GB on the day this plan was written). The old image stays until the new layer is built, and the sweep removes it then; the build needs about as much space again. With less than 8Gi available, remove the old image now: `docker image rm switchyard-sandbox-rust:576b6f8c8afa`. With less than 5Gi even then, stop and tell the owner. Never free space by removing anything this plan did not make.

Run, in the background: `bun <scratch>/pw/sandbox-e2e.ts build rust Rust <scratch>/shots/rust ><scratch>/rust-e2e.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/rust-e2e.log '^(done|FAILED)' 580`, again each time it prints `timeout`. The layer's first build compiles cargo-expand, cbindgen and mini-redis, and takes up to 45 minutes.
Then: `cat <scratch>/rust-e2e.log`
Expected:
- `dark stages: Build the Rust image, in progress | Start node 1, not started`. The Linux image from Task 8 is still there, so there is no `Build the Linux image` stage.
- `dark mid-build:` and `light mid-build:`, each with more than 15 log lines.
- `ready after <n> s`, then `stages at the end:` with both stages `done`.
- A `machine:` line naming `Profile Rust`, `Memory 2560 MiB per node`, `Ports on localhost 8080–8089` and `Editor VS Code in node 1 Open Open in a new tab`.
- `new-tab link: true`, `gate: 403 200`.
- `dark workbench: vs-dark, welcome tabs: 0`, then `light workbench: vs, welcome tabs: 0`, then `done`.

Run: `grep -v -i -E "pair|code|token" <scratch>/runner.log | /usr/bin/grep -E "Pulling|Preparing|Built|ready \("`
Expected: `Preparing the Rust sandbox image`, `Built switchyard-sandbox-rust:<hash>` (the hash from Step 5), `Node 1 ready (Rust 1.99.0)`. There is no `Pulling` and no `Preparing the Linux sandbox image`.

Run: `docker image ls --format '{{.Repository}}:{{.Tag}}' | /usr/bin/grep -E '^switchyard-sandbox-(linux|rust):'`
Expected: two lines, Task 8's Linux image and the new Rust one. The sweep removed `switchyard-sandbox-rust:576b6f8c8afa`.

Run: `docker ps -a --filter ancestor=debian:trixie-slim -q`, then `docker image ls debian:trixie-slim -q`
Expected: no container. The runner pulled the image for the old Rust profile, and no profile names it now. When it is there and no container uses it, remove it: `docker image rm debian:trixie-slim`.

Read the screenshots in `<scratch>/shots/rust`: the stages and the build's log mid-build in both themes; the machine card with `Profile Rust`; the terminal with the Rust motd and `learner@node1:~$`; VS Code in the dock in the page's theme, with no Welcome tab.

- [ ] **Step 8: Check rust-analyzer from a Rust lesson**

Create `<scratch>/pw/rust-editor.ts`:

```ts
// The Rust sandbox's editor from the site. `analyzer`: on a Rust lesson, the header's Editor button
// and a task's "Open in the editor", then rust-analyzer's diagnostics and inlay hints on the lesson's
// project. `l4`: spike L4, VS Code with rust-analyzer on a tokio project while the project builds,
// and the node's memory at its peak. It never prints the pairing code or the editor's token.
//   bun <scratch>/pw/rust-editor.ts analyzer <out dir>
//   bun <scratch>/pw/rust-editor.ts l4 <out dir>
// Run it from the repo's root. Each mode copies what it runs in node 1 into the node itself: the
// lesson's setup, or <scratch>/scripts/l4.sh.
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { chromium, type FrameLocator, type Page } from "playwright"

const [mode, out] = process.argv.slice(2)
if ((mode !== "analyzer" && mode !== "l4") || !out) throw new Error("usage: rust-editor.ts analyzer|l4 <out dir>")
fs.mkdirSync(out, { recursive: true })
// read, never printed
const code = (JSON.parse(fs.readFileSync(path.join(os.homedir(), ".config/switchyard/runner.json"), "utf8")) as { token: string }).token
const secrets = [code]
/** a message with the pairing code and the editor's token taken out */
const scrub = (s: string) => secrets.reduce((t, x) => t.split(x).join("<secret>"), s)
/** what a command in node 1 printed, scrubbed */
async function node(...args: string[]) {
  const p = Bun.spawn(["docker", "exec", "switchyard-rust-1", ...args], { stdout: "pipe", stderr: "pipe" })
  const [o, e] = await Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text()])
  await p.exited
  return scrub(`${o}${e}`.trim())
}
/** a file from the Mac into node 1, at `to` */
function copyIn(from: string, to: string) {
  if (Bun.spawnSync(["docker", "cp", from, `switchyard-rust-1:${to}`]).exitCode !== 0) throw new Error(`could not copy ${path.basename(from)} into node 1`)
}
const SITE = "http://localhost:5173/"
const browser = await chromium.launch()
const ctx = await browser.newContext({ viewport: { width: 1440, height: 1000 }, colorScheme: "dark", deviceScaleFactor: 2 })
const page = await ctx.newPage()

/** VS Code in `vs` (a frame or a tab of its own), once its workbench is up: open a file through the Explorer */
async function openFile(vs: Page | FrameLocator, ...parts: string[]) {
  await vs.locator(".monaco-workbench").waitFor({ timeout: 120_000 })
  for (const p of parts) await vs.getByRole("treeitem", { name: p, exact: true }).first().click({ timeout: 60_000 })
  await vs.locator(".monaco-editor .view-lines").first().waitFor({ timeout: 60_000 })
}

/** rust-analyzer's work on the open file: its error squiggles, an inlay hint, and the Problems count */
async function analyzer(vs: Page | FrameLocator) {
  await vs.locator(".squiggly-error").first().waitFor({ timeout: 300_000 })
  const hints = await vs
    .locator(".monaco-editor .view-lines", { hasText: ": u32" })
    .first()
    .waitFor({ timeout: 120_000 })
    .then(() => true)
    .catch(() => false)
  console.log("error squiggles:", await vs.locator(".squiggly-error").count())
  console.log("inlay hints:", hints)
  console.log("problems:", await vs.locator('[id="status.problems"]').getAttribute("aria-label"))
}

try {
  // paired, on the sandbox page, until the sandbox is ready; another profile's sandbox is switched
  await page.goto(`${SITE}#/sandbox?profile=rust&nodes=1&pair=${code}`)
  const asked = page.getByRole("alertdialog", { name: "Switch the sandbox to Rust?" })
  const ready = page.getByRole("heading", { name: "Sandbox ready" })
  await asked.or(ready).first().waitFor({ timeout: 300_000 })
  if (await asked.isVisible()) await asked.getByRole("button", { name: "Switch" }).click()
  await ready.waitFor({ timeout: 300_000 })
  const href = (await page.getByRole("link", { name: "Open in a new tab" }).getAttribute("href")) ?? ""
  const token = href.match(/^http:\/\/127\.0\.0\.1:\d+\/([A-Za-z0-9_-]{32})\//)?.[1]
  if (token) secrets.push(token)
  if (mode === "analyzer") {
    // the lesson's project, as its tasks' "Prepare the sandbox for this task" makes it
    copyIn("courses/rust/modules/getting-started/shared/editor-tour.sh", "/run/editor-tour.sh")
    console.log("setup:", (await node("sh", "/run/editor-tour.sh")) || "ok")
    await page.goto(`${SITE}#/learn/rust/getting-started/the-editor`)
    await page.getByRole("button", { name: "Open the editor" }).click({ timeout: 60_000 })
    const frame = page.locator('iframe[title="VS Code"]')
    await frame.waitFor({ timeout: 60_000 })
    console.log("header button:", await page.getByRole("tab", { name: "Editor" }).getAttribute("aria-selected"), await frame.isVisible())
    await page.getByRole("button", { name: "Open in the editor" }).first().click()
    await page.waitForFunction(() => /folder=%2Froot%2Flab%2Feditor_tour|folder=\/root\/lab\/editor_tour/.test(document.querySelector('iframe[title="VS Code"]')?.getAttribute("src") ?? ""), null, { timeout: 30_000 })
    console.log("folder:", new URL((await frame.getAttribute("src")) ?? "").searchParams.get("folder"))
    const vs = page.frameLocator('iframe[title="VS Code"]')
    await openFile(vs, "src", "main.rs")
    await analyzer(vs)
    await page.screenshot({ path: `${out}/rust-4-analyzer.png`, fullPage: true })
  } else {
    copyIn(path.join(import.meta.dir, "../scripts/l4.sh"), "/run/l4.sh")
    console.log(await node("sh", "/run/l4.sh", "prepare"))
    const u = new URL(href)
    u.searchParams.set("folder", "/root/lab/l4")
    const tab = await ctx.newPage()
    await tab.goto(u.toString())
    await openFile(tab, "src", "main.rs")
    // rust-analyzer loads the project while it builds; the script samples the node until both are done
    console.log(await node("sh", "/run/l4.sh", "measure"))
    await tab.screenshot({ path: `${out}/rust-5-l4.png` })
  }
  console.log("done")
} catch (e) {
  console.log("FAILED:", scrub(e instanceof Error ? e.message : String(e)))
} finally {
  await browser.close()
}
```

Run, in the background: `bun <scratch>/pw/rust-editor.ts analyzer <scratch>/shots/rust ><scratch>/rust-editor.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/rust-editor.log '^(done|FAILED)' 580`, then `cat <scratch>/rust-editor.log`
Expected:
- `setup: ok`
- `header button: true true`: the header's button opened the dock on the Editor tab, and VS Code shows.
- `folder: /root/lab/editor_tour`
- `error squiggles:` 1 or more, `inlay hints: true`
- `problems:`, a label that counts 1 error and no warnings
- `done`

Read `rust-4-analyzer.png`: `main.rs` open in the dock's VS Code, `visits` underlined in red on line 10, and `: u32` and `w:` `h:` drawn in gray in lines 4–6.

- [ ] **Step 9: Check the node from the inside, then reset it with the editor open**

Create `<scratch>/scripts/rust-node-check.sh`:

```sh
# The Rust layer from the inside: its toolchains and tools, VS Code's Rust extensions and settings,
# Docker in the node, then what a reset left. Run it in node 1:
#   docker cp <scratch>/scripts/rust-node-check.sh switchyard-rust-1:/run/sy-check.sh
#   docker exec switchyard-rust-1 sh /run/sy-check.sh before
#   (reset from the app)
#   docker exec switchyard-rust-1 sh /run/sy-check.sh after
set -u
say() { printf '%s: %s\n' "$1" "$2"; }
case ${1:-} in
  before)
    say rustc "$(rustc --version | cut -d' ' -f2)"
    say rust-analyzer "$(rust-analyzer --version | cut -d' ' -f1-2)"
    say miri "$(cargo +nightly miri --version 2>/dev/null | cut -d' ' -f1)"
    say targets "$(rustup target list --installed | sort | tr '\n' ' ')"
    say tools "$(wasmtime --version | cut -d' ' -f2) $(cargo semver-checks --version | cut -d' ' -f2) $(cargo expand --version | cut -d' ' -f2) $(cbindgen --version | cut -d' ' -f2)"
    say mini-redis "$(command -v mini-redis-server) $(command -v mini-redis-cli)"
    say libclang "$(ls /usr/lib/llvm-*/lib/libclang-*.so.* 2>/dev/null | head -n1)"
    say "login PATH" "$(bash -lc 'command -v cargo' 2>/dev/null </dev/null)"
    say motd "$(bash -lic true 2>/dev/null </dev/null | sed 's/\x1b\[[0-9;]*m//g' | head -n1)"
    say "neovim config" "$([ -e /root/.config/nvim ] && echo there || echo gone)"
    say extensions "$(/opt/openvscode-server/bin/openvscode-server --extensions-dir /opt/vscode-extensions --list-extensions --show-versions 2>/dev/null | sort | tr '\n' ' ')"
    say settings "$(jq -r '[."rust-analyzer.check.command", ."rust-analyzer.server.path", ."workbench.startupEditor"] | join(" ")' /root/.openvscode-server/data/Machine/settings.json)"
    say docker "$(docker version -f '{{.Server.Version}}')"
    d=$(mktemp -d)
    echo hello >"$d/f"
    printf 'FROM scratch\nCOPY f /f\n' >"$d/Dockerfile"
    docker build -q -t sy-check "$d" >/dev/null && say build ok
    cargo new -q /root/lab/sy-g && say grading "$(sy-build /root/lab/sy-g)"
    say editor "$(sandbox-editor status)"
    # what the Rust reset must take away: a directory override, a program cargo install would
    # have added, and a grading copy
    cargo new -q /root/lab/pinned && (cd /root/lab/pinned && rustup override set nightly >/dev/null 2>&1)
    cp /usr/bin/true /root/.cargo/bin/sy-planted-bin
    mkdir -p /var/cache/sy-grade/sy && echo planted >/var/cache/sy-grade/sy/f
    say planted "$(rustup override list 2>/dev/null | grep -c pinned) $(ls /root/.cargo/bin | grep -c sy-planted-bin) $(ls /var/cache/sy-grade | grep -c '^sy$')"
    ;;
  after)
    say lab "$(ls -A /root/lab | wc -l)"
    say overrides "$(rustup override list 2>&1)"
    say "planted bin" "$([ -e /root/.cargo/bin/sy-planted-bin ] && echo kept || echo gone)"
    say "the image's programs" "$(ls /root/.cargo/bin | wc -l) of $(wc -l </usr/local/share/sandbox/cargo-bin)"
    say "grading copies" "$(ls -A /var/cache/sy-grade 2>/dev/null | wc -l)"
    say images "$(docker image ls --format '{{.Repository}}:{{.Tag}}' | sort | tr '\n' ' ')"
    say editor "$(sandbox-editor status)"
    ;;
  *) echo "usage: sy-check.sh before|after" >&2 ;;
esac
```

Run: `docker cp <scratch>/scripts/rust-node-check.sh switchyard-rust-1:/run/sy-check.sh && docker exec switchyard-rust-1 sh /run/sy-check.sh before`
Expected:
- `rustc: 1.99.0`, `rust-analyzer: rust-analyzer 1.99.0`, `miri: miri`
- `targets: aarch64-unknown-linux-gnu aarch64-unknown-linux-musl wasm32-wasip2` (`x86_64-…` on an Intel or AMD machine)
- `tools: 49.0.2 0.51.0 1.0.127 0.29.4`, `mini-redis: /usr/local/bin/mini-redis-server /usr/local/bin/mini-redis-cli` (`docker exec` has the image's `PATH`, which reaches Cargo's programs through their links in `/usr/local/bin`)
- `libclang:` a path under `/usr/lib/llvm-<n>/lib/`
- `login PATH: /root/.cargo/bin/cargo`, `motd: Switchyard sandbox: Rust 1.99.0, VS Code and Docker.`, `neovim config: gone`
- `extensions: docker.docker@0.18.0 redhat.vscode-yaml@1.25.0 rust-lang.rust-analyzer@0.3.3073 tamasfe.even-better-toml@0.21.2 vadimcn.vscode-lldb@1.12.3`
- `settings: clippy /root/.cargo/bin/rust-analyzer none`: the layer's settings, merged into the base's
- `docker: 29.8.1`, `build: ok`, `grading: ok`, `editor: running`, `planted: 1 1 1`

Run: `bun <scratch>/pw/sandbox-e2e.ts reset rust Rust <scratch>/shots/rust`
Expected: `before the reset, dark workbench: vs-dark, welcome tabs: 0`, `reset took <n> s` with `n` under 120, `after the reset, dark workbench: vs-dark, welcome tabs: 0`, `cannot reconnect: 0`, `done`.

Run: `docker exec switchyard-rust-1 sh /run/sy-check.sh after`
Expected:
- `lab: 0`, `overrides: no overrides`, `planted bin: gone`
- `the image's programs:` two numbers that are the same
- `grading copies: 0`, `images: sy-check:latest`, `editor: running`

- [ ] **Step 10: Measure the node's memory at its peak (spike L4)**

Create `<scratch>/scripts/l4.sh`:

```sh
# Spike L4: the memory a Rust node needs at its peak, with dockerd and VS Code up, rust-analyzer
# loading a tokio project, and the project building. In node 1, as /run/l4.sh:
#   l4.sh cap        the most memory this node can take without starving Docker's VM: what it
#                    uses now and what the VM has free, less 256 MiB, in steps of 128 MiB
#   l4.sh prepare    make the project, /root/lab/l4: the Tokio tutorial's first server
#   l4.sh measure    build it while sampling the node's memory each second, then print the peaks
#                    and the memory the profile should ask for: the peak and a quarter, in 512s
#   l4.sh one-thread rust-analyzer's first indexing on one thread, in this node only, and VS Code
#                    restarted with it, for a second measure after an OOM kill
set -u
cg=/sys/fs/cgroup
case ${1:-} in
  cap)
    used=$(cat $cg/memory.current)
    free=$(awk '/^MemAvailable:/ {print $2 * 1024}' /proc/meminfo)
    echo "cap: $(( ((used + free) / 1048576 - 256) / 128 * 128 )) MiB, of a VM with $(awk '/^MemTotal:/ {print int($2 / 1024)}' /proc/meminfo) MiB"
    ;;
  prepare)
    rm -rf /root/lab/l4
    cargo new -q /root/lab/l4 && cd /root/lab/l4 || exit 1
    printf '%s\n' 'tokio = { version = "1", features = ["full"] }' 'mini-redis = "0.4"' >>Cargo.toml
    cat >src/main.rs <<'RS'
use mini_redis::{Connection, Frame};
use tokio::net::{TcpListener, TcpStream};

#[tokio::main]
async fn main() {
    let listener = TcpListener::bind("127.0.0.1:6379").await.unwrap();
    loop {
        let (socket, _) = listener.accept().await.unwrap();
        tokio::spawn(async move { process(socket).await });
    }
}

async fn process(socket: TcpStream) {
    let mut connection = Connection::new(socket);
    if let Some(frame) = connection.read_frame().await.unwrap() {
        println!("GOT: {frame:?}");
        let response = Frame::Error("unimplemented".to_string());
        connection.write_frame(&response).await.unwrap();
    }
}
RS
    cargo generate-lockfile --offline -q && echo "prepared: /root/lab/l4"
    ;;
  measure)
    rm -f /run/l4-build.status
    max=0
    t0=$(date +%s)
    # the node's count so far, from an earlier measure in this node
    k0=$(awk '$1 == "oom_kill" {print $2}' $cg/memory.events)
    echo "limit: $(($(cat $cg/memory.max) / 1048576)) MiB"
    (cd /root/lab/l4 && cargo build --offline -q >/run/l4-build.log 2>&1; echo $? >/run/l4-build.status) &
    # until two minutes after the build, so rust-analyzer's own loading is in the sample too. What
    # the kernel swapped out at the limit still counts: it is memory the node wanted
    while [ ! -e /run/l4-build.status ] || [ $(($(date +%s) - $(stat -c %Y /run/l4-build.status))) -lt 120 ]; do
      a=$(awk '$1 == "anon" {print $2}' $cg/memory.stat)
      s=$(cat $cg/memory.swap.current 2>/dev/null || echo 0)
      [ $((a + s)) -gt "$max" ] && max=$((a + s))
      sleep 1
    done
    echo "build: $([ "$(cat /run/l4-build.status)" = 0 ] && echo ok || echo failed) in $(($(stat -c %Y /run/l4-build.status) - t0)) s"
    echo "anon peak: $((max / 1048576)) MiB, swap included"
    echo "memory.peak: $(($(cat $cg/memory.peak) / 1048576)) MiB"
    echo "oom kills: $(($(awk '$1 == "oom_kill" {print $2}' $cg/memory.events) - k0))"
    echo "memory: $(((max * 5 / 4 + 536870911) / 536870912 * 512)) MiB"
    ;;
  one-thread)
    m=/root/.openvscode-server/data/Machine/settings.json
    jq '.["rust-analyzer.cachePriming.numThreads"] = 1' $m >/run/settings.json && cat /run/settings.json >$m && rm /run/settings.json
    sandbox-editor restart >/dev/null && echo "rust-analyzer: one thread"
    ;;
  *) echo "usage: l4.sh cap|prepare|measure|one-thread" >&2 ;;
esac
```

The peak that counts is `anon`, the memory the kernel cannot give back, with what it swapped out. `memory.peak` counts the page cache too, which a build fills to any limit, so it is printed for the record only.

Run: `docker cp <scratch>/scripts/l4.sh switchyard-rust-1:/run/l4.sh && docker exec switchyard-rust-1 sh /run/l4.sh cap`
Expected: `cap: <c> MiB, of a VM with <v> MiB`. When `c` is below 2560, the node could take memory the VM's other containers need. Restart the runner with the node held to `c` before measuring:
1. `kill $(lsof -nP -iTCP:4839 -sTCP:LISTEN -t)`;
2. in the background, `bun apps/runner/src/index.ts --idle 0 --memory <c> >><scratch>/runner.log 2>&1`;
3. `python3 <scratch>/waitlog.py <scratch>/runner.log Listening 60`.

`rust-editor.ts` starts the sandbox again, and copies `l4.sh` into the new node itself.

Run, in the background: `bun <scratch>/pw/rust-editor.ts l4 <scratch>/shots/rust ><scratch>/l4.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/l4.log '^(done|FAILED)' 580`, again each time it prints `timeout`, then `cat <scratch>/l4.log`
Expected: `prepared: /root/lab/l4`, then `limit: <c> MiB` (2560 when the runner was not restarted), `build: ok in <n> s`, `anon peak: <p> MiB, swap included`, `memory.peak: <q> MiB`, `oom kills: 0`, `memory: <m> MiB`, `done`.

`rust-5-l4.png` shows VS Code on `main.rs` with no error.

Then, by the result:
- **`oom kills: 0`:** `m` is the layer's memory. When `m` is 2048 or less, delete the `resources:` line from `sandboxes/rust/profile.yaml`, and the layer takes the base's 2048. Otherwise make it `resources: { memory: <m> }`.
- **Any OOM kill:** something in the node was killed at its limit. Give rust-analyzer one thread for its first indexing, in the node only: `docker exec switchyard-rust-1 sh /run/l4.sh one-thread`, which prints `rust-analyzer: one thread`. Then run `rust-editor.ts l4` again, in the same node: `oom kills` counts only that run's.
  - With `oom kills: 0` now: add `"rust-analyzer.cachePriming.numThreads": 1` to `vscode-rust.json`, with a line about it in Step 3's list, and take `m` as above. The image's hash changes, so the next start (Task 10's verify) builds the layer again, from the cache.
  - Still killed: stop, and tell the owner the numbers. Docker Desktop's VM (`v` MiB) is too small for VS Code with rust-analyzer beside a build, and its memory is theirs to change.

When the runner was restarted with `--memory`, restart it again without it, with the restart in Global Constraints.

- [ ] **Step 11: Say the layer's size (spike L5), and commit**

Run: `docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' | /usr/bin/grep -E '^switchyard-sandbox-(linux|rust):'`
Expected: two lines. The Rust image's size counts the Linux image's layers too.

In `sandboxes/rust/profile.yaml`, end the description with both sizes, each rounded to one decimal: `It takes about <rust> GB of disk, the Linux machine's <linux> GB included.` The description and `resources` are not part of the image's hash. Only a change to `vscode-rust.json` (Step 10) builds the layer again.

Run: `bun run --cwd apps/runner test src/__tests__/profiles.test.ts`
Expected: PASS: the memory is a multiple of 512.

Run: `zsh <scratch>/gate.sh <scratch>/gate-l9b.log`
Expected: `gate exit: 0`.

Commit message: `sandboxes: the Rust layer asks for the memory its node was measured to need, and says how much disk it takes`. A fix that Steps 7–10 needed goes in this commit too, and the message names it.

Restart the runner with the restart in Global Constraints, so the site gets the new description and memory. That removes the Rust sandbox.

Run: `docker ps -a --filter label=switchyard --format '{{.Names}}'`
Expected: no `switchyard-rust-` container.

## Task 10: The Rust lessons on the new sandbox

**Files:**
- Modify, where the new capture differs: `courses/rust/modules/getting-started/what-rust-is.md`, `hello-cargo.md`, `rustup-and-toolchains.md` and `exam.yaml` (outputs that depend on the machine, and the sentences that quote them)
- Modify: `courses/rust/modules/getting-started/the-editor.md` (rewritten for VS Code; its three tasks keep their ids, folder, setup and checks)
- Modify: `courses/rust/course.yaml` (the description, `sandboxNotes`, the getting-started outcome, the editor lesson's title and objective, the debugging lesson's objective)
- Modify: `courses/rust/modules/getting-started/exam.yaml` (the editor questions)
- Modify: `courses/rust/modules/getting-started/docs-and-dependencies.md`, `guessing-game.md`, `hello-cargo.md` (their Neovim mentions)
- Scratch, not committed: `<scratch>/scripts/rust-os-capture.sh`, `<scratch>/scripts/editor-fresh.sh`, `<scratch>/pw/editor-capture.ts`

**Interfaces:**
- Consumes: the Rust sandbox of Task 9, with VS Code in node 1 and three extensions: rust-analyzer (with `clippy` on save), CodeLLDB and Even Better TOML. The base's settings from Task 8: `files.autoSave: afterDelay` and `editor.formatOnSave: true`. VS Code formats only on a save the learner asks for. The web's **Open in the editor** opens VS Code on a task's `folder` (Task 6). Two tools come from earlier tasks: `<scratch>/pw/sandbox-e2e.ts` (Task 8) starts the sandbox, and the runner's `verify` speaks protocol 3 (Task 3).
- Produces: the course's text; no code reads it. The task ids `rename-calc`, `make-visits-mutable` and `format-shapes` stay, with their checks, and so does a learner's progress on them.

The lessons were written on the Debian sandbox. Two kinds of text change: what says Neovim, and output that depends on the machine. The machine-dependent output includes sizes, inodes and BuildIDs. Ubuntu's gcc and binutils link every program, so these numbers change. Everything a task checks is graded the same way as before, and `verify` proves it on the new sandbox at the end.

- [ ] **Step 1: Start a fresh node and capture the outputs that depend on the machine**

A learner's first node starts from the image, so the sizes in the lessons must come from a fresh node.

Run: `docker ps -a --filter name=switchyard-rust- --format '{{.Names}} {{.Status}}'`
Expected: no output. Task 9 ended with a restart, so the next start is a fresh node. If a node is already there, someone is using it: wait until it is gone. Never restart the runner for this.

Run, in the background: `bun <scratch>/pw/sandbox-e2e.ts build rust Rust <scratch>/shots/rust-t10 ><scratch>/rust-t10-e2e.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/rust-t10-e2e.log '^(done|FAILED)' 580`, then `cat <scratch>/rust-t10-e2e.log`
Expected: `the Rust image was there already: no build to watch`, `ready after <n> s`, and `done`.

Create `<scratch>/scripts/rust-os-capture.sh`:

```sh
# The getting-started outputs that depend on the machine (sizes, inodes, BuildIDs, the loader's
# libraries, git and sort order), captured again in a fresh node. Each command is printed after
# "$ ", as the lessons show it.
#   docker cp <scratch>/scripts/rust-os-capture.sh switchyard-rust-1:/run/os-capture.sh
#   docker exec switchyard-rust-1 bash -l /run/os-capture.sh
set -u
run() { printf '$ %s\n' "$*"; bash -c "$*" 2>&1; }
part() { printf '\n---- %s\n' "$1"; }

part "what-rust-is: rustc alone"
rm -rf /root/lab/hello && mkdir -p /root/lab/hello && cd /root/lab/hello || exit 1
printf 'fn main() {\n    println!("Hello, world!");\n}\n' >main.rs
run rustc main.rs
run ls -l
run ./main
run file main
run ldd ./main
run rustc -O main.rs -o main-opt
run ls -l main main-opt
run strip main -o main-stripped
run ls -l main-stripped
part "what-rust-is: the tools"
run which rustc cargo rustup
run ls -li /root/.cargo/bin
run du -sh /root/.rustup /root/.cargo
run 'du -sh /root/.rustup/toolchains/*'

part "hello-cargo: a new package"
rm -rf /root/lab/hello_cargo && cd /root/lab || exit 1
run cargo new hello_cargo
cd hello_cargo || exit 1
run 'find . -path ./.git -prune -o -print | sort'
run git status --short --branch
part "hello-cargo: build, run and check"
run cargo build
run ./target/debug/hello_cargo
run 'find target -maxdepth 2 | sort'
run ls target/debug/deps
deps=$(ls -d target/debug/deps/hello_cargo-* | grep -v '\.d$')
run ls -li target/debug/hello_cargo "$deps"
run cargo run
run touch src/main.rs
run cargo run
run cargo run -- extra args
run cargo check
part "hello-cargo: release"
run cargo build --release
run ls -l target/debug/hello_cargo target/release/hello_cargo
run file -b target/release/hello_cargo
run du -sh target
run cargo clean
run ls

part "rustup-and-toolchains: WebAssembly and musl"
rm -rf /root/lab/wasm-hello && mkdir -p /root/lab/wasm-hello && cd /root/lab/wasm-hello || exit 1
printf 'fn main() {\n    println!("Hello, world!");\n}\n' >main.rs
run rustc --target wasm32-wasip2 main.rs
run ls -l
run file main.wasm
run wasmtime main.wasm
run rustc --target aarch64-unknown-linux-musl main.rs -o main-musl
run file main-musl
run ./main-musl

# what the lessons' readers would have made, gone again
rm -rf /root/lab/hello /root/lab/hello_cargo /root/lab/wasm-hello
```

Run: `docker cp <scratch>/scripts/rust-os-capture.sh switchyard-rust-1:/run/os-capture.sh && docker exec switchyard-rust-1 bash -l /run/os-capture.sh ><scratch>/rust-os-capture.txt 2>&1; cat <scratch>/rust-os-capture.txt`
Expected: six parts. Each command's output matches the lessons, except for what the machine decides:
- the sizes of `main`, `main-opt`, `main-stripped`, `hello_cargo`, the musl program, and the programs `cargo install` built in `/root/.cargo/bin`;
- inodes and BuildIDs;
- `du`'s totals, and `cargo clean`'s count and size.

Some lines stay as they are. `ldd` names `/lib/aarch64-linux-gnu/…`. `git status` says `## No commits yet on master`, because Cargo makes the repository with libgit2, and the base sets no `init.defaultBranch`. Both `find … | sort` lists keep their order.

- [ ] **Step 2: Put the new outputs in the lessons, and commit**

For each part, compare the capture with the lesson's block line by line. These are the blocks, by the lines they hold today:
- `what-rust-is.md`: 71–77, 93–94, 105–109, 121–127, 180–183, 189–208 and 276–281;
- `hello-cargo.md`: 61–63, 71–76, 112–118, 157–161, 171–185, 200–207, 217–247, 255–262 and 270–277;
- `rustup-and-toolchains.md`: 474–482 and 493–497.

When a block has a line the machine changed, replace the lines inside its fence with the capture's. Keep the fence as it is, `runnable` included, keep the block's commands, and keep each `…` trim (a trimmed line stays trimmed). Some values change on every run: the dates in `ls -l`, the times in `Finished … in 0.33s`, and the addresses `ldd` prints. Take those along with the rest of a block that changed. Never change a block for them alone.

Then change every sentence that quotes a value that changed. These are the places, by the value they quote today:
- `4.6 MB` and `4,621,248`: `what-rust-is.md` lines 4 (`summary`), 81 and 102; `exam.yaml` line 21 (`e-debug-info`);
- `672 bytes` and `332,632 bytes, … about 7%`: `what-rust-is.md` lines 130–131; `exam.yaml` line 28;
- `19.8 MB` (rustup): `what-rust-is.md` line 211;
- `1.7 GB`, `1.1 GB` and `599 MB`: `what-rust-is.md` line 284;
- `397a88a496bb12e0` and `516643`: `hello-cargo.md` lines 210–211;
- `468,888 bytes, a tenth`: `hello-cargo.md` line 266 (work out the fraction again from the two sizes);
- `54 files`, `10.0 MiB` and `5.3M`: `hello-cargo.md` line 280.

Work out every percentage and fraction again from the new numbers, and round it as the old one was.

Run, for each old value that changed: `git grep -n -F '<old value>' -- courses/rust`
Expected: no output.

Run: `bun run --cwd courses/rust check`
Expected: no errors.

Run: `zsh <scratch>/gate.sh <scratch>/gate-l10.log`
Expected: `gate exit: 0`.

Commit message: `rust: the outputs that depend on the machine, captured again on the Ubuntu sandbox`

- [ ] **Step 3: Read the sources the new lesson cites**

Run: `for u in https://rust-analyzer.github.io/book/ https://code.visualstudio.com/docs/languages/rust https://code.visualstudio.com/docs/editing/codebasics https://code.visualstudio.com/docs/editing/editingevolved https://code.visualstudio.com/docs/debugtest/debugging https://code.visualstudio.com/docs/setup/vscode-web https://code.visualstudio.com/shortcuts/keyboard-shortcuts-windows.pdf https://code.visualstudio.com/shortcuts/keyboard-shortcuts-linux.pdf https://code.visualstudio.com/shortcuts/keyboard-shortcuts-macos.pdf https://rust-analyzer.github.io/book/configuration.html https://github.com/vadimcn/codelldb/blob/master/MANUAL.md https://microsoft.github.io/language-server-protocol/; do curl -s -L -m 40 -o /dev/null -w '%{http_code} %{url_effective}\n' "$u"; done`
Expected: `200` for each. If the final URL differs from the one requested, the page moved: cite the final URL. If a page is gone (404), use the site's own navigation to find where its content went, and cite that.

Download each page into a new folder of its own under `<scratch>/sources/t10/`. Read the downloads only with Python `-I` or a text viewer. Read what the lesson quotes:
- the rust-analyzer book's introduction (the definition the lesson keeps);
- VS Code's pages on Rust, basic editing, code navigation and debugging;
- what VS Code for the Web says about the keys the browser keeps.

- [ ] **Step 4: Capture VS Code on the lesson's project**

Create `<scratch>/scripts/editor-fresh.sh`:

```sh
# a fresh /root/lab/editor_tour, as the editor lesson's tasks make it
rm -rf /root/lab/editor_tour
sh /run/editor-tour.sh
```

Create `<scratch>/pw/editor-capture.ts`:

```ts
// VS Code's own words for the editor lesson, on /root/lab/editor_tour as the lesson's tasks make
// it. It captures the Explorer, the status bar, hovers, inlay hints, the Problems panel, go to
// definition, references, rename, completion, quick fixes, the Run and Debug lenses with what they
// show, format on save and Quick Open. Each part goes under a "---- <name>" line, with the keys VS
// Code gives every command the lesson names. `linux` does all of it in a browser that says it runs
// on Linux, so VS Code shows and takes the Linux keys, and the script presses each key it prints.
// `windows` and `mac` print only the keys VS Code shows on those systems. The script never prints
// the pairing code or the editor's token.
//   bun <scratch>/pw/editor-capture.ts linux|windows|mac <out dir>
// Run it from the repo's root.
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { chromium, type Locator } from "playwright"

const UA = {
  linux: "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36",
  windows: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36",
  mac: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36",
}
const [system, out] = process.argv.slice(2) as [keyof typeof UA, string]
if (!system || !(system in UA) || !out) throw new Error("usage: editor-capture.ts linux|windows|mac <out dir>")
fs.mkdirSync(out, { recursive: true })
// read, never printed
const code = (JSON.parse(fs.readFileSync(path.join(os.homedir(), ".config/switchyard/runner.json"), "utf8")) as { token: string }).token
const secrets = [code]
/** a message with the pairing code and the editor's token taken out */
const scrub = (s: string) => secrets.reduce((t, x) => t.split(x).join("<secret>"), s)
/** one part of the capture, under its name; VS Code draws spaces as no-break spaces */
const part = (name: string, text: string) => console.log(`\n---- ${name}\n${scrub(text.replace(/ /g, " ")).trimEnd()}`)
const NODE = "switchyard-rust-1"
const PROJECT = "/root/lab/editor_tour"
const MAIN = `${PROJECT}/src/main.rs`

/** what a command in node 1 printed, scrubbed */
async function node(...args: string[]) {
  const p = Bun.spawn(["docker", "exec", NODE, ...args], { stdout: "pipe", stderr: "pipe" })
  const [o, e] = await Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text()])
  await p.exited
  return scrub(`${o}${e}`.trim())
}
/** a file from the Mac into node 1, at `to` */
function copyIn(from: string, to: string) {
  if (Bun.spawnSync(["docker", "cp", from, `${NODE}:${to}`]).exitCode !== 0) throw new Error(`could not copy ${path.basename(from)} into node 1`)
}

const browser = await chromium.launch()
const ctx = await browser.newContext({
  viewport: { width: 1440, height: 1000 },
  colorScheme: "light",
  userAgent: UA[system],
  deviceScaleFactor: 2,
  permissions: ["clipboard-read", "clipboard-write"],
})
const site = await ctx.newPage()
const vs = await ctx.newPage()
let shot = 0
/** a screenshot of VS Code, numbered in the order taken */
const snap = (name: string) => vs.screenshot({ path: `${out}/${system}-${String(++shot).padStart(2, "0")}-${name}.png` })

/** wait for something that has no event to wait on, checking twice a second */
async function until(what: string, ok: () => Promise<boolean>, seconds = 60) {
  for (let i = 0; i < seconds * 2; i++) {
    if (await ok()) return
    await vs.waitForTimeout(500)
  }
  throw new Error(`gave up waiting for ${what} after ${seconds} s`)
}
const escape = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
/** a pattern that matches exactly `s` */
const exactly = (s: string) => new RegExp(`^${escape(s)}$`)

/** the main editor of the active group (a peek view nests editors of its own inside it) */
const editor = () => vs.locator(".editor-group-container.active .editor-container .monaco-editor").first()
/** the token `text` on the first line of the editor that contains `onLine` */
const token = (onLine: string, text: string) =>
  editor().locator(".view-line", { hasText: onLine }).first().locator("span > span", { hasText: exactly(text) }).first()
/** the editor's lines as VS Code draws them, inlay hints included, numbered */
async function lines(from: number, to: number) {
  const all = await editor()
    .locator(".view-lines .view-line")
    .evaluateAll((els) =>
      els
        .map((e) => [Number.parseFloat((e as HTMLElement).style.top), e.textContent ?? ""] as const)
        .sort((a, b) => a[0] - b[0])
        .map((x) => x[1]),
    )
  return all
    .slice(from - 1, to)
    .map((l, i) => `${String(from + i).padStart(2)}  ${l}`)
    .join("\n")
}
/** the hover over `target` once it says `want`, with a screenshot of it when `shot` names one */
async function hover(target: Locator, want: RegExp, shot?: string) {
  await target.hover()
  const h = vs.locator(".monaco-hover:visible").first()
  await until(`a hover that says ${want}`, async () => want.test((await h.textContent({ timeout: 500 }).catch(() => "")) ?? ""))
  const text = await h.innerText()
  if (shot) await snap(shot)
  await vs.mouse.move(5, 500)
  await vs.keyboard.press("Escape")
  return text
}
const activeTab = async () => (await vs.locator(".tabs-container .tab.active").first().innerText()).trim()
const selection = async () => (await vs.locator('[id="status.editor.selection"]').first().innerText()).trim()
/** the Problems item's label in the status bar: "No Problems", or "Errors: 1, Warnings: 2" and the like */
const problems = async () => (await vs.locator('[id="status.problems"]').first().getAttribute("aria-label")) ?? ""

/** the Command Palette with `text` typed, which is Quick Open when `text` has no ">"; its rows */
async function palette(text: string) {
  await vs.keyboard.press("F1")
  const input = vs.locator(".quick-input-widget .quick-input-box input")
  await input.waitFor()
  await input.fill(text)
  return vs.locator(".quick-input-widget .quick-input-list .monaco-list-row")
}
/** the rows of an open quick input, label and key, once the list stops changing (file search fills it as it goes) */
async function rows(r: Locator, max: number) {
  await r
    .first()
    .waitFor({ timeout: 30_000 })
    .catch(() => {})
  let last = ""
  for (let i = 0; i < 20; i++) {
    const now = (await r.evaluateAll((els) => els.map((e) => (e as HTMLElement).innerText.replace(/\s*\n\s*/g, "  ")))).slice(0, max).join("\n")
    if (now === last) break
    last = now
    await vs.waitForTimeout(300)
  }
  return last || `(no rows) ${await vs.locator(".quick-input-widget .quick-input-message").first().innerText().catch(() => "")}`
}
/** run a command by its name in the Command Palette */
async function command(name: string) {
  const r = await palette(`>${name}`)
  await r
    .filter({ has: vs.locator(".label-name", { hasText: exactly(name) }) })
    .first()
    .click({ timeout: 30_000 })
}
/** what the active terminal shows: its rows when VS Code draws them as text, else a copy of all of it */
async function terminalText() {
  const drawn = await vs
    .locator(".terminal-wrapper.active .xterm-rows")
    .first()
    .innerText({ timeout: 1000 })
    .catch(() => "")
  if (drawn.trim()) return drawn
  await command("Terminal: Select All")
  await command("Terminal: Copy Selection")
  return vs.evaluate(() => navigator.clipboard.readText()).catch(() => "")
}

// every command the lesson names, by its name in the Command Palette
const COMMANDS = [
  "Go to File...",
  "Show All Commands",
  "Show or Focus Hover",
  "Go to Definition",
  "Go Back",
  "Go Forward",
  "Go to References",
  "Rename Symbol",
  "Trigger Suggest",
  "Quick Fix...",
  "Go to Next Problem in Files (Error, Warning, Info)",
  "View: Toggle Problems",
  "Format Document",
  "File: Save",
  "View: Toggle Terminal",
  "View: Close Editor",
  "View: Reopen Closed Editor",
  "File: New Untitled Text File",
  "Debug: Toggle Breakpoint",
  "Debug: Start Debugging",
  "Debug: Continue",
  "Debug: Step Over",
  "Debug: Step Into",
  "Debug: Stop",
]
/** each command's key as VS Code shows it beside the command */
async function keysOf() {
  const keys = new Map<string, string>()
  for (const name of COMMANDS) {
    const row = (await palette(`>${name}`)).filter({ has: vs.locator(".label-name", { hasText: exactly(name) }) }).first()
    let key = "(not in the list)"
    if (await row.waitFor({ timeout: 10_000 }).then(() => true, () => false)) {
      const kb = row.locator(".monaco-keybinding")
      key = ((await kb.count()) ? (await kb.first().textContent())?.trim() : "") || "(no key)"
    }
    keys.set(name, key)
    await vs.keyboard.press("Escape")
  }
  return keys
}
let keys = new Map<string, string>()
/** a key as VS Code shows it on Linux ("Ctrl+Alt+-", "Ctrl+K Ctrl+I"), chord by chord, as Playwright presses it */
const chords = (label: string) =>
  label.split(" ").map((chord) =>
    chord
      .split("+")
      .map((k) => ({ Ctrl: "Control", LeftArrow: "ArrowLeft", RightArrow: "ArrowRight", UpArrow: "ArrowUp", DownArrow: "ArrowDown" })[k] ?? k)
      .join("+"),
  )
/** press the key VS Code shows for a command, so every key the lesson gives is one that worked here */
async function press(name: string) {
  const label = keys.get(name)
  if (!label || label.startsWith("(")) throw new Error(`VS Code shows no key for ${name}`)
  for (const c of chords(label)) await vs.keyboard.press(c)
}

/** everything after the keys, in the lesson's order (Linux only) */
async function tour() {
  await snap("main")
  part("tab and breadcrumbs", `${await activeTab()}\n${await vs.locator(".breadcrumbs-control").first().innerText()}`)
  const items = await vs
    .locator(".statusbar-item")
    .evaluateAll((els) =>
      els.filter((e) => (e as HTMLElement).offsetParent !== null).map((e) => `${e.id} | ${(e as HTMLElement).innerText.trim()} | ${e.getAttribute("aria-label") ?? ""}`),
    )
  part("status bar (id | text | label)", items.join("\n"))
  part("main.rs as VS Code draws it", await lines(1, 12))
  part("hover on calc", await hover(token("shapes::calc", "calc"), /fn calc/))
  part("hover on total", await hover(token("let total", "total"), /total/))
  part("hover on the error", await hover(token("visits += 1", "visits"), /E0384|immutable/, "hover"))

  // the Problems panel, then the next problem after line 4
  await press("View: Toggle Problems")
  const markers = vs.locator(".markers-panel .monaco-list-row")
  await markers.first().waitFor({ timeout: 30_000 })
  part("problems", (await markers.evaluateAll((els) => els.map((e) => (e as HTMLElement).innerText.replace(/\s*\n\s*/g, "  ")))).join("\n"))
  await snap("problems")
  await press("View: Toggle Problems")
  await token("let width", "width").click()
  await press("Go to Next Problem in Files (Error, Warning, Info)")
  const marker = vs.locator(".marker-widget").first()
  await marker.waitFor({ timeout: 30_000 })
  part(`next problem, at ${await selection()}`, await marker.innerText())
  await vs.keyboard.press("Escape")

  await token("shapes::calc", "calc").click()
  await press("Go to Definition")
  await until("shapes.rs to open", async () => (await activeTab()).includes("shapes.rs"))
  part("go to definition", `${await activeTab()}: ${await selection()}`)
  await press("Go Back")
  await until("main.rs to come back", async () => (await activeTab()).includes("main.rs"))
  part("go back", `${await activeTab()}: ${await selection()}`)

  await token("shapes::calc", "calc").click()
  await press("Go to References")
  const peek = vs.locator(".peekview-widget").first()
  await peek.locator(".monaco-list-row").first().waitFor({ timeout: 60_000 })
  const refs = await peek.locator(".monaco-list-row").evaluateAll((els) => els.map((e) => (e as HTMLElement).innerText.replace(/\s*\n\s*/g, "  ")))
  part("references", `${await peek.locator(".peekview-title").first().innerText()}\n${refs.join("\n")}`)
  await snap("references")
  await vs.keyboard.press("Escape")

  await token("shapes::calc", "calc").click()
  await press("Rename Symbol")
  const box = vs.locator(".rename-box").first()
  await box.locator("input").first().waitFor({ timeout: 30_000 })
  part("rename box", `${await box.locator("input").first().inputValue()}\n${await box.innerText()}`)
  await snap("rename")
  await vs.keyboard.type("area")
  await vs.keyboard.press("Enter")
  await until("both files to be saved with area", async () => (await node("grep", "-rlw", "area", `${PROJECT}/src`)).split("\n").length === 2)
  part("after the rename", await node("grep", "-rn", "-w", "-E", "calc|area", `${PROJECT}/src`))

  // completion on a line of its own; the line comes out of the file again once VS Code has saved it
  const saved = await node("cat", MAIN)
  await token("let total", "total").click()
  await vs.keyboard.press("End")
  await vs.keyboard.press("Enter")
  await vs.keyboard.type("let big = total.")
  const suggest = vs.locator(".suggest-widget.visible .monaco-list-row")
  await suggest.first().waitFor({ timeout: 60_000 })
  part("completion after total.", await rows(suggest, 12))
  await vs.keyboard.type("pow")
  part("completion after total.pow", await rows(suggest, 6))
  const details = vs.locator(".suggest-details-container .suggest-details").first()
  if (!(await details.isVisible())) await press("Trigger Suggest")
  part("completion details", await details.innerText({ timeout: 10_000 }).catch(() => "(no details shown)"))
  await snap("completion")
  await vs.keyboard.press("Escape")
  await until("the new line to be saved", async () => (await node("grep", "-c", "let big = total.pow", MAIN)) === "1")
  await node("sed", "-i", "/let big = total.pow/d", MAIN)
  await until("main.rs to be as it was", async () => (await node("cat", MAIN)) === saved && !(await lines(1, 13)).includes("let big"))

  await token("visits += 1", "visits").click()
  await press("Quick Fix...")
  const actions = vs.locator(".action-widget").first()
  await actions.waitFor({ timeout: 30_000 })
  part(`quick fix at ${await selection()}`, await actions.innerText())
  await vs.keyboard.press("Escape")
  await token("let visits", "visits").click()
  await press("Quick Fix...")
  await actions.waitFor({ timeout: 30_000 })
  part(`quick fix at ${await selection()}`, await actions.innerText())
  await snap("quick-fix")
  await actions.locator(".monaco-list-row", { hasText: "mut" }).first().click()
  await until("main.rs to be saved with mut", async () => (await node("grep", "-c", "let mut visits", MAIN)) === "1")
  await until("the error to go", async () => !(await problems()).includes("Errors:"), 120)
  part("after the quick fix", `${await node("grep", "-n", "visits", MAIN)}\nproblems: ${await problems()}`)

  const lenses = editor().locator(".codelens-decoration")
  await lenses.first().waitFor({ timeout: 60_000 })
  part("lenses", (await lenses.allInnerTexts()).join("\n"))
  await lenses.locator("a", { hasText: /^\W*Run\W*$/ }).first().click()
  let ran = ""
  await until("the program's output in the terminal", async () => (ran = await terminalText()).includes("Visits: 1"), 180)
  part("run", ran)
  await snap("run")

  await token("visits += 1", "visits").click()
  await press("Debug: Toggle Breakpoint")
  await lenses.locator("a", { hasText: /^\W*Debug\W*$/ }).first().click()
  const variables = vs.getByRole("tree", { name: /variables/i }).first()
  const visitsRow = variables.getByRole("treeitem").filter({ hasText: /\bvisits\b/ }).first()
  await visitsRow.waitFor({ timeout: 300_000 })
  part("debug: variables at the breakpoint", await variables.innerText())
  part("debug: call stack", await vs.getByRole("tree", { name: /call stack/i }).first().innerText())
  const toolbar = await vs.locator(".debug-toolbar .action-label").evaluateAll((els) => els.map((e) => e.getAttribute("aria-label") ?? e.getAttribute("title") ?? ""))
  part("debug: toolbar", toolbar.join("\n"))
  await snap("debug")
  await press("Debug: Step Over")
  await until("visits to be 1", async () => /\b1$/.test((await visitsRow.innerText()).trim()))
  part("debug: variables after a step", await variables.innerText())
  await press("Debug: Continue")
  await until("the debug session to end", async () => !(await vs.locator(".debug-toolbar").isVisible()))
  part("debug console", (await vs.locator(".repl .monaco-list-row").allInnerTexts()).slice(-15).join("\n"))
  await token("visits += 1", "visits").click()
  await press("Debug: Toggle Breakpoint")

  part("quick open: shapes", await rows(await palette("shapes"), 6))
  await vs.keyboard.press("Enter")
  await until("shapes.rs to open", async () => (await activeTab()).includes("shapes.rs"))
  part("shapes.rs before the save", await lines(1, 4))
  await editor().click()
  await press("File: Save")
  await until("shapes.rs to be formatted", async () => (await node("grep", "-c", "^pub fn area(w: u32, h: u32) -> u32 {$", `${PROJECT}/src/shapes.rs`)) === "1")
  part("shapes.rs after the save", await node("cat", `${PROJECT}/src/shapes.rs`))
  await snap("format")

  part("quick open after a build: editor_tour", await rows(await palette("editor_tour"), 10))
  await vs.keyboard.press("Escape")
  part("command palette: format", await rows(await palette(">format"), 8))
  await vs.keyboard.press("Escape")
  part("quick open: main.rs", await rows(await palette("main.rs"), 4))
  await vs.keyboard.press("Enter")
  await until("main.rs to open", async () => (await activeTab()).includes("main.rs"))
  part("quick open: @ in main.rs", await rows(await palette("@"), 8))
  await vs.keyboard.press("Escape")
}

try {
  // paired on the sandbox page, then VS Code in a tab of its own on the lesson's project
  await site.goto(`http://localhost:5173/#/sandbox?profile=rust&nodes=1&pair=${code}`)
  const asked = site.getByRole("alertdialog", { name: "Switch the sandbox to Rust?" })
  const ready = site.getByRole("heading", { name: "Sandbox ready" })
  await asked.or(ready).first().waitFor({ timeout: 300_000 })
  if (await asked.isVisible()) await asked.getByRole("button", { name: "Switch" }).click()
  await ready.waitFor({ timeout: 300_000 })
  const href = (await site.getByRole("link", { name: "Open in a new tab" }).getAttribute("href")) ?? ""
  const token = href.match(/^http:\/\/127\.0\.0\.1:\d+\/([A-Za-z0-9_-]{32})\//)?.[1]
  if (!token) throw new Error("the sandbox page has no editor link")
  secrets.push(token)
  copyIn("courses/rust/modules/getting-started/shared/editor-tour.sh", "/run/editor-tour.sh")
  copyIn(path.join(import.meta.dir, "../scripts/editor-fresh.sh"), "/run/editor-fresh.sh")
  await node("sh", "/run/editor-fresh.sh")
  if (system === "linux") {
    const server = "/opt/openvscode-server/bin/openvscode-server"
    part(
      "versions",
      [
        await node("rust-analyzer", "--version"),
        await node(server, "--version"),
        await node(server, "--extensions-dir", "/opt/vscode-extensions", "--list-extensions", "--show-versions"),
      ].join("\n"),
    )
  }
  const u = new URL(href)
  u.searchParams.set("folder", PROJECT)
  await vs.goto(u.toString())
  await vs.locator(".monaco-workbench").waitFor({ timeout: 120_000 })
  await vs.getByRole("treeitem", { name: "src", exact: true }).first().click({ timeout: 60_000 })
  await vs.getByRole("treeitem", { name: "main.rs", exact: true }).first().waitFor({ timeout: 30_000 })
  if (system === "linux") {
    const tree = await vs
      .locator(".explorer-folders-view .monaco-list-row")
      .evaluateAll((els) => els.map((e) => `${"  ".repeat(Number(e.getAttribute("aria-level") ?? 1) - 1)}${(e as HTMLElement).innerText.trim()}`))
    part("explorer", `${await vs.locator(".pane-header", { hasText: /editor_tour/i }).first().innerText()}\n${tree.join("\n")}`)
  }
  await vs.getByRole("treeitem", { name: "main.rs", exact: true }).first().click()
  // rust-analyzer has loaded the project and rustc has checked it
  await editor().locator(".squiggly-error").first().waitFor({ timeout: 300_000 })
  await token("let width", "width").click()
  keys = await keysOf()
  part(`keys (${system})`, [...keys].map(([k, v]) => `${k}: ${v}`).join("\n"))
  if (system === "linux") await tour()
  console.log("\ndone")
} catch (e) {
  console.log("FAILED:", scrub(e instanceof Error ? e.message : String(e)))
  await snap("failed").catch(() => {})
} finally {
  // the project as the lesson's tasks find it
  await node("sh", "/run/editor-fresh.sh")
  await browser.close()
}
```

Run, in the background: `bun <scratch>/pw/editor-capture.ts linux <scratch>/shots/editor ><scratch>/editor-linux.txt 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/editor-linux.txt '^(done|FAILED)' 580`. Run it again each time it prints `timeout`, then `cat <scratch>/editor-linux.txt`.
Expected, part by part:
- `versions`: `rust-analyzer 1.99.0 (…)`, then `1.109.5` with its commit, then the five extensions of Task 9.
- `explorer`: the folder's header, then `src` with `main.rs` and `shapes.rs` under it, then `.gitignore`, `Cargo.lock` and `Cargo.toml`. `target` appears too once rust-analyzer's first check has made it. There is no `.git`, because VS Code hides it.
- `keys (linux)`: a key for every command except those VS Code has none for, and no `(not in the list)`. A name that is not in the list means VS Code 1.109 names that command differently. Find its name with `F1` in VS Code, put that name in `COMMANDS`, and run again.
- `status bar`, items from left to right: the selection (`Ln …, Col …`), the indentation, the encoding, the line endings, the language (`Rust`), rust-analyzer's own item, and the problems item, whose label starts `Errors: 1`.
- `main.rs as VS Code draws it`: the file, with the hints `: u32` and `: i32` and the parameter names `w:` and `h:` drawn into lines 4–9.
- `hover on calc`: the function's signature and its `///` text.
- `hover on total`: `let total: u32`.
- `hover on the error`: rustc's E0384 message, with the places it points to.
- `problems`: the E0384 error and the lines its message points to.
- `next problem, at Ln 10, …`: the same message, in a widget under the line.
- `go to definition`: `shapes.rs: Ln 2, Col 8`.
- `go back`: `main.rs` and the place it left.
- `references`: two references, one in each file.
- `rename box`: `calc`. Then `after the rename`: `area` in both files, and `calc` nowhere.
- `completion after total.`: `u32`'s methods. `completion after total.pow`: `pow` first.
- The two quick-fix parts: the first is on line 10, with no action that adds `mut`; the second is on line 9, with an action that adds it. `after the quick fix`: `let mut visits` on line 9, and a label with no `Errors:`.
- `lenses`: `Run` and `Debug` above `fn main()`.
- `run`: the `cargo run` that rust-analyzer started, Cargo's lines, then `The area is 1500 square pixels.` and `Visits: 1`.
- `debug: variables at the breakpoint`: `width`, `height`, `total` and `visits`, each with its value; `visits` is 0.
- `debug: call stack`: `main` in `main.rs`.
- `debug: toolbar`: Continue, Step Over, Step Into, Step Out, Restart and Stop, each with its key.
- `debug: variables after a step`: `visits` is 1.
- `shapes.rs before the save`: the two badly laid out lines.
- `shapes.rs after the save`: `pub fn area(w: u32, h: u32) -> u32 {`, `    w * h`, `}`.
- `quick open after a build: editor_tour`: no match, although `target/debug/editor_tour` exists.
- `quick open: @ in main.rs`: `shapes` and `main`.
- Then `done`.

Read every screenshot in `<scratch>/shots/editor`. A part that fails names what it waited for. Open the last screenshot, find the element in it, and change the selector, never the step. Either way, the script leaves the project fresh at the end.

Run, one after the other, in the background: `bun <scratch>/pw/editor-capture.ts windows <scratch>/shots/editor ><scratch>/editor-windows.txt 2>&1`, then the same with `mac` into `<scratch>/editor-mac.txt`. Wait for each one as above, then `cat` it.
Expected:
- `keys (windows)`: the same commands with Windows keys. Where Windows and Linux differ, the Windows key appears here, for example Go Back and Format Document.
- `keys (mac)`: the same commands with the keys VS Code shows on a Mac, such as `⌘P` and `⌃-`.
- `done` after each.

- [ ] **Step 5: Rewrite the editor lesson**

Replace `courses/rust/modules/getting-started/the-editor.md` with a lesson in the order below. Each block that shows VS Code is a part of `<scratch>/editor-linux.txt`, exactly as printed. Cut a part with `…` only where it has lines the lesson does not explain. Each key is the one the `keys` parts show. The first time a section names a key, give the Windows and Linux key, with the Mac key in parentheses. Where Windows and Linux differ, give all three. The prose explains each line of each block, as the lesson does today for Neovim's screens. A `[[…]]` inside a captured block fails `check`. Cut that line from the block; never fake it. Fence a session the learner runs as ```` ```console runnable ```` and a block typed whole as ```` ```sh runnable ````, as `docs/authoring.md` says; a block of VS Code's screen has no `runnable`, as there is nothing in it to type.

The frontmatter, as it is to be:

```yaml
---
id: the-editor
title: VS Code and rust-analyzer
summary: "The course's editor is VS Code, with rust-analyzer as its language server. Work on a small package with one error in it. Find your way around the window, and read diagnostics, hovers and inlay hints. Jump to a definition and back, list references, rename a function across files and complete a method call. Fix the error with a quick fix, run and debug the program from the editor, and format a file with rustfmt when you save it."
minutes: 45
objectives:
  - Find your way around VS Code: the Explorer, Quick Open, the Command Palette, the status bar and the Problems panel
  - Read diagnostics, hovers and inlay hints, and fix an error with a quick fix
  - Jump to a definition and back, list references, rename a function across files and complete a method call
  - Run and debug a program from the editor, and format a file with rustfmt when you save it
sources:
  - title: rust-analyzer, Introduction
    url: https://rust-analyzer.github.io/book/
  - title: VS Code docs, Rust in Visual Studio Code
    url: https://code.visualstudio.com/docs/languages/rust
  - title: VS Code docs, Basic Editing
    url: https://code.visualstudio.com/docs/editing/codebasics
  - title: VS Code docs, Code Navigation
    url: https://code.visualstudio.com/docs/editing/editingevolved
  - title: VS Code docs, Debugging
    url: https://code.visualstudio.com/docs/debugtest/debugging
  - title: VS Code docs, VS Code for the Web
    url: https://code.visualstudio.com/docs/setup/vscode-web
resources:
  - title: VS Code keyboard shortcuts for Windows
    url: https://code.visualstudio.com/shortcuts/keyboard-shortcuts-windows.pdf
    kind: reference
    note: Every default key on one page. The course's VS Code runs in a browser, which keeps a few keys for itself (this lesson's last section).
  - title: VS Code keyboard shortcuts for Linux
    url: https://code.visualstudio.com/shortcuts/keyboard-shortcuts-linux.pdf
    kind: reference
    note: The same page for Linux, where a few keys differ.
  - title: VS Code keyboard shortcuts for macOS
    url: https://code.visualstudio.com/shortcuts/keyboard-shortcuts-macos.pdf
    kind: reference
    note: The same page for a Mac.
  - title: rust-analyzer, Configuration
    url: https://rust-analyzer.github.io/book/configuration.html
    kind: reference
    note: Every setting, such as `check.command`, which the course sets to `clippy`.
  - title: CodeLLDB, User's Manual
    url: https://github.com/vadimcn/codelldb/blob/master/MANUAL.md
    kind: reference
    note: The debugger behind the Debug lens, its launch settings and its commands.
  - title: Language Server Protocol
    url: https://microsoft.github.io/language-server-protocol/
    kind: spec
    note: The protocol VS Code and rust-analyzer speak to each other.
---
```

Where Step 3 ended on a different URL, use that one.

The sections:

1. **`## An editor that knows Rust`.**
   - Opening: the lessons so far used the terminal and `nano`; from here on, most code is written in VS Code.
   - Keep the rust-analyzer manual's definition of itself and the paragraph on language servers, with VS Code in place of Neovim. VS Code's client is the rust-analyzer extension, and the server it runs is the toolchain's, built from the same commit as the compiler.
   - A `console runnable` block with `rust-analyzer --version` and `/opt/openvscode-server/bin/openvscode-server --version`, from `versions`.
   - Where VS Code is:
     - the Editor tab of the sandbox panel;
     - the **Editor** button in the header;
     - a task's **Open in the editor**, which opens VS Code on the task's folder;
     - **Open in a new tab**, which opens the same VS Code in a browser tab of its own.
   - VS Code runs in node 1, not on your machine. Its terminal (`` Ctrl+` ``) is a shell in the sandbox, like the Terminal tab.
   - The extensions, from `versions`: rust-analyzer; CodeLLDB for debugging; Even Better TOML for `Cargo.toml`; and YAML and Docker, which every sandbox has.
2. **`## The project for this lesson`.** Today's `sh runnable` block and the paragraph after it, unchanged.
3. **`## The window`.**
   - `explorer`: the Explorer lists the folder (its name is in the header) and what is in it. `.git` is hidden. Click `src`, then `main.rs`.
   - `tab and breadcrumbs`: the tab, and the path above the code.
   - `status bar`: each item from left to right, what it says, and what clicking it does.
   - A dot on a tab means unsaved changes. VS Code saves a changed file by itself a second after you stop typing (`files.autoSave`), so a task's **Check** reads what you typed.
4. **`## Diagnostics`.**
   - The red underline under `visits` on line 10.
   - `hover on the error`: rustc's message, as the hover shows it: the code, `rustc` as the source, and the places it points to. Lesson 5 reads messages like it part by part.
   - `problems`: the Problems panel, one row per diagnostic. The error count in the status bar opens it, and so does its key.
   - `next problem, at …` and its key.
   - When diagnostics arrive: rust-analyzer's own checks follow every key you type. rustc's and Clippy's run when the file is saved (the course sets `rust-analyzer.check.command` to `clippy`).
5. **`## Hover and inlay hints`.**
   - `main.rs as VS Code draws it`: the gray `: u32` and `: i32` after names, and `w:` and `h:` in the call, are inlay hints. They are not in the file.
   - `hover on calc`: the signature and the doc comment from `shapes.rs`. Then `hover on total`.
   - The quizzes `inlay-hint` and `why-u32` close the section.
6. **`## Go to definition and back`.**
   - `go to definition`: `F12` on `calc` opens `shapes.rs` at the function, and `Ctrl`+click does the same.
   - `go back`: Go Back's key steps back through every jump, across files.
7. **`## Every use of a name`.** `references`: Go to References opens a peek view, with one row per use, its file and its line. `Escape` closes it.
8. **`## Rename`.** `rename box`, then `after the rename`.
   - `F2` asks rust-analyzer for every use of that one item, and changes them in every file.
   - Find and Replace would also change the text inside other words, and in other items with the same name.
9. **`## Completion`.**
   - `completion after total.` and `completion after total.pow`: the list after a `.` shows the methods of the value's type, here `u32`'s. Typing narrows it.
   - `completion details` shows the selected method's documentation.
   - `Tab` or `Enter` takes an entry; `Escape` closes the list.
10. **`## Quick fixes`.**
    - The two `quick fix at …` parts: rustc attaches its fix to the place it changes, the declaration on line 9, so `Ctrl+.` offers the fix there. Then `after the quick fix`.
    - The quiz `fix-where` closes the section.
    - If the line-10 part does list an action that adds `mut`, rewrite `fix-where` and the first hint of `make-visits-mutable` around what the two lists show.
11. **`## Run and debug`.**
    - `lenses`: rust-analyzer's **Run** and **Debug** above `fn main()`.
    - `run`: the command the lens runs, and the program's output, in a VS Code terminal.
    - A breakpoint: `F9`, or a click left of the line number. Then **Debug**, in this order: `debug: variables at the breakpoint`, `debug: call stack`, `debug: toolbar`, a step over, `debug: variables after a step`, Continue, `debug console`.
    - CodeLLDB is the debugger behind the lens. [[tooling]] debugs in the terminal too.
12. **`## Format on save`.**
    - `shapes.rs before the save` and `shapes.rs after the save`: a save you ask for (`Ctrl+S`, `Cmd+S` on a Mac) runs rustfmt through rust-analyzer before it writes the file. Format Document's key formats without saving.
    - The automatic save a second after you type never formats, so it never rearranges a line you are still writing.
    - The quiz `format-on-save` closes the section.
13. **`## Quick Open and the Command Palette`.**
    - `quick open: shapes`: Quick Open's key and part of a name open a file.
    - `quick open after a build`: Quick Open lists nothing in `target/`, which the package's `.gitignore` names, so it misses `target/debug/editor_tour`, the program the Run lens built.
    - `quick open: @ in main.rs`: `@` lists the items in the current file.
    - `>` turns Quick Open into the Command Palette (`command palette: format`), which lists every command with its key.
    - A table of the keys the lesson uses: one row per command, with columns Windows, Linux and Mac (`keys (windows)`, `keys (linux)`, `keys (mac)`).
14. **`## Keys the browser keeps`.**
    - Quote what VS Code for the Web's page says about the keys the browser keeps.
    - For each command in the table whose key is one of them, say what to use instead: the × on a tab, the menu, or the Command Palette.

The quizzes, as they are to be:

````markdown
```quiz
id: inlay-hint
question: "VS Code shows `let width: u32 = 30;` with `: u32` in gray. What does that line say in the file?"
options:
  - text: "`let width = 30;`"
    correct: true
  - text: "`let width: u32 = 30;`"
    why: "The gray `: u32` is an inlay hint, rust-analyzer's note of the type rustc inferred; `grep` shows the file has no type there."
  - text: Nothing yet, the line has not been saved
    why: "Hints have nothing to do with saving; a file with unsaved changes has a dot on its tab."
explain: The editor draws inlay hints, and they are never written to the file.
```

```quiz
id: why-u32
question: "Why is `width` a `u32` while `visits` is an `i32`?"
options:
  - text: "`width` is passed to `calc`, whose parameter is a `u32`; nothing says what `visits` is, so it gets the default integer type, `i32`"
    correct: true
  - text: The editor picks a type for each variable
    why: rust-analyzer shows the type rustc infers; it picks nothing.
  - text: "`30` is too big for an `i32`"
    why: An `i32` holds numbers up to 2,147,483,647.
explain: rustc infers a type from how a value is used. An integer that nothing constrains falls back to `i32`.
```

```quiz
id: fix-where
question: "With the cursor on `visits` in line 10, `Ctrl+.` offers no fix that adds `mut`. Why?"
options:
  - text: The fix changes line 9, where `visits` is declared, and `Ctrl+.` lists the actions for the place the cursor is in
    correct: true
  - text: rust-analyzer cannot fix error E0384
    why: It can; on line 9 the fix is in the list.
  - text: The file has to be saved first
    why: VS Code saved the file by itself a second after the last change. What the list offers depends on where the cursor is.
explain: "The hover over the underline on line 10 names the places rustc's message points to, line 9 among them, and the Problems panel lists them under the error."
```

```quiz
id: format-on-save
question: "You typed a line in `shapes.rs` and stopped. A second later VS Code saved the file by itself. Did rustfmt format it?"
options:
  - text: "No: VS Code formats a file when you save it yourself, with `Ctrl+S` (`Cmd+S` on a Mac)"
    correct: true
  - text: "Yes: every save formats a Rust file"
    why: "The automatic save keeps the file as you left it, so it never rearranges a line you are still writing."
  - text: "No: VS Code never formats Rust code"
    why: "A save you ask for formats it with rustfmt, through rust-analyzer, and so does Format Document."
explain: "The setting is `editor.formatOnSave`. VS Code applies it to the saves you ask for, never to the one after a delay."
```

```mistakes Common mistakes
- **Expecting the automatic save to format.** It writes the file as it is. `Ctrl+S` (`Cmd+S` on a Mac) formats the file, then saves it.
- **Pressing `Ctrl+W` (`Cmd+W` on a Mac) to close a file.** The browser closes its own tab, and VS Code with it. Close a file with the × on its tab.
- **Renaming with Find and Replace.** It changes the name inside other words, and in other items with the same name. `F2` renames the one item, everywhere.
- **Looking for the fix on the error's line.** rustc attaches a fix to the place it changes, often another line. The hover and the Problems panel list those places, and `Ctrl+.` there offers the fix.
- **Waiting on an underline that is out of date.** rustc's and Clippy's diagnostics come a moment after the file is saved, and VS Code saves it a second after you stop typing.
```
````

The practice section, as it is to be. Each task keeps its `id`, `folder`, `setup` and `checks` exactly as they are today. What changes: the title of `make-visits-mutable` (VS Code calls a code action a quick fix), the goals of `make-visits-mutable` and `format-shapes`, the hints, and the comments in the solutions.

````markdown
## Practice

Each task has an **Open in the editor** button, which opens VS Code on `/root/lab/editor_tour`.

```task
id: rename-calc
title: Rename a function
goal: |
  In `/root/lab/editor_tour`, rename the function `calc` in `src/shapes.rs` to `area` with rust-analyzer's rename, so that its call in `src/main.rs` changes with it.
hints:
  - "Click `calc`, in either file, and press `F2`."
  - "Type `area` over the selected name and press `Enter`: rust-analyzer changes both files, and VS Code saves them a second later."
folder: /root/lab/editor_tour
setup: |
  @include shared/editor-tour.sh
checks:
  - name: No calc is left in the code
    run: grep -rlw calc /root/lab/editor_tour/src 2>&1 || echo none
    expect: none
  - name: shapes.rs defines area
    run: grep -c 'pub fn area' /root/lab/editor_tour/src/shapes.rs
    expect: "1"
  - name: main.rs calls shapes::area
    run: grep -c 'shapes::area(' /root/lab/editor_tour/src/main.rs
    expect: "1"
solution: |
  # In the editor: click calc, F2, type area, Enter.
  # The same change from the terminal:
  cd /root/lab/editor_tour
  sed -i 's/\bcalc\b/area/' src/shapes.rs src/main.rs
```

```task
id: make-visits-mutable
title: Fix the error with a quick fix
goal: |
  `/root/lab/editor_tour` does not build: `visits` is assigned twice but is not mutable. Fix it with the quick fix rust-analyzer offers, so that the program prints both of its lines.
hints:
  - "The fix is offered on line 9, where `visits` is declared: click `visits` there and press `Ctrl+.` (`Cmd+.` on a Mac)."
  - "Pick the fix that adds `mut` to the declaration, with the mouse or with the arrow keys and `Enter`."
folder: /root/lab/editor_tour
setup: |
  @include shared/editor-tour.sh
checks:
  - name: visits is declared mutable
    run: grep -c 'let mut visits' /root/lab/editor_tour/src/main.rs
    expect: "1"
  - name: The program builds and prints both lines
    run: sy-run /root/lab/editor_tour
    expect: |
      The area is 1500 square pixels.
      Visits: 1
solution: |
  # In the editor: click visits in line 9, Ctrl+., the fix that adds mut.
  # The same change from the terminal:
  cd /root/lab/editor_tour
  sed -i 's/let visits/let mut visits/' src/main.rs
  cargo run
```

```task
id: format-shapes
title: Format on save
goal: |
  Format the code in `/root/lab/editor_tour` the way rustfmt does: open `src/shapes.rs` in the editor and save it with `Ctrl+S` (`Cmd+S` on a Mac).
hints:
  - "`Ctrl+P` (`Cmd+P` on a Mac), then type `shapes` and press `Enter`, opens the file."
  - "`Ctrl+S` formats and saves: the function's last line becomes a lone `}`. The save VS Code makes by itself a second after you type does not format."
folder: /root/lab/editor_tour
setup: |
  @include shared/editor-tour.sh
checks:
  - name: The function in shapes.rs is laid out as rustfmt does it
    run: |
      grep -c -E '^pub fn (calc|area)\(w: u32, h: u32\) -> u32 \{$' /root/lab/editor_tour/src/shapes.rs
    expect: "1"
  - name: cargo fmt --check finds nothing to change in the package
    run: |
      cd /root/lab/editor_tour 2>/dev/null || { echo "no /root/lab/editor_tour"; exit 0; }
      export RUSTUP_AUTO_INSTALL=0
      cargo fmt --check >/dev/null 2>&1 && echo formatted || cargo fmt --check 2>&1 | head -n 8
    expect: formatted
solution: |
  # In the editor: open src/shapes.rs, then Ctrl+S.
  # The same from the terminal, for every file in the package:
  cd /root/lab/editor_tour
  cargo fmt
```
````

Before replacing the tasks, check this practice section against today's, field by field: `id`, `folder`, `setup` and every `checks` entry must be the same, character for character. If one differs, keep today's.

The `command` question `save-and-format` goes; the quiz `format-on-save` replaces it. Keep the lesson's module references, all to modules that exist: `[[modules-and-crates]]`, `[[common-concepts]]`, `[[enums-and-patterns]]` and `[[tooling]]`, as today.

Run: `git grep -n -i -E 'neovim|nvim|<Space>|:w\b|\bgr[anr]\b|minifiles|init\.lua' -- courses/rust/modules/getting-started/the-editor.md`
Expected: no output.

Run: `bun run --cwd courses/rust check`
Expected: no errors.

- [ ] **Step 6: Say VS Code everywhere else the course said Neovim**

In `courses/rust/course.yaml`:
- the description: `in Neovim with rust-analyzer in a private sandbox` becomes `in VS Code with rust-analyzer in a private sandbox`;
- `sandboxNotes`: `Neovim in the Editor tab` becomes `VS Code in the Editor tab`;
- the getting-started `outcome`: `and work in Neovim with rust-analyzer.` becomes `and work in VS Code with rust-analyzer.`;
- the lesson `the-editor` gets `title: "VS Code and rust-analyzer"` and this objective: `"Use VS Code with rust-analyzer in the sandbox: the Explorer, Quick Open and the Command Palette, diagnostics and the Problems panel, hovers and inlay hints, go to definition, references, rename, completion, quick fixes, the Run and Debug lenses, and format on save."`;
- the lesson `debugging` gets this objective: `"Debug with rust-gdb and rust-lldb in the terminal, and with CodeLLDB in VS Code: breakpoints, stepping, inspecting variables and backtraces."`.

In the lessons:
- `docs-and-dependencies.md` line 51: `their **Open in the editor** opens Neovim there.` becomes `their **Open in the editor** opens VS Code there.`;
- `docs-and-dependencies.md` line 642: ``In Neovim, `K` on a name shows the same documentation, read from the source (lesson 4).`` becomes `In VS Code, pointing at a name shows the same documentation, read from the source (lesson 4).`;
- `guessing-game.md` line 43: ``opens Neovim in `/root/lab/guessing_game` `` becomes ``opens VS Code on `/root/lab/guessing_game` ``;
- `hello-cargo.md` line 497, the hint: `The next lesson's Neovim works too.` becomes `The next lesson's VS Code works too.`.

In `courses/rust/modules/getting-started/exam.yaml`, replace six questions with these, in the same place: `e-jump-back`, `e-rename`, `e-autosave`, `e-space-w`, `e-whole-diagnostic` and `e-picker-gitignore`. No other file names their ids.

```yaml
  - id: e-jump-back
    question: "`F12` on a function's name opened another file at the function. What takes you back to where you were?"
    options:
      - text: "Go Back, which steps back through every place you jumped from, across files"
        correct: true
      - "Undo, `Ctrl+Z`"
      - "Closing the file's tab"
      - "`F12` again"
    explain: "Go Back is in the **Go** menu and has a key of its own (lesson 4). Undo takes back a change to the text, and `F12` on the definition stays where it is."

  - id: e-rename
    question: "Why rename a function with `F2` rather than with Find and Replace?"
    options:
      - text: rust-analyzer changes that one function and every use of it, in every file
        correct: true
      - It is the only way to change a name in a Rust file
      - It also renames the file the function is in
      - Find and Replace cannot change the function's definition
    explain: "Find and Replace changes the text wherever it appears: inside other words too, in other items with the same name, and only in the file you are in."

  - id: e-autosave
    question: "You changed a file in VS Code, never pressed `Ctrl+S`, and a few seconds later clicked a task's **Check** button. What did the check read?"
    options:
      - text: "Your change: VS Code saves a changed file by itself a second after you stop typing"
        correct: true
      - The file as it was before your change
      - "Nothing: a check fails while a file has unsaved changes"
      - Your change, formatted with rustfmt
    explain: "These saves do not format. `Ctrl+S` (`Cmd+S` on a Mac) formats a Rust file with rustfmt, through rust-analyzer, before it saves it."

  - id: e-browser-keys
    question: "On Windows or Linux, you press `Ctrl+W` in the course's VS Code to close a file. What happens?"
    options:
      - text: "The browser closes its own tab: it keeps `Ctrl+W` for itself, and the page never sees it"
        correct: true
      - VS Code closes the file
      - VS Code closes every file
      - Nothing happens
    explain: "The browser keeps `Ctrl+T` and `Ctrl+N` the same way, and `Cmd+W` on a Mac. Close a file with the × on its tab."

  - id: e-whole-diagnostic
    question: "A line of your code has a red underline. Where does VS Code show rustc's whole message for it?"
    options:
      - text: "In the hover when you point at the underline, and in the Problems panel"
        correct: true
      - "Only in the terminal, after the next `cargo build`"
      - "In the status bar, in full"
      - "Nowhere: the underline is all there is until you build"
    explain: "The hover has the whole message, its error code and the places it points to, with the quick fixes under it. The Problems panel lists every diagnostic in the project, one per row; the error count in the status bar opens it."

  - id: e-picker-gitignore
    question: "Quick Open (`Ctrl+P`) finds the project's files, but nothing in `target/`. Why?"
    options:
      - text: "Quick Open leaves out what `.gitignore` names, and the `.gitignore` that `cargo new` wrote names `/target`"
        correct: true
      - "`target/` is empty until the first build"
      - "Quick Open lists only `.rs` files"
      - VS Code cannot open files Cargo wrote
    explain: "Typing part of a name narrows the list. `@` in Quick Open lists the items in the current file, and `>` turns it into the Command Palette."
```

In `e-doc-search`, change the last sentence of `explain`. ``In Neovim, `K` on a name shows the same documentation.`` becomes `In VS Code, pointing at a name shows the same documentation.`

If Step 4's capture found keys or behavior other than these questions say, change the question to match the capture. For example, Quick Open might list files in `target/`.

Run: `git grep -n -i -E 'neovim|nvim|termdebug|<Space>' -- courses/rust`
Expected: no output.

- [ ] **Step 7: Check, gate and commit**

Run: `bun run --cwd courses/rust check`
Expected: no errors.

Run: `zsh <scratch>/gate.sh <scratch>/gate-l10b.log`
Expected: `gate exit: 0`.

Commit message: `rust: the editor lesson teaches VS Code with rust-analyzer and CodeLLDB, and the course says VS Code where it said Neovim`

- [ ] **Step 8: Verify every written Rust lesson on the new sandbox**

Run, in the background: `bun run verify rust >><scratch>/verify-l10-pos.log 2>&1`
Then: `python3 <scratch>/waitlog.py <scratch>/verify-l10-pos.log 'passed, [0-9]+ failed' 580`. Run it again each time it prints `timeout`, then run `grep -a -v -i -E "pair|code|token" <scratch>/verify-l10-pos.log | /usr/bin/grep -a -E "FAIL|WEAK|skip|passed,"`.
Expected: no `FAIL`, `WEAK` or `skip` line, and a last line `<n> passed, 0 failed, 0 skipped`. `<n>` counts the items of both written modules; getting-started alone had 33.

Once the first run has finished, run, in the background: `bun run verify --negative rust >><scratch>/verify-l10-neg.log 2>&1`
Then the same wait and filter on `<scratch>/verify-l10-neg.log`.
Expected: `<n> passed, 0 failed, 0 skipped`, with the same `<n>`.

A failure here means a task's check or solution depends on something that differs between the two sandboxes. Find the difference in the node before changing anything:
1. In `switchyard-rust-1`, run the task's setup, solution and checks by hand, from a script file, and print what differs.
2. From what that shows, fix the lesson, the task or the Rust layer.
3. Run `bun run verify` again for that lesson alone, then for the course.

Run the gate first (`gate-l10c.log`), then commit the fix on its own: `rust: <what the new sandbox needed>`.

## Task 11: The docs say what a sandbox is now

**Files:**
- Modify: `docs/sandboxes.md` (the intro, Profile format, How images are prepared, The build cache, Nodes and networking, Docker Hub cache, sandbox-dockerd, Reset, Protocol, Security and Adding a profile; new: Layers, The base machine, The editor)
- Modify: `docs/authoring.md` (a task's `folder`)
- Modify: `docs/superpowers/specs/2026-10-11-rust-course-design.md` (the header's notes, three lines of §2, §3, §4, and a note under §6's table)
- Modify: `docs/superpowers/plans/2026-10-11-rust-course.md` (the header, Review Focus 2 and 5, one row of the file table, and the lines of Tasks 9 and 40 that name the editor)
- Scratch, not committed: `<scratch>/scripts/doc-anchors.py`

**Interfaces:**
- Consumes, as the repo has them after Task 10: what a layer inherits and the loader's errors (Task 1); the chain build, the pull by digest, the commit's volumes and labels, and the sweep (Task 2); protocol 3, `editor: { port }`, the host port and the token file (Task 3); the setup steps (Task 4); the gate (Task 5); `editorUrl` and the frame that is hidden, never unmounted (Task 6); the base's files, commands and settings (Task 8); the Rust layer (Task 9); the course's new objectives (Task 10).
- Produces: documentation only. Plan 2 rewrites the Docker parts it leaves (the Docker profile's build cache, `sandbox-lan`, the `ctr` wrapper, the Docker reset) when the Docker profile becomes a layer.

The Rust spec's header promises this task: "The sandbox machine supersedes §3's base and privileges and all of §4; the plan that carries it out rewrites those sections."

- [ ] **Step 1: Read what Tasks 8 and 9 settled**

Spikes L4 and L5 change the profiles after the plan was written. The docs quote the parts that do not depend on them, and this step shows which parts do.

Run:
```sh
for p in linux rust; do ruby -ryaml -rjson -e 'y = YAML.load_file(ARGV[0]); puts y["name"], y["description"], JSON.generate(y["resources"]), JSON.generate(y["nodes"]), JSON.generate(y["ready"]), JSON.generate(y["editor"])' sandboxes/$p/profile.yaml; echo '----'; done
cat sandboxes/rust/files/usr/local/share/sandbox/vscode-rust.json
```
Expected:
- `linux`: the description ends `It takes about <n> GB of disk.`; `{"memory":2048,"cpus":2}`; `{"default":1,"max":3}`; `{"run":"sandbox-ready && . /etc/os-release && echo \"Ubuntu $VERSION_ID\"","timeout":90}`; `{"port":8090}`.
- `rust`: the description ends `It takes about <r> GB of disk, the Linux machine's <n> GB included.`; `{"memory":<m>}`, or `null` when spike L4 found the base's 2048 enough; `{"default":1,"max":1}`; `{"run":"sandbox-ready && rustc --version | cut -d' ' -f2","timeout":120}`; `null`, as the layer leaves `editor` to the base.
- `vscode-rust.json`: the four keys of Task 9 Step 3, and `rust-analyzer.cachePriming.numThreads` only if spike L4 needed it. Step 5 adds a line to the Rust spec when it is there.

A line of the `linux` output that differs from the YAML in Step 3 goes into that YAML as the profile has it.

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

Each block below replaces a whole section, from its heading up to the next heading named. Sections not named here (Running the runner, Windows) stay as they are.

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

Every node is a whole Linux machine. The `linux` profile is that machine: Ubuntu 26.04 with its own Docker Engine, Git, the everyday tools and, in node 1, VS Code in the browser ([The base machine](#the-base-machine)). A course's profile is a **layer** on it that adds what the course teaches, so the `rust` profile is the same machine with Rust's toolchains ([Layers](#layers)). The `docker` profile is built on its own, from `docker:dind`.

Courses say which profile they need (see [authoring.md](authoring.md#sandbox-requirements)). The runner only starts profiles it finds in the repo, so a page can never name an image, a command or a mount.

````

Replace `## Profile format` up to `## How images are prepared` with:

````markdown
## Profile format

`sandboxes/<name>/profile.yaml`. A profile starts from an image (`base`) or from another profile (`extends`). The base machine, `linux`, with every field but `stop`, its `prepare` cut short:

```yaml
name: linux                      # lowercase letters, digits and dashes; what courses ask for
title: Linux                     # shown in the app
description: >-                  # shown on the Sandbox page
  Ubuntu 26.04 with its own Docker Engine 29.8.1, Git and VS Code: the machine every course's
  sandbox is built on. …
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

The output of `ready.run` is shown beside each node in the app: `Ubuntu 26.04` here. `services` is reserved and rejected for now.

`volumes` are folders each node keeps outside its own filesystem, on an anonymous volume made with the node and removed with it, so a recreate starts them empty and nothing is left behind. Docker's data root needs one: dockerd cannot keep its overlay storage on the node's own overlay root. They become the image's volumes, as `VOLUME` would make them, so changing them rebuilds the image.

`editor.port` is where VS Code's gate listens in node 1 (see [The editor](#the-editor)). It must not also be in `ports` (`"editor.port" 8090 is also in "ports"`).

`stop` (optional; the base has none) runs on every node just before the node is removed. It is for what would keep a node from being removed. Removing a node kills all its processes at once, and a process that exits after the NFS server it hard-mounts is gone waits for that server forever, so its node cannot be removed. The Docker profile's `stop`, and its `reset`, first remove the containers that use NFS volumes, while their servers still answer:

```yaml
stop: |
  docker ps -q --filter volume=media | xargs -r docker rm -f
```

Errors in `stop` are ignored, and it gets 10 seconds. Do not use `/sys/fs/nfs/*/shutdown` for this: on Docker Desktop's 6.12 kernel, writing it while a client was waiting crashed the whole VM.

### Layers

A course's profile extends the base and adds only what the course needs. The Rust profile, cut short:

```yaml
name: rust
title: Rust
description: >-
  Rust 1.99.0 with rustup and Cargo, the crates the course uses, and VS Code with rust-analyzer, …
extends: linux                   # built on the linux profile's image, in place of `base`
prepare: |                       # run in a container from the linux image
  export SANDBOX_CACHE="${SWITCHYARD_CACHE:-/tmp/cache}/rust" PATH="/usr/local/lib/sandbox:$PATH" DEBIAN_FRONTEND=noninteractive
  …
files: files/
…
nodes: { default: 1, max: 1 }
ready:
  run: sandbox-ready && rustc --version | cut -d' ' -f2
  timeout: 120
reset: |
  sandbox-reset                  # the base's reset first, then the layer's own steps
  …
```

A layer:

- has `extends` in place of `base`. A profile with both is refused (`a profile has "base" or "extends", not both`), and one with neither for its missing `base`;
- has its own `name`, `title`, `description`, `prepare` and `files`, never its parent's. Its `prepare` runs on the parent's image, which already holds what the parent's ran, and its `files` are copied on top of the parent's;
- takes every other setting it leaves out from its parent: `entrypoint`, `privileged`, `shell`, `workdir`, `ports`, `volumes`, `mirror`, `editor`, `reset` and `stop`, and inside `resources`, `nodes` and `ready`, each key it leaves out. `resources: { memory: 3072 }` keeps the base's `cpus: 2`;
- replaces its parent's `reset` when it sets one, so a layer that adds steps runs `sandbox-reset` first, as the Rust profile's does;
- may be extended in turn. The runner reads every profile when it starts and refuses a chain it cannot follow: `"extends: nope" names no profile in sandboxes/`, or `"extends" makes a loop: a → b → a`.

````

Replace `## How images are prepared` up to `## Nodes and networking` (its `### The build cache` included) with:

````markdown
## How images are prepared

The first time a profile starts, the runner works out which images it lacks: the profile's own and, for a layer, each one down its chain to the first image that is there. Then it:

1. pulls the chain's `base`, by its digest, if it is not there,
2. builds each missing image in turn, the base's first: it creates a container from what that profile starts from (`base`, or its parent's image), copies the `files` tree into it with each file's mode, and runs `prepare` under `sh -c` with `set -e`,
3. commits the result as `switchyard-sandbox-<name>:<hash>`, with the profile's `entrypoint`, the environment and volumes of the image it started from, its own `volumes`, and labels that name the profile.

The tag is the first 12 hex characters of a SHA-256 over what the image is built from (the `base` reference, or the parent's tag), `prepare`, `entrypoint`, `volumes` (when there are any) and every file's path, mode and content. Editing any of them gives a new tag, so the next start rebuilds the image, and an unchanged profile reuses the image it built before. A layer's hash takes in its parent's tag, so a change to the base rebuilds each layer on it the next time that layer starts. Changing any other field, such as `ready`, `reset`, `shell` or `nodes`, rebuilds nothing.

Once a build is done, the runner removes the older images of the profile and of every profile it extends, the layer's first, so an old base goes once nothing is built on it. An image a container still uses, or that another image is built on, stays until a later build.

A failing `prepare` stops the start and shows its last lines in the app. A build gets an hour. The app shows each step of a start with its time, and the build's output as it runs (see [Protocol](#protocol)).

### The build cache

Every rebuild would download each tool again, so the build container gets a volume, `switchyard-build-cache`, mounted at the path in `$SWITCHYARD_CACHE` (`/var/cache/switchyard`). A volume is never part of a committed image, so what `prepare` keeps there costs the image nothing.

The base and each layer keep their downloads in a folder of their own, `$SWITCHYARD_CACHE/<profile>`, which their `prepare` names in `SANDBOX_CACHE` on its first line:

- apt keeps each package it downloads in `$SANDBOX_CACHE/apt`, through a line `prepare` writes to `/etc/apt/apt.conf.d/` and removes at the end;
- `get <url> <sha256> [name]` downloads a file once into `$SANDBOX_CACHE/files` and prints the cached copy's path. It checks the copy against the SHA-256 on every build, retries a download that stalls, and resumes one a build left unfinished;
- `vsix <url> <sha256> [name]` gets a VS Code extension the same way and installs it into `/opt/vscode-extensions`.

The end of `prepare` runs `apt-get autoclean`, which drops the packages Ubuntu no longer lists, removes the files this build did not use, and removes the package lists, so the cache does not grow with every version and the image has no package index. A build that stops halfway leaves what it fetched, and the next one starts from there. Built without the runner, with no `$SWITCHYARD_CACHE`, the downloads go to `/tmp/cache` and leave the image at the end.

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

In `## Docker Hub cache`, `The profile points its engines at the cache; the Docker profile's `daemon.default.json` has `"registry-mirrors": ["http://mirror:5000"]`.` becomes `The profile points its engines at the cache: the base's `daemon.default.json`, and the Docker profile's, have `"registry-mirrors": ["http://mirror:5000"]`.`

Insert this section between `## Docker Hub cache` and `## sandbox-dockerd`:

````markdown
## The base machine

`sandboxes/linux` is Ubuntu 26.04 as a learner would find a server they log in to as root:

- Docker Engine 29.8.1, with Buildx and Compose, from Docker's own apt repository, held at those versions so an `apt upgrade` in a node keeps them. Each node runs its own engine (see [sandbox-dockerd](#sandbox-dockerd)), with its data root on the node's volume.
- Git, curl, jq, Vim, nano, tree, htop, rsync, Python 3 and the network tools (`ip`, `ping`, `dig`, `nc`), with GNU coreutils in place of uutils, the Rust rewrite Ubuntu 26.04 ships, so `ls`, `cp` and the rest print what the lessons show.
- VS Code, in node 1 (see [The editor](#the-editor)).
- root alone: the image's `ubuntu` user is removed, so the first user a lesson adds gets UID 1000.
- No services that start by themselves: `policy-rc.d` keeps apt from starting what a package sets up, at build time and when a lesson installs one. The entrypoint starts what the machine runs.

A login shell shows root as `learner@node1`, has bash completion, and prints `/etc/switchyard/motd` once per terminal. A layer replaces the motd with its own.

The base's commands, for layers and lessons:

| Command | |
| --- | --- |
| `sandbox-ready` | exits 0, printing nothing, once the node's Docker answers and, in node 1, VS Code answers; a layer's `ready.run` starts with it |
| `sandbox-reset` | the base's soft reset (see [Reset](#reset)); a layer's `reset` runs it first |
| `sandbox-editor` | VS Code in node 1 (see [The editor](#the-editor)) |
| `sandbox-dockerd` | the node's Docker Engine (see [sandbox-dockerd](#sandbox-dockerd)) |
| `/usr/local/lib/sandbox/get`, `vsix` | a pinned, checked download, and a VS Code extension's install, for a layer's `prepare` (see [The build cache](#the-build-cache)) |

````

In `## sandbox-dockerd`:
- The first paragraph, `The Docker profile's nodes run `sandbox-dockerd supervise` (from `sandboxes/docker/files/usr/local/bin/`) instead of the stock entrypoint. It starts `sshd`, keeps `dockerd` running and restarts it on request, so lessons can change `/etc/docker/daemon.json` without killing the node:`, becomes `The base's nodes, and so every layer's, run `sandbox-dockerd supervise` (from `sandboxes/linux/files/usr/local/bin/`), and the Docker profile's run its own copy (from `sandboxes/docker/files/usr/local/bin/`). It keeps `dockerd` running and restarts it on request, so lessons can change `/etc/docker/daemon.json` without killing the node. It also starts `sshd` where the image has it, as the Docker profile's does, and in node 1 of the base it keeps VS Code running:`
- `` `sandbox-lan` describes the network `` at the start of the paragraph after the table's notes becomes `` In the Docker profile, `sandbox-lan` describes the network ``.
- The last paragraph, from `The daemon listens on a plain Unix socket`, becomes:

````markdown
The daemon listens on a plain Unix socket with no TLS, because a node is reachable only from its own network. dockerd starts its own containerd, whose socket is under `/var/run/docker/containerd/`. That socket must not be linked from `/run/containerd/containerd.sock`: dockerd takes a socket there for an external containerd and then never starts its own. In the Docker profile, a wrapper at `/usr/local/sbin/ctr` points `ctr` at it through `CONTAINERD_ADDRESS`, so `ctr` works without `-a`. The base's reset and the Docker profile's start with `config-reset` and `start`, so a soft reset also brings back a stopped or failed daemon, undoes daemon configuration changes, and cleans the default data root even when a lesson moved it.
````

Insert this section between `## sandbox-dockerd` and `## Reset`:

````markdown
## The editor

A profile with `editor: { port: <n> }` runs VS Code (openvscode-server 1.109.5) in node 1. The app shows it in the sandbox panel's **Editor** tab, in a browser tab of its own, and from **Open in the editor** on a task that names a `folder` (see [authoring.md](authoring.md#lessons)). The base has `editor: { port: 8090 }`, so every layer has it too.

```
browser ──http://127.0.0.1:<port>/<token>/──▶ node 1 :8090, the gate ──▶ 127.0.0.1:8091, VS Code
```

- **Address.** The runner publishes the gate's port on the learner's `127.0.0.1`, at the same number when it is free and at a free one otherwise, and sends the port and the token in the sandbox state. VS Code is at `http://127.0.0.1:<port>/<token>/`. `?folder=/root/lab/<project>` opens a folder, and the app adds `payload=[["skipWelcome","true"]]` so the welcome page does not cover it. `/<token>/version` answers without starting the workbench, which is how `sandbox-ready` tells that VS Code is up.
- **Token.** 24 random bytes, new each time node 1 is created. The runner writes it to `/etc/switchyard/editor-token` (mode 0600) before the node starts, never into the environment, the container's settings or the log.
- **Gate.** `/usr/local/lib/sandbox/sandbox-editor.cjs`, run by the Node.js inside openvscode-server, listens on the profile's port and passes on to VS Code, on `127.0.0.1:8091`, only what is under `/<token>/`. Anything else, page or WebSocket, gets 403. VS Code's own check takes the token from a cookie that a browser does not send to a frame on another site, so the gate keeps the token in the path, hands VS Code the cookie itself, and never sets it in the browser. It writes `<token>` in place of the token in VS Code's log, `/var/log/sandbox-editor.log`. The first page load after it starts clears what the browser kept for the last VS Code (`Clear-Site-Data: "storage"`), so a new node 1, or a reset, opens on a clean editor.
- **Extensions.** Installed into `/opt/vscode-extensions` when the image is built, each pinned by version and SHA-256, with `vsix`. VS Code has no extension gallery (`extensionsGallery` is removed from its `product.json`), so nothing installs or updates itself. The base has Docker's extension and Red Hat's YAML; the Rust layer adds rust-analyzer, CodeLLDB and Even Better TOML.
- **Settings.** `/root/.openvscode-server/data/Machine/settings.json` is what every learner starts from: format on save, autosave after a delay (which never formats, so only an explicit save does), `bash -l` in VS Code's terminals, and the browser's light or dark. A layer merges its own into it with `jq` in its `prepare`, as the Rust layer does with `/usr/local/share/sandbox/vscode-rust.json`. What a learner changes in VS Code's settings stays in their browser until the next clean editor.

`sandbox-dockerd supervise` starts `sandbox-editor supervise` in node 1, the one node with a token, which keeps VS Code and the gate running. For lessons and resets:

| Command | |
| --- | --- |
| `sandbox-editor status` | `running`, `starting`, `stopped`, or `none` in a node without an editor; exits 3 for `starting` and `stopped` |
| `sandbox-editor stop` | stop VS Code and keep it stopped |
| `sandbox-editor start` | start it again after `stop`, and wait until it answers |
| `sandbox-editor restart` | stop, then start |

````

Replace `## Reset` up to `## Protocol` with:

````markdown
## Reset

- **Reset** (soft) runs the profile's `reset` on every node. Pulled images stay, so nothing downloads again.
  - The base's, `sandbox-reset`, puts back Docker's default `daemon.json` and starts the engine if a lesson stopped it, then removes every container, volume, network and build cache, and the images no tag names. It ends every process a lesson started, leaving the node's own (dockerd, containerd, the editor's supervisor) and the shells of the open terminals; unmounts what a lesson mounted under `/root/lab` and `/tmp`, and empties both; and in node 1 starts VS Code again, so the browser opens on a clean editor.
  - A layer's `reset` runs `sandbox-reset` first, then its own steps. The Rust profile's empties the graders' copies of the learner's projects, unsets `rustup override`s that name folders the reset emptied, and removes what `cargo install` added, keeping the tools the image has.
  - The Docker profile's, which is not on the base, removes every container, network, volume and build cache, leaves swarm mode, removes what was made by hand below Docker (runc containers, containerd namespaces other than `moby`, processes in their own PID namespaces, network namespaces and veth pairs, mounts under `/root/lab` and `/mnt`, and cgroups), deletes what the networking lessons made on the node itself (macvlan, ipvlan, VLAN and dummy links, routes other than the kernel's and the default, `DOCKER-USER` rules and nftables tables Docker does not own), restores the image's users and groups, removes the client's `config.json` and contexts, empties `/root/lab`, restores `daemon.json` and gives the default bridge back its default subnet.
- **Recreate** (hard) throws every node away with its volumes, pulled images included, and starts the last requested sandbox again.

The app asks before either. `bun run verify` soft-resets before each lesson and exam, and `--negative` also recreates the sandbox once at the start and soft-resets before every item.

````

Replace `## Protocol` up to `## Security` with:

````markdown
## Protocol

The app and the runner exchange JSON messages over one WebSocket. The types are in `packages/kit/src/protocol.ts`; the current version is **3**. Version 3 replaced the editor's terminal session with VS Code's own address, and added the steps of a start. A runner refuses an app of another version with `denied`.

| From the app | |
| --- | --- |
| `hello {token, protocol}` | the first message: the pairing code and protocol version |
| `sandbox.ensure {id, req, replace?}` | start, grow or (with `replace`) recreate the sandbox for `req = {profile, nodes, memory?}` |
| `term.start {term, node, cols, rows}` | open the shell on a node (`term` is `node1` to `node9`) |
| `term.input`, `term.resize`, `term.close` | drive that terminal |
| `exec {id, cmd, node?, timeoutMs?}` | run `sh -c cmd` on a node, for setup and checks |
| `write {id, path, content, mode?, node?}` | write a file on a node, for exercises |
| `reset {id, mode}` | `soft` or `hard` |

| From the runner | |
| --- | --- |
| `welcome {protocol, version, profiles, sandbox}` | after a good `hello`: the profiles it offers and the sandbox state |
| `denied {reason}` | bad pairing code or protocol version; the socket closes |
| `sandbox {sandbox}` | the sandbox state changed: phase, message, profile, memory, nodes, ports, `editor` and `setup` |
| `log {line}` | a runner log line, shown while a sandbox starts |
| `term.data`, `term.exit` | terminal output and exit |
| `result {id, ok, data \| error, code?}` | the answer to a request with an `id` |

The sandbox phase is one of `starting`, `building`, `ready`, `resetting`, `error` or `stopped`. An `ensure` the runner cannot do without losing work fails with `profile-mismatch` or `needs-recreate`, and the app then asks the learner before sending it again with `replace: true`. `unknown-profile` means the runner is older than the app, and `too-many-nodes` means the request exceeds the profile's `nodes.max`.

`setup` lists the steps of the start in progress, or of the last one, until the sandbox is removed. Each is `{id, label, state, startedAt?, endedAt?}`, with `state` one of `waiting`, `active`, `done` or `failed`:

| `id` | `label` | |
| --- | --- | --- |
| `pull` | `Download ubuntu:26.04` | the chain's base image, when the start builds the base and the image is not on the machine |
| `build:<profile>` | `Build the Linux image` | one per image the start builds, the base's first |
| `node:<n>` | `Start node 1` | one per node it adds; node 1's includes the network and the Docker Hub cache |

The phase is `building` while the start pulls or builds and `starting` while it starts nodes, with the active step's label as `message`. A recreate goes from `resetting` straight to those, never through `stopped`. The app shows the steps with their times, and the `log` lines under them as they come.

`editor {port, token}` is there when the profile has an editor: VS Code's port on the learner's `127.0.0.1`, and the token its address needs (see [The editor](#the-editor)).

````

Replace `## Security` up to `## Windows` with:

````markdown
## Security

- The runner listens on `127.0.0.1` only.
- Before upgrading a connection it checks that the `Host` header names the runner itself, which blocks DNS rebinding, and that the `Origin` is localhost or one passed with `--origin`.
- The first message must carry the pairing code, compared in constant time. The code is stored in `~/.config/switchyard/runner.json` (or under `$XDG_CONFIG_HOME`), and `--new-token` replaces it.
- The browser sends profile names, node numbers and commands to run inside the nodes. It never picks an image, a mount or a container option.
- VS Code is published on the learner's `127.0.0.1` only, and its gate answers only under the token's path. The token reaches only a paired page, in the sandbox state; it is never on `/health`, in the environment or in a log (see [The editor](#the-editor)).
- In the Docker profile, the ssh keys between nodes are made when the image is built, so each machine gets its own and none is in the repo. Only key logins are accepted, and the private key never leaves the image.
- Every node is **privileged**, the base's and the Docker profile's alike, which a Docker Engine inside a container needs. A privileged container can reach the host kernel, so treat the sandbox as an isolated workspace, not a security boundary against hostile code.
- With no app connected for `--idle` minutes (default 60), the runner removes the sandbox.

Chrome asks once before a public site may talk to `127.0.0.1`. Safari blocks `ws://` from `https://` pages, so Safari users should run the app locally.

````

Replace `## Adding a profile` to the end of the file with:

````markdown
## Adding a profile

1. Create `sandboxes/<name>/profile.yaml` with `extends: linux` and only the settings that differ from the base's, plus a `files/` folder if the image needs files. Start its `prepare` as the Rust profile's does, with `SANDBOX_CACHE` set to the profile's own folder of the cache and `/usr/local/lib/sandbox` on `PATH`, and end it with the same cleanup.
2. Restart the runner. The first start builds the image, and the base's first if it is not there, and the Sandbox page lists the profile.
3. Point a course, module or lesson at it with `sandbox: { profile: <name> }`, then run `bun run check` and `bun run verify <course>`.

A profile with `base` in place of `extends` starts from an image of its own, as the Docker profile does.
````

Run: `git grep -n -i -E 'neovim|nvim|init\.lua|termdebug|version is \*\*2' -- docs/sandboxes.md`
Expected: no output.

- [ ] **Step 4: Say what a task's `folder` does in `docs/authoring.md`**

After the paragraph that starts `Use `within` for a state that takes a while to settle`, and before `**Exercise**:`, insert:

```markdown
`folder:` names the project a task works in, an absolute path in the sandbox such as `/root/lab/guessing_game`. In a sandbox with an editor, the task then has **Open in the editor**, which opens VS Code on that folder (see [sandboxes.md](sandboxes.md#the-editor)).
```

- [ ] **Step 5: Rewrite the Rust spec's sandbox and editor sections**

In `docs/superpowers/specs/2026-10-11-rust-course-design.md`, the header's three notes become:

```markdown
- **Changed:** 2026-10-11, at the owner's request: Neovim replaced VS Code as the editor. Spike results from that time say so.
- **Changed again:** 2026-10-11, at the owner's request: VS Code replaces Neovim, and the sandbox becomes Ubuntu with its own Docker. [The sandbox machine](./2026-10-11-linux-sandbox-design.md) supersedes §3's base and privileges and all of §4; its first plan rewrote both sections to match, on 2026-10-12.
- **Depends on:** [Platform v2](./2026-09-27-platform-monorepo-design.md) and [The sandbox machine](./2026-10-11-linux-sandbox-design.md). This course adds a sandbox profile, an editor in the sandbox shown inside the site, a per-check timeout, and Rust in the exercise editor (§6).
```

In §2, the lines that name the editor say what `courses/rust/course.yaml` says since Task 10:
- `getting-started`'s outcome: `and work in Neovim with rust-analyzer.` becomes `and work in VS Code with rust-analyzer.`
- The `the-editor` row becomes `| `the-editor` | Use VS Code with rust-analyzer in the sandbox: the Explorer, Quick Open and the Command Palette, diagnostics and the Problems panel, hovers and inlay hints, go to definition, references, rename, completion, quick fixes, the Run and Debug lenses, and format on save. |`
- The `debugging` row becomes `| `debugging` | Debug with rust-gdb and rust-lldb in the terminal, and with CodeLLDB in VS Code: breakpoints, stepping, inspecting variables and backtraces. |`

Replace `## 3. The `rust` sandbox profile` up to `## 5. Grading Rust work` with:

````markdown
## 3. The `rust` sandbox profile

The profile lives at `sandboxes/rust/`. It is a layer on the base machine, `sandboxes/linux` ([The sandbox machine](./2026-10-11-linux-sandbox-design.md) §2), and takes from it every setting it leaves out.

- **Base and privileges:** `extends: linux`: Ubuntu 26.04 with its own Docker Engine, privileged as every sandbox is. Until 2026-10-12 the profile was built from `debian:trixie-slim` and was not privileged.
- **Toolchains:**
  - rustup, installed from a pinned `rustup-init` checked against its published SHA-256.
  - Rust 1.99.0 with rustfmt, clippy, rust-src, rust-analyzer and llvm-tools.
  - The targets `x86_64-unknown-linux-musl` or `aarch64-unknown-linux-musl` (for the node's architecture) and `wasm32-wasip2`.
  - One pinned nightly with Miri and rust-src, with `cargo miri setup` already run.
- **Tools:**
  - From Ubuntu: `build-essential`, `pkg-config`, `libssl-dev`, `gdb`, `lldb`, `valgrind`, `musl-tools`, `ripgrep`, and libclang from the LLVM release Ubuntu's `lldb` comes from. `git`, `curl`, `jq`, `python3`, `nano` and `less` come with the base.
  - From pinned releases, each checked against its SHA-256: wasmtime and cargo-semver-checks. cargo-expand, cbindgen and the Tokio tutorial's mini-redis have no published binary for every architecture, so each is built once with `cargo install --locked` at a pinned version.
  - Downloads go through the runner's build cache, in the layer's own folder of it.
- **Crates:**
  - A manifest in the profile lists every crate version the course uses. `prepare` fetches them into the image's Cargo home, so builds and checks run with `--offline`.
  - The learner keeps network access, so `cargo add` of other crates still works.
- **Editor:** VS Code, from the base, with the Rust extensions and settings in §4.
- **Graders:** the helper commands from §5.
- **Resources:**
  - `nodes: { default: 1, max: 1 }`.
  - `memory` is spike L4's peak, with dockerd, VS Code, rust-analyzer and a tokio build running at once, plus 25%, rounded up to 512 MiB, or the base's 2048 when that is enough. `cpus` is the base's 2.
- **Ports:**
  - `ports: [8080-8089]`, from the base, for the servers learners write.
  - The editor's port, 8090, from the base (§4).
- **`workdir`:** `/root/lab`, where every project lives.
- **`reset`:**
  - `sandbox-reset`, the base's, first: it cleans Docker while keeping pulled images, ends every process a lesson started, empties `/root/lab` and `/tmp`, and starts VS Code again.
  - Then the Rust steps: it empties the grading copies, unsets `rustup override`s whose folders are gone, and removes programs installed with `cargo install`.
  - It keeps the toolchains, the crate cache, the tools the image has, and the editor's extensions and settings.

## 4. Editor: VS Code in the sandbox

The editor is the base machine's ([The sandbox machine](./2026-10-11-linux-sandbox-design.md) §3): VS Code (openvscode-server 1.109.5) in node 1, behind a gate that needs the sandbox's token. The site shows it in the Editor tab and in a browser tab of its own, and "Open in the editor" opens it on a task's `folder`. From 2026-10-11 to 2026-10-12 it was Neovim in a terminal session; §7's E1 and D1 results are from then.

- **Extensions,** pinned by version and SHA-256 and installed when the image is built:
  - rust-analyzer 0.3.3073, whose client runs the toolchain's own server (`/root/.cargo/bin/rust-analyzer`), so the server's version is the compiler's;
  - CodeLLDB 1.12.3, the debugger, from its GitHub release for the node's architecture;
  - Even Better TOML 0.21.2, for `Cargo.toml`.
- **Settings,** merged into the base's from `/usr/local/share/sandbox/vscode-rust.json`:
  - rust-analyzer checks with clippy, so its lints show beside rustc's errors on every save;
  - rustfmt, through rust-analyzer, formats Rust files, and Taplo, through Even Better TOML, formats `Cargo.toml`.
- **Saving:** from the base, files save themselves a second after an edit, so a check reads what the learner typed. Format on save runs on an explicit save (Ctrl+S, Cmd+S on a Mac) only, never on those autosaves.
- **Keys:** the browser keeps Ctrl+W, Ctrl+T and Ctrl+N (Cmd+W on a Mac). `the-editor` closes files with the × on their tabs, and its key table has a column each for Windows, Linux and macOS, as VS Code shows them.
- **Debugging:** CodeLLDB launches the program under lldb from rust-analyzer's Debug lens, with no added capabilities. rust-gdb and rust-lldb stay in the terminal.
- **Exercises:** single-file `exercise` blocks keep the in-page CodeMirror editor, with Rust highlighting.

````

When Step 1 showed `rust-analyzer.cachePriming.numThreads` in `vscode-rust.json`, add a third bullet under **Settings**: `- rust-analyzer indexes a project on one thread the first time, which spike L4 needed to keep a build and the indexing inside the node's memory.`

Under §6's table, after the paragraph `Every change comes with tests in the package it touches. …`, add:

```markdown
Since 2026-10-12, the `editor` key, the protocol, the runner's editor and the site's Editor tab are [The sandbox machine](./2026-10-11-linux-sandbox-design.md)'s (its §3 and §6): `editor: { port }`, protocol 3, and VS Code behind a gate in place of the editor's terminal session. The rows above record what this course's plan built first.
```

Run: `git grep -n -i -E 'neovim|nvim|termdebug' -- docs/superpowers/specs/2026-10-11-rust-course-design.md | cut -c1-140`
Expected: the header's first two notes, §4's sentence `From 2026-10-11 to 2026-10-12 it was Neovim`, §6's `sandboxes/rust` row, and §7's spike table and results. Nothing in §2 or §3.

- [ ] **Step 6: Bring the Rust plan's header up to date**

In `docs/superpowers/plans/2026-10-11-rust-course.md`:
- **Goal:** `with Neovim and rust-analyzer in the sandbox` becomes `with VS Code and rust-analyzer in the sandbox`. After the Goal's line, insert a blank line and:

  ```markdown
  > **Changed 2026-10-12:** VS Code replaced Neovim, and the `rust` profile became a layer on the `linux` base machine, in [the sandbox machine plan](./2026-10-11-linux-sandbox.md) (its Tasks 8 to 10). Tasks 6 and 7 below are the record of the Neovim editor, which that plan removed. Task 11 onward runs on the new machine.
  ```

- **Architecture:** `Neovim replaced VS Code after Tasks 3 to 5 had shipped it; Task 6 makes the change.` becomes `Neovim replaced VS Code after Tasks 3 to 5 had shipped it, in Task 6, and the sandbox machine plan brought VS Code back, on the base machine every course shares.`
- **Tech Stack:** `Debian trixie, rustup, Rust 1.99.0, Neovim 0.12.6, mini.nvim 0.18.0, rust-analyzer, xterm.js.` becomes `Ubuntu 26.04 (the `linux` base), rustup, Rust 1.99.0, rust-analyzer, VS Code (openvscode-server 1.109.5), xterm.js.`
- **Global Constraints:** `- Neovim 0.12.6 and mini.nvim 0.18.0; rust-analyzer from the 1.99.0 toolchain.` becomes `- VS Code from the base, with rust-analyzer 0.3.3073, CodeLLDB 1.12.3 and Even Better TOML 0.21.2; rust-analyzer's server from the 1.99.0 toolchain.` The sentence after it stays.
- **Review Focus 2** becomes `2. **The learner opens another project while the editor is still starting**: it must end on the last folder asked for. Pinned in Task 6, for Neovim's sessions. Since the sandbox machine plan, VS Code's frame loads the address of the last folder asked for (that plan's Task 6).`
- **Review Focus 5** becomes `5. **The editor's view goes away and comes back** (the dock hidden and shown): the editor must come back as it was. For Neovim, its screen and the modes it set (mouse, focus reports), pinned in Task 6 (one xterm per term, kept) and Task 7 step 7. Since the sandbox machine plan, VS Code's frame is hidden, never unmounted, so it keeps its open files and rust-analyzer's state (that plan's Task 6).`
- **The file table:** the row `| `sandboxes/rust/files/root/.config/nvim/init.lua` | Neovim's configuration |` becomes `| `sandboxes/rust/files/usr/local/share/sandbox/vscode-rust.json` | VS Code's Rust settings (Neovim's `init.lua` until the sandbox machine plan) |`.
- **Task 9:** `grades edits the learner makes in Neovim (rename, code action)` becomes `grades edits the learner makes in VS Code (rename, quick fix)`.
- **Task 40:** `log and tracing docs. The `debugging` lesson is self-checked (a checklist) plus a graded `rust-gdb -batch` task.` becomes `log and tracing docs; CodeLLDB's manual. The `debugging` lesson covers rust-gdb and rust-lldb in the terminal and CodeLLDB in VS Code; it is self-checked (a checklist) plus a graded `rust-gdb -batch` task.`

Run: `git grep -n -i -E 'neovim|nvim|termdebug|mini\.nvim' -- docs/superpowers/plans/2026-10-11-rust-course.md | cut -c1-140`
Expected: Tasks 6 and 7, and outside them only the lines this step wrote: the note under the Goal, the Architecture, Review Focus 2 and 5, and the file table's `vscode-rust.json` row.

- [ ] **Step 7: Check the links, then run the gate**

Run: `python3 -I <scratch>/scripts/doc-anchors.py docs/sandboxes.md docs/authoring.md`
Expected: `anchors ok`. The new links to `#the-base-machine`, `#the-editor`, `#layers`, `#the-build-cache`, `#reset`, `#protocol`, `#sandbox-dockerd` and `authoring.md#lessons` all land. The text Steps 5 and 6 wrote links only to whole files.

Run: `/usr/bin/grep '^## ' docs/sandboxes.md`
Expected, in this order: `## Running the runner`, `## Profile format`, `## How images are prepared`, `## Nodes and networking`, `## Docker Hub cache`, `## The base machine`, `## sandbox-dockerd`, `## The editor`, `## Reset`, `## Protocol`, `## Security`, `## Windows`, `## Adding a profile`.

Run: `zsh <scratch>/gate.sh <scratch>/gate-l11.log`
Expected: `gate exit: 0`. Markdown is not linted, so this shows the docs broke nothing the build reads.

- [ ] **Step 8: Commit**

Commit message: `docs: a sandbox is an Ubuntu machine with a layer per course and VS Code behind a gate, on protocol 3; the Rust spec and plan say so`
