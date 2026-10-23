# Switchyard

Learn infrastructure by running it. Switchyard is a study platform with short lessons, a real terminal wired to a sandbox on your own machine, and exams that grade what you actually did. Three courses are written, each on the project's own documentation: **Docker**, **Rust** and **Git**. Kubernetes, Linux and a Rust follow-up are outlines.

## Run it

You need [Bun](https://bun.sh) 1.3 or newer, and Docker for the sandbox.

```sh
bun install
bun run dev          # the app on http://localhost:5173 and the sandbox runner
```

The runner prints a pairing link. Open it, or paste the pairing code on the Sandbox page, and every lesson's terminal is live. Without Docker the app still runs; lessons just have no sandbox.

In the app, `⌘K` (or `Ctrl K`, or `/`) searches every lesson, `N` and `P` move between lessons, `T` toggles the terminal and `?` lists the rest.

To use a deployed copy of the app, all you need is the runner. It is published on npm, so there is nothing to clone and nothing to install:

```sh
bunx switchyard-runner --origin https://your-app.vercel.app
```

## Commands

```sh
bun run build        # production build of the app into apps/web/dist
bun run lint         # Biome
bun run typecheck
bun run test         # unit tests
bun run check        # compile every course and report content errors
bun run verify docker            # with the runner up: run every task's solution and confirm its checks pass
bun run new:course kubernetes    # scaffold courses/kubernetes from the template
bun run modes                    # reset tracked file modes, after a file-sync tool widens them
```

Turborepo runs each of these across the workspaces and caches the results.

## Layout

```
apps/web             the learning app: Vite, React 19, Tailwind CSS v4, duck-ui
apps/runner          the sandbox runner (Bun, Docker Engine API) and `verify`
packages/kit         content types, compiler, grading, runner protocol, profiles, the switchyard CLI
packages/diagrams    SVG helpers for lesson diagrams
packages/tsconfig    shared TypeScript settings
courses/<id>         one course per folder: outline, lessons, exams, diagrams
sandboxes/<name>     sandbox profiles: how each kind of sandbox is built, started and reset
docs/                how to write courses and how sandboxes work
```

## Writing courses

- [docs/authoring.md](docs/authoring.md): the course outline, lessons and their blocks, exams, sandbox requirements, diagrams, and how to check your work.
- [docs/sandboxes.md](docs/sandboxes.md): profiles, the runner and its flags, nodes and networking, reset, the protocol, security, and Windows via WSL 2.

## Deploy

`vercel.json` builds only the app. Import the repo at [vercel.com/new](https://vercel.com/new) and keep the settings it reads from that file. Learners start the runner with `--origin` set to your URL. Chrome asks once before a public site may talk to `127.0.0.1`. Safari blocks `ws://` from `https://` pages, so Safari users should run the app locally.

Progress is stored in the browser and can be exported and imported on the Progress page.
