# Switchyard platform v2: a learning-only, multi-course monorepo on Bun and Turborepo

- **Date:** 2026-09-27
- **Status:** approved in conversation, awaiting review of this written spec
- **Related:** [Docker curriculum v2](./2026-09-27-docker-curriculum-v2-design.md)

## Goal

Turn Switchyard into a clean, learning-only platform that can host many courses: Docker now, then Kubernetes, Linux and networking, Git and CI/CD, and programming courses that need no sandbox. Build and run it with Bun and Turborepo.

## Success criteria

1. `bun install && bun run dev` starts the web app and the sandbox runner. pnpm, tsx, vitest and ws are gone from the repo.
2. `bun run build`, `typecheck`, `test`, `check` and `lint` pass from the root through Turbo. Running them a second time with no changes is a full cache hit.
3. Every existing Docker lesson, exam, task and check behaves as before. `bun run verify docker` passes, and `bun run verify docker --negative` fails every task on a clean sandbox, as today.
4. No simulator code, route, dependency or copy remains.
5. Adding a course means running `bun run new:course <id>` and writing content. Nothing in `apps/` or `packages/` changes.
6. Existing learner progress in `localStorage` survives the module renames, and old lesson URLs redirect.

## Non-goals

- Writing new Docker lessons. That is the [curriculum spec](./2026-09-27-docker-curriculum-v2-design.md).
- Building the `kubernetes`, `linux` and `git` sandbox profiles. The format supports them; each is built with its course.
- Shipping the runner as a compiled binary or an npm package.
- Accounts, server-side progress, or any backend.
- A visual redesign. The UI stays duck-ui with the zinc theme.

## Current state

- One Vite package managed with pnpm.
- `src/learn/` holds `engine/`, `components/`, `diagrams/`, `layout/` and `pages/`. `src/sim/` and `src/dashboard/` hold the simulator. `runner/` runs on Node with `ws` and `tsx`. `vite/courses.ts` is the content plugin.
- `content/courses/docker/` holds 12 modules (`m01` to `m12`), 80 lessons and 12 exams.
- Docker is hard-wired in several places:
  - the runner always starts `docker:dind`
  - `Course.sandbox` is `{ image, notes }`
  - all diagrams live in `src/learn/diagrams/`
  - the home and sandbox pages contain Docker-specific copy
- `runner/docker.ts:138` hijacks the exec connection through `node:http`'s client `upgrade` event on a Unix socket.

## 1. Repository layout

```
switchyard/
  apps/
    web/                    @switchyard/web: Vite + React 19 app
    runner/                 @switchyard/runner: Bun CLI, sandbox + WebSocket server + verify
  packages/
    kit/                    @switchyard/kit: content model, compiler, grading, protocol, profiles
    diagrams/               @switchyard/diagrams: shared SVG building blocks for course diagrams
    tsconfig/               @switchyard/tsconfig: base, react and bun presets
  courses/
    docker/                 @switchyard/course-docker
      package.json
      course.yaml
      modules/<module-slug>/<lesson>.md
      modules/<module-slug>/exam.yaml
      modules/<module-slug>/shared/…      @include targets
      diagrams/names.json                 diagram names (plain JSON; read by the compiler under Node or Bun)
      diagrams/registry.tsx               name → component; loaded as one lazy chunk per course
      diagrams/*.tsx
  sandboxes/
    docker/
      profile.yaml
      files/…                             copied into the prepared image
  docs/
    authoring.md            lesson and exam format reference (moved out of the README)
    sandboxes.md            profile format and runner internals
    superpowers/specs/…
  .github/workflows/ci.yml
  biome.json
  turbo.json
  vercel.json
  package.json              workspaces: apps/*, packages/*, courses/*
  bun.lock
```

The course template lives at `packages/kit/template/course/`, not under `courses/`, so the `courses/*` workspace glob never picks it up.

### Package boundaries

| Package | May import | Must not import |
| --- | --- | --- |
| `@switchyard/kit` (`src/`) | `yaml` | React, the DOM, `node:*`, Bun APIs. It runs in the browser, in Bun and inside Vite. |
| `@switchyard/kit` (`cli/`) | kit `src/`, Bun APIs | React |
| `@switchyard/diagrams` | `react` | kit, web |
| `@switchyard/course-<id>` | `@switchyard/diagrams`, `react` (in `diagrams/` only) | web, runner |
| `@switchyard/web` | kit, diagrams, course packages (only through the Vite plugin) | runner, `node:*` in `src/` |
| `@switchyard/runner` | kit, Bun APIs, `yaml` | React, web |

Internal packages are consumed as TypeScript source: their `exports` point at `.ts` files, and Vite and Bun compile them directly. No internal package has a build step. Only `apps/web` builds, to `apps/web/dist`.

## 2. Tooling

### Bun

- `packageManager: "bun@1.3.10"` in the root `package.json`. `bun.lock` is committed and `pnpm-lock.yaml` is deleted.
- Bun is the script runner, the test runner (`bun test` replaces vitest) and the runtime for the runner and the kit CLI (replacing `tsx`).
- Vite 8 stays the bundler for `apps/web`. It runs under Bun with `bun --bun vite` if spike S2 passes. Otherwise Bun invokes Vite's own bin, which uses Node, and Node stays a documented requirement for the web build only.

### Turborepo

`turbo.json` defines these tasks:

| Task | Cached | Notes |
| --- | --- | --- |
| `dev` | no | persistent. Root `bun run dev` runs it for `web` and `runner`. |
| `build` | yes | `dependsOn: ["^build"]`, outputs `dist/**`. Only `web` has it. |
| `typecheck` | yes | `tsc --noEmit` per package |
| `test` | yes | `bun test` per package |
| `check` | yes | per course: `switchyard check .`, which compiles and validates all of the course's content |
| `lint` | yes | `biome check` per package |
| `verify` | no | per course. Needs a running runner and a live sandbox. |

Root scripts wrap these tasks: `dev`, `build`, `typecheck`, `test`, `check`, `lint`, `format`, `verify` (with a course, module or lesson filter), `runner` and `new:course`.

### TypeScript

`packages/tsconfig` provides `base.json`, `react.json` (adds DOM and JSX) and `bun.json` (adds `@types/bun`). Every package extends one of them. The project references in today's root `tsconfig.json` are removed, and Turbo runs `typecheck` per package instead. TypeScript stays on 5.9.

### Biome

- `biome.json` at the root is configured to match the current style: 2-space indent, double quotes, no semicolons, trailing commas, line width 160. The line width is confirmed against the current code before the one-time format commit.
- It lints and formats in one tool. The whole repo is formatted in a single commit with no behavior changes.

### CI and deploy

- `.github/workflows/ci.yml` installs Bun and runs `bun install --frozen-lockfile`, then `bun turbo run lint typecheck test check build`. `verify` is not run in CI, because it needs Docker-in-Docker with privileges.
- `vercel.json` sets:
  - install command `bun install`
  - build command `bunx turbo run build --filter=@switchyard/web`
  - output directory `apps/web/dist`

## 3. `@switchyard/kit`

```
packages/kit/
  src/
    types.ts                 content model (changes in §5)
    compiler/
      errors.ts              ContentError (file + line)
      frontmatter.ts
      blocks.ts              fences → blocks (quiz, command, task, exercise, checklist, callout, diagram)
      lesson.ts
      exam.ts
      course.ts              course.yaml → Course, including aliases, parts and sandbox requirements
      includes.ts            @include expansion
      resources.ts
    grading.ts
    protocol.ts              runner protocol v2 (§4)
    profile.ts               profile.yaml schema, parse and validate (takes text, no fs)
    aliases.ts               progress key migration and route alias resolution (pure)
  cli/
    switchyard.ts            `check <course-dir>`, `new-course <id>`
  template/course/…
  test/…
```

- `compiler.ts` (407 lines today) is split along the lines above, with no behavior change beyond §5.
- `engine.test.ts` moves to `packages/kit/test/` and is split by area.
- The Vite plugin and `switchyard check` share one validation entry point in kit, so the build and `check` always reject the same content. The only difference is that the plugin also drops `draft` courses from production builds.
- `switchyard check` does what the Vite plugin does at build time for one course: compile every lesson and exam, validate diagram names against the course's `diagrams/names.json`, validate sandbox requirements against `sandboxes/*/profile.yaml`, and validate links. It prints `file:line: message` and exits non-zero on the first error in each file.

## 4. Sandbox profiles and the runner

### Profile format

`sandboxes/<name>/profile.yaml`:

```yaml
name: docker
title: Docker Engine
description: Docker-in-Docker. Each node runs its own Docker Engine, isolated from your machine.
base: docker:dind              # the image the prepared image starts from
prepare: |                     # run once in a container from base, then committed
  apk add --no-cache bash bash-completion curl jq tree nano less ncurses
  mkdir -p /root/lab /usr/share/bash-completion/completions
  docker completion bash > /usr/share/bash-completion/completions/docker || true
files: files/                  # copied into the image before prepare runs
entrypoint: [/usr/local/bin/sandbox-dockerd, supervise]
privileged: true
shell: [bash, -l]
workdir: /root/lab
resources: { memory: 2048, cpus: 2 }   # MiB and CPUs per node; defaults
nodes: { default: 1, max: 3 }
ports: [8080-8089, 9090]               # forwarded from node 1 to 127.0.0.1 on the host
ready:
  run: docker info --format '{{.ServerVersion}}'
  timeout: 60
reset: |                               # soft reset, run on every node; keeps pulled images
  docker ps -aq | xargs -r docker rm -f
  docker swarm leave --force 2>/dev/null || true
  docker network prune -f
  docker volume ls -q | xargs -r docker volume rm -f
  docker builder prune -af
  docker image prune -f
  find /root/lab -mindepth 1 -delete; mkdir -p /root/lab
  sandbox-dockerd config-reset         # restores daemon.json and restarts dockerd only if it changed
services: []                           # helper containers (for example a Git server); unused by docker
```

- The prepared image is tagged `switchyard-sandbox-<name>:<hash>`. The hash covers `base`, `prepare`, `files/` and `entrypoint`. This keeps the runner's current "run the recipe and commit" approach, so learners need neither BuildKit nor a build context.
- For the `docker` profile, `files/` contains:
  - `usr/local/bin/sandbox-dockerd`: a small supervisor that runs dockerd through the dind entrypoint and restarts it on request. `sandbox-dockerd restart` restarts the daemon without killing the node, and `sandbox-dockerd config-reset` restores the default `daemon.json`. Lessons that edit `daemon.json` need this.
  - `etc/docker/daemon.json`: the default config, restored by a soft reset.
  - `etc/profile.d/switchyard.sh`: the prompt, aliases and message of the day that are hard-coded in `runner/sandbox.ts` today.
- A course or module requirement names a profile, a node count and an optional memory override. The runner only starts profiles it finds in `sandboxes/`. **The browser can never name an image, a command or a mount.**
- Only `docker` is built now. `kubernetes`, `linux` and `git` are added as folders when their courses start.

### Nodes

- Node `n` is a container named `switchyard-<profile>-<n>`. Each carries the labels `dev.switchyard=1`, `dev.switchyard.profile=<name>` and `dev.switchyard.node=<n>`.
- Every node joins a user-defined bridge network `switchyard-<profile>` with the network alias `node<n>`, so `docker swarm join node1:2377` works.
- Ports are forwarded from node 1 only.
- Scaling up adds nodes and never touches existing ones. Scaling down only happens on reset.

### Runner behavior

- Only one profile is active at a time. Starting a different profile requires `replace: true`, and the web app asks the learner first.
- A module that needs more nodes than are running asks the learner, then adds them.
- A memory requirement above the current limit needs the sandbox recreated. Without `replace: true` the runner answers `needs-recreate`, and the app asks the learner before sending `replace: true`.
- These stay as today:
  - it listens on `127.0.0.1` only
  - it checks the `Host` and `Origin` headers
  - it requires the pairing code, stored in `~/.config/switchyard/runner.json`
  - after 60 minutes idle it removes the sandbox
  - Ctrl-C removes the sandbox
  - a soft reset keeps pulled images and a hard reset recreates the sandbox
- Flags stay the same (`--port`, `--origin`, `--app-url`, `--memory`, `--cpus`, `--ports`, `--idle`, `--new-token`) with one exception: `--image` is removed, because the base image comes from the profile. `--memory` and `--cpus` override profile defaults.

### Bun runtime

- The WebSocket server moves to `Bun.serve` with `upgrade`, replacing `node:http` and `ws`. Host, Origin and pairing checks run before the upgrade.
- Docker API requests use `fetch(url, { unix: socketPath })`. TCP `DOCKER_HOST` uses plain `fetch`. Windows named pipes are not supported by Bun's `fetch`, so a learner on Windows must run the runner in WSL 2. This is documented.
- Interactive exec opens the socket with `Bun.connect({ unix })`, writes `POST /exec/<id>/start` with `Connection: Upgrade` and `Upgrade: tcp` by hand, reads the `101` response head, and then treats the socket as the raw TTY stream. Spike S1 confirms this first.
- `verify` uses Bun's built-in `WebSocket` client.

### Protocol v2

`PROTOCOL = 2`. If the app finds a v1 runner, it shows "Update the runner: `git pull && bun install`" and does not connect.

```ts
type SandboxReq = { profile: string; nodes: number; memory?: number }

type ClientMsg =
  | { t: "hello"; token: string; protocol: 2 }
  | { t: "sandbox.ensure"; id: number; req: SandboxReq; replace?: boolean }
  | { t: "term.start"; term: string; node: number; cols: number; rows: number }
  | { t: "term.input"; term: string; data: string }
  | { t: "term.resize"; term: string; cols: number; rows: number }
  | { t: "term.close"; term: string }
  | { t: "exec"; id: number; cmd: string; node?: number; timeoutMs?: number }
  | { t: "write"; id: number; path: string; content: string; mode?: number; node?: number }
  | { t: "reset"; id: number; mode: "soft" | "hard" }

type ServerMsg =
  | { t: "welcome"; protocol: 2; version: string; profiles: ProfileInfo[]; sandbox: SandboxInfo }
  | { t: "denied"; reason: string }
  | { t: "sandbox"; sandbox: SandboxInfo }
  | { t: "log"; line: string }
  | { t: "term.data"; term: string; data: string }
  | { t: "term.exit"; term: string; code: number }
  | { t: "result"; id: number; ok: true; data: unknown }
  | { t: "result"; id: number; ok: false; error: string; code?: "profile-mismatch" | "needs-recreate" | "unknown-profile" | "too-many-nodes" }

interface ProfileInfo { name: string; title: string; maxNodes: number }
interface NodeInfo { n: number; container: string; phase: SandboxPhase; engine?: string }
interface SandboxInfo {
  phase: SandboxPhase
  message?: string
  profile: string | null
  memory?: number
  nodes: NodeInfo[]
  ports: number[]
  startedAt?: number
}
```

`node` defaults to 1. `exec` and `write` on a node that doesn't exist return an error.

## 5. Course format changes

### Module IDs become names

Module folders are renamed from `mNN` to topic names, and the order comes from `course.yaml`. The module number shown in the UI is computed from that order. Lesson IDs are unchanged.

| Old | New |
| --- | --- |
| `m01` | `containers-from-zero` |
| `m02` | `configuring-containers` |
| `m03` | `images-and-registries` |
| `m04` | `writing-dockerfiles` |
| `m05` | `buildkit-builds` |
| `m06` | `storage` |
| `m07` | `networking` |
| `m08` | `compose` |
| `m09` | `debugging` |
| `m10` | `security` |
| `m11` | `production` |
| `m12` | `capstone-single-host` |

Exam IDs become `<module-slug>-exam`.

### course.yaml

```yaml
id: docker
title: Docker from zero to production
status: published                      # draft courses appear in dev only
order: 1                               # position in the catalog
tagline: …
level: Beginner to advanced
description: …
sandbox: { profile: docker, nodes: 1 } # or `sandbox: none`
sandboxNotes: >-                       # shown on the course page and the sandbox page
  …
resources: […]
modules:
  - id: containers-from-zero
    part: Foundations                  # optional; groups modules in the sidebar and outline
    aliases: [m01]                     # old IDs; progress and URLs migrate
    title: …
    outcome: …
    sandbox: { nodes: 3 }              # optional; merged over the course's requirement, or `none`
    lessons:
      - id: what-is-a-container
        aliases: [m04/some-old-lesson] # optional, for a lesson that moved from another module
        title: …
        objective: …
```

A lesson's front matter may set `sandbox: none`, or a partial requirement, over its module's. The effective requirement is lesson over module over course. The compiler resolves it into the outline (`Module.sandbox` and `LessonRef.sandbox`), so the shell knows whether to offer the terminal without loading the lesson.

### New and changed blocks

- **`checklist`**, a new gradable block:
  ```yaml
  id: desktop-settings
  title: Check your Desktop settings
  items:
    - id: memory
      text: Set the VM memory to at least 4 GB under **Settings → Resources**.
  ```
  It is complete when every item is ticked. Progress stores it as `ItemState` with `ok` and `self: true`, and the UI labels it "self-checked" rather than "graded".
- **`task` and `exercise`** gain `node?: number` (the default node for their checks and setup) and `optional?: boolean`. Optional items don't count toward lesson completion and can't appear in exams.
- **`Check`** gains `node?: number`.
- **`sh` fences** accept `node=<n>` in the info string (for example ```` ```sh node=2 ````). The Run button then types into that node's terminal tab.
- **Exams:** `practical.tasks` may be empty, and `practical.checklist?: ChecklistItem` is allowed. A module whose effective sandbox is `none` must use a checklist and no tasks.

### Diagrams

- The shared SVG building blocks (today's `src/learn/diagrams/kit.tsx`) move to `@switchyard/diagrams`.
- Each course keeps its own diagrams in `courses/<id>/diagrams/`:
  - `names.json` is a JSON array of names
  - `registry.tsx` exports `DIAGRAMS: Record<string, ComponentType<{ caption?: string }>>`
  - a course test checks that the registry's keys equal `names.json`
- The Vite plugin exposes `loadDiagrams(course)`, which imports that course's `registry.tsx` as one lazy chunk, so one course's diagrams never load for another.

### New validation (fails `check` and the build, with file and line)

- The sandbox profile exists, and node counts don't exceed the profile's `max`.
- `node:` values on checks, tasks, exercises and `sh` fences are no higher than the effective node count.
- Aliases are unique within a course and don't collide with real IDs.
- Checklist item IDs are unique within their block.
- Exams contain no optional tasks.
- A module with no sandbox has no tasks or exercises, and neither does a lesson with `sandbox: none`.
- `status` is `draft` or `published`.
- Reserved IDs are rejected: a module can't be named `resources`, and a lesson can't be named `exam`. Both would collide with routes.

### Progress migration

- `packages/kit/src/aliases.ts` builds an old-key to new-key map from course aliases. For example, `docker/m01/what-is-a-container` becomes `docker/containers-from-zero/what-is-a-container`, and `docker/m01` becomes `docker/containers-from-zero`.
- The web progress store applies the map every time it loads. A key only moves when its target is empty, so running it again changes nothing. `last` is mapped too.
- The store key stays `switchyard.learn.v1`.
- The router resolves an unknown module or lesson ID through the same map and replaces the URL.

## 6. The web app

### Removed

- `src/sim/`, `src/dashboard/`, `src/hooks/use-animated-number.ts`, `src/lib/canvas.ts` (`toHex` moves into the terminal module)
- the `#/sim` routes and the redirects from old simulator links
- simulator copy in `index.html`, `package.json` and the README
- duck-ui components that the app no longer reaches through its imports, directly or through other components. They can be added back with `bunx @gentleduck/cli add <name>`.

### Routes

```
#/                                    catalog
#/learn/<course>                      course outline, grouped by part
#/learn/<course>/resources            course links: search, module and kind filters
#/learn/<course>/<module>             module
#/learn/<course>/<module>/<lesson>    lesson
#/learn/<course>/<module>/exam        exam
#/sandbox                             pairing, active profile, nodes, reset, full terminal
#/progress                            progress per course; export, import and reset
```

`#/resources?…` redirects to `#/learn/docker/resources?…`.

### Pages and behavior

- **Catalog:** one card per published course (drafts too in dev), in `order`. Each card shows the title, tagline, level, lesson count, progress and a sandbox badge. A "Continue" card at the top links the last lesson. Nothing about Docker is hard-coded; the text comes from `course.yaml`.
- **Lesson and exam:**
  - When the effective requirement needs a sandbox and the runner is connected, the app calls `sandbox.ensure`.
  - A `profile-mismatch` or node shortfall shows a confirm dialog ("Switch the sandbox to *Docker Engine*? This removes the current sandbox" or "This module uses 3 nodes. Add 2?").
  - With `sandbox: none`, the terminal dock stays closed and Run buttons are hidden.
- **Terminal dock:** one tab per node (`node1`, `node2`, …) when more than one node is running.
- **Sandbox page:** shows the active profile and its nodes and offers start, switch, reset and pairing. It works for any course.
- **Progress page:** grouped by course.

### Source layout

```
apps/web/
  index.html
  vite.config.ts
  vite/courses.ts          content plugin; imports compile functions from @switchyard/kit
  src/
    main.tsx
    app/                   router, root, shell layout, sidebar, theme toggle, breadcrumbs
    pages/                 catalog, course, module, lesson, exam (+ exam-theory, exam-practical),
                           resources, sandbox, progress, not-found
    blocks/                markdown, callout, code-block, quiz, command, task, exercise,
                           checklist, diagram host, item frame, confirm, status
    sandbox/               runner client, terminal, terminal dock, sandbox status
    progress/              store, alias migration hook
    content/               virtual:courses loaders and hooks
    ui/                    duck-ui
```

- `task.tsx` (310 lines) is split into `task.tsx` and `exercise.tsx`.
- `exam.tsx` (390 lines) is split into `exam.tsx`, `exam-theory.tsx` and `exam-practical.tsx`.
- Behavior not listed in this spec does not change.

## 7. Testing

- **kit** (`bun test`):
  - the existing compiler and grading tests, ported
  - new tests for aliases (map building, idempotent migration, route resolution), checklists, sandbox requirement merging and validation, node bounds, optional items, exam rules and profile parsing
- **runner** (`bun test`): port-list parsing, Host and Origin checks, message validation, profile hashing, and the hand-written exec upgrade parser (fed recorded bytes).
- **web** (`bun test`): router `parse`/`href`, including alias redirects and the old `#/resources` redirect.
- **Content:** `bun run check`, then `bun run verify docker` and `bun run verify docker --negative` with the runner up. Both must match today's results.
- **Manual pass**, listed in the plan:
  - pair
  - open a lesson and run a command
  - pass a task
  - take an exam
  - reset
  - old URL redirect
  - progress import and export
  - open a 3-node module (using a temporary fixture) and check the node tabs

## 8. Order of work

Each step leaves the app working and ends with `build`, `typecheck` and `test` green, then a commit.

1. **Spikes** (S1 to S3 below). Record the results in the plan.
2. **Remove the simulator** in place.
3. **Switch to Bun in place:** pnpm to Bun, vitest to `bun test`, tsx to `bun`. The runner still uses `node:http` and `ws` at this point.
4. **Restructure into the monorepo** with `git mv` so history follows the files. Add Turbo and the tsconfig presets.
5. **Split kit:** move the compiler, grading and protocol into `@switchyard/kit` and split the compiler.
6. **Rework the runner:** Bun APIs, profiles, protocol v2, nodes, `sandbox-dockerd`.
7. **Change the course format:** rename the modules, add aliases and the migration, checklists, optional items, node fields, sandbox requirements, `status` and `part`, and move diagrams into the course.
8. **Update the web app:** catalog, per-course resources, the generic sandbox page, the progress page, terminal tabs and the sandbox confirm flow.
9. **Scaffolding:** the template and `bun run new:course`.
10. **Finishing:** Biome config and the format commit, CI, `vercel.json`, the README, `docs/authoring.md` and `docs/sandboxes.md`.
11. **Full verification:** `verify` and `--negative`, plus the manual pass.

## 9. Spikes and risks

| ID | Question | If it fails |
| --- | --- | --- |
| S1 | Does `Bun.connect({ unix })` with a hand-written upgrade give a working interactive TTY exec against Docker Desktop on macOS and against Docker Engine on Linux? | Keep `node:http` for the hijack only, under Bun, if Bun's `upgrade` event works. Otherwise run the runner on Node and use Bun for everything else. |
| S2 | Do `vite dev` and `vite build` work under `bun --bun`? | Invoke Vite's own bin (Node). Node stays a documented requirement for the web build. |
| S3 | How large is the Biome reformat diff at line width 160? | Adjust the width to minimize churn. |

| Risk | Mitigation |
| --- | --- |
| Moving files loses `git blame` | `git mv` in its own commit, with no content edits. The next commit fixes imports and config. The two commits form one step of §8, and that step is green only after the second. |
| Aliases miss a key and progress is lost | Pure, tested migration; the store only moves keys and never deletes |
| Multi-node sandboxes use a lot of memory (3 × 2 GiB) | The default is 1 node; modules with more nodes ask first; memory is shown on the sandbox page |
| Windows learners can't use named pipes with Bun's `fetch` | Document running the runner in WSL 2 |
