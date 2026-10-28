---
id: list-and-hash-partitioning
title: "List and hash partitioning"
summary: "The two other strategies. A list partition holds the values you name, which makes it the one for a column of codes; a hash partition holds whatever the hash sends it, which spreads a table evenly and prunes only on equality. With the null partition, the modulus rules, and what MySQL means by LIST COLUMNS and by KEY."
minutes: 50
objectives:
  - Partition a table by list and route rows by the values you named, including null
  - Partition a table by hash with a modulus and a remainder per partition, and read the spread
  - Say which predicates prune under each strategy and which do not
  - Know the rules each strategy adds, from one column for list to no default partition for hash
  - Say what MySQL calls both of them and why a date or a string needs the COLUMNS form
---

Range partitioning covers the case where the key has an order you want to slice: a date, a sequence number, a price. Two other strategies exist, for two other shapes of key.

List partitioning names the values. One partition holds the European country codes, another the North American ones, and a row goes where its value is named. It is the strategy for a column of codes, tenants, regions or statuses, where the values are a known set rather than a range.

Hash partitioning names nothing. You say how many pieces you want and the server hashes the key to decide which piece each row goes in. Nothing about a row's data tells you where it is, and that is the point: a hash spreads a table evenly whatever the distribution of the key, which is what you want when the table is simply too big and no column slices it meaningfully.

They are not interchangeable, and most of this lesson is about what each one can and cannot do for a query.

## A list key is one column of named values

```console runnable
$ psql -c "create table lp_x (a text not null, b text not null) partition by list (a, b)"
ERROR:  cannot use "list" partition strategy with more than one column
```

That is the first rule and it is specific to this strategy. Range partitioning takes several columns and compares them as a tuple; list partitioning takes one column, because a list of tuples is not what the syntax describes. If you need to partition on a pair of codes, the usual answer is a list on the coarser one and a second level of partitioning underneath it, which is subpartitioning and which PostgreSQL does by making a partition partitioned in its turn.

```console runnable
$ psql -c "create table lp_e (id bigint generated always as identity, region text not null, amount int not null, primary key (id, region)) partition by list (region)"
CREATE TABLE
```

The declaration is the same shape as a range-partitioned table, with LIST where RANGE was, and the same rule about the key applies: the primary key has to contain the partition key, so it is the pair. [[constraints]] has the general form of that; the reason it holds here is the one from the previous lesson, that uniqueness is enforced by a per-partition index.

```console runnable
$ psql -c "create table lp_e_eu partition of lp_e for values in ('de', 'fr', 'es')" -c "create table lp_e_us partition of lp_e for values in ('us', 'ca')" -c "create table lp_e_apac partition of lp_e for values in ('jp', 'sg')"
CREATE TABLE
CREATE TABLE
CREATE TABLE
```

Each partition names its own values. There is no order to them and no sense in which one is next to another, which is the difference from a range: these are three sets, and a value is in one of them or in none.

```console runnable
$ psql -tAq -c "select c.relname || ' | ' || pg_get_expr(c.relpartbound, c.oid) from pg_class c join pg_inherits i on i.inhrelid = c.oid where i.inhparent = 'lp_e'::regclass order by c.relname"
lp_e_apac | FOR VALUES IN ('jp', 'sg')
lp_e_eu | FOR VALUES IN ('de', 'fr', 'es')
lp_e_us | FOR VALUES IN ('us', 'ca')
```

The bounds print back as the list you wrote, which is again the quickest way to find out what a partitioned table covers.

## Routing

```console runnable
$ psql -q -c "insert into lp_e (region, amount) select (array['de', 'fr', 'es', 'us', 'ca', 'jp', 'sg'])[1 + g % 7], g from generate_series(1, 700) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) lp_e"
```

```console runnable
$ psql -tAq -c "select tableoid::regclass || ' | ' || count(*) from lp_e group by tableoid order by 1"
lp_e_apac | 200
lp_e_eu | 300
lp_e_us | 200
```

Seven codes, three partitions, seven hundred rows. The European partition has three of the codes so it has three hundred rows and the other two have two hundred each, which is the first thing list partitioning does that range partitioning cannot: the partitions are deliberately unequal, sized by how many values you put in each one.

That is also how you use it. A table partitioned by country where one country is nine tenths of the traffic gets that country a partition of its own and the rest a partition between them, and the sizes follow the data rather than fighting it.

## A value with no partition

```console runnable
$ psql -c "insert into lp_e (region, amount) values ('br', 1)"
ERROR:  no partition of relation "lp_e" found for row
DETAIL:  Partition key of the failing row contains (region) = (br).
```

The same error as a range out of bounds, and for the same reason: there is nowhere for the row to go, so the statement fails. The DETAIL line names the value.

This happens more often with list partitioning than with range, because the set of values is not under your control the way next quarter is. A new country, a new status, a new tenant, and the insert fails. The answer is the same as for range partitioning, with the same caveat: either you add the partition before the value appears, or you keep a default partition and drain it.

## A value belongs to exactly one partition

```console runnable
$ psql -c "create table lp_e_fr partition of lp_e for values in ('fr')"
ERROR:  partition "lp_e_fr" would overlap partition "lp_e_eu"
LINE 1: create table lp_e_fr partition of lp_e for values in ('fr')
                                                              ^
```

A list partition for a value some other partition already names is rejected at creation, exactly as an overlapping range is. There is also no ALTER that extends the list of an existing partition: to move a value from one partition to another you detach both, move the rows and attach them again, which is the subject of a later lesson in this module.

## The default partition

```console runnable
$ psql -c "create table lp_e_rest partition of lp_e default"
CREATE TABLE
```

```console runnable
$ psql -q -c "insert into lp_e (region, amount) values ('br', 1), ('in', 2)"
```

```console runnable
$ psql -tAq -c "select region || ' | ' || tableoid::regclass from lp_e where region in ('br', 'in') order by region"
br | lp_e_rest
in | lp_e_rest
```

Both unlisted codes went to it. A default partition on a list-partitioned table is the more common arrangement than on a range-partitioned one, because the point is usually different: on a range table it catches the future, and on a list table it catches the long tail of values that do not deserve a partition each. A table partitioned by country with a partition for each of the five big markets and a default for the other hundred and ninety is a sensible design, not a safety net.

Everything the previous lesson said about a default partition still applies. It has to be scanned before a new partition claiming any of its values can be created, so a default holding a hundred million rows of the long tail makes promoting one of those values to its own partition an expensive operation.

## What a list key prunes

```console runnable
$ psql -c "explain (costs off) select count(*) from lp_e where region = 'jp'"
              QUERY PLAN               
---------------------------------------
 Aggregate
   ->  Seq Scan on lp_e_apac lp_e
         Filter: (region = 'jp'::text)
(3 rows)
```

One partition, found from the value. This is the read-side payoff and it is the same mechanism as a range: the planner knows which partitions can contain a matching row and plans only those.

```console runnable
$ psql -c "explain (costs off) select count(*) from lp_e where region in ('de', 'jp')"
                        QUERY PLAN                        
----------------------------------------------------------
 Aggregate
   ->  Append
         ->  Seq Scan on lp_e_eu lp_e_1
               Filter: (region = ANY ('{de,jp}'::text[]))
         ->  Seq Scan on lp_e_apac lp_e_2
               Filter: (region = ANY ('{de,jp}'::text[]))
(6 rows)
```

Two values, two partitions, and the North American partition and the default are both gone. The default one is worth noticing: the planner can exclude it because it can prove that neither of the two codes could be in there, since each is claimed by a partition of its own. A default partition is not a thing every query has to read.

```console runnable
$ psql -c "explain (costs off) select count(*) from lp_e where amount = 42"
                QUERY PLAN                
------------------------------------------
 Aggregate
   ->  Append
         ->  Seq Scan on lp_e_us lp_e_1
               Filter: (amount = 42)
         ->  Seq Scan on lp_e_eu lp_e_2
               Filter: (amount = 42)
         ->  Seq Scan on lp_e_apac lp_e_3
               Filter: (amount = 42)
         ->  Seq Scan on lp_e_rest lp_e_4
               Filter: (amount = 42)
(10 rows)
```

And a predicate on a column that is not the key prunes nothing, so the plan is an Append over all four partitions. The rule is the one from the previous lesson, unchanged: pruning needs the key in the predicate. [[explain-and-the-planner]] is where the Append node is described.

## A partition for null

A range-partitioned table cannot hold a null in its key unless it has a default partition, because null compares to nothing and belongs in no range. A list-partitioned table can name it.

```console runnable
$ psql -c "create table lp_n (id int not null, grp text) partition by list (grp)"
CREATE TABLE
```

```console runnable
$ psql -c "create table lp_n_a partition of lp_n for values in ('a')" -c "create table lp_n_null partition of lp_n for values in (null)"
CREATE TABLE
CREATE TABLE
```

```console runnable
$ psql -q -c "insert into lp_n values (1, 'a'), (2, null)"
```

```console runnable
$ psql -tAq -c "select id || ' | ' || coalesce(grp, 'null') || ' | ' || tableoid::regclass from lp_n order by id"
1 | a | lp_n_a
2 | null | lp_n_null
```

```console runnable
$ psql -c "explain (costs off) select count(*) from lp_n where grp is null"
            QUERY PLAN            
----------------------------------
 Aggregate
   ->  Seq Scan on lp_n_null lp_n
         Filter: (grp IS NULL)
(3 rows)
```

Null is a value in the list, written as the keyword, and the planner prunes on IS NULL as readily as on an equality. This is a small thing and it matters because real code columns are nullable far more often than their designers intended, and a nullable key on a list-partitioned table has a well-defined home rather than an error.

## Hash partitioning

```console runnable
$ psql -c "create table hp_e (id bigint generated always as identity primary key, amount int not null) partition by hash (id)"
CREATE TABLE
```

No values and no ranges in the declaration, because there is nothing to name. The key here is the identity column, and the primary key does not need widening, since the key contains the partition key already.

```console runnable
$ psql -c "create table hp_e_0 partition of hp_e for values with (modulus 4, remainder 0)" -c "create table hp_e_1 partition of hp_e for values with (modulus 4, remainder 1)" -c "create table hp_e_2 partition of hp_e for values with (modulus 4, remainder 2)" -c "create table hp_e_3 partition of hp_e for values with (modulus 4, remainder 3)"
CREATE TABLE
CREATE TABLE
CREATE TABLE
CREATE TABLE
```

This is the syntax that surprises people. A hash partition is defined by a modulus and a remainder: the server hashes the key, takes the hash modulo the modulus, and the partition whose remainder matches gets the row. Four partitions with modulus four and remainders zero through three is the ordinary case, and the four of them together cover every possible hash.

```console runnable
$ psql -tAq -c "select c.relname || ' | ' || pg_get_expr(c.relpartbound, c.oid) from pg_class c join pg_inherits i on i.inhrelid = c.oid where i.inhparent = 'hp_e'::regclass order by c.relname"
hp_e_0 | FOR VALUES WITH (modulus 4, remainder 0)
hp_e_1 | FOR VALUES WITH (modulus 4, remainder 1)
hp_e_2 | FOR VALUES WITH (modulus 4, remainder 2)
hp_e_3 | FOR VALUES WITH (modulus 4, remainder 3)
```

## The spread

```console runnable
$ psql -q -c "insert into hp_e (amount) select g from generate_series(1, 10000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) hp_e"
```

```console runnable
$ psql -tAq -c "select tableoid::regclass || ' | ' || count(*) from hp_e group by tableoid order by 1"
hp_e_0 | 2489
hp_e_1 | 2527
hp_e_2 | 2530
hp_e_3 | 2454
```

Ten thousand sequential identity values, and the four partitions got between two thousand four hundred and fifty-four and two thousand five hundred and thirty of them. That is what a hash partition is for: an even split with no thought given to the data, and it would be just as even if the ids were timestamps, UUIDs or email addresses.

Compare that with what a range partition would have done with the same ten thousand sequential ids and four partitions chosen in advance: everything in the first one until it filled, then everything in the second. A range partition on a monotonically increasing key puts all the new rows in the last partition, which is exactly what you want for dropping old data and exactly what you do not want for spreading write load.

## Where a given row goes

```console runnable
$ psql -tAq -c "select id || ' | ' || tableoid::regclass from hp_e where id <= 8 order by id"
1 | hp_e_0
2 | hp_e_2
3 | hp_e_1
4 | hp_e_3
5 | hp_e_1
6 | hp_e_3
7 | hp_e_3
8 | hp_e_1
```

Id one is in the first partition, two is in the third, three is in the second, four is in the fourth. There is no pattern to find because the hash is a hash: it is not the value modulo four, and sequential ids do not land in sequential partitions.

```console runnable
$ psql -tAq -c "select r || ' | ' || satisfies_hash_partition('hp_e'::regclass, 4, r, 1::bigint) from generate_series(0, 3) r"
0 | true
1 | false
2 | false
3 | false
```

That function answers the question directly, which is useful in exactly one situation: you are about to create a partition and you want to know whether a given value would land in it. It takes the parent, a modulus, a remainder and the key values, and here it confirms that id one belongs to remainder zero and to none of the others.

## The moduli have to agree

```console runnable
$ psql -c "create table hp_e_8 partition of hp_e for values with (modulus 8, remainder 1)"
ERROR:  partition "hp_e_8" would overlap partition "hp_e_1"
LINE 1: create table hp_e_8 partition of hp_e for values with (modul...
                                                         ^
```

A modulus of eight with remainder one covers half of what modulus four remainder one covers, so the two overlap and the creation is rejected. The rule is that a set of hash partitions is legal when every possible hash is covered exactly once, and the practical consequence is that you can mix moduli only in a way that forms a proper refinement: a modulus-four partition for remainder one can be replaced by modulus-eight partitions for remainders one and five, which cover the same hashes between them.

That replacement is how you split a hash-partitioned table in two without rehashing the whole thing, and it needs a detach and an attach, which is the lesson after next. What it means for the design is that the number of hash partitions is not free to change: pick a power of two and you can refine it later, pick seven and you cannot.

```console runnable
$ psql -c "create table hp_e_rest partition of hp_e default"
ERROR:  a hash-partitioned table may not have a default partition
```

And there is no default partition for a hash-partitioned table, because the idea makes no sense. A default partition catches values no other partition claims, and if the moduli cover every hash there are none, and if they do not cover every hash the table is incomplete.

## A missing remainder

```console runnable
$ psql -c "create table hp_b (id bigint not null, amount int not null) partition by hash (id)"
CREATE TABLE
```

```console runnable
$ psql -c "create table hp_b_0 partition of hp_b for values with (modulus 4, remainder 0)" -c "create table hp_b_1 partition of hp_b for values with (modulus 4, remainder 1)" -c "create table hp_b_2 partition of hp_b for values with (modulus 4, remainder 2)"
CREATE TABLE
CREATE TABLE
CREATE TABLE
```

```console runnable
$ psql -c "insert into hp_b select g, g from generate_series(1, 100) g"
ERROR:  no partition of relation "hp_b" found for row
DETAIL:  Partition key of the failing row contains (id) = (4).
```

```console runnable
$ psql -tAq -c "select count(*) || ' rows in hp_b' from hp_b"
0 rows in hp_b
```

Three partitions of a modulus of four leave a quarter of the hashes with nowhere to go, and the insert failed on the first row whose hash landed there. The statement is one transaction, so nothing was written at all, which the count confirms.

This is the thing to check after creating a hash-partitioned table: the partitions have to cover the modulus completely or the table silently accepts most rows and rejects some, with the failures looking random because they are determined by a hash.

## What a hash key prunes

```console runnable
$ psql -c "explain (costs off) select amount from hp_e where id = 7"
                 QUERY PLAN                  
---------------------------------------------
 Index Scan using hp_e_3_pkey on hp_e_3 hp_e
   Index Cond: (id = 7)
(2 rows)
```

An equality on the hash key prunes to one partition, because the server can hash the value and work out which partition it must be in. That is the one predicate hash partitioning helps.

```console runnable
$ psql -c "explain (costs off) select count(*) from hp_e where id between 1 and 10"
                           QUERY PLAN                           
----------------------------------------------------------------
 Aggregate
   ->  Append
         ->  Index Only Scan using hp_e_0_pkey on hp_e_0 hp_e_1
               Index Cond: ((id >= 1) AND (id <= 10))
         ->  Index Only Scan using hp_e_1_pkey on hp_e_1 hp_e_2
               Index Cond: ((id >= 1) AND (id <= 10))
         ->  Index Only Scan using hp_e_2_pkey on hp_e_2 hp_e_3
               Index Cond: ((id >= 1) AND (id <= 10))
         ->  Index Only Scan using hp_e_3_pkey on hp_e_3 hp_e_4
               Index Cond: ((id >= 1) AND (id <= 10))
(10 rows)
```

A range on the hash key prunes nothing. Ten consecutive ids are spread over all four partitions, as the eight ids above showed, so every partition has to be read. The plan is an Append over four index scans where an unpartitioned table would have done one.

This is the trade in a sentence. Hash partitioning gives you an even spread and equality lookups and takes away every range query on the key. If your workload reads the last day of a time series, hash partitioning on the timestamp is the worst thing you could do to it; if your workload is lookups by a random identifier and the table is too big to maintain in one piece, hash partitioning is the only strategy that helps.

## A hash key of two columns

```console runnable
$ psql -c "create table hp_c (a int not null, b int not null) partition by hash (a, b)"
CREATE TABLE
```

```console runnable
$ psql -c "create table hp_c_0 partition of hp_c for values with (modulus 2, remainder 0)" -c "create table hp_c_1 partition of hp_c for values with (modulus 2, remainder 1)"
CREATE TABLE
CREATE TABLE
```

```console runnable
$ psql -q -c "insert into hp_c select g % 10, g % 7 from generate_series(1, 100) g"
```

```console runnable
$ psql -tAq -c "select tableoid::regclass || ' | ' || count(*) from hp_c group by tableoid order by 1"
hp_c_0 | 54
hp_c_1 | 46
```

A hash key may have several columns, and the hash is computed over all of them together.

```console runnable
$ psql -c "explain (costs off) select count(*) from hp_c where a = 3"
              QUERY PLAN               
---------------------------------------
 Aggregate
   ->  Append
         ->  Seq Scan on hp_c_0 hp_c_1
               Filter: (a = 3)
         ->  Seq Scan on hp_c_1 hp_c_2
               Filter: (a = 3)
(6 rows)
```

Which means a predicate on one of the two columns prunes nothing. The hash of the pair cannot be computed from one half of it, so every partition is read, and a two-column hash key only prunes when the query supplies both columns. The same is true of range partitioning on two columns for a predicate on the second one alone, and it is the same reasoning as the leading column of a composite index in [[indexes]].

## MySQL

MySQL has both strategies, with the same split between a plain form that takes an integer and a COLUMNS form that takes the column itself.

```console runnable
$ mysql learner -e "create table lp_mx (id int not null, region varchar(2) not null, primary key (id, region)) engine = innodb partition by list (region) (partition p_eu values in ('de', 'fr'))"
ERROR 1697 (HY000) at line 1: VALUES value for partition 'p_eu' must have type INT
```

Plain LIST, like plain RANGE, partitions on an integer expression. A string column has to be wrapped in a function, or you use LIST COLUMNS, which is what the error is steering you towards.

```console runnable
$ mysql learner -N -B --raw -e "create table lp_m (id int not null, region varchar(2) not null, amount int not null, primary key (id, region)) engine = innodb partition by list columns(region) (partition p_eu values in ('de', 'fr', 'es'), partition p_us values in ('us', 'ca'), partition p_apac values in ('jp', 'sg')); insert into lp_m (id, region, amount) select g, elt(1 + g % 7, 'de', 'fr', 'es', 'us', 'ca', 'jp', 'sg'), g from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 700) select g from s) t; analyze table lp_m;"
learner.lp_m	analyze	status	OK
```

```console runnable
$ mysql learner -N -B --raw -e "select (select count(*) from lp_m partition (p_eu)) as p_eu, (select count(*) from lp_m partition (p_us)) as p_us, (select count(*) from lp_m partition (p_apac)) as p_apac" | awk -F'\t' '{print "p_eu " $1 " | p_us " $2 " | p_apac " $3}'
p_eu 300 | p_us 200 | p_apac 200
```

The same seven codes split the same way, counted with the partition clause in the FROM list.

```console runnable
$ mysql learner -e "insert into lp_m (id, region, amount) values (9001, 'br', 1)"
ERROR 1526 (HY000) at line 1: Table has no partition for value from column_list
```

And a value named by no partition gives the same error as a range with no partition, with the same wording about a column list. MySQL has no default partition for LIST either, and the recommended workaround in its own documentation is a catch-all partition listing the values you expect to see, which is not the same thing at all.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 20000; create table hp_m (id int not null primary key, amount int not null) engine = innodb partition by hash (id) partitions 4; insert into hp_m (id, amount) select g, g from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 10000) select g from s) t; analyze table hp_m;"
learner.hp_m	analyze	status	OK
```

Hash partitioning in MySQL is one clause and a count. There is no modulus and no remainder to write, which is friendlier, and it means the partitions are always a complete cover of whatever number you asked for.

```console runnable
$ mysql learner -N -B --raw -e "select (select count(*) from hp_m partition (p0)) as p0, (select count(*) from hp_m partition (p1)) as p1, (select count(*) from hp_m partition (p2)) as p2, (select count(*) from hp_m partition (p3)) as p3" | awk -F'\t' '{print "p0 " $1 " | p1 " $2 " | p2 " $3 " | p3 " $4}'
p0 2500 | p1 2500 | p2 2500 | p3 2500
```

Exactly two thousand five hundred rows in each, which is a different kind of even from the PostgreSQL numbers. MySQL hashes an integer column by taking the value modulo the partition count, so sequential ids land in a perfect round robin. On a non-integer expression it applies a real hash first, and the distribution looks like the PostgreSQL one.

```console runnable
$ mysql learner -N -B --raw -e "explain select amount from hp_m where id = 7" | awk -F'\t' '{print "partitions " $4 " | type " $5 " | key " $7}'
partitions p3 | type const | key PRIMARY
```

```console runnable
$ mysql learner -N -B --raw -e "explain select count(*) from hp_m where id between 1 and 10" | awk -F'\t' '{print "partitions " $4 " | type " $5 " | key " $7}'
partitions p0,p1,p2,p3 | type range | key PRIMARY
```

The same two facts as PostgreSQL, read from the partitions column: an equality prunes to one partition and a range prunes to none of them. The type of const is MySQL saying it can see the lookup matches at most one row, which is covered in the tuning module.

```console runnable
$ mysql learner -N -B --raw -e "explain select count(*) from lp_m where region = 'jp'" | awk -F'\t' '{print "partitions " $4 " | type " $5 " | key " $7}'
partitions p_apac | type index | key PRIMARY
```

And list pruning works the same way.

```console runnable
$ mysql learner -N -B --raw -e "create table hp_mk (id int not null primary key, amount int not null) engine = innodb partition by key() partitions 2; select partition_name, partition_method, partition_expression from information_schema.partitions where table_name = 'hp_mk' order by partition_ordinal_position" | awk -F'\t' '{print $1 " | " $2 " | " $3}'
p0 | KEY | NULL
p1 | KEY | NULL
```

One more form worth knowing. PARTITION BY KEY uses the server's own hash function over the primary key when you name no column, which is the arrangement you want when you do not care how the rows are spread and only want them spread. The catalog reports the method as KEY with no expression, and the practical difference from HASH is that KEY can hash a column of any type, including strings and dates, without wrapping it in anything.

MySQL also has LINEAR HASH and LINEAR KEY, which use a different arithmetic that makes adding and dropping partitions cheaper and the distribution less even. They are a reasonable choice when you expect to change the partition count and a poor one otherwise.

## SQLite

```console runnable
$ sqlite3 lh.db "create table t (id int, region text) partition by list (region)"
Error: in prepare, near "by": syntax error
  create table t (id int, region text) partition by list (region)
                                   error here ---^
```

As with range partitioning, there is nothing to turn on and nothing to configure, because the feature does not exist.

```console runnable
$ sqlite3 lh.db "create table t_eu (id int, region text not null check (region in ('de', 'fr', 'es'))); create table t_us (id int, region text not null check (region in ('us', 'ca'))); create view t_all as select * from t_eu union all select * from t_us; insert into t_eu values (1, 'de'), (2, 'fr'); insert into t_us values (3, 'us');" ".mode list" "select count(*) || ' rows through the view' from t_all"
3 rows through the view
```

The list imitation is the same tables-and-a-view pattern as before, with the CHECK constraint naming the values rather than a range. It behaves the same way: the constraints hold, the view reads, and the application has to route its own inserts.

```console runnable
$ sqlite3 lh.db "explain query plan select count(*) from t_all where region = 'de'"
QUERY PLAN
|--CO-ROUTINE t_all
|  `--COMPOUND QUERY
|     |--LEFT-MOST SUBQUERY
|     |  `--SCAN t_eu
|     `--UNION ALL
|        `--SCAN t_us
`--SCAN t_all
```

And the same limitation. The predicate names a value only the first table can hold, and the plan scans both. The pattern buys a cheap drop of one group's rows and nothing on the read path.

A hash imitation is not worth attempting. The point of hash partitioning is even spread for maintenance, and maintenance of a SQLite database is one file and a VACUUM, so there is nothing to spread. If a SQLite database is big enough that this is a problem, the answer is several database files and ATTACH, which [[other-engines]] touches on.

## What to remember

List partitioning names the values each partition holds. It takes exactly one column, and a value named by no partition is an error unless there is a default partition.

The partitions of a list-partitioned table are deliberately unequal: you size them by how many values you give each one, which is how a table with one dominant code is partitioned sensibly.

Null can be named in a list, and the planner prunes on IS NULL. A range-partitioned table has no home for a null key except a default partition.

An equality on a list key prunes to one partition, an IN list prunes to the partitions holding those values and can exclude the default partition as well, and a predicate on any other column prunes nothing.

Hash partitioning is declared as a modulus and a remainder per partition, and the set of partitions has to cover every hash exactly once. There is no default partition, a missing remainder means some inserts fail, and the moduli may differ only as a proper refinement, which is why a power of two is the number to choose.

A hash spreads the rows evenly with no regard for the data, which is the one thing a range cannot do with a monotonically increasing key. The cost is that only an equality on the key prunes: a range over the key reads every partition.

A multi-column hash key prunes only when the query supplies every column of it, because the hash is over the whole tuple.

MySQL needs LIST COLUMNS for a string or a date, just as it needs RANGE COLUMNS, and has no default partition for a list. Its HASH takes a partition count rather than moduli, and on an integer column it is the value modulo the count rather than a hash. PARTITION BY KEY uses the server's own hash over the primary key and works on any type.

SQLite has neither strategy. The list imitation is tables with CHECK constraints under a view, which gives the cheap drop and no pruning, and a hash imitation would buy nothing at all.
```quiz
id: lh-q1
question: A list-partitioned table was declared with two columns in its key and the server refused it. Why does list partitioning take only one?
options:
  - text: A list names values, and a list of tuples is not what the syntax describes; several columns are handled by partitioning a partition in turn
    correct: true
  - text: Two columns would make the routing ambiguous because a row could match two partitions
    why: It would not. The same pair of values would name one partition, exactly as a range key of two columns compares as a tuple.
  - text: The limit is on the number of values, not the number of columns
    why: A partition may name as many values as you like. The error names the strategy and the column count.
  - text: It takes two columns if both are integers
    why: The strategy rejects more than one column whatever the types.
explain: Range compares a tuple, so several columns make sense there. A list is a set of values of one column, and nesting is how you get a second level.
```
```quiz
id: lh-q2
question: Three list partitions held three hundred, two hundred and two hundred rows of seven hundred. Why are they unequal?
options:
  - text: The first names three of the seven codes and the others name two each, so the sizes follow the values you assigned
    correct: true
  - text: The insert was skewed towards the European codes
    why: The generator produced a hundred rows per code. The partition sizes follow the number of codes each one claims.
  - text: The first partition was created first and took rows until it filled
    why: Nothing fills. A row goes to the partition that names its value, whenever that partition was created.
  - text: The default partition absorbed the difference
    why: There was no default partition at that point, and the three counts add up to all seven hundred rows.
explain: Sizing partitions by assigning values to them is what list partitioning is for. A dominant code gets a partition to itself and the tail shares one.
```
```quiz
id: lh-q3
question: A query with the key in an IN list of two values planned two partitions, and the default partition was not one of them. How could the planner exclude the default?
options:
  - text: Each of the two values is claimed by a partition of its own, so neither can be in the default
    correct: true
  - text: A default partition is only read when no other partition matches at run time
    why: Pruning happens at plan time, and a default partition is read by any query whose predicate it cannot be excluded for.
  - text: The default partition was empty, and the planner knew that
    why: It held two rows. Emptiness is not something the planner relies on for pruning.
  - text: A default partition is never read unless the query asks for it by name
    why: A predicate on a non-key column read all four partitions including the default.
explain: The default holds only values no other partition names. For a value that is named elsewhere, the planner can prove the default cannot contain it.
```
```quiz
id: lh-q4
question: A list-partitioned table had a partition declared for the keyword null. What does that give you that a range-partitioned table cannot have?
options:
  - text: A defined home for a null key, where a range-partitioned table can only put it in a default partition
    correct: true
  - text: A partition that accepts any value, since null compares equal to everything
    why: Null compares equal to nothing. That partition holds nulls and nothing else.
  - text: A faster IS NULL query, because nulls are indexed separately
    why: There is no index in the example. What makes the query cheap is that pruning reaches one partition.
  - text: Nothing; a null key is rejected by both strategies
    why: The insert of the null succeeded and the row is in the null partition.
explain: Null belongs to no range, so a range-partitioned table needs a default partition for it. A list can name it, and the planner prunes on IS NULL.
```
```quiz
id: lh-q5
question: A hash partition is declared with a modulus and a remainder. What do the four partitions of modulus four represent?
options:
  - text: The four possible values of the hash of the key taken modulo four, so together they cover every possible key
    correct: true
  - text: Four equal ranges of the hash value
    why: The remainder is not a range. Two adjacent hash values usually have different remainders, which is why the spread is even.
  - text: Four partitions that fill in order as the rows arrive
    why: Each row goes to the partition its hash selects, from the first insert.
  - text: The first four distinct values of the key
    why: The key values are not named anywhere in a hash-partitioned table. Ten thousand distinct ids went into four partitions.
explain: Hash modulo modulus gives a remainder, and the partition with that remainder takes the row. A complete set of remainders is what makes the table able to accept every key.
```
```quiz
id: lh-q6
question: Ten thousand sequential identity values spread almost evenly over four hash partitions, and the ids one to four landed in partitions zero, two, one and three. What does that tell you?
options:
  - text: The partition is chosen by a hash of the value and not by the value, so consecutive keys do not land in consecutive partitions
    correct: true
  - text: The rows were inserted in a random order
    why: They were inserted in order by a single generate_series. The scattering is in the hash, not the order.
  - text: The partitions were filled round robin as the rows arrived
    why: Round robin would have put ids one to four in partitions zero, one, two and three. The hash does not.
  - text: The hash is the value modulo the partition count
    why: That would also have given zero, one, two, three. PostgreSQL hashes the value first.
explain: The even spread and the scattering are the same fact. A hash ignores the distribution of the key, which is exactly why it spreads a monotonically increasing key evenly.
```
```quiz
id: lh-q7
question: An equality on the hash key planned one partition and a range over ten consecutive ids planned all four. Why the difference?
options:
  - text: The server can hash a single value and find its partition, but the rows of a range are spread over every partition by that same hash
    correct: true
  - text: The range was too wide for the planner to bother pruning
    why: Width has nothing to do with it. A range of two consecutive ids would also read every partition.
  - text: The range query could not use an index, so it had to scan
    why: It used the primary key index of every partition. The question is how many partitions it had to visit.
  - text: Pruning only works on the first column of the key
    why: The key has one column here, and the equality on it pruned. The range on the same column did not.
explain: Hash partitioning supports exactly one predicate shape. Equality prunes; anything that describes a range of keys reads everything, because the hash destroys the order.
```
```quiz
id: lh-q8
question: A hash-partitioned table was created with three partitions of modulus four, and an insert of a hundred rows failed with no partition found, leaving the table empty. What happened?
options:
  - text: A quarter of the hashes had no partition, the first row that hashed there failed, and the statement being one transaction rolled the rest back
    correct: true
  - text: A hash-partitioned table always needs a power of two partitions
    why: A power of two is good advice for refining later. Three partitions of modulus three would have worked.
  - text: The modulus has to match the number of rows
    why: The modulus is the number of pieces the hash space is cut into and has nothing to do with the row count.
  - text: The table needed a default partition to catch the rest
    why: A hash-partitioned table may not have one. The remainders have to cover the modulus instead.
explain: The partitions of a hash-partitioned table have to cover every remainder of the modulus. A gap makes some inserts fail, apparently at random, because a hash decides which.
```
```quiz
id: lh-q9
question: MySQL put exactly two thousand five hundred of ten thousand sequential ids in each of four hash partitions, where PostgreSQL's counts varied by a few dozen. Why?
options:
  - text: MySQL hashes an integer column by taking the value modulo the partition count, so sequential ids land in a perfect round robin
    correct: true
  - text: MySQL rebalances its partitions after a load
    why: Nothing moves rows between hash partitions. The distribution is decided per row on insert.
  - text: The PostgreSQL numbers were uneven because the table had not been analyzed
    why: The counts are actual counts of the rows in each partition, not estimates.
  - text: MySQL used a better hash function
    why: It used no hash function at all for this column. On a non-integer expression it does hash, and the spread looks like PostgreSQL's.
explain: The even-looking MySQL numbers are an artifact of sequential integer keys. The property that matters, an even spread for any key distribution, is what a real hash gives you.
```
```mistakes
- claim: List partitioning takes several columns the way range partitioning does.
  reality: It takes exactly one. A second level comes from partitioning a partition in its turn.
- claim: A list partition can be extended with an ALTER when a new value turns up.
  reality: There is no such statement. You detach, move the rows and attach, or you keep a default partition.
- claim: A value may be named by two partitions and the first one wins.
  reality: Creating the second one fails as an overlap, exactly as an overlapping range does.
- claim: A default partition is read by every query that reaches the parent.
  reality: The planner excluded it from an IN query, because each of those values is claimed by another partition.
- claim: A null key cannot be partitioned.
  reality: A list partition may name null, and the planner prunes on IS NULL. Only a range key has no home for it.
- claim: A hash partition's remainder is a range of hash values.
  reality: It is the hash modulo the modulus. Neighbouring keys get different remainders, which is where the even spread comes from.
- claim: Hash partitioning is the safe default when you are not sure.
  reality: It gives up every range query on the key. On a time series it is the worst strategy available.
- claim: The number of hash partitions can be changed later.
  reality: Only by refinement. A modulus-four partition splits into modulus-eight partitions, and a modulus of seven splits into nothing.
- claim: A missing remainder is caught when you create the partitions.
  reality: It is caught by the first insert whose hash lands in the gap, which looks random and may be months later.
- claim: A multi-column hash key prunes on its first column, like an index.
  reality: The hash is over the whole tuple, so a query that supplies one of two columns reads every partition.
```
## Practice

```task
id: lh-partition-by-value
title: "Partition by value"
goal: |
  Build a table `lq_a` with an identity column, a text `region`, an integer `amount` and a primary key of the identity column and the region, partitioned by list on the region, with three partitions named `lq_a_eu` for `de`, `fr` and `es`, `lq_a_us` for `us` and `ca`, and `lq_a_apac` for `jp` and `sg`.

  Then load one row for each of the numbers one to seven hundred, with the region cycling through those seven codes in that order, and find out what the server does. Write four files.

  1. `bounds.txt` -- one line per partition, `name | bound`, in name order, the bound being the stored expression printed back.
  2. `routing.txt` -- one line per partition, `name | count`, in name order.
  3. `err.txt` -- the first line of the error from inserting a row whose region is `br`.
  4. `prune.txt` -- the partition names appearing in the plan of a count with the region in a list of `de` and `jp`, one per line, sorted.
folder: /home/learner/lab/lh-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists lq_a cascade" > /dev/null
hints:
  - "An array subscripted by one plus the remainder of the counter is an easy way to cycle through seven codes."
  - "The bound of a partition is stored as an expression; pg_get_expr over relpartbound prints it, and pg_inherits finds the partitions of a parent."
  - "grep with the only-matching option can pull the partition names out of the scan lines of a plan."
checks:
  - name: each partition names its own values
    run: cd /home/learner/lab/lh-lab/one && test -s bounds.txt && cat bounds.txt
    expect: |
      lq_a_apac | FOR VALUES IN ('jp', 'sg')
      lq_a_eu | FOR VALUES IN ('de', 'fr', 'es')
      lq_a_us | FOR VALUES IN ('us', 'ca')
  - name: and the counts follow the values
    run: cd /home/learner/lab/lh-lab/one && test -s routing.txt && cat routing.txt
    expect: |
      lq_a_apac | 200
      lq_a_eu | 300
      lq_a_us | 200
  - name: an unnamed value has nowhere to go
    run: cd /home/learner/lab/lh-lab/one && test -s err.txt && cat err.txt
    match: 'ERROR: +no partition of relation "lq_a" found for row'
  - name: two values prune to two partitions
    run: cd /home/learner/lab/lh-lab/one && test -s prune.txt && cat prune.txt
    expect: |
      lq_a_apac
      lq_a_eu
solution: |
  cd /home/learner/lab/lh-lab/one
  rm -f bounds.txt routing.txt err.txt prune.txt
  psql -q -c "set client_min_messages = warning" -c "create table lq_a (id bigint generated always as identity, region text not null, amount int not null, primary key (id, region)) partition by list (region)" -c "create table lq_a_eu partition of lq_a for values in ('de', 'fr', 'es')" -c "create table lq_a_us partition of lq_a for values in ('us', 'ca')" -c "create table lq_a_apac partition of lq_a for values in ('jp', 'sg')" > /dev/null
  psql -tAq -c "select c.relname || ' | ' || pg_get_expr(c.relpartbound, c.oid) from pg_class c join pg_inherits i on i.inhrelid = c.oid where i.inhparent = 'lq_a'::regclass order by c.relname" > bounds.txt
  psql -q -c "insert into lq_a (region, amount) select (array['de', 'fr', 'es', 'us', 'ca', 'jp', 'sg'])[1 + g % 7], g from generate_series(1, 700) g" > /dev/null
  psql -tAq -c "select tableoid::regclass || ' | ' || count(*) from lq_a group by tableoid order by 1" > routing.txt
  psql -q -c "insert into lq_a (region, amount) values ('br', 1)" 2>&1 | head -1 > err.txt
  psql -c "explain (costs off) select count(*) from lq_a where region in ('de', 'jp')" | grep -o 'on lq_a_[a-z]*' | sed 's/on //' | sort > prune.txt
```

```task
id: lh-partition-by-hash
title: "Partition by hash"
goal: |
  Build a table `hq_a` with an identity column as its primary key and an integer `amount`, partitioned by hash on the identity column, with four partitions named `hq_a_0` to `hq_a_3` of modulus four and remainders zero to three.

  Load ten thousand rows, then measure the spread and find out which predicates reach one partition and which reach all of them. Write four files.

  1. `spread.txt` -- one line per partition, `name | count`, in name order.
  2. `one.txt` -- the line `the equality read <partition>`, taken from the plan of a select of the amount of the row whose identity value is seven.
  3. `many.txt` -- the line `the range read N partitions`, where N is the number of scan nodes in the plan of a count over the identity values one to ten.
  4. `nodefault.txt` -- the first line of the error from trying to add a default partition.
folder: /home/learner/lab/lh-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists hq_a cascade" > /dev/null
hints:
  - "A hash partition's bound is written with a modulus and a remainder, and the remainders have to cover the modulus."
  - "Vacuum with analyze after the load so the plans do not change under you."
  - "The scan nodes of the range plan all say Scan using, so a count of matching lines is the number of partitions read."
checks:
  - name: the hash spread the rows
    run: cd /home/learner/lab/lh-lab/two && test -s spread.txt && cat spread.txt
    expect: |
      hq_a_0 | 2489
      hq_a_1 | 2527
      hq_a_2 | 2530
      hq_a_3 | 2454
  - name: an equality reaches one partition
    run: cd /home/learner/lab/lh-lab/two && test -s one.txt && cat one.txt
    expect: |
      the equality read hq_a_3
  - name: and a range reaches all of them
    run: cd /home/learner/lab/lh-lab/two && test -s many.txt && cat many.txt
    expect: |
      the range read 4 partitions
  - name: a hash-partitioned table takes no default
    run: cd /home/learner/lab/lh-lab/two && test -s nodefault.txt && cat nodefault.txt
    match: 'ERROR: +a hash-partitioned table may not have a default partition'
solution: |
  cd /home/learner/lab/lh-lab/two
  rm -f spread.txt one.txt many.txt nodefault.txt
  psql -q -c "set client_min_messages = warning" -c "create table hq_a (id bigint generated always as identity primary key, amount int not null) partition by hash (id)" -c "create table hq_a_0 partition of hq_a for values with (modulus 4, remainder 0)" -c "create table hq_a_1 partition of hq_a for values with (modulus 4, remainder 1)" -c "create table hq_a_2 partition of hq_a for values with (modulus 4, remainder 2)" -c "create table hq_a_3 partition of hq_a for values with (modulus 4, remainder 3)" > /dev/null
  psql -q -c "insert into hq_a (amount) select g from generate_series(1, 10000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) hq_a" > /dev/null
  psql -tAq -c "select tableoid::regclass || ' | ' || count(*) from hq_a group by tableoid order by 1" > spread.txt
  psql -c "explain (costs off) select amount from hq_a where id = 7" | grep -o 'on hq_a_[0-9]*' | head -1 | sed 's/on /the equality read /' > one.txt
  N=$(psql -c "explain (costs off) select count(*) from hq_a where id between 1 and 10" | grep -c 'Scan using')
  echo "the range read $N partitions" > many.txt
  psql -q -c "create table hq_a_rest partition of hq_a default" 2>&1 | head -1 > nodefault.txt
```

```task
id: lh-the-other-engines
title: "The other engines"
goal: |
  A MySQL table `lq_m` is partitioned by list columns on a region with partitions `p_eu`, `p_us` and `p_apac` holding the same seven codes as the first task, and `hq_m` is partitioned by hash on an integer primary key into four partitions, loaded with ten thousand sequential values. A SQLite database `lq.db` imitates the list form with two tables carrying CHECK constraints and a view that unions them, holding two rows for Europe and one for the United States.

  Count what each engine did and read its pruning. Write four files.

  1. `mlist.txt` -- the line `p_eu N | p_us N | p_apac N`, from an actual count of each list partition.
  2. `mhash.txt` -- the line `p0 N | p1 N | p2 N | p3 N`, from an actual count of each hash partition.
  3. `mprune.txt` -- two lines, `the equality read <partitions>` and `the range read <partitions>`, taken from the partitions column of a plain EXPLAIN of a lookup of the row whose id is seven and of a count over the ids one to ten.
  4. `slite.txt` -- two lines, `the view holds N rows`, and `the plan scanned N of the two tables`, the second from the scan lines of the query plan of a count through the view with the region equal to `de`.
folder: /home/learner/lab/lh-lab/three
setup: |
  rm -f lq.db
  mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 20000; drop table if exists lq_m; drop table if exists hq_m; create table lq_m (id int not null, region varchar(2) not null, amount int not null, primary key (id, region)) engine = innodb partition by list columns(region) (partition p_eu values in ('de', 'fr', 'es'), partition p_us values in ('us', 'ca'), partition p_apac values in ('jp', 'sg')); insert into lq_m (id, region, amount) select g, elt(1 + g % 7, 'de', 'fr', 'es', 'us', 'ca', 'jp', 'sg'), g from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 700) select g from s) t; create table hq_m (id int not null primary key, amount int not null) engine = innodb partition by hash (id) partitions 4; insert into hq_m (id, amount) select g, g from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 10000) select g from s) t; analyze table lq_m; analyze table hq_m;" > /dev/null
  sqlite3 lq.db "create table t_eu (id int, region text not null check (region in ('de', 'fr', 'es'))); create table t_us (id int, region text not null check (region in ('us', 'ca'))); create view t_all as select * from t_eu union all select * from t_us; insert into t_eu values (1, 'de'), (2, 'fr'); insert into t_us values (3, 'us');"
hints:
  - "A partition is named in the FROM clause with the partition keyword, so a count per partition is one statement of subqueries."
  - "In the tabular EXPLAIN of the mysql client the fourth tab separated field is the partitions column."
  - "A count of the lines naming the two tables in the SQLite plan is the number of tables it will read."
checks:
  - name: the list partitions hold what they named
    run: cd /home/learner/lab/lh-lab/three && test -s mlist.txt && cat mlist.txt
    expect: |
      p_eu 300 | p_us 200 | p_apac 200
  - name: and the hash partitions are exactly even
    run: cd /home/learner/lab/lh-lab/three && test -s mhash.txt && cat mhash.txt
    expect: |
      p0 2500 | p1 2500 | p2 2500 | p3 2500
  - name: MySQL prunes the equality and not the range
    run: cd /home/learner/lab/lh-lab/three && test -s mprune.txt && cat mprune.txt
    expect: |
      the equality read p3
      the range read p0,p1,p2,p3
  - name: SQLite reads both tables either way
    run: cd /home/learner/lab/lh-lab/three && test -s slite.txt && cat slite.txt
    expect: |
      the view holds 3 rows
      the plan scanned 2 of the two tables
solution: |
  cd /home/learner/lab/lh-lab/three
  rm -f mlist.txt mhash.txt mprune.txt slite.txt
  mysql learner -N -B --raw -e "select (select count(*) from lq_m partition (p_eu)) as a, (select count(*) from lq_m partition (p_us)) as b, (select count(*) from lq_m partition (p_apac)) as c" | awk -F'\t' '{print "p_eu " $1 " | p_us " $2 " | p_apac " $3}' > mlist.txt
  mysql learner -N -B --raw -e "select (select count(*) from hq_m partition (p0)) as a, (select count(*) from hq_m partition (p1)) as b, (select count(*) from hq_m partition (p2)) as c, (select count(*) from hq_m partition (p3)) as d" | awk -F'\t' '{print "p0 " $1 " | p1 " $2 " | p2 " $3 " | p3 " $4}' > mhash.txt
  E=$(mysql learner -N -B --raw -e "explain select amount from hq_m where id = 7" | awk -F'\t' '{print $4}')
  R=$(mysql learner -N -B --raw -e "explain select count(*) from hq_m where id between 1 and 10" | awk -F'\t' '{print $4}')
  echo "the equality read $E" > mprune.txt
  echo "the range read $R" >> mprune.txt
  C=$(sqlite3 lq.db "select count(*) from t_all")
  N=$(sqlite3 lq.db "explain query plan select count(*) from t_all where region = 'de'" | grep -c 'SCAN t_eu\|SCAN t_us')
  echo "the view holds $C rows" > slite.txt
  echo "the plan scanned $N of the two tables" >> slite.txt
```
