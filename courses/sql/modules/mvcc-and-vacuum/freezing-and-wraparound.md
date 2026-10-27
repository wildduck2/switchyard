---
id: freezing-and-wraparound
title: "Freezing and wraparound"
summary: "Three lessons have printed the word frozen without explaining it - a column in the catalog, a line in the vacuum report, a switch on the command. All three are about a counter that is thirty-two bits wide and goes round. This lesson reads the counter, shows what freezing writes into a row and what it leaves alone, and separates the two decisions every vacuum makes: which pages it visits, and what it freezes on the pages it visited. Those are different settings, and setting the wrong one to zero does almost nothing. Then the second counter nobody mentions until it appears in a warning, the three thresholds in the order they fire, the queries that say how close this server is, and the two engines where none of this exists."
minutes: 50
objectives:
  - Say how many ids the counter holds and how far apart two of them can be
  - Explain what freezing writes into a row and what it leaves unchanged
  - Read the frozen state out of a page as flag names and as two bits
  - State what the table horizon promises and why a row can hold an older id
  - Separate the setting that decides which pages are visited from the one that decides what is frozen
  - Show that a zero freeze minimum does nothing to pages the map lets a vacuum skip
  - Explain what a multixact is and show one being created and frozen away
  - Write the queries that say how close a table, a database and the server are to the limit
  - Describe the order the emergency arrives in and which switch it ignores
sources:
  - title: "PostgreSQL preventing transaction id wraparound failures"
    url: https://www.postgresql.org/docs/18/routine-vacuuming.html#VACUUM-FOR-WRAPAROUND
  - title: "PostgreSQL vacuum freeze settings"
    url: https://www.postgresql.org/docs/18/runtime-config-client.html#GUC-VACUUM-FREEZE-MIN-AGE
resources:
  - kind: reference
    title: "PostgreSQL pageinspect"
    url: https://www.postgresql.org/docs/18/pageinspect.html
  - kind: reference
    title: "PostgreSQL multixacts and wraparound"
    url: https://www.postgresql.org/docs/18/routine-vacuuming.html#VACUUM-FOR-MULTIXACT-WRAPAROUND
  - kind: reference
    title: "MySQL InnoDB undo logs"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-undo-logs.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Three lessons in this module have printed the word frozen and walked past it. The first lesson read a column called `relfrozenxid` out of the catalog. The second saw a visibility map with a second bit that only one form of vacuum sets. The third read a vacuum report with a line beginning `frozen:` and a switch called `freeze` on the command itself.

All three are about one number. Every transaction that writes gets an id, the ids come from a counter, and the counter is thirty-two bits wide. It goes round. This lesson is about what that costs, what freezing is, and why the single most common piece of advice about it - set the freeze minimum to zero - does almost nothing on the tables people say it for.

## The counter, and how far apart two ids can be

```console runnable
$ psql -tA -F'|' -c "select (2::bigint ^ 32)::bigint as ids_in_the_counter, (2::bigint ^ 31)::bigint - 1 as how_far_apart_two_can_be"
4294967296|2147483647
```

Four and a quarter billion ids in the counter, and two of them can be at most two point one billion apart. The second number is the one that matters, and it is half the first for a reason: ids are compared by age rather than by value, and with a counter that wraps around, age is a direction on a circle. Standing at any id, half the circle is behind you and half is in front. An id more than two point one billion behind the present is not old, it is in the future, and a row whose writer looks like it is in the future is a row nobody can see.

That is the failure the whole lesson is about. It is not that the counter runs out of numbers. It is that if the present ever gets more than two point one billion ids ahead of an id still written in a row, that row silently changes meaning.

```console runnable
$ psql -tA -F'|' -c "select pg_current_xact_id()::text::bigint > 0 as the_counter_has_a_value, age(pg_current_xact_id()::text::xid) as distance_from_itself"
t|0
```

Two functions from the first lesson of this module, used on themselves. `pg_current_xact_id` assigns an id to the current transaction and returns it, in a type that is sixty-four bits wide and does not wrap, which is why it has to go through text before it can be compared with a plain number or cut down to the thirty-two bit type that ages. `age` is the distance from the present back to an id, so the age of an id issued a moment ago is zero. Everything below is that distance, measured against one thing or another.

## What freezing writes, and what it leaves alone

A folder to keep the files in, and a table to work on with the module's usual switch so that nothing arrives on its own:

```console runnable
$ mkdir -p /home/learner/lab/fz-lab && cd /home/learner/lab/fz-lab && pwd
/home/learner/lab/fz-lab
```

```console runnable
$ psql -q -c "create table fz_f (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into fz_f select g, g from generate_series(1, 100) g"
```

```console runnable
$ psql -tA -F'|' -c "select age(relfrozenxid) < 5 as horizon_is_the_present, mxid_age(relminmxid) = 0 as no_multixacts_yet from pg_class where relname = 'fz_f'"
t|t
```

Two columns the catalog keeps for every table. The first is the table's horizon: a promise that no row in this table holds an id older than that one in a position where it would have to be looked up. A table created a moment ago gets the present as its horizon, so its age is nearly zero. The second is the same idea for the other counter, which gets its own section further down.

```console runnable
$ psql -tA -F'|' -c "select relkind, relfrozenxid = 0 as no_horizon_of_its_own from pg_class where relname in ('fz_f', 'fz_f_pkey') order by relkind"
i|t
r|f
```

The index has a zero there, and zero is not an id. Indexes hold no row versions, so they have nothing to freeze and no horizon to report. This is worth noticing now because every query people write to find the oldest thing in a database sorts by this column, and without a filter on what kind of relation each row is, the answer comes back full of indexes with an apparently infinite age.

Now the row itself, read from the raw page with the extension from the first lesson. The stored id goes into a file first, because its value is different on every run and the point is whether it changes:

```console runnable
$ psql -q -tA -c "drop extension if exists pageinspect cascade" -c "create extension pageinspect" -c "select extname from pg_extension where extname = 'pageinspect'" 2>/dev/null
pageinspect
```

```console runnable
$ psql -tAc "select t_xmin from heap_page_items(get_raw_page('fz_f', 0)) limit 1" > xmin.txt
```

```console runnable
$ psql -tA -F'|' -c "select (t_infomask & 768) = 768 as frozen, t_infomask & 768 as the_two_bits from heap_page_items(get_raw_page('fz_f', 0)) limit 1"
f|0
```

```console runnable
$ psql -tAc "select (heap_tuple_infomask_flags(t_infomask, t_infomask2)).raw_flags from heap_page_items(get_raw_page('fz_f', 0)) limit 1"
{HEAP_XMAX_INVALID}
```

The same flag word the previous lessons read as numbers, this time handed to a function that names the bits. One flag is set: nothing has superseded this row. Nothing yet says anything about its writer.

```console runnable
$ psql -tA -F'|' -c "select all_visible, all_frozen from pg_visibility_map('fz_f', 0)"
f|f
```

```console runnable
$ psql -q -c "vacuum freeze fz_f"
```

```console runnable
$ psql -tA -F'|' -c "select (t_infomask & 768) = 768 as frozen, t_xmin = $(cat xmin.txt) as xmin_unchanged from heap_page_items(get_raw_page('fz_f', 0)) limit 1"
t|t
```

Both bits are now set, and the id in the row is the same number it was before. That is the whole mechanism. Freezing does not write a special value into the row and does not rewrite the id; it sets two bits that together mean do not look this id up, this row is visible to everybody.

```console runnable
$ psql -tAc "select (heap_tuple_infomask_flags(t_infomask, t_infomask2)).raw_flags from heap_page_items(get_raw_page('fz_f', 0)) limit 1"
{HEAP_XMIN_COMMITTED,HEAP_XMIN_INVALID,HEAP_XMAX_INVALID}
```

Named, the pair looks like a mistake: the writer committed, and the writer is invalid. Read separately they contradict each other, which is exactly why the combination was free to be given a third meaning. Committed and invalid at once is the frozen state, and the two bits are the two hundred and fifty-six and five hundred and twelve the second lesson met as a hint bit and a number nobody explained.

```console runnable
$ psql -tA -F'|' -c "select all_visible, all_frozen from pg_visibility_map('fz_f', 0)"
t|t
```

```console runnable
$ psql -tAc "select age(relfrozenxid) < 5 as horizon_is_the_present from pg_class where relname = 'fz_f'"
t
```

The page is marked on both bits of the map, and the table's horizon has moved up to the present, because after that vacuum there is no row left in the table whose id anybody needs.

```console runnable
$ psql -tAc "select age(f.xmin) >= age(c.relfrozenxid) as row_looks_older_than_the_table from fz_f f, pg_class c where c.relname = 'fz_f' limit 1"
t
```

A row in the table holds an id at least as old as the horizon that claims nothing older is in there. If the horizon were a statement about the numbers stored on the pages, that would be a contradiction. It is a statement about which of those numbers still has to be resolved, and the answer for a frozen row is none of them. This is also why `select xmin` keeps returning the original id on a frozen row, and why a query that decides whether a row is frozen by looking at that column gets the wrong answer every time.

## The age of a table moves with the server, not with the table

A procedure that does nothing but consume ids, one per transaction, which is the cheapest way to make a quiet server look busy:

```console runnable
$ psql -q -c 'create or replace procedure burn(n int) language plpgsql as $$ begin for i in 1..n loop perform pg_current_xact_id(); commit; end loop; end $$'
```

```console runnable
$ psql -q -c "create table fz_g (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into fz_g select g, g from generate_series(1, 1000) g"
```

```console runnable
$ psql -tAc "select age(relfrozenxid) from pg_class where relname = 'fz_g'" > age1.txt
```

```console runnable
$ psql -q -c "call burn(10000)"
```

```console runnable
$ psql -tAc "select age(relfrozenxid) from pg_class where relname = 'fz_g'" > age2.txt
```

```console runnable
$ echo "the age of a table nobody touched grew by at least ten thousand: $(( $(cat age2.txt) - $(cat age1.txt) >= 10000 ))"
the age of a table nobody touched grew by at least ten thousand: 1
```

Ten thousand transactions happened, none of them to this table, and the table aged by ten thousand. The age of a table is a distance from the present, so it grows at the rate the whole server issues ids, whatever the table is doing. A table that has not been written to since Tuesday is not safe, it is simply not the thing anybody is thinking about, and on a server doing ten thousand write transactions a second that distance grows by a billion in a day and a half.

That is also why the age is not a measure of how long ago a table was vacuumed. It goes up when other people work.

## Three ages, and three thresholds

```console runnable
$ psql -tA -F'|' -c "select name, setting, unit from pg_settings where name like '%freeze%' and name not like '%multixact%' order by name"
autovacuum_freeze_max_age|200000000|
vacuum_freeze_min_age|50000000|
vacuum_freeze_table_age|150000000|
vacuum_max_eager_freeze_failure_rate|0.03|
```

Four settings, no units, and three of them are ages in the sense the last section measured. In the order they fire:

- `vacuum_freeze_min_age` at fifty million decides what gets frozen on a page a vacuum has decided to visit. A row whose writer is younger than this is left alone, on the reasonable grounds that it may be about to be updated anyway and freezing it would be work done twice.
- `vacuum_freeze_table_age` at a hundred and fifty million decides whether a vacuum visits every page instead of the ones the map says are worth visiting. A vacuum that does this is called aggressive in the output, and it is the only way the table's horizon can move up past rows nobody has touched.
- `autovacuum_freeze_max_age` at two hundred million is the point where the daemon stops waiting to be asked. A table older than this gets an autovacuum whether anything was written to it or not, and the documentation is explicit that this one ignores the per-table switch every table in this module was created with.

The fourth belongs to a feature newer than most of the advice about these settings, and appears in the vacuum report rather than in any decision you make by hand; it is the subject of its own paragraph two sections down.

The other counter has its own set, with the same shape and larger numbers:

```console runnable
$ psql -tA -F'|' -c "select name, setting from pg_settings where name in ('vacuum_failsafe_age', 'vacuum_multixact_freeze_min_age', 'vacuum_multixact_freeze_table_age', 'autovacuum_multixact_freeze_max_age', 'vacuum_multixact_failsafe_age') order by name"
autovacuum_multixact_freeze_max_age|400000000
vacuum_failsafe_age|1600000000
vacuum_multixact_failsafe_age|1600000000
vacuum_multixact_freeze_min_age|5000000
vacuum_multixact_freeze_table_age|150000000
```

Three of those mirror the three above for multixacts, which get their own section. The two at one point six billion are the point where the server stops being polite about any of this, and they are the subject of the last section.

One thing to know before setting any of them from a blog post:

```console runnable
$ psql -c "set vacuum_freeze_min_age = 2000000000" 2>&1 | head -1
ERROR:  2000000000 is outside the valid range for parameter "vacuum_freeze_min_age" (0 .. 1000000000)
```

The freeze minimum cannot be set above a billion, which is the kind of detail worth seeing once, because the error names the range and saves reading the documentation for the other seven.

## Which pages get visited, and what gets frozen on them

Every vacuum makes two decisions, and they are controlled by different settings. Mixing them up is the single most common mistake in this area, so they are worth separating on a table small enough to see all of.

```console runnable
$ psql -q -c "create table fz_d (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into fz_d select g, g from generate_series(1, 1000) g"
```

```console runnable
$ psql -c "vacuum (verbose) fz_d" 2>&1 | grep -E "^INFO:  (aggressively )?vacuuming|^frozen:"
INFO:  vacuuming "learner.public.fz_d"
frozen: 0 pages from table (0.00% of total) had 0 tuples frozen
```

```console runnable
$ psql -tAc "select all_frozen from pg_visibility_map('fz_d', 0)"
f
```

An ordinary vacuum. It read every page, because a table nobody has vacuumed has nothing in its map to skip, and it froze nothing, because the rows were written seconds ago and fifty million is a long way off. The report says so in the line this module has been printing without reading.

```console runnable
$ psql -c "set vacuum_freeze_min_age = 0" -c "vacuum (verbose) fz_d" 2>&1 | grep -E "^INFO:  (aggressively )?vacuuming|^frozen:"
INFO:  vacuuming "learner.public.fz_d"
frozen: 5 pages from table (100.00% of total) had 1000 tuples frozen
```

```console runnable
$ psql -tAc "select all_frozen from pg_visibility_map('fz_d', 0)"
t
```

The same command with the minimum at zero froze every row on every page, and the word on the first line did not change. The two settings go in separate `-c` flags for the reason the previous lesson gave: several statements in one flag run as one transaction, and vacuum cannot run inside one.

```console runnable
$ psql -q -c "create table fz_c (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into fz_c select g, g from generate_series(1, 1000) g" -c "vacuum fz_c"
```

```console runnable
$ psql -c "set vacuum_freeze_table_age = 0" -c "vacuum (verbose) fz_c" 2>&1 | grep -E "^INFO:  (aggressively )?vacuuming|^frozen:"
INFO:  aggressively vacuuming "learner.public.fz_c"
frozen: 0 pages from table (0.00% of total) had 0 tuples frozen
```

And the other setting at zero changed the word on the first line and froze nothing at all. Aggressive means it looked everywhere; it says nothing about what it did when it got there.

So: the table age decides where it goes, the minimum age decides what it freezes when it arrives. On a small table that has never been vacuumed the distinction is invisible, because the map is empty and an ordinary vacuum reads everything anyway. On a large table it is the difference between a command that works and one that quietly does nothing.

## Pages the map lets it skip

A table big enough that skipping matters. Four hundred thousand rows of a hundred bytes:

```console runnable
$ psql -q -c "create table fz_e (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into fz_e select g, repeat('x', 100) from generate_series(1, 400000) g"
```

```console runnable
$ psql -tAc "select pg_relation_size('fz_e') / 8192 as pages"
6897
```

```console runnable
$ psql -c "vacuum (verbose) fz_e" 2>&1 | grep -E "^pages:|^frozen:|^visibility map:" | head -3
pages: 0 removed, 6897 remain, 6897 scanned (100.00% of total), 0 eagerly scanned
frozen: 0 pages from table (0.00% of total) had 0 tuples frozen
visibility map: 6897 pages set all-visible, 0 pages set all-frozen (0 were all-visible)
```

The first vacuum read all six thousand eight hundred and ninety-seven pages, froze nothing, and marked every page on the first bit of the map and none on the second. That last line is the state everything below depends on: every page is known to hold only rows visible to everybody, and no page is known to need no further attention.

```console runnable
$ psql -tA -F'|' -c "select count(*) filter (where all_visible) as visible, count(*) filter (where all_frozen) as frozen from pg_visibility('fz_e')"
6897|0
```

```console runnable
$ psql -c "vacuum (verbose) fz_e" 2>&1 | grep -E "^pages:|^frozen:" | head -2
pages: 0 removed, 6897 remain, 1 scanned (0.01% of total), 0 eagerly scanned
frozen: 0 pages from table (0.00% of total) had 0 tuples frozen
```

A second ordinary vacuum read one page out of six thousand eight hundred and ninety-seven. That is the map earning its keep, and it is the behaviour the previous lesson praised. Now the advice everybody repeats:

```console runnable
$ psql -c "set vacuum_freeze_min_age = 0" -c "vacuum (verbose) fz_e" 2>&1 | grep -E "^pages:|^frozen:|^visibility map:" | head -3
pages: 0 removed, 6897 remain, 1 scanned (0.01% of total), 0 eagerly scanned
frozen: 1 pages from table (0.01% of total) had 32 tuples frozen
visibility map: 0 pages set all-visible, 1 pages set all-frozen (1 were all-visible)
```

```console runnable
$ psql -tA -F'|' -c "select count(*) filter (where all_visible) as visible, count(*) filter (where all_frozen) as frozen from pg_visibility('fz_e')"
6897|1
```

Freeze everything you can, and one page out of nearly seven thousand got frozen. The setting worked exactly as documented: on every page this vacuum visited, it froze every row it could. It visited one page, the last one, which is the only page in the table not marked all-visible because it is still being filled. The other six thousand eight hundred and ninety-six were skipped before the freeze minimum was ever consulted.

This is the practical half of the previous section. A freeze minimum of zero is not a way to freeze a table. It is a way to freeze the parts of a table a vacuum was going to look at anyway.

```console runnable
$ psql -c "vacuum (freeze, verbose) fz_e" 2>&1 | grep -E "^INFO:  (aggressively )?vacuuming|^pages:|^frozen:|^visibility map:" | head -4
INFO:  aggressively vacuuming "learner.public.fz_e"
pages: 0 removed, 6897 remain, 6897 scanned (100.00% of total), 0 eagerly scanned
frozen: 6896 pages from table (99.99% of total) had 399968 tuples frozen
visibility map: 0 pages set all-visible, 6896 pages set all-frozen (6896 were all-visible)
```

```console runnable
$ psql -tA -F'|' -c "select count(*) filter (where all_visible) as visible, count(*) filter (where all_frozen) as frozen from pg_visibility('fz_e')"
6897|6897
```

```console runnable
$ psql -tAc "select age(relfrozenxid) < 5 as the_whole_table_is_now from pg_class where relname = 'fz_e'"
t
```

The switch on the command is what actually does it, because it forces both decisions at once: visit every page, and freeze everything on it. The two numbers add up exactly - three hundred and ninety-nine thousand nine hundred and sixty-eight rows here plus the thirty-two frozen a moment ago on the last page is the whole table - and the horizon has moved up to the present, which is the only outcome any of this is really for.

```console runnable
$ psql -c "vacuum (verbose) fz_e" 2>&1 | grep -E "^pages:|^frozen:" | head -2
pages: 0 removed, 6897 remain, 1 scanned (0.01% of total), 0 eagerly scanned
frozen: 0 pages from table (0.00% of total) had 0 tuples frozen
```

And afterwards an ordinary vacuum is back to reading one page, with the whole table now on the second bit of the map, which means the next aggressive pass will also read almost nothing. That is the point of doing it: a frozen page never has to be read again for this reason.

```console runnable
$ psql -tAc "show vacuum_max_eager_freeze_failure_rate"
0.03
```

The field that read zero in every report above is the newest part of this machinery. Rather than leaving all-visible pages untouched until an aggressive pass arrives, a vacuum may visit a bounded number of them on the chance that their rows can be frozen now, and this setting is how much of that it is allowed to waste: if more than three per cent of the pages it tries turn out to have nothing freezable, it stops trying. In everything above the number is zero, which is the expected reading on a table whose rows are all far younger than the freeze minimum, since the whole-table scan proved there was nothing on any page to freeze. On a long-lived table it is the mechanism that spreads the freezing out instead of saving it all for one enormous aggressive vacuum.

## The other counter

A row can be locked by more than one transaction at once. One id in the row cannot name two, so the server allocates an id from a second counter that stands for a set of transactions, and puts that in the row instead, with a flag saying this is not a transaction id. Those are multixacts, and they have their own counter, their own wraparound and their own four settings.

The second lesson's two-session pattern makes one. A reader holds a share lock on a row, and a second session takes a share lock on the same row:

```console runnable
$ ( psql -q -c "begin isolation level repeatable read" -c "select n from fz_g where id = 1 for share" -c "select pg_sleep(6)" -c "commit" > /dev/null 2>&1 ) & until psql -tAc "select count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()" | grep -qx 1; do sleep 0.1; done; psql -q -tAc "select n from fz_g where id = 1 for share"; psql -tA -F'|' -c "select (t_infomask & 4096) = 4096 as xmax_is_a_multixact, t_xmax::text::bigint > 0 as it_has_one from heap_page_items(get_raw_page('fz_g', 0)) limit 1"; wait
1
t|t
```

The number in the row is not a transaction id any more, and the flag says so. Both readers are in a set somewhere, and the row points at the set.

```console runnable
$ psql -tAc "select mxid_age(relminmxid) > 0 as a_multixact_has_happened from pg_class where relname = 'fz_g'"
t
```

```console runnable
$ psql -q -c "vacuum freeze fz_g"
```

```console runnable
$ psql -tA -F'|' -c "select mxid_age(relminmxid) = 0 as back_to_nothing, age(relfrozenxid) < 5 as horizon_is_the_present from pg_class where relname = 'fz_g'"
t|t
```

The same vacuum freezes both counters away, which is why there is nothing extra to do and nothing extra to monitor in the ordinary case. It matters when a workload takes share locks on the same rows from many sessions - foreign keys do this, which is how most people meet it - because then the second counter can advance much faster than the first, and the warning that eventually arrives names a counter the reader has never heard of.

## How close is this server

Three questions, from one table up to the whole installation. The first is which table is holding its database back:

```console runnable
$ psql -tAc "select relname from pg_class where relname in ('fz_c', 'fz_d', 'fz_f', 'fz_g') order by age(relfrozenxid) desc limit 1"
fz_f
```

```console runnable
$ psql -tAc "select max(age(relfrozenxid)) - min(age(relfrozenxid)) > 9000 as the_gap_is_the_burn from pg_class where relname in ('fz_c', 'fz_d', 'fz_f', 'fz_g')"
t
```

The oldest of them is the one frozen before the ten thousand ids were burned, and the gap between oldest and youngest is that burn. In real use the name filter comes off and is replaced by a filter on the relation kind and the schema, for the reason the index showed earlier, and the answer is usually either a huge table the daemon is still working through or a small one somebody turned autovacuum off for.

```console runnable
$ psql -tA -F'|' -c "select age(datfrozenxid) < 1000000 as young, current_setting('autovacuum_freeze_max_age')::bigint - age(datfrozenxid) > 190000000 as before_the_daemon_insists, 2146483647 - age(datfrozenxid) > 2000000000 as before_it_refuses_writes from pg_database where datname = current_database()"
t|t|t
```

Each database carries the oldest horizon of anything in it, and the three columns are the three answers worth having: how old it is, how far it is from the age at which the daemon starts vacuuming tables nobody asked about, and how far it is from the age at which the server stops accepting work. On a healthy server the second number sits near its full value and does not trend. A monitoring check is these three expressions and nothing else.

```console runnable
$ psql -tA -F'|' -c "select max(age(datfrozenxid)) < 1000000 as every_database_is_young, count(*) filter (where not datallowconn) = 1 as one_nobody_may_connect_to from pg_database"
t|t
```

The limit is not per database. The counter is shared by the whole installation, so the age that matters is the maximum across every database in it, including the ones nobody logs into. The second column is the one that catches people: a stock installation has exactly one database that refuses connections, it is the template everything else is copied from, and because nothing can connect to it, nothing can vacuum it in the ordinary way. It is shipped frozen, and left alone it stays that way for ever; the trouble starts when somebody makes it connectable to change something and never freezes it again.

Finally, the per-table form of the daemon's threshold, which is how a table that must not be left to the general setting gets its own:

```console runnable
$ psql -q -c "alter table fz_d set (autovacuum_freeze_max_age = 100000)"
```

```console runnable
$ psql -tAc "select reloptions from pg_class where relname = 'fz_d'"
{autovacuum_enabled=off,autovacuum_freeze_max_age=100000}
```

```console runnable
$ psql -q -c "alter table fz_d reset (autovacuum_freeze_max_age)"
```

```console runnable
$ psql -tAc "select reloptions from pg_class where relname = 'fz_d'"
{autovacuum_enabled=off}
```

The same storage parameter mechanism the previous lesson used for thresholds, and the same behaviour on reset: the column goes back to holding only what is still set, rather than holding the defaults. Lowering it for one table is the usual way to make a large, rarely written table freeze in small pieces early rather than all at once later. Lowering it everywhere to a small number is not caution, it is a decision to run aggressive vacuums constantly.

## The emergency, and the order it arrives in

Nothing above can be demonstrated at the top end of the range without burning two billion ids, so the order is worth stating plainly. As the oldest horizon in the installation ages:

At two hundred million the daemon starts vacuuming tables on age alone. This is routine, it is the system working, and it is the one autovacuum that ignores the per-table switch, because a table whose owner has turned autovacuum off is exactly the table that gets into trouble.

At one point six billion the two failsafe settings fire. From there a vacuum stops being polite: it drops the cost delay the previous lesson measured, so it runs at full speed instead of a few megabytes a second, and it skips index cleanup, so it does the one job that matters and defers the rest. A vacuum behaving like this on a production server is a signal, not a setting to copy.

Past that the server begins warning, in the log and to clients, that the database must be vacuumed, and names it. If the distance is allowed to run out entirely, the server refuses to assign new ids rather than let a row change meaning: writes stop, reads do not, and the fix is still a vacuum of the database it named. Advice about stopping the server and starting it in single-user mode belongs to older versions and is worth recognising when you read it, but on anything modern the useful move is to find the horizon and the table holding it, which is the whole of the next lesson.

The reason this order is worth memorising is that every step of it is visible days or weeks in advance in the three columns of the query above, and every account of a server that stopped accepting writes is an account of nobody looking at them.

## MySQL has ids wide enough not to care

```console runnable
$ mysql learner -N -B -e "create table fz_m (id int primary key) engine = innodb"
```

```console runnable
$ mysql learner -N -B -e "select count(*) as settings_matching_freeze from performance_schema.global_variables where variable_name like '%freeze%'"
0
```

Not one setting on the server has that word in its name, and the reason is in the next answer:

```console runnable
$ mysql learner -N -B -e "start transaction; insert into fz_m values (1); select trx_id > 0 as it_has_an_id, trx_id < 281474976710656 as it_fits_in_48_bits from information_schema.innodb_trx where trx_mysql_thread_id = connection_id(); rollback"
1	1
```

InnoDB's transaction ids are forty-eight bits, which is two hundred and eighty-one trillion of them. At a million write transactions a second that counter lasts about nine years, and it does not wrap in the sense that matters here, so there is nothing to freeze and no horizon per table to monitor. The id in the row stays an id for ever.

```console runnable
$ mysql learner -N -B -e "select @@innodb_undo_log_truncate, @@innodb_max_undo_log_size, @@innodb_rollback_segments"
1	1073741824	128
```

What it has instead is the undo log from the first lesson of this module, and its own thing to watch: not an age, but a size. The equivalent of the query above is whether those segments are being truncated and whether the history list is draining, which the previous lesson looked at. A reader who moves between the two engines should expect the shape of the problem to move with them - unbounded growth either way, measured in ids on one and in bytes on the other.

## SQLite has no ids at all

```console runnable
$ sqlite3 fz.db "create table t (id integer primary key); insert into t values (1); select count(*) from t;"
1
```

```console runnable
$ sqlite3 fz.db "pragma data_version"
1
```

```console runnable
$ sqlite3 fz.db "pragma integrity_check"
ok
```

There is no transaction id in a SQLite row, because the second lesson of this module established there is nothing to choose between: one writer at a time, and no old versions kept. The only counter in the file is the one above, which says whether another connection has committed since this one last looked, and it has nothing to do with ages or visibility. Nothing in the file ever needs freezing, nothing ages, and the check that corresponds to all of this is the one that reports whether the pages are consistent.

## What to take from this

Freezing is two bits, not a rewrite. The id stays in the row, which is why reading `xmin` tells you nothing about whether a row is frozen and why the catalog's horizon is a promise about lookups rather than about stored values.

Every vacuum makes two decisions and they have separate settings. `vacuum_freeze_table_age` decides whether it looks at every page; `vacuum_freeze_min_age` decides what it freezes on the pages it looked at. Setting the second to zero on a large, mostly all-visible table freezes almost nothing, which is the result that sends people to the mailing lists. The command's own `freeze` switch forces both at once, and that is the one that moves a table's horizon.

Ages move with the server, not with the table, so a table nobody writes to is not safe. The three thresholds fire in a fixed order - the daemon at two hundred million, the failsafe at one point six billion, the refusal somewhere past that - and all three are visible weeks ahead in three expressions against one catalog table, across every database in the installation rather than the one you are connected to. Configuring any of this is in [[configuration]]; the views to watch it with are in [[monitoring]]; and what the counter and the flag bits are underneath is in [[transaction-internals]].

When a table will not freeze, the settings are almost never the cause. The next lesson is about what actually holds it.

```quiz
id: fw-why-half
question: The counter holds about four and a quarter billion ids, but the useful distance between two of them is about two point one billion. Why?
options:
  - text: Because ids are compared by age on a counter that wraps, so half the circle is behind the present and half is ahead, and an id too far behind looks like one in the future
    correct: true
  - text: Because the server reserves half the range for multixacts
  - text: Because the first bit of the id is used as a flag
  - text: Because ids are signed, so only the positive half can be used
explain: Comparison is modulo the counter size. Standing at any id, the ids within about two point one billion behind it are older and the rest are newer. An id that falls more than that behind the present stops reading as old and starts reading as being in the future, which makes the row holding it invisible.
```

```quiz
id: fw-what-freezing-writes
question: What does freezing a row write into the row?
options:
  - text: Two flag bits that together mean the writer need not be looked up, leaving the stored id unchanged
    correct: true
  - text: A reserved id of two in place of the writer's id
  - text: Nothing in the row; only the visibility map changes
  - text: A new copy of the row with the frozen flag set, leaving the old copy dead
explain: The output showed both bits set and the stored id identical to the value saved before the vacuum. Very old versions did overwrite the id with a reserved value, which is where the belief comes from, but a modern freeze is flag bits only.
```

```quiz
id: fw-the-two-bits
question: Named, a frozen row's flags include both committed and invalid for the same writer. Why is that not a bug?
options:
  - text: The two together are a combination that could never arise on its own, so it was free to be given a third meaning
    correct: true
  - text: The invalid flag refers to the superseding transaction, not the writer
  - text: One of the two is a stale hint bit left by an earlier reader
  - text: The flags are read in order, so the later one wins
explain: Separately the two contradict each other, which means no ordinary sequence of events sets both. That made the pair available as an encoding, and the pair is what frozen means.
```

```quiz
id: fw-which-setting
question: A vacuum reported that it scanned every page of a table. Which setting decided that?
options:
  - text: vacuum_freeze_table_age, which is also why the report called it aggressive
    correct: true
  - text: vacuum_freeze_min_age, because a lower minimum means more pages
  - text: autovacuum_freeze_max_age, which applies to hand-typed vacuums too
  - text: vacuum_max_eager_freeze_failure_rate, which sets the share of pages scanned
explain: The table age decides whether the map may be used to skip pages. When it decides not to, the first line of the report says aggressively vacuuming. The minimum age has no effect on which pages are visited.
```

```quiz
id: fw-min-zero
question: On a table of six thousand eight hundred and ninety-seven pages, all but one marked all-visible, a vacuum with the freeze minimum set to zero froze one page. Why?
options:
  - text: It skipped the all-visible pages before the minimum was consulted, and froze everything on the single page it did visit
    correct: true
  - text: The other pages were already frozen
  - text: A zero minimum is treated as the default, so nothing was frozen early
  - text: The failure rate setting stopped it after one page
explain: The minimum only applies to rows on pages the vacuum visits. The map let it skip everything but the page still being filled, so that is the only page the setting could act on. Freezing the whole table needs an aggressive pass.
```

```quiz
id: fw-the-horizon-claim
question: A frozen row holds an id older than its own table's relfrozenxid. What does that column actually promise?
options:
  - text: That no row in the table holds an id older than that one in a position where it still has to be resolved
    correct: true
  - text: That no number smaller than that appears anywhere in the table's pages
  - text: That the table was vacuumed at that id
  - text: That every row in the table was written after that id
explain: The horizon is about lookups, not about the numbers on the pages. A frozen row's id is still stored but no longer needs resolving, so it does not constrain the horizon. This is why deciding whether a row is frozen from the xmin column gives the wrong answer.
```

```quiz
id: fw-index-horizon
question: In the catalog, the table's index showed zero in relfrozenxid. What does that mean?
options:
  - text: Indexes hold no row versions, so they have no horizon, and a query looking for old relations must filter on the relation kind
    correct: true
  - text: The index has never been vacuumed
  - text: The index is entirely frozen
  - text: Zero is the oldest possible id, so the index is the oldest thing in the database
explain: Zero is not an id. Index entries carry no transaction ids, so there is nothing to freeze and nothing to promise. Sorting pg_class by the age of that column without filtering on relkind fills the answer with relations that have no horizon at all.
```

```quiz
id: fw-the-switch
question: A large table was created with autovacuum_enabled = off and has not been written to for months. What arrives anyway?
options:
  - text: An autovacuum once the table passes autovacuum_freeze_max_age, which is documented to ignore that switch
    correct: true
  - text: Nothing, until somebody vacuums it by hand
  - text: An ordinary autovacuum, as soon as the dead-row threshold is crossed
  - text: Nothing, because a table with no writes has no dead rows and nothing to freeze
explain: The per-table switch stops the thresholds from the previous lesson, not the age threshold. A table nobody writes to still ages at the rate of the whole server, and the vacuum that comes for age overrides the switch for exactly that reason.
```

```quiz
id: fw-other-engines
question: Why has MySQL no equivalent of any of this, and SQLite even less?
options:
  - text: InnoDB's transaction ids are forty-eight bits and do not wrap in practice, and SQLite keeps no old versions and puts no transaction id in a row at all
    correct: true
  - text: Both freeze rows automatically on commit
  - text: Both store the commit status in the row, so no lookup is ever needed
  - text: Both use a background thread that rewrites old ids before they wrap
explain: The problem comes from a narrow counter whose values are stored in rows. Widen the counter enough and freezing is unnecessary; remove old versions from the picture entirely and there is no id in the row to go stale. What MySQL has instead is an undo log to keep from growing, measured in bytes rather than ids.
```

```mistakes
- claim: Freezing rewrites the row's xmin to a reserved value, so a frozen row shows a different id.
  fix: It sets two flag bits and leaves the id alone. The id you see in xmin after a freeze is the id that wrote the row.
- claim: A row whose xmin is an old id has not been frozen.
  fix: The column says nothing about it. Read the two bits of the flag word, or the all-frozen bit of the page in the visibility map.
- claim: age(relfrozenxid) tells you how long it has been since the table was vacuumed.
  fix: It is a distance from the present on a server-wide counter, so it grows with everybody else's transactions. A table nobody has touched gets older every second.
- claim: Setting vacuum_freeze_min_age to zero will freeze a whole table.
  fix: It only applies to pages a vacuum visits, and on a large all-visible table that is almost none of them. Use the freeze switch on the command, which also forces every page to be visited.
- claim: An ordinary vacuum will eventually freeze everything if you run it often enough.
  fix: It skips all-visible pages, and freezing them requires an aggressive pass - either the table age threshold, the freeze switch, or the eager scanning that visits a bounded few of them each time.
- claim: VACUUM FREEZE and VACUUM FULL are much the same heavy thing.
  fix: They are unrelated. The freeze switch visits every page and freezes rows, taking the same lock as an ordinary vacuum. The full form rewrites the table into a new file and locks out readers.
- claim: Turning autovacuum off for a table means nothing will ever vacuum it.
  fix: It stops the dead-row and insert thresholds. The age threshold is documented to ignore the switch, and that is the vacuum that will arrive on exactly the table somebody turned it off for.
- claim: The oldest relation in the database is whatever sorts first by age(relfrozenxid) descending.
  fix: Filter on relkind and schema first. Indexes and other relations carry zero in that column, which sorts as the oldest possible thing and fills the answer with relations that have no horizon.
- claim: The age of the database you are connected to is what the limit applies to.
  fix: The counter belongs to the whole installation, so the figure that matters is the maximum age over every database in it, including templates nobody connects to.
- claim: Lowering autovacuum_freeze_max_age to a small number everywhere is a safe precaution.
  fix: It forces aggressive vacuums over and over on tables that did not need them. Lower it for a specific large table to spread its freezing out; leave the server default alone.
```

## Practice

Three tasks. The first reads a freeze out of a page, the second separates the two decisions on a table big enough for the difference to show, and the third answers how close a server is.

```task
id: xf-what-a-freeze-writes
title: Read a freeze out of the page
goal: |
  Work in `/home/learner/lab/fz-lab/one`. The table `fz_x (id int primary key, n int)` holds a
  thousand rows, autovacuum is off for it, and the page-inspection extension is installed.

  Before freezing anything, record two lines in `before.txt`: the named flags of the first tuple on
  page zero, and then the two visibility map bits for that page separated by a pipe.

  Then freeze the table, and record three lines in `after.txt`: the named flags of that tuple, the
  two map bits separated by a pipe, and whether the stored writer id is still the same number it was
  before the freeze.

  Finally record one line in `catalog.txt`: whether the table's own horizon is now the present, and
  whether its primary key index has no horizon of its own, separated by a pipe.
folder: /home/learner/lab/fz-lab/one
setup: |
  mkdir -p /home/learner/lab/fz-lab/one
  rm -f /home/learner/lab/fz-lab/one/*.txt
  psql -q -c "drop table if exists fz_x" 2>/dev/null
  psql -q -c "create extension if not exists pageinspect" 2>/dev/null
  psql -q -c "create table fz_x (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into fz_x select g, g from generate_series(1, 1000) g"
hints:
  - 'The function that names the bits takes both flag words and returns a record, so its result has to be parenthesised before a field can be selected from it.'
  - 'Save the writer id to a file before the freeze, then compare the column against the file contents afterwards.'
  - 'An index carries zero in the horizon column, and zero is not an id.'
solution: |
  cd /home/learner/lab/fz-lab/one
  psql -tAc "select t_xmin from heap_page_items(get_raw_page('fz_x', 0)) limit 1" > xmin.txt
  psql -tAc "select (heap_tuple_infomask_flags(t_infomask, t_infomask2)).raw_flags from heap_page_items(get_raw_page('fz_x', 0)) limit 1" > before.txt
  psql -tA -F'|' -c "select all_visible, all_frozen from pg_visibility_map('fz_x', 0)" >> before.txt
  psql -q -c "vacuum freeze fz_x"
  psql -tAc "select (heap_tuple_infomask_flags(t_infomask, t_infomask2)).raw_flags from heap_page_items(get_raw_page('fz_x', 0)) limit 1" > after.txt
  psql -tA -F'|' -c "select all_visible, all_frozen from pg_visibility_map('fz_x', 0)" >> after.txt
  psql -tAc "select t_xmin = $(cat xmin.txt) from heap_page_items(get_raw_page('fz_x', 0)) limit 1" >> after.txt
  psql -tA -F'|' -c "select (select age(relfrozenxid) < 5 from pg_class where relname = 'fz_x') as table_horizon, (select relfrozenxid = 0 from pg_class where relname = 'fz_x_pkey') as index_has_none" > catalog.txt
checks:
  - name: One flag before, and nothing in the map
    run: cd /home/learner/lab/fz-lab/one && test -s before.txt && cat before.txt
    expect: |
      {HEAP_XMAX_INVALID}
      f|f
  - name: Three flags after, both bits in the map, and the same id in the row
    run: cd /home/learner/lab/fz-lab/one && test -s after.txt && cat after.txt
    expect: |
      {HEAP_XMIN_COMMITTED,HEAP_XMIN_INVALID,HEAP_XMAX_INVALID}
      t|t
      t
  - name: The table has a horizon and the index has none
    run: cd /home/learner/lab/fz-lab/one && test -s catalog.txt && cat catalog.txt
    expect: |
      t|t
  - name: The two bits are really set on the page
    run: cd /home/learner/lab/fz-lab/one && psql -tAc "select (t_infomask & 768) = 768 from heap_page_items(get_raw_page('fz_x', 0)) limit 1"
    expect: |
      t
```

```task
id: xf-where-it-goes-and-what-it-does
title: Separate the two decisions
goal: |
  Work in `/home/learner/lab/fz-lab/two`. The table `fz_y (id int primary key, s text)` holds fifty
  thousand rows of a hundred characters, autovacuum is off for it, and nothing has vacuumed it yet.

  Vacuum it once, ordinarily, and record one line in `one.txt`: its size in pages, the number of
  pages the visibility map marks all-visible, and the number it marks all-frozen, separated by pipes.

  Then vacuum it again with the freeze minimum set to zero, and record one line in `two.txt`: the
  two map counts, separated by a pipe.

  Then vacuum it with the freeze switch, and record one line in `three.txt`: the two map counts and
  whether the table's horizon is now the present, separated by pipes.

  Finally record two lines in `words.txt`: how many times the server described the table's own
  vacuum as aggressive, for an ordinary vacuum and then for one run with the table age set to zero.
  Count the lines rather than reading them, so that the answer is a number in both cases.
folder: /home/learner/lab/fz-lab/two
setup: |
  mkdir -p /home/learner/lab/fz-lab/two
  rm -f /home/learner/lab/fz-lab/two/*.txt
  psql -q -c "drop table if exists fz_y" 2>/dev/null
  psql -q -c "create table fz_y (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into fz_y select g, repeat('x', 100) from generate_series(1, 50000) g"
hints:
  - 'The two map counts come from counting the rows of the per-page view with a filter on each of its two boolean columns.'
  - 'A setting and a vacuum have to go in separate command flags, because several statements in one flag run as a single transaction.'
  - 'A counting command that finds nothing should still print a zero, which an awk program with a counter does and a grep count does not do as cleanly.'
solution: |
  cd /home/learner/lab/fz-lab/two
  psql -q -c "vacuum fz_y"
  psql -tA -F'|' -c "select pg_relation_size('fz_y') / 8192 as pages, count(*) filter (where all_visible) as visible, count(*) filter (where all_frozen) as frozen from pg_visibility('fz_y')" > one.txt
  psql -q -c "set vacuum_freeze_min_age = 0" -c "vacuum fz_y"
  psql -tA -F'|' -c "select count(*) filter (where all_visible) as visible, count(*) filter (where all_frozen) as frozen from pg_visibility('fz_y')" > two.txt
  psql -q -c "vacuum freeze fz_y"
  psql -tA -F'|' -c "select count(*) filter (where all_visible), count(*) filter (where all_frozen), (select age(relfrozenxid) < 5 from pg_class where relname = 'fz_y') from pg_visibility('fz_y')" > three.txt
  psql -c "vacuum (verbose) fz_y" 2>&1 | awk '/aggressively vacuuming "learner.public.fz_y"/ { n++ } END { print n + 0 }' > words.txt
  psql -c "set vacuum_freeze_table_age = 0" -c "vacuum (verbose) fz_y" 2>&1 | awk '/aggressively vacuuming "learner.public.fz_y"/ { n++ } END { print n + 0 }' >> words.txt
checks:
  - name: Every page all-visible and none all-frozen
    run: cd /home/learner/lab/fz-lab/two && test -s one.txt && cat one.txt
    expect: |
      863|863|0
  - name: A zero minimum reached exactly the page it visited
    run: cd /home/learner/lab/fz-lab/two && test -s two.txt && cat two.txt
    expect: |
      863|1
  - name: The switch froze the table and moved its horizon
    run: cd /home/learner/lab/fz-lab/two && test -s three.txt && cat three.txt
    expect: |
      863|863|t
  - name: Only one of the two was called aggressive
    run: cd /home/learner/lab/fz-lab/two && test -s words.txt && cat words.txt
    expect: |
      0
      1
```

```task
id: xf-how-close-is-it
title: Answer how close the server is
goal: |
  Work in `/home/learner/lab/fz-lab/three`. Two tables exist, `fz_old` and `fz_new`, created ten
  thousand transactions apart, along with `fz_z`, which has no storage parameters set.

  Record one line in `settings.txt`: the freeze minimum age, the freeze table age and the daemon's
  maximum age, separated by pipes, read from the server rather than typed in.

  Record one line in `database.txt`: for the current database, whether its age is under a million,
  whether it is still more than a hundred and ninety million short of the age at which the daemon
  starts vacuuming on age alone, and whether it is still more than two billion short of the point
  at which the server would refuse to issue ids. Use the setting for the second rather than a
  literal, and 2146483647 as the limit for the third.

  Record two lines in `oldest.txt`: which of the two tables is holding its horizon further back, and
  whether the gap between the oldest and the youngest of the two is more than nine thousand.

  Finally give `fz_z` a maximum age of its own of a hundred thousand and record its storage
  parameters, then reset that parameter and record whether it is following the server settings again,
  as two lines in `options.txt`.
folder: /home/learner/lab/fz-lab/three
setup: |
  mkdir -p /home/learner/lab/fz-lab/three
  rm -f /home/learner/lab/fz-lab/three/*.txt
  psql -q -c "drop table if exists fz_old, fz_new, fz_z" 2>/dev/null
  psql -q -c 'create or replace procedure burn(n int) language plpgsql as $$ begin for i in 1..n loop perform pg_current_xact_id(); commit; end loop; end $$'
  psql -q -c "create table fz_old (id int primary key)" -c "insert into fz_old values (1)"
  psql -q -c "call burn(10000)"
  psql -q -c "create table fz_new (id int primary key)" -c "insert into fz_new values (1)"
  psql -q -c "create table fz_z (id int primary key)"
hints:
  - 'The function that reads one setting by name returns text, so arithmetic on it needs a cast.'
  - 'A table that is holding its horizon further back is the one with the larger age, so sort descending and take one row.'
  - 'A table following the server settings has nothing at all in its storage parameter column, rather than a list of defaults.'
solution: |
  cd /home/learner/lab/fz-lab/three
  psql -tA -F'|' -c "select current_setting('vacuum_freeze_min_age'), current_setting('vacuum_freeze_table_age'), current_setting('autovacuum_freeze_max_age')" > settings.txt
  psql -tA -F'|' -c "select age(datfrozenxid) < 1000000 as young, current_setting('autovacuum_freeze_max_age')::bigint - age(datfrozenxid) > 190000000 as before_the_daemon_insists, 2146483647 - age(datfrozenxid) > 2000000000 as before_it_refuses_writes from pg_database where datname = current_database()" > database.txt
  psql -tAc "select relname from pg_class where relname in ('fz_old', 'fz_new') order by age(relfrozenxid) desc limit 1" > oldest.txt
  psql -tAc "select max(age(relfrozenxid)) - min(age(relfrozenxid)) > 9000 from pg_class where relname in ('fz_old', 'fz_new')" >> oldest.txt
  psql -q -c "alter table fz_z set (autovacuum_freeze_max_age = 100000)"
  psql -tAc "select reloptions from pg_class where relname = 'fz_z'" > options.txt
  psql -q -c "alter table fz_z reset (autovacuum_freeze_max_age)"
  psql -tAc "select reloptions is null from pg_class where relname = 'fz_z'" >> options.txt
checks:
  - name: The three ages, read from the server
    run: cd /home/learner/lab/fz-lab/three && test -s settings.txt && cat settings.txt
    expect: |
      50000000|150000000|200000000
  - name: Young, and a long way from both lines
    run: cd /home/learner/lab/fz-lab/three && test -s database.txt && cat database.txt
    expect: |
      t|t|t
  - name: The older table, and the gap between them
    run: cd /home/learner/lab/fz-lab/three && test -s oldest.txt && cat oldest.txt
    expect: |
      fz_old
      t
  - name: One table's own maximum age, then back to the server's
    run: cd /home/learner/lab/fz-lab/three && test -s options.txt && cat options.txt
    expect: |
      {autovacuum_freeze_max_age=100000}
      t
```
