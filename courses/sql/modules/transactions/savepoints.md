---
id: savepoints
title: "Savepoints"
summary: "A savepoint is a mark inside a transaction that you can rewind to without losing the transaction. It is what makes the recovery in the previous lesson possible, and it is also the mechanism hiding behind three things that look nothing like savepoints - a PL/pgSQL exception handler, a psql variable, and a driver block that nests. This lesson establishes the three statements and the one surprising rule about names, then measures what a savepoint costs in the one currency that matters, which is transaction ids: a hundred savepoints in one transaction consume a hundred and one of them, and so does a hundred-iteration loop with an exception handler in it. That is the number to have in mind before putting a handler inside a loop over a large table."
minutes: 50
objectives:
  - Use SAVEPOINT, ROLLBACK TO SAVEPOINT and RELEASE SAVEPOINT and read their command tags
  - Say what RELEASE does and does not do
  - Explain how savepoint names nest, shadow each other and disappear
  - Show that rewinding to a savepoint keeps the savepoint and releases what the rewound work held
  - Measure the transaction ids a savepoint consumes and say when that matters
  - Name the three mechanisms that create savepoints without a SAVEPOINT statement
  - Contrast the savepoint rules in MySQL and SQLite with PostgreSQL
sources:
  - title: "PostgreSQL SAVEPOINT"
    url: https://www.postgresql.org/docs/18/sql-savepoint.html
  - title: "PostgreSQL subtransactions and the transaction id"
    url: https://www.postgresql.org/docs/18/transaction-id.html
resources:
  - kind: reference
    title: "PostgreSQL RELEASE SAVEPOINT"
    url: https://www.postgresql.org/docs/18/sql-release-savepoint.html
  - kind: reference
    title: "MySQL SAVEPOINT and ROLLBACK TO SAVEPOINT"
    url: https://dev.mysql.com/doc/refman/8.4/en/savepoint.html
  - kind: reference
    title: "SQLite SAVEPOINT"
    url: https://www.sqlite.org/lang_savepoint.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The previous lesson got out of an aborted transaction with a savepoint and left the mechanism unexplained. This lesson explains it, and then measures it, because a savepoint is one of those features that is free to write and not free to use.

The idea is simple enough. Inside a transaction you can plant a named mark, carry on, and later rewind to that mark - undoing everything after it while keeping everything before it and keeping the transaction itself open. Under the surface each mark starts a subtransaction, which is a real transaction with its own identity, and that is where the cost comes from.

```console runnable
$ mkdir -p /home/learner/lab/sp-lab && cd /home/learner/lab/sp-lab && rm -f *.sql sp.db && psql -q -c "DROP TABLE IF EXISTS sp_t" -c "DROP TABLE IF EXISTS sp_n" 2>/dev/null; mysql learner -N -B -e "drop table if exists sp_m; drop table if exists sp_dd" 2>/dev/null; echo ready
ready
```

```console runnable
$ psql -q -c "create table sp_t (id int primary key)" -c "insert into sp_t values (1)" && psql -q -tAc "select string_agg(id::text, ',' order by id) from sp_t"
1
```

## The three statements

`SAVEPOINT` plants a mark, `ROLLBACK TO SAVEPOINT` rewinds to it, and `RELEASE SAVEPOINT` forgets it. Here is the first one in use, with the command tags visible so every step is accounted for.

```console runnable
$ psql -tA -c "BEGIN" -c "insert into sp_t values (2)" -c "savepoint s1" -c "insert into sp_t values (3)" -c "rollback to savepoint s1" -c "insert into sp_t values (4)" -c "COMMIT"
BEGIN
INSERT 0 1
SAVEPOINT
INSERT 0 1
ROLLBACK
INSERT 0 1
COMMIT
```

Three inserts, one rewind, one commit. The tag for the rewind is `ROLLBACK`, which is the same tag a full rollback reports - the server does not distinguish them in the tag, so the only way to know which happened is to know what you sent.

```console runnable
$ psql -q -tAc "select string_agg(id::text, ',' order by id) from sp_t"
1,2,4
```

The row inserted before the savepoint survived, the one after it did not, and the one after the rewind did. That is the whole feature.

The `SAVEPOINT` keyword is optional in the other two statements, and the short forms are what you will see in most code.

```console runnable
$ psql -tA -c "BEGIN" -c "savepoint s1" -c "rollback to s1" -c "release s1" -c "COMMIT"
BEGIN
SAVEPOINT
ROLLBACK
RELEASE
COMMIT
```

All three statements need a transaction block, and all three say so in the same words if they do not have one.

```console runnable
$ psql -tA -c "savepoint s1" -c "release savepoint s1" -c "rollback to savepoint s1" 2>&1
ERROR:  SAVEPOINT can only be used in transaction blocks
ERROR:  RELEASE SAVEPOINT can only be used in transaction blocks
ERROR:  ROLLBACK TO SAVEPOINT can only be used in transaction blocks
```

Three refusals, because each `-c` option arrived with no transaction open. Worth noticing for later: this is a point where two of the three engines at the end of the lesson disagree with PostgreSQL.

## RELEASE neither commits nor undoes

`RELEASE SAVEPOINT` is the statement people guess wrong about. It does not commit the work done since the savepoint, and it does not undo it. It discards the mark, and the work merges into the enclosing transaction exactly as if the savepoint had never been planted.

```console runnable
$ psql -q -c "truncate sp_t" -c "insert into sp_t values (1)" && psql -q -tA -c "BEGIN; savepoint s1; insert into sp_t values (2); release savepoint s1; COMMIT" && psql -q -tAc "select string_agg(id::text, ',' order by id) from sp_t"
1,2
```

The row is there, and it is there because of the `COMMIT`, not because of the `RELEASE`. Had the transaction rolled back afterwards, the released work would have gone with it.

What `RELEASE` does change is that the name is gone.

```console runnable
$ psql -tA -c "BEGIN" -c "savepoint s1" -c "insert into sp_t values (3)" -c "release savepoint s1" -c "rollback to savepoint s1" -c "ROLLBACK" 2>&1
BEGIN
SAVEPOINT
INSERT 0 1
RELEASE
ERROR:  savepoint "s1" does not exist
ROLLBACK
```

So releasing is how you say that a stretch of work is settled and will not need rewinding. In a long transaction that matters, because every live savepoint is a subtransaction the backend is still tracking.

## The names form a stack

Savepoints nest, and the rule is the one a stack gives you: rewinding to a savepoint discards every savepoint planted after it. Not just the work - the names too.

```console runnable
$ psql -q -c "truncate sp_t" -c "insert into sp_t values (1)" && psql -tA -c "BEGIN" -c "savepoint a" -c "insert into sp_t values (10)" -c "savepoint b" -c "insert into sp_t values (20)" -c "rollback to savepoint a" -c "rollback to savepoint b" -c "insert into sp_t values (30)" -c "COMMIT" 2>&1
BEGIN
SAVEPOINT
INSERT 0 1
SAVEPOINT
INSERT 0 1
ROLLBACK
ERROR:  savepoint "b" does not exist
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```

Read the last four lines carefully, because this is the trap. The rewind to `a` worked. The rewind to `b` failed, because `b` was planted after `a` and went away with it. That failure is an ordinary statement error, so it aborted the transaction - which means the insert after it earned the message from the previous lesson, and the `COMMIT` reported `ROLLBACK`.

```console runnable
$ psql -q -tAc "select string_agg(id::text, ',' order by id) from sp_t"
1
```

Nothing survived. An out-of-order rewind does not fail safely: it costs the whole transaction. Code that rewinds to a name it is not certain about needs to track which savepoints are still live, which is exactly the bookkeeping a driver block does for you.

Releasing an outer savepoint has the same effect on the names above it.

```console runnable
$ psql -tA -c "BEGIN" -c "savepoint a" -c "savepoint b" -c "release savepoint a" -c "rollback to savepoint b" -c "ROLLBACK" 2>&1
BEGIN
SAVEPOINT
SAVEPOINT
RELEASE
ERROR:  savepoint "b" does not exist
ROLLBACK
```

## A name can be used twice

Nothing stops you planting two savepoints with the same name, and when you do, the new one shadows the old. A rewind finds the most recent.

```console runnable
$ psql -q -c "truncate sp_t" -c "insert into sp_t values (1)" && psql -q -tA -c "BEGIN; savepoint s; insert into sp_t values (2); savepoint s; insert into sp_t values (3); rollback to savepoint s; insert into sp_t values (4); COMMIT" && psql -q -tAc "select string_agg(id::text, ',' order by id) from sp_t"
1,2,4
```

The row inserted between the two marks survived, so the rewind went to the second `s` and not the first. And because the names are a stack rather than a map, releasing the second one uncovers the first.

```console runnable
$ psql -q -c "truncate sp_t" -c "insert into sp_t values (1)" && psql -q -tA -c "BEGIN; savepoint s; insert into sp_t values (2); savepoint s; insert into sp_t values (3); release savepoint s; rollback to savepoint s; insert into sp_t values (4); COMMIT" && psql -q -tAc "select string_agg(id::text, ',' order by id) from sp_t"
1,4
```

The same statements as before plus one `RELEASE`, and now the rewind reached back past both inserts. This is a good reason to generate savepoint names rather than reuse a favourite one in a helper function, because a function that plants `sp` and rewinds to `sp` will rewind to its caller mark if the caller used the same word.

## Rewinding does not consume the savepoint

A rewind leaves the mark in place, so you can rewind to the same savepoint repeatedly.

```console runnable
$ psql -q -c "truncate sp_t" -c "insert into sp_t values (1)" && psql -q -tA -c "BEGIN; savepoint s1; insert into sp_t values (2); rollback to savepoint s1; insert into sp_t values (3); rollback to savepoint s1; insert into sp_t values (4); COMMIT" && psql -q -tAc "select string_agg(id::text, ',' order by id) from sp_t"
1,4
```

Two inserts were attempted and discarded, the third survived, and the savepoint was still there for the second rewind. That is what makes a retry loop possible: rewind, try something else, rewind again.

Names are identifiers, so they fold to lower case unless you quote them.

```console runnable
$ psql -tA -c "BEGIN" -c "savepoint S1" -c "rollback to savepoint s1" -c "COMMIT" 2>&1 | tail -2
ROLLBACK
COMMIT
```

## The rescue these exist for

Put the pieces together and you have the recovery from the previous lesson, which is the reason most people meet savepoints at all.

```console runnable
$ psql -q -c "truncate sp_t" -c "insert into sp_t values (1)" && psql -tA -c "BEGIN" -c "savepoint s1" -c "insert into sp_t values (1)" -c "rollback to savepoint s1" -c "insert into sp_t values (3)" -c "COMMIT" 2>&1
BEGIN
SAVEPOINT
ERROR:  duplicate key value violates unique constraint "sp_t_pkey"
DETAIL:  Key (id)=(1) already exists.
ROLLBACK
INSERT 0 1
COMMIT
```

```console runnable
$ psql -q -tAc "select string_agg(id::text, ',' order by id) from sp_t"
1,3
```

The duplicate aborted the transaction, the rewind cleared the aborted state, and the work carried on in the same transaction. Note which statement did the clearing - `ROLLBACK TO SAVEPOINT` is one of the four the aborted state accepts, and it is the only one of the four that does not end the transaction.

## What the rewound work stops holding

A subtransaction that is rewound away takes its locks with it. That is worth seeing, because it is the same measurement the previous lesson made on an aborted transaction and the answer is the same for a reason.

```console runnable
$ psql -q -c "truncate sp_t" -c "insert into sp_t values (1)" && psql -q -tAc "select string_agg(id::text, ',' order by id) from sp_t"
1
```

```console runnable
$ ((printf "BEGIN;\nsavepoint s1;\nupdate sp_t set id = 5 where id = 1;\nrollback to savepoint s1;\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -c "select count(*) from pg_locks l join pg_stat_activity a on a.pid = l.pid where a.state = 'idle in transaction' and l.relation = 'sp_t'::regclass"
0
```

The session is in a healthy open transaction - not the aborted state - and it holds no lock on the table at all. The update took one, the rewind discarded the subtransaction that held it, and the parent transaction never touched the table itself, so nothing is left. Another session can write the row immediately.

```console runnable
$ psql -q -tA -c "update sp_t set id = 7 where id = 1" -c "select string_agg(id::text, ',' order by id) from sp_t" -c "select state from pg_stat_activity where state like 'idle in transaction%'"
7
idle in transaction
```

```console runnable
$ wait; psql -q -tAc "select string_agg(id::text, ',' order by id) from sp_t"
7
```

So a savepoint is a real unit of work with a real lifetime, and rewinding it releases what it acquired. The practical use is a long transaction that needs to touch something contended briefly: wrap that part in a savepoint and rewind it, and the lock goes rather than being held to the end. [[locking]] has more on which locks are worth that care.

## What a savepoint costs

The cost is not in the statement. It is in the subtransaction, and the currency is transaction ids.

First, a detail that makes the measurement awkward: the function from the first lesson in this module reports the top-level transaction id, not the subtransaction one.

```console runnable
$ psql -q -tA -c "BEGIN; create temp table sp_x as select pg_current_xact_id() t; savepoint s1; insert into sp_t values (8); select pg_current_xact_id() = (select t from sp_x) as same_id_inside_the_subtransaction; ROLLBACK"
t
```

The same number inside the subtransaction as outside it, so that function cannot see the cost. What can is the next id the server will hand out, which is the `xmax` of a current snapshot - a read that assigns nothing. Take it before and after and subtract.

```console runnable
$ A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); psql -q -tA -c "BEGIN; insert into sp_t values (10); savepoint s1; insert into sp_t values (11); savepoint s2; insert into sp_t values (12); COMMIT"; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A)) transaction ids"
3 transaction ids
```

Three, for one transaction. The top-level transaction took one when it first wrote, and each savepoint that wrote took one of its own. The same three inserts with no savepoints take one id between them.

```console runnable
$ A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); psql -q -tA -c "BEGIN; insert into sp_t values (20); insert into sp_t values (21); insert into sp_t values (22); COMMIT"; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A)) transaction id"
1 transaction id
```

And a savepoint that writes nothing costs nothing, by the same rule that makes a read-only transaction free.

```console runnable
$ A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); psql -q -tA -c "BEGIN; savepoint s1; select 1; savepoint s2; select 2; COMMIT" > /dev/null; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A)) transaction ids"
0 transaction ids
```

Scale it up. A hundred savepoints, each followed by one insert, in one transaction.

```console runnable
$ cd /home/learner/lab/sp-lab && psql -q -c "create table sp_n (id int)" && (echo "BEGIN;"; seq 0 99 | sed 's/.*/savepoint s&; insert into sp_n values (&);/'; echo "COMMIT;") > sp100.sql && (echo "BEGIN;"; seq 0 99 | sed 's/.*/insert into sp_n values (&);/'; echo "COMMIT;") > sp000.sql && head -3 sp100.sql && wc -l < sp100.sql
BEGIN;
savepoint s0; insert into sp_n values (0);
savepoint s1; insert into sp_n values (1);
102
```

```console runnable
$ cd /home/learner/lab/sp-lab && A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); psql -q -f sp100.sql > /dev/null; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A)) transaction ids for one hundred savepoints"
101 transaction ids for one hundred savepoints
```

```console runnable
$ cd /home/learner/lab/sp-lab && A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); psql -q -f sp000.sql > /dev/null; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A)) transaction id for the same inserts with none"
1 transaction id for the same inserts with none
```

A hundred and one against one, for the same hundred rows. Two things follow. The first is that transaction ids are a finite resource the whole cluster shares, and burning them a hundred times faster than necessary brings forward the maintenance that [[mvcc-and-vacuum]] is about. The second is that each live subtransaction has to be tracked: a backend keeps the first sixty-four in memory and spills the rest to a shared cache on disk, which every other backend then has to consult when it needs to know whether one of your subtransactions committed. That cache is one of the entries in this list.

```console runnable
$ psql -q -tAc "select string_agg(name, ',' order by name) from pg_stat_slru"
commit_timestamp,multixact_member,multixact_offset,notify,other,serializable,subtransaction,transaction
```

`subtransaction` is the one, and [[transaction-internals]] goes into what is in it. The number to remember here is sixty-four, because that is where a transaction with many live savepoints starts imposing a cost on sessions that have nothing to do with it.

## Three savepoints you did not write

The reason the cost matters is that most savepoints in a real system are not written as `SAVEPOINT` statements at all. Three mechanisms create them, and all three are things people reach for without thinking of subtransactions.

The first is the psql variable from the autocommit lesson, which takes a savepoint before every statement so a typo at the prompt does not cost the transaction. Here is the same hundred-insert file, in one transaction, with the variable on.

```console runnable
$ cd /home/learner/lab/sp-lab && A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); printf '\\set ON_ERROR_ROLLBACK on\n\\i sp000.sql\n' | psql -q > /dev/null 2>&1; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A)) transaction ids with ON_ERROR_ROLLBACK on"
101 transaction ids with ON_ERROR_ROLLBACK on
```

A hundred and one, from a file with no savepoint in it. That is the whole argument against leaving the variable on in a script: it is the right trade for a person typing and the wrong one for a loader.

The second is the PL/pgSQL exception handler from the previous lesson. One handler block per loop iteration is one subtransaction per loop iteration.

```console runnable
$ A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); psql -q -tA -c "do \$\$ declare i int; begin for i in 1..100 loop begin insert into sp_n values (i); exception when others then null; end; end loop; end \$\$"; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A)) transaction ids for one hundred handler blocks"
101 transaction ids for one hundred handler blocks
```

```console runnable
$ A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); psql -q -tA -c "do \$\$ declare i int; begin for i in 1..100 loop insert into sp_n values (i); end loop; end \$\$"; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A)) transaction id for the same loop with no handler"
1 transaction id for the same loop with no handler
```

The same loop, the same hundred rows, and a hundred times the transaction ids - entirely because of the four words that catch errors. For a hundred rows nobody cares. For a loop over ten million rows in a nightly job it is ten million transaction ids a night, which is the kind of thing that shows up as a wraparound warning weeks later with no obvious cause. The fix when it bites is usually to move the error handling out of the loop, or to handle the failure with a constraint check rather than a handler.

The third is the driver block the previous lesson used. A nested `transaction()` in psycopg issues a savepoint, and that is the implementation rather than an analogy - which means the same arithmetic applies to a retry wrapper that opens a nested block per row. [[from-application-code]] covers where to put the boundary instead.

## Other engines

MySQL has the same three statements and they behave the same way for the basic case.

```console runnable
$ mysql learner -N -B -e "create table sp_m (id int primary key) engine=innodb; insert into sp_m values (1); start transaction; insert into sp_m values (2); savepoint s1; insert into sp_m values (3); rollback to savepoint s1; insert into sp_m values (4); commit; select group_concat(id order by id) from sp_m"
1,2,4
```

The same answer PostgreSQL gave. Releasing and then rewinding gets the same refusal too, with MySQL numbering and spelling.

```console runnable
$ mysql learner -N -B -e "start transaction; savepoint s1; release savepoint s1; rollback to savepoint s1" 2>&1 | head -1
ERROR 1305 (42000) at line 1: SAVEPOINT s1 does not exist
```

The first difference is at the edge. A `SAVEPOINT` with no transaction open is an error in PostgreSQL and is quietly accepted here.

```console runnable
$ mysql learner -N -B -e "savepoint s1; select 'accepted with no transaction open' as outcome" 2>&1 | head -2
accepted with no transaction open
```

It did nothing useful - there is no transaction for it to mark - but nothing complained either, so a script that has lost track of whether it opened a transaction gets no warning here and a clear one there.

The second difference is sharper, and it is the one that costs people data. Any statement that commits implicitly deletes every savepoint in the session, and DDL commits implicitly.

```console runnable
$ mysql learner -N -B -e "start transaction; savepoint s1; insert into sp_m values (9); create table sp_dd (a int); rollback to savepoint s1" 2>&1 | head -1
ERROR 1305 (42000) at line 1: SAVEPOINT s1 does not exist
```

```console runnable
$ mysql learner -N -B -e "select group_concat(id order by id) from sp_m"
1,2,4,9
```

The row the savepoint was supposed to protect is committed and permanent. The `CREATE TABLE` in the middle ended the transaction, which removed the savepoint, which turned the rewind into an error - and by then there was nothing to rewind anyway. The next lesson is about exactly that behaviour, because PostgreSQL does the opposite.

SQLite has the three statements as well, and makes the opposite choice at the edge from MySQL rather than the same one.

```console runnable
$ cd /home/learner/lab/sp-lab && sqlite3 sp.db "create table t (id int primary key); insert into t values (1); savepoint s1; insert into t values (2); rollback to s1; insert into t values (3); release s1; select group_concat(id) from t;"
1,3
```

Read that again with the earlier refusal in mind. There is no `begin` anywhere, and it worked - in SQLite a `SAVEPOINT` outside a transaction starts one, and releasing the outermost savepoint commits it. So the three statements double as a transaction control mechanism, with `RELEASE` meaning commit when there is nothing enclosing it. The stack rule is the same as everywhere else.

```console runnable
$ cd /home/learner/lab/sp-lab && sqlite3 sp.db "begin; savepoint s1; release s1; rollback to s1;" 2>&1 | head -1
Error: stepping, no such savepoint: s1
```

Three engines, three answers to what a savepoint does when there is no transaction: refuse it, accept it and do nothing, or start one. Only the first of those tells you that your code has lost track of where it is.

```console runnable
$ cd /home/learner/lab/sp-lab && rm -f *.sql sp.db && psql -q -c "DROP TABLE IF EXISTS sp_t" -c "DROP TABLE IF EXISTS sp_n" && mysql learner -N -B -e "drop table if exists sp_m; drop table if exists sp_dd" && echo tidy
tidy
```

## Check your understanding

```quiz
id: sp-release
question: "A savepoint is planted, a row is inserted, and RELEASE SAVEPOINT is issued. What is true of the row?"
options:
  - text: It is still part of the enclosing transaction and depends on that transaction committing
    correct: true
  - text: It is committed, because RELEASE commits the work done since the savepoint
    correct: false
  - text: It is discarded, because RELEASE undoes the subtransaction
    correct: false
  - text: It is committed only if the savepoint was the outermost one
    correct: false
explain: "RELEASE discards the mark and merges the work into the enclosing transaction, as if the savepoint had never been planted. The row lands when that transaction commits and goes away if it rolls back."
```

```quiz
id: sp-stack
question: "Savepoint a is planted, then savepoint b. The transaction rewinds to a and then tries to rewind to b. What happens?"
options:
  - text: An error saying b does not exist, which aborts the transaction
    correct: true
  - text: Nothing, because b was already discarded and the statement is a no-op
    correct: false
  - text: It rewinds to b, which is still a valid mark
    correct: false
  - text: An error, but the transaction stays usable because it is only a savepoint error
    correct: false
explain: "Rewinding to a savepoint discards every savepoint planted after it, names included. The failed rewind is an ordinary statement error, so it poisons the transaction and everything in it is lost."
```

```quiz
id: sp-reuse
question: "Two savepoints are planted with the same name s, with a row inserted between them. ROLLBACK TO SAVEPOINT s is issued. What is undone?"
options:
  - text: Only the work after the second s, because a rewind finds the most recent mark with that name
    correct: true
  - text: Everything after the first s, because the names are a map and the second overwrote the first
    correct: false
  - text: Nothing, because a duplicate name is an error
    correct: false
  - text: Everything in the transaction, because the name is ambiguous
    correct: false
explain: "Names form a stack, so a second savepoint with the same name shadows the first. Releasing the second uncovers the first, which is why a helper that plants a fixed name can rewind its caller work."
```

```quiz
id: sp-repeat
question: "A transaction rewinds to savepoint s1, inserts a row, and rewinds to s1 again. Does the second rewind work?"
options:
  - text: Yes, because a rewind leaves the savepoint in place
    correct: true
  - text: No, because the first rewind consumed the savepoint
    correct: false
  - text: Yes, but only if the savepoint is replanted after the first rewind
    correct: false
  - text: No, because a savepoint can only be used once per transaction
    correct: false
explain: "ROLLBACK TO SAVEPOINT does not release the savepoint, which is what makes a retry loop possible - rewind, try something else, rewind again."
```

```quiz
id: sp-locks
question: "A subtransaction updates a row and is then rewound. What happens to the row lock it took?"
options:
  - text: It is released with the subtransaction, so another session can write the row immediately
    correct: true
  - text: It is held by the parent transaction until the transaction ends
    correct: false
  - text: It is held until the savepoint is released
    correct: false
  - text: It is converted to a weaker lock held to the end
    correct: false
explain: "A rewound subtransaction releases what it acquired. That makes a savepoint a usable way to touch something contended briefly inside a long transaction - wrap it, rewind it, and the lock goes."
```

```quiz
id: sp-cost
question: "One transaction inserts three rows, with a savepoint before the second and the third. How many transaction ids does it consume?"
options:
  - text: Three - one for the top level transaction and one for each savepoint that wrote
    correct: true
  - text: One, because savepoints are part of the enclosing transaction
    correct: false
  - text: Two, because the savepoints share one subtransaction id
    correct: false
  - text: Four, because the transaction and each savepoint take one and the commit takes one
    correct: false
explain: "Each savepoint starts a subtransaction, and a subtransaction takes an id the first time it writes. A hundred savepoints in one transaction consume a hundred and one ids against one for the same statements without them."
```

```quiz
id: sp-empty
question: "A transaction plants two savepoints and runs only selects. How many transaction ids does it consume?"
options:
  - text: None, because an id is assigned only when something writes
    correct: true
  - text: Three, one for the transaction and one per savepoint
    correct: false
  - text: Two, one per savepoint
    correct: false
  - text: One, for the top level transaction
    correct: false
explain: "The rule that makes a read-only transaction free applies to subtransactions too. The cost of a savepoint is the cost of the writing it encloses, not of the statement."
```

```quiz
id: sp-handler
question: "A PL/pgSQL loop runs a hundred iterations, each with a BEGIN ... EXCEPTION block around one insert. What does it cost compared with the same loop without the handler?"
options:
  - text: A hundred and one transaction ids against one, because each handler block is a subtransaction
    correct: true
  - text: The same, because the handler only runs when an error occurs
    correct: false
  - text: Twice as much, because the block is entered and left
    correct: false
  - text: More memory but the same number of transaction ids
    correct: false
explain: "A block with an EXCEPTION clause establishes a subtransaction on entry whether or not anything fails. Over ten million rows that is ten million ids, which shows up as a wraparound warning with no obvious cause."
```

```quiz
id: sp-engines
question: "SAVEPOINT s1 is issued with no transaction open. What do the three engines do?"
options:
  - text: PostgreSQL refuses it, MySQL accepts it and does nothing, SQLite starts a transaction
    correct: true
  - text: All three refuse it
    correct: false
  - text: All three start a transaction
    correct: false
  - text: PostgreSQL starts a transaction, the other two refuse it
    correct: false
explain: "Only the refusal tells you that your code has lost track of where it is. In SQLite the savepoint statements double as transaction control, with RELEASE of the outermost savepoint meaning commit."
```

## Common mistakes

```mistakes
- mistake: Expecting RELEASE SAVEPOINT to commit the work since the savepoint.
  fix: It only discards the mark. The work belongs to the enclosing transaction and lands or not with it. Nothing short of COMMIT makes anything durable.
- mistake: Rewinding to a savepoint that an earlier rewind already discarded.
  fix: A rewind drops every savepoint planted after the target, names included, and the failed rewind aborts the whole transaction. Track which marks are live, or let a driver block do that bookkeeping.
- mistake: Using one favourite savepoint name in a helper that may be called inside another savepoint.
  fix: A repeated name shadows the earlier one and a release uncovers it, so the helper can rewind its caller work. Generate names, or use the driver nested block which names them for you.
- mistake: Replanting a savepoint after every rewind because the first one is assumed to be used up.
  fix: ROLLBACK TO SAVEPOINT leaves the savepoint in place. Replanting it is a second subtransaction and a second transaction id for no benefit.
- mistake: Issuing SAVEPOINT after an error, to recover from it.
  fix: The aborted state refuses SAVEPOINT. The mark has to exist before the statement that might fail, so decide in advance which part of the work is allowed to fail.
- mistake: Assuming a savepoint is free because the statement returns instantly.
  fix: Each savepoint that writes consumes a transaction id, and the whole cluster shares that counter. A hundred savepoints cost a hundred and one ids where the same statements cost one.
- mistake: Putting a BEGIN ... EXCEPTION block inside a loop over a large table.
  fix: That is one subtransaction per iteration whether or not anything fails. Move the handling outside the loop, or prevent the failure with a constraint or an ON CONFLICT clause instead of catching it.
- mistake: Leaving ON_ERROR_ROLLBACK on in a psql script.
  fix: It takes a savepoint before every statement, so a hundred-statement file in one transaction burns a hundred and one ids and stops being all or nothing. It belongs at an interactive prompt, not in a loader.
- mistake: Holding a hundred live savepoints in one transaction because releasing them seems pointless.
  fix: A backend tracks the first sixty-four subtransactions in memory and spills the rest to a shared cache that every other backend has to read. Release the marks you no longer need.
- mistake: Carrying a MySQL savepoint pattern over without checking for DDL in the middle.
  fix: There a statement that commits implicitly deletes every savepoint and commits the work the savepoint was protecting. Here DDL is transactional, which the next lesson is about.
```

## Practice

```task
id: xs-the-three-statements
title: The three statements and where they are allowed
goal: |
  Work in `/home/learner/lab/sp-lab/one`. The table `xs_a (id int primary key)` holds one row, `1`.

  Send a transaction that inserts `2`, plants a savepoint, inserts `3`, rewinds to the savepoint,
  inserts `4` and commits. Read the ids back.

  Then put the table back to one row and send a transaction that plants a savepoint, inserts `2`,
  releases the savepoint and commits. Read the ids back.

  Then send a transaction that plants a savepoint, releases it, and then tries to rewind to it, and
  record the error line.

  Then send all three savepoint statements with no transaction open at all, and record how many of
  them were refused for the same reason.

  Write four files:

  - `rewind.txt`: one line, the ids after the first transaction, comma separated and in order.
  - `release.txt`: one line, the ids after the transaction that released its savepoint.
  - `gone.txt`: one line, the ERROR line earned by rewinding to a released savepoint.
  - `outside.txt`: one line, the number of statements refused for needing a transaction block.
folder: /home/learner/lab/sp-lab/one
setup: |
  mkdir -p /home/learner/lab/sp-lab/one
  rm -f /home/learner/lab/sp-lab/one/*.txt
  psql -q -c "DROP TABLE IF EXISTS xs_a" -c "create table xs_a (id int primary key)" -c "insert into xs_a values (1)" 2>/dev/null
hints:
  - 'string_agg with an order by inside it puts the ids on one line in order.'
  - 'Separate -c options share one session, and psql keeps going after an error, so one invocation can show a whole sequence.'
  - 'grep -c counts matching lines, and the three refusals share the phrase about transaction blocks.'
checks:
  - name: The rewind kept the work before the savepoint and after the rewind
    run: cd /home/learner/lab/sp-lab/one && test -s rewind.txt && cat rewind.txt
    expect: |
      1,2,4
  - name: Releasing kept the work
    run: cd /home/learner/lab/sp-lab/one && test -s release.txt && cat release.txt
    expect: |
      1,2
  - name: Releasing took the name away
    run: cd /home/learner/lab/sp-lab/one && test -s gone.txt && cat gone.txt
    expect: |
      ERROR:  savepoint "s1" does not exist
  - name: All three need a transaction block
    run: cd /home/learner/lab/sp-lab/one && test -s outside.txt && cat outside.txt
    expect: |
      3
solution: |
  cd /home/learner/lab/sp-lab/one
  psql -q -tA -c "BEGIN; insert into xs_a values (2); savepoint s1; insert into xs_a values (3); rollback to savepoint s1; insert into xs_a values (4); COMMIT"
  psql -q -tAc "select string_agg(id::text, ',' order by id) from xs_a" > rewind.txt
  psql -q -c "truncate xs_a" -c "insert into xs_a values (1)"
  psql -q -tA -c "BEGIN; savepoint s1; insert into xs_a values (2); release savepoint s1; COMMIT"
  psql -q -tAc "select string_agg(id::text, ',' order by id) from xs_a" > release.txt
  psql -tA -c "BEGIN" -c "savepoint s1" -c "release savepoint s1" -c "rollback to savepoint s1" -c "ROLLBACK" 2>&1 | grep -E "^ERROR" > gone.txt
  psql -tA -c "savepoint s1" -c "release savepoint s1" -c "rollback to savepoint s1" 2>&1 | grep -c "can only be used in transaction blocks" > outside.txt
  cat rewind.txt release.txt gone.txt outside.txt
```

```task
id: xs-the-stack-of-names
title: The stack of names
goal: |
  Work in `/home/learner/lab/sp-lab/two`. The table `xs_b (id int primary key)` holds one row, `1`.

  Send a transaction that plants savepoint `a`, inserts `10`, plants savepoint `b`, inserts `20`,
  rewinds to `a`, then tries to rewind to `b`, then inserts `30` and commits. Record the line that
  says a savepoint does not exist, and then read the ids back to see what survived.

  Then put the table back to one row and send a transaction that plants a savepoint named `s`,
  inserts `2`, plants a second savepoint also named `s`, inserts `3`, rewinds to `s`, inserts `4`
  and commits. Read the ids back.

  Then put the table back to one row and send the same transaction again with one `release savepoint s`
  added between the second insert and the rewind. Read the ids back.

  Write four files:

  - `inner.txt`: one line, the message saying a savepoint does not exist.
  - `lost.txt`: one line, the ids left after that transaction.
  - `reuse.txt`: one line, the ids after the transaction with two savepoints of the same name.
  - `older.txt`: one line, the ids after the same transaction with the release added.
folder: /home/learner/lab/sp-lab/two
setup: |
  mkdir -p /home/learner/lab/sp-lab/two
  rm -f /home/learner/lab/sp-lab/two/*.txt
  psql -q -c "DROP TABLE IF EXISTS xs_b" -c "create table xs_b (id int primary key)" -c "insert into xs_b values (1)" 2>/dev/null
hints:
  - 'Rewinding to a savepoint discards every savepoint planted after it, so the second rewind is an error.'
  - 'That error is an ordinary statement error, which means it does to the transaction what any other error does.'
  - 'A second savepoint with the same name shadows the first, and releasing the second uncovers it.'
checks:
  - name: The inner name went away with the outer rewind
    run: cd /home/learner/lab/sp-lab/two && test -s inner.txt && cat inner.txt
    expect: |
      ERROR:  savepoint "b" does not exist
  - name: And the failed rewind cost the whole transaction
    run: cd /home/learner/lab/sp-lab/two && test -s lost.txt && cat lost.txt
    expect: |
      1
  - name: A reused name shadows the earlier one
    run: cd /home/learner/lab/sp-lab/two && test -s reuse.txt && cat reuse.txt
    expect: |
      1,2,4
  - name: Releasing it uncovers the earlier one
    run: cd /home/learner/lab/sp-lab/two && test -s older.txt && cat older.txt
    expect: |
      1,4
solution: |
  cd /home/learner/lab/sp-lab/two
  psql -tA -c "BEGIN" -c "savepoint a" -c "insert into xs_b values (10)" -c "savepoint b" -c "insert into xs_b values (20)" -c "rollback to savepoint a" -c "rollback to savepoint b" -c "insert into xs_b values (30)" -c "COMMIT" 2>&1 | grep "does not exist" > inner.txt
  psql -q -tAc "select string_agg(id::text, ',' order by id) from xs_b" > lost.txt
  psql -q -c "truncate xs_b" -c "insert into xs_b values (1)"
  psql -q -tA -c "BEGIN; savepoint s; insert into xs_b values (2); savepoint s; insert into xs_b values (3); rollback to savepoint s; insert into xs_b values (4); COMMIT"
  psql -q -tAc "select string_agg(id::text, ',' order by id) from xs_b" > reuse.txt
  psql -q -c "truncate xs_b" -c "insert into xs_b values (1)"
  psql -q -tA -c "BEGIN; savepoint s; insert into xs_b values (2); savepoint s; insert into xs_b values (3); release savepoint s; rollback to savepoint s; insert into xs_b values (4); COMMIT"
  psql -q -tAc "select string_agg(id::text, ',' order by id) from xs_b" > older.txt
  cat inner.txt lost.txt reuse.txt older.txt
```

```task
id: xs-what-they-cost
title: Counting the transaction ids
goal: |
  Work in `/home/learner/lab/sp-lab/three`. The table `xs_c (id int)` is empty and has no
  constraints.

  The next transaction id the server will hand out is the `xmax` of a current snapshot, and reading
  it assigns nothing. Take that number before and after a piece of work and subtract to find what
  the work cost.

  Measure four things, each as a single number:

  - a transaction that inserts three rows with a savepoint before the second and the third
  - a transaction that inserts three rows with no savepoints
  - a transaction that plants two savepoints and runs two selects, writing nothing
  - a `DO` block whose loop runs a hundred iterations, each with its own `BEGIN ... EXCEPTION` block around one insert

  Write four files:

  - `with.txt`: one line, the transaction ids consumed by the transaction with two savepoints.
  - `without.txt`: one line, the transaction ids consumed by the same inserts with none.
  - `empty.txt`: one line, the transaction ids consumed by the two savepoints that wrote nothing.
  - `handler.txt`: one line, the transaction ids consumed by the hundred handler blocks.
folder: /home/learner/lab/sp-lab/three
setup: |
  mkdir -p /home/learner/lab/sp-lab/three
  rm -f /home/learner/lab/sp-lab/three/*.txt
  psql -q -c "DROP TABLE IF EXISTS xs_c" -c "create table xs_c (id int)" 2>/dev/null
hints:
  - 'pg_snapshot_xmax(pg_current_snapshot()) is the reading, and a shell variable can hold it either side of the work.'
  - 'Nothing else may write between the two readings, so keep any setup out of the measured span.'
  - 'A DO block loop is for i in 1..100 loop with a nested begin and exception when others then null inside it.'
checks:
  - name: Two savepoints that write cost two extra ids
    run: cd /home/learner/lab/sp-lab/three && test -s with.txt && cat with.txt
    expect: |
      3
  - name: The same inserts without them cost one
    run: cd /home/learner/lab/sp-lab/three && test -s without.txt && cat without.txt
    expect: |
      1
  - name: Savepoints that write nothing cost nothing
    run: cd /home/learner/lab/sp-lab/three && test -s empty.txt && cat empty.txt
    expect: |
      0
  - name: A hundred handler blocks cost a hundred and one
    run: cd /home/learner/lab/sp-lab/three && test -s handler.txt && cat handler.txt
    expect: |
      101
solution: |
  cd /home/learner/lab/sp-lab/three
  A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); psql -q -tA -c "BEGIN; insert into xs_c values (1); savepoint s1; insert into xs_c values (2); savepoint s2; insert into xs_c values (3); COMMIT"; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A))" > with.txt
  A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); psql -q -tA -c "BEGIN; insert into xs_c values (1); insert into xs_c values (2); insert into xs_c values (3); COMMIT"; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A))" > without.txt
  A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); psql -q -tA -c "BEGIN; savepoint s1; select 1; savepoint s2; select 2; COMMIT" > /dev/null; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A))" > empty.txt
  A=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); psql -q -tA -c "do \$\$ declare i int; begin for i in 1..100 loop begin insert into xs_c values (i); exception when others then null; end; end loop; end \$\$"; B=$(psql -q -tAc "select pg_snapshot_xmax(pg_current_snapshot())"); echo "$((B - A))" > handler.txt
  cat with.txt without.txt empty.txt handler.txt
```
