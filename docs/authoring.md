# Writing courses

A course is a folder under `courses/`, compiled at build time by `@switchyard/kit`. The web app and `bun run check` use the same compiler, so a broken quiz, a misspelled key, an invalid regex, an unknown figure, a stale SVG export or a task that needs a sandbox the lesson does not have fails with the file and line.

Start a new one from the template:

```sh
bun run new:course kubernetes
```

The template starts as a `draft`, which shows in `bun run dev` and is left out of production builds.

## Layout

```
courses/<course>/
  course.yaml                         outline: modules, lessons, sandbox, course-wide resources
  modules/<module>/<lesson>.md        a lesson; the file name is its id
  modules/<module>/exam.yaml          the module exam (optional)
  modules/<module>/shared/*.sh        scripts lessons pull in with @include (optional)
  figures/<id>.excalidraw             editable Excalidraw scene (JSON)
  figures/<id>.light.svg              committed light export
  figures/<id>.dark.svg               committed dark export
  diagrams/names.json, registry.tsx   legacy diagram definitions (migration input)
  package.json, tsconfig.json         a workspace package, so lint, typecheck and test run on it
```

A lesson listed in `course.yaml` without a file shows as "soon" in the outline.

## course.yaml

```yaml
id: docker                    # must match the folder name
title: Docker                 # the tool's own name
icon: docker                  # the course's logo; see Course icons
status: published             # draft (dev only) or published; default published
order: 1                      # catalog position, lowest first; default 100
tagline: One line for the catalog card.
level: Beginner to advanced
tags: [Containers, Images]    # two or three words each, shown on the catalog card
description: >-
  A paragraph for the course page.
sandbox: { profile: linux, nodes: 1 }    # or "none"; see Sandbox requirements
resources:                    # course-wide picks for the Resources page
  - title: Docker documentation
    url: https://docs.docker.com/
    kind: docs
    note: One line on why it is worth opening.
modules:
  - id: containers-from-zero
    aliases: [m01]            # old ids that still lead here
    part: Foundations         # heading the sidebar and course page group modules under
    title: Containers from zero
    outcome: What the learner can do after the module.
    sandbox: { nodes: 3 }     # optional, overrides the course
    lessons:
      - id: what-is-a-container
        aliases: [intro]      # "<lesson>" or "<module>/<lesson>"
        title: What a container is
        objective: One sentence, shown in the outline.
```

**Ids** are lowercase letters, digits and dashes. `resources` is reserved for modules and `exam` for lessons, because routes use them. A module or lesson id must be unique within its parent.

**Aliases** keep old links and saved progress working after a rename. `#/learn/docker/m01/first-docker-run` redirects to `#/learn/docker/containers-from-zero/first-docker-run`, and progress stored under the old ids moves to the new ones the next time the app loads. An alias may not equal a real id and may lead to one place only. To rename, `git mv` the folder or file, change the id, and add the old id to `aliases`.

**Course icons** are required: every course names the logo the site draws beside its title, in the sidebar, the catalog and the course page. `check` rejects a name the site cannot draw. To add one, add its name to `CourseIcon` in `packages/kit/src/types.ts` and to `ICONS` in `packages/kit/src/compiler/course.ts`, then its drawing to `apps/web/src/blocks/course-icon.tsx`: a single-path 24×24 logo, such as the course's entry in [Simple Icons](https://simpleicons.org) (CC0). The type checker fails until all three agree.

**Exam ids** are `<module>-exam` by convention. Progress is keyed by them, so do not change one after release.

## Lessons

A lesson is Markdown with YAML frontmatter:

```yaml
---
id: what-is-a-container
title: What a container is
summary: One or two sentences under the title.
minutes: 12                 # default 10
objectives:
  - Describe a container as an isolated process
sandbox: { nodes: 2 }       # optional: overrides the module; "none" for a reading-only lesson
sources:                    # the docs the lesson is built on
  - title: What is a container?
    url: https://docs.docker.com/get-started/docker-concepts/the-basics/what-is-a-container/
resources:                  # links to go further, shown at the end of the lesson
  - title: namespaces(7)
    url: https://man7.org/linux/man-pages/man7/namespaces.7.html
    kind: reference         # docs, reference, guide, article, video, lab, spec, tool, book
    note: One line on why it is worth opening.
---
```

Links must be `https://`, and a link listed twice in one lesson fails the build. Every lesson ends with a Resources section built from `sources` and `resources`, and the course's Resources page collects them all with search and filters.

To point at another module, write its id in double brackets: `[[networking]]` becomes "Module 7", numbered by its place in `course.yaml`, so moving or inserting modules never leaves a stale number behind. This works anywhere in `course.yaml`, lessons and exams, and an id that names no module fails the build.

### Punctuation

Write plain sentences with ordinary punctuation, and no em dashes (—). The build refuses one anywhere a learner reads words: lesson text, headings, callouts, captions, frontmatter, every quiz, command, task, exercise and checklist field a learner sees, exams and `course.yaml`. The error names the file, the line and the words around it.

Each em dash stands in for a more exact mark, so use that mark:

| Instead of | Write |
| --- | --- |
| `The build fails — that is the point.` | `The build fails. That is the point.` |
| `One rule — never mutate a shared value.` | `One rule: never mutate a shared value.` |
| `The image — about 80 MB — is cached.` | `The image (about 80 MB) is cached.` or commas |
| `It works — but only once.` | `It works, but only once.` |
| `**Bind mount** — a host folder in the container` | `**Bind mount**: a host folder in the container` |
| `## Stop guessing — ask the compiler` | `## Stop guessing: ask the compiler` |
| `- text: "None — it is erased"` (an answer, then why) | `- text: "None: it is erased"` |
| `title: "MDN: Closures — scope chain"` (a page, then its section) | `title: "MDN: Closures (scope chain)"` |

A hyphen, two hyphens or an en dash (–) in its place is the same habit under another name; rewrite the sentence instead. Code keeps its characters: an em dash inside a code fence, an inline code span, or a task's `setup`, `solution` and checks is real output and stays as the program prints it.

### Blocks

The body is plain Markdown. Fenced blocks with these languages become something else.

**Run buttons** are asked for with `runnable` after the language. A shell block (`sh`, `bash`, `shell`) with it gets a Run button that types the whole block into the sandbox terminal, and a `console` session gets one on each `$` command. Add `node=N` to send it to another node's terminal:

````md
```sh runnable node=2
docker swarm join --token … node1:2377
```
````

A block without `runnable` has only its copy button, so leave it off what a learner should not run in the sandbox: a command for their own machine or a lesson with `sandbox: none`, a script's contents or an excerpt of one, and a template from the docs with names to fill in. A `console` session shows each command as a card with what it printed under it. A command there that goes on past its line without a backslash, a heredoc or a quote left open, gets no Run button, as typing its first line alone would leave the shell waiting: put such a command in a `sh runnable` block of its own. Nor does one with a `<NAME>` outside quotes, a placeholder the learner has to fill in first.

**Callouts** are `note`, `tip`, `warning` and `mistakes`, with an optional title after the language:

````md
```tip Optional title
Markdown.
```
````

**Figures** name a scene in the course's `figures/` folder; the block body is an optional plain-text caption:

````md
```figure container-vs-vm
Optional caption.
```
````

**Quiz**: two or more correct options make it multiple choice. Options are shuffled unless `shuffle: false`.

````md
```quiz
id: shared-kernel
question: What do all containers on the same host share?
options:
  - One root filesystem
  - text: The host's kernel
    correct: true
    why: Shown next to the option after answering.
explain: Shown after a correct answer.
```
````

**Command**: type the command. It is graded by exact match after normalizing whitespace and a leading `$`, or by `pattern`. Each accepted answer must match the pattern.

````md
```command
id: ps-all
question: List all containers, including stopped ones.
accept: [docker ps -a, docker ps --all]
pattern: '^docker (ps|container ls) (-a|--all)$'
placeholder: docker …
```
````

**Task**: done in the sandbox terminal and graded by checks run in the sandbox.

````md
```task
id: visible
title: Look from the outside
goal: Start `alpine` running `sleep 1000` in the background, named `visible`.
hints: ["`-d` goes before the image name."]
setup: docker pull -q alpine     # run by the "Prepare the sandbox for this task" button
node: 1                          # the node whose terminal it is done in; default 1
optional: true                   # not needed to complete the lesson
checks:
  - name: The container is running
    run: docker inspect -f '{{.State.Running}}' visible
    expect: "true"               # stdout must equal this
  - name: It runs sleep
    run: docker inspect -f '{{join .Config.Cmd " "}}' visible
    match: 'sleep [0-9]+'        # or a regex the whole output must match
    wait: 1                      # seconds to wait before running
  - name: web runs 3 of 3
    run: docker service ls --filter name=web --format '{{.Replicas}}'
    expect: 3/3
    within: 30                   # run again every 2 s while it fails, for up to 30 s
solution: docker run -d --name visible alpine sleep 1000
```
````

A check passes when its output equals `expect`, or fully matches `match`, or the command exits with `exit`. With none of the three it passes on exit code 0. Output is compared after trimming it and dropping trailing spaces on each line. `match` is anchored at both ends and takes no flags, so use `[\s\S]*` to span lines. `node: N` on a check runs it on another node; by default it runs on the task's node.

Use `within` for a state that takes a while to settle, such as a swarm moving tasks or a health check turning healthy, instead of a polling loop in `run` or a long `wait`. It stops at the first pass, so a quick learner does not wait, and it may be up to 120 seconds, where one run of a check is cut off at 30.

`folder:` names the project a task works in, an absolute path in the sandbox such as `/home/learner/lab/guessing_game`. In a sandbox with an editor, the task then has **Open in the editor**, which opens VS Code on that folder (see [sandboxes.md](sandboxes.md#the-editor)).

Checks and `setup` run as the profile's user, in their home: `learner` in `/home/learner` in the Linux profile. A step that needs root says `sudo`, which asks for no password in the sandbox. Exercise files are written as root, and those under the user's home become the user's.

**Exercise**: the learner writes a file in an editor. It is linted in the browser as they type, then written into the sandbox and graded by checks.

````md
```exercise
id: cleanup-script
title: Clean up by image
prompt: Write a script that removes every container created from `alpine`.
file: /root/lab/m01/cleanup.sh   # absolute path in the sandbox
lang: shell                      # shell, dockerfile or yaml
starter: |
  #!/bin/sh
lint:
  - name: Uses a filter
    match: '--filter'            # or not: a regex that must not appear
before: docker run -d --name keep-me busybox sleep 600   # runs right before the checks
checks:
  - name: No alpine containers are left
    run: docker ps -aq --filter ancestor=alpine | wc -l
    expect: "0"
solution: |
  #!/bin/sh
  docker rm -f $(docker ps -aq --filter ancestor=alpine)
```
````

Exercises also take `hints`, shown one at a time as a task's are, and `setup`, `node` and `optional`.

**Checklist**: steps the learner ticks off by hand, for work that happens outside the sandbox (installing Docker Desktop, reading a policy) or in a course with no sandbox.

````md
```checklist
id: install-desktop
title: Install Docker Desktop
intro: Optional Markdown above the items.
items:
  - id: download
    text: Download the installer from [docs.docker.com](https://docs.docker.com/desktop/).
  - id: run
    text: Run `docker version` and see both a client and a server.
```
````

Every block takes only the keys shown here: one the compiler does not read, such as `explanation` for `explain`, fails the check rather than vanishing from the page. Item ids must be unique within their lesson. A lesson is complete when every quiz, command, task, exercise and checklist in it is done, except the `optional` ones.

### Shared setup scripts

Tasks that build on each other can share scripts. A line `@include shared/checkpoint.sh`, alone on its line inside any block, is replaced by that file at build time, indented to match, so it works inside YAML block scalars. Paths are relative to the lesson's folder and must stay inside it. Included files may include others, up to four levels deep.

## Sandbox requirements

`sandbox` can be set on the course, a module or a lesson. Each level overrides the one above it:

| Value | Meaning |
| --- | --- |
| `none` | no sandbox: no terminal, and tasks and exercises are an error |
| `{ profile: linux }` | the named profile from `sandboxes/`, 1 node |
| `{ nodes: 3 }` | the inherited profile with 3 nodes |
| `{ memory: 4096 }` | at least this many MiB per node |
| `{ profile: linux, addons: [rust] }` | the Linux machine with these add-ons on; opening the lesson installs any the sandbox lacks |
| `{ shell: bash }` | the terminals open this login shell in place of the profile's |

Switching profile starts again from that profile's defaults instead of inheriting the other profile's numbers. A level's `addons` add to the ones it inherits, and none can take one away; switching profile starts again without them. `shell` is a shell's name, one of `bash`, `dash`, `fish`, `ksh`, `mksh`, `sh`, `tcsh` and `zsh`, and the node must list it in `/etc/shells`; when it does not, the terminal opens the profile's shell. Each shell has its own terminal on a node, so a learner going from a lesson with `shell: bash` to one without finds the profile's terminal as they left it. An add-on must be one of the profile's, and the compiler names the ones it has when it is not. `nodes` cannot exceed the profile's `nodes.max`, and a `node` on a task, check or `sh node=N` block cannot exceed the lesson's nodes.

In the app, a lesson that needs a sandbox starts one if none is running. If the running sandbox has fewer nodes, the app offers to add them, and the learner's work stays. A different profile or more memory means recreating the sandbox, so the app asks first. Lessons with `sandbox: none` hide the terminal. A lesson's add-ons install when the learner opens it, without a question: a start builds them into the sandbox's image, and a running sandbox gets them live. While they install, its tasks that need them cannot be checked, and a banner says so. Nothing is removed when a later lesson needs less.

The profiles themselves are described in [sandboxes.md](sandboxes.md).

## Exams

`modules/<module>/exam.yaml`:

```yaml
id: containers-from-zero-exam
title: "[[containers-from-zero]] exam: Containers from zero"
intro: What this exam asks, in a sentence or two. The page shows the counts, time, pass mark and retake rule itself.
passPercent: 80        # needed in the theory part; default 80
minutes: 20            # theory time limit; default 30
draw: 15               # questions per attempt, drawn from the pool; 0 or absent = all

questions:             # quiz and command items, same fields as in lessons
  - id: e-ps-running
    question: Which command shows only running containers?
    options:
      - text: "`docker ps`"
        correct: true
      - "`docker ps -a`"
  - id: e-rm
    kind: command      # inferred from accept/pattern when absent
    question: Remove a stopped container named web.
    accept: [docker rm web]

practical:
  intro: Markdown above the tasks.
  setup: docker pull -q nginx:alpine   # run when the learner starts the practical part
  tasks: []            # task items, same fields as in lessons; not optional
  checklist:           # checklist item, for modules without a sandbox or work it cannot check
    id: p-done
    title: Show you are set up
    items:
      - id: course
        text: You know where the course outline is.
```

Every exam needs a practical part: tasks, a checklist, or both. A module with no sandbox uses a checklist and no tasks. Question, task and checklist ids must be unique within the exam. An intro that does state the numbers ("a pool of 25", "20 minutes") must state the real ones; the check compares them with `draw`, the questions and `minutes`. The module passes when the theory part reaches `passPercent` and every practical task and checklist item is done.

## Figures

Figures use the [Excalidraw JSON format](https://docs.excalidraw.com/docs/codebase/json-schema). Each stable, course-local id has one `.excalidraw` scene and two SVG exports. Repeated lesson references share that scene. The lesson page loads the SVG images; neither the editor nor the generator runs in the browser.

```sh
bun run figures:generate     # export all committed scenes, without rewriting them
bun run figures:migrate     # convert remaining legacy diagram fences, then export
bun run check               # reject missing ids, invalid scenes, missing or stale exports
```

The migration reads each legacy fence's registry name and resolves its existing SVG component at generation time, preserving its coordinates, labels, colors and caption. It rewrites only real diagram fences, leaving examples inside longer code fences alone. Existing scenes are never overwritten by migration, so drawing edits survive subsequent runs. The old diagram compiler and component toolkit remain available for unmigrated content.

To edit a figure, open its `.excalidraw` file in Excalidraw, edit the drawing, save locally over the original scene, and run `bun run figures:generate`. Commit the scene and both SVGs together. Exports are deterministic, and `check` compares their complete contents with what the renderer produces. The web build imports SVG files with hashed asset URLs, reserves their intrinsic dimensions, selects the app's light/dark theme, and provides an enlarge dialog.

The scene's `customData.switchyard` holds `{ id, width, height, alt, palette }`: canvas dimensions, a descriptive accessible label, and an optional mapping of light hex colors to dark hex colors. Migration also stores this metadata on the first element because an editor save can discard top-level custom fields; the generator accepts that preserved copy. Keep that element's metadata when replacing a drawing. When creating a new scene, add this metadata to the scene JSON and save it as `figures/<id>.excalidraw`. Keep the id lowercase with hyphens. Increase width/height if the drawing extends beyond its original canvas, and update the alt text when the meaning changes.

The portable renderer in `packages/kit/src/figures/` draws seeded, hand-drawn strokes without a DOM, downloaded fonts or an Excalidraw runtime dependency. It supports rectangles, ellipses, diamonds, text, regular lines/arrows and freehand paths. It uses installed system fonts and a supported subset of editor styling; it is not the editor's pixel-identical exporter. Unsupported elements (such as images and frames) and elbow-routing features fail validation instead of disappearing from exports. Use regular multi-point arrows for elbows. Theme colors come from the scene palette and the renderer's zinc defaults; add palette entries when introducing custom colors.

## Checking your work

```sh
bun run check                 # compile every course, the same errors the build reports
bun run test                  # unit tests, including each course's registry test
bun run verify docker         # needs the runner: run every task and exercise solution, confirm the checks pass
bun run verify docker/storage             # one module (an alias works too)
bun run verify docker/storage/bind-mounts # one lesson; docker/storage/exam for the exam
bun run verify docker/storage <item-id>   # one item
bun run verify docker --negative          # confirm each item's checks fail on a clean sandbox
```

`verify` types each solution into a real terminal session on the item's node, so interactive solutions (`docker run -it …`, then commands, then `exit`) work. `--negative` catches checks that pass no matter what. An exam's practical tasks start after a reset and the practical's own `setup`, as its start button does. Items without a `solution` are skipped.

## Progress

Progress lives in the learner's browser (`localStorage`) and can be exported and imported on the Progress page. It is keyed by course, module, lesson, item and exam ids, which is why renames need aliases.
