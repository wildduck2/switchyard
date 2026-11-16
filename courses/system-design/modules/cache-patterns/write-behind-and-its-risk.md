---
id: write-behind-and-its-risk
title: "Write-behind and its risk"
summary: "Write-through pays the database's write latency on every write. Write-behind -- also called write-back -- escapes that cost by acknowledging the moment the value is in the cache and flushing to the database later, asynchronously and in batches. The write path becomes an in-memory operation, and throughput climbs because many writes can be coalesced into one database round trip. The catch is the acknowledgement: it is a promise the cache has not yet kept. Between the ack and the flush, the only copy of the write lives in the cache's memory, and if the cache crashes in that window, the write is gone -- acknowledged to the client, never written to the database, lost. This lesson builds a write-behind cache with a Redis-backed queue, shows the fast acknowledged write path, then crashes the cache with un-flushed writes still buffered and captures the orders that were acked but never persisted. You assert the invariant that the database is missing data the client was told was saved."
minutes: 30
objectives:
  - "Define write-behind: acknowledge on the cache write, flush to the database asynchronously, usually in batches"
  - "Explain why write-behind raises write throughput -- the write path is in-memory and writes coalesce"
  - "Reproduce acknowledged writes lost when the cache crashes before the buffered writes are flushed"
  - "Say what durability write-behind trades away and how batching, persistence and replication bound the loss"
  - "Capture the acked and persisted counts and assert the invariant that acknowledged data never reached the database"
sources:
  - title: "Write-behind caching (Redis)"
    url: https://redis.io/learn/howtos/solutions/caching-architecture/write-behind
  - title: "Scaling Memcache at Facebook (Nishtala et al., NSDI 2013)"
    url: https://www.usenix.org/conference/nsdi13/technical-sessions/presentation/nishtala
resources:
  - title: "Site Reliability Engineering (Google)"
    url: https://sre.google/sre-book/
    kind: book
    note: "On durability, data integrity, and why an acknowledgement the system cannot keep is a liability."
---

Write-through's one unavoidable cost is latency: it acknowledges only after the database has accepted
the write, so every write waits for the database. For a system that writes a lot -- a counter, a
metrics pipeline, a shopping cart updated on every click -- that wait is on the critical path of
every single write, and it caps your throughput at whatever the database can commit per second.

**Write-behind** (the same thing is called **write-back** in CPU caches, which is where the idea
comes from) breaks that cap by lying a little, usefully. The application writes to the cache; the
cache records the value and *immediately* acknowledges, before the database knows anything about it.
The real write to the database happens later -- a background flusher drains the buffered writes,
often batching many of them into one database round trip, often coalescing repeated writes to the
same key into a single final write. The write path the application sees is pure in-memory speed, and
throughput climbs for two reasons: no write waits for the database, and the database does far less
work because a hundred rapid writes to one key become one write of the final value.

```mermaid
flowchart TB
  A[Application] -->|1. SET key value| C[Cache]
  C -->|2. enqueue key=value| Q[Pending-write buffer]
  C -->|3. ack immediately| A
  Q -.->|later, batched| F[Flusher]
  F -->|4. write| D[(Database)]
  D -.->|lives only in cache memory until step 4| Q
```

Look hard at step 3. The acknowledgement goes back to the application *before* the value is in the
database. From the application's point of view the write is done -- it got an ack, it moves on, it
tells the user the cart is saved. But the write is not durable yet. It lives in exactly one place:
the cache's memory, in the pending-write buffer, waiting for the flusher. **The acknowledgement is a
promise the cache has not yet kept**, and the window between the ack and the flush is a window where
the only copy of acknowledged data is volatile. Everything good about write-behind and everything
dangerous about it are the same fact seen from two sides.

## Build a write-behind cache

Model the pending-write buffer as a Redis list, `wb:queue`, and keep the database on a separate
container with its own volume so that crashing the cache does not take the database with it -- which
is the whole point of the experiment. Start a Redis for the cache-and-buffer, a `db` container
holding the database files, and an `app` container that shares the database volume so we can read the
persisted state after the cache dies.

```console runnable
$ docker network create wbnet
42083ace6a08f3a934b4e13a9b3fbb43299f5ab67f729a48ac083144f4feb742
$ docker run -d --name redis --network wbnet redis:7-alpine
4f000d7024186b5d084b19e06a2e7ccd9347f93acbd69ec132e727a83c65a119
$ docker volume create dbvol
dbvol
$ docker run -d --name db  --network wbnet -v dbvol:/db redis:7-alpine tail -f /dev/null
6149def0b511da9c0d36229dc1b57329dfe94ee8483dcc62f9556782dba672c5
$ docker run -d --name app --network wbnet -v dbvol:/db redis:7-alpine tail -f /dev/null
0c9af2476bd2e5550b0764f63e9771c118903856b62ddf28151c36ec86186bb4
```

```console runnable
$ wait-for "docker exec app redis-cli -h redis PING" --timeout 30
```

The write-behind write sets the value in the cache, appends the pending write to the queue, and
acknowledges -- all in memory, no database:

```sh runnable
docker exec -i app sh -c 'cat > /root/wb_write.sh' <<'EOF'
key="$1"; val="$2"
redis-cli -h redis SET "$key" "$val" >/dev/null
redis-cli -h redis RPUSH wb:queue "$key=$val" >/dev/null
echo "acked $val"
EOF
```

The flusher drains the queue into the database, one pending write at a time, until the queue is
empty. In a real system this runs continuously on a timer or a batch size; here it is a command you
invoke so the timing is yours to control.

```sh runnable
docker exec -i app sh -c 'cat > /root/wb_flush.sh' <<'EOF'
n=0
while item=$(redis-cli -h redis LPOP wb:queue); [ -n "$item" ]; do
  k=${item%%=*}; v=${item#*=}
  echo "$v" > /db/$k
  n=$((n+1))
done
echo "flushed $n"
EOF
```

## The fast path, and then the flush

Write five orders. Each returns the instant the value is in the cache -- no database write happened:

```console runnable
$ docker exec app sh /root/wb_write.sh order1 10
acked 10
$ docker exec app sh /root/wb_write.sh order2 20
acked 20
$ docker exec app sh /root/wb_write.sh order3 30
acked 30
$ docker exec app sh /root/wb_write.sh order4 40
acked 40
$ docker exec app sh /root/wb_write.sh order5 50
acked 50
```

At this moment the client believes all five orders are saved -- it got five acks. The database holds
none of them; they are all sitting in the queue. Prove it: the queue has five entries and the
database directory is empty.

```console runnable
$ docker exec app redis-cli -h redis LLEN wb:queue
5
$ docker exec db sh -c 'ls /db/ | wc -l'
0
```

That gap -- five acknowledged, zero persisted -- is the write-behind window, laid bare. Now run the
flusher. It drains the queue into the database:

```console runnable
$ docker exec app sh /root/wb_flush.sh
flushed 5
$ docker exec db sh -c 'ls /db/ | wc -l'
5
```

The database now holds all five, the queue is empty, and the promise is kept. In steady state this
is write-behind working exactly as designed: writes acknowledged at memory speed, flushed in a batch,
the database catching up a moment behind. The throughput advantage is real -- those five writes hit
the database as five quick file writes drained together, and had they been writes to the same key,
the coalescing would have made them one. The only thing wrong with the picture is the moment we
skipped past: what if the cache dies while the queue is not empty?

## Crash the cache with writes in its hands

Write five more orders. They are acknowledged, and they sit in the queue, un-flushed -- exactly the
state every write-behind system is in for the window between an ack and the next flush.

```console runnable
$ docker exec app sh /root/wb_write.sh order6 60
acked 60
$ docker exec app sh /root/wb_write.sh order7 70
acked 70
$ docker exec app sh /root/wb_write.sh order8 80
acked 80
$ docker exec app sh /root/wb_write.sh order9 90
acked 90
$ docker exec app sh /root/wb_write.sh order10 100
acked 100
$ docker exec app redis-cli -h redis LLEN wb:queue
5
```

Five acknowledged writes, none in the database yet. Now the cache crashes -- a process kill, an
out-of-memory, a node failure, a careless deploy. The pending-write buffer lived in the cache's
memory, so it dies with the cache:

```console runnable
$ docker rm -f redis
redis
```

The database is untouched by this -- it is a different container with its own volume -- so read what
actually persisted. Orders 1 through 5 are there, from the flush before the crash. Orders 6 through
10 are not anywhere: not in the database, not in the queue, not in the dead cache's memory.

```console runnable
$ docker exec db sh -c 'ls /db/ | sort'
order1
order2
order3
order4
order5
```

Five orders were acknowledged to the client and are simply gone. The client was told "saved" and it
was not true -- the write-behind cache made a promise and then died before keeping it, and nothing in
the system now remembers the promise was ever made. This is **data loss**, and it is the defining risk
of write-behind. It is not a bug in the implementation; it is the implementation doing exactly what
write-behind means. The ack came before durability, and the window between them is a window where a
crash is uncovered loss.

## How real systems bound the loss

The risk is inherent, but it is not unbounded, and production write-behind systems spend their
engineering on shrinking the window and softening the landing:

- **Flush more often.** A smaller batch interval or batch size means fewer writes buffered at any
  instant, so a crash loses less. This trades straight back against throughput -- flush on every
  write and you are write-through again -- so the interval is a dial between loss exposure and write
  cost.
- **Persist the buffer.** If the pending-write buffer is on durable storage rather than pure memory --
  Redis with AOF or RDB persistence, or a real durable queue like Kafka in front of the database --
  a crash does not erase it; the buffer survives and the flusher resumes draining it on restart. This
  converts "lost" into "delayed," which is a completely different promise.
- **Replicate the buffer.** If the buffer is replicated to another node before the ack, a single
  node's crash does not lose it, because a copy survives on the replica. This is how a durable queue
  gives write-behind an honest acknowledgement: the ack means "safely in the replicated log," not
  "in one node's memory."

The decision write-behind forces you to make is therefore not "fast or safe" but *what your
acknowledgement means*. Write-through's ack means "in the database." A naive write-behind ack means
"in one cache's memory, and I hope to write it soon" -- which is fine for a view counter where a
little loss on a crash is survivable, and unacceptable for an order or a payment where it is not. The
pattern is a legitimate, powerful tool for the former and a loaded gun for the latter, and the whole
skill is knowing which kind of data you are holding when you reach for it.

## Assert on the capture

Whether a given write is flushed or lost depends on the exact crash timing, so you do not grade the
live race. You **capture** the counts -- how many writes were acknowledged and how many actually
reached the database after the crash -- and assert the **invariant** that defines the loss:
acknowledged writes that the database never received.

```task
id: wb-lost-on-crash
title: "Acknowledged, then lost"
goal: |
  The setup has built a write-behind cache `redis`, a database container `db` and an application
  container `app` sharing the database volume at `/db`, with `wb_write.sh` (write-behind write:
  cache + enqueue + ack) and `wb_flush.sh` (drain the queue to `/db`) on `app`, and the queue empty.
  Reproduce the crash-loss and capture it.

  1. Write five orders with `wb_write.sh`: `order1 10`, `order2 20`, `order3 30`, `order4 40`,
     `order5 50`. Each is acknowledged. Do **not** flush.
  2. Crash the cache with `docker rm -f redis`, discarding the un-flushed buffer.
  3. Count how many of those orders reached the database: the number of `order*` files in `/db` on
     the `db` container.
  4. Capture event `durability` with `acked=5` and `persisted=<that count>`.
  5. Capture event `loss` with `lost=1` if `persisted` is less than `acked`, else `lost=0`.

  The counts are the stable record; let the checks assert the invariant that acknowledged data never
  reached the database, rather than racing the crash.
hints:
  - "The writes go to the cache and the queue only; with no flush before the crash, none reach `/db`, so `persisted` is 0."
  - "Count persisted orders from the surviving db container: `p=$(docker exec db sh -c 'ls /db/order* 2>/dev/null | wc -l' | tr -d ' ')`."
  - "`docker rm -f redis` destroys the cache and its in-memory queue; the `db` container and its volume are untouched."
  - "`cap durability acked=5 persisted=$p` then `[ \"$p\" -lt 5 ] && cap loss lost=1 || cap loss lost=0` records the invariant."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis db app >/dev/null 2>&1 || true
  docker network rm wbnet >/dev/null 2>&1 || true
  docker volume rm dbvol >/dev/null 2>&1 || true
  docker network create wbnet >/dev/null
  docker run -d --name redis --network wbnet redis:7-alpine >/dev/null
  docker volume create dbvol >/dev/null
  docker run -d --name db  --network wbnet -v dbvol:/db redis:7-alpine tail -f /dev/null >/dev/null
  docker run -d --name app --network wbnet -v dbvol:/db redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec app redis-cli -h redis PING" --timeout 30
  docker exec app sh -c 'rm -f /db/*' >/dev/null 2>&1 || true
  docker exec -i app sh -c 'cat > /root/wb_write.sh' <<'EOF'
  key="$1"; val="$2"
  redis-cli -h redis SET "$key" "$val" >/dev/null
  redis-cli -h redis RPUSH wb:queue "$key=$val" >/dev/null
  echo "acked $val"
  EOF
  docker exec -i app sh -c 'cat > /root/wb_flush.sh' <<'EOF'
  n=0
  while item=$(redis-cli -h redis LPOP wb:queue); [ -n "$item" ]; do
    k=${item%%=*}; v=${item#*=}
    echo "$v" > /db/$k
    n=$((n+1))
  done
  echo "flushed $n"
  EOF
checks:
  - name: "five writes were acknowledged"
    run: assert-evidence durability --where acked=5 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "none of the acknowledged writes reached the database"
    run: assert-evidence durability --where persisted=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the loss invariant holds: acknowledged data was lost"
    run: assert-evidence loss --where lost=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the database directory confirms the orders never landed"
    run: docker exec db sh -c 'ls /db/order* 2>/dev/null | wc -l | tr -d " "'
    expect: "0"
    within: 15
solution: |
  docker exec app sh /root/wb_write.sh order1 10
  docker exec app sh /root/wb_write.sh order2 20
  docker exec app sh /root/wb_write.sh order3 30
  docker exec app sh /root/wb_write.sh order4 40
  docker exec app sh /root/wb_write.sh order5 50
  docker rm -f redis
  p=$(docker exec db sh -c 'ls /db/order* 2>/dev/null | wc -l' | tr -d ' ')
  cap durability acked=5 persisted=$p
  [ "$p" -lt 5 ] && cap loss lost=1 || cap loss lost=0
```

Clean up:

```console runnable
$ docker rm -f redis db app
db
app
$ docker network rm wbnet
wbnet
$ docker volume rm dbvol
dbvol
```

That completes the cache-patterns module as a spectrum of one trade. Cache-aside acknowledges after
the database and reloads lazily, leaving a staleness window. Write-through acknowledges after the
database too, keeping cache and database in step, at the cost of write latency on every write.
Write-behind acknowledges before the database, which is the fastest and the only one that can lose
acknowledged data, because its ack outruns its durability. Each pattern is right somewhere: cache-aside
for read-heavy data that tolerates a little staleness, write-through for write-then-read data that
needs read-your-writes, write-behind for high-volume writes that can survive bounded loss or whose
buffer you have made durable. The question is never "which pattern is best" but "what does an ack mean
for this data, and can I afford for it to be a lie."

```quiz
id: wb-def
question: "What makes write-behind (write-back) different from write-through?"
options:
  - text: "Write-behind acknowledges as soon as the value is in the cache and flushes to the database asynchronously later, while write-through acknowledges only after the database has accepted the write"
    correct: true
  - text: "Write-behind writes only the database and never the cache, while write-through writes both"
    correct: false
  - text: "Write-behind writes to the database on a background thread but still waits for it before acknowledging"
    correct: false
  - text: "Write-behind deletes the cache key on write, while write-through updates it"
    correct: false
explain: "The dividing line is when the acknowledgement happens relative to the database write. Write-through waits for the database and then acks, so the ack means durable. Write-behind acks the moment the value is in the cache and defers the database write to an asynchronous, usually batched flush, so the ack means 'in the cache's memory, database to follow.' That early ack is the entire source of write-behind's speed and of its risk. An option that still waits for the database before acking is just write-through with a thread pool, not write-behind."
```

```quiz
id: wb-throughput
question: "Why does write-behind raise write throughput compared to write-through?"
options:
  - text: "The write path is in-memory because it acks before the database write, and the asynchronous flush can batch and coalesce many buffered writes into far less database work"
    correct: true
  - text: "It skips the database entirely, so there is no database work at all"
    correct: false
  - text: "It compresses each write so the database stores less data"
    correct: false
  - text: "It makes the database faster by keeping its cache warm"
    correct: false
explain: "Two effects compound. First, no write waits for the database -- the ack comes once the value is in the cache -- so the write latency the application sees is memory speed, and throughput is not capped by database commit rate. Second, the flusher batches: many buffered writes drain in one database round trip, and repeated writes to the same key coalesce into a single final write, so the database does far less work than one commit per write. Write-behind does not skip the database; it defers and consolidates the work, which is why a crash before the flush loses the deferred writes."
```

```quiz
id: wb-loss
question: "A write-behind cache acknowledges five writes, then crashes before the flusher runs. The database and the cache are separate nodes. What is the state of those five writes?"
options:
  - text: "Lost: they were acknowledged to the client but lived only in the crashed cache's memory, never reached the database, and nothing now remembers they existed"
    correct: true
  - text: "Safe: the acknowledgement guarantees they were written to the database before the crash"
    correct: false
  - text: "Recoverable: the database automatically pulls un-flushed writes from the cache on restart"
    correct: false
  - text: "Delayed: they are still in the buffer and will flush when the cache restarts"
    correct: false
explain: "The pending-write buffer was in the cache's memory, so when the cache crashed the buffer died with it. The database -- a separate node -- never received those five writes, and there is no other copy, so they are gone despite the client being told they were saved. The acknowledgement was a promise the cache did not live to keep. The writes are only 'delayed' or 'recoverable' if the buffer was on durable storage or replicated before the ack; a naive in-memory buffer makes the ack a lie the moment the node dies, which is the defining risk of write-behind."
```

```quiz
id: wb-bound
question: "Which measure converts a write-behind crash from 'acknowledged writes lost' into 'acknowledged writes delayed'?"
options:
  - text: "Putting the pending-write buffer on durable or replicated storage before acknowledging, so a crash leaves the buffer intact and the flusher resumes draining it on restart"
    correct: true
  - text: "Increasing the batch size so more writes flush at once"
    correct: false
  - text: "Adding a TTL to the cached values so stale writes expire"
    correct: false
  - text: "Switching the cache eviction policy from LRU to LFU"
    correct: false
explain: "The loss comes from the buffer being volatile: acknowledged writes exist only in the crashed node's memory. Make the buffer survive the crash -- Redis with AOF/RDB persistence, or a durable, replicated queue like Kafka ahead of the database -- and a crash no longer erases it; the writes are still buffered, and the flusher resumes on restart, so 'lost' becomes 'delayed.' That changes what the ack honestly means: 'in the replicated log,' not 'in one node's memory.' A larger batch size does the opposite, widening the loss window; TTL and eviction policy are about reads, not durability."
```

```mistakes
- mistake: "Treating a write-behind acknowledgement as a durability guarantee"
  fix: "A naive write-behind ack means only that the value is in the cache's memory and a flush is intended -- the database has not seen it and may never, if the cache crashes first. Write-through's ack means durable; write-behind's does not, unless you have made the buffer durable or replicated. Be explicit about what your ack promises, and never return 'saved' to a user for data you cannot afford to lose while it sits un-flushed in volatile memory."
- mistake: "Using write-behind for orders, payments, or anything where a lost write is unacceptable"
  fix: "Write-behind's window between ack and flush is a window of uncovered loss on a crash, so it is only safe for data that tolerates bounded loss -- view counters, metrics, last-seen timestamps. For orders and payments, either use write-through so the ack means durable, or put a durable, replicated queue in front of the database so the write-behind buffer itself survives a crash and the ack is honest."
- mistake: "Enlarging the batch to improve throughput without accounting for the loss window"
  fix: "Throughput and loss exposure move together: a larger batch or longer flush interval buffers more acknowledged-but-un-flushed writes, so a crash loses more of them. The batch interval is a dial between write cost and how much you can lose, not a free throughput knob. Size it against how much acknowledged data you can afford to lose on a crash, and shrink it -- toward write-through -- as that tolerance shrinks."
- mistake: "Keeping the pending-write buffer on the same node as the cache and assuming replication of the cached values protects it"
  fix: "Replicating the cached key-value data does not help if the pending-write buffer -- the record of what still needs to go to the database -- is only on the crashing node; that buffer is what you lose. Durability has to cover the buffer itself: persist it to disk with fsync, or replicate the buffer (not just the cache contents) to another node before acknowledging, so the list of outstanding writes survives the node that was holding it."
```
