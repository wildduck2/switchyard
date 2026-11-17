---
id: the-anomaly-harness
title: "The anomaly harness"
summary: "An isolation anomaly only appears when two transactions interleave their statements in a particular order, and a single psql call cannot make that happen. Worse, the obvious fix -- sprinkle sleeps and hope the timing lines up -- is a race that reproduces the bug one run in three. This lesson builds a two-session harness instead: two long-lived psql sessions fed from named pipes, stepped one statement at a time, with a completion marker for ordinary statements and a lock-wait detector for the ones that block. It is the same design Postgres's own isolation tester uses, and every later lesson in this module drives it. You reproduce a non-repeatable read with it and capture the two contradictory values a single query returned."
minutes: 34
objectives:
  - "Explain why reproducing an isolation anomaly needs two concurrent sessions stepped in a fixed order, not a single script"
  - "Say why fixed sleeps make an anomaly reproduce at random, and what to use instead"
  - "Build a two-session harness from named pipes that steps each session and detects when a statement blocks on a lock"
  - "Reproduce a non-repeatable read under READ COMMITTED and capture the two values one query returned"
  - "Capture the anomaly as evidence and assert the invariant on the capture rather than on a live race"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Transaction Isolation"
    url: https://www.postgresql.org/docs/17/transaction-iso.html
resources:
  - title: "PostgreSQL: the isolation tester (src/test/isolation README)"
    url: https://github.com/postgres/postgres/blob/master/src/test/isolation/README
    kind: reference
    note: "Postgres tests its own isolation levels by stepping named sessions and detecting blocked steps -- the design this harness copies."
  - title: "PostgreSQL: pg_stat_activity"
    url: https://www.postgresql.org/docs/17/monitoring-stats.html
    kind: reference
---

An isolation anomaly is a timing bug on purpose. It is not a thing one transaction does wrong; it is
what two correct transactions produce when their statements interleave in an order the isolation level
failed to forbid. So to see one you need two transactions running at once, and you need to control the
exact order in which their statements take effect: session A reads, *then* session B writes, *then*
session A reads again. Change that order and the anomaly vanishes. A single `psql -c "..."` runs one
statement to completion and goes home; it can never produce the interleave, because there is no second
session to interleave with.

The naive way to get two sessions overlapping is to launch two scripts in the background with a `sleep`
between the statements you want to order:

```
( psql -c "BEGIN; SELECT ...; " ) &   # session A
sleep 0.2
( psql -c "UPDATE ...; COMMIT;" ) &    # session B
```

This is a trap, and it is the same trap Part 0 warned about for chaos experiments. A sleep is a *bet*
on timing. If the machine is loaded, or the first query is slower than you guessed, B's write lands
before A's read and the interleave you wanted never happens. The anomaly reproduces on a quiet laptop
and disappears in CI, or the other way round, and you spend an afternoon deciding whether you fixed it
or got lucky. You never sleep-and-hope. You step.

## Stepping, and the one statement that will not step back

Stepping means: send one statement to one session, wait until that exact statement has finished, and
only then send the next statement to whichever session is next. No timing bet -- you advance when the
previous step is provably done. For most statements "done" is easy to detect: ask psql to print a
unique marker right after the statement, and wait for the marker to show up in that session's output.
When the marker appears, the statement before it has completed.

There is exactly one case where that breaks, and it is the case that makes transactions interesting: a
statement that **blocks**. When session B tries to update a row that session A has locked, B's `UPDATE`
does not finish -- it hangs, waiting for A to commit or roll back. No marker will ever appear, because
the statement has not returned. If the harness waited for the marker it would hang forever. So for a
step you expect to block, you wait for a different signal entirely: you ask the server whether that
session is now **waiting on a lock**. Postgres exposes exactly this in `pg_stat_activity` --
a blocked backend shows `wait_event_type = 'Lock'`. When you see that, the step has done all it is
going to do until the other session moves, and you advance the other session.

```mermaid
flowchart TB
  S[send a statement to a session] --> Q{expect it to block?}
  Q -->|no| M[wait for its marker in that session's output]
  Q -->|yes| L["poll pg_stat_activity until<br/>wait_event_type = 'Lock' for that session"]
  M --> N[advance to the next step]
  L --> N
```

This is not a toy design. It is, in miniature, exactly how PostgreSQL tests its own isolation levels:
the isolation tester in the Postgres source defines named sessions and steps, runs permutations of
them, and detects a blocked step by watching the server's wait state. You are building the same thing
with a shell, named pipes and `wait-for`.

## The pieces

A **named pipe** (a FIFO) is a file that one process writes and another reads, with the bytes flowing
through in order. We give each session its own FIFO for input and its own file for output. A
long-lived `psql` reads its FIFO forever, executing each statement as it arrives; we hold the write end
of the FIFO open from the shell so the session does not see end-of-input and quit. Writing a line to
the FIFO is how we feed the session its next statement, and the session's output file is where we look
for the marker.

Start one Postgres and seed a single-row table to interleave over:

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
34e8bcf691df1f0866dcd611e4d67f71b5ca8bc8e43d6b3173be597dcc7e320c
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
$ docker exec -u postgres pg psql -q -c "CREATE TABLE acct (id int PRIMARY KEY, balance int NOT NULL)"
$ docker exec -u postgres pg psql -q -c "INSERT INTO acct VALUES (1, 100)"
```

Now write the harness to a file. Read it slowly -- the whole module runs on these few functions. Each
session connects with a distinct `application_name` (`sessA`, `sessB`) so we can find it in
`pg_stat_activity`. `a` and `b` send a statement and wait for a per-step marker; `a_block` and
`b_block` send a statement and wait for the session to be caught waiting on a lock; `a_sync` and
`b_sync` push a marker on their own, to resync a session whose blocked statement has just been released
by the other committing.

```console runnable
$ cat > /tmp/harness.sh <<'HS'
# A two-session Postgres anomaly harness. Two psql sessions, each reading a
# FIFO, stepped one statement at a time -- no fixed sleeps, so the interleave
# is exactly the order we type.
CID=${CID:-pg}
set +m  # quiet job control: no async [N] pid / Done lines to race the capture

hstart() {
  rm -f /tmp/a.in /tmp/b.in /tmp/a.out /tmp/b.out
  mkfifo /tmp/a.in /tmp/b.in
  : > /tmp/a.out
  : > /tmp/b.out
  docker exec -i -e PGAPPNAME=sessA -u postgres "$CID" \
    psql -X -q -At -v ON_ERROR_STOP=0 -d postgres >/tmp/a.out 2>&1 </tmp/a.in &
  docker exec -i -e PGAPPNAME=sessB -u postgres "$CID" \
    psql -X -q -At -v ON_ERROR_STOP=0 -d postgres >/tmp/b.out 2>&1 </tmp/b.in &
  exec 3>/tmp/a.in
  exec 4>/tmp/b.in
  wait-for "docker exec -u postgres $CID psql -tAc \"select count(*) from pg_stat_activity where application_name in ('sessA','sessB')\" | grep -qx 2" --timeout 20
}

# a <step> "<sql>"  -- run in session A and block until it reports done
a() { printf '%s\n\\echo A_%s\n' "$2" "$1" >&3; wait-for "grep -qx A_$1 /tmp/a.out" --timeout 20; }
b() { printf '%s\n\\echo B_%s\n' "$2" "$1" >&4; wait-for "grep -qx B_$1 /tmp/b.out" --timeout 20; }

# a_block "<sql>" -- fire a statement we expect to block on a lock; return once it is waiting
a_block() { printf '%s\n' "$1" >&3; waitlock sessA; }
b_block() { printf '%s\n' "$1" >&4; waitlock sessB; }
waitlock() { wait-for "docker exec -u postgres $CID psql -tAc \"select count(*) from pg_stat_activity where application_name='$1' and wait_event_type='Lock'\" | grep -qx 1" --timeout 20; }

# a_sync <step> -- the other session committed, so A's blocked statement finished; push a marker to resync
a_sync() { printf '\\echo A_%s\n' "$1" >&3; wait-for "grep -qx A_$1 /tmp/a.out" --timeout 20; }
b_sync() { printf '\\echo B_%s\n' "$1" >&4; wait-for "grep -qx B_$1 /tmp/b.out" --timeout 20; }

hstop() {
  exec 3>&- || true
  exec 4>&- || true
  docker exec -u postgres "$CID" psql -q -c \
    "select pg_terminate_backend(pid) from pg_stat_activity where application_name in ('sessA','sessB')" >/dev/null 2>&1 || true
  rm -f /tmp/a.in /tmp/b.in
}
HS
$ echo wrote /tmp/harness.sh
wrote /tmp/harness.sh
```

A few details earn their place. `psql -X` ignores any startup file, `-q` keeps the banner out of the
output, `-At` prints a query result as the bare value on its own line (no header, no row count), and
`-v ON_ERROR_STOP=0` means an error does not kill the session -- which matters later when a statement is
*supposed* to error with a serialization failure and we want to read it, not lose the session. The `\echo`
marker is a psql meta-command, so it runs even when the transaction is in the aborted state.

## Reproduce a non-repeatable read

The simplest anomaly to see is a **non-repeatable read**: one transaction runs the same `SELECT`
twice and gets two different answers, because another transaction committed a change in between.
Postgres's default isolation level, `READ COMMITTED`, allows this -- each statement in the transaction
sees a fresh snapshot of everything committed so far, so a committed change by someone else becomes
visible mid-transaction.

Source the harness and start the two sessions:

```console runnable
$ source /tmp/harness.sh
$ hstart
[1] 5332
[2] 5333
```

Now step the interleave. Session A opens a transaction and reads the balance; session B changes it and
commits; session A reads the same row again, inside the same transaction, and gets a different number:

```console runnable
$ a t1 "BEGIN;"
$ a t2 "SELECT 'R1='||balance FROM acct WHERE id=1;"
$ b t3 "UPDATE acct SET balance = 150 WHERE id = 1;"
$ a t4 "SELECT 'R2='||balance FROM acct WHERE id=1;"
$ a t5 "COMMIT;"
```

Session B's `UPDATE` ran in its own autocommit transaction, so it committed the moment it returned.
A's first read saw 100; A's second read, in the *same* transaction, saw 150. The read was not
repeatable. Pull the two values out of A's output log and capture them as evidence, then assert the
invariant -- that the two reads disagree -- on the capture rather than racing the live sessions:

```console runnable
$ r1=$(grep '^R1=' /tmp/a.out | tail -1 | cut -d= -f2)
$ r2=$(grep '^R2=' /tmp/a.out | tail -1 | cut -d= -f2)
$ [ "$r1" != "$r2" ] && cap nrr first="$r1" second="$r2" differ=true || cap nrr first="$r1" second="$r2" differ=false
$ assert-evidence nrr --where differ=true >/dev/null && echo CONFIRMED
CONFIRMED
```

Tear the sessions down and leave the database running for the next experiment:

```console runnable
$ hstop
```

The captured line records what A saw -- `first=100`, `second=150`, `differ=true` -- and it does not
move, no matter how the timing of a replay falls, because the interleave was stepped rather than raced.
That record is the thing a check asserts on. This is the discipline Part 0 set and the whole module
obeys: step the sessions to force the anomaly, capture what happened, assert an invariant over the
capture.

## Why this is the only reliable way

It is tempting to think a non-repeatable read is easy enough to catch with two background jobs and a
sleep. It is -- sometimes. The reason to build the harness is the anomalies that are *harder* to line
up, which are coming in the next lessons: a lost update needs A's read, then B's read, then A's write,
then B's blocked write released by A's commit, in that precise order; a write skew needs two reads and
two writes that must both land before either commits. Every one of those orders is a step sequence the
harness makes deterministic and a sleep makes a coin toss. Build the harness once, trust it, and spend
your attention on the anomaly instead of on the timing.

Tear down at the end of the lesson:

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: ah-why-two
question: "Why can't a single `psql -c \"...\"` call reproduce an isolation anomaly on its own?"
options:
  - text: "An anomaly is what two concurrent transactions produce when their statements interleave in a particular order, so you need a second live session to interleave with and control over the order"
    correct: true
  - text: "psql cannot run transactions; you need a different client to issue BEGIN and COMMIT"
    correct: false
  - text: "A single call runs too fast for the anomaly to occur; adding a sleep inside it fixes the problem"
    correct: false
  - text: "Anomalies only happen over the network, so a local psql connection never sees them"
    correct: false
explain: "An isolation anomaly is not a mistake one transaction makes; it is the result of two correct transactions whose statements land in an order the isolation level failed to forbid -- read, then someone else's commit, then read again. One statement run to completion has nothing to interleave with. Reproducing an anomaly reliably therefore needs two sessions and a way to step them in a fixed order, which is what the harness provides."
```

```quiz
id: ah-no-sleep
question: "What is wrong with putting a fixed `sleep 0.2` between the two sessions' statements to line up an anomaly?"
options:
  - text: "A fixed sleep is a bet on timing: under different load the statements land in a different order, so the anomaly reproduces on one machine and vanishes on another"
    correct: true
  - text: "Nothing is wrong; a sleep is the standard way to order concurrent transactions"
    correct: false
  - text: "sleep is not available inside a container, so the command would fail"
    correct: false
  - text: "A sleep commits the open transaction automatically, which hides the anomaly"
    correct: false
explain: "Sleeping guesses how long the other session's work will take. Guess wrong -- because the box is loaded, or a query was slower than expected -- and the interleave you wanted never happens, so the anomaly shows up at random and you can never tell whether you fixed it or got lucky. The fix is to advance only when the previous step is provably done: wait for a completion marker for an ordinary statement, or wait for the session to be caught waiting on a lock for one that blocks."
```

```quiz
id: ah-blocked-step
question: "In the harness, why does a step you expect to block (like an UPDATE on a row another session has locked) use a lock-wait check instead of waiting for its completion marker?"
options:
  - text: "A blocked statement has not returned, so its marker will never print; the harness instead polls pg_stat_activity until that session shows wait_event_type = 'Lock', which proves it has blocked"
    correct: true
  - text: "Blocked statements print their marker twice, which confuses the grep, so lock detection avoids the duplicate"
    correct: false
  - text: "Lock waits are faster to detect than markers, so it is purely an optimisation"
    correct: false
  - text: "A blocked statement rolls back automatically, so there is no marker to wait for"
    correct: false
explain: "When session B updates a row session A holds locked, B's UPDATE does not finish -- it waits for A to commit or roll back. Waiting for B's completion marker would hang the harness forever, because the statement has not returned. The server knows B is blocked, and exposes it: a backend waiting on a heavyweight lock shows wait_event_type = 'Lock' in pg_stat_activity. Seeing that is the signal that B has done all it can until A moves, so the harness advances A. This is exactly how Postgres's own isolation tester detects a blocked step."
```

```quiz
id: ah-read-committed
question: "The harness reproduced a non-repeatable read under READ COMMITTED. Why does that level allow one transaction's two identical SELECTs to return different values?"
options:
  - text: "Under READ COMMITTED each statement sees a fresh snapshot of everything committed so far, so a change another transaction commits between the two SELECTs becomes visible to the second one"
    correct: true
  - text: "READ COMMITTED never takes any snapshot, so every read goes straight to disk and races"
    correct: false
  - text: "The two SELECTs ran in different transactions, which is why they disagree"
    correct: false
  - text: "READ COMMITTED allows reading another transaction's uncommitted writes, so the second SELECT saw B's write before it committed"
    correct: false
explain: "READ COMMITTED takes a new snapshot at the start of each statement, not once per transaction. Both SELECTs were in the same transaction, but the second one ran after B committed its UPDATE, so its fresh snapshot included B's change and it returned 150 where the first returned 100. It never saw uncommitted data -- B had committed. Reading a value that changes under you within one transaction is the non-repeatable read, and the next level up, REPEATABLE READ, forbids it by freezing one snapshot for the whole transaction."
```

```mistakes
- mistake: "Ordering two concurrent transactions with sleeps and calling the result reproducible"
  fix: "A sleep bets on how long the other session takes; the bet loses under different load and the anomaly reproduces intermittently. Step the sessions instead: send a statement, wait for its completion marker (or for it to be caught waiting on a lock), then advance the other session. You advance on proof, never on a timer."
- mistake: "Waiting for a completion marker on a statement that blocks on a lock"
  fix: "A blocked statement never returns, so its marker never prints and the wait hangs. For a step you expect to block, poll pg_stat_activity for wait_event_type = 'Lock' on that session; when it appears the step has blocked and you advance the session that holds the lock."
- mistake: "Letting a session exit when its FIFO drains"
  fix: "A psql reading a FIFO sees end-of-input and quits the moment the last writer closes the pipe. Hold the write end open from the shell with exec 3>/tmp/a.in, so the session stays alive between steps; close it (exec 3>&-) only when you are done, in hstop."
- mistake: "Running the sessions with ON_ERROR_STOP on when an error is expected"
  fix: "Later lessons drive a statement that is supposed to fail with a serialization error. With ON_ERROR_STOP the session would quit on that error and you would lose it. Keep ON_ERROR_STOP=0 so the session survives the error, prints it, and lets you read and capture the SQLSTATE."
```

## Practice

```task
id: ah-nonrepeatable
title: "Reproduce a non-repeatable read with the harness"
goal: |
  The setup has started PostgreSQL in a container named `pg`, seeded `acct (id int primary key,
  balance int not null)` with the single row `(1, 100)`, written the harness to `/tmp/harness.sh`, and
  truncated `/tmp/evidence.jsonl`.

  Use the harness to make one transaction read the same row twice and get two different answers.

  1. `source /tmp/harness.sh` and `hstart` to open the two sessions.
  2. In session A: `BEGIN`, then `SELECT` the balance of row 1 tagged as `R1=` (so it lands in
     `/tmp/a.out` as a line like `R1=100`).
  3. In session B: `UPDATE acct SET balance = 150 WHERE id = 1` (autocommit, so it commits at once).
  4. In session A, still in the same transaction: `SELECT` the balance again tagged as `R2=`, then
     `COMMIT`.
  5. Read `R1` and `R2` out of `/tmp/a.out` and capture `cap nrr first=<R1> second=<R2> differ=<true|false>`,
     true when the two values are different.
  6. `hstop`.

  The read happened inside session A's transaction, so the two values must come from A's output log --
  do not re-query the table afterwards, since that races the live state the whole harness exists to
  avoid.
hints:
  - "The harness gives you `a <step> \"<sql>\"` and `b <step> \"<sql>\"`; each waits for its own completion marker before returning."
  - "Tag a read so you can find it: `a r1 \"SELECT 'R1='||balance FROM acct WHERE id=1;\"` prints `R1=100` into /tmp/a.out."
  - "Pull a value back with `grep '^R1=' /tmp/a.out | tail -1 | cut -d= -f2`."
  - "`[ \"$r1\" != \"$r2\" ] && cap nrr first=\"$r1\" second=\"$r2\" differ=true || cap nrr first=\"$r1\" second=\"$r2\" differ=false`."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  docker exec -u postgres pg psql -q -c "CREATE TABLE acct (id int PRIMARY KEY, balance int NOT NULL)"
  docker exec -u postgres pg psql -q -c "INSERT INTO acct VALUES (1, 100)"
  cat > /tmp/harness.sh <<'HS'
  CID=${CID:-pg}
  hstart() {
    rm -f /tmp/a.in /tmp/b.in /tmp/a.out /tmp/b.out
    mkfifo /tmp/a.in /tmp/b.in
    : > /tmp/a.out; : > /tmp/b.out
    docker exec -i -e PGAPPNAME=sessA -u postgres "$CID" psql -X -q -At -v ON_ERROR_STOP=0 -d postgres >/tmp/a.out 2>&1 </tmp/a.in &
    docker exec -i -e PGAPPNAME=sessB -u postgres "$CID" psql -X -q -At -v ON_ERROR_STOP=0 -d postgres >/tmp/b.out 2>&1 </tmp/b.in &
    exec 3>/tmp/a.in
    exec 4>/tmp/b.in
    wait-for "docker exec -u postgres $CID psql -tAc \"select count(*) from pg_stat_activity where application_name in ('sessA','sessB')\" | grep -qx 2" --timeout 20
  }
  a() { printf '%s\n\\echo A_%s\n' "$2" "$1" >&3; wait-for "grep -qx A_$1 /tmp/a.out" --timeout 20; }
  b() { printf '%s\n\\echo B_%s\n' "$2" "$1" >&4; wait-for "grep -qx B_$1 /tmp/b.out" --timeout 20; }
  a_block() { printf '%s\n' "$1" >&3; waitlock sessA; }
  b_block() { printf '%s\n' "$1" >&4; waitlock sessB; }
  waitlock() { wait-for "docker exec -u postgres $CID psql -tAc \"select count(*) from pg_stat_activity where application_name='$1' and wait_event_type='Lock'\" | grep -qx 1" --timeout 20; }
  a_sync() { printf '\\echo A_%s\n' "$1" >&3; wait-for "grep -qx A_$1 /tmp/a.out" --timeout 20; }
  b_sync() { printf '\\echo B_%s\n' "$1" >&4; wait-for "grep -qx B_$1 /tmp/b.out" --timeout 20; }
  hstop() {
    exec 3>&- 2>/dev/null || true
    exec 4>&- 2>/dev/null || true
    docker exec -u postgres "$CID" psql -q -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name in ('sessA','sessB')" >/dev/null 2>&1 || true
    rm -f /tmp/a.in /tmp/b.in
  }
  HS
  : > /tmp/evidence.jsonl
checks:
  - name: "a non-repeatable read was captured: the two reads differ"
    run: assert-evidence nrr --where differ=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the first read saw the original value"
    run: assert-evidence nrr --where first=100 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the second read saw the committed change"
    run: assert-evidence nrr --where second=150 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  source /tmp/harness.sh
  hstart
  a t1 "BEGIN;"
  a t2 "SELECT 'R1='||balance FROM acct WHERE id=1;"
  b t3 "UPDATE acct SET balance = 150 WHERE id = 1;"
  a t4 "SELECT 'R2='||balance FROM acct WHERE id=1;"
  a t5 "COMMIT;"
  r1=$(grep '^R1=' /tmp/a.out | tail -1 | cut -d= -f2)
  r2=$(grep '^R2=' /tmp/a.out | tail -1 | cut -d= -f2)
  [ "$r1" != "$r2" ] && cap nrr first="$r1" second="$r2" differ=true || cap nrr first="$r1" second="$r2" differ=false
  hstop
```
