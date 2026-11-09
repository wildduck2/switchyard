---
id: isolation-and-locking-differences
title: "Isolation and locking differences"
objective: "Compare the default isolation levels and the gap locks, and show one anomaly each engine allows and the other does not."
objectives:
  - "State the default isolation level of PostgreSQL, MySQL and SQLite, and name the four levels and the anomaly each one forbids."
  - "Show one anomaly each default allows and the other prevents: a non-repeatable read on PostgreSQL, and a write that jumps the snapshot on MySQL."
  - "Explain InnoDB's gap locks and why PostgreSQL takes none, and choose the isolation level that forbids the anomaly that would harm the data."
---

## Each engine picks a different default

The syntax ported almost cleanly from PostgreSQL to the other engines; the isolation defaults do not. An isolation level decides which changes a running transaction is allowed to see, and each engine chooses a different one out of the box. The lab drives all three at once -- the course PostgreSQL cluster through `psycopg`, the course MySQL server through `pymysql`, and a throwaway SQLite file -- from a driver `il.py` in `/home/learner/lab/il`. Every subcommand builds its own fixtures (a PostgreSQL schema `iso_pg`, a MySQL database `il_lab`, a temporary SQLite file) and removes them, so the shared servers are left exactly as they were found.

```console runnable
$ python3 il.py defaults
Each engine picks a default isolation level, and they differ.
PostgreSQL : read committed
MySQL      : repeatable read
SQLite     : serializable (no levels to choose)
A transaction on PostgreSQL sees rows committed before each
statement; one on MySQL sees a snapshot taken at the first read.
```

PostgreSQL defaults to **read committed**: each statement sees whatever was committed before it ran. MySQL's InnoDB defaults to the stronger **repeatable read**: a transaction takes a snapshot at its first read and keeps it. SQLite has no levels to choose at all -- it is always **serializable**, with a single writer. The same program behaves differently on each, and the rest of the lesson is why.

## The four isolation levels

The SQL standard defines isolation as a ladder of four levels, each forbidding one more read anomaly than the last: a *dirty read* (seeing another transaction's uncommitted change), a *non-repeatable read* (a row you read changes underneath you), and a *phantom read* (a row appears or disappears from a range you queried). You raise the level to forbid more.

```console runnable
$ python3 il.py levels
The SQL standard names four levels; each forbids more anomalies.
level             forbids
read uncommitted  (nothing extra)
read committed    dirty read
repeatable read   + non-repeatable read
serializable      + phantom read
PostgreSQL accepts all four names and reports each back:
  set read uncommitted  -> read uncommitted
  set read committed    -> read committed
  set repeatable read   -> repeatable read
  set serializable      -> serializable
PostgreSQL has no dirty reads, so read uncommitted behaves
as read committed even though it reports its own name.
```

PostgreSQL accepts all four names, but it never performs dirty reads, so `read uncommitted` behaves exactly like `read committed` while still reporting its own name. The real choices on PostgreSQL are therefore three, and on MySQL InnoDB four; the level you pick is a trade between the anomalies it forbids and the blocking or retries it costs.

## A non-repeatable read on PostgreSQL

Start with PostgreSQL's default. Transaction A reads a row, transaction B updates that row and commits, and A reads the same row a second time -- all inside A's single transaction. Under read committed, A's second statement sees B's commit.

```console runnable
$ python3 il.py nonrepeatable-pg
PostgreSQL's default read committed allows a non-repeatable read.
A first read : 100
B commits bal=200
A reads again: 200  <- the same row changed inside A
```

A read the balance as 100, then as 200, without changing anything itself: the row was not repeatable across two reads in one transaction. This is exactly the non-repeatable read the standard names, and read committed permits it by design -- each statement gets a fresh view of what is committed.

## Repeatable read makes the re-read stable

Raise A to repeatable read and run the same steps. A now takes a snapshot at its first read and holds it for the whole transaction, so B's committed change is invisible until A ends.

```console runnable
$ python3 il.py repeatable-pg
Raise the level to repeatable read and the re-read is stable.
A first read : 100
B commits bal=200
A reads again: 100  <- A keeps its snapshot
```

A reads 100 both times. B's commit happened and is visible to every new transaction, but not to A, which is pinned to the snapshot it started with. That is the guarantee of repeatable read: the rows you have read do not change under you.

## MySQL's default already prevents it

Now run the first scenario -- the non-repeatable read -- against MySQL, on its default level. Because that default is repeatable read, not read committed, no change is needed to get the stronger behaviour.

```console runnable
$ python3 il.py nonrepeatable-mysql
MySQL's default is repeatable read, so the re-read is stable too.
A first read : 100
B commits bal=200
A reads again: 100  <- the non-repeatable read PostgreSQL allowed
is prevented here by MySQL's stronger default.
```

A reads 100 both times, just as PostgreSQL did only when explicitly raised to repeatable read. Here is the first of the two anomalies: **the non-repeatable read PostgreSQL's default allows, MySQL's default forbids.** Identical code, different result, because the engines start from different levels.

## But a write jumps past MySQL's snapshot

MySQL's stronger default is not free of surprises. Under repeatable read a *read* is served from the snapshot, but a *write* is applied to the current, committed row -- and after writing, the transaction sees its own change. So a write can pull in a value the snapshot was hiding.

```console runnable
$ python3 il.py writejump-mysql
But MySQL's repeatable read lets a write jump past the snapshot.
A snapshot   : 100
B commits bal=200
A reads      : 100  <- snapshot still hides B
A writes +1  : 201  <- the write saw B's 200, not the snapshot's 100
```

A's snapshot showed 100 and kept showing 100 after B committed 200. Then A ran `bal = bal + 1`, which operated on B's committed 200, not the snapshot's 100, and A now reads 201 -- a value its snapshot never contained. A started from 100 and lost B's update silently. This is the second anomaly, and it is the one MySQL's default allows.

## PostgreSQL refuses that write

Run the same write scenario on PostgreSQL at repeatable read. A reads its snapshot, B commits a new value, and A tries to update the same row.

```console runnable
$ python3 il.py serialize-pg
PostgreSQL's repeatable read refuses that write instead of jumping.
A snapshot   : 100
B commits bal=200
A writes     : error 40001
  could not serialize access due to concurrent update
The anomaly MySQL allowed is a lost update here, so PostgreSQL
aborts and asks the application to retry.
```

PostgreSQL does not quietly apply the write to a row A never saw. It raises a serialization failure, SQLSTATE 40001, and aborts A's transaction. So **the lost-update write MySQL allows, PostgreSQL forbids** -- it detects the conflict and hands the problem back to the application, which must retry. That is the mirror of the previous anomaly, going the other way.

## InnoDB gap-locks a range

Isolation and locking are two sides of the same guarantee. To stop a *phantom* -- a new row appearing in a range you have locked -- InnoDB does not only lock the rows a `SELECT ... FOR UPDATE` returned; it locks the gaps between and around them, so nothing new can be inserted into the range.

```console runnable
$ python3 il.py gap-mysql
InnoDB locks the gap in a range, so a new row cannot slip in.
A locks rows [10, 20] and the gaps between them
B inserts 15 : error 1205
  Lock wait timeout exceeded; try restarting transaction
```

A locked the rows 10 and 20 and the gap between them, so B's attempt to insert 15 could not proceed and, with the lock-wait timeout set to one second, failed with error 1205. The range A read is frozen: a second read would see the same rows, with no phantom. This is a *next-key lock*, InnoDB's rows-plus-gaps locking under repeatable read.

## PostgreSQL takes no gap lock

Run the same locking read on PostgreSQL. `SELECT ... FOR UPDATE` locks the rows it returned, but PostgreSQL has no gap lock, so the range itself is not frozen.

```console runnable
$ python3 il.py gap-pg
PostgreSQL takes no gap lock, so the same insert succeeds.
A locks rows [10, 20] (only the rows, not the gaps)
B inserts 15 : ok  <- a phantom the gap lock would have stopped
To forbid that phantom, PostgreSQL wants serializable, not a
gap lock: it checks for the anomaly at commit instead.
```

B inserted 15 into the middle of A's locked range without blocking: a phantom InnoDB's gap lock would have stopped. PostgreSQL forbids that phantom only at the serializable level, where it checks for the anomaly at commit time rather than by locking gaps as you read. Two engines, two strategies: InnoDB locks to prevent, PostgreSQL detects and aborts.

## The rule

Portable SQL runs on every engine; identical *behaviour* does not. Know each engine's default isolation level and the one anomaly it still lets through.

```console runnable
$ python3 il.py rule
The rule: know each engine's default and what it still allows.
1. PostgreSQL defaults to read committed: every statement sees
   the latest commit, so a re-read can change.
2. MySQL InnoDB defaults to repeatable read: a snapshot taken at
   the first read, but a write still sees committed rows.
3. SQLite is serializable with one writer; a reader keeps a
   snapshot under WAL.
4. PostgreSQL aborts a conflicting write with a serialization
   error; MySQL lets it through, so check for lost updates.
5. InnoDB gap-locks a range under repeatable read; PostgreSQL
   does not, and uses serializable to forbid a phantom.
6. Raise the level when the default's anomaly would corrupt your
   data, and retry on a serialization error.
```

PostgreSQL's read committed allows a re-read to change; MySQL's repeatable read holds a read snapshot but lets a write see committed rows and lose an update; SQLite is serializable with one writer. PostgreSQL aborts a conflicting write with a serialization error where MySQL lets it through, and InnoDB gap-locks a range under repeatable read where PostgreSQL does not. Raise the level when the default's anomaly would corrupt your data, and retry on a serialization error. The next lesson turns from behaviour to syntax: writing upserts, returning clauses, limits and booleans that run on all three engines, and naming what cannot be shared.

```quiz
id: q-il-defaults
question: "What are the default isolation levels of PostgreSQL, MySQL (InnoDB) and SQLite?"
options:
  - text: "Read committed, repeatable read, and serializable, respectively."
    correct: true
    explain: "PostgreSQL defaults to read committed, MySQL InnoDB to the stronger repeatable read, and SQLite is always serializable with one writer."
  - text: "All three default to serializable, the safest level."
    why: "Only SQLite is serializable by default; PostgreSQL defaults to read committed and MySQL to repeatable read."
  - text: "All three default to read committed."
    why: "Read committed is PostgreSQL's default, but MySQL defaults to repeatable read and SQLite is serializable."
  - text: "Repeatable read, read committed, and read uncommitted."
    why: "The first two are swapped: PostgreSQL is read committed and MySQL is repeatable read; SQLite is serializable, not read uncommitted."
```

```quiz
id: q-il-levels
question: "Which anomaly does repeatable read forbid that read committed allows?"
options:
  - text: "A non-repeatable read -- a row you have already read changing underneath you within one transaction."
    correct: true
    explain: "The ladder adds one anomaly per level: read committed forbids dirty reads, and repeatable read additionally forbids non-repeatable reads."
  - text: "A dirty read -- seeing another transaction's uncommitted change."
    why: "Dirty reads are already forbidden at read committed; repeatable read adds protection against non-repeatable reads."
  - text: "A phantom read -- a new row appearing in a range you queried."
    why: "Forbidding phantoms is the serializable level's job; repeatable read's addition over read committed is the non-repeatable read."
  - text: "A deadlock between two writers."
    why: "A deadlock is not a read anomaly on the isolation ladder; repeatable read forbids the non-repeatable read."
```

```quiz
id: q-il-nonrep-pg
question: "On PostgreSQL's default level, A reads a row as 100, B updates it to 200 and commits, then A reads the same row again in the same transaction. What does A see?"
options:
  - text: "200 -- read committed gives each statement a fresh view of committed data, so the re-read changes."
    correct: true
    explain: "Under read committed every statement sees the latest commit, so A's second read returns B's committed 200: a non-repeatable read."
  - text: "100 -- A keeps the snapshot it started with."
    why: "That is repeatable read's behaviour; PostgreSQL's default is read committed, where the second read sees B's commit (200)."
  - text: "An error, because B changed a row A had read."
    why: "Read committed does not error here; it simply shows the new value. The serialization error appears only when A tries to write."
  - text: "NULL -- the row A read is now considered stale."
    why: "The row is not nulled; A's second read returns the current committed value, 200."
```

```quiz
id: q-il-rep-pg
question: "You rerun that scenario on PostgreSQL at repeatable read. What does A's second read return after B commits 200?"
options:
  - text: "100 -- A is pinned to the snapshot it took at its first read."
    correct: true
    explain: "Repeatable read fixes a snapshot at the transaction's first read, so B's later commit is invisible to A and the re-read is stable."
  - text: "200 -- the latest committed value."
    why: "Seeing 200 is read committed's behaviour; at repeatable read A keeps its snapshot and reads 100."
  - text: "It depends on whether B committed before or after A's first read."
    why: "B committed after A's first read in this scenario, so A's snapshot predates it and A reads 100 either way."
  - text: "Both 100 and 200, one per row version."
    why: "A single read returns one value; under repeatable read that value is the snapshot's 100."
```

```quiz
id: q-il-nonrep-mysql
question: "You run the non-repeatable-read scenario against MySQL on its default level, with no SET. What does A's second read show, and why?"
options:
  - text: "100 -- MySQL's default is repeatable read, so A holds its snapshot and the re-read is stable."
    correct: true
    explain: "Because MySQL InnoDB defaults to repeatable read, the same code that gave a non-repeatable read on PostgreSQL gives a stable read here."
  - text: "200 -- MySQL defaults to read committed like PostgreSQL."
    why: "MySQL's default is repeatable read, not read committed, so A reads 100 both times."
  - text: "100, but only because SQLite rules apply to MySQL too."
    why: "MySQL and SQLite are unrelated engines; A reads 100 because MySQL's default level is repeatable read."
  - text: "An error, because the isolation level was not set explicitly."
    why: "No SET is needed; the default repeatable read applies and A reads 100 without error."
```

```quiz
id: q-il-writejump
question: "On MySQL at repeatable read, A's snapshot shows 100. B commits 200. A then runs `UPDATE t SET bal = bal + 1` on that row and reads it. What does A read?"
options:
  - text: "201 -- the write applied to B's committed 200, not the snapshot's 100, so A now sees a value its snapshot never held."
    correct: true
    explain: "A read is served from the snapshot, but a write acts on the current committed row; after writing, A sees its own change, 201, having silently lost B's base value."
  - text: "101 -- the write adds 1 to the snapshot value 100."
    why: "The write does not use the snapshot; it operates on the current committed row (200), giving 201."
  - text: "200 -- A's write is ignored because of the snapshot."
    why: "The write is not ignored; it applies to the committed 200 and adds 1, so A reads 201."
  - text: "An error, because A's snapshot is stale."
    why: "MySQL does not error here; it quietly applies the write to the current row, which is exactly the anomaly -- A reads 201."
```

```quiz
id: q-il-serialize-pg
question: "You run that same write scenario on PostgreSQL at repeatable read: A reads its snapshot, B commits a new value, A updates the same row. What happens?"
options:
  - text: "PostgreSQL aborts A with a serialization failure, SQLSTATE 40001, instead of applying the write."
    correct: true
    explain: "PostgreSQL detects that A would write over a row changed since its snapshot and raises a serialization failure, so the application must retry."
  - text: "A's update succeeds and A reads 201, as on MySQL."
    why: "PostgreSQL does not silently apply the write; it raises SQLSTATE 40001 and aborts the transaction."
  - text: "A's update succeeds and overwrites B's value with no error."
    why: "There is no silent overwrite at repeatable read; PostgreSQL aborts with a serialization failure."
  - text: "A blocks until B's lock is released, then proceeds."
    why: "B already committed, so there is no lock to wait on; PostgreSQL aborts A with error 40001 at the write."
```

```quiz
id: q-il-gap-mysql
question: "On MySQL at repeatable read, A runs `SELECT k FROM t WHERE k BETWEEN 10 AND 20 FOR UPDATE` (rows 10 and 20 exist). B tries to `INSERT` k=15. With the lock-wait timeout at one second, what happens to B?"
options:
  - text: "B blocks and then fails with error 1205, a lock-wait timeout, because InnoDB gap-locked the range."
    correct: true
    explain: "InnoDB's next-key lock covers the rows and the gaps between them, so the insert into the gap cannot proceed and times out with error 1205."
  - text: "B's insert succeeds; FOR UPDATE only locks existing rows."
    why: "InnoDB also locks the gaps (a next-key lock), so the insert into the range is blocked and times out with 1205."
  - text: "B succeeds after A's SELECT finishes reading."
    why: "The lock is held for A's whole transaction, not just the SELECT, so B blocks until timeout, not until the read ends."
  - text: "B fails immediately with a foreign-key error."
    why: "There is no foreign key here; B fails with a lock-wait timeout (1205) after blocking on the gap lock."
```

```quiz
id: q-il-gap-pg
question: "You run that same locking read and insert on PostgreSQL. What happens to the insert of k=15, and how would you forbid it?"
options:
  - text: "The insert succeeds -- PostgreSQL takes no gap lock -- and only the serializable level would forbid the resulting phantom."
    correct: true
    explain: "PostgreSQL's FOR UPDATE locks the returned rows but not the gaps, so the insert slips in; serializable detects the phantom at commit rather than locking gaps."
  - text: "The insert blocks, exactly as on MySQL's gap lock."
    why: "PostgreSQL has no gap lock, so the insert does not block; you forbid the phantom with the serializable level, not by locking."
  - text: "The insert fails with a serialization error at repeatable read."
    why: "Repeatable read does not catch this phantom on PostgreSQL; the insert succeeds, and only serializable would forbid it."
  - text: "The insert succeeds and no level could ever prevent it."
    why: "The serializable level does prevent it, by detecting the phantom at commit time; it is not unpreventable."
```

## Practical tasks

```task
id: il-t1
title: "Defaults and PostgreSQL's reads"
folder: /home/learner/lab/il-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/il-t1
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/il.py $W/il.py
  echo "setup done"
goal: |
  A folder with `il.py` is ready; each subcommand builds and drops its own fixtures across the three engines. Record the defaults, the four levels, and PostgreSQL's two read behaviours.
  defaults.txt: the default isolation level of PostgreSQL, MySQL and SQLite.
  levels.txt: the four isolation levels and the anomaly each forbids.
  nonrep.txt: a non-repeatable read under PostgreSQL's default read committed.
  repeatable.txt: the stable re-read once PostgreSQL is raised to repeatable read.
hints:
  - 'The subcommands are defaults, levels, nonrepeatable-pg and repeatable-pg, one per file.'
  - 'PostgreSQL defaults to read committed, MySQL to repeatable read, SQLite is serializable.'
  - 'Under read committed A''s second read sees B''s commit; under repeatable read A keeps its snapshot.'
  - 'The driver builds a PostgreSQL schema iso_pg and drops it each run, so the course cluster is left as found.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/il-t1
  W=/home/learner/lab/il-t1
  echo "=== the default isolation levels" > $W/defaults.txt
  python3 il.py defaults >> $W/defaults.txt
  echo "=== the four isolation levels" > $W/levels.txt
  python3 il.py levels >> $W/levels.txt
  echo "=== a non-repeatable read on PostgreSQL" > $W/nonrep.txt
  python3 il.py nonrepeatable-pg >> $W/nonrep.txt
  echo "=== repeatable read makes the re-read stable" > $W/repeatable.txt
  python3 il.py repeatable-pg >> $W/repeatable.txt
  cd $W
  for F in defaults.txt levels.txt nonrep.txt repeatable.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' defaults.txt levels.txt nonrep.txt repeatable.txt
  ls -1 defaults.txt levels.txt nonrep.txt repeatable.txt
checks:
  - name: "the default isolation levels"
    run: cd /home/learner/lab/il-t1 && test -s defaults.txt && cat defaults.txt
    expect: |
      === the default isolation levels
      Each engine picks a default isolation level, and they differ.
      PostgreSQL : read committed
      MySQL      : repeatable read
      SQLite     : serializable (no levels to choose)
      A transaction on PostgreSQL sees rows committed before each
      statement; one on MySQL sees a snapshot taken at the first read.
  - name: "the four isolation levels"
    run: cd /home/learner/lab/il-t1 && test -s levels.txt && cat levels.txt
    expect: |
      === the four isolation levels
      The SQL standard names four levels; each forbids more anomalies.
      level             forbids
      read uncommitted  (nothing extra)
      read committed    dirty read
      repeatable read   + non-repeatable read
      serializable      + phantom read
      PostgreSQL accepts all four names and reports each back:
        set read uncommitted  -> read uncommitted
        set read committed    -> read committed
        set repeatable read   -> repeatable read
        set serializable      -> serializable
      PostgreSQL has no dirty reads, so read uncommitted behaves
      as read committed even though it reports its own name.
  - name: "a non-repeatable read on PostgreSQL"
    run: cd /home/learner/lab/il-t1 && test -s nonrep.txt && cat nonrep.txt
    expect: |
      === a non-repeatable read on PostgreSQL
      PostgreSQL's default read committed allows a non-repeatable read.
      A first read : 100
      B commits bal=200
      A reads again: 200  <- the same row changed inside A
  - name: "repeatable read makes the re-read stable"
    run: cd /home/learner/lab/il-t1 && test -s repeatable.txt && cat repeatable.txt
    expect: |
      === repeatable read makes the re-read stable
      Raise the level to repeatable read and the re-read is stable.
      A first read : 100
      B commits bal=200
      A reads again: 100  <- A keeps its snapshot
```

```task
id: il-t2
title: "The anomaly each default allows"
folder: /home/learner/lab/il-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/il-t2
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/il.py $W/il.py
  echo "setup done"
goal: |
  The same driver is ready here. Record the two mirror anomalies -- the non-repeatable read MySQL prevents, and the write MySQL allows but PostgreSQL refuses -- and the summary.
  mysqlrr.txt: MySQL's default repeatable read preventing the non-repeatable read.
  writejump.txt: a write pulling in a committed value past MySQL's snapshot, ending at 201.
  serialize.txt: PostgreSQL aborting that same write with SQLSTATE 40001.
  anomaly.txt: the summary of one anomaly each default allows and the other does not.
hints:
  - 'The subcommands are nonrepeatable-mysql, writejump-mysql, serialize-pg and anomaly, one per file.'
  - 'MySQL''s default is repeatable read, so the non-repeatable read PostgreSQL allowed is prevented.'
  - 'A write under MySQL''s repeatable read sees the current committed row, so bal+1 over B''s 200 gives 201.'
  - 'PostgreSQL raises a serialization failure, SQLSTATE 40001, rather than apply the conflicting write.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/il-t2
  W=/home/learner/lab/il-t2
  echo "=== MySQL's default prevents the non-repeatable read" > $W/mysqlrr.txt
  python3 il.py nonrepeatable-mysql >> $W/mysqlrr.txt
  echo "=== a write jumps past MySQL's snapshot" > $W/writejump.txt
  python3 il.py writejump-mysql >> $W/writejump.txt
  echo "=== PostgreSQL refuses that write" > $W/serialize.txt
  python3 il.py serialize-pg >> $W/serialize.txt
  echo "=== the anomaly each default allows" > $W/anomaly.txt
  python3 il.py anomaly >> $W/anomaly.txt
  cd $W
  for F in mysqlrr.txt writejump.txt serialize.txt anomaly.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' mysqlrr.txt writejump.txt serialize.txt anomaly.txt
  ls -1 mysqlrr.txt writejump.txt serialize.txt anomaly.txt
checks:
  - name: "MySQL's default prevents the non-repeatable read"
    run: cd /home/learner/lab/il-t2 && test -s mysqlrr.txt && cat mysqlrr.txt
    expect: |
      === MySQL's default prevents the non-repeatable read
      MySQL's default is repeatable read, so the re-read is stable too.
      A first read : 100
      B commits bal=200
      A reads again: 100  <- the non-repeatable read PostgreSQL allowed
      is prevented here by MySQL's stronger default.
  - name: "a write jumps past MySQL's snapshot"
    run: cd /home/learner/lab/il-t2 && test -s writejump.txt && cat writejump.txt
    expect: |
      === a write jumps past MySQL's snapshot
      But MySQL's repeatable read lets a write jump past the snapshot.
      A snapshot   : 100
      B commits bal=200
      A reads      : 100  <- snapshot still hides B
      A writes +1  : 201  <- the write saw B's 200, not the snapshot's 100
  - name: "PostgreSQL refuses that write"
    run: cd /home/learner/lab/il-t2 && test -s serialize.txt && cat serialize.txt
    expect: |
      === PostgreSQL refuses that write
      PostgreSQL's repeatable read refuses that write instead of jumping.
      A snapshot   : 100
      B commits bal=200
      A writes     : error 40001
        could not serialize access due to concurrent update
      The anomaly MySQL allowed is a lost update here, so PostgreSQL
      aborts and asks the application to retry.
  - name: "the anomaly each default allows"
    run: cd /home/learner/lab/il-t2 && test -s anomaly.txt && cat anomaly.txt
    expect: |
      === the anomaly each default allows
      One anomaly each default allows and the other does not.
      scenario                 postgresql       mysql
      non-repeatable read      allowed (rc)     prevented (rr)
      write past the snapshot  prevented (err)  allowed
      A read committed default trades a stable re-read for never
      blocking; a repeatable read default trades a surprise write
      for a stable snapshot. Neither default forbids every anomaly.
```

```task
id: il-t3
title: "Gap locks, SQLite and the rule"
folder: /home/learner/lab/il-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/il-t3
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/il.py $W/il.py
  echo "setup done"
goal: |
  The driver is ready here too. Record the gap-lock contrast, SQLite's single-writer serializability, and the rule.
  gapmysql.txt: InnoDB's gap lock blocking an insert into a locked range, error 1205.
  gappg.txt: the same insert succeeding on PostgreSQL, which takes no gap lock.
  sqlite.txt: SQLite refusing a second writer and holding a reader's snapshot under WAL.
  rule.txt: the rule for isolation and locking across the engines.
hints:
  - 'The subcommands are gap-mysql, gap-pg, sqlite-serial and rule, one per file.'
  - 'InnoDB''s next-key lock covers the rows and the gaps, so an insert into the range times out with error 1205.'
  - 'PostgreSQL has no gap lock, so the insert succeeds; serializable forbids the phantom by detecting it at commit.'
  - 'SQLite allows one writer at a time and, under WAL, a reader keeps its snapshot while the writer commits.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/il-t3
  W=/home/learner/lab/il-t3
  echo "=== InnoDB gap-locks a range" > $W/gapmysql.txt
  python3 il.py gap-mysql >> $W/gapmysql.txt
  echo "=== PostgreSQL takes no gap lock" > $W/gappg.txt
  python3 il.py gap-pg >> $W/gappg.txt
  echo "=== SQLite is serializable with one writer" > $W/sqlite.txt
  python3 il.py sqlite-serial >> $W/sqlite.txt
  echo "=== the rule for isolation and locking" > $W/rule.txt
  python3 il.py rule >> $W/rule.txt
  cd $W
  for F in gapmysql.txt gappg.txt sqlite.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' gapmysql.txt gappg.txt sqlite.txt rule.txt
  ls -1 gapmysql.txt gappg.txt sqlite.txt rule.txt
checks:
  - name: "InnoDB gap-locks a range"
    run: cd /home/learner/lab/il-t3 && test -s gapmysql.txt && cat gapmysql.txt
    expect: |
      === InnoDB gap-locks a range
      InnoDB locks the gap in a range, so a new row cannot slip in.
      A locks rows [10, 20] and the gaps between them
      B inserts 15 : error 1205
        Lock wait timeout exceeded; try restarting transaction
  - name: "PostgreSQL takes no gap lock"
    run: cd /home/learner/lab/il-t3 && test -s gappg.txt && cat gappg.txt
    expect: |
      === PostgreSQL takes no gap lock
      PostgreSQL takes no gap lock, so the same insert succeeds.
      A locks rows [10, 20] (only the rows, not the gaps)
      B inserts 15 : ok  <- a phantom the gap lock would have stopped
      To forbid that phantom, PostgreSQL wants serializable, not a
      gap lock: it checks for the anomaly at commit instead.
  - name: "SQLite is serializable with one writer"
    run: cd /home/learner/lab/il-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      === SQLite is serializable with one writer
      SQLite has one isolation level, serializable, and one writer.
      A holds the write lock
      B writes     : database is locked
      reader sees   : 3 rows
      writer adds a row and commits
      reader still  : 3 rows  <- the snapshot holds
      reader now    : 4 rows  <- after its own transaction ends
  - name: "the rule for isolation and locking"
    run: cd /home/learner/lab/il-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule for isolation and locking
      The rule: know each engine's default and what it still allows.
      1. PostgreSQL defaults to read committed: every statement sees
         the latest commit, so a re-read can change.
      2. MySQL InnoDB defaults to repeatable read: a snapshot taken at
         the first read, but a write still sees committed rows.
      3. SQLite is serializable with one writer; a reader keeps a
         snapshot under WAL.
      4. PostgreSQL aborts a conflicting write with a serialization
         error; MySQL lets it through, so check for lost updates.
      5. InnoDB gap-locks a range under repeatable read; PostgreSQL
         does not, and uses serializable to forbid a phantom.
      6. Raise the level when the default's anomaly would corrupt your
         data, and retry on a serialization error.
```
