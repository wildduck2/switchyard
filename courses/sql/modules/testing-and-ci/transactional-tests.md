---
id: transactional-tests
title: "Transactional tests"
objective: "Wrap each test in a transaction it rolls back, and name the cases that technique cannot test."
objectives:
  - "Wrap a test in a transaction and roll it back, undoing its writes while the committed fixture survives."
  - "Map a code-under-test BEGIN, COMMIT and ROLLBACK onto savepoints so its transactions nest inside the harness's."
  - "Name the cases a rollback cannot isolate: another connection's view, a commit-time check, and a sequence value."
---

## The lab, and the clean state each test needs

The first two lessons gave each test run a fresh database with a known schema and known data, built from a template and copied. That is one way to get a clean slate: recreate the database. It is thorough, but copying a database for every single test is more than most suites can afford when they have thousands of them. This lesson is the other way, the one most test frameworks use by default, which does not recreate anything: wrap each test in a transaction and roll it back. It is fast, and it works for almost everything, so the lesson is as much about the handful of cases where it does not.

The lab is a single cluster in `/home/learner/tx` on port 6450 with a database `app`, and a driver `tx.py` that reads the port from `CPORT`. The `app` database holds a committed fixture, two authors, Ada and Grace, the kind of shared reference data the previous lesson seeded into the template. Every test in this lesson starts from exactly that committed state, and the question each section answers is what happens to it when a test runs inside a transaction that is never committed.

```console runnable
$ CPORT=6450 python3 tx.py baseline
every test starts from the committed fixture in app:
  authors committed in the template and copied in: 2
  they are ['Ada', 'Grace']
this is the clean state each test must be returned to afterward
```

Two authors, committed, are the clean state. The job of the cleanup, however it is done, is to return the database to exactly this after each test has had its way with it.

## Wrap the test in a transaction

The pattern is simple enough to state in one sentence: open a transaction before the test, run the test inside it, and roll the transaction back when the test ends. Everything the test wrote is undone by the rollback, so the next test starts from the committed state again, and nothing had to be dropped or copied.

```console runnable
$ CPORT=6450 python3 tx.py wrap
wrap the test in a transaction and roll it back:
  authors before the test: 2
  inside the transaction, after the test's insert: 3
  after ROLLBACK: 2
the test ran and saw its writes; the rollback undoes them, no recreate needed
```

Before the test there are two authors. Inside the transaction, after the test inserts a third, the test sees three: a transaction sees its own writes, so the test can insert rows and then assert on them exactly as it would against real data. Then `ROLLBACK`, and the count is two again. The insert never reached the committed database; it lived only inside the transaction, and the rollback threw the whole transaction away. The database is back to its clean state with a single statement.

## The committed fixture survives

Rolling back undoes the test's writes, but it has to leave the committed fixture alone, or the second test would find an empty database. It does, because a rollback undoes only what its own transaction did, and the fixture was committed before the transaction began.

```console runnable
$ CPORT=6450 python3 tx.py survives
the committed fixture survives whatever the test does:
  inside the transaction the test inserted and deleted: 2 authors
  after ROLLBACK the fixture is back: 2
  the row the test deleted is present again: 'Ada'
only the test's own writes roll back; the committed fixture is untouched
```

Inside the transaction the test both inserted a row and deleted Ada, churning the table; the count is still two but it is a different two. After `ROLLBACK` the fixture is back exactly as it was, two authors, and the row the test deleted, Ada, is present again. The delete was part of the rolled-back transaction, so it is undone along with the insert. Only the test's own writes vanish; the committed fixture underneath is untouched, which is what lets every test start from the same rows.

## Rollback keeps the connection

Recreating the database for each test does not only cost the copy; it costs the connection. You cannot stay connected to a database you are dropping, so the recreate approach tears down the test's connection and opens a new one to the new database. The rollback approach keeps the same connection throughout, and with it everything that lived on that session.

```console runnable
$ CPORT=6450 python3 tx.py reconnect
rollback keeps the connection; recreate would throw it away:
  the backend pid is the same before and after the rollback: True
  session state set before the test is still here: 'the-test-session'
the same connection and its session survive; no reconnect to a new database
```

The backend process id is the same before the test and after the rollback: it is one connection, one server process, for the whole test. Session state set before the test, here an `application_name`, is still there after the rollback, because `ROLLBACK` resets the transaction, not the session. Temporary tables, prepared statements, session settings, all survive. The test runs against a live, warm connection rather than paying to establish a new one each time, which is a large part of why the rollback approach is fast.

## Nested transactions with savepoints

So far the test itself did no transaction control; the harness opened the transaction and the test just ran statements inside it. But the code under test often manages its own transactions: it runs `BEGIN`, does some work, and `COMMIT`s. If that `COMMIT` were a real commit it would end the harness's wrapping transaction and make the test's writes permanent, defeating the rollback. The answer is savepoints: the harness maps the code's `BEGIN` to a `SAVEPOINT` and its `COMMIT` to a `RELEASE SAVEPOINT`, so the code's transaction nests inside the harness's rather than replacing it.

```console runnable
$ CPORT=6450 python3 tx.py savepoint
code that runs its own transaction: map BEGIN/COMMIT to a savepoint:
  the code inserts inside its 'transaction': 3 authors
  the code 'commits' (RELEASE SAVEPOINT); the row stays in the outer tx: 3
  the harness ROLLBACKs the outer transaction: 2
the code believes it committed; the harness still rolls the whole test back
```

The code inserts inside what it believes is its own transaction and sees the row. It then `COMMIT`s, which the harness has translated to `RELEASE SAVEPOINT`: the row stays visible in the outer transaction, exactly as a commit would make it visible to the rest of that transaction, and the code is satisfied that it committed. But the outer transaction is still open, and when the harness `ROLLBACK`s it the whole test is undone, back to two authors. The code under test could not tell the difference between a real commit and a released savepoint; the harness could, and it rolled everything back.

## The code's own rollback

The mirror case is code that rolls its own transaction back, perhaps testing an error path. A bare `ROLLBACK` from the code would abort the harness's wrapping transaction too, so the harness maps the code's `ROLLBACK` to `ROLLBACK TO SAVEPOINT`, which undoes the code's work back to the savepoint while leaving the outer transaction open.

```console runnable
$ CPORT=6450 python3 tx.py savepointrollback
the code's own ROLLBACK maps to ROLLBACK TO SAVEPOINT:
  the code inserts two rows inside its transaction: 4 authors
  the code rolls back (ROLLBACK TO SAVEPOINT); its rows are gone: 2
  the outer transaction survives, the fixture still present: 2
the wrapper absorbs the code's rollback instead of being destroyed by it
```

The code inserts two rows inside its transaction, then rolls back. Its two rows are gone, back to two authors, which is what the code expects a rollback to do. But the outer transaction survived, the fixture is still present, and the harness can go on to roll the whole test back at the end. The savepoint absorbs the code's rollback instead of being destroyed by it, so a test can exercise the code's own rollback path and still be cleaned up by the outer transaction. Between `RELEASE SAVEPOINT` for a commit and `ROLLBACK TO SAVEPOINT` for a rollback, the harness can emulate the code's entire transaction behaviour inside one real transaction it controls.

## What rollback cannot test: another connection

Now the cases the technique cannot reach, and they all come from the same fact: the test's writes are uncommitted, so they exist only inside the test's own transaction. Any other connection sees only committed data, which means the test's rows are invisible to it.

```console runnable
$ CPORT=6450 python3 tx.py otherconn
what rollback cannot test: another connection sees nothing:
  the test's connection, mid-transaction, sees its own insert: 3
  a second connection sees only committed rows: 2
a test that checks what another connection sees needs a real commit, not a rollback
```

Mid-transaction the test's connection sees its own insert, three authors, but a second connection opened at the same moment sees only the two committed ones. This is correct transaction isolation working exactly as it should, but it breaks any test that needs two connections to see each other's work: a background worker reading a row the test created, a test of a connection pool, anything where the point is what a second session observes. Those writes have to be committed to be seen, and the rollback approach never commits, so such a test needs the recreate path instead.

## What rollback cannot test: a commit-time check

Some checks in PostgreSQL run not when a statement executes but when the transaction commits. A `DEFERRABLE INITIALLY DEFERRED` constraint is the clearest example: it lets you insert rows that violate it and holds the check until commit. A test that always rolls back never commits, so it never triggers the check.

```console runnable
$ CPORT=6450 python3 tx.py committime
what rollback cannot test: a check that only fires at commit:
  two rows with a duplicate email insert with no error (constraint deferred): 2
  the check runs at commit time; forcing it raises -> 23505 UniqueViolation
a test that always ROLLBACKs never reaches commit, so it never sees this error
```

Two rows with a duplicate email are inserted with no error, because the unique constraint is deferred to commit time. The violation is real, but it will only be raised when the transaction commits, which is demonstrated here by forcing the check with `SET CONSTRAINTS ... IMMEDIATE`: it raises `23505`, a `UniqueViolation`. A test wrapped in a rollback never issues the commit that would run this check on its own, so a test meaning to assert "this commit is rejected" cannot see the rejection. The same holds for `AFTER` triggers that fire on commit, deferred foreign keys, and `NOTIFY`, which is delivered only when the sending transaction commits: all of them are commit-time behaviour, and all of them are invisible to a transaction that is rolled back.

## What rollback cannot test: a sequence

One more thing a rollback does not undo: a sequence. `nextval` is deliberately non-transactional, so that two transactions can draw ids at the same time without blocking each other, which means a sequence value consumed inside a transaction stays consumed even if the transaction rolls back.

```console runnable
$ CPORT=6450 python3 tx.py sequences
what rollback cannot test cleanly: sequences do not roll back:
  an insert inside the test took serial id 1 then rolled back
  after rollback the row is gone: 0 rows
  the next insert takes id 2 not 1 - the sequence advanced anyway
a serial id a test asserts on can drift across rollback-isolated tests
```

An insert inside the test takes serial id 1, then the transaction rolls back and the row is gone. But the next insert takes id 2, not 1: the sequence advanced when the first insert called `nextval`, and the rollback did not give the number back. For a test wrapped in a rollback this means the ids it sees are not reset between tests the way the rows are, so a test that asserts "the new row has id 1" is relying on something the rollback does not clean up, and will drift as other tests consume the sequence. Pin the ids you assert on, as the previous lesson did, rather than expecting the rollback to reset them.

## The rule

Clean up between tests by wrapping each in a transaction and rolling it back. It is the fast default: it recreates nothing, keeps the connection and its session warm, and leaves the committed fixture untouched while undoing everything the test wrote. When the code under test runs its own transactions, map its `BEGIN`, `COMMIT` and `ROLLBACK` onto a savepoint, a release and a rollback-to-savepoint, so its behaviour nests inside the one real transaction the harness controls. And know the edges: a test that needs another connection to see its writes, a test of a check that fires only at commit, or a test that depends on an exact sequence value cannot be isolated by a rollback, because each of those needs something a rolled-back transaction never does. For those, fall back to the recreate-from-template approach of the first lessons; for everything else, which is most tests, roll back and move on.

```console runnable
$ CPORT=6450 python3 tx.py rule
clean up between tests by wrapping each in a transaction and rolling it back
it is fast and keeps the connection; the committed fixture survives untouched
map code that runs its own BEGIN/COMMIT/ROLLBACK onto savepoints
fall back to recreate-from-template when a test needs a real commit:
another connection's view, a commit-time check, or an exact sequence value
```

The next lesson turns from how a test is isolated to what it actually asserts: reading a query's rows and reading the error a constraint raises, as two different kinds of test.

```quiz
id: q-tx-two-ways
question: "What are the two ways to return a test database to a clean state between tests, and why is the transaction approach usually the default?"
options:
  - text: "Recreate the database from a template, or wrap each test in a transaction and roll it back; rolling back recreates nothing, so it is fast enough for thousands of tests."
    correct: true
    explain: "Recreating is thorough but copies a database per test; rolling back undoes just the test's writes with one statement, which is why most frameworks use it by default."
  - text: "Delete every row after each test, or truncate every table; truncate is faster."
    why: "Those are both forms of manual cleanup that miss schema and sequence state; the lesson's two approaches are recreate-from-template and transaction rollback."
  - text: "Run each test on its own cluster, or share one; sharing is faster."
    why: "A cluster per test is far heavier than either real option; the choice is between recreating a database and rolling back a transaction."
  - text: "Commit after each test, or roll back; committing is faster."
    why: "Committing makes the test's writes permanent, which is the opposite of cleaning up; the fast approach rolls back so nothing persists."
```

```quiz
id: q-tx-wrap
question: "A test opens a transaction, inserts a row, asserts on it, then the harness rolls back. What is in the committed database afterward?"
options:
  - text: "Only the committed fixture: the insert lived inside the transaction and the rollback threw it away, so the next test starts from the clean state."
    correct: true
    explain: "A transaction sees its own writes, so the test can assert on its insert; but the rollback undoes the whole transaction, and the insert never reached the committed database."
  - text: "The inserted row, because the assertion read it successfully."
    why: "Reading a row inside the transaction does not commit it; the rollback still removes it, so it is not in the committed database."
  - text: "Nothing, because rollback empties the database."
    why: "Rollback undoes only this transaction's writes, not the committed fixture; the fixture remains."
  - text: "The row, until the next test overwrites it."
    why: "The row is gone the moment the transaction rolls back; nothing persists for a later test to overwrite."
```

```quiz
id: q-tx-fixture-survives
question: "Why does the committed fixture survive the rollback while the test's writes do not?"
options:
  - text: "A rollback undoes only what its own transaction did, and the fixture was committed before the transaction began."
    correct: true
    explain: "The test inserted and deleted inside the transaction; rollback undoes both. The fixture was committed earlier, outside the transaction, so it is untouched."
  - text: "The fixture is stored in the template, not the database, so rollback cannot reach it."
    why: "The fixture rows are ordinary committed rows in the database; they survive because they are not part of the rolled-back transaction, not because they live elsewhere."
  - text: "Rollback preserves inserts but undoes deletes."
    why: "Rollback undoes everything the transaction did, inserts and deletes alike; the fixture survives because it predates the transaction."
  - text: "The fixture is marked read-only, so the test cannot change it."
    why: "The test can delete fixture rows inside its transaction, as the example does; the rollback then restores them, so nothing is read-only."
```

```quiz
id: q-tx-connection
question: "Beyond avoiding a copy, what does the rollback approach keep that recreating the database throws away?"
options:
  - text: "The connection and its session state: the same backend, temporary tables, prepared statements and session settings survive a rollback."
    correct: true
    explain: "ROLLBACK resets the transaction, not the session. Recreating the database forces a new connection to the new database; rollback reuses the warm one, a large part of why it is fast."
  - text: "The committed fixture, which recreating would delete."
    why: "Recreating from the template restores the fixture too; what rollback additionally keeps is the live connection and its session state."
  - text: "The write-ahead log, which recreating truncates."
    why: "The WAL is server infrastructure, not something either approach manages per test; what rollback keeps is the connection and its session."
  - text: "The query planner statistics for the test's tables."
    why: "Statistics are not the point here; the concrete thing rollback preserves and recreate discards is the connection and its session state."
```

```quiz
id: q-tx-savepoint-commit
question: "The code under test runs its own BEGIN and COMMIT. How does the harness keep that COMMIT from ending its wrapping transaction?"
options:
  - text: "It maps the code's BEGIN to a SAVEPOINT and its COMMIT to a RELEASE SAVEPOINT, so the code's transaction nests inside the harness's instead of replacing it."
    correct: true
    explain: "A released savepoint makes the code's writes visible to the rest of the outer transaction, just as a commit would, while the outer transaction stays open for the harness to roll back."
  - text: "It ignores the code's COMMIT statement entirely."
    why: "Ignoring it would leave the code's transaction semantics wrong; the harness translates it to RELEASE SAVEPOINT so the code behaves as if it committed."
  - text: "It opens a second connection for the code's transaction."
    why: "A second connection could not see the harness's uncommitted state; the nesting is done with savepoints on the one connection."
  - text: "It commits the outer transaction and starts a new one."
    why: "Committing the outer transaction would make the test's writes permanent, defeating the rollback; savepoints keep one real transaction open."
```

```quiz
id: q-tx-savepoint-rollback
question: "The code under test issues its own ROLLBACK to test an error path. Why does the harness map it to ROLLBACK TO SAVEPOINT?"
options:
  - text: "A bare ROLLBACK would abort the harness's wrapping transaction too; ROLLBACK TO SAVEPOINT undoes only the code's work and leaves the outer transaction open."
    correct: true
    explain: "The savepoint absorbs the code's rollback: its rows are undone as it expects, but the outer transaction survives so the harness can still clean up the whole test at the end."
  - text: "ROLLBACK TO SAVEPOINT commits the code's rows first, then removes them."
    why: "It commits nothing; it discards the work done since the savepoint while keeping the surrounding transaction intact."
  - text: "Because a plain ROLLBACK is not allowed inside a transaction."
    why: "A plain ROLLBACK is allowed; the harness avoids it because it would end the outer transaction, not because it is forbidden."
  - text: "To make the code's rollback permanent across the whole test."
    why: "The point is the opposite: keep the outer transaction alive so the whole test, including the rolled-back work, is undone at the end."
```

```quiz
id: q-tx-otherconn
question: "Why can a transaction-wrapped test not check what a second connection sees, such as a background worker reading a row the test created?"
options:
  - text: "The test's writes are uncommitted, so by transaction isolation a second connection sees only committed data and never the test's rows."
    correct: true
    explain: "Mid-transaction the test's own connection sees its insert, but a second connection sees only the committed fixture. Cross-connection visibility needs a real commit, which the rollback approach never does."
  - text: "A second connection cannot be opened while a transaction is open."
    why: "A second connection can be opened fine; it simply cannot see the first's uncommitted writes, which is the actual limitation."
  - text: "The second connection would deadlock with the first."
    why: "There is no lock conflict in a plain read; the second connection reads committed data without blocking, and just does not see the uncommitted rows."
  - text: "Rollback deletes the rows before the second connection can read them."
    why: "The rows are invisible to the second connection the whole time they are uncommitted, before any rollback; isolation, not timing, is the reason."
```

```quiz
id: q-tx-committime
question: "A `DEFERRABLE INITIALLY DEFERRED` unique constraint lets a test insert duplicate rows with no immediate error. Why can a rollback-wrapped test not assert that the commit is rejected?"
options:
  - text: "The check runs at commit time, and a rollback-wrapped test never commits, so the `23505` it would raise is never triggered."
    correct: true
    explain: "Deferred checks, commit-time triggers, deferred foreign keys and NOTIFY all fire only on commit. A transaction that is always rolled back never reaches that point, so it cannot observe commit-time behaviour."
  - text: "Deferred constraints are disabled inside an explicit transaction."
    why: "The constraint is active and deferred, not disabled; forcing the check raises the violation. It simply does not run until commit, which the rollback skips."
  - text: "A rollback converts the error into a warning."
    why: "The rollback does not reach the check at all; there is no error to convert, because the commit that would run the check never happens."
  - text: "The duplicate rows are removed by the rollback before the check runs."
    why: "The check would run at commit, before any rollback; the test rolls back instead of committing, so the check never fires."
```

```quiz
id: q-tx-sequence
question: "A test inserts a row that takes serial id 1, then rolls back. The next insert takes id 2, not 1. Why?"
options:
  - text: "`nextval` is non-transactional by design, so a sequence value consumed inside a transaction stays consumed even after a rollback."
    correct: true
    explain: "Sequences do not roll back so that concurrent transactions can draw ids without blocking. A test asserting 'the new row has id 1' relies on something rollback does not reset, and will drift; pin the ids you assert on."
  - text: "The rolled-back row is still physically present and holds id 1."
    why: "The row is gone after the rollback; it is the sequence's counter, not a leftover row, that advanced past 1."
  - text: "The serial column restarts at 2 after any rollback."
    why: "It does not restart at a fixed number; it continues from wherever nextval left the sequence, which advances by one per call regardless of rollback."
  - text: "The second insert skipped id 1 because it was reserved."
    why: "Id 1 was consumed by the first insert's nextval and not returned on rollback; it is used up, not reserved."
```

There are two ways to return a test database to a clean state between tests. The first two lessons recreate it from a template; this one wraps each test in a transaction and rolls it back, which is the fast default most frameworks use because it recreates nothing. Inside its transaction a test sees its own writes and asserts on them as if they were real, and then the harness issues a single `ROLLBACK` that undoes everything the test did. The committed fixture underneath survives, because a rollback undoes only its own transaction's work and the fixture was committed before the transaction began. The connection survives too: `ROLLBACK` resets the transaction, not the session, so the same backend, its temporary tables, prepared statements and settings stay warm, where recreating the database would force a reconnect.

When the code under test runs its own transactions, the harness nests them inside its wrapping transaction with savepoints rather than letting them replace it. The code's `BEGIN` becomes a `SAVEPOINT`, its `COMMIT` a `RELEASE SAVEPOINT`, which makes the code's writes visible to the rest of the outer transaction exactly as a commit would, and its `ROLLBACK` a `ROLLBACK TO SAVEPOINT`, which undoes the code's work while leaving the outer transaction open. The code cannot tell the difference, and the harness still rolls the whole test back at the end, so a test can exercise the code's own commit and rollback paths inside the one real transaction the harness controls.

The technique has edges, all from the same fact that the test's writes are never committed. Another connection sees only committed data, so a test that needs a second session to observe its rows, a background worker or a connection pool, cannot be isolated by a rollback. A check that runs only at commit time never fires: a `DEFERRABLE INITIALLY DEFERRED` constraint holds its check until commit and raises `23505` only then, and the same is true of commit-time triggers, deferred foreign keys and `NOTIFY`, none of which a rolled-back transaction reaches. And a sequence does not roll back, because `nextval` is non-transactional, so a serial id consumed in a test stays consumed and a test asserting on an exact id will drift. For any of these, fall back to the recreate-from-template approach; for everything else, which is most tests, roll back and move on.

## Practical tasks

```task
id: tx-t1
title: "Wrap a test in a transaction and roll it back"
folder: /home/learner/lab/tx-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/tx-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6451
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/tx-t1'
  fsync = off
  cluster_name = 'txl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6451 -U learner app
  psql -h 127.0.0.1 -p 6451 -U learner -w -d app -q -c "create table authors(id int primary key, name text not null)" -c "insert into authors values (1,'Ada'),(2,'Grace')"
  cp /var/tmp/tx.py $W/tx.py
  echo "setup done"
goal: |
  A cluster is running on port 6451 with a database `app` holding a committed fixture of two authors, logging every statement, and `tx.py` is already written and reads the port from `CPORT`. Show the clean starting state, the wrap-and-rollback pattern, that the committed fixture survives, and that the connection survives too.
  baseline.txt: the committed fixture every test starts from, two authors.
  wrap.txt: a test's insert seen inside the transaction and undone by `ROLLBACK`.
  survives.txt: a test that inserts and deletes inside the transaction, the fixture restored by the rollback.
  reconnect.txt: the same backend and its session state surviving the rollback, no reconnect.
hints:
  - 'Set CPORT to 6451 so tx.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are baseline for baseline.txt, wrap for wrap.txt, survives for survives.txt, reconnect for reconnect.txt.'
  - 'A transaction sees its own writes, so the test asserts on its insert; the rollback then undoes it.'
  - 'A rollback undoes only its own transaction''s work; the committed fixture predates the transaction.'
  - 'ROLLBACK resets the transaction, not the session, so the connection and its state stay warm.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/tx-t1
  W=/home/learner/lab/tx-t1
  export CPORT=6451
  echo "=== the committed fixture each test starts from" > $W/baseline.txt
  python3 tx.py baseline >> $W/baseline.txt
  echo "=== a transaction-wrapped test is undone by rollback" > $W/wrap.txt
  python3 tx.py wrap >> $W/wrap.txt
  echo "=== the committed fixture survives the rollback" > $W/survives.txt
  python3 tx.py survives >> $W/survives.txt
  echo "=== rollback keeps the connection and its session" > $W/reconnect.txt
  python3 tx.py reconnect >> $W/reconnect.txt
  cd $W
  for F in baseline.txt wrap.txt survives.txt reconnect.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' baseline.txt wrap.txt survives.txt reconnect.txt
  ls -1 baseline.txt wrap.txt survives.txt reconnect.txt
checks:
  - name: "the committed fixture each test starts from"
    run: cd /home/learner/lab/tx-t1 && test -s baseline.txt && cat baseline.txt
    expect: |
      === the committed fixture each test starts from
      every test starts from the committed fixture in app:
        authors committed in the template and copied in: 2
        they are ['Ada', 'Grace']
      this is the clean state each test must be returned to afterward
  - name: "a transaction-wrapped test is undone by rollback"
    run: cd /home/learner/lab/tx-t1 && test -s wrap.txt && cat wrap.txt
    expect: |
      === a transaction-wrapped test is undone by rollback
      wrap the test in a transaction and roll it back:
        authors before the test: 2
        inside the transaction, after the test's insert: 3
        after ROLLBACK: 2
      the test ran and saw its writes; the rollback undoes them, no recreate needed
  - name: "the committed fixture survives the rollback"
    run: cd /home/learner/lab/tx-t1 && test -s survives.txt && cat survives.txt
    expect: |
      === the committed fixture survives the rollback
      the committed fixture survives whatever the test does:
        inside the transaction the test inserted and deleted: 2 authors
        after ROLLBACK the fixture is back: 2
        the row the test deleted is present again: 'Ada'
      only the test's own writes roll back; the committed fixture is untouched
  - name: "rollback keeps the connection and its session"
    run: cd /home/learner/lab/tx-t1 && test -s reconnect.txt && cat reconnect.txt
    expect: |
      === rollback keeps the connection and its session
      rollback keeps the connection; recreate would throw it away:
        the backend pid is the same before and after the rollback: True
        session state set before the test is still here: 'the-test-session'
      the same connection and its session survive; no reconnect to a new database
```

```task
id: tx-t2
title: "Nested transactions, and the same clean state"
folder: /home/learner/lab/tx-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/tx-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6452
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/tx-t2'
  fsync = off
  cluster_name = 'txl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6452 -U learner app
  psql -h 127.0.0.1 -p 6452 -U learner -w -d app -q -c "create table authors(id int primary key, name text not null)" -c "insert into authors values (1,'Ada'),(2,'Grace')"
  cp /var/tmp/tx.py $W/tx.py
  echo "setup done"
goal: |
  A cluster is running on port 6452 with a database `app` holding a committed fixture of two authors, logging every statement, and `tx.py` reads the port from `CPORT`. Show code-under-test transactions mapped onto savepoints, both the commit and the rollback path, and that rollback reaches the same clean state as a recreate.
  savepoint.txt: a code COMMIT mapped to `RELEASE SAVEPOINT`, the outer transaction still rolled back.
  savepointrollback.txt: a code ROLLBACK mapped to `ROLLBACK TO SAVEPOINT`, the outer transaction surviving.
  whichclean.txt: a rollback and a recreate both returning to the committed fixture.
  committedcross.txt: a committed write a second connection can see, the case rollback cannot cover.
hints:
  - 'Set CPORT to 6452 so tx.py reaches this task cluster.'
  - 'The subcommands are savepoint for savepoint.txt, savepointrollback for savepointrollback.txt, whichclean for whichclean.txt, committedcross for committedcross.txt.'
  - 'A released savepoint makes the code''s writes visible in the outer transaction, as a commit would.'
  - 'ROLLBACK TO SAVEPOINT undoes the code''s work while leaving the outer transaction open.'
  - 'Rollback and recreate reach the same clean fixture; a cross-connection check needs a real commit.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/tx-t2
  W=/home/learner/lab/tx-t2
  export CPORT=6452
  echo "=== a code COMMIT maps to RELEASE SAVEPOINT" > $W/savepoint.txt
  python3 tx.py savepoint >> $W/savepoint.txt
  echo "=== a code ROLLBACK maps to ROLLBACK TO SAVEPOINT" > $W/savepointrollback.txt
  python3 tx.py savepointrollback >> $W/savepointrollback.txt
  echo "=== rollback and recreate reach the same state" > $W/whichclean.txt
  python3 tx.py whichclean >> $W/whichclean.txt
  echo "=== a committed write is seen cross-connection" > $W/committedcross.txt
  python3 tx.py committedcross >> $W/committedcross.txt
  cd $W
  for F in savepoint.txt savepointrollback.txt whichclean.txt committedcross.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' savepoint.txt savepointrollback.txt whichclean.txt committedcross.txt
  ls -1 savepoint.txt savepointrollback.txt whichclean.txt committedcross.txt
checks:
  - name: "a code COMMIT maps to RELEASE SAVEPOINT"
    run: cd /home/learner/lab/tx-t2 && test -s savepoint.txt && cat savepoint.txt
    expect: |
      === a code COMMIT maps to RELEASE SAVEPOINT
      code that runs its own transaction: map BEGIN/COMMIT to a savepoint:
        the code inserts inside its 'transaction': 3 authors
        the code 'commits' (RELEASE SAVEPOINT); the row stays in the outer tx: 3
        the harness ROLLBACKs the outer transaction: 2
      the code believes it committed; the harness still rolls the whole test back
  - name: "a code ROLLBACK maps to ROLLBACK TO SAVEPOINT"
    run: cd /home/learner/lab/tx-t2 && test -s savepointrollback.txt && cat savepointrollback.txt
    expect: |
      === a code ROLLBACK maps to ROLLBACK TO SAVEPOINT
      the code's own ROLLBACK maps to ROLLBACK TO SAVEPOINT:
        the code inserts two rows inside its transaction: 4 authors
        the code rolls back (ROLLBACK TO SAVEPOINT); its rows are gone: 2
        the outer transaction survives, the fixture still present: 2
      the wrapper absorbs the code's rollback instead of being destroyed by it
  - name: "rollback and recreate reach the same state"
    run: cd /home/learner/lab/tx-t2 && test -s whichclean.txt && cat whichclean.txt
    expect: |
      === rollback and recreate reach the same state
      both cleanup strategies return to the same fixture:
        rollback: a wrapped insert undone leaves 2 authors
        recreate: a committed insert made 3 then a fresh copy leaves 2
      rollback and recreate reach the same clean state; rollback is the cheap default
  - name: "a committed write is seen cross-connection"
    run: cd /home/learner/lab/tx-t2 && test -s committedcross.txt && cat committedcross.txt
    expect: |
      === a committed write is seen cross-connection
      the case rollback cannot cover needs a real commit:
        connection one commits a new author (autocommit)
        a second connection sees it: 3 authors
      a cross-connection test is exactly why the recreate path exists alongside rollback
```

```task
id: tx-t3
title: "What a rollback cannot test"
folder: /home/learner/lab/tx-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/tx-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6453
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/tx-t3'
  fsync = off
  cluster_name = 'txl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6453 -U learner app
  psql -h 127.0.0.1 -p 6453 -U learner -w -d app -q -c "create table authors(id int primary key, name text not null)" -c "insert into authors values (1,'Ada'),(2,'Grace')"
  cp /var/tmp/tx.py $W/tx.py
  echo "setup done"
goal: |
  A cluster is running on port 6453 with a database `app` holding a committed fixture of two authors, logging every statement, and `tx.py` reads the port from `CPORT`. Show the three cases a rollback cannot isolate, and the rule that sends them to the recreate path.
  otherconn.txt: a second connection seeing only committed rows, not the test's uncommitted insert.
  committime.txt: a deferred unique constraint whose `23505` only fires at commit, never reached by a rollback.
  sequences.txt: a serial id consumed inside the test and not given back by the rollback.
  rule.txt: the rule, roll back by default and recreate for the cases rollback cannot reach.
hints:
  - 'Set CPORT to 6453 so tx.py reaches this task cluster.'
  - 'The subcommands are otherconn for otherconn.txt, committime for committime.txt, sequences for sequences.txt, rule for rule.txt.'
  - 'Uncommitted writes are invisible to another connection by transaction isolation.'
  - '23505 is a UniqueViolation; a DEFERRABLE INITIALLY DEFERRED constraint checks it at commit, which a rollback skips.'
  - 'nextval is non-transactional, so a sequence value consumed in a test is not returned on rollback.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/tx-t3
  W=/home/learner/lab/tx-t3
  export CPORT=6453
  echo "=== another connection sees no uncommitted rows" > $W/otherconn.txt
  python3 tx.py otherconn >> $W/otherconn.txt
  echo "=== a commit-time check never fires under rollback" > $W/committime.txt
  python3 tx.py committime >> $W/committime.txt
  echo "=== a sequence value does not roll back" > $W/sequences.txt
  python3 tx.py sequences >> $W/sequences.txt
  echo "=== roll back by default, recreate for the edges" > $W/rule.txt
  python3 tx.py rule >> $W/rule.txt
  cd $W
  for F in otherconn.txt committime.txt sequences.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' otherconn.txt committime.txt sequences.txt rule.txt
  ls -1 otherconn.txt committime.txt sequences.txt rule.txt
checks:
  - name: "another connection sees no uncommitted rows"
    run: cd /home/learner/lab/tx-t3 && test -s otherconn.txt && cat otherconn.txt
    expect: |
      === another connection sees no uncommitted rows
      what rollback cannot test: another connection sees nothing:
        the test's connection, mid-transaction, sees its own insert: 3
        a second connection sees only committed rows: 2
      a test that checks what another connection sees needs a real commit, not a rollback
  - name: "a commit-time check never fires under rollback"
    run: cd /home/learner/lab/tx-t3 && test -s committime.txt && cat committime.txt
    expect: |
      === a commit-time check never fires under rollback
      what rollback cannot test: a check that only fires at commit:
        two rows with a duplicate email insert with no error (constraint deferred): 2
        the check runs at commit time; forcing it raises -> 23505 UniqueViolation
      a test that always ROLLBACKs never reaches commit, so it never sees this error
  - name: "a sequence value does not roll back"
    run: cd /home/learner/lab/tx-t3 && test -s sequences.txt && cat sequences.txt
    expect: |
      === a sequence value does not roll back
      what rollback cannot test cleanly: sequences do not roll back:
        an insert inside the test took serial id 1 then rolled back
        after rollback the row is gone: 0 rows
        the next insert takes id 2 not 1 - the sequence advanced anyway
      a serial id a test asserts on can drift across rollback-isolated tests
  - name: "roll back by default, recreate for the edges"
    run: cd /home/learner/lab/tx-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === roll back by default, recreate for the edges
      clean up between tests by wrapping each in a transaction and rolling it back
      it is fast and keeps the connection; the committed fixture survives untouched
      map code that runs its own BEGIN/COMMIT/ROLLBACK onto savepoints
      fall back to recreate-from-template when a test needs a real commit:
      another connection's view, a commit-time check, or an exact sequence value
```
