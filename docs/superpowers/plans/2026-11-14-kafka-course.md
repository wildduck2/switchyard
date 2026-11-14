# Kafka Course Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship `courses/kafka`, a master-class course on Apache Kafka 4.4 with a comparison thread through RabbitMQ,
NATS JetStream, Redpanda, Pulsar, Redis Streams and the cloud services: 44 modules in 10 parts, every docs page and
`bin/` tool mapped to a lesson, on the `linux` profile with Kafka running on the node.

**Architecture:** Phase A (the lead, alone) spikes the install and memory, then builds the add-ons (`kafka` with the
JRE, Kafka, kcat and the `klab` topology helper; `typescript-kafka`; `rabbitmq`; `nats`; `redpanda`), the coverage
file and the course skeleton. Phase B: writing agents, at most 3 at a time, write modules from the docs and the
research notes, with no Docker. Phase C: the lead captures every module's output in a capture node, fixes the prose
the real output contradicts, smoke-tests the tasks, gates and commits. Phase D: coverage, the whole-course runner
verify (asked first), publish, PR (asked first).

**Tech Stack:** Apache Kafka 4.4.0 (official tarball), OpenJDK 21 or 25 headless, kcat, RabbitMQ 4.x, nats-server
and the nats CLI, Redpanda (dev mode), Debezium 3.6, Apicurio Registry or Karapace, Node 24 with
`@confluentinc/kafka-javascript`, Bun and the kit compiler, Ubuntu 26.04 nodes.

**Spec:** `docs/superpowers/specs/2026-11-14-kafka-course-design.md` (goals, decisions, the module map, settled
calls). Research with URLs: `~/switchyard-backups/helpers/kafka/research.md`.

## Global Constraints

- Work only in the worktree `.claude/worktrees/lesson-addons` on `feat/kafka-course`. Never touch the main checkout
  (`feat/system-design-course`), `courses/system-design`, the runner on :4839, or any container that is not this
  plan's.
- **Resources (the user's rule):** at most 3 writing agents at once; agents never run Docker, git commits, or
  anything heavier than reading and writing files; only the lead runs captures, one capture node at a time; no
  second Docker daemon; every broker `KAFKA_HEAP_OPTS` 256 MB or less unless the spike fixes another value; before
  each capture batch, Mac `df -h /` free over 8 GB and `memory_pressure` normal, or pause.
- The `linux` profile does not change; the course's needs go into its own add-ons.
- One commit per module or add-on, listing paths explicitly; no Claude attribution lines; never stage
  `*.sync-conflict-*` or other sessions' files; never bare `git stash`.
- The gate (`fixmodes.sh; bunx turbo run lint typecheck test check build`) runs once per phase-C batch, never while
  agents run, chained with `&&` before the commit.
- The compiler refuses unknown keys. Quiz options take `text`, `correct`, `why` (or `explain`); tasks take `id`,
  `title`, `goal`, `hints`, `checks`, `solution`, `setup`, `folder`, `node`, `optional`; `within` only on a check.
  One quiz per ```` ```quiz ```` block. No trailing fence after the last task.
- Checks need no internet, compare stdout only, assert invariants, wait for readiness with a bound, never `sleep` a
  fixed time, print what they saw on give-up. Typed solutions never open an editor or pager, never `export`, never
  wait at a prompt, never run a command that does not return (a console consumer needs `--max-messages` or
  `--timeout-ms`).
- Every output shown is captured on Kafka 4.4.0. A feature newer than 4.0 names its version and KIP. Every command,
  field and output line shown is explained. No 172.x addresses; 192.0.2.x in examples. They/them.
- Vendor comparisons are named as vendor sources. No links to System Design modules (it is not on main).
- The course stays `status: draft` until Task 60.

## Review Focus

1. **A lesson leaves brokers, Connect, a registry or a comparison broker running.** After the reset, no `java`
   process is left but the default node, nothing listens but 9092/9093, and `klab` data dirs are gone. Pinned in
   Task 2.
2. **A lesson changes cluster state the next lesson relies on** (topics, ACLs, quotas, features, SCRAM users,
   finalized versions). The reset re-formats the default node from a fixed cluster ID. Pinned in Task 2.
3. **Memory**: a three-node cluster, Connect with Debezium and PostgreSQL, or Kafka beside RabbitMQ pushes the
   Docker VM's 2 GB. The spike measures each; a lesson that does not fit is shrunk before it is written. Pinned in
   Task 1.
4. **A typed solution runs a consumer that never returns** and wedges the node's one terminal. The lint refuses a
   console consumer or share consumer without a bound. Pinned in Task 4.
5. **Rebalance, election and lag checks on a loaded VM.** Each polls the state it asserts
   (`kafka-consumer-groups.sh --describe`, `kafka-topics.sh --describe` for leaders and ISR) with a bound. Pinned in
   Task 4.

---

## File structure

| File | Responsibility |
| --- | --- |
| `sandboxes/linux/addons/kafka/addon.yaml` | JRE, Kafka 4.4.0 under /opt/kafka (SHA-512 checked), kcat, the default combined node, reset, ready |
| `sandboxes/linux/addons/kafka/files/usr/local/bin/klab` | starts and stops a single node, a 3-node cluster, a second cluster, Connect, a registry |
| `sandboxes/linux/addons/kafka/files/usr/local/lib/sandbox/start.d/kafka` | starts the default node on 9092 |
| `sandboxes/linux/addons/typescript-kafka/addon.yaml` | `@confluentinc/kafka-javascript` pinned, on top of `typescript` |
| `sandboxes/linux/addons/{rabbitmq,nats,redpanda}/addon.yaml` | the comparison brokers, small footprints, start and reset |
| `courses/kafka/course.yaml`, `coverage.md` | outline and coverage |
| `courses/kafka/modules/<module>/<lesson>.md`, `exam.yaml`, `shared/` | lessons, exams, fixtures |
| `courses/kafka/diagrams/*.tsx`, `names.json` | diagrams |
| `packages/kit/src/` icon files and tests | the `kafka` course icon |

---

## Phase A: the lead, sequentially

### Task 1: Spike: install and memory
- [ ] Make one capture node from the base image (as `capnode.sh` does), no labels.
- [ ] Install a JRE (try `openjdk-25-jre-headless`, else 21), download `kafka_2.13-4.4.0.tgz`, check its SHA-512.
- [ ] Measure RSS for: one combined node at 256 MB heap; three combined nodes at 192 and 256 MB; Connect standalone;
  Kafka plus RabbitMQ (WAL lowered), plus NATS, plus Redpanda dev mode at 512 MB. Record VM free memory each time.
- [ ] Decide Java, heaps, the registry (Apicurio vs Karapace offline), and which topologies fit. Write the findings
  into the spec under "Findings (spike)". Expected: every Part 1-8 topology fits; any that does not gets its
  fallback written down.
- [ ] Commit the spec.

### Task 2: The `kafka` add-on and `klab`
- [ ] Write the addon test first in `apps/runner/src/__tests__/profiles.test.ts`: `kafka` is in the linux profile's
  add-on list, its scripts parse under sh, and its reset lists `klab stop`. Watch it fail.
- [ ] `addon.yaml`: install, remove, reset, ready (`kafka-topics.sh --bootstrap-server localhost:9092 --list` exits 0).
  The install formats the default node with a fixed cluster ID and keeps a clean copy for the reset.
- [ ] `klab` commands: `klab single`, `klab cluster [N]` (combined nodes on 9092/9192/9292, controllers 9093/9193/
  9293), `klab second` (a second cluster for MirrorMaker 2), `klab connect [standalone|distributed]`,
  `klab registry`, `klab stop`, `klab status`. Each waits for its ready line in its own log, never sleeps fixed.
- [ ] Smoke-test in the capture node: each command starts, `klab status` names it, `klab stop` and the reset leave
  only the default node (Review Focus 1 and 2).
- [ ] Gate and commit.

### Task 3: The other add-ons
- [ ] `typescript-kafka` (sorts after `typescript`), `rabbitmq`, `nats`, `redpanda`, each with a profiles test line,
  `apt -s` checked for removals, smoke-tested alone and beside Kafka. Gate and commit each.

### Task 4: Coverage file and lint
- [ ] `courses/kafka/coverage.md` lists every docs page under kafka.apache.org/44 (from the research notes' docs
  tree) and every `bin/` script, each with its owner lesson id.
- [ ] Extend `tools/coverage.ts` (or add a Kafka mode) so `pages` and `tools` modes check `coverage.md` against the
  lessons, and the lint refuses unbounded consumers and bare `sleep` in checks (Review Focus 4, 5). Test first.
- [ ] Gate and commit.

### Task 5: Course skeleton and icon
- [ ] `courses/kafka/course.yaml` (draft, the 10 parts, `sandbox: { profile: linux, nodes: 1, shell: bash,
  addons: [kafka] }`), the `kafka` icon in the kit with its tests (test first). Gate and commit.

---

## Phase B: writing agents (3 at a time)

### The agent brief (every module task)

Each agent gets: the spec, the research notes, `docs/authoring.md`, one finished Redis module as a model
(`courses/redis/modules/streams/`), its module's rows from `coverage.md`, and these rules:

- Write `courses/kafka/modules/<module>/<lesson>.md` for each lesson, and `exam.yaml` (40 questions, 3 practical
  tasks), and add the module's entry to a fragment file `courses/kafka/.outline/<module>.yaml` (the lead merges
  fragments into `course.yaml`, so agents never edit the same file).
- Read the official docs page for every topic before writing it (WebFetch), and cite them in `sources`.
- Console blocks fenced `console runnable` hold the exact commands with the output the docs show or the agent
  expects; the lead replaces every output with a real capture. Prose that
  depends on a specific value says so in an HTML comment `<!-- capture: ... -->` so the lead checks it.
- Tasks: setup, checks and solutions follow the Global Constraints; checks use only `kafka-*.sh`, `kcat` or files.
- From Part 2 on, every module ends its last lesson with a "How others do it" section: RabbitMQ, NATS JetStream,
  Redpanda, Pulsar, Redis Streams, the cloud services as relevant, a table, a "when you would pick it" line, vendor
  sources named.
- No Docker, no git, no edits outside the module folder and its fragment file. Report the files written and any
  fact it could not verify.

### Tasks 6-49: one per module, in the spec's order

Each task is "write module N per the agent brief". The lessons named in the spec's module line are the floor.
Batches of 3: Tasks 6-8 (modules 1-3), 9-11, ... The lead starts the next batch when a batch reports, merges its
outline fragments, and runs `bun run --cwd courses/kafka check` (light) on it.

## Phase C: the lead, per batch of written modules

### Tasks 50-58: capture, fix, commit (one task per part)
- [ ] Check Mac free disk and memory pressure.
- [ ] For each lesson, reset the capture node with the module's add-ons and run the lesson capture (redcap-style),
  one lesson at a time.
- [ ] Read every `<!-- capture -->` note and every sentence near changed output; fix what the real output
  contradicts; remove the notes.
- [ ] Smoke-test every lesson and exam task (setup twice, checks fail before and pass after the solution).
- [ ] Coverage `check` and `lint` for the part's modules report nothing. Gate, commit one commit per module.

## Phase D: finish

### Task 59: Coverage complete
- [ ] `pages` and `tools` coverage exit 0; check and lint over every module report nothing. Ledger it.

### Task 60: Whole-course verify and publish
- [ ] Ask the user before using the runner. Run `bun run verify kafka`, then `--negative`; fix and rerun failures.
- [ ] `status: published`, gate, commit. Ask the user before the push and the PR.

### Task 61: Wrap-up
- [ ] Remove capture nodes, scratch folders; update the roadmap memory; list the rulings.
