# Programming Fundamentals Course Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship `courses/programming`, a beginner course that teaches programming from zero in Rust: 26 modules,
158 lessons, a module exam each, graded in the sandbox on the existing `rust` add-on.

**Architecture:** The lead sets up the outline, icon, capture node and task checker (Phase A). Writer agents in a
workflow write one module each and a fresh reviewer per module checks it against the brief below (Phase B). The
lead gates and commits each module (Phase C). The whole-course runner verify, publish and PR come last (Phase D).

**Tech Stack:** Rust 1.99.0 (the `rust` add-on), Cargo, the add-on's graders `sy-run`, `sy-test`, `sy-build`,
`sy-lint`, the kit compiler (`bun run check`), Bun.

**Spec:** `docs/superpowers/specs/2026-11-16-programming-course-design.md`

## Global Constraints

- Work only in `~/worktrees/switchyard-programming` on `feat/programming-course`. Never touch the main checkout,
  other courses, other worktrees, the runner on :4839 or any `switchyard-*` container.
- Writers write only `courses/programming/modules/<their module>/`. The lead alone edits `course.yaml`,
  `coverage.md`, figures, the icon, and runs git. One commit per module, paths listed explicitly, no attribution
  trailer.
- Captures and task proofs run in `prog-node` (an unlabelled container from the add-on-free sandbox image with Rust
  1.99.0 and the graders), as `learner`, under `/home/learner/lab/<module-id>/`.
- `bun ~/switchyard-helpers/programming/try.ts <module>` and `--negative` must both pass for a module before commit.
- The course stays `status: draft` until the whole-course runner verify is green.
- No em dashes anywhere. They/them. No real usernames, paths or tokens.

## Review Focus

1. **A check that passes untouched.** Every task's checks must fail on its fresh setup: `try.ts --negative`.
2. **A typed solution that hangs the terminal**: an editor, a pager, a program waiting for keyboard input, an
   infinite loop, `!$` in a line (zsh history expansion), an `export`. Reviewers grep solutions for these.
3. **Output that was not captured.** Every output shown, and every "predict the output" answer, is real output from
   `prog-node`. Reviewers re-run a sample of each module's programs.
4. **A lesson that uses what has not been taught.** The feature ladder below; reviewers read each lesson for it.
5. **A beginner lost on a word.** Every new term is defined in plain words at first use and listed in "Words from
   this lesson".

---

## Task 1: Phase A, the lead (done before the workflow starts)

**Files:** `courses/programming/course.yaml`, `courses/programming/{package.json,tsconfig.json,diagrams/}`,
`packages/kit/src/types.ts`, `packages/kit/src/compiler/course.ts`, `apps/web/src/blocks/course-icon.tsx`,
`apps/web/src/blocks/__tests__/course-icon.test.tsx`, `~/switchyard-helpers/programming/try.ts`.

- [x] Worktree off `origin/main`, `bun install`.
- [x] `bun run new:course programming`; outline of 26 modules and 158 lessons in `course.yaml`.
- [x] The `code` icon in the kit type, the compiler's list, the web drawing and its test.
- [x] `prog-node` built (`mknode.sh`), `try.ts` written.
- [ ] `bun run check` and the icon test pass; commit "Programming course: the outline and its icon".

## Task 2: Phase B, the writing workflow

One pipeline over the 26 modules: **write** (one agent per module, following the brief) then **review** (a fresh
agent per module that reads every file against the brief, fixes what it finds, and re-runs the checks). Each stage
returns the structured report below.

- [ ] Run the workflow; collect the reports.
- [ ] For each module whose report is not clean, send it back to its reviewer or fix it inline.

Report schema: `{ module, lessons: [ids], tasks, quizzes, tryPass: bool, negativePass: bool, checkClean: bool,
courseYamlRequests: [string], figureIdeas: [string], concerns: [string] }`.

## Task 3: Phase C, the lead gate and commits

- [ ] Apply accepted `courseYamlRequests` to `course.yaml`.
- [ ] Per module: `bun run check` for the course, `try.ts <module>` and `--negative` green, a read of one lesson.
- [ ] `coverage.md` from the research notes: every CS2023 SDF topic and the named AL topics to an owner lesson.
- [ ] `bunx turbo run lint typecheck test check --filter=@switchyard/course-programming --filter=@switchyard/web --filter=@switchyard/kit`.
- [ ] One commit per module.

## Task 4: Phase D, verify, publish, PR

- [ ] When the Kafka session says the runner is free: `bun run verify programming` and `--negative`, green.
- [ ] Flip `status: published`; full gate; ask the user before pushing and opening the PR.

---

## The writer brief

Every writer and reviewer works from this section. Read the spec too.

### Who you are writing for

Someone who has never written a program. They can use a computer and a browser; they have never opened a
terminal. Write in plain, direct, second-person English with short sentences. The first time a technical word
appears, put it in **bold** and explain it in plain words in the same sentence or the next. Never use a word you
have not explained. Examples model small real things (a shopping list, thermometer readings, exam grades, a bank
account, library books, a recipe, a train timetable), never `foo` or `bar`.

Teach the idea first, in words and a small picture, then show it in Rust. Where Rust differs from most languages
(no null, errors as values, ownership, immutable by default), say so in one sentence so the learner can carry the
idea elsewhere.

### The feature ladder

A lesson may use only what its own module teaches and what earlier modules taught. Modules, in order:
1 what-programming-is, 2 values-and-types, 3 variables-and-state, 4 expressions-and-operators, 5 decisions,
6 repetition, 7 functions, 8 errors-and-debugging, 9 how-computers-store-data, 10 text, 11 lists, 12 structs,
13 enums-and-options, 14 errors-as-values, 15 maps-and-sets, 16 memory-and-ownership, 17 problem-solving,
18 testing, 19 functions-as-values, 20 recursion, 21 searching-and-sorting, 22 efficiency, 23 data-structures,
24 input-and-output, 25 organizing-code, 26 capstone.

Fixed points: `println!` with `{}` from 1, `{:?}` from 2; `for` over ranges from 6, over arrays and vectors from 11;
`&str` parameters and `&` borrows may appear from 10 as "lending", explained fully in 16; `.parse()` may appear in 10
with a plain `match` on `Ok`/`Err` that points to [[errors-as-values]]; no `?` before 14; no closures or iterator
adaptors (`map`, `filter`, `collect`) before 19, except `.iter()` and `.enumerate()` in a `for` from 11; no
`#[test]` in lessons before 18 (hidden grading tests are fine anywhere); no reading the keyboard, files or arguments
before 24 (earlier programs keep their data in the code); no `mod` or crates before 25. When an idea needs
something later, say "you will meet this in [[module-id]]".

### Files you write

- `courses/programming/modules/<module>/<lesson>.md` for every lesson your module lists in `course.yaml` (ids are
  fixed; do not edit `course.yaml`; ask for changes in your report).
- `courses/programming/modules/<module>/exam.yaml`.
- `courses/programming/modules/<module>/shared/*.sh`: copy `mk.sh`, `lib.sh` and `warns.sh` verbatim from
  `courses/rust/modules/common-concepts/shared/`, then one setup script per lesson that has tasks.

Read `courses/programming/coverage.md`: every row that names one of your lessons (or `<your module>/*`) is a
CS2023 topic that lesson must teach, and the research notes behind it are in
`.superpowers/sdd/2026-11-16-programming/research.md`. Read `docs/authoring.md` first: it is the format reference. Model your task style on
`courses/rust/modules/common-concepts/` (read `control-flow.md` and its `shared/`), but your tone is for a beginner.

### A lesson

Frontmatter: `id`, `title`, `summary` (one or two sentences), `minutes`, `objectives` (two to four), `sources` (the
pages it is built on: Rust Book, Rust by Example, std docs, the rustc error index; https only), `resources` (one to
three links to go further, each with `kind` and a one-line `note`). A link may appear only once per lesson. Do not
write a Resources heading; the site adds it.

Body, with `##` headings:

1. An opening of two or three sentences: a real situation where the idea is needed.
2. The idea in plain words, with a small picture where state matters (a ```text block drawing boxes, a table, a
   stack of calls).
3. The Rust code, then its real output in a ```console block (`$ cargo run` and what it printed), then what each
   line does.
4. At least two "predict the output" quizzes from module 3 on: a short program the learner traces by hand. One quiz
   per ```quiz block, options with `text`, `correct`, `why`, and an `explain`.
5. At least one graded task, or, for a purely conceptual lesson, at least three quizzes or command blocks.
6. A ```mistakes block with the errors beginners actually make here, each with the compiler's real message.
7. `## Words from this lesson`: a bullet list, `- **term**: one line`.

Aim for 900 to 1800 words of prose plus code. Every lesson is fully detailed: no step left implied, every output
explained.

### Real output only

Every program shown and every output quoted is run in `prog-node` first. Build your programs where the lesson says
they live:

```sh
docker exec -u learner -e HOME=/home/learner -w /home/learner prog-node sh -c 'mkdir -p lab/<module> && cd lab/<module> && cargo new -q <project>'
docker exec -i -u learner -e HOME=/home/learner prog-node sh -c 'cat > /home/learner/lab/<module>/<project>/src/main.rs' < main.rs
docker exec -u learner -e HOME=/home/learner -w /home/learner/lab/<module>/<project> prog-node cargo run
```

Paste the output as printed, including Cargo's `Compiling` and `Finished` lines when the block shows `cargo run`.
Never invent an error message: break the program in the node and copy what rustc says. Use only `docker exec` into
`prog-node`; run no other Docker command.

### Tasks

Fields: `id`, `title`, `goal`, `hints`, `folder`, `setup`, `checks`, `solution`, `optional`. Check fields: `name`,
`run`, `expect` or `match` or `exit`, `within`. Nothing else: the compiler refuses unknown keys.

- `folder: /home/learner/lab/<module>/<project>`, project names in snake_case.
- `setup: |` then `@include shared/<script>.sh`. The script uses `mk` (a binary package from a heredoc) or `lib`
  (a library package, for functions graded with hidden tests). Both keep a package that is already there, so
  pressing Prepare again never destroys the learner's work. Setups run in dash: no bashisms, no `\x` in printf.
- Up to module 16, most tasks are "fix this program" or "finish this function" from a starting package; from 17
  on, more start from a stub and a spec.
- Checks: `sy-run DIR [args]` prints only the program's stdout (or `build failed: E0308` and the codes);
  `printf '...' | sy-run DIR` feeds input; `sy-test DIR <<'RS' ... RS` runs hidden tests against a library
  package (`use <package>::<fn>;`); `sy-build DIR` prints `ok` or the error codes; `warns DIR` (from `warns.sh`,
  included in the check's `run`) prints `no warnings` or the warnings; `sy-lint DIR` from module 25 on. A check that
  greps the source (to require a `for` loop, say) asserts an invariant, and prints counts, not lines.
- Every check fails on the untouched setup and passes after the solution.
- `solution: |` is typed into the learner's login zsh: `cd` into the folder, `cat > src/main.rs <<'RS'` (or
  `src/lib.rs`) with the whole file, `RS`, then optionally `cargo run`. Never `!$` or `!!` anywhere in it; never
  `export`; never an editor, a pager, an interactive prompt or a program that waits for input without a pipe;
  never a shell variable named `path`, `status` or another zsh special name.

### Exams

`exam.yaml`: `id: <module>-exam`, `title: "[[<module>]] exam: <module title>"`, a one-or-two-sentence `intro` (any
number it states must be exact), `passPercent: 80`, `minutes: 20`, `draw: 15`, a pool of 20 to 25 questions (quiz
and command items, ids `e-...`, many of them "predict the output"), and `practical` with two or three tasks (ids
`p-...`, same rules as lesson tasks, folders under `/home/learner/lab/<module>/exam/`).

### Before you report

From `courses/programming`: `bun ../../packages/kit/cli/switchyard.ts check .` with no error in your files (other
writers' half-finished modules may show errors; ignore those). Then
`bun ~/switchyard-helpers/programming/try.ts <module>` and `bun ~/switchyard-helpers/programming/try.ts <module>
--negative`, all PASS. Grep your files for the em dash (U+2014, `grep -rn $'\u2014'`) and remove every one. Report with the schema in Task 2.
