---
id: retrying-serialization-failures
title: "Retrying serialization failures"
summary: "Every fix in the last three lessons that used an isolation level ended the same way - the server cancels a transaction and the application has to run it again. This lesson writes that loop. It identifies the three error codes worth retrying and the ones that must never be retried, reads the code rather than the message, shows why retrying the statement instead of the whole transaction cannot work, builds a bounded loop with a backoff in shell and then in Python, and then looks at what a retry does to work the database cannot roll back. It ends on MySQL, where a lock wait timeout is a retryable failure that does not carry the retryable code, and SQLite, where one error number means wait and another means start over."
minutes: 50
objectives:
  - Produce the three retryable errors and read the SQLSTATE rather than the message
  - Separate codes that mean try again from codes that mean stop
  - Show why retrying the failed statement inside the transaction cannot work
  - Write a bounded retry loop that re-runs the whole transaction, in shell and in Python
  - Make a retried transaction safe when it has effects the rollback cannot undo
  - Catch the right exception in psycopg, where the two codes have no common parent class
  - Handle MySQL's lock wait timeout, which is retryable but not 40001, and SQLite's two busy codes
sources:
  - title: "PostgreSQL serialization failure handling"
    url: https://www.postgresql.org/docs/18/applevel-consistency.html#SERIALIZABLE-CONSISTENCY
  - title: "PostgreSQL error codes"
    url: https://www.postgresql.org/docs/18/errcodes-appendix.html
resources:
  - kind: reference
    title: "psycopg exception classes"
    url: https://www.psycopg.org/psycopg3/docs/api/errors.html
  - kind: reference
    title: "psql variables"
    url: https://www.postgresql.org/docs/18/app-psql.html#APP-PSQL-VARIABLES
  - kind: reference
    title: "MySQL InnoDB deadlocks"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-deadlocks.html
  - kind: reference
    title: "SQLite result codes"
    url: https://www.sqlite.org/rescode.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Three lessons in a row have ended with the same sentence: the server cancels one of the transactions and the application has to run it again. That sentence is doing a lot of work, and this lesson is about what it actually means in code.

It is not one line. A retry loop that works has to know which failures to retry and which to pass on, has to re-run the whole transaction rather than the statement that failed, has to have a bound so a permanent problem does not become an infinite loop, and has to be honest about any effect the transaction had that a rollback cannot undo. Each of those is a place where real retry loops are wrong.

```console runnable
$ mkdir -p /home/learner/lab/rt-lab && cd /home/learner/lab/rt-lab && rm -f *.log *.sql *.sh *.py *.txt rt.db rt.db-wal rt.db-shm k1 k2 && psql -q -c "DROP TABLE IF EXISTS rt_a" -c "DROP TABLE IF EXISTS rt_log" -c "create table rt_a (id int primary key, v int)" -c "insert into rt_a values (1, 0), (2, 0)" -c "create table rt_log (key text primary key, note text)" 2>/dev/null; mysql learner -N -B -e "drop table if exists rt_m" 2>/dev/null; echo ready
ready
```

```console runnable
$ psql -tA -F '|' -c "select id, v from rt_a order by id"
1|0
2|0
```

## The code, not the message

A loop has to recognise a retryable failure. The messages are not the thing to recognise it by - they differ between the cases, they are translated when the server has a locale for it, and they change between versions. The code does not.

Start with the repeatable read conflict from two lessons ago, written as a script so the error arrives with its code attached.

```console runnable
$ printf '%s\n' '\set VERBOSITY verbose' 'BEGIN ISOLATION LEVEL REPEATABLE READ;' 'select v as cur from rt_a where id = 1 \gset' 'select pg_sleep(4);' 'update rt_a set v = :cur + 1 where id = 1;' 'COMMIT;' > rr.sql && cat rr.sql
\set VERBOSITY verbose
BEGIN ISOLATION LEVEL REPEATABLE READ;
select v as cur from rt_a where id = 1 \gset
select pg_sleep(4);
update rt_a set v = :cur + 1 where id = 1;
COMMIT;
```

The first line is the one that matters here. Without it psql prints the message and nothing else; with it the error line carries the five-character SQLSTATE in front of the message.

```console runnable
$ (sleep 2; psql -q -c "update rt_a set v = 100 where id = 1" > /dev/null 2>&1) & psql -tA -f rr.sql 2>&1 | grep -E "ERROR|^ROLLBACK"; wait
psql:rr.sql:5: ERROR:  40001: could not serialize access due to concurrent update
ROLLBACK
```

The other session committed two seconds in, while this transaction was in its four-second sleep, so the update landed on a row that had changed since the snapshot. That is the error the repeatable read lesson produced, and the code in front of it is the thing to match on.

```console runnable
$ psql -q -c "update rt_a set v = 0" && (sleep 2; psql -q -c "update rt_a set v = 100 where id = 1" > /dev/null 2>&1) & psql -tA -f rr.sql 2>&1 | grep -oE "ERROR:  [0-9A-Z]{5}"; wait
ERROR:  40001
```

Now the other 40001, from a serializable transaction that was identified as a pivot. Two transactions read the total and each write a different row, which is the write skew of the previous lesson.

```console runnable
$ psql -q -c "update rt_a set v = 0" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(v) from rt_a;\n"; sleep 4; printf "update rt_a set v = 1 where id = 1;\nCOMMIT;\n") | psql -tA -v VERBOSITY=verbose > p1.log 2>&1) &
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(v) from rt_a;\n"; sleep 8; printf "update rt_a set v = 1 where id = 2;\nCOMMIT;\n") | psql -tA -v VERBOSITY=verbose > p2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; grep -E "ERROR|DETAIL" p2.log
ERROR:  40001: could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during write.
```

```console runnable
$ cat p1.log p2.log | grep -oE "ERROR:  [0-9A-Z]{5}"
ERROR:  40001
```

Two completely different mechanisms - one a write to a row whose version moved, the other a dependency cycle worked out from what was read - and one code. That is deliberate. A retry loop should not have to know which of them happened, because the response to both is the same.

The third retryable failure is a deadlock, and it has a code of its own. Two transactions take two rows in opposite orders, which is the thing the previous lesson's ORDER BY on a locking read exists to prevent, and which [[locking]] covers from the lock side.

```console runnable
$ psql -q -c "update rt_a set v = 0" && psql -tAc "select deadlocks from pg_stat_database where datname = current_database()" > before.txt && echo "deadlock count noted"
deadlock count noted
```

```console runnable
$ ((printf "BEGIN;\nupdate rt_a set v = v + 1 where id = 1;\n"; sleep 4; printf "update rt_a set v = v + 1 where id = 2;\nCOMMIT;\n") | psql -tA -v VERBOSITY=verbose > d1.log 2>&1) &
$ ((printf "BEGIN;\nupdate rt_a set v = v + 1 where id = 2;\n"; sleep 4; printf "update rt_a set v = v + 1 where id = 1;\nCOMMIT;\n") | psql -tA -v VERBOSITY=verbose > d2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

Which of the two the server picks as the victim is its choice and not something to depend on, so the error is read from whichever log has it.

```console runnable
$ wait; cat d1.log d2.log | grep -m1 "ERROR"
ERROR:  40P01: deadlock detected
```

```console runnable
$ cat d1.log d2.log | grep -oE "ERROR:  [0-9A-Z]{5}"
ERROR:  40P01
```

```console runnable
$ echo "committed: $(cat d1.log d2.log | grep -c '^COMMIT')  rolled back: $(cat d1.log d2.log | grep -c '^ROLLBACK')"
committed: 1  rolled back: 1
```

One of the two always gets through, which is the important property: a deadlock is not a failure of both parties, it is the server breaking a tie so that one of them can proceed. The loser retries and, with the winner gone, succeeds.

Deadlocks are also the one failure in this lesson the server counts for you.

```console runnable
$ echo "deadlocks counted since: $(( $(psql -tAc "select deadlocks from pg_stat_database where datname = current_database()") - $(cat before.txt) ))"
deadlocks counted since: 1
```

There is no equivalent counter for serialization failures. If you want to know how often your application is retrying, the application has to count it, which is a good reason to put that count behind a metric rather than behind a log line nobody reads.

Two settings govern how a deadlock is found at all.

```console runnable
$ psql -tA -F '|' -c "select name, setting, unit, context from pg_settings where name in ('deadlock_timeout', 'log_lock_waits') order by name"
deadlock_timeout|1000|ms|superuser
log_lock_waits|off||superuser
```

The server does not look for a cycle every time a transaction waits - checking is expensive and almost every wait is innocent. It waits a second first, and only then builds the graph. So a deadlock costs the victim at least that second before it is told, which is the practical argument for not creating them. Turning on the second setting makes the server log any wait longer than that same interval, which is how you find the pairs that are nearly deadlocking.

## The codes that mean stop

Not every error from a transaction is a reason to run it again. The clearest case is the one from the previous lesson, where the unique constraint told the loser that somebody else had already done the work.

```console runnable
$ psql -q -c "insert into rt_log values ('k1', 'x')" && printf '%s\n' '\set VERBOSITY verbose' 'BEGIN;' "insert into rt_log values ('k1', 'x');" 'COMMIT;' > dup.sql && psql -tA -f dup.sql 2>&1 | grep -E "ERROR|^ROLLBACK"
psql:dup.sql:3: ERROR:  23505: duplicate key value violates unique constraint "rt_log_pkey"
ROLLBACK
```

Retrying that gets the same answer every time, for as many attempts as the bound allows, and then reports a failure that was knowable on the first attempt. The same is true of a foreign key violation, a check constraint violation, a syntax error and a bad cast: the transaction did not lose a race, it was wrong.

The rule is a short allow list rather than a long deny list. Codes 40001 and 40P01 are retryable. Everything else is not, until you have a specific reason to add it.

One code deserves a mention because it looks like it belongs on the list and does not. If the connection drops while the server is committing, the driver reports that the outcome is unknown - the commit may have happened. Retrying that blindly can apply the work twice, which is the one case where a retry loop needs to look the transaction up rather than run it again.

## psql will tell you the code itself

For scripts, psql keeps the last error in variables, which is more pleasant than parsing its own output.

```console runnable
$ printf '%s\n' '\set ON_ERROR_STOP off' 'select 1/0;' '\echo SQLSTATE= :SQLSTATE' '\echo ERROR= :ERROR' '\echo LAST_ERROR_SQLSTATE= :LAST_ERROR_SQLSTATE' '\echo LAST_ERROR_MESSAGE= :LAST_ERROR_MESSAGE' 'select 1;' '\echo now SQLSTATE= :SQLSTATE' > v.sql && cat v.sql
\set ON_ERROR_STOP off
select 1/0;
\echo SQLSTATE= :SQLSTATE
\echo ERROR= :ERROR
\echo LAST_ERROR_SQLSTATE= :LAST_ERROR_SQLSTATE
\echo LAST_ERROR_MESSAGE= :LAST_ERROR_MESSAGE
select 1;
\echo now SQLSTATE= :SQLSTATE
```

```console runnable
$ psql -tA -f v.sql 2>&1
psql:v.sql:2: ERROR:  division by zero
SQLSTATE= 22012
ERROR= true
LAST_ERROR_SQLSTATE= 22012
LAST_ERROR_MESSAGE= division by zero
1
now SQLSTATE= 00000
```

Four variables, and the last line is the trap in them. SQLSTATE is set after every statement, so a successful one resets it to all zeros - read it immediately after the failure or not at all. The two prefixed with LAST_ERROR keep the last failure for as long as the session lasts, which is what you want for reporting at the end of a script.

## Why you cannot retry the statement

The instinct when a statement fails is to run that statement again. Inside a transaction it is not available.

```console runnable
$ printf '%s\n' 'BEGIN;' 'select 1/0;' 'select 1;' 'select 2;' 'COMMIT;' > ab.sql && psql -tA -f ab.sql 2>&1
BEGIN
psql:ab.sql:2: ERROR:  division by zero
psql:ab.sql:3: ERROR:  current transaction is aborted, commands ignored until end of transaction block
psql:ab.sql:4: ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```

Every statement after the failure is refused for the same reason, and the COMMIT reports a rollback. So there is no point at which a retry of the one statement could run, and there is no savepoint trick either: the repeatable read lesson showed that rewinding to a savepoint does not help, because the snapshot belongs to the transaction and not to the savepoint, whatever else savepoints are good for in [[transactions]].

That is the structural fact the whole loop is built on. The unit of retry is the transaction, from the BEGIN, including the reads. A loop that re-sends only the write is re-sending a decision made from data that has since changed, which is the lost update of two lessons ago wearing a retry loop as a disguise.

## The loop

The transaction is a read, a decision and a write - the shape that needs retrying at all.

```console runnable
$ printf '%s\n' 'BEGIN ISOLATION LEVEL REPEATABLE READ;' 'select v as cur from rt_a where id = 1 \gset' 'select pg_sleep(4);' 'update rt_a set v = :cur + 1 where id = 1;' 'COMMIT;' > txn.sql && cat txn.sql
BEGIN ISOLATION LEVEL REPEATABLE READ;
select v as cur from rt_a where id = 1 \gset
select pg_sleep(4);
update rt_a set v = :cur + 1 where id = 1;
COMMIT;
```

```console runnable
$ printf '%s\n' 'f=${1:-txn.sql}' 'n=${2:-5}' 'i=0' 'while [ $i -lt $n ]; do' '  i=$((i + 1))' '  out=$(psql -tA -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -f $f 2>&1)' '  if [ $? -eq 0 ]; then echo "attempt $i: committed"; exit 0; fi' '  code=$(echo "$out" | grep -oE "ERROR:  [0-9A-Z]{5}" | head -1 | cut -c 9-)' '  case $code in' '    40001|40P01) echo "attempt $i: $code, retrying" ;;' '    *) echo "attempt $i: $code, not retryable"; exit 1 ;;' '  esac' 'done' 'echo "gave up after $i attempts"; exit 1' > retry.sh && cat retry.sh
f=${1:-txn.sql}
n=${2:-5}
i=0
while [ $i -lt $n ]; do
  i=$((i + 1))
  out=$(psql -tA -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -f $f 2>&1)
  if [ $? -eq 0 ]; then echo "attempt $i: committed"; exit 0; fi
  code=$(echo "$out" | grep -oE "ERROR:  [0-9A-Z]{5}" | head -1 | cut -c 9-)
  case $code in
    40001|40P01) echo "attempt $i: $code, retrying" ;;
    *) echo "attempt $i: $code, not retryable"; exit 1 ;;
  esac
done
echo "gave up after $i attempts"; exit 1
```

Every attempt runs the script from its BEGIN, so every attempt re-reads. The two flags on the psql line do the two jobs the loop needs: one makes a failed statement stop the script and set a non-zero exit status, the other puts the code in the output. The loop retries two codes by name, stops on anything else, and has a bound.

```console runnable
$ psql -q -c "update rt_a set v = 0" && (sleep 2; psql -q -c "update rt_a set v = 100 where id = 1" > /dev/null 2>&1) & sh retry.sh txn.sql 5; echo "exit $?"; wait
attempt 1: 40001, retrying
attempt 2: committed
exit 0
```

```console runnable
$ psql -tAc "select v from rt_a where id = 1"
101
```

A hundred and one, which is the other session's hundred plus one. The first attempt read zero and was cancelled; the second read the hundred the other session had committed and added to that. Re-reading is not a detail of the implementation - it is the reason the answer is right.

The bound matters, and it is easy to show what it does.

```console runnable
$ psql -q -c "update rt_a set v = 0" && (sleep 2; psql -q -c "update rt_a set v = 100 where id = 1" > /dev/null 2>&1) & sh retry.sh txn.sql 1; echo "exit $?"; wait
attempt 1: 40001, retrying
gave up after 1 attempts
exit 1
```

With one attempt allowed, the same conflict ends in a reported failure and a non-zero exit status. That is the correct behaviour for a bound being hit: a retry loop with no bound turns a persistent conflict into a process that never returns and never complains, which is strictly worse than failing.

And the non-retryable code stops on the first attempt.

```console runnable
$ sh retry.sh dup.sql 5; echo "exit $?"
attempt 1: 23505, not retryable
exit 1
```

A real loop also waits between attempts, and waits a different amount each time. Two transactions that conflict and retry immediately tend to conflict again, because they are back in the same position at the same moment; a short randomised wait breaks the lockstep. The length is not something to measure in a lesson - what matters is that it grows with the attempt number and has a random component, and that it is bounded by the same attempt count rather than by a wall-clock deadline that leaves the last attempt no time to finish.

## The part a rollback cannot undo

Everything the transaction did inside the database disappeared when it rolled back. Anything it did outside the database did not.

```console runnable
$ rm -f mail.log && printf '%s\n' 'BEGIN ISOLATION LEVEL REPEATABLE READ;' 'select v as cur from rt_a where id = 1 \gset' '\! echo sent >> mail.log' 'select pg_sleep(4);' 'update rt_a set v = :cur + 1 where id = 1;' 'COMMIT;' > bad.sql && cat bad.sql
BEGIN ISOLATION LEVEL REPEATABLE READ;
select v as cur from rt_a where id = 1 \gset
\! echo sent >> mail.log
select pg_sleep(4);
update rt_a set v = :cur + 1 where id = 1;
COMMIT;
```

The third line stands in for the thing a real application does here - send the confirmation, call the payment provider, push to the queue. It runs in the shell, which the database has no control over.

```console runnable
$ psql -q -c "update rt_a set v = 0" && (sleep 2; psql -q -c "update rt_a set v = 100 where id = 1" > /dev/null 2>&1) & sh retry.sh bad.sql 5; wait
attempt 1: 40001, retrying
attempt 2: committed
```

```console runnable
$ cat mail.log
sent
sent
```

Two lines, one customer, one confirmed order. The loop worked exactly as designed and the application is wrong, because the retry re-ran a step that had already taken effect. Note that the effect survives even when nothing commits at all.

```console runnable
$ rm -f mail.log && printf '%s\n' 'BEGIN;' '\! echo sent >> mail.log' 'select 1/0;' 'COMMIT;' > se.sql && psql -q -tA -f se.sql > /dev/null 2>&1; echo "lines in mail.log after a rolled back transaction: $(grep -c '' mail.log)"
lines in mail.log after a rolled back transaction: 1
```

The transaction left no trace in the database and one line in the file. The fix is to move the outside effect out of the retried region entirely - do the database work in the loop, and send the mail once after the loop reports a commit. The same work expressed as a row inside the transaction needs no such care, because the rollback takes it with everything else.

```console runnable
$ psql -q -c "delete from rt_log" && printf '%s\n' 'BEGIN ISOLATION LEVEL REPEATABLE READ;' 'select v as cur from rt_a where id = 1 \gset' "insert into rt_log values ('order-7', 'sent');" 'select pg_sleep(4);' 'update rt_a set v = :cur + 1 where id = 1;' 'COMMIT;' > ins.sql && cat ins.sql
BEGIN ISOLATION LEVEL REPEATABLE READ;
select v as cur from rt_a where id = 1 \gset
insert into rt_log values ('order-7', 'sent');
select pg_sleep(4);
update rt_a set v = :cur + 1 where id = 1;
COMMIT;
```

```console runnable
$ psql -q -c "update rt_a set v = 0" && (sleep 2; psql -q -c "update rt_a set v = 100 where id = 1" > /dev/null 2>&1) & sh retry.sh ins.sql 5; wait
attempt 1: 40001, retrying
attempt 2: committed
```

```console runnable
$ psql -tA -F '|' -c "select key, note from rt_log"
order-7|sent
```

One row after two attempts, with a primary key that would have refused a second. The first attempt's insert was rolled back with the rest of it, so the retry was not a duplicate of anything - it was the only one that happened.

When the retry is at a level you do not control - a client that resends the whole request, a queue that redelivers a message - the row cannot rely on being rolled back, because the earlier attempt may have committed. That is what the conflict clause is for.

```console runnable
$ psql -tAc "insert into rt_log values ('order-8', 'sent') on conflict (key) do nothing"
INSERT 0 1
```

```console runnable
$ psql -tAc "insert into rt_log values ('order-8', 'sent') on conflict (key) do nothing"
INSERT 0 0
```

One inserted, one did nothing, no error either time. The key has to come from the request rather than from the database - an id the caller generated and will send again if it retries - which is the whole of what an idempotency key is.

## The loop from application code

In Python the code arrives on the exception rather than in the text, which removes the parsing. The driver itself is the subject of [[from-application-code]].

```console runnable
$ printf '%s\n' 'import psycopg, time' 'RETRY = {"40001", "40P01"}' 'conn = psycopg.connect("", autocommit=True)' 'conn.isolation_level = psycopg.IsolationLevel.REPEATABLE_READ' 'for i in range(1, 6):' '    try:' '        with conn.transaction():' '            v = conn.execute("select v from rt_a where id = 1").fetchone()[0]' '            time.sleep(4)' '            conn.execute("update rt_a set v = %s where id = 1", (v + 1,))' '        print("attempt", i, "committed")' '        break' '    except psycopg.Error as e:' '        if e.sqlstate not in RETRY:' '            print("attempt", i, e.sqlstate, "not retryable")' '            break' '        print("attempt", i, e.sqlstate, type(e).__name__, "retrying")' '        time.sleep(0.2 * i)' > retry.py && cat retry.py
import psycopg, time
RETRY = {"40001", "40P01"}
conn = psycopg.connect("", autocommit=True)
conn.isolation_level = psycopg.IsolationLevel.REPEATABLE_READ
for i in range(1, 6):
    try:
        with conn.transaction():
            v = conn.execute("select v from rt_a where id = 1").fetchone()[0]
            time.sleep(4)
            conn.execute("update rt_a set v = %s where id = 1", (v + 1,))
        print("attempt", i, "committed")
        break
    except psycopg.Error as e:
        if e.sqlstate not in RETRY:
            print("attempt", i, e.sqlstate, "not retryable")
            break
        print("attempt", i, e.sqlstate, type(e).__name__, "retrying")
        time.sleep(0.2 * i)
```

The loop is outside the block and the block is inside the loop, which is the arrangement the structural fact above demands - every attempt enters a new transaction and re-runs the read. The block is also what handles the rollback: leaving it by exception rolls the transaction back before the handler runs, so the next attempt starts on a clean connection. That is the single most common way a retry loop fails in practice, and here it is not something you can forget.

```console runnable
$ psql -q -c "update rt_a set v = 0" && (sleep 2; psql -q -c "update rt_a set v = 100 where id = 1" > /dev/null 2>&1) & python3 retry.py; wait
attempt 1 40001 SerializationFailure retrying
attempt 2 committed
```

```console runnable
$ psql -tAc "select v from rt_a where id = 1"
101
```

The loop keys on the code rather than on the exception class, and the reason is worth seeing.

```console runnable
$ printf '%s\n' 'import psycopg.errors as e' 'for n in ("SerializationFailure", "DeadlockDetected", "TransactionRollback"):' '    print(n, "->", " < ".join(k.__name__ for k in getattr(e, n).__mro__[1:4]))' 'print("TransactionRollback catches a serialization failure:", issubclass(e.SerializationFailure, e.TransactionRollback))' 'for s in ("40001", "40P01", "23505", "40003"):' '    print(s, "->", e.lookup(s).__name__)' > tree.py && python3 tree.py
SerializationFailure -> OperationalError < DatabaseError < Error
DeadlockDetected -> OperationalError < DatabaseError < Error
TransactionRollback -> OperationalError < DatabaseError < Error
TransactionRollback catches a serialization failure: False
40001 -> SerializationFailure
40P01 -> DeadlockDetected
23505 -> UniqueViolation
40003 -> StatementCompletionUnknown
```

There is a class named after the SQLSTATE class the two codes belong to, and it is not their parent. All three of them hang directly off the same general class, so catching the one with the promising name catches neither of the errors it is named for. A loop written to catch it compiles, runs, and retries nothing.

So there are two correct shapes: catch the two classes by name in one clause, or catch the general class and branch on the code as above. The second is what ports between drivers, since the code is in the standard and the class names are not. The last line of that output also shows what the lookup function is for - handed a code from a log, it names the class, which is how you find out what a code in a traceback actually was.

The attributes carrying all this are on every error.

```console runnable
$ printf '%s\n' 'import psycopg' 'conn = psycopg.connect("")' 'try:' '    conn.execute("select 1/0")' 'except psycopg.Error as e:' '    print("class", type(e).__name__)' '    print("e.sqlstate", e.sqlstate)' '    print("e.diag.sqlstate", e.diag.sqlstate)' '    print("e.diag.severity_nonlocalized", e.diag.severity_nonlocalized)' '    print("transaction status", conn.info.transaction_status.name)' > diag.py && python3 diag.py
class DivisionByZero
e.sqlstate 22012
e.diag.sqlstate 22012
e.diag.severity_nonlocalized ERROR
transaction status INERROR
```

The code is available in two places, and the second of them carries the rest of what the server sent - the detail and hint lines, the constraint name, the table. The last line is the one to look at while debugging a loop that is not recovering: a connection in that state will refuse everything until somebody rolls it back.

## MySQL retries on a code that is not 40001

```console runnable
$ mysql learner -N -B -e "create table rt_m (id int primary key, v int) engine=innodb; insert into rt_m values (1, 0), (2, 0)" && echo created
created
```

```console runnable
$ mysql learner -N -B -e "select @@innodb_lock_wait_timeout, @@innodb_deadlock_detect, @@transaction_isolation"
50	1	REPEATABLE-READ
```

A deadlock behaves as it did in the serializable lesson, and carries the same SQLSTATE PostgreSQL uses.

```console runnable
$ ((printf "begin;\nupdate rt_m set v = v + 1 where id = 1;\n"; sleep 4; printf "update rt_m set v = v + 1 where id = 2;\ncommit;\n") | mysql learner -N -B > n1.log 2>&1) &
$ ((printf "begin;\nupdate rt_m set v = v + 1 where id = 2;\n"; sleep 4; printf "update rt_m set v = v + 1 where id = 1;\ncommit;\n") | mysql learner -N -B > n2.log 2>&1) &
$ until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 2; do sleep 0.1; done; echo "both have written"
both have written
```

```console runnable
$ wait; cat n1.log n2.log | grep -m1 "ERROR"
ERROR 1213 (40001) at line 3: Deadlock found when trying to get lock; try restarting transaction
```

The other retryable failure on this engine is the one the first of those settings governs. A statement that waits too long for a lock is abandoned, and the message says to restart the transaction in so many words.

```console runnable
$ ((printf "begin;\nupdate rt_m set v = v + 1 where id = 1;\n"; sleep 5; printf "commit;\n") | mysql learner -N -B > n3.log 2>&1) &
$ until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 1; do sleep 0.1; done; printf "set innodb_lock_wait_timeout = 2;\nbegin;\nupdate rt_m set v = v + 1 where id = 1;\ncommit;\n" | mysql learner -N -B 2>&1 | head -1; wait
ERROR 1205 (HY000) at line 3: Lock wait timeout exceeded; try restarting transaction
```

The SQLSTATE in the parentheses is the general one, not 40001. So a loop keyed on SQLSTATE alone - the portable shape recommended above - silently fails to retry the most common retryable failure on this engine, which is a far more frequent event than a deadlock. On MySQL the loop has to also match the driver's error number, and the two worth matching are the one from the deadlock and the one from the timeout.

The default of fifty seconds for that timeout is also worth knowing. It is long enough that a request waiting on a lock will usually be abandoned by whatever is upstream first, so the number people actually run is much lower.

## SQLite has two numbers for one message

```console runnable
$ sqlite3 rt.db "pragma journal_mode=wal; create table t (id integer primary key, v int); insert into t values (1, 0);"
wal
```

The failure from the last three lessons is a reader that decides to become a writer after someone else has committed. From Python the error carries a number with more in it than the message has.

```console runnable
$ printf '%s\n' 'import sqlite3, time' 'c = sqlite3.connect("rt.db", timeout=5, isolation_level=None)' 'c.execute("begin")' 'c.execute("select v from t where id = 1").fetchone()' 'open("k2", "w").close()' 'time.sleep(3)' 'try:' '    c.execute("update t set v = v + 1 where id = 1")' 'except sqlite3.Error as e:' '    print("class", type(e).__name__)' '    print("primary code", e.sqlite_errorcode & 255)' '    print("extended code", e.sqlite_errorcode, e.sqlite_errorname)' > snap.py && cat snap.py
import sqlite3, time
c = sqlite3.connect("rt.db", timeout=5, isolation_level=None)
c.execute("begin")
c.execute("select v from t where id = 1").fetchone()
open("k2", "w").close()
time.sleep(3)
try:
    c.execute("update t set v = v + 1 where id = 1")
except sqlite3.Error as e:
    print("class", type(e).__name__)
    print("primary code", e.sqlite_errorcode & 255)
    print("extended code", e.sqlite_errorcode, e.sqlite_errorname)
```

The script touches a file once it has read, so the other connection knows when to commit rather than guessing with a sleep.

```console runnable
$ rm -f k2 && (python3 snap.py > sp.log 2>&1) &
$ until [ -f k2 ]; do sleep 0.1; done; sqlite3 -cmd ".timeout 5000" rt.db "update t set v = 99 where id = 1"; echo "the other connection committed"
the other connection committed
```

```console runnable
$ wait; cat sp.log
class OperationalError
primary code 5
extended code 517 SQLITE_BUSY_SNAPSHOT
```

The low byte is the number everything prints, and the whole number says which kind of busy it was. This one means the connection's snapshot is behind the database and no amount of waiting will fix that, so the only answer is to roll back and start the transaction again. Compare it with an ordinary collision between two writers.

```console runnable
$ printf '%s\n' 'import sqlite3' 'a = sqlite3.connect("rt.db", timeout=0.2, isolation_level=None)' 'a.execute("begin immediate")' 'b = sqlite3.connect("rt.db", timeout=0.2, isolation_level=None)' 'try:' '    b.execute("begin immediate")' 'except sqlite3.Error as e:' '    print("class", type(e).__name__)' '    print("extended code", e.sqlite_errorcode, e.sqlite_errorname)' > busy.py && python3 busy.py
class OperationalError
extended code 5 SQLITE_BUSY
```

Same class, same low byte, different number. This one is a lock held by somebody who will let go, so waiting is exactly the right response and a longer busy timeout would have absorbed it without the application noticing. The distinction is the whole of SQLite's retry policy: the plain code means wait, and the snapshot code means start over.

The command line hides it.

```console runnable
$ ((printf "begin;\nselect v from t where id = 1;\n.system touch k1\n.system sleep 3\nupdate t set v = v + 1 where id = 1;\ncommit;\n") | sqlite3 -cmd ".timeout 5000" rt.db > s1.log 2>&1) &
$ until [ -f k1 ]; do sleep 0.1; done; sqlite3 -cmd ".timeout 5000" rt.db "update t set v = 1 where id = 1"; echo "the other connection committed"
the other connection committed
```

```console runnable
$ wait; cat s1.log
99
Runtime error near line 5: database is locked (5)
```

The same snapshot failure as above, reported with the low byte and the message every busy error uses. That is why a lesson's worth of this is easier to see from a driver than from a shell, and why an application that treats every locked message as a reason to raise its busy timeout will go on failing at exactly the same rate.

```quiz
id: rt-two-mechanisms-one-code
question: "A repeatable read transaction writing a changed row and a serializable transaction identified as a pivot report the same SQLSTATE. Why?"
options:
  - text: Because the response to both is the same - roll back and run the whole transaction again - so a loop should not need to tell them apart
    correct: true
  - text: Because both are implemented by the same check inside the server
    correct: false
  - text: It is an oversight; the codes were separated in a later version
    correct: false
  - text: Because both are caused by a write to a row another transaction wrote
    correct: false
explain: "One is a write to a row whose version moved and the other is a dependency cycle worked out from what was read. Two mechanisms, one code, deliberately - the loop keys on the code and does the same thing either way."
```

```quiz
id: rt-deadlock-code
question: "What distinguishes a deadlock from the other two retryable failures?"
options:
  - text: It has its own code, one of the two transactions always gets through, and the server counts it in pg_stat_database
    correct: true
  - text: It cannot be retried, because retrying recreates the same cycle
    correct: false
  - text: It is reported to both transactions, so both must retry
    correct: false
  - text: It only happens at serializable
    correct: false
explain: "A deadlock is the server breaking a tie so that one party can proceed - the loser retries and, with the winner gone, succeeds. It is also the only failure here with a counter: serialization failures are counted nowhere, so the application has to count them."
```

```quiz
id: rt-deadlock-timeout
question: "Why does a deadlock cost the victim at least a second before it is told?"
options:
  - text: The server does not look for a cycle on every wait - it waits deadlock_timeout first, then builds the graph
    correct: true
  - text: The victim's statement is retried internally once before the error is raised
    correct: false
  - text: The lock manager polls once a second
    correct: false
  - text: The error has to be written to the log before it is sent
    correct: false
explain: "Checking is expensive and almost every wait is innocent, so the check is deferred. Turning on log_lock_waits logs any wait longer than that same interval, which is how you find the pairs that are nearly deadlocking."
```

```quiz
id: rt-not-retryable
question: "A retry loop is handed a duplicate key violation. What should it do?"
options:
  - text: Stop and report - the transaction did not lose a race, it was wrong, and every attempt gets the same answer
    correct: true
  - text: Retry, since a concurrent insert caused it and the row may be gone by the next attempt
    correct: false
  - text: Retry once without the conflicting row
    correct: false
  - text: Retry with a longer backoff, since this is a contention failure
    correct: false
explain: "The rule is a short allow list, not a long deny list: 40001 and 40P01 are retryable and everything else is not until there is a specific reason. Retrying 23505 burns the bound and then reports a failure that was knowable on the first attempt."
```

```quiz
id: rt-sqlstate-variable
question: "A psql script reads :SQLSTATE two statements after the one that failed. What does it get?"
options:
  - text: 00000, because SQLSTATE is set after every statement and a successful one resets it
    correct: true
  - text: The failed statement's code, which persists until the session ends
    correct: false
  - text: An empty string, because the variable is only set on error
    correct: false
  - text: The code of the most recent statement that returned rows
    correct: false
explain: "Read SQLSTATE immediately after the failure or not at all. The two variables prefixed with LAST_ERROR keep the last failure for the life of the session, which is what you want for reporting at the end of a script."
```

```quiz
id: rt-statement-retry
question: "Why can a loop not simply re-send the statement that failed?"
options:
  - text: Every statement after the failure is refused until the transaction block ends, and a savepoint does not help because the snapshot belongs to the transaction
    correct: true
  - text: The statement would succeed but the commit would still fail
    correct: false
  - text: It can, as long as the statement is wrapped in a savepoint
    correct: false
  - text: The server forgets the statement text once it has failed
    correct: false
explain: "The unit of retry is the transaction, from the BEGIN, including the reads. A loop that re-sends only the write is re-sending a decision made from data that has since changed, which is a lost update wearing a retry loop as a disguise."
```

```quiz
id: rt-side-effect
question: "A retried transaction sends a confirmation email from inside the attempt. The first attempt is cancelled and the second commits. What happened?"
options:
  - text: Two emails and one order - the rollback undid the database work and had no power over the email
    correct: true
  - text: One email, because the rollback cancelled the send
    correct: false
  - text: One email, because the retry detected that the step had already run
    correct: false
  - text: No email, because the attempt that sent it never committed
    correct: false
explain: "The effect survives even when nothing commits at all. Do the database work in the loop and the outside effect once after the loop reports a commit; work expressed as a row inside the transaction needs no such care, because the rollback takes it along."
```

```quiz
id: rt-psycopg-class
question: "In psycopg, what does a loop that catches TransactionRollback retry?"
options:
  - text: Nothing - it is not a parent of SerializationFailure or DeadlockDetected, which hang directly off the same general class
    correct: true
  - text: Both of them, since it is named after the SQLSTATE class they belong to
    correct: false
  - text: Deadlocks only
    correct: false
  - text: Both of them, plus unique violations
    correct: false
explain: "The promising name catches neither error it is named for, and the loop compiles and runs and retries nothing. Catch the two classes by name, or catch the general class and branch on e.sqlstate - the second is what ports, because the code is in the standard and the class names are not."
```

```quiz
id: rt-mysql-timeout
question: "A loop keyed only on SQLSTATE runs against MySQL. Which retryable failure does it miss?"
options:
  - text: The lock wait timeout, which reports the general SQLSTATE rather than 40001
    correct: true
  - text: The deadlock, which reports no SQLSTATE at all
    correct: false
  - text: None - both retryable failures carry 40001
    correct: false
  - text: The serialization failure, which MySQL does not report
    correct: false
explain: "A deadlock carries 40001 on both engines, but a lock wait timeout carries HY000 - and on this engine a timeout is far more common than a deadlock. On MySQL the loop must also match the driver's error numbers for the two cases."
```

```mistakes
- mistake: Matching the error message text to decide whether to retry.
  fix: Match the SQLSTATE. Messages differ between the cases, are translated, and change between versions; the code does not.
- mistake: Running psql without verbose output and then trying to find the code.
  fix: Set VERBOSITY to verbose, or read the psql variable for the last error. The default output has the message and no code.
- mistake: Retrying the statement that failed instead of the whole transaction.
  fix: Every statement after the failure is refused until the block ends, and the unit of retry is the transaction including its reads.
- mistake: Rewinding to a savepoint and trying again inside the same transaction.
  fix: The snapshot belongs to the transaction. Roll the whole thing back and start again.
- mistake: Writing the loop with no bound.
  fix: An unbounded loop turns a persistent conflict into a process that never returns and never complains, which is worse than failing.
- mistake: Retrying every error, or retrying a duplicate key violation.
  fix: Use a short allow list. 40001 and 40P01 are retryable; everything else needs a specific reason.
- mistake: Retrying immediately with no wait between attempts.
  fix: Two transactions that retry in lockstep conflict again. Wait a little longer each attempt, with a random component.
- mistake: Sending the mail or calling the payment provider from inside the retried transaction.
  fix: The rollback has no power over it, so a retry does it twice. Do it once after the loop reports a commit, or make it idempotent with a key from the request.
- mistake: Catching TransactionRollback in psycopg and expecting it to cover both codes.
  fix: It is not their parent. Catch SerializationFailure and DeadlockDetected by name, or branch on e.sqlstate.
- mistake: Retrying on a connection that was never rolled back.
  fix: It refuses every statement until it is. A transaction context manager does the rollback on the way out, which is why it is worth using.
```

## Practice

```task
id: xr-read-the-code
title: Three failures, three codes
goal: |
  Work in `/home/learner/lab/rt-lab/one`. The table `xr_a (id int primary key, v int)` holds two rows
  of zero.

  Produce a repeatable read write conflict: a transaction that reads row 1, pauses while another
  session commits a change to it, and then writes it. Record the SQLSTATE.

  Produce a serializable pivot cancellation: two transactions that each read the total and each write
  a different row. Record the SQLSTATE.

  Produce a deadlock: two transactions that take rows 1 and 2 in opposite orders. Record the SQLSTATE,
  and how many of the two transactions committed.

  Write four files, each holding one line:

  - `rr.txt`: the five-character code from the repeatable read conflict.
  - `ss.txt`: the five-character code from the serializable cancellation.
  - `dl.txt`: the five-character code from the deadlock.
  - `won.txt`: the number of the two deadlocked transactions that committed.
folder: /home/learner/lab/rt-lab/one
setup: |
  mkdir -p /home/learner/lab/rt-lab/one
  rm -f /home/learner/lab/rt-lab/one/*.txt /home/learner/lab/rt-lab/one/*.log /home/learner/lab/rt-lab/one/*.sql
  psql -q -c "DROP TABLE IF EXISTS xr_a" -c "create table xr_a (id int primary key, v int)" -c "insert into xr_a values (1, 0), (2, 0)" 2>/dev/null
hints:
  - 'Pass VERBOSITY=verbose to psql so the error line carries the code in front of the message.'
  - 'A grep for the code on its own is easier to write than one that strips the message off the line.'
  - 'Which transaction the server picks as the deadlock victim is its choice, so read the error from whichever log has it.'
checks:
  - name: The repeatable read conflict's code
    run: cd /home/learner/lab/rt-lab/one && test -s rr.txt && cat rr.txt
    expect: |
      40001
  - name: The serializable cancellation's code
    run: cd /home/learner/lab/rt-lab/one && test -s ss.txt && cat ss.txt
    expect: |
      40001
  - name: The deadlock's code
    run: cd /home/learner/lab/rt-lab/one && test -s dl.txt && cat dl.txt
    expect: |
      40P01
  - name: One of the two deadlocked transactions got through
    run: cd /home/learner/lab/rt-lab/one && test -s won.txt && cat won.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/rt-lab/one
  printf '%s\n' 'BEGIN ISOLATION LEVEL REPEATABLE READ;' 'select v as cur from xr_a where id = 1 \gset' 'select pg_sleep(4);' 'update xr_a set v = :cur + 1 where id = 1;' 'COMMIT;' > r.sql
  (sleep 2; psql -q -c "update xr_a set v = 100 where id = 1" > /dev/null 2>&1) &
  psql -tA -v VERBOSITY=verbose -f r.sql 2>&1 | grep -oE "[0-9A-Z]{5}: could not serialize" | cut -c 1-5 > rr.txt
  wait
  psql -q -c "update xr_a set v = 0"
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(v) from xr_a;\n"; sleep 4; printf "update xr_a set v = 1 where id = 1;\nCOMMIT;\n") | psql -tA -v VERBOSITY=verbose > q1.log 2>&1) &
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(v) from xr_a;\n"; sleep 8; printf "update xr_a set v = 1 where id = 2;\nCOMMIT;\n") | psql -tA -v VERBOSITY=verbose > q2.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  cat q1.log q2.log | grep -oE "ERROR:  [0-9A-Z]{5}" | head -1 | cut -c 9- > ss.txt
  psql -q -c "update xr_a set v = 0"
  ((printf "BEGIN;\nupdate xr_a set v = v + 1 where id = 1;\n"; sleep 4; printf "update xr_a set v = v + 1 where id = 2;\nCOMMIT;\n") | psql -tA -v VERBOSITY=verbose > e1.log 2>&1) &
  ((printf "BEGIN;\nupdate xr_a set v = v + 1 where id = 2;\n"; sleep 4; printf "update xr_a set v = v + 1 where id = 1;\nCOMMIT;\n") | psql -tA -v VERBOSITY=verbose > e2.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  cat e1.log e2.log | grep -oE "ERROR:  [0-9A-Z]{5}" | head -1 | cut -c 9- > dl.txt
  cat e1.log e2.log | grep -c "^COMMIT" > won.txt
  cat rr.txt ss.txt dl.txt won.txt
```

```task
id: xr-write-the-loop
title: A loop with a bound
goal: |
  Work in `/home/learner/lab/rt-lab/two`. The table `xr_b (id int primary key, v int)` holds one row
  with a value of zero, and `xr_k (key text primary key)` is empty with one row already inserted under
  the key dup.

  Write a script `txn.sql` that opens a repeatable read transaction, reads row 1 into a variable,
  pauses four seconds, writes the read value plus one back, and commits.

  Write a loop `loop.sh` that runs a script given as its first argument up to a number of attempts
  given as its second. On success it prints one line saying which attempt committed. On a failure
  whose code is 40001 or 40P01 it prints the attempt number and the code and tries again. On any other
  code it prints the attempt number and the code, says it is not retryable, and stops. If the attempts
  run out it says so.

  Run the loop on `txn.sql` with five attempts, while another session commits a change to row 1 two
  seconds in, and keep everything it printed. Then record the row's final value.

  Run the loop with one attempt against the same competitor, and keep its last line.

  Run the loop on a script that inserts the key dup into `xr_k`, and keep its first line.

  Write four files:

  - `loop.txt`: the two lines from the five-attempt run.
  - `value.txt`: one line, the row's value after that run.
  - `bound.txt`: one line, the last line of the one-attempt run.
  - `stop.txt`: one line, the first line of the duplicate-key run.
folder: /home/learner/lab/rt-lab/two
setup: |
  mkdir -p /home/learner/lab/rt-lab/two
  rm -f /home/learner/lab/rt-lab/two/*.txt /home/learner/lab/rt-lab/two/*.log /home/learner/lab/rt-lab/two/*.sql /home/learner/lab/rt-lab/two/*.sh
  psql -q -c "DROP TABLE IF EXISTS xr_b" -c "DROP TABLE IF EXISTS xr_k" -c "create table xr_b (id int primary key, v int)" -c "insert into xr_b values (1, 0)" -c "create table xr_k (key text primary key)" -c "insert into xr_k values ('dup')" 2>/dev/null
hints:
  - 'ON_ERROR_STOP makes a failed statement stop the script and give psql a non-zero exit status, which is what the loop tests.'
  - 'Capture the output into a variable so you can test the status and then search the text for the code.'
  - 'The final value is the competitor''s value plus one, because the second attempt re-read.'
checks:
  - name: The loop retried once and then committed
    run: cd /home/learner/lab/rt-lab/two && test -s loop.txt && cat loop.txt
    expect: |
      attempt 1: 40001, retrying
      attempt 2: committed
  - name: The retry re-read, so the value built on the other session's write
    run: cd /home/learner/lab/rt-lab/two && test -s value.txt && cat value.txt
    expect: |
      101
  - name: The bound was reported rather than exceeded
    run: cd /home/learner/lab/rt-lab/two && test -s bound.txt && cat bound.txt
    match: 'gave up after 1 attempts?'
  - name: A duplicate key stopped the loop on the first attempt
    run: cd /home/learner/lab/rt-lab/two && test -s stop.txt && cat stop.txt
    expect: |
      attempt 1: 23505, not retryable
solution: |
  cd /home/learner/lab/rt-lab/two
  printf '%s\n' 'BEGIN ISOLATION LEVEL REPEATABLE READ;' 'select v as cur from xr_b where id = 1 \gset' 'select pg_sleep(4);' 'update xr_b set v = :cur + 1 where id = 1;' 'COMMIT;' > txn.sql
  printf '%s\n' 'f=$1' 'n=$2' 'i=0' 'while [ $i -lt $n ]; do' '  i=$((i + 1))' '  out=$(psql -tA -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -f $f 2>&1)' '  if [ $? -eq 0 ]; then echo "attempt $i: committed"; exit 0; fi' '  code=$(echo "$out" | grep -oE "ERROR:  [0-9A-Z]{5}" | head -1 | cut -c 9-)' '  case $code in' '    40001|40P01) echo "attempt $i: $code, retrying" ;;' '    *) echo "attempt $i: $code, not retryable"; exit 1 ;;' '  esac' 'done' 'echo "gave up after $i attempts"; exit 1' > loop.sh
  printf '%s\n' 'BEGIN;' "insert into xr_k values ('dup');" 'COMMIT;' > dup.sql
  psql -q -c "update xr_b set v = 0"
  (sleep 2; psql -q -c "update xr_b set v = 100 where id = 1" > /dev/null 2>&1) &
  sh loop.sh txn.sql 5 > loop.txt
  wait
  psql -tAc "select v from xr_b where id = 1" > value.txt
  psql -q -c "update xr_b set v = 0"
  (sleep 2; psql -q -c "update xr_b set v = 100 where id = 1" > /dev/null 2>&1) &
  sh loop.sh txn.sql 1 | tail -1 > bound.txt
  wait
  sh loop.sh dup.sql 5 | head -1 > stop.txt
  cat loop.txt value.txt bound.txt stop.txt
```

```task
id: xr-safe-to-retry
title: What a retry does twice
goal: |
  Work in `/home/learner/lab/rt-lab/three`. The table `xr_c (id int primary key, v int)` holds one row
  with a value of zero and `xr_d (key text primary key, note text)` is empty. There is a loop script
  `loop.sh` already written, which takes a script name and a number of attempts and behaves as in the
  previous task.

  Write a script that opens a repeatable read transaction, reads row 1 of `xr_c`, appends one line to a
  file `out.log` using the psql shell escape, pauses four seconds, writes the read value plus one, and
  commits. Run the loop on it with five attempts while another session commits a change to row 1 two
  seconds in. Record how many lines `out.log` ended up with.

  Write a second script that does the same work but records it as a row in `xr_d` instead of a line in
  the file. Run the loop on it the same way. Record how many rows `xr_d` ended up with.

  Then show the idempotent form: run the same insert into `xr_d` twice from the command line with a
  conflict clause that does nothing on a clash, keeping the command tag each one reported.

  Write four files, each holding one line:

  - `outside.txt`: the number of lines in `out.log` after the first run.
  - `inside.txt`: the number of rows in `xr_d` after the second run.
  - `first.txt`: the command tag from the first conflict-clause insert.
  - `second.txt`: the command tag from the second.
folder: /home/learner/lab/rt-lab/three
setup: |
  mkdir -p /home/learner/lab/rt-lab/three
  rm -f /home/learner/lab/rt-lab/three/*.txt /home/learner/lab/rt-lab/three/*.log /home/learner/lab/rt-lab/three/*.sql
  psql -q -c "DROP TABLE IF EXISTS xr_c" -c "DROP TABLE IF EXISTS xr_d" -c "create table xr_c (id int primary key, v int)" -c "insert into xr_c values (1, 0)" -c "create table xr_d (key text primary key, note text)" 2>/dev/null
  printf '%s\n' 'f=$1' 'n=$2' 'i=0' 'while [ $i -lt $n ]; do' '  i=$((i + 1))' '  out=$(psql -tA -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -f $f 2>&1)' '  if [ $? -eq 0 ]; then echo "attempt $i: committed"; exit 0; fi' '  code=$(echo "$out" | grep -oE "ERROR:  [0-9A-Z]{5}" | head -1 | cut -c 9-)' '  case $code in' '    40001|40P01) echo "attempt $i: $code, retrying" ;;' '    *) echo "attempt $i: $code, not retryable"; exit 1 ;;' '  esac' 'done' 'echo "gave up after $i attempts"; exit 1' > /home/learner/lab/rt-lab/three/loop.sh
hints:
  - 'The shell escape in psql is a backslash followed by an exclamation mark, and what it runs is not part of the transaction.'
  - 'Both runs take two attempts, so the two counts show the difference between an effect the rollback owns and one it does not.'
  - 'Use the same key for both conflict-clause inserts, and a key the earlier run did not already use.'
checks:
  - name: The outside effect happened once per attempt
    run: cd /home/learner/lab/rt-lab/three && test -s outside.txt && cat outside.txt
    expect: |
      2
  - name: The row inside the transaction happened once
    run: cd /home/learner/lab/rt-lab/three && test -s inside.txt && cat inside.txt
    expect: |
      1
  - name: The first idempotent insert added a row
    run: cd /home/learner/lab/rt-lab/three && test -s first.txt && cat first.txt
    expect: |
      INSERT 0 1
  - name: The second did nothing and did not fail
    run: cd /home/learner/lab/rt-lab/three && test -s second.txt && cat second.txt
    expect: |
      INSERT 0 0
solution: |
  cd /home/learner/lab/rt-lab/three
  rm -f out.log
  printf '%s\n' 'BEGIN ISOLATION LEVEL REPEATABLE READ;' 'select v as cur from xr_c where id = 1 \gset' '\! echo sent >> out.log' 'select pg_sleep(4);' 'update xr_c set v = :cur + 1 where id = 1;' 'COMMIT;' > bad.sql
  printf '%s\n' 'BEGIN ISOLATION LEVEL REPEATABLE READ;' 'select v as cur from xr_c where id = 1 \gset' "insert into xr_d values ('order-1', 'sent');" 'select pg_sleep(4);' 'update xr_c set v = :cur + 1 where id = 1;' 'COMMIT;' > good.sql
  psql -q -c "update xr_c set v = 0"
  (sleep 2; psql -q -c "update xr_c set v = 100 where id = 1" > /dev/null 2>&1) &
  sh loop.sh bad.sql 5 > /dev/null
  wait
  grep -c '' out.log > outside.txt
  psql -q -c "update xr_c set v = 0"
  (sleep 2; psql -q -c "update xr_c set v = 100 where id = 1" > /dev/null 2>&1) &
  sh loop.sh good.sql 5 > /dev/null
  wait
  psql -tAc "select count(*) from xr_d" > inside.txt
  psql -tAc "insert into xr_d values ('order-9', 'sent') on conflict (key) do nothing" > first.txt
  psql -tAc "insert into xr_d values ('order-9', 'sent') on conflict (key) do nothing" > second.txt
  cat outside.txt inside.txt first.txt second.txt
```
