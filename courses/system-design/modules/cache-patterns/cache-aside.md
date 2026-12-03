---
id: cache-aside
title: "Cache-aside"
summary: "Cache-aside is the caching pattern you almost certainly already use: the application looks in the cache, and on a miss it reads the database, puts the value in the cache, and returns it. Writes go to the database and then delete the cached key. It is simple, it is lazy, and it leaves the cache and the database free to disagree. This lesson builds cache-aside against a real Redis and a file-backed database, then opens the two staleness windows it carries: the quiet one, where something changes the database behind the cache's back and reads stay stale until the TTL expires, and the sharp one, the concurrent stale-set race, where a slow reader writes a value it read before a writer's update landed, pinning stale data in the cache long after the database moved on. You pause a reader to make the race deterministic, capture what the cache and database each hold, and assert the invariant that the cache is serving a value the database no longer has."
minutes: 32
objectives:
  - "Implement cache-aside: read-through-the-app on a miss, write-to-database-then-invalidate on a write"
  - "Explain the quiet staleness window a TTL opens when the database changes behind the cache's back"
  - "Reproduce the concurrent stale-set race where a slow reader repopulates the cache with a value the writer already replaced"
  - "Say why deleting the key on write is safer than updating it, and why neither closes the race"
  - "Capture what the cache and database hold and assert the staleness invariant rather than racing the schedule"
sources:
  - title: "Cache-Aside pattern (Microsoft Azure Architecture Center)"
    url: https://learn.microsoft.com/en-us/azure/architecture/patterns/cache-aside
  - title: "Scaling Memcache at Facebook (Nishtala et al., NSDI 2013)"
    url: https://www.usenix.org/conference/nsdi13/technical-sessions/presentation/nishtala
resources:
  - title: "Redis documentation"
    url: https://redis.io/docs/latest/develop/
    kind: docs
    note: "The commands used here -- GET, SET with EX, DEL -- and the data types Redis offers a cache."
---

A cache is a bet that you will read the same thing again soon, and that reading it from memory beats
reading it from the place it really lives. **Cache-aside** -- also called lazy loading -- is the way
most applications place that bet, usually without anyone deciding to. The rule is short:

- To read: look in the cache. If the value is there, return it (a *hit*). If it is not (a *miss*),
  read the database, put the value in the cache, and return it.
- To write: write the database, then remove the key from the cache.

The cache sits *beside* the database -- hence the name -- and the application talks to both. The
cache knows nothing about the database; it is a dumb key-value box that holds whatever the
application last put in it, for as long as the TTL allows. All the intelligence -- when to load, what
to store, when to invalidate -- lives in the application code, repeated at every call site that
touches the data.

```mermaid
flowchart TB
  A[Application] -->|1. GET key| C[Cache]
  C -->|hit: value| A
  C -.->|miss| A
  A -->|2. read on miss| D[(Database)]
  D -->|value| A
  A -->|3. SET key value| C
  A -->|write: UPDATE| D
  A -->|then DEL key| C
```

The appeal is real. The cache is optional: if Redis is down, every read is a miss and the
application still works, just slower, because a miss falls through to the database. You cache only
what is actually read, so the cache fills with the working set and nothing else. And the pattern is
trivial to add to an existing system -- you wrap a read and a write and you are done. This is why it
is everywhere.

The cost is also real, and it is the subject of the rest of this lesson: **the cache and the
database are two separate stores with no transaction between them, so they can hold different
answers at the same time.** Cache-aside does not prevent that; it only decides how long it lasts and
how it heals. Every staleness bug you will ever debug in a cache-aside system is a specific instance
of that one sentence.

## Build the cache and the database

Start a Redis for the cache and two application containers -- a reader and a writer -- sharing a
volume that stands in for the database: one file per key, which is as much database as this lesson
needs. The application containers run `redis:7-alpine` so they carry `redis-cli`.

```console runnable
$ docker network create cachenet
7e81662559aa70b6dca278df7ba68c454d5b74cd29d4ed404dfcf69d7dbb4f15
$ docker run -d --name redis --network cachenet redis:7-alpine
becff4c31c67a3aef7f326916086bbffd51f7828f04eec76d1af8a27e5d55307
$ docker volume create dbvol
dbvol
$ docker run -d --name rc --network cachenet -v dbvol:/db redis:7-alpine tail -f /dev/null
4bac2ac58774d64c7223f74819844275163cbe0f1aa85040037c0645a2515323
$ docker run -d --name wr --network cachenet -v dbvol:/db redis:7-alpine tail -f /dev/null
85c91a719cecf57f58ad89f0b5a37d2fa3e53ab9975c522b9c78b2ac2ac85024
```

Do not sleep and hope Redis is listening; **wait for readiness** with a bounded poll that fails
loudly rather than hanging.

```console runnable
$ wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
```

The database holds one value: the price of a product, in a file `/db/price`, starting at 100. The
shared volume makes it visible to both the reader and the writer.

```console runnable
$ docker exec rc sh -c 'echo 100 > /db/price'
```

The read path is the whole of cache-aside in six lines. Check the cache; on a hit, say so and
return; on a miss, read the database, populate the cache with a one-minute TTL, and return.

```sh runnable
docker exec -i rc sh -c 'cat > /root/read.sh' <<'EOF'
key="$1"
v=$(redis-cli -h redis GET "$key")
if [ -n "$v" ]; then
  echo "hit $v"
else
  v=$(cat /db/$key)
  redis-cli -h redis SET "$key" "$v" EX 60 >/dev/null
  echo "miss $v"
fi
EOF
```

The first read is a miss: the cache is empty, so the application reads 100 from the database and
populates the key.

```console runnable
$ docker exec rc sh /root/read.sh price
miss 100
```

The second read is a hit, served entirely from Redis without touching the database file:

```console runnable
$ docker exec rc sh /root/read.sh price
hit 100
```

That is the win -- the second read never opened the database. Everything that follows is the price
of it.

## The quiet window: the TTL

The cache now holds 100 because that is what the database said when the miss happened. The cache has
no idea whether the database has changed since, and nothing tells it. Suppose something changes the
price in the database *without going through the application's write path* -- a batch job, an admin
running SQL by hand, a second service that shares the table, a replication apply. Change the file
directly, the way any of those would:

```console runnable
$ docker exec wr sh -c 'echo 120 > /db/price'
```

The database now says 120. Read through the cache and you still get 100:

```console runnable
$ docker exec rc sh /root/read.sh price
hit 100
```

A hit, and a wrong one. The cache is serving a value the database replaced, and it will keep doing
so until the TTL runs out and the next read misses and reloads. That interval -- between the moment
the database changed and the moment the cache entry expires -- is the **staleness window**, and for
a change the cache never heard about, the window is exactly the TTL. A 60-second TTL means up to 60
seconds of confidently serving the old price.

This is the trade the TTL exists to make. A long TTL means a high hit rate and a long staleness
window; a short TTL means fresher data and more misses hammering the database. There is no setting
that gives you both, and the eviction-policies module takes the hit-rate side of that trade apart.
For now the point is narrower: **a TTL is an upper bound on how wrong the cache is allowed to be, not
a promise that it is right.** Clear the key and the next read heals it:

```console runnable
$ docker exec rc redis-cli -h redis DEL price
1
$ docker exec rc sh /root/read.sh price
miss 120
```

## Writing through the application: delete, do not update

The out-of-band change above was stale because nothing invalidated the cache. The application's own
writes do better, because cache-aside's write rule is *write the database, then remove the key*. Here
is the write path:

```sh runnable
docker exec -i wr sh -c 'cat > /root/write.sh' <<'EOF'
key="$1"; val="$2"
echo "$val" > /db/$key
redis-cli -h redis DEL "$key" >/dev/null
echo "wrote $val"
EOF
```

The key question is why the write **deletes** the key instead of **setting** it to the new value.
Setting it looks more efficient -- you already know the new value, so why throw away a perfectly good
cache entry and force the next reader to miss? Two reasons. First, the value you would write to the
cache is not always the value you wrote to the database: triggers, computed columns, defaults and
concurrent writers mean the row that comes back can differ from the row you sent, and a delete lets
the next read fetch the truth instead of caching your guess. Second, and more important, deleting is
*safer under a race*. Two writers that both delete leave the key absent, and the next read reloads
once from whichever write won the database; two writers that both set can leave the key holding the
value of the write that lost at the database. A delete says "I do not know, go ask"; a set says "take
my word for it," and under concurrency your word is sometimes wrong.

It does not, however, close the window. It narrows it: the application's own writes invalidate
promptly, so the staleness from a normal write lasts only until the next read reloads. But there is a
second, sharper window that the delete-on-write rule cannot touch, and it is the one that produces
the bugs people actually chase.

## The sharp window: the concurrent stale-set race

Reading on a miss is not one step; it is two, with a gap between them. The reader reads the database,
and *then* writes what it read into the cache. If a writer changes the database and invalidates the
key inside that gap, the reader finishes by writing a value that is already out of date -- and
because it writes it *after* the writer's delete, the stale value sticks. This is the **stale-set
race**, and it is the single most cited hazard in cache-aside systems; it is the one the Facebook
memcache paper devotes a lease mechanism to defeating.

```mermaid
sequenceDiagram
  participant R as Reader
  participant C as Cache
  participant D as Database
  R->>C: GET price -> miss
  R->>D: read price -> 100
  Note over R: slow: GC pause, scheduling, a slow query
  D->>D: writer sets price = 120
  C->>C: writer DEL price (cache now empty)
  R->>C: SET price 100 (the value it read earlier)
  Note over C,D: cache = 100, database = 120, and it will stay that way until the TTL
```

Split the read into its two halves so a pause can fall between them, exactly the way a real read
pauses between fetching the row and populating the cache. `read_begin` reads the database and stashes
what it intends to cache; `read_commit` writes that stashed value into the cache:

```sh runnable
docker exec -i rc sh -c 'cat > /root/read_begin.sh' <<'EOF'
key="$1"
v=$(cat /db/$key)
echo "$v" > /root/intended
echo "read_begin got=$v"
EOF
docker exec -i rc sh -c 'cat > /root/read_commit.sh' <<'EOF'
key="$1"
v=$(cat /root/intended)
redis-cli -h redis SET "$key" "$v" EX 60 >/dev/null
echo "read_commit set=$v"
EOF
```

Set the stage: the database holds 100 and the cache is empty, so the reader is on a genuine miss.

```console runnable
$ docker exec wr sh -c 'echo 100 > /db/price'
$ docker exec rc redis-cli -h redis DEL price
1
```

The reader begins its miss: it reads 100 from the database and is about to cache it.

```console runnable
$ docker exec rc sh /root/read_begin.sh price
read_begin got=100
```

Now the reader stalls -- a long garbage-collection pause, a descheduled container, a slow network
hop to the database -- right in the gap. Freeze it:

```console runnable
$ docker pause rc
rc
```

While the reader is frozen, a writer updates the price to 120 and invalidates the cache, exactly as
the write rule says to. The cache is now correctly empty.

```console runnable
$ docker exec wr sh /root/write.sh price 120
wrote 120
```

Thaw the reader. It resumes precisely where it stopped -- holding the 100 it read before the write
existed -- and finishes its miss by writing that into the cache:

```console runnable
$ docker unpause rc
rc
$ docker exec rc sh /root/read_commit.sh price
read_commit set=100
```

Now read the two stores. The database holds 120; the cache holds 100:

```console runnable
$ docker exec wr cat /db/price
120
$ docker exec rc redis-cli -h redis GET price
100
```

The writer did everything right -- it wrote the database and deleted the key. The cache is stale
anyway, because the reader's populate landed *after* the delete, filling the key the writer had just
emptied with a value the writer had just replaced. And this is worse than the TTL window, because it
is self-inflicted and durable: the stale value will sit in the cache for the full TTL, long after the
database has settled, and every reader in that window gets 120's worth of wrong. No amount of
delete-on-write fixes it, because the problem is not that the write failed to invalidate -- it is
that the read re-validated stale data after the invalidation. The real fixes are structural: a short
TTL to bound the damage, versioned keys so a stale set cannot overwrite a newer one, or the lease
mechanism from the Facebook paper, where the cache hands a reader a token on a miss and refuses a set
whose token was invalidated by a write in the meantime.

## Assert on the capture, not on the race

Whether the reader's stale set lands before or after the writer's delete depends on the exact pause
timing, so you never grade the live race. You **capture** what each store holds after the episode --
one JSON line in `/tmp/evidence.jsonl` via `cap` -- and assert the **invariant** that defines the
bug: the cache is serving a value the database no longer has. The practice task reproduces the race
with a pause and asserts exactly that.

```task
id: ca-stale-set
title: "Pin a stale value in the cache"
goal: |
  The setup has built a Redis cache `redis`, a reader container `rc` and a writer container `wr` sharing
  a database volume at `/db`, with `/db/price` holding 100 and the cache empty. The reader carries
  `read_begin.sh` (reads the database, stashes the value) and `read_commit.sh` (writes the stashed
  value into the cache); the writer carries `write.sh` (writes the database, then `DEL`s the key).
  Reproduce the stale-set race and capture it.

  1. On `rc`, run `read_begin.sh price` so the reader reads 100 and is about to cache it.
  2. Freeze the reader with `docker pause rc`.
  3. On `wr`, run `write.sh price 120` so the database becomes 120 and the key is deleted.
  4. Thaw the reader with `docker unpause rc` and run `read_commit.sh price`, which writes its stale
     100 into the cache.
  5. Capture event `state` with `cache=<the value of GET price>` and `db=<the contents of /db/price>`.

  The outcome depends on the pause timing, so capture the final state with `cap` and let the checks
  assert the invariant rather than reading the live race.
hints:
  - "`docker exec rc sh /root/read_begin.sh price` reads the database into `/root/intended`; the pause falls after it and before `read_commit.sh`."
  - "`docker pause rc` freezes the reader mid-miss; `docker unpause rc` resumes it exactly where it stopped."
  - "Read both stores into the capture: `c=$(docker exec rc redis-cli -h redis GET price); d=$(docker exec wr cat /db/price); cap state cache=$c db=$d`."
  - "The bug is that `cache` and `db` disagree -- `assert-evidence state --where cache=100` and `--where db=120` both holding is the stale set."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis rc wr >/dev/null 2>&1 || true
  docker network rm cachenet >/dev/null 2>&1 || true
  docker volume rm dbvol >/dev/null 2>&1 || true
  docker network create cachenet >/dev/null
  docker run -d --name redis --network cachenet redis:7-alpine >/dev/null
  docker volume create dbvol >/dev/null
  docker run -d --name rc --network cachenet -v dbvol:/db redis:7-alpine tail -f /dev/null >/dev/null
  docker run -d --name wr --network cachenet -v dbvol:/db redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
  docker exec rc sh -c 'echo 100 > /db/price'
  docker exec rc redis-cli -h redis DEL price >/dev/null
  docker exec -i rc sh -c 'cat > /root/read_begin.sh' <<'EOF'
  key="$1"
  v=$(cat /db/$key)
  echo "$v" > /root/intended
  echo "read_begin got=$v"
  EOF
  docker exec -i rc sh -c 'cat > /root/read_commit.sh' <<'EOF'
  key="$1"
  v=$(cat /root/intended)
  redis-cli -h redis SET "$key" "$v" EX 60 >/dev/null
  echo "read_commit set=$v"
  EOF
  docker exec -i wr sh -c 'cat > /root/write.sh' <<'EOF'
  key="$1"; val="$2"
  echo "$val" > /db/$key
  redis-cli -h redis DEL "$key" >/dev/null
  echo "wrote $val"
  EOF
checks:
  - name: "the cache is serving the old value"
    run: assert-evidence state --where cache=100 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the database holds the new value"
    run: assert-evidence state --where db=120 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the cache really disagrees with the database right now"
    run: docker exec rc redis-cli -h redis GET price
    expect: "100"
    within: 15
solution: |
  docker exec rc sh /root/read_begin.sh price
  docker pause rc
  docker exec wr sh /root/write.sh price 120
  docker unpause rc
  docker exec rc sh /root/read_commit.sh price
  c=$(docker exec rc redis-cli -h redis GET price); d=$(docker exec wr cat /db/price); cap state cache=$c db=$d
```

Clean up:

```console runnable
$ docker rm -f redis rc wr
redis
rc
wr
$ docker network rm cachenet
cachenet
$ docker volume rm dbvol
dbvol
```

Cache-aside is the right default for most read-heavy systems, and nothing in this lesson is an
argument against it -- it is an argument against trusting it blindly. The cache and the database are
two stores with no transaction binding them, so they will disagree, and the only questions are for
how long and how badly. The TTL bounds the quiet disagreement; delete-on-write narrows the ordinary
one; neither closes the stale-set race, which needs a version, a lease, or a tight TTL to contain.
The next lesson moves the loading and the writing *into* the cache layer -- read-through and
write-through -- which changes who owns the orchestration and, with it, what consistency you can buy.

```quiz
id: ca-miss-path
question: "In cache-aside, what happens on a read miss?"
options:
  - text: "The application reads the value from the database, writes it into the cache (usually with a TTL), and returns it"
    correct: true
  - text: "The cache reads the value from the database itself, stores it, and returns it to the application"
    correct: false
  - text: "The application returns an error and retries until the cache is populated by a write"
    correct: false
  - text: "The database pushes the value into the cache automatically whenever the key is requested"
    correct: false
explain: "Cache-aside means the application sits beside both stores and owns the orchestration. On a miss it reads the database, populates the cache, and returns -- the cache itself has no connection to the database and no loader. That is exactly what distinguishes cache-aside from read-through, where the cache has a loader and fetches from the database on a miss on the application's behalf. Because the cache is only ever populated lazily by misses, it fills with the working set and the application keeps working, slower, even if the cache is down."
```

```quiz
id: ca-ttl-window
question: "A cache-aside entry has a 60-second TTL. A batch job updates the row in the database directly, without going through the application's write path. For how long can reads serve the old value?"
options:
  - text: "Up to the full TTL -- as much as 60 seconds -- because nothing invalidated the cache, so it serves the cached value until the entry expires and the next read reloads"
    correct: true
  - text: "Not at all -- the cache detects the database change and refreshes the entry immediately"
    correct: false
  - text: "Forever, because a TTL only applies to keys set by writes, not by reads"
    correct: false
  - text: "Exactly 60 seconds, never less, because the TTL resets on every read"
    correct: false
explain: "The cache has no idea the database changed -- the change bypassed the write path that would have deleted the key. So the cached value stands until its TTL runs out and the next read misses and reloads from the database. The staleness window for an unheard-of change is therefore bounded above by the TTL. A read hit does not extend the TTL in this setup (SET with EX sets a fixed expiry), so the window shrinks toward zero as the entry ages; the point is that the TTL is the worst case, and it is the price of the hit rate a longer TTL buys."
```

```quiz
id: ca-delete-vs-set
question: "Why does the cache-aside write path delete the key rather than set it to the new value?"
options:
  - text: "Deleting forces the next read to reload the authoritative value, and under concurrent writers two deletes leave the key absent while two sets can leave it holding the value of the write that lost at the database"
    correct: true
  - text: "Deleting is required because Redis cannot overwrite an existing key without removing it first"
    correct: false
  - text: "Setting the new value would reset the TTL, which is never allowed on a write"
    correct: false
  - text: "There is no difference; the two are interchangeable and the choice is purely stylistic"
    correct: false
explain: "A set writes your guess at the new value into the cache; a delete says 'I do not know, go ask the database.' The guess can be wrong -- triggers, computed columns and concurrent writers mean the stored row may not equal the row you sent -- and it is especially wrong under concurrency: two writers that both set can leave the cache holding the value of whichever write lost at the database, a durable inconsistency. Two writers that both delete just leave the key empty, and the next read reloads whatever actually won. Delete-on-write is the safer default, though it does not close the stale-set race."
```

```quiz
id: ca-stale-set-race
question: "A reader misses, reads the database (getting 100), and pauses. A writer then sets the database to 120 and deletes the cache key. The reader resumes and writes 100 into the cache. What is the result?"
options:
  - text: "The cache holds 100 while the database holds 120, and it stays that way until the TTL expires, because the reader's stale populate landed after the writer's delete"
    correct: true
  - text: "The cache holds 120, because the reader's set is ignored once the writer has deleted the key"
    correct: false
  - text: "The cache is empty, because the writer's delete happened last in real time"
    correct: false
  - text: "The database rolls back to 100 to match the cache, restoring consistency"
    correct: false
explain: "This is the stale-set race. The reader fetched 100 before the write existed, and it writes that into the cache after the writer's delete, so the delete is undone by a populate carrying a value that is already out of date. The cache now serves 100 while the database holds 120, for the full remaining TTL, and every reader in that window is wrong. Delete-on-write did not prevent it, because the hazard is not a missing invalidation -- it is a read re-validating stale data after the invalidation. Fixes are structural: a short TTL to bound it, versioned keys, or the lease mechanism from the Facebook memcache paper."
```

```quiz
id: ca-capture
question: "Why does the task capture the cache and database values with cap and assert with assert-evidence instead of checking the stores live during the race?"
options:
  - text: "Whether the stale set lands depends on the exact pause timing, so a live check would race the schedule; capturing the final state makes a stable record, and the invariant cache=100 while db=120 is the definition of the bug"
    correct: true
  - text: "assert-evidence is the only command allowed to read Redis in a check"
    correct: false
  - text: "cap resets the TTL so the stale value persists long enough for the check to see it"
    correct: false
  - text: "Capturing avoids the need to run docker, which checks are forbidden from doing"
    correct: false
explain: "The race's outcome is determined by when the pause falls relative to the writer, so observing the stores live would grade on timing luck. The evidence contract separates the concerns: reproduce the race deterministically with a pause, capture the resulting state as one JSON line while it is fixed, then assert a stable invariant over the record -- the cache serves a value the database no longer has. This is the same capture-then-assert pattern every chaos lab in the course uses, and it is why the practice reads reproducibly instead of flaking."
```

```mistakes
- mistake: "Assuming a cache-aside read always returns current data because writes invalidate the key"
  fix: "Writes invalidate only the changes that go through the application's write path. Anything that changes the database behind the cache's back -- a batch job, a second service, a manual SQL statement, a replication apply -- leaves the cached value standing until its TTL expires. The TTL is an upper bound on how wrong the cache may be, not a guarantee that it is right. If a data source has out-of-band writers, the TTL is your only defence and it must be chosen with that in mind."
- mistake: "Setting the key to the new value on write because you already know it, to save the next reader a miss"
  fix: "The value you wrote to the database is not always the value stored there afterwards -- triggers, defaults, computed columns and concurrent writers can change it -- and under concurrency two setting writers can leave the cache holding the value of the write that lost. Delete the key instead and let the next read reload the authoritative value. The extra miss is cheap; a durable wrong value in the cache is not."
- mistake: "Believing delete-on-write closes the staleness window"
  fix: "It closes the window for a write with no concurrent reader, but not the stale-set race: a reader that read the database before the write and populates the cache after the write's delete pins the old value for the full TTL. The invalidation was correct; the read re-validated stale data on top of it. Containing this needs a short TTL, a version stamped into the key, or a lease that lets the cache reject a populate whose read was invalidated by a later write."
- mistake: "Using a long TTL for a high hit rate without accounting for staleness"
  fix: "TTL trades hit rate against freshness, and the two move in opposite directions: a long TTL means more hits and a longer worst-case staleness window, a short TTL means fresher data and more misses load the database. There is no single value that maximizes both. Choose it from how stale the data is allowed to be, not only from the hit rate you want, and if different keys tolerate different staleness, give them different TTLs."
- mistake: "Caching negative results (a miss on a key that does not exist) the same way as hits, or not at all"
  fix: "If a key genuinely has no value and you do not cache that fact, every lookup for it is a miss that falls through to the database -- a cheap denial-of-service against your own backend. If you cache the absence with the same long TTL as real values, you serve 'not found' long after the key is created. Negative caching is a real decision with its own short TTL, not an afterthought; this lesson's read path returns a miss without caching absence, which is the conservative default."
```
