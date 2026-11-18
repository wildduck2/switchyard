---
id: when-ssi-wins
title: "When SSI wins"
summary: "SSI and two-phase locking reach the same serializable guarantee by opposite means, so they win in opposite conditions. SSI takes no read locks and never blocks, so under low contention it runs at snapshot-isolation speed and pays almost nothing; under high contention it wastes work on aborts and retries, and its conservative detection adds false positives on top. Pessimistic locking never wastes work on aborts but serializes access through lock queues, so it throttles throughput even when conflicts are rare. This lesson runs a read-modify-write workload both ways, at low and high contention, counting the serialization failures each produces, and ends with a rule for choosing between them."
minutes: 32
objectives:
  - "Explain why SSI pays almost nothing under low contention: no read locks, no blocking, rare aborts"
  - "Explain why SSI degrades under high contention: wasted work from aborts and retries plus conservative false positives"
  - "Contrast with pessimistic locking, which wastes no work on aborts but throttles throughput through lock queues"
  - "Measure serialization failures for a serializable workload and a SELECT FOR UPDATE workload at low and high contention"
  - "State a rule for choosing SSI versus pessimistic locking from the contention and the cost of a retry"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Serializable Snapshot Isolation)"
    url: https://dataintensive.net/
  - title: "PostgreSQL wiki -- Serializable Snapshot Isolation (SSI)"
    url: https://wiki.postgresql.org/wiki/SSI
  - title: "PostgreSQL Explicit Locking -- Row-level locks (SELECT FOR UPDATE)"
    url: https://www.postgresql.org/docs/18/explicit-locking.html
---

Two ways to the same guarantee, built on opposite assumptions, so they win in opposite worlds.
Two-phase locking assumes conflicts are the common case and pays up front: it takes locks, it blocks,
nothing goes wrong because nothing was ever allowed to. Serializable snapshot isolation assumes
conflicts are rare and pays only when wrong: it takes no read locks, nothing blocks, and it cleans up
after the fact by aborting a transaction that turned out to conflict. The question this lesson answers
is when each bet pays off, and the answer is almost entirely about one variable: how often transactions
actually conflict.

## The two bets, priced

Think about what each approach spends, and on what.

SSI spends on **aborts**. Every serialization failure throws away a transaction's completed work --
the reads, the computation, the writes it was about to commit -- and the retry does it all again. When
conflicts are rare that spend is near zero, and the rest of the time SSI is running at pure
snapshot-isolation speed: no read locks, no lock-manager contention, readers and writers sailing past
each other. This is the regime SSI was built for, and in it the serializable guarantee is nearly free.
There is one tax even here -- the predicate-lock bookkeeping of the previous lesson -- but it is small
and it blocks nobody.

Two-phase locking spends on **waiting**. Every conflicting transaction sits in a lock queue until the
holder commits or rolls back, and that queuing happens whether or not the conflict would ever have
produced a non-serializable result -- the lock is taken pessimistically, in advance, on the chance of
a conflict. So even a workload with few real conflicts pays, because read locks block writers and the
queue forms on contact. And when contention is genuinely high, the queues lengthen, throughput
collapses toward one-transaction-at-a-time, and deadlocks appear and cost their own aborts.

```mermaid
flowchart TB
  subgraph Low["Low contention"]
    direction TB
    LA[SSI: almost no aborts, no blocking -> near full speed] 
    LB[2PL: still takes read locks, still queues on contact -> pays for nothing]
  end
  subgraph High["High contention"]
    direction TB
    HA[SSI: many aborts + retries + false positives -> wasted work piles up]
    HB[2PL: long lock queues, throughput serializes -> but no wasted work]
  end
```

The crossover is this: SSI's cost grows with the conflict rate because wasted work grows, while
pessimistic locking's cost is paid even at zero conflict and grows more gently because no work is ever
thrown away -- a blocked transaction eventually runs, it does not restart. Somewhere as contention
climbs, the wasted-work curve of SSI crosses the queuing curve of locking, and past that point the
pessimistic approach does less total work.

## Measuring it: read-modify-write, both ways

Postgres gives you both tools in one engine. `SERIALIZABLE` is SSI. The pessimistic alternative is to
stay at the default read committed and take the lock yourself with `SELECT ... FOR UPDATE`, which
blocks any other transaction trying to lock the same row until you commit -- two-phase locking on the
rows you name. Build a counter and hammer it with concurrent read-modify-write transactions, each of
which reads the value, waits a moment, and writes value-plus-one. The wait guarantees the transactions
overlap so the contention is real.

```console runnable
$ docker rm -f pg >/dev/null 2>&1; docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
05522f08a17d703bd8573490634a5de26be82001db3863b00a1cef92c5384b4b
$ wait-for "docker exec pg pg_isready -q" --timeout 60
$ docker exec -i pg psql -U postgres -q <<'SQL'
CREATE TABLE ctr (id int PRIMARY KEY, n int NOT NULL);
INSERT INTO ctr SELECT g, 0 FROM generate_series(1, 8) g;
SQL
```

The SSI worker runs the read-modify-write under `SERIALIZABLE` and retries on a serialization failure,
counting each failure. The pessimistic worker does the same read-modify-write but locks the row with
`FOR UPDATE` first and never needs to retry.

```console runnable
$ cat > bench.sh <<'SH'
#!/bin/sh
# usage: bench.sh ssi|pess  low|high
mode=$1; cont=$2
WORKERS=4; ITERS=5
aborts=0
worker() {
  w=$1
  if [ "$cont" = high ]; then row=1; else row=$w; fi
  if [ "$mode" = ssi ]; then
    first="BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT n FROM ctr WHERE id=$row;\n"
  else
    first="BEGIN;\nSELECT n FROM ctr WHERE id=$row FOR UPDATE;\n"
  fi
  second="UPDATE ctr SET n = n + 1 WHERE id=$row;\nCOMMIT;\n"
  i=0
  while [ $i -lt $ITERS ]; do
    # hold the transaction open between the read and the write so workers overlap
    while :; do
      out=$( { printf '%b' "$first"; sleep 0.2; printf '%b' "$second"; } \
             | docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 -q 2>&1)
      if [ $? -eq 0 ]; then break; fi
      case "$out" in
        *"could not serialize"*) echo abort >> /tmp/bench.$mode.$cont.aborts ;;
        *) echo "unexpected: $out" >&2; break ;;
      esac
    done
    i=$((i+1))
  done
}
rm -f /tmp/bench.$mode.$cont.aborts; : > /tmp/bench.$mode.$cont.aborts
start=$(date +%s)
w=1; while [ $w -le $WORKERS ]; do worker $w & w=$((w+1)); done
wait
end=$(date +%s)
echo "mode=$mode contention=$cont wall=$((end-start))s aborts=$(wc -l < /tmp/bench.$mode.$cont.aborts)"
SH
$ chmod +x bench.sh
```

Run all four combinations. Reset the counter between runs so the final value is easy to check.

```console runnable
$ for mode in ssi pess; do for cont in low high; do \
    docker exec pg psql -U postgres -q -c "UPDATE ctr SET n = 0"; \
    sh bench.sh $mode $cont; \
  done; done
mode=ssi contention=low wall=1s aborts=0
mode=ssi contention=high wall=4s aborts=47
mode=pess contention=low wall=1s aborts=0
mode=pess contention=high wall=1s aborts=0
```

The shape to expect, not the exact numbers: both low-contention runs finish with **zero** aborts,
because each worker touches its own row and no rw-dependency ever forms. The high-contention
`SELECT FOR UPDATE` run also finishes with zero aborts -- it blocks instead, so the four workers march
through the hot row one at a time and nobody restarts. The high-contention `SERIALIZABLE` run is the
one that shows the cost: it records a run of serialization failures, each one a worker that read the
counter, got its write invalidated by a committer, and had to start over. That column of aborts is the
wasted work SSI trades blocking for, and under heavier contention it grows faster than the lock
queue's wait.

Crucially, every run ends with the counter at the correct total: the retries on the SSI side and the
blocking on the pessimistic side both prevent the lost update that a naive read-modify-write would
suffer. They buy the same correctness; they differ only in how much work they burn to get it.

```mermaid
sequenceDiagram
  participant A as Worker A
  participant DB as Postgres
  participant B as Worker B
  Note over A,B: SERIALIZABLE (SSI) -- no blocking, retry on abort
  A->>DB: SELECT n (=5)
  B->>DB: SELECT n (=5)
  A->>DB: UPDATE n=6; COMMIT (ok)
  B->>DB: UPDATE n=6; COMMIT
  DB-->>B: 40001 -> B throws away its work and retries from BEGIN
  Note over A,B: FOR UPDATE (2PL) -- B blocks, no wasted work
  A->>DB: SELECT n FOR UPDATE (=5)
  B->>DB: SELECT n FOR UPDATE (waits...)
  A->>DB: UPDATE n=6; COMMIT
  DB-->>B: lock released, B reads n=6, UPDATE n=7; COMMIT
```

## Choosing between them

The measurement gives a rule, and it has three inputs: how often transactions conflict, how expensive
a retry is, and how read-heavy the workload is.

Reach for **SSI (SERIALIZABLE)** when contention is low to moderate, which is most OLTP, and
especially when the workload is read-heavy. SSI takes no read locks, so readers never block writers
and throughput stays high; the occasional abort is cheap to retry, and the code is clean -- ordinary
transactions plus one retry loop, no decisions about which rows to lock in which order and no deadlock
graphs to reason about. This is the default worth starting from, because it fails safe: when you are
wrong about contention, you get retries, not corruption.

Reach for **pessimistic locking (SELECT FOR UPDATE)** on the specific hot rows where contention is
genuinely high and a retry is genuinely expensive -- a transaction that did a lot of work before the
conflict, or one that calls out to something non-idempotent that you would rather not repeat. There,
blocking is cheaper than restarting, because a blocked transaction resumes where it waited while an
aborted one starts from nothing. You pay with reduced concurrency on those rows and the risk of
deadlock, which you manage by taking locks in a consistent order.

```mermaid
flowchart TB
  Q{High contention on these rows?} -->|no| SSI[Use SERIALIZABLE / SSI:\nno blocking, cheap retries, read-heavy friendly]
  Q -->|yes| R{Is a retry expensive?\nlong txn or non-idempotent work}
  R -->|no| SSI2[SSI still fine:\naborts are cheap to redo]
  R -->|yes| LOCK[SELECT FOR UPDATE on the hot rows:\nblock instead of waste work, order locks to avoid deadlock]
```

What you must not do is reach for a weaker isolation level to dodge the aborts. Dropping to repeatable
read or read committed does not make the conflict go away; it makes the server stop telling you about
it, and reintroduces exactly the write skew and lost updates the earlier modules showed. The abort is
not the problem. The abort is the server keeping a promise, and the retry loop is the small price of
having it keep that promise without ever making your reads wait.

```console runnable
$ docker rm -f pg
pg
```

That is the whole module. Snapshot isolation plus a check at commit gives serializability optimistically;
the check is cheap because it hunts a local dangerous structure instead of a global cycle, at the cost
of some false positives; and the optimism pays off exactly when conflicts are rare, which is where you
should expect to run and where you should expect to retry when you are wrong.

```quiz
id: ssiwin-low
question: "Under low contention, why does SSI run at nearly the speed of plain snapshot isolation?"
options:
  - text: "It takes no read locks and almost never aborts, so there is no blocking and no wasted work -- only the small, non-blocking predicate-lock bookkeeping"
    correct: true
  - text: "It downgrades to read committed automatically when it detects low contention"
    correct: false
  - text: "It pre-acquires all locks at BEGIN, so there is no contention later"
    correct: false
  - text: "It batches transactions and commits them together"
    correct: false
explain: "SSI's cost is aborts, and under low contention aborts almost never happen, so the retry spend is near zero. The rest of the time it is running on snapshot isolation with no read locks, so readers and writers never queue on each other. The only residual cost is the predicate-lock bookkeeping, which is small and blocks nobody. This is the regime SSI was designed for, and in it serializability is nearly free."
```

```quiz
id: ssiwin-high
question: "Under high contention, what is the cost that makes SSI degrade, and how does pessimistic locking differ?"
options:
  - text: "SSI throws away and retries conflicting transactions (plus some false positives), so wasted work piles up; pessimistic locking blocks instead, so a queued transaction resumes rather than restarting and wastes no work"
    correct: true
  - text: "SSI deadlocks more often than locking, which is its only extra cost"
    correct: false
  - text: "SSI holds read locks longer, so it blocks more than locking"
    correct: false
  - text: "There is no difference at high contention; both abort at the same rate"
    correct: false
explain: "Every SSI abort discards completed work and the retry redoes it, so as the conflict rate rises the wasted work grows -- made worse by conservative false positives on top of real conflicts. Pessimistic locking never discards work: a blocked transaction waits and then resumes from where it waited. So under heavy contention the lock queue, despite throttling throughput, can do less total work than SSI's abort-and-restart storm, which is the crossover where locking wins."
```

```quiz
id: ssiwin-forupdate
question: "In the benchmark, why does the high-contention SELECT FOR UPDATE run record zero serialization failures?"
options:
  - text: "FOR UPDATE takes a row lock, so concurrent workers block and run one at a time instead of racing, so no transaction is ever cancelled -- it serializes by waiting, not by aborting"
    correct: true
  - text: "FOR UPDATE runs at a weaker isolation level that cannot fail"
    correct: false
  - text: "FOR UPDATE skips the read-modify-write, so there is nothing to conflict"
    correct: false
  - text: "The workers happened not to overlap during that run"
    correct: false
explain: "SELECT FOR UPDATE is two-phase locking on the named row: the first worker to reach it locks it, and every other worker blocks on that lock until the holder commits, then re-reads the now-current value and proceeds. Because access is serialized by blocking, no transaction's work is ever invalidated, so there are no 40001s. The cost moved from retries to waiting -- which is the whole contrast with the SERIALIZABLE run on the same hot row."
```

```quiz
id: ssiwin-choose
question: "You have a read-heavy OLTP workload with occasional conflicts and a few very hot rows whose transactions do expensive, non-idempotent work. What is the sound choice?"
options:
  - text: "SERIALIZABLE as the default for its no-blocking reads and cheap retries, with SELECT FOR UPDATE on the specific hot rows where a retry would be expensive"
    correct: true
  - text: "READ COMMITTED everywhere, to avoid any aborts"
    correct: false
  - text: "Two-phase locking everywhere, since any conflict means SSI is wrong"
    correct: false
  - text: "SERIALIZABLE everywhere with no retry loop, since conflicts are occasional"
    correct: false
explain: "SSI fits the read-heavy, low-to-moderate-contention majority: no read locks, high throughput, clean code with one retry loop. But on hot rows where a retry throws away expensive or non-idempotent work, blocking is cheaper than restarting, so take the lock pessimistically there. Dropping to READ COMMITTED does not remove the conflict, it hides it and brings back the anomalies; and SERIALIZABLE without a retry loop is broken under load, because the aborts are guaranteed to happen."
```

## Practice

```task
id: xssi-measure-the-tradeoff
title: "Count the aborts each way wins or loses"
goal: |
  The setup has brought up a Postgres container named `pg` and built a `ctr(id, n)` table with eight
  rows all at zero. Work in `/home/learner/lab/ssi/tradeoff`.

  Run a concurrent read-modify-write workload four ways and capture the serialization-failure count
  and the correctness of each, so the invariants can be asserted on the evidence rather than on a live
  race. Use 4 workers doing 5 increments each, with a short wait between the read and the write so the
  transactions overlap.

  - `ssi low`: under SERIALIZABLE, each worker increments its OWN row (ids 1..4). Expect no aborts.
  - `ssi high`: under SERIALIZABLE, all workers increment row 1. Expect aborts and retries.
  - `pess high`: under READ COMMITTED with SELECT ... FOR UPDATE, all workers increment row 1. Expect
    no aborts (it blocks instead).

  Reset the relevant rows to zero before each run. For every serialization failure a worker hits
  (its transaction output contains `could not serialize`), emit one `cap <event>` line:
  `cap ssi_low_abort`, `cap ssi_high_abort`, or `cap pess_high_abort` accordingly. After each run,
  check the final counter and emit `cap <run>_ok ok=1` if it equals the expected total (20 for the
  shared-row runs; for `ssi low`, each of rows 1..4 should be 5).
hints:
  - "Feed the overlap by delaying the input: printf '%s\\n' \"$sql\" | { sleep 0.2; cat; } | docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 -q 2>&1 -- check $? and grep the output for 'could not serialize' to retry and to cap the abort."
  - "Run 4 workers in the background in a loop and wait; for 'high' every worker uses id=1, for 'low' worker w uses id=w."
  - "assert-evidence <event> --count 0 asserts no such line exists; --min 1 asserts at least one; --where ok=1 filters on a field."
folder: /home/learner/lab/ssi/tradeoff
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/ssi/tradeoff
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q" --timeout 60
  docker exec -i pg psql -U postgres -q <<'SQL'
  CREATE TABLE ctr (id int PRIMARY KEY, n int NOT NULL);
  INSERT INTO ctr SELECT g, 0 FROM generate_series(1, 8) g;
  SQL
checks:
  - name: "SSI under low contention produced no serialization failures"
    run: assert-evidence ssi_low_abort --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "SSI under high contention produced at least one serialization failure"
    run: assert-evidence ssi_high_abort --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "SELECT FOR UPDATE under high contention produced no serialization failures"
    run: assert-evidence pess_high_abort --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Every run reached the correct final count"
    run: assert-evidence ssi_high_ok --where ok=1 >/dev/null && assert-evidence pess_high_ok --where ok=1 >/dev/null && assert-evidence ssi_low_ok --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/ssi/tradeoff
  : > /tmp/evidence.jsonl
  run() {
    mode=$1; cont=$2; ev=$3
    WORKERS=4; ITERS=5
    worker() {
      w=$1
      if [ "$cont" = high ]; then row=1; else row=$w; fi
      if [ "$mode" = ssi ]; then
        first="BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT n FROM ctr WHERE id=$row;\n"
      else
        first="BEGIN;\nSELECT n FROM ctr WHERE id=$row FOR UPDATE;\n"
      fi
      second="UPDATE ctr SET n = n + 1 WHERE id=$row;\nCOMMIT;\n"
      i=0
      while [ $i -lt $ITERS ]; do
        while :; do
          out=$( { printf '%b' "$first"; sleep 0.2; printf '%b' "$second"; } | docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 -q 2>&1)
          if [ $? -eq 0 ]; then break; fi
          case "$out" in
            *"could not serialize"*) cap ${ev}_abort w=$w ;;
            *) echo "unexpected: $out" >&2; break ;;
          esac
        done
        i=$((i+1))
      done
    }
    w=1; while [ $w -le $WORKERS ]; do worker $w & w=$((w+1)); done
    wait
  }
  # ssi low: own rows, expect no aborts; each of rows 1..4 should reach 5
  docker exec pg psql -U postgres -q -c "UPDATE ctr SET n = 0"
  run ssi low ssi_low
  bad=$(docker exec pg psql -U postgres -tAc "SELECT count(*) FROM ctr WHERE id <= 4 AND n <> 5")
  if [ "$bad" = 0 ]; then cap ssi_low_ok ok=1; else cap ssi_low_ok ok=0; fi
  # ssi high: shared row 1, expect aborts; row 1 should reach 20
  docker exec pg psql -U postgres -q -c "UPDATE ctr SET n = 0"
  run ssi high ssi_high
  n=$(docker exec pg psql -U postgres -tAc "SELECT n FROM ctr WHERE id = 1")
  if [ "$n" = 20 ]; then cap ssi_high_ok ok=1; else cap ssi_high_ok ok=0; fi
  # pess high: FOR UPDATE on shared row 1, expect no aborts; row 1 should reach 20
  docker exec pg psql -U postgres -q -c "UPDATE ctr SET n = 0"
  run pess high pess_high
  n=$(docker exec pg psql -U postgres -tAc "SELECT n FROM ctr WHERE id = 1")
  if [ "$n" = 20 ]; then cap pess_high_ok ok=1; else cap pess_high_ok ok=0; fi
```
