---
id: pgbench
title: "pgbench"
summary: "The load generator in the distribution, from its three builtin scripts to a script of your own, and every number in its report."
minutes: 45
objectives:
  - "Initialize the four standard tables and read every field of the run report."
  - "Drive clients, threads, connections and the three query modes, and prove each one out of the server log."
  - "Write a custom script with variables, conditionals and a result read back, and say what each kind of script error costs."
  - "Run the same idea in MySQL with mysqlslap, and say what SQLite has instead."
---

The three programs in the last lesson send statements somebody else wrote.
This one writes its own. `pgbench` builds a small banking schema, sends
transactions against it as fast as a given number of clients can, and
prints how many got through and how long each took. That makes it two
things at once, and they are worth separating before anything else. It is
a benchmark, in the sense that the number it prints is a number, and it is
a load generator, in the sense that the load it puts on a server is real.
The second use is the one that earns it a lesson in a course about the
command line programs, because a configuration change, an index, a
checkpoint setting or a lock you read about in the module on
[[configuration]] or the module on [[locking]] is a claim, and `pgbench`
is how a claim becomes a measurement on your own machine.

The lab is one cluster on port 5945 under the home directory, with a
database called `bench` for the standard load and seven more empty ones so
that every initialization option gets a database of its own and nothing in
the lesson has to undo what the block before it did. The cluster logs
every statement and every authorized connection under an empty prefix, so
the claims about how many connections a run opens and what each query mode
sends over the wire are read out of the log rather than asserted. Beside
it are the course MySQL server for the one comparable program it ships and
a SQLite file for the comparison that turns out to be about what is
missing.

## The program and the scripts it already knows

```console runnable
$ ls /usr/bin/pgbench; pgbench --version
/usr/bin/pgbench
pgbench (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

`pgbench` lives in the same directory as everything else in the
distribution and reports the server version it was built against. Its
help text is long, and the half of it worth reading first is the
initialization half.

```console runnable
$ pgbench --help | sed -n '/^Initialization options/,/^Benchmarking options/p' | head -18
Initialization options:
  -i, --initialize         invokes initialization mode
  -I, --init-steps=[dtgGvpf]+ (default "dtgvp")
                           run selected initialization steps, in the specified order
                           d: drop any existing pgbench tables
                           t: create the tables used by the standard pgbench scenario
                           g: generate data, client-side
                           G: generate data, server-side
                           v: invoke VACUUM on the standard tables
                           p: create primary key indexes on the standard tables
                           f: create foreign keys between the standard tables
  -F, --fillfactor=NUM     set fill factor
  -n, --no-vacuum          do not run VACUUM during initialization
  -q, --quiet              quiet logging (one message each 5 seconds)
  -s, --scale=NUM          scaling factor
  --foreign-keys           create foreign key constraints between tables
  --index-tablespace=TABLESPACE
                           create indexes in the specified tablespace
```

Two of those lines carry the whole structure of the program. The `-i`
switch puts it in initialization mode, where it creates tables instead of
running transactions, and `-I` names the steps of that mode as single
letters in the order they should run, with a default of `dtgvp`. Every
other option here modifies one of those five steps.

The benchmarking half has a mirror of that idea. Instead of steps there
are scripts, and the program ships with three of them.

```console runnable
$ pgbench -b list
Available builtin scripts:
      tpcb-like: <builtin: TPC-B (sort of)>
  simple-update: <builtin: simple update>
    select-only: <builtin: select only>
```

A builtin script is named rather than written, and `-b list` is the only
way to see the three names without reading the manual. The longest is the
default, and the lesson uses all three.

## What initialization builds

```console runnable
$ pgbench -i bench 2>&1 | sed -E 's/\(elapsed [0-9.]+ s, remaining [0-9.]+ s\)/(the timings)/; s/^done in .*/done in <the timings>./'
dropping old tables...
NOTICE:  table "pgbench_accounts" does not exist, skipping
NOTICE:  table "pgbench_branches" does not exist, skipping
NOTICE:  table "pgbench_history" does not exist, skipping
NOTICE:  table "pgbench_tellers" does not exist, skipping
creating tables...
generating data (client-side)...
100000 of 100000 tuples (100%) of pgbench_accounts done (the timings)
vacuuming...
creating primary keys...
done in <the timings>.
```

Five lines for five steps. The first drops any tables left from a
previous run, which on an empty database produces four notices from the
server rather than four errors, since the statement `pgbench` sends is a
drop with `if exists` on it. Then the four tables, then the rows, then a
vacuum, then the primary keys. The timings are masked here because they
are timings, but the shape is not: data generation is the long step, and
on a bigger scale factor it is the only step that matters.

```console runnable
$ psql -w -X -d bench -tAc "select relname, reltuples::bigint, pg_size_pretty(pg_relation_size(oid)) from pg_class where relname like 'pgbench%' and relkind = 'r' order by 1"
pgbench_accounts|100000|13 MB
pgbench_branches|1|8192 bytes
pgbench_history|0|0 bytes
pgbench_tellers|10|8192 bytes
```

Four tables, and the row counts are the scale factor multiplied by four
fixed numbers. One hundred thousand accounts, ten tellers and one branch
per unit of scale, and a history table that starts empty because history
is what a run writes. The accounts table is thirteen megabytes for a
hundred thousand rows, which is a hundred and thirty bytes a row, which is
the eighty-four character filler column doing exactly what its name says.
This is a schema designed to be bigger than it looks.

```console runnable
$ psql -w -X -d bench -tAc "select indexname from pg_indexes where tablename like 'pgbench%' order by 1"
pgbench_accounts_pkey
pgbench_branches_pkey
pgbench_tellers_pkey
```

Three primary keys and no other index. The history table has none at all,
which is deliberate, since it is the table every transaction appends to
and an index on it would be measuring index maintenance rather than
appends.

```console runnable
$ psql -w -X -d bench -c "\d pgbench_accounts"
              Table "public.pgbench_accounts"
  Column  |     Type      | Collation | Nullable | Default 
----------+---------------+-----------+----------+---------
 aid      | integer       |           | not null | 
 bid      | integer       |           |          | 
 abalance | integer       |           |          | 
 filler   | character(84) |           |          | 
Indexes:
    "pgbench_accounts_pkey" PRIMARY KEY, btree (aid)
```

The accounts table in full. Four columns, one of them a fixed-width
character column that exists to make the row a realistic size, and one
index on the key the load looks rows up by.

```console runnable
$ psql -w -X -d bench -tAc "select count(*) from pgbench_branches"
1
```

The branch count is the scale factor, and that single row is how
`pgbench` finds out later what scale a database was built at. Nothing
records the scale anywhere else.

```console runnable
$ pgbench -i -s 2 b2 2>&1 | grep tuples | sed -E 's/\(elapsed [0-9.]+ s, remaining [0-9.]+ s\)/(the timings)/'
100000 of 200000 tuples (50%) of pgbench_accounts done (the timings)
200000 of 200000 tuples (100%) of pgbench_accounts done (the timings)
```

A scale factor of two generates twice the rows, and the progress lines
arrive every hundred thousand rows rather than at every percentage, which
is why a large initialization looks like it has stopped when it has not.

```console runnable
$ psql -w -X -d b2 -tAc "select relname, reltuples::bigint from pg_class where relname like 'pgbench%' and relkind = 'r' order by 1"
pgbench_accounts|200000
pgbench_branches|2
pgbench_history|0
pgbench_tellers|20
```

Every count doubled, and the branch table now has two rows, which is the
scale factor again.

## The three scripts, printed

```console runnable
$ pgbench --show-script=tpcb-like
-- tpcb-like: <builtin: TPC-B (sort of)>
\set aid random(1, 100000 * :scale)
\set bid random(1, 1 * :scale)
\set tid random(1, 10 * :scale)
\set delta random(-5000, 5000)
BEGIN;
UPDATE pgbench_accounts SET abalance = abalance + :delta WHERE aid = :aid;
SELECT abalance FROM pgbench_accounts WHERE aid = :aid;
UPDATE pgbench_tellers SET tbalance = tbalance + :delta WHERE tid = :tid;
UPDATE pgbench_branches SET bbalance = bbalance + :delta WHERE bid = :bid;
INSERT INTO pgbench_history (tid, bid, aid, delta, mtime) VALUES (:tid, :bid, :aid, :delta, CURRENT_TIMESTAMP);
END;
```

This is the default and the reason the report says TPC-B. Four variables
drawn at random, then a transaction of five statements, which is an update
of one account, a read of the balance it just wrote, two more updates of
the teller and the branch, and an append to the history table. The ranges
of the random draws are written in terms of a variable called `scale`,
which is where the branch count read a moment ago ends up.

```console runnable
$ pgbench --show-script=simple-update
-- simple-update: <builtin: simple update>
\set aid random(1, 100000 * :scale)
\set bid random(1, 1 * :scale)
\set tid random(1, 10 * :scale)
\set delta random(-5000, 5000)
BEGIN;
UPDATE pgbench_accounts SET abalance = abalance + :delta WHERE aid = :aid;
SELECT abalance FROM pgbench_accounts WHERE aid = :aid;
INSERT INTO pgbench_history (tid, bid, aid, delta, mtime) VALUES (:tid, :bid, :aid, :delta, CURRENT_TIMESTAMP);
END;
```

The simple update is the same transaction with the two contended updates
removed. The accounts table is a hundred thousand rows wide so two clients
rarely pick the same account, while there is exactly one branch row per
unit of scale, so the branch update is the one statement in the default
script that every client fights over. Dropping it is the difference
between measuring a server and measuring one row.

```console runnable
$ pgbench --show-script=select-only
-- select-only: <builtin: select only>
\set aid random(1, 100000 * :scale)
SELECT abalance FROM pgbench_accounts WHERE aid = :aid;
```

And the select-only script is one statement with no transaction around
it, which makes it the one to use when the thing being measured is reads.

## One run, field by field

```console runnable
$ pgbench -t 10 bench 2>&1 | sed -E 's/[0-9]+\.[0-9]+ ms/<a time> ms/; s/tps = [0-9.]+/tps = <a rate>/'
pgbench (18.6 (Ubuntu 18.6-0ubuntu0.26.04.1))
starting vacuum...end.
transaction type: <builtin: TPC-B (sort of)>
scaling factor: 1
query mode: simple
number of clients: 1
number of threads: 1
maximum number of tries: 1
number of transactions per client: 10
number of transactions actually processed: 10/10
number of failed transactions: 0 (0.000%)
latency average = <a time> ms
initial connection time = <a time> ms
tps = <a rate> (without initial connection time)
```

Every line of that is worth a sentence. The first names the client
version. The second is a vacuum of the four standard tables that
`pgbench` runs before every benchmark so that a run does not measure the
dead rows left by the run before it. Then the transaction type, which is
the script, and the scaling factor, which it read out of the branch table
rather than being told. Then the query mode, which is how the statements
are sent and has its own section below. Then clients and threads, which
default to one each. Then the maximum number of tries, which is one unless
retries are turned on. Then the transactions per client, which is what
`-t` set, and the number actually processed, which is written as a
fraction so that a run that gave up is visible at a glance. Then the
failures, then three numbers that are times and are masked here because no
two runs agree on them.

That initial connection time is reported separately, and the rate is
labelled as excluding it, which matters for a short run where connecting
is most of the work.

```console runnable
$ pgbench -t 10 -n bench 2>&1 | head -3
pgbench (18.6 (Ubuntu 18.6-0ubuntu0.26.04.1))
transaction type: <builtin: TPC-B (sort of)>
scaling factor: 1
```

The `-n` switch removes the vacuum. It is the right switch for a load
generator and the wrong one for a benchmark, since without it the first
run of a session measures a clean table and every later one does not.

```console runnable
$ pgbench -T 1 -n bench 2>&1 | grep -E "duration|per client|actually processed" | sed -E 's/processed: [0-9]+$/processed: <the count>/'
duration: 1 s
number of transactions actually processed: <the count>
```

With a duration instead of a transaction count, the per-client line
disappears, a duration line takes its place, and the processed count
becomes whatever got through, which is masked here because it is a rate in
disguise. Both forms exist because a benchmark wants a fixed amount of
work and a load generator wants a fixed amount of time.

```console runnable
$ pgbench -T 2 -P 1 -n bench 2>&1 | grep progress | sed -E 's/^progress: [0-9.]+ s, [0-9.]+ tps, lat [0-9.]+ ms stddev [0-9.]+,/progress: <the second> s, <the rate> tps, lat <the latency> ms stddev <the deviation>,/'
progress: <the second> s, <the rate> tps, lat <the latency> ms stddev <the deviation>, 0 failed
progress: <the second> s, <the rate> tps, lat <the latency> ms stddev <the deviation>, 0 failed
```

A progress line per second, carrying the rate and the latency over that
second only. This is the switch that turns a long run into something
worth watching, and the one to reach for when the question is whether
performance changes over time rather than what its average is.

## Clients, threads and connections

```console runnable
$ pgbench -c 4 -j 2 -t 5 -n bench 2>&1 | grep -E "number of (clients|threads|transactions)"
number of clients: 4
number of threads: 2
number of transactions per client: 5
number of transactions actually processed: 20/20
```

Four clients of five transactions each is twenty, and the fraction
confirms it. Clients are the number of sessions, threads are the number of
operating system threads those sessions are spread over, and the default
of one thread is enough until the client machine itself becomes the
bottleneck.

```console runnable
$ pgbench -c 1 -j 2 -t 2 -n bench 2>&1 | grep -E "number of (clients|threads)"
number of clients: 1
number of threads: 1
```

Asking for more threads than clients is not an error and not honoured.
The program caps the thread count at the client count in silence, which is
worth knowing before concluding that a thread setting did nothing.

```console runnable
$ cp p.log e1.log; pgbench -c 2 -t 3 -n bench > /dev/null 2>&1; echo "plain $(( $(grep -c 'database=bench' p.log) - $(grep -c 'database=bench' e1.log) ))"
plain 3
```

Two clients, and three authorized connections in the log. The extra one is
the setup connection `pgbench` opens to read the scale factor, which it
closes before the run. A benchmark that reports two clients therefore
appears in the server's connection log three times.

```console runnable
$ cp p.log e1.log; pgbench -C -c 2 -t 3 -n bench > /dev/null 2>&1; echo "reconnect $(( $(grep -c 'database=bench' p.log) - $(grep -c 'database=bench' e1.log) ))"
reconnect 7
```

With `-C` the picture changes completely. Each client reconnects before
every transaction, so two clients of three transactions each is six
connections plus the one for setup. This is how to measure what a
connection costs, which is the whole argument for the pooler in the module
on [[from-application-code]].

```console runnable
$ pgbench -C -c 2 -t 3 -n bench 2>&1 | grep -E "connection time|^tps" | sed -E 's/[0-9]+\.[0-9]+ ms/<a time> ms/; s/tps = [0-9.]+/tps = <a rate>/'
average connection time = <a time> ms
tps = <a rate> (including reconnection times)
```

And the report changes with it. The connection time line becomes an
average rather than a single measurement, and the rate is now labelled as
including reconnection, because with `-C` there is nothing left to
exclude.

## The three query modes

```console runnable
$ pgbench -S -M simple -t 3 -n bench 2>&1 | grep "query mode"
query mode: simple
```

The query mode is how each statement reaches the server, and there are
three. Rather than take the report's word for it, the next three readings
count what the server logged.

```console runnable
$ cp p.log e2.log; pgbench -S -M simple -t 3 -n bench > /dev/null 2>&1; echo "simple $(( $(grep -c 'statement: SELECT abalance' p.log) - $(grep -c 'statement: SELECT abalance' e2.log) ))"
simple 3
```

In simple mode each statement is a query with its parameters already
substituted into the text, so the server logs three statements for three
transactions of the select-only script.

```console runnable
$ cp p.log e2.log; pgbench -S -M extended -t 3 -n bench > /dev/null 2>&1; echo "extended $(( $(grep -c 'execute <unnamed>: SELECT abalance' p.log) - $(grep -c 'execute <unnamed>: SELECT abalance' e2.log) ))"
extended 3
```

In extended mode the statement and its parameters travel separately, and
the server logs an execute of an unnamed statement instead. Same count,
different wire protocol, which is the subject of the module on
[[the-wire-protocol]].

```console runnable
$ cp p.log e2.log; pgbench -S -M prepared -t 3 -n bench > /dev/null 2>&1; echo "prepared $(( $(grep -c 'execute P_0: SELECT abalance' p.log) - $(grep -c 'execute P_0: SELECT abalance' e2.log) ))"
prepared 3
```

In prepared mode the statement is prepared once per connection and
executed by name after that, so the log carries a named execute three
times and no parse after the first.

```console runnable
$ grep 'SELECT abalance' p.log | tail -1
LOG:  execute P_0: SELECT abalance FROM pgbench_accounts WHERE aid = $1;
```

That is the name, and it is worth memorising, because a server log full of
executes of a statement called P underscore zero is a `pgbench` run and
nothing else. The parameters are not in the log line unless parameter
logging is on, which the module on [[monitoring]] covers.

The practical difference between the three is that simple mode measures
parsing and planning on every statement, prepared mode measures almost
none of it, and the gap between them is how much of a workload is parse
overhead. A real application using a driver with prepared statements looks
like the third one.

## Where the time went

```console runnable
$ pgbench -r -t 10 -n bench 2>&1 | sed -n '/statement latencies/,$p' | sed -E 's/^ +[0-9]+\.[0-9]+/      <the latency>/'
statement latencies in milliseconds and failures:
      <the latency>           0 \set aid random(1, 100000 * :scale)
      <the latency>           0 \set bid random(1, 1 * :scale)
      <the latency>           0 \set tid random(1, 10 * :scale)
      <the latency>           0 \set delta random(-5000, 5000)
      <the latency>           0 BEGIN;
      <the latency>           0 UPDATE pgbench_accounts SET abalance = abalance + :delta WHERE aid = :aid;
      <the latency>           0 SELECT abalance FROM pgbench_accounts WHERE aid = :aid;
      <the latency>           0 UPDATE pgbench_tellers SET tbalance = tbalance + :delta WHERE tid = :tid;
      <the latency>           0 UPDATE pgbench_branches SET bbalance = bbalance + :delta WHERE bid = :bid;
      <the latency>           0 INSERT INTO pgbench_history (tid, bid, aid, delta, mtime) VALUES (:tid, :bid, :aid, :delta, CURRENT_TIMESTAMP);
      <the latency>           0 END;
```

With `-r` the report grows a per-statement section, and it is the most
useful thing in the program. One line per command of the script, in order,
with its average latency and its failure count, and the command text
printed verbatim so there is no guessing which line is which. The variable
assignments cost nothing because they happen in the client. Everything
below `BEGIN` is a round trip.

```console runnable
$ pgbench -r -S -t 10 -n bench 2>&1 | sed -n '/statement latencies/,$p' | sed -E 's/^ +[0-9]+\.[0-9]+/      <the latency>/'
statement latencies in milliseconds and failures:
      <the latency>           0 \set aid random(1, 100000 * :scale)
      <the latency>           0 SELECT abalance FROM pgbench_accounts WHERE aid = :aid;
```

The same section for the select-only script is two lines, and the first of
them is still the client-side draw. Comparing the second line here with
the `SELECT` line in the full script is the cheapest way to see what
sharing a transaction with four other statements costs.

## Choosing a script

```console runnable
$ pgbench -S -t 5 -n bench 2>&1 | grep "transaction type"
transaction type: <builtin: select only>
```

```console runnable
$ pgbench -N -t 5 -n bench 2>&1 | grep "transaction type"
transaction type: <builtin: simple update>
```

Two switches that are shorthands for two of the three builtin names.
`-S` is select-only and `-N` is the simple update, and both are older than
`-b`, which is why they exist at all.

```console runnable
$ pgbench -b select-only@3 -b simple-update@1 -t 8 -n bench 2>&1 | grep -E "transaction type|SQL script|weight"
transaction type: multiple scripts
SQL script 1: <builtin: select only>
 - weight: 3 (targets 75.0% of total)
SQL script 2: <builtin: simple update>
 - weight: 1 (targets 25.0% of total)
```

Several scripts in one run, each with a weight. The report switches to
saying multiple scripts, numbers them in the order they were given, and
prints the share of the total each weight is aiming at. The percentages
are a target rather than a guarantee, since each client picks its next
script at random with those weights, which means a short run will not
match them and a long one will.

## A script of your own

```console runnable
$ printf '%s\n' "\set n random(1, 10)" "SELECT :n AS chosen;" > one.sql; cat one.sql
\set n random(1, 10)
SELECT :n AS chosen;
```

A script is a file of statements with the backslash commands `pgbench`
understands mixed in. The `\set` command is one of them, and it assigns a
value to a variable in the client rather than on the server. The variable
is then written with a colon in front of it anywhere in a later statement,
and the client substitutes the value before the statement is sent.

```console runnable
$ pgbench -f one.sql -t 3 -n bench 2>&1 | grep -E "transaction type|actually processed"
transaction type: one.sql
number of transactions actually processed: 3/3
```

The transaction type is now the file name, which is how a report says the
script was not a builtin.

```console runnable
$ pgbench -r -f one.sql -t 3 -n bench 2>&1 | sed -n '/statement latencies/,$p' | sed -E 's/^ +[0-9]+\.[0-9]+/      <the latency>/'
statement latencies in milliseconds and failures:
      <the latency>           0 \set n random(1, 10)
      <the latency>           0 SELECT :n AS chosen;
```

And the per-statement breakdown proves where the work is. The draw is
free, the statement is a round trip.

```console runnable
$ printf '%s\n' "SELECT :tag AS tag;" > two.sql; pgbench -f two.sql -D tag=7 -t 1 -n bench 2>&1 | grep -E "actually processed"
number of transactions actually processed: 1/1
```

A variable can also come from the command line with `-D`, which is the
switch that makes one script file serve a table name, a row count or a
tenant identifier without being edited.

## Three ways a script fails, and three statuses

```console runnable
$ pgbench -f two.sql -t 1 -n bench 2>&1 | grep "^pgbench: error"
pgbench: error: client 0 script 0 aborted in command 0 query 0: ERROR:  syntax error at or near ":"
pgbench: error: Run was aborted; the above results are incomplete.
```

```console runnable
$ pgbench -f two.sql -t 1 -n bench > /dev/null 2>&1; echo "exit $?"
exit 2
```

Leave the variable undefined and the substitution does not happen at all.
The colon reaches the server as a colon, the server rejects the syntax,
and the whole run is abandoned with a status of two. This is the most
common mistake in a custom script and the least obvious, because the error
is a syntax error in a statement nobody typed.

```console runnable
$ printf '%s\n' "\nosuch 1" "SELECT 1;" > bad.sql; pgbench -f bad.sql -t 1 -n bench 2>&1
pgbench: error: bad.sql:1: invalid command in command "nosuch"
\nosuch 1
```

```console runnable
$ pgbench -f bad.sql -t 1 -n bench > /dev/null 2>&1; echo "exit $?"
exit 1
```

A backslash command the program does not know is caught while the file is
being read, before anything connects, and the message names the file and
the line. The status is one. The distinction matters in a script that
checks statuses, since a one here means the file is wrong and a two means
the server said no.

```console runnable
$ printf '%s\n' "SELECT nosuchcol;" > bad2.sql; pgbench -f bad2.sql -t 1 -n bench 2>&1 | grep "^pgbench: error"
pgbench: error: client 0 script 0 aborted in command 0 query 0: ERROR:  column "nosuchcol" does not exist
pgbench: error: Run was aborted; the above results are incomplete.
```

```console runnable
$ pgbench -f bad2.sql -t 1 -n bench > /dev/null 2>&1; echo "exit $?"
exit 2
```

And a statement the server refuses behaves exactly like the undefined
variable, because from the program's point of view it is the same event.
The client aborted in a command, the results are incomplete, and the
status is two. There is no option that makes `pgbench` carry on past a
plain SQL error, which is deliberate for a benchmark and inconvenient for
a load generator.

## Reading a result back into the script

```console runnable
$ printf '%s\n' "SELECT count(*) AS c FROM pgbench_branches \gset" "\if :c > 0" "SELECT 1 AS yes;" "\endif" > three.sql; cat three.sql
SELECT count(*) AS c FROM pgbench_branches \gset
\if :c > 0
SELECT 1 AS yes;
\endif
```

```console runnable
$ pgbench -f three.sql -t 2 -n bench 2>&1 | grep -E "actually processed"
number of transactions actually processed: 2/2
```

Three more backslash commands, borrowed from the client in the module on
[[psql-in-depth]]. The `\gset` suffix stores the columns of a one-row
result in variables named after them, and `\if` and `\endif` make the
statements between them conditional on a variable. Together they are how a
script finds out something about the database it is running against and
then behaves differently, which is the difference between a script that
works on one machine and a script that works anywhere. The count here is
two transactions, which means both of them took the branch.

## The per-transaction log

```console runnable
$ rm -f pgbench_log.*; pgbench -t 5 -n --log bench > /dev/null 2>&1; ls pgbench_log.* | sed -E 's/[0-9]+$/<the process id>/'
pgbench_log.<the process id>
```

With `--log` the program writes a file per thread named after the process
it ran in, in the current directory, with one line per transaction.

```console runnable
$ cat pgbench_log.* | wc -l; cat pgbench_log.* | head -1 | awk '{print NF " fields"}'
5
6 fields
```

Five transactions, five lines, six fields each. The fields are the client
number, the transaction number for that client, the latency in
microseconds, the script number, and the time the transaction ended as a
whole number of seconds and a remainder in microseconds. That is a
complete record of a run at the level of individual transactions, which is
what a latency distribution has to be computed from, since no field of the
report is a percentile.

```console runnable
$ cat pgbench_log.* | head -1 | awk '{print "client " $1 " transaction " $2 " script " $4}'
client 0 transaction 1 script 0
```

The first line names its client, its transaction and its script, which is
all a multi-script run needs to be taken apart afterwards.

```console runnable
$ rm -f mylog.*; pgbench -T 2 -n --log --log-prefix=mylog --aggregate-interval=1 bench > /dev/null 2>&1; ls mylog.* | sed -E 's/[0-9]+$/<the process id>/'; cat mylog.* | head -1 | awk '{print NF " fields"}'
mylog.<the process id>
15 fields
```

Two more options change the file rather than the run. The prefix names it
something other than the default, and the aggregate interval replaces one
line per transaction with one line per interval, fifteen fields wide,
carrying the counts and the sums needed to compute a mean and a deviation
for that interval. A run long enough to be interesting produces a log too
big to keep at one line per transaction, which is the whole reason the
aggregate form exists.

## The initialization steps as letters

```console runnable
$ pgbench -i -I dtp b3 2>&1 | grep -vE "NOTICE|elapsed|^done in"
dropping old tables...
creating tables...
creating primary keys...
```

```console runnable
$ psql -w -X -d b3 -tAc "select count(*) from pgbench_accounts"
0
```

Three letters instead of five. Dropping, creating and the primary keys,
with the data generation and the vacuum left out, which leaves four tables
with no rows in them. This is how a schema is created for something else
to fill, and the second reading proves it is empty.

```console runnable
$ pgbench -i -F 50 b3 > /dev/null 2>&1; psql -w -X -d b3 -tAc "select relname, reloptions from pg_class where relname like 'pgbench%' and relkind = 'r' order by 1"
pgbench_accounts|{fillfactor=50}
pgbench_branches|{fillfactor=50}
pgbench_history|
pgbench_tellers|{fillfactor=50}
```

The fill factor is a storage option, set on three of the four tables and
not on the history table, since the table that only ever grows at the end
has nothing to leave room for. Lowering it is how to give updates room on
the page rather than forcing them onto a new one, which is the subject of
the module on [[physical-storage]].

```console runnable
$ pgbench -i -I dtGvp b8 2>&1 | grep generating
generating data (server-side)...
```

Swapping the lower case letter for the capital moves data generation into
the server. Instead of the client building rows and sending them over a
copy, the server fills the table from a generated series of its own. On a
remote connection that is the difference between an initialization limited
by the network and one that is not.

## Unlogged, partitioned and with foreign keys

```console runnable
$ pgbench -i --unlogged-tables b5 > /dev/null 2>&1; psql -w -X -d b5 -tAc "select relname, relpersistence from pg_class where relname like 'pgbench%' and relkind = 'r' order by 1"
pgbench_accounts|u
pgbench_branches|u
pgbench_history|u
pgbench_tellers|u
```

Every one of the four tables marked unlogged. A table that writes no
write-ahead log is not crash safe, and for a benchmark table that is
rebuilt before every run that is a reasonable trade. It also changes what
is being measured, since the write-ahead log is often the thing under
test, which is the argument of the module on [[durability-and-recovery]].

```console runnable
$ pgbench -i -s 1 --partitions=2 --partition-method=hash b6 > /dev/null 2>&1; psql -w -X -d b6 -tAc "select relname, relkind from pg_class where relname like 'pgbench_accounts%' order by 1"
pgbench_accounts|p
pgbench_accounts_1|r
pgbench_accounts_1_pkey|i
pgbench_accounts_2|r
pgbench_accounts_2_pkey|i
pgbench_accounts_pkey|I
```

With partitions the accounts table becomes a partitioned table with two
leaves and a partitioned index over them, and the other three tables are
untouched. Hash is one of two methods the switch accepts, the other being
range, and this is the cheapest way to get a realistically partitioned
table to try the plans in the module on [[large-tables]] against.

```console runnable
$ pgbench -t 2 -n b6 2>&1 | grep partition
partition method: hash
partitions: 2
```

A run against a partitioned database says so in the report, which is how a
set of results is kept honest about what it was measured on.

```console runnable
$ pgbench -i --foreign-keys b7 2>&1 | grep "creating foreign keys"
creating foreign keys...
```

```console runnable
$ psql -w -X -d b7 -tAc "select conname from pg_constraint where contype = 'f' order by 1"
pgbench_accounts_bid_fkey
pgbench_history_aid_fkey
pgbench_history_bid_fkey
pgbench_history_tid_fkey
pgbench_tellers_bid_fkey
```

The sixth step is the one left out of the default, and it creates five
foreign keys, one on the accounts table and three on the history table and
one on the tellers. A default `pgbench` schema has none of them, so a
default run never measures the cost of checking one, which is the most
important thing to know about the default schema before quoting a number
from it.

## A rate, a latency limit and the failure counters

```console runnable
$ pgbench -R 50 -t 10 -n bench 2>&1 | grep -E "latency|rate limit|^tps" | sed -E 's/[0-9]+\.[0-9]+ ms/<a time> ms/; s/avg [0-9.]+ \(max [0-9.]+\) ms/avg <the lag> (max <the peak>) ms/; s/tps = [0-9.]+/tps = <a rate>/'
latency average = <a time> ms
latency stddev = <a time> ms
rate limit schedule lag: avg <the lag> (max <the peak>) ms
tps = <a rate> (without initial connection time)
```

With `-R` the clients stop going as fast as they can and aim for a rate
instead, and the report gains two lines. A latency deviation, which only
means something once there is a schedule to deviate from, and a schedule
lag, which is how far behind the intended schedule the run fell. A lag
that grows is the server failing to keep up with the requested rate, and
that is the measurement, rather than the rate itself.

```console runnable
$ pgbench -L 0.001 -t 10 -n bench 2>&1 | grep "latency limit"
number of transactions above the 0.0 ms latency limit: 10/10 (100.000%)
```

With a latency limit, transactions slower than the limit are counted and
reported as a fraction. The limit here is a thousandth of a millisecond so
that everything exceeds it, which makes the line readable. Set to
something realistic it answers the only latency question most people
actually have, which is how often the service was too slow rather than how
slow it was on average.

```console runnable
$ pgbench --failures-detailed --max-tries 3 -t 5 -n bench 2>&1 | grep -E "tries|fail|retr"
maximum number of tries: 3
number of failed transactions: 0 (0.000%)
number of serialization failures: 0 (0.000%)
number of deadlock failures: 0 (0.000%)
number of transactions retried: 0 (0.000%)
total number of retries: 0
```

And with retries turned on the report grows four counters that are
otherwise zero and omitted. Serialization failures and deadlock failures
are the two errors a transaction can be retried after, and the retry
counts say how often that happened. These lines are the reason `pgbench`
can be pointed at a serializable isolation level at all, which is the
subject of the module on [[isolation-levels]].

## What pgbench refuses

```console runnable
$ pgbench -t 10 -T 5 -n bench 2>&1; echo "exit $?"
pgbench: error: specify either a number of transactions (-t) or a duration (-T), not both
exit 1
```

A transaction count and a duration are alternatives, and asking for both
is a refusal with a status of one before anything connects.

```console runnable
$ pgbench -b nosuch -t 5 -n bench 2>&1; echo "exit $?"
pgbench: error: no builtin script found for name "nosuch"
Available builtin scripts:
      tpcb-like: <builtin: TPC-B (sort of)>
  simple-update: <builtin: simple update>
    select-only: <builtin: select only>

exit 1
```

A builtin name that does not exist prints the list of names that do.

```console runnable
$ pgbench -f nosuch.sql -t 5 -n bench 2>&1; echo "exit $?"
pgbench: error: could not open file "nosuch.sql": No such file or directory
exit 1
```

A script file that is not there is a plain file error.

```console runnable
$ pgbench --nosuch; echo "exit $?"
/usr/lib/postgresql/18/bin/pgbench: unrecognized option '--nosuch'
pgbench: hint: Try "pgbench --help" for more information.
exit 1
```

An unknown option is caught before any of it and names the real binary on
the path rather than the wrapper the shell found, exactly as the programs
in the last two lessons do.

```console runnable
$ pgbench -t 5 -n nosuchdb 2>&1; echo "exit $?"
pgbench: error: connection to server on socket "/home/learner/lab/pb/.s.PGSQL.5945" failed: FATAL:  database "nosuchdb" does not exist
pgbench: error: could not create connection for setup
exit 1
```

A database that does not exist fails in the setup connection, and the
second line is the one to grep for, since it names the stage rather than
the cause.

```console runnable
$ pgbench -t 5 -n empty1 2>&1; echo "exit $?"
pgbench (18.6 (Ubuntu 18.6-0ubuntu0.26.04.1))
pgbench: error: could not count number of branches: ERROR:  relation "pgbench_branches" does not exist
LINE 1: select count(*) from pgbench_branches
                             ^
pgbench: hint: Perhaps you need to do initialization ("pgbench -i") in database "empty1".
exit 1
```

A database that exists but was never initialized fails in the query that
reads the scale factor, and the hint names both the switch and the
database. This is the most common first failure with the program and the
message is unusually good about it.

```console runnable
$ pgbench -i -I x bench 2>&1; echo "exit $?"
pgbench: error: unrecognized initialization step "x"
pgbench: detail: Allowed step characters are: "dtgGvpf".
exit 1
```

An initialization step letter that is not one of the six prints the six.

```console runnable
$ pgbench -s 3 -t 5 -n bench 2>&1 | grep -E "warning|scaling factor"
pgbench: warning: scale option ignored, using count from pgbench_branches table (1)
scaling factor: 1
```

And asking for a scale factor on a run rather than an initialization is a
warning rather than an error, since the scale is a property of the data
and the program reads it from the branch table. The run then proceeds at
the real scale, which means a set of results claiming a scale factor the
switch asked for may have been measured at another one.

## What a run leaves behind

```console runnable
$ pgbench -i bench 2>&1 | grep -vE "elapsed|^done in"
dropping old tables...
creating tables...
generating data (client-side)...
vacuuming...
creating primary keys...
```

A second initialization of the same database prints no notices, because
the tables it drops are there this time. It also throws away everything
the previous runs wrote, which is the point.

```console runnable
$ psql -w -X -d bench -tAc "select count(*) from pgbench_history"
0
```

```console runnable
$ pgbench -t 7 -n bench > /dev/null 2>&1; psql -w -X -d bench -tAc "select count(*) as rows_logged from pgbench_history"
7
```

The history table is the record of the run. Seven transactions, seven
rows, one per transaction, which makes it the cheapest way to confirm from
inside the database how much work actually arrived. A run that reported
seven and left five rows behind would be a run with five committed
transactions and two that rolled back.

```console runnable
$ psql -w -X -d bench -tAc "select (select sum(delta) from pgbench_history) = (select sum(bbalance) from pgbench_branches) as branches_agree_with_history"
t
```

And the schema has an invariant worth knowing, which is that the sum of
the deltas in the history table equals the sum of the branch balances,
because every transaction writes both inside one transaction. A boolean
rather than two numbers, since the numbers are random and the relationship
between them is not. That invariant is what makes the standard script a
test of correctness as well as a measurement, and it is the first thing to
check after any experiment that involved a crash or an isolation level.

## The same job in MySQL

```console runnable
$ mysqlslap --user=learner --create-schema=mslap1 --concurrency=2 --iterations=2 --auto-generate-sql 2>&1 | sed -E 's/[0-9]+\.[0-9]+ seconds/<a time> seconds/'
Benchmark
	Average number of seconds to run all queries: <a time> seconds
	Minimum number of seconds to run all queries: <a time> seconds
	Maximum number of seconds to run all queries: <a time> seconds
	Number of clients running queries: 2
	Average number of queries per client: 0
```

MySQL ships a program with the same purpose and a different shape. Where
`pgbench` builds a fixed schema and runs a fixed script against it,
`mysqlslap` can invent both. Given nothing but a concurrency and an
iteration count it creates a schema, generates a table and a query, runs
them and drops the schema again, and the report is three times and two
counts. The three times are the whole result, which is the first
difference, since there is no per-statement breakdown and no latency
distribution anywhere in the program.

The count of queries per client is zero here, which is not a bug. With
generated SQL the program counts the queries it was told to run, and it
was told a number of iterations rather than a number of queries.

```console runnable
$ mysql -NB -e "create database mslap1"; mysqlslap --user=learner --create-schema=mslap1 --concurrency=2 --number-of-queries=10 --query="select 1" 2>&1 | sed -E 's/[0-9]+\.[0-9]+ seconds/<a time> seconds/'
Benchmark
	Average number of seconds to run all queries: <a time> seconds
	Minimum number of seconds to run all queries: <a time> seconds
	Maximum number of seconds to run all queries: <a time> seconds
	Number of clients running queries: 2
	Average number of queries per client: 5
```

Given a query of its own the count is five, which is the ten queries
asked for divided between the two clients. The schema has to exist for
this form, since the switch that names it only creates it when the SQL is
being generated.

```console runnable
$ mysql -NB -e "show databases" | grep -c mslap1; mysql -NB -e "drop database if exists mslap1"; mysql -NB -e "show databases" | grep -c mslap1
1
0
```

And a schema the program did not create is a schema it does not drop,
which is worth knowing before pointing the program at a database that
matters. The first number is the count after the run and the second is
after the drop.

```console runnable
$ mysqlslap --help | grep -E "^  (-a|-c|-i|-q|--create-schema|--number-of-queries)" | sed -E 's/ +$//'
  -a, --auto-generate-sql
  -c, --concurrency=name
  --create-schema=name
  -i, --iterations=#  Number of times to run the tests.
  --number-of-queries=#
  -q, --query=name    Query to run or file containing query to run.
```

The options that matter are those six. Generated SQL or a query of your
own, a concurrency, an iteration count and a query count, and a schema to
work in. There is no equivalent of a script file with variables and
conditionals in it, no builtin scripts, no query mode, no rate limit and
no per-transaction log, which taken together is the honest summary of the
difference between the two programs.

## And in SQLite

```console runnable
$ printf '%s\n' ".timer on" "select count(*) from t;" | sqlite3 s.db 2>&1 | sed -E 's/^Run Time: .*/Run Time: <the three times>/'
4000
Run Time: <the three times>
```

There is no server to put under load, so there is no load generator. The
nearest thing the shell has is a timer, which prints the real, user and
system time of the statement before it, and which has to be turned on
through standard input rather than as an argument because a dot command
given as an argument is run after the statement rather than before it.

```console runnable
$ for C in sqlite3_analyzer speedtest1 pgbench; do printf '%s ' "$C"; command -v $C || echo missing; done
sqlite3_analyzer missing
speedtest1 missing
pgbench /usr/bin/pgbench
```

The two benchmark programs that do exist in the SQLite source tree are not
in the distribution's packages, and the one program in this lesson is. A
measurement of SQLite therefore means writing the loop yourself, in
whatever language is handy, which is a reasonable outcome for a library
whose performance question is usually about the file system rather than
about concurrency. The module on [[other-engines]] has the rest of that
comparison.

## What to remember

`pgbench -i` builds four tables whose row counts are the scale factor
times a hundred thousand accounts, ten tellers and one branch, and that
single branch row is the only record of the scale factor anywhere.

A run reads the scale out of the branch table, so `-s` on a run is a
warning rather than a setting, and the real scale appears in the report.

The default script is TPC-B with five statements, one of which updates the
single branch row and is therefore the one every client contends on. `-S`
is the select-only script and `-N` is the same transaction without the
contended updates.

`-t` is transactions per client and `-T` is a duration, they are
alternatives, and the processed count is printed as a fraction so an
abandoned run is visible.

`-c` is clients and `-j` is threads, more threads than clients are
silently capped at the client count, and a run opens one more connection
than it has clients because of the setup connection that reads the scale.

`-C` reconnects before every transaction, which turns the connection cost
into the measurement and changes the rate line to say it includes
reconnection.

The three query modes are three wire protocols. Simple logs a statement
per execution, extended logs an execute of an unnamed statement, and
prepared logs an execute of a statement named P underscore zero.

`-r` adds a per-statement latency breakdown with the command text printed
verbatim, and the client-side `\set` lines in it cost nothing because they
never leave the client.

A custom script is a file of statements with `\set`, `\gset`, `\if` and
`\endif` available. An unknown backslash command is caught before
connecting and exits one, while an undefined variable and a rejected
statement both abandon the run and exit two.

`-D` passes a variable in from the command line, which is how one script
file serves several tables or tenants.

`--log` writes one six-field line per transaction per thread into the
current directory, and `--aggregate-interval` replaces that with one
fifteen-field line per interval, which is the only form a long run can
afford.

`-I` names the initialization steps as letters, the default being `dtgvp`,
with a capital G for server-side generation and an `f` for the foreign
keys the default schema does not have.

`--unlogged-tables`, `--partitions` and `--foreign-keys` each change what
is being measured rather than how it is measured, and the partitioned case
says so in the report.

`-R` aims for a rate and reports how far behind schedule the run fell,
`-L` counts transactions slower than a limit, and `--max-tries` with
`--failures-detailed` is what makes a serializable workload measurable.

The history table holds one row per committed transaction, and the sum of
its deltas equals the sum of the branch balances, which makes the standard
script a correctness check as well as a benchmark.

MySQL has `mysqlslap`, which can generate its own schema and query but
reports only three times, and it drops only a schema it created itself.
SQLite has no load generator at all, only a timer in the shell.

```quiz
id: pb-q1
question: A pgbench run is told to use a scale factor of 3 against a database initialized at scale 1. What happens?
options:
  - text: A warning is printed, the scale is read from the branch table, and the run proceeds at scale 1
    correct: true
    explain: The scale factor is a property of the data rather than of the run, and the only place it is recorded is the number of rows in the branch table, so a run reads it from there and tells you it ignored the switch.
  - text: The run fails, because the data does not match the requested scale
    why: Nothing fails. The switch is simply not a setting on a run, and the program says so in a warning before carrying on.
  - text: The run proceeds at scale 3 and the extra rows are generated on demand
    why: A run never generates rows. Only initialization does, and the run has no way to invent two more branches.
  - text: The report says scale 3 while the random draws use scale 1
    why: The report prints the scale it actually used, which is the one from the branch table, so the report stays honest about what was measured.
```

```quiz
id: pb-q2
question: Two clients each run three transactions. How many authorized connections appear in the server log, and why?
options:
  - text: Three, because the program opens one setup connection to read the scale factor before the two client connections
    correct: true
    explain: The setup connection runs the count against the branch table and is closed before the benchmark starts, so a run always leaves one more connection in the log than it has clients.
  - text: Two, one per client
    why: That is the client count, but it leaves out the connection the program opens for itself to read the scale factor.
  - text: Six, one per transaction
    why: A client keeps its connection for the whole run unless the reconnect switch is given, and then it would be six plus the setup connection.
  - text: One, because the clients share a connection
    why: Clients are sessions. Sharing one connection would make the concurrency the program reports meaningless.
```

```quiz
id: pb-q3
question: Which query mode makes the server log an execute of a statement called P underscore zero?
options:
  - text: Prepared, where the statement is prepared once per connection and executed by name afterwards
    correct: true
    explain: The name is generated by pgbench from the script command number, which is why a log full of executes of P underscore zero is a pgbench run in prepared mode and nothing else.
  - text: Extended, because extended mode names its statements
    why: Extended mode sends the statement and its parameters separately but does not name the statement, so the log says execute of an unnamed statement.
  - text: Simple, because simple mode substitutes the parameters into the text
    why: Simple mode logs a plain statement with the values already in it, which is the one mode where the log line is the whole query.
  - text: All three, since the name is assigned by the server rather than by the client
    why: The server records whatever name the client used. Only one of the three modes uses a name at all.
```

```quiz
id: pb-q4
question: A custom script uses a variable that was never set with either a backslash command or the command line. What does the run do?
options:
  - text: The colon reaches the server unsubstituted, the server rejects the syntax, and the run is abandoned with a status of two
    correct: true
    explain: Substitution happens in the client and only for variables the client knows, so an undefined name is left alone and becomes a syntax error in a statement nobody typed.
  - text: The variable is treated as empty and the statement runs with a missing value
    why: Nothing is substituted. The text is sent exactly as written, colon included.
  - text: The file is rejected before anything connects, with a status of one
    why: That is what an unknown backslash command does. An undefined variable is only discovered when the server sees the statement.
  - text: The transaction is retried up to the maximum number of tries
    why: Retries exist for serialization and deadlock failures. A syntax error is not retried.
```

```quiz
id: pb-q5
question: What does the per-statement section added by the reporting switch show for the lines that assign variables?
options:
  - text: A latency of effectively zero, because those commands run in the client and never reach the server
    correct: true
    explain: The breakdown lists every command of the script in order, server round trips and client-side assignments alike, which is exactly what makes the difference between the two visible.
  - text: Nothing, because only statements sent to the server are listed
    why: Every command of the script gets a line, which is why the section is the easiest way to see which lines cost anything.
  - text: The time the server spent parsing the assignment
    why: The server never sees the assignment. It is a client-side command of the script language.
  - text: The number of distinct values the variable took
    why: The two numbers on each line are a latency and a failure count. Nothing in the report counts values.
```

```quiz
id: pb-q6
question: Which initialization step letter is left out of the default and changes what a default run is measuring?
options:
  - text: The one that creates the foreign keys, which the default schema does not have at all
    correct: true
    explain: The default steps are drop, create, generate, vacuum and primary keys, so a default run never pays for a foreign key check, which is the single most important caveat on any number quoted from it.
  - text: The one that vacuums the tables, which the default leaves to the run
    why: The vacuum is in the default steps, and a run vacuums again unless told not to.
  - text: The one that generates data on the server rather than in the client
    why: That is a different letter for the same step rather than an extra step, and it changes where the rows are built rather than what the schema contains.
  - text: The one that creates the primary keys, which the default leaves out for speed
    why: The primary keys are the last of the five default steps, which is why a default initialization ends by creating them.
```

```quiz
id: pb-q7
question: A long run is to be logged so that a latency distribution can be computed afterwards. Which option makes that affordable, and what does it cost?
options:
  - text: The aggregate interval, which replaces one line per transaction with one fifteen-field line per interval and therefore gives up individual transactions
    correct: true
    explain: The per-transaction form is the only one that can produce a true percentile, and the aggregate form carries the counts and sums needed for a mean and a deviation per interval, which is what a long run can actually store.
  - text: The log prefix, which compresses the file
    why: The prefix only changes the file name. It has no effect on the size or the contents.
  - text: The progress option, which writes the same information to the file
    why: Progress lines go to the report rather than to the log file, and they carry no per-transaction detail at all.
  - text: The reporting switch, which replaces the log with per-statement averages
    why: That switch adds a section to the report and does not write a file or change what the log contains.
```

```quiz
id: pb-q8
question: What does the sum of the deltas in the history table equal after a standard run, and why is that worth checking?
options:
  - text: The sum of the branch balances, because every transaction writes both inside one transaction
    correct: true
    explain: The relationship holds no matter what the random draws were, which makes it a correctness check that survives a crash, an isolation level experiment or a replica comparison.
  - text: Zero, because the deltas are drawn symmetrically around zero
    why: The draws are symmetric but a finite sample of them is not, so the total is a random number rather than zero.
  - text: The sum of the account balances, since the accounts table is the one the delta is applied to first
    why: The accounts also start at zero and take the same deltas, so that sum matches too, but the branch table is the interesting one because it is the single contended row.
  - text: The number of transactions, because each one contributes one
    why: Each transaction contributes its own delta, which is a value between minus five thousand and five thousand rather than one.
```

```quiz
id: pb-q9
question: mysqlslap is pointed at a schema that already exists, using a query of its own. What happens to that schema when the run ends?
options:
  - text: It is left in place, because the program only drops a schema it created itself
    correct: true
    explain: The switch that names the schema creates it when the SQL is being generated, and a run that creates a schema also drops it, so the two cases differ in what is left behind.
  - text: It is dropped, since the switch always means a throwaway schema
    why: A schema the program found rather than made is left alone, which is why the switch is safe to point at an existing database and the generated case is not.
  - text: Its tables are truncated but the schema remains
    why: The program does not touch tables it did not create. With a query of its own it only runs that query.
  - text: The run refuses to start, because the schema must not exist
    why: With a query of its own the schema has to exist, since the program will not create one unless it is also generating the SQL.
```

```task
id: pb-init
title: What initialization builds
folder: /home/learner/lab/pb-init
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pb-init
  rm -f /home/learner/lab/pb-init/tables.txt /home/learner/lab/pb-init/steps.txt /home/learner/lab/pb-init/options.txt /home/learner/lab/pb-init/scale.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6083 whose socket lives in the task folder, with autovacuum off and an empty log prefix, holding two databases called bench and other.

  Then produce four files:

  1. `tables.txt` -- the name and the row count of each of the four standard tables after bench is initialized at a scale factor of two, one table per line, ordered by name
  2. `steps.txt` -- the step lines an initialization of other that only drops, creates and builds the primary keys prints, with the server notices and the timings left out, and then the number of rows that initialization left in the accounts table
  3. `options.txt` -- the persistence letter of each of the four tables after other is initialized with unlogged tables, then the name and the kind of every relation whose name starts with the accounts table after other is initialized again at scale one into two hash partitions
  4. `scale.txt` -- the number of rows in the branch table of bench, then the warning and the scaling factor line a two transaction run against bench prints when it is given a scale factor of five
hints:
  - 'The row counts are in the catalog rather than in a count query, which is why a vacuum is one of the default initialization steps.'
  - 'The step names are printed on standard error, so redirect it before filtering, and the notices come from the server rather than from the program.'
  - 'An initialization drops whatever was there first, so one database is enough for both halves of the third file as long as the readings are taken in order.'
  - 'The scale factor of a run is not something the program is told, which is why the warning says where it got the real one.'
solution: |
  cd /home/learner/lab/pb-init
  rm -f tables.txt steps.txt options.txt scale.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6083" "unix_socket_directories = '/home/learner/lab/pb-init'" "listen_addresses = ''" "log_line_prefix = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pb-init
  export PGPORT=6083
  createdb bench
  createdb other
  pgbench -i -s 2 bench > /dev/null 2>&1
  psql -w -X -d bench -tAc "select relname, reltuples::bigint from pg_class where relname like 'pgbench%' and relkind = 'r' order by 1" > tables.txt
  pgbench -i -I dtp other 2>&1 | grep -vE "NOTICE|elapsed|^done in" > steps.txt
  psql -w -X -d other -tAc "select count(*) from pgbench_accounts" >> steps.txt
  pgbench -i --unlogged-tables other > /dev/null 2>&1
  psql -w -X -d other -tAc "select relname, relpersistence from pg_class where relname like 'pgbench%' and relkind = 'r' order by 1" > options.txt
  pgbench -i -s 1 --partitions=2 --partition-method=hash other > /dev/null 2>&1
  psql -w -X -d other -tAc "select relname, relkind from pg_class where relname like 'pgbench_accounts%' order by 1" >> options.txt
  psql -w -X -d bench -tAc "select count(*) from pgbench_branches" > scale.txt
  pgbench -s 5 -t 2 -n bench 2>&1 | grep -E "warning|scaling factor" >> scale.txt
checks:
  - name: "The four tables"
    run: cd /home/learner/lab/pb-init && test -s tables.txt && cat tables.txt
    expect: |
      pgbench_accounts|200000
      pgbench_branches|2
      pgbench_history|0
      pgbench_tellers|20
  - name: "Three steps and no rows"
    run: cd /home/learner/lab/pb-init && test -s steps.txt && cat steps.txt
    expect: |
      dropping old tables...
      creating tables...
      creating primary keys...
      0
  - name: "Unlogged and partitioned"
    run: cd /home/learner/lab/pb-init && test -s options.txt && cat options.txt
    expect: |
      pgbench_accounts|u
      pgbench_branches|u
      pgbench_history|u
      pgbench_tellers|u
      pgbench_accounts|p
      pgbench_accounts_1|r
      pgbench_accounts_1_pkey|i
      pgbench_accounts_2|r
      pgbench_accounts_2_pkey|i
      pgbench_accounts_pkey|I
  - name: "Where the scale comes from"
    run: cd /home/learner/lab/pb-init && test -s scale.txt && cat scale.txt
    expect: |
      2
      pgbench: warning: scale option ignored, using count from pgbench_branches table (2)
      scaling factor: 2
```
```task
id: pb-run
title: One run, its connections and its modes
folder: /home/learner/lab/pb-run
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pb-run
  rm -f /home/learner/lab/pb-run/report.txt /home/learner/lab/pb-run/conns.txt /home/learner/lab/pb-run/modes.txt /home/learner/lab/pb-run/latency.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6084 whose socket lives in the task folder, with autovacuum off, an empty log prefix, every statement logged and authorised connections logged. Give it a database called bench initialized at the default scale.

  Then produce four files, with every time and every rate replaced by a fixed word so that the files do not change between runs:

  1. `report.txt` -- the whole report of a ten transaction run, with each millisecond figure replaced by the words a time and the rate replaced by the words a rate
  2. `conns.txt` -- behind the label plain the number of connections a run of two clients and three transactions each authorises, then behind the label reconnect the same number for a run that reconnects before every transaction
  3. `modes.txt` -- behind the labels simple, extended and prepared the number of log lines each of the three query modes leaves for the select statement of the select-only script over three transactions, then the last of those log lines
  4. `latency.txt` -- the per-statement section of a ten transaction select-only run, from its heading to the end, with the latencies replaced by the words the latency
hints:
  - 'Count the connections by copying the log before the run and subtracting the count of authorised lines for the database from the count after it.'
  - 'The three modes leave three different kinds of line, which are a statement, an execute of an unnamed statement and an execute of a named one.'
  - 'The per-statement section has a heading that no other line of the report starts with, which makes it easy to print from there to the end.'
  - 'Every latency in the section is a decimal number at the start of the line after some spaces, so one substitution covers all of them.'
solution: |
  cd /home/learner/lab/pb-run
  rm -f report.txt conns.txt modes.txt latency.txt p.log b1.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6084" "unix_socket_directories = '/home/learner/lab/pb-run'" "listen_addresses = ''" "log_line_prefix = ''" "log_connections = 'authorization'" "log_statement = 'all'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pb-run
  export PGPORT=6084
  createdb bench
  pgbench -i bench > /dev/null 2>&1
  pgbench -t 10 bench 2>&1 | sed -E 's/[0-9]+\.[0-9]+ ms/<a time> ms/; s/tps = [0-9.]+/tps = <a rate>/' > report.txt
  cp p.log b1.log
  pgbench -c 2 -t 3 -n bench > /dev/null 2>&1
  echo "plain $(( $(grep -c 'database=bench' p.log) - $(grep -c 'database=bench' b1.log) ))" > conns.txt
  cp p.log b1.log
  pgbench -C -c 2 -t 3 -n bench > /dev/null 2>&1
  echo "reconnect $(( $(grep -c 'database=bench' p.log) - $(grep -c 'database=bench' b1.log) ))" >> conns.txt
  cp p.log b1.log
  pgbench -S -M simple -t 3 -n bench > /dev/null 2>&1
  echo "simple $(( $(grep -c 'statement: SELECT abalance' p.log) - $(grep -c 'statement: SELECT abalance' b1.log) ))" > modes.txt
  cp p.log b1.log
  pgbench -S -M extended -t 3 -n bench > /dev/null 2>&1
  echo "extended $(( $(grep -c 'execute <unnamed>: SELECT abalance' p.log) - $(grep -c 'execute <unnamed>: SELECT abalance' b1.log) ))" >> modes.txt
  cp p.log b1.log
  pgbench -S -M prepared -t 3 -n bench > /dev/null 2>&1
  echo "prepared $(( $(grep -c 'execute P_0: SELECT abalance' p.log) - $(grep -c 'execute P_0: SELECT abalance' b1.log) ))" >> modes.txt
  grep 'SELECT abalance' p.log | tail -1 >> modes.txt
  pgbench -r -S -t 10 -n bench 2>&1 | sed -n '/statement latencies/,$p' | sed -E 's/^ +[0-9]+\.[0-9]+/      <the latency>/' > latency.txt
checks:
  - name: "The report, field by field"
    run: cd /home/learner/lab/pb-run && test -s report.txt && cat report.txt
    expect: |
      pgbench (18.6 (Ubuntu 18.6-0ubuntu0.26.04.1))
      starting vacuum...end.
      transaction type: <builtin: TPC-B (sort of)>
      scaling factor: 1
      query mode: simple
      number of clients: 1
      number of threads: 1
      maximum number of tries: 1
      number of transactions per client: 10
      number of transactions actually processed: 10/10
      number of failed transactions: 0 (0.000%)
      latency average = <a time> ms
      initial connection time = <a time> ms
      tps = <a rate> (without initial connection time)
  - name: "Connections with and without reconnecting"
    run: cd /home/learner/lab/pb-run && test -s conns.txt && cat conns.txt
    expect: |
      plain 3
      reconnect 7
  - name: "Three modes in the log"
    run: cd /home/learner/lab/pb-run && test -s modes.txt && cat modes.txt
    expect: |
      simple 3
      extended 3
      prepared 3
      LOG:  execute P_0: SELECT abalance FROM pgbench_accounts WHERE aid = $1;
  - name: "Where the time went"
    run: cd /home/learner/lab/pb-run && test -s latency.txt && cat latency.txt
    expect: |
      statement latencies in milliseconds and failures:
            <the latency>           0 \set aid random(1, 100000 * :scale)
            <the latency>           0 SELECT abalance FROM pgbench_accounts WHERE aid = :aid;
```
```task
id: pb-scripts
title: A script of your own, its failures and the refusals
folder: /home/learner/lab/pb-scripts
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pb-scripts
  rm -f /home/learner/lab/pb-scripts/script.txt /home/learner/lab/pb-scripts/errors.txt /home/learner/lab/pb-scripts/log.txt /home/learner/lab/pb-scripts/refusals.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6085 whose socket lives in the task folder, with autovacuum off and an empty log prefix, holding a database called bench initialized at the default scale and an empty database called empty1.

  Then produce four files:

  1. `script.txt` -- a script file of two lines that draws a number between one and ten into a variable and selects it, then the transaction type and the processed count of a three transaction run of it, then the per-statement section of the same run with the latencies replaced by the words the latency
  2. `errors.txt` -- for each of three broken scripts, which are one that uses a variable nobody set, one whose first line is a backslash command that does not exist, and one that selects a column that does not exist, the error lines the program prints and then its exit status behind the word exit
  3. `log.txt` -- the name of the file a five transaction logged run writes with its digits replaced by the words the process id, then the number of lines in it, then the number of fields in its first line followed by the word fields, then the same field count for a two second run logged with an aggregate interval of one second
  4. `refusals.txt` -- four refusals with the exit status of each behind the word exit, which are a run given both a transaction count and a duration, a run given a builtin script name that does not exist, a run against the database that was never initialized, and a run given an option the program does not know
hints:
  - 'Taking the output and taking the exit status of the same command in one line gives you the status of the last program in the pipeline, so run each of these twice, once for the text and once with the output thrown away for the status.'
  - 'A backslash command and a variable reference both survive a printf that prints its arguments as plain strings, which is the easiest way to write the script files from the shell.'
  - 'The log file is named after the process the run happened in, so its digits have to be replaced before the file is worth keeping.'
  - 'Two of the four refusals print nothing on standard output, so redirect standard error into the file as well.'
solution: |
  cd /home/learner/lab/pb-scripts
  rm -f script.txt errors.txt log.txt refusals.txt one.sql two.sql bad.sql bad2.sql p.log
  rm -f pgbench_log.1 pgbench_log.2
  find /home/learner/lab/pb-scripts -maxdepth 1 -name 'pgbench_log.*' -delete
  find /home/learner/lab/pb-scripts -maxdepth 1 -name 'agg.*' -delete
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6085" "unix_socket_directories = '/home/learner/lab/pb-scripts'" "listen_addresses = ''" "log_line_prefix = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/pb-scripts
  export PGPORT=6085
  createdb bench
  createdb empty1
  pgbench -i bench > /dev/null 2>&1
  printf '%s\n' "\set n random(1, 10)" "SELECT :n AS chosen;" > one.sql
  cat one.sql > script.txt
  pgbench -f one.sql -t 3 -n bench 2>&1 | grep -E "transaction type|actually processed" >> script.txt
  pgbench -r -f one.sql -t 3 -n bench 2>&1 | sed -n '/statement latencies/,$p' | sed -E 's/^ +[0-9]+\.[0-9]+/      <the latency>/' >> script.txt
  printf '%s\n' "SELECT :tag AS tag;" > two.sql
  pgbench -f two.sql -t 1 -n bench 2>&1 | grep "^pgbench: error" > errors.txt
  pgbench -f two.sql -t 1 -n bench > /dev/null 2>&1
  echo "exit $?" >> errors.txt
  printf '%s\n' "\nosuch 1" "SELECT 1;" > bad.sql
  pgbench -f bad.sql -t 1 -n bench >> errors.txt 2>&1
  pgbench -f bad.sql -t 1 -n bench > /dev/null 2>&1
  echo "exit $?" >> errors.txt
  printf '%s\n' "SELECT nosuchcol;" > bad2.sql
  pgbench -f bad2.sql -t 1 -n bench 2>&1 | grep "^pgbench: error" >> errors.txt
  pgbench -f bad2.sql -t 1 -n bench > /dev/null 2>&1
  echo "exit $?" >> errors.txt
  pgbench -t 5 -n --log bench > /dev/null 2>&1
  ls pgbench_log.* | sed -E 's/[0-9]+$/<the process id>/' > log.txt
  cat pgbench_log.* | wc -l >> log.txt
  cat pgbench_log.* | head -1 | awk '{print NF " fields"}' >> log.txt
  pgbench -T 2 -n --log --log-prefix=agg --aggregate-interval=1 bench > /dev/null 2>&1
  cat agg.* | head -1 | awk '{print NF " fields"}' >> log.txt
  pgbench -t 10 -T 5 -n bench > refusals.txt 2>&1
  echo "exit $?" >> refusals.txt
  pgbench -b nosuch -t 5 -n bench >> refusals.txt 2>&1
  echo "exit $?" >> refusals.txt
  pgbench -t 5 -n empty1 >> refusals.txt 2>&1
  echo "exit $?" >> refusals.txt
  pgbench --nosuch >> refusals.txt 2>&1
  echo "exit $?" >> refusals.txt
checks:
  - name: "A script and where its time went"
    run: cd /home/learner/lab/pb-scripts && test -s script.txt && cat script.txt
    expect: |
      \set n random(1, 10)
      SELECT :n AS chosen;
      transaction type: one.sql
      number of transactions actually processed: 3/3
      statement latencies in milliseconds and failures:
            <the latency>           0 \set n random(1, 10)
            <the latency>           0 SELECT :n AS chosen;
  - name: "Three broken scripts"
    run: cd /home/learner/lab/pb-scripts && test -s errors.txt && cat errors.txt
    expect: |
      pgbench: error: client 0 script 0 aborted in command 0 query 0: ERROR:  syntax error at or near ":"
      pgbench: error: Run was aborted; the above results are incomplete.
      exit 2
      pgbench: error: bad.sql:1: invalid command in command "nosuch"
      \nosuch 1
      exit 1
      pgbench: error: client 0 script 0 aborted in command 0 query 0: ERROR:  column "nosuchcol" does not exist
      pgbench: error: Run was aborted; the above results are incomplete.
      exit 2
  - name: "The log file"
    run: cd /home/learner/lab/pb-scripts && test -s log.txt && cat log.txt
    expect: |
      pgbench_log.<the process id>
      5
      6 fields
      15 fields
  - name: "Four refusals"
    run: cd /home/learner/lab/pb-scripts && test -s refusals.txt && cat refusals.txt
    expect: |
      pgbench: error: specify either a number of transactions (-t) or a duration (-T), not both
      exit 1
      pgbench: error: no builtin script found for name "nosuch"
      Available builtin scripts:
            tpcb-like: <builtin: TPC-B (sort of)>
        simple-update: <builtin: simple update>
          select-only: <builtin: select only>

      exit 1
      pgbench (18.6 (Ubuntu 18.6-0ubuntu0.26.04.1))
      pgbench: error: could not count number of branches: ERROR:  relation "pgbench_branches" does not exist
      LINE 1: select count(*) from pgbench_branches
                                   ^
      pgbench: hint: Perhaps you need to do initialization ("pgbench -i") in database "empty1".
      exit 1
      /usr/lib/postgresql/18/bin/pgbench: unrecognized option '--nosuch'
      pgbench: hint: Try "pgbench --help" for more information.
      exit 1
```
