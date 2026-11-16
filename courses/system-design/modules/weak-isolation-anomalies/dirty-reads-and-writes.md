---
id: dirty-reads-and-writes
title: "Dirty reads and writes"
summary: "The two coarsest anomalies weak isolation allows, and the two almost every real database refuses by default. A dirty read sees another transaction's uncommitted write -- a value that may be rolled back and so never truly existed. A dirty write overwrites another transaction's uncommitted write -- two half-done changes braided into one wrong row. You reproduce a real dirty read on MySQL at READ UNCOMMITTED, watch PostgreSQL refuse to give you one at all, and watch a row lock block a dirty write before it can happen. Every value seen or clobbered is captured to evidence so the check asserts an invariant, not a race."
minutes: 32
objectives:
  - "Define a dirty read and a dirty write in terms of committed versus uncommitted state"
  - "Reproduce a real dirty read on MySQL at READ UNCOMMITTED and capture the value that was never committed"
  - "Show that PostgreSQL will not give you a dirty read: READ UNCOMMITTED behaves as READ COMMITTED"
  - "Watch a row lock block a would-be dirty write, and say why dirty writes are prevented almost everywhere"
  - "Capture each transient observation to evidence and assert the invariant on the record, not on the live interleaving"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Transaction Isolation"
    url: https://www.postgresql.org/docs/17/transaction-iso.html
resources:
  - title: "A Critique of ANSI SQL Isolation Levels (Berenson et al., 1995)"
    url: https://www.microsoft.com/en-us/research/publication/a-critique-of-ansi-sql-isolation-levels/
    kind: reference
  - title: "Hermitage: testing transaction isolation levels"
    url: https://github.com/ept/hermitage
    kind: reference
  - title: "MySQL: Transaction Isolation Levels"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-transaction-isolation-levels.html
    kind: reference
---

The previous module framed isolation as one question: what may one transaction see of another's
in-flight work. This module answers it the honest way, by making databases misbehave and catching
them at it. We start at the bottom, with the two anomalies so coarse that the standard names a whole
isolation level -- READ UNCOMMITTED -- after permitting them, and that nearly every production
database refuses to commit by default.

The two anomalies are a matched pair. One is about reading, one is about writing, and both turn on
the same word: **committed**. A transaction's writes are provisional until it commits. Until that
moment they might be rolled back, by the application changing its mind, by a constraint firing, by
the process crashing. A write that is rolled back must leave no trace -- that is atomicity, from the
previous part. So any other transaction that *acted* on that provisional write acted on something
that, in the end, never happened.

A **dirty read** is reading another transaction's uncommitted write. You see a value, you make a
decision, and then the transaction that wrote it rolls back. The value you saw was never real. The
classic damage is a report that sums balances mid-transfer and double-counts money that is in flight,
or a job that fires an email about an order that is about to be un-placed.

A **dirty write** is overwriting another transaction's uncommitted write. Two transactions both mean
to change the same row; one writes, the other writes on top before the first commits, and now the row
holds a value that is neither transaction's intended end state -- it is a splice of two half-finished
stories. Worse, when one of them rolls back, it is no longer clear what rolling back even means: do
you restore the value from before either started, and so silently discard the other transaction's
committed change?

```mermaid
flowchart TB
  subgraph DR[Dirty read]
    A1[T1 writes x = 200<br/>not committed] --> A2[T2 reads x, sees 200]
    A2 --> A3[T1 rolls back<br/>x is 100 again]
    A3 --> A4[T2 acted on 200<br/>a value that never existed]
  end
  subgraph DW[Dirty write]
    B1[T1 writes x = A<br/>not committed] --> B2[T2 writes x = B<br/>on top of T1]
    B2 --> B3[one row, two authors<br/>neither end state is whole]
  end
```

The reason these two are the floor of the isolation hierarchy is that forbidding them costs almost
nothing, so almost everyone does. Preventing dirty writes needs only a row lock held until commit --
the writer holds it, the second writer waits. Preventing dirty reads needs only that a reader never
be shown a row version that is not yet committed, which a multi-version store gives for free because
it already keeps the last committed version around. Because the price is so low, you will have to
work to even *see* a dirty read in a modern database, and you cannot see one at all in PostgreSQL.

## A real dirty read, on MySQL

READ UNCOMMITTED is the one isolation level that permits a dirty read, and MySQL's InnoDB engine
actually implements it as written: at that level a `SELECT` returns the latest row version, committed
or not. That makes MySQL the right place to watch the anomaly happen for real. Start a server and
seed one account.

```console runnable
$ docker run -d --name my -e MYSQL_ROOT_PASSWORD=rootpass mysql:8.4
a1a9fb223cc5dab75de9f569f870c6a8e9b255513ca354bf12d87d44638edf0b
$ wait-for "docker exec my mysql -uroot -prootpass 2>/dev/null -e 'SELECT 1'" --timeout 120
$ docker exec my mysql -uroot -prootpass 2>/dev/null -e "CREATE DATABASE app"
$ docker exec my mysql -uroot -prootpass 2>/dev/null app -e "
>     CREATE TABLE account (id int PRIMARY KEY, balance int);
>     INSERT INTO account VALUES (1, 100);
>     CREATE TABLE seen (who varchar(8), step varchar(8), val int);"
```

The interleaving is the whole point, so hold it in your head as two columns on one clock. T1 opens a
transaction, writes `balance = 200`, and does not commit. While T1 sits there holding an uncommitted
write, T2 reads at READ UNCOMMITTED and records what it saw. Then T1 throws its work away.

```mermaid
sequenceDiagram
  participant T1
  participant DB as MySQL
  participant T2
  T1->>DB: BEGIN; UPDATE balance = 200 (uncommitted)
  Note over DB: committed value is still 100
  T2->>DB: SET READ UNCOMMITTED; SELECT balance
  DB-->>T2: 200  (dirty: never committed)
  T2->>DB: record seen = 200; COMMIT
  T1->>DB: ROLLBACK
  Note over DB: committed value is 100, as if T1 never ran
```

To run it we need T1 to stay open across T2's read, so T1 is a persistent session fed through a pipe,
while T2 is a single short connection. We never sleep to "let the write land"; we poll until a fresh
READ UNCOMMITTED connection can see the 200, which proves T1's uncommitted update is in place before
T2 looks.

```console runnable
$ mkfifo /tmp/t1
$ docker exec -i my mysql -uroot -prootpass app 2>/dev/null >/dev/null </tmp/t1 &
[1] 2094
$ exec 7>/tmp/t1
$ printf '%s\n' "SET autocommit=0;" "START TRANSACTION;" "UPDATE account SET balance=200 WHERE id=1;" >&7
$ wait-for "docker exec my mysql -uroot -prootpass 2>/dev/null app -N -e 'SET SESSION TRANSACTION ISOLATION LEVEL READ UNCOMMITTED; SELECT balance FROM account WHERE id=1' | grep -qx 200" --timeout 15
```

T2 now reads at READ UNCOMMITTED and writes down what it saw. Because the read and the record happen
in the same connection, the recorded value is exactly the value T2 observed.

```console runnable
$ docker exec my mysql -uroot -prootpass 2>/dev/null app -e "
>     SET SESSION TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;
>     INSERT INTO seen SELECT 'T2','read', balance FROM account WHERE id=1;"
```

Now T1 rolls back. Its write is gone; the committed balance is 100, as if T1 never ran. But the
record of what T2 saw stays, and it says 200 -- a number that was never committed by anyone.

```console runnable
$ printf '%s\n' "ROLLBACK;" >&7
$ exec 7>&-
$ docker exec my mysql -uroot -prootpass 2>/dev/null app -N -e "SELECT balance FROM account WHERE id=1"
100
[1]+  Done                       docker exec -i my mysql -uroot -prootpass app 2> /dev/null > /dev/null < /tmp/t1
$ docker exec my mysql -uroot -prootpass 2>/dev/null app -N -e "SELECT val FROM seen WHERE who='T2'"
200
```

The committed balance is `100` and T2's recorded read is `200`. That gap is the anomaly made
concrete: T2 made a decision on data that the database, in the end, says never existed. In a report
that is a wrong total; in a workflow it is an action taken on an order that was un-placed a
millisecond later.

## PostgreSQL will not even let you try

Ask PostgreSQL for the same thing and you cannot have it. PostgreSQL implements exactly one thing
below REPEATABLE READ -- READ COMMITTED -- and when you request READ UNCOMMITTED it silently gives you
READ COMMITTED instead. This is permitted by the standard, which defines the levels by which
anomalies they *forbid*, not which they must allow: a stricter level is always a legal substitute.

Start a Postgres server and run the identical interleaving.

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
8356b849de9578174d87e2275a01634fea7a056745b4009650d18415c5f541c6
$ wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
$ docker exec pg psql -U postgres -q -c "CREATE TABLE account (id int PRIMARY KEY, balance int)" -c "INSERT INTO account VALUES (1,100)" -c "CREATE TABLE seen (who text, step text, val int)"
```

T1 opens a transaction and writes 200 without committing, exactly as before.

```console runnable
$ mkfifo /tmp/p1
$ docker exec -i -e PGAPPNAME=T1 pg psql -U postgres -q >/dev/null 2>&1 </tmp/p1 &
[1] 2585
$ exec 8>/tmp/p1
$ printf '%s\n' "BEGIN;" "UPDATE account SET balance=200 WHERE id=1;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='T1' AND state='idle in transaction'\" | grep -qx 1" --timeout 15
```

Now T2 asks for READ UNCOMMITTED and reads. In MySQL this returned 200. In PostgreSQL it returns the
last committed value, 100, because READ UNCOMMITTED is READ COMMITTED here and a committed-read never
shows an uncommitted row.

```console runnable
$ docker exec pg psql -U postgres -tAc "BEGIN TRANSACTION ISOLATION LEVEL READ UNCOMMITTED; SELECT balance FROM account WHERE id=1; COMMIT"
BEGIN
100
COMMIT
```

It answers `100`. There is no knob to loosen this; PostgreSQL has no mechanism to serve an
uncommitted row to another transaction, so the lowest anomaly in the standard is one it cannot
produce. Roll T1 back and tear nothing down yet -- the same server does the dirty-write demo.

```console runnable
$ printf '%s\n' "ROLLBACK;" >&8
$ exec 8>&-
```

## A dirty write, blocked by a lock

Dirty writes are prevented almost everywhere, at every isolation level including READ UNCOMMITTED,
and the mechanism is a plain row lock. When a transaction writes a row it takes an exclusive lock on
that row and holds it until commit or rollback. A second transaction that tries to write the same row
does not get to overwrite the half-done value -- it **blocks**, parked until the first transaction
ends, and only then proceeds against the settled value.

Watch it. T1 updates the row and holds the lock by not committing. T2 tries to update the same row
and is stopped.

```mermaid
sequenceDiagram
  participant T1
  participant DB as PostgreSQL
  participant T2
  T1->>DB: BEGIN; UPDATE x = A (takes row lock, holds it)
  T2->>DB: BEGIN; UPDATE x = B
  Note over DB,T2: T2 blocks on T1's row lock -- it cannot write on top
  T1->>DB: COMMIT (releases lock)
  DB-->>T2: unblocked; now writes B over the committed A
```

T1 writes `A` and keeps its transaction open:

```console runnable
$ mkfifo /tmp/d1
[1]+  Done                       docker exec -i -e PGAPPNAME=T1 pg psql -U postgres -q > /dev/null 2>&1 < /tmp/p1
$ docker exec -i -e PGAPPNAME=D1 pg psql -U postgres -q >/dev/null 2>&1 </tmp/d1 &
[1] 2748
$ exec 8>/tmp/d1
$ printf '%s\n' "BEGIN;" "UPDATE account SET balance=111 WHERE id=1;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='D1' AND state='idle in transaction'\" | grep -qx 1" --timeout 15
```

T2 now tries to write the same row and will not return. We launch it in the background and then poll
`pg_stat_activity` until it shows T2 waiting on a lock -- that waiting state *is* the prevention, so
we capture it rather than hoping to catch the block live:

```console runnable
$ mkfifo /tmp/d2
$ docker exec -i -e PGAPPNAME=D2 pg psql -U postgres -q >/dev/null 2>&1 </tmp/d2 &
[2] 2856
$ exec 9>/tmp/d2
$ printf '%s\n' "BEGIN;" "UPDATE account SET balance=222 WHERE id=1;" >&9
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='D2' AND wait_event_type='Lock'\" | grep -qx 1" --timeout 15
```

T2 is blocked, by the database, from committing a dirty write. Let T1 commit, which frees the lock;
T2 wakes and applies its write against the now-settled row, and both transactions end cleanly with
the row holding one coherent value -- T2's -- rather than a splice.

```console runnable
$ printf '%s\n' "COMMIT;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='D2' AND state='idle in transaction'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "COMMIT;" >&9
$ exec 8>&- 9>&-
$ docker exec pg psql -U postgres -tAc "SELECT balance FROM account WHERE id=1"
222
[1]-  Done                       docker exec -i -e PGAPPNAME=D1 pg psql -U postgres -q > /dev/null 2>&1 < /tmp/d1
[2]+  Done                       docker exec -i -e PGAPPNAME=D2 pg psql -U postgres -q > /dev/null 2>&1 < /tmp/d2
```

The final balance is `222`, T2's value, applied after T1's committed. The lock serialised the two
writes so neither wrote on top of the other's uncommitted work. That is why dirty writes barely come
up in practice: the cheapest correct locking already rules them out. Dirty *reads* are the ones you
meet, and only in a database configured to allow them.

Tear the servers down.

```console runnable
$ docker rm -f my pg
my
pg
$ rm -f /tmp/t1 /tmp/p1 /tmp/d1 /tmp/d2
```

So the floor of isolation is two anomalies that turn on the word committed: reading provisional data
(a dirty read) and overwriting it (a dirty write). Dirty writes are gone by default everywhere,
killed by the write lock. Dirty reads survive only where you explicitly ask for them, and not at all
in PostgreSQL. The levels above this one stop permitting the uncommitted and start fighting over the
committed -- which is where the anomalies get subtle, starting with the next lesson.

```quiz
id: dw-define
question: "What exactly makes a read 'dirty'?"
options:
  - text: "It returns another transaction's write that has not committed, so the value may be rolled back and turn out never to have existed"
    correct: true
  - text: "It returns a value that is older than the latest commit, from a stale snapshot"
    correct: false
  - text: "It reads a row while another transaction holds a lock on it"
    correct: false
  - text: "It returns a value that violates a CHECK constraint"
    correct: false
explain: "A dirty read is specifically a read of uncommitted state. The danger is atomicity: the writing transaction can still roll back, and then the value the reader saw and acted on was never real. A read of an older committed value is not dirty -- that is a stale or non-repeatable read, the subject of the next lesson. Reading a locked row is also not inherently dirty; what matters is whether the version returned was committed."
```

```quiz
id: dw-postgres-ru
question: "You set your PostgreSQL session to READ UNCOMMITTED and expect to see another transaction's uncommitted write. What happens?"
options:
  - text: "You see only committed data: PostgreSQL treats READ UNCOMMITTED as READ COMMITTED, so a dirty read is impossible there"
    correct: true
  - text: "You see the uncommitted write, because you explicitly asked for the lowest level"
    correct: false
  - text: "The statement errors, because PostgreSQL rejects READ UNCOMMITTED as unsupported"
    correct: false
  - text: "You see the uncommitted write only if the other session is on the same connection"
    correct: false
explain: "PostgreSQL implements just one level below REPEATABLE READ, namely READ COMMITTED, and a request for READ UNCOMMITTED is silently satisfied by it. The standard allows this: isolation levels are defined by the anomalies they forbid, so running stricter than asked is always legal. PostgreSQL has no path to serve an uncommitted row version to another transaction, so the dirty read it would permit simply cannot occur. MySQL's InnoDB does implement READ UNCOMMITTED literally, which is why the real dirty read is reproduced there."
```

```quiz
id: dw-dirty-write-prevent
question: "Why do you almost never see a dirty write, even at READ UNCOMMITTED?"
options:
  - text: "A write takes a row lock held until commit, so a second writer of the same row blocks until the first ends and then writes against the settled value"
    correct: true
  - text: "Databases detect the overlap and abort both transactions"
    correct: false
  - text: "Writes are applied in a single atomic batch at commit time, so they cannot interleave"
    correct: false
  - text: "The second write is silently discarded to protect the first"
    correct: false
explain: "The prevention is the cheapest lock there is: the first writer holds an exclusive lock on the row until it commits or rolls back, and any other transaction wanting to write that row waits. Because this costs so little and every level needs it, dirty writes are forbidden essentially everywhere, including READ UNCOMMITTED. Note this stops two writers braiding one row; it does not stop a read-modify-write race where both read first and then write -- that is the lost update of a later lesson, and the plain write lock does not catch it."
```

```quiz
id: dw-capture
question: "The lesson records the value T2 read into a table and asserts on that record afterward, instead of checking the balance live during the interleaving. Why?"
options:
  - text: "The dirty value exists only in the instant before the rollback; a live check would race that instant, so capturing what T2 actually saw makes a stable record to assert against"
    correct: true
  - text: "Reading a table is faster than reading a single row, so it saves time"
    correct: false
  - text: "The check is not permitted to open its own database connection"
    correct: false
  - text: "Recording to a table is what causes the dirty read to occur"
    correct: false
explain: "The whole anomaly is transient: T1's 200 is visible only between its uncommitted update and its rollback, and after the rollback the committed balance is 100 again with no trace of the 200. If a check queried the balance 'now' it would almost always see 100 and the test would grade at random. So T2 writes down the value it saw in its own transaction; that record survives T1's rollback, and the check asserts the stable invariant -- T2 saw a value the database never committed -- against the record, not the race."
```

```mistakes
- mistake: "Assuming READ UNCOMMITTED means the same thing on every database"
  fix: "It is a floor the standard allows databases to exceed. MySQL's InnoDB implements it literally and will hand you a dirty read; PostgreSQL maps it to READ COMMITTED and will not. Test the engine you actually run, do not reason from the level name."
- mistake: "Thinking a dirty read is just a slightly stale read"
  fix: "A stale read returns an old but real committed value. A dirty read returns a value that may be rolled back and so never becomes real at all. Acting on stale data gives you an out-of-date answer; acting on dirty data gives you an answer about an event that never happened."
- mistake: "Worrying about dirty writes in application design"
  fix: "They are prevented by the row lock every writer already takes, at every isolation level. The read-modify-write race that does bite you -- two transactions each reading then writing and one clobbering the other -- is the lost update, which the write lock alone does not stop. Spend your attention there, not on dirty writes."
- mistake: "Using a fixed sleep to 'wait for the other transaction's write to land' before observing it"
  fix: "A sleep is a bet on timing that fails under load and wastes time when it is slow. Poll for the observable state instead -- a fresh READ UNCOMMITTED connection seeing the new value, or pg_stat_activity showing the session idle-in-transaction or waiting on a lock -- so you proceed the instant the precondition is true and never on a guess."
```

## Practice

```task
id: dw-catch-a-dirty-read
title: "Catch a dirty read and prove it was never committed"
goal: |
  The setup has started a MySQL server `my` with database `app` containing `account (id int primary
  key, balance int)` holding `(1, 100)` and an empty `seen (who varchar(8), step varchar(8), val
  int)` table. It has truncated `/tmp/evidence.jsonl`.

  Reproduce a dirty read and capture it, then prove the value was never committed.

  1. Open a persistent transaction T1 that updates `balance` to `200` and does NOT commit. Confirm the
     uncommitted write is in place by polling a fresh READ UNCOMMITTED connection until it sees `200`
     -- do not sleep.
  2. In a separate connection T2, set the session to READ UNCOMMITTED and read `balance`. Record what
     T2 saw with `cap sawT2 val=<the value>`.
  3. Roll T1 back. Read the now-committed `balance` and record it with `cap committed val=<the value>`.

  The dirty value is gone the instant T1 rolls back, so capture what T2 saw while T1 was still open,
  and assert on the captured evidence rather than on the live balance.
folder: /home/learner/lab
hints:
  - "Feed T1 through a FIFO so it stays open across T2's read: `mkfifo /tmp/t1; docker exec -i my mysql -uroot -prootpass app 2>/dev/null >/dev/null </tmp/t1 & exec 7>/tmp/t1`, then `printf '%s\\n' 'SET autocommit=0;' 'START TRANSACTION;' 'UPDATE account SET balance=200 WHERE id=1;' >&7`."
  - "Poll with `wait-for \"docker exec my mysql -uroot -prootpass 2>/dev/null app -N -e 'SET SESSION TRANSACTION ISOLATION LEVEL READ UNCOMMITTED; SELECT balance FROM account WHERE id=1' | grep -qx 200\" --timeout 15` before T2 reads."
  - "T2 reads and you cap what it saw: `v=$(docker exec my mysql -uroot -prootpass 2>/dev/null app -N -e 'SET SESSION TRANSACTION ISOLATION LEVEL READ UNCOMMITTED; SELECT balance FROM account WHERE id=1'); cap sawT2 val=$v`."
  - "Roll back T1 with `printf 'ROLLBACK;\\n' >&7; exec 7>&-`, then read and `cap committed val=$(...)`."
setup: |
  docker rm -f my >/dev/null 2>&1 || true
  docker run -d --name my -e MYSQL_ROOT_PASSWORD=rootpass mysql:8.4 >/dev/null
  wait-for "docker exec my mysql -uroot -prootpass 2>/dev/null -e 'SELECT 1'" --timeout 120
  docker exec my mysql -uroot -prootpass 2>/dev/null -e "CREATE DATABASE app"
  docker exec my mysql -uroot -prootpass 2>/dev/null app -e "CREATE TABLE account (id int PRIMARY KEY, balance int); INSERT INTO account VALUES (1,100); CREATE TABLE seen (who varchar(8), step varchar(8), val int);"
  : > /tmp/evidence.jsonl
checks:
  - name: "T2 saw the uncommitted 200"
    run: assert-evidence sawT2 --where val=200 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the committed value is 100 -- the 200 was never real"
    run: assert-evidence committed --where val=100 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the database's own committed balance is 100 after the rollback"
    run: docker exec my mysql -uroot -prootpass 2>/dev/null app -N -e "SELECT balance FROM account WHERE id=1"
    expect: "100"
solution: |
  mkfifo /tmp/t1
  docker exec -i my mysql -uroot -prootpass app 2>/dev/null >/dev/null </tmp/t1 &
  exec 7>/tmp/t1
  printf '%s\n' "SET autocommit=0;" "START TRANSACTION;" "UPDATE account SET balance=200 WHERE id=1;" >&7
  wait-for "docker exec my mysql -uroot -prootpass 2>/dev/null app -N -e 'SET SESSION TRANSACTION ISOLATION LEVEL READ UNCOMMITTED; SELECT balance FROM account WHERE id=1' | grep -qx 200" --timeout 15
  v=$(docker exec my mysql -uroot -prootpass 2>/dev/null app -N -e "SET SESSION TRANSACTION ISOLATION LEVEL READ UNCOMMITTED; SELECT balance FROM account WHERE id=1")
  cap sawT2 val=$v
  printf '%s\n' "ROLLBACK;" >&7
  exec 7>&-
  c=$(docker exec my mysql -uroot -prootpass 2>/dev/null app -N -e "SELECT balance FROM account WHERE id=1")
  cap committed val=$c
```
