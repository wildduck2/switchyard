---
id: a-job-queue
title: "A job queue"
summary: "A queue table is the one piece of application design that a locking module can hand over complete. The claim is one statement, the clause from two lessons ago is what makes it safe, and the whole thing fits on a page. What takes the rest of the lesson is everything around the claim - the index that keeps it fast, the states a job moves through, the worker that dies in the middle, the retry that must not retry for ever, and the one mistake that makes a queue look empty while it is full."
minutes: 55
objectives:
  - Design a queue table with the columns a worker actually needs
  - Claim a job in one statement with FOR UPDATE SKIP LOCKED
  - Index the claim so it stays one row rather than a scan
  - Drain a queue with several workers and prove no job was taken twice
  - Keep the work outside the claiming transaction, and say why
  - Recover a job whose worker vanished, and retry one with a delay
  - Watch the three numbers that say whether a queue is healthy
sources:
  - title: "PostgreSQL SELECT locking clauses"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-FOR-UPDATE-SHARE
  - title: "PostgreSQL UPDATE with RETURNING"
    url: https://www.postgresql.org/docs/18/sql-update.html
resources:
  - kind: reference
    title: "PostgreSQL partial indexes"
    url: https://www.postgresql.org/docs/18/indexes-partial.html
  - kind: reference
    title: "MySQL SELECT locking reads"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-locking-reads.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The clause that makes a queue possible was in the lesson on skipping and failing fast, and the statement that uses it was three lines long. This lesson is everything else.

That is not a complaint about the clause. It is the point. A queue in a relational database is not an exotic thing requiring an exotic tool: it is one table, one index and one statement, and the reason people reach for a separate piece of software is usually that they tried it without the clause, took every job twice, and concluded that the database could not do it.

So the claim is settled in the first two minutes here. What is left is the design around it, which is where the real decisions are.

```console runnable
$ mkdir -p /home/learner/lab/jq-lab; cd /home/learner/lab/jq-lab; pwd
/home/learner/lab/jq-lab
```

## The table

```console runnable
$ psql -q -c "drop table if exists jq_t" 2>/dev/null; psql -q -c "create table jq_t (id bigint generated always as identity primary key, kind text not null, payload jsonb not null, state text not null default 'ready' check (state in ('ready', 'running', 'done', 'failed')), attempts int not null default 0, run_after timestamptz not null default now(), last_error text, created_at timestamptz not null default now(), started_at timestamptz, finished_at timestamptz)" -c "create index jq_ready on jq_t (run_after, id) where state = 'ready'"; psql -tA -F'|' -c "select column_name, data_type, is_nullable from information_schema.columns where table_name = 'jq_t' order by ordinal_position"; echo "-- and the one index that is not the primary key:"; psql -tAc "select indexdef from pg_indexes where tablename = 'jq_t' and indexname = 'jq_ready'"
id|bigint|NO
kind|text|NO
payload|jsonb|NO
state|text|NO
attempts|integer|NO
run_after|timestamp with time zone|NO
last_error|text|YES
created_at|timestamp with time zone|NO
started_at|timestamp with time zone|YES
finished_at|timestamp with time zone|YES
-- and the one index that is not the primary key:
CREATE INDEX jq_ready ON public.jq_t USING btree (run_after, id) WHERE (state = 'ready'::text)
```

Ten columns, and every one of them answers a question somebody will ask at three in the morning.

The identity column and the kind say which job and what sort. The payload is the arguments, as a document rather than a column per field, because a queue table that grows a column every time a new kind of job appears becomes a migration risk in exactly the way the schema module warns about.

The state is the heart of it, and the constraint listing the four allowed values is worth the line it costs. A queue with a free-text state column acquires a fifth state eventually, spelled slightly differently, and nothing notices until a worker stops picking jobs up.

Then the four columns about time and failure. The attempt counter is what stops a failing job being retried for ever. The time column says the earliest moment a job may be claimed, which is what makes both scheduling and backoff possible without a second mechanism. The error column holds the last thing that went wrong, which is the only thing anybody will want when a job has failed three times. And the three timestamps are the record - created, started, finished - from which every number in the last section of this lesson is computed.

The index is the other half of the design. It covers the two columns the claim orders by, and it has a condition on it, so it contains entries only for jobs that are ready. A queue table accumulates finished jobs, and an index over all of them would grow for ever while the useful part of it stayed the same size. This one stays exactly as large as the backlog. [[indexes]] is where partial indexes belong properly; this is the single best use of one in the course.

```console runnable
$ psql -q -c "insert into jq_t (kind, payload) select 'send-email', jsonb_build_object('to', 'user' || g || '@example.test') from generate_series(1, 5000) g" -c "vacuum analyze jq_t"; psql -tA -F'|' -c "select state, count(*) from jq_t group by state order by state"
ready|5000
```

Five thousand jobs, all ready, which is a backlog rather than a queue and is the easier thing to measure.

## What the claim does to the index

```console runnable
$ psql -q -tAc "explain (costs off) select id from jq_t where state = 'ready' and run_after <= now() order by run_after, id limit 1"; echo "-- and the same thing, locking:"; psql -q -tAc "explain (costs off) select id from jq_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked"
Limit
  ->  Index Only Scan using jq_ready on jq_t
        Index Cond: (run_after <= now())
-- and the same thing, locking:
Limit
  ->  LockRows
        ->  Index Scan using jq_ready on jq_t
              Index Cond: (run_after <= now())
              Filter: (state = 'ready'::text)
```

Two plans, and the difference between them is worth a minute.

The plain select is an index-only scan. Everything it needs is in the index, the condition is the time, and the state does not appear anywhere because the index contains nothing else - which is the partial index earning its keep.

Add the locking clause and three things change. The scan stops being index-only, because a row has to be fetched to be locked. The locking step appears. And the state comes back as a filter, because the row the index pointed at may have been changed by somebody else between reading the index entry and taking the lock, so the condition is checked again against what was actually locked. That recheck is not a weakness: it is the reason this is safe.

The shape to remember is the one above. A claim is a limit over a lock over an index scan, and if it ever becomes a sequential scan on a queue with a real backlog, the claim statement is scanning every finished job in the table to find one ready one.

## One worker, two statements

```console runnable
$ psql -q -tA -F'|' -c "update jq_t set state = 'running', started_at = now(), attempts = attempts + 1 where id = (select id from jq_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked) returning id, kind, payload ->> 'to' as recipient, attempts"; echo "-- the job is done, so the other half of the worker:"; psql -q -tA -F'|' -c "update jq_t set state = 'done', finished_at = now() where id = 1 returning id, state, finished_at is not null as has_a_finish_time"
1|send-email|user1@example.test|1
-- the job is done, so the other half of the worker:
1|done|t
```

That is a worker. Two statements, and nothing else.

The first takes the job. The inner select picks one ready row whose time has come, in the order the index is in, and skips anything another worker has already got. The outer update marks it, counts the attempt, stamps the start, and hands back the whole row so the worker knows what to do - which is why the claim is an update with a returning clause rather than a select followed by an update. Everything happens in one statement, so there is no instant in which another worker could see the row unlocked and unclaimed.

The second statement is the other half, run after the job has been done. In between, the worker is doing whatever the job is, with no transaction open and no lock held.

## Three workers and no coordination

```console runnable
$ cd /home/learner/lab/jq-lab; rm -f claims.txt; for W in worker-a worker-b worker-c; do ( for i in $(seq 1 10); do ID=$(psql -q -tAc "update jq_t set state = 'running', started_at = now(), attempts = attempts + 1 where id = (select id from jq_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked) returning id"); [ -z "$ID" ] && break; printf '%s %s\n' "$W" "$ID" >> claims.txt; psql -q -c "update jq_t set state = 'done', finished_at = now() where id = $ID"; done ) & done; wait; echo "-- jobs claimed in total, and distinct job ids among them:"; wc -l < claims.txt | tr -d ' '; awk '{print $2}' claims.txt | sort -u | wc -l | tr -d ' '; echo "-- and how many of the three workers claimed at least one:"; awk '{print $1}' claims.txt | sort -u | wc -l | tr -d ' '; echo "-- the queue by state:"; psql -tA -F'|' -c "select state, count(*) from jq_t group by state order by state"
-- jobs claimed in total, and distinct job ids among them:
30
30
-- and how many of the three workers claimed at least one:
3
-- the queue by state:
done|31
ready|4969
```

Three workers, ten jobs each, no coordination of any kind, and the numbers are the whole proof.

Thirty claims and thirty distinct identifiers means no job went to two workers. All three workers got work, which is the clause doing its job - without it two of them would have spent the whole run waiting behind the first. And the queue agrees: thirty-one jobs done, counting the one from the section above.

Which worker got which job is not predictable and does not matter. The distribution is whatever the timing gives, and a worker that is quick gets more jobs than one that is slow, which is the behaviour anybody would want.

Two details about the loop. The claim returning nothing is the signal to stop or to wait, and from the previous lesson on skipping you already know that an empty result does not prove the queue is empty - every ready job might simply be held right now - so a worker that gets nothing should wait a moment and ask again rather than exit. And the loop above runs a fresh connection per statement because it is written in a shell; a real worker holds one connection and runs the same two statements on it, which is the difference between this measurement and a benchmark.

## Doing the work inside the claim

```console runnable
$ cd /home/learner/lab/jq-lab; rm -f one.id; ( { printf "begin;\nupdate jq_t set state = 'running', started_at = now(), attempts = attempts + 1 where id = (select id from jq_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked) returning id;\n"; sleep 4; printf "commit;\n"; } | psql -q -tA > one.id 2>&1 ) & for i in $(seq 1 300); do [ -s one.id ] && break; sleep 0.1; done; ID=$(head -1 one.id); echo "-- a worker is in the middle of the job it claimed, inside the claiming transaction"; echo "-- what every other session sees for that row:"; psql -tA -F'|' -c "select state, attempts, started_at is null as not_started from jq_t where id = $ID"; echo "-- and the number of jobs anybody can see running:"; psql -tAc "select count(*) from jq_t where state = 'running'"; wait; echo "-- then the commit arrived:"; psql -tA -F'|' -c "select state, attempts from jq_t where id = $ID"; psql -q -c "update jq_t set state = 'done', finished_at = now() where id = $ID"
-- a worker is in the middle of the job it claimed, inside the claiming transaction
-- what every other session sees for that row:
ready|0|t
-- and the number of jobs anybody can see running:
0
-- then the commit arrived:
running|1
```

This is the mistake, and the output is why it is hard to find.

The worker has claimed a job and is doing the work inside the transaction that claimed it. From the outside, every other session sees that row as ready, with no attempts and no start time, because the update that changed it has not been committed. The count of jobs anybody can see running is zero, while a job is running.

Nothing is broken, exactly. The row is locked, so no other worker will take it, and the clause makes them skip it rather than queue. The commit lands eventually and the row becomes what it always was going to be. But consider what is true while it runs. A dashboard counting running jobs reports none. The reaper in the next section, which looks for jobs that have been running too long, cannot see this job at all and will never recover it. And the transaction stays open for the whole duration of the work, which for a job that calls a slow external service means a transaction open for minutes, holding back the horizon that the vacuum module spent a lesson on.

So the shape in the previous section is not a stylistic choice. Claim in a short transaction, let it commit, do the work with nothing open, and mark the result in a second short transaction. The job's state is then visible to everybody for as long as the job lasts, which is precisely what you want from a queue. [[mvcc-and-vacuum]] is where the cost of the long transaction is measured, and [[from-application-code]] is where the two-transaction shape has to be written in whatever language the worker is in.

## The worker that vanished

```console runnable
$ cd /home/learner/lab/jq-lab; ID=$(psql -q -tAc "update jq_t set state = 'running', started_at = now(), attempts = attempts + 1 where id = (select id from jq_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked) returning id"); echo "-- a worker claimed a job in one transaction and then its process vanished:"; psql -tA -F'|' -c "select id, state, attempts, last_error is null as no_error from jq_t where id = $ID"; sleep 1.5; echo "-- the reaper, with a limit of one second where a real one would use minutes:"; psql -q -tAc "update jq_t set state = 'ready', last_error = 'worker vanished', started_at = null where state = 'running' and now() - started_at > interval '1 second' returning id" | wc -l | tr -d ' '; psql -tA -F'|' -c "select id, state, attempts, last_error from jq_t where id = $ID"
-- a worker claimed a job in one transaction and then its process vanished:
33|running|1|t
-- the reaper, with a limit of one second where a real one would use minutes:
1
33|ready|1|worker vanished
```

A job claimed, and then nothing. No commit, no failure, no error - the worker's process is gone, and the row says running for ever.

This is the one thing a queue table cannot do for itself, and it is the reason for the start timestamp. The recovery is one statement, which moves anything that has been running longer than a threshold back to ready and records why. It is run on a timer by something that is not a worker, and the threshold has to be longer than the slowest job the queue runs, or it will take jobs away from workers that are still happily working on them.

Two things to notice. The attempt counter still reads one, so a job whose worker dies repeatedly runs out of attempts exactly as a job that fails repeatedly does, which is the behaviour you want for a job that is itself killing the workers. And the error text is set by the reaper rather than by the job, which makes a crashed job distinguishable from a failed one when somebody comes to look.

## Failing, and failing for the last time

```console runnable
$ cd /home/learner/lab/jq-lab; ID=$(psql -q -tAc "update jq_t set state = 'running', started_at = now(), attempts = attempts + 1 where id = (select id from jq_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked) returning id"); echo "-- the job raised, so it goes back with a delay and the attempt spent:"; psql -q -tA -F'|' -c "update jq_t set state = case when attempts >= 3 then 'failed' else 'ready' end, run_after = now() + (interval '10 seconds' * attempts), last_error = 'connection refused', started_at = null where id = $ID returning id, state, attempts, run_after > now() as not_due_yet"; echo "-- and the next claim does not see it:"; psql -tAc "select count(*) from jq_t where id = $ID and state = 'ready' and run_after <= now()"
-- the job raised, so it goes back with a delay and the attempt spent:
33|ready|2|t
-- and the next claim does not see it:
0
```

A job that failed goes back into the queue, and the statement that puts it there does three things at once.

It spends the attempt - already counted by the claim, so nothing has to be added here. It sets the earliest time for the next try, computed from the attempt count, which is a backoff: ten seconds, then twenty, then thirty. And it records what went wrong.

The job is now in the queue and is not in the queue, which is the point of having a time column rather than a state for it. It is ready, it will be claimed, and no claim will see it until its time comes. That is also the mechanism for a job that is meant to run tomorrow: there is no scheduler, just a row with a time in it.

```console runnable
$ cd /home/learner/lab/jq-lab; ID=$(psql -q -tAc "update jq_t set state = 'running', started_at = now(), attempts = attempts + 1 where id = (select id from jq_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked) returning id"); echo "-- another job, with its attempt counter wound forward rather than waiting out two backoffs:"; psql -q -c "update jq_t set attempts = 3 where id = $ID"; psql -q -tA -F'|' -c "update jq_t set state = case when attempts >= 3 then 'failed' else 'ready' end, last_error = 'connection refused', started_at = null where id = $ID returning id, state, attempts"
-- another job, with its attempt counter wound forward rather than waiting out two backoffs:
34|failed|3
```

And the same statement is the end of the road. When the attempt count has reached its limit, the state goes to failed instead of ready, and nothing will claim it again.

That is a decision, not a technicality. A failed job is still there, with its payload and its last error, which means somebody can look at it, fix the cause, and move it back to ready by hand. A queue that deletes jobs it has given up on throws away the only record of what went wrong.

## The three numbers to watch

```console runnable
$ psql -tA -F'|' -c "select state, count(*) from jq_t group by state order by state"; echo "-- of the ready ones, how many are due now and how many are waiting for their time:"; psql -tA -F'|' -c "select count(*) filter (where run_after <= now()) as due, count(*) filter (where run_after > now()) as scheduled from jq_t where state = 'ready'"; echo "-- and whether the oldest thing still waiting has been waiting at all:"; psql -tAc "select max(now() - created_at) > interval '0 seconds' from jq_t where state = 'ready'"
done|32
failed|1
ready|4967
-- of the ready ones, how many are due now and how many are waiting for their time:
4966|1
-- and whether the oldest thing still waiting has been waiting at all:
t
```

Three queries, and between them they say everything about a queue's health.

The first is the state tally, and the number to watch is not the ready count but its direction. A backlog that is flat means the workers are keeping up with the arrivals; one that is climbing means they are not, which is a capacity problem rather than a bug. A growing failed count is the opposite: a bug rather than a capacity problem.

The second splits the ready jobs into the ones that can be claimed now and the ones waiting for their time. Confusing the two produces an alarm about a backlog of ten thousand jobs that are all scheduled for next Tuesday.

The third is the one that actually pages somebody, in the form of the age of the oldest job that is due and still unclaimed. A queue with a hundred thousand jobs in it and an oldest due job three seconds old is working perfectly. A queue with four jobs in it and an oldest due job an hour old has no workers running. Depth measures the backlog; age measures whether anything is happening at all, and only one of them is an emergency. [[monitoring]] is where these go on a graph.

## MySQL has the clause and not the returning

```console runnable
$ mysql learner -N -B -e "drop table if exists jq_m"; mysql learner -N -B -e "create table jq_m (id bigint auto_increment primary key, kind varchar(32) not null, state varchar(16) not null default 'ready', attempts int not null default 0, run_after datetime(6) not null default now(6), index jq_m_ready (state, run_after, id)) engine=innodb; insert into jq_m (kind) values ('send-email'), ('send-email'), ('send-email'), ('send-email'); select count(*) from jq_m"
4
```

```console runnable
$ ( { printf "begin;\nselect id into @j from jq_m where state = 'ready' and run_after <= now(6) order by run_after, id limit 1 for update skip locked;\nupdate jq_m set state = 'running', attempts = attempts + 1 where id = @j;\nselect concat('first connection claimed job ', @j);\n"; sleep 3; printf "commit;\n"; } | mysql learner -N -B > m1.out 2>&1 ) & ( { sleep 1; printf "begin;\nselect id into @j from jq_m where state = 'ready' and run_after <= now(6) order by run_after, id limit 1 for update skip locked;\nupdate jq_m set state = 'running', attempts = attempts + 1 where id = @j;\nselect concat('second connection claimed job ', @j);\ncommit;\n"; } | mysql learner -N -B > m2.out 2>&1 ) & wait; cat m1.out m2.out; echo "-- and the queue by state:"; mysql learner -N -B -e "select state, count(*) from jq_m group by state order by state"
first connection claimed job 1
second connection claimed job 2
-- and the queue by state:
ready	2
running	2
```

The clause has been in MySQL since 8.0, so the design transfers. What does not transfer is the one-statement claim, because there is no returning clause in MySQL at all.

So the claim becomes a transaction with two statements in it: a locking select that takes the row and puts its identifier in a variable, and an update that marks it. That is still safe, and for the same reason the one-statement version is safe - the row is locked by the select, and nothing else can take it before the update - but it is a transaction rather than a statement, and the transaction has to be committed before the worker starts the job, which is the same two-transaction discipline as above with one more statement in the first half.

The output says it worked. Two connections, two different jobs, no waiting and no overlap, and the second one never saw the row the first had.

## SQLite has one writer

```console runnable
$ cd /home/learner/lab/jq-lab; rm -f jq.db; sqlite3 jq.db "create table jq_s (id integer primary key, kind text not null, state text not null default 'ready', attempts int not null default 0); insert into jq_s (kind) values ('send-email'), ('send-email'), ('send-email');"; echo "-- one statement claims one job and says which:"; sqlite3 -separator '|' jq.db "update jq_s set state = 'running', attempts = attempts + 1 where id = (select id from jq_s where state = 'ready' order by id limit 1) returning id, state, attempts;"; echo "-- and a second worker while another holds the file:"; ( { printf "begin immediate;\nupdate jq_s set state = 'running' where id = 2;\n"; sleep 3; printf "commit;\n"; } | sqlite3 jq.db > /dev/null 2>&1 ) & sleep 1; sqlite3 jq.db "update jq_s set state = 'running' where id = 3" 2>&1 | head -1; echo "-- the same statement with a retry period:"; printf ".timeout 5000\nupdate jq_s set state = 'running' where id = 3;\nselect id, state from jq_s where id = 3;\n" | sqlite3 -separator '|' jq.db; wait
-- one statement claims one job and says which:
1|running|1
-- and a second worker while another holds the file:
Error: stepping, database is locked (5)
-- the same statement with a retry period:
3|running
```

The claim itself is tidier than anywhere else, because the returning clause exists here, and because with one writer at a time the locking clause is unnecessary - the file is the lock.

That last part is the whole story. Two workers do not divide the queue between them; the second one is refused outright, and its only option is the retry period from the row locks lesson, after which it gets the file and claims its job. For a handful of workers on one machine that is perfectly workable and the queue above needs no changes other than dropping the clause. For anything more, the single writer is the limit, and no amount of care in the queue design moves it.

## What to take from this

The claim is one statement: an update whose target comes from a locking select with an order, a limit and the clause that skips what is held, returning the row. Everything else in this lesson is design around that statement.

Index the claim partially, on the columns it orders by and only over the rows it can claim, so that the index stays the size of the backlog rather than the size of the history.

Keep the work out of the claiming transaction. A job done inside its claim is invisible to monitoring, unreachable by the reaper, and holds a transaction open for as long as the work takes.

Give every job an attempt counter, a time it becomes eligible, and somewhere to put the last error, and you get retries, backoff, scheduling and a dead-letter state out of the same three columns. Add a reaper for workers that vanish, because that is the one failure the table cannot notice on its own.

And watch the age of the oldest due job, not the depth. Depth tells you how much work there is. Age tells you whether anybody is doing it.

```quiz
id: jq-one-statement
question: Why is the claim an update with a returning clause rather than a select followed by an update?
options:
  - text: So there is no instant in which another worker can see the row unlocked and unclaimed
    correct: true
  - text: Because a select cannot lock a row
  - text: Because returning is faster than a second round trip
  - text: Because an update cannot be given an order and a limit without it
explain: Between a separate select and a separate update there is a moment when the lock has gone and the mark is not there yet, and two workers can both get past it.
```

```quiz
id: jq-the-partial-index
question: Why does the claim index have a condition on it?
options:
  - text: So it stays the size of the backlog rather than growing with the history of finished jobs
    correct: true
  - text: Because an index cannot be built on a column with four distinct values
  - text: So that finished jobs can be deleted without rebuilding it
  - text: Because the state column is not in the order the claim uses
explain: A queue table accumulates done rows for ever. An index over all of them grows for ever while the useful part of it stays the same size.
```

```quiz
id: jq-the-filter
question: In the plan for the locking claim, why does the state appear as a filter when the plain select did not need it?
options:
  - text: The locked row may have changed since the index entry was read, so the condition is checked against what was actually locked
    correct: true
  - text: Because a locking read cannot use a partial index
  - text: Because the planner cannot prove the condition when a limit is present
  - text: Because the filter is what skips the locked rows
explain: The recheck is what makes the claim safe. It is also why the scan stops being index-only - the row has to be fetched to be locked.
```

```quiz
id: jq-work-inside-the-claim
question: A worker claims a job and does the work inside the same transaction. What do other sessions see for that row while the work runs?
options:
  - text: Ready, with no attempts and no start time
    correct: true
  - text: Running, with a start time
  - text: Nothing, because the row is locked
  - text: Running, but only after the first second
explain: The update that marked it has not been committed. A dashboard counting running jobs reports none, and the reaper cannot see the job at all.
```

```quiz
id: jq-the-reaper
question: What has to be true of the reaper's threshold?
options:
  - text: It must be longer than the slowest job the queue runs
    correct: true
  - text: It must be shorter than the backoff between retries
  - text: It must match the statement timeout
  - text: It must be longer than the oldest job in the table
explain: Otherwise it takes jobs away from workers that are still working on them, and the job is run twice.
```

```quiz
id: jq-run-after
question: What does the earliest-claim-time column give you, beyond delaying a retry?
options:
  - text: Scheduling, since a job meant for tomorrow is just a row with tomorrow in that column
    correct: true
  - text: A guarantee that jobs are claimed in the order they were created
  - text: A way to expire jobs that were never claimed
  - text: Priority, since earlier times are claimed first
explain: Backoff and scheduling are the same mechanism. One column covers both, and no separate scheduler is needed.
```

```quiz
id: jq-age-not-depth
question: Which is the number that should wake somebody up?
options:
  - text: The age of the oldest job that is due and still unclaimed
    correct: true
  - text: The number of ready jobs
  - text: The number of running jobs
  - text: The number of failed jobs
explain: A queue with a hundred thousand jobs and an oldest due job three seconds old is working perfectly. Four jobs with an oldest due job an hour old means nothing is running at all.
```

```quiz
id: jq-empty-claim
question: A worker's claim returns no row. What may it conclude?
options:
  - text: Nothing about the queue - every ready job might be held by another worker right now
    correct: true
  - text: That the queue is empty and it can exit
  - text: That the queue is empty unless a job is scheduled for later
  - text: That another worker has crashed holding the last job
explain: This follows from the clause itself. The right response is to wait a moment and ask again rather than to decide anything about the table.
```

```quiz
id: jq-mysql
question: What changes about the claim in MySQL 8.4?
options:
  - text: It becomes a transaction with a locking select and then an update, since there is no returning clause
    correct: true
  - text: It cannot skip locked rows, so workers queue behind each other
  - text: The partial index is not available, so the claim scans
  - text: Nothing - the same statement works unchanged
explain: The clause has been there since 8.0 and the design transfers. The one-statement claim does not, because MySQL has no returning clause.
```

```mistakes
- claim: A queue table needs a separate piece of software to be safe.
  fix: It needs one clause. The people who concluded otherwise usually built one without the clause and took every job twice.
- claim: Locking the row in one statement and marking it in the next is fine, since the lock is held.
  fix: Only if both are in one transaction. As two separate statements with no transaction around them, there is a moment when the row is neither locked nor marked.
- claim: An index on the state column is what the claim needs.
  fix: It needs the columns it orders by, with a condition restricting the index to claimable rows. An index over every finished job grows for ever.
- claim: Doing the job inside the claiming transaction is simpler and just as correct.
  fix: It makes the job invisible to everything outside, unreachable by the reaper, and holds a transaction open for the length of the work.
- claim: A worker that gets no job from its claim can stop, since the queue is empty.
  fix: An empty result means every ready job is held right now, or there are none. The two are indistinguishable, so it waits and asks again.
- claim: The reaper can use a short threshold to recover crashed jobs quickly.
  fix: A threshold shorter than the slowest job hands that job to a second worker while the first is still running it.
- claim: Failed jobs should be deleted so the table stays small.
  fix: The failed row is the only record of the payload and the error. Delete it and nobody can find out what went wrong, or run it again once it is fixed.
- claim: The attempt counter should be incremented when a job fails.
  fix: Increment it on the claim. A job whose worker dies without failing anything would otherwise be retried for ever.
- claim: A growing ready count means the queue is broken.
  fix: It means the workers are not keeping up, which is capacity. A growing failed count or a rising age on the oldest due job is the bug.
- claim: A queue table hands jobs out in the order they were created.
  fix: It hands out the lowest eligible row to whoever asks first. Which worker gets which job, and in what order they finish, is whatever the timing gives.
```

## Practice

Three tasks, each in its own folder with its own queue table.

```task
id: xq-claim-and-finish
title: One claim, one finish
goal: |
  Work in `/home/learner/lab/jq-lab/one`. The table `qa_t` is a queue holding two thousand ready jobs,
  with the columns `id`, `kind`, `state`, `attempts`, `run_after` and `started_at`, and a partial index
  `qa_ready` on the claim order.

  Claim one job in a single statement, taking the earliest eligible row, skipping anything another
  worker holds, and marking it as running with one more attempt and a start time. Record the returned
  row in `claim.txt` as `id|state|attempts`.

  Then finish that job, recording in `done.txt` the returned `id|state` and whether it has a finish
  time.

  Record in `plan.txt` the one line of the claim's plan that names the index, by keeping just the
  index scan and the index name from the explain output.

  Record in `states.txt` the queue by state as `state|count` in state order.
folder: /home/learner/lab/jq-lab/one
setup: |
  mkdir -p /home/learner/lab/jq-lab/one
  rm -f /home/learner/lab/jq-lab/one/*.txt
  psql -q -c "drop table if exists qa_t" 2>/dev/null
  psql -q -c "create table qa_t (id bigint generated always as identity primary key, kind text not null, state text not null default 'ready' check (state in ('ready', 'running', 'done', 'failed')), attempts int not null default 0, run_after timestamptz not null default now(), started_at timestamptz, finished_at timestamptz)" -c "create index qa_ready on qa_t (run_after, id) where state = 'ready'" -c "insert into qa_t (kind) select 'send-email' from generate_series(1, 2000) g" -c "vacuum analyze qa_t"
hints:
  - 'The claim is an update whose where clause compares the identity against a locking subquery with an order, a limit of one and the skipping clause, and which ends with a returning list.'
  - 'psql prints the command tag as well as the returned row unless it is told to be quiet.'
  - 'Keeping one phrase out of a plan is a job for grep with the switch that prints only the matching part.'
solution: |
  cd /home/learner/lab/jq-lab/one
  psql -q -tA -F'|' -c "update qa_t set state = 'running', started_at = now(), attempts = attempts + 1 where id = (select id from qa_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked) returning id, state, attempts" > claim.txt
  psql -q -tA -F'|' -c "update qa_t set state = 'done', finished_at = now() where id = 1 returning id, state, finished_at is not null as has_a_finish_time" > done.txt
  psql -q -tAc "explain (costs off) select id from qa_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked" | grep -o "Index Scan using qa_ready" > plan.txt
  psql -tA -F'|' -c "select state, count(*) from qa_t group by state order by state" > states.txt
checks:
  - name: The claim took the earliest job and marked it
    run: cd /home/learner/lab/jq-lab/one && test -s claim.txt && cat claim.txt
    expect: |
      1|running|1
  - name: And the second statement finished it
    run: cd /home/learner/lab/jq-lab/one && test -s done.txt && cat done.txt
    expect: |
      1|done|t
  - name: The claim reads one row out of the partial index
    run: cd /home/learner/lab/jq-lab/one && test -s plan.txt && cat plan.txt
    expect: |
      Index Scan using qa_ready
  - name: One job done, the rest still waiting
    run: cd /home/learner/lab/jq-lab/one && test -s states.txt && cat states.txt
    expect: |
      done|1
      ready|1999
```

```task
id: xq-three-workers
title: Three workers, no coordination
goal: |
  Work in `/home/learner/lab/jq-lab/two`. The table `qb_t` is the same queue with two thousand ready
  jobs and a partial index `qb_ready`.

  Run three workers at the same time, called `worker-a`, `worker-b` and `worker-c`. Each one claims
  eight jobs, one at a time, and finishes each before claiming the next, appending a line of the form
  `name id` to `claims.txt` for every job it takes. A worker whose claim returns nothing stops.

  When all three have finished, record in `total.txt` how many lines `claims.txt` has, in
  `distinct.txt` how many distinct job identifiers appear in it, in `workers.txt` how many of the
  three claimed at least one job, and in `states.txt` the queue by state as `state|count` in state
  order.
folder: /home/learner/lab/jq-lab/two
setup: |
  mkdir -p /home/learner/lab/jq-lab/two
  rm -f /home/learner/lab/jq-lab/two/*.txt
  psql -q -c "drop table if exists qb_t" 2>/dev/null
  psql -q -c "create table qb_t (id bigint generated always as identity primary key, kind text not null, state text not null default 'ready' check (state in ('ready', 'running', 'done', 'failed')), attempts int not null default 0, run_after timestamptz not null default now(), started_at timestamptz, finished_at timestamptz)" -c "create index qb_ready on qb_t (run_after, id) where state = 'ready'" -c "insert into qb_t (kind) select 'send-email' from generate_series(1, 2000) g" -c "vacuum analyze qb_t"
hints:
  - 'Each worker is a backgrounded subshell running a loop of eight iterations, and the shell waits for all three.'
  - 'Capture the claimed identifier into a shell variable, and treat an empty one as the signal to stop.'
  - 'Counting distinct identifiers is a matter of taking the second field, sorting uniquely and counting the lines.'
solution: |
  cd /home/learner/lab/jq-lab/two
  for W in worker-a worker-b worker-c; do ( for i in $(seq 1 8); do ID=$(psql -q -tAc "update qb_t set state = 'running', started_at = now(), attempts = attempts + 1 where id = (select id from qb_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked) returning id"); [ -z "$ID" ] && break; printf '%s %s\n' "$W" "$ID" >> claims.txt; psql -q -c "update qb_t set state = 'done', finished_at = now() where id = $ID"; done ) & done
  wait
  wc -l < claims.txt | tr -d ' ' > total.txt
  awk '{print $2}' claims.txt | sort -u | wc -l | tr -d ' ' > distinct.txt
  awk '{print $1}' claims.txt | sort -u | wc -l | tr -d ' ' > workers.txt
  psql -tA -F'|' -c "select state, count(*) from qb_t group by state order by state" > states.txt
checks:
  - name: Twenty-four jobs were claimed
    run: cd /home/learner/lab/jq-lab/two && test -s total.txt && cat total.txt
    expect: |
      24
  - name: And no job was claimed twice
    run: cd /home/learner/lab/jq-lab/two && test -s distinct.txt && cat distinct.txt
    expect: |
      24
  - name: All three workers got work
    run: cd /home/learner/lab/jq-lab/two && test -s workers.txt && cat workers.txt
    expect: |
      3
  - name: The queue agrees
    run: cd /home/learner/lab/jq-lab/two && test -s states.txt && cat states.txt
    expect: |
      done|24
      ready|1976
```

```task
id: xq-crash-retry-and-the-end-of-the-road
title: A crash, a retry, and the end of the road
goal: |
  Work in `/home/learner/lab/jq-lab/three`. The table `qc_t` is the same queue with ten ready jobs,
  plus a `last_error` column.

  Claim one job and leave it running, as a worker that has crashed would. Record in `stuck.txt` the
  row as `id|state|attempts`.

  Then run the reaper, which puts anything running for longer than one second back to ready with the
  error text `worker vanished` and no start time. Record in `reaped.txt` how many rows it moved,
  followed by the row as `id|state|attempts|last_error`.

  Claim that job again and fail it, in one statement which spends the attempt, sets the next eligible
  time to ten seconds times the attempts, records the error `connection refused`, clears the start
  time and leaves the state as ready unless the attempts have reached three. Record in `retry.txt` the
  returned `id|state|attempts` and whether it is not due yet, then on the next line how many due ready
  jobs carry that identifier.

  Finally wind that job's attempts to three and apply the same failure statement again. Record in
  `dead.txt` the returned `id|state|attempts`.
folder: /home/learner/lab/jq-lab/three
setup: |
  mkdir -p /home/learner/lab/jq-lab/three
  rm -f /home/learner/lab/jq-lab/three/*.txt
  psql -q -c "drop table if exists qc_t" 2>/dev/null
  psql -q -c "create table qc_t (id bigint generated always as identity primary key, kind text not null, state text not null default 'ready' check (state in ('ready', 'running', 'done', 'failed')), attempts int not null default 0, run_after timestamptz not null default now(), last_error text, started_at timestamptz, finished_at timestamptz)" -c "create index qc_ready on qc_t (run_after, id) where state = 'ready'" -c "insert into qc_t (kind) select 'send-email' from generate_series(1, 10) g" -c "vacuum analyze qc_t"
hints:
  - 'Nothing has to crash for real - a claim that is never followed by a second statement leaves exactly the same row behind.'
  - 'Counting the rows a statement moved is a matter of returning the identifier and counting the lines.'
  - 'A case expression in the state assignment is what makes one statement handle both the retry and the end of the road.'
solution: |
  cd /home/learner/lab/jq-lab/three
  ID=$(psql -q -tAc "update qc_t set state = 'running', started_at = now(), attempts = attempts + 1 where id = (select id from qc_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked) returning id")
  psql -tA -F'|' -c "select id, state, attempts from qc_t where id = $ID" > stuck.txt
  sleep 1.5
  psql -q -tAc "update qc_t set state = 'ready', last_error = 'worker vanished', started_at = null where state = 'running' and now() - started_at > interval '1 second' returning id" | wc -l | tr -d ' ' > reaped.txt
  psql -tA -F'|' -c "select id, state, attempts, last_error from qc_t where id = $ID" >> reaped.txt
  psql -q -tAc "update qc_t set state = 'running', started_at = now(), attempts = attempts + 1 where id = (select id from qc_t where state = 'ready' and run_after <= now() order by run_after, id limit 1 for update skip locked) returning id" > /dev/null
  psql -q -tA -F'|' -c "update qc_t set state = case when attempts >= 3 then 'failed' else 'ready' end, run_after = now() + (interval '10 seconds' * attempts), last_error = 'connection refused', started_at = null where id = $ID returning id, state, attempts, run_after > now() as not_due_yet" > retry.txt
  psql -tAc "select count(*) from qc_t where id = $ID and state = 'ready' and run_after <= now()" >> retry.txt
  psql -q -c "update qc_t set attempts = 3 where id = $ID"
  psql -q -tA -F'|' -c "update qc_t set state = case when attempts >= 3 then 'failed' else 'ready' end, last_error = 'connection refused', started_at = null where id = $ID returning id, state, attempts" > dead.txt
checks:
  - name: A claimed job with nobody working on it
    run: cd /home/learner/lab/jq-lab/three && test -s stuck.txt && cat stuck.txt
    expect: |
      1|running|1
  - name: The reaper moved exactly one row, and said why
    run: cd /home/learner/lab/jq-lab/three && test -s reaped.txt && cat reaped.txt
    expect: |
      1
      1|ready|1|worker vanished
  - name: The retry is in the queue and out of reach
    run: cd /home/learner/lab/jq-lab/three && test -s retry.txt && cat retry.txt
    expect: |
      1|ready|2|t
      0
  - name: And the same statement is the end of the road
    run: cd /home/learner/lab/jq-lab/three && test -s dead.txt && cat dead.txt
    expect: |
      1|failed|3
```
