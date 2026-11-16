# Programming fundamentals course: design

**Status:** draft for review
**Date:** 2026-11-16
**Kind:** a new Switchyard course, `courses/programming`
**Branch and worktree:** `feat/programming-course` at `~/worktrees/switchyard-programming`, off `origin/main`

## Intent and why

The catalog teaches tools and languages (Docker, Git, SQL, Rust, TypeScript, Redis), and every one of them assumes
the learner can already program. This course is the beginner on-ramp the catalog lacks. It is for someone who has
never written a program. It teaches how to think like a programmer, using Rust as the language.

Someone who finishes it can read and write small programs, break a problem into steps, model data with the right
structure, test and debug their own code, reason about how fast it runs, and say what the machine does when it runs
it. From there they can start the Rust course (or TypeScript, SQL or Linux) without getting lost on page one.

Rust is the user's choice. It suits the course: the compiler's errors teach, the types make data visible, and
ownership gives a concrete picture of memory that garbage-collected languages hide.

## Goals

- Teach programming from zero: what a program is, values and types, state, decisions, repetition, functions, text,
  lists, structs, enums, errors, maps, memory, recursion, searching and sorting, efficiency, data structures, I/O and
  organizing code, ending with a capstone project.
- **Concepts first, Rust second.** Each module teaches an idea that holds in every language, then shows it in Rust.
  Where Rust differs from most languages (ownership, `Result` instead of exceptions, no null), the lesson says so.
- **Graded hands-on everywhere.** Every lesson has graded items: "predict the output" quizzes (tracing code by hand),
  command blocks, and sandbox tasks where the learner writes or fixes a Cargo project and the checks run it.
- **Coverage against a real curriculum.** `courses/programming/coverage.md` maps every topic in the
  ACM/IEEE-CS/AAAI *Computer Science Curricula 2023* knowledge area SDF (Software Development Fundamentals: CS Core
  and KA Core) to the lesson that owns it, plus the foundational algorithm topics from AL that the searching, sorting
  and efficiency modules teach. The plan is not done while a topic is unmapped.
- The house standard: every term defined at first use, every command and output explained with real captured
  output, every task verified in a node, every module an exam, checks that assert invariants.

## Non-goals

- **Not the Rust course.** No lifetime annotations, trait objects, smart pointers past a first `Box`, concurrency,
  async, macros or unsafe code. Traits and generics appear only as "a promise a type keeps". Each of these points
  forward to the Rust course by URL (module links with `[[...]]` only work inside one course).
- Not computer science theory: no proofs, formal languages or complexity classes past Big-O.
- Not web, GUI or database programming. The capstone is a command-line program; the "where next" lesson points to
  the SQL, TypeScript and Linux courses.
- Not Git. One paragraph says why version control matters and links to the Git course.
- Not senior engineering (see the courses-cover-their-level rule): the course ends at a confident beginner.

## Anti-goals

- Jargon before meaning. A word is explained in plain language the first time it appears, or it does not appear.
- Rust trivia up front. A beginner never meets `&'a str`, `impl Trait` or `Box<dyn Error>` in the first part.
- `foo`, `bar` and abstract examples. Programs model real, small things: a shopping list, a thermometer log, grades,
  a bank account, a library.
- Hiding the compiler. Errors are shown and read line by line, because reading them is a skill this course teaches.
- Flaky grading. Checks build and run the learner's project and compare output; they never sleep.

## Decisions (my calls, for review)

- **Course id `programming`, title "Programming fundamentals"**, `level: Beginner`, `order: 0` so it heads the
  catalog as the first course to take. Tags: `[Programming, Rust, Problem solving]`.
- **Icon:** a new `code` icon, a single-path `</>` glyph (Simple Icons has no generic one), added in the three
  places `authoring.md` names.
- **Sandbox: `{ profile: linux, addons: [rust], nodes: 1 }`**, the existing Rust add-on (Rust 1.99.0, Cargo,
  rust-analyzer in the sandbox's VS Code, gdb and lldb). It is about 4.2 GB, which is a slow first open for a
  beginner, but the learner keeps the same sandbox when they move on to the Rust course. A slimmer add-on is a
  later option, not part of this course.
- **The editor.** Every task names a `folder:`, so "Open in the editor" opens VS Code on it. Module 1 teaches the
  editor and ten terminal commands, no more, and links to the Linux course for the rest.
- **Task style follows the Rust course.** A module's `shared/*.sh` builds the Cargo projects under
  `~/lab/<module>/<project>`; checks run `sy-run`, `sy-test` (hidden tests piped in) and the warnings helper; a task
  is "fix this program" or "finish this function" far more often than "write from a blank file", until Part 3.
- **"Predict the output" quizzes** in every lesson from module 3 on: the learner traces a short program by hand and
  picks what it prints. Tracing is the core beginner skill and costs no sandbox time.
- **Each lesson ends with "Words from this lesson"**, a short list of the terms it introduced, each in one line.
- **Figures** where a picture shows state better than prose: variables as labelled boxes, the call stack, stack and
  heap, a `Vec` growing, a linked list, a tree, a graph. Excalidraw scenes in `courses/programming/figures/`, about
  one or two per module.
- **Where the course stands:** a draft until the whole-course verify is green, then published once.

## The module map

26 modules in 5 parts, 158 lessons. The plan fixes the lesson split.

**Part 1: First programs**
1. `what-programming-is`: what a program is, source code and machine code, compilers and interpreters, why Rust;
   the sandbox, the editor and ten terminal commands; `cargo new`, `cargo run`, changing "Hello, world!"
2. `values-and-types`: whole numbers, decimals, text, true and false, characters; what a type is; the first type
   error; printing with `{}` and `{:?}`
3. `variables-and-state`: names bound to values, `let` and `mut`, shadowing, constants; tracing a program with a
   state table
4. `expressions-and-operators`: arithmetic and precedence, integer division and remainder, comparison, `&&` `||` `!`,
   overflow and what Rust does about it; expressions versus statements
5. `decisions`: `if`, `else if`, `else`, nested decisions, truth tables, `match` on numbers and ranges
6. `repetition`: `loop`, `while`, `for` over ranges; counters, accumulators, searching with a flag, `break` and
   `continue`, off-by-one errors, stopping a runaway loop
7. `functions`: defining and calling, parameters and return values, scope, the call stack, breaking a program into
   functions, side effects versus pure functions
8. `errors-and-debugging`: reading a rustc error line by line, warnings, panics and backtraces, `dbg!` and print
   debugging, stepping in the debugger, a method: reproduce, shrink, guess, check

**Part 2: Working with data**
9. `how-computers-store-data`: bits and bytes, binary and hexadecimal, integer sizes and two's complement, why
   `0.1 + 0.2` is not `0.3`, characters as numbers, memory as numbered boxes
10. `text`: `char`, `String` and `&str` at the minimum, UTF-8 in one picture, formatting, splitting, trimming,
    parsing numbers from text
11. `lists`: arrays and `Vec`, indexing and out-of-bounds panics, looping over a list, slices, sum, max, count and
    filter written by hand
12. `structs`: grouping data into named fields, methods, modelling a real thing
13. `enums-and-options`: a value that is one of several kinds, `Option` instead of null, exhaustive `match`, modelling
    state
14. `errors-as-values`: `Result`, `?`, validating input, when a panic is right, error messages for people
15. `maps-and-sets`: `HashMap`, `HashSet` and `BTreeMap`; counting, grouping, lookup tables
16. `memory-and-ownership`: stack and heap, why values move, borrowing as lending, `&` and `&mut`, `clone` and its
    cost; the mental model only, pointing to the Rust course's Ownership module for the rest

**Part 3: Thinking like a programmer**
17. `problem-solving`: understand the problem, work examples first, plan in plain words, break it down, check the
    result; a design recipe the rest of the course uses
18. `testing`: `#[test]`, `assert_eq!`, `cargo test`, edge cases, writing the test first, tests as a description of
    what the code must do
19. `functions-as-values`: closures, iterator chains (`map`, `filter`, `sum`, `collect`) as the loops from Part 1
    written another way, and a first generic function and trait
20. `recursion`: a function that calls itself, base and recursive cases, the call stack drawn, recursion versus
    loops, stack overflow
21. `searching-and-sorting`: linear and binary search, selection and insertion sort, merge sort, then `sort`,
    `sort_by_key` and `binary_search` from the standard library
22. `efficiency`: counting steps, Big-O for O(1), O(log n), O(n), O(n log n) and O(n²), timing code with `Instant`,
    choosing a data structure by what it costs
23. `data-structures`: stacks, queues with `VecDeque`, a linked list with `Box`, a binary search tree, graphs as
    adjacency lists, breadth-first and depth-first search

**Part 4: Real programs**
24. `input-and-output`: reading lines from the keyboard, command-line arguments, reading and writing files, exit
    codes
25. `organizing-code`: modules and files, a library and a binary, doc comments and `cargo doc`, using a crate,
    rustfmt and Clippy

**Part 5: Capstone**
26. `capstone`: a command-line budget tracker that keeps its records in a file, built with the design recipe and
    test first from a written spec, with structs, enums, maps, `Result` and file I/O; then a "where next" lesson
    that maps the catalog's courses to what the learner now knows

## Coverage

`courses/programming/coverage.md` lists every CS2023 SDF topic (and the AL topics named above) with its owner
lesson, and the existing `tools/coverage.ts` pattern from the Redis course is reused if it fits. The research pass
fetches the exact topic list from the published CS2023 report.

## How it gets built (from the Kafka and nginx runs)

- **Phase A, the lead:** research notes (CS2023 SDF topic list; beginner sources such as the Rust Book chapters 1
  to 9, Rust by Example, Rustlings, the Exercism Rust track, Comprehensive Rust's basics, Hello Algo's Rust code,
  CS50 and How to Design Programs for the teaching approach), the icon, `course.yaml`, `coverage.md`, the house
  style brief for writers, and module 1 written by the lead as the model every writer copies.
- **Phase B, writer agents:** at most 3 at once, each writing only its own `modules/<module>/` folder (lessons,
  `exam.yaml`, `shared/`). They never run Docker or git. The lead alone edits `course.yaml`, figures, the icon and
  commits, one commit per module.
- **Phase C, captures and checks:** every output shown is captured on Rust 1.99.0 in a node built from the sandbox
  image, and the prose is fixed where real output disagrees. Each module's tasks are smoke-tested, then
  `bun run check` and the gate run.
- **Phase D:** the whole-course `bun run verify programming` and `--negative` on the runner, then publish and PR
  (asked first). The runner on this box belongs to the Kafka session until it says it is free; a runner start
  deletes every `switchyard-*` container on the daemon, so it is not started before then.

## Constraints from the house rules

- Checks need no internet, assert invariants, compare stdout, wait with a bound, never sleep a fixed time.
- Typed solutions never open an editor or pager, never `export`, never wait at a prompt, and a program that reads
  the keyboard gets its input piped in.
- No real usernames, paths or tokens in lessons; they/them; no em dashes; no Claude attribution in commits or PRs.
- Never stage `*.sync-conflict-*` files or other sessions' work.

## Builder check (my calls)

Read as the builder who has to plan from this:

- **Module 9 sits in Part 2**, before text and lists, because integer overflow (module 4) and UTF-8 (module 10)
  both need it; module 4 gives a one-line preview and links forward.
- **Exams:** about 15 drawn from a pool of 20 to 25 questions, with 2 or 3 practical tasks; the capstone's exam is
  the project itself as practical tasks.
- **Crates:** the only third-party crate is in `organizing-code`, and the plan checks the Rust add-on's offline
  crate cache has one suitable (the Rust course already uses several); no lesson needs the network.
- **Keyboard input:** lessons that read stdin grade by piping input to `sy-run`, so no task waits at a prompt.

## Left to the builder

- The exact lessons inside each module and their names.
- Which figures each module needs, within the one or two per module above.
- The capstone's spec details, as long as it uses every part of the course.

## Settled with the user

1. Writer agents: the user approved as many as the work needs, with a review of every module after it is written.
2. The language is Rust (the user weighed C and kept Rust); the module map and `order: 0` stand.

## What the build changed (my calls)

- **Three lessons added** after the CS2023 check: `maps-and-sets/how-a-hash-map-works`,
  `data-structures/priority-queues` and `organizing-code/code-other-people-wrote` (158 lessons in all).
- **Captures and task proofs ran in `prog-node`**, an unlabelled copy of the add-on-free sandbox image with Rust
  1.99.0 and the add-on's graders, because the runner on this machine belonged to another session. The
  whole-course runner verify is still the gate before publishing.
- **Grading helpers beyond the Rust course's**: some modules grade functions in a binary's `main.rs` with hidden
  tests appended to a copy (`probe.sh`, `hidden.sh`, `include!`), so no `pub` is needed before
  `organizing-code`; lists and later modules use library packages with `sy-test`.
- **Figures** are Excalidraw scenes generated from compact specs in the Rust course's palette: 67 across the first
  25 modules, two or three each, each checked as a rendered preview.
- **Typed solutions are safe to run twice**: a solution that adds to a file checks first, so a second run still
  builds.
