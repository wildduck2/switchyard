# Switchyard platform v2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn Switchyard into a learning-only, multi-course monorepo on Bun and Turborepo. It gets sandbox profiles, multi-node sandboxes, protocol v2 and the new course format, and every existing Docker lesson keeps working.

**Architecture:** Bun workspaces (`apps/*`, `packages/*`, `courses/*`) orchestrated by Turborepo. Pure content logic (types, compiler, grading, protocol, profiles, aliases, and the shared build and validation entry point) lives in `@switchyard/kit` and is consumed as TypeScript source by the Vite app, the Bun runner and the `switchyard` CLI. The runner starts sandboxes only from `sandboxes/<name>/profile.yaml`, as one or more nodes on a private bridge network, and speaks protocol v2 over `Bun.serve`.

**Tech Stack:** Bun 1.3.10 (package manager, runtime, test runner), Turborepo 2.11, Vite 8 (run with `bun --bun`), React 19, Tailwind v4, duck-ui (zinc), Biome 2.5, TypeScript 5.9, `yaml`.

**Spec:** `docs/superpowers/specs/2026-09-27-platform-monorepo-design.md` (read it with this plan). The Docker curriculum spec (`2026-09-27-docker-curriculum-v2-design.md`) is out of scope here, except for the part names used in Task 12.

## Spike results (recorded 2026-09-27)

| ID | Result | Consequence |
| --- | --- | --- |
| S1 | **Pass.** `Bun.connect({ unix })` with a hand-written `POST /exec/<id>/start` (`Connection: Upgrade`, `Upgrade: tcp`) returns `HTTP/1.1 101 UPGRADED`. The socket then carries the raw TTY: `echo`, `stty size` = `30 100` from `ConsoleSize`, and exit code 0. Tested against Docker Desktop 29.6.2 on macOS (`~/.docker/run/docker.sock`) and from `oven/bun:1.3.10` on Linux against `/var/run/docker.sock`. | The runner drops `node:http` and `ws`. |
| S2 | **Pass.** After `bun install`, `bun --bun vite build` builds in 0.85 s and `bun --bun vite` serves the app and `virtual:courses`. The config's relative TypeScript import of the compiler works under Bun. | Web scripts use `bun --bun vite`. Node is not needed. |
| S3 | **160 kept.** Biome at width 160 changes 37 of our files (+1228/−212); 180 gives +976/−201 and 200 gives +869/−225. Most churn comes from long import lists and JSX props that Biome wraps at any width. `src/ui` (duck-ui) changes in all 115 files at every width. | Use `lineWidth: 160` and format `ui/` too. It is generated code, but we own it. |
| S4 | **Pass**, with one fix. A POSIX `sh` supervisor as the entrypoint of `docker:dind` runs `dockerd-entrypoint.sh dockerd` in a loop. `restart` (SIGHUP to the supervisor) brings dockerd back with a changed `daemon.json` in about 13 s, because dockerd waits for running containers to stop. `config-reset` is a no-op when the file is unchanged. With `hosts` set in `daemon.json`, no TCP listener appears. **Fix:** the supervisor runs as PID 1 and would not reap orphaned processes from `docker exec` sessions, so nodes are created with `HostConfig.Init: true`. `DOCKER_TLS_CERTDIR=` is exported by the supervisor, not hard-coded in the runner. | Task 6 and Task 9 |

## Global Constraints

- Root `package.json`: `"packageManager": "bun@1.3.10"` and `"workspaces": ["apps/*", "packages/*", "courses/*"]`. `bun.lock` is committed. `pnpm-lock.yaml`, `tsx`, `vitest`, `ws` and `@types/ws` are gone at the end.
- `bunfig.toml`: `[install] linker = "hoisted"`. Tailwind `@source` paths and Vite resolution then see one `node_modules` at the root.
- Package names: `@switchyard/web`, `@switchyard/runner`, `@switchyard/kit`, `@switchyard/diagrams`, `@switchyard/tsconfig`, `@switchyard/course-<id>`.
- Internal packages have no build step. Their `exports` point at `.ts`/`.tsx` source. Only `apps/web` builds, to `apps/web/dist`.
- `packages/kit/src` must not import React, the DOM, `node:*` or Bun APIs. A kit test enforces this.
- `apps/web/src` must not import `node:*` or `@switchyard/runner`.
- Course packages import only `react` and `@switchyard/diagrams`, and only in `diagrams/`.
- The runner listens on `127.0.0.1` only. It checks `Host` and `Origin` before the upgrade and requires the pairing token from `~/.config/switchyard/runner.json`. It removes the sandbox after 60 idle minutes and on Ctrl-C. The browser never names an image, a command or a mount.
- `PROTOCOL = 2` and `DEFAULT_RUNNER_PORT = 4839`.
- Progress `localStorage` key stays `switchyard.learn.v1`. Migration only moves a key when its target is empty and never deletes.
- Style: 2-space indent, double quotes, no semicolons, trailing commas, line width 160. Match the surrounding comment density: short doc comments on exported things, none on the obvious.
- Copy rules: plain, concrete sentences. No simulator mentions. Nothing Docker-specific in the catalog, the sandbox page or the shell; it comes from `course.yaml` or `profile.yaml`.
- Every task ends with `bun run build`, `bun run typecheck` and `bun run test` green (before Task 4 these are the single-package scripts), then a commit on `feat/platform-v2`.

## Review Focus

1. **Upgrading learners:** a v1 progress store with `docker/m03/...` lesson keys, `docker/m03` exam keys and `last` loads with every key moved to its new module slug. A second load changes nothing. If both the old and the new key exist, both are kept. Tests are in Task 11 (`aliases.test.ts`) and Task 14 (`store.test.ts`).
2. **Old links:** `#/learn/docker/m03`, `#/learn/docker/m03/names-tags-and-digests`, `#/learn/docker/m03/exam` and `#/resources?module=m03&kind=video` land on the new URLs, with the query kept and the module filter mapped. Tests are in Task 14 (`router.test.ts`).
3. **Hostile or malformed runner messages** must not crash the runner or skip auth. This covers non-JSON input, unknown `t`, missing fields, `node: 0`, `node: 1.5`, `node: 99`, a `term` that isn't `node<n>`, `cols: 1e9`, and anything sent before `hello`. The runner ignores these or answers with an error result. Tests are in Task 9 (`messages.test.ts`).
4. **The exec upgrade response** may arrive split across chunks, or with TTY bytes in the same chunk as the `101` head. Or the daemon may answer with a JSON 404/409 instead of `101`. The stream must start with the leftover bytes and the error must carry Docker's message. Tests are in Task 8 (`docker.test.ts`).
5. **Content errors** must fail both `bun run check` and the Vite build with `file:line` and the same message: an unknown sandbox profile, `nodes` above the profile's `max`, `sh node=3` in a 1-node module, an alias that collides with a real id, an optional task in an exam, a task in a `sandbox: none` lesson, and a module named `resources`. Tests are in Task 10 (`course.test.ts`, `lesson.test.ts`) and Task 12 (`build.test.ts`).

---

## File structure (end state)

```
package.json  bunfig.toml  turbo.json  biome.json  vercel.json  bun.lock  README.md
.github/workflows/ci.yml
docs/authoring.md  docs/sandboxes.md
apps/web/
  package.json  tsconfig.json  tsconfig.node.json  index.html  vite.config.ts  duck-ui.config.json  public/favicon.svg
  vite/courses.ts                         content plugin (virtual:courses)
  src/main.tsx  src/index.css  src/vite-env.d.ts
  src/app/        app.tsx  shell.tsx  sidebar.tsx  crumbs.tsx  router.ts  router.test.ts  use-route.ts  logo.tsx  theme-toggle.tsx
  src/pages/      catalog.tsx  course.tsx  module.tsx  lesson.tsx  exam.tsx  exam-theory.tsx  exam-practical.tsx
                  resources.tsx  sandbox.tsx  progress.tsx  not-found.tsx
  src/blocks/     blocks.tsx  markdown.tsx  code-block.tsx  code-editor.tsx  highlight.ts  quiz.tsx  task.tsx  exercise.tsx
                  checks.tsx  checklist.tsx  diagram.tsx  item-frame.tsx  confirm.tsx  status.tsx  resources.tsx
  src/sandbox/    runner-client.ts  terminal.tsx  terminal-dock.tsx  sandbox-status.tsx  sandbox-gate.tsx
  src/progress/   store.ts  store.test.ts
  src/content/    index.ts
  src/lib/utils.ts
  src/ui/…                                duck-ui (pruned)
apps/runner/
  package.json  tsconfig.json
  src/index.ts  docker.ts  profiles.ts  sandbox.ts  server.ts  messages.ts  verify.ts
  test/docker.test.ts  profiles.test.ts  messages.test.ts  server.test.ts
packages/kit/
  package.json  tsconfig.json
  src/types.ts  grading.ts  protocol.ts  profile.ts  aliases.ts  build.ts
  src/compiler/index.ts  errors.ts  yaml.ts  includes.ts  frontmatter.ts  items.ts  blocks.ts  lesson.ts  exam.ts  course.ts  sandbox.ts  resources.ts
  cli/switchyard.ts  cli/fs.ts
  template/course/…
  test/*.test.ts
packages/diagrams/  package.json  tsconfig.json  src/index.tsx
packages/tsconfig/  package.json  base.json  react.json  bun.json
courses/docker/
  package.json  tsconfig.json  course.yaml
  modules/<slug>/<lesson>.md  modules/<slug>/exam.yaml  modules/capstone-single-host/shared/…
  diagrams/names.json  diagrams/registry.tsx  diagrams/registry.test.ts  diagrams/*.tsx
sandboxes/docker/
  profile.yaml
  files/usr/local/bin/sandbox-dockerd  files/etc/docker/daemon.default.json  files/etc/profile.d/switchyard.sh
```

---

### Task 1: Record spikes and prepare the branch

**Files:**
- Modify: `docs/superpowers/plans/2026-09-27-platform-monorepo.md` (this file; spike table already filled)

The spikes already ran and passed (see the table above). Their scripts are throwaway and live in the session scratchpad, not the repo.

- [ ] **Step 1: Commit the plan**

```bash
git add docs/superpowers/plans/2026-09-27-platform-monorepo.md
git commit -m "Plan: platform v2 implementation, with spike results"
```

---

### Task 2: Remove the simulator

**Files:**
- Delete: `src/sim/`, `src/dashboard/`, `src/hooks/use-animated-number.ts`, `src/lib/canvas.ts`
- Modify: `src/app/app.tsx`, `src/app/router.ts`, `src/learn/layout/learn-sidebar.tsx`, `src/learn/pages/home.tsx`, `src/learn/components/terminal.tsx`, `src/learn/components/blocks.tsx`, `src/learn/diagrams/kit.tsx`, `src/index.css`, `index.html`, `package.json`, `README.md`

**Interfaces:**
- Produces: `Route` without `area` (see Step 2), used by every later web task. `--info` CSS token replaces `--pod-1`.

- [ ] **Step 1: Delete the simulator code**

```bash
git rm -r -q src/sim src/dashboard src/hooks/use-animated-number.ts src/lib/canvas.ts
```

- [ ] **Step 2: Simplify the router.** In `src/app/router.ts`:
  - drop `SimPage`, `SIM_PAGES`, the `sim` branch, the old simulator link fallback and `area`
  - rename page `home` to `catalog`
  - update the header comment

  The route type becomes:

```ts
export type Route =
  | { page: "catalog" }
  | { page: "course"; course: string }
  | { page: "module"; course: string; module: string }
  | { page: "lesson"; course: string; module: string; lesson: string }
  | { page: "exam"; course: string; module: string }
  | { page: "sandbox" }
  | { page: "progress" }
  | { page: "resources" }
  | { page: "notfound" }
```

  Update every `route.area === "learn" && …` check in `learn-app.tsx` and `learn-sidebar.tsx`. For example, `route.area === "learn" && "module" in route` becomes `"module" in route`, and `page === "home"` becomes `page === "catalog"`.

- [ ] **Step 3: `app.tsx`** drops `lazy`, `Suspense`, `SimApp` and `Loading`, and renders `<TooltipProvider><LearnApp route={route} query={query} /></TooltipProvider>`.
- [ ] **Step 4: Sidebar.** In `learn-sidebar.tsx`, delete the "Explore" `SidebarGroup` and the `CloudIcon` import.
- [ ] **Step 5: Home.** In `home.tsx`, delete the `#/sim/overview` card and the `CloudIcon` import.
- [ ] **Step 6: Terminal.** Move `toHex` into `src/learn/components/terminal.tsx` as a module-private function. Copy its body from the deleted `canvas.ts`, including the `probe` canvas, and drop the `@/lib/canvas` import.
- [ ] **Step 7: CSS.** In `src/index.css`, replace the 16 `--pod-N` variables in both themes with `--info: #3b7bf0;` (light) and `--info: #60a5fa;` (dark), and add `--color-info: var(--info);` to `@theme inline`. Then replace `var(--pod-1)` with `var(--info)` in `blocks.tsx` (CALLOUT note) and in `diagrams/kit.tsx` (accent tone):

```bash
grep -rl -- "--pod-1" src | xargs sed -i '' 's/--pod-1)/--info)/g'
grep -rn -- "--pod-" src   # expect no output
```

- [ ] **Step 8: Copy.**
  - `index.html` meta description: `Learn by doing: short lessons, a real terminal in a private sandbox, and exams that grade what you actually did.`
  - `package.json` description: the same sentence.
  - `README.md`: delete the simulator sentence from the intro.
- [ ] **Step 9: Verify**

```bash
pnpm build && pnpm test
grep -rniE "sim/|simulator|dashboard" src index.html package.json README.md   # expect no output
```

Expected: the build and 1 test file pass, and grep prints nothing.

- [ ] **Step 10: Commit**

```bash
git add -A && git commit -m "Remove the cloud simulator"
```

---

### Task 3: Switch to Bun in place

**Files:**
- Delete: `pnpm-lock.yaml`
- Create: `bun.lock`, `bunfig.toml`
- Modify: `package.json`, `src/learn/engine/engine.test.ts`, `runner/index.ts`, `runner/verify.ts` (help text only), `tsconfig.node.json`, `tsconfig.runner.json`, `README.md`, `src/learn/components/sandbox-status.tsx`

**Interfaces:**
- Produces: `bun test` as the test runner. Imports come from `bun:test` (`describe`, `it`, `expect`, same API as vitest for our use).

- [ ] **Step 1: Lockfile and linker**

```bash
git rm -q pnpm-lock.yaml
printf '[install]\nlinker = "hoisted"\n' > bunfig.toml
```

- [ ] **Step 2: `package.json`**
  - add `"packageManager": "bun@1.3.10"`
  - remove `tsx`, `vitest`, `@types/node`; add `@types/bun`
  - keep `ws` and `@types/ws` until Task 9
  - scripts:

```json
"scripts": {
  "dev": "bun --bun vite",
  "build": "tsc -b && bun --bun vite build",
  "preview": "bun --bun vite preview",
  "typecheck": "tsc -b --noEmit",
  "runner": "bun runner/index.ts",
  "test": "bun test",
  "verify": "bun runner/verify.ts"
}
```

```bash
bun remove tsx vitest @types/node && bun add -d @types/bun && bun install
```

- [ ] **Step 3: Tests.** In `engine.test.ts`, replace `from "vitest"` with `from "bun:test"`.
- [ ] **Step 4: Types.** In `tsconfig.node.json` and `tsconfig.runner.json`, set `"types": ["bun"]`.
- [ ] **Step 5: Copy.** Replace `pnpm` with `bun run` in `runner/index.ts` (header and `HELP`), `runner/verify.ts` (header and error text) and `README.md`. In `sandbox-status.tsx`, `ConnectSteps` becomes `bun run runner` / `bun run runner --origin …` and "It needs Bun 1.3 or newer."
- [ ] **Step 6: Verify**

```bash
bun run build && bun run typecheck && bun run test
bun run runner --help | head -3
```

Expected: everything passes, and the help prints `Usage: bun run runner [options]`.

- [ ] **Step 7: Commit**

```bash
git add -A && git commit -m "Switch from pnpm to Bun: bun install, bun test, bun for the runner"
```

---

### Task 4: Restructure into the monorepo

Two commits: a move-only commit (so `git log --follow` works), then a wire-up commit. The step is green only after the second.

**Files (moves; left → right):**

| From | To |
| --- | --- |
| `index.html`, `vite.config.ts`, `duck-ui.config.json`, `public/` | `apps/web/…` |
| `vite/courses.ts` | `apps/web/vite/courses.ts` |
| `src/main.tsx`, `src/index.css`, `src/vite-env.d.ts`, `src/lib/utils.ts`, `src/ui/` | `apps/web/src/…` (same relative path) |
| `src/app/{app,logo,router,theme-toggle}.*` | `apps/web/src/app/` |
| `src/learn/layout/learn-app.tsx` | `apps/web/src/app/shell.tsx` |
| `src/learn/layout/learn-sidebar.tsx` | `apps/web/src/app/sidebar.tsx` |
| `src/learn/pages/home.tsx` | `apps/web/src/pages/catalog.tsx` |
| `src/learn/pages/*.tsx` (others) | `apps/web/src/pages/` |
| `src/learn/components/{blocks,code-block,code-editor,confirm,highlight,item-frame,markdown,quiz,resources,status,task}.*` | `apps/web/src/blocks/` |
| `src/learn/components/{sandbox-status,terminal,terminal-dock}.tsx` | `apps/web/src/sandbox/` |
| `src/learn/engine/runner-client.ts` | `apps/web/src/sandbox/runner-client.ts` |
| `src/learn/engine/progress.ts` | `apps/web/src/progress/store.ts` |
| `src/learn/content.ts` | `apps/web/src/content/index.ts` |
| `src/learn/engine/{compiler,grading,types,protocol}.ts` | `packages/kit/src/` |
| `src/learn/engine/engine.test.ts` | `packages/kit/test/engine.test.ts` |
| `src/learn/diagrams/kit.tsx` | `packages/diagrams/src/index.tsx` |
| `src/learn/diagrams/index.tsx` | `courses/docker/diagrams/registry.tsx` |
| `src/learn/diagrams/*.tsx` (others), `names.ts` | `courses/docker/diagrams/` |
| `content/courses/docker/course.yaml` | `courses/docker/course.yaml` |
| `content/courses/docker/mNN/` | `courses/docker/modules/mNN/` |
| `runner/*.ts` | `apps/runner/src/` |
| `tsconfig.app.json` | `apps/web/tsconfig.json` |
| `tsconfig.node.json` | `apps/web/tsconfig.node.json` |
| `tsconfig.runner.json` | `apps/runner/tsconfig.json` |

**Interfaces:**
- Produces:
  - Imports: `@switchyard/kit/types`, `/grading`, `/protocol` and `/compiler` (a file until Task 5), and `@switchyard/diagrams` (exports `Figure`, `Box`, `Arrow`, `Text` and the rest from the old `kit.tsx`).
  - Web alias `@/*` → `apps/web/src/*`.
  - Root scripts `dev build typecheck test check lint format verify runner new:course` (`check`, `lint` and `new:course` are wired in Tasks 12, 15 and 16).

- [ ] **Step 1: Move-only commit.** Run the moves as one script with `git mv`: create the target folders with `mkdir -p`, move the files, change no content. Then:

```bash
git status --short | grep -v '^R' | head   # expect nothing (only renames)
git commit -m "Move files into the monorepo layout (no content changes)"
```

- [ ] **Step 2: `packages/tsconfig`**

`packages/tsconfig/package.json`:
```json
{ "name": "@switchyard/tsconfig", "private": true, "version": "0.0.0", "files": ["*.json"] }
```

`packages/tsconfig/base.json`:
```json
{
  "compilerOptions": {
    "target": "ES2023",
    "lib": ["ES2023"],
    "module": "ESNext",
    "moduleResolution": "bundler",
    "moduleDetection": "force",
    "verbatimModuleSyntax": true,
    "allowImportingTsExtensions": true,
    "resolveJsonModule": true,
    "noEmit": true,
    "skipLibCheck": true,
    "strict": true,
    "noUnusedLocals": true,
    "noUnusedParameters": true,
    "noFallthroughCasesInSwitch": true,
    "noUncheckedSideEffectImports": true,
    "types": []
  }
}
```

`packages/tsconfig/react.json`:
```json
{
  "extends": "./base.json",
  "compilerOptions": { "lib": ["ES2023", "DOM", "DOM.Iterable"], "jsx": "react-jsx", "useDefineForClassFields": true }
}
```

`packages/tsconfig/bun.json`:
```json
{ "extends": "./base.json", "compilerOptions": { "types": ["bun"] } }
```

- [ ] **Step 3: Package manifests**

Root `package.json`:
```json
{
  "name": "switchyard",
  "private": true,
  "type": "module",
  "description": "Learn by doing: short lessons, a real terminal in a private sandbox, and exams that grade what you actually did.",
  "packageManager": "bun@1.3.10",
  "workspaces": ["apps/*", "packages/*", "courses/*"],
  "scripts": {
    "dev": "turbo run dev --filter=@switchyard/web --filter=@switchyard/runner",
    "build": "turbo run build",
    "typecheck": "turbo run typecheck",
    "test": "turbo run test",
    "check": "turbo run check",
    "lint": "turbo run lint",
    "format": "biome format --write .",
    "verify": "bun apps/runner/src/verify.ts",
    "runner": "bun apps/runner/src/index.ts",
    "new:course": "bun packages/kit/cli/switchyard.ts new-course"
  },
  "devDependencies": { "turbo": "^2.11.4", "typescript": "~5.9.3", "@types/bun": "^1.3.10" }
}
```

`packages/kit/package.json` (the `./compiler` entry points at `compiler.ts` until Task 5 changes it to `compiler/index.ts`):
```json
{
  "name": "@switchyard/kit",
  "private": true,
  "version": "0.0.0",
  "type": "module",
  "exports": {
    "./types": "./src/types.ts",
    "./grading": "./src/grading.ts",
    "./protocol": "./src/protocol.ts",
    "./compiler": "./src/compiler.ts"
  },
  "scripts": { "typecheck": "tsc -p tsconfig.json", "test": "bun test" },
  "dependencies": { "yaml": "^2.9.1" },
  "devDependencies": { "@switchyard/tsconfig": "workspace:*", "@types/bun": "^1.3.10", "typescript": "~5.9.3" }
}
```
`packages/kit/tsconfig.json`: `{ "extends": "@switchyard/tsconfig/bun.json", "include": ["src", "cli", "test"] }`

`packages/diagrams/package.json`:
```json
{
  "name": "@switchyard/diagrams",
  "private": true,
  "version": "0.0.0",
  "type": "module",
  "exports": { ".": "./src/index.tsx" },
  "scripts": { "typecheck": "tsc -p tsconfig.json" },
  "dependencies": { "@gentleduck/libs": "^1.0.0" },
  "peerDependencies": { "react": "^19.3.0" },
  "devDependencies": { "@switchyard/tsconfig": "workspace:*", "@types/react": "^19.3.0", "react": "^19.3.0", "typescript": "~5.9.3" }
}
```
`packages/diagrams/tsconfig.json`: `{ "extends": "@switchyard/tsconfig/react.json", "include": ["src"] }`. In `src/index.tsx`, replace `import { cn } from "@/lib/utils"` with `import { cn } from "@gentleduck/libs/cn"`.

`courses/docker/package.json`:
```json
{
  "name": "@switchyard/course-docker",
  "private": true,
  "version": "0.0.0",
  "type": "module",
  "scripts": { "typecheck": "tsc -p tsconfig.json", "test": "bun test" },
  "dependencies": { "@switchyard/diagrams": "workspace:*" },
  "peerDependencies": { "react": "^19.3.0" },
  "devDependencies": { "@switchyard/kit": "workspace:*", "@switchyard/tsconfig": "workspace:*", "@types/bun": "^1.3.10", "@types/react": "^19.3.0", "react": "^19.3.0", "typescript": "~5.9.3" }
}
```
`courses/docker/tsconfig.json`: `{ "extends": "@switchyard/tsconfig/react.json", "compilerOptions": { "types": ["bun"] }, "include": ["diagrams"] }`. In every diagram file, change `from "./kit"` to `from "@switchyard/diagrams"`.

`apps/web/package.json`:
  - name `@switchyard/web`
  - scripts:
    - `dev: bun --bun vite`
    - `build: bun --bun vite build`
    - `preview: bun --bun vite preview`
    - `typecheck: tsc -p tsconfig.json && tsc -p tsconfig.node.json`
    - `test: bun test`
  - `dependencies`: every runtime dependency from the old root `package.json`, plus `@switchyard/kit` and `@switchyard/diagrams` (`workspace:*`)
  - `devDependencies`: vite, `@vitejs/plugin-react`, tailwind, `tw-animate-css`, `@types/react*`, `@types/bun`, typescript, `@switchyard/tsconfig`

`apps/web/tsconfig.json`: `{ "extends": "@switchyard/tsconfig/react.json", "compilerOptions": { "types": ["bun"], "baseUrl": ".", "paths": { "@/*": ["./src/*"] } }, "include": ["src"] }`
`apps/web/tsconfig.node.json`: `{ "extends": "@switchyard/tsconfig/bun.json", "include": ["vite.config.ts", "vite/**/*.ts"] }`

`apps/runner/package.json`:
  - name `@switchyard/runner`
  - scripts:
    - `dev: bun src/index.ts`
    - `typecheck: tsc -p tsconfig.json`
    - `test: bun test`
  - dependencies: `@switchyard/kit`, `yaml`, `ws` (removed in Task 9)
  - devDependencies: `@types/ws`, `@types/bun`, typescript, `@switchyard/tsconfig`

`apps/runner/tsconfig.json`: `{ "extends": "@switchyard/tsconfig/bun.json", "include": ["src", "test"] }`

Delete the root `tsconfig.json`, then create a fresh root `tsconfig.json` with `{ "extends": "@switchyard/tsconfig/base.json", "files": [] }` so editors have a root config.

- [ ] **Step 4: `turbo.json`**

```json
{
  "$schema": "https://turborepo.com/schema.json",
  "ui": "stream",
  "tasks": {
    "dev": { "cache": false, "persistent": true },
    "build": {
      "dependsOn": ["^typecheck"],
      "inputs": ["$TURBO_DEFAULT$", "$TURBO_ROOT$/courses/**", "$TURBO_ROOT$/sandboxes/**"],
      "outputs": ["dist/**"]
    },
    "typecheck": { "dependsOn": ["^typecheck"] },
    "test": { "dependsOn": ["^typecheck"] },
    "check": { "dependsOn": ["^typecheck"], "inputs": ["$TURBO_DEFAULT$", "$TURBO_ROOT$/sandboxes/**"] },
    "lint": {},
    "verify": { "cache": false }
  }
}
```

`build` depends on `^typecheck` so the hash of every package web depends on (kit, diagrams) is part of web's build hash. Courses reach web only through the Vite plugin, so `courses/**` and `sandboxes/**` are explicit inputs.

- [ ] **Step 5: Fix imports.** Rewrite imports with a script, checked with `tsc`:
  - `../engine/types` and `./engine/types` → `@switchyard/kit/types`
  - `../engine/grading` → `@switchyard/kit/grading`
  - `../engine/protocol` → `@switchyard/kit/protocol`
  - `../engine/progress` → `@/progress/store`
  - `../engine/runner-client` → `@/sandbox/runner-client`
  - `../content` → `@/content`
  - `../components/<x>` → `@/blocks/<x>` or `@/sandbox/<x>`
  - `../pages/<x>` → `@/pages/<x>`
  - `./learn-sidebar` → `@/app/sidebar`
  - `@/learn/layout/learn-app` → `@/app/shell`
  - `../diagrams` in `blocks.tsx` → a temporary relative import `../../../../courses/docker/diagrams/registry` (replaced by `loadDiagrams` in Task 12)
  - kit-internal `./types.ts` → `./types`
  - `compiler.ts` in kit imports `./types` only
  - `vite/courses.ts`:
    - imports `@switchyard/kit/compiler` and `../../../courses/docker/diagrams/names.ts`
    - default dir `path.resolve(root, "../../courses")`
    - the per-course scan reads `courses/<id>/modules/*`
  - runner files: imports from `@switchyard/kit/protocol|compiler|grading|types`
  - `verify.ts` root `path.resolve(import.meta.dirname, "../../../courses")` and module dirs under `modules/`
  - test: `import { DIAGRAM_NAMES } from "../diagrams/names"` → a local `const DIAGRAM_NAMES = ["container-vs-vm"]`

Rename the moved components to match their files. In `shell.tsx`, `LearnApp` → `AppShell`. In `sidebar.tsx`, `LearnSidebar` → `AppSidebar`. In `catalog.tsx`, `HomePage` → `CatalogPage`.

- [ ] **Step 6: Vite config** (`apps/web/vite.config.ts`): keep the `@` alias, add `resolve.dedupe: ["react", "react-dom"]` and `server.fs.allow: [path.resolve(import.meta.dirname, "../..")]`, since lessons and diagrams live outside `apps/web`.
- [ ] **Step 7: Tailwind sources** (`apps/web/src/index.css`):

```css
@source "../../../node_modules/@gentleduck/motion/dist";
@source "../../../node_modules/@gentleduck/primitives/dist";
@source "../../../packages/diagrams/src";
@source "../../../courses/*/diagrams";
```

- [ ] **Step 8: Install and verify**

```bash
bun install
bun run build && bun run typecheck && bun run test
bun run build   # second run: expect ">>> FULL TURBO"
grep -o 'fill-\[color-mix(in_oklab,var(--info)_10%' apps/web/dist/assets/*.css | head -1   # diagram classes were scanned
```

Expected: everything passes, the second build is a full cache hit, and grep finds the diagram class.

- [ ] **Step 9: Commit**

```bash
git add -A && git commit -m "Wire up the monorepo: workspaces, Turbo, tsconfig presets, imports"
```

---

### Task 5: Split the compiler and port the tests

**Files:**
- Create:
  - `packages/kit/src/compiler/{index,errors,yaml,includes,frontmatter,items,blocks,lesson,exam,course,resources}.ts`
  - `packages/kit/test/{includes,lesson,items,exam,course,grading,boundaries}.test.ts`
- Delete: `packages/kit/src/compiler.ts`, `packages/kit/test/engine.test.ts`
- Modify: `packages/kit/package.json` (`"./compiler": "./src/compiler/index.ts"`)

**Interfaces:**
- Produces (re-exported from `compiler/index.ts`, same signatures as today):
  - `ContentError`, `expandIncludes`, `compileQuiz`, `compileCommand`, `compileTask`, `compileExercise`, `compileLesson`, `compileExam`, `compileCourse`, `lessonLinks`, `courseResources`, `lessonMinutes`, `resources`
  - Internal helpers in `yaml.ts`: `type Obj`, `yamlAt`, `str`, `list`, `texts`, `regexOk`

- [ ] **Step 1: Split by responsibility**, pure moves:
  - `errors.ts`: `ContentError`
  - `yaml.ts`: `Obj`, `yamlAt`, `str`, `list`, `texts`, `regexOk`
  - `includes.ts`: `INCLUDE`, `expandIncludes`
  - `frontmatter.ts`: `frontmatter`
  - `items.ts`: `checks`, `compileQuiz`, `compileCommand`, `compileTask`, `compileExercise`
  - `blocks.ts`: the fence loop from `compileLesson`, as `parseBlocks(body, bodyLine, file, opts): Block[]` together with the `CALLOUTS`/`ITEMS` sets and the duplicate-id check
  - `lesson.ts`: `compileLesson`, `lessonMinutes`, `lessonLinks`
  - `resources.ts`: `url`, `sources`, `resources`, `links`, `courseResources`
  - `exam.ts`: `compileExam`
  - `course.ts`: `compileCourse`
  - `index.ts`: `export *` of the public names

- [ ] **Step 2: Split the test file** by area, keeping every existing `it` unchanged apart from imports (`from "../src/compiler"`, `from "../src/grading"`).
- [ ] **Step 3: Boundary test** (`packages/kit/test/boundaries.test.ts`):

```ts
import { describe, expect, it } from "bun:test"
import { Glob } from "bun"

const FORBIDDEN = [/from "node:/, /from "bun"/, /\bBun\./, /from "react/, /\bdocument\./, /\bwindow\./]

describe("kit/src stays portable", () => {
  it("imports no node, Bun, React or DOM APIs", async () => {
    const bad: string[] = []
    for await (const f of new Glob("src/**/*.ts").scan({ cwd: `${import.meta.dir}/..` })) {
      const text = await Bun.file(`${import.meta.dir}/../${f}`).text()
      for (const re of FORBIDDEN) if (re.test(text)) bad.push(`${f}: ${re}`)
    }
    expect(bad).toEqual([])
  })
})
```

- [ ] **Step 4: Verify**

```bash
cd packages/kit && bun test && bunx tsc -p tsconfig.json && cd ../.. && bun run build
```

Expected: the same number of tests pass as before, plus the boundary test.

- [ ] **Step 5: Commit**

```bash
git add -A && git commit -m "kit: split the compiler by responsibility and the tests by area"
```

---

### Task 6: Sandbox profiles and the `docker` profile

**Files:**
- Create:
  - `packages/kit/src/profile.ts`, `packages/kit/test/profile.test.ts`
  - `packages/kit/cli/fs.ts`
  - `sandboxes/docker/profile.yaml`
  - `sandboxes/docker/files/usr/local/bin/sandbox-dockerd` (mode 755)
  - `sandboxes/docker/files/etc/docker/daemon.default.json`
  - `sandboxes/docker/files/etc/profile.d/switchyard.sh`
- Modify: `packages/kit/package.json` (exports `"./profile": "./src/profile.ts"`, `"./fs": "./cli/fs.ts"`)

**Interfaces:**
- Produces:

```ts
// packages/kit/src/profile.ts
export interface Profile {
  name: string
  title: string
  description: string
  base: string
  prepare: string
  /** folder next to profile.yaml whose tree is copied into the image before `prepare` runs */
  files?: string
  entrypoint: string[]
  privileged: boolean
  shell: string[]
  workdir: string
  resources: { memory: number; cpus: number }
  nodes: { default: number; max: number }
  ports: number[]
  ready: { run: string; timeout: number }
  reset: string
}
export function parseProfile(src: string, file: string): Profile   // throws ContentError
export function parsePorts(spec: string | (string | number)[]): number[]
// packages/kit/cli/fs.ts (node:fs; used by the Vite plugin, the CLI and the runner)
export function findRoot(from: string): string                      // nearest folder whose package.json has "workspaces"
export function readProfiles(root: string): Map<string, Profile & { dir: string }>
```

- [ ] **Step 1: Write the failing tests** (`packages/kit/test/profile.test.ts`):

```ts
import { describe, expect, it } from "bun:test"

import { ContentError } from "../src/compiler"
import { parsePorts, parseProfile } from "../src/profile"

const base = `
name: docker
title: Docker Engine
description: One engine per node.
base: docker:dind
prepare: apk add bash
entrypoint: [/usr/local/bin/sandbox-dockerd, supervise]
privileged: true
shell: [bash, -l]
workdir: /root/lab
ready: { run: docker info, timeout: 60 }
reset: docker ps -aq | xargs -r docker rm -f
`

describe("parseProfile", () => {
  it("fills defaults", () => {
    const p = parseProfile(base, "p.yaml")
    expect(p).toMatchObject({ name: "docker", resources: { memory: 2048, cpus: 2 }, nodes: { default: 1, max: 1 }, ports: [], files: undefined })
  })
  it("parses ports, nodes and resources", () => {
    const p = parseProfile(`${base}ports: [8080-8082, 9090]\nnodes: { default: 1, max: 3 }\nresources: { memory: 1024, cpus: 1.5 }\nfiles: files/`, "p.yaml")
    expect(p.ports).toEqual([8080, 8081, 8082, 9090])
    expect(p.nodes).toEqual({ default: 1, max: 3 })
    expect(p.resources).toEqual({ memory: 1024, cpus: 1.5 })
    expect(p.files).toBe("files/")
  })
  it("rejects a bad name, missing fields, default above max, and services", () => {
    expect(() => parseProfile(base.replace("name: docker", "name: Docker!"), "p.yaml")).toThrow(ContentError)
    expect(() => parseProfile(base.replace("base: docker:dind\n", ""), "p.yaml")).toThrow(/missing "base"/)
    expect(() => parseProfile(`${base}nodes: { default: 4, max: 3 }`, "p.yaml")).toThrow(/default/)
    expect(() => parseProfile(`${base}services: [{ name: git }]`, "p.yaml")).toThrow(/services/)
  })
})

describe("parsePorts", () => {
  it("expands ranges, drops junk and duplicates", () => {
    expect(parsePorts("8080-8082,9090, 9090,0,70000")).toEqual([8080, 8081, 8082, 9090])
    expect(parsePorts(["8080-8081", 9090])).toEqual([8080, 8081, 9090])
  })
})
```

- [ ] **Step 2: Run to see it fail:** `cd packages/kit && bun test test/profile.test.ts`. Expected: FAIL, cannot find `../src/profile`.
- [ ] **Step 3: Implement `profile.ts`**, using `yamlAt`, `str` and `list` from `compiler/yaml.ts` and `ContentError`:
  - `name` must match `/^[a-z][a-z0-9-]*$/`
  - `entrypoint` and `shell` are arrays of strings
  - `privileged` defaults to false
  - `workdir` defaults to `/root`
  - `resources` defaults to `{ memory: 2048, cpus: 2 }`
  - `nodes` defaults to `{ default: 1, max: 1 }`; both are integers and `1 ≤ default ≤ max ≤ 9`
  - `ready.timeout` defaults to 60
  - a non-empty `services` throws `services are not supported yet`
  - `parsePorts` moves here from `runner/index.ts` (same algorithm plus array input), and the runner imports it from kit
- [ ] **Step 4: Run to see it pass:** `bun test test/profile.test.ts`. Expected: PASS.
- [ ] **Step 5: Implement `cli/fs.ts`.** `findRoot(from)` walks up with `fs.existsSync(path.join(dir, "package.json"))` and checks that `JSON.parse(...).workspaces` exists. `readProfiles(root)` reads `sandboxes/*/profile.yaml`, calls `parseProfile(text, relPath)`, checks that `profile.name` equals the folder name, and returns a `Map` keyed by name with `dir` set to the absolute folder.
- [ ] **Step 6: Create the `docker` profile files.**

  `sandboxes/docker/profile.yaml`: exactly the YAML in spec §4, with `files: files/` and `nodes: { default: 1, max: 3 }`.

  `sandboxes/docker/files/etc/docker/daemon.default.json`:
```json
{ "hosts": ["unix:///var/run/docker.sock"] }
```

  `sandboxes/docker/files/etc/profile.d/switchyard.sh`: the `PROFILE` text from today's `runner/sandbox.ts`, with the prompt host changed from `sandbox` to `\h`, so the prompt reads `learner@node1`:

```sh
# Switchyard sandbox shell setup
export PS1='\[\e[1;32m\]learner@\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
export HISTFILE=/root/.bash_history
alias ll='ls -la'
if [ -n "$BASH_VERSION" ] && [ -f /usr/share/bash-completion/bash_completion ]; then . /usr/share/bash-completion/bash_completion; fi
if [ -z "$SWITCHYARD_MOTD" ]; then
  export SWITCHYARD_MOTD=1
  printf '\033[2mSwitchyard sandbox: a private Docker host. Nothing here touches your machine.\n'
  printf 'Your files go in /root/lab. Reset the sandbox from the app at any time.\033[0m\n\n'
fi
```

  `sandboxes/docker/files/usr/local/bin/sandbox-dockerd` is the S4 script as tested, with `export DOCKER_TLS_CERTDIR=` added at the start of `supervise`:

```sh
#!/bin/sh
# Runs dockerd inside a Switchyard sandbox node and restarts it on request, so lessons can
# change daemon.json without killing the node.
#
#   sandbox-dockerd supervise      the container's entrypoint
#   sandbox-dockerd restart        restart dockerd and wait until it answers
#   sandbox-dockerd reload         send SIGHUP to dockerd (reloads the options that allow it)
#   sandbox-dockerd config-reset   restore the default daemon.json; restart only if it changed
#   sandbox-dockerd logs [n]       the last n lines of the daemon log (default 50)
set -u
CONF=/etc/docker/daemon.json
DEFAULT=/etc/docker/daemon.default.json
LOG=/var/log/dockerd.log
PIDFILE=/run/sandbox-dockerd.pid

wait_ready() {
  i=0
  while [ "$i" -lt 60 ]; do
    docker info >/dev/null 2>&1 && return 0
    i=$((i + 1))
    sleep 1
  done
  echo "dockerd did not come back within 60 s. See: sandbox-dockerd logs" >&2
  return 1
}

case "${1:-}" in
  supervise)
    # plain unix socket, no TLS: the node is only reachable from its own network
    export DOCKER_TLS_CERTDIR=
    [ -f "$CONF" ] || cp "$DEFAULT" "$CONF"
    echo $$ >"$PIDFILE"
    child=""
    stop=0
    trap 'stop=1; [ -n "$child" ] && kill -TERM "$child" 2>/dev/null' TERM INT
    trap '[ -n "$child" ] && kill -TERM "$child" 2>/dev/null' HUP
    while [ "$stop" -eq 0 ]; do
      dockerd-entrypoint.sh dockerd >>"$LOG" 2>&1 &
      child=$!
      # wait returns early when a trapped signal arrives; keep waiting for the child itself
      while kill -0 "$child" 2>/dev/null; do wait "$child"; done
      child=""
      [ "$stop" -eq 0 ] && sleep 0.5
    done
    ;;
  restart)
    kill -HUP "$(cat "$PIDFILE")" || exit 1
    # wait for the old daemon to go away before waiting for the new one
    i=0
    while [ "$i" -lt 30 ] && docker info >/dev/null 2>&1; do i=$((i + 1)); sleep 0.5; done
    wait_ready
    ;;
  reload)
    kill -HUP "$(cat /var/run/docker.pid)"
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
    echo "usage: sandbox-dockerd supervise|restart|reload|config-reset|logs [n]" >&2
    exit 2
    ;;
esac
```

```bash
chmod +x sandboxes/docker/files/usr/local/bin/sandbox-dockerd
git update-index --chmod=+x sandboxes/docker/files/usr/local/bin/sandbox-dockerd  # after git add
```

- [ ] **Step 7: Profile smoke test.** Add to `packages/kit/test/profile.test.ts`:

```ts
import { readProfiles } from "../cli/fs"
it("the shipped docker profile parses", () => {
  const p = readProfiles(`${import.meta.dir}/../../..`).get("docker")!
  expect(p.nodes.max).toBe(3)
  expect(p.entrypoint).toEqual(["/usr/local/bin/sandbox-dockerd", "supervise"])
})
```

- [ ] **Step 8: Verify and commit**

```bash
bun run test && bun run typecheck
git add -A && git commit -m "Sandbox profiles: kit parser and the docker profile with sandbox-dockerd"
```

---

### Task 7: Protocol v2

**Files:**
- Modify: `packages/kit/src/protocol.ts`, `packages/kit/src/grading.ts` (still re-exports `ExecResult`)

**Interfaces:**
- Produces (the spec §4 types, verbatim, plus helpers):

```ts
export const PROTOCOL = 2
export const DEFAULT_RUNNER_PORT = 4839
export interface SandboxReq { profile: string; nodes: number; memory?: number }
export interface ExecResult { code: number; stdout: string; stderr: string; timedOut?: boolean }
export type SandboxPhase = "starting" | "building" | "ready" | "resetting" | "error" | "stopped"
export interface ProfileInfo { name: string; title: string; maxNodes: number }
export interface NodeInfo { n: number; container: string; phase: SandboxPhase; engine?: string }
export interface SandboxInfo { phase: SandboxPhase; message?: string; profile: string | null; memory?: number; nodes: NodeInfo[]; ports: number[]; startedAt?: number }
export type ErrorCode = "profile-mismatch" | "needs-recreate" | "unknown-profile" | "too-many-nodes"
export type ClientMsg = /* spec §4 */
export type ServerMsg = /* spec §4, result error carries code?: ErrorCode */
export const termId = (node: number) => `node${node}`
export const nodeOfTerm = (term: string): number | null => (/^node([1-9])$/.exec(term) ? Number(term.slice(4)) : null)
export const STOPPED: SandboxInfo = { phase: "stopped", profile: null, nodes: [], ports: [] }
```

The web app and runner stop compiling after this change. That is expected, and Tasks 8, 9 and 13 bring them back. To keep this task green on its own, add `packages/kit/src/protocol-v1.ts` containing today's v1 types. Point the runner and web imports at `@switchyard/kit/protocol-v1` in this commit (add the export). Task 9 deletes `protocol-v1.ts` once the runner and web both use v2.

- [ ] **Step 1: Keep v1 alive.** `git mv packages/kit/src/protocol.ts packages/kit/src/protocol-v1.ts`, add the export `"./protocol-v1"`, update the runner and web imports, and commit (`kit: keep protocol v1 under its own name`).
- [ ] **Step 2: Write `protocol.ts`** with the v2 types above.
- [ ] **Step 3: Test the helpers** (`packages/kit/test/protocol.test.ts`):

```ts
import { expect, it } from "bun:test"
import { nodeOfTerm, termId } from "../src/protocol"

it("maps terms to nodes", () => {
  expect(termId(2)).toBe("node2")
  expect(nodeOfTerm("node3")).toBe(3)
  for (const bad of ["node0", "node10", "node", "x1", "node1 "]) expect(nodeOfTerm(bad)).toBeNull()
})
```

- [ ] **Step 4: Verify and commit**

```bash
bun run test && bun run typecheck && bun run build
git add -A && git commit -m "kit: protocol v2 types"
```

---

### Task 8: Docker client on Bun

**Files:**
- Modify: `apps/runner/src/docker.ts` (rewrite)
- Create: `apps/runner/test/docker.test.ts`

**Interfaces:**
- Produces:

```ts
export class DockerError extends Error { constructor(public status: number, msg: string) }
export interface RequestOpts { body?: unknown; raw?: Uint8Array; contentType?: string; timeoutMs?: number }
/** a hijacked exec connection carrying the raw TTY stream */
export interface RawStream {
  write(data: string | Uint8Array): void
  end(): void
  onData(cb: (chunk: Uint8Array) => void): void
  onClose(cb: () => void): void
}
export class Docker {
  describe(): string
  negotiate(): Promise<{ ApiVersion: string; Version: string }>
  request(method: string, path: string, opts?: RequestOpts): Promise<Response>   // throws DockerError on >= 400
  buffer(method: string, path: string, opts?: RequestOpts): Promise<Buffer>
  json<T>(method: string, path: string, opts?: RequestOpts): Promise<T | null>
  progress(method: string, path: string, opts: RequestOpts, onLine: (o: Record<string, unknown>) => void): Promise<void>
  hijack(path: string, body: unknown): Promise<RawStream>
}
/** find the end of an HTTP response head; null until "\r\n\r\n" has arrived */
export function parseUpgradeHead(buf: Uint8Array): { status: number; headerEnd: number; head: string } | null
export function errorMessage(status: number, body: string): string          // Docker's JSON {message} or the text
export function demux(buf: Buffer): { stdout: string; stderr: string }
export function tarFiles(files: { name: string; content: Uint8Array; mode?: number }[]): Buffer
```

- [ ] **Step 1: Write the failing tests** (`apps/runner/test/docker.test.ts`):

```ts
import { describe, expect, it } from "bun:test"

import { demux, errorMessage, parseUpgradeHead, tarFiles } from "../src/docker"

const enc = (s: string) => new TextEncoder().encode(s)

describe("parseUpgradeHead", () => {
  it("waits for the full head", () => {
    expect(parseUpgradeHead(enc("HTTP/1.1 101 UPGRADED\r\nConnection: Upgrade\r\n"))).toBeNull()
  })
  it("finds the end of the head and keeps TTY bytes that follow in the same chunk", () => {
    const buf = enc("HTTP/1.1 101 UPGRADED\r\nContent-Type: application/vnd.docker.raw-stream\r\nConnection: Upgrade\r\nUpgrade: tcp\r\n\r\n/ # ")
    const h = parseUpgradeHead(buf)!
    expect(h.status).toBe(101)
    expect(new TextDecoder().decode(buf.subarray(h.headerEnd))).toBe("/ # ")
  })
  it("reads an error status", () => {
    expect(parseUpgradeHead(enc('HTTP/1.1 404 Not Found\r\nContent-Type: application/json\r\n\r\n{"message":"No such exec instance"}'))!.status).toBe(404)
  })
})

describe("errorMessage", () => {
  it("prefers Docker's message", () => {
    expect(errorMessage(409, '{"message":"container is not running"}\n')).toBe("container is not running")
    expect(errorMessage(500, "plain text\n")).toBe("plain text")
    expect(errorMessage(502, "")).toBe("Docker answered 502")
  })
})

describe("demux", () => {
  it("splits stdout and stderr frames", () => {
    const frame = (t: number, s: string) => Buffer.concat([Buffer.from([t, 0, 0, 0, 0, 0, 0, s.length]), Buffer.from(s)])
    expect(demux(Buffer.concat([frame(1, "out"), frame(2, "err"), frame(1, "!")]))).toEqual({ stdout: "out!", stderr: "err" })
  })
})

describe("tarFiles", () => {
  it("writes ustar headers with mode and a valid checksum, padded to 512", () => {
    const t = tarFiles([{ name: "etc/a.sh", content: enc("hi\n"), mode: 0o755 }, { name: "b", content: enc("") }])
    expect(t.length % 512).toBe(0)
    expect(t.subarray(0, 8).toString()).toBe("etc/a.sh")
    expect(t.subarray(100, 107).toString()).toBe("0000755")
    const sum = [...t.subarray(0, 512)].reduce((a, b, i) => a + (i >= 148 && i < 156 ? 32 : b), 0)
    expect(Number.parseInt(t.subarray(148, 154).toString(), 8)).toBe(sum)
  })
})
```

- [ ] **Step 2: Run to see it fail:** `cd apps/runner && bun test test/docker.test.ts`. Expected: FAIL, since `parseUpgradeHead`, `errorMessage` and `tarFiles` are not exported.
- [ ] **Step 3: Rewrite `docker.ts`.**
  - **Target:** `resolveTarget()` keeps the unix candidates and `tcp://`. On `win32` or `npipe://` it throws `new Error("Windows named pipes are not supported. Run the runner inside WSL 2.")`.
  - **Requests:** `request` calls `fetch(base + prefix + path, { method, headers, body, unix: socketPath, signal: timeoutMs ? AbortSignal.timeout(timeoutMs) : undefined })`, where `base` is `http://docker` for unix and `http://host:port` for tcp. On `status >= 400` it throws `new DockerError(res.status, errorMessage(res.status, await res.text()))`.
  - **Progress:** `progress` reads `res.body` with `TextDecoderStream`, splits lines and throws on `o.error`.
  - **Hijack:** `hijack` is the S1 code, generalized to a `RawStream`:

```ts
hijack(p: string, body: unknown): Promise<RawStream> {
  const payload = JSON.stringify(body)
  const req = [
    `POST ${this.prefix}${p} HTTP/1.1`, "Host: docker", "Content-Type: application/json", `Content-Length: ${Buffer.byteLength(payload)}`,
    "Connection: Upgrade", "Upgrade: tcp", "", payload,
  ].join("\r\n")
  return new Promise((resolve, reject) => {
    let head = new Uint8Array(0)
    let stream: (RawStream & { emit(b: Uint8Array): void; closed(): void }) | null = null
    const onData: ((b: Uint8Array) => void)[] = []
    const onClose: (() => void)[] = []
    let pending: Uint8Array[] = []
    const connect = this.target.socketPath ? { unix: this.target.socketPath } : { hostname: this.target.host!, port: this.target.port! }
    Bun.connect({
      ...connect,
      socket: {
        open: (s) => void s.write(req),
        data: (s, chunk) => {
          if (stream) return stream.emit(chunk)
          head = Buffer.concat([head, chunk])
          const h = parseUpgradeHead(head)
          if (!h) return
          if (h.status !== 101) {
            s.end()
            return reject(new DockerError(h.status, errorMessage(h.status, Buffer.from(head.subarray(h.headerEnd)).toString())))
          }
          stream = {
            write: (d) => void s.write(d),
            end: () => s.end(),
            onData: (cb) => {
              onData.push(cb)
              for (const b of pending) cb(b)
              pending = []
            },
            onClose: (cb) => void onClose.push(cb),
            emit: (b) => (onData.length ? onData.forEach((cb) => cb(b)) : pending.push(b)),
            closed: () => onClose.forEach((cb) => cb()),
          }
          if (h.headerEnd < head.length) stream.emit(head.subarray(h.headerEnd))
          resolve(stream)
        },
        close: () => (stream ? stream.closed() : reject(new Error("Docker closed the exec connection before upgrading"))),
        error: (_s, e) => (stream ? stream.closed() : reject(e)),
      },
    }).catch(reject)
  })
}
```

  - **Tar:** `tarFiles` generalizes `tarFile` to many entries (the same header code per entry, then two zero blocks at the end). Entry names may contain `/`, and folders are implied, which Docker's archive endpoint accepts.
- [ ] **Step 4: Run to see it pass:** `bun test test/docker.test.ts`. Expected: PASS.
- [ ] **Step 5: Adapt callers** in `sandbox.ts`:
  - `hijack` now returns a `RawStream`; use `onData`/`onClose` and decode with `new TextDecoder()` and `decode(b, { stream: true })`
  - `tarFile(name, buf, mode)` becomes `tarFiles([{ name, content, mode }])`
  - `buffer` returns a `Buffer`, as before
- [ ] **Step 6: Live check** (Docker running): `bun run runner`, pair the dev app, open a terminal, run `docker version`, pass one task. Stop the runner with Ctrl-C and confirm `docker ps -a --filter label=dev.switchyard` is empty.
- [ ] **Step 7: Commit**

```bash
git add -A && git commit -m "runner: Docker client on fetch and Bun.connect, no node:http"
```

---

### Task 9: Multi-node sandbox, Bun.serve server and verify on protocol v2

**Files:**
- Create:
  - `apps/runner/src/profiles.ts`, `apps/runner/src/messages.ts`
  - `apps/runner/test/profiles.test.ts`, `apps/runner/test/messages.test.ts`, `apps/runner/test/server.test.ts`
- Modify: `apps/runner/src/sandbox.ts` (rewrite), `apps/runner/src/server.ts` (rewrite), `apps/runner/src/index.ts`, `apps/runner/src/verify.ts`, `apps/runner/package.json` (drop `ws`, `@types/ws`)
- Delete: `packages/kit/src/protocol-v1.ts` and its export (after Task 13's client lands in the same commit series; see Step 9)

**Interfaces:**
- Consumes: `Profile`, `parsePorts` (Task 6); `readProfiles`, `findRoot` (Task 6); protocol v2 (Task 7); `Docker`, `RawStream`, `tarFiles` (Task 8).
- Produces:

```ts
// profiles.ts
export interface LoadedProfile { profile: Profile; dir: string; files: { name: string; content: Uint8Array; mode: number }[]; hash: string }
export function loadProfiles(root: string): Map<string, LoadedProfile>
export function profileHash(p: Profile, files: LoadedProfile["files"]): string   // sha256 of base, prepare, entrypoint, then each file (sorted by name): name, mode, content; first 12 hex chars
// sandbox.ts
export class SandboxError extends Error { constructor(message: string, public code?: ErrorCode) }
export interface Overrides { memory?: number; cpus?: number; ports?: number[] }
export interface Shell { write(d: string): void; resize(cols: number, rows: number): void; close(): void; onData(cb: (d: string) => void): void; onExit(cb: (code: number) => void): void }
export class Sandbox extends EventEmitter {   // emits "info" (SandboxInfo)
  info: SandboxInfo
  constructor(docker: Docker, profiles: Map<string, LoadedProfile>, overrides: Overrides, log: (line: string) => void)
  profilesInfo(): ProfileInfo[]
  ensure(req: SandboxReq, replace?: boolean): Promise<SandboxInfo>
  exec(cmd: string, opts?: { node?: number; timeoutMs?: number }): Promise<ExecResult>
  write(path: string, content: string, opts?: { mode?: number; node?: number }): Promise<void>
  reset(mode: "soft" | "hard"): Promise<void>
  openShell(node: number, cols: number, rows: number): Promise<Shell>
  removeStale(): Promise<void>
  destroy(): Promise<void>
}
// messages.ts
export function parseClientMsg(raw: string | Buffer): ClientMsg | null   // validates shape and ranges
// server.ts
export function hostOk(host: string | null, port: number): boolean
export function originOk(origin: string | null, allowed: string[]): boolean
export function startServer(sandbox: Sandbox, opts: ServerOptions, log: (s: string) => void): Bun.Server
```

- [ ] **Step 1: Failing tests for messages** (`apps/runner/test/messages.test.ts`):

```ts
import { describe, expect, it } from "bun:test"
import { parseClientMsg as p } from "../src/messages"

const j = (o: unknown) => JSON.stringify(o)

describe("parseClientMsg", () => {
  it("accepts well-formed messages", () => {
    expect(p(j({ t: "hello", token: "abc", protocol: 2 }))).toEqual({ t: "hello", token: "abc", protocol: 2 })
    expect(p(j({ t: "sandbox.ensure", id: 1, req: { profile: "docker", nodes: 3 }, replace: true }))).toMatchObject({ req: { profile: "docker", nodes: 3 } })
    expect(p(j({ t: "term.start", term: "node2", node: 2, cols: 80, rows: 24 }))).toMatchObject({ node: 2 })
    expect(p(j({ t: "exec", id: 4, cmd: "true" }))).toEqual({ t: "exec", id: 4, cmd: "true" })
    expect(p(j({ t: "write", id: 5, path: "/a", content: "x", mode: 0o755, node: 1 }))).toMatchObject({ mode: 493 })
  })
  it("rejects junk", () => {
    for (const bad of [
      "not json",
      j(null),
      j([]),
      j({ t: "nope" }),
      j({ t: "exec", id: "1", cmd: "x" }),
      j({ t: "exec", id: 1 }),
      j({ t: "exec", id: 1, cmd: "x", node: 0 }),
      j({ t: "exec", id: 1, cmd: "x", node: 1.5 }),
      j({ t: "exec", id: 1, cmd: "x", node: 99 }),
      j({ t: "term.start", term: "shell", node: 1, cols: 80, rows: 24 }),
      j({ t: "term.start", term: "node1", node: 2, cols: 80, rows: 24 }),
      j({ t: "term.resize", term: "node1", cols: 1e9, rows: 24 }),
      j({ t: "sandbox.ensure", id: 1, req: { profile: "../x", nodes: 1 } }),
      j({ t: "sandbox.ensure", id: 1, req: { profile: "docker", nodes: 0 } }),
      j({ t: "reset", id: 1, mode: "nuke" }),
      j({ t: "write", id: 1, path: "relative", content: "" }),
    ])
      expect(p(bad)).toBeNull()
  })
})
```

  Ranges:
  - `id` is a non-negative safe integer
  - `node` is an integer from 1 to 9
  - `term` is `node<n>`, and for `term.start` it must equal `termId(node)`
  - `cols` and `rows` are integers from 1 to 1000
  - `timeoutMs` is from 1 to 300 000
  - `mode` is from 0 to 0o7777
  - `path` is absolute
  - `profile` matches `/^[a-z][a-z0-9-]*$/`
  - `nodes` is from 1 to 9 and `memory` from 128 to 65 536
  - `cmd`, `data` and `content` are strings
  - unknown extra keys are dropped: the parser builds a fresh object, it doesn't return the input
- [ ] **Step 2: Failing tests for the server helpers and profile hash**

```ts
// apps/runner/test/server.test.ts
import { expect, it } from "bun:test"
import { hostOk, originOk } from "../src/server"
it("checks host and origin", () => {
  expect(hostOk("127.0.0.1:4839", 4839)).toBe(true)
  expect(hostOk("localhost:4839", 4839)).toBe(true)
  expect(hostOk("evil.test:4839", 4839)).toBe(false)
  expect(hostOk("127.0.0.1:4840", 4839)).toBe(false)
  expect(hostOk(null, 4839)).toBe(false)
  expect(originOk(null, [])).toBe(true)
  expect(originOk("http://localhost:5173", [])).toBe(true)
  expect(originOk("https://switchyard.vercel.app", ["https://switchyard.vercel.app"])).toBe(true)
  expect(originOk("https://evil.test", ["https://switchyard.vercel.app"])).toBe(false)
  expect(originOk("http://localhost.evil.test", [])).toBe(false)
})
// apps/runner/test/profiles.test.ts
import { expect, it } from "bun:test"
import { findRoot } from "@switchyard/kit/fs"
import { loadProfiles, profileHash } from "../src/profiles"
it("hashes the recipe and the files", () => {
  const d = loadProfiles(findRoot(import.meta.dir)).get("docker")!
  expect(d.hash).toMatch(/^[0-9a-f]{12}$/)
  expect(d.files.find((f) => f.name === "usr/local/bin/sandbox-dockerd")?.mode).toBe(0o755)
  const changed = [...d.files.slice(1), { ...d.files[0], content: new TextEncoder().encode("x") }]
  expect(profileHash(d.profile, changed)).not.toBe(d.hash)
  expect(profileHash({ ...d.profile, prepare: "echo" }, d.files)).not.toBe(d.hash)
})
```

- [ ] **Step 3: Run to see them fail:** `cd apps/runner && bun test`. Expected: FAIL (modules missing).
- [ ] **Step 4: Implement `messages.ts` and `profiles.ts`**, then rerun: PASS. `loadProfiles` walks `dir/<files>` recursively with `fs.readdirSync(…, { recursive: true, withFileTypes: true })`. It reads each file's mode as `stat.mode & 0o777` and uses posix relative names.
- [ ] **Step 5: Rewrite `sandbox.ts`.** Keep the existing error handling and messages where they still apply. Behavior:
  - **State:**
    - `active: { lp: LoadedProfile; memory: number; cpus: number; ports: number[] } | null`
    - `nodes: Map<number, { id: string; name: string }>`
    - `lastReq: SandboxReq | null`
    - `starting: Promise | null`, so ensure calls are serialized
  - **`ensure(req, replace)`:**
    1. `unknown-profile` if the profile is not loaded.
    2. `too-many-nodes` if `req.nodes > profile.nodes.max`.
    3. `memory = Math.max(req.memory ?? 0, overrides.memory ?? profile.resources.memory)`.
    4. With a different active profile: `profile-mismatch` unless `replace`, then `destroy()`.
    5. With the same profile and `memory > active.memory`: `needs-recreate` unless `replace`, then `destroy()` and recreate with `Math.max(req.nodes, nodes.size)` nodes.
    6. Otherwise, add nodes `nodes.size + 1 .. req.nodes` in order.
    7. Set `lastReq = req` and return `info`.
  - **Image:**
    - `prepareImage(lp)` is today's code with the tag `switchyard-sandbox-<name>:<hash>`.
    - The temporary builder container is created from `base` with `Entrypoint: ["sh", "-c"]` and `Cmd: ["set -e\n" + prepare]`.
    - `PUT /containers/<tmp>/archive?path=/` with `tarFiles(lp.files)` runs **before** start.
    - It commits with `Entrypoint: profile.entrypoint`, `Cmd: []`, `WorkingDir: "/root"` and the base image's `Env`/`Volumes`.
    - A failed prepare throws with the last 5 log lines; it no longer falls back to the base image.
  - **Network:** `ensureNetwork(name)` creates `switchyard-<name>` (bridge, label `dev.switchyard=1`) if missing.
  - **`createNode(n)`:**

```ts
const name = `switchyard-${p.name}-${n}`
const first = n === 1
const body = {
  Image: image,
  Hostname: `node${n}`,
  Labels: { [LABEL]: "1", [`${LABEL}.profile`]: p.name, [`${LABEL}.node`]: String(n) },
  ExposedPorts: first ? Object.fromEntries(ports.map((x) => [`${x}/tcp`, {}])) : {},
  HostConfig: {
    Privileged: p.privileged,
    Init: true,
    Memory: memory * 1024 * 1024,
    MemorySwap: memory * 1024 * 1024 * 2,
    NanoCpus: Math.round(cpus * 1e9),
    PidsLimit: 4096,
    NetworkMode: net,
    PortBindings: first ? Object.fromEntries(ports.map((x) => [`${x}/tcp`, [{ HostIp: "127.0.0.1", HostPort: String(x) }]])) : {},
  },
  NetworkingConfig: { EndpointsConfig: { [net]: { Aliases: [`node${n}`] } } },
}
```

    Ports are checked for being free (`portFree`, unchanged) only for node 1.
  - **Readiness:** `waitReady(n)` runs `profile.ready.run` with `sh -c` until exit 0 or `ready.timeout` seconds. It then runs `mkdir -p <workdir>` and sets the node's `phase: "ready"` and `engine: stdout.trim()`.
  - **Info:** `info.phase` is `ready` when every node is ready, `building` while preparing, `starting` while any node is starting, `error` with the message on failure, and `stopped` with no nodes.
  - **`exec` / `write`:** go to node `opts.node ?? 1`. A missing node throws `SandboxError("Node <n> is not running")`. `exec` runs `timeout -s KILL <secs> sh -c <cmd>` with `WorkingDir: "/root"` (unchanged).
  - **`reset("soft")`:** runs `profile.reset` on every node in parallel (`sh -c`, 120 s timeout) and logs `Node <n>: reset finished with exit <code>` when non-zero.
  - **`reset("hard")`:** `destroy()`, then `ensure(lastReq)`.
  - **Shells:** `openShell(node, cols, rows)` is today's code on the node's container. It runs `profile.shell` through `sh -c 'cd <workdir-parent-or-/root>; exec <shell…> || exec sh -l'`, with the same session-id kill on close.
  - **Cleanup:** `removeStale()` removes containers labelled `dev.switchyard` and then networks labelled `dev.switchyard`. `destroy()` removes every node, then the network.
- [ ] **Step 6: Rewrite `server.ts` on `Bun.serve`.**

```ts
export function startServer(sandbox: Sandbox, opts: ServerOptions, log: (s: string) => void) {
  const clients = new Set<ServerWebSocket<Session>>()
  // … broadcast, recentLogs, idle timer: as today
  return Bun.serve<Session, undefined>({
    hostname: "127.0.0.1",
    port: opts.port,
    fetch(req, server) {
      const url = new URL(req.url)
      const host = req.headers.get("host")
      if (url.pathname === "/health" && hostOk(host, opts.port))
        return Response.json({ ok: true, name: "switchyard-runner", version: opts.version, protocol: PROTOCOL }, { headers: { "Cache-Control": "no-store" } })
      if (req.headers.get("upgrade")?.toLowerCase() === "websocket") {
        const origin = req.headers.get("origin")
        if (!hostOk(host, opts.port) || !originOk(origin, opts.origins)) {
          log(`Refused a connection from origin ${origin ?? "(none)"}. Allow it with --origin ${origin ?? ""}`)
          return new Response("Forbidden", { status: 403 })
        }
        if (server.upgrade(req, { data: new Session(sandbox, opts, origin) })) return undefined
        return new Response("Upgrade failed", { status: 400 })
      }
      return new Response(null, { status: 404 })
    },
    websocket: {
      maxPayloadLength: 4 * 1024 * 1024,
      open: (ws) => ws.data.open(ws),
      message: (ws, raw) => ws.data.message(ws, raw),
      close: (ws) => ws.data.close(),
    },
  })
}
```

  `Session` holds `authed`, a 5 s auth timer, `shells: Map<string, Shell>`, `starting: Set<string>` and `pending: Map<string, string[]>`.
  - **Before auth:** only a valid `hello` is accepted. A bad token → `denied` + close 4003. A protocol mismatch → `denied` with "This runner speaks protocol 2 …" + close 4004.
  - **`welcome`:** carries `profiles: sandbox.profilesInfo()` and `sandbox: sandbox.info`. The runner no longer starts a sandbox on hello; the app sends `sandbox.ensure`.
  - **`sandbox.ensure`:** calls `reply(id, () => sandbox.ensure(req, replace))`. The error result carries `code` from `SandboxError`.
  - **Terminals:** `term.start`, `term.input`, `term.resize` and `term.close` work per `term` id. On `sandbox` info changes, shells whose node is gone are closed.
  - **`exec`, `write`, `reset`:** as today, plus `node`.
  - **Close:** closes every shell of the session, then starts the idle timer (unchanged).
  - **Parsing:** every incoming message goes through `parseClientMsg`, and `null` is ignored.
- [ ] **Step 7: `index.ts`.**
  - Remove `--image`.
  - `--memory`, `--cpus` and `--ports` have no default; when given they override the profile.
  - Load `loadProfiles(findRoot(import.meta.dir))` and exit with a clear message if none is found.
  - Print the profile list in the banner (`Profiles      docker (Docker Engine, up to 3 nodes)`).
  - `startServer` returns synchronously and throws on a busy port; keep the same error text.
- [ ] **Step 8: `verify.ts` on the Bun `WebSocket` and v2.**
  - Connect with `new WebSocket(url, { headers: { Origin: … } } as any)`.
  - After `welcome`, for each module in scope, send `sandbox.ensure` with the module's effective requirement (`replace: true`) and wait for all nodes to be ready.
  - Start terminals lazily per node (`term.start`, term `node<n>`), and keep one output buffer per term.
  - Tasks are typed into `node${item.node ?? 1}` and checks run with `node: check.node ?? item.node ?? 1`.
  - Items come from kit's `readOutline`/`buildLesson`/`buildExam` once Task 12 exists. Until then, use the current file walk with `modules/`.
  - Arguments: `bun run verify docker`, `docker/<module>`, `docker/<module> <item-id>`, `--negative`.
  - Checklists are skipped.
- [ ] **Step 9: The web app on v2 (minimal).** To keep the build green, point `apps/web/src/sandbox/runner-client.ts` at v2 in the smallest way:
  - send `protocol: 2`
  - store `profiles` from `welcome`
  - after `welcome`, send `sandbox.ensure` with `{ profile: "docker", nodes: 1 }` (replaced in Task 13)
  - use term id `node1` for every terminal message, and read `sandbox.nodes[0]?.engine` where it read `sandbox.engine`

  Then delete `protocol-v1.ts` and its export.
- [ ] **Step 10: Verify.** Run the unit tests, then with Docker running:

```bash
bun run test && bun run typecheck && bun run build
bun run runner &   # in another terminal
bun run verify docker/m01
bun run verify docker/m01 --negative
docker ps -a --filter label=dev.switchyard --format '{{.Names}}'   # while running: switchyard-docker-1
```

Expected: every m01 item is `ok` in both modes. After Ctrl-C, no `switchyard-*` containers or networks remain.

- [ ] **Step 11: Commit**

```bash
git add -A && git commit -m "runner: profiles, multi-node sandbox, Bun.serve server and verify on protocol v2"
```

---

### Task 10: The new course format in kit

**Files:**
- Modify:
  - `packages/kit/src/types.ts`
  - `packages/kit/src/compiler/{items,blocks,lesson,exam,course}.ts`
  - `packages/kit/test/{items,lesson,exam,course}.test.ts`
- Create: `packages/kit/src/compiler/sandbox.ts`, `packages/kit/test/sandbox.test.ts`

**Interfaces:**
- Consumes: `SandboxReq` (Task 7), `Profile` (Task 6).
- Produces:

```ts
// types.ts (changes only)
export type SandboxSpec = "none" | { profile?: string; nodes?: number; memory?: number }
export interface Check { /* … */ node?: number }
export interface TaskItem { /* … */ node?: number; optional?: boolean }
export interface ExerciseItem { /* … */ node?: number; optional?: boolean }
export interface ChecklistEntry { id: string; text: string }
export interface ChecklistItem { kind: "checklist"; id: string; title: string; intro?: string; items: ChecklistEntry[] }
export type Gradable = QuizItem | CommandItem | TaskItem | ExerciseItem | ChecklistItem
export interface Exam { /* … */ practical: { intro: string; setup?: string; tasks: TaskItem[]; checklist?: ChecklistItem } }
export interface LessonRef { id: string; title: string; objective: string; ready: boolean; minutes?: number; aliases: string[]; sandbox: SandboxReq | null }
export interface Module { id: string; title: string; outcome: string; part?: string; aliases: string[]; sandbox: SandboxReq | null; lessons: LessonRef[]; hasExam: boolean }
export interface Course {
  id: string; title: string; status: "draft" | "published"; order: number
  tagline: string; description: string; level: string
  sandbox: SandboxReq | null; sandboxNotes: string
  modules: Module[]
}
// compiler/sandbox.ts
export type ProfileLimits = ReadonlyMap<string, { nodes: { max: number } }>
export function parseSandboxSpec(v: unknown, file: string, line: number | null): SandboxSpec | undefined
/** lesson over module over course; checks the profile and node limits */
export function mergeSandbox(base: SandboxReq | null, spec: SandboxSpec | undefined, profiles: ProfileLimits, file: string, line: number | null): SandboxReq | null
// compiler/lesson.ts
export interface LessonHead { minutes: number; sandbox?: SandboxSpec }
export function lessonHead(src: string, file: string): LessonHead          // replaces lessonMinutes
export function compileLesson(src: string, file: string, opts?: { diagrams?: readonly string[]; sandbox?: SandboxReq | null }): Lesson
// compiler/exam.ts
export function compileExam(src: string, file: string, opts?: { sandbox?: SandboxReq | null }): Exam
// compiler/course.ts
export function compileCourse(src: string, file: string, heads: Map<string, LessonHead>, exams: Set<string>, profiles: ProfileLimits): Course
export const RESERVED = { module: ["resources"], lesson: ["exam"] } as const
```

`opts.sandbox` semantics: `undefined` skips the sandbox checks (unit tests of other features). `null` means no sandbox, so tasks and exercises are an error. A `SandboxReq` bounds `node` values.

- [ ] **Step 1: Failing tests, sandbox merge** (`packages/kit/test/sandbox.test.ts`):

```ts
import { describe, expect, it } from "bun:test"
import { mergeSandbox, parseSandboxSpec } from "../src/compiler/sandbox"

const P = new Map([["docker", { nodes: { max: 3 } }]])
const course = { profile: "docker", nodes: 1 }

describe("sandbox requirements", () => {
  it("merges lesson over module over course", () => {
    expect(mergeSandbox(course, undefined, P, "f", 1)).toEqual(course)
    expect(mergeSandbox(course, { nodes: 3 }, P, "f", 1)).toEqual({ profile: "docker", nodes: 3 })
    expect(mergeSandbox(course, { memory: 4096 }, P, "f", 1)).toEqual({ profile: "docker", nodes: 1, memory: 4096 })
    expect(mergeSandbox(course, "none", P, "f", 1)).toBeNull()
    expect(mergeSandbox(null, { profile: "docker" }, P, "f", 1)).toEqual({ profile: "docker", nodes: 1 })
  })
  it("rejects unknown profiles, too many nodes and a missing profile", () => {
    expect(() => mergeSandbox(null, { profile: "k8s" }, P, "f", 4)).toThrow(/f:4: unknown sandbox profile "k8s"/)
    expect(() => mergeSandbox(course, { nodes: 4 }, P, "f", 4)).toThrow(/at most 3 nodes/)
    expect(() => mergeSandbox(null, { nodes: 2 }, P, "f", 4)).toThrow(/needs a profile/)
  })
  it("parses specs", () => {
    expect(parseSandboxSpec("none", "f", 1)).toBe("none")
    expect(parseSandboxSpec(undefined, "f", 1)).toBeUndefined()
    expect(() => parseSandboxSpec({ nodes: 0 }, "f", 1)).toThrow(/nodes/)
    expect(() => parseSandboxSpec({ image: "x" }, "f", 1)).toThrow(/unknown key "image"/)
    expect(() => parseSandboxSpec("docker", "f", 1)).toThrow(/none/)
  })
})
```

- [ ] **Step 2: Failing tests, blocks** (add to `lesson.test.ts`):

```ts
const one = { profile: "docker", nodes: 1 }
const three = { profile: "docker", nodes: 3 }
it("compiles a checklist and rejects duplicate entry ids", () => {
  const l = lesson("```checklist\nid: c1\ntitle: Settings\nitems:\n  - id: mem\n    text: Set **memory**\n  - id: cpu\n    text: Set CPUs\n```")
  expect(l.blocks[0]).toEqual({ kind: "checklist", id: "c1", title: "Settings", intro: undefined, items: [{ id: "mem", text: "Set **memory**" }, { id: "cpu", text: "Set CPUs" }] })
  expect(() => lesson("```checklist\nid: c1\ntitle: T\nitems:\n  - { id: a, text: x }\n  - { id: a, text: y }\n```")).toThrow(/duplicate checklist item "a"/)
})
it("bounds node on tasks, checks and sh fences by the effective requirement", () => {
  const task = (extra: string) => `\`\`\`task\nid: t\ntitle: T\ngoal: G\n${extra}checks:\n  - name: c\n    run: "true"\n    node: 2\n\`\`\``
  expect(compileLesson(`---\nid: x\ntitle: X\n---\n${task("node: 3\n")}`, "x.md", { sandbox: three }).blocks[0]).toMatchObject({ node: 3, checks: [{ node: 2 }] })
  expect(() => compileLesson(`---\nid: x\ntitle: X\n---\n${task("")}`, "x.md", { sandbox: one })).toThrow(/x.md:\d+: check "c" uses node 2, but this lesson's sandbox has 1 node/)
  expect(() => compileLesson("---\nid: x\ntitle: X\n---\n```sh node=3\nls\n```", "x.md", { sandbox: three })).not.toThrow()
  expect(() => compileLesson("---\nid: x\ntitle: X\n---\n```sh node=2\nls\n```", "x.md", { sandbox: one })).toThrow(/x.md:5: .*node 2/)
})
it("marks optional items and forbids tasks without a sandbox", () => {
  const t = "```task\nid: t\ntitle: T\ngoal: G\noptional: true\nchecks:\n  - { name: c, run: 'true' }\n```"
  expect(compileLesson(`---\nid: x\ntitle: X\n---\n${t}`, "x.md", { sandbox: one }).blocks[0]).toMatchObject({ optional: true })
  expect(() => compileLesson(`---\nid: x\ntitle: X\n---\n${t}`, "x.md", { sandbox: null })).toThrow(/has no sandbox/)
})
it("reads the lesson head", () => {
  expect(lessonHead("---\nid: x\ntitle: X\nminutes: 7\nsandbox: none\n---\n", "x.md")).toEqual({ minutes: 7, sandbox: "none" })
})
```

- [ ] **Step 3: Failing tests, exam and course** (add to `exam.test.ts` and `course.test.ts`):

```ts
// exam.test.ts
const exam = (practical: string) => `id: e\ntitle: E\nquestions:\n  - id: q\n    question: Q\n    options: [a, { text: b, correct: true }]\npractical:\n${practical}`
it("allows a practical checklist and forbids optional tasks", () => {
  const e = compileExam(exam("  checklist:\n    id: pc\n    title: Do it\n    items: [{ id: a, text: A }]\n"), "e.yaml", { sandbox: null })
  expect(e.practical).toMatchObject({ tasks: [], checklist: { id: "pc" } })
  expect(() => compileExam(exam("  tasks:\n    - { id: t, title: T, goal: G, optional: true, checks: [{ name: c, run: 'true' }] }\n"), "e.yaml", { sandbox: { profile: "docker", nodes: 1 } })).toThrow(/optional/)
  expect(() => compileExam(exam("  tasks:\n    - { id: t, title: T, goal: G, checks: [{ name: c, run: 'true' }] }\n"), "e.yaml", { sandbox: null })).toThrow(/no sandbox/)
  expect(() => compileExam(exam("  intro: nothing\n"), "e.yaml", { sandbox: null })).toThrow(/needs a practical checklist/)
})
// course.test.ts
const P = new Map([["docker", { nodes: { max: 3 } }]])
const yaml = (mods: string, top = "sandbox: { profile: docker, nodes: 1 }") => `id: c\ntitle: C\n${top}\nmodules:\n${mods}`
const heads = (...keys: string[]) => new Map(keys.map((k) => [k, { minutes: 5 }]))
it("resolves status, order, parts, aliases and sandbox per module and lesson", () => {
  const c = compileCourse(
    yaml("  - id: basics\n    part: Foundations\n    aliases: [m01]\n    title: B\n    lessons:\n      - { id: a, title: A }\n      - { id: b, title: B, aliases: [m09/old-b] }\n  - id: swarm\n    title: S\n    sandbox: { nodes: 3 }\n    lessons:\n      - { id: s, title: S }\n"),
    "course.yaml",
    new Map([["basics/a", { minutes: 5 }], ["basics/b", { minutes: 5, sandbox: "none" }], ["swarm/s", { minutes: 5 }]]),
    new Set(["basics"]),
    P,
  )
  expect(c).toMatchObject({ status: "published", order: 100, sandbox: { profile: "docker", nodes: 1 } })
  expect(c.modules[0]).toMatchObject({ part: "Foundations", aliases: ["m01"], sandbox: { nodes: 1 }, hasExam: true })
  expect(c.modules[0].lessons[1]).toMatchObject({ aliases: ["m09/old-b"], sandbox: null })
  expect(c.modules[1].lessons[0].sandbox).toEqual({ profile: "docker", nodes: 3 })
})
it("rejects reserved ids, bad slugs, bad status and alias collisions", () => {
  const bad = (mods: string, top?: string) => () => compileCourse(yaml(mods, top), "course.yaml", heads(), new Set(), P)
  expect(bad("  - { id: resources, title: R, lessons: [] }\n")).toThrow(/reserved/)
  expect(bad("  - { id: m, title: M, lessons: [{ id: exam, title: E }] }\n")).toThrow(/reserved/)
  expect(bad("  - { id: Bad_Id, title: M, lessons: [] }\n")).toThrow(/lowercase/)
  expect(bad("  - { id: m, title: M, lessons: [] }\n", "status: live")).toThrow(/draft or published/)
  expect(bad("  - { id: a, title: A, lessons: [] }\n  - { id: b, title: B, aliases: [a], lessons: [] }\n")).toThrow(/alias "a" .* collides/)
  expect(bad("  - { id: a, title: A, aliases: [x], lessons: [] }\n  - { id: b, title: B, aliases: [x], lessons: [] }\n")).toThrow(/alias "x" .* twice/)
  expect(bad("  - { id: m, title: M, sandbox: { nodes: 4 }, lessons: [] }\n")).toThrow(/at most 3/)
})
```

- [ ] **Step 4: Run to see them fail:** `cd packages/kit && bun test`. Expected: the new tests FAIL.
- [ ] **Step 5: Implement.**
  - **`sandbox.ts`:**
    - `parseSandboxSpec` accepts `undefined`, `"none"`, or a mapping with only `profile|nodes|memory`. `nodes` is an integer from 1 to 9 and `memory` an integer from 128 to 65 536.
    - `mergeSandbox`:
      - `undefined` → base
      - `"none"` → null
      - a mapping → `{ profile: spec.profile ?? base?.profile, nodes: spec.nodes ?? base?.nodes ?? 1, memory: spec.memory ?? base?.memory }`, with `memory` dropped when undefined
      - errors are `needs a profile`, `unknown sandbox profile "<p>"` and `"<p>" allows at most <max> nodes`
  - **`items.ts`:**
    - `node` on task, exercise and check is an integer from 1 to 9 (`"node" must be a whole number from 1 to 9`)
    - `optional: true` on task and exercise
    - `compileChecklist(o, file, line)` requires `id`, `title` and at least one item. Each item has `id` and `text`, item ids are unique, and `intro` is optional.
  - **`blocks.ts`:**
    - `checklist` joins `ITEMS`.
    - `parseBlocks` receives `sandbox: SandboxReq | null | undefined`. With `undefined` there are no checks.
    - With `null`, a task or exercise throws `<file>:<line>: task "<id>" needs a sandbox, but this lesson has no sandbox`.
    - Otherwise every `node` value (task, exercise, each check) is at most `sandbox.nodes`. The message reads `check "<name>" uses node <n>, but this lesson's sandbox has <k> node(s)`.
    - For other fences whose language is `sh|bash|shell` and whose info matches `/\bnode=(\d+)\b/`, the same bound applies.
  - **`lesson.ts`:** `lessonHead` returns `{ minutes, sandbox: parseSandboxSpec(meta.sandbox, file, 2) }` without the `sandbox` key when undefined. `compileLesson` passes `opts.sandbox` through.
  - **`exam.ts`:**
    - `practical.checklist` goes through `compileChecklist`.
    - Optional tasks throw `exams cannot contain optional tasks ("<id>")`.
    - With `opts.sandbox === null`, tasks throw `this module has no sandbox, so the exam practical cannot have tasks`, and a missing checklist throws `this module has no sandbox, so the exam needs a practical checklist`.
    - Ids stay unique across questions, tasks and checklist.
    - `node` on tasks and checks is bounded by `opts.sandbox.nodes`.
  - **`course.ts`:**
    - **Course fields:** `status` (default `published`; otherwise `status must be draft or published`), `order` (default 100), `sandbox` (`parseSandboxSpec` then `mergeSandbox(null, …)`), `sandboxNotes` (default ""). An old-style `sandbox.image` or `sandbox.notes` throws `sandbox: unknown key "image"`.
    - **Ids:** module and lesson ids match `/^[a-z0-9][a-z0-9-]*$/` (`must be lowercase letters, digits and dashes`). Reserved ids throw `module id "resources" is reserved` and `lesson id "exam" is reserved`. Module ids are unique in the course and lesson ids unique in their module.
    - **Parts and effective sandboxes:** `part` is an optional string. The module's effective sandbox is `mergeSandbox(course.sandbox, parseSandboxSpec(mo.sandbox))`, and the lesson's is `mergeSandbox(module.sandbox, heads.get(key)?.sandbox)`. A planned lesson (no head) gets the module's.
    - **Aliases:** gather module aliases (strings, slug format) and lesson aliases (`<module>/<lesson>` or `<lesson>`). A module alias equal to any real module id throws `alias "<a>" of module "<m>" collides with a module id`. A lesson alias equal to a real `<module>/<lesson>` key collides too. Any alias listed twice throws `alias "<a>" is listed twice`.
- [ ] **Step 6: Callers.**
  - `vite/courses.ts`:
    - read heads with `lessonHead`
    - pass `readProfiles(findRoot(root))` limits to `compileCourse`
    - pass `{ diagrams, sandbox: course lesson ref's sandbox }` to `compileLesson`
    - pass `{ sandbox: module.sandbox }` to `compileExam`
    - cache the compiled outline per course so `transform` can find the effective requirement
  - `courses/docker/course.yaml`: replace `sandbox: { image, notes }` with `sandbox: { profile: docker, nodes: 1 }` and move the notes text to `sandboxNotes: >-`.
  - Web: `course.sandbox.notes` → `course.sandboxNotes`.
  - Web `isGradable` gains `"checklist"`, and `Blocks` renders `null` for a checklist until Task 13.
- [ ] **Step 7: Run everything:** `bun run test && bun run typecheck && bun run build`. Expected: PASS, and the Docker course builds unchanged.
- [ ] **Step 8: Commit**

```bash
git add -A && git commit -m "kit: course format v2: status, order, parts, aliases, sandbox requirements, checklists, optional and node"
```

---

### Task 11: Aliases and progress migration

**Files:**
- Create: `packages/kit/src/aliases.ts`, `packages/kit/test/aliases.test.ts`
- Modify: `packages/kit/package.json` (export `./aliases`)

**Interfaces:**
- Consumes: `Course` with `aliases` (Task 10).
- Produces:

```ts
export interface AliasMap {
  /** "<course>/<old module>" → "<course>/<module>" */
  modules: Map<string, string>
  /** "<course>/<old module>/<old lesson>" → "<course>/<module>/<lesson>" */
  lessons: Map<string, string>
}
export function buildAliasMap(courses: readonly Pick<Course, "id" | "modules">[]): AliasMap
export interface ProgressShape { lessons: Record<string, unknown>; exams: Record<string, unknown>; last?: string }
/** move progress kept under old keys; a key only moves when its target is empty. Returns the same object when nothing moved. */
export function migrateProgress<T extends ProgressShape>(s: T, map: AliasMap): T
export function resolveModule(map: AliasMap, course: string, module: string): string | null        // new module id
export function resolveLesson(map: AliasMap, course: string, module: string, lesson: string): { module: string; lesson: string } | null
```

- [ ] **Step 1: Failing tests** (`packages/kit/test/aliases.test.ts`):

```ts
import { describe, expect, it } from "bun:test"
import { buildAliasMap, migrateProgress, resolveLesson, resolveModule } from "../src/aliases"

const courses = [
  {
    id: "docker",
    modules: [
      { id: "containers-from-zero", aliases: ["m01"], lessons: [{ id: "what-is-a-container", aliases: [] }, { id: "moved-in", aliases: ["m04/old-name"] }] },
      { id: "storage", aliases: ["m06"], lessons: [{ id: "volumes", aliases: ["named-volumes"] }] },
    ],
  },
] as never
const map = buildAliasMap(courses)

describe("buildAliasMap", () => {
  it("maps modules, lessons under a module alias, and explicit lesson aliases", () => {
    expect(map.modules.get("docker/m01")).toBe("docker/containers-from-zero")
    expect(map.lessons.get("docker/m01/what-is-a-container")).toBe("docker/containers-from-zero/what-is-a-container")
    expect(map.lessons.get("docker/m04/old-name")).toBe("docker/containers-from-zero/moved-in")
    expect(map.lessons.get("docker/storage/named-volumes")).toBe("docker/storage/volumes")
    expect(map.lessons.get("docker/m06/named-volumes")).toBe("docker/storage/volumes")
  })
})

describe("migrateProgress", () => {
  const v1 = {
    v: 1,
    lessons: { "docker/m01/what-is-a-container": { started: 1, items: { q: { ok: true } } }, "docker/m06/volumes": { started: 2, items: {} } },
    exams: { "docker/m01": { attempts: [], practical: {} } },
    last: "docker/m06/volumes",
  }
  it("moves every old key and last", () => {
    const s = migrateProgress(v1, map)
    expect(Object.keys(s.lessons).sort()).toEqual(["docker/containers-from-zero/what-is-a-container", "docker/storage/volumes"])
    expect(Object.keys(s.exams)).toEqual(["docker/containers-from-zero"])
    expect(s.last).toBe("docker/storage/volumes")
    expect(s.lessons["docker/containers-from-zero/what-is-a-container"]).toBe(v1.lessons["docker/m01/what-is-a-container"])
  })
  it("is idempotent and returns the same object when nothing moves", () => {
    const once = migrateProgress(v1, map)
    expect(migrateProgress(once, map)).toBe(once)
  })
  it("never overwrites a target and never deletes", () => {
    const both = { ...v1, lessons: { ...v1.lessons, "docker/containers-from-zero/what-is-a-container": { started: 9, items: {} } } }
    const s = migrateProgress(both, map)
    expect(s.lessons["docker/containers-from-zero/what-is-a-container"]).toEqual({ started: 9, items: {} })
    expect(s.lessons["docker/m01/what-is-a-container"]).toBeDefined()
  })
  it("does not touch the input", () => {
    const copy = structuredClone(v1)
    migrateProgress(v1, map)
    expect(v1).toEqual(copy)
  })
})

describe("route resolution", () => {
  it("resolves old module and lesson ids", () => {
    expect(resolveModule(map, "docker", "m01")).toBe("containers-from-zero")
    expect(resolveModule(map, "docker", "nope")).toBeNull()
    expect(resolveLesson(map, "docker", "m04", "old-name")).toEqual({ module: "containers-from-zero", lesson: "moved-in" })
    expect(resolveLesson(map, "docker", "m01", "nope")).toBeNull()
  })
})
```

- [ ] **Step 2: Run to see it fail:** `bun test test/aliases.test.ts`. Expected: FAIL (module missing).
- [ ] **Step 3: Implement `aliases.ts`.**
  - **Map:** for each module `m` and each alias `a`, map `modules["c/a"] = "c/m"` and `lessons["c/a/l"] = "c/m/l"` for every lesson `l` in `m`. For each lesson alias `x`:
    - with a `/`: `lessons["c/x"] = "c/m/l"`
    - without a `/`: `lessons["c/m/x"]` and `lessons["c/a/x"]` for each module alias `a`
  - **Migration:** build new `lessons` and `exams` objects only if something moves, and copy the rest of `s` unchanged. `last` maps when it has a mapping.
- [ ] **Step 4: Run to see it pass:** `bun test test/aliases.test.ts`. Expected: PASS.
- [ ] **Step 5: Commit**

```bash
git add -A && git commit -m "kit: alias map, progress migration and route resolution"
```

---

### Task 12: Content rename, shared build entry, diagrams in the course, `switchyard check`

**Files:**
- Move: `courses/docker/modules/mNN` → `courses/docker/modules/<slug>` (table in spec §5)
- Modify: `courses/docker/course.yaml`, `courses/docker/modules/*/exam.yaml` (ids), `apps/web/vite/courses.ts`, `apps/web/src/vite-env.d.ts`, `apps/web/src/blocks/blocks.tsx`
- Create:
  - `packages/kit/src/build.ts`, `packages/kit/test/build.test.ts`
  - `packages/kit/cli/switchyard.ts`
  - `courses/docker/diagrams/names.json`, `courses/docker/diagrams/registry.test.ts`
  - `apps/web/src/blocks/diagram.tsx`
- Delete: `courses/docker/diagrams/names.ts`

**Interfaces:**
- Consumes: Task 10's compile functions and Task 6's `readProfiles`.
- Produces:

```ts
// packages/kit/src/build.ts: the one entry point the Vite plugin and `switchyard check` share
export interface Fs { files(): string[]; read(rel: string): string }         // posix paths relative to the course folder
export interface BuildEnv { folder: string; prefix: string; profiles: ReadonlyMap<string, Profile> }
export interface CourseSource {
  course: Course
  diagrams: string[]
  /** "<module>/<lesson>" → file relative to the course folder */
  lessons: Map<string, string>
  /** module id → exam file */
  exams: Map<string, string>
}
export function readOutline(fs: Fs, env: BuildEnv): CourseSource
export function buildLesson(src: CourseSource, key: string, fs: Fs, env: BuildEnv, seen?: string[]): Lesson
export function buildExam(src: CourseSource, moduleId: string, fs: Fs, env: BuildEnv, seen?: string[]): Exam
export function buildResources(src: CourseSource, fs: Fs, env: BuildEnv): ResourceIndex
/** compile everything; one error per file at most */
export function checkCourse(fs: Fs, env: BuildEnv): { course: Course | null; errors: string[] }
// packages/kit/cli/fs.ts (addition)
export function dirFs(dir: string): Fs
// virtual:courses (vite-env.d.ts)
export const courses: Course[]
export const profiles: { name: string; title: string; description: string; maxNodes: number }[]
export function loadLesson(key: string): Promise<Lesson | null>
export function loadExam(key: string): Promise<Exam | null>
export function loadResources(course: string): Promise<ResourceIndex | null>
export function loadDiagrams(course: string): Promise<Record<string, ComponentType<{ caption?: string }>>>
```

Error paths in `build.ts` are `env.prefix + "/" + rel`, for example `courses/docker/modules/storage/volumes.md:12: …`.

- [ ] **Step 1: Move-only commit** (history follows each module folder):

```bash
cd courses/docker/modules
git mv m01 containers-from-zero; git mv m02 configuring-containers; git mv m03 images-and-registries
git mv m04 writing-dockerfiles;  git mv m05 buildkit-builds;         git mv m06 storage
git mv m07 networking;           git mv m08 compose;                 git mv m09 debugging
git mv m10 security;             git mv m11 production;              git mv m12 capstone-single-host
cd ../../.. && git commit -m "Docker course: rename module folders to topic names (no content changes)"
```

- [ ] **Step 2: `course.yaml`.**
  - Set `status: published` and `order: 1` at the top.
  - Each module gets its new `id`, `aliases: [mNN]` and `part:`:

    | Part | Modules |
    | --- | --- |
    | Foundations | 1–3 |
    | Building images | 4–5 |
    | Data and networks | 6–7 |
    | Multi-container apps | 8 |
    | Operating the Engine | 9 |
    | Security and supply chain | 10 |
    | Production and orchestration | 11 |
    | Capstones | 12 |

  - Exam ids: `sed -i '' 's/^id: m\([0-9][0-9]\)-exam$/…/'` per file, or edit by hand: `id: <slug>-exam`.
  - Search the lessons for text links to `#/learn/docker/m` (none today) and for `#/resources?module=m`, and update any found.
- [ ] **Step 3: Diagram names as JSON.** Write `courses/docker/diagrams/names.json` from `DIAGRAM_NAMES` (a JSON array, same order), then `git rm courses/docker/diagrams/names.ts`. `registry.tsx` drops `DiagramName` and exports `DIAGRAMS: Record<string, ComponentType<{ caption?: string }>>`. Add `courses/docker/diagrams/registry.test.ts`:

```ts
import { expect, it } from "bun:test"
import names from "./names.json"
import { DIAGRAMS } from "./registry"

it("the registry and names.json list the same diagrams", () => {
  expect(Object.keys(DIAGRAMS).sort()).toEqual([...names].sort())
})
```

- [ ] **Step 4: Failing tests for the build entry** (`packages/kit/test/build.test.ts`, an in-memory `Fs`):

```ts
import { describe, expect, it } from "bun:test"
import { buildExam, buildLesson, checkCourse, readOutline, type Fs } from "../src/build"
import { parseProfile } from "../src/profile"

const profile = parseProfile("name: docker\ntitle: D\ndescription: d\nbase: b\nprepare: p\nentrypoint: [x]\nshell: [sh]\nready: { run: 'true' }\nreset: 'true'\nnodes: { default: 1, max: 3 }", "p.yaml")
const env = { folder: "demo", prefix: "courses/demo", profiles: new Map([["docker", profile]]) }
const mem = (files: Record<string, string>): Fs => ({ files: () => Object.keys(files), read: (p) => { if (!(p in files)) throw new Error("missing"); return files[p] } })
const course = "id: demo\ntitle: Demo\nsandbox: { profile: docker, nodes: 1 }\nmodules:\n  - id: one\n    title: One\n    lessons:\n      - { id: hello, title: Hello }\n  - id: swarm\n    title: Swarm\n    sandbox: { nodes: 3 }\n    lessons:\n      - { id: join, title: Join }\n"
const lesson = (id: string, body = "Hi") => `---\nid: ${id}\ntitle: T\n---\n${body}\n`

describe("build", () => {
  it("reads the outline and compiles lessons with their effective sandbox", () => {
    const fs = mem({ "course.yaml": course, "diagrams/names.json": "[]", "modules/one/hello.md": lesson("hello"), "modules/swarm/join.md": lesson("join", "```sh node=3\ndocker swarm join\n```") })
    const src = readOutline(fs, env)
    expect(src.course.modules[1].lessons[0]).toMatchObject({ ready: true, sandbox: { nodes: 3 } })
    expect(buildLesson(src, "swarm/join", fs, env).id).toBe("join")
  })
  it("reports file:line errors with the course prefix, one per file", () => {
    const fs = mem({
      "course.yaml": course,
      "diagrams/names.json": "[]",
      "modules/one/hello.md": lesson("hello", "```sh node=2\nls\n```\n```diagram nope\n```"),
      "modules/swarm/join.md": lesson("wrong-id"),
      "modules/one/stray.md": lesson("stray"),
    })
    const { errors } = checkCourse(fs, env)
    expect(errors).toEqual([
      expect.stringMatching(/^courses\/demo\/modules\/one\/hello\.md:5: .*node 2/),
      expect.stringMatching(/^courses\/demo\/modules\/one\/stray\.md: .*not listed in course\.yaml/),
      expect.stringMatching(/^courses\/demo\/modules\/swarm\/join\.md:2: .*must match the file name/),
    ])
  })
  it("rejects a course whose id does not match its folder, and unknown profiles", () => {
    expect(checkCourse(mem({ "course.yaml": course.replace("id: demo", "id: other") }), env).errors[0]).toMatch(/courses\/demo\/course\.yaml: id "other" must match its folder "demo"/)
    expect(checkCourse(mem({ "course.yaml": course.replace("profile: docker", "profile: k8s") }), env).errors[0]).toMatch(/unknown sandbox profile "k8s"/)
  })
  it("expands includes relative to the module folder", () => {
    const fs = mem({ "course.yaml": course, "modules/one/hello.md": lesson("hello"), "modules/one/exam.yaml": "id: e\ntitle: E\nquestions:\n  - id: q\n    question: Q\n    options: [a, { text: b, correct: true }]\npractical:\n  tasks:\n    - id: t\n      title: T\n      goal: G\n      setup: |\n        @include shared/setup.sh\n      checks: [{ name: c, run: 'true' }]\n", "modules/one/shared/setup.sh": "echo hi\n" })
    const seen: string[] = []
    expect(buildExam(readOutline(fs, env), "one", fs, env, seen).practical.tasks[0].setup).toBe("echo hi")
    expect(seen).toEqual(["modules/one/shared/setup.sh"])
  })
})
```

- [ ] **Step 5: Run to see it fail:** `cd packages/kit && bun test test/build.test.ts`. Expected: FAIL (module missing).
- [ ] **Step 6: Implement `build.ts`.**
  - **`readOutline`:**
    - lesson files are `modules/<m>/<l>.md` (depth exactly 2) and exams are `modules/<m>/exam.yaml`
    - heads come from `lessonHead`
    - `diagrams` = `JSON.parse(read("diagrams/names.json"))` if listed, else `[]`
    - `compileCourse(read("course.yaml"), prefix + "/course.yaml", heads, exams, env.profiles)`
    - check `course.id === env.folder`
    - rethrow errors as `ContentError` with the prefixed path
  - **`buildLesson`:**
    - `expandIncludes` on the source, using a reader on `fs`
    - `compileLesson(text, prefix/rel, { diagrams, sandbox: lessonRef.sandbox })`
    - check the frontmatter id against the file name (`frontmatter id "<id>" must match the file name "<name>"`)
  - **`buildExam`:** the same with `compileExam(…, { sandbox: module.sandbox })`.
  - **`buildResources`:** today's resources-index logic (`courseResources` and `lessonLinks` per lesson).
  - **`checkCourse`:**
    - `readOutline`; on failure, return that one error
    - for every lesson and exam, try the build and push the first error per file
    - every `.md` directly under a module folder must be listed in `course.yaml` (`is not listed in course.yaml`)
    - sort errors by path
  - **`dirFs(dir)`** in `cli/fs.ts`: `files()` = recursive readdir as posix relative paths, ignoring `node_modules`; `read(rel)` = `fs.readFileSync(path.join(dir, rel), "utf8")`.
- [ ] **Step 7: Run to see it pass:** `bun test test/build.test.ts`. Expected: PASS.
- [ ] **Step 8: Rewrite the Vite plugin** (`apps/web/vite/courses.ts`) on `build.ts`.
  - **Cache:** `cache: Map<folder, { dir, fs, env, src }> | null`, filled lazily by scanning `<root>/courses/*/course.yaml`, and cleared in `handleHotUpdate` for any file under `courses/` or `sandboxes/`.
  - **`virtual:courses`:**
    - `courses`: published courses, plus drafts when `config.command === "serve"`, sorted by `order` then `title`
    - `profiles`: `[...readProfiles(root).values()].map(({ name, title, description, nodes }) => ({ name, title, description, maxNodes: nodes.max }))`
    - lesson loaders `import("<abs>.md")`, exam loaders, `loadResources` → `import("virtual:course-resources/<id>")`
    - `loadDiagrams`: `const diagrams = { "<id>": () => import("<abs>/diagrams/registry.tsx") }` for courses that have one, and `loadDiagrams = (c) => (diagrams[c] ? diagrams[c]().then((m) => m.DIAGRAMS) : Promise.resolve({}))`
  - **`virtual:course-resources/<id>`:** `export default buildResources(...)`.
  - **`transform`:** for `.md` or `exam.yaml` under `courses/<id>/modules/`, find the course, compute `key`, and return `export default ${JSON.stringify(buildLesson(…))}` (or `buildExam`). Add every `seen` include to the watch list.
  - **Errors:** thrown `ContentError`s fail the build and show in the dev overlay.
  - Update `vite-env.d.ts` to the `virtual:courses` declaration in Interfaces, importing types from `@switchyard/kit/types`.
- [ ] **Step 9: Diagram host** (`apps/web/src/blocks/diagram.tsx`):

```tsx
import type { ComponentType } from "react"
import { useEffect, useState } from "react"
import { loadDiagrams } from "virtual:courses"

import { Skeleton } from "@/ui/skeleton"

type Registry = Record<string, ComponentType<{ caption?: string }>>
const cache = new Map<string, Registry>()

/** a course's diagram registry, loaded once per course as its own chunk */
function useDiagrams(course: string) {
  const [reg, setReg] = useState(() => cache.get(course) ?? null)
  useEffect(() => {
    if (cache.has(course)) return setReg(cache.get(course)!)
    let alive = true
    loadDiagrams(course).then((r) => {
      cache.set(course, r)
      if (alive) setReg(r)
    })
    return () => {
      alive = false
    }
  }, [course])
  return reg
}

export function Diagram({ course, name, caption }: { course: string; name: string; caption?: string }) {
  const reg = useDiagrams(course)
  if (!reg) return <Skeleton className="my-7 h-56 w-full rounded-xl" />
  const D = reg[name]
  return D ? <D caption={caption} /> : null
}
```

  `blocks.tsx` renders `<Diagram course={lessonKey.split("/")[0]} name={b.name} caption={b.caption} />` and drops the registry import.
- [ ] **Step 10: `switchyard check` CLI** (`packages/kit/cli/switchyard.ts`):

```ts
#!/usr/bin/env bun
/**
 * switchyard check <course-dir>     compile and validate every lesson and exam of a course
 * switchyard new-course <id>        scaffold courses/<id> from the template
 */
import path from "node:path"

import { checkCourse } from "../src/build"
import { dirFs, findRoot, readProfiles } from "./fs"

const [cmd, arg] = process.argv.slice(2)
if (cmd === "check") {
  const dir = path.resolve(arg ?? ".")
  const root = findRoot(dir)
  const { course, errors } = checkCourse(dirFs(dir), { folder: path.basename(dir), prefix: path.relative(root, dir), profiles: readProfiles(root) })
  for (const e of errors) console.error(e)
  if (errors.length) process.exit(1)
  const lessons = course!.modules.flatMap((m) => m.lessons).filter((l) => l.ready).length
  console.log(`${course!.id}: ${course!.modules.length} modules, ${lessons} lessons OK`)
} else if (cmd === "new-course") {
  await (await import("./new-course")).newCourse(arg)
} else {
  console.error("usage: switchyard check <course-dir> | switchyard new-course <id>")
  process.exit(2)
}
```

  Add `"bin": { "switchyard": "cli/switchyard.ts" }` to kit's `package.json` and `"check": "switchyard check ."` to `courses/docker/package.json`, then run `bun install` to link the bin. `new-course.ts` arrives in Task 15; until then the branch prints `new-course is not available yet` and exits 2.
- [ ] **Step 11: Verify**

```bash
bun run check        # docker: 12 modules, 80 lessons OK
bun run test && bun run typecheck && bun run build
ls apps/web/dist/assets | grep -i registry   # one diagram chunk for the course
```

  Then make one deliberate error (`sh node=2` in a lesson) and confirm that both `bun run check` and `bun run build` fail with the same `file:line: message`. Revert it.
- [ ] **Step 12: Commit**

```bash
git add -A && git commit -m "Docker course on topic names with aliases and parts; shared build entry, per-course diagrams, switchyard check"
```

---

### Task 13: Web sandbox v2: runner client, node tabs, requirement flow, checklist, node-aware blocks

**Files:**
- Modify:
  - `apps/web/src/sandbox/runner-client.ts` (rewrite of the terminal and request parts)
  - `apps/web/src/sandbox/terminal.tsx`, `terminal-dock.tsx`, `sandbox-status.tsx`
  - `apps/web/src/blocks/code-block.tsx`, `markdown.tsx`, `blocks.tsx`, `quiz.tsx` (unchanged API)
  - `apps/web/src/pages/lesson.tsx`, `exam.tsx`, `sandbox.tsx`
  - `apps/web/src/app/shell.tsx`
  - `apps/web/src/progress/store.ts`
- Create:
  - `apps/web/src/blocks/checks.tsx` (runChecks, CheckResults, SandboxNotice, Hints, SetupButton, `TaskProps`)
  - `apps/web/src/blocks/exercise.tsx` (ExerciseBlock, moved out of `task.tsx`)
  - `apps/web/src/blocks/checklist.tsx`
  - `apps/web/src/sandbox/sandbox-gate.tsx`
  - `apps/web/src/sandbox/requirement.ts`

**Interfaces:**
- Consumes: protocol v2 (Task 7), `LessonRef.sandbox`/`Module.sandbox` (Task 10), `profiles` from `virtual:courses` (Task 12).
- Produces:

```ts
// runner-client.ts
export class RunnerError extends Error { constructor(message: string, public code?: ErrorCode) }
export interface RunnerState { status: RunnerStatus; port: number; paired: boolean; version?: string; profiles: ProfileInfo[]; sandbox: SandboxInfo; deniedReason?: string; logs: string[] }
runner.ensure(req: SandboxReq, replace?: boolean): Promise<SandboxInfo>      // remembers req in localStorage "switchyard.runner.req"
runner.exec(cmd: string, opts?: { node?: number; timeoutMs?: number }): Promise<ExecResult>
runner.writeFile(path: string, content: string, opts?: { mode?: number; node?: number }): Promise<void>
runner.reset(mode: "soft" | "hard"): Promise<void>
runner.startTerminal(node: number, cols?: number, rows?: number): void
runner.input(node: number, data: string): void
runner.resize(node: number, cols: number, rows: number): void
runner.run(cmd: string, node?: number): void                                  // dispatches "switchyard:terminal" with detail { node }
runner.onData(node: number, l: (d: string) => void): () => void
runner.buffer(node: number): string
runner.clearBuffer(node: number): void
runner.nodeReady(node: number): boolean
// requirement.ts
export type Need = { kind: "ok" } | { kind: "start" } | { kind: "switch"; from: string } | { kind: "grow"; add: number }
export function needFor(req: SandboxReq | null, sb: SandboxInfo): Need          // pure
// sandbox-gate.tsx
export function SandboxGate({ req }: { req: SandboxReq | null }): JSX.Element | null
export const SandboxReqContext: React.Context<SandboxReq | null | undefined>    // undefined = not inside a lesson or exam
// progress/store.ts
ItemState gains `self?: boolean`; progress.record(key, id, { ok, answer?, assisted?, skipped?, self? })
```

- [ ] **Step 1: Failing test for `needFor`** (`apps/web/src/sandbox/requirement.test.ts`):

```ts
import { expect, it } from "bun:test"
import { STOPPED } from "@switchyard/kit/protocol"
import { needFor } from "./requirement"

const running = (profile: string, n: number) => ({ ...STOPPED, phase: "ready" as const, profile, nodes: Array.from({ length: n }, (_, i) => ({ n: i + 1, container: `c${i}`, phase: "ready" as const })) })
it("decides what a lesson's requirement needs", () => {
  expect(needFor(null, running("docker", 1))).toEqual({ kind: "ok" })
  expect(needFor({ profile: "docker", nodes: 1 }, STOPPED)).toEqual({ kind: "start" })
  expect(needFor({ profile: "docker", nodes: 1 }, running("docker", 3))).toEqual({ kind: "ok" })
  expect(needFor({ profile: "docker", nodes: 3 }, running("docker", 1))).toEqual({ kind: "grow", add: 2 })
  expect(needFor({ profile: "linux", nodes: 1 }, running("docker", 1))).toEqual({ kind: "switch", from: "docker" })
})
```

  Run `cd apps/web && bun test src/sandbox/requirement.test.ts`. Expected: FAIL. Implement `requirement.ts` (a few lines), rerun: PASS.
- [ ] **Step 2: Runner client.**
  - Replace the single terminal with `terms: Map<number, { started: boolean; wanted: boolean; size: { cols: number; rows: number }; buffer: string; listeners: Set<(d: string) => void> }>`, keyed by node and created on demand. Messages use `termId(node)`, and `term.data`/`term.exit` look up `nodeOfTerm(m.term)`.
  - `request` rejects with `RunnerError(m.error, m.code)`.
  - **On `welcome`:**
    - store `profiles`
    - if `localStorage["switchyard.runner.req"]` holds a request and `m.sandbox.phase === "stopped"`, call `ensure(saved)`
    - restart every wanted terminal whose node is ready
  - **On `sandbox`:** start wanted terminals for nodes that just became ready. Drop terminals of nodes that no longer exist, showing `[node N was removed]`.
  - **Old runner:** on a WebSocket close with code 4004, set `status: "denied"` and `deniedReason: "Update the runner: git pull && bun install"`.
  - `run(cmd, node = 1)` dispatches `new CustomEvent("switchyard:terminal", { detail: { node } })`.
- [ ] **Step 3: Terminal and dock.**
  - `Terminal` takes a `node` prop and uses the per-node API.
  - `TerminalDock` shows a tab strip (`node1`, `node2`, …) when `sb.state.sandbox.nodes.length > 1`, remembers the active tab, and switches to the node in a `switchyard:terminal` event's detail. Each tab mounts its own `Terminal` (`key={node + ":" + epoch}`).
  - "Clear the screen" clears the active node's buffer.
  - The Reset/Recreate copy comes from the active profile: for example "Removes what you created on every node and empties the lab folder. Pulled images stay." It must not mention Docker unless the profile is `docker`. Use `profile.title` in the headings.
- [ ] **Step 4: `useSandbox`** returns `profile` (the active `ProfileInfo | undefined`) and a detail line built from the nodes: `Docker Engine · 3 nodes · 29.6.2`. `describe()` uses `sandbox.nodes[0]?.engine`.
- [ ] **Step 5: `SandboxGate`.** `LessonPage` renders it with `ref.sandbox` and `ExamPage` with `module.sandbox`. It also provides `SandboxReqContext`.

```tsx
export function SandboxGate({ req }: { req: SandboxReq | null }) {
  const s = useRunner((x) => x)
  const need = s.status === "connected" ? needFor(req, s.sandbox) : ({ kind: "ok" } as Need)
  const [ask, setAsk] = useState<null | { title: string; text: string; action: string; replace: boolean }>(null)
  const [declined, setDeclined] = useState(false)
  const title = (name: string) => s.profiles.find((p) => p.name === name)?.title ?? name
  const ensure = (replace: boolean) =>
    runner.ensure(req!, replace).catch((e: RunnerError) => {
      if (e.code === "needs-recreate") setAsk({ title: "Recreate the sandbox with more memory?", text: `This module needs ${req!.memory} MiB per node. Recreating removes everything in the sandbox.`, action: "Recreate", replace: true })
      else toast.error(e.message)
    })
  useEffect(() => {
    if (!req || declined) return
    if (need.kind === "start") ensure(false)
    if (need.kind === "switch") setAsk({ title: `Switch the sandbox to ${title(req.profile)}?`, text: `This removes the current ${title(need.from)} sandbox and everything in it.`, action: "Switch", replace: true })
    if (need.kind === "grow") setAsk({ title: `This module uses ${req.nodes} nodes. Add ${need.add}?`, text: `Each node is a separate machine in your sandbox with up to ${req.memory ?? 2048} MiB of memory.`, action: `Add ${need.add}`, replace: false })
  }, [need.kind, req?.profile, req?.nodes, declined])
  // renders: an AlertDialog for `ask` (confirm → ensure(ask.replace); cancel → setDeclined(true))
  // and, when declined and need.kind !== "ok", a dashed notice with the reason and a button that clears `declined`
}
```

  `toast` comes from `sonner`, which is already in the app. Use the existing `Confirm` pattern and components for the dialog.
- [ ] **Step 6: Node-aware blocks.**
  - **`code-block.tsx`:** takes `node?: number` and reads `useContext(SandboxReqContext)`. When the context is `null`, the Run button is hidden. When `node` is set, the header shows `node2`. Run calls `runner.run(code, node ?? 1)` and is disabled unless `runner.nodeReady(node ?? 1)`.
  - **`markdown.tsx`:** the `pre` component reads the fence meta from the hast node, `(node?.children?.[0] as { data?: { meta?: string } })?.data?.meta`, and passes `node` from `/\bnode=(\d+)\b/`.
  - **`checks.tsx`:**
    - `runChecks(checks, update, defaultNode)` calls `runner.exec(c.run, { node: c.node ?? defaultNode, timeoutMs: 30_000 })`
    - `SetupButton` takes `node`
    - `SandboxNotice` also covers "this task runs on node N, which is not running"
  - **`task.tsx` / `exercise.tsx`:** pass `item.node ?? 1` through, and show an "Optional" badge in `ItemFrame` when `item.optional`.
- [ ] **Step 7: Checklist block** (`apps/web/src/blocks/checklist.tsx`):

```tsx
export function ChecklistBlock({ item, state, onResult, kind = "Checklist" }: { item: ChecklistItem; state?: ItemState; onResult: (r: { ok: boolean; answer: string[]; self: true }) => void; kind?: string }) {
  const [ticked, setTicked] = useState<string[]>(() => (Array.isArray(state?.answer) ? (state.answer as string[]) : []))
  const toggle = (id: string, on: boolean) => {
    const next = on ? [...new Set([...ticked, id])] : ticked.filter((x) => x !== id)
    setTicked(next)
    onResult({ ok: item.items.every((i) => next.includes(i.id)), answer: next, self: true })
  }
  return (
    <ItemFrame icon={ListChecksIcon} kind={`${kind} · self-checked`} title={item.title} status={statusOf(state)} id={`item-${item.id}`}>
      {item.intro && <Markdown className="text-[15px]">{item.intro}</Markdown>}
      <ul className="flex flex-col gap-2.5">
        {item.items.map((i) => (
          <li key={i.id} className="flex items-start gap-3">
            <Checkbox id={`${item.id}-${i.id}`} checked={ticked.includes(i.id)} onCheckedChange={(v) => toggle(i.id, v === true)} className="mt-1" />
            <label htmlFor={`${item.id}-${i.id}`} className="text-[15px] leading-7"><InlineMarkdown>{i.text}</InlineMarkdown></label>
          </li>
        ))}
      </ul>
    </ItemFrame>
  )
}
```

  In `store.ts`, `record()` keeps `ok` false once a checklist is unticked. A checklist item stores `ok` as the current value, not sticky, when `patch.self` is set; a `tries` increment is skipped for self-checks. `StatusBadge` shows "Done" for self-checked passes (`assisted` unused). `Blocks` renders `ChecklistBlock`.
- [ ] **Step 8: Lesson and exam pages.**
  - **Lesson:** `settle` and the Outcome list use `items.filter((i) => !("optional" in i && i.optional))`.
  - **Exam split** (`exam.tsx` 390 lines → `exam.tsx` + `exam-theory.tsx` + `exam-practical.tsx`, a pure move):
    - theory (timer, questions, attempt review) goes to `exam-theory.tsx`
    - practical tasks and the new checklist go to `exam-practical.tsx`
    - `exam.tsx` keeps the page, the tabs and the result summary
  - **Exam practical:** `hasPractical = tasks.length > 0 || !!checklist`. The checklist uses `ChecklistBlock` with `kind="Practical"`, and its result goes to `progress.recordPractical(key, checklist.id, ok, requiredIds)`, where `requiredIds` = task ids plus the checklist id.
- [ ] **Step 9: Shell.** `shell.tsx` computes the effective requirement for the route:
  - lesson → `ref.sandbox`
  - exam and module → `module.sandbox`
  - course → `course.sandbox`
  - other pages → `undefined`

  When it is `null`, the terminal toggle is hidden and the dock stays closed. The header status button stays.
- [ ] **Step 10: Generic sandbox page** (`pages/sandbox.tsx`):
  - **Status:** the pairing steps (unchanged), then a status card with the active profile's title and description (from `profiles` in `virtual:courses`), memory, forwarded ports, and a table of nodes (`node`, container, phase, engine).
  - **Starting:** when stopped, one "Start <title>" button per profile. Each calls `runner.ensure({ profile, nodes: 1 })`, and the result goes through the same `RunnerError` handling as `SandboxGate`.
  - **Switching:** `Switch to …` for the other profiles, behind a confirm.
  - **Reset and recreate:** buttons as in the dock.
  - **Terminal:** the full `TerminalDock`.
  - **Copy:**
    - The FACTS must not name Docker:
      - "Runs on your machine: the runner is a small Bun program. It talks to your container engine and to this page, nothing else."
      - "Everything stays inside: your commands run in sandbox containers the runner creates, never on your own machine."
    - The privileged note moves into the `docker` profile's `description` in `profile.yaml`. The page shows `profile.description` for the active profile.
- [ ] **Step 11: Verify** (Docker running): `bun run test && bun run typecheck && bun run build`. Then run the manual checks with `bun run dev`:
  1. Pair.
  2. Open a lesson: the sandbox starts without a dialog.
  3. Run a command.
  4. Pass a task.
  5. Reset.
  6. Temporarily set `sandbox: { nodes: 3 }` on `compose` in `course.yaml`:
     - opening a compose lesson asks "This module uses 3 nodes. Add 2?"
     - confirming shows tabs `node1 node2 node3`
     - `docker swarm init` on node1 and `docker swarm join … node1:2377` on node2 works
  7. Revert the temporary change.
- [ ] **Step 12: Commit**

```bash
git add -A && git commit -m "web: per-node terminals, sandbox requirements with confirm, checklist block, generic sandbox page"
```

---

### Task 14: Web routes, catalog, per-course resources, progress by course, alias redirects

**Files:**
- Modify:
  - `apps/web/src/app/router.ts`, `app.tsx`, `shell.tsx`, `sidebar.tsx`, `crumbs.tsx` (split out of `shell.tsx`)
  - `apps/web/src/pages/{catalog,course,resources,progress,module}.tsx`
  - `apps/web/src/progress/store.ts`
  - `apps/web/src/content/index.ts`
- Create: `apps/web/src/app/use-route.ts`, `apps/web/src/app/router.test.ts`, `apps/web/src/progress/store.test.ts`

**Interfaces:**
- Consumes: `buildAliasMap`, `migrateProgress`, `resolveModule`, `resolveLesson` (Task 11).
- Produces:

```ts
// router.ts (pure; no virtual:courses import)
export type Route =
  | { page: "catalog" } | { page: "course"; course: string } | { page: "resources"; course: string }
  | { page: "module"; course: string; module: string } | { page: "lesson"; course: string; module: string; lesson: string }
  | { page: "exam"; course: string; module: string } | { page: "sandbox" } | { page: "progress" } | { page: "notfound" }
export function parse(hash: string, defaultCourse: string): { route: Route; query: URLSearchParams; redirect?: string }
export function href(r: Route, query?: URLSearchParams): string
export interface Known { module(course: string, module: string): boolean; lesson(course: string, module: string, lesson: string): boolean }
/** the canonical hash for a route whose ids are old aliases, or null when it is already canonical */
export function canonical(route: Route, query: URLSearchParams, map: AliasMap, known: Known): string | null
// use-route.ts
export function useRoute(): { route: Route; query: URLSearchParams }             // applies redirect/canonical with history.replaceState
// content/index.ts (additions)
export const aliasMap: AliasMap
export const known: Known
// progress/store.ts
export function loadState(raw: string | null, map: AliasMap): State              // exported for tests
```

- [ ] **Step 1: Failing router tests** (`apps/web/src/app/router.test.ts`):

```ts
import { describe, expect, it } from "bun:test"
import { buildAliasMap } from "@switchyard/kit/aliases"
import { canonical, href, parse } from "./router"

const map = buildAliasMap([{ id: "docker", modules: [{ id: "images-and-registries", aliases: ["m03"], lessons: [{ id: "names-tags-and-digests", aliases: [] }] }] }] as never)
const known = {
  module: (c: string, m: string) => c === "docker" && m === "images-and-registries",
  lesson: (c: string, m: string, l: string) => c === "docker" && m === "images-and-registries" && l === "names-tags-and-digests",
}
const canon = (h: string) => {
  const { route, query } = parse(h, "docker")
  return canonical(route, query, map, known)
}

describe("parse and href", () => {
  it("round-trips every page", () => {
    for (const h of ["#/", "#/learn/docker", "#/learn/docker/resources", "#/learn/docker/storage", "#/learn/docker/storage/volumes", "#/learn/docker/storage/exam", "#/sandbox", "#/progress"])
      expect(href(parse(h, "docker").route)).toBe(h)
  })
  it("redirects the old resources page to the course's", () => {
    expect(parse("#/resources?module=m03&kind=video", "docker").redirect).toBe("#/learn/docker/resources?module=m03&kind=video")
  })
  it("sends unknown paths to notfound", () => {
    expect(parse("#/sim/overview", "docker").route).toEqual({ page: "notfound" })
  })
})

describe("canonical", () => {
  it("rewrites old module, lesson and exam urls", () => {
    expect(canon("#/learn/docker/m03")).toBe("#/learn/docker/images-and-registries")
    expect(canon("#/learn/docker/m03/names-tags-and-digests")).toBe("#/learn/docker/images-and-registries/names-tags-and-digests")
    expect(canon("#/learn/docker/m03/exam")).toBe("#/learn/docker/images-and-registries/exam")
    expect(canon("#/learn/docker/resources?module=m03&kind=video")).toBe("#/learn/docker/resources?module=images-and-registries&kind=video")
  })
  it("leaves canonical and unknown urls alone", () => {
    expect(canon("#/learn/docker/images-and-registries/names-tags-and-digests")).toBeNull()
    expect(canon("#/learn/docker/nope/x")).toBeNull()
  })
})
```

- [ ] **Step 2: Failing store test** (`apps/web/src/progress/store.test.ts`). `store.ts` must not import `virtual:courses` at module level for this to run under `bun test`. `loadState(raw, map)` is pure, and the module-level `load()` calls it with `aliasMap` from `@/content` through a setter (`initProgress(map)`) that `main.tsx` calls before render.

```ts
import { expect, it } from "bun:test"
import { buildAliasMap } from "@switchyard/kit/aliases"
import { loadState } from "./store"

const map = buildAliasMap([{ id: "docker", modules: [{ id: "storage", aliases: ["m06"], lessons: [{ id: "volumes", aliases: [] }] }] }] as never)
it("migrates a v1 store on load and keeps unknown data", () => {
  const s = loadState(JSON.stringify({ v: 1, lessons: { "docker/m06/volumes": { started: 1, items: {} } }, exams: { "docker/m06": { attempts: [], practical: {} } }, last: "docker/m06/volumes" }), map)
  expect(Object.keys(s.lessons)).toEqual(["docker/storage/volumes"])
  expect(Object.keys(s.exams)).toEqual(["docker/storage"])
  expect(s.last).toBe("docker/storage/volumes")
})
it("survives junk", () => {
  expect(loadState("{nope", map)).toEqual({ v: 1, lessons: {}, exams: {} })
  expect(loadState(null, map)).toEqual({ v: 1, lessons: {}, exams: {} })
})
```

- [ ] **Step 3: Run to see them fail:** `cd apps/web && bun test`. Expected: FAIL.
- [ ] **Step 4: Implement.**
  - **`router.ts`:**
    - `parse` handles `#/learn/<c>/resources` and `#/resources` (→ `redirect` to `#/learn/<defaultCourse>/resources` with the query). Everything else is as today minus `sim`.
    - `href(route, query?)` appends `?query` when given.
    - `canonical` uses `resolveModule`/`resolveLesson` when `known` says the ids are not real. On the resources page it maps a `module` query value that is an alias.
  - **`use-route.ts`:** on every hashchange, `parse(hash, courses[0]?.id ?? "")`. If `redirect ?? canonical(...)` returns a hash, call `history.replaceState(null, "", h)` and re-parse.
  - **`store.ts`:** `loadState` and `initProgress`. `import()` and the `storage` event also migrate.
  - **`content/index.ts`:** `export const aliasMap = buildAliasMap(courses)` and `known`.
  - **`main.tsx`:** `initProgress(aliasMap)` before render.
- [ ] **Step 5: Run to see them pass:** `bun test`. Expected: PASS.
- [ ] **Step 6: Pages.**
  - **Catalog:**
    - A "Continue" card at the top when `progress.last` points at a ready lesson (course title, lesson title, link).
    - One card per course: title, tagline, level badge, "`N` lessons", a progress ring, and a sandbox badge (`profiles.find(...).title`, or "No sandbox" for `null`).
    - The "How it works" steps drop "Docker" (for example "Do it in a real sandbox: a private machine on your computer, set up per course. Tasks are checked by inspecting what you actually did.").
    - The sandbox card uses `sb.detail`.
  - **Course:** modules grouped under `part` headings (in order of first appearance), plus a "Resources" link to `#/learn/<c>/resources`. The sandbox note is `course.sandboxNotes`.
  - **Resources:** `ResourcesPage({ courseId, query })`; the heading copy uses `course.title`.
  - **Progress:** one section per course, each with the existing per-module table. Export, import and reset stay global.
  - **Sidebar:** part labels as small headings inside each course tree. "Resources" moves from the top nav into each course group (`#/learn/<c>/resources`). The top nav keeps Catalog, Sandbox and Progress.
  - **Crumbs** move to `crumbs.tsx` with the new pages. "Home" is renamed "Catalog".
  - **Lessons:** the lesson's module resources link becomes `#/learn/<c>/resources?module=<m>`.
- [ ] **Step 7: Verify.** `bun run test && bun run typecheck && bun run build`, then by hand:
  - `#/learn/docker/m03/names-tags-and-digests` lands on the new URL
  - `#/resources?module=m03` lands on `#/learn/docker/resources?module=images-and-registries`
  - importing a v1 export file written before this branch shows its progress on the new modules
- [ ] **Step 8: Commit**

```bash
git add -A && git commit -m "web: catalog, per-course resources and progress, alias redirects and progress migration"
```

---

### Task 15: Course template and `bun run new:course`

**Files:**
- Create:
  - `packages/kit/template/course/{package.json,tsconfig.json,course.yaml}`
  - `packages/kit/template/course/modules/getting-started/{welcome.md,exam.yaml}`
  - `packages/kit/template/course/diagrams/{names.json,registry.tsx,registry.test.ts}`
  - `packages/kit/cli/new-course.ts`, `packages/kit/test/new-course.test.ts`

**Interfaces:**
- Produces: `newCourse(id: string, opts?: { root?: string; log?: (s: string) => void }): Promise<string>` (returns the new folder). Placeholders in template files: `__ID__` and `__TITLE__` (the title-cased id).

- [ ] **Step 1: Failing test** (`packages/kit/test/new-course.test.ts`):

```ts
import { afterEach, expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { checkCourse } from "../src/build"
import { newCourse } from "../cli/new-course"
import { dirFs, readProfiles } from "../cli/fs"

const repo = path.resolve(import.meta.dir, "../../..")
let tmp = ""
afterEach(() => tmp && fs.rmSync(tmp, { recursive: true, force: true }))

it("scaffolds a course that passes check, and refuses bad or taken ids", async () => {
  tmp = fs.mkdtempSync(path.join(os.tmpdir(), "sy-"))
  fs.mkdirSync(path.join(tmp, "courses"))
  fs.cpSync(path.join(repo, "sandboxes"), path.join(tmp, "sandboxes"), { recursive: true })
  const dir = await newCourse("git-basics", { root: tmp, log: () => {} })
  const { errors, course } = checkCourse(dirFs(dir), { folder: "git-basics", prefix: "courses/git-basics", profiles: readProfiles(tmp) })
  expect(errors).toEqual([])
  expect(course).toMatchObject({ id: "git-basics", title: "Git Basics", status: "draft", sandbox: null })
  expect(JSON.parse(fs.readFileSync(path.join(dir, "package.json"), "utf8")).name).toBe("@switchyard/course-git-basics")
  expect(newCourse("git-basics", { root: tmp, log: () => {} })).rejects.toThrow(/already exists/)
  expect(newCourse("Bad_Id", { root: tmp, log: () => {} })).rejects.toThrow(/lowercase/)
})
```

- [ ] **Step 2: Run to see it fail:** `cd packages/kit && bun test test/new-course.test.ts`. Expected: FAIL.
- [ ] **Step 3: Write the template.**
  - `course.yaml`: `status: draft`, `order: 100`, `sandbox: none` with a comment showing `sandbox: { profile: docker, nodes: 1 }`, a `sandboxNotes` example commented out, one module `getting-started` with lesson `welcome`, and a `resources: []`.
  - `welcome.md`: frontmatter plus one paragraph, one `quiz` and one `checklist`, showing the formats.
  - `exam.yaml`: 2 questions and a `practical.checklist`, which a no-sandbox module requires.
  - `diagrams/names.json`: `[]`.
  - `registry.tsx`: `export const DIAGRAMS: Record<string, ComponentType<{ caption?: string }>> = {}`.
  - `registry.test.ts` and `package.json`/`tsconfig.json` mirror `courses/docker` with `__ID__`.
- [ ] **Step 4: Implement `new-course.ts`.**
  - Validate the id with `/^[a-z][a-z0-9-]*$/`.
  - Fail if `courses/<id>` exists.
  - Copy the template tree and replace the placeholders in every text file.
  - Print the next steps: `bun install`, `bun run dev`, and edit `courses/<id>/course.yaml`.

  Hook it into `switchyard.ts`.
- [ ] **Step 5: Run to see it pass**, then try it for real:

```bash
bun test test/new-course.test.ts
bun run new:course demo-course && bun install && bun run check && bun run build
rm -rf courses/demo-course && bun install
```

Expected: the test passes, and `check` prints `demo-course: 1 modules, 1 lessons OK`. The dev app shows the draft course. The production build doesn't include it: `grep -c demo-course apps/web/dist/assets/*.js` → 0.

- [ ] **Step 6: Commit**

```bash
git add -A && git commit -m "kit: course template and bun run new:course"
```

---

### Task 16: Biome, CI, deploy config, docs, pruning

**Files:**
- Create: `biome.json`, `.github/workflows/ci.yml`, `vercel.json`, `docs/authoring.md`, `docs/sandboxes.md`
- Modify: `README.md`, `apps/web/src/index.css`, every `package.json` (`lint` script), `.gitignore` (`.turbo`)
- Delete: unreachable `apps/web/src/ui/*` components

- [ ] **Step 1: Biome.** `bun add -d -w @biomejs/biome@2.5.14`, then create `biome.json`:

```json
{
  "$schema": "https://biomejs.dev/schemas/2.5.14/schema.json",
  "vcs": { "enabled": true, "clientKind": "git", "useIgnoreFile": true },
  "files": { "includes": ["**", "!**/dist", "!**/.turbo", "!bun.lock"] },
  "formatter": { "indentStyle": "space", "indentWidth": 2, "lineWidth": 160 },
  "javascript": { "formatter": { "quoteStyle": "double", "semicolons": "asNeeded", "trailingCommas": "all", "arrowParentheses": "always" } },
  "json": { "formatter": { "trailingCommas": "none" } },
  "css": { "parser": { "tailwindDirectives": true } },
  "assist": { "actions": { "source": { "organizeImports": "off" } } },
  "linter": {
    "rules": {
      "recommended": true,
      "suspicious": { "noArrayIndexKey": "off", "noExplicitAny": "warn" },
      "security": { "noDangerouslySetInnerHtml": "off" },
      "a11y": { "noLabelWithoutControl": "off" }
    }
  }
}
```

  Every package gets `"lint": "biome check ."`. The root `format` script already exists. Run `bun run format`, then `bun run lint` and fix any remaining lint errors. Disable a rule, with a one-line reason in the commit message, only if it fights an established pattern. Then commit the format change on its own:

```bash
git add -A && git commit -m "Format the repo with Biome (no behavior changes)"
```

- [ ] **Step 2: Prune duck-ui.** Find `ui/` modules not reachable from `src/main.tsx`:

```bash
cd apps/web
bun build src/main.tsx --target=browser --outdir=/tmp/sy-graph --external 'virtual:*' --metafile=/tmp/sy-graph/meta.json >/dev/null
bun -e 'const m = await Bun.file("/tmp/sy-graph/meta.json").json(); const used = new Set(Object.keys(m.inputs).filter((f) => f.includes("src/ui/")).map((f) => f.split("src/ui/")[1].split("/")[0])); const all = (await Array.fromAsync(new Bun.Glob("*").scan({ cwd: "src/ui", onlyFiles: false }))); console.log(all.filter((d) => !used.has(d) && d !== "_internal").join("\n"))'
```

  `git rm -r` the listed folders, then run typecheck and build. If `bun build` can't resolve an import (for example a CSS import), mark it `--external` as well.
- [ ] **Step 3: CSS cleanup.** In `index.css`, delete the theme variables nothing references any more:

```bash
grep -o -- '--[a-z0-9-]*:' apps/web/src/index.css | sort -u
```

  For each variable, grep `apps packages courses` for `var(--name` or the matching Tailwind utility, and delete the unused ones.
- [ ] **Step 4: CI** (`.github/workflows/ci.yml`):

```yaml
name: CI
on:
  push: { branches: [main] }
  pull_request:
jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: oven-sh/setup-bun@v2
        with: { bun-version: 1.3.10 }
      - run: bun install --frozen-lockfile
      - run: bunx turbo run lint typecheck test check build
```

- [ ] **Step 5: Vercel** (`vercel.json`):

```json
{
  "installCommand": "bun install",
  "buildCommand": "bunx turbo run build --filter=@switchyard/web",
  "outputDirectory": "apps/web/dist"
}
```

- [ ] **Step 6: Docs.**
  - `docs/authoring.md`: the lesson and exam format section moves out of the README and gains the new blocks (`checklist`, `optional`, `node`, `sh node=N`), `sandbox` requirements, `part`, `status`, `order`, aliases, reserved ids, diagrams (`names.json`, `registry.tsx`), `bun run check` and `bun run verify`.
  - `docs/sandboxes.md`: the profile format (every field), how images are prepared and tagged, nodes and networking, `sandbox-dockerd`, soft vs hard reset, the runner flags, protocol v2, security notes, and Windows via WSL 2.
  - `README.md`: a short intro, `bun install`, `bun run dev`, `bun run runner`, the repo layout, `bun run new:course`, links to both docs, and no simulator.
- [ ] **Step 7: Verify and commit**

```bash
bun run lint && bun run typecheck && bun run test && bun run check && bun run build
bun run build   # full turbo
git add -A && git commit -m "Biome lint, CI, Vercel config, authoring and sandbox docs, prune unused duck-ui"
```

---

### Task 17: Full verification

- [ ] **Step 1: Clean install from the lockfile**

```bash
rm -rf node_modules apps/*/node_modules packages/*/node_modules courses/*/node_modules .turbo
bun install --frozen-lockfile
bun run lint && bun run typecheck && bun run test && bun run check && bun run build
bun run build   # expect FULL TURBO
grep -rn "pnpm\|tsx \|vitest\|from \"ws\"" --include=*.ts --include=*.tsx --include=*.json --include=*.md . | grep -v node_modules | grep -v docs/superpowers   # expect none
```

- [ ] **Step 2: Content against a live sandbox** (Docker running, `bun run runner` in another terminal)

```bash
bun run verify docker
bun run verify docker --negative
```

  Expected: every item `ok` in both, the same as `main` (0 failed; skipped only for items without a solution).
- [ ] **Step 3: Manual pass** with `bun run dev`. Check off each item:
  1. Pair with the printed link.
  2. Open a lesson and run a command with Run.
  3. Pass a task.
  4. Take an exam: pass the theory and the practical.
  5. Soft reset, then hard reset.
  6. Old URL `#/learn/docker/m01/first-docker-run` redirects.
  7. Export progress, clear it, import the file.
  8. With a temporary `sandbox: { nodes: 3 }` on one module: the node tabs appear and swarm join works. Revert it.
  9. Ctrl-C the runner: no `switchyard-*` containers or networks remain.
- [ ] **Step 4: Commit** any fixes the pass turned up, each with its own message.
