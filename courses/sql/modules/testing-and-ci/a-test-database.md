---
id: a-test-database
title: "A test database"
objective: "Create and drop a test database per run from a template, and measure what the template saves."
objectives:
  - "Build a database from scratch by replaying every migration, and see why that is the slow baseline for a test suite."
  - "Build a template once and copy it with CREATE DATABASE ... TEMPLATE, and count what the copy saves over a per-run migration replay."
  - "Keep other sessions off the template so the copy can read it, protect it with datistemplate, and give each run a clean database of its own."
---

## The lab, and the slow baseline

A test suite that touches the database needs a database to touch, and it needs a fresh one: a run that inherits the rows the last run left behind is a run whose results you cannot trust. The obvious way to get a fresh database is to build one from nothing every time: `CREATE DATABASE`, then run every migration the project has, so the new database has the schema the code expects. This lesson is about why that obvious way is the slow one, and the one change that makes it fast.

The lab is a single cluster in `/home/learner/td` on port 6430, and a driver `td.py` that reads the port from `CPORT` and plays the part of a test harness. The project's schema is ten statements the driver calls its migrations: four tables with their foreign keys, two indexes, and the seed rows a test needs to have something to read. Building a test database from scratch means creating an empty database and replaying all ten.

```console runnable
$ CPORT=6430 python3 td.py scratch
built t_scratch from nothing:
  CREATE DATABASE, then replayed 10 migration statements
  tables now: 4  books rows: 4
this is the slow baseline: every run replays every migration
```

Ten statements is nothing. But a real project's migrations are not ten statements; they are hundreds, built up over years, and every one of them runs every time you build a database this way. A suite that creates a fresh database per test file, or per test, pays that cost again and again, and the replay is pure overhead: the migrations always produce the same schema, so running them a thousand times computes the same answer a thousand times.

## A template built once

The waste is replaying the migrations, so the fix is to replay them once. Build one database, run the migrations into it, and keep it. Call it a template: it is the schema the test databases should start from, built a single time.

The template is an ordinary database. Nothing about building it is special; it is the same `CREATE DATABASE` and the same ten migrations as the scratch build. The difference is what you do with it next: instead of running a test against the template, or throwing it away, you copy it.

```console runnable
$ CPORT=6430 python3 td.py template
built the template tmpl once:
  replayed 10 migration statements into it
  it holds the schema: tables 4  books rows: 4
the migrations run once here, not once per test database
```

So far this looks like more work, not less: we have built a database and we are about to build more. The saving comes from how the copy is made.

## CREATE DATABASE ... TEMPLATE

`CREATE DATABASE t1 TEMPLATE tmpl` does not create an empty database and fill it. It copies the template's files on disk directly into the new database, block for block, and the new database is the template's exact contents the instant the statement returns. The migrations are not replayed; they were already run, once, when the template was built, and the copy inherits their result.

Every database in PostgreSQL is in fact created from a template. The plain `CREATE DATABASE t1` you ran for the scratch build copied the built-in template `template1`, which is why a brand-new database already has the system catalogs and any extensions `template1` carries. Naming your own template just points the same machinery at a database that already has your schema.

```console runnable
$ CPORT=6430 python3 td.py copy
create database t1 template tmpl:
  copied in one statement, no migrations replayed
  t1 already holds the schema: tables 4  books rows: 4
```

One statement, and `t1` has the four tables, the indexes and the seed rows, with not one migration replayed. That is the whole idea; the rest of the lesson is what it costs, what it guarantees, and how to use it without stepping on the two things that can go wrong.

## What the template saves

The saving is exact, and it is worth counting rather than guessing, because wall-clock time on a shared machine tells you more about the machine than about the method. Count statements instead. Preparing five test databases from scratch runs, for each one, a `CREATE DATABASE` and all ten migrations: five times eleven. Preparing them from a template builds the template once, eleven statements, and then copies it five times, one statement each.

```console runnable
$ CPORT=6430 python3 td.py saves
to prepare 5 test databases:
  from scratch: 55 statements  (5 x (1 create + 10 migrations))
  from a template: 16 statements  (1 build of 11 + 5 copies)
  migration replays: scratch 50  template 10
the template replays the migrations once, then copies; scratch replays them every run
```

The migrations run ten times either way the template is built, but after that the scratch path keeps replaying them and the template path never does: fifty migration replays against ten. The gap is the number of databases times the number of migrations, which is to say it grows with both the size of your suite and the length of your migration history, exactly the two numbers that grow over a project's life. For a single database the template is a statement slower, because you paid to build it and have copied it only once; it earns its keep the moment you need more than one.

## The copy is exact

A test database is only useful if it starts from a known state, so it matters that the copy is not approximately the template but exactly it. The copy is a block-for-block duplicate of the template's files, so every table, every index, every constraint and every seed row the template held is present in the copy, identical, with nothing added and nothing left out.

```console runnable
$ CPORT=6430 python3 td.py identical
template and copy compared:
  tables: authors, book_tags, books, tags == authors, book_tags, books, tags
  indexes on books: 3 == 3
  seed rows (authors, books, tags): 3,4,2 == 3,4,2
the copy starts from exactly the state the template was left in
```

This is why the template is built from the same migrations as the real database: whatever state the migrations leave, the template holds, and every test database is handed that state. Seed the template the way a test expects to find the world, and every test finds that world without doing anything to set it up.

## The template needs no other sessions

The copy works by reading the template's files, and it needs them to hold still while it reads. So PostgreSQL refuses to copy a template that any other session is connected to: if a connection is open to the source database, `CREATE DATABASE ... TEMPLATE` fails rather than copy a database that might be changing under it.

```console runnable
$ CPORT=6430 python3 td.py noconnections
with a session connected to the template:
  create database ... template tmpl -> 55006 ObjectInUse
  with the connection closed, the copy succeeds
a template is copied file-by-file, so it must have no other sessions
```

The error is `55006`, an `ObjectInUse`, and it is the single most common surprise with template databases: a connection you forgot to close, a pooler holding the template open, a `psql` left running in another terminal, and every copy fails until it is gone. The template is a thing to copy from, not to work in; keep your sessions off it, and the copy has the quiet it needs.

## datistemplate

A database can be marked as a template by setting `datistemplate` to true in `pg_database`. The flag does two things. It lets a user who is not the owner use the database as a template, which is what you want for a shared base that many test runs copy. And it protects the database from being dropped by accident: `DROP DATABASE` refuses a database with the flag set.

```console runnable
$ CPORT=6430 python3 td.py datflag
marked tmpl as a template: datistemplate = True
  drop database tmpl -> 42809 WrongObjectType
  with the flag cleared, the drop succeeds
a template database is protected from DROP until the flag is cleared
```

The refusal is `42809`, a `WrongObjectType`: the server will not drop a template database, on the grounds that a template is a thing other databases are built from and dropping it out from under them is almost never what you meant. To drop it on purpose you clear the flag first and then drop it, which is a deliberate two-step rather than a slip. Marking your test template this way is cheap insurance; the flag is not required to copy a database you own, but it is a good habit for the one database your whole suite depends on.

## A clean slate each run

The point of all this is that each run starts clean, so look at what a run does to its database and what happens next. A test run reads and writes: it deletes rows, inserts rows, leaves the database in whatever state its assertions drove it to. That is fine, because the database is disposable. When the run is done, drop it and copy a fresh one from the template, and the next run starts from the template's state, not from the wreckage of the last one.

```console runnable
$ CPORT=6430 python3 td.py dropfresh
a test run changed t1: books rows 4 -> 1
after drop and recreate from tmpl: books rows 1 -> 4
every run starts from the template, not from the last run's mess
```

Dropping a database needs the same quiet the template copy needs: a database with sessions connected to it cannot be dropped, so the harness terminates any leftover backends first. With that done, the drop-and-recreate is two statements that return the database to the template's state exactly, however thoroughly the previous run churned it.

## A database per run

Dropping and recreating one well-known database works when runs happen one at a time, but a suite that runs in parallel has many runs wanting a database at once, and they must not share one. Give each run its own database with a name of its own, copied from the one template, and the runs never collide: each has a private copy to read and write and drop, and what one run does to its copy is invisible to the others.

```console runnable
$ CPORT=6430 python3 td.py perrun
two runs, two databases from one template:
  run A uses t_run_a, run B uses t_run_b
  A deletes a book: A has 3  B still has 4
each run gets its own copy; they never share state
```

This is the same template copied more than once, which it is built to allow. The template is read-only as far as the runs are concerned; the copies are where the work happens, one per run, each isolated by having its own database rather than by any locking or cleanup between runs. A fresh name per run also sidesteps the terminate-and-drop dance, because no two runs are ever contending for the same database to recreate.

## The rule

A test database should be a copy, not a build. Run your migrations once, into a template, and let every test database be a one-statement copy of it: the migrations stop being a per-run cost and become a one-time one, and the copy is an exact, known starting point that no previous run can have spoiled. Keep your sessions off the template so the copy can read it, mark it `datistemplate` so it is not dropped by accident, and drop each test database when its run is done or give each run a name of its own.

```console runnable
$ CPORT=6430 python3 td.py rule
build the template once from your migrations, so they run a single time
create each test database from it with one CREATE DATABASE ... TEMPLATE
drop it when the run is done, or use a fresh name per run
the template turns a per-run migration replay into a per-run file copy
```

The next lesson fills that template and those databases with the rows a test needs to find, which is the other half of a fresh database: a known schema, from this lesson, and known data, from the next.

```quiz
id: q-td-why-fresh
question: "Why does a test suite need a fresh database for each run rather than reusing one?"
options:
  - text: "A run that inherits the rows a previous run left behind cannot be trusted, because its results depend on that leftover state."
    correct: true
    explain: "The point of a fresh database is a known starting state; a run that reads another run's rows has results that depend on history, not on what the test set up."
  - text: "PostgreSQL refuses to run two test suites against the same database."
    why: "Nothing in the server forbids it; the problem is that shared state makes the results unreliable, not that the server blocks it."
  - text: "A reused database loses its schema between runs."
    why: "The schema persists fine; it is the leftover data, not a lost schema, that makes a reused database untrustworthy."
  - text: "Reusing a database is slower than creating a new one."
    why: "Reuse is usually faster, not slower; the reason to avoid it is correctness, not speed."
```

```quiz
id: q-td-scratch-cost
question: "What makes the from-scratch approach slow for a large project?"
options:
  - text: "Every build replays every migration, and a long migration history is replayed in full for each database created."
    correct: true
    explain: "The migrations always produce the same schema, so replaying hundreds of them for every test database recomputes the same result over and over."
  - text: "CREATE DATABASE is a slow statement on its own."
    why: "The single CREATE DATABASE is cheap; the cost is the migrations replayed after it, once per database."
  - text: "The migrations are recompiled each time they run."
    why: "SQL is not compiled ahead of time here; the cost is executing every migration again, not compiling them."
  - text: "Each build rebuilds the system catalogs from source."
    why: "The catalogs come from the template the new database is copied from; they are not rebuilt from source per build."
```

```quiz
id: q-td-template-once
question: "What is the key idea of a template database?"
options:
  - text: "Run the migrations once into one database, keep it, and copy it for each test database instead of replaying the migrations."
    correct: true
    explain: "The waste was replaying the migrations, so the fix is to replay them a single time into a template and make every test database a copy of it."
  - text: "Keep a SQL file of the schema and run it faster than the migrations."
    why: "A schema file is still replayed per database; the template avoids replay entirely by copying an already-built database."
  - text: "Mark one database read-only so tests cannot change it."
    why: "The template is not about read-only enforcement; it is a thing you copy, and the copies are freely writable."
  - text: "Store the schema in the system catalogs so it never needs rebuilding."
    why: "The schema always lives in the catalogs; the template's point is copying a built database, not a special catalog trick."
```

```quiz
id: q-td-how-copy-works
question: "What does CREATE DATABASE t1 TEMPLATE tmpl actually do?"
options:
  - text: "It copies the template's files on disk block for block into the new database, so the new database is the template's exact contents with no migrations replayed."
    correct: true
    explain: "The copy is a block-for-block duplicate of the template's files; the migrations ran once, when the template was built, and the copy inherits their result."
  - text: "It records a reference to the template and shares its storage until the first write."
    why: "There is no copy-on-write sharing here; the new database gets its own full copy of the files immediately."
  - text: "It re-runs the migrations but skips the ones already applied to the template."
    why: "No migrations run during the copy at all; it is a file copy, not a replay."
  - text: "It exports the template to SQL and imports it into the new database."
    why: "There is no SQL dump and reload; the server duplicates the files directly, which is why it is fast."
```

```quiz
id: q-td-every-db-templated
question: "The plain CREATE DATABASE t1, with no TEMPLATE clause, still copies something. What?"
options:
  - text: "The built-in template1 database, which is why a new database already has the system catalogs and template1's extensions."
    correct: true
    explain: "Every database is created from a template, and the default is template1; naming your own template points the same machinery at a database that already carries your schema."
  - text: "Nothing: a plain CREATE DATABASE builds an empty database from scratch."
    why: "It is not built from nothing; it is copied from template1, which is why a fresh database already has the catalogs."
  - text: "The postgres maintenance database."
    why: "The default source is template1, not the postgres database, which is just a convenient place to connect."
  - text: "The most recently created database on the cluster."
    why: "The default is always template1, regardless of what was created last."
```

```quiz
id: q-td-measure
question: "Why count statements rather than measure wall-clock time to show what the template saves?"
options:
  - text: "Wall-clock time on a shared machine reflects the machine as much as the method, while the statement count is exact and reproducible."
    correct: true
    explain: "The saving is the migration replays avoided, which is a count of databases times migrations; that number is reproducible, a stopwatch on a busy host is not."
  - text: "Wall-clock time is always longer for the template approach."
    why: "The template approach is faster in practice; the reason to count is reproducibility, not that timing favours one side."
  - text: "PostgreSQL does not record how long a statement takes."
    why: "Timing is available; it is just not a reproducible measure on shared hardware, which is why a count is used."
  - text: "The statement count and the wall-clock time are the same thing."
    why: "They are not the same; the count is a stable proxy for the work, independent of how busy the machine is."
```

```quiz
id: q-td-no-sessions
question: "CREATE DATABASE ... TEMPLATE fails with 55006 (ObjectInUse). What causes it?"
options:
  - text: "Another session is connected to the template, and the copy refuses to read a source that might change under it."
    correct: true
    explain: "The copy reads the template's files and needs them to hold still, so one open connection, a forgotten psql or a pooler, makes every copy fail until it is closed."
  - text: "The template is larger than the free disk space."
    why: "A disk-space failure is a different error; 55006 is specifically about the source being in use by another session."
  - text: "The new database name is already taken."
    why: "A name clash is a different error; 55006 points at a connection to the template, not at the target name."
  - text: "The template has datistemplate set to false."
    why: "datistemplate is not required to copy a database you own; the 55006 is about an open session on the source."
```

```quiz
id: q-td-datistemplate
question: "What does setting datistemplate = true on a database do?"
options:
  - text: "It lets a non-owner use the database as a template and protects it from DROP until the flag is cleared."
    correct: true
    explain: "The flag marks a database as a template: a non-owner may copy it, and DROP DATABASE refuses it with 42809 until the flag is cleared, so it is not dropped by accident."
  - text: "It makes the database read-only for every user."
    why: "The flag does not make the database read-only; it governs who may copy it and protects it from DROP."
  - text: "It is required before any database can be used as a template."
    why: "You can copy a database you own without the flag; it is needed for non-owners and for drop protection, not for copying at all."
  - text: "It automatically drops the database when the last session disconnects."
    why: "The flag does the opposite of dropping: it protects the database from DROP until the flag is cleared."
```

```quiz
id: q-td-per-run
question: "A suite runs its test files in parallel. How do the runs each get a fresh database without colliding?"
options:
  - text: "Each run copies the one template into a database with its own name, so the copies are independent and never share state."
    correct: true
    explain: "One template, many copies: each run gets a private database to read, write and drop, and a fresh name per run also avoids the terminate-and-drop dance of a shared database."
  - text: "The runs take turns using one database, serialized by a lock."
    why: "Serializing defeats the parallelism; the point is a separate database per run so they need not take turns."
  - text: "They all connect to the template and roll back at the end."
    why: "Sessions connected to the template would block the copies with 55006, and a shared database is not isolated between runs."
  - text: "PostgreSQL isolates parallel connections to the same database automatically."
    why: "Transactions isolate within limits, but committed test data is visible to other runs; a database per run is what keeps them apart."
```

A test suite needs a fresh database with a known schema for every run, and the obvious way to get one is to build it from nothing each time: `CREATE DATABASE`, then replay every migration the project has. That is the slow baseline. The migrations always produce the same schema, so replaying hundreds of them for every test database recomputes the same answer again and again, and the cost grows with both the size of the suite and the length of the migration history. The fix is to replay the migrations once, into a database you keep and copy rather than test against. That database is a template: the schema the test databases start from, built a single time.

`CREATE DATABASE t1 TEMPLATE tmpl` does not create an empty database and fill it; it copies the template's files block for block, so `t1` holds the template's exact contents the instant the statement returns, with not one migration replayed. Every database is in fact made this way: a plain `CREATE DATABASE` copies the built-in `template1`, and naming your own template just points the same machinery at a database that already has your schema. Counted in statements rather than wall-clock time, preparing five databases from scratch runs five times eleven, while the template path builds once and copies five times, and the migration replays go from fifty to ten. For a single database the template is a statement slower; it earns its keep the moment you need more than one.

The copy reads the template's files, so it needs them to hold still: a `CREATE DATABASE ... TEMPLATE` against a database any other session is connected to fails with `55006`, an `ObjectInUse`, which is the most common surprise with templates. Mark the template with `datistemplate = true` and two things follow: a user who is not the owner may copy it, and `DROP DATABASE` refuses it with `42809`, a `WrongObjectType`, until the flag is cleared, cheap insurance for the one database the whole suite depends on. Each run is free to read, write and churn its copy, because the copy is disposable: drop it and recreate from the template when the run is done, or, for a suite that runs in parallel, give each run a database of its own copied from the one template so the runs never share state.

## Practical tasks

```task
id: td-t1
title: "Build from scratch, build from a template"
folder: /home/learner/lab/td-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/td-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6431
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/td-t1'
  fsync = off
  cluster_name = 'tdl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/td.py $W/td.py
  echo "setup done"
goal: |
  A cluster is running on port 6431 logging every statement, and `td.py` is already written and reads the port from `CPORT`. It keeps a ten-statement set of migrations (four tables, two indexes, seed rows) and builds databases from them. Show the slow from-scratch baseline against the template built once and copied, and count what the copy saves.
  scratch.txt: a database built from nothing, `CREATE DATABASE` then all ten migrations replayed, the slow baseline.
  template.txt: the same ten migrations replayed once into a template you keep rather than test against.
  copy.txt: `CREATE DATABASE t1 TEMPLATE tmpl` copying the template in one statement with no migration replayed.
  saves.txt: the statement counts for preparing five databases from scratch against from a template.
hints:
  - 'Set CPORT to 6431 so td.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are scratch for scratch.txt, template for template.txt, copy for copy.txt, saves for saves.txt.'
  - 'Building from scratch replays every migration per database; the template replays them once and copies.'
  - 'CREATE DATABASE ... TEMPLATE copies the template''s files block for block, replaying no migration.'
  - 'Counted in statements, five from scratch is 5 x 11; from a template it is 11 + 5.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/td-t1
  W=/home/learner/lab/td-t1
  export CPORT=6431
  echo "=== the slow baseline: every run replays every migration" > $W/scratch.txt
  python3 td.py scratch >> $W/scratch.txt
  echo "=== the template built once from the migrations" > $W/template.txt
  python3 td.py template >> $W/template.txt
  echo "=== CREATE DATABASE ... TEMPLATE copies with no replay" > $W/copy.txt
  python3 td.py copy >> $W/copy.txt
  echo "=== the statements a template saves over from-scratch" > $W/saves.txt
  python3 td.py saves >> $W/saves.txt
  cd $W
  for F in scratch.txt template.txt copy.txt saves.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' scratch.txt template.txt copy.txt saves.txt
  ls -1 scratch.txt template.txt copy.txt saves.txt
checks:
  - name: "the slow baseline: every run replays every migration"
    run: cd /home/learner/lab/td-t1 && test -s scratch.txt && cat scratch.txt
    expect: |
      === the slow baseline: every run replays every migration
      built t_scratch from nothing:
        CREATE DATABASE, then replayed 10 migration statements
        tables now: 4  books rows: 4
      this is the slow baseline: every run replays every migration
  - name: "the template built once from the migrations"
    run: cd /home/learner/lab/td-t1 && test -s template.txt && cat template.txt
    expect: |
      === the template built once from the migrations
      built the template tmpl once:
        replayed 10 migration statements into it
        it holds the schema: tables 4  books rows: 4
      the migrations run once here, not once per test database
  - name: "CREATE DATABASE ... TEMPLATE copies with no replay"
    run: cd /home/learner/lab/td-t1 && test -s copy.txt && cat copy.txt
    expect: |
      === CREATE DATABASE ... TEMPLATE copies with no replay
      create database t1 template tmpl:
        copied in one statement, no migrations replayed
        t1 already holds the schema: tables 4  books rows: 4
  - name: "the statements a template saves over from-scratch"
    run: cd /home/learner/lab/td-t1 && test -s saves.txt && cat saves.txt
    expect: |
      === the statements a template saves over from-scratch
      to prepare 5 test databases:
        from scratch: 55 statements  (5 x (1 create + 10 migrations))
        from a template: 16 statements  (1 build of 11 + 5 copies)
        migration replays: scratch 50  template 10
      the template replays the migrations once, then copies; scratch replays them every run
```

```task
id: td-t2
title: "The copy is exact, and protected"
folder: /home/learner/lab/td-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/td-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6432
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/td-t2'
  fsync = off
  cluster_name = 'tdl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/td.py $W/td.py
  echo "setup done"
goal: |
  A cluster is running on port 6432 logging every statement, and `td.py` reads the port from `CPORT`. Show that the copy starts from exactly the template's state, how the saving grows with the number of databases, and the two rules that keep a template usable: no other sessions, and the datistemplate flag.
  identical.txt: the template and a copy compared, tables, indexes and seed rows matching.
  buildcost.txt: the statements saved for one, ten and a hundred test databases.
  noconnections.txt: a copy refused with `55006` while a session holds the template, succeeding once it closes.
  datflag.txt: a datistemplate-marked database refusing `DROP` with `42809` until the flag is cleared.
hints:
  - 'Set CPORT to 6432 so td.py reaches this task cluster.'
  - 'The subcommands are identical for identical.txt, buildcost for buildcost.txt, noconnections for noconnections.txt, datflag for datflag.txt.'
  - 'The copy is a block-for-block duplicate, so every table, index and seed row is present and identical.'
  - '55006 is ObjectInUse: a template cannot be copied while another session is connected to it.'
  - '42809 is WrongObjectType: DROP DATABASE refuses a datistemplate database until the flag is cleared.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/td-t2
  W=/home/learner/lab/td-t2
  export CPORT=6432
  echo "=== the copy starts from exactly the template's state" > $W/identical.txt
  python3 td.py identical >> $W/identical.txt
  echo "=== the saving grows with the number of databases" > $W/buildcost.txt
  python3 td.py buildcost >> $W/buildcost.txt
  echo "=== a template must have no other sessions" > $W/noconnections.txt
  python3 td.py noconnections >> $W/noconnections.txt
  echo "=== datistemplate protects the template from DROP" > $W/datflag.txt
  python3 td.py datflag >> $W/datflag.txt
  cd $W
  for F in identical.txt buildcost.txt noconnections.txt datflag.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' identical.txt buildcost.txt noconnections.txt datflag.txt
  ls -1 identical.txt buildcost.txt noconnections.txt datflag.txt
checks:
  - name: "the copy starts from exactly the template's state"
    run: cd /home/learner/lab/td-t2 && test -s identical.txt && cat identical.txt
    expect: |
      === the copy starts from exactly the template's state
      template and copy compared:
        tables: authors, book_tags, books, tags == authors, book_tags, books, tags
        indexes on books: 3 == 3
        seed rows (authors, books, tags): 3,4,2 == 3,4,2
      the copy starts from exactly the state the template was left in
  - name: "the saving grows with the number of databases"
    run: cd /home/learner/lab/td-t2 && test -s buildcost.txt && cat buildcost.txt
    expect: |
      === the saving grows with the number of databases
      K=1   scratch=11    template=12   saved=-1
      K=10  scratch=110   template=21   saved=89
      K=100 scratch=1100  template=111  saved=989
      the saving grows with the number of test databases a run needs
  - name: "a template must have no other sessions"
    run: cd /home/learner/lab/td-t2 && test -s noconnections.txt && cat noconnections.txt
    expect: |
      === a template must have no other sessions
      with a session connected to the template:
        create database ... template tmpl -> 55006 ObjectInUse
        with the connection closed, the copy succeeds
      a template is copied file-by-file, so it must have no other sessions
  - name: "datistemplate protects the template from DROP"
    run: cd /home/learner/lab/td-t2 && test -s datflag.txt && cat datflag.txt
    expect: |
      === datistemplate protects the template from DROP
      marked tmpl as a template: datistemplate = True
        drop database tmpl -> 42809 WrongObjectType
        with the flag cleared, the drop succeeds
      a template database is protected from DROP until the flag is cleared
```

```task
id: td-t3
title: "A clean database per run"
folder: /home/learner/lab/td-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/td-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6433
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/td-t3'
  fsync = off
  cluster_name = 'tdl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  cp /var/tmp/td.py $W/td.py
  echo "setup done"
goal: |
  A cluster is running on port 6433 logging every statement, and `td.py` reads the port from `CPORT`. Show that each run starts clean: a churned database returned to the template's state by drop-and-recreate, and parallel runs isolated by a database of their own.
  dropfresh.txt: a run that changed its database returned to the template's state by drop and recreate.
  cleanstate.txt: a run that inserted a row, the template the fixed starting point the recreate returns to.
  perrun.txt: two runs with a database each from one template, one run's delete invisible to the other.
  rule.txt: the rule, build the template once, copy per database, drop or name per run.
hints:
  - 'Set CPORT to 6433 so td.py reaches this task cluster.'
  - 'The subcommands are dropfresh for dropfresh.txt, cleanstate for cleanstate.txt, perrun for perrun.txt, rule for rule.txt.'
  - 'A test database is disposable: drop it and recreate from the template to return to a known state.'
  - 'Parallel runs must not share a database; each copies the one template into a name of its own.'
  - 'The template is read-only to the runs; the copies are where the work and the churn happen.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/td-t3
  W=/home/learner/lab/td-t3
  export CPORT=6433
  echo "=== drop and recreate returns to the template's state" > $W/dropfresh.txt
  python3 td.py dropfresh >> $W/dropfresh.txt
  echo "=== the template is the fixed starting point" > $W/cleanstate.txt
  python3 td.py cleanstate >> $W/cleanstate.txt
  echo "=== each run gets its own copy, never shared" > $W/perrun.txt
  python3 td.py perrun >> $W/perrun.txt
  echo "=== build once, copy per database, drop or name per run" > $W/rule.txt
  python3 td.py rule >> $W/rule.txt
  cd $W
  for F in dropfresh.txt cleanstate.txt perrun.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' dropfresh.txt cleanstate.txt perrun.txt rule.txt
  ls -1 dropfresh.txt cleanstate.txt perrun.txt rule.txt
checks:
  - name: "drop and recreate returns to the template's state"
    run: cd /home/learner/lab/td-t3 && test -s dropfresh.txt && cat dropfresh.txt
    expect: |
      === drop and recreate returns to the template's state
      a test run changed t1: books rows 4 -> 1
      after drop and recreate from tmpl: books rows 1 -> 4
      every run starts from the template, not from the last run's mess
  - name: "the template is the fixed starting point"
    run: cd /home/learner/lab/td-t3 && test -s cleanstate.txt && cat cleanstate.txt
    expect: |
      === the template is the fixed starting point
      a run inserted a row: authors 3 -> 4
      recreated from the template: authors 4 -> 3
      the template is the fixed starting point every run returns to
  - name: "each run gets its own copy, never shared"
    run: cd /home/learner/lab/td-t3 && test -s perrun.txt && cat perrun.txt
    expect: |
      === each run gets its own copy, never shared
      two runs, two databases from one template:
        run A uses t_run_a, run B uses t_run_b
        A deletes a book: A has 3  B still has 4
      each run gets its own copy; they never share state
  - name: "build once, copy per database, drop or name per run"
    run: cd /home/learner/lab/td-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === build once, copy per database, drop or name per run
      build the template once from your migrations, so they run a single time
      create each test database from it with one CREATE DATABASE ... TEMPLATE
      drop it when the run is done, or use a fresh name per run
      the template turns a per-run migration replay into a per-run file copy
```
