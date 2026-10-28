---
id: avoiding-round-trips
title: "Avoiding round trips"
summary: "A thousand rows inserted one statement at a time against the same thousand rows in one statement, with the server log counting the statements and the clock counting what they cost. The multi-row insert, the unnest form that does not grow, RETURNING, batched updates, COPY, and a pipeline that sends the same thousand statements without waiting for each result."
minutes: 50
objectives:
  - Count the statements an insert loop really sends, from the server log
  - Separate what a statement costs from what sending it costs
  - Batch writes with a multi-row insert and with unnest over arrays
  - Keep one prepared statement for every batch size
  - Return generated keys without a second statement
  - Use a pipeline to remove the waiting without changing the statements
---

Every statement is a question asked and an answer waited for. The database cannot start on the second question until the first answer has been received, so a loop that sends a thousand statements contains a thousand waits, and those waits do not appear in any plan, in any cost estimate or in any statement duration. They are the gap between what the server says it spent and what your program took.

The arithmetic is the whole of it. A round trip over a unix socket on the same machine is measured in tens of microseconds; across a data centre it is a few hundred; across a region it is milliseconds. A thousand statements at half a millisecond each is half a second of a program doing nothing, and no index will give that back. Everything below is one of two moves: send fewer statements, or stop waiting between them.

The examples run against a server on the same machine over a unix socket, which is the cheapest round trip you will ever have. That makes the measurements here a floor rather than a prediction: multiply the counts by your own latency.

## A thousand rows, a thousand statements

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists rt_t" -c "create table rt_t (id bigint generated always as identity primary key, a int not null, b text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) rt_t" > /dev/null && psql -tAq -c "select 'rows ' || count(*) || ' in rt_t to start with' from rt_t"
rows 0 in rt_t to start with
```

```console runnable
$ psql -tAq -c "select 'insert into rt_t (a, b) /* rt-s */ values (' || g || ', ' || quote_literal('r' || g) || ');' from generate_series(1, 1000) g" > singles.sql && psql -tAq -c "select 'insert into rt_t (a, b) /* rt-m */ values ' || string_agg('(' || g || ', ' || quote_literal('r' || g) || ')', ', ') || ';' from generate_series(1, 1000) g" > multi.sql && echo "singles.sql: $(wc -l < singles.sql) statements in $(wc -c < singles.sql) bytes, multi.sql: $(wc -l < multi.sql) statement in $(wc -c < multi.sql) bytes"
singles.sql: 1000 statements in 56786 bytes, multi.sql: 1 statement in 14828 bytes
```

```console runnable
$ head -1 singles.sql && head -c 96 multi.sql && echo " ... and so on"
insert into rt_t (a, b) /* rt-s */ values (1, 'r1');
insert into rt_t (a, b) /* rt-m */ values (1, 'r1'), (2, 'r2'), (3, 'r3'), (4, 'r4'), (5, 'r5'), ... and so on
```

Two files that insert exactly the same thousand rows. The first has a thousand statements in it, one per row, which is what a loop in application code sends. The second has one statement with a thousand rows of values in it. The byte counts are the first thing worth noticing: the thousand statements take four times the text, because the words before the values are repeated a thousand times.

## What the server saw

```console runnable
$ OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && psql -q -c "set log_min_duration_statement = 0" -f singles.sql > /dev/null && sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a "rt-s" > s.log && echo "statements logged: $(wc -l < s.log), rows in the table: $(psql -tAq -c 'select count(*) from rt_t')"
statements logged: 1000, rows in the table: 1000
```

Setting the duration threshold to zero logs every statement, and the segment of the log written while the file ran holds exactly a thousand lines. That number is the round trip count. It is also the parse count and the plan count, and, because every statement outside a transaction is its own transaction, the commit count.

```console runnable
$ sed -n '1p' s.log | sed -E 's/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\]/TIME [PID]/; s/duration: [0-9.]+ ms/duration: D ms/'
TIME [PID] learner@learner LOG:  duration: D ms  statement: insert into rt_t (a, b) /* rt-s */ values (1, 'r1');
```

One line of it, with the timestamp and the process id and the duration replaced. Nothing here says anything is wrong. Each of these statements is as fast as an insert of one row can be.

```console runnable
$ echo "distinct backends in that segment: $(sed -E 's/.*\[([0-9]+)\].*/\1/' s.log | sort -u | wc -l)"
distinct backends in that segment: 1
```

And they all ran on one backend, because psql held one connection for the whole file. That is the good case; a later section measures the other one.

## What the thousand statements paid for

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && T1=$(date +%s%N) && psql -q -c "set log_min_duration_statement = 0" -f singles.sql > /dev/null && T2=$(date +%s%N) && W=$(( (T2 - T1) / 1000000 )) && D=$(sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a "rt-s" | awk -F'duration: ' '{split($2, a, " "); s += a[1]} END {printf "%.0f", s}') && if [ $((D * 2)) -gt $W ]; then echo "the statements themselves were more than half the elapsed time: yes"; else echo "the statements themselves were more than half the elapsed time: no"; fi
the statements themselves were more than half the elapsed time: yes
```

This is the first surprise and it needs saying plainly, because it contradicts the usual story. The durations in the log add up to more than half the time the whole file took. The waiting between statements, on this machine over this socket, is not the biggest part of the bill. Something inside the server is.

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && psql -q -c "set log_min_duration_statement = 0" -f singles.sql > /dev/null && D1=$(sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a "rt-s" | awk -F'duration: ' '{split($2, a, " "); s += a[1]} END {printf "%.0f", s}') && psql -q -c "truncate rt_t" > /dev/null && OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && psql -q -c "set synchronous_commit = off" -c "set log_min_duration_statement = 0" -f singles.sql > /dev/null && D2=$(sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a "rt-s" | awk -F'duration: ' '{split($2, a, " "); s += a[1]} END {printf "%.0f", s}') && if [ $((D2 * 4)) -lt $D1 ]; then echo "with synchronous_commit off the same thousand statements took less than a quarter of the server time: yes"; else echo "with synchronous_commit off the same thousand statements took less than a quarter of the server time: no"; fi
with synchronous_commit off the same thousand statements took less than a quarter of the server time: yes
```

That something is the disk. With synchronous_commit turned off for one session, the same thousand statements spend less than a quarter of the server time they spent before, because a commit no longer has to wait for the write-ahead log to reach the disk before it can report success. Each of those thousand autocommit inserts was its own transaction, and each one paid for its own flush.

That setting is a durability decision and not a tuning trick, and [[durability-and-recovery]] is where it belongs; it is used here as a measuring instrument, to find out what the thousand statements were buying. The answer is three separate costs, one per statement: a parse and a plan, a commit that reaches disk, and a round trip. The next three sections remove them one at a time.

## One transaction instead of a thousand

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && psql -q -1 -c "set log_min_duration_statement = 0" -f singles.sql > /dev/null && echo "statements logged for the file inside one transaction: $(sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -ac 'rt-s')"
statements logged for the file inside one transaction: 1000
```

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && T1=$(date +%s%N) && psql -q -f singles.sql > /dev/null && T2=$(date +%s%N) && psql -q -c "truncate rt_t" > /dev/null && T3=$(date +%s%N) && psql -q -1 -f singles.sql > /dev/null && T4=$(date +%s%N) && P=$(( (T2 - T1) / 1000000 )) && R=$(( (T4 - T3) / 1000000 )) && if [ $R -lt $P ]; then echo "the same thousand statements in one transaction were cheaper: yes"; else echo "the same thousand statements in one transaction were cheaper: no"; fi
the same thousand statements in one transaction were cheaper: yes
```

Wrapping the file in a single transaction changes nothing about the statements: there are still a thousand of them in the log, still a thousand parses and still a thousand round trips. All it removes is nine hundred and ninety-nine commits, and it is cheaper. This is the cheapest change available when the statements themselves cannot be changed, and it is the one that [[transactions]] is really about: a transaction is not only a correctness boundary, it is also the unit the disk flush is paid for.

## One statement instead of a thousand

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && psql -q -c "set log_min_duration_statement = 0" -f multi.sql > /dev/null && echo "statements logged for the multi-row insert: $(sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -ac 'rt-m'), rows in the table: $(psql -tAq -c 'select count(*) from rt_t')"
statements logged for the multi-row insert: 1, rows in the table: 1000
```

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && T1=$(date +%s%N) && psql -q -c "set log_min_duration_statement = 0" -f multi.sql > /dev/null && T2=$(date +%s%N) && W=$(( (T2 - T1) / 1000000 )) && D=$(sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a "rt-m" | awk -F'duration: ' '{split($2, a, " "); s += a[1]} END {printf "%.0f", s}') && if [ $((D * 2)) -lt $W ]; then echo "the one statement was less than half the elapsed time: yes"; else echo "the one statement was less than half the elapsed time: no"; fi
the one statement was less than half the elapsed time: yes
```

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && T1=$(date +%s%N) && psql -q -f singles.sql > /dev/null && T2=$(date +%s%N) && psql -q -c "truncate rt_t" > /dev/null && T3=$(date +%s%N) && psql -q -f multi.sql > /dev/null && T4=$(date +%s%N) && P=$(( (T2 - T1) / 1000000 )) && R=$(( (T4 - T3) / 1000000 )) && if [ $((R * 10)) -lt $P ]; then echo "one statement instead of a thousand was more than ten times cheaper"; elif [ $((R * 5)) -lt $P ]; then echo "one statement instead of a thousand was more than five times cheaper"; elif [ $((R * 2)) -lt $P ]; then echo "one statement instead of a thousand was more than twice as cheap"; elif [ $R -lt $P ]; then echo "one statement instead of a thousand was cheaper but not by much"; else echo "one statement instead of a thousand was no cheaper"; fi
one statement instead of a thousand was more than five times cheaper
```

One statement in the log for the same thousand rows, and more than five times cheaper than the file of singles. This removes all three costs at once: one parse, one plan, one commit, one round trip.

The second block is the mirror image of what the singles showed. There, the statements accounted for more than half the elapsed time; here the one statement is less than half of it, because what is left is psql starting up and connecting, which is a fixed cost the thousand-statement run paid once as well.

A multi-row insert is the first thing to reach for, and it has one real limit: the text grows with the batch. A thousand rows was fifteen kilobytes, and that text has to be built, sent and parsed every time. There is also a limit worth knowing about in the other direction, which is that a statement with a different number of rows is a different statement, so a plan made for one batch size is of no use to the next.

## The statement that does not grow

```console runnable
$ psql -tAq -c "explain (costs off) insert into rt_t (a, b) select * from unnest('{1,2,3}'::int[], '{a,b,c}'::text[])"
Insert on rt_t
  ->  Function Scan on unnest
```

```console runnable
$ psql -tAq -c "select string_agg(g::text, ',') from generate_series(1, 1000) g" > a.txt && psql -tAq -c "select string_agg('r' || g, ',') from generate_series(1, 1000) g" > b.txt && printf '%s\n' "insert into rt_t (a, b) /* rt-u */ select * from unnest(:'A'::int[], :'B'::text[]);" > unnest.sql && psql -q -c "truncate rt_t" > /dev/null && psql -q -v A="{$(cat a.txt)}" -v B="{$(cat b.txt)}" -f unnest.sql && echo "the statement is $(wc -c < unnest.sql) bytes against the multi-row $(wc -c < multi.sql), and it inserted $(psql -tAq -c 'select count(*) from rt_t') rows"
the statement is 84 bytes against the multi-row 14828, and it inserted 1000 rows
```

The unnest form takes one array per column and turns them into rows, and the plan says exactly that: a function scan feeding an insert. The statement is eighty-four bytes whatever the batch size, against fifteen kilobytes for the thousand-row VALUES list, because the rows travel as parameters rather than as statement text.

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && psql -tAq -c "prepare pu (int[], text[]) as insert into rt_t (a, b) select * from unnest(\$1, \$2)" -c "execute pu ('{1,2,3}', '{a,b,c}')" -c "execute pu ('{4,5}', '{d,e}')" -c "execute pu ('{6}', '{f}')" -c "execute pu ('{7,8,9,10}', '{g,h,i,j}')" -c "execute pu ('{11}', '{k}')" -c "execute pu ('{12,13}', '{l,m}')" -c "select 'six batches of different sizes | custom ' || custom_plans || ' | generic ' || generic_plans from pg_prepared_statements where name = 'pu'" | tail -1
six batches of different sizes | custom 5 | generic 1
```

And this is the reason it matters beyond the byte count. Six executions with six different batch sizes, and the counters from [[the-wire-protocol]] and the prepared statement lesson say five plans made for their own values and then one generic plan: one prepared statement serves every batch size, because the number of rows is data rather than syntax. A multi-row VALUES list cannot do that. Any driver that exposes a batch insert and lets you prepare it once is doing something like this underneath.

## Getting the keys back without asking again

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && echo "ids returned by the one insert: $(psql -tAq -c "insert into rt_t (a, b) select g, 'r' || g from generate_series(1, 1000) g returning id" | wc -l)"
ids returned by the one insert: 1000
```

The other half of a round trip problem is the answer. Code that inserts a row and then runs a second statement to find out what key the row was given has doubled its statement count for no reason: RETURNING hands back a column from every row the statement wrote, in the same answer. A thousand ids from one statement and one wait.

The same clause works on UPDATE and DELETE, which is how you find out what a batched write actually did without asking a second question.

## Updates and deletes batch too

```console runnable
$ psql -tAq -c "explain (costs off) update rt_t t set b = u.b from unnest('{1,2}'::bigint[], '{p,q}'::text[]) as u(id, b) where t.id = u.id"
Update on rt_t t
  ->  Nested Loop
        ->  Function Scan on u
        ->  Index Scan using rt_t_pkey on rt_t t
              Index Cond: (id = u.id)
```

```console runnable
$ psql -tAq -c "update rt_t t set b = u.b from unnest(array(select id from rt_t limit 500), array(select 'z' || g from generate_series(1, 500) g)) as u(id, b) where t.id = u.id returning 1" | wc -l | sed 's/^/rows updated by the one statement: /'
rows updated by the one statement: 500
```

```console runnable
$ psql -tAq -c "delete from rt_t where id = any(array(select id from rt_t limit 400)) returning 1" | wc -l | sed 's/^/rows deleted by the one statement: /'
rows deleted by the one statement: 400
```

An update needs a different value per row, which is what defeats most people and sends them back to a loop. The answer is the same unnest: turn the keys and the new values into two arrays, join the table against them, and the plan is a nested loop over a function scan, driving an index scan on the primary key. One statement, five hundred rows, one round trip.

A delete of many keys is simpler still, because a list of keys is an array and an array is one parameter.

## When the statement gets too big

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && psql -tAq -c "select 'insert into rt_t (a, b) values ' || string_agg('(' || g || ', ' || quote_literal('r' || g) || ')', ', ') || ';' from generate_series(1, 10000) g" > multi10.sql && psql -tAq -c "select g || E'\t' || 'r' || g from generate_series(1, 10000) g" > ten.tsv && echo "ten thousand rows as a statement: $(wc -c < multi10.sql) bytes, as a file for copy: $(wc -c < ten.tsv) bytes"
ten thousand rows as a statement: 167819 bytes, as a file for copy: 107788 bytes
```

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && T1=$(date +%s%N) && psql -q -f multi10.sql > /dev/null && T2=$(date +%s%N) && psql -q -c "truncate rt_t" > /dev/null && T3=$(date +%s%N) && psql -q -c "\copy rt_t (a, b) from ten.tsv" > /dev/null && T4=$(date +%s%N) && P=$(( (T2 - T1) / 1000000 )) && R=$(( (T4 - T3) / 1000000 )) && if [ $((R * 2)) -lt $P ]; then echo "copy was more than twice as cheap as the ten thousand row insert"; elif [ $((P * 2)) -lt $R ]; then echo "the ten thousand row insert was more than twice as cheap as copy"; else echo "neither copy nor the ten thousand row insert was twice as cheap as the other"; fi
neither copy nor the ten thousand row insert was twice as cheap as the other
```

Ten thousand rows as a statement is a hundred and sixty-seven kilobytes of text to build, send and parse, against a hundred and seven kilobytes of plain data for COPY. On this machine, over this socket, neither form is twice as cheap as the other, and that is worth printing rather than pretending: at ten thousand rows on a local socket the difference is small.

What differs is the direction of travel. The insert statement grows with the batch and has to be parsed as SQL; the COPY stream is parsed as data and does not grow the statement at all, so it stays flat as the batch goes up and it is the form that will still be sensible at ten million rows. [[loading-and-unloading-data]] is the lesson for the tool itself; the rule of thumb is that batches of tens to thousands of rows are a multi-row insert or an unnest, and bulk loading is COPY.

## A pipeline: the same statements without the waiting

```console runnable
$ { printf '%s\n' '\startpipeline'; seq 1 1000 | awk '{printf "insert into rt_t (a, b) /* rt-p */ values ($1, $2) \\bind %s r%s \\sendpipeline\n", $1, $1}'; printf '%s\n' '\endpipeline'; } > pipe.sql && sed -n '1,3p' pipe.sql
\startpipeline
insert into rt_t (a, b) /* rt-p */ values ($1, $2) \bind 1 r1 \sendpipeline
insert into rt_t (a, b) /* rt-p */ values ($1, $2) \bind 2 r2 \sendpipeline
```

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && psql -q -c "set log_min_duration_statement = 0" -f pipe.sql > /dev/null && sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a "rt-p" > p.log && echo "log lines: $(wc -l < p.log), of which executions: $(grep -ac 'execute <unnamed>' p.log), rows: $(psql -tAq -c 'select count(*) from rt_t')"
log lines: 3000, of which executions: 1000, rows: 1000
```

```console runnable
$ sed -n '1,3p' p.log | sed -E 's/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\]/TIME [PID]/; s/duration: [0-9.]+ ms/duration: D ms/' | cut -c1-104
TIME [PID] learner@learner LOG:  duration: D ms  parse <unnamed>: insert into rt_t (a, b) /* rt-p */ val
TIME [PID] learner@learner LOG:  duration: D ms  bind <unnamed>: insert into rt_t (a, b) /* rt-p */ valu
TIME [PID] learner@learner LOG:  duration: D ms  execute <unnamed>: insert into rt_t (a, b) /* rt-p */ v
```

Pipeline mode is the second move rather than the first: the statements do not change, only the waiting does. The client sends them all without stopping for each result and collects the results afterwards. psql exposes it with meta commands so it can be seen from a prompt, and the log shows what the extended protocol does, which is to log a parse, a bind and an execute for every statement, three thousand lines for a thousand inserts, of which a thousand are executions.

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && T1=$(date +%s%N) && psql -q -f singles.sql > /dev/null && T2=$(date +%s%N) && psql -q -c "truncate rt_t" > /dev/null && T3=$(date +%s%N) && psql -q -f pipe.sql > /dev/null && T4=$(date +%s%N) && P=$(( (T2 - T1) / 1000000 )) && R=$(( (T4 - T3) / 1000000 )) && if [ $((R * 10)) -lt $P ]; then echo "the same thousand statements in a pipeline were more than ten times cheaper"; elif [ $((R * 2)) -lt $P ]; then echo "the same thousand statements in a pipeline were more than twice as cheap"; elif [ $R -lt $P ]; then echo "the same thousand statements in a pipeline were cheaper but not by much"; else echo "the same thousand statements in a pipeline were no cheaper"; fi
the same thousand statements in a pipeline were more than twice as cheap
```

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && psql -q -c "set log_min_duration_statement = 0" -f singles.sql > /dev/null && D1=$(sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a "rt-s" | awk -F'duration: ' '{split($2, a, " "); s += a[1]} END {printf "%.0f", s}') && psql -q -c "truncate rt_t" > /dev/null && OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && psql -q -c "set log_min_duration_statement = 0" -f pipe.sql > /dev/null && D2=$(sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a "rt-p" | awk -F'duration: ' '{split($2, a, " "); s += a[1]} END {printf "%.0f", s}') && if [ $((D2 * 4)) -lt $D1 ]; then echo "the same thousand statements in a pipeline took less than a quarter of the server time: yes"; else echo "the same thousand statements in a pipeline took less than a quarter of the server time: no"; fi
the same thousand statements in a pipeline took less than a quarter of the server time: yes
```

More than twice as cheap on the clock, for statements that are identical to the ones in the first file. And the second block says something that the first does not: the server time for the same thousand statements also fell, to less than a quarter of what it was. The backend was not only waiting less, it was charging less per statement, because when the next message is already in the buffer the commits queue up and their flushes coalesce rather than each one stopping for the disk alone.

Which is the honest summary of pipelining: it removes the waiting, and on a server whose per-statement cost is dominated by a flush it removes some of that too. What it does not remove is the parse and the plan, and that is where it differs from the multi-row insert. The two combine: a pipeline of prepared batch inserts is what a well written loader looks like. Whether your driver can do it is a question for [[from-application-code]], since this is a protocol feature and only some clients expose it.

## A connection per statement

```console runnable
$ psql -q -c "truncate rt_t" > /dev/null && head -200 singles.sql > s200.sql && OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && T1=$(date +%s%N) && for i in $(seq 1 200); do psql -q -c "set log_min_duration_statement = 0" -c "insert into rt_t (a, b) /* rt-s */ values ($i, 'r$i')" > /dev/null; done && T2=$(date +%s%N) && echo "distinct backends for two hundred separate connections: $(sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a 'rt-s' | sed -E 's/.*\[([0-9]+)\].*/\1/' | sort -u | wc -l)" && psql -q -c "truncate rt_t" > /dev/null && T3=$(date +%s%N) && psql -q -f s200.sql > /dev/null && T4=$(date +%s%N) && P=$(( (T2 - T1) / 1000000 )) && R=$(( (T4 - T3) / 1000000 )) && if [ $((R * 10)) -lt $P ]; then echo "two hundred statements on one connection were more than ten times cheaper"; elif [ $((R * 2)) -lt $P ]; then echo "two hundred statements on one connection were more than twice as cheap"; else echo "two hundred statements on one connection were no cheaper"; fi
distinct backends for two hundred separate connections: 200
two hundred statements on one connection were more than ten times cheaper
```

And the version of this problem that dwarfs everything above. Two hundred statements sent through two hundred separate psql invocations use two hundred backends, which the process ids in the log prove, and the same two hundred statements on one connection are more than ten times cheaper. A connection is a TCP handshake or a socket connect, an authentication, a fork, and a fresh backend with an empty cache, and no amount of batching saves you from paying it per statement if your code connects per statement. This is what a connection pool is for, and it belongs in front of every other optimisation in this lesson.

## MySQL

```console runnable
$ mysql learner -N -B --raw -e "drop table if exists rt_m; create table rt_m (id int primary key auto_increment, a int not null, b varchar(20) not null) engine = innodb;" && seq 1 1000 | awk '{print "insert into rt_m (a, b) /* rt-ms */ values (" $1 ", \047r" $1 "\047);"}' > my_s.sql && seq 1 1000 | awk 'BEGIN{printf "insert into rt_m (a, b) /* rt-mm */ values "} {printf "%s(%s, \047r%s\047)", (NR>1 ? ", " : ""), $1, $1} END{print ";"}' > my_m.sql && echo "my_s.sql: $(wc -l < my_s.sql) statements in $(wc -c < my_s.sql) bytes, my_m.sql: $(wc -l < my_m.sql) statement in $(wc -c < my_m.sql) bytes"
my_s.sql: 1000 statements in 57786 bytes, my_m.sql: 1 statement in 14829 bytes
```

```console runnable
$ mysql learner -N -B --raw -e "set global log_output = 'TABLE'; set global general_log = 'ON'; truncate table mysql.general_log; truncate rt_m" && mysql learner -N -B --raw < my_s.sql && mysql learner -N -B --raw -e "select concat('statements logged for the singles: ', count(*)) from mysql.general_log where convert(argument using utf8mb4) like 'insert into rt_m%rt-ms%'"
statements logged for the singles: 1000
```

```console runnable
$ mysql learner -N -B --raw -e "truncate table mysql.general_log; truncate rt_m" && mysql learner -N -B --raw < my_m.sql && mysql learner -N -B --raw -e "select concat('statements logged for the multi-row insert: ', count(*)) from mysql.general_log where convert(argument using utf8mb4) like 'insert into rt_m%rt-mm%'" && mysql learner -N -B --raw -e "set global general_log = 'OFF'; set global log_output = 'FILE'"
statements logged for the multi-row insert: 1
```

The same two files and the same instrument as [[monitoring]] uses, which in MySQL is the general log written to a table. A thousand statements logged for the loop and one for the multi-row insert.

```console runnable
$ mysql learner -N -B --raw -e "truncate rt_m" && { echo "flush status;"; cat my_s.sql; echo "show session status where variable_name in ('Com_insert', 'Com_commit', 'Handler_write');"; } | mysql learner -N -B --raw | awk -F'\t' 'NF == 2 {print "singles " $1 " " $2}'
singles Com_commit 0
singles Com_insert 1000
singles Handler_write 1000
```

```console runnable
$ mysql learner -N -B --raw -e "truncate rt_m" && { echo "flush status;"; cat my_m.sql; echo "show session status where variable_name in ('Com_insert', 'Com_commit', 'Handler_write');"; } | mysql learner -N -B --raw | awk -F'\t' 'NF == 2 {print "multi " $1 " " $2}'
multi Com_commit 0
multi Com_insert 1
multi Handler_write 1000
```

```console runnable
$ mysql learner -N -B --raw -e "truncate rt_m" && { echo "flush status;"; echo "start transaction;"; cat my_s.sql; echo "commit;"; echo "show session status where variable_name in ('Com_insert', 'Com_commit', 'Handler_write');"; } | mysql learner -N -B --raw | awk -F'\t' 'NF == 2 {print "one transaction " $1 " " $2}'
one transaction Com_commit 1
one transaction Com_insert 1000
one transaction Handler_write 1000
```

The counters say the rest. Com_insert counts statements, so it reads a thousand and then one. Handler_write counts rows handed to the storage engine, and it reads a thousand both times: the engine wrote the same rows, so nothing was saved down there. Com_commit reads zero in both of the first two because autocommit does not go through an explicit commit, and one in the third, where the thousand statements were wrapped in a transaction.

```console runnable
$ mysql learner -N -B --raw -e "truncate rt_m" && T1=$(date +%s%N) && mysql learner -N -B --raw < my_s.sql && T2=$(date +%s%N) && mysql learner -N -B --raw -e "truncate rt_m" && T3=$(date +%s%N) && { echo "start transaction;"; cat my_s.sql; echo "commit;"; } | mysql learner -N -B --raw && T4=$(date +%s%N) && mysql learner -N -B --raw -e "truncate rt_m" && T5=$(date +%s%N) && mysql learner -N -B --raw < my_m.sql && T6=$(date +%s%N) && A=$(( (T2 - T1) / 1000000 )) && B=$(( (T4 - T3) / 1000000 )) && C=$(( (T6 - T5) / 1000000 )) && if [ $((B * 10)) -lt $A ]; then echo "one transaction was more than ten times cheaper than a thousand of them"; elif [ $((B * 2)) -lt $A ]; then echo "one transaction was more than twice as cheap as a thousand of them"; else echo "one transaction was no cheaper than a thousand of them"; fi && if [ $((C * 2)) -lt $B ]; then echo "and one statement was more than twice as cheap again"; elif [ $C -lt $B ]; then echo "and one statement was cheaper again"; else echo "and one statement was no cheaper again"; fi
one transaction was more than ten times cheaper than a thousand of them
and one statement was more than twice as cheap again
```

And the clock, in the order the counters predicted. One transaction instead of a thousand is more than ten times cheaper, which is a bigger step than PostgreSQL showed, because InnoDB flushes the redo log on every commit by default and the statements here are small. One statement instead of a thousand is more than twice as cheap again, on top of that.

## SQLite

```console runnable
$ rm -f rt.db && sqlite3 rt.db "create table t (i int not null, s text not null)" && sqlite3 rt.db "select 'journal_mode ' || (select * from pragma_journal_mode()) || ', synchronous ' || (select * from pragma_synchronous())"
journal_mode delete, synchronous 2
```

SQLite has no client and no server and no socket, so a statement is a function call into a library in the same process. The round trip costs nothing, which means everything measured above has to come from somewhere else, and the two pragmas say where: the journal is a rollback journal and synchronous is full, so every commit flushes.

```console runnable
$ seq 1 1000 | awk '{print "insert into t values (" $1 ", \047r" $1 "\047);"}' > sq_s.sql && { echo "begin;"; cat sq_s.sql; echo "commit;"; } > sq_t.sql && seq 1 1000 | awk 'BEGIN{printf "insert into t values "} {printf "%s(%s, \047r%s\047)", (NR>1 ? ", " : ""), $1, $1} END{print ";"}' > sq_m.sql && echo "three files: $(wc -l < sq_s.sql) statements, the same inside one transaction, and $(wc -l < sq_m.sql) statement"
three files: 1000 statements, the same inside one transaction, and 1 statement
```

```console runnable
$ rm -f rt.db && sqlite3 rt.db "create table t (i int not null, s text not null)" && T1=$(date +%s%N) && sqlite3 rt.db < sq_s.sql && T2=$(date +%s%N) && rm -f rt.db && sqlite3 rt.db "create table t (i int not null, s text not null)" && T3=$(date +%s%N) && sqlite3 rt.db < sq_t.sql && T4=$(date +%s%N) && P=$(( (T2 - T1) / 1000000 )) && R=$(( (T4 - T3) / 1000000 )) && if [ $((R * 10)) -lt $P ]; then echo "the thousand inserts inside one transaction were more than ten times cheaper"; elif [ $((R * 2)) -lt $P ]; then echo "the thousand inserts inside one transaction were more than twice as cheap"; else echo "the thousand inserts inside one transaction were no cheaper"; fi
the thousand inserts inside one transaction were more than ten times cheaper
```

A thousand inserts in autocommit against the same thousand inside one transaction, and the transaction is more than ten times cheaper. In SQLite this is the single most important performance fact there is, and it is not about round trips at all: it is a thousand journal writes and a thousand flushes against one.

```console runnable
$ rm -f rt.db && sqlite3 rt.db "create table t (i int not null, s text not null)" && T1=$(date +%s%N) && sqlite3 rt.db < sq_t.sql && T2=$(date +%s%N) && rm -f rt.db && sqlite3 rt.db "create table t (i int not null, s text not null)" && T3=$(date +%s%N) && sqlite3 rt.db < sq_m.sql && T4=$(date +%s%N) && P=$(( (T2 - T1) / 1000000 )) && R=$(( (T4 - T3) / 1000000 )) && if [ $((R * 2)) -lt $P ]; then echo "the one multi-row statement was more than twice as cheap again"; elif [ $((P * 2)) -lt $R ]; then echo "the transaction of a thousand statements was more than twice as cheap"; else echo "neither the multi-row statement nor the transaction was twice as cheap as the other"; fi
neither the multi-row statement nor the transaction was twice as cheap as the other
```

The multi-row statement, which in a client-server database was the big win, is not measurably better here than the thousand statements inside a transaction. There is no wire to save and the parse is cheap, so once the commits are gone there is little left to remove.

```console runnable
$ rm -f rt.db && sqlite3 rt.db "create table t (i int not null, s text not null)" && printf '.stats vmstep\ninsert into t values (1, \047a\047);\n' | sqlite3 rt.db 2>&1 | tail -1 | sed 's/^/one row: /' && printf '.stats vmstep\ninsert into t values (2, \047b\047), (3, \047c\047), (4, \047d\047);\n' | sqlite3 rt.db 2>&1 | tail -1 | sed 's/^/three rows in one statement: /' && printf '.stats vmstep\nbegin;\n' | sqlite3 rt.db 2>&1 | tail -1 | sed 's/^/begin: /'
one row: VM-steps: 12
three rows in one statement: VM-steps: 38
begin: VM-steps: 3
```

The step counts say the same thing from the other side. One row is twelve bytecode steps and three rows in one statement are thirty-eight, so the engine does the same work per row either way, and BEGIN is three steps. The saving was never in the statements.

```console runnable
$ sqlite3 rt.db "select 'rows in the sqlite table: ' || count(*) from t"
rows in the sqlite table: 4
```

And the table has the four rows those three statements wrote, which is the check that the measurement was measuring what it claimed.

## What to remember

- A statement is a question and a wait. The number of statements is the number of waits, and the waits appear in no plan and no duration.
- Logging every statement with a zero duration threshold and counting the lines in one segment of the log is how you find out what a loop really sends.
- A statement outside a transaction is also a commit, so a thousand single-row inserts are a thousand parses, a thousand commits and a thousand round trips.
- On a local socket the commit was the largest of the three: turning synchronous_commit off for one session cut the server time for the same thousand statements to less than a quarter.
- One transaction around the same thousand statements removes nine hundred and ninety-nine commits and nothing else, and it is cheaper. It is the change to make when the statements cannot change.
- One multi-row insert removes all three costs and was more than five times cheaper than the thousand statements, at the price of a statement whose text grows with the batch.
- The unnest form sends the rows as arrays, so the statement is eighty-four bytes for any batch size and one prepared statement serves every size. A VALUES list of a different length is a different statement.
- RETURNING brings generated keys back in the same answer, which removes the second statement people write to find them.
- An update with a different value per row batches with unnest and a join; a delete of many keys is one array parameter.
- COPY does not grow the statement and is the form for bulk loading, although at ten thousand rows on a local socket it was not twice as cheap as the insert.
- A pipeline keeps the statements and removes the waiting, and was more than twice as cheap; it also cut the server time to under a quarter, because queued commits flush together. It does not remove the parse, so it composes with batching rather than replacing it.
- A connection per statement is the largest avoidable cost in the lesson: two hundred statements on two hundred connections against two hundred on one was more than ten times cheaper.
- MySQL counts statements in Com_insert and rows in Handler_write, and the second number does not change when you batch: the engine writes the same rows either way.
- In SQLite the round trip does not exist and the commit is everything. A thousand inserts inside one transaction were more than ten times cheaper than the same inserts in autocommit, and the multi-row form added nothing measurable on top.

```quiz
id: rt-q1
question: A file of a thousand single-row inserts produced exactly a thousand lines in the server log. What else does that number count?
options:
  - text: The parses, the plans, the commits and the round trips, since each statement outside a transaction is all four
    correct: true
  - text: Only the statements, because parsing and planning are not logged separately
    why: They are not logged separately, but every statement was parsed, planned and committed once, so the count is the count of each.
  - text: The rows written, which happened to equal the statements
    why: The rows did equal the statements here, but the log counts statements. A multi-row insert wrote the same thousand rows in one line.
  - text: The round trips only, since the server does not commit until the file ends
    why: Without an explicit transaction every statement commits on its own. That is what the later one-transaction run changed.
explain: One statement in autocommit is one parse, one plan, one commit and one round trip. The log line count is all of them at once.
```
```quiz
id: rt-q2
question: The durations in the log added up to more than half the time the whole file took. What does that rule out?
options:
  - text: That the round trips over a local socket were the dominant cost of this loop
    correct: true
  - text: That the server was doing any real work per statement
    why: It was doing most of the work, which is what more than half the elapsed time means.
  - text: That a multi-row insert could help, since the time is inside the server
    why: It helped by more than five times, because the per-statement server cost is what batching removes.
  - text: That the measurement is reliable, since durations and wall clocks are not comparable
    why: They are comparable here. Both are milliseconds, one summed from the log and one taken around the whole run.
explain: Over a unix socket on the same machine the round trip is cheap. Most of the bill was inside the backend, which is why the next block went looking for it.
```
```quiz
id: rt-q3
question: With synchronous_commit off, the same thousand statements spent less than a quarter of the server time. What was the other three quarters?
options:
  - text: Waiting for each commit's write-ahead log record to reach the disk, once per statement
    correct: true
  - text: Parsing and planning, which the setting skips
    why: The setting changes nothing about parsing or planning. Both still happened a thousand times.
  - text: Writing the rows to the table, which the setting defers
    why: The rows are written to shared buffers either way. What the setting defers is the log flush at commit.
  - text: Network overhead inside the backend
    why: There is no network inside the backend, and the setting has nothing to do with the connection.
explain: Every autocommit statement is a transaction, and a durable commit waits for the disk. A thousand statements were a thousand flushes.
```
```quiz
id: rt-q4
question: Wrapping the same file in one transaction was cheaper, although the log still showed a thousand statements. What did it remove?
options:
  - text: Nine hundred and ninety-nine commits, and nothing else
    correct: true
  - text: The parses, because a transaction plans its statements once
    why: Each statement is still parsed and planned on its own. A transaction is not a batch.
  - text: The round trips, because the statements were sent together
    why: They were sent one at a time and each result was waited for. The transaction changed only where the commits happened.
  - text: The row writes, which were deferred to the commit
    why: The rows were written as the statements ran. Only the durable commit moved.
explain: A transaction is the unit a commit is paid for. Putting a thousand statements inside one leaves everything else exactly as it was.
```
```quiz
id: rt-q5
question: The thousand-row VALUES list was fifteen kilobytes and the unnest form was eighty-four bytes. Why does the second one not grow with the batch?
options:
  - text: The rows travel as array parameters rather than as statement text
    correct: true
  - text: The arrays are compressed on the wire
    why: Nothing is compressed. The rows are simply not part of the statement.
  - text: unnest reads the rows from a temporary table the server builds
    why: No table is involved. The arrays are parameters, and unnest turns them into rows during execution.
  - text: The statement is shorter because it has fewer columns
    why: Both forms insert the same two columns. The difference is where the values are.
explain: A parameter is a value supplied at execution. Values that are parameters are not syntax, so the statement text is the same length for one row or a million.
```
```quiz
id: rt-q6
question: Six executions of the prepared unnest insert, each with a different number of rows, gave five plans made for their own values and then one generic plan. Why does that matter for batching?
options:
  - text: One prepared statement serves every batch size, because the number of rows is data rather than syntax
    correct: true
  - text: It means the plan is rebuilt whenever the batch size changes
    why: The counters say otherwise. Six different batch sizes needed six plannings in total, and the last one was reused.
  - text: It means the server stores the arrays between executions
    why: Nothing is stored. Each execution is given its own arrays.
  - text: It shows that a prepared statement is faster than a multi-row insert
    why: That was not measured. What was measured is that one prepared statement covers all the sizes.
explain: A VALUES list of a different length is a different statement and needs its own plan. An array parameter makes the batch size invisible to the planner.
```
```quiz
id: rt-q7
question: The pipeline run logged three thousand lines for a thousand inserts, one thousand of which were executions. What were the other two thousand?
options:
  - text: A parse and a bind per statement, which is what the extended query protocol logs
    correct: true
  - text: Two retries per statement, because pipelined statements are sent twice
    why: Nothing is retried. Each statement went once, in three protocol messages.
  - text: A begin and a commit per statement
    why: Transaction control is not logged as a statement here, and the pipeline did not add one per insert.
  - text: Duplicate lines, because the log was read twice
    why: The segment was read once, from a byte offset taken before the run.
explain: Pipeline mode uses the extended protocol, which separates parsing, binding values and executing. Each of the three is logged with its own duration.
```
```quiz
id: rt-q8
question: The pipeline was more than twice as cheap on the clock and also used less than a quarter of the server time. What does the second number say that the first does not?
options:
  - text: That the backend itself charged less per statement, because queued commits flush together instead of each waiting alone
    correct: true
  - text: That the statements were planned once instead of a thousand times
    why: The log shows a parse per statement. Pipelining does not remove the parse or the plan.
  - text: That the client sent fewer bytes
    why: It sent the same statements with the same values. Only the waiting changed.
  - text: That the server was idle for most of the run
    why: A lower total duration is work not done, not time not spent waiting between statements, which the log never counted anyway.
explain: When the next message is already in the buffer the backend does not stop for the disk on every commit. The saving shows up as a smaller duration per statement, which is why the two numbers both fell.
```
```quiz
id: rt-q9
question: In SQLite a thousand inserts in one transaction were more than ten times cheaper than the same thousand in autocommit, while the multi-row statement added nothing measurable. Why?
options:
  - text: There is no round trip and the parse is cheap, so once the thousand commits became one there was little left to remove
    correct: true
  - text: SQLite rewrites a multi-row insert into separate statements
    why: It compiles one program for the statement. The step counts show it doing the same per-row work either way.
  - text: The transaction already batched the rows into one write
    why: The rows are written as they come. What the transaction batched is the journalling and the flush.
  - text: The multi-row form is not supported and fell back to a loop
    why: It is supported, and the step counts for one row and three rows in one statement show it working.
explain: In an embedded database the per-statement costs that batching removes elsewhere are mostly absent. The commit is the expensive part, and a transaction is what removes it.
```
```mistakes
- claim: A loop of single-row inserts is slow because of network latency.
  reality: Over a local socket the summed server time was more than half the elapsed time. The commits were the biggest part, and the round trips only dominate once there is real latency between the two machines.
- claim: Wrapping statements in a transaction batches them.
  reality: It removes commits and nothing else. The log still showed a thousand statements, a thousand parses and a thousand round trips.
- claim: A multi-row insert is just syntax sugar for a loop.
  reality: It is one parse, one plan, one commit and one round trip, and it was more than five times cheaper than the thousand statements.
- claim: The more rows you put in a VALUES list the better.
  reality: The statement text grows with the batch, and it has to be built, sent and parsed every time. A thousand rows was fifteen kilobytes and ten thousand was a hundred and sixty-seven.
- claim: A prepared multi-row insert can be reused for any batch size.
  reality: A VALUES list of a different length is a different statement. The form that survives a changing batch size is unnest over arrays, which stayed eighty-four bytes and needed six plannings for six different sizes.
- claim: You need a second statement to find out what keys an insert generated.
  reality: RETURNING hands them back in the same answer. One statement returned a thousand ids.
- claim: Updates cannot be batched because every row needs a different value.
  reality: Two arrays and a join do it. One statement updated five hundred rows through an index scan on the primary key.
- claim: COPY is always much faster than a multi-row insert.
  reality: At ten thousand rows on a local socket neither was twice as cheap as the other. What COPY wins is that its payload is data rather than statement text, so it does not grow a statement to parse.
- claim: A pipeline makes the statements cheaper to plan.
  reality: It logs a parse per statement, so the planning is still there. What it removes is the waiting, and on this server some of the per-commit flushing.
- claim: Connection setup is a detail compared to statement cost.
  reality: Two hundred statements on two hundred connections against the same two hundred on one connection was more than ten times cheaper. It is the largest single saving in the lesson.
```

## Practice

```task
id: rt-count-the-statements
title: "Count the statements"
goal: |
  A table `yb_a` is built, along with two files that insert the same five hundred rows. `singles.sql` has five hundred statements in it, each carrying the marker `yb-s`, and `multi.sql` has one statement carrying the marker `yb-m`.

  Run each file with every statement logged, count what the server saw, and write four files.

  1. `singles.txt` -- the line `statements logged: N` for the file of singles.
  2. `backends.txt` -- the line `distinct backends: N` for that same run, taken from the process id in the log prefix.
  3. `trans.txt` -- the line `statements logged inside one transaction: N` for the same file run as a single transaction.
  4. `multi.txt` -- the line `statements logged: N | rows: N` for the multi-row insert.
folder: /home/learner/lab/rt-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yb_a" -c "create table yb_a (id bigint generated always as identity primary key, a int not null, b text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yb_a" > /dev/null
  psql -tAq -c "select 'insert into yb_a (a, b) /* yb-s */ values (' || g || ', ' || quote_literal('r' || g) || ');' from generate_series(1, 500) g" > singles.sql
  psql -tAq -c "select 'insert into yb_a (a, b) /* yb-m */ values ' || string_agg('(' || g || ', ' || quote_literal('r' || g) || ')', ', ') || ';' from generate_series(1, 500) g" > multi.sql
hints:
  - "The log file is readable only as root, so take its size with sudo stat before the run and read the new part with sudo tail -c plus one more byte than that size."
  - "Setting log_min_duration_statement to zero logs every statement, and it has to be set in the same session as the file."
  - "The process id is in square brackets at the start of each line, so a substitution that keeps only the digits inside them, then sort with the unique flag, counts the backends."
checks:
  - name: the loop sent one statement per row
    run: cd /home/learner/lab/rt-lab/one && test -s singles.txt && cat singles.txt
    expect: |
      statements logged: 500
  - name: all of them on one connection
    run: cd /home/learner/lab/rt-lab/one && test -s backends.txt && cat backends.txt
    expect: |
      distinct backends: 1
  - name: and a transaction did not change that
    run: cd /home/learner/lab/rt-lab/one && test -s trans.txt && cat trans.txt
    expect: |
      statements logged inside one transaction: 500
  - name: while one statement wrote every row
    run: cd /home/learner/lab/rt-lab/one && test -s multi.txt && cat multi.txt
    expect: |
      statements logged: 1 | rows: 500
solution: |
  cd /home/learner/lab/rt-lab/one
  rm -f singles.txt backends.txt trans.txt multi.txt s.log
  L=/var/log/postgresql/postgresql-18-main.log
  psql -q -c "truncate yb_a" > /dev/null
  OFF=$(sudo stat -c %s $L)
  psql -q -c "set log_min_duration_statement = 0" -f singles.sql > /dev/null
  sudo tail -c +$((OFF + 1)) $L | grep -a "yb-s" > s.log
  echo "statements logged: $(wc -l < s.log)" > singles.txt
  echo "distinct backends: $(sed -E 's/.*\[([0-9]+)\].*/\1/' s.log | sort -u | wc -l)" > backends.txt
  psql -q -c "truncate yb_a" > /dev/null
  OFF=$(sudo stat -c %s $L)
  psql -q -1 -c "set log_min_duration_statement = 0" -f singles.sql > /dev/null
  echo "statements logged inside one transaction: $(sudo tail -c +$((OFF + 1)) $L | grep -ac 'yb-s')" > trans.txt
  psql -q -c "truncate yb_a" > /dev/null
  OFF=$(sudo stat -c %s $L)
  psql -q -c "set log_min_duration_statement = 0" -f multi.sql > /dev/null
  echo "statements logged: $(sudo tail -c +$((OFF + 1)) $L | grep -ac 'yb-m') | rows: $(psql -tAq -c 'select count(*) from yb_a')" > multi.txt
```

```task
id: rt-one-statement-instead
title: "One statement instead"
goal: |
  A table `yb_b` is built with a primary key and two columns.

  Write every row of a batch with one statement, in the form whose text does not grow with the batch, and then update a batch the same way. Write four files.

  1. `plan.txt` -- the line naming the node that turns the arrays into rows, with leading spaces removed, from the plan of an insert that selects from `unnest`.
  2. `counts.txt` -- the line `custom N | generic N` from the catalog after six executions of a prepared insert over arrays, each execution with a different number of rows.
  3. `ret.txt` -- the line `ids returned by the one insert: N` after inserting five hundred rows with one statement that returns their keys.
  4. `upd.txt` -- the line `rows updated by the one statement: N` after updating two hundred rows, each to its own value, with one statement.
folder: /home/learner/lab/rt-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yb_b" -c "create table yb_b (id bigint generated always as identity primary key, a int not null, b text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yb_b" > /dev/null
hints:
  - "unnest takes one array per column and returns them as rows, so an insert that selects from it inserts a whole batch."
  - "The two plan counters live in pg_prepared_statements, and a prepared statement dies with its connection, so the executions and the catalog query belong to one psql command."
  - "To update a batch, put the keys in one array and the new values in another, join the table against unnest of both, and count the rows with the returning clause."
checks:
  - name: the arrays arrive as a function scan
    run: cd /home/learner/lab/rt-lab/two && test -s plan.txt && cat plan.txt
    expect: |
      ->  Function Scan on unnest
  - name: and one plan serves every batch size
    run: cd /home/learner/lab/rt-lab/two && test -s counts.txt && cat counts.txt
    expect: |
      custom 5 | generic 1
  - name: the keys come back in the same answer
    run: cd /home/learner/lab/rt-lab/two && test -s ret.txt && cat ret.txt
    expect: |
      ids returned by the one insert: 500
  - name: and an update batches too
    run: cd /home/learner/lab/rt-lab/two && test -s upd.txt && cat upd.txt
    expect: |
      rows updated by the one statement: 200
solution: |
  cd /home/learner/lab/rt-lab/two
  rm -f plan.txt counts.txt ret.txt upd.txt
  psql -tAq -c "explain (costs off) insert into yb_b (a, b) select * from unnest('{1,2,3}'::int[], '{a,b,c}'::text[])" | grep "Function Scan" | sed 's/^ *//' > plan.txt
  psql -q -c "truncate yb_b" > /dev/null
  psql -tAq -c "prepare pb (int[], text[]) as insert into yb_b (a, b) select * from unnest(\$1, \$2)" -c "execute pb ('{1}', '{a}')" -c "execute pb ('{2,3}', '{b,c}')" -c "execute pb ('{4}', '{d}')" -c "execute pb ('{5,6,7}', '{e,f,g}')" -c "execute pb ('{8}', '{h}')" -c "execute pb ('{9,10}', '{i,j}')" -c "select 'custom ' || custom_plans || ' | generic ' || generic_plans from pg_prepared_statements where name = 'pb'" | tail -1 > counts.txt
  psql -q -c "truncate yb_b" > /dev/null
  N=$(psql -tAq -c "insert into yb_b (a, b) select g, 'r' || g from generate_series(1, 500) g returning id" | wc -l)
  echo "ids returned by the one insert: $N" > ret.txt
  psql -tAq -c "update yb_b t set b = u.b from unnest(array(select id from yb_b limit 200), array(select 'z' || g from generate_series(1, 200) g)) as u(id, b) where t.id = u.id returning 1" | wc -l | sed 's/^/rows updated by the one statement: /' > upd.txt
```

```task
id: rt-the-other-engines
title: "The other engines"
goal: |
  A MySQL table `yb_m` is built along with two files that insert the same five hundred rows, one statement at a time in `my_s.sql` and all at once in `my_m.sql`, and a SQLite database `yb.db` holds an empty table.

  Count what MySQL records for each shape, including the shape that keeps the statements and wraps them in a transaction, and then count the bytecode steps SQLite spends on one row and on three rows in one statement. Write four files.

  1. `mys.txt` -- the three status rows `Com_commit`, `Com_insert` and `Handler_write` after running the file of singles, as `name value` lines in sorted order.
  2. `mym.txt` -- the same three rows after running the multi-row statement.
  3. `myt.txt` -- the same three rows after running the file of singles inside one transaction.
  4. `ssteps.txt` -- two lines, `one row: VM-steps: N` and `three rows in one statement: VM-steps: N`.
folder: /home/learner/lab/rt-lab/three
setup: |
  rm -f yb.db
  mysql learner -N -B --raw -e "drop table if exists yb_m; create table yb_m (id int primary key auto_increment, a int not null, b varchar(20) not null) engine = innodb;" > /dev/null
  seq 1 500 | awk '{print "insert into yb_m (a, b) values (" $1 ", \047r" $1 "\047);"}' > my_s.sql
  seq 1 500 | awk 'BEGIN{printf "insert into yb_m (a, b) values "} {printf "%s(%s, \047r%s\047)", (NR>1 ? ", " : ""), $1, $1} END{print ";"}' > my_m.sql
  sqlite3 yb.db "create table t (i int not null, s text not null)"
hints:
  - "The status counters are per session, so the flush, the statements and the show belong to one mysql invocation, which a brace group piped into mysql gives you."
  - "The status rows are the lines with two tab separated fields, and sorting them puts the three names in the order the checks want."
  - "In the sqlite3 shell the dot command that turns on the step counter has to be in the same input as the statement, and the count is printed on the last line."
checks:
  - name: a statement per row, counted as statements
    run: cd /home/learner/lab/rt-lab/three && test -s mys.txt && cat mys.txt
    expect: |
      Com_commit 0
      Com_insert 500
      Handler_write 500
  - name: one statement, and the same rows written
    run: cd /home/learner/lab/rt-lab/three && test -s mym.txt && cat mym.txt
    expect: |
      Com_commit 0
      Com_insert 1
      Handler_write 500
  - name: and the transaction shows where the commit went
    run: cd /home/learner/lab/rt-lab/three && test -s myt.txt && cat myt.txt
    expect: |
      Com_commit 1
      Com_insert 500
      Handler_write 500
  - name: SQLite does the same work per row either way
    run: cd /home/learner/lab/rt-lab/three && test -s ssteps.txt && cat ssteps.txt
    expect: |
      one row: VM-steps: 12
      three rows in one statement: VM-steps: 38
solution: |
  cd /home/learner/lab/rt-lab/three
  rm -f mys.txt mym.txt myt.txt ssteps.txt yb.db
  mysql learner -N -B --raw -e "truncate yb_m"
  { echo "flush status;"; cat my_s.sql; echo "show session status where variable_name in ('Com_insert', 'Com_commit', 'Handler_write');"; } | mysql learner -N -B --raw | awk -F'\t' 'NF == 2 {print $1 " " $2}' | sort > mys.txt
  mysql learner -N -B --raw -e "truncate yb_m"
  { echo "flush status;"; cat my_m.sql; echo "show session status where variable_name in ('Com_insert', 'Com_commit', 'Handler_write');"; } | mysql learner -N -B --raw | awk -F'\t' 'NF == 2 {print $1 " " $2}' | sort > mym.txt
  mysql learner -N -B --raw -e "truncate yb_m"
  { echo "flush status;"; echo "start transaction;"; cat my_s.sql; echo "commit;"; echo "show session status where variable_name in ('Com_insert', 'Com_commit', 'Handler_write');"; } | mysql learner -N -B --raw | awk -F'\t' 'NF == 2 {print $1 " " $2}' | sort > myt.txt
  sqlite3 yb.db "create table t (i int not null, s text not null)"
  printf '.stats vmstep\ninsert into t values (1, \047a\047);\n' | sqlite3 yb.db 2>&1 | tail -1 | sed 's/^/one row: /' > ssteps.txt
  printf '.stats vmstep\ninsert into t values (2, \047b\047), (3, \047c\047), (4, \047d\047);\n' | sqlite3 yb.db 2>&1 | tail -1 | sed 's/^/three rows in one statement: /' >> ssteps.txt
```
