---
id: range-partitioning
title: "Range partitioning"
summary: "One table made of many, split on a range of a column. Create a partitioned table and its partitions, watch rows be routed by their key, meet the four errors the routing produces, and read the parent's bounds out of the catalog. With RANGE COLUMNS partitioning in MySQL and the tables-and-a-view imitation in SQLite."
minutes: 50
objectives:
  - Create a table partitioned by range and attach partitions that cover the ranges you need
  - Prove which partition a row went to, and read the bounds of every partition from the catalog
  - 'Handle the four things that go wrong: no partition, overlapping partitions, a direct write to the wrong one, and a default partition in the way'
  - Know that range bounds are half-open and that an update may move a row between partitions
  - Say what MySQL calls the same thing and what SQLite has instead
---

A table that grows for ever eventually becomes hard to manage rather than hard to query. The queries can be fixed with indexes; what cannot be fixed with an index is that deleting last year costs a day, that a vacuum of the whole thing never finishes, and that one table of four hundred million rows is one object to back up, one object to lock and one object to rebuild.

Partitioning splits the table into pieces along a column, and the pieces are ordinary tables. One of them holds January, another February. Reading the parent reads all of them; reading a date range reads one. Dropping last year is a drop of one table, which is instant and reclaims the space.

This lesson is the first of the five on partitioning and it covers the form you will use most: a range on a date or a number. The next lesson adds list and hash partitioning, the one after that is about proving the reading side only touches the partitions it needs, and the two after those are about moving partitions in and out and about what indexes and keys can and cannot do across them.

## The partition key is part of the identity

```console runnable
$ psql -c "create table rp_e (id bigint generated always as identity, at date not null, amount int not null, primary key (id)) partition by range (at)"
ERROR:  unique constraint on partitioned table must include all partitioning columns
DETAIL:  PRIMARY KEY constraint on table "rp_e" lacks column "at" which is part of the partition key.
```

That error is the first thing to understand about a partitioned table, and it catches everybody. A primary key is enforced by a unique index, and there is no such thing as an index over every partition at once: each partition gets its own index, and an index can only enforce uniqueness within the table it belongs to. So PostgreSQL will only let you declare a key it can enforce, which means a key that contains the whole partition key, because then two rows with the same key value are guaranteed to be in the same partition.

The practical consequence is that a partitioned table rarely has the primary key you would have given it unpartitioned. Here the key becomes the pair.

```console runnable
$ psql -c "create table rp_e (id bigint generated always as identity, at date not null, amount int not null, primary key (id, at)) partition by range (at)"
CREATE TABLE
```

Three things in that statement are worth separating. The column list is ordinary, and so is the identity column: a partitioned table declares its columns the way any table does. The last clause is the new part, and it names the strategy and the column it applies to. And the key is the pair, which is what the previous error asked for.

What the statement did not do is create any storage. There is no table there yet in the sense of a thing that holds rows.

```console runnable
$ psql -c "\d rp_e"
                    Partitioned table "public.rp_e"
 Column |  Type   | Collation | Nullable |           Default            
--------+---------+-----------+----------+------------------------------
 id     | bigint  |           | not null | generated always as identity
 at     | date    |           | not null | 
 amount | integer |           | not null | 
Partition key: RANGE (at)
Indexes:
    "rp_e_pkey" PRIMARY KEY, btree (id, at)
Number of partitions: 0
```

The header says Partitioned table rather than Table. The partition key is printed as the strategy and the expression. And the last line says the number of partitions is zero, which means every insert into this table will fail, because there is nowhere for a row to go.

The same facts are in the catalog, which is where you read them from a program.

```console runnable
$ psql -tAq -c "select pg_get_partkeydef('rp_e'::regclass)" -c "select partstrat::text || ' | ' || partnatts from pg_partitioned_table where partrelid = 'rp_e'::regclass"
RANGE (at)
r | 1
```

The first function prints the key the way you would write it. The second reads the catalog table that exists for partitioned tables only: the strategy is a single character, r for range, and the count is how many columns the key has. [[the-catalogs]] has the rest of that table; what matters here is that the key is a property of the parent and cannot be changed after the fact. You cannot repartition a table with an ALTER; you create a new one and move the rows.

## The partitions

A partition is created as a table with a bound, and the bound is what the parent uses to route rows.

```console runnable
$ psql -c "create table rp_e_2024q1 partition of rp_e for values from ('2024-01-01') to ('2024-04-01')" -c "create table rp_e_2024q2 partition of rp_e for values from ('2024-04-01') to ('2024-07-01')" -c "create table rp_e_2024q3 partition of rp_e for values from ('2024-07-01') to ('2024-10-01')"
CREATE TABLE
CREATE TABLE
CREATE TABLE
```

Each of those is now a real table with its own storage, its own statistics and its own place in the file system. The parent knows about them through the inheritance catalog, and their bounds are stored with them.

```console runnable
$ psql -tAq -c "select c.relname || ' | ' || pg_get_expr(c.relpartbound, c.oid) from pg_class c join pg_inherits i on i.inhrelid = c.oid where i.inhparent = 'rp_e'::regclass order by 1"
rp_e_2024q1 | FOR VALUES FROM ('2024-01-01') TO ('2024-04-01')
rp_e_2024q2 | FOR VALUES FROM ('2024-04-01') TO ('2024-07-01')
rp_e_2024q3 | FOR VALUES FROM ('2024-07-01') TO ('2024-10-01')
```

That is the query to remember. The bound is held as an expression and printed back to you in the syntax you wrote it in, which makes it the quickest way to find out what a partitioned table actually covers on a server you have never seen before.

Notice what the three bounds have in common: the upper bound of one is the lower bound of the next. That is deliberate and it is the only way to tile a range without gaps or overlaps, because the bounds are half-open, which gets a section of its own below.

```console runnable
$ psql -tAq -c "select relname || ' | relkind ' || relkind::text || ' | ' || pg_relation_size(oid) || ' bytes' from pg_class where relname like 'rp_e%' and relkind in ('p', 'r') order by 1"
rp_e | relkind p | 0 bytes
rp_e_2024q1 | relkind r | 0 bytes
rp_e_2024q2 | relkind r | 0 bytes
rp_e_2024q3 | relkind r | 0 bytes
```

The parent has a different kind in the catalog, p for partitioned table, and the partitions have the ordinary r. And the parent has no storage at all, which is what the zero means: not an empty table but no file. Every byte of a partitioned table is in its partitions, which is why [[physical-storage]] has nothing to say about a parent, and why a backup tool walks the partitions.

## Where a row goes

Nothing above inserted anything. Now nine hundred rows spread over the first nine months of the year, inserted into the parent.

```console runnable
$ psql -q -c "insert into rp_e (at, amount) select date '2024-01-01' + (g % 273), (g % 100) + 1 from generate_series(1, 900) g" -c "analyze rp_e"
```

The insert names the parent and says nothing about partitions, which is the whole point: the application does not know the table is partitioned. The server evaluates the partition key of each row and finds the partition whose bound contains it.

```console runnable
$ psql -tAq -c "select tableoid::regclass || ' | ' || count(*) from rp_e group by tableoid order by 1"
rp_e_2024q1 | 354
rp_e_2024q2 | 273
rp_e_2024q3 | 273
```

Every row went somewhere, and the three counts add up to nine hundred. The first quarter has more than the others because it has more days in the range the insert generated, which is a reminder that the partitions of a range-partitioned table are equal in width and not in size.

The column in that query is the system column that holds the table a row came from, cast to a name. On an ordinary table it is a constant and of no interest. On a partitioned table it is the answer to the question this lesson keeps asking, and it is the only honest way to find out where a row went.

```console runnable
$ psql -tAq -c "select count(*) from rp_e_2024q2"
273
```

A partition is a table, so you can read it directly, and the count matches what the parent said about it. That is useful for maintenance and it is also how a mistake happens, because writing directly to a partition skips nothing: the bound is enforced as a constraint, as the section after next shows.

```console runnable
$ psql -tAq -c "select relname || ' | ' || (pg_relation_size(oid) / 8192) || ' pages' from pg_class where relname like 'rp_e%' and relkind in ('p', 'r') order by 1"
rp_e | 0 pages
rp_e_2024q1 | 2 pages
rp_e_2024q2 | 2 pages
rp_e_2024q3 | 2 pages
```

Two pages each for the quarters that hold two hundred and seventy-three rows, and still nothing for the parent.

## No partition for this row

```console runnable
$ psql -c "insert into rp_e (at, amount) values ('2024-12-25', 501)"
ERROR:  no partition of relation "rp_e" found for row
DETAIL:  Partition key of the failing row contains (at) = (2024-12-25).
```

This is the error you will see most. There is no partition covering December because nobody created one, and PostgreSQL will not invent one, silently drop the row or put it anywhere else. The DETAIL line names the partition key of the failing row, which is exactly the information you need to decide which partition to create.

This is the thing that makes partitioning an operational commitment rather than a schema decision. A table partitioned by month needs next month's partition to exist before next month, which means a scheduled job, a trigger or the default partition described below. A partitioned table that runs out of partitions stops accepting writes.

## Partitions may not overlap

```console runnable
$ psql -c "create table rp_e_bad partition of rp_e for values from ('2024-03-01') to ('2024-05-01')"
ERROR:  partition "rp_e_bad" would overlap partition "rp_e_2024q1"
LINE 1: ...table rp_e_bad partition of rp_e for values from ('2024-03-0...
                                                             ^
```

A row has to have exactly one home, so a bound that would cover a date some other partition already covers is rejected at creation. The check is on the bounds and not on the rows, so it fails even when both partitions are empty, and it names the partition it collided with.

## The bound is a constraint on the partition itself

```console runnable
$ psql -c "insert into rp_e_2024q1 (at, amount) values ('2024-05-01', 502)"
ERROR:  new row for relation "rp_e_2024q1" violates partition constraint
DETAIL:  Failing row contains (902, 2024-05-01, 502).
```

The insert went straight to the first quarter's table and was refused, because the bound is also an ordinary check on that table. It is not a hint used by the routing and ignored otherwise: the partition is incapable of holding a row that does not belong in it, whoever writes it and however they write it. [[constraints]] covers the general machinery; the partition constraint is the same thing created for you.

One detail in that DETAIL line is worth knowing. The failing row already has an identity value, 902 here, and that value is gone: a sequence does not roll back. Nine hundred rows are in the table and the next successful insert gets 903.

## The default partition

A range-partitioned table can have one partition with no bound, which takes every row no other partition wants.

```console runnable
$ psql -c "create table rp_e_rest partition of rp_e default"
CREATE TABLE
```

```console runnable
$ psql -q -c "insert into rp_e (at, amount) values ('2024-12-25', 501)" -c "insert into rp_e (at, amount) values ('2023-06-01', 502)"
```

```console runnable
$ psql -tAq -c "select tableoid::regclass || ' | ' || at from rp_e where amount in (501, 502) order by at"
rp_e_rest | 2023-06-01
rp_e_rest | 2024-12-25
```

Both strays landed in it, one from before the first quarter and one from after the last, which is the point of it: a default partition is not a sentinel for the future, it is a sentinel for everything.

A default partition turns the no-partition-found error into silence, and whether that is what you want is a real decision rather than an obvious improvement. On a table where a missing partition would mean lost writes, it is a safety net you drain on a schedule. On a table where the key is supposed to be in a known range, it is a place for bad data to accumulate unnoticed. And it has a cost that only shows up the next time you add a partition.

```console runnable
$ psql -c "create table rp_e_2024q4 partition of rp_e for values from ('2024-10-01') to ('2025-01-01')"
ERROR:  updated partition constraint for default partition "rp_e_rest" would be violated by some row
```

That is the one nobody expects. The default partition now holds a row for December, and the new partition claims December, so the two would overlap in content even though their bounds do not. Before it can create the partition, the server has to prove no row in the default belongs in the new range, which means scanning the default partition, and if it finds one, the whole statement fails. On a default partition with a hundred million rows in it, that scan is the outage.

The way out is to move the offending rows out of the default first, which here means deleting one row.

```console runnable
$ psql -q -c "delete from rp_e where amount = 501" && psql -c "create table rp_e_2024q4 partition of rp_e for values from ('2024-10-01') to ('2025-01-01')"
CREATE TABLE
```

So the rule for a default partition is to keep it empty. Monitor its row count, and when something turns up in it, create the partition that should have taken the row and move the row across in a transaction.

## The bounds are half-open

The lower bound of a range partition is inclusive and the upper bound is exclusive. That is one sentence and it is the source of an entire genre of bug, so here it is demonstrated rather than asserted.

```console runnable
$ psql -q -c "insert into rp_e (at, amount) values ('2024-03-31', 601)" -c "insert into rp_e (at, amount) values ('2024-04-01', 602)"
```

```console runnable
$ psql -tAq -c "select tableoid::regclass || ' | ' || at from rp_e where amount in (601, 602) order by at"
rp_e_2024q1 | 2024-03-31
rp_e_2024q2 | 2024-04-01
```

The thirty-first of March is in the first quarter and the first of April is in the second, which is what you want and what the arithmetic of a date range should be. The alternative convention, both ends inclusive, cannot tile a continuous type at all: there is no date between the thirty-first of March and the first of April, but there are timestamps, and a table partitioned by timestamp with inclusive upper bounds would reject every row in the last second of the quarter.

This is the same half-open range as the sargable rewrite in [[query-tuning]], and for the same reason. Greater than or equal to the start, strictly less than the next start, everywhere.

## A row that moves

A range partition is chosen by the key, so changing the key can change the partition.

```console runnable
$ psql -tAq -c "select id || ' | ' || tableoid::regclass || ' | ' || at from rp_e where amount = 602"
906 | rp_e_2024q2 | 2024-04-01
```

```console runnable
$ psql -q -c "update rp_e set at = '2024-08-15' where amount = 602"
```

```console runnable
$ psql -tAq -c "select id || ' | ' || tableoid::regclass || ' | ' || at from rp_e where amount = 602"
906 | rp_e_2024q3 | 2024-08-15
```

Same row, same identity value, different table. PostgreSQL implements that as a delete from the one partition and an insert into the other, which has consequences worth knowing: the row gets a new physical location, so a cursor over the old partition will not see it again, and any trigger on either partition fires accordingly.

Row movement has been automatic since PostgreSQL 11. Before that the update failed, and you will still find advice on the internet that says it does. It does not.

## Reading the parent

```console runnable
$ psql -c "explain (costs off) select count(*) from rp_e where at >= '2024-04-01' and at < '2024-07-01'"
                                 QUERY PLAN                                 
----------------------------------------------------------------------------
 Aggregate
   ->  Seq Scan on rp_e_2024q2 rp_e
         Filter: ((at >= '2024-04-01'::date) AND (at < '2024-07-01'::date))
(3 rows)
```

The plan mentions one partition. The server worked out from the predicate that the other three cannot contain a matching row and removed them from the plan entirely, which is the whole reason to partition by the column your queries filter on. That is partition pruning and the lesson after next is about nothing else, including the ways to prevent it by accident.

```console runnable
$ psql -c "explain (costs off) select count(*) from rp_e where amount = 602"
                 QUERY PLAN                 
--------------------------------------------
 Aggregate
   ->  Append
         ->  Seq Scan on rp_e_2024q1 rp_e_1
               Filter: (amount = 602)
         ->  Seq Scan on rp_e_2024q2 rp_e_2
               Filter: (amount = 602)
         ->  Seq Scan on rp_e_2024q3 rp_e_3
               Filter: (amount = 602)
         ->  Seq Scan on rp_e_2024q4 rp_e_4
               Filter: (amount = 602)
         ->  Seq Scan on rp_e_rest rp_e_5
               Filter: (amount = 602)
(12 rows)
```

With a predicate on a column that is not the key, nothing can be excluded, and the plan is an Append over every partition. The scans are independent so the total work is the same as one scan of the same rows, plus a little per partition. This is the cost of partitioning on the read side: a query that does not mention the key touches every partition, and with a thousand partitions the planning alone becomes measurable. [[explain-and-the-planner]] covers the Append node; the number of partitions is the thing to keep moderate, and the usual advice of a few dozen to a few hundred comes from exactly this.

## Open-ended ends

A range needs two bounds, and two keywords stand in for the ends of the type.

```console runnable
$ psql -c "create table rp_b (at date not null, v int) partition by range (at)" -c "create table rp_b_old partition of rp_b for values from (minvalue) to ('2024-01-01')" -c "create table rp_b_2024 partition of rp_b for values from ('2024-01-01') to ('2025-01-01')" -c "create table rp_b_new partition of rp_b for values from ('2025-01-01') to (maxvalue)"
CREATE TABLE
CREATE TABLE
CREATE TABLE
CREATE TABLE
```

```console runnable
$ psql -q -c "insert into rp_b values ('1999-12-31', 1), ('2024-06-15', 2), ('2031-01-01', 3)"
```

```console runnable
$ psql -tAq -c "select tableoid::regclass || ' | ' || at from rp_b order by at"
rp_b_old | 1999-12-31
rp_b_2024 | 2024-06-15
rp_b_new | 2031-01-01
```

MINVALUE and MAXVALUE are not values, they are instructions to the comparison: a bound of MINVALUE is below everything and MAXVALUE is above everything. A table with partitions from MINVALUE to the start of the current year, the year itself, and from the end of the year to MAXVALUE covers the whole type with three partitions and can never raise the no-partition error. Note that this is a different thing from a default partition: these partitions have bounds, so they prune, and a query for 1999 reads only the first one.

## A key of two columns

A range key may have several columns, and then the bounds are compared the way a tuple is compared: by the first column, and only on a tie by the second.

```console runnable
$ psql -c "create table rp_c (y int not null, q int not null, v int) partition by range (y, q)" -c "create table rp_c_a partition of rp_c for values from (2024, 1) to (2024, 3)" -c "create table rp_c_b partition of rp_c for values from (2024, 3) to (2025, 1)"
CREATE TABLE
CREATE TABLE
CREATE TABLE
```

```console runnable
$ psql -q -c "insert into rp_c values (2024, 2, 1), (2024, 4, 2), (2024, 12, 3)"
```

```console runnable
$ psql -tAq -c "select tableoid::regclass || ' | ' || y || ' ' || q from rp_c order by q"
rp_c_a | 2024 2
rp_c_b | 2024 4
rp_c_b | 2024 12
```

The second row, year 2024 and quarter 4, is above the bound of the first partition because the comparison is lexicographic: the pair 2024 and 4 is greater than the pair 2024 and 3. The third row, quarter 12, is in the same partition, because the second partition's upper bound is the pair 2025 and 1, and anything in 2024 is below it however large the second column.

```console runnable
$ psql -c "insert into rp_c values (2025, 1, 4)"
ERROR:  no partition of relation "rp_c" found for row
DETAIL:  Partition key of the failing row contains (y, q) = (2025, 1).
```

And the pair 2025 and 1 is exactly the upper bound, which is exclusive, so there is no partition for it. A multi-column range key is the right choice when the natural key really is a pair, such as a year and a period, and it is the wrong choice when you expected each column to be partitioned independently, which is not what this does.

## Emptying and dropping

```console runnable
$ psql -q -c "truncate rp_e_2024q1" && psql -tAq -c "select tableoid::regclass || ' | ' || count(*) from rp_e group by tableoid order by 1"
rp_e_2024q2 | 273
rp_e_2024q3 | 274
rp_e_rest | 1
```

A truncate of one partition empties that partition and leaves the others alone, and the parent sees the result immediately because the parent is only a view onto its partitions. A truncate of the parent empties all of them.

```console runnable
$ psql -c "drop table rp_e_2024q3"
DROP TABLE
```

```console runnable
$ psql -tAq -c "select count(*) || ' partitions left' from pg_inherits where inhparent = 'rp_e'::regclass" -c "select count(*) || ' rows left' from rp_e"
4 partitions left
274 rows left
```

Dropping a partition is a drop of a table, which is instant, takes a brief exclusive lock on the parent, and takes the rows with it. This is the operation that makes partitioning worth the trouble: deleting the oldest quarter from an unpartitioned table of four hundred million rows is a long transaction that writes as much as it deletes and leaves the space behind in the table; dropping a partition is a file unlink.

If you want the rows to survive, detach it instead, which turns the partition into an ordinary free-standing table. That is the next lesson but one, along with the locking.

## MySQL

MySQL has had partitioning since version 5.1 and the vocabulary is almost the same. The differences worth knowing are in the keys, in the spelling of the bounds, and in the fact that MySQL can address a partition by name in a plain statement.

```console runnable
$ mysql learner -N -B --raw -e "create table rp_mx (id int not null primary key, at date not null) engine = innodb partition by range columns(at) (partition p1 values less than ('2024-04-01'))"
ERROR 1503 (HY000) at line 1: A PRIMARY KEY must include all columns in the table's partitioning function (prefixed columns are not considered).
```

The same rule as PostgreSQL, said more plainly: every unique key has to contain every partitioning column. The parenthetical is a real limit, since a prefix of a column does not count.

```console runnable
$ mysql learner -N -B --raw -e "create table rp_mx (id int not null, at date not null, primary key (id)) engine = innodb partition by range (at) (partition p1 values less than ('2024-04-01'))"
ERROR 1697 (HY000) at line 1: VALUES value for partition 'p1' must have type INT
```

And here is the difference in spelling. Plain RANGE in MySQL partitions on an integer expression, so a date column has to be wrapped in a function such as TO_DAYS or YEAR, which is why so much older MySQL schema has TO_DAYS in it. RANGE COLUMNS, added in 5.5, takes the columns themselves and compares them with their own type, which is both clearer and what you want for a date.

```console runnable
$ mysql learner -N -B --raw -e "create table rp_m (id int not null auto_increment, at date not null, amount int not null, primary key (id, at)) engine = innodb partition by range columns(at) (partition p2024q1 values less than ('2024-04-01'), partition p2024q2 values less than ('2024-07-01'), partition p2024q3 values less than ('2024-10-01'))" && mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 1000; insert into rp_m (at, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 900) select date_add('2024-01-01', interval (n % 273) day), (n % 100) + 1 from s;" && echo rows loaded
rows loaded
```

The bounds are written as a ceiling per partition rather than a pair, which is the other spelling difference. VALUES LESS THAN is the exclusive upper bound, and the lower bound is implicit: it is whatever the previous partition's ceiling was. That means the partitions have to be declared in ascending order and that there are no gaps, ever, which is a tidier model than PostgreSQL's and a less flexible one.

```console runnable
$ mysql learner -N -B --raw -e "select 'p2024q1', count(*) from rp_m partition (p2024q1) union all select 'p2024q2', count(*) from rp_m partition (p2024q2) union all select 'p2024q3', count(*) from rp_m partition (p2024q3)" | awk -F'\t' '{print $1 " | " $2 " rows"}'
p2024q1 | 354 rows
p2024q2 | 273 rows
p2024q3 | 273 rows
```

The same nine hundred rows split the same way, counted here with a clause PostgreSQL has no equivalent of: naming the partition in the FROM clause. It is a maintenance convenience and occasionally a performance one, and it is also the easiest way to prove routing without a system column.

```console runnable
$ mysql learner -N -B --raw -e "insert into rp_m (at, amount) values ('2024-12-25', 501)"
ERROR 1526 (HY000) at line 1: Table has no partition for value from column_list
```

The same error as PostgreSQL's, differently worded.

```console runnable
$ mysql learner -N -B --raw -e "alter table rp_m add partition (partition pmax values less than (maxvalue))" && mysql learner -N -B --raw -e "insert into rp_m (at, amount) values ('2024-12-25', 501)" && mysql learner -N -B --raw -e "select 'pmax', count(*) from rp_m partition (pmax)" | awk -F'\t' '{print $1 " | " $2 " rows"}'
pmax | 1 rows
```

MySQL has no default partition. What it has instead is a final partition whose ceiling is MAXVALUE, which does the same job with the same caution attached, and the same difficulty when you later want to split it: you cannot add a partition after a MAXVALUE partition, you have to reorganize it.

```console runnable
$ mysql learner -N -B --raw -e "select partition_name, partition_method, partition_description from information_schema.partitions where table_name = 'rp_m' order by partition_ordinal_position" | awk -F'\t' '{print $1 " | " $2 " | less than " $3}'
p2024q1 | RANGE COLUMNS | less than '2024-04-01'
p2024q2 | RANGE COLUMNS | less than '2024-07-01'
p2024q3 | RANGE COLUMNS | less than '2024-10-01'
pmax | RANGE COLUMNS | less than MAXVALUE
```

The catalog view is the counterpart of the PostgreSQL query above, and it reports the method and the ceiling of each partition. The row count column in that view also exists and is an estimate for InnoDB, which is why the counts above were taken with an actual count instead.

```console runnable
$ mysql learner -N -B --raw -e "explain select count(*) from rp_m where at >= '2024-04-01' and at < '2024-07-01'" | awk -F'\t' '{print "partitions " $4 " | type " $5 " | key " $7}'
partitions p2024q2 | type index | key PRIMARY
```

The partitions column is MySQL's pruning report, and it names the one partition this query will read. It is on by default and it is a column of the ordinary EXPLAIN output, which makes it rather easier to check than PostgreSQL's, where you read the plan tree and count the nodes.

```console runnable
$ mysql learner -N -B --raw -e "explain select count(*) from rp_m where amount = 41" | awk -F'\t' '{print "partitions " $4 " | type " $5}'
partitions p2024q1,p2024q2,p2024q3,pmax | type ALL
```

And with a predicate on a non-key column, the same column lists all four partitions and the access type is a full scan. The parallel with the Append plan above is exact.

## SQLite

SQLite has no partitioning. There is no partitioning clause, no partition key and no routing, and nothing to turn on. What people build instead is a table per range plus a view that unions them, and it is worth seeing because it shows what the server-side feature is actually doing for you.

```console runnable
$ sqlite3 rp.db "create table t2024q1 (at text not null check (at >= '2024-01-01' and at < '2024-04-01'), v int)" "create table t2024q2 (at text not null check (at >= '2024-04-01' and at < '2024-07-01'), v int)" "create view t as select * from t2024q1 union all select * from t2024q2" "insert into t2024q1 values ('2024-02-01', 1), ('2024-03-01', 2)" "insert into t2024q2 values ('2024-05-01', 3)" "select count(*) from t"
3
```

Three rows across two tables, read through one name. The CHECK constraints are doing by hand what a partition bound does for free, and they work.

```console runnable
$ sqlite3 rp.db "insert into t2024q1 values ('2024-05-01', 9)"
Error: stepping, CHECK constraint failed: at >= '2024-01-01' and at < '2024-04-01' (19)
```

So the writing side of the imitation holds: a row cannot be put in the wrong table. What the imitation does not give you is the routing, because an insert has to name the table, and the application has to work out which one. That is the piece a partitioned table provides.

```console runnable
$ sqlite3 rp.db "explain query plan select count(*) from t where at >= '2024-04-01'"
QUERY PLAN
|--CO-ROUTINE t
|  `--COMPOUND QUERY
|     |--LEFT-MOST SUBQUERY
|     |  `--SCAN t2024q1
|     `--UNION ALL
|        `--SCAN t2024q2
`--SCAN t
```

And this is the piece that cannot be imitated at all. The query has a predicate that excludes the first table entirely, and the plan scans both. SQLite does not use a CHECK constraint to eliminate a branch of a compound query, so every read of the view reads every table, which is the opposite of the point of partitioning.

```console runnable
$ sqlite3 rp.db "insert into t values ('2024-02-15', 4)"
Error: in prepare, cannot modify t because it is a view
```

Nor can you write through the view, since a view over a compound query is not updatable and SQLite has no automatic rule for one. A trigger on the view can route the insert, which is the usual completion of this pattern, and at that point you have written a partitioning layer in SQL.

The honest summary for SQLite is that the pattern buys you a cheap drop of old data, which is the main operational benefit of partitioning, and buys you nothing on the read path. If a SQLite database has grown to the point where you want partitioning, separate database files attached together is the more usual answer, and that belongs with [[other-engines]].

## What to remember

A partitioned table is declared with a strategy and a key, and it has no storage of its own. Every row is in exactly one partition, and each partition is an ordinary table.

Every unique constraint on a partitioned table must contain every column of the partition key, because uniqueness is enforced by a per-partition index. This usually changes the primary key you would otherwise have chosen.

The partitions are tiled with half-open bounds: the lower bound is inclusive, the upper bound is exclusive, and the upper bound of one partition is the lower bound of the next.

The system column tableoid, cast to regclass, is how you prove which partition a row went to. The bounds of every partition are in the catalog, printed back as the syntax you wrote.

Four things go wrong, and all four produce a clear error. A row outside every bound is rejected rather than stored anywhere. A new partition that overlaps an existing one is rejected at creation. A direct write to the wrong partition is rejected by the partition's own constraint. And a new partition whose range intersects rows already in the default partition is rejected after a scan of that default partition.

A default partition takes everything no other partition wants, which is a safety net on a table that must never reject a write and a quiet dumping ground on a table whose key should be in range. Keep it empty.

MINVALUE and MAXVALUE are bounds that mean below everything and above everything. Three partitions using them cover the whole type and still prune, which a default partition does not.

An update that changes the partition key moves the row, as a delete and an insert, automatically.

A query with a predicate on the key reads one partition. A query without one reads every partition, as an Append, which is the cost of the whole design and the reason to keep the partition count in the dozens or low hundreds.

Dropping a partition is a drop of a table, which is the fast delete that partitioning exists to provide.

MySQL has the same key rule and writes its bounds as a ceiling per partition in ascending order, needs RANGE COLUMNS to partition on a date directly, has no default partition but a MAXVALUE one, can name a partition in a FROM clause, and reports pruning in a column of EXPLAIN. SQLite has none of it, and the tables-and-a-view imitation gives you the cheap drop and no pruning at all.
```quiz
id: rp-q1
question: A partitioned table refused a primary key on the identity column alone and asked for the partition key to be included. Why can it not enforce that key?
options:
  - text: Uniqueness is enforced by an index, each partition has its own, and no index spans all of them
    correct: true
  - text: The identity column is not unique across partitions because each partition has its own sequence
    why: The sequence belongs to the parent and is shared, so the values are distinct. The problem is enforcing that, not generating it.
  - text: A partitioned table cannot have a primary key at all
    why: It can, and this one does. The constraint is on which columns the key may contain.
  - text: The key would have to be checked on every insert, which would be too slow
    why: It is checked on every insert of any table with a key. The question is whether it can be checked at all.
explain: Two rows with the same key value would have to be in the same partition for a per-partition index to find the clash. Including the whole partition key is what guarantees that.
```
```quiz
id: rp-q2
question: The parent of three partitions holding nine hundred rows reported a relation size of zero bytes. What does that mean?
options:
  - text: The parent has no storage of its own; every row is in a partition
    correct: true
  - text: The size is reported after a vacuum and has not been updated yet
    why: It is read from the file system, not from statistics. There is no file.
  - text: The rows are stored in the parent but compressed to nothing
    why: Nine hundred rows do not compress to zero. The parent holds no rows at any time.
  - text: The function does not work on partitioned tables and returns zero
    why: It worked on the partitions in the same query and returned their real sizes.
explain: The parent is a routing definition with a kind of its own in the catalog. The bytes are all in the partitions, which is also why a backup walks them.
```
```quiz
id: rp-q3
question: Nine hundred rows were inserted into the parent with no mention of a partition. How do you find out where a given row went?
options:
  - text: Select the system column tableoid cast to a relation name
    correct: true
  - text: Read the partition bounds and work it out from the row's key
    why: That tells you where it should be. The system column tells you where it is, which is what you want when something has gone wrong.
  - text: Query each partition in turn until one returns the row
    why: That works and is what the system column saves you. It also does not scale past a handful of partitions.
  - text: The parent stores the partition name in a hidden column you can select by name
    why: There is no such column. What exists is the table identifier of the row's origin.
explain: Every row has a tableoid, and on a partitioned table it is the partition the row is in. Cast to regclass it prints the partition name.
```
```quiz
id: rp-q4
question: An insert of a December row into a table whose partitions cover January to September failed. What did the server do with the row?
options:
  - text: Nothing; the statement failed and the row was not stored anywhere
    correct: true
  - text: It created a partition for December automatically
    why: Partitions are never created by an insert. That is what makes a partitioned table an operational commitment.
  - text: It stored the row in the last partition, since that one is nearest
    why: A partition cannot hold a row outside its bounds, whatever route the row takes.
  - text: It stored the row in the parent, which is why the parent exists
    why: The parent has no storage at all. Its size was zero before the insert and after it.
explain: The error names the relation and the DETAIL line names the key of the failing row, which is the information you need to decide which partition to create.
```
```quiz
id: rp-q5
question: With quarterly partitions, a row dated the thirty-first of March went to the first quarter and a row dated the first of April went to the second. What rule produced that?
options:
  - text: The lower bound is inclusive and the upper bound is exclusive, so the first of April belongs only to the partition that starts on it
    correct: true
  - text: Each date is compared against the midpoint of the range
    why: Only the bounds are compared, and the comparison is the same whether the value is near a bound or in the middle.
  - text: Both bounds are inclusive and the first matching partition wins
    why: If both were inclusive the two bounds would collide and the creation of the second partition would have been rejected as overlapping.
  - text: The upper bound is inclusive, so the thirty-first of March is in the first quarter for that reason
    why: It is in the first quarter because it is below the exclusive upper bound. An inclusive upper bound would make the quarters overlap.
explain: Half-open bounds are the only convention that tiles a continuous type. With an inclusive upper bound a timestamp in the last second of the quarter would belong to two partitions, or to neither.
```
```quiz
id: rp-q6
question: An insert aimed directly at the first quarter's table, with a May date, was rejected for violating a partition constraint. What does that tell you?
options:
  - text: The bound is an ordinary constraint on the partition, enforced however the row arrives
    correct: true
  - text: Writing directly to a partition is forbidden and the error says so
    why: Writing directly to a partition is allowed, and a row that belongs in it is accepted. Only the wrong row is refused.
  - text: The routing ran again and sent the row to the second quarter instead
    why: There is no routing on a direct write. The statement named one table and that table refused the row.
  - text: The parent's constraint was inherited and applies to the statement
    why: The constraint belongs to the partition, created for it from its bound.
explain: Routing finds the right partition, and the constraint makes it impossible for a partition to hold the wrong row. The second is what makes the first trustworthy.
```
```quiz
id: rp-q7
question: Creating a fourth-quarter partition failed because the default partition would be violated by some row. What had happened?
options:
  - text: A row dated in the fourth quarter was already in the default partition, so the two would overlap in content
    correct: true
  - text: The default partition's bound overlaps every range by definition
    why: A default partition has no bound, which is why it may coexist with any of them. The conflict is about rows, not bounds.
  - text: The default partition has to be dropped before any new partition is added
    why: Partitions were added alongside it without complaint before a stray row arrived. The row is the problem.
  - text: The server cannot create a partition while any other partition holds rows
    why: Every partition held rows at that point, and only the default one caused the failure.
explain: The server has to prove no row in the default belongs in the new range, which means scanning it. On a large default partition that scan is the outage, which is why you keep it empty.
```
```quiz
id: rp-q8
question: A query filtering on the partition key planned one partition, and a query filtering on another column planned an Append over all four. What is the lesson for the design?
options:
  - text: Partition on the column your queries filter on, and keep the partition count moderate because queries that do not mention it touch every partition
    correct: true
  - text: Add an index on the other column so that query prunes too
    why: An index makes each partition's scan cheaper. It cannot tell the planner that a partition holds no matching row, which is what pruning needs.
  - text: The Append plan is a sign the partitions are too large
    why: It appears whatever the sizes. It appears because the predicate says nothing about the key.
  - text: Both plans do the same work, so the choice of key does not matter for reading
    why: One read a quarter of the data and one read all of it, plus the planning for every partition.
explain: Pruning is the read-side payoff and it depends entirely on the predicate mentioning the key. Everything else gets the Append, whose cost grows with the number of partitions.
```
```quiz
id: rp-q9
question: SQLite has no partitioning, and the usual imitation is a table per range with CHECK constraints plus a view that unions them. What does the imitation not give you?
options:
  - text: Pruning; a query with a predicate that excludes one table still scans both
    correct: true
  - text: The constraints, since SQLite does not enforce a CHECK on insert
    why: It does, and the wrong row was refused by it. The writing side of the imitation works.
  - text: A single name to read through, since a view cannot union two tables
    why: The view unioned them and returned every row through one name.
  - text: The cheap drop of old data, which is the main reason to partition
    why: Dropping one of the tables is a drop of a table, which is exactly as cheap as dropping a partition.
explain: SQLite does not use a CHECK constraint to eliminate a branch of a compound query, so every read of the view reads every table. The imitation buys the cheap drop and nothing on the read path.
```
```mistakes
- claim: A partitioned table can have whatever primary key an ordinary table can.
  reality: Every unique constraint must contain every partition key column, because uniqueness is enforced by a per-partition index.
- claim: The parent holds the rows and the partitions are an index over them.
  reality: The parent has no storage. Its relation size was zero with nine hundred rows in the table.
- claim: A row outside every partition's range goes to the nearest partition.
  reality: The insert fails. A partition cannot hold a row outside its own bounds.
- claim: A missing partition is created when it is first needed.
  reality: Nothing creates partitions. A table partitioned by month stops accepting writes when next month arrives without one.
- claim: Both ends of a range bound are inclusive.
  reality: The lower bound is inclusive and the upper bound is exclusive. The first of April is in the quarter that starts on it.
- claim: The partition bound only matters to the routing, so a direct write to a partition bypasses it.
  reality: The bound is a constraint on the partition. A May row aimed at the first quarter's table was refused by that table.
- claim: A default partition is a free safety net.
  reality: It silences the missing-partition error and it blocks the creation of any partition whose range intersects rows it already holds, after scanning itself to find out.
- claim: Changing the partition key of a row fails, so you delete and reinsert.
  reality: The update moves the row between partitions, and has done since PostgreSQL 11.
- claim: Partitioning makes every query faster.
  reality: Only queries whose predicate mentions the key prune. The rest become an Append over every partition, which is why a thousand partitions is a planning problem.
- claim: MySQL partitions a date column with plain RANGE.
  reality: Plain RANGE needs an integer expression, which is why older schemas wrap the column in TO_DAYS. RANGE COLUMNS compares the column in its own type.
```
## Practice

```task
id: rp-partition-and-prove-it
title: "Partition a table and prove the routing"
goal: |
  Build a table partitioned by range on a date, with two quarterly partitions, and prove where its rows went. Write four files.

  1. `bounds.txt` -- one line per partition, `name | bound`, in name order, where the bound is the stored expression printed back.
  2. `routing.txt` -- one line per partition, `name | count`, in name order, after inserting one row for each of the first hundred and eighty days of 2025.
  3. `err.txt` -- the first line of the error from inserting a row dated the fifteenth of July.
  4. `parent.txt` -- the line `p | 0 bytes`, built from the parent's kind in the catalog and its relation size.

  The table is `rq_a` with an identity column, a date column `at`, an integer `amount`, and quarterly partitions covering January to March and April to June.
folder: /home/learner/lab/rp-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists rq_a cascade" > /dev/null
hints:
  - "A primary key on a partitioned table has to contain every partition key column, so the key here is the pair."
  - "The bound of a partition is stored as an expression; pg_get_expr over relpartbound prints it, and pg_inherits is how you find the partitions of a parent."
  - "The system column tableoid, cast to regclass, is the partition a row is in. Group by it, not by the ordinal of an expression."
checks:
  - name: the bounds are tiled
    run: cd /home/learner/lab/rp-lab/one && test -s bounds.txt && cat bounds.txt
    expect: |
      rq_a_q1 | FOR VALUES FROM ('2025-01-01') TO ('2025-04-01')
      rq_a_q2 | FOR VALUES FROM ('2025-04-01') TO ('2025-07-01')
  - name: every row was routed
    run: cd /home/learner/lab/rp-lab/one && test -s routing.txt && cat routing.txt
    expect: |
      rq_a_q1 | 90
      rq_a_q2 | 90
  - name: and a row outside them was refused
    run: cd /home/learner/lab/rp-lab/one && test -s err.txt && cat err.txt
    match: 'ERROR: +no partition of relation "rq_a" found for row'
  - name: the parent holds no bytes
    run: cd /home/learner/lab/rp-lab/one && test -s parent.txt && cat parent.txt
    expect: |
      p | 0 bytes
solution: |
  cd /home/learner/lab/rp-lab/one
  rm -f bounds.txt routing.txt err.txt parent.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists rq_a cascade" -c "create table rq_a (id bigint generated always as identity, at date not null, amount int not null, primary key (id, at)) partition by range (at)" -c "create table rq_a_q1 partition of rq_a for values from ('2025-01-01') to ('2025-04-01')" -c "create table rq_a_q2 partition of rq_a for values from ('2025-04-01') to ('2025-07-01')" > /dev/null
  psql -tAq -c "select c.relname || ' | ' || pg_get_expr(c.relpartbound, c.oid) from pg_class c join pg_inherits i on i.inhrelid = c.oid where i.inhparent = 'rq_a'::regclass order by c.relname" > bounds.txt
  psql -q -c "insert into rq_a (at, amount) select '2025-01-01'::date + g, g from generate_series(0, 179) g" > /dev/null
  psql -tAq -c "select tableoid::regclass || ' | ' || count(*) from rq_a group by tableoid order by 1" > routing.txt
  psql -q -c "insert into rq_a (at, amount) values ('2025-07-15', 1)" 2>&1 | head -1 > err.txt
  psql -tAq -c "select relkind::text || ' | ' || pg_relation_size(oid) || ' bytes' from pg_class where relname = 'rq_a'" > parent.txt
```

```task
id: rp-the-four-edges
title: "The edges of a range"
goal: |
  Build a table `rq_b` with an integer `id`, a date `at`, quarterly partitions covering January to March and April to June, and a default partition named `rq_b_rest`. Then meet the edges. Write four files.

  1. `edge.txt` -- two lines, `id | partition`, for a row dated the thirty-first of March and a row dated the first of April.
  2. `wrong.txt` -- the first line of the error from inserting a row dated the first of May directly into the first quarter's table.
  3. `blocked.txt` -- the first line of the error from creating a third-quarter partition while a row dated the first of August sits in the default partition.
  4. `moved.txt` -- the line `before <partition> | after <partition>` for the row dated the first of April, read before and after its date is changed to the first of February.
folder: /home/learner/lab/rp-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists rq_b cascade" > /dev/null
hints:
  - "A default partition is written as the keyword default where the bounds would go."
  - "The errors are on standard error, so redirect before taking the first line."
  - "Read the partition of the row into a shell variable before the update and into another one after it."
checks:
  - name: the upper bound is exclusive
    run: cd /home/learner/lab/rp-lab/two && test -s edge.txt && cat edge.txt
    expect: |
      1 | rq_b_q1
      2 | rq_b_q2
  - name: a partition refuses a row that is not its own
    run: cd /home/learner/lab/rp-lab/two && test -s wrong.txt && cat wrong.txt
    match: 'ERROR: +new row for relation "rq_b_q1" violates partition constraint'
  - name: and a row in the default partition blocks the new one
    run: cd /home/learner/lab/rp-lab/two && test -s blocked.txt && cat blocked.txt
    match: 'ERROR: +updated partition constraint for default partition "rq_b_rest" would be violated by some row'
  - name: changing the key moves the row
    run: cd /home/learner/lab/rp-lab/two && test -s moved.txt && cat moved.txt
    expect: |
      before rq_b_q2 | after rq_b_q1
solution: |
  cd /home/learner/lab/rp-lab/two
  rm -f edge.txt wrong.txt blocked.txt moved.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists rq_b cascade" -c "create table rq_b (id int not null, at date not null) partition by range (at)" -c "create table rq_b_q1 partition of rq_b for values from ('2025-01-01') to ('2025-04-01')" -c "create table rq_b_q2 partition of rq_b for values from ('2025-04-01') to ('2025-07-01')" -c "create table rq_b_rest partition of rq_b default" > /dev/null
  psql -tAq -c "insert into rq_b values (1, '2025-03-31'), (2, '2025-04-01')" -c "select id || ' | ' || tableoid::regclass from rq_b order by id" > edge.txt
  psql -q -c "insert into rq_b_q1 values (3, '2025-05-01')" 2>&1 | head -1 > wrong.txt
  psql -q -c "insert into rq_b values (4, '2025-08-01')" > /dev/null
  psql -q -c "create table rq_b_q3 partition of rq_b for values from ('2025-07-01') to ('2025-10-01')" 2>&1 | head -1 > blocked.txt
  B=$(psql -tAq -c "select tableoid::regclass from rq_b where id = 2")
  psql -q -c "update rq_b set at = '2025-02-01' where id = 2" > /dev/null
  A=$(psql -tAq -c "select tableoid::regclass from rq_b where id = 2")
  echo "before $B | after $A" > moved.txt
```

```task
id: rp-the-other-engines
title: "The other engines"
goal: |
  A MySQL table `rq_m` is partitioned by range columns on a date with two partitions, covering January to March and April to June, and holds one row in each. A SQLite database `rq.db` imitates the same thing with two tables carrying CHECK constraints and a view that unions them, holding one row in the first quarter and two in the second.

  Find out what each engine does at the edges. Write four files.

  1. `merr.txt` -- the first line of the error from inserting a row dated the first of August into `rq_m`.
  2. `mparts.txt` -- one line per partition, `name | method | description`, in ordinal order, after adding a final partition `pmax` with no ceiling and inserting that August row.
  3. `mprune.txt` -- two lines, `the key predicate read <partitions>` and `the other predicate read <partitions>`, taken from the partitions column of a plain EXPLAIN of a count over the second quarter and of a count filtered on `amount`.
  4. `sview.txt` -- two lines, `the view holds N rows`, and the first line of the error SQLite gives when a row dated the first of May is inserted into the first quarter's table.
folder: /home/learner/lab/rp-lab/three
setup: |
  rm -f rq.db
  mysql learner -N -B --raw -e "drop table if exists rq_m; create table rq_m (id int not null, at date not null, amount int not null, primary key (id, at)) engine = innodb partition by range columns(at) (partition p2025q1 values less than ('2025-04-01'), partition p2025q2 values less than ('2025-07-01')); insert into rq_m (id, at, amount) values (1, '2025-02-01', 10), (2, '2025-05-01', 20); analyze table rq_m;" > /dev/null
  sqlite3 rq.db "create table rq_q1 (id int, at text not null check (at >= '2025-01-01' and at < '2025-04-01')); create table rq_q2 (id int, at text not null check (at >= '2025-04-01' and at < '2025-07-01')); create view rq_all as select * from rq_q1 union all select * from rq_q2; insert into rq_q1 values (1, '2025-02-01'); insert into rq_q2 values (2, '2025-05-01'), (3, '2025-06-01');"
hints:
  - "A partition with no ceiling is written with maxvalue where the value would go, and it is added with an alter."
  - "In the tabular EXPLAIN of the mysql client the fourth tab separated field is the partitions column."
  - "The sqlite3 shell writes its errors to standard error, so redirect before taking the first line."
checks:
  - name: MySQL has no partition for the row either
    run: cd /home/learner/lab/rp-lab/three && test -s merr.txt && cat merr.txt
    expect: |
      ERROR 1526 (HY000) at line 1: Table has no partition for value from column_list
  - name: the catalog lists the ceilings
    run: cd /home/learner/lab/rp-lab/three && test -s mparts.txt && cat mparts.txt
    expect: |
      p2025q1 | RANGE COLUMNS | '2025-04-01'
      p2025q2 | RANGE COLUMNS | '2025-07-01'
      pmax | RANGE COLUMNS | MAXVALUE
  - name: and EXPLAIN names the partitions it will read
    run: cd /home/learner/lab/rp-lab/three && test -s mprune.txt && cat mprune.txt
    expect: |
      the key predicate read p2025q2
      the other predicate read p2025q1,p2025q2,pmax
  - name: SQLite reads through the view and rejects the wrong row
    run: cd /home/learner/lab/rp-lab/three && test -s sview.txt && cat sview.txt
    expect: |
      the view holds 3 rows
      Error: stepping, CHECK constraint failed: at >= '2025-01-01' and at < '2025-04-01' (19)
solution: |
  cd /home/learner/lab/rp-lab/three
  rm -f merr.txt mparts.txt mprune.txt sview.txt
  mysql learner -N -B --raw -e "insert into rq_m (id, at, amount) values (3, '2025-08-01', 30)" 2>&1 | head -1 > merr.txt
  mysql learner -N -B --raw -e "alter table rq_m add partition (partition pmax values less than (maxvalue)); insert into rq_m (id, at, amount) values (3, '2025-08-01', 30);" > /dev/null
  mysql learner -N -B --raw -e "select partition_name, partition_method, partition_description from information_schema.partitions where table_name = 'rq_m' order by partition_ordinal_position" | awk -F'\t' '{print $1 " | " $2 " | " $3}' > mparts.txt
  K=$(mysql learner -N -B --raw -e "explain select count(*) from rq_m where at >= '2025-04-01' and at < '2025-07-01'" | awk -F'\t' '{print $4}')
  N=$(mysql learner -N -B --raw -e "explain select count(*) from rq_m where amount = 20" | awk -F'\t' '{print $4}')
  echo "the key predicate read $K" > mprune.txt
  echo "the other predicate read $N" >> mprune.txt
  C=$(sqlite3 rq.db "select count(*) from rq_all")
  E=$(sqlite3 rq.db "insert into rq_q1 values (9, '2025-05-01')" 2>&1 | head -1)
  echo "the view holds $C rows" > sview.txt
  echo "$E" >> sview.txt
```
