# Redis Course Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship `courses/redis`, a master-class course on Redis Open Source 8.x: 66 modules in 12
parts plus a capstone, every command and docs page mapped to a lesson, on the `linux` profile with
Redis running on the node.

**Architecture:** Phase A spikes the install, then builds two add-ons (`redis` for the server, its
tools, the lab data and the `rlab` topology helper; `redis-apps` for node-redis on top of the
`typescript` add-on) and a coverage tool that maps `COMMAND DOCS` and the docs pages to lessons.
Phases B to M write the modules part by part. Every module is captured in this plan's own capture
nodes and committed after the course check and the gate. Per the user ("write it first then
validate later"), there is no runner verify per module: one whole-course verify runs at the end.

**Tech Stack:** Redis Open Source 8.x (the newest stable when Task 1 runs), redis-cli,
redis-benchmark, redis-check-rdb/aof, Node 24 and node-redis, Bun 1.3 and the kit compiler, Ubuntu
26.04 nodes, Codex for exam drafts.

**Spec:** `docs/superpowers/specs/2026-11-13-redis-course-design.md`. The split with System Design,
the goals, the decisions and the module map are defined there and not repeated here.
`courses/redis/course.yaml` becomes the module and lesson list, and `coverage.md` assigns every
command and docs page to its lesson.

## Global Constraints

- Work only in the worktree `.claude/worktrees/lesson-addons` on `feat/redis-course`. Never touch
  the main checkout (the System Design session's `feat/system-design-course`), `courses/system-design`,
  the runner on :4839, or any container, network, volume or image that is not this plan's.
- The `linux` profile does not change. The course's needs go into `sandboxes/linux/addons/redis`
  and `sandboxes/linux/addons/redis-apps`.
- No subagents and no workflows (the user's rule). Codex drafts exams through the existing exam
  pipeline, as for the Linux course.
- One commit per task with `git commit -q -F <file> -- <paths>`, listing only this plan's paths.
  The message file has a unique name in the scratchpad; read the commit back with `git log -1`.
  Never stage `*.sync-conflict-*`, `.dump-*.ts` or another session's files. Never bare `git stash`.
- The gate: `sh ~/switchyard-backups/helpers/fixmodes.sh; set -o pipefail; bunx turbo run lint
  typecheck test check build --output-logs=errors-only > $S/gate-<task>.log 2>&1`, chained with
  `&&` before the commit and never piped into `tail`.
- The compiler refuses unknown keys. Quiz options take `text`, `correct`, `why`. Tasks take `id`,
  `title`, `goal`, `hints`, `checks`, `solution`, `setup`, `folder`, `node`, `optional`. A
  `timeout` goes only on a check.
- The course stays `status: draft` until Task 74.
- Captures, smoke tests and exam checks run in capture nodes made by
  `~/switchyard-backups/helpers/capnode.sh`, which carry no `dev.switchyard` label. Copy capture
  scripts into the node and run them from the file; never `sh -s <`. Remove the nodes at the end of
  each phase.
- The sandbox VM is shared with System Design. Before a download or image build over 500 MB, check
  `df -h /System/Volumes/Data`. Any runner start or `bun run verify` is agreed with the user first.
  So is every push, PR, merge and publish.
- Checks need no internet, compare stdout only, assert invariants (never a memory size, a time, a
  run ID, a port of an ephemeral client, or a count that varies), wait for readiness, never `sleep`
  a fixed time, and print the state they found when they give up.
- Typed solutions never open an editor or pager, never `export`, never wait at a prompt, and never
  run a command that does not return: no bare `SUBSCRIBE`, `PSUBSCRIBE`, `SSUBSCRIBE`, `MONITOR`,
  `BLPOP ... 0`, `XREAD BLOCK 0`, `redis-cli --stat` or `--latency` without `-i`/count bounds or a
  `timeout`/background wrapper.
- Every output shown is captured on the pinned version. A feature newer than 8.0 names its version.
  Every command, field and line of output shown is explained. `…` trims output, never the line the
  lesson is about. Command blocks a learner runs are fenced `runnable`.
- Use-case lessons link to the matching System Design module for the theory and do not re-teach it.
- Content uses they/them, shows no real usernames, author paths, tokens or Docker 172.x addresses.
- No add-on larger than the SQL add-on (about 1.5 GB on disk).

## Review Focus

1. **A lesson leaves extra servers running** (replicas, Sentinels, a six-node cluster on 7000-7005,
   a server on a custom port). After the reset, `pgrep -c redis-server` is `1`, nothing listens
   on any port but 6379, and no `nodes-*.conf`, `sentinel*.conf` or `rlab` data dir is left.
   Pinned in Task 2.
2. **A lesson changes the server itself**: `CONFIG SET` plus `CONFIG REWRITE`, `ACL SETUSER` and
   `ACL SAVE`, `requirepass`, `FUNCTION LOAD`, `maxmemory` with an eviction policy, `MODULE` state,
   a `FLUSHALL`, a renamed command. After the reset, a plain `redis-cli ping` answers `PONG` with
   no auth, `DBSIZE` is the lab data's fixed count, `FUNCTION LIST` is empty and `CONFIG GET
   maxmemory` is `0`. Pinned in Task 2.
3. **A typed solution runs a command that never returns** and wedges the node's one terminal.
   The lint step refuses it before commit. Pinned in Task 4.
4. **A two-node lesson**: a replica on node 2 must reach the primary on node 1, which by default
   binds 127.0.0.1 with protected mode on. `rlab expose` makes node 1 reachable by name, the reset
   puts the loopback-only default back. Pinned in Task 2.
5. **Expiry, eviction, replication lag and failover checks run on a loaded VM.** Each waits on
   the state it asserts with a bound (expired keys via `EXISTS` polled, `INFO replication` polled
   for `master_link_status:up`, `SENTINEL get-master-addr-by-name` polled for the new port) and
   prints what it saw on give-up. The lint step flags a bare `sleep` in a check. Pinned in Task 4.

---

## File structure

| File | Responsibility |
| --- | --- |
| `sandboxes/linux/addons/redis/addon.yaml` | install the pinned server and tools, keep the fresh state, reset, ready |
| `sandboxes/linux/addons/redis/files/usr/local/lib/sandbox/start.d/redis` | starts the default server on 6379 |
| `sandboxes/linux/addons/redis/files/etc/redis/redis.conf` | the course's default config (a copy of upstream's with the course's few changes, commented) |
| `sandboxes/linux/addons/redis/files/usr/local/bin/rlab` | starts and stops lesson topologies |
| `sandboxes/linux/addons/redis/files/usr/local/share/redis-lab/` | the fixed lab data sets and the shipped embeddings |
| `sandboxes/linux/addons/redis-apps/addon.yaml` | node-redis (pinned) and the app skeleton, on top of `typescript` |
| `courses/redis/tools/coverage.ts` | command and docs-page coverage, and the solution/check lint |
| `courses/redis/tools/data/` | the scripts that build the lab data and embeddings (run once, output committed in the add-on) |
| `courses/redis/course.yaml`, `coverage.md`, `package.json`, `tsconfig.json` | outline, coverage, the course's test script |
| `courses/redis/modules/<module>/<lesson>.md`, `exam.yaml`, `shared/` | lessons, exams, fixtures |
| `courses/redis/diagrams/*.tsx`, `names.json` | diagrams |
| `packages/kit/src/types.ts`, `course.ts`, `course-icon.tsx` and their tests | the `redis` course icon |

---

## Phase A: install spike, add-ons, coverage, the course skeleton

### Task 1: Spike: version, install and the AI step

Throwaway, in `sy-linux-cap-1` with no add-ons. Findings go into a "Findings" section appended to
the spec, committed.

- [ ] **Step 1: Pin the version.** Check redis.io's release notes and the `redis/redis` GitHub
  releases for the newest stable 8.x (8.10.x is reported; confirm or fall back to 8.8.x). Write the
  exact version, its date and the release-notes URL into Findings.
- [ ] **Step 2: Try Redis's apt repository** (`packages.redis.io`, the pinned version for Ubuntu
  26.04's codename or the nearest one it publishes). Prove it with `apt -s` first: no `Remv` line.
  Pass if `redis-server --version` prints the pinned version and `redis-cli MODULE LIST` (or
  `INFO modules`) shows search, ReJSON, timeseries, bf and vectorset.
- [ ] **Step 3: Only if Step 2 fails, try a source build** with `BUILD_WITH_MODULES=yes`. Record
  the build time, the toolchain it needs and the disk it takes; the build happens at add-on build
  time, never in a lesson. Pick the method that passes; record why the other lost.
- [ ] **Step 4: A second, older version for the rolling-upgrade lesson** (Task 61). Decide whether
  the add-on ships one older 8.x binary beside the pinned one (from the same source as Step 2/3),
  or the lesson uses `rlab` with `--version old`. Record the choice and the extra disk.
- [ ] **Step 5: The AI step offline.** In the node, with the network off after install (`ip link
  set eth0 down` inside the capture node only), prove one of:
  (a) transformers.js with all-MiniLM-L6-v2 ONNX files shipped in the add-on embeds a sentence in
  under 5 s and the vector matches the one computed on the Mac to 4 decimals; or
  (b) if (a) busts the size budget or is too slow, the lessons use only shipped vectors, including
  a fixed table of query vectors. Record which, and the size.
- [ ] **Step 6: Measure** idle RSS of one server with all modules, a six-node cluster plus three
  replicas' RSS, and the add-on's disk. The add-on's `memory:` comes from this.
- [ ] **Step 7: Commit** `redis: the install spike's findings` (the spec only). Remove the node.

### Task 2: The `redis` add-on and `rlab`

**Files:**
- Create: `sandboxes/linux/addons/redis/addon.yaml` and the `files/` above.

**Interfaces:**
- Consumes: Task 1's method, version and memory figure.
- Produces:
  - The add-on name `redis`. The default server runs as user `redis`, port 6379, bind
    `127.0.0.1 -::1`, config `/etc/redis/redis.conf`, data `/var/lib/redis`, no password.
  - The lab data loaded at the fresh state, with a fixed key count `N_LAB` written to
    `/usr/local/share/redis-lab/dbsize` so checks can compare against it.
  - `rlab` (POSIX sh, runs as the learner through `sudo -n` where it must):
    - `rlab server <port> [args...]` starts a server on a port, data in `/var/lib/rlab/<port>`.
    - `rlab replicas <n>` starts `n` replicas of 6379 on 6380.. and waits for
      `master_link_status:up` on each.
    - `rlab sentinel <n>` starts `n` Sentinels on 26379.. watching `mymaster` = 6379, waits until
      each reports the others.
    - `rlab cluster <primaries> [replicas-per]` creates a cluster on 7000.. with
      `redis-cli --cluster create --cluster-yes` and waits for `cluster_state:ok`.
    - `rlab expose` rebinds 6379 to the node's address too, turns protected mode off for the
      lab's address range only, and prints the address name (`node$N`).
    - `rlab status` lists what runs, one line per process: `role port`.
    - `rlab stop` kills every `rlab` process by its pid file (never `pkill -f` on its own text;
      see the self-match memory) and removes `/var/lib/rlab`.
    - Every wait gives up after 30 s with the state it saw, exit 1.
  - The reset: `rlab stop`; stop the default server; restore `/etc/redis` and `/var/lib/redis`
    from the fresh copy kept at install; remove `~/.rediscli_history` and `~/.redisclirc`; the
    base reset's start.d brings 6379 back.
  - ready: `redis-cli ping` prints `PONG` and `redis-cli MODULE LIST` names `search`.
- [ ] **Step 1: The add-on**, in the SQL add-on's shape (install, a fresh copy for the reset,
  start.d, remove that stops by name before purging, ready, memory). The description says what it
  holds and its disk size.
- [ ] **Step 2: The lab data.** Write `courses/redis/tools/data/build.ts`: it builds, from fixed
  seeds, the small data sets the lessons use (users and sessions, a product catalog as hashes and
  JSON, page views, a leaderboard, sensor readings, a geo set of cities, a text corpus of about
  2,000 short documents, a stream of orders) as a `redis-cli --pipe` RESP file, plus the
  embeddings from Task 1 Step 5 as a binary file. Output goes in the add-on's
  `files/usr/local/share/redis-lab/`. Each data set loads into its own key prefix so a lesson can
  name it. Total under 50 MB.
- [ ] **Step 3: `rlab`**, with the interface above.
- [ ] **Step 4: Smoke tests** in `sy-linux-cap-1` and `-2` (`capnode.sh 2 redis`):
  - `redis-cli ping` is `PONG`; `redis-cli DBSIZE` equals `dbsize`.
  - Review Focus 1: `rlab cluster 3 1; rlab sentinel 3; rlab server 6390`, then the reset:
    `pgrep -c redis-server` is `1`, `pgrep -c redis-sentinel` is `0`, `ss -Hltn` lists only 6379
    for Redis, `/var/lib/rlab` is gone.
  - Review Focus 2: `CONFIG SET requirepass x`, `CONFIG REWRITE`, `ACL SETUSER bob on >p ~* +@all`,
    `ACL SAVE` (if aclfile is set), `FUNCTION LOAD` of a one-line library, `CONFIG SET maxmemory
    1mb`, `FLUSHALL`; reset; then `redis-cli ping` is `PONG`, `DBSIZE` equals `dbsize`, `FUNCTION
    LIST` is empty, `CONFIG GET maxmemory` gives `0`, `ACL USERS` is `default` only.
  - Review Focus 4: `rlab expose` on node 1; on node 2 `rlab server 6380 --replicaof node1 6379`
    reaches `master_link_status:up` within the wait. After the reset on node 1, `redis-cli -h
    node1 ping` from node 2 fails and `CONFIG GET bind` on node 1 is the default.
  - The reset run twice ends in the same state.
- [ ] **Step 5: Gate and commit** `redis: the redis add-on, the lab data and rlab`

### Task 3: The `redis-apps` add-on

**Files:**
- Create: `sandboxes/linux/addons/redis-apps/addon.yaml` and `files/`.

**Interfaces:**
- Consumes: the `typescript` add-on's Node and npm, which a module lists before `redis-apps`.
- Produces: node-redis (`redis` on npm, pinned to its current release) and `@redis/*` sub-packages
  installed under `/usr/local/lib/redis-apps/node_modules`; `~/app` skeleton created by the reset
  (a `package.json` of type module, a `tsconfig.json`, and `node_modules` linked to the shared
  one) so `node app.ts` imports `redis` with no install; the AI step from Task 1 Step 5 if (a)
  was chosen.
- [ ] **Step 1:** The install fails with a clear line if `node` is missing ("redis-apps needs the
  typescript add-on first"). Pin exact versions; record them in the description.
- [ ] **Step 2: Smoke test** (`capnode.sh 1 redis typescript redis-apps`): an `app.ts` that sets
  and gets a key prints the value; `client.ft.search` on a lab index returns results; a reset puts
  `~/app` back to the skeleton.
- [ ] **Step 3: Gate and commit** `redis: the redis-apps add-on, node-redis for the application lessons`

### Task 4: Coverage and lint tool

**Files:**
- Create: `courses/redis/tools/coverage.ts`, `courses/redis/package.json` (a `test` script),
  `courses/redis/tsconfig.json`
- Test: `courses/redis/tools/__tests__/coverage.test.ts`

**Interfaces:**
- Produces:
  - `bun tools/coverage.ts commands <command-docs.json>` rewrites the command table in
    `coverage.md` from `redis-cli --json COMMAND DOCS` (one row per command and subcommand, with its
    group and `since`), keeps existing owners, and exits 1 naming any row with no owner and no
    exclusion reason.
  - `bun tools/coverage.ts pages <pages.txt>` does the same for the docs pages table.
  - `bun tools/coverage.ts check <module>` lists every row owned by a lesson of `<module>` whose
    command or page topic does not appear in that lesson's Markdown, exit 1 if any.
  - `bun tools/coverage.ts lint <module>` exits 1 naming each task whose `solution` contains a
    non-returning command (the list in Global Constraints), `vim`, `less`, `man ` without `-P`, or
    `export`, and each check that contains `sleep` outside a polling loop.
- [ ] **Step 1: Failing tests** on fixtures in a temp dir:
  - `check` reports `HEXPIRE` when the owning lesson never mentions it, and nothing once it does.
  - `commands` exits 1 and names `NEWCMD` when the JSON has a command with no row.
  - `lint` flags `redis-cli SUBSCRIBE news` and `redis-cli --stat` in a solution, passes
    `timeout 2 redis-cli SUBSCRIBE news` and `redis-cli --stat -i 1 | head -3` (Review Focus 3).
  - `lint` flags `sleep 2` in a check and passes `i=0; while ...; do sleep 0.2; done` (Review
    Focus 5).
- [ ] **Step 2: Run, fail, implement, pass.** Run: `bun test courses/redis/tools/__tests__/coverage.test.ts`.
- [ ] **Step 3: Fill the tables.** Dump `COMMAND DOCS` from a `redis` capture node. List the docs
  pages under redis.io/docs/latest develop, operate/oss_and_stack and commands (fetched into the
  scratchpad). Give every row an owner lesson from this plan's module tasks, or an exclusion reason
  (paid product, deprecated alias taught with its replacement, internal/debug command taught in
  one place). Run `commands` and `pages` until both exit 0.
- [ ] **Step 4: Gate and commit** `redis: the coverage and lint tool, and every command mapped to a lesson`

### Task 5: The course skeleton and its icon

**Files:**
- Create: `courses/redis/course.yaml`
- Modify: the `CourseIcon` union and its users (`packages/kit/src/types.ts`, `course.ts` ICONS,
  `course.test.ts`, the web `course-icon.tsx` and its test) to add `"redis"`.
- [ ] **Step 1:** Failing test in `course.test.ts`: `icon: redis` compiles. Run, fail, add the
  icon, pass.
- [ ] **Step 2:** `course.yaml`: `id: redis`, `title: Redis`, `icon: redis`, `status: draft`, the
  next `order`, a tagline, `level: Intermediate to expert`, tags, a description in the house voice,
  resources (the Redis docs, the command reference, the RESP spec, the source on GitHub, the
  release notes), and `sandbox: { profile: linux, nodes: 1, shell: bash, addons: [redis] }` with
  a comment. Modules are added by their own tasks.
- [ ] **Step 3: Check, gate, commit** `redis: the course skeleton and its icon`

---

## The module procedure

Each module task runs these steps with its own inputs. No runner verify per module.

- **R1 Sources.** The module's `coverage.md` rows, the docs pages behind them, and each command's
  page under redis.io/commands, read at the pinned version. Fetched into the scratchpad.
- **R2 Outline.** Add the module to `course.yaml` with `part`, `title`, `outcome`, its lessons
  (`id`, `title`, `objective`) and its `sandbox:` line when it differs from the course's. The
  lessons named in the task are the floor; split further where a lesson would run past 60 minutes.
- **R3 Capture.** One script per lesson in the scratchpad, copied into a capture node with exactly
  the module's add-ons, run there, output kept. Fixtures go in the module's `shared/`.
- **R4 Lessons.** One Markdown file per lesson, frontmatter as the Linux course's (`id`, `title`,
  `summary`, `minutes`, `objectives`, `sources`, `resources`). Each lesson teaches every command
  and page `coverage.md` gives it with real output, explains every field, and ends with quizzes
  and tasks graded by checks that ask the server. Each module ends its last lesson on the
  encodings or internals behind it where the spec asks for that.
- **R5 Diagrams.** Components in `diagrams/`, registered in `names.json`, used with
  ```` ```diagram <name> ````, for every data structure, flow and topology the module builds.
- **R6 Exam.** Codex drafts `exam.yaml` from `exam-brief.md` (40 questions, 3 practical tasks),
  two or three modules ahead. `verify-exam.py <module> --node sy-linux-cap-1` runs both passes.
- **R7 Smoke-test the tasks.** For each task: setup twice changes nothing the second time; every
  check fails before the solution and passes after it; then the reset, and the next task's setup
  works.
- **R8 Coverage and lint.** `bun tools/coverage.ts check <module>` and `lint <module>` report
  nothing.
- **R9 Check, gate, commit.** The course's check, then the gate. Commit
  `redis: <Module title>, a new module: <what it teaches, its labs, the exam>`.

Module tasks name their lessons, add-ons beyond the course's, nodes, the System Design link and
the diagrams. Everything else is the procedure.

## Phase B: Getting started

### Task 6: `what-redis-is`
Lessons: what Redis is and where it fits; the data model (keys and typed values); Redis Open
Source 8 and what it folds in; the docs and how to read a command page (complexity, ACL
categories, `since`, return types per RESP version). Diagram: a client, the event loop, the
keyspace.

### Task 7: `installing-and-running`
Lessons: the packages and binaries; starting the server by hand and as the service; `redis.conf`
read top to bottom; `INFO server` and `CONFIG GET`; shutting down safely (`SHUTDOWN` options).
Uses `rlab server` for a second server with its own config.

### Task 8: `redis-cli`
Lessons: interactive and one-shot; output formats and `--json`, `-3` RESP3; `--scan`,
`--bigkeys`, `--memkeys`, `--hotkeys`, `--keystats`; `--latency`, `--latency-history`, `--stat`
(bounded); `--pipe` and mass insertion; `--eval`, `--rdb`, `--replica`, `-r`/`-i`.

### Task 9: `keys-and-the-keyspace`
Lessons: naming keys; `EXISTS`, `TYPE`, `DEL` and `UNLINK`, `RENAME`/`RENAMENX`, `COPY`, `TOUCH`,
`OBJECT`, `RANDOMKEY`; `SCAN` and its guarantees, `KEYS` and why not; `DUMP`/`RESTORE`, `MIGRATE`,
`MOVE`; databases, `SELECT`, `SWAPDB`, `FLUSHDB`/`FLUSHALL` (async), `SORT` and `SORT_RO`.

## Phase C: Core data types

### Task 10: `strings`
Strings, counters (`INCR` family, `INCRBYFLOAT`), `GETEX`, `GETDEL`, `SETRANGE`/`GETRANGE`,
`APPEND`, `MSET`/`MSETNX`, `SET` options (`NX`, `XX`, `GET`, `KEEPTTL`, `IFEQ` and the newer
compare-and-set forms, with their versions), `LCS`, `INCREX` (8.8), and the int, embstr and raw
encodings.

### Task 11: `expiry`
`EXPIRE` family and its `NX`/`XX`/`GT`/`LT` options, `EXPIRETIME`, `PERSIST`, `TTL` vs `PTTL`;
how expiry is enforced (lazy and active, the sampling cycle), expiry on replicas and in the AOF;
checks poll `EXISTS` (Review Focus 5).

### Task 12: `lists`
Push/pop, ranges, `LPOS`, `LINSERT`, `LSET`, `LTRIM`; `LMOVE`, `LMPOP`; blocking commands
(`BLPOP`, `BLMOVE`, `BLMPOP`) shown with timeouts; quicklist and listpack and the conversion
settings.

### Task 13: `hashes`
Field commands, `HSCAN`, `HRANDFIELD`, `HSTRLEN`; field expiry (`HEXPIRE` family, `HPERSIST`,
`HTTL`), `HGETEX`, `HSETEX`, `HGETDEL`; listpack vs hashtable.

### Task 14: `sets`
Membership and set algebra, `SINTERCARD`, `SMISMEMBER`, `SRANDMEMBER`/`SPOP`, `SSCAN`, the `STORE`
forms; intset, listpack, hashtable.

### Task 15: `sorted-sets`
`ZADD` options, ranges by rank, score and lex with `ZRANGE` and `ZRANGESTORE`, `ZRANK` with
score, `ZMPOP`/`BZMPOP`, unions, intersections and differences with weights and aggregators
(including the 8.8 `COUNT` aggregator), the deprecated range commands taught beside their
replacement; skiplist plus hashtable vs listpack.

### Task 16: `bitmaps-and-bitfields`
`SETBIT`, `GETBIT`, `BITCOUNT` with `BIT`/`BYTE`, `BITPOS`, `BITOP` (all operators, including the
newer ones with their version); `BITFIELD` and `BITFIELD_RO` with overflow modes.

### Task 17: `hyperloglog`
`PFADD`, `PFCOUNT`, `PFMERGE`; the error rate measured against an exact set from the lab data;
sparse and dense representations; `PFDEBUG`/`PFSELFTEST` named as internal.

### Task 18: `geospatial`
`GEOADD` options, `GEOPOS`, `GEODIST`, `GEOHASH`, `GEOSEARCH` and `GEOSEARCHSTORE` by radius and
box, the deprecated `GEORADIUS` family beside them; it is a sorted set underneath.

### Task 19: `arrays`
The Array type added in 8.8: every command in its group from `COMMAND DOCS`, its encoding, and
when to use it over a list or a hash. If Task 1 pinned a version where the type's commands differ
from the 8.8 notes, the module follows the server.

## Phase D: Streams

### Task 20: `streams`
`XADD` ID forms and options, `XLEN`, `XRANGE`/`XREVRANGE`, `XREAD` with `BLOCK` and `+`, the
radix tree and listpack nodes. Diagram: a stream's IDs.

### Task 21: `consumer-groups`
`XGROUP` subcommands, `XREADGROUP`, the PEL, `XACK`, `XNACK` (8.8), `XPENDING`, `XCLAIM`,
`XAUTOCLAIM`, `XINFO STREAM FULL`, `GROUPS`, `CONSUMERS`; lag and entries-read. Diagram: the PEL.

### Task 22: `stream-retention`
`MAXLEN` and `MINID`, exact vs `~`, `LIMIT`, `XTRIM`, `XDEL`, `XSETID`, and the newer deletion
policies (`KEEPREF`, `DELREF`, `ACKED`, `XDELEX`, `XACKDEL`, as `COMMAND DOCS` names them) with their version.

## Phase E: The features that used to be modules

### Task 23: `json`
`JSON.SET`/`GET` with paths (JSONPath and legacy), `NX`/`XX`, `JSON.MGET`, `MSET`, `MERGE`,
types, `DEL`/`FORGET`, `CLEAR`, `TOGGLE`, `DEBUG MEMORY`, `RESP`.

### Task 24: `json-in-depth`
Arrays (`ARRAPPEND`, `ARRINSERT`, `ARRINDEX`, `ARRPOP`, `ARRTRIM`), numbers and strings
(`NUMINCRBY`, `NUMMULTBY`, `STRAPPEND`, `STRLEN`), objects (`OBJKEYS`, `OBJLEN`), atomic updates,
memory and when to use hashes instead.

### Task 25: `search-indexes`
`FT.CREATE` on hashes and JSON, `PREFIX`, `FILTER`, every field type (TEXT, TAG, NUMERIC, GEO,
GEOSHAPE, VECTOR), `SORTABLE`, `NOINDEX`, `FT.ALTER`, `FT.INFO`, `FT._LIST`, `FT.DROPINDEX`,
aliases, indexing in the background.

### Task 26: `search-queries`
Query syntax (terms, phrases, prefixes, fuzzy, negation, unions, numeric and tag filters, geo),
the query dialects, `FT.SEARCH` options (`RETURN`, `SORTBY`, `LIMIT`, `HIGHLIGHT`, `SUMMARIZE`,
`PARAMS`), scoring functions, stemming and stop words, `FT.EXPLAIN`, `FT.PROFILE`.

### Task 27: `aggregations`
`FT.AGGREGATE` pipelines (`GROUPBY`, `REDUCE` functions, `APPLY`, `FILTER`, `SORTBY`, `LOAD`),
`WITHCURSOR` and `FT.CURSOR READ`/`DEL`.

### Task 28: `search-features`
Spelling (`FT.SPELLCHECK`, `FT.DICTADD`/`DEL`/`DUMP`), synonyms (`FT.SYNUPDATE`, `FT.SYNDUMP`),
autocomplete (`FT.SUGADD`, `SUGGET`, `SUGDEL`, `SUGLEN`), `FT.TAGVALS`, `FT.HYBRID` (8.4), and the
engine's config.

### Task 29: `vector-search`
VECTOR fields, FLAT vs HNSW and their parameters, distance metrics, KNN and range queries, hybrid
filters, the shipped embeddings from the `redis` add-on. Diagram: HNSW layers.

### Task 30: `vector-sets`
Every `V*` command (`VADD` with quantisation and `REDUCE`, `VSIM` with `FILTER`, `VREM`, `VCARD`,
`VDIM`, `VEMB`, `VINFO`, `VLINKS`, `VRANDMEMBER`, `VGETATTR`/`VSETATTR`), and when to pick vector
sets over the query engine.

### Task 31: `time-series`
`TS.CREATE` options (retention, duplicate policy, labels, encoding, chunk size), `TS.ADD`,
`TS.MADD`, `TS.INCRBY`/`DECRBY`, `TS.RANGE`/`REVRANGE` with aggregators and buckets, `TS.MRANGE`
and `TS.MGET` with label filters and `GROUPBY`, compaction rules, `TS.INFO`, `TS.QUERYINDEX`,
`TS.DEL`, `TS.ALTER`.

### Task 32: `probabilistic`
Bloom (`BF.*`), Cuckoo (`CF.*`), Count-Min Sketch (`CMS.*`), Top-K (`TOPK.*`), t-digest
(`TDIGEST.*`): each with its error rate or accuracy measured against an exact answer from the lab
data. Checks assert bounds, never exact estimates.

## Phase F: Programming Redis

### Task 33: `pipelining`
Round trips measured with `redis-benchmark -P` and `--pipe`; pipelining vs transactions vs
scripts. Diagram: round trips.

### Task 34: `transactions`
`MULTI`, `EXEC`, `DISCARD`, `WATCH`/`UNWATCH` and optimistic locking, queued-command errors vs
runtime errors, what is not rolled back.

### Task 35: `lua-scripting`
`EVAL`, `EVALSHA`, `EVAL_RO`, the script cache and `SCRIPT LOAD`/`EXISTS`/`FLUSH`, `KEYS` vs
`ARGV`, `redis.call` vs `pcall`, the redis Lua API (`redis.error_reply`, `setresp`, `log`,
`sha1hex`), script flags, effects replication, `SCRIPT KILL`, `busy-reply-threshold`, the Lua
debugger (`redis-cli --ldb`, typed solutions avoid it).

### Task 36: `functions`
`FUNCTION LOAD` and libraries, `FCALL`, `FCALL_RO`, `FUNCTION LIST`, `DUMP`/`RESTORE`, `DELETE`,
`FLUSH`, `KILL`, `STATS`, why functions replace scripts.

### Task 37: `pub-sub`
`PUBLISH`, `SUBSCRIBE`, `PSUBSCRIBE`, sharded `SPUBLISH`/`SSUBSCRIBE`, `PUBSUB` introspection,
at-most-once delivery shown by a disconnected subscriber. Subscribers run in the background with
`timeout` (lint).

### Task 38: `keyspace-notifications`
`notify-keyspace-events` flags, keyspace vs keyevent channels, expired and evicted events and
their timing, the 8.8 hash-field events.

## Phase G: Clients and the protocol

### Task 39: `resp-protocol`
RESP2 and RESP3 byte by byte with `nc` and `printf`, `HELLO`, every RESP3 type, inline commands,
`CLIENT` subcommands (`LIST`, `INFO`, `SETNAME`, `KILL`, `PAUSE`, `NO-EVICT`, `NO-TOUCH`,
`REPLY`), `RESET`, `QUIT`.

### Task 40: `node-redis`
Adds `typescript` and `redis-apps`. Connections, `RESP3`, commands and their TS types, pipelines
and `multi`, scripts and functions, the search, JSON and time-series APIs, errors, reconnects and
the `isolationPool`/client pool.

### Task 41: `client-side-caching`
`CLIENT TRACKING` default and broadcasting modes, `OPTIN`/`OPTOUT`, `BCAST` prefixes,
`CLIENT GETREDIR`, `CLIENT TRACKINGINFO`, invalidation over RESP3 and over the `__redis__`
channel, and node-redis's client-side cache.

### Task 42: `other-clients`
One lesson per family, reading not building: redis-py, Jedis and Lettuce, go-redis, NRedisStack,
and the RESP3 and cluster support each has. One task in redis-py if Python's client installs from
the add-on; otherwise quizzes only (Ruling to record).

## Phase H: Use cases built end to end

All modules add `typescript` and `redis-apps`. Each builds a TypeScript piece in `~/app`, with a
check that drives it, and links to the System Design module named.

### Task 43: `caching-and-sessions`
Cache-aside with TTLs and jitter, write-through, client-side caching, sessions in hashes with
field expiry. Links: System Design's cache-patterns and the-stampede-and-its-fixes.

### Task 44: `rate-limiters`
Fixed window with `INCREX`, sliding log and sliding counter on sorted sets, token bucket in a
function. Links: System Design's rate-limiting module.

### Task 45: `leaderboards`
Ranking, ties, paging, time-windowed boards with `ZUNIONSTORE`.

### Task 46: `queues-and-jobs`
A reliable list queue with `LMOVE`, then streams with consumer groups, retries, `XAUTOCLAIM`
visibility timeouts, dead letters. Links: System Design's queues module.

### Task 47: `locks-and-leases`
`SET NX PX`, the safe unlock and extend as functions, fencing tokens with `INCR`, and why Redlock
is out of scope here. Links: System Design's distributed-locks-done-wrong.

### Task 48: `realtime-analytics`
Counters, HyperLogLog uniques, Top-K, time series rollups, a dashboard query.

### Task 49: `search-applications`
A product catalog on JSON and the query engine, then a semantic cache and a RAG retrieval step on
the shipped vectors.

## Phase I: Inside the server

### Task 50: `event-loop-and-threads`
The event loop and command execution, `io-threads`, background threads (`bio`), `DEBUG SLEEP`
shown blocking a second client (bounded), `CLIENT PAUSE`.

### Task 51: `memory`
The allocator, `MEMORY USAGE`, `STATS`, `DOCTOR`, `MALLOC-STATS`, `PURGE`, fragmentation and
active defrag, encoding thresholds measured. Checks assert relations, never sizes.

### Task 52: `eviction`
`maxmemory`, every policy including the 8.6 additions, the sampling pool and `maxmemory-samples`,
LFU counters with `OBJECT FREQ`, `evicted_keys`.

### Task 53: `lazy-freeing-and-big-keys`
`UNLINK`, `FLUSHALL ASYNC`, the `lazyfree-*` settings, big keys found with `--bigkeys` and
`MEMORY USAGE`, and what deleting one costs.

## Phase J: Persistence

### Task 54: `rdb`
`SAVE`, `BGSAVE`, `save` points, `LASTSAVE`, fork and copy-on-write seen in `INFO persistence`,
the file read with `redis-check-rdb`, `DEBUG RELOAD` named.

### Task 55: `aof`
`appendfsync` policies, the multi-part AOF directory and manifest, `BGREWRITEAOF`, `aof-use-rdb-
preamble`, a truncated AOF repaired with `redis-check-aof --fix`, `WAITAOF`.

### Task 56: `persistence-strategy`
Choosing and combining, backups from a replica, restore drills, what each choice loses on a crash
(shown with a killed server).

## Phase K: Replication and high availability

### Task 57: `replication`
`REPLICAOF`, full and partial sync, the backlog, `PSYNC`, replication IDs, diskless sync,
read-only replicas, chains, `ROLE`, `INFO replication`, `WAIT`. Uses `rlab replicas`, and
`nodes: 2` with `rlab expose` for the lesson where the link drops (Review Focus 4).

### Task 58: `replication-guarantees`
What asynchronous replication loses, `min-replicas-to-write`, `WAIT` and `WAITAOF` semantics,
expiry and eviction on replicas.

### Task 59: `sentinel`
Setup, quorum, `SENTINEL` commands, config epochs, `sentinel.conf` rewrites, clients that ask
Sentinel (node-redis). Uses `rlab replicas` and `rlab sentinel 3`.

### Task 60: `sentinel-drills`
`nodes: 3`. Kill the primary, partition it, watch the epoch and `+switch-master`; checks poll the
master address (Review Focus 5).

### Task 61: `rolling-upgrades`
Upgrading a replicated set with no downtime, with Task 1 Step 4's older binary.

## Phase L: Cluster

### Task 62: `hash-slots`
`CLUSTER KEYSLOT`, hash tags, `COUNTKEYSINSLOT`, `GETKEYSINSLOT`, why multi-key commands need
one slot.

### Task 63: `creating-a-cluster`
`redis-cli --cluster create`, `check`, `info`, the `CLUSTER` subcommands (`NODES`, `SHARDS`,
`SLOTS`, `INFO`, `MYID`, `MEET`, `ADDSLOTS`, `FORGET`), the bus and `nodes.conf`. Uses `rlab cluster`.

### Task 64: `redirects-and-clients`
`MOVED`, `ASK`, `ASKING`, `READONLY`/`READWRITE`, `redis-cli -c`, node-redis's cluster client.

### Task 65: `resharding`
`--cluster reshard`, `rebalance`, `add-node`, `del-node`, `SETSLOT`, `MIGRATE`, and the 8.4
atomic slot migration commands.

### Task 66: `cluster-failures-and-limits`
`CLUSTER FAILOVER` options, replica migration, `cluster-require-full-coverage`, and the limits:
multi-key commands, pub/sub vs sharded pub/sub, the query engine in a cluster.

## Phase M: Operations and the capstone

### Task 67: `security-and-acls`
`requirepass`, `AUTH`, ACL users, rules, categories, key and channel patterns, selectors,
`ACL` subcommands (`LOG`, `DRYRUN`, `GETUSER`, `CAT`, `GENPASS`, `WHOAMI`, `SAVE`/`LOAD`), TLS
with a self-signed CA made in the lesson, protected mode, renamed commands.

### Task 68: `configuration`
`CONFIG GET`/`SET`/`REWRITE`/`RESETSTAT`, `include`, the settings that matter, `MODULE` and
`MODULE LOADEX` named for completeness.

### Task 69: `observability`
`INFO` section by section, `SLOWLOG`, `LATENCY DOCTOR`, `HISTOGRAM`, `LATENCY` monitor,
`MONITOR` (bounded) and its cost, `COMMANDSTATS`, `--hotkeys`, `COMMAND` introspection
(`COUNT`, `INFO`, `DOCS`, `GETKEYS`, `LIST`).

### Task 70: `performance`
`redis-benchmark` options, pipelining gains, the cost of each command family, `--latency-dist`
named, `DEBUG` commands that matter for tuning.

### Task 71: `debugging-and-incidents`
The common failures (OOM, fork failure, full disk on AOF, slow commands, replica loops, cluster
down), `redis-cli --rdb`, crash reports, `DEBUG` named.

### Task 72: `the-wider-redis`
Licences and the 2024 change, the Valkey fork and what differs, Redis Software and Cloud in one
lesson, Redis Insight. Quizzes only where the node cannot show it.

### Task 73: `capstone`
`nodes: 2`, `typescript`, `redis-apps`. An API with a cache, sessions, a rate limiter, a job
queue, search and a leaderboard, on a replicated, Sentinel-watched Redis with ACLs and AOF; a
failure drill that must lose no write acknowledged with `WAIT`.

## Verify and release

### Task 74: Verify and publish
- [ ] `bun tools/coverage.ts commands` and `pages` exit 0 on the pinned version's dump: every
  command and page has an owner whose lesson mentions it.
- [ ] Ask the user when the runner can be taken; it is shared with the System Design session. Then
  run `bun run verify redis`, then `--negative`, one at a time. Read only FAIL and WEAK lines. Fix
  each with one commit per module (`redis: <module>: ...`). A check that fails only after an earlier
  lesson points at the reset, and the fix goes in the add-on.
- [ ] `course.yaml`: `status: published`, with the comment the Linux course has. Gate, commit
  `redis: published`.
- [ ] Ask the user before the PR. Then pull `main`, open the PR in the house style, and leave the
  merge to the user.

### Task 75: Wrap up
- [ ] Update the roadmap memory.
- [ ] Remove the capture nodes, the scratch folders and the spike leftovers. Confirm with
  `docker ps -a`, `docker network ls` and `docker images` that none of this plan's remain.
