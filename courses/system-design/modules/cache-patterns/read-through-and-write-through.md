---
id: read-through-and-write-through
title: "Read-through and write-through"
summary: "Cache-aside leaves the application holding the cache logic -- load on a miss, invalidate on a write -- repeated at every call site and easy to get subtly wrong. Read-through and write-through move that logic into the cache layer itself: the application talks only to the cache, the cache loads from the database on a miss and writes through to the database on a write. This lesson builds an inline cache as a small wrapper over Redis and a file-backed database, shows read-through serving a miss without the application ever touching the database, and shows write-through updating the cache and the database in the same operation so a read right after a write is always a fresh hit. It then draws the honest line: write-through buys read-your-write consistency against the cache and pays for it in write latency and cache pollution, and it narrows but does not magically erase the concurrency hazards from the previous lesson."
minutes: 30
objectives:
  - "Define read-through: the application reads only the cache, which loads from the database on a miss"
  - "Define write-through: the application writes only the cache, which writes synchronously to the database before acknowledging"
  - "Build an inline cache wrapper and show a write-through write leaves the cache and database holding the same value"
  - "Say what consistency write-through buys -- a read after a write is a fresh hit -- and what it costs in latency and cache pollution"
  - "Capture the cache and database after a write-through write and assert they agree"
sources:
  - title: "Caching best practices (AWS)"
    url: https://aws.amazon.com/caching/best-practices/
  - title: "Write-through caching (Redis)"
    url: https://redis.io/learn/howtos/solutions/caching-architecture/write-through
resources:
  - title: "Cache-Aside pattern (Microsoft Azure Architecture Center)"
    url: https://learn.microsoft.com/en-us/azure/architecture/patterns/cache-aside
    kind: reference
    note: "The pattern this lesson contrasts against: the application, not the cache, owns the loading and invalidation."
---

In cache-aside the application is the orchestrator. Every place that reads the data knows how to
check the cache, miss, load from the database, and populate; every place that writes knows to write
the database and delete the key. That logic is correct in the lesson and wrong in the codebase,
because it is copied -- a little differently each time -- into dozens of call sites, and the one that
forgets to invalidate, or sets instead of deletes, or uses the wrong TTL, is the bug you find in
production six months later.

**Read-through** and **write-through** fix that by moving the logic out of the application and into
the cache layer. The application stops talking to the database at all; it talks only to the cache,
and the cache knows how to reach the database:

- **Read-through**: the application asks the cache for a key. On a hit the cache returns it. On a
  miss the cache *itself* loads the value from the database, stores it, and returns it. The
  application never sees the miss as its own problem.
- **Write-through**: the application writes a key to the cache. The cache writes the value to the
  database *synchronously*, and only once the database has accepted the write does the cache
  acknowledge. The cache and the database advance together, in one logical step.

```mermaid
flowchart TB
  subgraph app[Application]
    A[read / write]
  end
  subgraph cache[Cache layer -- owns the loader]
    C[Redis]
  end
  A -->|GET key| C
  C -->|miss: load| D[(Database)]
  D -->|value| C
  C -->|store + return| A
  A -->|SET key value| C
  C -->|write-through, synchronous| D
  D -->|ack| C
  C -->|ack| A
```

The shift is one of *ownership*, and it is worth being precise about what it does and does not
change. It does not make the cache smarter about staleness -- a read-through cache populated by a
miss carries exactly the same TTL and the same stale-set exposure as a cache-aside cache populated
by the application. What it changes is that there is now exactly one implementation of "how do I load
this" and one of "how do I persist this," living next to the data they manage, instead of N
copies scattered through the application. Correctness you only have to get right once is correctness
you are far more likely to have.

## Build the inline cache

A plain Redis has no loader -- it cannot reach into your database on a miss. Read-through and
write-through are therefore not a Redis feature you switch on; they are a thin layer you put in front
of Redis (a client library, a sidecar, or in a managed product, the cache service itself). Model
that layer as one script, `cache.sh`, with a `get` and a `set`. The application calls only this
script; the database access lives inside it.

Start a Redis and one application container sharing the database volume:

```console runnable
$ docker network create cachenet
5fc4de6ba3dfebd7c0208ba255d2e140d40ed46b55ed452672451b958b9f8d5b
$ docker run -d --name redis --network cachenet redis:7-alpine
9164b460fa108c71f65057664a009eec721fefcff454b59bd21f1880ac96b29b
$ docker volume create dbvol
dbvol
$ docker run -d --name app --network cachenet -v dbvol:/db redis:7-alpine tail -f /dev/null
6ddd67a299c7cc13355c70970e880783e22c8c69d282030980e6867c58ed3108
```

```console runnable
$ wait-for "docker exec app redis-cli -h redis PING" --timeout 30
```

Here is the inline cache. `get` is read-through: on a miss it loads from `/db`, stores, and returns.
`set` is write-through: it writes `/db` first, then the cache, and only then prints the value as its
acknowledgement.

```sh runnable
docker exec -i app sh -c 'cat > /root/cache.sh' <<'EOF'
op="$1"; key="$2"; val="$3"
case "$op" in
  get)
    v=$(redis-cli -h redis GET "$key")
    if [ -n "$v" ]; then
      echo "hit $v"
    else
      v=$(cat /db/$key 2>/dev/null)
      [ -n "$v" ] && redis-cli -h redis SET "$key" "$v" >/dev/null
      echo "miss $v"
    fi ;;
  set)
    echo "$val" > /db/$key
    redis-cli -h redis SET "$key" "$val" >/dev/null
    echo "ack $val" ;;
esac
EOF
```

## Read-through: the miss the application never sees

Seed the database directly, the way an import or another service would, and leave the cache empty:

```console runnable
$ docker exec app sh -c 'echo 100 > /db/price'
```

The application asks the cache. It misses, and the *cache* -- not the application -- loads 100 from
the database and populates the key:

```console runnable
$ docker exec app sh /root/cache.sh get price
miss 100
```

The second read is a hit, straight from Redis:

```console runnable
$ docker exec app sh /root/cache.sh get price
hit 100
```

From the application's side, both calls were identical: `cache.sh get price`. It never knew the
first one touched the database and the second did not. That is the whole point of read-through -- the
loading is the cache's job, so the application has no database code and no way to get the miss path
wrong, because it does not have a miss path.

## Write-through: the cache and the database move together

Now update the price *through the cache*. The write-through `set` writes the database first, then the
cache, and acknowledges only after both:

```console runnable
$ docker exec app sh /root/cache.sh set price 120
ack 120
```

Read it back. It is a hit -- the cache already holds the new value, because the write put it there --
and the value is the fresh 120:

```console runnable
$ docker exec app sh /root/cache.sh get price
hit 120
```

Check both stores directly. They agree:

```console runnable
$ docker exec app cat /db/price
120
$ docker exec app redis-cli -h redis GET price
120
```

This is the consistency write-through buys: **a read immediately after a write is a fresh hit, never
a miss and never stale.** Contrast it with cache-aside, where the write *deletes* the key, so the
next read is a miss that reloads -- correct, but slower, and exposed to the stale-set race in the
reload gap. Write-through populates the cache with the new value as part of the write, so the common
pattern of "write then read your own write" is served from cache with the value you just wrote. For a
read-your-writes workload -- a user who edits a field and immediately sees the page -- that is exactly
the consistency you want, and you get it without a database round trip on the read.

## What it costs

Write-through is not free, and the costs are the reason cache-aside is still the more common default.

**Every write pays the database's write latency, on the write path.** In cache-aside a write is one
database write plus a cheap cache delete; in write-through it is a database write plus a cache write,
synchronously, before the application can proceed. If writes are frequent or the database is slow,
that latency lands on every one of them. The next lesson, write-behind, is the attempt to escape
exactly this cost -- by acknowledging before the database write -- and the price it pays for the
escape is the subject of that lesson.

**Write-through pollutes the cache with data nobody reads.** Cache-aside caches only what is read;
write-through caches everything that is *written*, read or not. A workload that writes a huge number
of keys that are rarely read afterward -- an audit log, event records, a write-once table -- fills
the cache with cold entries that evict the warm ones you actually wanted. Write-through pays off when
writes are followed by reads; it actively hurts when they are not, and a common refinement is to make
`set` write the database but only update the cache *if the key is already cached*, so you refresh hot
entries and skip cold ones.

**And it narrows, but does not erase, the concurrency hazards.** Two write-through writers that both
`set price` can still interleave: one can write the database last while the other writes the cache
last, leaving the cache holding a value the database does not have -- the same hazard as cache-aside,
because the database write and the cache write are still two steps without a transaction between them.
Write-through removes the *read*-side stale-set race for the common case, because a write now carries
the fresh value into the cache instead of deleting it, but it does not make the pair of writes atomic.
Genuine atomicity needs the database and cache behind one transaction, or a single store that is both,
which is a different architecture.

## Assert on the capture

The property to pin down is write-through's consistency guarantee: after a write-through write, the
cache and the database hold the same value, and a read is a hit for it. Capture both stores after the
write and assert they agree.

```task
id: rt-write-through-coherent
title: "A write-through write leaves both stores agreeing"
goal: |
  The setup has built a Redis cache `redis` and an application container `app` with the inline cache
  at `/root/cache.sh` (read-through `get`, write-through `set`), a database volume at `/db`, and
  `/db/price` holding 100, cache empty. Prove write-through's coherence.

  1. Read `price` through the cache once with `cache.sh get price` so it is cached (a miss that loads
     100).
  2. Update it through the cache with `cache.sh set price 120`.
  3. Read it again with `cache.sh get price`; it must be a hit for 120.
  4. Capture event `coherent` with `cache=<the value of GET price>` and `db=<the contents of
     /db/price>`.

  Capture the final state with `cap` and let the checks assert the invariant that the two stores
  agree on the new value.
hints:
  - "`cache.sh set price 120` writes `/db/price` then the Redis key, so both hold 120 when it returns."
  - "Read both stores into the capture: `c=$(docker exec app redis-cli -h redis GET price); d=$(docker exec app cat /db/price); cap coherent cache=$c db=$d`."
  - "A hit from `cache.sh get price` prints `hit 120`; that the read is a hit, not a miss, is the read-your-write property."
  - "`assert-evidence coherent --where cache=120` and `--where db=120` both holding is write-through coherence."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis app >/dev/null 2>&1 || true
  docker network rm cachenet >/dev/null 2>&1 || true
  docker volume rm dbvol >/dev/null 2>&1 || true
  docker network create cachenet >/dev/null
  docker run -d --name redis --network cachenet redis:7-alpine >/dev/null
  docker volume create dbvol >/dev/null
  docker run -d --name app --network cachenet -v dbvol:/db redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec app redis-cli -h redis PING" --timeout 30
  docker exec app sh -c 'echo 100 > /db/price'
  docker exec app redis-cli -h redis DEL price >/dev/null
  docker exec -i app sh -c 'cat > /root/cache.sh' <<'EOF'
  op="$1"; key="$2"; val="$3"
  case "$op" in
    get)
      v=$(redis-cli -h redis GET "$key")
      if [ -n "$v" ]; then
        echo "hit $v"
      else
        v=$(cat /db/$key 2>/dev/null)
        [ -n "$v" ] && redis-cli -h redis SET "$key" "$v" >/dev/null
        echo "miss $v"
      fi ;;
    set)
      echo "$val" > /db/$key
      redis-cli -h redis SET "$key" "$val" >/dev/null
      echo "ack $val" ;;
  esac
  EOF
checks:
  - name: "the cache holds the new value"
    run: assert-evidence coherent --where cache=120 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the database holds the same new value"
    run: assert-evidence coherent --where db=120 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "a read after the write is a fresh hit"
    run: docker exec app sh /root/cache.sh get price
    expect: "hit 120"
    within: 15
solution: |
  docker exec app sh /root/cache.sh get price
  docker exec app sh /root/cache.sh set price 120
  docker exec app sh /root/cache.sh get price
  c=$(docker exec app redis-cli -h redis GET price); d=$(docker exec app cat /db/price); cap coherent cache=$c db=$d
```

Clean up:

```console runnable
$ docker rm -f redis app
redis
app
$ docker network rm cachenet
cachenet
$ docker volume rm dbvol
dbvol
```

Read-through and write-through are cache-aside with the orchestration moved into the cache layer.
You gain one place to get the loading and persisting right, and write-through adds a real consistency
property: a read after a write is a fresh hit, which is read-your-writes against the cache for free.
You pay for it in write latency on every write and in cache pollution when writes are not followed by
reads, and you do not get atomicity across the two stores. The next lesson takes the one cost
write-through cannot avoid -- synchronous database latency on every write -- and removes it by
acknowledging before the database write, which is fast, and then shows precisely what that speed
costs you when the cache dies with writes still in its hands.

```quiz
id: rt-who-loads
question: "In read-through caching, what happens on a miss, and who does the loading?"
options:
  - text: "The cache layer itself loads the value from the database, stores it, and returns it; the application only ever talks to the cache"
    correct: true
  - text: "The application catches the miss, reads the database, and populates the cache, exactly as in cache-aside"
    correct: false
  - text: "The read fails and the application must fall back to a direct database query"
    correct: false
  - text: "The database detects the miss and pushes the value into the cache"
    correct: false
explain: "Read-through moves the load logic into the cache layer. The application asks the cache and gets a value, hit or miss; on a miss the cache uses its loader to fetch from the database, store the result, and return it, so the application has no database code and no miss path of its own. That is the one structural difference from cache-aside, where the application owns the miss path. Read-through does not change the staleness properties -- the loaded entry carries the same TTL and the same stale-set exposure -- it changes who owns the one correct implementation of loading."
```

```quiz
id: rt-write-through-def
question: "What does write-through do when the application writes a key?"
options:
  - text: "It writes the value to the database synchronously and updates the cache, acknowledging only after the database has accepted the write"
    correct: true
  - text: "It updates the cache immediately and acknowledges, then writes the database later in the background"
    correct: false
  - text: "It deletes the key from the cache and writes only the database, like cache-aside"
    correct: false
  - text: "It writes only the cache and never touches the database, which a separate job reconciles"
    correct: false
explain: "Write-through advances the cache and the database together: the write goes to the database synchronously, and the application does not proceed until the database has accepted it, with the cache updated to the new value as part of the same operation. That is what gives write-through its consistency property -- a read right after the write is a fresh hit. The option that acknowledges before the database write is write-behind (write-back), the next lesson, which is faster precisely because it does not wait for the database and riskier for the same reason. Deleting the key and writing only the database is cache-aside."
```

```quiz
id: rt-consistency
question: "What consistency does write-through buy that cache-aside's delete-on-write does not?"
options:
  - text: "A read immediately after a write is a fresh hit for the written value, giving read-your-writes against the cache without a database round trip and without a reload gap"
    correct: true
  - text: "It makes the cache and database update atomically, so no interleaving of concurrent writers is possible"
    correct: false
  - text: "It guarantees every replica of the cache sees the write at the same instant"
    correct: false
  - text: "It removes the TTL, so cached values never expire or go stale"
    correct: false
explain: "Write-through populates the cache with the new value as part of the write, so 'write then read your own write' is served from cache with the value just written -- a fresh hit, not a miss-and-reload as in cache-aside, and not exposed to the stale-set race in a reload gap. That is read-your-writes against the cache. It does not make the database write and cache write atomic: two concurrent write-through writers are still two non-transactional steps and can interleave so the cache holds what the database does not. Atomicity across the two stores needs one transaction or one store, not write-through."
```

```quiz
id: rt-pollution
question: "Why can write-through hurt a workload that writes many keys that are rarely read afterward?"
options:
  - text: "Write-through caches everything written, read or not, so cold write-once entries fill the cache and evict the warm entries that are actually read"
    correct: true
  - text: "Write-through cannot cache keys that are not read, so those writes fail"
    correct: false
  - text: "Writing to the cache corrupts keys that have not been read yet"
    correct: false
  - text: "The database refuses writes for keys absent from the cache"
    correct: false
explain: "Cache-aside caches only what is read, so its cache naturally holds the read working set. Write-through caches on the write path, so a write-heavy, read-light workload -- an audit log, event records, a write-once table -- pumps cold entries into the cache that nobody will read, and under a fixed cache size those evict the warm entries you wanted. Write-through pays off when writes are followed by reads of the same keys; when they are not, it is cache pollution. A common fix is to update the cache on write only if the key is already present, refreshing hot entries and skipping cold ones."
```

```mistakes
- mistake: "Expecting to turn on read-through or write-through in Redis with a config flag"
  fix: "Plain Redis has no loader and cannot reach your database on a miss, so read-through and write-through are not a Redis feature -- they are a layer you build in front of it: a client library, a sidecar, or a managed cache product that integrates with your store. The application calls that layer, and the database access lives inside it. If you are calling Redis directly from application code and loading the database yourself on a miss, you are doing cache-aside, whatever you call it."
- mistake: "Believing write-through makes the cache and database update atomically"
  fix: "Write-through does them in order -- database then cache -- but they are still two steps with no transaction binding them, so two concurrent writers can interleave and leave the cache holding a value the database does not. Write-through removes the read-side stale-set race for the common case, because a write carries the fresh value into the cache rather than deleting it, but it does not give you atomicity across the two stores. For that you need both behind one transaction, or a single store that is cache and database at once."
- mistake: "Choosing write-through for a write-heavy, read-light workload to keep the cache warm"
  fix: "Write-through caches every write whether or not it will be read, so a write-heavy, read-light workload fills the cache with cold entries and evicts the warm ones, lowering the hit rate it was supposed to raise. Write-through fits write-then-read patterns -- a user edits and immediately views. For write-once or rarely-read data, cache-aside caches only what is read, or refine write-through to update the cache only for keys already present."
- mistake: "Assuming write-through's synchronous database write is free because the cache is fast"
  fix: "Write-through acknowledges only after the database has accepted the write, so every write pays the database's write latency on the write path -- the cache's speed does not help the write, only later reads. If writes are frequent or the database is slow, that latency is on every write and may dominate. Write-behind exists to remove exactly this cost by acknowledging early; the next lesson shows what that early acknowledgement risks."
```
