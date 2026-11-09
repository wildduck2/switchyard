---
id: autovacuum
title: "Autovacuum"
summary: "Every table in this module so far was created with autovacuum turned off, so that nothing happened except what was typed. This lesson turns it on and watches the daemon decide. It reads the sixteen settings, does the arithmetic the daemon does - a threshold plus a fraction of the row count, compared against a counter the statistics collector keeps - and shows a table it will not reach being tuned until it does. Then the two rules people forget: the insert-only table that gets vacuumed although nothing was deleted, and the new cap that stops a huge table waiting for twenty per cent of itself. It catches a worker mid-vacuum, reads its row in the activity view, finds it asleep on the cost delay, and cancels it. It ends on the budget the daemon works to, the per-table switch that every lesson in this module has been using, and the other two engines, where one has a background thread doing the same job with nothing to tune per table and the other has no daemon at all."
minutes: 50
objectives:
  - Read the autovacuum settings and say which need a reload and which need a restart
  - Compute the dead-row threshold for a table and compare it against the live counter
  - Explain why the analyze counter can include rows an ANALYZE should have cleared
  - Change the thresholds for one table and show the daemon reaching it
  - Explain the insert-only rule and show it firing on a table nothing was deleted from
  - State what the maximum threshold setting changes for a very large table
  - Find a running autovacuum worker, read what it is doing and cancel it
  - Describe the cost budget the daemon works to and which settings share it
  - Name the equivalent background work on MySQL, and what SQLite does instead
sources:
  - title: "PostgreSQL routine vacuuming"
    url: https://www.postgresql.org/docs/18/routine-vacuuming.html#AUTOVACUUM
  - title: "PostgreSQL autovacuum configuration"
    url: https://www.postgresql.org/docs/18/runtime-config-autovacuum.html
resources:
  - kind: reference
    title: "PostgreSQL storage parameters"
    url: https://www.postgresql.org/docs/18/sql-createtable.html#SQL-CREATETABLE-STORAGE-PARAMETERS
  - kind: reference
    title: "PostgreSQL cost-based vacuum delay"
    url: https://www.postgresql.org/docs/18/runtime-config-resource.html#RUNTIME-CONFIG-RESOURCE-VACUUM-COST
  - kind: reference
    title: "MySQL InnoDB purge configuration"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-purge-configuration.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Every table in this module was created with one storage parameter attached, and the reason has not been explained. It was there so that nothing happened to the table except what was typed: no background process arriving between two commands to remove the dead versions a lesson was about to measure.

That background process is the subject of this lesson. It runs the two commands from the previous lesson, on tables it chooses, at times it chooses, and on a well-run server it is the only thing that ever runs them.

```console runnable
$ mkdir -p /home/learner/lab/av-lab && cd /home/learner/lab/av-lab && pwd
/home/learner/lab/av-lab
```

## Sixteen settings, and what each kind of change needs

```console runnable
$ psql -tA -F'|' -c "select name, setting, unit from pg_settings where name like 'autovacuum%' order by name"
autovacuum|on|
autovacuum_analyze_scale_factor|0.1|
autovacuum_analyze_threshold|50|
autovacuum_freeze_max_age|200000000|
autovacuum_max_workers|3|
autovacuum_multixact_freeze_max_age|400000000|
autovacuum_naptime|60|s
autovacuum_vacuum_cost_delay|2|ms
autovacuum_vacuum_cost_limit|-1|
autovacuum_vacuum_insert_scale_factor|0.2|
autovacuum_vacuum_insert_threshold|1000|
autovacuum_vacuum_max_threshold|100000000|
autovacuum_vacuum_scale_factor|0.2|
autovacuum_vacuum_threshold|50|
autovacuum_work_mem|-1|kB
autovacuum_worker_slots|16|
```

They divide into four groups. Six of them are thresholds and fractions, and they are the arithmetic in the next section. Three are about freezing, which is the next lesson. Three are about how hard the daemon is allowed to work. The rest are the daemon itself: on or off, how often it wakes, how many tables it can work on at once, and how much memory each worker may use, with minus one meaning fall back to the general maintenance setting.

A change to any of them needs the server told, and how much telling depends on the setting.

```console runnable
$ psql -tA -F'|' -c "select name, context from pg_settings where name in ('autovacuum', 'autovacuum_naptime', 'autovacuum_max_workers', 'autovacuum_worker_slots', 'autovacuum_freeze_max_age') order by name"
autovacuum|sighup
autovacuum_freeze_max_age|postmaster
autovacuum_max_workers|sighup
autovacuum_naptime|sighup
autovacuum_worker_slots|postmaster
```

Sighup means a reload is enough, postmaster means a restart, which is the distinction [[configuration]] is built around. The pair at the bottom of that list is worth knowing about if you have read older advice: the number of workers used to need a restart, and now it does not, because the slots are reserved at startup and the worker count is how many of those reserved slots may be in use. So raising the worker count on a busy afternoon is a reload, and only going above sixteen is a restart.

## The arithmetic it does

Ten thousand rows, with statistics so that the daemon has a row count to work from.

```console runnable
$ psql -q -c "create table av_a (id int primary key, n int)" -c "insert into av_a select g, g from generate_series(1, 10000) g" -c "analyze av_a"
$ psql -tA -F'|' -c "select reltuples::bigint as rows, current_setting('autovacuum_vacuum_threshold')::int + current_setting('autovacuum_vacuum_scale_factor')::float * reltuples as vacuum_at, current_setting('autovacuum_analyze_threshold')::int + current_setting('autovacuum_analyze_scale_factor')::float * reltuples as analyze_at from pg_class where relname = 'av_a'"
10000|2050|1050
```

That is the whole decision. A fixed threshold plus a fraction of the stored row count, worked out separately for each of the two jobs: fifty plus a fifth of the rows before a vacuum, fifty plus a tenth before an analyze. The daemon compares those two numbers against two counters that the statistics collector maintains, and anything over the line is a candidate.

```console runnable
$ psql -q -c "update av_a set n = n + 1 where id <= 1500"
$ psql -tA -F'|' -c "select n_dead_tup, n_mod_since_analyze, n_dead_tup > 2050 as vacuum_due, n_mod_since_analyze > 1050 as analyze_due from pg_stat_all_tables where relname = 'av_a'"
1500|11500|f|t
```

Fifteen hundred dead rows against a line at two thousand and fifty, so no vacuum. Eleven and a half thousand modifications against a line at a thousand and fifty, so an analyze is due and will happen within a minute.

The second number deserves a sentence, because it looks wrong. Fifteen hundred rows were updated, and the counter says eleven and a half thousand: the ten thousand inserts are still in it, although an `analyze` ran after them and should have set it to zero. The counters are not written by the statements; they are accumulated in the backend and flushed to shared memory on a timer, and the three commands above ran inside a few milliseconds of each other. The analyze reported its reset before the insert's pending count had been flushed, and the insert's count then landed on top of the zero. It corrects itself at the next analyze. The practical lesson is that these counters are estimates with a lag, which is the right trade for numbers written by every statement on the server, and that they are nonetheless what the daemon decides on.

One more thing about the fraction, which matters on exactly the tables where it matters most. A fifth of a billion rows is two hundred million dead rows before anything happens, which on a large table is far too late.

```console runnable
$ psql -tA -F'|' -c "select 50 + 0.2 * 1000000000 as by_the_old_rule, least(50 + 0.2 * 1000000000, current_setting('autovacuum_vacuum_max_threshold')::bigint) as capped from pg_class where relname = 'av_a'"
200000050.0|100000000
```

The cap is new, and before it existed every piece of advice about large tables began by telling you to lower the fraction per table, which [[large-tables]] returns to. The cap does not remove the reason to do that - a hundred million dead rows is still an enormous amount of bloat to accumulate before acting - but it does mean the untuned case is now bounded rather than proportional.

## Changing it for one table

Every one of those settings has a per-table form, set as a storage parameter.

```console runnable
$ psql -q -c "alter table av_a set (autovacuum_vacuum_scale_factor = 0.01, autovacuum_vacuum_threshold = 100)"
$ psql -tAc "select reloptions from pg_class where relname = 'av_a'"
{autovacuum_vacuum_scale_factor=0.01,autovacuum_vacuum_threshold=100}
```

The same arithmetic with the table's own numbers puts the line somewhere else entirely, and the table that was not due a moment ago now is.

```console runnable
$ psql -tA -F'|' -c "select 100 + 0.01 * reltuples as vacuum_at_now, n_dead_tup, n_dead_tup > 100 + 0.01 * reltuples as vacuum_due from pg_class c join pg_stat_all_tables s on s.relid = c.oid where c.relname = 'av_a'"
200|1500|t
```

Nothing was restarted and nothing was reloaded; storage parameters are read from the catalog when the daemon considers the table. Resetting them puts the table back under the server settings, and the way to tell is that the column goes back to holding nothing at all rather than to holding the defaults.

```console runnable
$ psql -q -c "alter table av_a reset (autovacuum_vacuum_scale_factor, autovacuum_vacuum_threshold)"
$ psql -tAc "select reloptions is null as back_to_the_server_settings from pg_class where relname = 'av_a'"
t
```

## Watching it happen

The daemon wakes on a timer, and the timer is the reason the demonstrations in this lesson take a minute rather than a moment.

```console runnable
$ psql -tAc "show autovacuum_naptime"
1min
```

A table with the threshold set low enough that two thousand updates put it well over the line, and no vacuum ever asked for by hand.

```console runnable
$ psql -q -c "create table av_b (id int primary key, n int) with (autovacuum_vacuum_threshold = 50, autovacuum_vacuum_scale_factor = 0)" -c "insert into av_b select g, g from generate_series(1, 2000) g"
$ psql -q -c "update av_b set n = n + 1"
$ psql -tA -F'|' -c "select n_dead_tup, autovacuum_count, last_autovacuum is null as never_yet from pg_stat_all_tables where relname = 'av_b'"
2000|0|t
```

Two thousand dead rows, no autovacuum yet, and a line at fifty. The next command waits for the daemon, polling once a second and giving up after a hundred and fifty of them so that it cannot hang. It prints whether the wait ended because the work was done rather than because the patience ran out.

```console runnable
$ I=0; until psql -tAc "select autovacuum_count from pg_stat_all_tables where relname = 'av_b'" | grep -qx 1 || [ $I -ge 150 ]; do sleep 1; I=$((I + 1)); done; echo "autovacuum ran without being asked: $(( I < 150 ))"
autovacuum ran without being asked: 1
```

```console runnable
$ psql -tA -F'|' -c "select n_dead_tup, autovacuum_count, autoanalyze_count, last_autovacuum is not null as ran from pg_stat_all_tables where relname = 'av_b'"
0|1|1|t
```

No dead rows, one autovacuum and one autoanalyze. Both happened because both lines had been crossed, and the daemon does them in one visit when both are due, which is the same combined command the previous lesson ran by hand.

## The table nobody deleted from

A table that is only ever inserted into has no dead rows at all, so the rule above would never fire on it. For years that was exactly what happened, and the consequence was a table whose visibility map was never updated, which meant no index-only scans and a freeze that arrived all at once much later. There is now a second rule, counting inserts.

```console runnable
$ psql -q -c "create table av_e (id int primary key, n int) with (autovacuum_vacuum_threshold = 1000000, autovacuum_vacuum_scale_factor = 0, autovacuum_vacuum_insert_threshold = 100, autovacuum_vacuum_insert_scale_factor = 0)" -c "insert into av_e select g, g from generate_series(1, 500) g"
$ psql -tA -F'|' -c "select n_ins_since_vacuum, n_dead_tup, autovacuum_count from pg_stat_all_tables where relname = 'av_e'"
500|0|0
```

Five hundred inserts, no dead rows, and the dead-row threshold deliberately set to a million so that it cannot be what fires.

```console runnable
$ I=0; until psql -tAc "select autovacuum_count from pg_stat_all_tables where relname = 'av_e'" | grep -qx 1 || [ $I -ge 150 ]; do sleep 1; I=$((I + 1)); done; echo "a table nobody deleted from was vacuumed anyway: $(( I < 150 ))"
a table nobody deleted from was vacuumed anyway: 1
```

```console runnable
$ psql -tA -F'|' -c "select n_ins_since_vacuum, (select all_visible from pg_visibility_map('av_e', 0)) as page_zero_all_visible from pg_stat_all_tables where relname = 'av_e'"
0|t
```

The insert counter is back to zero and the first page is marked all-visible, which is the point of the visit. Nothing was reclaimed, because there was nothing to reclaim. What the vacuum did was mark pages, which is what makes the index-only scan from two lessons ago possible and what spreads the freezing work out instead of saving it all for one day.

## Catching a worker in the act

Two hundred thousand rows with a text column, every one of them updated, which is more work than a vacuum gets through instantly.

```console runnable
$ psql -q -c "create table av_w (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into av_w select g, repeat('x', 100) from generate_series(1, 200000) g"
$ psql -tAc "select pg_relation_size('av_w') / 8192 as pages"
3449
```

```console runnable
$ psql -q -c "update av_w set s = s"
$ psql -q -c "alter table av_w set (autovacuum_enabled = on, autovacuum_vacuum_threshold = 100, autovacuum_vacuum_scale_factor = 0, autovacuum_vacuum_cost_delay = 100)"
```

The cost delay in that list is set to a hundred milliseconds, which is the maximum, and it is there to make the worker slow enough to look at. Waiting for one to appear.

```console runnable
$ I=0; until psql -tAc "select count(*) from pg_stat_activity where backend_type = 'autovacuum worker'" | grep -qx 1 || [ $I -ge 150 ]; do sleep 1; I=$((I + 1)); done; echo "a worker is on the table: $(( I < 150 ))"
a worker is on the table: 1
```

```console runnable
$ psql -tA -F'|' -c "select backend_type, state, query from pg_stat_activity where backend_type = 'autovacuum worker'"
autovacuum worker|active|autovacuum: VACUUM ANALYZE public.av_w
```

A worker is a backend like any other, with a row in the activity view that [[monitoring]] reads for other purposes. Its query column is not SQL; it is the daemon describing itself, and the two words after the colon say which of the two jobs it decided were due. Both, here, because two hundred thousand updates crossed both lines.

The progress view from the previous lesson now has a row in it.

```console runnable
$ psql -tA -F'|' -c "select relid::regclass::text as table, phase, heap_blks_total > 0 as knows_the_size, index_vacuum_count from pg_stat_progress_vacuum"
av_w|scanning heap|t|0
```

And the single most useful column about a slow autovacuum is not on either of those views.

```console runnable
$ psql -tA -F'|' -c "select wait_event_type, wait_event from pg_stat_activity where backend_type = 'autovacuum worker'"
Timeout|VacuumDelay
```

The worker is asleep. It is not waiting for a lock, it is not reading the disk, and it is not competing with anybody: it has spent its allowance of work for this moment and is serving the delay that was configured for it. A worker found in that state is a worker that is being throttled, and the answer is the cost settings rather than anything about the table or the query load.

A worker can be stopped like any other backend, and the usual reason is that it is holding something up at a bad time.

```console runnable
$ psql -tAc "select pg_cancel_backend(pid) from pg_stat_activity where backend_type = 'autovacuum worker'"
t
```

```console runnable
$ psql -q -c "alter table av_w set (autovacuum_enabled = off)"
$ psql -tAc "select count(*) from pg_stat_activity where backend_type = 'autovacuum worker'"
0
```

Cancelling one is safe and almost always pointless. The table is still over its threshold, so the daemon will send another worker at the next wake-up, and the work that was done is not lost but the pages not yet reached will be scanned again. Turning the table's autovacuum off, as the line above does, is what actually stops it coming back - and is a decision to do the vacuuming another way rather than not at all.

What never goes away is the launcher.

```console runnable
$ psql -tAc "select count(*) from pg_stat_activity where backend_type = 'autovacuum launcher'"
1
```

One process, always there while the feature is on, whose whole job is to wake up on the naptime, look at the counters and start workers.

## The budget a worker works to

```console runnable
$ psql -tA -F'|' -c "select name, setting, unit from pg_settings where name in ('vacuum_cost_delay', 'vacuum_cost_limit', 'vacuum_cost_page_hit', 'vacuum_cost_page_miss', 'vacuum_cost_page_dirty', 'autovacuum_vacuum_cost_delay', 'autovacuum_vacuum_cost_limit') order by name"
autovacuum_vacuum_cost_delay|2|ms
autovacuum_vacuum_cost_limit|-1|
vacuum_cost_delay|0|ms
vacuum_cost_limit|200|
vacuum_cost_page_dirty|20|
vacuum_cost_page_hit|1|
vacuum_cost_page_miss|2|
```

The mechanism is a tally. A page already in memory costs one, a page that has to be read costs two, a page the vacuum dirties costs twenty, and when the running total passes the limit the worker sleeps for the delay and resets the tally. The default pairing of two hundred and two milliseconds works out to a few megabytes a second of dirtied pages, which is deliberately gentle and is why a large table's autovacuum can take hours on hardware that would have vacuumed it in minutes.

Two things about that table are easy to misread. The delay for a hand-typed vacuum is zero, so the throttle applies only to the daemon unless you ask for it. And the daemon's limit of minus one does not mean no limit; it means use the other one, two hundred, and that budget is then shared out between however many workers are running, so three workers do not do three times the work.

The last setting worth knowing is the one that writes a line to the server log for every autovacuum that takes longer than a given time.

```console runnable
$ psql -tAc "show log_autovacuum_min_duration"
10min
```

Ten minutes by default, so the log already contains a line for every autovacuum that took unreasonably long, and setting it to zero logs every one of them - which on a server with thousands of tables is a great deal of logging and the fastest way to find out what the daemon has actually been doing all night.

## The switch this module has been using

```console runnable
$ psql -q -c "create table av_d (id int) with (autovacuum_enabled = off)"
$ psql -tAc "select reloptions from pg_class where relname = 'av_d'"
{autovacuum_enabled=off}
```

```console runnable
$ psql -tA -F'|' -c "select count(*) as tables_with_it_off from pg_class where relkind = 'r' and reloptions::text like '%autovacuum_enabled=off%' and relname like 'av\_%'"
2
```

That is the parameter every table in this module was created with, and the honest reason is that a lesson measuring dead rows cannot have a daemon removing them halfway through. Outside a lesson there are two defensible reasons to set it - a table that is loaded, read and dropped within minutes, and a table whose vacuuming is done on a schedule by something else - and one indefensible one, which is that autovacuum was blamed for a performance problem and switched off. Switching it off does not reduce the work; it saves it up, and the saving-up ends either in a table that is mostly dead versions or in the emergency the next lesson is about, which ignores this setting entirely because it has to.

## MySQL has a thread for it and nothing to tune per table

InnoDB's old versions live in the undo log rather than on the page, so the equivalent background job is not a vacuum but a purge: deleting undo records nobody can still need. It runs in its own threads, with no daemon to schedule and nothing to set per table.

```console runnable
$ mysql learner -N -B -e "select @@innodb_purge_threads, @@innodb_purge_batch_size, @@innodb_max_purge_lag, @@innodb_max_purge_lag_delay"
1	300	0	0
```

One thread, three hundred undo pages a batch, and a lag limit of zero meaning the engine will never slow down incoming writes to let the purge catch up. That last pair is the only real tuning here, and it is the opposite shape to the Postgres settings: instead of throttling the cleanup to protect the application, it throttles the application to protect the cleanup.

The thing to watch is the length of the list waiting to be purged, and it grows for exactly the reason a Postgres horizon stops moving.

```console runnable
$ mysql learner -N -B -e "drop table if exists av_m" 2>/dev/null; mysql learner -N -B -e "set cte_max_recursion_depth = 100000; create table av_m (id int primary key, n int); insert into av_m with recursive s as (select 1 as i union all select i + 1 from s where i < 20000) select i, i from s; select count(*) from av_m"
20000
```

```console runnable
$ ( mysql learner -e "start transaction with consistent snapshot; select sleep(6); commit" > /dev/null 2>&1 ) & sleep 1; mysql learner -N -B -e "delete from av_m where id % 2 = 0"; mysql learner -N -B -e "select count > 0 as waiting_to_be_purged from information_schema.innodb_metrics where name = 'trx_rseg_history_len'"; wait
1
```

```console runnable
$ mysql learner -N -B -e "select count(*) as rows_left from av_m"
10000
```

Ten thousand rows deleted while one session held a snapshot, and the undo records for them are on the history list because that session might still have read them. The number itself is not a problem - it is never zero on a busy server - and a number that climbs for hours is the same diagnosis as a Postgres horizon that will not move, reached through a different mechanism and read from a different place.

The statistics half does have an automatic form, which the previous lesson met.

```console runnable
$ mysql learner -N -B -e "select @@innodb_stats_auto_recalc"
1
```

A table that changes by more than a tenth gets its row counts re-sampled without being asked, which is the same idea as the analyze threshold and is the one piece of this lesson that transfers.

## SQLite has nothing to run

```console runnable
$ sqlite3 av.db "create table t (id integer primary key, n int); insert into t select value, value from generate_series(1, 1000); delete from t where id % 2 = 0; pragma page_count; pragma freelist_count;"
5
1
```

```console runnable
$ sqlite3 av.db "pragma auto_vacuum"
0
```

Five hundred rows deleted, one free page on the list, and nothing anywhere that will ever come and do anything about it. There is no daemon, no thread and no process: the library runs inside the application and only when the application calls it. The free page will be reused by the next insert, the file will not shrink unless something runs the rewrite, and the nearest thing to autovacuum is the incremental setting from two lessons ago combined with an application that remembers to call it.

## What to take from this

The decision is arithmetic, and you can do it yourself: a threshold plus a fraction of the stored row count, against a counter in the statistics view. When a table is bloated and the daemon has not touched it, that arithmetic is the first thing to work out, because the answer is usually that the line is exactly where it was configured to be and the table is simply under it.

The three fixes, in the order they are usually needed, are to lower the fraction for that table, to raise the budget so that workers get through more in a night, and to add workers so that more tables are visited at once. The fix that is never right is turning it off.

```quiz
id: av-the-arithmetic
question: "A table has 10,000 rows by its stored estimate, with the default settings. How many dead rows before autovacuum considers it?"
options:
  - text: 2,050 - the threshold of 50 plus a fifth of the row count
    correct: true
  - text: 50, the threshold, regardless of size
    correct: false
  - text: 2,000 - a fifth of the row count
    correct: false
  - text: 1,050 - the threshold plus a tenth
    correct: false
explain: "The rule is a fixed threshold plus a scale factor times the stored row count, and the scale factor for vacuuming is 0.2. The tenth belongs to the analyze rule, which has its own threshold and fires earlier."
```

```quiz
id: av-which-counter
question: "Which number does autovacuum compare against the vacuum threshold?"
options:
  - text: n_dead_tup from the statistics view, a running estimate flushed from each backend
    correct: true
  - text: The dead row count from an exact measurement of the pages
    correct: false
  - text: reltuples minus the live row count
    correct: false
  - text: The number of updates and deletes since the last vacuum, counted exactly
    correct: false
explain: "It uses the collector's estimate, which is accumulated per backend and flushed on a timer. That is why the counter can briefly disagree with itself, and why an exact page-by-page measurement is not what the decision is based on."
```

```quiz
id: av-mod-since-analyze
question: "A table was inserted into and then analyzed in quick succession, and n_mod_since_analyze still shows the inserts. Why?"
options:
  - text: The analyze reported its reset before the insert's pending counts had been flushed
    correct: true
  - text: ANALYZE does not reset that counter
    correct: false
  - text: The insert was in an uncommitted transaction
    correct: false
  - text: The counter includes rows modified by autovacuum
    correct: false
explain: "Statistics are accumulated in the backend and flushed to shared memory on a timer rather than written by each statement. A reset can be overtaken by counts that were already pending, and the next analyze corrects it."
```

```quiz
id: av-reloptions-reset
question: "After ALTER TABLE ... RESET of its autovacuum parameters, what does pg_class.reloptions hold for that table?"
options:
  - text: Nothing at all, which is how the table is known to be following the server settings
    correct: true
  - text: The server's current default values, written out explicitly
    correct: false
  - text: The previous values, marked as inactive
    correct: false
  - text: An empty array, which is different from nothing
    correct: false
explain: "Storage parameters are overrides, so the absence of an entry is what means follow the server. A monitoring query looking for tuned tables therefore looks for that column being non-null rather than comparing values."
```

```quiz
id: av-insert-only
question: "A table is only ever inserted into. Why does autovacuum visit it at all?"
options:
  - text: There is a separate rule counting inserts, so pages get marked in the visibility map and frozen gradually
    correct: true
  - text: It does not; an insert-only table is never autovacuumed
    correct: false
  - text: Inserts create dead rows in the index that have to be removed
    correct: false
  - text: Only the analyze side visits it, not the vacuum side
    correct: false
explain: "The insert rule exists precisely because the dead-row rule can never fire on such a table. Before it existed, an insert-only table got no visibility map maintenance and no gradual freezing, and paid for both at once much later."
```

```quiz
id: av-vacuum-delay
question: "An autovacuum worker shows wait_event_type Timeout and wait_event VacuumDelay. What is happening?"
options:
  - text: It has spent its cost allowance and is sleeping before continuing
    correct: true
  - text: It is waiting for a lock on the table
    correct: false
  - text: It is waiting for a long-running transaction to end
    correct: false
  - text: It has stalled and should be cancelled
    correct: false
explain: "That wait event is the cost-based delay doing its job. It means the worker is being throttled by configuration, so the lever is the cost limit or the delay, not anything about the table, the query load or the locks."
```

```quiz
id: av-cancel-a-worker
question: "An autovacuum worker is cancelled. What happens next?"
options:
  - text: The table is still over its threshold, so a new worker arrives at a later wake-up
    correct: true
  - text: The table is skipped until it crosses the threshold again
    correct: false
  - text: Autovacuum is disabled for that table until it is re-enabled
    correct: false
  - text: The launcher exits and has to be restarted
    correct: false
explain: "Cancelling is safe and usually pointless, because nothing about the decision has changed. The work already done is kept, but the pages not yet reached are scanned again by the next worker."
```

```quiz
id: av-cost-limit-minus-one
question: "autovacuum_vacuum_cost_limit is -1. What does that mean?"
options:
  - text: Use vacuum_cost_limit, and share that budget among all running workers
    correct: true
  - text: No limit, so workers run at full speed
    correct: false
  - text: The limit is computed from the number of workers
    correct: false
  - text: Cost accounting is disabled for autovacuum
    correct: false
explain: "Minus one means defer to the general setting, which is 200. The shared part matters: the budget is divided between the running workers, so adding workers spreads the same allowance more thinly rather than multiplying it."
```

```quiz
id: av-mysql-purge
question: "What is the InnoDB equivalent of autovacuum, and what is tunable about it?"
options:
  - text: Background purge threads, with a batch size and a lag limit, and nothing per table
    correct: true
  - text: A daemon with per-table thresholds, the same as Postgres
    correct: false
  - text: OPTIMIZE TABLE, run on a schedule
    correct: false
  - text: Nothing - InnoDB has no background cleanup
    correct: false
explain: "Old versions live in the undo log, so the job is purging undo records rather than vacuuming pages. The lag setting is the interesting one because it throttles the application to let the purge catch up, which is the opposite of what the Postgres cost settings do."
```

```mistakes
- mistake: Turning autovacuum off because it was blamed for a slowdown.
  fix: It does not reduce the work, it saves it up. The result is a table that is mostly dead versions, or the wraparound emergency, which ignores the setting entirely. Throttle it or tune the thresholds instead.
- mistake: Expecting a table to be autovacuumed as soon as it has dead rows.
  fix: The line is a threshold plus a fifth of the row count. Work the number out for the table before concluding the daemon is broken, because the usual answer is that the table has not crossed it.
- mistake: Leaving the default scale factor on a very large table.
  fix: A fifth of a huge table is an enormous amount of bloat to accumulate first. The new maximum threshold bounds it at a hundred million dead rows, which is a cap rather than a reason not to lower the fraction for that table.
- mistake: Reading pg_class.reloptions as the table's effective settings.
  fix: It holds overrides only, and is null for a table following the server. The effective value is the override if there is one and the server setting otherwise.
- mistake: Assuming an insert-only table never needs vacuuming.
  fix: It needs its visibility map maintained and its rows frozen gradually, which is why there is a second rule counting inserts. Without those two things it loses index-only scans and pays for the freezing all at once.
- mistake: Adding autovacuum workers to make vacuuming faster.
  fix: The cost budget is shared between workers, so more workers visit more tables at once without doing more total work per second. Raising the budget is what makes each one faster.
- mistake: Diagnosing a slow autovacuum from the progress view alone.
  fix: Check the wait event too. A worker sleeping on the vacuum delay is being throttled by configuration, and no amount of attention to the table will change that.
- mistake: Cancelling an autovacuum worker and considering the matter closed.
  fix: The threshold is still crossed, so another worker comes at the next wake-up. Only turning it off for that table, or vacuuming it another way, changes the outcome.
- mistake: Setting log_autovacuum_min_duration to zero on a busy server and leaving it there.
  fix: Every autovacuum of every table then writes a line. It is the right way to find out what the daemon did last night, and the wrong thing to leave on afterwards.
- mistake: Looking for per-table autovacuum settings on MySQL.
  fix: There are none. The purge threads are server-wide, and the number to watch is the history list length, which grows for the same reason a Postgres horizon stops moving.
```

## Practice

Three tasks. The first does the arithmetic, the second catches a worker and stops it, and the third proves the rule that fires on a table nothing was deleted from.

```task
id: xa-when-will-it-run
title: Work out when it will run
goal: |
  Work in `/home/learner/lab/av-lab/one`. The table `av_x (id int primary key, n int)` holds twenty
  thousand rows and has been analyzed, and autovacuum is turned off for it so that nothing moves while
  you work.

  Record the table's stored row count, the dead row count that would make a vacuum due and the
  modification count that would make an analyze due, separated by pipes, using the server settings
  rather than numbers typed in by hand.

  Then update three thousand rows by id and record the two live counters and whether each of the two
  jobs is due, separated by pipes.

  Then set the table's own vacuum threshold to a hundred and its own scale factor to zero, and record
  the new line and whether a vacuum is due now.

  Finally record what the catalog holds as the table's storage parameters, then reset the two you set
  and record whether it is following the server settings again, one per line.

  Write four files:

  - `lines.txt`: one line, the row count and the two thresholds.
  - `due.txt`: one line, the two counters and the two verdicts.
  - `tuned.txt`: one line, the new vacuum line and the verdict.
  - `options.txt`: two lines, the parameters and then the state after resetting them.
folder: /home/learner/lab/av-lab/one
setup: |
  mkdir -p /home/learner/lab/av-lab/one
  rm -f /home/learner/lab/av-lab/one/*.txt
  psql -q -c "drop table if exists av_x" 2>/dev/null
  psql -q -c "create table av_x (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into av_x select g, g from generate_series(1, 20000) g"
  psql -q -c "analyze av_x"
hints:
  - 'The server settings are readable as text with the function that takes a setting name, and have to be cast before arithmetic.'
  - 'The two counters are columns of the per-table statistics view, and the stored row count is a column of the catalog table with one row per relation.'
  - 'Resetting a storage parameter leaves the column holding nothing rather than holding a default.'
checks:
  - name: The two lines, from the settings rather than from memory
    run: cd /home/learner/lab/av-lab/one && test -s lines.txt && cat lines.txt
    expect: |
      20000|4050|2050
  - name: Three thousand updates, and only one of the two jobs due
    run: cd /home/learner/lab/av-lab/one && test -s due.txt && cat due.txt
    expect: |
      3000|3000|f|t
  - name: The table's own numbers put the line somewhere else
    run: cd /home/learner/lab/av-lab/one && test -s tuned.txt && cat tuned.txt
    expect: |
      100|t
  - name: Set, then back to the server settings
    run: cd /home/learner/lab/av-lab/one && test -s options.txt && cat options.txt
    expect: |
      {autovacuum_enabled=off,autovacuum_vacuum_threshold=100,autovacuum_vacuum_scale_factor=0}
      t
solution: |
  cd /home/learner/lab/av-lab/one
  psql -tA -F '|' -c "select reltuples::bigint, current_setting('autovacuum_vacuum_threshold')::int + current_setting('autovacuum_vacuum_scale_factor')::float * reltuples, current_setting('autovacuum_analyze_threshold')::int + current_setting('autovacuum_analyze_scale_factor')::float * reltuples from pg_class where relname = 'av_x'" > lines.txt
  psql -q -c "update av_x set n = n + 1 where id <= 3000"
  psql -tA -F '|' -c "select n_dead_tup, n_mod_since_analyze, n_dead_tup > 4050, n_mod_since_analyze > 2050 from pg_stat_all_tables where relname = 'av_x'" > due.txt
  psql -q -c "alter table av_x set (autovacuum_vacuum_threshold = 100, autovacuum_vacuum_scale_factor = 0)"
  psql -tA -F '|' -c "select 100 + 0 * reltuples, s.n_dead_tup > 100 from pg_class c join pg_stat_all_tables s on s.relid = c.oid where c.relname = 'av_x'" > tuned.txt
  psql -tAc "select reloptions from pg_class where relname = 'av_x'" > options.txt
  psql -q -c "alter table av_x reset (autovacuum_vacuum_threshold, autovacuum_vacuum_scale_factor)"
  psql -tAc "select reloptions::text = '{autovacuum_enabled=off}' from pg_class where relname = 'av_x'" >> options.txt
  cat lines.txt due.txt tuned.txt options.txt
```

```task
id: xa-catch-it-in-the-act
title: Catch a worker and stop it
goal: |
  Work in `/home/learner/lab/av-lab/two`. The table `av_y (id int primary key, s text)` holds a hundred
  thousand rows of a hundred copies of the letter x, with autovacuum turned off for it.

  Update every row so that the table is full of dead versions, then turn autovacuum on for that table
  with a vacuum threshold of a hundred, a scale factor of zero and the largest cost delay the parameter
  accepts, which is a hundred milliseconds.

  Wait for a worker to appear, polling rather than sleeping a fixed time, and give up after a hundred
  and fifty seconds. Then, while it is still working, record its backend type, state and query from the
  activity view separated by pipes, record its wait event type and wait event the same way, and record
  the table and phase from the vacuum progress view.

  Finally cancel it, turn autovacuum off for the table again, and record what the cancel call returned
  and how many workers are left, separated by a pipe.

  Write four files:

  - `worker.txt`: one line, the three columns from the activity view.
  - `waiting.txt`: one line, the two wait columns.
  - `progress.txt`: one line, the table and phase.
  - `gone.txt`: one line, the cancel result and the worker count.
folder: /home/learner/lab/av-lab/two
setup: |
  mkdir -p /home/learner/lab/av-lab/two
  rm -f /home/learner/lab/av-lab/two/*.txt
  psql -q -c "drop table if exists av_y" 2>/dev/null
  psql -q -c "create table av_y (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into av_y select g, repeat('x', 100) from generate_series(1, 100000) g"
hints:
  - 'A worker is an ordinary backend in the activity view, found by its backend type rather than by its query.'
  - 'The cost delay is a storage parameter like the thresholds, set in the same parentheses.'
  - 'A poll loop that gives up needs a counter as well as a condition, and the condition is a count from the activity view.'
checks:
  - name: The worker describes itself in the query column
    run: cd /home/learner/lab/av-lab/two && test -s worker.txt && cat worker.txt
    expect: |
      autovacuum worker|active|autovacuum: VACUUM ANALYZE public.av_y
  - name: It is asleep on the cost delay
    run: cd /home/learner/lab/av-lab/two && test -s waiting.txt && cat waiting.txt
    expect: |
      Timeout|VacuumDelay
  - name: The progress view knows which table and which phase
    run: cd /home/learner/lab/av-lab/two && test -s progress.txt && cat progress.txt
    expect: |
      av_y|scanning heap
  - name: Cancelled, and none left
    run: cd /home/learner/lab/av-lab/two && test -s gone.txt && cat gone.txt
    expect: |
      t|0
solution: |
  cd /home/learner/lab/av-lab/two
  psql -q -c "update av_y set s = s"
  psql -q -c "alter table av_y set (autovacuum_enabled = on, autovacuum_vacuum_threshold = 100, autovacuum_vacuum_scale_factor = 0, autovacuum_vacuum_cost_delay = 100)"
  I=0; until psql -tAc "select count(*) from pg_stat_activity where backend_type = 'autovacuum worker'" | grep -qx 1 || [ $I -ge 150 ]; do sleep 1; I=$((I + 1)); done
  psql -tA -F '|' -c "select backend_type, state, query from pg_stat_activity where backend_type = 'autovacuum worker'" > worker.txt
  psql -tA -F '|' -c "select wait_event_type, wait_event from pg_stat_activity where backend_type = 'autovacuum worker'" > waiting.txt
  psql -tA -F '|' -c "select relid::regclass::text, phase from pg_stat_progress_vacuum" > progress.txt
  C=$(psql -tAc "select pg_cancel_backend(pid) from pg_stat_activity where backend_type = 'autovacuum worker'")
  psql -q -c "alter table av_y set (autovacuum_enabled = off)"
  echo "$C|$(psql -tAc "select count(*) from pg_stat_activity where backend_type = 'autovacuum worker'")" > gone.txt
  cat worker.txt waiting.txt progress.txt gone.txt
```

```task
id: xa-the-table-nobody-deletes-from
title: The rule that fires on inserts
goal: |
  Work in `/home/learner/lab/av-lab/three`. Nothing exists yet.

  Create a table `av_z (id int primary key, n int)` whose storage parameters make it impossible for the
  dead-row rule to fire - a vacuum threshold of a million and a scale factor of zero - and which will be
  vacuumed after a hundred inserts, with an insert scale factor of zero.

  Insert eight hundred rows, then record the insert counter, the dead row count and the autovacuum
  count, separated by pipes, before anything has had a chance to happen.

  Then wait for the daemon, polling and giving up after a hundred and fifty seconds, and record whether
  the wait ended with the work done as the single word yes or no.

  Then record the insert counter again together with whether the first page is marked all-visible,
  separated by a pipe.

  Finally record the table's storage parameters as the catalog holds them.

  Write four files:

  - `fresh.txt`: one line, the three numbers before the visit.
  - `fired.txt`: one line, yes or no.
  - `after.txt`: one line, the insert counter and the map.
  - `options.txt`: one line, the storage parameters.
folder: /home/learner/lab/av-lab/three
setup: |
  mkdir -p /home/learner/lab/av-lab/three
  rm -f /home/learner/lab/av-lab/three/*.txt
  psql -q -c "drop table if exists av_z" 2>/dev/null
hints:
  - 'The insert counter is a column of the per-table statistics view whose name says since vacuum.'
  - 'The visibility map is readable with the function from two lessons ago, which takes a table and a page number.'
  - 'Storage parameters come out in the order they were given.'
checks:
  - name: Eight hundred inserts, no dead rows, nothing done yet
    run: cd /home/learner/lab/av-lab/three && test -s fresh.txt && cat fresh.txt
    expect: |
      800|0|0
  - name: The daemon came without being asked
    run: cd /home/learner/lab/av-lab/three && test -s fired.txt && cat fired.txt
    expect: |
      yes
  - name: Counter cleared and the page marked
    run: cd /home/learner/lab/av-lab/three && test -s after.txt && cat after.txt
    expect: |
      0|t
  - name: The parameters that made it happen
    run: cd /home/learner/lab/av-lab/three && test -s options.txt && cat options.txt
    expect: |
      {autovacuum_vacuum_threshold=1000000,autovacuum_vacuum_scale_factor=0,autovacuum_vacuum_insert_threshold=100,autovacuum_vacuum_insert_scale_factor=0}
solution: |
  cd /home/learner/lab/av-lab/three
  psql -q -c "create table av_z (id int primary key, n int) with (autovacuum_vacuum_threshold = 1000000, autovacuum_vacuum_scale_factor = 0, autovacuum_vacuum_insert_threshold = 100, autovacuum_vacuum_insert_scale_factor = 0)" -c "insert into av_z select g, g from generate_series(1, 800) g"
  psql -tA -F '|' -c "select n_ins_since_vacuum, n_dead_tup, autovacuum_count from pg_stat_all_tables where relname = 'av_z'" > fresh.txt
  I=0; until psql -tAc "select autovacuum_count from pg_stat_all_tables where relname = 'av_z'" | grep -qx 1 || [ $I -ge 150 ]; do sleep 1; I=$((I + 1)); done
  if [ $I -lt 150 ]; then echo yes > fired.txt; else echo no > fired.txt; fi
  psql -tA -F '|' -c "select n_ins_since_vacuum, (select all_visible from pg_visibility_map('av_z', 0)) from pg_stat_all_tables where relname = 'av_z'" > after.txt
  psql -tAc "select reloptions from pg_class where relname = 'av_z'" > options.txt
  cat fresh.txt fired.txt after.txt options.txt
```
