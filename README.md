# Switchyard

Learn infrastructure by running it. Switchyard is a study platform with short lessons, a real terminal wired to a Docker sandbox on your own machine, and exams that grade what you actually did. The first course is **Docker from zero to production**, built on the official Docker documentation. A live cloud simulator (load balancers, rollouts, autoscaling, zone failures) sits next to it under `#/sim`.

Built with Vite, React 19, TypeScript, Tailwind CSS v4 and [duck-ui](https://gentleduck.org/duck-ui) (zinc theme).

## Run it

```sh
pnpm install
pnpm dev          # the app on http://localhost:5173
pnpm runner       # the sandbox runner, in a second terminal (needs Docker running)
```

The runner prints a pairing link. Open it, or paste the pairing code on the Sandbox page, and the terminal in every lesson is live.

```sh
pnpm build        # typecheck and production build into dist/
pnpm test         # engine and content tests
pnpm verify       # run every task's solution in the sandbox and check it passes
```

## The sandbox

```
browser  ──ws://127.0.0.1:4839──▶  runner (Node, on your machine)  ──Docker API──▶  switchyard-sandbox
                                                                                     (docker:dind, its own dockerd)
```

- The runner starts one **Docker-in-Docker** container. The learner's shell, and every container they create, live inside it, so nothing touches the containers and images on the machine.
- **Reset** removes every container, network, volume and build cache inside the sandbox and empties `/root/lab`, keeping pulled images. **Recreate** throws the sandbox away. Stopping the runner (Ctrl-C) removes it, and after 60 minutes with no app connected it is removed too.
- The runner listens on `127.0.0.1` only, checks the `Host` and `Origin` headers, and requires the pairing code it prints (stored in `~/.config/switchyard/runner.json`).
- Sandbox ports 8080 to 8089 and 9090 are forwarded to `localhost` on the machine, so a learner can open what they publish in their browser.
- Docker-in-Docker needs a privileged container. The sandbox is capped at 2 CPUs and 2 GiB by default.

Runner options (`pnpm runner --help`):

| Flag | Default | |
| --- | --- | --- |
| `--origin <url>` | localhost only | also accept the app from this origin, e.g. your Vercel URL |
| `--port <n>` | `4839` | |
| `--image <ref>` | `docker:dind` | base image; the runner adds bash, curl, jq and friends on first run |
| `--memory`, `--cpus` | `2048`, `2` | sandbox limits |
| `--ports <list>` | `8080-8089,9090` | sandbox ports forwarded to localhost |
| `--idle <min>` | `60` | remove the sandbox after this long with no app (0 = never) |
| `--new-token` | | make a new pairing code |

## Writing lessons

Courses live in `content/courses/<course>/`:

```
content/courses/docker/
  course.yaml                     outline: modules and lessons (planned lessons show as "soon")
  m01/what-is-a-container.md      a lesson; the file name is its id
  m01/exam.yaml                   the module exam
```

A lesson is Markdown with YAML frontmatter. Fenced blocks with these languages become interactive:

````md
---
id: what-is-a-container
title: What a container is
summary: One or two sentences under the title.
minutes: 12
objectives:
  - Describe a container as an isolated process
sources:                    # the docs the lesson is built on
  - title: What is a container?
    url: https://docs.docker.com/get-started/docker-concepts/the-basics/what-is-a-container/
resources:                  # links to go further, shown at the end of the lesson
  - title: namespaces(7)
    url: https://man7.org/linux/man-pages/man7/namespaces.7.html
    kind: reference         # docs, reference, guide, article, video, lab, spec, tool, book
    note: One line on why it is worth opening.
---

Plain Markdown. `sh` blocks get a Run button that types into the sandbox terminal,
`console` blocks render a sample session.

```diagram container-vs-vm
Optional caption.
```

```quiz
id: shared-kernel
question: What do all containers on the same host share?
options:
  - One root filesystem
  - text: The host's kernel
    correct: true
    why: Shown next to the option after answering.
explain: Shown after a correct answer. Two or more correct options make it multiple choice.
```

```command
id: ps-all
question: List all containers, including stopped ones.
accept: [docker ps -a, docker ps --all]
pattern: '^docker (ps|container ls) (-a|--all)$'
```

```task
id: visible
title: Look from the outside
goal: Start `alpine` running `sleep 1000` in the background, named `visible`.
hints: ["`-d` goes before the image name."]
checks:
  - name: The container is running
    run: docker inspect -f '{{.State.Running}}' visible
    expect: "true"          # or match: a regex the whole output must match, or exit: a code
solution: docker run -d --name visible alpine sleep 1000
```

```exercise
id: cleanup-script
title: Clean up by image
prompt: Write a script that removes every container created from `alpine`.
file: /root/lab/m01/cleanup.sh
lang: shell                 # shell, dockerfile or yaml
starter: |
  #!/bin/sh
lint:                        # checked in the browser as the learner types
  - name: Uses a filter
    match: '--filter'
before: docker run -d --name keep-me busybox sleep 600   # runs before the checks
checks:
  - name: No alpine containers are left
    run: docker ps -aq --filter ancestor=alpine | wc -l
    expect: "0"
solution: |
  #!/bin/sh
  docker rm -f $(docker ps -aq --filter ancestor=alpine)
```

```tip Optional title
Callouts: note, tip, warning, mistakes.
```
````

**Shared setup scripts.** Tasks that build on each other (the Module 12 capstone restores the previous lesson's result before each task) can share scripts. A line `@include shared/checkpoint.sh`, alone on its line inside any block, is replaced by that file at build time, indented to match, so it works inside YAML block scalars. Paths are relative to the lesson's folder and must stay inside it; included files may include others.

Content is compiled at build time by `vite/courses.ts`: a broken quiz, an invalid regex or an accepted answer that does not match its own pattern fails the build with the file and line. Each lesson and exam becomes its own chunk.

**Check your checks.** With the runner up, `pnpm verify docker/m01` runs every solution in the sandbox (typed into a real terminal, so interactive solutions work) and confirms the checks pass. `pnpm verify docker/m01 --negative` confirms each task's checks fail on a clean sandbox, which catches checks that pass no matter what.

Every lesson ends with a Resources section: the docs it is built on, then the `resources` from its frontmatter. The **Resources** page collects every link in the course, plus the course-wide picks under `resources:` in `course.yaml`, with search and filters by module and kind. Links must be `https://`, and a link listed twice in one lesson fails the build.

Progress is stored in the browser (`localStorage`) and can be exported and imported on the Progress page.

## Deploy on Vercel

Import the repo at [vercel.com/new](https://vercel.com/new). Vercel detects Vite: build command `pnpm build`, output directory `dist`. Learners on the deployed site start the runner with your URL allowed:

```sh
pnpm runner --origin https://your-app.vercel.app
```

Chrome asks once before a public site may talk to `127.0.0.1`. Safari blocks `ws://` from `https://` pages, so Safari users should run the app locally.

## Cloud simulator

`#/sim/overview`. A discrete-event simulation of a small cluster: pods with vCPU and memory limits, workers and queues, a shared database, nodes in three zones, rolling, canary and blue/green rollouts with automatic rollback, an HPA with predictive scaling, retries, outlier detection, rate limiting and load shedding. Scenarios in the top bar set up a situation in one click. The engine is in `src/sim/` (no React), the UI in `src/dashboard/`.

## Layout

```
content/courses/           course content (Markdown and YAML)
runner/                    sandbox runner: Docker API client, sandbox, WebSocket server, verify
vite/courses.ts            content compiler plugin
src/
  app/                     router, root app, theme toggle
  learn/
    engine/                types, compiler, grading, progress store, runner protocol and client
    components/            blocks, quiz, tasks, terminal, code editor, Markdown
    diagrams/              SVG diagrams lessons can embed
    layout/, pages/        sidebar, shell and pages
  ui/                      duck-ui components (added with @gentleduck/cli, zinc)
  sim/                     simulator engine
  dashboard/               simulator UI
```

Add duck-ui components with `npx @gentleduck/cli add <component>`.
