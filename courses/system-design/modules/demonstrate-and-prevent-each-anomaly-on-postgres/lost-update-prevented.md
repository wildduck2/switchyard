---
id: lost-update-prevented
title: "A lost update, prevented"
summary: "A lost update is the anomaly every counter, balance and inventory column is exposed to: two transactions each read a value, each add to it, each write it back, and one of the two increments silently vanishes. This lesson reproduces it on Postgres with the two-session harness under READ COMMITTED, then prevents it three ways and shows what each costs -- a pessimistic SELECT FOR UPDATE that makes the second transaction wait, a move up to REPEATABLE READ that lets both run and aborts the loser with a serialization error you must retry, and the one-statement atomic update that sidesteps the whole race. You capture the wrong answer and then the right one as evidence."
minutes: 32
objectives:
  - "Define a lost update as two read-modify-write cycles where one write overwrites the other"
  - "Reproduce a lost update on Postgres under READ COMMITTED and capture the increment that vanished"
  - "Prevent it with SELECT FOR UPDATE and explain the lock that makes the second transaction wait"
  - "Prevent it by moving to REPEATABLE READ and handle the serialization failure with a retry"
  - "Show why a single atomic UPDATE avoids the race entirely, and when you cannot use one"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Transaction Isolation"
    url: https://www.postgresql.org/docs/17/transaction-iso.html
resources:
  - title: "PostgreSQL: Explicit Locking (SELECT FOR UPDATE)"
    url: https://www.postgresql.org/docs/17/explicit-locking.html
    kind: reference
  - title: "PostgreSQL: error codes (class 40 -- serialization failure)"
    url: https://www.postgresql.org/docs/17/errcodes-appendix.html
    kind: reference
---

A **lost update** is the anomaly that hides inside the most ordinary code you will ever write:
read a value, change it, write it back. A counter incremented, a balance debited, a stock level
decremented, a set of tags merged and saved. Every one of those is a read-modify-write cycle, and when
two of them run against the same row at once, the database can let one of the two writes overwrite the
other so that one update is simply gone -- no error, no warning, just a number that is wrong by exactly
one operation.

The shape is always the same. Two transactions read the same starting value, say a balance of 100.
Each adds one in application code -- so each computes 101. Each writes 101 back. The row ends at 101.
But two increments happened; the honest answer is 102. One update was lost, and it was lost precisely
because each transaction decided what to write based on a value that was already stale by the time it
wrote.

```mermaid
sequenceDiagram
  participant A as session A
  participant DB as row (balance)
  participant B as session B
  Note over DB: balance = 100
  A->>DB: read balance -> 100
  B->>DB: read balance -> 100
  A->>DB: write 100 + 1 = 101
  B->>DB: write 100 + 1 = 101
  Note over DB: balance = 101 (should be 102)<br/>B's read was stale; one increment lost
```

## Reproduce it

Stand up Postgres, seed a one-row balance, and write the harness from the previous lesson to disk:

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
0366dc6f2143e125719ed3cfc8e5eb66cf781dead0b89ce4d95d3b4770628511
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
$ docker exec -u postgres pg psql -q -c "CREATE TABLE acct (id int PRIMARY KEY, balance int NOT NULL)"
$ docker exec -u postgres pg psql -q -c "INSERT INTO acct VALUES (1, 100)"
```

```console runnable
$ cat > /tmp/harness.sh <<'HS'
CID=${CID:-pg}
set +m  # quiet job control: no async [N] pid / Done lines to race the capture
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
  exec 3>&- || true
  exec 4>&- || true
  docker exec -u postgres "$CID" psql -q -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name in ('sessA','sessB')" >/dev/null 2>&1 || true
  rm -f /tmp/a.in /tmp/b.in
}
HS
$ source /tmp/harness.sh
```

Now run two read-modify-writes that overlap. Both sessions begin, both read 100, then A writes its
computed 101 and commits. B's write of its own computed 101 cannot proceed while A holds the row's lock,
so it blocks; we catch it blocked, let A commit, and B's write then lands on top:

```console runnable
$ hstart
[1] 3453
[2] 3454
$ a t1 "BEGIN;"
$ b t1 "BEGIN;"
$ a t2 "SELECT 'A='||balance FROM acct WHERE id=1;"
$ b t2 "SELECT 'B='||balance FROM acct WHERE id=1;"
$ a t3 "UPDATE acct SET balance = 101 WHERE id = 1;"
$ b_block "UPDATE acct SET balance = 101 WHERE id = 1;"
$ a t4 "COMMIT;"
$ b_sync t5
$ b t6 "COMMIT;"
```

Both transactions committed, with no error. Each wrote 101, the value it computed from the 100 it read.
Read the final balance and capture the loss:

```console runnable
$ final=$(docker exec -u postgres pg psql -tAc "SELECT balance FROM acct WHERE id=1")
$ [ "$final" = "101" ] && cap lost final="$final" expected=102 lost=true || cap lost final="$final" lost=false
$ assert-evidence lost --where lost=true >/dev/null && echo CONFIRMED
CONFIRMED
$ hstop
```

The balance is 101. Two increments went in and one came out. Notice what did *not* happen: there was no
deadlock, no error, no refusal. READ COMMITTED behaved exactly as specified -- B's write waited for A's
lock, then proceeded against the latest committed row -- and the anomaly slipped through anyway, because
B had already decided to write 101 back when it read 100. The isolation level was not violated; it
simply does not promise to catch this.

## Prevention 1: make the second transaction wait, with SELECT FOR UPDATE

The cheapest fix keeps READ COMMITTED and changes one word in the read. `SELECT ... FOR UPDATE` takes a
row-level lock at read time, so the second transaction cannot even *read* the row until the first has
committed -- and when it finally reads, it reads the fresh value and computes from that. The race is
closed because the read and the write are now one locked unit.

Reset the balance and run it again, this time locking on read:

```console runnable
$ docker exec -u postgres pg psql -q -c "UPDATE acct SET balance = 100 WHERE id = 1"
$ hstart
[1] 3884
[2] 3885
$ a t1 "BEGIN;"
$ b t1 "BEGIN;"
$ a t2 "SELECT 'A='||balance FROM acct WHERE id=1 FOR UPDATE;"
$ b_block "SELECT balance FROM acct WHERE id=1 FOR UPDATE;"
$ a t3 "UPDATE acct SET balance = 101 WHERE id = 1;"
$ a t4 "COMMIT;"
$ b_sync t5
$ b t6 "SELECT 'B='||balance FROM acct WHERE id=1;"
$ b t7 "UPDATE acct SET balance = 102 WHERE id = 1;"
$ b t8 "COMMIT;"
```

B's `SELECT ... FOR UPDATE` blocked until A committed; when it unblocked it returned 101, not the stale
100, because `FOR UPDATE` under READ COMMITTED re-reads the latest committed version of the locked row.
B then computed 102 and wrote it. Capture the result:

```console runnable
$ final=$(docker exec -u postgres pg psql -tAc "SELECT balance FROM acct WHERE id=1")
$ [ "$final" = "102" ] && cap forupdate final="$final" correct=true || cap forupdate final="$final" correct=false
$ assert-evidence forupdate --where correct=true >/dev/null && echo CONFIRMED
CONFIRMED
$ hstop
```

102, the honest answer. The cost is contention: the second transaction waited for the first, so under
heavy concurrency on a hot row, `FOR UPDATE` serialises the read-modify-writes into a queue. That is
exactly the right trade when correctness on that row matters more than throughput, which for a balance
it does.

## Prevention 2: move up to REPEATABLE READ, and retry the abort

The other route keeps the code optimistic and raises the isolation level. Under `REPEATABLE READ`,
Postgres gives each transaction a snapshot frozen at its first statement, and -- crucially for lost
updates -- it detects when a transaction tries to update a row that another transaction has changed and
committed since that snapshot was taken. Rather than silently overwrite, it **aborts** the second
transaction with a serialization failure, SQLSTATE `40001`. Your job becomes catching that error and
retrying the whole transaction, which on retry reads the now-current value.

Reset and run it under REPEATABLE READ:

```console runnable
$ docker exec -u postgres pg psql -q -c "UPDATE acct SET balance = 100 WHERE id = 1"
$ hstart
[1] 4293
[2] 4294
$ a t1 "BEGIN ISOLATION LEVEL REPEATABLE READ;"
$ b t1 "BEGIN ISOLATION LEVEL REPEATABLE READ;"
$ a t2 "SELECT 'A='||balance FROM acct WHERE id=1;"
$ b t2 "SELECT 'B='||balance FROM acct WHERE id=1;"
$ a t3 "UPDATE acct SET balance = 101 WHERE id = 1;"
$ b_block "UPDATE acct SET balance = 101 WHERE id = 1;"
$ a t4 "COMMIT;"
$ b_sync t5
```

When A committed, B's blocked `UPDATE` did not succeed -- it failed. B's output log now holds the
serialization error. Capture that it fired, then do what a correct application does: roll back and retry
the transaction, which this time reads 101 and writes 102:

```console runnable
$ grep -q "could not serialize access" /tmp/b.out && cap rr serialization_error=true || cap rr serialization_error=false
$ b t6 "ROLLBACK;"
$ b t7 "BEGIN ISOLATION LEVEL REPEATABLE READ;"
$ b t8 "SELECT 'B2='||balance FROM acct WHERE id=1;"
$ b t9 "UPDATE acct SET balance = 102 WHERE id = 1;"
$ b t10 "COMMIT;"
$ final=$(docker exec -u postgres pg psql -tAc "SELECT balance FROM acct WHERE id=1")
$ cap rr final="$final"
$ assert-evidence rr --where serialization_error=true >/dev/null && assert-evidence rr --where final=102 >/dev/null && echo CONFIRMED
CONFIRMED
$ hstop
```

The error message is `ERROR: could not serialize access due to concurrent update`. That is not a bug --
it is the mechanism. REPEATABLE READ promises not to let a lost update happen, and the only way it can
keep that promise without blocking is to abort the transaction whose write would have been lost and make
you run it again. The trade is the mirror image of `FOR UPDATE`: no transaction waits, but a losing
transaction does its work twice, so under high contention you pay in retries instead of in lock queues.
This is the same optimistic-versus-pessimistic choice the two-phase-locking and serializable-snapshot
lessons framed, now on your own table. Any application that uses REPEATABLE READ or higher **must** wrap
its transactions in a retry loop on `40001`, or the abort becomes a user-visible error instead of an
invisible retry.

## The fix that needs no harness at all

Both preventions above exist because the read and the write were separate steps with a gap between them.
Close the gap and the race cannot form. A single atomic statement that reads and writes in one shot --
`UPDATE acct SET balance = balance + 1 WHERE id = 1` -- never has a stale value to write, because the
database evaluates `balance + 1` against the row at the instant it writes, under the row lock it already
holds. Two of these running at once simply queue on the row lock and each adds one, giving 102 every
time, even at READ COMMITTED:

```console runnable
$ docker exec -u postgres pg psql -q -c "UPDATE acct SET balance = 100 WHERE id = 1"
$ docker exec -u postgres pg psql -q -c "UPDATE acct SET balance = balance + 1 WHERE id = 1" &
[1] 4761
$ docker exec -u postgres pg psql -q -c "UPDATE acct SET balance = balance + 1 WHERE id = 1" &
[2] 4799
$ wait
$ docker exec -u postgres pg psql -tAc "SELECT balance FROM acct WHERE id=1"
102
```

That is the first thing to reach for: if the update can be expressed as one statement that computes from
the current row, do that and the whole anomaly disappears. You need `FOR UPDATE` or a higher isolation
level only when the decision cannot be squeezed into one statement -- when the new value depends on a
computation in application code, on another table, or on a round trip to something outside the database.
Those are common enough that both tools earn their place, but reach for the atomic update first.

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: lu-what-is
question: "What exactly is a lost update?"
options:
  - text: "Two transactions each read the same value, each compute a new value from it, and each write back; one write overwrites the other, so one of the two changes is silently gone"
    correct: true
  - text: "A transaction's write is rejected by the database because another transaction holds a lock"
    correct: false
  - text: "A committed write is lost when the server crashes before it reaches disk"
    correct: false
  - text: "A transaction reads a value that another transaction has written but not yet committed"
    correct: false
explain: "A lost update is a read-modify-write collision. Both transactions read the same starting value, both decide what to write based on that now-stale value, and the later write lands on top of the earlier one, so one increment or edit vanishes with no error. It is distinct from a crash-durability loss (that is the D in ACID) and from a dirty read (reading uncommitted data). It is the anomaly behind every racy counter, balance and inventory column, and READ COMMITTED does not prevent it."
```

```quiz
id: lu-why-rc-allows
question: "Under READ COMMITTED, the second UPDATE blocked on a row lock and then proceeded, yet the update was still lost. Why didn't the blocking save it?"
options:
  - text: "The second transaction had already read 100 and decided to write a literal 101; blocking only delayed that write, it did not make the transaction reconsider the value it computed from the stale read"
    correct: true
  - text: "READ COMMITTED does not take any row locks, so nothing actually blocked"
    correct: false
  - text: "The block caused a deadlock that silently rolled back the first transaction"
    correct: false
  - text: "The first transaction's commit was lost, not the second's update"
    correct: false
explain: "Row locks serialise the writes, but the second transaction computed its new value from the value it read before it blocked. When it unblocked it wrote that already-decided literal (101) over the first transaction's 101, so one increment was lost even though the writes were ordered. READ COMMITTED kept its promise -- no dirty read, writes ordered by the lock -- and the anomaly still occurred, because preventing a lost update needs either a lock taken at read time (FOR UPDATE), a conflict check at commit (REPEATABLE READ), or an atomic update that recomputes under the lock."
```

```quiz
id: lu-for-update
question: "How does changing the read to SELECT ... FOR UPDATE prevent the lost update under READ COMMITTED?"
options:
  - text: "It locks the row at read time, so the second transaction cannot read until the first commits; when it finally reads it gets the fresh value and computes the correct result from it"
    correct: true
  - text: "It makes the read return an error if the row is locked, which the application treats as success"
    correct: false
  - text: "It upgrades the whole transaction to SERIALIZABLE automatically"
    correct: false
  - text: "It caches the row so both transactions see the same value and agree on the result"
    correct: false
explain: "FOR UPDATE takes a row-level lock as part of the read, binding the read and the subsequent write into one unit no other transaction can slip between. The second transaction blocks on that lock until the first commits, and because FOR UPDATE under READ COMMITTED re-reads the latest committed version when it unblocks, it sees 101 and computes 102. The cost is contention: the read-modify-writes queue on the row, so a hot row serialises, which is the correct trade when that row's correctness matters more than its throughput."
```

```quiz
id: lu-repeatable-read
question: "Under REPEATABLE READ, the second transaction's UPDATE failed with SQLSTATE 40001 instead of overwriting. What must the application do, and why is this not a bug?"
options:
  - text: "It must catch the serialization failure and retry the whole transaction, which on retry reads the current value; aborting the losing writer is how REPEATABLE READ keeps its promise without blocking"
    correct: true
  - text: "It must lower the isolation level to READ COMMITTED and try again, since 40001 means the level is too high"
    correct: false
  - text: "It must ignore the error, because the write succeeded anyway"
    correct: false
  - text: "Nothing; 40001 is a fatal error that means the database is misconfigured"
    correct: false
explain: "REPEATABLE READ gives each transaction a frozen snapshot and refuses to let it overwrite a row another transaction changed and committed since that snapshot -- it aborts the second writer with could not serialize access due to concurrent update (40001). That abort is the mechanism, not a failure: it is the only way to prevent the lost update without making anyone wait. The contract is that any code at REPEATABLE READ or higher wraps its transactions in a retry loop on 40001, so the abort becomes an invisible retry rather than a user-facing error. The trade versus FOR UPDATE is retries under contention instead of lock queues."
```

```quiz
id: lu-atomic
question: "Why does UPDATE acct SET balance = balance + 1 avoid the lost update even at READ COMMITTED, and when can't you rely on it?"
options:
  - text: "It reads and writes in one statement, computing balance + 1 against the row under the lock it holds, so there is no stale value and no gap to race in; you can't use it when the new value depends on application logic or another system that a single SQL statement can't express"
    correct: true
  - text: "It runs outside any transaction, so isolation levels do not apply to it"
    correct: false
  - text: "It disables row locking, which removes the possibility of a conflict"
    correct: false
  - text: "It always reads the value from a cache, so both transactions compute the same result"
    correct: false
explain: "An atomic read-modify-write has no window between reading and writing: the server evaluates balance + 1 against the current row while holding the row lock, so two of them queue on the lock and each adds one, giving the correct total with no stale read to overwrite. It is the first thing to reach for. You fall back to FOR UPDATE or a higher isolation level only when the new value cannot be written as one statement -- it depends on a computation in application code, a value from another table or row, or a round trip to an external service -- which is common enough that both the pessimistic and optimistic tools still earn their keep."
```

```mistakes
- mistake: "Assuming READ COMMITTED prevents lost updates because it takes row locks"
  fix: "Row locks order the writes but do not make a transaction reconsider a value it already computed from a stale read, so the later write still overwrites the earlier one. Prevent the lost update explicitly: a single atomic UPDATE, a SELECT FOR UPDATE that locks at read time, or REPEATABLE READ with a retry loop."
- mistake: "Using REPEATABLE READ or SERIALIZABLE without a retry loop"
  fix: "Those levels prevent anomalies by aborting a conflicting transaction with SQLSTATE 40001, not by blocking. Code that does not catch 40001 and retry turns a routine, invisible abort into a user-facing error under any real concurrency. Wrap every transaction in a bounded retry on the serialization-failure class."
- mistake: "Reaching for FOR UPDATE or SERIALIZABLE when a single atomic statement would do"
  fix: "If the new value can be computed from the current row in one statement -- balance = balance + 1, stock = stock - :n -- do that and the race cannot form, with no extra locking or retries. Save FOR UPDATE and higher isolation for when the decision genuinely needs application logic or another round trip between the read and the write."
- mistake: "Treating SELECT FOR UPDATE and REPEATABLE READ as interchangeable"
  fix: "They make opposite trades. FOR UPDATE is pessimistic: the second transaction waits, so contention becomes a lock queue and nobody redoes work. REPEATABLE READ is optimistic: both run, and the loser aborts and retries, so contention becomes retries and wasted work. Pick by whether your hot rows are better served by waiting or by redoing, which the choosing-an-isolation-level lesson makes into a rule."
```

## Practice

```task
id: lu-reproduce-and-prevent
title: "Lose an update, then prevent it with a lock"
goal: |
  The setup has started PostgreSQL in a container named `pg`, seeded `acct (id int primary key, balance
  int not null)` with the row `(1, 100)`, written the harness to `/tmp/harness.sh`, and truncated
  `/tmp/evidence.jsonl`.

  First reproduce a lost update, then prevent it with SELECT FOR UPDATE, capturing both outcomes.

  1. `source /tmp/harness.sh` and `hstart`.
  2. Reproduce the lost update: both sessions BEGIN, both read balance (100), session A writes 101 and
     commits, session B's write of 101 blocks on A's lock then lands, B commits. Read the final balance
     and capture `cap naive final=<v> lost=<true|false>`, true when the balance is 101.
  3. Reset the balance to 100 (`UPDATE acct SET balance = 100 WHERE id = 1`).
  4. Prevent it: both sessions BEGIN, A reads `FOR UPDATE`, B reads the same row `FOR UPDATE` (it
     blocks), A writes 101 and commits, B's read unblocks and returns the fresh value, B writes the
     value plus one and commits. Read the final balance and capture `cap fixed final=<v> correct=<true|false>`,
     true when the balance is 102.
  5. `hstop`.

  Capture each final balance from the row after the interleave; the point is that the first run lands on
  101 (one increment lost) and the second on 102 (both increments kept).
hints:
  - "Fire the blocking write with `b_block \"UPDATE acct SET balance = 101 WHERE id = 1;\"`, then release it by committing A, then resync B with `b_sync <step>`."
  - "For the FOR UPDATE run, B's read is the statement that blocks: `b_block \"SELECT balance FROM acct WHERE id=1 FOR UPDATE;\"`."
  - "After B's FOR UPDATE read unblocks it holds the fresh 101, so B writes 102: `b t \"UPDATE acct SET balance = 102 WHERE id = 1;\"`."
  - "Read the final balance with `docker exec -u postgres pg psql -tAc \"SELECT balance FROM acct WHERE id=1\"` and turn it into the verdict with a simple `[ \"$v\" = \"101\" ]`."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  docker exec -u postgres pg psql -q -c "CREATE TABLE acct (id int PRIMARY KEY, balance int NOT NULL)"
  docker exec -u postgres pg psql -q -c "INSERT INTO acct VALUES (1, 100)"
  cat > /tmp/harness.sh <<'HS'
  CID=${CID:-pg}
  set +m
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
    exec 3>&- || true
    exec 4>&- || true
    docker exec -u postgres "$CID" psql -q -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name in ('sessA','sessB')" >/dev/null 2>&1 || true
    rm -f /tmp/a.in /tmp/b.in
  }
  HS
  : > /tmp/evidence.jsonl
checks:
  - name: "the naive read-modify-write lost an update (final balance 101)"
    run: assert-evidence naive --where lost=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "FOR UPDATE kept both increments (final balance 102)"
    run: assert-evidence fixed --where correct=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the row really holds 102 at the end"
    run: docker exec -u postgres pg psql -tAc "SELECT balance FROM acct WHERE id = 1"
    expect: "102"
    within: 20
solution: |
  source /tmp/harness.sh
  hstart
  a t1 "BEGIN;"
  b t1 "BEGIN;"
  a t2 "SELECT 'A='||balance FROM acct WHERE id=1;"
  b t2 "SELECT 'B='||balance FROM acct WHERE id=1;"
  a t3 "UPDATE acct SET balance = 101 WHERE id = 1;"
  b_block "UPDATE acct SET balance = 101 WHERE id = 1;"
  a t4 "COMMIT;"
  b_sync t5
  b t6 "COMMIT;"
  final=$(docker exec -u postgres pg psql -tAc "SELECT balance FROM acct WHERE id=1")
  [ "$final" = "101" ] && cap naive final="$final" lost=true || cap naive final="$final" lost=false
  hstop
  docker exec -u postgres pg psql -q -c "UPDATE acct SET balance = 100 WHERE id = 1"
  hstart
  a u1 "BEGIN;"
  b u1 "BEGIN;"
  a u2 "SELECT 'A='||balance FROM acct WHERE id=1 FOR UPDATE;"
  b_block "SELECT balance FROM acct WHERE id=1 FOR UPDATE;"
  a u3 "UPDATE acct SET balance = 101 WHERE id = 1;"
  a u4 "COMMIT;"
  b_sync u5
  b u6 "UPDATE acct SET balance = 102 WHERE id = 1;"
  b u7 "COMMIT;"
  final=$(docker exec -u postgres pg psql -tAc "SELECT balance FROM acct WHERE id=1")
  [ "$final" = "102" ] && cap fixed final="$final" correct=true || cap fixed final="$final" correct=false
  hstop
```
