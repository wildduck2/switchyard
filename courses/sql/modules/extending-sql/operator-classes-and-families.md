---
id: operator-classes-and-families
title: "Operator classes and families"
summary: "An operator class is a short statement that says which of your operators plays which role for one index method, and it is the row three lessons have been waiting for."
minutes: 45
objectives:
  - "Create a btree operator class over a type of your own and read the three catalog rows it writes."
  - "Say what a strategy number is, and what a support function is for."
  - "Name the things a class turns on, and the two things it does not."
  - "Explain what a family holds that a class does not, and add a cross type comparison to one."
  - "Say why wrong strategy numbers give wrong answers rather than errors."
  - "Compare the Postgres arrangement with the only extensible comparison MySQL and SQLite offer."
---

The last three lessons built a type, six operators over it and an aggregate, and each one ended with the same list of things that still did not work. An ordering. A maximum. A distinct. A grouping. An index. Every one of those refusals pointed at the same missing thing, and this lesson writes it.

The thing is an operator class. It is one statement, it writes three rows, and it contains no code at all. What it says is which of your operators plays which role for one index method, and which functions that method may call. Everything structural in the last three lessons was waiting on it, and this lesson is mostly a tour of what arrives at once when it exists.

The lab is the same type the last three lessons used, built and dropped on the way through, beside the course MySQL server and a SQLite file.

## Where we left off

The library and its source are in a directory the server can read.

```console runnable
$ /bin/ls -1 /var/tmp/oc-lab
semver.c
semver.so
```

The type is twelve bytes, a base type, in the user defined category, and passed by reference.

```console runnable
$ psql -w -X -d learner -tAc "select typname, typlen, typtype, typcategory, typbyval from pg_type where typname = 'oc_v'"
oc_v|12|b|U|f
```

Six operators are over it, each naming an ordinary function, and the equality carries both join flags from the lesson before.

```console runnable
$ psql -w -X -d learner -tAc "select oprname, oprcode::regproc, oprcanmerge, oprcanhash from pg_operator where oprleft = 'oc_v'::regtype and oprright = 'oc_v'::regtype order by oprname"
<|oc_lt|f|f
<=|oc_le|f|f
<>|oc_ne|f|f
=|oc_eq|t|t
>|oc_gt|f|f
>=|oc_ge|f|f
```

Two thousand rows, two hundred and seventy three distinct versions, four packages.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as rows, count(distinct v::text) as versions, count(distinct pkg) as pkgs from oc_rel"
2000|273|4
```

And the two refusals this lesson is about. The first is an ordering.

```console runnable
$ psql -w -X -d learner -c "select v from oc_rel order by v limit 1"
ERROR:  could not identify an ordering operator for type oc_v
LINE 1: select v from oc_rel order by v limit 1
                                      ^
HINT:  Use an explicit ordering operator or modify the query.
```

The second is an index.

```console runnable
$ psql -w -X -d learner -c "create index oc_rel_v on oc_rel (v)"
ERROR:  data type oc_v has no default operator class for access method "btree"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

Both messages are about an operator class, and there is no row to find.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_opclass where opcintype = 'oc_v'::regtype"
0
```

There is a third consequence, quieter than the other two. The statistics collector has run over this table, and for this column it recorded the fraction of nulls and the average width and nothing else.

```console runnable
$ psql -w -X -d learner -tAc "select attname, null_frac, avg_width, n_distinct, most_common_vals is null as no_mcv, histogram_bounds is null as no_hist from pg_stats where tablename = 'oc_rel' and attname = 'v'"
v|0|12|0|t|t
```

No distinct count, no common values, no histogram. Gathering those means sorting a sample, and sorting means a comparison, and the collector looks for the comparison in an operator class.

## One statement, three rows

Here it is.

```console runnable
$ psql -w -X -d learner -c "create operator class oc_v_ops default for type oc_v using btree as operator 1 <, operator 2 <=, operator 3 =, operator 4 >=, operator 5 >, function 1 oc_cmp(oc_v, oc_v)"
CREATE OPERATOR CLASS
```

Read it as five roles and one function. The five numbers are strategy numbers, and for a btree index they are fixed by the access method and mean less than, less than or equal, equal, greater than or equal, and greater than, in that order. The statement does not say what less than means. It says that for a btree index over this type, the operator that plays the role the method calls strategy one is this one.

The function is a support function, and function one for a btree is the comparison that returns a negative number, zero or a positive number. That is the function the method actually calls while it walks a page, because comparing two keys with three operators would be three function calls where one will do. The operators are how a query is matched to the index. The support function is how the index does its work.

The class is one row.

```console runnable
$ psql -w -X -d learner -tAc "select o.opcname, m.amname, o.opcintype::regtype, o.opcdefault, o.opckeytype, o.opcowner::regrole from pg_opclass o join pg_am m on m.oid = o.opcmethod where o.opcintype = 'oc_v'::regtype"
oc_v_ops|btree|oc_v|t|0|learner
```

The method is named, the input type is named, the default flag is true which is what made the statement able to say default, and the storage type is zero meaning the index stores the type itself rather than some other representation. A GiST class over a long value may store a signature instead, and that is the column that says so.

The statement also created something that was not asked for.

```console runnable
$ psql -w -X -d learner -tAc "select f.opfname, m.amname, (select count(*) from pg_opclass c where c.opcfamily = f.oid) as classes from pg_opfamily f join pg_am m on m.oid = f.opfmethod where f.opfname = 'oc_v_ops'"
oc_v_ops|btree|1
```

A family, with the same name, holding one class. The family is where the operators and support functions actually live, and the class is a named entry point into it. For a single type that distinction looks like bookkeeping, and the section on families is where it starts to matter.

## Strategy numbers and support functions

Three psql listings read the three rows back. The class.

```console runnable
$ psql -w -X -d learner -c "\dAc btree oc_v"
                   List of operator classes
  AM   | Input type | Storage type | Operator class | Default? 
-------+------------+--------------+----------------+----------
 btree | oc_v       |              | oc_v_ops       | yes
(1 row)
```

The operators in the family.

```console runnable
$ psql -w -X -d learner -c "\dAo btree oc_v_ops"
            List of operators of operator families
  AM   | Operator family |   Operator    | Strategy | Purpose 
-------+-----------------+---------------+----------+---------
 btree | oc_v_ops        | <(oc_v,oc_v)  |        1 | search
 btree | oc_v_ops        | <=(oc_v,oc_v) |        2 | search
 btree | oc_v_ops        | =(oc_v,oc_v)  |        3 | search
 btree | oc_v_ops        | >=(oc_v,oc_v) |        4 | search
 btree | oc_v_ops        | >(oc_v,oc_v)  |        5 | search
(5 rows)
```

The purpose column says search, which means these operators are conditions an index scan can answer. There is another purpose, and it arrives later in this lesson.

The support functions.

```console runnable
$ psql -w -X -d learner -c "\dAp btree oc_v_ops"
                       List of support functions of operator families
  AM   | Operator family | Registered left type | Registered right type | Number | Function 
-------+-----------------+----------------------+-----------------------+--------+----------
 btree | oc_v_ops        | oc_v                 | oc_v                  |      1 | oc_cmp
(1 row)
```

One row, one function, registered for the pair of types it compares. A btree class may carry five more support functions and ours carries none of them, which the section after the family one gets to.

The whole family in four numbers.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as rows, count(distinct amoppurpose) as purposes, min(amopstrategy) as lowest, max(amopstrategy) as highest from pg_amop where amopfamily = (select oid from pg_opfamily where opfname = 'oc_v_ops')"
5|1|1|5
```

Five operator rows, one purpose, strategies one to five. That is the minimum a btree class can be, and it is also the whole of what this statement said.

## What the class turned on

The ordering that was refused four blocks ago.

```console runnable
$ psql -w -X -d learner -tAc "select v::text as version from oc_rel order by v limit 3"
1.0.0
1.0.0
1.0.0
```

And the other way.

```console runnable
$ psql -w -X -d learner -tAc "select v::text as version from oc_rel order by v desc limit 3"
7.12.2
7.12.2
7.12.2
```

That is the type doing what the type was for, with twelve after nine. One thing that did not arrive is worth being clear about, because it looks like it should have.

```console runnable
$ psql -w -X -d learner -c "select max(v) from oc_rel"
ERROR:  function max(oc_v) does not exist
LINE 1: select max(v) from oc_rel
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

A minimum and a maximum are aggregates, and the server creates them for its own types rather than deriving them from a class. For a type of yours you write the aggregate yourself, which the lesson before this one did, and the section after next is where the class pays that work back.

Counting distinct values works.

```console runnable
$ psql -w -X -d learner -tAc "select count(distinct v) from oc_rel"
273
```

And so does grouping, which was one of the three refusals the aggregate lesson ended on.

```console runnable
$ psql -w -X -d learner -c "select v, count(*) from oc_rel group by v order by v limit 3"
   v   | count 
-------+-------
 1.0.0 |     7
 1.0.1 |     7
 1.0.2 |     7
(3 rows)
```

Neither of those is an index or an ordering operator. Both are the executor needing to know whether two values are equal, or which of two sorts first, and finding a function it can call because a class now says which function that is.

## An index

```console runnable
$ psql -w -X -d learner -c "create index oc_rel_v on oc_rel (v)"
CREATE INDEX
```

```console runnable
$ psql -w -X -q -d learner -c "analyze oc_rel"
```

Eighty kilobytes for two thousand twelve byte values and their pointers.

```console runnable
$ psql -w -X -d learner -tAc "select pg_relation_size('oc_rel_v') / 1024 as kb"
80
```

An equality.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select * from oc_rel where v = '3.5.1'"
             QUERY PLAN              
-------------------------------------
 Index Scan using oc_rel_v on oc_rel
   Index Cond: (v = '3.5.1'::oc_v)
(2 rows)
```

A range.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select * from oc_rel where v > '6.0.0'"
             QUERY PLAN              
-------------------------------------
 Index Scan using oc_rel_v on oc_rel
   Index Cond: (v > '6.0.0'::oc_v)
(2 rows)
```

An ordering with a limit, which is the plan that reads the first entries of the index and stops, with no sort anywhere in it.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select v from oc_rel order by v limit 1"
                   QUERY PLAN                   
------------------------------------------------
 Limit
   ->  Index Only Scan using oc_rel_v on oc_rel
(2 rows)
```

And a two sided range, which arrives as one index condition with two bounds.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(*) from oc_rel where v >= '2.0.0' and v < '3.0.0'"
                             QUERY PLAN                             
--------------------------------------------------------------------
 Aggregate
   ->  Index Only Scan using oc_rel_v on oc_rel
         Index Cond: ((v >= '2.0.0'::oc_v) AND (v < '3.0.0'::oc_v))
(3 rows)
```

Four plans, four different uses of the same five rows. The equality found strategy three, the range found strategy five, the ordering found the index whose order matches the request, and the two sided range found strategies four and one and used them as a start and a stop.

## The statistics that could not be gathered before

The collector ran again when the index was built, and this time it had a comparison.

```console runnable
$ psql -w -X -d learner -tAc "select attname, n_distinct, array_length(histogram_bounds::text::text[], 1) as hist, most_common_vals is null as no_mcv from pg_stats where tablename = 'oc_rel' and attname = 'v'"
v|-0.1365|101|f
```

A negative distinct count means a fraction rather than a count, so minus zero point one three six five is two hundred and seventy three over two thousand, which is exactly right. The histogram has a hundred and one bounds, which is a hundred buckets, and the common values list is no longer empty.

The bounds are version numbers because the histogram is over the type.

```console runnable
$ psql -w -X -d learner -tAc "select (histogram_bounds::text::text[])[1], (histogram_bounds::text::text[])[51], (histogram_bounds::text::text[])[101] from pg_stats where tablename = 'oc_rel' and attname = 'v'"
1.5.0|4.9.1|7.12.2
```

First, middle, last. Those hundred and one values are what an inequality estimate is made of, and the section after the next one is where that matters.

## The maximum, and the rewrite it was waiting for

The aggregate lesson wrote a maximum over this type and declared a sort operator on it, and using it failed because the operator was not in a family. Now it is.

```console runnable
$ psql -w -X -d learner -c 'create function oc_larger(oc_v, oc_v) returns oc_v language plpgsql immutable strict as $b$ begin if oc_cmp($1, $2) >= 0 then return $1; else return $2; end if; end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "create aggregate oc_max (oc_v) (sfunc = oc_larger, stype = oc_v, sortop = >)"
CREATE AGGREGATE
```

```console runnable
$ psql -w -X -d learner -tAc "select oc_max(v)::text from oc_rel"
7.12.2
```

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select oc_max(v) from oc_rel"
                           QUERY PLAN                            
-----------------------------------------------------------------
 Result
   InitPlan 1
     ->  Limit
           ->  Index Only Scan Backward using oc_rel_v on oc_rel
                 Index Cond: (v IS NOT NULL)
(5 rows)
```

There is no aggregate node in that plan. The server read the sort operator off the aggregate row, found the operator in a family with a comparison beside it, worked out that the maximum of a column is the last entry of an index on that column, and rewrote the whole aggregate as the first row of a backward index scan. That is the rewrite the last lesson declared and could not get, and the only thing that changed is one operator class.

Two more forms from the aggregate lesson's refused list now work, for the same reason the grouping does.

```console runnable
$ psql -w -X -d learner -tAc "select oc_max(distinct v)::text from oc_rel"
7.12.2
```

```console runnable
$ psql -w -X -d learner -tAc "select oc_max(v order by v)::text from oc_rel"
7.12.2
```

A distinct inside the call needs equality. An ordering inside the call needs a comparison. Both are in the class.

## The estimators are a separate promise

The operator lesson attached nothing to the estimator columns, and the class did not fill them in.

```console runnable
$ psql -w -X -d learner -tAc "select oprname, coalesce(oprrest::regproc::text, 'none') as restrict from pg_operator where oprleft = 'oc_v'::regtype and oprright = 'oc_v'::regtype order by oprname"
<|-
<=|-
<>|-
=|-
>|-
>=|-
```

So a condition over this type is still estimated the way the planner estimates a condition it knows nothing about.

```console runnable
$ psql -w -X -d learner -c "explain select * from oc_rel where v < '3.0.0'"
                                 QUERY PLAN                                 
----------------------------------------------------------------------------
 Index Scan using oc_rel_v on oc_rel  (cost=0.28..89.78 rows=1000 width=19)
   Index Cond: (v < '3.0.0'::oc_v)
(2 rows)
```

A thousand rows out of two thousand is not an estimate, it is the half the planner assumes when it has no better idea, which [[the-planner-inside]] is about. The histogram exists now, and nothing is reading it, because reading it is the estimator's job and there is no estimator.

```console runnable
$ psql -w -X -d learner -c "alter operator < (oc_v, oc_v) set (restrict = scalarltsel)"
ALTER OPERATOR
```

```console runnable
$ psql -w -X -q -d learner -c "alter operator <= (oc_v, oc_v) set (restrict = scalarlesel)" -c "alter operator > (oc_v, oc_v) set (restrict = scalargtsel)" -c "alter operator >= (oc_v, oc_v) set (restrict = scalargesel)" -c "alter operator = (oc_v, oc_v) set (restrict = eqsel)" -c "alter operator <> (oc_v, oc_v) set (restrict = neqsel)"
```

```console runnable
$ psql -w -X -d learner -c "explain select * from oc_rel where v < '3.0.0'"
                                QUERY PLAN                                 
---------------------------------------------------------------------------
 Index Scan using oc_rel_v on oc_rel  (cost=0.28..74.20 rows=567 width=19)
   Index Cond: (v < '3.0.0'::oc_v)
(2 rows)
```

Five hundred and sixty seven, against a real answer of five hundred and seventy one.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from oc_rel where v < '3.0.0'"
571
```

That is the histogram being read. The same estimator over the same column gave the same half of the table before the class existed, because then there was no histogram to read. An equality is the other half of the same fact.

```console runnable
$ psql -w -X -d learner -c "explain select * from oc_rel where v = '3.5.1'"
                              QUERY PLAN                               
-----------------------------------------------------------------------
 Bitmap Heap Scan on oc_rel  (cost=4.33..17.92 rows=7 width=19)
   Recheck Cond: (v = '3.5.1'::oc_v)
   ->  Bitmap Index Scan on oc_rel_v  (cost=0.00..4.33 rows=7 width=0)
         Index Cond: (v = '3.5.1'::oc_v)
(4 rows)
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from oc_rel where v = '3.5.1'"
7
```

Seven estimated, seven real, and a different plan because an estimate of seven rows out of two thousand makes a bitmap worth building. The rule to carry out of this is that a class and an estimator are two separate promises about the same operator, and the estimator is useless without the class because the statistics it reads cannot be gathered without one.

## A merge join, and a hash join that needs its own class

The equality was declared able to be the condition of a merge join and of a hash join, and the operator lesson showed what each promise was worth. The hash one was an error at plan time. It still is, with the join forced so the planner has nowhere else to go.

```console runnable
$ psql -w -X -d learner -c "set enable_nestloop = off" -c "set enable_mergejoin = off" -c "explain (costs off) select count(*) from oc_rel a join oc_rel b on a.v = b.v" 2>&1 | sed -E "s/hash operator [0-9]+/hash operator <the operator>/"
SET
SET
ERROR:  could not find hash function for hash operator <the operator>
```

Declaring that an operator can be hashed is a promise that a hash function exists, and the planner believes it. What the class gave us is nothing to do with hashing, because a btree class carries a comparison, not a hash.

The merge promise is the one that is checked, and now it is kept.

```console runnable
$ psql -w -X -d learner -c "set enable_hashjoin = off" -c "set enable_nestloop = off" -c "explain (costs off) select count(*) from oc_rel a join oc_rel b on a.v = b.v"
SET
SET
                          QUERY PLAN                          
--------------------------------------------------------------
 Aggregate
   ->  Merge Join
         Merge Cond: (a.v = b.v)
         ->  Index Only Scan using oc_rel_v on oc_rel a
         ->  Materialize
               ->  Index Only Scan using oc_rel_v on oc_rel b
(6 rows)
```

A merge join reads both inputs in order and walks them together, so it needs an ordering, and the ordering it needs is exactly what a btree family provides. The plan reads both sides through the index rather than sorting, which is the same class being used a fifth way.

The hash join needs a class of its own, for a different method.

```console runnable
$ psql -w -X -d learner -c 'create function oc_hash(oc_v) returns int language plpgsql immutable strict as $b$ begin return hashtext($1::text); end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "create operator class oc_v_hash_ops default for type oc_v using hash as operator 1 =, function 1 oc_hash(oc_v)"
CREATE OPERATOR CLASS
```

The hash class is one operator and one function, and the function returns an integer. The only rule it has to keep is that two values the equality calls equal must hash the same, which is why hashing the text form is safe here and hashing part of the value would not be.

Two classes over one type now, each the default for its method.

```console runnable
$ psql -w -X -d learner -tAc "select o.opcname, m.amname, o.opcdefault from pg_opclass o join pg_am m on m.oid = o.opcmethod where o.opcintype = 'oc_v'::regtype order by o.opcname"
oc_v_hash_ops|hash|t
oc_v_ops|btree|t
```

```console runnable
$ psql -w -X -d learner -c "set enable_nestloop = off" -c "set enable_mergejoin = off" -c "explain (costs off) select count(*) from oc_rel a join oc_rel b on a.v = b.v"
SET
SET
               QUERY PLAN               
----------------------------------------
 Aggregate
   ->  Hash Join
         Hash Cond: (a.v = b.v)
         ->  Seq Scan on oc_rel a
         ->  Hash
               ->  Seq Scan on oc_rel b
(6 rows)
```

The same forced query, the same operator, and a hash join instead of an error. One row was all that was missing.

A hash index is the other thing that class turns on.

```console runnable
$ psql -w -X -d learner -c "create index oc_rel_vh on oc_rel using hash (v)"
CREATE INDEX
```

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "set enable_bitmapscan = off" -c "explain (costs off) select count(*) from oc_rel where v = '3.5.1'"
SET
SET
                 QUERY PLAN                 
--------------------------------------------
 Aggregate
   ->  Index Scan using oc_rel_vh on oc_rel
         Index Cond: (v = '3.5.1'::oc_v)
(3 rows)
```

A hash index can answer an equality and nothing else, which is the whole of what a hash class declares.

```console runnable
$ psql -w -X -q -d learner -c "drop index oc_rel_vh"
```

## When the strategy numbers are wrong

Everything so far has been a class that is correct. This is what one that is not looks like. The real answer first.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from oc_rel where v < '3.0.0'"
571
```

Now a second class over the same type, with the same comparison function, and the five operators in the wrong roles. Less than has been put in the role of greater than and the other way round.

```console runnable
$ psql -w -X -d learner -c "create operator class oc_v_bad_ops for type oc_v using btree as operator 1 >, operator 2 >=, operator 3 =, operator 4 <=, operator 5 <, function 1 oc_cmp(oc_v, oc_v)"
CREATE OPERATOR CLASS
```

Nothing refuses it. The server has no way to know what less than means for a type it was shown yesterday, so there is nothing to check the statement against.

```console runnable
$ psql -w -X -d learner -c "create index oc_rel_bad on oc_rel using btree (v oc_v_bad_ops)"
CREATE INDEX
```

```console runnable
$ psql -w -X -q -d learner -c "drop index oc_rel_v"
```

With the correct index gone, the wrong class is the only one an index scan can use.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(*) from oc_rel where v < '3.0.0'"
                    QUERY PLAN                    
--------------------------------------------------
 Aggregate
   ->  Index Only Scan using oc_rel_bad on oc_rel
         Index Cond: (v < '3.0.0'::oc_v)
(3 rows)
```

The plan looks ordinary. The index condition is the one in the query. The index was built with the right comparison function so its entries are in the right order.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from oc_rel where v < '3.0.0'"
0
```

Five hundred and seventy one rows became none. No error, no warning, no notice.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from oc_rel where v > '6.0.0'"
0
```

The same for a condition the other way round. What happened is that the scan asked the family which strategy the less than operator plays, got the answer greater than, and searched the index in the wrong direction. The index is fine and the data is fine and the answer is wrong.

This is the sharpest edge in the module and it is the same shape as the hash flag from the operator lesson and the inverse from the aggregate lesson. A class is a set of promises about what your operators mean. The server checks that the operators exist and that their types line up, and takes everything else on trust, because everything else is about meaning and the server has no access to meaning.

```console runnable
$ psql -w -X -q -d learner -c "drop index oc_rel_bad" -c "drop operator class oc_v_bad_ops using btree" -c "create index oc_rel_v on oc_rel (v)"
```

## A family holds more than one class

The family has been a formality so far. This is what it is for. Look at the one the server has for integers.

```console runnable
$ psql -w -X -d learner -tAc "select f.opfname, m.amname, count(*) as classes from pg_opclass o join pg_opfamily f on f.oid = o.opcfamily join pg_am m on m.oid = f.opfmethod where f.opfname = 'integer_ops' group by f.opfname, m.amname order by m.amname"
integer_ops|btree|3
integer_ops|hash|3
```

Two families with the same name, one per method, and three classes in each. The btree ones are the three integer widths.

```console runnable
$ psql -w -X -d learner -tAc "select o.opcname, o.opcintype::regtype, o.opcdefault from pg_opclass o join pg_opfamily f on f.oid = o.opcfamily where f.opfname = 'integer_ops' and f.opfmethod = 403 order by o.opcname"
int2_ops|smallint|t
int4_ops|integer|t
int8_ops|bigint|t
```

One family, three types. The reason they are in one family rather than in three is the next number.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as rows, count(distinct amoplefttype::regtype::text || amoprighttype::regtype::text) as pairs from pg_amop where amopfamily = (select oid from pg_opfamily where opfname = 'integer_ops' and opfmethod = 403)"
45|9
```

Forty five operator rows over nine pairs of types, and three times three is nine, so the family holds a comparison for every combination of the three widths.

```console runnable
$ psql -w -X -d learner -tAc "select amopstrategy, amopopr::regoperator from pg_amop where amopfamily = (select oid from pg_opfamily where opfname = 'integer_ops' and opfmethod = 403) and amoplefttype = 'integer'::regtype and amoprighttype = 'bigint'::regtype order by amopstrategy"
1|<(integer,bigint)
2|<=(integer,bigint)
3|=(integer,bigint)
4|>=(integer,bigint)
5|>(integer,bigint)
```

Five strategies for an integer on the left and a bigint on the right. That is why this plan exists.

```console runnable
$ psql -w -X -q -d learner -c "create index oc_rel_id on oc_rel (id)" -c "analyze oc_rel"
```

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select * from oc_rel where id = 500::bigint"
SET
              QUERY PLAN              
--------------------------------------
 Index Scan using oc_rel_id on oc_rel
   Index Cond: (id = '500'::bigint)
(2 rows)
```

The column is an integer, the index is over an integer, the constant is a bigint, and the index was used. No cast appeared and no conversion happened to the column. The planner looked in the family the index's class belongs to, found an operator registered for exactly that pair of types, and used the index with it. Without the family it would have had to cast the column, and casting a column means the index cannot be used at all.

So a class is one type's entry into a method, and a family is the set of comparisons that cross between types. One class can be in a family by itself, which is what ours has been.

## A cross type comparison of our own

A version has an obvious comparison against a plain integer, which is whether its major number is below, equal to or above that integer. Six functions say so.

```console runnable
$ psql -w -X -d learner -c 'create function oc_cmp_int(oc_v, int) returns int language plpgsql immutable strict as $b$ begin return oc_major($1) - $2; end $b$'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -q -d learner -c 'create function oc_eq_int(oc_v, int) returns boolean language plpgsql immutable strict as $b$ begin return oc_major($1) = $2; end $b$' -c 'create function oc_lt_int(oc_v, int) returns boolean language plpgsql immutable strict as $b$ begin return oc_major($1) < $2; end $b$' -c 'create function oc_le_int(oc_v, int) returns boolean language plpgsql immutable strict as $b$ begin return oc_major($1) <= $2; end $b$' -c 'create function oc_gt_int(oc_v, int) returns boolean language plpgsql immutable strict as $b$ begin return oc_major($1) > $2; end $b$' -c 'create function oc_ge_int(oc_v, int) returns boolean language plpgsql immutable strict as $b$ begin return oc_major($1) >= $2; end $b$'
```

```console runnable
$ psql -w -X -q -d learner -c "create operator = (leftarg = oc_v, rightarg = int, function = oc_eq_int, restrict = eqsel)" -c "create operator < (leftarg = oc_v, rightarg = int, function = oc_lt_int, restrict = scalarltsel)" -c "create operator <= (leftarg = oc_v, rightarg = int, function = oc_le_int, restrict = scalarlesel)" -c "create operator > (leftarg = oc_v, rightarg = int, function = oc_gt_int, restrict = scalargtsel)" -c "create operator >= (leftarg = oc_v, rightarg = int, function = oc_ge_int, restrict = scalargesel)"
```

Five operators over two different types, each with an estimator, and none of them in a family yet. A query using one of them gets this.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from oc_rel where v = 3"
SET
                QUERY PLAN                 
-------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on oc_rel
         Filter: (v = 3)
         ->  Bitmap Index Scan on oc_rel_v
(4 rows)
```

The index is read from end to end and every row is filtered, which is the planner using the index as a cheap way to reach the rows rather than as a way to find them. The condition is not an index condition.

```console runnable
$ psql -w -X -d learner -c "alter operator family oc_v_ops using btree add operator 1 < (oc_v, int), operator 2 <= (oc_v, int), operator 3 = (oc_v, int), operator 4 >= (oc_v, int), operator 5 > (oc_v, int), function 1 (oc_v, int) oc_cmp_int(oc_v, int)"
ALTER OPERATOR FAMILY
```

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from oc_rel where v = 3"
SET
                QUERY PLAN                 
-------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on oc_rel
         Recheck Cond: (v = 3)
         ->  Bitmap Index Scan on oc_rel_v
               Index Cond: (v = 3)
(5 rows)
```

Now it is. One statement moved the condition inside the index scan, and the answer is right.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from oc_rel where v = 3"
286
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from oc_rel where oc_major(v) = 3"
286
```

Two hundred and eighty six both ways, once through an index on a twelve byte type with an integer on the other side of the operator, and once through a function call per row.

The same for an inequality.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from oc_rel where v > 5"
SET
                   QUERY PLAN                   
------------------------------------------------
 Aggregate
   ->  Index Only Scan using oc_rel_v on oc_rel
         Index Cond: (v > 5)
(3 rows)
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from oc_rel where v > 5"
571
```

What makes this work is that the support function registered for the pair agrees with the order the index is in. Versions are sorted by major first, so every version with a major of three is a contiguous run in the index, and a comparison that looks only at the major can navigate to it. A cross type comparison that disagreed with the index order would be the same kind of mistake as the wrong strategy numbers, with the same kind of symptom.

The family now has ten operator rows.

```console runnable
$ psql -w -X -d learner -c "\dAo btree oc_v_ops"
             List of operators of operator families
  AM   | Operator family |     Operator     | Strategy | Purpose 
-------+-----------------+------------------+----------+---------
 btree | oc_v_ops        | <(oc_v,oc_v)     |        1 | search
 btree | oc_v_ops        | <=(oc_v,oc_v)    |        2 | search
 btree | oc_v_ops        | =(oc_v,oc_v)     |        3 | search
 btree | oc_v_ops        | >=(oc_v,oc_v)    |        4 | search
 btree | oc_v_ops        | >(oc_v,oc_v)     |        5 | search
 btree | oc_v_ops        | <(oc_v,integer)  |        1 | search
 btree | oc_v_ops        | <=(oc_v,integer) |        2 | search
 btree | oc_v_ops        | =(oc_v,integer)  |        3 | search
 btree | oc_v_ops        | >=(oc_v,integer) |        4 | search
 btree | oc_v_ops        | >(oc_v,integer)  |        5 | search
(10 rows)
```

And two support functions, one per pair.

```console runnable
$ psql -w -X -d learner -c "\dAp btree oc_v_ops"
                        List of support functions of operator families
  AM   | Operator family | Registered left type | Registered right type | Number |  Function  
-------+-----------------+----------------------+-----------------------+--------+------------
 btree | oc_v_ops        | oc_v                 | oc_v                  |      1 | oc_cmp
 btree | oc_v_ops        | oc_v                 | integer               |      1 | oc_cmp_int
(2 rows)
```

With still one class in it.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_opclass where opcfamily = (select oid from pg_opfamily where opfname = 'oc_v_ops' and opfmethod = 403)"
1
```

That is the shape worth remembering. The class names a type and a method. The family holds the operators and functions, including ones for types the class never mentions.

## Taking an operator back out

```console runnable
$ psql -w -X -d learner -c "alter operator family oc_v_ops using btree drop operator 5 (oc_v, int)"
ALTER OPERATOR FAMILY
```

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from oc_rel where v > 5"
SET
                QUERY PLAN                 
-------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on oc_rel
         Filter: (v > 5)
         ->  Bitmap Index Scan on oc_rel_v
(4 rows)
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from oc_rel where v > 5"
571
```

The condition went back to being a filter and the answer stayed right. An operator family is the one place in the last four lessons where a promise can be withdrawn after it was made, because the family is a set of rows rather than a column on a row, and removing a row removes a possibility rather than changing a meaning.

## What else a btree family may carry

Ours has one support function. The server's integer family has nine for the integer type alone.

```console runnable
$ psql -w -X -d learner -tAc "select amprocnum, amproc::regproc, amproclefttype::regtype, amprocrighttype::regtype from pg_amproc where amprocfamily = (select oid from pg_opfamily where opfname = 'integer_ops' and opfmethod = 403) and amproclefttype = 'integer'::regtype order by amprocnum, amprocrighttype::regtype::text"
1|btint48cmp|integer|bigint
1|btint4cmp|integer|integer
1|btint42cmp|integer|smallint
2|btint4sortsupport|integer|integer
3|pg_catalog.in_range|integer|bigint
3|pg_catalog.in_range|integer|integer
3|pg_catalog.in_range|integer|smallint
4|btequalimage|integer|integer
6|btint4skipsupport|integer|integer
```

Read the numbers rather than the names. Three rows at number one are the comparison, one per pair of types. Number two is sort support, which hands the sorter a faster comparison it can call without going through the function manager. Number three is in range, which is what a window frame of the form between two values and two values needs, once per pair. Number four is equal image, which tells the index whether two equal values are always byte for byte identical, and is the promise btree deduplication needs before it will store one copy of a key with a list of row pointers. Number six is skip support, which lets a scan jump over a column it has no condition on.

Every one of those is optional. Ours has one.

```console runnable
$ psql -w -X -d learner -tAc "select amprocnum, amproc::regproc, amproclefttype::regtype, amprocrighttype::regtype from pg_amproc where amprocfamily = (select oid from pg_opfamily where opfname = 'oc_v_ops' and opfmethod = 403) order by amprocnum"
1|oc_cmp|oc_v|oc_v
1|oc_cmp_int|oc_v|integer
```

A class with only function one is a working class, and each of the others is a particular optimisation you can hand the method later.

## Seven methods, and what a class means to each

```console runnable
$ psql -w -X -d learner -c "\dA"
List of access methods
  Name  | Type  
--------+-------
 brin   | Index
 btree  | Index
 gin    | Index
 gist   | Index
 hash   | Index
 heap   | Table
 spgist | Index
(7 rows)
```

```console runnable
$ psql -w -X -d learner -tAc "select m.amname, count(*) as classes from pg_opclass o join pg_am m on m.oid = o.opcmethod group by m.amname order by classes desc"
brin|72
btree|45
hash|42
gist|9
spgist|7
gin|4
```

```console runnable
$ psql -w -X -d learner -tAc "select m.amname, count(*) as families from pg_opfamily f join pg_am m on m.oid = f.opfmethod group by m.amname order by families desc"
brin|57
btree|37
hash|35
gist|9
spgist|7
gin|4
```

Those counts are the shape of the server's own index support. BRIN has the most classes because it has several kinds of summary, each needing a set over every type it handles. Btree has forty five classes in thirty seven families, and the gap between those two numbers is the cross type families like the integer one. GIN has four, because almost everything a GIN class does is in its support functions rather than in its strategies.

The strategy numbers mean entirely different things to each method, and [[access-method-interfaces]] is where each one is written down. One to five for a btree are the comparisons. For GiST and SP-GiST they are whatever the class's own code decided they are, and the class is where you find out. That is why there is no list of strategy numbers in general, only a list per method.

There is also a second purpose for an operator row.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as ordering_rows, count(distinct amoplefttype::regtype::text) as types from pg_amop where amoppurpose = 'o'"
8|4
```

Eight rows across four types, and this is one of them.

```console runnable
$ psql -w -X -d learner -tAc "select distinct amopstrategy, amopopr::regoperator, (select opfname from pg_opfamily where oid = amopsortfamily) as sortfamily from pg_amop where amoppurpose = 'o' and amoplefttype = 'point'::regtype"
15|<->(point,point)|float_ops
```

An ordering operator rather than a search one. The operator is a distance, the strategy is the method's own number for it, and the sort family column says which family the distances it returns are ordered by. That is the mechanism behind the nearest neighbour plans from [[the-supplied-modules]], where an index returns rows in order of distance from a point rather than rows matching a condition.

## Clearing up

An index depends on the class it was built with.

```console runnable
$ psql -w -X -d learner -c "drop operator family oc_v_ops using btree"
ERROR:  cannot drop operator family oc_v_ops for access method btree because other objects depend on it
DETAIL:  index oc_rel_v depends on operator class oc_v_ops for access method btree
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

```console runnable
$ psql -w -X -d learner -c "drop operator class oc_v_ops using btree"
ERROR:  cannot drop operator class oc_v_ops for access method btree because other objects depend on it
DETAIL:  index oc_rel_v depends on operator class oc_v_ops for access method btree
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The same refusal twice, because dropping the family would take the class with it. The index goes first.

```console runnable
$ psql -w -X -q -d learner -c "drop index oc_rel_v" -c "drop index oc_rel_id"
```

```console runnable
$ psql -w -X -d learner -c "drop operator family oc_v_ops using btree"
DROP OPERATOR FAMILY
```

Dropping the family dropped the class in it, which is the direction that works.

```console runnable
$ psql -w -X -d learner -c "drop type oc_v cascade" 2>&1 | sed -n '1,8p'
NOTICE:  drop cascades to 32 other objects
DETAIL:  drop cascades to function oc_v_in(cstring)
drop cascades to function oc_v_out(oc_v)
drop cascades to function oc_cmp(oc_v,oc_v)
drop cascades to function oc_major(oc_v)
drop cascades to function oc_lt(oc_v,oc_v)
drop cascades to function oc_le(oc_v,oc_v)
drop cascades to function oc_eq(oc_v,oc_v)
```

Thirty two objects, which is the type and everything written over it in four lessons.

One thing the cascade does not take is worth seeing.

```console runnable
$ psql -w -X -d learner -tAc "select f.opfname, m.amname, (select count(*) from pg_opclass c where c.opcfamily = f.oid) as classes from pg_opfamily f join pg_am m on m.oid = f.opfmethod where f.opfname like 'oc_%' order by f.opfname"
oc_v_bad_ops|btree|0
oc_v_hash_ops|hash|0
```

Two families with no classes left in them. The first is the deliberately wrong class, dropped as a class earlier, and the second is the hash class the cascade just dropped. A family created implicitly by a create operator class statement is not removed when the class is, so an empty family can outlive everything that was ever in it. It is harmless and it is still a row.

```console runnable
$ psql -w -X -d learner -c "drop operator family oc_v_bad_ops using btree"
DROP OPERATOR FAMILY
```

```console runnable
$ psql -w -X -q -d learner -c "drop operator family oc_v_hash_ops using hash"
```

```console runnable
$ psql -w -X -q -d learner -c "drop table oc_rel"
```

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_type where typname like 'oc_%'), (select count(*) from pg_proc where proname like 'oc_%' and pronamespace = 'public'::regnamespace), (select count(*) from pg_operator where oprname in ('=', '<', '>', '<=', '>=', '<>') and oprnamespace = 'public'::regnamespace), (select count(*) from pg_opclass where opcname like 'oc_%'), (select count(*) from pg_opfamily where opfname like 'oc_%')"
0|0|0|0|0
```

And the two class counts the server started with.

```console runnable
$ psql -w -X -d learner -tAc "select m.amname, count(*) as classes from pg_opclass o join pg_am m on m.oid = o.opcmethod where m.amname in ('btree', 'hash') group by m.amname order by m.amname"
btree|44
hash|41
```

Forty four and forty one, which are the numbers from the tally earlier in this lesson minus the two classes this lesson added.

## The same question in MySQL

```console runnable
$ mysql learner -e "create operator class v_ops default for type int using btree as operator 1 <" 2>&1 | head -1
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'operator class v_ops default for type int using btree as operator 1 <' at line 1
```

There is no statement, for the same reason there was no create type and no create operator. The set of index methods is fixed in the server and each one knows how to compare the types the server has.

```console runnable
$ mysql learner -e "drop table if exists oc_t; create table oc_t (id int primary key, body text, pt point srid 0 not null); create index oc_b on oc_t (body(20)); create fulltext index oc_f on oc_t (body); create spatial index oc_s on oc_t (pt)"
```

```console runnable
$ mysql learner -e "select index_name, index_type, collation from information_schema.statistics where table_schema = 'learner' and table_name = 'oc_t' order by index_name"
INDEX_NAME	INDEX_TYPE	COLLATION
oc_b	BTREE	A
oc_f	FULLTEXT	NULL
oc_s	SPATIAL	A
PRIMARY	BTREE	A
```

Three indexes of three different kinds over one table, and the kind is a column rather than a class.

```console runnable
$ mysql learner -e "select distinct index_type from information_schema.statistics order by index_type"
INDEX_TYPE
BTREE
FULLTEXT
HASH
SPATIAL
```

Four index types in the whole server, and that is the list. There is no way to add a fifth and no way to tell an existing one how to handle something new, because there is no catalog of strategies to add a row to. What the engine does instead is build the comparison into the type, and the types are fixed.

The one comparison that is extensible is the one that was extensible in the type lesson as well.

```console runnable
$ mysql learner -e "select count(*) as n from information_schema.collations"
n
286
```

```console runnable
$ mysql learner -e "select collation_name, character_set_name, is_default from information_schema.collations where collation_name like 'utf8mb4_0900_a%' order by collation_name limit 3"
collation_name	character_set_name	is_default
utf8mb4_0900_ai_ci	utf8mb4	Yes
utf8mb4_0900_as_ci	utf8mb4	
utf8mb4_0900_as_cs	utf8mb4	
```

Two hundred and eighty six collations, of which these three differ in whether accents and case are significant. A collation changes how one type compares, which is a real and useful thing and a much narrower one than a class. It cannot make a new type comparable, and it cannot teach an index method a new strategy.

## And in SQLite

```console runnable
$ sqlite3 /var/tmp/oc-lite.db "create operator class v_ops default for type int using btree as operator 1 <" 2>&1 | head -1
Error: in prepare, near "operator": syntax error
```

No statement either, and the reason is the one from the extensibility lesson. There is no type system to attach a class to. What this engine does have is the same extension point MySQL has, in a place that reads remarkably like an operator class.

```console runnable
$ sqlite3 /var/tmp/oc-lite.db "create table t (a text, b text)" "insert into t values ('Apple', 'Apple'), ('apple', 'apple'), ('BANANA', 'BANANA')" "create index t_a on t (a)" "create index t_b on t (b collate nocase)"
```

```console runnable
$ sqlite3 -table /var/tmp/oc-lite.db "select name, seqno, cid, key, desc, coll from pragma_index_xinfo('t_a')"
+------+-------+-----+-----+------+--------+
| name | seqno | cid | key | desc |  coll  |
+------+-------+-----+-----+------+--------+
| a    | 0     | 0   | 1   | 0    | BINARY |
|      | 1     | -1  | 0   | 0    | BINARY |
+------+-------+-----+-----+------+--------+
```

Every indexed column in this engine carries a collation, and the default is the one named for comparing bytes. Here is an index built over the same kind of column with a different one.

```console runnable
$ sqlite3 -table /var/tmp/oc-lite.db "select name, seqno, cid, key, desc, coll from pragma_index_xinfo('t_b')"
+------+-------+-----+-----+------+--------+
| name | seqno | cid | key | desc |  coll  |
+------+-------+-----+-----+------+--------+
| b    | 0     | 1   | 1   | 0    | nocase |
|      | 1     | -1  | 0   | 0    | BINARY |
+------+-------+-----+-----+------+--------+
```

That column holds the name of a function of two strings, registered by a program against its connection, which is the whole of what this engine will let you add to a comparison. And it behaves exactly the way an operator class behaves, which is the reading worth having.

```console runnable
$ sqlite3 -table /var/tmp/oc-lite.db "explain query plan select * from t where a = 'apple'"
QUERY PLAN
`--SEARCH t USING INDEX t_a (a=?)
```

A plain equality uses the plain index.

```console runnable
$ sqlite3 -table /var/tmp/oc-lite.db "explain query plan select * from t where b = 'apple'"
QUERY PLAN
`--SCAN t
```

The same equality does not use the index whose collation is different, because the comparison in the query is not the comparison the index is sorted by, so the index cannot answer the question.

```console runnable
$ sqlite3 -table /var/tmp/oc-lite.db "explain query plan select * from t where b = 'apple' collate nocase"
QUERY PLAN
`--SEARCH t USING INDEX t_b (b=?)
```

Spell the comparison out and the index is used. That is the same rule as the Postgres one said in a smaller vocabulary. An index is sorted by some comparison, a query asks for some comparison, and the index is usable only when those two are the same thing. In Postgres the comparison is named by an operator class and the matching is done through strategy numbers in a family. Here it is named by a collation on the column and matched by name.

```console runnable
$ sqlite3 /var/tmp/oc-lite.db "select count(*) from pragma_collation_list"
5
```

Five collations, three built in and two from this build.

So all three engines agree that an index is useless unless the engine knows which comparison it was built with. Only one of them puts that correspondence in tables and leaves the tables open.

```console runnable
$ mysql learner -e "drop table oc_t"
```

```console runnable
$ cd /var/tmp && /bin/rm -rf /var/tmp/oc-lab /var/tmp/oc-lite.db
```

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_type where typname like 'oc_%'), (select count(*) from pg_class where relname like 'oc_%'), (select count(*) from pg_opclass where opcname like 'oc_%'), (select count(*) from information_schema.tables where table_schema = 'public' and table_name like 'oc_%')"
0|0|0|0
```

```console runnable
$ mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner'"
n
0
```

```console runnable
$ /bin/ls /var/tmp/oc-lab
ls: cannot access '/var/tmp/oc-lab': No such file or directory
```

## What to remember

An operator class is one statement that says which of your operators plays which role for one index method, and which support functions that method may call. It contains no code.

A strategy number is a role, and what the roles mean is decided by the access method. For a btree they are the five comparisons in order. For another method they are whatever that method says they are.

A support function is what the method calls to do its work. Function one for a btree is the three way comparison, and everything else a btree family may carry is an optimisation you can add later.

A class makes an ordering, a grouping, a distinct, a merge join and an index possible, and it is what lets the statistics collector gather a distinct count and a histogram for the column.

A class does not create a minimum or a maximum aggregate, and it does not fill in an operator's estimator. Those are separate things over the same operators.

A family holds the operators and support functions, and may hold comparisons between types the class never mentions. That is what lets an index over one integer width answer a condition against another.

Wrong strategy numbers give wrong answers rather than errors, because the server can check that your operators exist and that their types line up and cannot check what they mean.

An operator may be in a family for ordering rather than for searching, which is how a nearest neighbour scan returns rows in order of distance.

MySQL and SQLite have no operator classes, and the only comparison either of them will let you extend is a collation, which changes how one type compares rather than adding a comparison between types of your own.
```quiz
id: q-oc-what
question: "What does an operator class contain?"
options:
  - text: "A statement of which operators play which roles for one access method, and which support functions it may call, with no code of its own"
    correct: true
    explain: "The class is a set of catalog rows. Everything it points at was written beforehand as an ordinary operator or function."
  - text: "The comparison code the index method calls while walking a page"
    why: "The comparison is a separate function that already existed. The class only says which function it is."
  - text: "A copy of the operators it names, specialised for the index method"
    why: "Nothing is copied. The class holds references to the operators as they are."
  - text: "The strategy numbers the access method should use for this type"
    why: "The strategy numbers are fixed by the method. The class says which of your operators fills each one."
```
```quiz
id: q-oc-strategy
question: "What is a strategy number?"
options:
  - text: "A role defined by the access method, which the class fills with one of your operators"
    correct: true
    explain: "For a btree the five roles are the five comparisons in order. Another method defines its own roles and its own numbers."
  - text: "A fixed meaning across all index methods, so number three is always equality"
    why: "Only within one method. The same number means something different to GiST or SP-GiST."
  - text: "The order in which the index evaluates the operators in a condition"
    why: "It is not an order of evaluation at all, only a name for a role."
  - text: "A priority the planner uses to choose between operators"
    why: "There is no priority. Each number has exactly one operator per pair of types."
```
```quiz
id: q-oc-support
question: "Why does a btree class name a comparison function as well as five operators?"
options:
  - text: "The operators are how a query is matched to the index, and the function is what the method calls to do the comparing"
    correct: true
    explain: "Comparing two keys with three operators would be three calls where one three way comparison will do."
  - text: "The function is a fallback for when the operators are missing"
    why: "Both are required. They do different jobs rather than standing in for each other."
  - text: "The function is what the planner reads to estimate how many rows will match"
    why: "That is the restriction estimator, which is a separate column on the operator and not part of the class."
  - text: "The operators are documentation and the function does all of the work"
    why: "Without the operators a condition in a query cannot be matched to the index at all."
```
```quiz
id: q-oc-stats
question: "Why could the statistics collector not gather a histogram for the column before the class existed?"
options:
  - text: "Building a histogram means sorting a sample, and the collector looks for the comparison in an operator class"
    correct: true
    explain: "It recorded the null fraction and the average width, which need no comparison, and nothing else."
  - text: "The column had no index, and statistics are gathered from indexes"
    why: "Statistics are gathered from the table. The index was a consequence of the class, not the cause."
  - text: "The type was too new for the collector to have seen it"
    why: "There is no such rule. Analyze had already run over the column."
  - text: "The comparison function was written in C rather than in SQL"
    why: "The language is irrelevant. The collector could not find the function at all, because it looks in a class."
```
```quiz
id: q-oc-notmax
question: "The class is in place and a built in maximum over the type is still refused. Why?"
options:
  - text: "A minimum and a maximum are aggregates, and the server does not derive one from a class"
    correct: true
    explain: "You write the aggregate yourself. What the class buys is that the aggregate can then name a sort operator and be rewritten as an index scan."
  - text: "The class is missing the support function a maximum needs"
    why: "No support function produces an aggregate. The aggregate is a separate object."
  - text: "The operators are over the wrong pair of types for an aggregate"
    why: "The aggregate takes one argument of the type and has nothing to do with the operator argument types."
  - text: "A maximum needs the class to be declared default"
    why: "It is declared default, and that controls which class an index uses when none is named."
```
```quiz
id: q-oc-estimator
question: "After the class existed, a range over the type was still estimated at half the table. What was missing?"
options:
  - text: "A restriction estimator on the operator, which is a separate promise from the class"
    correct: true
    explain: "The class made the histogram possible. Reading it is the estimator job, and with no estimator the planner falls back to half."
  - text: "A second analyze, because the statistics were stale"
    why: "The histogram was already there. Nothing was reading it."
  - text: "A support function for estimating, which belongs in the class"
    why: "Estimators are columns on the operator row, set with alter operator, not members of a class."
  - text: "An index on the column, which is where row estimates come from"
    why: "The index existed and was being used. Its presence does not change the estimate."
```
```quiz
id: q-oc-hashflag
question: "The equality was declared able to be the condition of a hash join, and a forced hash join failed at plan time. What fixed it?"
options:
  - text: "A hash operator class, because the promise was that a hash function exists and only a hash class provides one"
    correct: true
    explain: "A btree class carries a three way comparison. Hashing is a different method with a different support function."
  - text: "Removing the hash declaration from the operator"
    why: "That would avoid the failure by giving up the hash join, not fix it."
  - text: "Adding the equality to the btree family a second time"
    why: "The btree family had the equality already, and it is not where the planner looks for a hash function."
  - text: "A hash index on the column"
    why: "An index is a consequence of the hash class. The join needed the class itself."
```
```quiz
id: q-oc-wrong
question: "A class is created with less than and greater than in each other roles. What happens?"
options:
  - text: "Nothing is refused, and a scan through that class returns no rows where the real answer is hundreds"
    correct: true
    explain: "The server can check that your operators exist and that their types line up. What they mean is beyond it."
  - text: "The create statement is refused, because the server verifies the operators against the comparison function"
    why: "There is no such verification. The statement is accepted as written."
  - text: "The index is built in the wrong order, so it has to be rebuilt"
    why: "The index is in the right order, because it was built with the right comparison function. The roles are what is wrong."
  - text: "A warning is issued when the index is first used"
    why: "There is no warning, no notice and no error. That is what makes it the sharpest edge in the module."
```
```quiz
id: q-oc-family
question: "What does an operator family hold that a class does not?"
options:
  - text: "Operators and support functions for pairs of types, including types no class in the family mentions"
    correct: true
    explain: "That is how an index over one integer width answers a condition against another, with no cast on the column."
  - text: "The default flag that decides which class an index uses"
    why: "That flag is a column on the class row."
  - text: "The access method the comparison belongs to"
    why: "Both rows name a method. The family does not add one."
  - text: "The storage type an index uses for its keys"
    why: "That is a column on the class row as well."
```

```task
id: p-oc-class
title: "An operator class as one statement"
folder: /home/learner/lab/opc-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/opc-1
  rm -f /home/learner/lab/opc-1/before.txt /home/learner/lab/opc-1/class.txt /home/learner/lab/opc-1/works.txt /home/learner/lab/opc-1/stats.txt
  cat > /home/learner/lab/opc-1/semver.c <<'SEMVER'
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/pqformat.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  typedef struct Semver
  {
      int32 major;
      int32 minor;
      int32 patch;
  } Semver;

  static Semver *
  semver_make(int32 a, int32 b, int32 c)
  {
      Semver *v = (Semver *) palloc(sizeof(Semver));

      v->major = a;
      v->minor = b;
      v->patch = c;
      return v;
  }

  PG_FUNCTION_INFO_V1(semver_in);

  Datum
  semver_in(PG_FUNCTION_ARGS)
  {
      char *str = PG_GETARG_CSTRING(0);
      int a, b, c, n = 0;

      if (sscanf(str, "%d.%d.%d%n", &a, &b, &c, &n) != 3 || str[n] != '\0')
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("invalid input syntax for type semver: %s", str)));

      if (a < 0 || b < 0 || c < 0)
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("semver parts must not be negative: %s", str)));

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_out);

  Datum
  semver_out(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_CSTRING(psprintf("%d.%d.%d", v->major, v->minor, v->patch));
  }

  PG_FUNCTION_INFO_V1(semver_recv);

  Datum
  semver_recv(PG_FUNCTION_ARGS)
  {
      StringInfo buf = (StringInfo) PG_GETARG_POINTER(0);
      int32 a = pq_getmsgint(buf, 4);
      int32 b = pq_getmsgint(buf, 4);
      int32 c = pq_getmsgint(buf, 4);

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_send);

  Datum
  semver_send(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);
      StringInfoData buf;

      pq_begintypsend(&buf);
      pq_sendint32(&buf, v->major);
      pq_sendint32(&buf, v->minor);
      pq_sendint32(&buf, v->patch);
      PG_RETURN_BYTEA_P(pq_endtypsend(&buf));
  }

  static int
  semver_compare(Semver *x, Semver *y)
  {
      if (x->major != y->major)
          return x->major < y->major ? -1 : 1;
      if (x->minor != y->minor)
          return x->minor < y->minor ? -1 : 1;
      if (x->patch != y->patch)
          return x->patch < y->patch ? -1 : 1;
      return 0;
  }

  PG_FUNCTION_INFO_V1(semver_cmp);

  Datum
  semver_cmp(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_INT32(semver_compare(x, y));
  }

  PG_FUNCTION_INFO_V1(semver_major);

  Datum
  semver_major(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_INT32(v->major);
  }
  SEMVER
goal: |
  The lab folder already holds `semver.c`, the source from three lessons ago. Build it in a directory the server can read, define the type with a comparison function and five comparison operators over it, and put two thousand rows in a table. Then write the operator class those operators have been waiting for.

  1. `before.txt` -- four columns of the type row, the operators over it with the function each one names, the three counts of the table, the two refusals an ordering and an index get, the operator class count, and the statistics the collector managed to gather for the column
  2. `class.txt` -- the create statement, the class row with its method and its default flag, the family it made with the number of classes in it, the operator rows with their strategy numbers and purpose, the support function row, and the four numbers that are the whole family
  3. `works.txt` -- the ordering both ways, the refusal a built in maximum still gets, the distinct count, the number of groups, then the index with its size and three plans that use it
  4. `stats.txt` -- the statistics after a second analyze, three of the histogram bounds, then a larger function and a maximum aggregate that names a sort operator, its answer, the plan it gets, and the counts and the missing directory that prove nothing is left
hints:
  - 'The five strategy numbers for a btree are the five comparisons in order, and function one is the three way comparison.'
  - 'A create operator class statement also creates a family with the same name when none is named.'
  - 'The statistics collector needs a comparison before it can sort a sample, so analyze again once the class exists.'
  - 'A maximum over a type of your own is an aggregate you write, and a sort operator on it is what lets the planner read the index backwards.'
solution: |
  cd /home/learner/lab/opc-1
  psql -w -X -q -d learner -c "drop table if exists cl_rel cascade" -c "drop operator family if exists cl_v_ops using btree cascade" -c "drop type if exists cl_v cascade" > /dev/null 2>&1
  rm -rf /var/tmp/opc-lab-1
  mkdir -p /var/tmp/opc-lab-1
  chmod 755 /var/tmp/opc-lab-1
  cp semver.c /var/tmp/opc-lab-1/semver.c
  cd /var/tmp/opc-lab-1 && gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c
  cd /home/learner/lab/opc-1
  psql -w -X -q -d learner -c "drop table if exists cl_rel cascade" -c "drop operator family if exists cl_v_ops using btree cascade" -c "drop type if exists cl_v cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create type cl_v" -c "create function cl_v_in(cstring) returns cl_v as '/var/tmp/opc-lab-1/semver', 'semver_in' language c immutable strict" -c "create function cl_v_out(cl_v) returns cstring as '/var/tmp/opc-lab-1/semver', 'semver_out' language c immutable strict" -c "create type cl_v (internallength = 12, input = cl_v_in, output = cl_v_out, alignment = int4, storage = plain)" -c "create function cl_cmp(cl_v, cl_v) returns int as '/var/tmp/opc-lab-1/semver', 'semver_cmp' language c immutable strict" > /dev/null 2>&1
  psql -w -X -q -d learner -c 'create function cl_lt(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) < 0; end $b$' -c 'create function cl_le(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) <= 0; end $b$' -c 'create function cl_eq(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) = 0; end $b$' -c 'create function cl_ge(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) >= 0; end $b$' -c 'create function cl_gt(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) > 0; end $b$'
  psql -w -X -q -d learner -c "create operator < (leftarg = cl_v, rightarg = cl_v, function = cl_lt, commutator = >, negator = >=)" -c "create operator > (leftarg = cl_v, rightarg = cl_v, function = cl_gt, commutator = <, negator = <=)" -c "create operator <= (leftarg = cl_v, rightarg = cl_v, function = cl_le, commutator = >=, negator = >)" -c "create operator >= (leftarg = cl_v, rightarg = cl_v, function = cl_ge, commutator = <=, negator = <)" -c "create operator = (leftarg = cl_v, rightarg = cl_v, function = cl_eq, commutator = =, negator = <>, merges)"
  psql -w -X -q -d learner -c "create table cl_rel (id int, pkg text, v cl_v) with (autovacuum_enabled = false)" -c "insert into cl_rel select g, 'p' || (g % 4), ((g % 7) + 1 || '.' || (g % 13) || '.' || (g % 3))::cl_v from generate_series(1, 2000) g" -c "analyze cl_rel"
  psql -w -X -d learner -tAc "select typname, typlen, typtype, typcategory from pg_type where typname = 'cl_v'" > before.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprcode::regproc from pg_operator where oprleft = 'cl_v'::regtype and oprright = 'cl_v'::regtype order by oprname" >> before.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as rows, count(distinct v::text) as versions, count(distinct pkg) as pkgs from cl_rel" >> before.txt 2>&1
  psql -w -X -d learner -c "select v from cl_rel order by v limit 1" >> before.txt 2>&1
  psql -w -X -d learner -c "create index cl_rel_v on cl_rel (v)" >> before.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_opclass where opcintype = 'cl_v'::regtype" >> before.txt 2>&1
  psql -w -X -d learner -tAc "select attname, null_frac, avg_width, n_distinct, most_common_vals is null as no_mcv, histogram_bounds is null as no_hist from pg_stats where tablename = 'cl_rel' and attname = 'v'" >> before.txt 2>&1
  psql -w -X -d learner -c "create operator class cl_v_ops default for type cl_v using btree as operator 1 <, operator 2 <=, operator 3 =, operator 4 >=, operator 5 >, function 1 cl_cmp(cl_v, cl_v)" > class.txt 2>&1
  psql -w -X -d learner -tAc "select o.opcname, m.amname, o.opcintype::regtype, o.opcdefault, o.opckeytype from pg_opclass o join pg_am m on m.oid = o.opcmethod where o.opcintype = 'cl_v'::regtype" >> class.txt 2>&1
  psql -w -X -d learner -tAc "select f.opfname, m.amname, (select count(*) from pg_opclass c where c.opcfamily = f.oid) as classes from pg_opfamily f join pg_am m on m.oid = f.opfmethod where f.opfname = 'cl_v_ops'" >> class.txt 2>&1
  psql -w -X -d learner -tAc "select amopstrategy, amopopr::regoperator, amoppurpose from pg_amop where amopfamily = (select oid from pg_opfamily where opfname = 'cl_v_ops') order by amopstrategy" >> class.txt 2>&1
  psql -w -X -d learner -tAc "select amprocnum, amproc::regproc, amproclefttype::regtype, amprocrighttype::regtype from pg_amproc where amprocfamily = (select oid from pg_opfamily where opfname = 'cl_v_ops')" >> class.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as rows, count(distinct amoppurpose) as purposes, min(amopstrategy) as lowest, max(amopstrategy) as highest from pg_amop where amopfamily = (select oid from pg_opfamily where opfname = 'cl_v_ops')" >> class.txt 2>&1
  psql -w -X -d learner -tAc "select v::text as version from cl_rel order by v limit 3" > works.txt 2>&1
  psql -w -X -d learner -tAc "select v::text as version from cl_rel order by v desc limit 3" >> works.txt 2>&1
  psql -w -X -d learner -c "select max(v) from cl_rel" >> works.txt 2>&1
  psql -w -X -d learner -tAc "select count(distinct v) from cl_rel" >> works.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from (select v, count(*) from cl_rel group by v) s" >> works.txt 2>&1
  psql -w -X -d learner -c "create index cl_rel_v on cl_rel (v)" >> works.txt 2>&1
  psql -w -X -d learner -tAc "select pg_relation_size('cl_rel_v') / 1024 as kb" >> works.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select * from cl_rel where v = '3.5.1'" >> works.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select count(*) from cl_rel where v >= '2.0.0' and v < '3.0.0'" >> works.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select v from cl_rel order by v limit 1" >> works.txt 2>&1
  psql -w -X -q -d learner -c "analyze cl_rel"
  psql -w -X -d learner -tAc "select attname, n_distinct, array_length(histogram_bounds::text::text[], 1) as hist, most_common_vals is null as no_mcv from pg_stats where tablename = 'cl_rel' and attname = 'v'" > stats.txt 2>&1
  psql -w -X -d learner -tAc "select (histogram_bounds::text::text[])[1], (histogram_bounds::text::text[])[51], (histogram_bounds::text::text[])[101] from pg_stats where tablename = 'cl_rel' and attname = 'v'" >> stats.txt 2>&1
  psql -w -X -d learner -c 'create function cl_larger(cl_v, cl_v) returns cl_v language plpgsql immutable strict as $b$ begin if cl_cmp($1, $2) >= 0 then return $1; else return $2; end if; end $b$' >> stats.txt 2>&1
  psql -w -X -d learner -c "create aggregate cl_max (cl_v) (sfunc = cl_larger, stype = cl_v, sortop = >)" >> stats.txt 2>&1
  psql -w -X -d learner -tAc "select cl_max(v)::text from cl_rel" >> stats.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select cl_max(v) from cl_rel" >> stats.txt 2>&1
  psql -w -X -q -d learner -c "drop index cl_rel_v" -c "drop operator family cl_v_ops using btree" -c "drop table cl_rel"
  psql -w -X -q -d learner -c "drop type cl_v cascade" > /dev/null 2>&1
  cd /var/tmp && rm -rf /var/tmp/opc-lab-1
  cd /home/learner/lab/opc-1
  psql -w -X -d learner -tAc "select (select count(*) from pg_type where typname like 'cl_%'), (select count(*) from pg_opclass where opcname like 'cl_%'), (select count(*) from pg_opfamily where opfname like 'cl_%'), (select count(*) from pg_proc where proname like 'cl_%' and pronamespace = 'public'::regnamespace)" >> stats.txt 2>&1
  /bin/ls -d /var/tmp/opc-lab-1 >> stats.txt 2>&1 || true
checks:
  - name: "Where the type stood before"
    run: cd /home/learner/lab/opc-1 && test -s before.txt && cat before.txt
    expect: |
      cl_v|12|b|U
      <|cl_lt
      <=|cl_le
      <>|-
      =|cl_eq
      >|cl_gt
      >=|cl_ge
      2000|273|4
      ERROR:  could not identify an ordering operator for type cl_v
      LINE 1: select v from cl_rel order by v limit 1
                                            ^
      HINT:  Use an explicit ordering operator or modify the query.
      ERROR:  data type cl_v has no default operator class for access method "btree"
      HINT:  You must specify an operator class for the index or define a default operator class for the data type.
      0
      v|0|12|0|t|t
  - name: "One statement, three rows"
    run: cd /home/learner/lab/opc-1 && test -s class.txt && cat class.txt
    expect: |
      CREATE OPERATOR CLASS
      cl_v_ops|btree|cl_v|t|0
      cl_v_ops|btree|1
      1|<(cl_v,cl_v)|s
      2|<=(cl_v,cl_v)|s
      3|=(cl_v,cl_v)|s
      4|>=(cl_v,cl_v)|s
      5|>(cl_v,cl_v)|s
      1|cl_cmp|cl_v|cl_v
      5|1|1|5
  - name: "What the class turned on"
    run: cd /home/learner/lab/opc-1 && test -s works.txt && cat works.txt
    expect: |
      1.0.0
      1.0.0
      1.0.0
      7.12.2
      7.12.2
      7.12.2
      ERROR:  function max(cl_v) does not exist
      LINE 1: select max(v) from cl_rel
                     ^
      HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
      273
      273
      CREATE INDEX
      80
                   QUERY PLAN              
      -------------------------------------
       Index Scan using cl_rel_v on cl_rel
         Index Cond: (v = '3.5.1'::cl_v)
      (2 rows)

                                   QUERY PLAN                             
      --------------------------------------------------------------------
       Aggregate
         ->  Index Only Scan using cl_rel_v on cl_rel
               Index Cond: ((v >= '2.0.0'::cl_v) AND (v < '3.0.0'::cl_v))
      (3 rows)

                         QUERY PLAN                   
      ------------------------------------------------
       Limit
         ->  Index Only Scan using cl_rel_v on cl_rel
      (2 rows)
  - name: "The statistics and the maximum"
    run: cd /home/learner/lab/opc-1 && test -s stats.txt && cat stats.txt
    expect: |
      v|-0.1365|101|f
      1.5.0|4.9.1|7.12.2
      CREATE FUNCTION
      CREATE AGGREGATE
      7.12.2
                                 QUERY PLAN                            
      -----------------------------------------------------------------
       Result
         InitPlan 1
           ->  Limit
                 ->  Index Only Scan Backward using cl_rel_v on cl_rel
                       Index Cond: (v IS NOT NULL)
      (5 rows)

      0|0|0|0
      ls: cannot access '/var/tmp/opc-lab-1': No such file or directory
```

```task
id: p-oc-estimates
title: "Estimates, joins and a class that lies"
folder: /home/learner/lab/opc-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/opc-2
  rm -f /home/learner/lab/opc-2/est.txt /home/learner/lab/opc-2/joins.txt /home/learner/lab/opc-2/wrong.txt /home/learner/lab/opc-2/clean.txt
  cat > /home/learner/lab/opc-2/semver.c <<'SEMVER'
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/pqformat.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  typedef struct Semver
  {
      int32 major;
      int32 minor;
      int32 patch;
  } Semver;

  static Semver *
  semver_make(int32 a, int32 b, int32 c)
  {
      Semver *v = (Semver *) palloc(sizeof(Semver));

      v->major = a;
      v->minor = b;
      v->patch = c;
      return v;
  }

  PG_FUNCTION_INFO_V1(semver_in);

  Datum
  semver_in(PG_FUNCTION_ARGS)
  {
      char *str = PG_GETARG_CSTRING(0);
      int a, b, c, n = 0;

      if (sscanf(str, "%d.%d.%d%n", &a, &b, &c, &n) != 3 || str[n] != '\0')
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("invalid input syntax for type semver: %s", str)));

      if (a < 0 || b < 0 || c < 0)
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("semver parts must not be negative: %s", str)));

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_out);

  Datum
  semver_out(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_CSTRING(psprintf("%d.%d.%d", v->major, v->minor, v->patch));
  }

  PG_FUNCTION_INFO_V1(semver_recv);

  Datum
  semver_recv(PG_FUNCTION_ARGS)
  {
      StringInfo buf = (StringInfo) PG_GETARG_POINTER(0);
      int32 a = pq_getmsgint(buf, 4);
      int32 b = pq_getmsgint(buf, 4);
      int32 c = pq_getmsgint(buf, 4);

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_send);

  Datum
  semver_send(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);
      StringInfoData buf;

      pq_begintypsend(&buf);
      pq_sendint32(&buf, v->major);
      pq_sendint32(&buf, v->minor);
      pq_sendint32(&buf, v->patch);
      PG_RETURN_BYTEA_P(pq_endtypsend(&buf));
  }

  static int
  semver_compare(Semver *x, Semver *y)
  {
      if (x->major != y->major)
          return x->major < y->major ? -1 : 1;
      if (x->minor != y->minor)
          return x->minor < y->minor ? -1 : 1;
      if (x->patch != y->patch)
          return x->patch < y->patch ? -1 : 1;
      return 0;
  }

  PG_FUNCTION_INFO_V1(semver_cmp);

  Datum
  semver_cmp(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_INT32(semver_compare(x, y));
  }

  PG_FUNCTION_INFO_V1(semver_major);

  Datum
  semver_major(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_INT32(v->major);
  }
  SEMVER
goal: |
  The lab folder already holds `semver.c`. Build it, define the type with a comparison function, five comparison operators where the equality is declared able to merge and to hash, a btree operator class and an index, and put two thousand rows in a table.

  1. `est.txt` -- the restriction estimator of every operator over the type, the row estimate a range gets with none of them set, then the five estimators attached, the same plan again, the real count, the plan an equality gets, and its real count
  2. `joins.txt` -- the error a hash join gives with nothing else to fall back on, the plan with hash joins turned off instead, then a hash function and a hash operator class, the two classes over the type, the plan the same join now gets, and the plan an equality gets through a hash index
  3. `wrong.txt` -- the real answer to a range, then a second operator class with the five operators in the wrong roles, an index built with it, the plan a range gets once it is the only index, and the two answers that come back
  4. `clean.txt` -- the families over the type with the number of classes in each, then the four counts and the missing directory that prove nothing is left
hints:
  - 'A restriction estimator is attached with alter operator, and the server own ones are named after the kind of comparison they estimate.'
  - 'Declaring that an operator can be hashed is a promise that a hash function exists, and only a hash operator class provides one.'
  - 'A nested loop will win on a table this size, so turn off the join methods you do not want to see.'
  - 'Nothing checks what your strategy numbers mean, so the wrong ones give a plan that looks ordinary and an answer that is not.'
solution: |
  cd /home/learner/lab/opc-2
  psql -w -X -q -d learner -c "drop table if exists cl_rel cascade" -c "drop operator family if exists cl_v_ops using btree cascade" -c "drop operator family if exists cl_v_bad_ops using btree cascade" -c "drop operator family if exists cl_v_hash_ops using hash cascade" -c "drop type if exists cl_v cascade" > /dev/null 2>&1
  rm -rf /var/tmp/opc-lab-2
  mkdir -p /var/tmp/opc-lab-2
  chmod 755 /var/tmp/opc-lab-2
  cp semver.c /var/tmp/opc-lab-2/semver.c
  cd /var/tmp/opc-lab-2 && gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c
  cd /home/learner/lab/opc-2
  psql -w -X -q -d learner -c "create type cl_v" -c "create function cl_v_in(cstring) returns cl_v as '/var/tmp/opc-lab-2/semver', 'semver_in' language c immutable strict" -c "create function cl_v_out(cl_v) returns cstring as '/var/tmp/opc-lab-2/semver', 'semver_out' language c immutable strict" -c "create type cl_v (internallength = 12, input = cl_v_in, output = cl_v_out, alignment = int4, storage = plain)" -c "create function cl_cmp(cl_v, cl_v) returns int as '/var/tmp/opc-lab-2/semver', 'semver_cmp' language c immutable strict"
  psql -w -X -q -d learner -c 'create function cl_lt(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) < 0; end $b$' -c 'create function cl_le(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) <= 0; end $b$' -c 'create function cl_eq(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) = 0; end $b$' -c 'create function cl_ge(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) >= 0; end $b$' -c 'create function cl_gt(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) > 0; end $b$'
  psql -w -X -q -d learner -c "create operator < (leftarg = cl_v, rightarg = cl_v, function = cl_lt, commutator = >, negator = >=)" -c "create operator > (leftarg = cl_v, rightarg = cl_v, function = cl_gt, commutator = <, negator = <=)" -c "create operator <= (leftarg = cl_v, rightarg = cl_v, function = cl_le, commutator = >=, negator = >)" -c "create operator >= (leftarg = cl_v, rightarg = cl_v, function = cl_ge, commutator = <=, negator = <)" -c "create operator = (leftarg = cl_v, rightarg = cl_v, function = cl_eq, commutator = =, negator = <>, merges, hashes)"
  psql -w -X -q -d learner -c "create table cl_rel (id int, pkg text, v cl_v) with (autovacuum_enabled = false)" -c "insert into cl_rel select g, 'p' || (g % 4), ((g % 7) + 1 || '.' || (g % 13) || '.' || (g % 3))::cl_v from generate_series(1, 2000) g"
  psql -w -X -q -d learner -c "create operator class cl_v_ops default for type cl_v using btree as operator 1 <, operator 2 <=, operator 3 =, operator 4 >=, operator 5 >, function 1 cl_cmp(cl_v, cl_v)" -c "create index cl_rel_v on cl_rel (v)" -c "analyze cl_rel"
  psql -w -X -d learner -tAc "select oprname, coalesce(oprrest::regproc::text, 'none') as restrict from pg_operator where oprleft = 'cl_v'::regtype and oprright = 'cl_v'::regtype order by oprname" > est.txt 2>&1
  psql -w -X -d learner -c "explain select * from cl_rel where v < '3.0.0'" >> est.txt 2>&1
  psql -w -X -q -d learner -c "alter operator < (cl_v, cl_v) set (restrict = scalarltsel)" -c "alter operator <= (cl_v, cl_v) set (restrict = scalarlesel)" -c "alter operator > (cl_v, cl_v) set (restrict = scalargtsel)" -c "alter operator >= (cl_v, cl_v) set (restrict = scalargesel)" -c "alter operator = (cl_v, cl_v) set (restrict = eqsel)"
  psql -w -X -d learner -c "explain select * from cl_rel where v < '3.0.0'" >> est.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from cl_rel where v < '3.0.0'" >> est.txt 2>&1
  psql -w -X -d learner -c "explain select * from cl_rel where v = '3.5.1'" >> est.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from cl_rel where v = '3.5.1'" >> est.txt 2>&1
  psql -w -X -d learner -c "set enable_nestloop = off" -c "set enable_mergejoin = off" -c "explain (costs off) select count(*) from cl_rel a join cl_rel b on a.v = b.v" 2>&1 | sed -E "s/hash operator [0-9]+/hash operator <the operator>/" > joins.txt
  psql -w -X -d learner -c "set enable_hashjoin = off" -c "set enable_nestloop = off" -c "explain (costs off) select count(*) from cl_rel a join cl_rel b on a.v = b.v" >> joins.txt 2>&1
  psql -w -X -d learner -c 'create function cl_hash(cl_v) returns int language plpgsql immutable strict as $b$ begin return hashtext($1::text); end $b$' >> joins.txt 2>&1
  psql -w -X -d learner -c "create operator class cl_v_hash_ops default for type cl_v using hash as operator 1 =, function 1 cl_hash(cl_v)" >> joins.txt 2>&1
  psql -w -X -d learner -tAc "select o.opcname, m.amname, o.opcdefault from pg_opclass o join pg_am m on m.oid = o.opcmethod where o.opcintype = 'cl_v'::regtype order by o.opcname" >> joins.txt 2>&1
  psql -w -X -d learner -c "set enable_nestloop = off" -c "set enable_mergejoin = off" -c "explain (costs off) select count(*) from cl_rel a join cl_rel b on a.v = b.v" >> joins.txt 2>&1
  psql -w -X -q -d learner -c "create index cl_rel_vh on cl_rel using hash (v)"
  psql -w -X -d learner -c "set enable_seqscan = off" -c "set enable_bitmapscan = off" -c "explain (costs off) select count(*) from cl_rel where v = '3.5.1'" >> joins.txt 2>&1
  psql -w -X -q -d learner -c "drop index cl_rel_vh"
  psql -w -X -d learner -tAc "select count(*) from cl_rel where v < '3.0.0'" > wrong.txt 2>&1
  psql -w -X -d learner -c "create operator class cl_v_bad_ops for type cl_v using btree as operator 1 >, operator 2 >=, operator 3 =, operator 4 <=, operator 5 <, function 1 cl_cmp(cl_v, cl_v)" >> wrong.txt 2>&1
  psql -w -X -d learner -c "create index cl_rel_bad on cl_rel using btree (v cl_v_bad_ops)" >> wrong.txt 2>&1
  psql -w -X -q -d learner -c "drop index cl_rel_v"
  psql -w -X -d learner -c "explain (costs off) select count(*) from cl_rel where v < '3.0.0'" >> wrong.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from cl_rel where v < '3.0.0'" >> wrong.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from cl_rel where v > '6.0.0'" >> wrong.txt 2>&1
  psql -w -X -q -d learner -c "drop index cl_rel_bad" -c "drop operator family cl_v_bad_ops using btree"
  psql -w -X -d learner -tAc "select f.opfname, m.amname, (select count(*) from pg_opclass c where c.opcfamily = f.oid) as classes from pg_opfamily f join pg_am m on m.oid = f.opfmethod where f.opfname like 'cl_%' order by f.opfname" > clean.txt 2>&1
  psql -w -X -q -d learner -c "drop table cl_rel" -c "drop operator family cl_v_ops using btree" -c "drop operator family cl_v_hash_ops using hash"
  psql -w -X -q -d learner -c "drop type cl_v cascade" > /dev/null 2>&1
  cd /var/tmp && rm -rf /var/tmp/opc-lab-2
  cd /home/learner/lab/opc-2
  psql -w -X -d learner -tAc "select (select count(*) from pg_type where typname like 'cl_%'), (select count(*) from pg_opclass where opcname like 'cl_%'), (select count(*) from pg_opfamily where opfname like 'cl_%'), (select count(*) from pg_class where relname like 'cl_%')" >> clean.txt 2>&1
  /bin/ls -d /var/tmp/opc-lab-2 >> clean.txt 2>&1 || true
checks:
  - name: "The estimators the class did not fill in"
    run: cd /home/learner/lab/opc-2 && test -s est.txt && cat est.txt
    expect: |
      <|-
      <=|-
      <>|-
      =|-
      >|-
      >=|-
                                       QUERY PLAN                                 
      ----------------------------------------------------------------------------
       Index Scan using cl_rel_v on cl_rel  (cost=0.28..89.78 rows=1000 width=19)
         Index Cond: (v < '3.0.0'::cl_v)
      (2 rows)

                                      QUERY PLAN                                 
      ---------------------------------------------------------------------------
       Index Scan using cl_rel_v on cl_rel  (cost=0.28..74.20 rows=567 width=19)
         Index Cond: (v < '3.0.0'::cl_v)
      (2 rows)

      571
                                    QUERY PLAN                               
      -----------------------------------------------------------------------
       Bitmap Heap Scan on cl_rel  (cost=4.33..17.92 rows=7 width=19)
         Recheck Cond: (v = '3.5.1'::cl_v)
         ->  Bitmap Index Scan on cl_rel_v  (cost=0.00..4.33 rows=7 width=0)
               Index Cond: (v = '3.5.1'::cl_v)
      (4 rows)

      7
  - name: "A merge join, a hash join and a hash index"
    run: cd /home/learner/lab/opc-2 && test -s joins.txt && cat joins.txt
    expect: |
      SET
      SET
      ERROR:  could not find hash function for hash operator <the operator>
      SET
      SET
                                QUERY PLAN                          
      --------------------------------------------------------------
       Aggregate
         ->  Merge Join
               Merge Cond: (a.v = b.v)
               ->  Index Only Scan using cl_rel_v on cl_rel a
               ->  Materialize
                     ->  Index Only Scan using cl_rel_v on cl_rel b
      (6 rows)

      CREATE FUNCTION
      CREATE OPERATOR CLASS
      cl_v_hash_ops|hash|t
      cl_v_ops|btree|t
      SET
      SET
                     QUERY PLAN               
      ----------------------------------------
       Aggregate
         ->  Hash Join
               Hash Cond: (a.v = b.v)
               ->  Seq Scan on cl_rel a
               ->  Hash
                     ->  Seq Scan on cl_rel b
      (6 rows)

      SET
      SET
                       QUERY PLAN                 
      --------------------------------------------
       Aggregate
         ->  Index Scan using cl_rel_vh on cl_rel
               Index Cond: (v = '3.5.1'::cl_v)
      (3 rows)
  - name: "When the strategy numbers are wrong"
    run: cd /home/learner/lab/opc-2 && test -s wrong.txt && cat wrong.txt
    expect: |
      571
      CREATE OPERATOR CLASS
      CREATE INDEX
                          QUERY PLAN                    
      --------------------------------------------------
       Aggregate
         ->  Index Only Scan using cl_rel_bad on cl_rel
               Index Cond: (v < '3.0.0'::cl_v)
      (3 rows)

      0
      0
  - name: "What is left behind"
    run: cd /home/learner/lab/opc-2 && test -s clean.txt && cat clean.txt
    expect: |
      cl_v_hash_ops|hash|1
      cl_v_ops|btree|1
      0|0|0|0
      ls: cannot access '/var/tmp/opc-lab-2': No such file or directory
```

```task
id: p-oc-families
title: "Families, a cross type comparison and the other engines"
folder: /home/learner/lab/opc-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/opc-3
  rm -f /home/learner/lab/opc-3/family.txt /home/learner/lab/opc-3/support.txt /home/learner/lab/opc-3/cross.txt /home/learner/lab/opc-3/engines.txt
  cat > /home/learner/lab/opc-3/semver.c <<'SEMVER'
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/pqformat.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  typedef struct Semver
  {
      int32 major;
      int32 minor;
      int32 patch;
  } Semver;

  static Semver *
  semver_make(int32 a, int32 b, int32 c)
  {
      Semver *v = (Semver *) palloc(sizeof(Semver));

      v->major = a;
      v->minor = b;
      v->patch = c;
      return v;
  }

  PG_FUNCTION_INFO_V1(semver_in);

  Datum
  semver_in(PG_FUNCTION_ARGS)
  {
      char *str = PG_GETARG_CSTRING(0);
      int a, b, c, n = 0;

      if (sscanf(str, "%d.%d.%d%n", &a, &b, &c, &n) != 3 || str[n] != '\0')
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("invalid input syntax for type semver: %s", str)));

      if (a < 0 || b < 0 || c < 0)
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("semver parts must not be negative: %s", str)));

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_out);

  Datum
  semver_out(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_CSTRING(psprintf("%d.%d.%d", v->major, v->minor, v->patch));
  }

  PG_FUNCTION_INFO_V1(semver_recv);

  Datum
  semver_recv(PG_FUNCTION_ARGS)
  {
      StringInfo buf = (StringInfo) PG_GETARG_POINTER(0);
      int32 a = pq_getmsgint(buf, 4);
      int32 b = pq_getmsgint(buf, 4);
      int32 c = pq_getmsgint(buf, 4);

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_send);

  Datum
  semver_send(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);
      StringInfoData buf;

      pq_begintypsend(&buf);
      pq_sendint32(&buf, v->major);
      pq_sendint32(&buf, v->minor);
      pq_sendint32(&buf, v->patch);
      PG_RETURN_BYTEA_P(pq_endtypsend(&buf));
  }

  static int
  semver_compare(Semver *x, Semver *y)
  {
      if (x->major != y->major)
          return x->major < y->major ? -1 : 1;
      if (x->minor != y->minor)
          return x->minor < y->minor ? -1 : 1;
      if (x->patch != y->patch)
          return x->patch < y->patch ? -1 : 1;
      return 0;
  }

  PG_FUNCTION_INFO_V1(semver_cmp);

  Datum
  semver_cmp(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_INT32(semver_compare(x, y));
  }

  PG_FUNCTION_INFO_V1(semver_major);

  Datum
  semver_major(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_INT32(v->major);
  }
  SEMVER
goal: |
  The lab folder already holds `semver.c`. Build it, define the type with a comparison function and an accessor for its first number, five comparison operators, a btree operator class, an index on the type column and an index on the integer column, and put two thousand rows in a table.

  1. `family.txt` -- the classes the server integer family holds per method, the btree ones with their types, the operator rows and the number of type pairs they cover, the five rows for an integer against a bigint, and the plan an integer column gets for a bigint constant
  2. `support.txt` -- every support function the integer family has for the integer type, the one yours has, then the classes and the families per access method, the ordering purpose rows with how many types they cover, and the one for a distance between two points
  3. `cross.txt` -- a comparison between your type and an integer with five operators over it, the plan a condition gets before the family knows about them, the statement that adds them, the plan it now gets, the answer both ways, the operator and support counts of the family, the class count, then one operator taken back out and the plan and answer after that
  4. `engines.txt` -- the MySQL refusal, three indexes of three kinds with their types, every index type in the server, its collation count, then the SQLite refusal, two indexes with the collation of each column, three plans, its collation count, and the dependency refusal and the cascade and the empty families and the counts and the missing directory and the MySQL table count that prove nothing is left in any of the three engines
hints:
  - 'A family holds comparisons between types, which is what lets an index over one integer width answer a condition against another.'
  - 'The support function numbers are what to read rather than the names, and only number one is required.'
  - 'Adding operators to a family is alter operator family add, and the function needs its pair of types in front of its name.'
  - 'Neither other engine has operator classes, and the only comparison either of them lets you extend is a collation.'
solution: |
  cd /home/learner/lab/opc-3
  psql -w -X -q -d learner -c "drop table if exists cl_rel cascade" -c "drop operator family if exists cl_v_ops using btree cascade" -c "drop type if exists cl_v cascade" > /dev/null 2>&1
  rm -rf /var/tmp/opc-lab-3
  mkdir -p /var/tmp/opc-lab-3
  chmod 755 /var/tmp/opc-lab-3
  cp semver.c /var/tmp/opc-lab-3/semver.c
  cd /var/tmp/opc-lab-3 && gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c
  cd /home/learner/lab/opc-3
  psql -w -X -q -d learner -c "create type cl_v" -c "create function cl_v_in(cstring) returns cl_v as '/var/tmp/opc-lab-3/semver', 'semver_in' language c immutable strict" -c "create function cl_v_out(cl_v) returns cstring as '/var/tmp/opc-lab-3/semver', 'semver_out' language c immutable strict" -c "create type cl_v (internallength = 12, input = cl_v_in, output = cl_v_out, alignment = int4, storage = plain)" -c "create function cl_cmp(cl_v, cl_v) returns int as '/var/tmp/opc-lab-3/semver', 'semver_cmp' language c immutable strict" -c "create function cl_major(cl_v) returns int as '/var/tmp/opc-lab-3/semver', 'semver_major' language c immutable strict"
  psql -w -X -q -d learner -c 'create function cl_lt(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) < 0; end $b$' -c 'create function cl_le(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) <= 0; end $b$' -c 'create function cl_eq(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) = 0; end $b$' -c 'create function cl_ge(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) >= 0; end $b$' -c 'create function cl_gt(cl_v, cl_v) returns boolean language plpgsql immutable strict as $b$ begin return cl_cmp($1, $2) > 0; end $b$'
  psql -w -X -q -d learner -c "create operator < (leftarg = cl_v, rightarg = cl_v, function = cl_lt, commutator = >, negator = >=)" -c "create operator > (leftarg = cl_v, rightarg = cl_v, function = cl_gt, commutator = <, negator = <=)" -c "create operator <= (leftarg = cl_v, rightarg = cl_v, function = cl_le, commutator = >=, negator = >)" -c "create operator >= (leftarg = cl_v, rightarg = cl_v, function = cl_ge, commutator = <=, negator = <)" -c "create operator = (leftarg = cl_v, rightarg = cl_v, function = cl_eq, commutator = =, negator = <>)"
  psql -w -X -q -d learner -c "create table cl_rel (id int, pkg text, v cl_v) with (autovacuum_enabled = false)" -c "insert into cl_rel select g, 'p' || (g % 4), ((g % 7) + 1 || '.' || (g % 13) || '.' || (g % 3))::cl_v from generate_series(1, 2000) g"
  psql -w -X -q -d learner -c "create operator class cl_v_ops default for type cl_v using btree as operator 1 <, operator 2 <=, operator 3 =, operator 4 >=, operator 5 >, function 1 cl_cmp(cl_v, cl_v)" -c "create index cl_rel_v on cl_rel (v)" -c "create index cl_rel_id on cl_rel (id)" -c "analyze cl_rel"
  psql -w -X -d learner -tAc "select f.opfname, m.amname, count(*) as classes from pg_opclass o join pg_opfamily f on f.oid = o.opcfamily join pg_am m on m.oid = f.opfmethod where f.opfname = 'integer_ops' group by f.opfname, m.amname order by m.amname" > family.txt 2>&1
  psql -w -X -d learner -tAc "select o.opcname, o.opcintype::regtype, o.opcdefault from pg_opclass o join pg_opfamily f on f.oid = o.opcfamily join pg_am m on m.oid = f.opfmethod where f.opfname = 'integer_ops' and m.amname = 'btree' order by o.opcname" >> family.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as rows, count(distinct amoplefttype::regtype::text || amoprighttype::regtype::text) as pairs from pg_amop where amopfamily = (select f.oid from pg_opfamily f join pg_am m on m.oid = f.opfmethod where f.opfname = 'integer_ops' and m.amname = 'btree')" >> family.txt 2>&1
  psql -w -X -d learner -tAc "select amopstrategy, amopopr::regoperator from pg_amop where amopfamily = (select f.oid from pg_opfamily f join pg_am m on m.oid = f.opfmethod where f.opfname = 'integer_ops' and m.amname = 'btree') and amoplefttype = 'integer'::regtype and amoprighttype = 'bigint'::regtype order by amopstrategy" >> family.txt 2>&1
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select * from cl_rel where id = 500::bigint" >> family.txt 2>&1
  psql -w -X -d learner -tAc "select amprocnum, amproc::regproc, amproclefttype::regtype, amprocrighttype::regtype from pg_amproc where amprocfamily = (select f.oid from pg_opfamily f join pg_am m on m.oid = f.opfmethod where f.opfname = 'integer_ops' and m.amname = 'btree') and amproclefttype = 'integer'::regtype order by amprocnum, amprocrighttype::regtype::text" > support.txt 2>&1
  psql -w -X -d learner -tAc "select amprocnum, amproc::regproc, amproclefttype::regtype, amprocrighttype::regtype from pg_amproc where amprocfamily = (select oid from pg_opfamily where opfname = 'cl_v_ops') order by amprocnum" >> support.txt 2>&1
  psql -w -X -d learner -tAc "select m.amname, count(*) as classes from pg_opclass o join pg_am m on m.oid = o.opcmethod group by m.amname order by classes desc" >> support.txt 2>&1
  psql -w -X -d learner -tAc "select m.amname, count(*) as families from pg_opfamily f join pg_am m on m.oid = f.opfmethod group by m.amname order by families desc" >> support.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as ordering_rows, count(distinct amoplefttype::regtype::text) as types from pg_amop where amoppurpose = 'o'" >> support.txt 2>&1
  psql -w -X -d learner -tAc "select distinct amopstrategy, amopopr::regoperator, (select opfname from pg_opfamily where oid = amopsortfamily) as sortfamily from pg_amop where amoppurpose = 'o' and amoplefttype = 'point'::regtype" >> support.txt 2>&1
  psql -w -X -d learner -c 'create function cl_cmp_int(cl_v, int) returns int language plpgsql immutable strict as $b$ begin return cl_major($1) - $2; end $b$' > cross.txt 2>&1
  psql -w -X -q -d learner -c 'create function cl_eq_int(cl_v, int) returns boolean language plpgsql immutable strict as $b$ begin return cl_major($1) = $2; end $b$' -c 'create function cl_lt_int(cl_v, int) returns boolean language plpgsql immutable strict as $b$ begin return cl_major($1) < $2; end $b$' -c 'create function cl_le_int(cl_v, int) returns boolean language plpgsql immutable strict as $b$ begin return cl_major($1) <= $2; end $b$' -c 'create function cl_gt_int(cl_v, int) returns boolean language plpgsql immutable strict as $b$ begin return cl_major($1) > $2; end $b$' -c 'create function cl_ge_int(cl_v, int) returns boolean language plpgsql immutable strict as $b$ begin return cl_major($1) >= $2; end $b$'
  psql -w -X -q -d learner -c "create operator = (leftarg = cl_v, rightarg = int, function = cl_eq_int, restrict = eqsel)" -c "create operator < (leftarg = cl_v, rightarg = int, function = cl_lt_int, restrict = scalarltsel)" -c "create operator <= (leftarg = cl_v, rightarg = int, function = cl_le_int, restrict = scalarlesel)" -c "create operator > (leftarg = cl_v, rightarg = int, function = cl_gt_int, restrict = scalargtsel)" -c "create operator >= (leftarg = cl_v, rightarg = int, function = cl_ge_int, restrict = scalargesel)"
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from cl_rel where v = 3" >> cross.txt 2>&1
  psql -w -X -d learner -c "alter operator family cl_v_ops using btree add operator 1 < (cl_v, int), operator 2 <= (cl_v, int), operator 3 = (cl_v, int), operator 4 >= (cl_v, int), operator 5 > (cl_v, int), function 1 (cl_v, int) cl_cmp_int(cl_v, int)" >> cross.txt 2>&1
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from cl_rel where v = 3" >> cross.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from cl_rel where v = 3" >> cross.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from cl_rel where cl_major(v) = 3" >> cross.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as operators, count(*) filter (where amoprighttype = 'integer'::regtype) as cross_type from pg_amop where amopfamily = (select oid from pg_opfamily where opfname = 'cl_v_ops')" >> cross.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as support from pg_amproc where amprocfamily = (select oid from pg_opfamily where opfname = 'cl_v_ops')" >> cross.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as classes from pg_opclass where opcfamily = (select oid from pg_opfamily where opfname = 'cl_v_ops')" >> cross.txt 2>&1
  psql -w -X -d learner -c "alter operator family cl_v_ops using btree drop operator 5 (cl_v, int)" >> cross.txt 2>&1
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from cl_rel where v > 5" >> cross.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from cl_rel where v > 5" >> cross.txt 2>&1
  mysql learner -e "create operator class v_ops default for type int using btree as operator 1 <" > engines.txt 2>&1
  mysql learner -e "drop table if exists cl_t; create table cl_t (id int primary key, body text, pt point srid 0 not null); create index cl_b on cl_t (body(20)); create fulltext index cl_f on cl_t (body); create spatial index cl_s on cl_t (pt)" >> engines.txt 2>&1
  mysql learner -e "select index_name, index_type from information_schema.statistics where table_schema = 'learner' and table_name = 'cl_t' order by index_name" >> engines.txt 2>&1
  mysql learner -e "select distinct index_type from information_schema.statistics order by index_type" >> engines.txt 2>&1
  mysql learner -e "select count(*) as n from information_schema.collations" >> engines.txt 2>&1
  sqlite3 /var/tmp/opc-lite.db "create operator class v_ops default for type int using btree as operator 1 <" >> engines.txt 2>&1
  sqlite3 /var/tmp/opc-lite.db "create table t (a text, b text)" "insert into t values ('Apple', 'Apple'), ('apple', 'apple'), ('BANANA', 'BANANA')" "create index t_a on t (a)" "create index t_b on t (b collate nocase)"
  sqlite3 -table /var/tmp/opc-lite.db "select name, cid, coll from pragma_index_xinfo('t_a')" >> engines.txt 2>&1
  sqlite3 -table /var/tmp/opc-lite.db "select name, cid, coll from pragma_index_xinfo('t_b')" >> engines.txt 2>&1
  sqlite3 -table /var/tmp/opc-lite.db "explain query plan select * from t where a = 'apple'" >> engines.txt 2>&1
  sqlite3 -table /var/tmp/opc-lite.db "explain query plan select * from t where b = 'apple'" >> engines.txt 2>&1
  sqlite3 -table /var/tmp/opc-lite.db "explain query plan select * from t where b = 'apple' collate nocase" >> engines.txt 2>&1
  sqlite3 /var/tmp/opc-lite.db "select count(*) from pragma_collation_list" >> engines.txt 2>&1
  psql -w -X -d learner -c "drop operator family cl_v_ops using btree" >> engines.txt 2>&1
  psql -w -X -q -d learner -c "drop index cl_rel_v"
  psql -w -X -d learner -c "drop operator family cl_v_ops using btree" >> engines.txt 2>&1
  psql -w -X -q -d learner -c "drop table cl_rel"
  psql -w -X -d learner -c "drop type cl_v cascade" 2>&1 | /usr/bin/grep -o "drop cascades to [0-9]* other objects" | /usr/bin/head -1 >> engines.txt 2>&1
  psql -w -X -d learner -tAc "select f.opfname, m.amname, (select count(*) from pg_opclass c where c.opcfamily = f.oid) as classes from pg_opfamily f join pg_am m on m.oid = f.opfmethod where f.opfname like 'cl_%'" >> engines.txt 2>&1
  mysql learner -e "drop table cl_t"
  cd /var/tmp && rm -rf /var/tmp/opc-lab-3 /var/tmp/opc-lite.db
  cd /home/learner/lab/opc-3
  psql -w -X -d learner -tAc "select (select count(*) from pg_type where typname like 'cl_%'), (select count(*) from pg_class where relname like 'cl_%'), (select count(*) from pg_opclass where opcname like 'cl_%'), (select count(*) from pg_opfamily where opfname like 'cl_%')" >> engines.txt 2>&1
  mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner' and table_name like 'cl_%'" >> engines.txt 2>&1
  /bin/ls /var/tmp/opc-lab-3 >> engines.txt 2>&1 || true
checks:
  - name: "What a family holds that a class does not"
    run: cd /home/learner/lab/opc-3 && test -s family.txt && cat family.txt
    expect: |
      integer_ops|btree|3
      integer_ops|hash|3
      int2_ops|smallint|t
      int4_ops|integer|t
      int8_ops|bigint|t
      45|9
      1|<(integer,bigint)
      2|<=(integer,bigint)
      3|=(integer,bigint)
      4|>=(integer,bigint)
      5|>(integer,bigint)
      SET
                    QUERY PLAN              
      --------------------------------------
       Index Scan using cl_rel_id on cl_rel
         Index Cond: (id = '500'::bigint)
      (2 rows)
  - name: "Support functions and the seven methods"
    run: cd /home/learner/lab/opc-3 && test -s support.txt && cat support.txt
    expect: |
      1|btint48cmp|integer|bigint
      1|btint4cmp|integer|integer
      1|btint42cmp|integer|smallint
      2|btint4sortsupport|integer|integer
      3|pg_catalog.in_range|integer|bigint
      3|pg_catalog.in_range|integer|integer
      3|pg_catalog.in_range|integer|smallint
      4|btequalimage|integer|integer
      6|btint4skipsupport|integer|integer
      1|cl_cmp|cl_v|cl_v
      brin|72
      btree|45
      hash|41
      gist|9
      spgist|7
      gin|4
      brin|57
      btree|36
      hash|34
      gist|9
      spgist|7
      gin|4
      8|4
      15|<->(point,point)|float_ops
  - name: "A cross type comparison of your own"
    run: cd /home/learner/lab/opc-3 && test -s cross.txt && cat cross.txt
    expect: |
      CREATE FUNCTION
      SET
                      QUERY PLAN                 
      -------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on cl_rel
               Filter: (v = 3)
               ->  Bitmap Index Scan on cl_rel_v
      (4 rows)

      ALTER OPERATOR FAMILY
      SET
                      QUERY PLAN                 
      -------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on cl_rel
               Recheck Cond: (v = 3)
               ->  Bitmap Index Scan on cl_rel_v
                     Index Cond: (v = 3)
      (5 rows)

      286
      286
      10|5
      2
      1
      ALTER OPERATOR FAMILY
      SET
                      QUERY PLAN                 
      -------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on cl_rel
               Filter: (v > 5)
               ->  Bitmap Index Scan on cl_rel_v
      (4 rows)

      571
  - name: "Taking it apart, and the other two engines"
    run: cd /home/learner/lab/opc-3 && test -s engines.txt && cat engines.txt
    expect: |
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'operator class v_ops default for type int using btree as operator 1 <' at line 1
      INDEX_NAME	INDEX_TYPE
      cl_b	BTREE
      cl_f	FULLTEXT
      cl_s	SPATIAL
      PRIMARY	BTREE
      INDEX_TYPE
      BTREE
      FULLTEXT
      HASH
      SPATIAL
      n
      286
      Error: in prepare, near "operator": syntax error
        create operator class v_ops default for type int using btree as operator 1 <
               ^--- error here
      +------+-----+--------+
      | name | cid |  coll  |
      +------+-----+--------+
      | a    | 0   | BINARY |
      |      | -1  | BINARY |
      +------+-----+--------+
      +------+-----+--------+
      | name | cid |  coll  |
      +------+-----+--------+
      | b    | 1   | nocase |
      |      | -1  | BINARY |
      +------+-----+--------+
      QUERY PLAN
      `--SEARCH t USING INDEX t_a (a=?)
      QUERY PLAN
      `--SCAN t
      QUERY PLAN
      `--SEARCH t USING INDEX t_b (b=?)
      5
      ERROR:  cannot drop operator family cl_v_ops for access method btree because other objects depend on it
      DETAIL:  index cl_rel_v depends on operator class cl_v_ops for access method btree
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      DROP OPERATOR FAMILY
      drop cascades to 26 other objects
      0|0|0|0
      n
      0
      ls: cannot access '/var/tmp/opc-lab-3': No such file or directory
```
