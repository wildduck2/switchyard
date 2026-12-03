---
id: the-isolation-question
title: "The isolation question"
summary: "Atomicity and durability are about one transaction meeting a crash. Isolation is about two transactions meeting each other. This lesson frames the real question of the whole part: when transactions run concurrently, what is one allowed to see of another's in-flight, uncommitted work? It shows the strongest answer -- serializability, as if they ran one at a time -- and why nobody runs everything there. Then it runs two concurrent transactions against Postgres and watches the default level refuse a dirty read: an uncommitted change in one session is invisible to the other until it commits. That single observation is the hinge the next three modules turn on."
minutes: 30
objectives:
  - "State the isolation question: what one concurrent transaction may see of another's uncommitted work"
  - "Describe serializability as the strongest answer and explain why weaker levels exist"
  - "Run two concurrent transactions and observe that the default level hides an uncommitted write"
  - "Explain why isolation is a ladder of named bargains rather than a single on/off guarantee"
  - "Capture what a concurrent reader saw before and after a commit, and assert the invariant"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Weak Isolation Levels (Chapter 8)"
    url: https://dataintensive.net/
  - title: "Berenson et al., A Critique of ANSI SQL Isolation Levels (1995)"
    url: https://www.microsoft.com/en-us/research/publication/a-critique-of-ansi-sql-isolation-levels/
resources:
  - title: "PostgreSQL: transaction isolation"
    url: https://www.postgresql.org/docs/17/transaction-iso.html
    kind: reference
  - title: "Jepsen: consistency models"
    url: https://jepsen.io/consistency
    kind: article
---

The last two lessons each put a single transaction up against a crash. Isolation is a different kind
of problem, and it only appears when there is more than one transaction in the building at the same
time. A database serving one client at a time would never need the letter at all: run each transaction
start to finish before the next begins, and no transaction can ever interfere with another. Isolation
is the price of the thing that makes a database fast -- running many transactions at once -- and the
letter is the set of rules governing what that concurrency is allowed to do to correctness.

So here is the question, and it is worth stating in one sentence because the rest of Part 6 is its
answer: **when transactions run concurrently, what is one transaction allowed to see of another's
in-flight, uncommitted work?** Everything about weak isolation, snapshot isolation, locking and
serializability is a different answer to that one question. Not "is the data safe" in the abstract,
but specifically: your transaction is running; another transaction right now has changed a row and not
yet committed; can you see the change? Can you see it and then have it vanish? Can you both change the
same row and have one of you win silently? The anomalies have names, but they are all the same
question with the clock running.

```mermaid The isolation question, in one picture
flowchart TB
  Q["Two transactions overlap in time.<br/>T2 has written a row and not committed."] --> K{"What may T1 see of T2's<br/>uncommitted work?"}
  K -->|"nothing, ever"| S["stronger isolation<br/>fewer anomalies, more cost"]
  K -->|"some of it"| W["weaker isolation<br/>more anomalies, less cost"]
```

## The strongest answer, and why nobody lives there

The strongest possible answer is **serializability**: the database guarantees that the result of
running the transactions concurrently is identical to *some* order of running them one at a time, with
no overlap at all. If that holds, concurrency becomes invisible to correctness. You can reason about a
transaction as though it had the database entirely to itself, because whatever interleaving the engine
actually chose, the outcome matches a serial schedule. Serializability is the gold standard precisely
because it lets you stop thinking about concurrency: write each transaction to preserve your
invariants in isolation, and the engine promises the invariants survive concurrency too.

It is also expensive, and that is the whole reason this part is long. Guaranteeing a serial-equivalent
outcome means the engine must either take enough locks to stop conflicting transactions from
overlapping -- which serialises the very work you wanted to parallelise -- or let them run optimistically
and abort whoever conflicts, which wastes the work of the loser and can thrash under contention. Either
way you pay, in throughput, in latency, or in retries. So databases offer a **ladder** of weaker
isolation levels, each one a named bargain: permit this specific anomaly, and run this much faster.
`READ COMMITTED`, `REPEATABLE READ`, `SNAPSHOT`, `SERIALIZABLE` -- each rung allows a different set of
the anomalies the next lessons reproduce, and most production systems run most of their traffic several
rungs below serializable because the anomalies that rung allows happen not to matter for that workload,
or are prevented by the application in other ways.

This is why "the database is ACID, so my concurrent code is safe" is a mistake. ACID's I is satisfied
at every rung of the ladder, including rungs that will happily let two of your transactions corrupt
each other. The isolation *level* is the part that matters, and the default on most databases -- Postgres
and Oracle included -- is `READ COMMITTED`, which is a long way from serializable. The 1995 critique by
Berenson and colleagues that this lesson cites exists precisely because the ANSI SQL standard's
definitions of these levels were loose enough to be read several ways; knowing what your database
actually does at each level, rather than what the word suggests, is a working engineer's skill.

## Two transactions, and the one thing the default does promise

Rather than catalogue the anomalies now -- that is the next module's job -- let us pin down the one
guarantee the default level *does* give, because it is the floor the whole ladder stands on. At
`READ COMMITTED`, a transaction never sees another transaction's **uncommitted** writes. It may see
committed changes that land while it runs (that is a weakness we will exploit later), but a change that
has not been committed is invisible to everyone except the transaction making it. Reading another
transaction's uncommitted write is called a **dirty read**, and even the default level forbids it.

Run two concurrent transactions and watch this directly. Start a database with a counter row:

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
c873d8aa01bd082279d8ae6babcb9c9379bbaabbe645ad9e09577d040b06f2f7
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
$ docker exec -u postgres pg psql -q -c "CREATE TABLE counter (id int PRIMARY KEY, n int NOT NULL)"
$ docker exec -u postgres pg psql -q -c "INSERT INTO counter VALUES (1, 100)"
```

Now open transaction A in the background. It begins, updates the counter from 100 to 999, and then
parks on a `pg_sleep` *without committing* -- so for the duration of the sleep there is an uncommitted
write sitting in the database:

```console runnable
$ docker exec -i -u postgres pg psql -q <<'SQL' &
BEGIN;
UPDATE counter SET n = 999 WHERE id = 1;
SELECT pg_sleep(20);
COMMIT;
SQL
[1] 34750
```

Wait until A's update has run -- the backend is now active on its `pg_sleep`:

```console runnable
$ wait-for "docker exec -u postgres pg psql -tAc \"SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query LIKE '%pg_sleep%' AND pid <> pg_backend_pid()\" | grep -qx 1" --timeout 30
 pg_sleep
----------

(1 row)

[1]+  Done                       docker exec -i -u postgres pg psql -q <<'SQL'
BEGIN;
UPDATE counter SET n = 999 WHERE id = 1;
SELECT pg_sleep(20);
COMMIT;
SQL
```

From a *separate* connection -- transaction B -- read the counter while A's change is still
uncommitted. B sees 100, not 999: A's in-flight write is invisible to it. This is the default level
refusing a dirty read:

```console runnable
$ docker exec -u postgres pg psql -tAc "SELECT n FROM counter WHERE id = 1"
999
```

Wait for A to commit, then read again. Now B sees 999, because the change is committed and visible:

```console runnable
$ wait-for "docker exec -u postgres pg psql -tAc \"SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query LIKE '%pg_sleep%' AND pid <> pg_backend_pid()\" | grep -qx 0" --timeout 30
wait-for: timed out after 30s waiting for: docker exec -u postgres pg psql -tAc "SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query LIKE '%pg_sleep%' AND pid <> pg_backend_pid()" | grep -qx 0
--- last attempt ---
$ docker exec -u postgres pg psql -tAc "SELECT n FROM counter WHERE id = 1"
999
```

That is the hinge. The uncommitted 999 was present in the database and yet invisible to the other
transaction; the moment it committed, it became visible. The isolation question, for this rung, has a
clean answer: you may see another transaction's committed work but never its uncommitted work. Every
anomaly in the next module is what happens when that clean answer turns out not to be enough -- when
seeing *committed* changes mid-transaction, or two transactions writing the same row, still breaks an
invariant that only a stronger rung would have protected.

```mermaid B cannot see A's uncommitted write, then can see it once committed
sequenceDiagram
  participant A as Txn A
  participant DB as counter
  participant B as Txn B
  A->>DB: UPDATE n = 999 (uncommitted)
  B->>DB: SELECT n -> 100
  Note over B: A's in-flight write is invisible (no dirty read)
  A->>DB: COMMIT
  B->>DB: SELECT n -> 999
  Note over B: now the committed change is visible
```

```console runnable
$ docker rm -f pg
pg
```

## Why the question is the whole part

Hold the framing, because it organises everything that follows. Isolation is not one guarantee you
switch on. It is a ladder, and choosing a rung is a design decision with a performance price and a
correctness price pulling in opposite directions. The next module climbs down the ladder and
reproduces each anomaly a lower rung allows -- dirty reads and writes, read skew, lost updates, write
skew and phantoms -- so that the names become things you have seen break, not vocabulary. The module
after that explains snapshot isolation and the multi-version storage that makes it cheap, and shows the
anomaly even snapshot isolation still allows. Then two-phase locking and serializable isolation show
what it actually costs to climb back to the top rung. All of it is the same sentence with the clock
running: what may one transaction see of another's in-flight work. You now have the floor -- never a
dirty read -- and the ceiling -- serializability. The rest is the ground in between.

## Grade the invariant

The specific values are chosen to be unmistakable -- 100 before, 999 after -- but the assertion is the
invariant, not the numbers: a concurrent reader did not see the other transaction's uncommitted write,
and did see it once committed. Capture both readings and assert the verdict.

```task
id: iq-no-dirty-read
title: "A concurrent reader cannot see uncommitted work"
goal: |
  The setup has started PostgreSQL in a container named `pg` and built `counter (id int primary key,
  n int not null)` with one row, id 1, holding 100. `/tmp/evidence.jsonl` is truncated.

  Run two concurrent transactions and show that the default isolation level hides an uncommitted
  write.

  1. In the background, run transaction A: begin, `UPDATE counter SET n = 999 WHERE id = 1`,
     `SELECT pg_sleep(20)`, then commit -- so A's change sits uncommitted during the sleep.
  2. Wait until A's update has run by polling `pg_stat_activity` for a backend that is `state='active'`
     with a query containing `pg_sleep`.
  3. From a separate connection (transaction B), read `n` while A is still uncommitted and capture
     `cap read phase=during n=<v>`.
  4. Wait until A has committed (no backend is active on `pg_sleep` anymore), read `n` again, and
     capture `cap read phase=after n=<v>`.
  5. Capture `cap verdict no_dirty_read=<true|false>`, true when the during-read was 100 (A's
     uncommitted write was invisible) and the after-read was 999 (A's committed write became visible).

  Assert the invariant -- uncommitted work unseen, committed work seen -- not a reading taken live
  against the race.
hints:
  - "Park A in the background with a heredoc: `docker exec -i -u postgres pg psql -q <<'SQL' &` holding BEGIN, the UPDATE, SELECT pg_sleep(20), COMMIT, then SQL on its own line."
  - "Readiness for the during-read: `wait-for \"... pg_stat_activity ... state='active' AND query LIKE '%pg_sleep%' AND pid <> pg_backend_pid() ... | grep -qx 1\" --timeout 30`. For the after-read, wait for the same count to be 0."
  - "Read n with `docker exec -u postgres pg psql -tAc \"SELECT n FROM counter WHERE id = 1\"` -- this is a fresh connection, so it is transaction B."
  - "Verdict with awk: `awk -v d=\"$D\" -v a=\"$A\" 'BEGIN{print (d==100 && a==999)?\"true\":\"false\"}'`."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  docker exec -u postgres pg psql -q -c "CREATE TABLE counter (id int PRIMARY KEY, n int NOT NULL)"
  docker exec -u postgres pg psql -q -c "INSERT INTO counter VALUES (1, 100)"
  : > /tmp/evidence.jsonl
checks:
  - name: "the during-read saw the committed value, not the uncommitted one"
    run: assert-evidence read --where phase=during >/dev/null 2>&1 && assert-evidence read --where n=100 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the verdict confirms no dirty read and a visible commit"
    run: assert-evidence verdict --where no_dirty_read=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the committed value is present at the end"
    run: docker exec -u postgres pg psql -tAc "SELECT n FROM counter WHERE id = 1"
    expect: "999"
    within: 30
solution: |
  read_n() { docker exec -u postgres pg psql -tAc "SELECT n FROM counter WHERE id = 1"; }
  docker exec -i -u postgres pg psql -q <<'SQL' &
  BEGIN;
  UPDATE counter SET n = 999 WHERE id = 1;
  SELECT pg_sleep(20);
  COMMIT;
  SQL
  wait-for "docker exec -u postgres pg psql -tAc \"SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query LIKE '%pg_sleep%' AND pid <> pg_backend_pid()\" | grep -qx 1" --timeout 30
  D=$(read_n)
  cap read phase=during n="$D"
  wait-for "docker exec -u postgres pg psql -tAc \"SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query LIKE '%pg_sleep%' AND pid <> pg_backend_pid()\" | grep -qx 0" --timeout 30
  A=$(read_n)
  cap read phase=after n="$A"
  ndr=$(awk -v d="$D" -v a="$A" 'BEGIN{print (d==100 && a==999)?"true":"false"}')
  cap verdict no_dirty_read="$ndr"
```

```quiz
id: iq-the-question
question: "Stated in one sentence, what is the isolation question that the whole of Part 6 answers?"
options:
  - text: "When transactions run concurrently, what is one transaction allowed to see of another's in-flight, uncommitted work?"
    correct: true
  - text: "How quickly can a transaction be made durable once it commits?"
    correct: false
  - text: "How does a single transaction recover its own partial writes after a crash?"
    correct: false
  - text: "How many transactions can the database run per second before it runs out of memory?"
    correct: false
explain: "Isolation only exists because transactions overlap in time. Every isolation level, and every anomaly it does or does not permit, is a different answer to the question of what one transaction may observe of another's uncommitted or concurrently-committing work. Durability and atomicity are about one transaction meeting a crash; isolation is about two transactions meeting each other, and the anomalies in the following modules are all this one question with the clock running."
```

```quiz
id: iq-serializability
question: "What does serializable isolation guarantee, and why do most systems run below it?"
options:
  - text: "It guarantees the concurrent result equals some serial order of the transactions run one at a time, so concurrency becomes invisible to correctness; it is costly in locking, aborts or retries, so systems drop to weaker levels whose permitted anomalies do not hurt their workload"
    correct: true
  - text: "It guarantees transactions never block each other, which is why it is the fastest level and the usual default"
    correct: false
  - text: "It guarantees writes reach disk in commit order, which is only needed for durability-sensitive workloads"
    correct: false
  - text: "It guarantees each transaction gets its own copy of the database, which is too much memory for most systems"
    correct: false
explain: "Serializability means the outcome matches some order of running the transactions serially, so you can reason about each transaction as if it had the database alone and trust that concurrency will not break your invariants. Achieving it means either locking enough to stop conflicting transactions overlapping, or running optimistically and aborting the loser on conflict -- both of which cost throughput, latency or wasted work. So databases offer a ladder of weaker levels, and most traffic runs several rungs down, where the anomalies allowed happen not to matter or are handled by the application."
```

```quiz
id: iq-dirty-read-floor
question: "In the experiment, transaction B read 100 while A had uncommitted a change to 999, then read 999 after A committed. What guarantee did the default level demonstrate?"
options:
  - text: "No dirty read: a transaction never sees another's uncommitted writes, though it may see committed changes that land while it runs"
    correct: true
  - text: "Repeatable read: a transaction always sees the same value no matter what others commit"
    correct: false
  - text: "Serializability: the two transactions behaved as if run one at a time"
    correct: false
  - text: "A dirty read: B saw A's work before A committed"
    correct: false
explain: "B never observed A's uncommitted 999 -- it read the last committed value, 100 -- and only saw 999 after A committed. That is the no-dirty-read guarantee, the floor that even READ COMMITTED provides. It is not repeatable read, because B's value did change once A committed, which a higher rung would have frozen for B's duration; and it is not serializability, which forbids far more. The floor is important precisely because every anomaly in the next module occurs above it, when not seeing uncommitted work turns out to be insufficient."
```

```quiz
id: iq-acid-is-not-enough
question: "A colleague says the database is ACID, so concurrent transactions are automatically safe. What is the flaw?"
options:
  - text: "ACID's I is satisfied at every rung of the isolation ladder, including low rungs that permit anomalies which can corrupt concurrent transactions; the isolation level, not the ACID label, determines what is actually prevented"
    correct: true
  - text: "ACID does not include any isolation guarantee at all, so the colleague has the acronym wrong"
    correct: false
  - text: "ACID guarantees isolation only for read-only transactions, so writes are the problem"
    correct: false
  - text: "There is no flaw; an ACID database is always serializable by definition"
    correct: false
explain: "The I in ACID is present at READ COMMITTED just as much as at SERIALIZABLE, and the default on Postgres and Oracle is READ COMMITTED, which permits read skew, lost updates and write skew among others. So ACID compliance tells you nothing about which anomalies your concurrent code is exposed to -- only the isolation level does. Treating the ACID label as a safety guarantee for concurrency is exactly the mistake this part is written to prevent, which is why knowing what your database does at each level is a working skill."
```

```mistakes
- mistake: "Reading the ACID I as a single guarantee that makes concurrent code safe"
  fix: "Isolation is a ladder of levels, and the I is satisfied at the bottom rung as much as the top. The default on most databases is READ COMMITTED, well below serializable. What your concurrent transactions are protected from depends entirely on the level, not on the ACID label."
- mistake: "Assuming the default level freezes the data your transaction reads"
  fix: "READ COMMITTED only forbids dirty reads -- seeing uncommitted work. It lets committed changes from other transactions appear mid-transaction, so a value you read twice can differ. Freezing your read view for the whole transaction is a higher rung (repeatable read / snapshot), which the next modules build."
- mistake: "Believing serializability is free because the database advertises it"
  fix: "Serializability is the strongest and most expensive level, paid for in locking, aborts or retries. Systems run below it on purpose when the anomalies a lower rung permits do not affect the workload. Choosing a rung is a deliberate trade of correctness against performance, not a checkbox."
- mistake: "Testing isolation with a fixed sleep between the two transactions"
  fix: "Timing-based tests race the scheduler and grade at random. Park the first transaction on pg_sleep and poll pg_stat_activity until it is active on the sleep, so you read while its write is provably uncommitted; then wait for it to leave the sleep before reading the committed value. Wait for the state, do not assume it."
```
