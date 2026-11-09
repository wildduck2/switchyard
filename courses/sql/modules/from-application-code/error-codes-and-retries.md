---
id: error-codes-and-retries
title: "Error codes and retries"
objective: "Branch on SQLSTATE classes, and retry only the errors that are safe to retry."
objectives:
  - "Read a SQLSTATE as a class and subclass, and use `e.sqlstate` and `e.diag` rather than the exception class alone."
  - "Name the two class-40 codes that are safe to retry, and write a retry loop that catches only them."
  - "Tell deterministic failures and connection losses apart, and make an ambiguous write safe with an idempotent insert."
---

## The lab, and the shape of a code

Every error this module has met arrived with a five-character code, and this lesson is about reading those codes as a group rather than one at a time. The code is a **SQLSTATE**: five characters, where the first two are the *class* and the last three the *subclass*. The class is the coarse category and the subclass is the specific error within it. psycopg puts the code on every exception as `e.sqlstate`, and maps each one to a named exception class as well. The lab is one cluster called `ec` on port 6371 logging every statement, with a few small tables, and a driver `codes.py` that provokes errors on purpose and prints what came back. Four unrelated failures, and the code and class of each:

```console runnable
$ CPORT=6371 python3 codes.py shape
unique violation:  23505 UniqueViolation
undefined table:   42P01 UndefinedTable
syntax error:      42601 SyntaxError
division by zero:  22012 DivisionByZero
```

Read the two columns. Each line is a different kind of mistake, and each has a distinct code: `23505` for the duplicate key, `42P01` for the table that does not exist, `42601` for the statement that does not parse, `22012` for the division by zero. The second column is the psycopg class the driver caught, and it tracks the code: `UniqueViolation`, `UndefinedTable`, `SyntaxError`, `DivisionByZero`. The code is the server's word, the same five characters every PostgreSQL client in every language sees; the class is psycopg's convenience on top of it. When you branch on an error, `e.sqlstate` is the ground truth and the class is a shortcut, and the rest of the lesson is about which branches are worth making.

## The class is the first branch

The useful first cut is not the full code but its two-character class, because a whole class of codes usually wants the same handling. psycopg exposes the mapping directly: `psycopg.errors.lookup(code)` hands back the exception class for any SQLSTATE, and that class sits in a tree whose shape is the handling. Six codes and the chain of classes each resolves to:

```console runnable
$ CPORT=6371 python3 codes.py classtree
40001  -> SerializationFailure < OperationalError < DatabaseError < Error
40P01  -> DeadlockDetected < OperationalError < DatabaseError < Error
23505  -> UniqueViolation < IntegrityError < DatabaseError < Error
42601  -> SyntaxError < ProgrammingError < DatabaseError < Error
08006  -> ConnectionFailure < OperationalError < DatabaseError < Error
57014  -> QueryCanceled < OperationalError < DatabaseError < Error
```

Read the chains from left to right. `40001` and `40P01` are both `OperationalError`; `23505` is an `IntegrityError`; `42601` is a `ProgrammingError`; and all of them are `DatabaseError`, and under that `Error`, the root every database error shares. The tree is not decoration: an `OperationalError` is something that went wrong in the server's operation and may be transient, a `ProgrammingError` is a bug in your SQL that will fail the same way forever, an `IntegrityError` is a constraint your data violated. So you can branch on `e.sqlstate` for an exact code, on `e.sqlstate[:2]` for a class, or on `isinstance(e, psycopg.OperationalError)` for a family, and they are three views of the same fact. The code is the reliable one, because the class tree groups by cause and two causes you handle differently can share a parent.

## A serialization failure

Two codes in that output share a class and a meaning, and they are the whole reason this lesson exists: `40001` and `40P01`, both class `40`, *transaction rollback*. Class 40 means the transaction failed through no fault of its statements, and running it again is likely to work. The first is `40001`, `serialization_failure`, and it is what a `SERIALIZABLE` transaction raises when the database cannot pretend two concurrent transactions ran one after the other. The driver sets up the classic write skew: two transactions each read the same rows and then each update a different one.

```console runnable
$ CPORT=6371 python3 codes.py serial
second committer: 40001 SerializationFailure
```

Two `SERIALIZABLE` transactions both read the sum of the balances, then one updated account 1 and committed, then the other updated account 2 and tried to commit. The second committer saw `40001 SerializationFailure`. Nothing it did was wrong on its own; the problem is only visible when the two are placed side by side, and there is no order in which they could have run one-at-a-time that produces this result, so the server refused the second one. The point to hold is the last word of the class name: *rollback*. The transaction is gone, but the work is still valid, and the right response is not to log a bug, it is to run the whole transaction again.

## A deadlock

The other member of class 40 is `40P01`, `deadlock_detected`, and it is the one people recognise. Two sessions each hold a lock the other wants, and neither can proceed. PostgreSQL does not wait forever: after `deadlock_timeout` it runs a detector, finds the cycle, and kills one of the two transactions so the other can finish. The driver makes two sessions lock the two accounts in opposite orders and then each reach for the other's:

```console runnable
$ CPORT=6371 python3 codes.py deadlock
one backend: 40P01 DeadlockDetected
the other:   committed
```

One backend got `40P01 DeadlockDetected` and the other committed. The server chose the victim; which of the two it picks is its call, not yours, and your code must be ready to be either one. For the victim, `40P01` means exactly what `40001` meant: the transaction was rolled back through no fault of its own, and retrying it is the correct response, because the session it deadlocked against has now finished and the lock it was waiting for is free. Two codes, one class, one answer.

## The retry loop

If class 40 means *run it again*, the loop that does so is small, and getting it right is mostly about what it does **not** catch. It retries only the two codes that are safe to retry, it rolls back before each attempt because the failed transaction is aborted, it gives up after a bounded number of tries rather than looping forever, and real code sleeps a short, growing, randomised time between attempts so a thousand clients that collided do not all retry in lockstep. The driver wraps the losing side of the serialization conflict in such a loop:

```console runnable
$ CPORT=6371 python3 codes.py retryloop
attempt 1: 40001 SerializationFailure -> rollback, retry
attempt 2: committed
final: 1=90, 2=90
```

The first attempt hit the same `40001` as before, rolled back, and tried again. By the second attempt the transaction it had conflicted with was long committed, so there was no conflict left and the work went through. The final balances show both debits applied, `1=90` and `2=90`: the retry did not skip the work, it did the work, once, after the first try was thrown away. The loop caught `40001` and `40P01` and nothing else; a bare `except` here would be a bug, because it would retry the errors that can never succeed, which is the next section.

## What is not safe to retry

The opposite of class 40 is the error that will fail identically no matter how many times you run it, and retrying those is at best wasted work and at worst an infinite loop. These are the deterministic failures: a bug in the statement, or a constraint the data violates, where the same input and the same database state give the same result every time. The driver runs four of them twice each, and adds the read-only case:

```console runnable
$ CPORT=6371 python3 codes.py noretry
unique:       run1=23505 run2=23505
syntax:       run1=42601 run2=42601
undef table:  run1=42P01 run2=42P01
undef column: run1=42703 run2=42703
read-only:    25006 ReadOnlySqlTransaction
```

Every one gave the same code on the second run as the first: `23505` for the duplicate key, `42601` for the statement that will not parse, `42P01` for the missing table, `42703` for the missing column. The read-only transaction's `25006` is the same story. None of these is transient; the duplicate key will still be duplicate, the column will still not exist, the transaction will still be read-only. Retrying them changes nothing, so the loop from the previous section must let them through to fail. The rule falls out of the class: class 40 retries, classes 23, 42 and 25 do not, because one is about timing and the others are about the statement and the data, which a retry does not touch.

## Beyond the code: the diagnostics

Sometimes the code is too coarse and you need to know *which* constraint, or *which* column, failed. A table with two unique constraints raises `23505` for either one, and the code alone cannot tell them apart. psycopg carries the server's full error report on `e.diag`, and the fields there answer the finer question:

```console runnable
$ CPORT=6371 python3 codes.py diag
dup email:    23505 constraint=users_email_key table=users
dup username: 23505 constraint=users_username_key table=users
null email:   23502 column=email
severity=ERROR primary=duplicate key value violates unique constraint "users_email_key"
```

Both the duplicate email and the duplicate username raised `23505`, the same code, but `e.diag.constraint_name` named `users_email_key` for one and `users_username_key` for the other, which is how application code decides whether to tell the user their email or their username is taken. The `NOT NULL` violation is `23502`, and there `e.diag.column_name` is filled in with `email`, because a not-null failure is about a column while a unique failure is about a constraint. The last line reads two more fields: `e.diag.severity_nonlocalized` is `ERROR`, and `e.diag.message_primary` is the human sentence the server wrote. Branch on the code first, then reach into `e.diag` when the code is not specific enough; it is the same report the server logged, handed to you in parts.

## When the connection is gone

All of that assumed a connection still there to carry the error. Some failures take the connection with them, and they need a different response: not retry on the same connection, but a new connection. The driver has one session terminated by another, the way an administrator or a failover would end it, and then tries to use it twice:

```console runnable
$ CPORT=6371 python3 codes.py connerr
terminated: 57P01 closed=True
reuse closed: OperationalError (the connection is closed)
```

The first use after the kill raised `57P01`, and the connection reported `closed=True`: the server sent a final message and hung up, and psycopg marked the connection dead. `57P01` is `admin_shutdown`, class 57, the same class as the timeouts from the previous lesson, and like them it is terminal for the connection. The second use did not even reach the server: psycopg raised `the connection is closed` on the spot, a client-side `OperationalError` with no SQLSTATE at all, because there was nothing left to send a statement to. The lesson is that a dead connection is not retried, it is replaced, and your pool must notice `closed` and hand out a fresh one; retrying the statement on the corpse only produces the second error.

## The write you cannot see

A connection that dies mid-write poses the hardest question in this lesson: did the write commit or not? If the server processed the `COMMIT` and then the network dropped before the acknowledgement reached you, the work is durable and you do not know it; retry it and you apply it twice. The answer is not a cleverer error check, because there is no error to check, it is to make the write safe to run twice in the first place. The driver inserts the same key plainly, then with `ON CONFLICT`:

```console runnable
$ CPORT=6371 python3 codes.py idempotent
plain retry:     23505 UniqueViolation
on-conflict:     ok, rows=0
rows in table:   1
```

The plain second insert raised `23505`, as it must, because the key was already there. The `ON CONFLICT (key) DO NOTHING` form did not raise: it reported `rows=0`, meaning it changed nothing because the row already existed, and the table still held one row. That is what makes a write idempotent, safe to run any number of times with the effect of running it once, and it is the real fix for the ambiguous retry. A client-generated key written with `ON CONFLICT`, so that the second attempt recognises the first attempt's own work and does nothing, turns a write you cannot see the outcome of into a write you can simply try again.

## One decision, from the class

Put the whole lesson into one function and it takes an error and returns one of three words. Retry the class-40 codes on the same connection after a rollback; reconnect when the connection itself is gone; fail everything else, which means let the exception out to whatever logs it and gives up, because retrying it would only fail again. The driver's classifier against the codes this module has collected:

```console runnable
$ CPORT=6371 python3 codes.py classify
40001  serialization_failure      -> retry
40P01  deadlock_detected          -> retry
08006  connection_failure         -> reconnect
57P01  admin_shutdown             -> reconnect
23505  unique_violation           -> fail
42601  syntax_error               -> fail
25006  read_only_sql_transaction  -> fail
57014  query_canceled             -> fail
```

`40001` and `40P01` say *retry*, the two transient codes. `08006` and `57P01` say *reconnect*: class 08 is the connection exceptions, and `57P01` and its siblings are the administrator and crash shutdowns that leave the connection dead. Everything else says *fail*: the duplicate key, the syntax error, the read-only write, the cancelled query. That one function, driven by `e.sqlstate`, is the shape of error handling for code that talks to a database: not a catch-all that swallows everything, and not a bare raise that retries nothing, but a classifier that knows the three outcomes apart and can name, for any code, which one it is. With the lab understood, the cluster is stopped and its folder removed, and the course server is left alone.

```quiz
id: q-ec-sqlstate
question: "A caught database error has `e.sqlstate == '23505'`. What are the first two characters, and how do they relate to the psycopg exception class you also caught?"
options:
  - text: "They are the SQLSTATE class (`23`, integrity constraint); the class is the coarse category, and the psycopg exception class is a convenience mapping on top of the same code."
    correct: true
    explain: "A SQLSTATE is a two-character class plus a three-character subclass; `e.sqlstate` is the server's ground truth, and psycopg maps each code to a named exception class as a shortcut."
  - text: "They are a psycopg-specific prefix with no meaning to the server; only the exception class is portable."
    why: "It is the reverse: the five-character code is the portable, server-defined fact every client sees, and the psycopg class is the client-specific convenience."
  - text: "They are the subclass; the last three characters are the class."
    why: "The order is the other way around: the first two characters are the class, the last three are the subclass."
  - text: "They encode the severity (ERROR versus FATAL); the class comes from the exception type instead."
    why: "Severity is a separate field, `e.diag.severity`. The first two characters of the SQLSTATE are the error class, not the severity."
```

```quiz
id: q-ec-class40
question: "Two different errors both have SQLSTATE class `40` (`40001` and `40P01`). What does class 40 tell you, and what is the right response?"
options:
  - text: "Class 40 is transaction rollback: the transaction failed through no fault of its statements, so rolling back and running the whole transaction again is likely to succeed."
    correct: true
    explain: "Both serialization failures and deadlocks are transient conflicts between concurrent transactions; the work is still valid, so the correct response is to retry the transaction."
  - text: "Class 40 is a syntax error class; the statement is malformed and must be rewritten before it can run."
    why: "Syntax errors are class 42. Class 40 is transaction rollback, a transient conflict, not a bug in the statement."
  - text: "Class 40 means the connection was lost; you must open a new connection before retrying."
    why: "The connection is fine after a class-40 error. You roll back on the same connection and retry; a lost connection is class 08 or a 57P0x shutdown."
  - text: "Class 40 is a permissions error; the role lacks rights and an administrator must grant them."
    why: "Permission failures are class 42 (insufficient_privilege, 42501). Class 40 is a transaction that must be retried, not a grant that must be made."
```

```quiz
id: q-ec-serial
question: "Under `SERIALIZABLE`, two transactions each read some rows and then update different rows; the second to commit raises `40001`. Why, and what should the application do?"
options:
  - text: "The database could not order the two transactions as if they ran one at a time, so it aborted the second; the application should roll back and retry the whole transaction."
    correct: true
    explain: "A serialization failure means no serial order produces this result; the aborted transaction's work is still valid, so re-running it is the correct and expected response."
  - text: "The second transaction had a bug; it should be logged as an error and not retried."
    why: "Neither transaction is buggy on its own; the conflict is only visible side by side. `40001` is designed to be retried, not logged as a defect."
  - text: "The second transaction must be downgraded to `READ COMMITTED` and run again; `40001` cannot occur at lower isolation."
    why: "You retry the transaction as written; silently weakening isolation changes its correctness. The point of catching `40001` is to retry, not to drop the guarantee that raised it."
  - text: "The row was locked; the application should wait and the update will eventually go through on the same transaction."
    why: "The transaction is already aborted, so nothing more runs on it. A serialization failure is not a wait; it is a rollback that you retry from the top."
```

```quiz
id: q-ec-deadlock
question: "Two sessions deadlock and one raises `40P01`. Which session gets the error, and what should it do?"
options:
  - text: "The server picks the victim; your code must be ready to be either session, roll back, and retry, because the lock it waited for is now free."
    correct: true
    explain: "PostgreSQL's deadlock detector chooses which transaction to abort; the victim gets `40P01`, and since the other side has now finished, retrying the victim is the right response."
  - text: "The session that started its transaction second always gets the error; the first is never the victim."
    why: "There is no such rule; the server chooses the victim by its own criteria, and either session can be the one aborted."
  - text: "Both sessions get `40P01` and both must retry."
    why: "Only one is aborted to break the cycle; the other proceeds and commits. In the lab, one backend got `40P01` and the other committed."
  - text: "The victim must reconnect, because a deadlock drops the connection."
    why: "A deadlock aborts the transaction, not the connection. You roll back and retry on the same connection; the connection is still alive."
```

```quiz
id: q-ec-retryset
question: "You write a loop that retries a transaction on failure. Why is catching every exception (a bare `except`) a bug rather than a convenience?"
options:
  - text: "Only the transient codes (`40001`, `40P01`) can succeed on retry; a bare except would also retry deterministic failures like a syntax error or a duplicate key, which fail identically every time."
    correct: true
    explain: "Retrying is correct only for errors that might succeed next time; a syntax error or unique violation will fail the same way forever, so retrying it wastes work or loops endlessly."
  - text: "A bare except is slower, but functionally identical; it would still eventually succeed."
    why: "It would not succeed: a deterministic error never clears on retry, so the loop either wastes its whole budget or, without a cap, never ends. The problem is correctness, not speed."
  - text: "A bare except is fine as long as you roll back first; the rollback makes any error retryable."
    why: "Rollback is necessary but not sufficient. A rolled-back syntax error is still a syntax error on the next attempt; only class-40 conflicts become retryable."
  - text: "It is a bug only because it hides `KeyboardInterrupt`; database errors are all safe to retry."
    why: "Database errors are not all safe to retry; that is the whole point. The deterministic classes (23, 42, 25) must be allowed to fail, not retried."
```

```quiz
id: q-ec-noretry
question: "A statement fails with `42601` (syntax error). Your retry loop runs it four more times and it fails `42601` every time. What does this tell you?"
options:
  - text: "The failure is deterministic: the same statement and database state produce the same error, so it will never succeed on retry and must be allowed to fail."
    correct: true
    explain: "Syntax errors, undefined tables and columns, and constraint violations depend on the statement and the data, not on timing, so retrying them changes nothing."
  - text: "The server is overloaded; the retries are being rejected and will succeed once load drops."
    why: "A syntax error has nothing to do with load; the statement does not parse, and no amount of waiting will make it parse. It is deterministic, not transient."
  - text: "The connection is stale; a fresh connection would parse the statement correctly."
    why: "The statement is malformed regardless of connection; `42601` is about the SQL text, not the connection. Reconnecting would produce the same `42601`."
  - text: "The retry interval is too short; a longer backoff would eventually let it through."
    why: "Backoff helps only transient conflicts. A syntax error is not transient, so any interval gives the same result; the fix is to not retry it at all."
```

```quiz
id: q-ec-diag
question: "A table has two unique constraints. An insert fails with `23505`, but you need to know which constraint was violated to show the right message. How?"
options:
  - text: "Read `e.diag.constraint_name`; both violations share the code `23505`, but the diagnostics name the specific constraint, such as `users_email_key` versus `users_username_key`."
    correct: true
    explain: "psycopg carries the server's full error report on `e.diag`; the code is too coarse to distinguish two constraints, but `constraint_name` names the exact one."
  - text: "The code itself differs: a second unique constraint raises `23506`, not `23505`."
    why: "Every unique violation is `23505` regardless of which constraint; the code does not vary by constraint. You must read `e.diag.constraint_name` to tell them apart."
  - text: "Parse the constraint name out of `str(e)`; the diagnostics do not expose it as a field."
    why: "The diagnostics do expose it: `e.diag.constraint_name` is a structured field. Parsing the message string is fragile and unnecessary."
  - text: "You cannot tell; `23505` is final and carries no further detail."
    why: "It carries plenty: `e.diag` holds the constraint name, table name, severity, and the primary message, which is exactly how you distinguish the two constraints."
```

```quiz
id: q-ec-conngone
question: "A session is terminated by the server; the next statement raises `57P01` and the connection reports `closed`. The statement after that raises `the connection is closed` with no SQLSTATE. What is the right handling?"
options:
  - text: "Replace the connection, do not retry on it; `57P01` left the connection dead, and the second error is client-side because there is no server left to assign a code."
    correct: true
    explain: "A terminated connection cannot carry a retry; the pool must notice `closed` and hand out a fresh connection. The codeless second error is psycopg refusing to send on a dead socket."
  - text: "Roll back and retry on the same connection, as you would for a deadlock."
    why: "A deadlock leaves the connection alive; `57P01` does not. Retrying on the closed connection only produces the second, codeless error."
  - text: "The missing SQLSTATE on the second error means it is not a real failure and can be ignored."
    why: "It is a real failure: the connection is gone. A missing SQLSTATE means the error is client-side, not that it is harmless; you must reconnect."
  - text: "Treat `57P01` as retryable like class 40, since both are transient."
    why: "`57P01` is terminal for the connection, not a transaction-level conflict. You reconnect rather than retry on the dead connection."
```

```quiz
id: q-ec-idempotent
question: "A write's `COMMIT` reaches the server, but the connection drops before the acknowledgement reaches your code. You do not know whether it committed. What is the sound fix?"
options:
  - text: "Make the write idempotent, for example a client-generated key inserted with `ON CONFLICT DO NOTHING`, so that retrying it has the effect of running it once whether or not the first attempt committed."
    correct: true
    explain: "There is no error to inspect, so the fix is to make the retry safe: an idempotent write recognises the first attempt's own work and does nothing the second time."
  - text: "Retry the plain insert; if it was already committed, the second insert simply overwrites it harmlessly."
    why: "A plain insert of an existing key raises `23505`, and if the key were new you would apply the write twice. That is exactly the double-apply the idempotent form avoids."
  - text: "Check `e.sqlstate` to see whether the commit succeeded; the code will tell you."
    why: "There is no exception with a code here; the connection dropped silently after the commit. You cannot inspect your way out, so you design the write to be safe to repeat."
  - text: "Open the transaction in `SERIALIZABLE` so the duplicate is caught as `40001`."
    why: "Isolation level does not help; a lost acknowledgement is not a serialization conflict. The answer is an idempotent write, not a stronger isolation level."
```

A SQLSTATE is five characters: a two-character class and a three-character subclass. The class is the category and the subclass the specific error, and `e.sqlstate` is the server's own word for what went wrong, the same five characters every PostgreSQL client in every language sees. psycopg maps each code to a named exception class and arranges those classes in a tree, but the class is a convenience on top of the code; when you branch, branch on `e.sqlstate`.

Class `40`, transaction rollback, is the class you retry. Its two codes are `40001`, a serialization failure, and `40P01`, a deadlock. Both mean the transaction failed through no fault of its own statements and the work is still valid, so the correct response is to roll back and run the whole transaction again, not to log a bug.

A serialization failure comes from `SERIALIZABLE` when the database cannot order two concurrent transactions as if they had run one at a time. A deadlock comes from two sessions each holding a lock the other wants; the server detects the cycle after `deadlock_timeout` and picks a victim. Your code must be ready to be the victim, because which session is aborted is the server's choice, not yours.

The retry loop is defined as much by what it refuses as by what it catches. It retries only `40001` and `40P01`, it rolls back before each attempt because the failed transaction is aborted, it caps the number of attempts, and it waits a short, growing, randomised time between them so colliding clients do not retry in lockstep. A bare `except` here is a bug: it would retry the deterministic failures too.

The deterministic failures are the ones that fail identically every time, because they depend on the statement and the data rather than on timing. A syntax error (`42601`), an undefined table (`42P01`) or column (`42703`), a unique violation (`23505`), a read-only write (`25006`): running any of them again gives the same code. The retry loop must let these through to fail, because retrying them changes nothing.

When the code is too coarse, `e.diag` carries the server's full report. Two unique constraints on one table both raise `23505`, and `e.diag.constraint_name` is what tells them apart. A `NOT NULL` violation is `23502`, and there it is `e.diag.column_name` that is filled in, because a not-null failure is about a column and a unique failure is about a constraint. The same report holds `table_name`, `severity`, and the human `message_primary`.

Some failures take the connection with them, and they call for a new connection rather than a retry. A terminated backend raises `57P01`, class 57, and marks the connection `closed`; the class 08 codes are the connection exceptions proper. Using a closed connection raises `the connection is closed` with no SQLSTATE at all, because the error is client-side and there is no server to assign a code. A pool must notice `closed` and replace the connection.

The hardest case has no error to read: a `COMMIT` that reached the server followed by a dropped connection, so you cannot tell whether the write is durable. The fix is not a cleverer check but an idempotent write, a client-generated key inserted with `ON CONFLICT DO NOTHING`, so the second attempt recognises the first attempt's own work and does nothing. Then a retry is safe whether or not the first attempt committed.

The whole lesson collapses into one function: given an error, return retry for the class-40 codes, reconnect for the connection losses, and fail for everything else. That classifier, driven by `e.sqlstate`, is the shape of database error handling, between a catch-all that swallows every error and a bare raise that retries none.

## Practical tasks

```task
id: ec-t1
title: "Reading a code and its class"
folder: /home/learner/lab/ec-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ec-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6381
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ec-t1'
  fsync = off
  cluster_name = 'ecl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  deadlock_timeout = '250ms'
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/codes.py $W/codes.py
  echo "setup done"
goal: |
  A cluster is running on port 6381 logging every statement, and codes.py is already written and reads the port from CPORT. It creates its own tables each run. Read the codes the server returns: the five-character SQLSTATE, the class it belongs to, and the diagnostics that go beyond the code.
  shape.txt: four unrelated failures, each with its SQLSTATE and the psycopg class that was caught.
  tree.txt: six codes, each resolved to the chain of exception classes it sits in, down to Error.
  cut.txt: four failures branched on the two-character class, with a one-word category for each.
  diag.txt: two unique constraints on one table both raising 23505, told apart by the constraint name, and a NOT NULL violation that fills in the column name instead.
hints:
  - 'Set CPORT to 6381 so codes.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are shape for shape.txt, classtree for tree.txt, classcut for cut.txt, diag for diag.txt.'
  - 'A SQLSTATE is five characters: a two-character class and a three-character subclass.'
  - 'psycopg.errors.lookup(code) returns the exception class, and e.sqlstate is the code itself.'
  - 'The diagnostics live on e.diag: constraint_name for a unique violation, column_name for a not-null one.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ec-t1
  W=/home/learner/lab/ec-t1
  export CPORT=6381
  echo "=== four failures, each with its SQLSTATE and psycopg class" > $W/shape.txt
  python3 codes.py shape >> $W/shape.txt
  echo "=== each code resolves to a class in a tree under Error" > $W/tree.txt
  python3 codes.py classtree >> $W/tree.txt
  echo "=== branching on the two-character class" > $W/cut.txt
  python3 codes.py classcut >> $W/cut.txt
  echo "=== two constraints share 23505; the diagnostics tell them apart" > $W/diag.txt
  python3 codes.py diag >> $W/diag.txt
  cd $W
  for F in shape.txt tree.txt cut.txt diag.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' shape.txt tree.txt cut.txt diag.txt
  ls -1 shape.txt tree.txt cut.txt diag.txt
checks:
  - name: "four failures, each with its SQLSTATE and psycopg class"
    run: cd /home/learner/lab/ec-t1 && test -s shape.txt && cat shape.txt
    expect: |
      === four failures, each with its SQLSTATE and psycopg class
      unique violation:  23505 UniqueViolation
      undefined table:   42P01 UndefinedTable
      syntax error:      42601 SyntaxError
      division by zero:  22012 DivisionByZero
  - name: "each code resolves to a class in a tree under Error"
    run: cd /home/learner/lab/ec-t1 && test -s tree.txt && cat tree.txt
    expect: |
      === each code resolves to a class in a tree under Error
      40001  -> SerializationFailure < OperationalError < DatabaseError < Error
      40P01  -> DeadlockDetected < OperationalError < DatabaseError < Error
      23505  -> UniqueViolation < IntegrityError < DatabaseError < Error
      42601  -> SyntaxError < ProgrammingError < DatabaseError < Error
      08006  -> ConnectionFailure < OperationalError < DatabaseError < Error
      57014  -> QueryCanceled < OperationalError < DatabaseError < Error
  - name: "branching on the two-character class"
    run: cd /home/learner/lab/ec-t1 && test -s cut.txt && cat cut.txt
    expect: |
      === branching on the two-character class
      23505  class=23 category=integrity
      42601  class=42 category=programming
      42P01  class=42 category=programming
      22012  class=22 category=data
  - name: "two constraints share 23505; the diagnostics tell them apart"
    run: cd /home/learner/lab/ec-t1 && test -s diag.txt && cat diag.txt
    expect: |
      === two constraints share 23505; the diagnostics tell them apart
      dup email:    23505 constraint=users_email_key table=users
      dup username: 23505 constraint=users_username_key table=users
      null email:   23502 column=email
      severity=ERROR primary=duplicate key value violates unique constraint "users_email_key"
```

```task
id: ec-t2
title: "The two codes that retry"
folder: /home/learner/lab/ec-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ec-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6382
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ec-t2'
  fsync = off
  cluster_name = 'ecl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  deadlock_timeout = '250ms'
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/codes.py $W/codes.py
  echo "setup done"
goal: |
  A cluster is running on port 6382 logging every statement, and codes.py reads the port from CPORT. Show the two class-40 codes that are safe to retry and the loop that retries them, and show that a non-retryable code is refused at once.
  serial.txt: two SERIALIZABLE transactions in a write skew, the second committer raising 40001.
  deadlock.txt: two sessions locking in opposite orders, one chosen as the deadlock victim with 40P01 and the other committing.
  retry.txt: the losing transaction wrapped in a retry loop, failing once and committing on the second attempt, with the final balances.
  giveup.txt: a retry wrapper that meets a non-retryable code and gives up immediately instead of looping.
hints:
  - 'Set CPORT to 6382 so codes.py reaches this task cluster.'
  - 'The subcommands are serial for serial.txt, deadlock for deadlock.txt, retryloop for retry.txt, giveup for giveup.txt.'
  - 'Class 40 is transaction rollback: 40001 is a serialization failure, 40P01 a deadlock.'
  - 'The retry loop catches only 40001 and 40P01, rolls back, and caps its attempts.'
  - 'The deadlock victim is the server''s choice, so the output names the roles generically, not by thread.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ec-t2
  W=/home/learner/lab/ec-t2
  export CPORT=6382
  echo "=== a serialization failure under SERIALIZABLE" > $W/serial.txt
  python3 codes.py serial >> $W/serial.txt
  echo "=== a deadlock, one victim chosen by the server" > $W/deadlock.txt
  python3 codes.py deadlock >> $W/deadlock.txt
  echo "=== the loser retries and commits on the second attempt" > $W/retry.txt
  python3 codes.py retryloop >> $W/retry.txt
  echo "=== a non-retryable code is refused at once, not looped" > $W/giveup.txt
  python3 codes.py giveup >> $W/giveup.txt
  cd $W
  for F in serial.txt deadlock.txt retry.txt giveup.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' serial.txt deadlock.txt retry.txt giveup.txt
  ls -1 serial.txt deadlock.txt retry.txt giveup.txt
checks:
  - name: "a serialization failure under SERIALIZABLE"
    run: cd /home/learner/lab/ec-t2 && test -s serial.txt && cat serial.txt
    expect: |
      === a serialization failure under SERIALIZABLE
      second committer: 40001 SerializationFailure
  - name: "a deadlock, one victim chosen by the server"
    run: cd /home/learner/lab/ec-t2 && test -s deadlock.txt && cat deadlock.txt
    expect: |
      === a deadlock, one victim chosen by the server
      one backend: 40P01 DeadlockDetected
      the other:   committed
  - name: "the loser retries and commits on the second attempt"
    run: cd /home/learner/lab/ec-t2 && test -s retry.txt && cat retry.txt
    expect: |
      === the loser retries and commits on the second attempt
      attempt 1: 40001 SerializationFailure -> rollback, retry
      attempt 2: committed
      final: 1=90, 2=90
  - name: "a non-retryable code is refused at once, not looped"
    run: cd /home/learner/lab/ec-t2 && test -s giveup.txt && cat giveup.txt
    expect: |
      === a non-retryable code is refused at once, not looped
      attempt 1: 23505 -> not retryable, giving up
```

```task
id: ec-t3
title: "Refuse, reconnect, repeat safely"
folder: /home/learner/lab/ec-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ec-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6383
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ec-t3'
  fsync = off
  cluster_name = 'ecl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  deadlock_timeout = '250ms'
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/codes.py $W/codes.py
  echo "setup done"
goal: |
  A cluster is running on port 6383 logging every statement, and codes.py reads the port from CPORT. Show the failures you must not retry, the ones that take the connection with them, and the write you make safe to repeat.
  noretry.txt: four deterministic failures run twice each, giving the same code both times, and a read-only write refused.
  conn.txt: a connection terminated by another session, and the client-side error from reusing the closed one.
  idemp.txt: a plain duplicate insert raising 23505, and the same insert made safe with ON CONFLICT DO NOTHING.
  classify.txt: one function turning a SQLSTATE into retry, reconnect, or fail for the codes this module collected.
hints:
  - 'Set CPORT to 6383 so codes.py reaches this task cluster.'
  - 'The subcommands are noretry for noretry.txt, connerr for conn.txt, idempotent for idemp.txt, classify for classify.txt.'
  - 'A deterministic failure gives the same code every run; retrying it changes nothing.'
  - 'A terminated backend raises 57P01 and marks the connection closed; reusing it is a client-side error with no SQLSTATE.'
  - 'An idempotent write with ON CONFLICT DO NOTHING is safe to run again after an ambiguous failure.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ec-t3
  W=/home/learner/lab/ec-t3
  export CPORT=6383
  echo "=== deterministic failures give the same code every run" > $W/noretry.txt
  python3 codes.py noretry >> $W/noretry.txt
  echo "=== a terminated connection, and a closed one reused" > $W/conn.txt
  python3 codes.py connerr >> $W/conn.txt
  echo "=== a plain retry fails; an idempotent write is safe" > $W/idemp.txt
  python3 codes.py idempotent >> $W/idemp.txt
  echo "=== one decision from the SQLSTATE class" > $W/classify.txt
  python3 codes.py classify >> $W/classify.txt
  cd $W
  for F in noretry.txt conn.txt idemp.txt classify.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' noretry.txt conn.txt idemp.txt classify.txt
  ls -1 noretry.txt conn.txt idemp.txt classify.txt
checks:
  - name: "deterministic failures give the same code every run"
    run: cd /home/learner/lab/ec-t3 && test -s noretry.txt && cat noretry.txt
    expect: |
      === deterministic failures give the same code every run
      unique:       run1=23505 run2=23505
      syntax:       run1=42601 run2=42601
      undef table:  run1=42P01 run2=42P01
      undef column: run1=42703 run2=42703
      read-only:    25006 ReadOnlySqlTransaction
  - name: "a terminated connection, and a closed one reused"
    run: cd /home/learner/lab/ec-t3 && test -s conn.txt && cat conn.txt
    expect: |
      === a terminated connection, and a closed one reused
      terminated: 57P01 closed=True
      reuse closed: OperationalError (the connection is closed)
  - name: "a plain retry fails; an idempotent write is safe"
    run: cd /home/learner/lab/ec-t3 && test -s idemp.txt && cat idemp.txt
    expect: |
      === a plain retry fails; an idempotent write is safe
      plain retry:     23505 UniqueViolation
      on-conflict:     ok, rows=0
      rows in table:   1
  - name: "one decision from the SQLSTATE class"
    run: cd /home/learner/lab/ec-t3 && test -s classify.txt && cat classify.txt
    expect: |
      === one decision from the SQLSTATE class
      40001  serialization_failure      -> retry
      40P01  deadlock_detected          -> retry
      08006  connection_failure         -> reconnect
      57P01  admin_shutdown             -> reconnect
      23505  unique_violation           -> fail
      42601  syntax_error               -> fail
      25006  read_only_sql_transaction  -> fail
      57014  query_canceled             -> fail
```
