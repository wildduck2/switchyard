---
id: testing-queries-and-constraints
title: "Testing queries and constraints"
objective: "Assert on a query's rows and on the error a constraint raises, as two different kinds of test."
objectives:
  - "Assert on a query's result, imposing an order or comparing as a set so row order cannot make the test flaky."
  - "Assert that a forbidden write is rejected with the exact SQLSTATE, not the message text that varies."
  - "Isolate each failed write behind a savepoint, and pin the code so a failure for a different reason fails the test."
---

## The lab, and two kinds of assertion

The last three lessons were about getting a test a clean, known database to run against. This one is about what the test then does with it: what it asserts. There are two kinds of assertion a database test makes, and they are different enough to treat separately. The first is positive: run a query and assert it returns the rows you expect. The second is negative: attempt a write that should be forbidden and assert that it is rejected, with the right error. A good suite has both, and each has its own pitfalls.

The lab is a single cluster in `/home/learner/qc` on port 6460 with a database `app`, and a driver `qc.py` that reads the port from `CPORT`. The fixture is three authors and four books, each book with a `title`, a unique `isbn`, and a `copies` count carrying a `CHECK (copies >= 0)` and a not-null foreign key to its author. Those constraints are what the negative tests will probe; the rows are what the positive tests will read.

```console runnable
$ CPORT=6460 python3 qc.py baseline
the fixture a test asserts against:
  authors: 3  books: 4
  a test either asserts on the rows a query returns,
  or asserts that a forbidden write raises the right error
```

Three authors, four books, with a unique constraint, a check constraint, a foreign key and two not-null columns between them: enough to write both kinds of test against.

## Asserting on the rows a query returns

The positive test is the obvious one: run the query the code runs, and compare its result against the rows you expect from the fixture. Because the fixture is known, the expected rows are known, and the assertion is a direct comparison.

```console runnable
$ CPORT=6460 python3 qc.py rows
assert on the rows a query returns:
  select title, copies from books where author_id=1 order by id
  returns [('A', 3), ('B', 1)]
the test compares this exact result against what it expects
```

The query for Ada's books, ordered by id, returns two rows, `('A', 3)` and `('B', 1)`, and the test asserts exactly that list. The fixture put those books there with those copy counts, so the test author knows what the query must return and writes it down. If the code's query is wrong, a missing `WHERE`, a bad join, the result will not match this list and the test fails.

## Row order is not guaranteed

There is a trap in comparing a query's result as a list. SQL does not promise any particular order for the rows of a query that has no `ORDER BY`; the server returns them in whatever order is convenient, which can change with the plan, the data, or the version. A test that asserts a specific order on an unordered query passes today and fails later for no reason you changed.

```console runnable
$ CPORT=6460 python3 qc.py order
without an explicit order, a query returns a set, not a list:
  order by id:         ['A', 'B', 'C', 'D']
  order by copies desc: ['A', 'C', 'B', 'D']
  same rows as a set: True
assert on a sorted set, or ORDER BY, so the test is not flaky on row order
```

The same four books come back in one order sorted by id and a different order sorted by copies: the list depends entirely on the `ORDER BY`, while the set of rows is the same either way. So a test has two honest choices: add an `ORDER BY` to the query and assert on the resulting list, or compare the results as a set, sorting both sides first, and not care about order. What it must not do is assert a list order the query never guaranteed, which is one of the most common sources of a test that fails intermittently.

## Asserting on a computed value

Not every positive test reads rows; often the thing under test is a single number, a count, a sum, an average, and the assertion is on that scalar. This is the easiest assertion of all, because a single value has no order to worry about and compares directly.

```console runnable
$ CPORT=6460 python3 qc.py aggregate
assert on a single computed value:
  select count(*), sum(copies) from books
  returns count = 4  sum(copies) = 6
one scalar to compare, no row order to worry about
```

`count(*)` is four and `sum(copies)` is six, both facts fixed by the fixture, and the test asserts the two numbers. A report that is supposed to total a column, a dashboard that counts rows, a query that averages a value: each is tested by computing the aggregate against the known fixture and comparing the one number it returns.

## Asserting that a write is rejected

The second kind of test is the negative one, and it is the kind people forget. A constraint exists to reject bad data; a test of the constraint attempts exactly the bad write it should reject and asserts that the write fails. The assertion here is not on a returned row but on an error being raised.

```console runnable
$ CPORT=6460 python3 qc.py rejected
the other kind of test: assert a forbidden write is rejected:
  inserting a book with an isbn that already exists -> 23505 UniqueViolation
the test asserts the write failed, not that it succeeded
```

Inserting a book with an `isbn` that already exists raises `23505`, a `UniqueViolation`, because the unique constraint does its job. The test wants precisely that: it tries the duplicate on purpose and asserts the insert was rejected. A test that only ever checks successful writes never proves the constraints work; the negative test is what proves a duplicate, a null, or a dangling reference is actually stopped.

## Assert on the SQLSTATE, not the message

A negative test has to say what error it expects, and there are two things to match on: the human-readable message and the five-character SQLSTATE. Match on the SQLSTATE. The message text is meant for people and changes, between major versions, between locales, when the wording is improved; the SQLSTATE is a documented, stable code that does not.

```console runnable
$ CPORT=6460 python3 qc.py sqlstate
assert on the SQLSTATE, not the message text:
  message (varies by version and locale): 'duplicate key value violates unique constraint "books_isbn_key"'
  SQLSTATE (the stable contract): '23505'
a test matches the five-character code, which does not change under you
```

The message, `duplicate key value violates unique constraint "books_isbn_key"`, is useful to read but a bad thing to assert on: a German locale, a future version with reworded errors, or a renamed constraint would all break a test that string-matched it, though nothing about the behaviour changed. The SQLSTATE `23505` is the contract: it means `unique_violation` and will in every version and every language. Assert on the code, and let the message be for the human reading the failure.

## A failed statement aborts the transaction

Negative tests have a complication the positive ones do not. In PostgreSQL a statement that raises an error aborts the whole transaction: every statement after it, up to the end of the transaction, is rejected until you roll back. So a test that runs one bad write and then tries to continue finds the connection unusable.

```console runnable
$ CPORT=6460 python3 qc.py aborted
a failed statement aborts the transaction until you roll it back:
  the rejected insert raised: 23505
  the next statement in the same transaction -> 25P02 (InFailedSqlTransaction)
  after ROLLBACK TO SAVEPOINT, queries work again: 4 books
wrap each negative check in a savepoint so the test can go on to the next
```

The rejected insert raises `23505` as intended, but the very next statement in the same transaction, an innocent `count(*)`, raises `25P02`, `in_failed_sql_transaction`: the transaction is poisoned and will take nothing more. The fix is the savepoint from the previous lesson. Take a savepoint before the bad write, and after it fails `ROLLBACK TO SAVEPOINT` rewinds past the error and the transaction is usable again, queries working, four books still there. Wrapping each negative check in its own savepoint is what lets a single test probe several constraints in a row.

## The four constraint violations

Each kind of constraint rejects with its own SQLSTATE, and a negative test asserts the specific one for the constraint it is exercising. The four that come up constantly are not-null, unique, foreign key and check, and they are four different codes.

```console runnable
$ CPORT=6460 python3 qc.py fourviolations
each kind of constraint fails with its own SQLSTATE:
  NOT NULL (null title):       23502 NotNullViolation
  UNIQUE (duplicate isbn):     23505 UniqueViolation
  FOREIGN KEY (no author 99):  23503 ForeignKeyViolation
  CHECK (copies = -1):         23514 CheckViolation
a test names the constraint it means by the exact code it expects
```

A null in a not-null column is `23502`; a duplicate in a unique column is `23505`; a foreign key pointing at a row that does not exist is `23503`; a value a check constraint forbids is `23514`. A test that means to prove the `copies >= 0` check works asserts `23514` specifically, not just "some error", because only `23514` tells it the check fired rather than, say, a typo in the column name raising a different error entirely. Each negative test names its constraint by its code.

## Assert it failed for the right reason

This is why the specific code matters. A test that catches any error and calls the write "rejected" passes even when the write is rejected for the wrong reason, which hides exactly the kind of change a test should catch.

```console runnable
$ CPORT=6460 python3 qc.py rightreason
assert it failed for the right reason, not just that it failed:
  the test expected 23505 (a unique violation)
  a schema change made this write raise 23502 instead
  a broad 'except Exception' still passes: True (hides the change)
  asserting the exact SQLSTATE passes: False (catches the change)
match the code you expect, so a different failure is a test failure
```

Suppose a test expects a duplicate to be rejected with `23505`, but a schema change, someone making the `title` column not-null, now makes the test's own insert fail earlier with `23502`, before the unique check is even reached. A broad `except Exception` sees an error and passes, reporting green while the test is no longer testing what it claims. Asserting the exact SQLSTATE, `23505`, fails instead, because `23502` is not `23505`, and the failure points straight at the change. A negative test that does not pin the code is a test that quietly stops meaning anything.

## The rule

A database test asserts one of two things. Either it runs a query and asserts on the result, in which case it imposes an order with `ORDER BY` or compares as a set, so row order can never make it flaky, and for a scalar it just asserts the number. Or it attempts a forbidden write and asserts the rejection, in which case it matches the exact SQLSTATE rather than the message text that drifts between versions and locales, and it pins the specific code so a failure for a different reason is a test failure, not a false pass. Because a failed statement aborts the transaction, each negative check sits behind its own savepoint so the test can go on to the next. Positive tests prove the queries return the right data; negative tests prove the constraints keep the wrong data out; a suite needs both.

```console runnable
$ CPORT=6460 python3 qc.py rule
a test asserts one of two things: the rows a query returns, or a write rejected
for rows, impose an order or compare as a set, so row order cannot make it flaky
for a rejection, assert the exact SQLSTATE, never the message text that varies
a failed statement aborts the transaction, so isolate each check behind a savepoint
assert it failed for the reason you meant, so a different error fails the test
```

The next lesson puts these tests on every change: running PostgreSQL inside a pipeline, migrating a throwaway database and running the suite against it, so the tests from these lessons run automatically whenever the code or the schema moves.

```quiz
id: q-qc-two-kinds
question: "What are the two kinds of assertion a database test makes?"
options:
  - text: "A positive one, that a query returns the expected rows, and a negative one, that a forbidden write is rejected with the right error."
    correct: true
    explain: "Positive tests prove the queries return the right data; negative tests prove the constraints keep the wrong data out. A suite needs both."
  - text: "A fast one and a slow one, depending on how much data is loaded."
    why: "Speed is not the distinction; the two kinds differ in what they assert, a returned result versus a raised error."
  - text: "A unit test and an integration test."
    why: "Those are categories of test scope, not the two kinds of assertion; the lesson's split is result-versus-rejection."
  - text: "One that reads and one that writes, both asserting on returned rows."
    why: "The negative test asserts on an error being raised, not on returned rows; that is what makes it a different kind of assertion."
```

```quiz
id: q-qc-rows
question: "How does a positive test assert on the rows a query returns?"
options:
  - text: "It runs the query against the known fixture and compares the result to the exact rows the fixture makes it return."
    correct: true
    explain: "Because the fixture is known, the expected rows are known; the assertion is a direct comparison, and a wrong query (bad join, missing WHERE) fails to match."
  - text: "It checks that the query runs without raising an error."
    why: "Running without error does not prove the result is right; the positive test compares the actual rows to the expected ones."
  - text: "It counts the rows and asserts the count is greater than zero."
    why: "A non-empty result is far weaker than asserting the specific rows; the test compares the actual rows to what the fixture should produce."
  - text: "It reads the query plan to confirm the right tables are used."
    why: "The plan is a separate concern (the next lesson); a positive result test compares the returned rows to the expected ones."
```

```quiz
id: q-qc-order
question: "Why is asserting a specific row order on a query with no `ORDER BY` a source of flaky tests?"
options:
  - text: "SQL does not promise any order without `ORDER BY`, so the server may return the same rows in a different order as the plan, data or version changes."
    correct: true
    explain: "The set of rows is fixed but the list order is not. A robust test adds an ORDER BY and asserts the list, or compares results as a sorted set."
  - text: "Queries without `ORDER BY` return rows in random order every time."
    why: "It is unspecified, not deliberately randomized; it is often stable until something changes, which is exactly what makes the flakiness surprising."
  - text: "`ORDER BY` is required for a query to return any rows at all."
    why: "A query returns rows fine without ORDER BY; the issue is only that their order is not guaranteed."
  - text: "The database sorts by primary key unless told otherwise."
    why: "There is no such guarantee; relying on an implicit primary-key order is precisely the mistake. Impose the order or compare as a set."
```

```quiz
id: q-qc-aggregate
question: "Why is asserting on an aggregate like `count(*)` or `sum(copies)` the simplest kind of positive assertion?"
options:
  - text: "A single scalar has no row order to worry about and compares directly to the one number the fixture fixes."
    correct: true
    explain: "count(*) is four and sum(copies) is six for this fixture; the test asserts the numbers. No order, no row-by-row comparison."
  - text: "Aggregates cannot be wrong, so the assertion always passes."
    why: "An aggregate over a buggy query can be very wrong; the point is only that a scalar is easy to assert on, not that it is always correct."
  - text: "Aggregates ignore the fixture and compute from the schema."
    why: "An aggregate is computed from the rows, which come from the fixture; the known fixture is what makes the expected number known."
  - text: "`count(*)` is faster than selecting rows, which is why it is preferred."
    why: "Speed is not the reason; a single value is simply easier to assert on than an ordered set of rows."
```

```quiz
id: q-qc-rejected
question: "What does a negative test actually do?"
options:
  - text: "It attempts, on purpose, exactly the forbidden write a constraint should reject, and asserts that the write fails."
    correct: true
    explain: "Inserting a duplicate isbn raises 23505. The test tries the bad write deliberately and asserts the rejection; checking only successful writes never proves the constraints work."
  - text: "It inserts valid data and checks the constraint did not interfere."
    why: "That tests the happy path, not the constraint; a negative test tries the write the constraint must stop and asserts it is stopped."
  - text: "It drops the constraint and checks the write then succeeds."
    why: "Dropping the constraint tests nothing about it; the negative test leaves the constraint in place and proves it rejects the bad write."
  - text: "It reads the constraint definition from the catalog and asserts it exists."
    why: "Asserting the constraint is defined does not prove it is enforced; the negative test exercises it by attempting the forbidden write."
```

```quiz
id: q-qc-sqlstate
question: "A negative test must say what error it expects. Why assert on the SQLSTATE rather than the error message?"
options:
  - text: "The SQLSTATE is a documented, stable five-character code; the message text changes between versions, locales and constraint names."
    correct: true
    explain: "23505 means unique_violation in every version and language. The message 'duplicate key value violates unique constraint ...' can be reworded or localized, breaking a string-matching test for no behavioural reason."
  - text: "The message is not available to the test, only the SQLSTATE is."
    why: "Both are available; the message is readable and useful for a human, but it is unstable, which is why the assertion uses the code."
  - text: "The SQLSTATE contains the constraint name, which the message does not."
    why: "It is the message that names the constraint; the SQLSTATE is a generic code for the class of error, and its stability is why you match on it."
  - text: "Messages are randomized for security."
    why: "Messages are not randomized; they are just human-facing text that can change wording or language, which makes them a poor thing to assert on."
```

```quiz
id: q-qc-aborted
question: "After a negative test's write raises `23505`, the next statement in the same transaction raises `25P02`. Why, and what is the fix?"
options:
  - text: "A failed statement aborts the whole transaction, so everything after it is rejected until you roll back; take a savepoint first and `ROLLBACK TO SAVEPOINT` after the error."
    correct: true
    explain: "25P02 is in_failed_sql_transaction: the transaction is poisoned. Rolling back to a savepoint taken before the bad write makes it usable again, so one test can probe several constraints in a row."
  - text: "The second statement is itself invalid; `25P02` is a syntax error."
    why: "25P02 means the transaction is in a failed state, not that the statement is malformed; the innocent count fails only because the prior error aborted the transaction."
  - text: "The connection dropped, and the fix is to reconnect for each check."
    why: "The connection is fine; the transaction is aborted. A savepoint and ROLLBACK TO SAVEPOINT recover it without reconnecting."
  - text: "PostgreSQL rate-limits statements after an error; wait and retry."
    why: "There is no rate limit; the transaction is aborted and must be rolled back, which a savepoint makes surgical."
```

```quiz
id: q-qc-four
question: "A test means to prove the `CHECK (copies >= 0)` constraint works. Which SQLSTATE should it assert on?"
options:
  - text: "`23514`, the check-violation code; not-null is `23502`, unique is `23505`, and foreign key is `23503`."
    correct: true
    explain: "Each constraint rejects with its own code. Asserting 23514 specifically proves the check fired, rather than some other error standing in for it."
  - text: "`23505`, because all constraint violations share the unique-violation code."
    why: "They do not share a code; 23505 is unique-violation specifically, while a check violation is 23514."
  - text: "`23502`, because a forbidden value is treated as a missing value."
    why: "23502 is not-null-violation; a value that fails a CHECK is 23514, a different condition entirely."
  - text: "Any 23xxx code, since the exact one does not matter."
    why: "The exact one matters: asserting the specific 23514 is what proves the check fired rather than a different error, which the next idea makes concrete."
```

```quiz
id: q-qc-rightreason
question: "Why must a negative test assert the exact SQLSTATE rather than catching any error?"
options:
  - text: "A broad catch passes even when the write is rejected for the wrong reason, hiding exactly the change a test should catch."
    correct: true
    explain: "If a schema change makes the insert fail with 23502 before the 23505 the test meant to exercise, a broad 'except' still reports green, while asserting 23505 fails and points at the change."
  - text: "Catching any error is slower than matching a specific code."
    why: "Speed is irrelevant; the problem is correctness, a broad catch that passes for the wrong error and stops meaning anything."
  - text: "A broad catch cannot read the SQLSTATE at all."
    why: "It can read it; the problem is that it does not assert on it, so it accepts any error, including the wrong one."
  - text: "Specific codes are required for the test to compile."
    why: "Nothing forces a specific code syntactically; pinning it is a correctness choice, so a different failure is a test failure rather than a false pass."
```

A database test asserts one of two things, and the two are different enough to treat as separate kinds. The positive test runs the query the code runs and compares its result against the rows the known fixture makes it return; a wrong query, a missing `WHERE` or a bad join, fails to match. The trap in comparing a result as a list is that SQL promises no row order without an `ORDER BY`: the same set of rows can come back in a different order as the plan, data or version changes, so a test that asserts a specific order on an unordered query is flaky. Impose an order with `ORDER BY` and assert the list, or compare the results as a sorted set; and when the thing under test is a single `count` or `sum`, assert the one scalar, which has no order to worry about.

The negative test is the one people forget: it attempts, on purpose, the forbidden write a constraint should reject, and asserts that the write fails. Say what failure you expect by its SQLSTATE, never its message. The five-character code, `23505` for a unique violation, is a documented, stable contract; the message text, `duplicate key value violates unique constraint ...`, is human-facing and changes between versions, locales and constraint names, so a string-matching test breaks for no behavioural reason. Each kind of constraint has its own code: not-null is `23502`, unique is `23505`, foreign key is `23503`, and a `CHECK` is `23514`, and a test names the constraint it means by asserting the exact one.

Two things make negative tests work in practice. First, a failed statement aborts the whole transaction in PostgreSQL: the next statement raises `25P02`, `in_failed_sql_transaction`, until you roll back, so take a savepoint before each bad write and `ROLLBACK TO SAVEPOINT` after it, and one test can probe several constraints in a row. Second, pin the exact code rather than catching any error: a broad `except` passes even when the write is rejected for the wrong reason, so if a schema change makes the insert fail with `23502` before the `23505` the test meant to exercise, the broad catch stays green while asserting the exact code fails and points at the change. Positive tests prove the queries return the right data; negative tests prove the constraints keep the wrong data out; a suite needs both.

## Practical tasks

```task
id: qc-t1
title: "Asserting on the rows a query returns"
folder: /home/learner/lab/qc-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/qc-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6461
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/qc-t1'
  fsync = off
  cluster_name = 'qcl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6461 -U learner app
  psql -h 127.0.0.1 -p 6461 -U learner -w -d app -q -c "create table authors(id int primary key, name text not null); create table books(id int primary key, author_id int not null references authors(id), title text not null, isbn text unique, copies int not null default 1 check (copies >= 0)); insert into authors values (1,'Ada'),(2,'Grace'),(3,'Linus'); insert into books values (1,1,'A','111',3),(2,1,'B','222',1),(3,2,'C','333',2),(4,3,'D','444',0)"
  cp /var/tmp/qc.py $W/qc.py
  echo "setup done"
goal: |
  A cluster is running on port 6461 with a database `app` holding a fixture of three authors and four books, logging every statement, and `qc.py` is already written and reads the port from `CPORT`. Show the positive test: asserting on a query's rows, why row order is not guaranteed, and asserting on a computed value.
  baseline.txt: the fixture and the two kinds of assertion a test can make against it.
  rows.txt: a query's exact result compared against what the fixture makes it return.
  order.txt: the same rows in two orders, so a test imposes an order or compares as a set.
  aggregate.txt: a single `count` and `sum` asserted as scalars, with no row order to worry about.
hints:
  - 'Set CPORT to 6461 so qc.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are baseline for baseline.txt, rows for rows.txt, order for order.txt, aggregate for aggregate.txt.'
  - 'A positive test compares a query''s result against the rows the known fixture makes it return.'
  - 'SQL promises no row order without ORDER BY; impose an order or compare the rows as a sorted set.'
  - 'A scalar aggregate has no order to worry about and compares directly to the fixture''s number.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/qc-t1
  W=/home/learner/lab/qc-t1
  export CPORT=6461
  echo "=== the fixture and the two kinds of assertion" > $W/baseline.txt
  python3 qc.py baseline >> $W/baseline.txt
  echo "=== assert on a query's exact result" > $W/rows.txt
  python3 qc.py rows >> $W/rows.txt
  echo "=== row order is not guaranteed without ORDER BY" > $W/order.txt
  python3 qc.py order >> $W/order.txt
  echo "=== assert on a single computed value" > $W/aggregate.txt
  python3 qc.py aggregate >> $W/aggregate.txt
  cd $W
  for F in baseline.txt rows.txt order.txt aggregate.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' baseline.txt rows.txt order.txt aggregate.txt
  ls -1 baseline.txt rows.txt order.txt aggregate.txt
checks:
  - name: "the fixture and the two kinds of assertion"
    run: cd /home/learner/lab/qc-t1 && test -s baseline.txt && cat baseline.txt
    expect: |
      === the fixture and the two kinds of assertion
      the fixture a test asserts against:
        authors: 3  books: 4
        a test either asserts on the rows a query returns,
        or asserts that a forbidden write raises the right error
  - name: "assert on a query's exact result"
    run: cd /home/learner/lab/qc-t1 && test -s rows.txt && cat rows.txt
    expect: |
      === assert on a query's exact result
      assert on the rows a query returns:
        select title, copies from books where author_id=1 order by id
        returns [('A', 3), ('B', 1)]
      the test compares this exact result against what it expects
  - name: "row order is not guaranteed without ORDER BY"
    run: cd /home/learner/lab/qc-t1 && test -s order.txt && cat order.txt
    expect: |
      === row order is not guaranteed without ORDER BY
      without an explicit order, a query returns a set, not a list:
        order by id:         ['A', 'B', 'C', 'D']
        order by copies desc: ['A', 'C', 'B', 'D']
        same rows as a set: True
      assert on a sorted set, or ORDER BY, so the test is not flaky on row order
  - name: "assert on a single computed value"
    run: cd /home/learner/lab/qc-t1 && test -s aggregate.txt && cat aggregate.txt
    expect: |
      === assert on a single computed value
      assert on a single computed value:
        select count(*), sum(copies) from books
        returns count = 4  sum(copies) = 6
      one scalar to compare, no row order to worry about
```

```task
id: qc-t2
title: "Asserting that a write is rejected"
folder: /home/learner/lab/qc-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/qc-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6462
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/qc-t2'
  fsync = off
  cluster_name = 'qcl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6462 -U learner app
  psql -h 127.0.0.1 -p 6462 -U learner -w -d app -q -c "create table authors(id int primary key, name text not null); create table books(id int primary key, author_id int not null references authors(id), title text not null, isbn text unique, copies int not null default 1 check (copies >= 0)); insert into authors values (1,'Ada'),(2,'Grace'),(3,'Linus'); insert into books values (1,1,'A','111',3),(2,1,'B','222',1),(3,2,'C','333',2),(4,3,'D','444',0)"
  cp /var/tmp/qc.py $W/qc.py
  echo "setup done"
goal: |
  A cluster is running on port 6462 with a database `app` holding a fixture of three authors and four books, logging every statement, and `qc.py` reads the port from `CPORT`. Show the negative test: a forbidden write rejected, asserting the SQLSTATE not the message, the four constraint codes, and pinning the exact reason.
  rejected.txt: a duplicate isbn rejected with a unique violation, the write asserted to fail.
  sqlstate.txt: the stable five-character code against the message text that varies.
  fourviolations.txt: not-null, unique, foreign key and check, each with its own SQLSTATE.
  rightreason.txt: asserting the exact code catches a failure for the wrong reason that a broad catch hides.
hints:
  - 'Set CPORT to 6462 so qc.py reaches this task cluster.'
  - 'The subcommands are rejected for rejected.txt, sqlstate for sqlstate.txt, fourviolations for fourviolations.txt, rightreason for rightreason.txt.'
  - 'A negative test attempts the forbidden write on purpose and asserts it is rejected.'
  - 'Assert on the SQLSTATE; the message text changes between versions, locales and constraint names.'
  - '23502 not-null, 23505 unique, 23503 foreign key, 23514 check: a test names its constraint by the code.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/qc-t2
  W=/home/learner/lab/qc-t2
  export CPORT=6462
  echo "=== assert a forbidden write is rejected" > $W/rejected.txt
  python3 qc.py rejected >> $W/rejected.txt
  echo "=== assert on the SQLSTATE, not the message" > $W/sqlstate.txt
  python3 qc.py sqlstate >> $W/sqlstate.txt
  echo "=== each constraint has its own SQLSTATE" > $W/fourviolations.txt
  python3 qc.py fourviolations >> $W/fourviolations.txt
  echo "=== assert it failed for the right reason" > $W/rightreason.txt
  python3 qc.py rightreason >> $W/rightreason.txt
  cd $W
  for F in rejected.txt sqlstate.txt fourviolations.txt rightreason.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' rejected.txt sqlstate.txt fourviolations.txt rightreason.txt
  ls -1 rejected.txt sqlstate.txt fourviolations.txt rightreason.txt
checks:
  - name: "assert a forbidden write is rejected"
    run: cd /home/learner/lab/qc-t2 && test -s rejected.txt && cat rejected.txt
    expect: |
      === assert a forbidden write is rejected
      the other kind of test: assert a forbidden write is rejected:
        inserting a book with an isbn that already exists -> 23505 UniqueViolation
      the test asserts the write failed, not that it succeeded
  - name: "assert on the SQLSTATE, not the message"
    run: cd /home/learner/lab/qc-t2 && test -s sqlstate.txt && cat sqlstate.txt
    expect: |
      === assert on the SQLSTATE, not the message
      assert on the SQLSTATE, not the message text:
        message (varies by version and locale): 'duplicate key value violates unique constraint "books_isbn_key"'
        SQLSTATE (the stable contract): '23505'
      a test matches the five-character code, which does not change under you
  - name: "each constraint has its own SQLSTATE"
    run: cd /home/learner/lab/qc-t2 && test -s fourviolations.txt && cat fourviolations.txt
    expect: |
      === each constraint has its own SQLSTATE
      each kind of constraint fails with its own SQLSTATE:
        NOT NULL (null title):       23502 NotNullViolation
        UNIQUE (duplicate isbn):     23505 UniqueViolation
        FOREIGN KEY (no author 99):  23503 ForeignKeyViolation
        CHECK (copies = -1):         23514 CheckViolation
      a test names the constraint it means by the exact code it expects
  - name: "assert it failed for the right reason"
    run: cd /home/learner/lab/qc-t2 && test -s rightreason.txt && cat rightreason.txt
    expect: |
      === assert it failed for the right reason
      assert it failed for the right reason, not just that it failed:
        the test expected 23505 (a unique violation)
        a schema change made this write raise 23502 instead
        a broad 'except Exception' still passes: True (hides the change)
        asserting the exact SQLSTATE passes: False (catches the change)
      match the code you expect, so a different failure is a test failure
```

```task
id: qc-t3
title: "A usable negative test, and counts"
folder: /home/learner/lab/qc-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/qc-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6463
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/qc-t3'
  fsync = off
  cluster_name = 'qcl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6463 -U learner app
  psql -h 127.0.0.1 -p 6463 -U learner -w -d app -q -c "create table authors(id int primary key, name text not null); create table books(id int primary key, author_id int not null references authors(id), title text not null, isbn text unique, copies int not null default 1 check (copies >= 0)); insert into authors values (1,'Ada'),(2,'Grace'),(3,'Linus'); insert into books values (1,1,'A','111',3),(2,1,'B','222',1),(3,2,'C','333',2),(4,3,'D','444',0)"
  cp /var/tmp/qc.py $W/qc.py
  echo "setup done"
goal: |
  A cluster is running on port 6463 with a database `app` holding a fixture of three authors and four books, logging every statement, and `qc.py` reads the port from `CPORT`. Show how a failed statement aborts the transaction and the savepoint that recovers it, plus asserting on rows affected and on absence, and the rule.
  aborted.txt: a rejected write poisoning the transaction with `25P02` until `ROLLBACK TO SAVEPOINT`.
  rowcount.txt: the number of rows an update touched, asserted directly.
  absence.txt: a zero-row result as an assertion, before and after a delete.
  rule.txt: the rule, the two kinds of test and how to keep each honest.
hints:
  - 'Set CPORT to 6463 so qc.py reaches this task cluster.'
  - 'The subcommands are aborted for aborted.txt, rowcount for rowcount.txt, absence for absence.txt, rule for rule.txt.'
  - 'A failed statement aborts the transaction with 25P02; a savepoint and ROLLBACK TO SAVEPOINT recover it.'
  - 'The driver''s command rowcount says how many rows a write touched; assert it hit exactly the right ones.'
  - 'A zero-row result is an assertion too: prove a write removed what it should.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/qc-t3
  W=/home/learner/lab/qc-t3
  export CPORT=6463
  echo "=== a failed statement aborts the transaction" > $W/aborted.txt
  python3 qc.py aborted >> $W/aborted.txt
  echo "=== assert on how many rows a write touched" > $W/rowcount.txt
  python3 qc.py rowcount >> $W/rowcount.txt
  echo "=== assert that rows are absent" > $W/absence.txt
  python3 qc.py absence >> $W/absence.txt
  echo "=== the two kinds of test, kept honest" > $W/rule.txt
  python3 qc.py rule >> $W/rule.txt
  cd $W
  for F in aborted.txt rowcount.txt absence.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' aborted.txt rowcount.txt absence.txt rule.txt
  ls -1 aborted.txt rowcount.txt absence.txt rule.txt
checks:
  - name: "a failed statement aborts the transaction"
    run: cd /home/learner/lab/qc-t3 && test -s aborted.txt && cat aborted.txt
    expect: |
      === a failed statement aborts the transaction
      a failed statement aborts the transaction until you roll it back:
        the rejected insert raised: 23505
        the next statement in the same transaction -> 25P02 (InFailedSqlTransaction)
        after ROLLBACK TO SAVEPOINT, queries work again: 4 books
      wrap each negative check in a savepoint so the test can go on to the next
  - name: "assert on how many rows a write touched"
    run: cd /home/learner/lab/qc-t3 && test -s rowcount.txt && cat rowcount.txt
    expect: |
      === assert on how many rows a write touched
      assert on how many rows a write touched:
        update books set copies = copies + 1 where author_id = 1
        rows affected: 2
      the test asserts the write hit exactly the rows it should, no more
  - name: "assert that rows are absent"
    run: cd /home/learner/lab/qc-t3 && test -s absence.txt && cat absence.txt
    expect: |
      === assert that rows are absent
      assert that rows are absent, not only that they are present:
        books by a non-existent author: 0 (none, as expected)
        after deleting author 3's books, a query for them returns: 0
      a zero-row result is an assertion too: prove the write removed what it should
  - name: "the two kinds of test, kept honest"
    run: cd /home/learner/lab/qc-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the two kinds of test, kept honest
      a test asserts one of two things: the rows a query returns, or a write rejected
      for rows, impose an order or compare as a set, so row order cannot make it flaky
      for a rejection, assert the exact SQLSTATE, never the message text that varies
      a failed statement aborts the transaction, so isolate each check behind a savepoint
      assert it failed for the reason you meant, so a different error fails the test
```
