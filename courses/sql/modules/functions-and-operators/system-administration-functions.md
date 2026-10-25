---
id: system-administration-functions
title: "System administration functions"
summary: "The functions that act on the server rather than on data: pg_reload_conf to re-read the configuration without a restart, the size family and the difference between a relation, a table and a total, pg_size_pretty and pg_size_bytes and where the pretty one stops, pg_column_size for one value, pg_cancel_backend and pg_terminate_backend and the two very different things a client sees, advisory locks as a mutex with no table behind it, pg_rotate_logfile and why it can refuse, and the file-reading functions that are restricted for a reason."
minutes: 25
objectives:
  - Reload the configuration without restarting, and say which settings that cannot change
  - Tell pg_relation_size, pg_table_size, pg_indexes_size and pg_total_relation_size apart
  - Format and parse sizes with pg_size_pretty and pg_size_bytes, and say where pretty stops
  - Measure one value with pg_column_size
  - Cancel a query and terminate a connection, and predict what each client sees
  - Take, test and release an advisory lock, and say when it is released for you
  - Explain why the server's file-reading functions are superuser-only
sources:
  - title: "PostgreSQL system administration functions"
    url: https://www.postgresql.org/docs/18/functions-admin.html
  - title: "PostgreSQL advisory locks"
    url: https://www.postgresql.org/docs/18/explicit-locking.html#ADVISORY-LOCKS
resources:
  - title: "PostgreSQL pg_stat_activity"
    url: https://www.postgresql.org/docs/18/monitoring-stats.html#MONITORING-PG-STAT-ACTIVITY-VIEW
    kind: reference
    note: "Where the pid you are about to cancel comes from, and what every column of it means."
  - title: "MySQL locking functions"
    url: https://dev.mysql.com/doc/refman/8.4/en/locking-functions.html
    kind: reference
    note: "GET_LOCK and RELEASE_LOCK, the same idea with a string key instead of two integers."
---

Everything so far in this module computed a value from data. These do something to the server: re-read its configuration, report how much disk an object uses, stop another session's query, hold a lock that no table backs. They are ordinary functions called from an ordinary `SELECT`, which is the point — anything you can automate in SQL you can automate here, including the things an operations runbook used to do by hand.

Most of them are restricted. A plain user calling `pg_terminate_backend` on somebody else's session gets a permission error; membership of the `pg_signal_backend` role grants it. In this sandbox the `learner` role is a superuser, so every call below succeeds — on a real server, check who you are first, because the function that works in your lab may be exactly the one your application's role must never have.

## Reloading the configuration

```console runnable
$ psql -c "select pg_reload_conf()"
 pg_reload_conf
----------------
 t
(1 row)
```

That sends the postmaster a SIGHUP, which makes it and every backend re-read `postgresql.conf` and `pg_hba.conf`. It is the function behind `pg_ctl reload`, and it returns true when the signal was sent — not when the new settings took effect, and not that they were valid. Check the result in the catalog rather than trusting the `t`:

```console runnable
$ psql -tA -F '|' -c "select name, setting, pending_restart from pg_settings where name = 'log_min_duration_statement'"
log_min_duration_statement|-1|f
```

`pending_restart` is the column that matters: `t` there means the file has a new value that a reload cannot apply and only a restart will. [[configuration]] has the table of which settings are which; the short version is that anything sizing shared memory needs the restart.

```console runnable
$ psql -tAc "select pg_conf_load_time() <= now()"
t
```

`pg_conf_load_time()` is when the configuration was last read, which is how a deployment script confirms its reload actually happened rather than assuming it.

## How big is it

Four functions, and the differences between them are the whole lesson. Seventeen thousand rows with a primary key on them, vacuumed so that the maps exist:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE" \
  -c "CREATE TABLE big (id int PRIMARY KEY, v text)" \
  -c "INSERT INTO big SELECT g, repeat('x', 40) FROM generate_series(1, 17000) g"
$ psql -q -c "VACUUM ANALYZE big"
$ psql -tA -F '|' -c "select pg_relation_size('big'), pg_table_size('big'), pg_indexes_size('big'), pg_total_relation_size('big')"
1302528|1343488|401408|1744896
```

- `pg_relation_size` is one fork of one relation — by default the main data fork, the rows themselves.
- `pg_table_size` is the table including its free space map, its visibility map and its TOAST table, but not its indexes.
- `pg_indexes_size` is every index on the table added up.
- `pg_total_relation_size` is table plus indexes, which is what "how much disk does this table cost me" means.

The arithmetic holds exactly:

```console runnable
$ psql -tAc "select pg_total_relation_size('big') = pg_table_size('big') + pg_indexes_size('big')"
t
```

`pg_relation_size` takes a second argument naming the fork, which is how you see where the extra went:

```console runnable
$ psql -tA -F '|' -c "select pg_relation_size('big','main'), pg_relation_size('big','fsm'), pg_relation_size('big','vm')"
1302528|24576|8192
```

The free space map and the visibility map are small, fixed overheads per table; [[physical-storage]] is where the forks are laid out properly. A database total is one call, and the figure it returns counts everything else in the database too, so yours will differ:

```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(pg_total_relation_size('big')), pg_size_pretty(pg_database_size(current_database()))"
1704 kB|10 MB
```

## Pretty and back again

```console runnable
$ psql -tA -F '|' -c "select pg_size_bytes('1 MB'), pg_size_bytes('1.5 GB'), pg_size_pretty(1024::bigint), pg_size_pretty(pg_size_bytes('2 GB'))"
1048576|1610612736|1024 bytes|2048 MB
```

Three things worth noticing. `pg_size_bytes` parses the human spelling, including a fractional one, which makes `where pg_total_relation_size(c.oid) > pg_size_bytes('1 GB')` a readable filter. `pg_size_pretty(1024)` is `1024 bytes`, not `1 kB` — it only moves up a unit past ten times it, to keep the number informative. And so `2 GB` comes back as `2048 MB`: the round trip is not an identity, and comparing pretty strings is comparing text. **Sort and filter on the bytes; format only at the end.**

These sizes are bytes on disk, which is not the same as the sum of your values. A table that has just had a million rows deleted is exactly as large as it was, until a vacuum or a rewrite reclaims the space — [[mvcc-and-vacuum]] is where that goes.

An empty table is honestly empty:

```console runnable
$ psql -q -c "CREATE TABLE blank (id int)"
$ psql -tAc "select pg_size_pretty(pg_total_relation_size('blank'))"
0 bytes
```

## One value at a time

```console runnable
$ psql -tA -F '|' -c "select pg_column_size(1::int), pg_column_size(1::bigint), pg_column_size('abc'::text), pg_column_size(true)"
4|8|7|1
```

`pg_column_size` is the stored size of a single value, including the variable-length header — which is why a three-character `text` is 7 and not 3. Applied to a column it answers questions no row count can, such as whether a `jsonb` document is actually as small as it looks, or how much a `numeric` is costing you against a `bigint`.

## Cancelling and terminating

Two functions, and the difference matters to whoever is on the other end. Both take a backend's process id, which comes from `pg_stat_activity`. The session below is a second terminal that ran `select pg_sleep(60)` and is still inside it; the pid is that session's, and yours will be a different number:

```console runnable
$ psql -x -c "select pid, state, wait_event_type, left(query, 30) as query from pg_stat_activity where pid = 37712"
-[ RECORD 1 ]---+--------------------
pid             | 37712
state           | active
wait_event_type | Timeout
query           | select pg_sleep(60)
```

```console runnable
$ psql -tAc "select pg_cancel_backend(37712)"
t
```

The cancelled client sees an error and keeps its connection:

```console
ERROR:  canceling statement due to user request
```

`psql` exits 1. The session is intact; a transaction in progress is aborted but the connection is still there to roll back and carry on. This is the polite one, and the one to try first.

Terminating is the other kind:

```console runnable
$ psql -tAc "select pg_terminate_backend(37712)"
t
```

```console
FATAL:  terminating connection due to administrator command
server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
connection to server was lost
```

`psql` exits 2. The connection is gone, any uncommitted work is rolled back, and a connection pool on the other end will log it as a failure rather than as a cancel. Reach for `pg_cancel_backend` first and only escalate when the backend is not in a cancellable state — idle in a transaction, for instance, has no statement to cancel.

Both return a boolean, and both warn rather than raise when there is nothing there:

```console runnable
$ psql -tAc "select pg_cancel_backend(999999)"
WARNING:  PID 999999 is not a PostgreSQL backend process
f
```

That `f` is easy to miss in a script. Check the return value; a loop that cancels a list of pids and ignores the results is a loop that reports success having done nothing.

You can also do it to yourself, which is the cheapest way to see what the error looks like:

```console runnable
$ psql -c "select pg_cancel_backend(pg_backend_pid())"
ERROR:  canceling statement due to user request
```

`pg_terminate_backend` takes an optional second argument, a timeout in milliseconds, and then waits that long for the backend to actually go away before returning false — useful when the next step of your script depends on the connection being gone rather than merely asked to leave.

## Advisory locks

An advisory lock is a lock on a number instead of on a row. The server tracks it and enforces it between sessions, but attaches no meaning to it: the meaning is whatever your application agrees it is. It is the right tool for "only one worker may run this import at a time" — a mutex with no table to create and no row to clean up afterwards.

```console runnable
$ psql -tA -F '|' -c "select pg_try_advisory_lock(42), pg_try_advisory_lock(42), pg_advisory_unlock(42), pg_advisory_unlock(42)"
t|t|t|t
```

Four trues, and they teach the model. `pg_try_advisory_lock` takes the lock if it can and returns immediately either way — it never waits, which is what you want in a worker that should skip rather than queue. Taking it twice in the same session succeeds, because the lock is counted rather than boolean, and so it takes two unlocks to release it. `pg_advisory_lock` is the waiting version, returning nothing and blocking until the lock is free.

One unlock too many warns:

```console runnable
$ psql -tAc "select pg_advisory_unlock(42)"
WARNING:  you don't own a lock of type ExclusiveLock
f
```

Between sessions it does what a mutex should. While a second terminal holds 77 — it ran `select pg_try_advisory_lock(77), pg_sleep(60)` and is still sleeping — a try in this one is refused:

```console runnable
$ psql -tAc "select pg_try_advisory_lock(77)"
f
```

```console runnable
$ psql -tA -F '|' -c "select locktype, objid, mode, granted from pg_locks where locktype = 'advisory' and objid = 77"
advisory|77|ExclusiveLock|t
```

```console runnable
$ psql -tAc "select pg_try_advisory_lock_shared(77)"
f
```

A shared request is refused too, because the held lock is exclusive. And the moment the holder's session ends, the lock is gone:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from pg_locks where locktype = 'advisory' and objid = 77), pg_try_advisory_lock(77)"
0|t
```

That automatic release on disconnect is the feature. A worker that crashes mid-import leaves no stale row to clean up; a `locked_by` column in a table would have needed a timeout and a reaper.

There is a second flavour that releases even sooner:

```console runnable
$ psql -tAc "begin; select pg_advisory_xact_lock(9); select count(*) from pg_locks where locktype = 'advisory'; commit;"
BEGIN

1
COMMIT
```

```console runnable
$ psql -tAc "select count(*) from pg_locks where locktype = 'advisory'"
0
```

`pg_advisory_xact_lock` is released at the end of the transaction, automatically and with no unlock call — and it cannot be released early, which is exactly right when the lock protects a unit of work. Prefer it whenever the work fits in one transaction. Both flavours also come in a two-integer form, `pg_try_advisory_lock(1, 2)`, which gives you a namespace and a key rather than one number to coordinate across a whole application.

The key space is global to the database cluster and shared by everyone, so pick keys from a hash of something meaningful rather than from a list of small integers that two features will eventually both choose. [[locking]] covers the row and table locks these sit alongside.

## Rotating a log file

```console runnable
$ psql -c "select pg_rotate_logfile()"
WARNING:  rotation not possible because log collection not active
 pg_rotate_logfile
-------------------
 f
(1 row)
```

An honest answer rather than a failure. This server writes its log to standard error, which the service manager collects, so there is no file for PostgreSQL to rotate — rotation belongs to whatever is capturing that stream. The function only works when `logging_collector` is on, in which case PostgreSQL owns the file and can close it and open the next one. Returning `f` with a warning, rather than raising, is the pattern several of these functions follow, and the reason to read the return value.

## The functions that read the server's files

There is a family — reading a file under the data directory, listing a directory, stating a file — that exists so that monitoring and backup tooling can be written in SQL. They are superuser-only by default, and the `pg_read_server_files` and `pg_write_server_files` roles exist to grant them without granting everything else.

They are worth knowing about mainly so you never grant them casually. A role that can read arbitrary files as the server's operating-system account can read whatever that account can read, which on a database server is the data directory, the configuration, and anything else that happens to be readable there. The privilege is not "can read a log file"; it is "can read as the server". Keep it to the role that genuinely needs it, and keep application roles out of it. [[roles-and-security]] is where the grants themselves belong.

## pg_sleep, and a thing about void

```console runnable
$ psql -tA -F '|' -c "select pg_typeof(pg_sleep(0)), pg_sleep(0) is null"
void|f
```

`pg_sleep` waits the given number of seconds and returns `void`. Printed, `void` looks like an empty string, but it is not null — a distinction worth knowing before you write `coalesce` around a function that returns it. `pg_sleep_for('5 minutes')` takes an interval and `pg_sleep_until` takes a timestamp, both for readability.

Sleeping inside a transaction holds every lock that transaction has taken for the whole nap, so it belongs in tests and demonstrations — such as the ones above — and essentially nowhere else.

## The other two engines

MySQL has the same advisory locks with a string key instead of integers:

```console runnable
$ mysql learner -N -B -e "select get_lock('job', 0), get_lock('job', 0), release_lock('job'), release_lock('job'), release_lock('job')"
1	1	1	1	NULL
```

The second argument to `GET_LOCK` is a timeout in seconds, and `0` makes it the non-waiting form, so this is `pg_try_advisory_lock`. It counts the same way — two takes need two releases — and the third release returns `NULL`, meaning no such lock, where PostgreSQL warned and returned false. Like PostgreSQL's, it is released when the connection drops.

Sizes come from the catalog rather than from a function:

```console runnable
$ mysql learner -N -B -e "select table_name, data_length, index_length, data_length + index_length as total from information_schema.tables where table_schema = 'learner' and table_name = 'big'"
big	16384	0	16384
```

Those numbers are estimates for InnoDB, refreshed by `ANALYZE TABLE`, where PostgreSQL's are measured. MySQL's equivalents of the signalling functions are statements rather than functions — `KILL QUERY <id>` for the cancel and `KILL <id>` for the terminate, against the ids in `information_schema.processlist` — and `FLUSH LOGS` for the rotation.

SQLite has no server, so none of this exists in the same form. There is no other backend to cancel, no configuration to reload, and the size is the file:

```console runnable
$ sqlite3 ":memory:" "create table t (v text); insert into t values ('a'); pragma page_count; pragma page_size;"
2
4096
```

Multiply the two for the database size. Its locking is between processes on the file, which is why `pragma busy_timeout` exists and why the error you meet is `database is locked` rather than a wait.

```quiz
id: admin-size-four
question: "A table reports pg_relation_size 1212416, pg_table_size 1245184, pg_indexes_size 131072 and pg_total_relation_size 1376256. What does the 32768-byte gap between the first two represent?"
options:
  - text: "The table's other forks and its TOAST table — pg_relation_size is the main data fork alone, pg_table_size is the whole table without indexes"
    correct: true
  - text: "The indexes, which pg_table_size includes and pg_relation_size does not"
  - text: "Free space inside the main fork that a vacuum has reclaimed"
  - text: "Rounding, since the two functions report in different units"
explain: "pg_relation_size defaults to the main fork. pg_table_size adds the free space map, the visibility map and any TOAST table. Indexes are separate, and pg_total_relation_size is table plus indexes — the arithmetic total = table + indexes holds exactly."
```

```quiz
id: admin-pretty-roundtrip
question: "pg_size_pretty(pg_size_bytes('2 GB')) returns '2048 MB'. What should you take from that?"
options:
  - text: "pg_size_pretty only moves up a unit past ten times it, so the round trip is not an identity — sort and filter on bytes and format at the very end"
    correct: true
  - text: "pg_size_bytes misparses GB as 1000 MB, so the two functions disagree"
  - text: "pg_size_pretty caps its output at MB"
  - text: "The value exceeded an integer, so it was rendered in the smaller unit"
explain: "pg_size_pretty keeps the number informative by staying in a unit until the value passes ten times it, which is why 1024 bytes stays '1024 bytes' and 2 GB comes back as '2048 MB'. The output is a display string; ordering or comparing it is ordering text."
```

```quiz
id: admin-cancel-vs-terminate
question: "A reporting query has been running for an hour. What is the difference between cancelling and terminating its backend, from the client's point of view?"
options:
  - text: "A cancel raises an error and leaves the connection open; a terminate raises FATAL and closes it, so a pool sees a lost connection rather than a failed query"
    correct: true
  - text: "They are identical except that terminate also rolls back the transaction"
  - text: "A cancel kills the connection; a terminate only stops the current statement"
  - text: "A cancel requires superuser, a terminate only requires owning the query"
explain: "pg_cancel_backend sends a cancel request: the client gets 'canceling statement due to user request', psql exits 1, and the session survives to roll back and continue. pg_terminate_backend closes the connection: FATAL, psql exits 2, and a pool logs a lost connection. Try the cancel first; escalate only when there is no statement to cancel."
```

```quiz
id: admin-cancel-return
question: "A maintenance script loops over a list of pids calling pg_cancel_backend and reports success. Why might it be lying?"
options:
  - text: "Both signalling functions warn and return false for a pid that is not a backend, rather than raising — ignoring the return value hides every miss"
    correct: true
  - text: "pg_cancel_backend returns true before the cancel is delivered, so the result means nothing"
  - text: "The function raises on a bad pid, and the script's error handler swallows it"
  - text: "Cancels are asynchronous and the loop must call pg_sleep between them"
explain: "A pid that has already exited, or was never a backend, produces 'WARNING: PID N is not a PostgreSQL backend process' and the value false. Nothing raises. A script that does not test the boolean will report having cancelled queries it never touched."
```

```quiz
id: admin-advisory-release
question: "Why is an advisory lock usually a better 'only one worker at a time' flag than a locked_by column in a table?"
options:
  - text: "It is released automatically when the session ends or the transaction commits, so a crashed worker leaves nothing stale to reap"
    correct: true
  - text: "It is faster, because it is stored in a table with no indexes"
  - text: "It survives a server restart, which a table column does not"
  - text: "It can be taken by a role with no privileges on the table being protected"
explain: "A column needs a timeout, a reaper and a decision about what a stale flag means. A session-level advisory lock disappears when the connection drops and an xact-level one at commit, with no cleanup code. The cost is that keys are global to the cluster, so derive them from a hash of something meaningful."
```

```quiz
id: admin-advisory-counted
question: "A session calls pg_advisory_lock(42) twice and pg_advisory_unlock(42) once, then does other work. What is true?"
options:
  - text: "The session still holds the lock — session-level advisory locks are counted, so two takes need two releases"
    correct: true
  - text: "The lock was released; the second take was a no-op because the session already held it"
  - text: "The second take blocked forever and the session is deadlocked with itself"
  - text: "The second unlock would warn, so the first already released everything"
explain: "Session-level advisory locks hold a counter per session and key. Taking twice and releasing once leaves it held, which is a quiet way for a worker to hold a lock it believes it dropped. pg_advisory_xact_lock avoids the whole class of bug by releasing at commit with no unlock call at all."
```

```mistakes
- **Trusting `pg_reload_conf()` returning true.** It means the signal was sent, not that the settings applied or were valid. Read `pg_settings.pending_restart` and `pg_conf_load_time()`.
- **Comparing `pg_size_pretty` output.** It is a display string in whichever unit suited the value. Compare and sort the byte counts.
- **Reading `pg_relation_size` as "the size of my table".** It is one fork. `pg_total_relation_size` is what the table costs on disk.
- **Terminating when a cancel would do.** The client loses its connection and a pool records a failure. Cancel first; escalate only for a backend with no statement to cancel.
- **Ignoring the boolean from the signalling functions.** A bad pid warns and returns false; a script that does not check reports work it never did.
- **Taking a session advisory lock twice and unlocking once.** The lock is counted, so it is still held. Use `pg_advisory_xact_lock` when the work fits in one transaction.
- **Choosing advisory keys from small integers.** The key space is global to the cluster. Hash something meaningful, or use the two-integer form as a namespace plus key.
- **Expecting `pg_rotate_logfile` to work everywhere.** With `logging_collector` off there is no file to rotate; it warns and returns false.
- **Granting the server's file-reading functions to an application role.** That is read access as the server's operating-system account, not access to one log file.
```

## Practice

```task
id: admin-sizes
title: "Four answers to how big is it"
goal: |
  In `/home/learner/lab/functions-and-operators/sizes`, the setup has created `files`, holding 2000
  rows with a primary key, and `blank`, an empty table. Sizes vary from one machine to the next, so
  record relationships rather than numbers.

  1. Write `parts.txt`: one line, `a|b|c`, holding whether `pg_total_relation_size('files')` equals
     `pg_table_size('files')` plus `pg_indexes_size('files')`, whether `pg_relation_size('files')`
     is less than or equal to `pg_table_size('files')`, and whether `pg_indexes_size('files')` is
     above zero.
  2. Write `units.txt`: one line, `a|b|c|d`, holding `pg_size_bytes('1 MB')`,
     `pg_size_bytes('1.5 GB')`, `pg_size_pretty(1024::bigint)` and
     `pg_size_pretty(pg_size_bytes('2 GB'))`.
  3. Write `cols.txt`: one line, `a|b|c|d`, the `pg_column_size` of `1::int`, `1::bigint`, `true`
     and `'abc'::text`.
  4. Write `empty.txt`: the pretty total size of `blank`.
folder: /home/learner/lab/functions-and-operators/sizes
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/sizes
  rm -f /home/learner/lab/functions-and-operators/sizes/*.txt
  psql -q -c "DROP TABLE IF EXISTS files CASCADE" \
    -c "CREATE TABLE files (id serial primary key, body text)" \
    -c "INSERT INTO files (body) SELECT repeat('x', 200) FROM generate_series(1, 2000)" \
    -c "DROP TABLE IF EXISTS blank CASCADE" \
    -c "CREATE TABLE blank (id int)"
hints:
  - "`psql -tA -F '|'` puts one row on one line with the separator these checks want."
  - "The three booleans of step 1 fit in one select, and none of them names a byte count."
  - "`pg_size_pretty` takes a bigint, so the literal needs a cast."
checks:
  - name: "Three relationships that hold on any machine"
    run: cat /home/learner/lab/functions-and-operators/sizes/parts.txt
    expect: "t|t|t"
  - name: "Parsed and formatted sizes"
    run: cat /home/learner/lab/functions-and-operators/sizes/units.txt
    expect: "1048576|1610612736|1024 bytes|2048 MB"
  - name: "Four value sizes"
    run: cat /home/learner/lab/functions-and-operators/sizes/cols.txt
    expect: "4|8|1|7"
  - name: "An empty table is empty"
    run: cat /home/learner/lab/functions-and-operators/sizes/empty.txt
    expect: "0 bytes"
solution: |
  cd /home/learner/lab/functions-and-operators/sizes
  psql -tA -F '|' -c "select pg_total_relation_size('files') = pg_table_size('files') + pg_indexes_size('files'), pg_relation_size('files') <= pg_table_size('files'), pg_indexes_size('files') > 0" > parts.txt
  psql -tA -F '|' -c "select pg_size_bytes('1 MB'), pg_size_bytes('1.5 GB'), pg_size_pretty(1024::bigint), pg_size_pretty(pg_size_bytes('2 GB'))" > units.txt
  psql -tA -F '|' -c "select pg_column_size(1::int), pg_column_size(1::bigint), pg_column_size(true), pg_column_size('abc'::text)" > cols.txt
  psql -tAc "select pg_size_pretty(pg_total_relation_size('blank'))" > empty.txt
```

```task
id: admin-cancel-terminate
title: "Stopping somebody else's query"
goal: |
  In `/home/learner/lab/functions-and-operators/signals`, start a long query in the background and
  stop it twice over, once each way. Find its pid in `pg_stat_activity` by polling until it appears
  rather than by sleeping a fixed time.

  1. Run `select pg_sleep(60)` in the background with its output going to `sleeper.log`. Poll
     `pg_stat_activity` for a backend other than your own whose query mentions `pg_sleep(60)`,
     cancel it, and wait for the background job to finish. Write `cancel.txt`: the number of lines
     in `sleeper.log` reporting that the statement was cancelled.
  2. Do the same again into `killed.log`, this time terminating the backend. Write
     `terminate.txt`: the number of lines reporting that the connection is being terminated.
  3. Write `gone.txt`: the number of backends still running `pg_sleep(60)`.
  4. Write `nosuch.txt`: the value `pg_cancel_backend(999999)` returns for a pid that is not a
     backend at all.
folder: /home/learner/lab/functions-and-operators/signals
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/signals
  rm -f /home/learner/lab/functions-and-operators/signals/*.txt
  rm -f /home/learner/lab/functions-and-operators/signals/*.log
hints:
  - '`psql -q -c "select pg_sleep(60)" > sleeper.log 2>&1 &` starts it; a bare `wait` waits for it.'
  - 'Poll with `while [ -z "$pid" ] && [ $n -lt 300 ]; do …; done`, and bound the loop so a missing backend cannot spin forever.'
  - "`pid <> pg_backend_pid()` keeps the polling session from finding itself."
  - "The two messages to count are `canceling statement` and `terminating connection`."
checks:
  - name: "One cancelled statement"
    run: cat /home/learner/lab/functions-and-operators/signals/cancel.txt
    expect: "1"
  - name: "One terminated connection"
    run: cat /home/learner/lab/functions-and-operators/signals/terminate.txt
    expect: "1"
  - name: "No sleeper left"
    run: cat /home/learner/lab/functions-and-operators/signals/gone.txt
    expect: "0"
  - name: "False for a pid that is not a backend"
    run: cat /home/learner/lab/functions-and-operators/signals/nosuch.txt
    expect: "f"
solution: |
  cd /home/learner/lab/functions-and-operators/signals
  psql -q -c "select pg_sleep(60)" > sleeper.log 2>&1 &
  pid=""; n=0
  while [ -z "$pid" ] && [ $n -lt 300 ]; do pid=$(psql -tAc "select pid from pg_stat_activity where query like '%pg_sleep(60)%' and pid <> pg_backend_pid() limit 1"); n=$((n+1)); done
  echo "found pid $pid after $n polls"
  psql -q -tAc "select pg_cancel_backend($pid)" > /dev/null
  wait
  grep -c 'canceling statement' sleeper.log > cancel.txt
  psql -q -c "select pg_sleep(60)" > killed.log 2>&1 &
  pid=""; n=0
  while [ -z "$pid" ] && [ $n -lt 300 ]; do pid=$(psql -tAc "select pid from pg_stat_activity where query like '%pg_sleep(60)%' and pid <> pg_backend_pid() limit 1"); n=$((n+1)); done
  echo "found pid $pid after $n polls"
  psql -q -tAc "select pg_terminate_backend($pid)" > /dev/null
  wait
  grep -c 'terminating connection' killed.log > terminate.txt
  psql -tAc "select count(*) from pg_stat_activity where query like '%pg_sleep(60)%' and pid <> pg_backend_pid()" > gone.txt
  psql -tAc "select pg_cancel_backend(999999)" 2>/dev/null > nosuch.txt
```

```task
id: admin-advisory
title: "A mutex with no table behind it"
goal: |
  In `/home/learner/lab/functions-and-operators/advisory`, work the advisory lock functions.

  1. Write `counted.txt`: one line, `a|b|c|d`, taking key 42 twice with `pg_try_advisory_lock` and
     releasing it twice with `pg_advisory_unlock`, all in one statement.
  2. Write `extra.txt`: the value a further `pg_advisory_unlock(42)` returns in a session that holds
     nothing. Keep its warning out of the file.
  3. Hold key 77 in a background session that stays open for a few seconds, poll `pg_locks` until
     the lock appears, then write `other.txt`: two lines, what `pg_try_advisory_lock(77)` returns in
     a second session while the holder is alive, and what it returns after the holder has gone.
  4. Write `xact.txt`: one line, `a|b`, the number of advisory locks held inside a transaction that
     has called `pg_advisory_xact_lock(9)`, and the number held after that transaction commits.
folder: /home/learner/lab/functions-and-operators/advisory
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/advisory
  rm -f /home/learner/lab/functions-and-operators/advisory/*.txt
hints:
  - "Each `psql` is its own session, which is what makes steps 2 and 3 possible."
  - '`psql -q -c "select pg_advisory_lock(77)" -c "select pg_sleep(5)" > /dev/null 2>&1 &` is a holder that stays open.'
  - "Poll with `select count(*) from pg_locks where locktype = 'advisory' and objid = 77` until it reads 1."
  - "Send stderr to /dev/null in step 2 so the warning does not land in the file."
checks:
  - name: "Taken twice, released twice"
    run: cat /home/learner/lab/functions-and-operators/advisory/counted.txt
    expect: "t|t|t|t"
  - name: "One unlock too many"
    run: cat /home/learner/lab/functions-and-operators/advisory/extra.txt
    expect: "f"
  - name: "Refused while held, granted once gone"
    run: cat /home/learner/lab/functions-and-operators/advisory/other.txt
    expect: |
      f
      t
  - name: "Released at commit"
    run: cat /home/learner/lab/functions-and-operators/advisory/xact.txt
    expect: "1|0"
solution: |
  cd /home/learner/lab/functions-and-operators/advisory
  psql -tA -F '|' -c "select pg_try_advisory_lock(42), pg_try_advisory_lock(42), pg_advisory_unlock(42), pg_advisory_unlock(42)" > counted.txt
  psql -tAc "select pg_advisory_unlock(42)" 2>/dev/null > extra.txt
  psql -q -c "select pg_advisory_lock(77)" -c "select pg_sleep(5)" > /dev/null 2>&1 &
  c=0; n=0
  while [ "$c" != "1" ] && [ $n -lt 300 ]; do c=$(psql -tAc "select count(*) from pg_locks where locktype = 'advisory' and objid = 77"); n=$((n+1)); done
  echo "holder seen after $n polls"
  psql -tAc "select pg_try_advisory_lock(77)" > other.txt
  wait
  psql -tAc "select pg_try_advisory_lock(77)" >> other.txt
  a=$(psql -q -tAc "begin; select pg_advisory_xact_lock(9); select count(*) from pg_locks where locktype = 'advisory'; commit;" | tail -n 1)
  b=$(psql -tAc "select count(*) from pg_locks where locktype = 'advisory'")
  printf '%s|%s\n' "$a" "$b" > xact.txt
```
