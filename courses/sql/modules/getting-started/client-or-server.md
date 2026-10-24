---
id: client-or-server
title: Client or server
summary: "The same table, the same query, two engines: one a library inside your process, the other a program with processes of its own. Watch a second writer be refused by SQLite and served by PostgreSQL, see what each one does with a word in a number column, and finish with the list of jobs each is the right answer to."
minutes: 30
objectives:
  - Describe the process model of an embedded engine and of a server
  - Name the processes a PostgreSQL server runs and what two of them do
  - Show what a second writer meets in SQLite and in PostgreSQL
  - Set a busy timeout so a waiting writer waits instead of failing
  - Compare the two engines on types, size on disk and backup
  - Choose the engine that fits a job, and say why
sources:
  - title: "PostgreSQL 1.2. Architectural Fundamentals"
    url: https://www.postgresql.org/docs/current/tutorial-arch.html
  - title: "SQLite distinctive features"
    url: https://sqlite.org/different.html
  - title: "SQLite file locking and concurrency"
    url: https://sqlite.org/lockingv3.html
  - title: "Appropriate uses for SQLite"
    url: https://sqlite.org/whentouse.html
resources:
  - title: "SQLite write-ahead logging"
    url: https://sqlite.org/wal.html
    kind: docs
    note: "The mode that lets one writer and many readers work at once. The answer to half the locking problems people blame on SQLite."
  - title: "PostgreSQL 20.4. Resource Consumption"
    url: https://www.postgresql.org/docs/current/runtime-config-resource.html
    kind: reference
    note: "What those background processes are spending, and the settings that bound them. Skim now, read in the module on configuration."
  - title: "SQLite is not a toy database"
    url: https://antonz.org/sqlite-is-not-a-toy-database/
    kind: article
    note: "A short tour of what SQLite does well, written for people who have only met it as a test fixture."
---

## Two engines, one query

Put the same rows in both engines and ask both the same question. First SQLite, which needs nothing but a filename:

```console runnable
$ mkdir -p ~/lab/getting-started/client-or-server

$ cd ~/lab/getting-started/client-or-server

$ sqlite3 trips.db "CREATE TABLE trips (id INTEGER PRIMARY KEY, city TEXT NOT NULL, minutes INTEGER NOT NULL) STRICT; INSERT INTO trips VALUES (1, 'Cairo', 34), (2, 'Lagos', 12), (3, 'Cairo', 51)"

$ sqlite3 trips.db "SELECT city, sum(minutes) FROM trips GROUP BY city ORDER BY 2 DESC"
Cairo|85
Lagos|12
```

Then PostgreSQL, which needs a server that is already running:

```console runnable
$ psql -c "CREATE TABLE trips (id int PRIMARY KEY, city text NOT NULL, minutes int NOT NULL)"
CREATE TABLE

$ psql -c "INSERT INTO trips VALUES (1, 'Cairo', 34), (2, 'Lagos', 12), (3, 'Cairo', 51)"
INSERT 0 3

$ psql -c "SELECT city, sum(minutes) FROM trips GROUP BY city ORDER BY 2 DESC"
 city  | sum 
-------+-----
 Cairo |  85
 Lagos |  12
(2 rows)
```

The SQL is identical, including `ORDER BY 2`, which orders by the second column of the select list — a convenience the standard allows and both engines implement. The answers are identical. Everything else about these two commands is different, and the rest of the lesson is that difference.

## What is running

SQLite ran inside `sqlite3`. When that process exited, nothing was left running: no daemon, no port, no socket, nothing to restart, nothing to monitor. The engine is a library, and `sqlite3` is one program that links it; your application links the same library and has the same privileges over the same file.

PostgreSQL was already running, and it is not one process:

```console runnable
$ ps -o pid,args -C postgres
    PID COMMAND
  94932 /usr/lib/postgresql/18/bin/postgres -D /var/lib/postgresql/18/main -c config_file=/etc/postgresql/18/main/postgresql.conf
  94933 postgres: 18/main: io worker 0
  94934 postgres: 18/main: io worker 1
  94935 postgres: 18/main: io worker 2
  94936 postgres: 18/main: checkpointer 
  94937 postgres: 18/main: background writer 
  94939 postgres: 18/main: walwriter 
  94940 postgres: 18/main: autovacuum launcher 
  94941 postgres: 18/main: logical replication launcher 
```

`ps -C postgres` selects processes by command name, and `-o pid,args` asks for the id and the command line. The first is the one you met in the last lesson, usually called the **postmaster**: it owns the data directory, listens for connections, and starts a process for each one. The others are its children, each with a job:

- **`io worker`** processes perform reads and writes asynchronously on behalf of the others, which is new in version 18.
- **`checkpointer`** writes modified pages from memory out to the data files at intervals, so that recovery after a crash has less to replay. [[durability-and-recovery]].
- **`background writer`** trickles dirty pages out between checkpoints so that a backend rarely has to write one itself.
- **`walwriter`** flushes the write-ahead log, the file that makes a commit survive a crash.
- **`autovacuum launcher`** starts the workers that clean up dead row versions and refresh planner statistics. [[mvcc-and-vacuum]].
- **`logical replication launcher`** starts workers for logical replication when any is configured. [[logical-decoding]].

A connection adds one more process, and that is why `\conninfo` had a **Backend PID**: every session gets a backend of its own, which is also why a thousand idle connections cost a thousand processes, and why [[from-application-code]] spends a lesson on pooling.

```quiz
id: client-server-processes
question: You connect four clients to one PostgreSQL server. How many processes are serving them?
options:
  - One, which multiplexes the four connections
  - text: Four backends, besides the postmaster and the background processes
    correct: true
  - Four threads inside the postmaster
  - It depends on how many queries they run
explain: "PostgreSQL uses one process per connection. The postmaster accepts the connection and forks a backend for it, which lives until the client disconnects. That design is why connection pooling matters: a connection is not free, even when idle."
```

## A second writer

Here is the difference you will actually feel. Hold a write transaction open in SQLite from another program, and try to write from `sqlite3` at the same time:

```console runnable
$ printf 'import sqlite3, time\nc = sqlite3.connect("trips.db", isolation_level=None)\nc.execute("BEGIN IMMEDIATE")\nc.execute("UPDATE trips SET minutes = minutes + 1 WHERE id = 1")\ntime.sleep(4)\nc.execute("COMMIT")\n' > hold.py

$ cat hold.py
import sqlite3, time
c = sqlite3.connect("trips.db", isolation_level=None)
c.execute("BEGIN IMMEDIATE")
c.execute("UPDATE trips SET minutes = minutes + 1 WHERE id = 1")
time.sleep(4)
c.execute("COMMIT")

$ sh -c 'python3 hold.py & sleep 1; sqlite3 trips.db "UPDATE trips SET minutes = minutes + 1 WHERE id = 2"; echo "exit status $?"; wait'
Error: stepping, database is locked (5)
exit status 5
```

`hold.py` opens the same file, starts a transaction with **`BEGIN IMMEDIATE`** — which takes the write lock straight away rather than at the first write — sleeps four seconds and commits. Everything else is the shell: `&` puts the holder in the background, `sleep 1` gives it time to take the lock, and `wait` at the end keeps the demonstration from ending before the holder has committed. The `sh -c` wrapper is there so that the background job belongs to that shell rather than to the one you are typing in, which keeps your own terminal free of job numbers; what is inside the quotes is what matters.

While the holder is in its four seconds, the `sqlite3` command tries to update a *different row*, and is refused: **`database is locked`**, SQLite result code **5**, which is `SQLITE_BUSY`.

Different row, same refusal, and that is the point: SQLite locks the whole database file for a write. One writer at a time, for the whole database, however many rows it touches.

The refusal is not the only option. A client can agree to wait:

```console runnable
$ sh -c 'python3 hold.py & sleep 1; sqlite3 -cmd ".timeout 10000" trips.db "UPDATE trips SET minutes = minutes + 1 WHERE id = 2"; echo "exit status $?"; wait'
exit status 0

$ sqlite3 trips.db "SELECT id, minutes FROM trips ORDER BY id"
1|36
2|13
3|51
```

**`.timeout 10000`** tells SQLite to retry a busy database for up to ten seconds before giving up, and `-cmd` runs that dot command before the SQL. The write then simply waits for the other transaction to finish and succeeds. Both updates are there: id 1 went up twice across the two demonstrations, id 2 once. A busy timeout is the first thing to set in any program that writes to a SQLite file, and its absence is the cause of most *database is locked* reports.

Now the same shape against PostgreSQL:

```console runnable
$ sh -c 'psql -c "BEGIN; UPDATE trips SET minutes = minutes + 1 WHERE id = 1; SELECT pg_sleep(4); COMMIT" > /dev/null & sleep 1; psql -c "UPDATE trips SET minutes = minutes + 1 WHERE id = 2"; echo "exit status $?"; wait'
UPDATE 1
exit status 0

$ psql -c "SELECT id, minutes FROM trips ORDER BY id"
 id | minutes 
----+---------
  1 |      35
  2 |      13
  3 |      51
(3 rows)
```

The first `psql` holds a transaction open for four seconds with `pg_sleep`, having already updated row 1, and its output goes to `/dev/null` so that only the second command's is left. That second command updates row 2 and returns **`UPDATE 1`** immediately, while the first is still sitting there. No lock, no wait, no timeout to configure: PostgreSQL locks the *row*, so two writers collide only when they want the same row.

Had both statements wanted row 1, the second would have waited for the first to commit or roll back, and then proceeded — and if two transactions each wait for a row the other holds, the server notices the deadlock and kills one of them with an error that names both. That is [[locking]], and the reason two sessions can read the same rows while one is updating them is the subject of [[mvcc-and-vacuum]].

```quiz
id: client-server-second-writer
question: Two programs write to the same SQLite file at the same time, touching different tables. What happens?
options:
  - Both succeed, because the tables are different
  - text: One waits or fails with database is locked, because the lock covers the whole file
    correct: true
  - The file is corrupted unless both use WAL mode
  - SQLite serializes them automatically with no delay
explain: "SQLite's write lock is on the database, not on a table or a row. The second writer gets SQLITE_BUSY, or waits if it has set a busy timeout. WAL mode lets readers continue during a write, but there is still one writer at a time."
```

## Types, size and backup

Three more differences worth seeing before choosing between them. A word in a number column, in each engine:

```console runnable
$ sqlite3 trips.db "INSERT INTO trips VALUES (4, 'Tunis', 'fourteen')"
Error: stepping, cannot store TEXT value in INTEGER column trips.minutes (19)

$ psql -c "INSERT INTO trips VALUES (4, 'Tunis', 'fourteen')"
ERROR:  invalid input syntax for type integer: "fourteen"
LINE 1: INSERT INTO trips VALUES (4, 'Tunis', 'fourteen')
                                              ^
```

Both refuse, but only because the SQLite table was declared `STRICT`. Without that keyword SQLite would have stored the word, and it is worth being clear about why: SQLite's types are suggestions attached to columns, with values carrying their own type, while PostgreSQL's types are a contract checked on the way in. PostgreSQL also has a hundred-odd types where SQLite has five, including dates, intervals, arrays, JSON with indexes over it, network addresses and ranges, all of which [[data-types]] and [[more-data-types]] cover.

Size on disk, for the same three rows:

```console runnable
$ du -sh trips.db
8.0K	trips.db

$ sudo du -sh /var/lib/postgresql/18/main
63M	/var/lib/postgresql/18/main
```

The SQLite database is a file of eight kilobytes. The PostgreSQL *cluster* is 63 megabytes before your rows are counted, because a data directory holds the catalog of every database, the write-ahead log, the statistics, and the four databases from the last lesson. That fixed cost is nothing on a server and everything in a phone app, which is most of the argument in one line. `sudo` is needed because the directory belongs to `postgres` and is readable by nobody else, which is itself a difference: your SQLite file is as private as its permissions, and no more.

Backup follows from the same fact. The SQLite database can be copied with `cp` when nothing is writing, or with `.backup` while something is; both give you a file that opens anywhere. A PostgreSQL cluster cannot be copied with `cp` while it runs, because the files are being written continuously and a copy would be inconsistent. You take a logical dump with `pg_dump`, or a physical backup with `pg_basebackup` plus the log that follows it, and [[backup-and-restore]] is the module for both.

## Which one belongs where

Neither engine is the serious one. They answer different questions, and the questions are concrete:

**SQLite fits** when the data belongs to one program: a desktop or phone application's own store, a command-line tool's state, a browser's history, a cache, a test fixture that must be created in a millisecond, a data file you ship to someone, an analysis of a file on your laptop. It fits when there is one writer, when the readers are in the same process or on the same machine, and when you want no operational surface at all. It is the most widely deployed database in the world for exactly these reasons.

**PostgreSQL fits** when the data belongs to the organisation rather than to a program: several applications or several instances of one, writers on other machines, data that outlives every program that touches it. It brings the things a shared database needs — roles and permissions, network access, many concurrent writers, replication, point-in-time recovery, a planner for large queries, extensions, procedural languages — and it asks for operations in return: a process to run, configuration, upgrades, monitoring, backups.

The honest edges are worth knowing too. SQLite handles far more read traffic than people assume, especially in WAL mode, and runs happily at gigabytes; it is not a toy. PostgreSQL runs happily in a container next to one application and is not reserved for large systems. What you should not do is reach for SQLite because a server felt heavy and then add a second writer, or reach for PostgreSQL for a single-user desktop tool and ship an installer with a database server in it. [[other-engines]] puts MySQL, the embedded alternatives and the non-relational stores on the same map.

```mistakes
- **Writing to a SQLite file from several processes without a busy timeout.** The second writer fails immediately with `SQLITE_BUSY`. Set `.timeout`, or the equivalent in your driver, before anything else.
- **Blaming SQLite for corruption after copying a file mid-write.** A plain `cp` of a database being written is not a backup. Use `.backup`, or stop the writers.
- **Expecting SQLite's lock to be per table.** It covers the database file. WAL mode helps readers, not a second writer.
- **Expecting a plain SQLite table to enforce its types.** Declare `STRICT`, or treat the type names as documentation.
- **Counting a PostgreSQL cluster's size as your data's size.** Tens of megabytes are the catalog, the log and the template databases.
- **Reading a PostgreSQL data directory with ordinary tools.** It belongs to `postgres`, and poking at it while the server runs is how people lose databases. Ask the server instead.
- **Treating one process per connection as free.** Thousands of idle connections are thousands of processes. Pool them.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task can be done on its own.

```task
id: client-server-same-answer
title: Same question, both engines
goal: |
  Work in `~/lab/getting-started/client-or-server`.

  Create a table named `trips` in a SQLite database called `trips.db` and another named `trips` in your `learner` database in PostgreSQL. Both get the same three rows: id 1 Cairo 34, id 2 Lagos 12, id 3 Cairo 51, with a primary key on `id`, text that cannot be null for `city`, and an integer that cannot be null for `minutes`. Declare the SQLite one `STRICT`.

  Then write `sqlite.txt` and `postgres.txt`, each holding the answer to *minutes per city, largest first*, as bare `city|minutes` lines.
setup: |
  mkdir -p /home/learner/lab/getting-started/client-or-server
hints:
  - '`GROUP BY city` with `sum(minutes)`, and `ORDER BY 2 DESC` to order by the second column.'
  - 'For bare lines, SQLite needs nothing special and PostgreSQL needs `-tA`.'
  - 'A PostgreSQL table in the way of a repeat attempt can be dropped with `DROP TABLE trips`.'
checks:
  - name: Both engines hold the three rows
    run: cd /home/learner/lab/getting-started/client-or-server && test "$(sqlite3 trips.db 'SELECT count(*) FROM trips')" = 3 && test "$(psql -tAc 'SELECT count(*) FROM trips')" = 3 && echo both
    expect: both
  - name: The SQLite table is STRICT and typed as asked
    run: cd /home/learner/lab/getting-started/client-or-server && sqlite3 trips.db "SELECT count(*) FROM sqlite_master WHERE name = 'trips' AND sql LIKE '%STRICT%'" && sqlite3 trips.db "INSERT INTO trips VALUES (9, 'Tunis', 'nine')" 2>&1 | grep -c "INTEGER column"
    expect: |
      1
      1
  - name: The two answers agree with each other
    run: cd /home/learner/lab/getting-started/client-or-server && test "$(cat sqlite.txt)" = "$(cat postgres.txt)" && cat sqlite.txt
    expect: |
      Cairo|85
      Lagos|12
  - name: Each file matches its own engine's answer now
    run: cd /home/learner/lab/getting-started/client-or-server && test -s sqlite.txt && test -s postgres.txt && test "$(cat sqlite.txt)" = "$(sqlite3 trips.db 'SELECT city || char(124) || sum(minutes) FROM trips GROUP BY city ORDER BY sum(minutes) DESC')" && test "$(cat postgres.txt)" = "$(psql -tAc 'SELECT city, sum(minutes) FROM trips GROUP BY city ORDER BY 2 DESC')" && echo consistent
    expect: consistent
solution: |
  cd ~/lab/getting-started/client-or-server
  sqlite3 trips.db "CREATE TABLE trips (id INTEGER PRIMARY KEY, city TEXT NOT NULL, minutes INTEGER NOT NULL) STRICT; INSERT INTO trips VALUES (1, 'Cairo', 34), (2, 'Lagos', 12), (3, 'Cairo', 51)"
  psql -c "DROP TABLE IF EXISTS trips"
  psql -c "CREATE TABLE trips (id int PRIMARY KEY, city text NOT NULL, minutes int NOT NULL)"
  psql -c "INSERT INTO trips VALUES (1, 'Cairo', 34), (2, 'Lagos', 12), (3, 'Cairo', 51)"
  sqlite3 trips.db "SELECT city, sum(minutes) FROM trips GROUP BY city ORDER BY 2 DESC" > sqlite.txt
  psql -tAc "SELECT city, sum(minutes) FROM trips GROUP BY city ORDER BY 2 DESC" > postgres.txt
  cat sqlite.txt postgres.txt
```

```task
id: client-server-busy
title: Make the busy writer wait
goal: |
  The button below creates `locked.db` with one table and one row, and `hold.sh`, a script that holds a write transaction on that database open for four seconds.

  Run `sh hold.sh &` to start it, then, while it holds the lock, write to the same database from `sqlite3` twice: once so that the attempt fails, and once so that it waits and succeeds. Record the failure's message in `busy.txt` and leave the row's value at 3 when everything has finished.
setup: |
  @include shared/locked-db.sh
hints:
  - 'With no timeout, the second writer fails at once; redirect its error with `2>` into the file.'
  - '`sqlite3 -cmd ".timeout 10000" locked.db "..."` waits up to ten seconds for the lock.'
  - 'The row starts at 1; the holder adds nothing, so the two successful updates are yours. One fails and one succeeds, so add 1 twice and check.'
checks:
  - name: The refusal was recorded, with SQLite's own words
    run: cd /home/learner/lab/getting-started/client-or-server && grep -c "database is locked" busy.txt
    expect: "1"
  - name: A second attempt got through, so the counter moved twice, and nothing is holding the database now
    run: cd /home/learner/lab/getting-started/client-or-server && sqlite3 locked.db "UPDATE counter SET n = n WHERE id = 1" && sqlite3 locked.db "SELECT n FROM counter WHERE id = 1"
    expect: "3"
solution: |
  cd ~/lab/getting-started/client-or-server
  sh hold.sh &
  sleep 1
  sqlite3 locked.db "UPDATE counter SET n = n + 1 WHERE id = 1" 2> busy.txt
  cat busy.txt
  sqlite3 -cmd ".timeout 10000" locked.db "UPDATE counter SET n = n + 1 WHERE id = 1"
  wait
  sqlite3 -cmd ".timeout 10000" locked.db "UPDATE counter SET n = n + 1 WHERE id = 1"
  sqlite3 locked.db "SELECT n FROM counter WHERE id = 1"
```

```task
id: client-server-which-processes
title: Write down what the server is running
goal: |
  Save, to `processes.txt` in this lesson's directory, one line for each of the PostgreSQL background processes running on this machine, taken from `ps` rather than typed by hand. Keep the postmaster's line too.

  Then write `backends.txt` with a single bare number: how many backends are serving client connections at this moment, according to the server itself.
setup: |
  mkdir -p /home/learner/lab/getting-started/client-or-server
hints:
  - '`ps -o pid,args -C postgres` selects the processes by command name.'
  - 'The server knows about its own sessions; `pg_stat_activity` has one row per backend, and `backend_type` says which are clients.'
  - 'Your own connection counts as a client backend, so the number is at least one.'
checks:
  - name: The file holds the postmaster and the usual background processes
    run: cd /home/learner/lab/getting-started/client-or-server && grep -qc 'config_file=' processes.txt && grep -q 'checkpointer' processes.txt && grep -q 'walwriter' processes.txt && grep -q 'autovacuum launcher' processes.txt && echo found
    expect: found
  - name: It came from ps, with pids in it
    run: cd /home/learner/lab/getting-started/client-or-server && grep -c -E '^ *[0-9]+ ' processes.txt
    match: '^([5-9]|[1-9][0-9]+)$'
  - name: The backend count is a number the server agrees with
    run: cd /home/learner/lab/getting-started/client-or-server && test "$(cat backends.txt)" -ge 1 && test "$(cat backends.txt)" -le "$(psql -tAc "SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend'")" && echo plausible
    expect: plausible
solution: |
  cd ~/lab/getting-started/client-or-server
  ps -o pid,args -C postgres > processes.txt
  cat processes.txt
  psql -tAc "SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend'" > backends.txt
  cat backends.txt
```
