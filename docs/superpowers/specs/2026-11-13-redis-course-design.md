# Redis course: design

**Status:** draft for review
**Date:** 2026-11-13
**Kind:** a new Switchyard course, `courses/redis`

## Intent and why

The user asked for a Redis course that covers all of Redis: every data type, every documented
feature and every common use case, taught as a master class. Someone who finishes it should be able
to build with Redis, run it in production, and explain how it works inside.

Switchyard teaches by doing on a real machine, and Redis suits that well. Every command answers at
once, every behaviour can be shown, and every feature can be graded by a check that asks the server.

## The split with System Design

The System Design course (`feat/system-design-course`, in progress in another session) already uses
Redis 7 in containers for cache patterns, eviction, the stampede, distributed locks and Redlock,
hashing, rate limiting and streams as queues. The user agreed to this split:

- **System Design owns the ideas:** why cache-aside, why a stampede happens, why Redlock is unsafe,
  what consistent hashing buys. It keeps its own Redis 7 containers.
- **The Redis course owns Redis itself:** every command and data type, the features that used to
  be modules, scripting, the protocol, the internals, persistence, replication, Sentinel, Cluster,
  security, tuning and operations. Its use-case lessons build each pattern with Redis's exact tools
  (for a lock: `SET NX PX`, the safe unlock script, where the fencing token goes) and link to the
  System Design module for the theory instead of teaching it twice.

Where both cover a topic, the Redis lesson is about the commands, their edge cases and their cost.
A lesson that would only restate System Design's argument is cut.

## Goals

- Cover 100% of the Redis Open Source documentation at redis.io/docs/latest: the develop, operate
  and reference sections (commands, configuration, the protocol, the keyspace, persistence,
  replication, Sentinel, Cluster, security, memory, latency, debugging, client-side caching, pub/sub,
  transactions, programmability, the query engine, JSON, time series, probabilistic types and
  vector sets).
- Cover every command group in the command reference. A coverage file maps each command to the
  lesson that teaches it, and the plan is not done while one is unmapped.
- Teach the internals a senior user needs: encodings (listpack, intset, quicklist, skiplist,
  hashtable), the event loop and I/O threads, lazy freeing, expiry sampling, the eviction pool,
  fork and copy-on-write, the RDB and AOF formats, and the replication backlog and PSYNC.
- Build the real use cases end to end and grade them in the sandbox: caching, sessions, rate
  limiters, leaderboards, queues and job systems, locks, counters and analytics, feature flags,
  geo search, full-text search, a document store on JSON, time series dashboards, deduplication
  with Bloom filters, semantic search and a semantic cache.
- The house standard for every lesson: every command, field and output explained with real
  captured output; every task verified in a node; every module an exam; checks that assert
  invariants and wait for readiness.

## Non-goals

- Not Redis Software, Redis Cloud, Active-Active (CRDB) or Redis Data Integration. Those are paid
  products. One lesson in the operations part says what they add and where the open source server
  stops.
- Not Valkey, KeyDB or Dragonfly as courses of their own. One lesson covers the 2024 licence change,
  the fork, and what differs today, so a learner can read either project's docs.
- Not a TypeScript course. The application lessons assume the TypeScript course's level and teach
  only the client.
- Not System Design's theory (see the split).

## Anti-goals

- A command list read aloud. Every lesson shows the command doing something, with real output, and
  a task the learner does.
- Flaky grading. Expiry, eviction, replication lag and failover are timing-sensitive. Checks wait
  for the state they assert and never sleep a fixed time.
- Stale facts. Every output is captured on the pinned version. A version-specific behaviour says
  which version it is.

## Decisions

- **Version (my call): Redis Open Source 8.x, pinned.** That's the newest stable release when the
  plan starts. 8.8 (May 2026) is the newest confirmed; an 8.10 is reported and gets checked first.
  Redis 8 folds the query engine, JSON, time series and the probabilistic types into the server, so
  the course needs no modules installed by hand. A lesson that shows a feature newer than 8.0 names
  the version that added it.
- **Sandbox (my call): a `redis` add-on on the Linux profile, running on the node itself.** No
  Docker. It carries the pinned server with its built-in modules, `redis-cli`, `redis-benchmark`,
  `redis-check-rdb` and `redis-check-aof`, Node with the official `redis` client (node-redis), and
  the lab data sets. The first plan task is a spike that decides whether the install comes from
  Redis's apt repository or a source build, and proves the modules load.
- **Topologies (my call).** Replication, Sentinel and Cluster run as several `redis-server`
  processes on one node, on different ports, as the docs' own Cluster tutorial does. The lessons
  where a separate machine teaches more (a replica losing its link, a partitioned primary) use the
  sandbox's real extra nodes with `nodes: 2` or `3`.
- **Application language (my call): TypeScript with node-redis.** It builds on the TypeScript
  course, and the `typescript` add-on already carries Node. One lesson tours the other official
  clients (redis-py, Jedis and Lettuce, go-redis, NRedisStack) so a learner can read their docs.
- **AI lessons without the internet.** Checks need no network, so the vector and semantic-cache
  lessons use embeddings computed ahead of time and shipped with the lab data, plus a tiny local
  embedding step where the lesson needs a fresh vector.
- **Where the course stands:** a draft until the whole-course verify is green, then published once,
  like the other courses.

## The module map

Counts are estimates; the plan fixes them. Around 50 modules in 12 parts.

**Part 1: Getting started (4).** What Redis is and where it fits; installing and starting the server
and the config file; `redis-cli` in depth (modes, `--scan`, `--bigkeys`, `--memkeys`, `--latency`,
`--stat`, `--pipe`, RESP3); keys and the keyspace (naming, `SCAN` and its guarantees, `TYPE`,
`OBJECT`, `RENAME`, `COPY`, `DUMP` and `RESTORE`, databases and `SELECT`, `SWAPDB`).

**Part 2: Core data types (10).** Strings (and counters, bit operations, `GETEX`, `SETRANGE`, `LCS`);
expiry in depth (`EXPIRE` options, `PERSIST`, how expiry is enforced, `TTL` versus `PTTL`); lists
(and blocking commands, `LMOVE`, `LMPOP`); hashes (and field expiry `HEXPIRE`, `HGETEX`, `HSETEX`);
sets; sorted sets (ranges by score, rank and lex, `ZRANGESTORE`, unions and intersections with
their aggregators); bitmaps and bitfields; HyperLogLog; geospatial (`GEOSEARCH`, radius and box);
the Array type (8.8). Each module ends with the encodings behind the type and when Redis converts
between them.

**Part 3: Streams (3).** Producing and reading (`XADD` ID forms, `XRANGE`, `XREAD`); consumer groups
(`XREADGROUP`, the pending entries list, `XACK`, `XNACK`, `XCLAIM`, `XAUTOCLAIM`, `XINFO`); trimming
and retention (`MAXLEN`, `MINID`, `XDEL`, `XTRIM`, the newer deletion policies).

**Part 4: The features that used to be modules (9).** JSON (paths, arrays, atomic updates, memory);
the query engine (`FT.CREATE` on hashes and JSON, field types, tags, numeric and geo fields, full
text with stemming and scoring, query syntax, `FT.AGGREGATE`, `FT.CURSOR`, spelling, synonyms,
autocomplete, `FT.HYBRID`); vector search (FLAT and HNSW, distance metrics, KNN and range queries,
filters); vector sets (`VADD`, `VSIM`, quantisation, attributes); time series (`TS.ADD`, retention,
labels, compaction rules, `TS.MRANGE` and its aggregators); the probabilistic types (Bloom, Cuckoo,
Count-Min Sketch, Top-K, t-digest), with their error rates measured.

**Part 5: Programming Redis (6).** Pipelining and round trips; transactions (`MULTI`, `EXEC`,
`WATCH` and optimistic locking, what happens on an error); Lua scripts (`EVAL`, `EVALSHA`, the
script cache, `redis.call` versus `pcall`, determinism, script flags, `SCRIPT KILL`); functions
(`FUNCTION LOAD`, libraries, `FCALL`, read-only functions); pub/sub (channels, patterns, sharded
pub/sub, the delivery guarantee it does not give); keyspace notifications (including the 8.8 hash
field events).

**Part 6: Clients and the protocol (4).** RESP2 and RESP3 byte by byte (talk to Redis with `nc`);
node-redis in depth (connections, pools, pipelines, transactions, scripts, the query engine API,
errors and reconnects); client-side caching (tracking, broadcasting mode, `CLIENT TRACKING`,
invalidation messages); the tour of the other official clients.

**Part 7: Use cases built end to end (7).** Each builds a working piece in TypeScript against the
sandbox's Redis, with a check that drives it. Caching and sessions; rate limiters (fixed window
with `INCREX`, sliding window with sorted sets, token bucket in Lua); leaderboards and ranking;
queues and job systems on lists and streams (retries, dead letters, visibility timeouts); locks and
leases (with the link to System Design for Redlock); real-time analytics (counters, HyperLogLog,
Top-K, time series); search-backed applications (a product catalog on JSON and the query engine,
then a semantic cache and a RAG retrieval step on vectors). Each use-case module links to the
matching System Design module.

**Part 8: Inside the server (4).** The event loop, single-threaded commands and the I/O threads;
memory (allocator, `MEMORY USAGE`, `MEMORY STATS`, `MEMORY DOCTOR`, fragmentation and active
defrag); eviction (every policy, including the 8.6 additions, the sampling pool, `maxmemory`);
lazy freeing and `UNLINK`, big keys and their cost.

**Part 9: Persistence (3).** RDB (`SAVE`, `BGSAVE`, fork and copy-on-write, the file read with
`redis-check-rdb`); AOF (fsync policies, the multi-part AOF, rewrite, `redis-check-aof` and
repair); choosing and combining them, backups and restores.

**Part 10: Replication and high availability (5).** Replication (`REPLICAOF`, full and partial sync,
the backlog, `WAIT` and `WAITAOF`, diskless sync, read-only replicas, replica chains); what
replication loses and when; Sentinel (setup, quorum, failover, config epochs, clients that ask
Sentinel); Sentinel failure drills (kill the primary, partition it, watch the epoch); upgrading
a replicated set without downtime.

**Part 11: Cluster (5).** Hash slots and hash tags; creating a cluster (`--cluster create`,
`CLUSTER` commands, the bus); redirects (`MOVED`, `ASK`) and cluster-aware clients; resharding,
including the 8.4 atomic slot migration; failures, replica migration and the limits (multi-key
commands, pub/sub, the query engine in a cluster).

**Part 12: Operations (6).** Security (`requirepass`, ACL users, categories, key and channel
patterns, `ACL LOG`, TLS, protected mode, renamed and disabled commands); configuration (`CONFIG`,
`CONFIG REWRITE`, the settings that matter); observability (`INFO` section by section, `SLOWLOG`,
`LATENCY DOCTOR` and the latency monitor, `MONITOR` and its cost, `COMMANDSTATS`, hot keys);
performance and benchmarking (`redis-benchmark`, pipelining gains, the cost of each command
family); debugging and incidents (the common failures and how to read them); the wider picture
(licences and the Valkey fork, Redis Software and Cloud in one lesson, Redis Insight).

**Capstone (1 to 2).** A small production system built and graded end to end: an API with a cache,
sessions, a rate limiter, a job queue, search and a leaderboard on a replicated, Sentinel-watched
Redis with ACLs and persistence, then a failure drill the learner has to survive without losing
acknowledged writes.

## Coverage

- `courses/redis/coverage.md` maps every command in the pinned version's `COMMAND DOCS` output and
  every docs page under develop, operate and reference to its lesson. Pages for Redis Software,
  Redis Cloud and other paid products are listed as out of scope.
- The probabilistic and query-engine command families are checked against the same output, so
  nothing the server ships is missed.

## Constraints from the house rules

- One sandbox VM is shared with other sessions, including System Design. Long verify runs are
  coordinated so two never run at once, and a runner start is asked about first.
- Checks need no internet, assert invariants, wait for readiness, and never grep a value that varies
  with sandbox state (memory sizes, timings, run IDs).
- Typed solutions never open an editor or pager, never `export`, never wait at a prompt.
- Lessons show no real usernames, author paths or tokens, and no Docker 172.x addresses.

## Left to the builder

- The exact module and lesson split inside each part, and lesson names.
- How the add-on starts the topologies (systemd units versus a lab helper), as long as a reset puts
  every lesson back to one plain server.
- The lab data sets, as long as they are small, fixed and shipped in the add-on.

## Calls I made (for review)

1. Redis 8.x pinned, not Valkey.
2. Running on the node, not in Docker; topologies as processes on several ports, with real extra
   nodes where a second machine teaches more.
3. TypeScript with node-redis for the application lessons.
4. Embeddings shipped with the lab data so the AI lessons need no network.
5. Paid Redis products, and Valkey as a course, are out of scope beyond one lesson each.
6. Around 50 modules in 12 parts, plus a capstone.

## Findings (install spike, 2026-11-13)

- **Version: Redis Open Source 8.10.3**, released 2026-10-26, the newest stable on the
  `redis/redis` GitHub releases (https://github.com/redis/redis/releases/tag/8.10.3). The course
  pins `6:8.10.3-1rl1~resolute1`.
- **Install: Redis's apt repository**, `https://packages.redis.io/deb resolute main`, signed with
  `https://packages.redis.io/gpg` (an ASCII-armoured key, used as `signed-by` directly; the node has
  no gpg). `apt -s` shows only `redis`, `redis-server`, `redis-tools` and `adduser`: no `Remv` line.
  `redis-sentinel` comes from the same repo. A source build was not needed.
- **Modules load**: `MODULE LIST` names bf, ReJSON, search, timeseries and vectorset. The packaged
  `/etc/redis/redis.conf` loads the four `.so` files from `/usr/lib/redis/modules`; vectorset is
  built in. `COMMAND COUNT` is 447 and `COMMAND LIST` gives 669 names with subcommands.
- **8.10 has what the spec named for 8.8 and more**: the Array type (`ARSET`, `ARGET`, `ARRING`,
  `ARSCAN` and 17 more), `INCREX`, `XNACK`, `XDELEX`, `XACKDEL`, `HGETEX`, `MSETEX`, `DELEX`,
  `DIGEST`, `FT.HYBRID`, `VADD`. Lessons name the version that added each one.
- **The older version for the rolling upgrade: 8.8.4**, from the same repo with `apt-get download`
  and `dpkg-deb -x` into `/opt/redis-8.8` (28 MB, its own modules beside it).
- **The AI step works offline**: Node 24 with `@huggingface/transformers` and the q8
  `Xenova/all-MiniLM-L6-v2` model (23 MB) embeds a sentence in 8 ms, 0.6 s with start-up, with the
  network down. With onnxruntime-web and the other platforms' binaries removed, node_modules is
  about 65 MB for one architecture. It goes in `redis-apps` as an `embed` command. The corpus
  vectors are built once in a capture node with the same model and shipped in the `redis` add-on,
  so the vector lessons need no Node.
- **Memory**: one server with every module idles at about 21 MB RSS; a six-node cluster beside
  it took 144 MB in all. The profile's default memory is enough. The `redis` add-on is about
  90 MB on disk with the old version and the lab data.
