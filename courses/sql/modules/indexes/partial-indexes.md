---
id: partial-indexes
title: "Partial indexes"
summary: "An index does not have to cover every row. A WHERE clause on the index leaves out the rows you never search for, which on a skewed column means an index a fraction of the size that also stops growing when the rows you do not care about arrive. The price is a rule about which queries may use it, and the rule is stricter than it looks."
minutes: 50
objectives:
  - Create an index with a WHERE clause and compare its size with the full one
  - State the rule a query predicate must satisfy for a partial index to apply
  - Recognise the four common predicate shapes that do and do not qualify
  - Explain why a parameterised query can lose a partial index
  - Build a partial unique index that constrains only a subset of rows
  - Read an index predicate out of the catalog
sources:
  - title: "PostgreSQL partial indexes"
    url: https://www.postgresql.org/docs/18/indexes-partial.html
  - title: "PostgreSQL CREATE INDEX"
    url: https://www.postgresql.org/docs/18/sql-createindex.html
resources:
  - kind: reference
    title: "PostgreSQL pg_index"
    url: https://www.postgresql.org/docs/18/catalog-pg-index.html
  - kind: reference
    title: "SQLite partial indexes"
    url: https://www.sqlite.org/partialindex.html
  - kind: reference
    title: "MySQL generated column indexes"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-table-secondary-indexes.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Most tables have a column where almost every row says the same thing. Orders are nearly all finished, users are nearly all active, jobs are nearly all done. The rows anybody searches for are the other two per cent.

An ordinary index on such a column holds an entry for every row, which means ninety-eight per cent of it exists to describe rows no query ever asks about. A partial index is the same index with a `WHERE` clause attached, holding entries only for the rows that satisfy it.

What that buys is easy to measure and the rest of the lesson is the rule that comes with it, which costs people more time than the feature saves them.

```console runnable
$ psql -q -c "drop table if exists pi_t" -c "create table pi_t (id bigserial primary key, customer_id int not null, status text not null, created_at timestamp not null, escalated_at timestamp) with (parallel_workers = 0)" -c "insert into pi_t (customer_id, status, created_at, escalated_at) select (g % 5000) + 1, case when g % 50 = 0 then 'pending' else 'done' end, timestamp '2026-01-01 00:00:00' + (g * interval '1 minute'), case when g % 100 = 0 then timestamp '2026-01-01 00:00:00' + (g * interval '1 minute') + interval '3 hours' end from generate_series(1, 500000) g" -c "vacuum analyze pi_t" && psql -tA -F'|' -c "select status, count(*) from pi_t group by status order by status" && psql -tA -F'|' -c "select count(*) filter (where escalated_at is not null), pg_size_pretty(pg_relation_size('pi_t')) from pi_t"
done|490000
pending|10000
5000|29 MB
```

Ten thousand rows out of half a million are pending, and five thousand have ever been escalated. The two columns people would index are both like this.

## The index that covers everything

```console runnable
$ psql -q -c "create index pi_full on pi_t (status)" -c "analyze pi_t" && psql -tA -c "select pg_size_pretty(pg_relation_size('pi_full'))" && psql -tAq -c "explain (costs off) select id, created_at from pi_t where status = 'pending'"
3408 kB
Index Scan using pi_full on pi_t
  Index Cond: (status = 'pending'::text)
```

Three and a half megabytes to answer a question about ten thousand rows, and the plan is a perfectly good index scan. Nothing is wrong here; this is what the last three lessons have been building.

## The index that covers the rows you want

```console runnable
$ psql -q -c "create index pi_p on pi_t (created_at) where status = 'pending'" -c "analyze pi_t" && psql -tA -F'|' -c "select relname, pg_size_pretty(pg_relation_size(oid)) from pg_class where relname in ('pi_full', 'pi_p') order by relname" && psql -tAq -c "explain (costs off) select id, created_at from pi_t where status = 'pending'"
pi_full|3408 kB
pi_p|240 kB
Index Scan using pi_p on pi_t
```

Two hundred and forty kilobytes instead of three and a half megabytes, fourteen times smaller, and the planner chose it over the full index without being asked.

Read the plan line again, because the interesting part is what is missing. There is no index condition. The index contains entries for the pending rows and nothing else, so the server does not have to check the status of anything: reaching the index is already the answer to the question. The key column of this index is the timestamp, not the status, and that was deliberate. The status is in the predicate, so every entry would carry the same value and an index on it would be wasted space.

That is the first habit to form. In a partial index, the column in the `WHERE` clause usually does not belong in the key.

## Which queries may use it

```console runnable
$ psql -q -c "drop index pi_full" && for p in "status = 'pending'" "status = 'pending' and customer_id = 42" "status in ('pending', 'done')" "status <> 'done'"; do printf '%s -> ' "$p"; psql -tAq -c "explain (costs off) select id from pi_t where $p" | sed -n '1p' | sed 's/^ *//'; done
status = 'pending' -> Index Scan using pi_p on pi_t
status = 'pending' and customer_id = 42 -> Index Scan using pi_p on pi_t
status in ('pending', 'done') -> Seq Scan on pi_t
status <> 'done' -> Seq Scan on pi_t
```

Four conditions, two served and two not, and the rule behind them is one sentence: the server uses a partial index when it can prove the query's condition implies the index's predicate.

The first qualifies because it is the predicate. The second qualifies because a condition of the form A and B implies A, so the extra clause on the customer narrows the result but does not disqualify the index; the server uses the index for the predicate and filters the rest. The third does not, because asking for pending or done rows includes rows that are not in the index. The fourth does not either, and this is the one that catches people out: a human can see that every row which is not done must be pending, since those are the only two values in the table. The server cannot. It knows the values a column currently holds as statistics, not as a guarantee, and a proof that depends on which rows happen to exist today is not a proof.

Implication, not equivalence, and not intuition.

## What a well chosen key buys on top

```console runnable
$ psql -tAq -c "explain (costs off) select id, created_at from pi_t where status = 'pending' order by created_at limit 10" && psql -tAq -c "explain (costs off) select id, created_at from pi_t where status = 'done' order by created_at limit 10"
Limit
  ->  Index Scan using pi_p on pi_t
Limit
  ->  Sort
        Sort Key: created_at
        ->  Seq Scan on pi_t
              Filter: (status = 'done'::text)
```

The first plan has no sort: the partial index is ordered by the timestamp, the query asked for the ten oldest pending orders, and the server read ten entries off the front. That is the payoff for putting the timestamp in the key rather than the status.

The second plan is the same query for the other value of the status, which the index knows nothing about, and the server sorted half a million rows to return ten.

## A predicate that is a range

```console runnable
$ psql -q -c "create index pi_r on pi_t (customer_id) where created_at >= date '2026-10-01'" -c "analyze pi_t" && psql -tAq -c "explain (costs off) select id from pi_t where customer_id = 42 and created_at >= date '2026-12-01'" && psql -tAq -c "explain (costs off) select id from pi_t where customer_id = 42 and created_at >= date '2026-09-01'"
Bitmap Heap Scan on pi_t
  Recheck Cond: ((customer_id = 42) AND (created_at >= '2026-10-01'::date))
  Filter: (created_at >= '2026-12-01'::date)
  ->  Bitmap Index Scan on pi_r
        Index Cond: (customer_id = 42)
Seq Scan on pi_t
  Filter: ((created_at >= '2026-09-01'::date) AND (customer_id = 42))
```

The predicate does not have to be an equality. This index covers the last quarter of the data, and the first query asked for a narrower range inside it, which the server proved and used.

The plan says how it did it. The recheck condition carries both the query's condition on the customer and the index's own predicate, while the filter line carries the part the index could not narrow. The second query asks for a range starting a month earlier, which is not inside the index's range, and there is nothing to prove.

A rolling predicate like this one is a real pattern and a real trap, because the index is defined against a fixed date. Six months from now it covers the whole table and saves nothing, and the only way to move it is to build a new index and drop the old one.

## The parameter trap

```console runnable
$ psql -tAq -c 'prepare p1(text) as select id from pi_t where status = $1' -c "set plan_cache_mode = force_generic_plan" -c "explain (costs off) execute p1('pending')" -c "set plan_cache_mode = force_custom_plan" -c "explain (costs off) execute p1('pending')"
Seq Scan on pi_t
  Filter: (status = $1)
Index Scan using pi_p on pi_t
```

The same query twice, with one setting changed between them, and two different plans.

A prepared statement whose value arrives as a parameter can be planned in two ways. A custom plan is built for the actual value, so the server knows the status is pending and the proof goes through. A generic plan is built once for any value, and a condition that compares the status to an unknown cannot be proved to imply the status being pending, because the parameter might be done.

The setting here forces each case for the demonstration, and the default lets the server choose; after a few executions it will try the generic plan and keep it if it looks no worse. The cost model compares estimated row counts, and on a column this skewed the generic estimate is an average over all the values, which can make the generic plan look reasonable when it is a sequential scan.

This matters because almost nothing in [[from-application-code]] sends literal values. Every driver that takes placeholders sends parameters, so the query that used the partial index when you tested it in a shell can lose it when the application runs it. When a partial index is important, check the plan of the parameterised form, not the one you typed.

## The predicate people reach for first

```console runnable
$ psql -q -c "create index pi_ef on pi_t (escalated_at)" -c "create index pi_en on pi_t (escalated_at) where escalated_at is not null" -c "analyze pi_t" && psql -tA -F'|' -c "select relname, pg_size_pretty(pg_relation_size(oid)) from pg_class where relname in ('pi_ef', 'pi_en') order by relname" && psql -tAq -c "explain (costs off) select id from pi_t where escalated_at is not null order by escalated_at limit 10"
pi_ef|3488 kB
pi_en|128 kB
Limit
  ->  Index Scan using pi_en on pi_t
```

A hundred and twenty-eight kilobytes against three and a half megabytes, twenty-seven times smaller, because the full index holds an entry for every row including the four hundred and ninety-five thousand with nothing in the column, and the partial index holds the five thousand that do.

The entries for empty values are not useless in general, as the previous lesson showed, but a column that is empty on ninety-nine per cent of rows and is only ever searched for the one per cent that is filled in is the clearest case there is for a partial index.

```console runnable
$ psql -q -c "drop index pi_ef" && psql -tAq -c "explain (costs off) select id from pi_t where escalated_at > timestamp '2026-06-01 00:00:00'" && psql -tAq -c "explain (costs off) select id from pi_t where escalated_at is null"
Index Scan using pi_en on pi_t
  Index Cond: (escalated_at > '2026-06-01 00:00:00'::timestamp without time zone)
Seq Scan on pi_t
  Filter: (escalated_at IS NULL)
```

The full index is gone and the first query still has one, because a comparison with a greater-than operator cannot be true of an empty value. The server knows that, so the condition implies the predicate and the partial index applies.

The second query asks for the rows that were left out and gets a sequential scan, which is correct and unavoidable: the index has nothing to say about rows it does not contain.

## What it costs to maintain

```console runnable
$ psql -q -c "create index pi_sf on pi_t (status)" -c "analyze pi_t" && psql -tA -F'|' -c "select relname, pg_size_pretty(pg_relation_size(oid)) from pg_class where relname in ('pi_p', 'pi_sf') order by relname" && psql -q -c "insert into pi_t (customer_id, status, created_at) select (g % 5000) + 1, 'done', timestamp '2027-01-01 00:00:00' + (g * interval '1 minute') from generate_series(1, 100000) g" && psql -tA -F'|' -c "select relname, pg_size_pretty(pg_relation_size(oid)) from pg_class where relname in ('pi_p', 'pi_sf') order by relname"
pi_p|240 kB
pi_sf|3408 kB
pi_p|240 kB
pi_sf|4040 kB
```

A hundred thousand rows inserted, none of them pending, and the partial index is exactly the size it was while the full index on the same column grew by six hundred kilobytes.

This is the half of the saving people forget. An index is not only space, it is work on every write, and a partial index skips that work entirely for every row that fails its predicate. On a table where the interesting rows are two per cent of the inserts, ninety-eight per cent of the inserts never touch it.

## Uniqueness over a subset

```console runnable
$ psql -q -c "drop table if exists pi_s" -c "create table pi_s (id bigserial primary key, customer_id int not null, status text not null)" -c "insert into pi_s (customer_id, status) select g, 'active' from generate_series(1, 100) g" -c "insert into pi_s (customer_id, status) select g, 'cancelled' from generate_series(1, 100) g" -c "create unique index pi_s_one_active on pi_s (customer_id) where status = 'active'" && psql -tA -c "select count(*) from pi_s"
200
```

A hundred customers with an active row and a cancelled row each, and a unique index that applies only to the active ones.

```console runnable
$ psql -tA -c "insert into pi_s (customer_id, status) values (5, 'cancelled')" && psql -tA -c "insert into pi_s (customer_id, status) values (5, 'active')"
INSERT 0 1
ERROR:  duplicate key value violates unique constraint "pi_s_one_active"
DETAIL:  Key (customer_id)=(5) already exists.
```

A second cancelled row for a customer is accepted, because cancelled rows are not in the index and the index is the only thing enforcing anything. A second active row is rejected.

This is the one thing in the lesson that cannot be done any other way. A unique constraint as [[constraints]] defines it covers the whole table; a rule such as one active subscription per customer, any number of cancelled ones is not a constraint the standard can express, and a partial unique index expresses it exactly.

Note what the error names. There is no constraint here, only an index, and the message says so; a partial unique index cannot be declared as a table constraint and will not appear in the constraint catalog.

## What the catalog says

```console runnable
$ psql -tA -F'|' -c "select c.relname, pg_get_expr(i.indpred, i.indrelid) from pg_index i join pg_class c on c.oid = i.indexrelid where i.indrelid = 'pi_t'::regclass and i.indpred is not null order by c.relname" && psql -tA -c "select indexdef from pg_indexes where indexname = 'pi_en'"
pi_en|(escalated_at IS NOT NULL)
pi_p|(status = 'pending'::text)
pi_r|(created_at >= '2026-10-01'::date)
CREATE INDEX pi_en ON public.pi_t USING btree (escalated_at) WHERE (escalated_at IS NOT NULL)
```

The predicate is stored as an expression, printed here beside the index it belongs to, and the full definition carries it after the column list.

That first query is worth keeping. A partial index is invisible in a column listing and surprising to anybody who meets it in a plan without knowing it exists, so when a query that should be fast is not, the predicates of the indexes involved are among the first things to look at.

## What is on the table now

```console runnable
$ psql -tA -F'|' -c "select c.relname, pg_size_pretty(pg_relation_size(c.oid)) from pg_index i join pg_class c on c.oid = i.indexrelid where i.indrelid = 'pi_t'::regclass order by c.relname" && psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('pi_t')), pg_size_pretty(pg_indexes_size('pi_t'))"
pi_en|128 kB
pi_p|240 kB
pi_r|1656 kB
pi_sf|4040 kB
pi_t_pkey|13 MB
35 MB|19 MB
```

Nineteen megabytes of indexes, of which thirteen are the primary key and four are the one full index left on the table. The three partial indexes together come to two megabytes and serve four query shapes between them.

## MySQL

```console runnable
$ mysql learner -N -B -e "drop table if exists pi_m" && mysql learner -N -B -e "create table pi_m (id bigint auto_increment primary key, customer_id int not null, status varchar(16) not null) engine = innodb" && mysql learner -N -B -e "create index pi_m_p on pi_m (customer_id) where status = 'active'"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'where status = 'active'' at line 1
```

The clause does not exist. MySQL has no partial indexes, and the word it does use for something else entirely is a prefix index, which indexes the first few characters of a string column and is unrelated.

```console runnable
$ mysql learner -N -B -e "insert into pi_m (customer_id, status) with recursive s(n) as (select 1 union all select n + 1 from s where n < 100) select n, 'active' from s" && mysql learner -N -B -e "insert into pi_m (customer_id, status) with recursive s(n) as (select 1 union all select n + 1 from s where n < 100) select n, 'cancelled' from s" && mysql learner -N -B -e "alter table pi_m add column active_customer int generated always as (case when status = 'active' then customer_id end) virtual, add unique index pi_m_u (active_customer)" && mysql learner -N -B -e "select count(*) from pi_m"
200
```

What it does have is generated columns, and one of them emulates the half of the feature that matters most. The column is an expression that is the customer for an active row and empty for every other row. It is virtual, so nothing is stored in the table; only the index holds values.

```console runnable
$ mysql learner -N -B -e "insert into pi_m (customer_id, status) values (5, 'cancelled')" && mysql learner -N -B -e "select count(*) from pi_m where customer_id = 5" && mysql learner -N -B -e "insert into pi_m (customer_id, status) values (5, 'active')"
3
ERROR 1062 (23000) at line 1: Duplicate entry '5' for key 'pi_m.pi_m_u'
```

The second cancelled row is accepted and the second active row is rejected, which is the partial unique index from two sections ago with the same behaviour and a different mechanism. It works because a unique index ignores empty values, so every cancelled row has an empty entry and empty entries never collide.

The size saving does not transfer. The index still has one entry per row, with an empty value for the rows the expression excluded, so this buys the constraint and not the smaller index.

## SQLite

```console runnable
$ rm -rf /home/learner/lab/pi-lab && mkdir -p /home/learner/lab/pi-lab && sqlite3 /home/learner/lab/pi-lab/pi.db "create table ps_t (id integer primary key, customer_id int not null, status text not null, created_at text not null)" "insert into ps_t (customer_id, status, created_at) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select (n % 5000) + 1, case when n % 50 = 0 then 'pending' else 'done' end, datetime('2026-01-01 00:00:00', '+' || n || ' minutes') from s" "create index ps_t_p on ps_t (created_at) where status = 'pending'" "analyze" && sqlite3 /home/learner/lab/pi-lab/pi.db "explain query plan select id from ps_t where status = 'pending' order by created_at limit 10"
QUERY PLAN
`--SCAN ps_t USING COVERING INDEX ps_t_p
```

SQLite has partial indexes with the same syntax, and the plan shows the index being used for exactly the query the lesson started with.

```console runnable
$ sqlite3 /home/learner/lab/pi-lab/pi.db "explain query plan select id from ps_t where status in ('pending', 'done') order by created_at limit 10" && sqlite3 /home/learner/lab/pi-lab/pi.db "explain query plan select id from ps_t where status = 'pending' and customer_id = 42"
QUERY PLAN
|--SCAN ps_t
`--USE TEMP B-TREE FOR ORDER BY
QUERY PLAN
`--SCAN ps_t USING INDEX ps_t_p
```

And the same rule, arrived at more simply. SQLite requires the index predicate to appear as a condition in the query, which is a textual test rather than a proof, so it serves fewer cases than PostgreSQL does and the cases it serves are easier to predict. The first query does not qualify. The second one adds a condition on the customer to the predicate and still qualifies, which is the and-implies-A case.

```console runnable
$ sqlite3 /home/learner/lab/pi-lab/pi.db "create table ps_u (id integer primary key, customer_id int not null, status text not null)" "insert into ps_u (customer_id, status) values (1, 'active'), (1, 'cancelled'), (1, 'cancelled')" "create unique index ps_u_one on ps_u (customer_id) where status = 'active'" "select count(*) from ps_u" && sqlite3 /home/learner/lab/pi-lab/pi.db "insert into ps_u (customer_id, status) values (1, 'active')"
3
Error: stepping, UNIQUE constraint failed: ps_u.customer_id (19)
```

Partial unique indexes work here too, with the same result as PostgreSQL: three rows for one customer, one of them active, and a second active row rejected.

```console runnable
$ sqlite3 /home/learner/lab/pi-lab/pi.db "select name, sql from sqlite_master where type = 'index' and sql is not null" && sqlite3 /home/learner/lab/pi-lab/pi.db "pragma index_list(ps_t)"
ps_t_p|CREATE INDEX ps_t_p on ps_t (created_at) where status = 'pending'
ps_u_one|CREATE UNIQUE INDEX ps_u_one on ps_u (customer_id) where status = 'active'
0|ps_t_p|0|c|1
```

The definition is stored with the predicate, and the index list has a column saying whether an index is partial, which is the fastest way to find out in a database somebody else built.

## What to take from this

A partial index is an index with a `WHERE` clause, holding entries only for the rows that satisfy it. On a skewed column it is a fraction of the size of the full index, and it is skipped entirely when a row that fails the predicate is written.

A query may use it when the server can prove the query's condition implies the index's predicate. A and B implies A, so extra conditions are fine. An `IN` list that includes other values does not imply it, and neither does a not-equal condition, however obviously it is equivalent on the rows that exist today.

Put the predicate column in the `WHERE` clause and a useful column in the key. Every entry in the index already satisfies the predicate, so indexing that column stores the same value ten thousand times.

A strict comparison implies that the column is not empty, so an index restricted to the rows with a value serves ordinary range queries on that column.

A parameterised query planned generically cannot prove anything about the parameter, so it may lose the index. Check the plan of the form the application actually sends.

A partial unique index enforces uniqueness over a subset, which no table constraint can express. MySQL emulates that one case with a generated column that is empty for the excluded rows; it has nothing for the rest. SQLite has the feature with a simpler and stricter matching rule.

```quiz
id: pi-what-it-is
question: What does a partial index hold?
options:
  - text: "Entries only for the rows that satisfy its WHERE clause"
    correct: true
    explain: "Which is why it is smaller and why writes that fail the predicate do not touch it."
  - text: "Entries for every row, with the non-matching ones marked"
    explain: "Nothing is stored for a non-matching row at all."
  - text: "Only the first few characters of each value"
    explain: "That is a prefix index, which is a different feature and belongs to MySQL."
  - text: "A compressed form of the full index"
    explain: "The entries it does hold are ordinary entries; there is no compression involved."
```

```quiz
id: pi-the-rule
question: When may a query use a partial index?
options:
  - text: "When the server can prove the query's condition implies the index's predicate"
    correct: true
    explain: "Implication, not equality, and not what a human can see about the data."
  - text: "When the query's condition is exactly the index's predicate"
    explain: "Too strict: an extra condition joined with AND still qualifies."
  - text: "When the query mentions the column named in the predicate"
    explain: "A query can mention it with a condition that admits excluded rows."
  - text: "Whenever the index is smaller than the table"
    explain: "Size decides whether the planner wants it, never whether it is allowed to."
```

```quiz
id: pi-not-equal
question: An index is partial on `status = 'pending'` and the only two values in the table are pending and done. Why does `WHERE status <> 'done'` not use it?
options:
  - text: "The set of values a column holds is a statistic, not a guarantee, so the implication cannot be proved"
    correct: true
    explain: "A proof that depends on which rows exist today would stop being true on the next insert."
  - text: "Not-equal is not an operator a B-tree can serve"
    explain: "True in general, but here the index needs no condition at all; the obstacle is the proof."
  - text: "The planner estimated too many rows"
    explain: "The index is not a candidate at all, so there is nothing to cost."
  - text: "The predicate column is not in the index key"
    explain: "That is deliberate and does not affect which queries qualify."
```

```quiz
id: pi-the-key
question: An index is partial on `status = 'pending'`. What belongs in its key?
options:
  - text: "A column queries actually search or order by, such as a timestamp"
    correct: true
    explain: "Every entry already satisfies the predicate, so the status would be the same value in every entry."
  - text: "The status, since that is what the queries filter on"
    explain: "Those queries need no condition on the status at all once they reach this index."
  - text: "Nothing; a partial index needs no key"
    explain: "An index is a sorted structure and the key is what it is sorted by."
  - text: "The primary key, so rows can be found"
    explain: "The row pointer is in every entry already."
```

```quiz
id: pi-parameter
question: Why can a prepared statement lose a partial index?
options:
  - text: "A generic plan is built without the parameter value, and a comparison with an unknown cannot be proved to imply the predicate"
    correct: true
    explain: "The custom plan, built for the actual value, uses the index."
  - text: "Prepared statements cannot use indexes"
    explain: "They use ordinary indexes normally; only the proof is affected."
  - text: "The parameter is sent as text and the column is not"
    explain: "Parameter types are resolved at prepare time and are not the issue."
  - text: "The plan cache stores plans without index information"
    explain: "A cached plan names its indexes like any other."
```

```quiz
id: pi-not-null
question: Why can `WHERE escalated_at > '2026-06-01'` use an index partial on `escalated_at IS NOT NULL`?
options:
  - text: "A comparison with a strict operator cannot be true of an empty value, so the condition implies the predicate"
    correct: true
    explain: "The server knows which operators are strict and uses that in the proof."
  - text: "Because the index contains every row anyway"
    explain: "It contains only the rows with a value, which is the point."
  - text: "Because IS NOT NULL is special-cased for all conditions"
    explain: "A condition that can be true of an empty value, such as a coalesce, would not qualify."
  - text: "It cannot; the plan shows a sequential scan"
    explain: "The lesson measures the index scan after dropping the full index."
```

```quiz
id: pi-writes
question: What happens to a partial index when a row that fails its predicate is inserted?
options:
  - text: "Nothing at all; the index is not touched"
    correct: true
    explain: "Which is half the saving, and the half people forget."
  - text: "An entry is added and marked as excluded"
    explain: "No entry exists for an excluded row."
  - text: "The index is marked for rebuilding"
    explain: "Nothing invalidates an index here."
  - text: "The predicate is re-evaluated against the whole table"
    explain: "The predicate is evaluated for the new row and that is all."
```

```quiz
id: pi-unique
question: What can a partial unique index do that a table constraint cannot?
options:
  - text: "Enforce uniqueness over a subset of rows, such as one active row per customer"
    correct: true
    explain: "A unique constraint covers every row in the table."
  - text: "Enforce uniqueness across two tables"
    explain: "Neither can do that."
  - text: "Reject duplicates without an index"
    explain: "A unique constraint is backed by an index as well."
  - text: "Allow duplicates to be inserted and cleaned up later"
    explain: "Nothing deferred is happening here."
```

```quiz
id: pi-mysql
question: What does MySQL offer in place of partial indexes?
options:
  - text: "Nothing for the size saving, and a generated column that is empty for excluded rows for the unique case"
    correct: true
    explain: "A unique index ignores empty values, so excluded rows never collide."
  - text: "Prefix indexes, which are the same feature under another name"
    explain: "A prefix index indexes the first characters of a string and is unrelated."
  - text: "The same WHERE syntax, since 8.0"
    explain: "The statement in the lesson is a syntax error."
  - text: "Functional indexes, which can express any predicate"
    explain: "They index an expression over every row; they do not leave rows out."
```

```mistakes
- mistake: "Putting the predicate column in the index key"
  why: "The column is what the query filters on, so it looks like the natural key."
  fix: "Every entry already satisfies the predicate, so that column holds one value throughout. Put a column the query searches or orders by in the key instead."
- mistake: "Expecting a not-equal condition to match an equality predicate"
  why: "On a column with two values the two conditions select the same rows, and that is obvious to a person looking at the data."
  fix: "The server proves implications from the conditions, not from the current contents. Write the condition that matches the predicate."
- mistake: "Testing the query in a shell and shipping the parameterised form"
  why: "The two look identical and only one of them is planned with the value in hand."
  fix: "Check the plan of the prepared form, with a generic plan forced, before relying on a partial index in application code."
- mistake: "Writing a predicate against a fixed date for a rolling window"
  why: "A predicate such as the last three months is written as a date, because a predicate must be immutable."
  fix: "Accept that the index ages and plan to rebuild it, or pick a predicate that does not drift, such as a status."
- mistake: "Using a function that is not immutable in the predicate"
  why: "The obvious way to write a recent-rows index is to compare with the current time."
  fix: "The statement is rejected. An index predicate is evaluated when a row is written and must give the same answer for ever."
- mistake: "Assuming a partial unique index appears among the constraints"
  why: "It behaves exactly like a unique constraint for the rows it covers, including the error."
  fix: "It is an index and only an index. Nothing in the constraint catalog mentions it, and a foreign key cannot reference it."
- mistake: "Creating a partial index on a column that is evenly distributed"
  why: "The feature sounds like a general optimisation."
  fix: "The saving is proportional to how many rows the predicate excludes. Excluding half the rows halves the index and doubles the number of query shapes that cannot use it."
- mistake: "Keeping the full index as well, just in case"
  why: "Dropping the index the application has always had feels risky."
  fix: "Then you pay for both on every write and the planner usually picks the small one. Decide which queries exist and keep the index that serves them."
- mistake: "Being surprised by a plan on a table with partial indexes"
  why: "A listing of index names and columns looks complete and says nothing about predicates."
  fix: "Query the index predicates when investigating a plan. An index that looks like it should apply may be restricted to rows the query is not asking for."
- mistake: "Reaching for a MySQL partial index"
  why: "Every other engine in this lesson has one."
  fix: "There is no such thing there. Emulate the unique case with a generated column that is empty for the excluded rows, and expect no size saving."
```

## Practice

```task
id: pi-the-rule-in-practice
title: "Which conditions qualify"
goal: |
  Build a partial index and establish exactly which queries may use it.

  Work in `/home/learner/lab/pi-lab/one`. Create a table `xp_a` with a `bigserial` primary key `id`, an `int` column `customer_id`, a `text` column `status` and a `timestamp` column `created_at`, created `with (parallel_workers = 0)`. Fill it with 200,000 rows where the customer is `g % 2000` plus one, the status is `pending` for every fiftieth row and `done` otherwise, and the timestamp is `2026-01-01 00:00:00` plus `g` minutes. Create `xp_a_f` on `(status)` and `xp_a_p` on `(created_at) where status = 'pending'`, then `vacuum analyze` the table.

  Write these four files in that folder:

  - `size.txt`, the word `smaller` if the full index is more than eight times the size of the partial one and `not smaller` otherwise, decided by `pg_relation_size` in SQL.
  - `plans.txt`, four lines: after dropping `xp_a_f`, the first line of the plan for each of the conditions `status = 'pending'`, `status = 'pending' and customer_id = 42`, `status in ('pending', 'done')` and `status <> 'done'`, in that order, with leading spaces stripped.
  - `order.txt`, the count of lines containing `Sort` in the plan for the ten oldest pending rows ordered by the timestamp.
  - `param.txt`, two lines: prepare a statement taking the status as a parameter, then the scan line of its plan with a generic plan forced and again with a custom plan forced.

  Take every plan with `explain (costs off)` through `psql -tAq`.
folder: /home/learner/lab/pi-lab/one
setup: |
  mkdir -p /home/learner/lab/pi-lab/one
  rm -f /home/learner/lab/pi-lab/one/size.txt /home/learner/lab/pi-lab/one/plans.txt /home/learner/lab/pi-lab/one/order.txt /home/learner/lab/pi-lab/one/param.txt
  psql -q -c "drop table if exists xp_a" 2>/dev/null
  true
hints:
  - "A shell loop over the four conditions keeps the four plans in one command."
  - "`prepare` and `set plan_cache_mode` both last for the session, so several `-c` options on one psql command share them."
  - "`grep -c` exits non-zero when it counts nothing, so finish that command with `|| true`."
checks:
  - name: "the partial index is a fraction of the size"
    run: cat /home/learner/lab/pi-lab/one/size.txt
    expect: "smaller"
  - name: "two conditions imply the predicate and two do not"
    run: tr '\n' ' ' < /home/learner/lab/pi-lab/one/plans.txt
    expect: "Index Scan using xp_a_p on xp_a Index Scan using xp_a_p on xp_a Seq Scan on xp_a Seq Scan on xp_a"
  - name: "the key column supplies the ordering"
    run: cat /home/learner/lab/pi-lab/one/order.txt
    expect: "0"
  - name: "the generic plan loses the index and the custom plan keeps it"
    run: tr '\n' ' ' < /home/learner/lab/pi-lab/one/param.txt
    expect: "Seq Scan on xp_a Index Scan using xp_a_p on xp_a"
solution: |
  mkdir -p /home/learner/lab/pi-lab/one
  cd /home/learner/lab/pi-lab/one
  psql -q -c "create table xp_a (id bigserial primary key, customer_id int not null, status text not null, created_at timestamp not null) with (parallel_workers = 0)" -c "insert into xp_a (customer_id, status, created_at) select (g % 2000) + 1, case when g % 50 = 0 then 'pending' else 'done' end, timestamp '2026-01-01 00:00:00' + (g * interval '1 minute') from generate_series(1, 200000) g" -c "create index xp_a_f on xp_a (status)" -c "create index xp_a_p on xp_a (created_at) where status = 'pending'" -c "vacuum analyze xp_a"
  psql -tA -c "select case when pg_relation_size('xp_a_f') > pg_relation_size('xp_a_p') * 8 then 'smaller' else 'not smaller' end" > size.txt
  psql -q -c "drop index xp_a_f"
  for p in "status = 'pending'" "status = 'pending' and customer_id = 42" "status in ('pending', 'done')" "status <> 'done'"; do psql -tAq -c "explain (costs off) select id from xp_a where $p" | sed -n '1p' | sed 's/^ *//'; done > plans.txt
  psql -tAq -c "explain (costs off) select id, created_at from xp_a where status = 'pending' order by created_at limit 10" | grep -c "Sort" > order.txt || true
  psql -tAq -c 'prepare q1(text) as select id from xp_a where status = $1' -c "set plan_cache_mode = force_generic_plan" -c "explain (costs off) execute q1('pending')" -c "set plan_cache_mode = force_custom_plan" -c "explain (costs off) execute q1('pending')" | grep -E "Seq Scan|Index Scan" | sed 's/^ *//' > param.txt
  cat size.txt plans.txt order.txt param.txt
```

```task
id: pi-the-empty-column
title: "An index for the rows that have a value"
goal: |
  Measure what a partial index on the filled-in rows saves, in space and in write work.

  Work in `/home/learner/lab/pi-lab/two`. Create a table `xp_b` with a `bigserial` primary key `id` and a nullable `timestamp` column `escalated_at`, created `with (parallel_workers = 0)`. Fill it with 200,000 rows where the timestamp is `2026-01-01 00:00:00` plus `g` minutes for every hundredth row and empty otherwise. Create `xp_b_f` on `(escalated_at)` and `xp_b_n` on `(escalated_at) where escalated_at is not null`, then `vacuum analyze` the table.

  Write these four files:

  - `size.txt`, the word `smaller` if the full index is more than eight times the size of the partial one and `not smaller` otherwise, decided by `pg_relation_size` in SQL.
  - `imply.txt`, two lines: after dropping `xp_b_f`, the first line of the plan for `escalated_at > timestamp '2026-02-01 00:00:00'` and then for `escalated_at is null`, with leading spaces stripped.
  - `grow.txt`, the word `unchanged` or `grown`, decided by comparing `pg_relation_size` of the partial index before and after inserting 100,000 rows whose timestamp is empty.
  - `pred.txt`, the predicate of `xp_b_n` as `pg_get_expr` prints it from `pg_index`.

  Take both plans with `explain (costs off)` through `psql -tAq`.
folder: /home/learner/lab/pi-lab/two
setup: |
  mkdir -p /home/learner/lab/pi-lab/two
  rm -f /home/learner/lab/pi-lab/two/size.txt /home/learner/lab/pi-lab/two/imply.txt /home/learner/lab/pi-lab/two/grow.txt /home/learner/lab/pi-lab/two/pred.txt
  psql -q -c "drop table if exists xp_b" 2>/dev/null
  true
hints:
  - "Keep the two sizes in shell variables and compare them with a `[` test."
  - "`pg_index` takes the index by its name cast to `regclass`."
  - "The inserted rows need no column list value other than an empty one, which `select null` supplies."
checks:
  - name: "leaving out the empty rows shrinks the index"
    run: cat /home/learner/lab/pi-lab/two/size.txt
    expect: "smaller"
  - name: "a strict comparison qualifies and a test for empty does not"
    run: tr '\n' ' ' < /home/learner/lab/pi-lab/two/imply.txt
    expect: "Index Scan using xp_b_n on xp_b Seq Scan on xp_b"
  - name: "rows that fail the predicate do not touch the index"
    run: cat /home/learner/lab/pi-lab/two/grow.txt
    expect: "unchanged"
  - name: "the catalog stores the predicate"
    run: cat /home/learner/lab/pi-lab/two/pred.txt
    expect: "(escalated_at IS NOT NULL)"
solution: |
  mkdir -p /home/learner/lab/pi-lab/two
  cd /home/learner/lab/pi-lab/two
  psql -q -c "create table xp_b (id bigserial primary key, escalated_at timestamp) with (parallel_workers = 0)" -c "insert into xp_b (escalated_at) select case when g % 100 = 0 then timestamp '2026-01-01 00:00:00' + (g * interval '1 minute') end from generate_series(1, 200000) g" -c "create index xp_b_f on xp_b (escalated_at)" -c "create index xp_b_n on xp_b (escalated_at) where escalated_at is not null" -c "vacuum analyze xp_b"
  psql -tA -c "select case when pg_relation_size('xp_b_f') > pg_relation_size('xp_b_n') * 8 then 'smaller' else 'not smaller' end" > size.txt
  psql -q -c "drop index xp_b_f"
  psql -tAq -c "explain (costs off) select id from xp_b where escalated_at > timestamp '2026-02-01 00:00:00'" | sed -n '1p' | sed 's/^ *//' > imply.txt
  psql -tAq -c "explain (costs off) select id from xp_b where escalated_at is null" | sed -n '1p' | sed 's/^ *//' >> imply.txt
  B1=$(psql -tA -c "select pg_relation_size('xp_b_n')")
  psql -q -c "insert into xp_b (escalated_at) select null from generate_series(1, 100000) g"
  B2=$(psql -tA -c "select pg_relation_size('xp_b_n')")
  if [ "$B1" = "$B2" ]; then echo unchanged > grow.txt; else echo grown > grow.txt; fi
  psql -tA -c "select pg_get_expr(indpred, indrelid) from pg_index where indexrelid = 'xp_b_n'::regclass" > pred.txt
  cat size.txt imply.txt grow.txt pred.txt
```

```task
id: pi-uniqueness-over-a-subset
title: "One active row per customer, three ways"
goal: |
  Enforce uniqueness over a subset in each engine and record what each one accepts.

  Work in `/home/learner/lab/pi-lab/three`.

  In PostgreSQL, create `xp_c` with a `bigserial` primary key `id`, an `int` column `customer_id` and a `text` column `status`, fill it with 50 rows numbered from one and all active, and create a unique index `xp_c_one` on `(customer_id) where status = 'active'`. Write `pg.txt`, two lines: the word `accepted` or `rejected` for an insert of customer 7 as active, then the same for an insert of customer 7 as cancelled.

  In MySQL, create `xp_m` with a `bigint auto_increment` primary key `id`, an `int` column `customer_id` and a `varchar(16)` column `status`, engine InnoDB. Write `err.txt`, the word `accepted` or `rejected` for `create index xp_m_p on xp_m (customer_id) where status = 'active'`. Then fill the table with 50 active rows numbered from one, add a virtual generated column `active_customer` that is the customer for an active row and empty otherwise, with a unique index `xp_m_u` on it, and write `my.txt`, two lines: `accepted` or `rejected` for an insert of customer 7 as active, then for customer 7 as cancelled.

  In SQLite, in a database `xp.db`, create `xs_t` with an `integer primary key` `id`, an `int` `customer_id`, a `text` `status` and a `text` `created_at`, fill it with 100,000 rows where the customer is `n % 2000` plus one, the status is `pending` for every fiftieth row and `done` otherwise, and the timestamp is `2026-01-01 00:00:00` plus `n` minutes. Create `xs_t_p` on `(created_at) where status = 'pending'` and analyze. Write `sq.txt`, two lines: the count of lines naming the index in the plan for the ten oldest pending rows ordered by the timestamp, then the same for the same query with the status condition widened to `in ('pending', 'done')`.
folder: /home/learner/lab/pi-lab/three
setup: |
  mkdir -p /home/learner/lab/pi-lab/three
  rm -f /home/learner/lab/pi-lab/three/pg.txt /home/learner/lab/pi-lab/three/my.txt /home/learner/lab/pi-lab/three/sq.txt /home/learner/lab/pi-lab/three/err.txt /home/learner/lab/pi-lab/three/xp.db
  psql -q -c "drop table if exists xp_c" 2>/dev/null
  mysql learner -N -B -e "drop table if exists xp_m" 2>/dev/null
  true
hints:
  - "An `if` around each insert with its error discarded gives you the accepted or rejected answer."
  - "The generated column is written as `int generated always as (case when status = 'active' then customer_id end) virtual`."
  - "`grep -c` exits non-zero when it counts nothing, so finish those commands with `|| true`."
checks:
  - name: "PostgreSQL rejects the second active row and accepts a cancelled one"
    run: tr '\n' ' ' < /home/learner/lab/pi-lab/three/pg.txt
    expect: "rejected accepted"
  - name: "MySQL has no WHERE clause on an index"
    run: cat /home/learner/lab/pi-lab/three/err.txt
    expect: "rejected"
  - name: "the generated column gives MySQL the same behaviour"
    run: tr '\n' ' ' < /home/learner/lab/pi-lab/three/my.txt
    expect: "rejected accepted"
  - name: "SQLite uses the partial index only for the query that names the predicate"
    run: tr '\n' ' ' < /home/learner/lab/pi-lab/three/sq.txt
    expect: "1 0"
solution: |
  mkdir -p /home/learner/lab/pi-lab/three
  cd /home/learner/lab/pi-lab/three
  psql -q -c "create table xp_c (id bigserial primary key, customer_id int not null, status text not null)" -c "insert into xp_c (customer_id, status) select g, 'active' from generate_series(1, 50) g" -c "create unique index xp_c_one on xp_c (customer_id) where status = 'active'"
  if psql -q -c "insert into xp_c (customer_id, status) values (7, 'active')" 2>/dev/null; then echo accepted > pg.txt; else echo rejected > pg.txt; fi
  if psql -q -c "insert into xp_c (customer_id, status) values (7, 'cancelled')" 2>/dev/null; then echo accepted >> pg.txt; else echo rejected >> pg.txt; fi
  mysql learner -N -B -e "create table xp_m (id bigint auto_increment primary key, customer_id int not null, status varchar(16) not null) engine = innodb" > /dev/null
  if mysql learner -N -B -e "create index xp_m_p on xp_m (customer_id) where status = 'active'" 2>/dev/null; then echo accepted > err.txt; else echo rejected > err.txt; fi
  mysql learner -N -B -e "insert into xp_m (customer_id, status) with recursive s(n) as (select 1 union all select n + 1 from s where n < 50) select n, 'active' from s" > /dev/null
  mysql learner -N -B -e "alter table xp_m add column active_customer int generated always as (case when status = 'active' then customer_id end) virtual, add unique index xp_m_u (active_customer)" > /dev/null
  if mysql learner -N -B -e "insert into xp_m (customer_id, status) values (7, 'active')" 2>/dev/null; then echo accepted > my.txt; else echo rejected > my.txt; fi
  if mysql learner -N -B -e "insert into xp_m (customer_id, status) values (7, 'cancelled')" 2>/dev/null; then echo accepted >> my.txt; else echo rejected >> my.txt; fi
  sqlite3 xp.db "create table xs_t (id integer primary key, customer_id int not null, status text not null, created_at text not null)" "insert into xs_t (customer_id, status, created_at) with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) select (n % 2000) + 1, case when n % 50 = 0 then 'pending' else 'done' end, datetime('2026-01-01 00:00:00', '+' || n || ' minutes') from s" "create index xs_t_p on xs_t (created_at) where status = 'pending'" "analyze"
  sqlite3 xp.db "explain query plan select id from xs_t where status = 'pending' order by created_at limit 10" | grep -c "xs_t_p" > sq.txt || true
  sqlite3 xp.db "explain query plan select id from xs_t where status in ('pending', 'done') order by created_at limit 10" | grep -c "xs_t_p" >> sq.txt || true
  cat pg.txt my.txt sq.txt err.txt
```
