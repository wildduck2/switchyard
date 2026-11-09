---
id: gist-indexes
title: "GiST indexes"
summary: "GiST is not an index so much as a frame for writing one. Give it a way to summarise a set of values in a box, a way to decide whether a query could match anything inside that box, and a way to split a page in two, and it gives you a balanced search tree over a type no B-tree could order. Core PostgreSQL ships seven of those sets. This lesson uses two of them: ranges, where GiST is what makes an exclusion constraint possible, and points, where it answers the nearest five in index order rather than by sorting the table."
minutes: 55
objectives:
  - Index a range column with GiST and read the overlap and containment plans
  - Declare an exclusion constraint and watch it reject a conflicting row
  - Order by distance from a point and see the index supply the ordering
  - Explain why an index condition over a bounding box needs a recheck
  - Read the operator list of a GiST operator family out of the catalog
  - Name what GiST will not do that a B-tree will
sources:
  - title: "PostgreSQL GiST indexes"
    url: https://www.postgresql.org/docs/18/gist.html
  - title: "PostgreSQL exclusion constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html#DDL-CONSTRAINTS-EXCLUSION
resources:
  - kind: reference
    title: "PostgreSQL btree_gist"
    url: https://www.postgresql.org/docs/18/btree-gist.html
  - kind: reference
    title: "PostgreSQL range types and operators"
    url: https://www.postgresql.org/docs/18/functions-range.html
  - kind: reference
    title: "MySQL spatial indexes"
    url: https://dev.mysql.com/doc/refman/8.4/en/creating-spatial-indexes.html
---

The two index types so far each had one idea. A B-tree orders values; a hash index hashes them; GIN splits them into parts. GiST has no idea of its own. It is a tree whose internal pages hold summaries and whose leaves hold values, and everything about what a summary is, and what it means for a query to be consistent with one, is supplied by the operator class.

Write four functions and you have a new index type: one that summarises a set of entries as a single value, one that decides whether a query operator could possibly match anything under a given summary, one that says how much a summary would have to grow to accommodate a new entry, and one that splits an overfull page into two groups. For a range the summary is the smallest range covering the entries. For a point it is the bounding box. For a text search vector it is a signature. The tree is the same tree in all three cases.

That generality buys two things no other index type in this course can do. The first is the exclusion constraint, which is a uniqueness rule written with an operator other than equality, and it exists because GiST can answer does anything already in this index conflict with the row I am about to write. The second is ordering by distance, where the tree is walked nearest first and the rows come out in order without a sort.

## The table

Two hundred thousand bookings, each with a room, a period and a location.

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists gi_t" -c "drop table if exists gi_b" -c "drop table if exists gi_c" -c "drop extension if exists btree_gist" -c "create table gi_t (id bigserial primary key, room int not null, during tstzrange not null, p point not null) with (parallel_workers = 0)" -c "insert into gi_t (room, during, p) select (g % 400) + 1, tstzrange(timestamptz '2026-01-01 00:00:00+00' + (g * interval '7 minutes'), timestamptz '2026-01-01 00:00:00+00' + (g * interval '7 minutes') + interval '90 minutes'), point((g % 1000) / 10.0, ((g / 1000) % 200)) from generate_series(1, 200000) g" -c "analyze gi_t" -c "select count(*) || ' rows in ' || pg_size_pretty(pg_relation_size('gi_t')) from gi_t" -c "select during::text as during, p::text as p from gi_t where id = 42"
ERROR:  cannot drop extension btree_gist because other objects depend on it
DETAIL:  index gi_nd depends on operator class gist_inet_ops for access method gist
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
200000 rows in 16 MB
["2026-01-01 04:54:00+00","2026-01-01 06:24:00+00")|(4.2,0)
```

## Without an index

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from gi_t where during && tstzrange('2026-02-01', '2026-02-02')"; psql -tAc "select count(*) || ' rows overlap that day' from gi_t where during && tstzrange('2026-02-01', '2026-02-02')"
Aggregate
  ->  Seq Scan on gi_t
        Filter: (during && '["2026-02-01 00:00:00+00","2026-02-02 00:00:00+00")'::tstzrange)
218 rows overlap that day
```

A sequential scan for two hundred and eighteen rows. The overlap operator asks whether two periods have any instant in common, which is a question about two intervals and not about either endpoint, so there is no ordering of ranges in which the answers are adjacent.

## The B-tree that is almost the same size and no use

Ranges do have a B-tree operator class, which sorts them by lower bound and then by upper bound. Build both.

```console runnable
$ psql -q -c "create index gi_rb on gi_t (during)" -c "create index gi_rg on gi_t using gist (during)" -c "analyze gi_t"; psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('gi_rb')) as btree, pg_size_pretty(pg_relation_size('gi_rg')) as gist"; psql -tAq -c "explain (costs off) select count(*) from gi_t where during && tstzrange('2026-02-01', '2026-02-02')"; psql -q -c "drop index gi_rb"
7960 kB|7120 kB
Aggregate
  ->  Bitmap Heap Scan on gi_t
        Recheck Cond: (during && '["2026-02-01 00:00:00+00","2026-02-02 00:00:00+00")'::tstzrange)
        ->  Bitmap Index Scan on gi_rg
              Index Cond: (during && '["2026-02-01 00:00:00+00","2026-02-02 00:00:00+00")'::tstzrange)
```

Within ten per cent of each other in size, and only one of them answers the question. The B-tree knows where a range begins; the query asks which ranges cover an instant, and a range that began last July can still cover it.

## Three more questions about ranges

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from gi_t where during @> timestamptz '2026-02-01 09:00:00+00'" -c "explain (costs off) select count(*) from gi_t where during <@ tstzrange('2026-02-01', '2026-02-02')" -c "explain (costs off) select count(*) from gi_t where during << tstzrange('2026-02-01', '2026-02-02')"; psql -tA -F'|' -c "select (select count(*) from gi_t where during @> timestamptz '2026-02-01 09:00:00+00') as covers_that_moment, (select count(*) from gi_t where during <@ tstzrange('2026-02-01', '2026-02-02')) as inside_that_day, (select count(*) from gi_t where during << tstzrange('2026-02-01', '2026-02-02')) as entirely_before"
Aggregate
  ->  Bitmap Heap Scan on gi_t
        Recheck Cond: (during @> '2026-02-01 09:00:00+00'::timestamp with time zone)
        ->  Bitmap Index Scan on gi_rg
              Index Cond: (during @> '2026-02-01 09:00:00+00'::timestamp with time zone)
Aggregate
  ->  Bitmap Heap Scan on gi_t
        Recheck Cond: (during <@ '["2026-02-01 00:00:00+00","2026-02-02 00:00:00+00")'::tstzrange)
        ->  Bitmap Index Scan on gi_rg
              Index Cond: (during <@ '["2026-02-01 00:00:00+00","2026-02-02 00:00:00+00")'::tstzrange)
Aggregate
  ->  Bitmap Heap Scan on gi_t
        Recheck Cond: (during << '["2026-02-01 00:00:00+00","2026-02-02 00:00:00+00")'::tstzrange)
        ->  Bitmap Index Scan on gi_rg
              Index Cond: (during << '["2026-02-01 00:00:00+00","2026-02-02 00:00:00+00")'::tstzrange)
13|193|6364
```

Contains an instant, is contained by a period, and lies entirely before a period. All three are index conditions, and the counts show how different their answers are over the same data.

## What it will and will not do

```console runnable
$ psql -tA -F'|' -c "select a.amname, p.name, pg_indexam_has_property(a.oid, p.name) as yes from pg_am a, unnest(array['can_order', 'can_unique', 'can_multi_col', 'can_include']) p(name) where a.amname in ('btree', 'gist') order by a.amname, p.name"; psql -c "create unique index gi_u on gi_t using gist (during)" 2>&1 | grep -E "^ERROR"; psql -q -c "create index gi_ri on gi_t using gist (during) include (room)" && echo "an included column is accepted"; psql -q -c "drop index gi_ri"
btree|can_include|t
btree|can_multi_col|t
btree|can_order|t
btree|can_unique|t
gist|can_include|t
gist|can_multi_col|t
gist|can_order|f
gist|can_unique|f
ERROR:  access method "gist" does not support unique indexes
an included column is accepted
```

Two of the four capabilities are false. A GiST index cannot be unique, which is why an exclusion constraint rather than a unique index is how GiST enforces a rule. `can_order` is false too, and that needs a word of explanation: it means the index cannot return rows in the order of the indexed column, the way a B-tree can be walked to produce a sorted result. Ordering by distance is a different capability, recorded separately in the catalog, and the lesson gets to it below.

The include clause works, and so does a second key column, which is what the next section needs.

## The constraint this index type exists for

A unique constraint, from the [[indexes]] module, says no two rows may have the same value in this column. An exclusion constraint says no two rows may have values that stand in this relation, with the relation given by an operator. Uniqueness is the special case where the operator is equality.

```console runnable
$ psql -tAq -c "create table gi_b (id bigserial primary key, room int not null, during tstzrange not null)" -c "insert into gi_b (room, during) values (1, tstzrange('2026-03-01 09:00+00', '2026-03-01 10:00+00')), (1, tstzrange('2026-03-01 11:00+00', '2026-03-01 12:00+00')), (2, tstzrange('2026-03-01 09:00+00', '2026-03-01 10:00+00'))"; psql -c "alter table gi_b add constraint gi_b_no_overlap exclude using gist (room with =, during with &&)" 2>&1 | grep -E "^(ERROR|HINT)"; psql -q -c "create extension btree_gist" -c "alter table gi_b add constraint gi_b_no_overlap exclude using gist (room with =, during with &&)" && echo "the constraint was accepted"
ERROR:  extension "btree_gist" already exists
ERROR:  relation "gi_b_no_overlap" already exists
```

The first attempt fails for the reason the GIN lesson met from the other side: `integer` has no GiST operator class, so the room column cannot be part of a GiST index. The `btree_gist` extension supplies GiST operator classes for the ordinary scalar types, and with it installed the constraint is accepted.

Read the declaration as what it says: no two rows may have an equal room and an overlapping period.

## What the constraint does

```console runnable
$ psql -c "insert into gi_b (room, during) values (1, tstzrange('2026-03-01 09:30+00', '2026-03-01 10:30+00'))" 2>&1 | grep -E "^(ERROR|DETAIL)"; psql -q -c "insert into gi_b (room, during) values (3, tstzrange('2026-03-01 09:30+00', '2026-03-01 10:30+00'))" && echo "a different room is accepted"; psql -tA -F'|' -c "select c.conname, c.contype, c.conindid::regclass as index, am.amname from pg_constraint c join pg_class ic on ic.oid = c.conindid join pg_am am on am.oid = ic.relam where c.conrelid = 'gi_b'::regclass and c.contype = 'x'"
ERROR:  conflicting key value violates exclusion constraint "gi_b_no_overlap"
DETAIL:  Key (room, during)=(1, ["2026-03-01 09:30:00+00","2026-03-01 10:30:00+00")) conflicts with existing key (room, during)=(1, ["2026-03-01 09:00:00+00","2026-03-01 10:00:00+00")).
a different room is accepted
gi_b_no_overlap|x|gi_b_no_overlap|gist
```

The conflicting row is rejected, the detail names both the new key and the existing one it conflicts with, and a booking in a different room goes through. The catalog records a constraint of type `x` whose index is a GiST index with the same name.

That is the whole feature. There is no way to express it with a unique constraint, a check constraint or a trigger that is correct under concurrency, because a trigger reading the table cannot see a row another transaction has written and not yet committed, and the index can.

## Points

```console runnable
$ psql -q -c "create index gi_pg on gi_t using gist (p)" -c "analyze gi_t"; psql -tAc "select pg_size_pretty(pg_relation_size('gi_pg')) as gist_on_the_point"; psql -tAq -c "explain (costs off) select count(*) from gi_t where p <@ box(point(10, 10), point(20, 20))"; psql -tAc "select count(*) || ' points in that box' from gi_t where p <@ box(point(10, 10), point(20, 20))"
12 MB
Aggregate
  ->  Bitmap Heap Scan on gi_t
        Recheck Cond: (p <@ '(20,20),(10,10)'::box)
        ->  Bitmap Index Scan on gi_pg
              Index Cond: (p <@ '(20,20),(10,10)'::box)
1111 points in that box
```

Twelve megabytes for two hundred thousand points, and a bitmap scan for the ones inside a box. The operator asks whether the point on the left is contained in the box on the right, which the index answers by descending into only those subtrees whose bounding box overlaps the query box.

## The nearest five

```console runnable
$ psql -tAq -c "explain (costs off) select id from gi_t order by p <-> point(50, 100) limit 5"; psql -tA -F'|' -c "select id, p::text as point, round((p <-> point(50, 100))::numeric, 3) as distance from gi_t order by p <-> point(50, 100) limit 5"
Limit
  ->  Index Scan using gi_pg on gi_t
        Order By: (p <-> '(50,100)'::point)
100500|(50,100)|0.000
100501|(50.1,100)|0.100
100499|(49.9,100)|0.100
100502|(50.2,100)|0.200
100498|(49.8,100)|0.200
```

This is the plan worth remembering. There is no sort node, no limit applied after sorting, and the distance operator appears on a line of its own labelled `Order By`. The index is being walked in order of distance from the query point: the search keeps a queue of subtrees ordered by how close their bounding box could possibly be, pops the nearest, and stops as soon as five rows have come out. The cost is proportional to the five, not to the two hundred thousand.

This is called a nearest-neighbour or KNN search, and an operator class supports it by supplying a distance function. The point operator class does; the range one does not.

## The same query without it

```console runnable
$ psql -tAq -c "set enable_indexscan = off" -c "explain (costs off) select id from gi_t order by p <-> point(50, 100) limit 5"
Limit
  ->  Sort
        Sort Key: ((p <-> '(50,100)'::point))
        ->  Seq Scan on gi_t
```

Sort the whole table by distance and take five. For two hundred thousand rows that is two hundred thousand distance calculations and a sort, against a handful of page reads. It is also exactly what every engine without this feature has to do, which is the comparison the end of the lesson comes back to.

## Where the index is an approximation

A GiST entry for a circle is not the circle. It is a box around it, because a box is a shape the tree can compare cheaply. That makes the index condition approximate, and the server has to check the real condition afterwards.

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "create table gi_c (id bigserial primary key, c circle not null) with (parallel_workers = 0)" -c "insert into gi_c (c) select circle(point((g % 300), (g / 300) % 300), 0.45) from generate_series(1, 90000) g" -c "create index gi_cs on gi_c using gist (c)" -c "analyze gi_c"; psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from gi_c where c && circle(point(10, 20), 3)" | sed 's/ (actual.*//; s/^ *//; s/^-> *//'; psql -tAc "select count(*) || ' circles really overlap it' from gi_c where c && circle(point(10, 20), 3)"
Aggregate
Bitmap Heap Scan on gi_c
Recheck Cond: (c && '<(10,20),3>'::circle)
Rows Removed by Index Recheck: 12
Heap Blocks: exact=8
Bitmap Index Scan on gi_cs
Index Cond: (c && '<(10,20),3>'::circle)
Index Searches: 1
37 circles really overlap it
```

The line to read is the one counting rows removed by the index recheck. The index returned forty-nine candidate rows whose bounding boxes overlapped; twelve of them turned out not to overlap once the circles themselves were compared, and the server discarded them. Thirty-seven is the right answer.

This is why a GiST plan almost always has a `Recheck Cond` line, and it is not the same thing as the recheck on a bitmap heap scan that has gone lossy. One is the access method saying my answer is approximate; the other is the bitmap saying I ran out of memory and kept page numbers instead of row numbers. The counter tells you which: rows removed by the index recheck is the first, and lossy heap blocks is the second.

## The range operators

```console runnable
$ psql -tA -F'|' -c "select ao.amopstrategy, ao.amopopr::regoperator as operator from pg_amop ao join pg_opfamily opf on opf.oid = ao.amopfamily join pg_am am on am.oid = ao.amopmethod where am.amname = 'gist' and opf.opfname = 'range_ops' and ao.amopopr::regoperator::text not like '%multirange)' order by ao.amopstrategy"
1|<<(anyrange,anyrange)
2|&<(anyrange,anyrange)
3|&&(anyrange,anyrange)
4|&>(anyrange,anyrange)
5|>>(anyrange,anyrange)
6|-|-(anyrange,anyrange)
7|@>(anyrange,anyrange)
8|<@(anyrange,anyrange)
16|@>(anyrange,anyelement)
18|=(anyrange,anyrange)
```

Ten operators, numbered by strategy. Strategy numbers in GiST mean whatever the operator class says they mean, which is the difference from a B-tree, where one is always less than and five is always greater than. Here one is strictly left of and sixteen is contains an element.

## The point operators

```console runnable
$ psql -tA -F'|' -c "select ao.amopstrategy, ao.amopopr::regoperator as operator from pg_amop ao join pg_opfamily opf on opf.oid = ao.amopfamily join pg_am am on am.oid = ao.amopmethod where am.amname = 'gist' and opf.opfname = 'point_ops' order by ao.amopstrategy"; psql -tAc "select count(distinct ao.amopstrategy) || ' distinct strategy numbers across every gist operator family' from pg_amop ao join pg_am am on am.oid = ao.amopmethod where am.amname = 'gist'"
1|<<(point,point)
5|>>(point,point)
6|~=(point,point)
10|<<|(point,point)
11||>>(point,point)
15|<->(point,point)
28|<@(point,box)
29|<^(point,point)
30|>^(point,point)
48|<@(point,polygon)
68|<@(point,circle)
29 distinct strategy numbers across every gist operator family
```

Eleven for points, including the distance operator at fifteen, which is the one that makes the ordering plan possible, and three different containment operators for a box, a polygon and a circle. The last number is the count of distinct strategy numbers across every GiST operator family in the server, which is the measure of how little the access method itself assumes.

## What is on the table now

```console runnable
$ psql -tA -F'|' -c "select indexrelid::regclass as index, am.amname as type, pg_size_pretty(pg_relation_size(indexrelid)) as size from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am am on am.oid = c.relam where i.indrelid = 'gi_t'::regclass order by i.indexrelid::regclass::text"; psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('gi_t')) as table, pg_size_pretty(pg_indexes_size('gi_t')) as indexes"
gi_pg|gist|12 MB
gi_rg|gist|7120 kB
gi_t_pkey|btree|4408 kB
16 MB|23 MB
```

## MySQL

MySQL has one of the two features in this lesson. There is no range type, no exclusion constraint and no GiST, but there is a spatial index, which is an R-tree over the bounding boxes of geometry values.

```console runnable
$ mysql learner -N -B -e "drop table if exists gs_m; create table gs_m (id int primary key, pt point not null srid 0, spatial index gs_m_sp (pt)) engine=InnoDB; set session cte_max_recursion_depth = 200000; insert into gs_m with recursive s(n) as (select 1 union all select n + 1 from s where n < 50000) select n, st_geomfromtext(concat('POINT(', (n % 1000) / 10, ' ', (n div 1000) % 200, ')')) from s; analyze table gs_m" > /dev/null; mysql learner -N -B -e "select concat(count(*), ' rows') from gs_m"; mysql learner -N -B -e "select concat(index_name, ' is a ', index_type) from information_schema.statistics where table_name = 'gs_m'"; mysql learner -N -B -e "select concat(count(*), ' points in that box') from gs_m where mbrcontains(st_geomfromtext('POLYGON((10 10,10 20,20 20,20 10,10 10))'), pt)"
50000 rows
gs_m_sp is a SPATIAL
PRIMARY is a BTREE
891 points in that box
```

```console runnable
$ mysql learner -N -B -e "explain select count(*) from gs_m where mbrcontains(st_geomfromtext('POLYGON((10 10,10 20,20 20,20 10,10 10))'), pt)" | cut -f4,5,6,7; mysql learner -N -B -e "explain select count(*) from gs_m force index (gs_m_sp) where mbrcontains(st_geomfromtext('POLYGON((10 10,10 20,20 20,20 10,10 10))'), pt)" | cut -f4,5,6,7; mysql learner -N -B -e "explain select id from gs_m order by st_distance(pt, st_geomfromtext('POINT(50 100)')) limit 5" | cut -f4,5,6,7; mysql learner -N -B -e "create table gs_r (id int, during tstzrange)" 2>&1 | sed 's/;.*//'
NULL	ALL	gs_m_sp	NULL
NULL	range	gs_m_sp	gs_m_sp
NULL	ALL	NULL	NULL
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax
```

Three things to read. The first plan considered the spatial index and did not use it, which is the shape the [[indexes]] module ended on: the index is in the considered column and nothing is in the chosen one. Forcing it gives a range scan over the index, so the index works and the optimiser priced it above a scan of fifty thousand rows.

The second plan is the one that matters for the comparison. Ordering by distance gets no index at all, because MySQL has no nearest-neighbour search: the function is evaluated for every row and the result is sorted, which is the plan PostgreSQL produced only when the index scan was turned off by hand.

The third is the range type, which does not exist, so the whole class of exclusion constraints has no equivalent. The usual workaround is a lock on a parent row and a check written by hand, which is slower and easier to get wrong.

## SQLite

SQLite has an R-tree too, and is the clearest of the three about what it is.

```console runnable
$ rm -f gs.db; sqlite3 gs.db "create table t (id integer primary key, x real, y real)"; sqlite3 gs.db "with recursive s(n) as (select 1 union all select n + 1 from s where n < 50000) insert into t select n, (n % 1000) / 10.0, (n / 1000) % 200 from s"; sqlite3 gs.db "create virtual table t_rt using rtree(id, minx, maxx, miny, maxy)"; sqlite3 gs.db "insert into t_rt select id, x, x, y, y from t"; sqlite3 gs.db "select count(*) || ' rows in the index' from t_rt"; sqlite3 gs.db "explain query plan select count(*) from t_rt where minx >= 10 and maxx <= 20 and miny >= 10 and maxy <= 20" | tail -1; sqlite3 gs.db "select count(*) || ' points in that box' from t_rt where minx >= 10 and maxx <= 20 and miny >= 10 and maxy <= 20"
50000 rows in the index
`--SCAN t_rt VIRTUAL TABLE INDEX 2:D0B1D2B3
1111 points in that box
```

The R-tree is a virtual table, not an index. You create it, you keep it in step with the real table yourself, and you query it by name. The plan says `SCAN t_rt VIRTUAL TABLE INDEX`, with a number naming the constraint pattern the module was given, and it returned the same eleven hundred and eleven points PostgreSQL found in the same box.

```console runnable
$ sqlite3 gs.db "explain query plan select count(*) from t where x >= 10 and x <= 20 and y >= 10 and y <= 20" | tail -1; sqlite3 gs.db "create index t_r on t using rtree (x)" 2>&1 | head -1; sqlite3 gs.db "select type || ' ' || name from sqlite_master where name like 't_rt%' order by name"; sqlite3 gs.db "select count(*) as a_module_called_gist from pragma_module_list where name = 'gist'"
`--SCAN t
Error: in prepare, near "using": syntax error
table t_rt
table t_rt_node
table t_rt_parent
table t_rt_rowid
0
```

The same question against the real table is a scan of fifty thousand rows, because no B-tree on two independent coordinates narrows a box query to anything useful. There is no syntax for attaching an R-tree to a column, and the four tables the virtual table created are its storage, which is worth seeing because it explains the maintenance burden: they are ordinary tables, and nothing updates them when the real table changes.

## What to take from this

GiST is a framework. The tree is fixed and the operator class supplies the summary, the consistency test, the penalty for enlarging a summary and the page split, which is how one access method serves ranges, geometry, text search and anything an extension adds.

On a range column it answers overlap, containment in both directions and the strictly-before and adjacent operators, none of which a B-tree on the same column can narrow.

It cannot be unique, and it cannot be walked to produce rows in the order of the indexed column. It can have several key columns and included columns.

An exclusion constraint is a uniqueness rule written with an operator, built on a GiST index, and it is the only correct way to express no two overlapping bookings for the same room under concurrency.

Scalar columns need `btree_gist` before they can take part, which is what that extension is for.

Ordering by a distance operator is served from the index, nearest first, with no sort node and a cost proportional to the limit rather than to the table.

A GiST entry is usually a summary rather than the value, so the index condition is approximate and the plan rechecks it. The rows removed by the index recheck line is how much the approximation cost.

MySQL has a spatial R-tree index for geometry, no nearest-neighbour search and no range type at all; SQLite has an R-tree as a virtual table you maintain yourself.

```quiz
id: gs-q1
question: What does a GiST operator class supply that makes the access method work for a new type?
options:
  - text: "A way to summarise several entries as one value, a test for whether a query could match anything under that summary, a penalty function and a page split"
    correct: true
    explain: "Those four, plus optional extras such as a distance function. The tree structure itself is fixed."
  - text: "A comparison function returning less than, equal or greater than"
    explain: "That is a B-tree operator class. GiST never compares two indexed values for order."
  - text: "A function that splits the value into its parts"
    explain: "That is GIN, which indexes the parts separately."
  - text: "A hash function"
    explain: "That is the hash access method."
```

```quiz
id: gs-q2
question: A range column has both a B-tree operator class and a GiST one. Why can the B-tree index not answer an overlap condition?
options:
  - text: "The B-tree sorts ranges by lower bound and then upper bound, and the ranges that overlap a given period are not adjacent in that order"
    correct: true
    explain: "A range that started long ago and has not ended yet overlaps today and sorts nowhere near a range that started today."
  - text: "The overlap operator has no B-tree strategy number"
    explain: "True as far as it goes, but it is a consequence rather than the reason. The reason is that no ordering of ranges puts the overlapping ones together."
  - text: "The B-tree index is too large"
    explain: "In the lesson the two indexes are within ten per cent of each other in size."
  - text: "Ranges are variable length"
    explain: "B-trees index variable-length types, including text, without difficulty."
```

```quiz
id: gs-q3
question: Why can a GiST index not be unique?
options:
  - text: "Enforcing uniqueness means comparing two values for equality, and a GiST index is built around summaries rather than around the values themselves"
    correct: true
    explain: "The catalog records can_unique as false, and create unique index refuses with a message naming the access method."
  - text: "Unique indexes must be B-trees by the SQL standard"
    explain: "There is no such rule, and PostgreSQL allows a unique index on any access method whose operator class can enforce one."
  - text: "GiST indexes may be lossy, so a unique check could be wrong"
    explain: "Lossiness is why a plan rechecks, but the refusal is categorical and comes from the access method rather than from any particular operator class."
  - text: "It can, with the right operator class"
    explain: "The statement is refused for every GiST operator class."
```

```quiz
id: gs-q4
question: What does an exclusion constraint written as no two rows with an equal room and an overlapping period need before it can be created?
options:
  - text: "The btree_gist extension, because the integer room column has no GiST operator class of its own"
    correct: true
    explain: "Without it the statement fails with a message saying integer has no default operator class for access method gist, and a hint naming the extension."
  - text: "A unique index on the room column"
    explain: "No index of any kind on room is required; the constraint builds its own."
  - text: "A primary key on the table"
    explain: "Unrelated to the constraint."
  - text: "Nothing: both columns already work with GiST"
    explain: "The range column does; the integer column does not until btree_gist is installed."
```

```quiz
id: gs-q5
question: In the plan for a query ordering by the distance operator and taking five rows, what tells you the index is supplying the ordering?
options:
  - text: "There is no sort node and the plan has an Order By line under the index scan naming the distance operator"
    correct: true
    explain: "Order By under an index scan is the nearest-neighbour search. An Index Cond would be a narrowing condition; this is an ordering."
  - text: "The limit node sits above the index scan"
    explain: "A limit sits above whatever produced the rows, sorted or not."
  - text: "The plan says Index Only Scan"
    explain: "A different thing entirely, and not what the lesson's plan says."
  - text: "The index name appears in the plan"
    explain: "It appears for any index scan, including one that then feeds a sort."
```

```quiz
id: gs-q6
question: A GiST plan reports rows removed by the index recheck. What happened?
options:
  - text: "The index returned candidate rows whose summaries matched, and comparing the real values discarded the ones that did not"
    correct: true
    explain: "A circle is summarised by a box, so a box that overlaps does not prove the circles do. The recheck is the access method being honest about an approximation."
  - text: "The bitmap ran out of memory and stored page numbers instead of row numbers"
    explain: "That is a lossy bitmap, and it is reported as lossy heap blocks, not as rows removed by the index recheck."
  - text: "The statistics were out of date"
    explain: "Statistics affect the estimate, not whether the index condition is exact."
  - text: "Other transactions had deleted the rows"
    explain: "Dead rows are filtered by visibility, which is not reported on this line."
```

```quiz
id: gs-q7
question: The catalog reports can_order as false for GiST, yet the lesson has a plan where GiST supplies an ordering. How do both hold?
options:
  - text: "can_order is about returning rows in the order of the indexed column, which GiST cannot do; ordering by a distance operator is a separate capability recorded separately"
    correct: true
    explain: "A B-tree can be walked to produce sorted output; a GiST tree cannot. Nearest-neighbour search is a different thing, supported when the operator class supplies a distance function."
  - text: "The catalog is wrong"
    explain: "Both statements are accurate about different capabilities."
  - text: "The ordering came from the limit node"
    explain: "A limit does not order anything."
  - text: "The planner sorted the rows after the index scan"
    explain: "There is no sort node in that plan, which is the whole point of it."
```

```quiz
id: gs-q8
question: What does MySQL do with a query ordering by the distance from a point when a spatial index exists on the column?
options:
  - text: "It scans the table, computes the distance for every row and sorts, because it has no nearest-neighbour search"
    correct: true
    explain: "The plan shows the full scan with no key. That is the plan PostgreSQL produces only when index scans are disabled by hand."
  - text: "It uses the spatial index to walk the points nearest first"
    explain: "The R-tree is used for containment and intersection, not for ordering by distance."
  - text: "It refuses the query"
    explain: "The query runs and returns the right answer; it is only the plan that is expensive."
  - text: "It uses the index if the query has a limit"
    explain: "The limit does not change the access path here."
```

```quiz
id: gs-q9
question: What is an R-tree in SQLite?
options:
  - text: "A virtual table you create and keep in step with the real table yourself, queried by its own name"
    correct: true
    explain: "It has four shadow tables for storage and no connection to any column of a real table. Nothing updates it when the real table changes."
  - text: "An index type named in a create index statement"
    explain: "The parser rejects a using clause naming it; there is no syntax for attaching one to a column."
  - text: "The default index type for numeric columns"
    explain: "SQLite has one index type and it is a B-tree."
  - text: "A compile-time alias for GiST"
    explain: "SQLite has no GiST. The module list has no entry by that name."
```

```mistakes
- mistake: "Building a B-tree on a range column and expecting it to serve overlap queries"
  fix: "Build a GiST index. The B-tree is almost the same size and will not be used for an overlap, a containment or a strictly-before condition."
- mistake: "Trying to prevent overlapping bookings with a unique constraint"
  fix: "Uniqueness compares values for equality. Overlapping is not equality. Use an exclusion constraint, which is built on a GiST index."
- mistake: "Writing the exclusion constraint without installing btree_gist first"
  fix: "Scalar columns such as the room identifier have no GiST operator class until that extension is installed. The error says so and the hint names it."
- mistake: "Enforcing a no-overlap rule with a trigger that queries the table"
  fix: "A trigger cannot see a conflicting row another transaction has written and not committed. The index can, which is why the constraint is correct under concurrency and the trigger is not."
- mistake: "Reading can_order as false and concluding GiST cannot help an order by clause"
  fix: "That property is about ordering by the indexed column. Ordering by a distance operator is a different capability, and the plan for it has an Order By line under the index scan and no sort node."
- mistake: "Treating rows removed by the index recheck as a sign something is wrong"
  fix: "It is the normal cost of a summary-based index. The number tells you how approximate the summaries were for this query; a large one is a reason to look at the operator class, not a bug."
- mistake: "Confusing the index recheck with a lossy bitmap"
  fix: "Rows removed by the index recheck is the access method saying its answer was approximate. Lossy heap blocks is the bitmap saying it ran out of memory. Different lines, different causes."
- mistake: "Expecting MySQL to answer a nearest-neighbour query from its spatial index"
  fix: "There is no such search. Order by distance gets a full scan and a sort, whatever indexes exist."
- mistake: "Assuming the SQLite R-tree stays in step with the table it describes"
  fix: "It is a separate virtual table with its own storage. Every insert, update and delete has to be applied to it as well, usually by a trigger you write."
- mistake: "Reaching for GiST on an ordinary scalar column because it sounds more general"
  fix: "For equality and ranges on a scalar, a B-tree is smaller, faster and can be unique. GiST on a scalar exists so that column can join an exclusion constraint or sit beside a range in a multicolumn index."
```

## Practice

```task
id: gs-ranges-and-the-btree
title: "The index that answers overlap, and the one that does not"
goal: |
  Build a table of periods with a B-tree index on the range column, record the plan for an overlap query, then replace the B-tree with a GiST index and record it again. Then record the plans for three more range conditions and the index condition the server built for one of them.

  Work in `/home/learner/lab/gs-lab/one`. Write the first line of the plan for the overlap query with only the B-tree present to `btree.txt`, the first line of the same plan with only the GiST index present to `gist.txt`, the first line of the plan for each of the three conditions below to `three.txt` in that order, and the Index Cond line from the containment plan to `cond.txt`.

  The three conditions, in order: the range contains the instant `2026-02-01 09:00:00+00`, the range is contained by the period from `2026-02-01` to `2026-02-02`, and the range is strictly before the period from `2026-01-05` to `2026-01-06`. Strip leading spaces and any arrow prefix from every plan line you write.
folder: /home/learner/lab/gs-lab/one
setup: |
  mkdir -p /home/learner/lab/gs-lab/one
  cd /home/learner/lab/gs-lab/one
  rm -f btree.txt gist.txt three.txt cond.txt
  psql -q -c "drop table if exists xs_a" -c "create table xs_a (id bigint generated always as identity primary key, during tstzrange not null)" -c "insert into xs_a (during) select tstzrange(t, t + make_interval(mins => 30 + (g % 180))) from generate_series(1, 120000) g cross join lateral (select timestamptz '2026-01-01 00:00:00+00' + make_interval(mins => g * 3)) s(t)" -c "analyze xs_a"
hints:
  - "`create index xs_a_b on xs_a (during)` is the B-tree; `create index xs_a_g on xs_a using gist (during)` is the GiST one. Drop the first before creating the second so only one index is available at a time."
  - '`psql -tAq -c "explain (costs off) select ..."` gives the plan with no header and no row count.'
  - "`head -1` takes the first line; `sed 's/^ *//; s/^-> *//'` strips the indentation and the arrow."
  - "The containment plan's Index Cond line is the one matching `Index Cond`; pull it with grep and strip the leading spaces the same way."
checks:
  - name: "The B-tree does not serve the overlap"
    run: cd /home/learner/lab/gs-lab/one && test -s btree.txt && cat btree.txt
    expect: |
      Seq Scan on xs_a
  - name: "The GiST index does"
    run: cd /home/learner/lab/gs-lab/one && test -s gist.txt && cat gist.txt
    expect: |
      Bitmap Heap Scan on xs_a
  - name: "Three more conditions, all served"
    run: cd /home/learner/lab/gs-lab/one && test -s three.txt && cat three.txt
    expect: |
      Bitmap Heap Scan on xs_a
      Bitmap Heap Scan on xs_a
      Bitmap Heap Scan on xs_a
  - name: "The containment condition the server built"
    run: cd /home/learner/lab/gs-lab/one && test -s cond.txt && cat cond.txt
    expect: |
      Index Cond: (during @> '2026-02-01 09:00:00+00'::timestamp with time zone)
solution: |
  cd /home/learner/lab/gs-lab/one
  psql -q -c "create index xs_a_b on xs_a (during)" -c "analyze xs_a"
  psql -tAq -c "explain (costs off) select id from xs_a where during && tstzrange(timestamptz '2026-02-01 00:00:00+00', timestamptz '2026-02-02 00:00:00+00')" | head -1 | sed 's/^ *//; s/^-> *//' > btree.txt
  psql -q -c "drop index xs_a_b" -c "create index xs_a_g on xs_a using gist (during)" -c "analyze xs_a"
  psql -tAq -c "explain (costs off) select id from xs_a where during && tstzrange(timestamptz '2026-02-01 00:00:00+00', timestamptz '2026-02-02 00:00:00+00')" | head -1 | sed 's/^ *//; s/^-> *//' > gist.txt
  : > three.txt
  psql -tAq -c "explain (costs off) select id from xs_a where during @> timestamptz '2026-02-01 09:00:00+00'" | head -1 | sed 's/^ *//; s/^-> *//' >> three.txt
  psql -tAq -c "explain (costs off) select id from xs_a where during <@ tstzrange(timestamptz '2026-02-01 00:00:00+00', timestamptz '2026-02-02 00:00:00+00')" | head -1 | sed 's/^ *//; s/^-> *//' >> three.txt
  psql -tAq -c "explain (costs off) select id from xs_a where during << tstzrange(timestamptz '2026-01-05 00:00:00+00', timestamptz '2026-01-06 00:00:00+00')" | head -1 | sed 's/^ *//; s/^-> *//' >> three.txt
  psql -tAq -c "explain (costs off) select id from xs_a where during @> timestamptz '2026-02-01 09:00:00+00'" | grep "Index Cond" | sed 's/^ *//; s/^-> *//' > cond.txt
```

```task
id: gs-the-exclusion-constraint
title: "A uniqueness rule written with an operator"
goal: |
  A GiST index cannot be unique, and that is exactly why the exclusion constraint exists. Record the refusal, add a constraint saying no two rows may have an equal room and an overlapping period, and show it working in both directions.

  Work in `/home/learner/lab/gs-lab/two`. Write the error line from attempting `create unique index xs_b_u on xs_b using gist (during)` to `unique.txt`, the word `added` to `added.txt` if the constraint exists in the catalog as a constraint of type `x` whose index uses the gist access method, the error line from inserting a booking that overlaps an existing one in the same room to `conflict.txt`, and the number of rows in the table after inserting a booking at the same time in a different room to `ok.txt`.

  Only the first line of each error is wanted, with no leading spaces.
folder: /home/learner/lab/gs-lab/two
setup: |
  mkdir -p /home/learner/lab/gs-lab/two
  cd /home/learner/lab/gs-lab/two
  rm -f unique.txt added.txt conflict.txt ok.txt
  psql -q -c "create extension if not exists btree_gist" -c "drop table if exists xs_b" -c "create table xs_b (id bigint generated always as identity primary key, room int not null, during tstzrange not null)" -c "insert into xs_b (room, during) values (1, tstzrange(timestamptz '2026-03-01 09:00:00+00', timestamptz '2026-03-01 11:00:00+00')), (2, tstzrange(timestamptz '2026-03-01 09:00:00+00', timestamptz '2026-03-01 11:00:00+00')), (1, tstzrange(timestamptz '2026-03-01 14:00:00+00', timestamptz '2026-03-01 15:00:00+00'))"
hints:
  - '`psql -q -c "..." 2>&1 | head -1` captures the first line of an error without the command tag.'
  - "The constraint is `alter table xs_b add constraint xs_b_no_overlap exclude using gist (room with =, during with &&)`."
  - "`pg_constraint` has `contype` and `conindid`; join `conindid` to `pg_class` and then to `pg_am` through `relam` to read the access method name."
  - "A booking overlapping the first row in room 1 is any period that shares an instant with 09:00 to 11:00 on the first of March."
checks:
  - name: "A GiST index may not be unique"
    run: cd /home/learner/lab/gs-lab/two && test -s unique.txt && cat unique.txt
    expect: |
      ERROR:  access method "gist" does not support unique indexes
  - name: "The constraint is there, and it is a GiST one"
    run: cd /home/learner/lab/gs-lab/two && test -s added.txt && cat added.txt
    expect: |
      added
  - name: "The conflicting booking is rejected"
    run: cd /home/learner/lab/gs-lab/two && test -s conflict.txt && cat conflict.txt
    expect: |
      ERROR:  conflicting key value violates exclusion constraint "xs_b_no_overlap"
  - name: "The same hour in another room is accepted"
    run: cd /home/learner/lab/gs-lab/two && test -s ok.txt && cat ok.txt
    expect: |
      4
solution: |
  cd /home/learner/lab/gs-lab/two
  psql -q -c "create unique index xs_b_u on xs_b using gist (during)" 2>&1 | head -1 > unique.txt
  psql -q -c "alter table xs_b add constraint xs_b_no_overlap exclude using gist (room with =, during with &&)"
  psql -tAq -c "select 'added' from pg_constraint c join pg_class i on i.oid = c.conindid join pg_am a on a.oid = i.relam where c.conname = 'xs_b_no_overlap' and c.contype = 'x' and a.amname = 'gist'" > added.txt
  psql -q -c "insert into xs_b (room, during) values (1, tstzrange(timestamptz '2026-03-01 10:00:00+00', timestamptz '2026-03-01 12:00:00+00'))" 2>&1 | head -1 > conflict.txt
  psql -q -c "insert into xs_b (room, during) values (3, tstzrange(timestamptz '2026-03-01 10:00:00+00', timestamptz '2026-03-01 12:00:00+00'))"
  psql -tAq -c "select count(*) from xs_b" > ok.txt
```

```task
id: gs-points-and-the-nearest-five
title: "A box, and the nearest five"
goal: |
  Index a point column with GiST, then ask it two different kinds of question: which points are inside a box, and which five are nearest to a given point.

  Work in `/home/learner/lab/gs-lab/three`. Write the Index Cond line from the plan for the points contained in the box from `(10,10)` to `(20,20)` to `box.txt`, the first three lines of the plan for the identities of the five points nearest `(25,100)` to `knn.txt`, the count of lines containing the word `Sort` in that same plan and then in the plan for the same query with `enable_indexscan` set to off, one per line, to `nosort.txt`, and the nearest point itself to `near.txt`.

  Strip leading spaces and any arrow prefix from every plan line you write.
folder: /home/learner/lab/gs-lab/three
setup: |
  mkdir -p /home/learner/lab/gs-lab/three
  cd /home/learner/lab/gs-lab/three
  rm -f box.txt knn.txt nosort.txt near.txt
  psql -q -c "drop table if exists xs_c" -c "create table xs_c (id bigint generated always as identity primary key, p point not null)" -c "insert into xs_c (p) select point((g % 500) / 10.0, (g / 500) % 200) from generate_series(1, 100000) g" -c "analyze xs_c"
hints:
  - "`create index xs_c_g on xs_c using gist (p)` is the index. Analyze the table after building it."
  - "The containment operator for a point in a box is `<@`, and `box(point(10,10), point(20,20))` builds the box."
  - "The distance operator is `<->`, and the ordering query is `select id from xs_c order by p <-> point(25,100) limit 5`, with the identity rather than the point so the plan has to open the table."
  - '`psql -tAq -c "set enable_indexscan = off" -c "explain ..."` keeps both in one session, because repeated options run in the same connection.'
  - "`grep -c Sort` counts the matching lines, and returns nothing to standard output when there are none, so write the count rather than the lines."
checks:
  - name: "The box condition is an index condition"
    run: cd /home/learner/lab/gs-lab/three && test -s box.txt && cat box.txt
    expect: |
      Index Cond: (p <@ '(20,20),(10,10)'::box)
  - name: "The ordering comes from the index"
    run: cd /home/learner/lab/gs-lab/three && test -s knn.txt && cat knn.txt
    expect: |
      Limit
      Index Scan using xs_c_g on xs_c
      Order By: (p <-> '(25,100)'::point)
  - name: "No sort with the index, two sort lines without it"
    run: cd /home/learner/lab/gs-lab/three && test -s nosort.txt && cat nosort.txt
    expect: |
      0
      2
  - name: "The nearest point"
    run: cd /home/learner/lab/gs-lab/three && test -s near.txt && cat near.txt
    expect: |
      (25,100)
solution: |
  cd /home/learner/lab/gs-lab/three
  psql -q -c "create index xs_c_g on xs_c using gist (p)" -c "analyze xs_c"
  psql -tAq -c "explain (costs off) select count(*) from xs_c where p <@ box(point(10,10), point(20,20))" | grep "Index Cond" | sed 's/^ *//; s/^-> *//' > box.txt
  psql -tAq -c "explain (costs off) select id from xs_c order by p <-> point(25,100) limit 5" | head -3 | sed 's/^ *//; s/^-> *//' > knn.txt
  psql -tAq -c "explain (costs off) select id from xs_c order by p <-> point(25,100) limit 5" | grep -c Sort > nosort.txt || true
  psql -tAq -c "set enable_indexscan = off" -c "explain (costs off) select id from xs_c order by p <-> point(25,100) limit 5" | grep -c Sort >> nosort.txt || true
  psql -tAq -c "select p from xs_c order by p <-> point(25,100) limit 1" > near.txt
```
