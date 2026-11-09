---
id: a-user-defined-operator
title: "An operator of your own"
summary: "Six comparison operators over a type you defined, with their commutators and negators and selectivity estimators read back from the catalog, and the three things an operator still does not buy you."
minutes: 45
objectives:
  - "Create an operator from an ordinary function and read the row it produces"
  - "Say what a shell operator is and how a forward reference makes one"
  - "Prove the planner uses a negator, and say what it uses a commutator for"
  - "Attach a selectivity estimator to an operator and measure what it changes"
  - "Explain why the merge flag is safe to get wrong and the hash flag is not"
  - "Name the four operations that still refuse, and say what they are waiting for"
---

The lesson before this one left a type that stores and prints and round trips and compares with nothing. The comparison is already written: it is a function in the library, it has been callable since the type existed, and it returns the usual three values.

What it is not is an operator, and the gap between those two things is the subject of this lesson. An operator is a row. It names a function, gives the function a spelling, and carries half a dozen columns of promises about that function which the planner reads and acts on.

Those promises are the interesting part. Two of them are what makes a negated condition cheap, which is a planner question of the kind [[the-planner-inside]] is about. Two are what lets a condition with the constant on the left use an index. Two are estimates of how many rows the operator will let through. And two are declarations that the operator may be the condition of a particular kind of join, where one is checked and the other is believed.

The lab is the same type as the lesson before, built and dropped on the way through, beside the course MySQL and a SQLite file.

## Where we left off

```console runnable
$ psql -w -X -d learner -tAc "select typname, typlen, typtype, typcategory, typinput::regproc, typoutput::regproc from pg_type where typname = 'op_v'"
op_v|12|b|U|op_v_in|op_v_out
```

The type as the previous lesson made it: twelve bytes, a base type, in the user defined category, with an input and an output function.

```console runnable
$ psql -w -X -d learner -tAc "select proname, pg_get_function_arguments(p.oid), pg_get_function_result(p.oid), lanname, prosrc from pg_proc p join pg_language l on l.oid = p.prolang where pronamespace = 'public'::regnamespace order by proname"
op_cmp|op_v, op_v|integer|c|semver_cmp
op_major|op_v|integer|c|semver_major
op_v_in|cstring|op_v|c|semver_in
op_v_out|op_v|cstring|c|semver_out
```

Four functions, all in C, all naming a symbol in the library. Two of them are the type's conversion pair. The other two are the comparison and the accessor, which have been there all along.

```console runnable
$ psql -w -X -d learner -tAc "select op_cmp('1.2.3','1.10.0'), op_cmp('2.0.0','2.0.0'), op_cmp('10.0.0','9.9.9'), op_major('7.1.1')"
-1|0|1|7
```

That is a comparison. Minus one when the left is smaller, zero when they are equal, one when the left is larger, and the ten before the nine in the third one is the whole reason this type exists.

```console runnable
$ psql -w -X -d learner -c "select '1.2.3'::op_v = '1.2.3'::op_v"
ERROR:  operator does not exist: op_v = op_v
LINE 1: select '1.2.3'::op_v = '1.2.3'::op_v
                             ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

And there is still no equality. The function is right there and the server will not use it, because a condition in a query is resolved by looking for an operator and there is no row to find.

## An operator is a spelling for a function

```console runnable
$ psql -w -X -d learner -c 'create function op_eq(op_v, op_v) returns boolean language plpgsql immutable strict as $b$ begin return op_cmp($1, $2) = 0; end $b$'
CREATE FUNCTION
```

The implementation. It is in plpgsql rather than in C and rather than in SQL, and the reason for plpgsql rather than SQL arrives three sections from here, where it turns out to be the difference between seeing the operator in a plan and not seeing it at all.

The function is immutable, which says the same arguments always give the same answer, and strict, which says the server returns null for a null argument without calling it.

```console runnable
$ psql -w -X -d learner -tAc "select op_eq('1.2.3','1.2.3'), op_eq('1.2.3','1.2.4')"
t|f
```

```console runnable
$ psql -w -X -d learner -c "create operator = (leftarg = op_v, rightarg = op_v, function = op_eq, commutator = =, negator = <>)"
CREATE OPERATOR
```

That is the operator. Three of its options are the thing itself, which is the two argument types and the function, and two are promises: the commutator is the operator you get by swapping the arguments, and the negator is the one that is true exactly when this is false.

Both of those name operators by spelling rather than by identity, and for equality both answers are easy: swapping the arguments of an equality gives the same equality, so the commutator is itself, and the opposite of equal is not equal, which does not exist yet.

```console runnable
$ psql -w -X -d learner -x -c "select oprname, oprnamespace::regnamespace, oprowner::regrole, oprkind, oprcanmerge, oprcanhash, oprleft::regtype, oprright::regtype, oprresult::regtype, oprcom::regoper, oprnegate::regoper, oprcode::regproc, oprrest::regproc, oprjoin::regproc from pg_operator where oprname = '=' and oprleft = 'op_v'::regtype"
-[ RECORD 1 ]+----------
oprname      | =
oprnamespace | public
oprowner     | learner
oprkind      | b
oprcanmerge  | f
oprcanhash   | f
oprleft      | op_v
oprright     | op_v
oprresult    | boolean
oprcom       | public.=
oprnegate    | public.<>
oprcode      | op_eq
oprrest      | -
oprjoin      | -
```

Fourteen columns, and the whole operator is in them.

The namespace and the owner are the usual pair every object has. The kind is b for binary, which means it has an argument on each side. The two flags are the join declarations, both false because the create statement did not make either promise. The three types are the signature, and the result being boolean is what makes this usable as a condition.

The commutator points at itself, which is the first thing the statement asked for. The negator points at an operator that was named and did not exist, and the next section is about what happened there.

The code is the function, and that is all an operator is: a name, a signature, and a function. The last two columns are the selectivity estimators, both empty, and the section on them is further down.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from information_schema.columns where table_name = 'pg_operator'"
15
```

Fifteen, the fifteenth being the identifier.

```console runnable
$ psql -w -X -d learner -tAc "select '1.2.3'::op_v = '1.2.3'::op_v, '1.2.3'::op_v = '1.2.4'::op_v"
t|f
```

The operator works, and it works by calling the function, which calls the C comparison, which reads the twelve bytes.

## The shell operator

```console runnable
$ psql -w -X -d learner -tAc "select oprname, oprcode = 0 as is_shell, oprresult::regtype::text, oprcom::regoper, oprnegate::regoper from pg_operator where oprleft = 'op_v'::regtype order by oprname"
<>|t|-|0|public.=
=|f|boolean|public.=|public.<>
```

The negator that did not exist is a row now. It has no code and no result type, its own negator points back at the operator that named it, and its commutator is empty.

This is the same device as the shell type from the lesson before: naming something that does not exist yet creates an incomplete row so the reference has something to point at. Operators come in pairs that refer to each other, and one of the pair has to be written first.

```console runnable
$ psql -w -X -d learner -c "select '1.2.3'::op_v <> '1.2.4'::op_v"
ERROR:  operator is only a shell: op_v <> op_v
LINE 1: select '1.2.3'::op_v <> '1.2.4'::op_v
                             ^
```

And an incomplete row cannot be used. The refusal is its own message, different from the one for an operator that does not exist at all, and it is the server saying the row is there and there is nothing behind it.

```console runnable
$ psql -w -X -d learner -q -c 'create function op_ne(op_v, op_v) returns boolean language plpgsql immutable strict as $b$ begin return op_cmp($1, $2) <> 0; end $b$'
```

```console runnable
$ psql -w -X -d learner -c "create operator <> (leftarg = op_v, rightarg = op_v, function = op_ne, commutator = <>, negator = =)"
CREATE OPERATOR
```

```console runnable
$ psql -w -X -d learner -tAc "select oprname, oprcode::regproc, oprcom::regoper, oprnegate::regoper from pg_operator where oprleft = 'op_v'::regtype order by oprname"
<>|op_ne|public.<>|public.=
=|op_eq|public.=|public.<>
```

Both rows are complete now and both point at each other in both directions. The second statement named its commutator and its negator explicitly even though the first statement had already filled in one of them, which is the habit to keep, and the next section but one shows what happens without it.

```console runnable
$ psql -w -X -d learner -tAc "select '1.2.3'::op_v <> '1.2.4'::op_v"
t
```

## The four comparisons

```console runnable
$ psql -w -X -d learner -q -c 'create function op_lt(op_v, op_v) returns boolean language plpgsql immutable strict as $b$ begin return op_cmp($1, $2) < 0; end $b$' -c 'create function op_le(op_v, op_v) returns boolean language plpgsql immutable strict as $b$ begin return op_cmp($1, $2) <= 0; end $b$' -c 'create function op_gt(op_v, op_v) returns boolean language plpgsql immutable strict as $b$ begin return op_cmp($1, $2) > 0; end $b$' -c 'create function op_ge(op_v, op_v) returns boolean language plpgsql immutable strict as $b$ begin return op_cmp($1, $2) >= 0; end $b$'
```

```console runnable
$ psql -w -X -d learner -q -c "create operator < (leftarg = op_v, rightarg = op_v, function = op_lt, commutator = >, negator = >=)" -c "create operator > (leftarg = op_v, rightarg = op_v, function = op_gt, commutator = <, negator = <=)" -c "create operator <= (leftarg = op_v, rightarg = op_v, function = op_le, commutator = >=, negator = >)" -c "create operator >= (leftarg = op_v, rightarg = op_v, function = op_ge, commutator = <=, negator = <)"
```

Four functions and four operators. Each one names its commutator, which for an inequality is the operator with the arguments the other way round, and its negator, which is the one covering exactly the cases it does not.

Those two are easy to get backwards. The commutator of less than is greater than, because swapping the arguments of a less than gives a greater than. The negator of less than is greater than or equal, because not less is greater or equal. Neither is the same operator and neither is the other.

```console runnable
$ psql -w -X -d learner -tAc "select oprname, oprcode::regproc, oprcom::regoper, oprnegate::regoper from pg_operator where oprleft = 'op_v'::regtype order by oprname"
<|op_lt|public.>|public.>=
<=|op_le|public.>=|public.>
<>|op_ne|public.<>|public.=
=|op_eq|public.=|public.<>
>|op_gt|public.<|public.<=
>=|op_ge|public.<=|public.<
```

Six operators, six functions, and every commutator and negator filled in in both directions. That table is the thing to look at when a plan does something you did not expect.

```console runnable
$ psql -w -X -d learner -tAc "select '1.0.0'::op_v < '1.0.1'::op_v, '2.0.0'::op_v >= '10.0.0'::op_v, '1.10.0'::op_v > '1.9.0'::op_v"
t|f|t
```

And the ordering is right, which is what the type was for. Two is not greater than ten, and one point ten is greater than one point nine.

## What a one sided declaration leaves

```console runnable
$ psql -w -X -d learner -c "create operator <# (leftarg = op_v, rightarg = op_v, function = op_lt, commutator = #>)"
CREATE OPERATOR
```

```console runnable
$ psql -w -X -d learner -tAc "select oprname, oprcode = 0 as is_shell, oprcom::regoper from pg_operator where oprname in ('<#','#>') and oprright = 'op_v'::regtype order by oprname"
#>|t|<#
<#|f|public.#>
```

A shell again, with its commutator pointing back at the operator that named it.

```console runnable
$ psql -w -X -d learner -c "create operator #> (leftarg = op_v, rightarg = op_v, function = op_gt)"
CREATE OPERATOR
```

```console runnable
$ psql -w -X -d learner -tAc "select oprname, oprcode = 0 as is_shell, oprcom::regoper from pg_operator where oprname in ('<#','#>') and oprright = 'op_v'::regtype order by oprname"
#>|f|0
<#|f|public.#>
```

The shell was filled in and the link was lost. The second statement did not name a commutator, so the completed row has none, and the pair is now inconsistent: one of them says its commutator is the other and the other says it has none.

Nothing refuses that. It is a row with a zero in it, and the only symptom is a plan that could have been rewritten and was not. That is why every operator in the previous section named both of its own promises rather than relying on the first half of the pair to have filled them in.

```console runnable
$ psql -w -X -d learner -q -c "drop operator <# (op_v, op_v)" -c "drop operator #> (op_v, op_v)"
```

## A table to measure with

```console runnable
$ psql -w -X -d learner -q -c "create table op_rel (id int, v op_v) with (autovacuum_enabled = false)" -c "insert into op_rel select g, ((g % 7) + 1 || '.' || (g % 13) || '.' || (g % 3))::op_v from generate_series(1, 2000) g" -c "analyze op_rel"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*), count(distinct v::text), min(v::text), max(v::text) from op_rel"
2000|273|1.0.0|7.9.2
```

Two thousand rows and two hundred and seventy three distinct versions, with the minimum and maximum taken over the text form because there is still no way to take them over the type.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from op_rel where v = '3.5.1'"
7
```

## The negator, at work

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select * from op_rel where not (v = '3.5.1')"
           QUERY PLAN           
--------------------------------
 Seq Scan on op_rel
   Filter: (v <> '3.5.1'::op_v)
(2 rows)
```

The condition in the plan is not the condition in the query. The server saw a negation over an operator, looked up that operator's negator, and replaced the pair with it.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select * from op_rel where not (v < '3.5.1')"
           QUERY PLAN           
--------------------------------
 Seq Scan on op_rel
   Filter: (v >= '3.5.1'::op_v)
(2 rows)
```

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select * from op_rel where not (v >= '3.5.1')"
          QUERY PLAN           
-------------------------------
 Seq Scan on op_rel
   Filter: (v < '3.5.1'::op_v)
(2 rows)
```

The same thing twice more, and in both directions. Not less became greater or equal, and not greater or equal became less.

That rewrite is worth more than it looks. A negation wrapped around a condition is opaque: the planner cannot push it into an index, cannot use it to estimate rows, and in a more complicated expression cannot combine it with anything. The same condition written as a single operator is none of those things. The negator is what turns one into the other, and it is one column.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from op_rel where not (v = '3.5.1')"
1993
```

## And the commutator, not at work

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select * from op_rel where '3.5.1' = v"
          QUERY PLAN           
-------------------------------
 Seq Scan on op_rel
   Filter: ('3.5.1'::op_v = v)
(2 rows)
```

Written with the constant on the left, and the plan has it on the left.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select * from op_rel where 500 = id"
      QUERY PLAN      
----------------------
 Seq Scan on op_rel
   Filter: (500 = id)
(2 rows)
```

The same query shape over the integer column, which has had a commutator since the server was built, and the plan has the constant on the left there too.

So the commutator is not used for a filter, for our type or for anybody's. What it is used for is index matching: an index can only be scanned with the indexed column on the left of the operator, so a condition written the other way round has to be commuted before it can be matched against one, and that is the only place the column is read. This lesson has no index on the type and cannot have one until the lesson on operator classes, which is where the commutator earns its keep.

The honest reading is that two of the promises in the row pay off now and two of them pay off later.

## How many rows the planner thinks it will get

```console runnable
$ psql -w -X -d learner -tAc "select oprname, oprrest::regproc::text, oprjoin::regproc::text from pg_operator where oprleft = 'op_v'::regtype order by oprname"
<|-|-
<=|-|-
<>|-|-
=|-|-
>|-|-
>=|-|-
```

Both estimator columns are empty on all six operators, which is the default and has consequences.

```console runnable
$ psql -w -X -d learner -c "explain select * from op_rel where v = '3.5.1'"
                         QUERY PLAN                         
------------------------------------------------------------
 Seq Scan on op_rel  (cost=0.00..531.00 rows=1000 width=16)
   Filter: (v = '3.5.1'::op_v)
(2 rows)
```

```console runnable
$ psql -w -X -d learner -c "explain select * from op_rel where v < '3.5.1'"
                         QUERY PLAN                         
------------------------------------------------------------
 Seq Scan on op_rel  (cost=0.00..531.00 rows=1000 width=16)
   Filter: (v < '3.5.1'::op_v)
(2 rows)
```

A thousand rows out of two thousand, for an equality that matches seven, and the same thousand for an inequality. That is not a bad estimate, it is no estimate: with no restriction estimator the planner assumes half the rows pass, which is what it does for any condition it knows nothing about.

```console runnable
$ psql -w -X -d learner -c "alter operator = (op_v, op_v) set (restrict = eqsel, join = eqjoinsel)"
ALTER OPERATOR
```

```console runnable
$ psql -w -X -d learner -c "explain select * from op_rel where v = '3.5.1'"
                        QUERY PLAN                        
----------------------------------------------------------
 Seq Scan on op_rel  (cost=0.00..531.00 rows=10 width=16)
   Filter: (v = '3.5.1'::op_v)
(2 rows)
```

Ten rows. The estimator the server uses for its own equality operators is now the estimator for ours, and it is doing what it can: with no statistics about the column's values it falls back to a fixed guess of half a percent, which for two thousand rows is ten.

That is a twentieth of the truth rather than two hundred times it, and it is enough to change a join order. The function was already written and already correct, and all that was needed was a row saying our equality behaves like an equality.

```console runnable
$ psql -w -X -d learner -q -c "alter operator < (op_v, op_v) set (restrict = scalarltsel, join = scalarltjoinsel)"
```

```console runnable
$ psql -w -X -d learner -c "explain select * from op_rel where v < '3.5.1'"
                         QUERY PLAN                         
------------------------------------------------------------
 Seq Scan on op_rel  (cost=0.00..531.00 rows=1000 width=16)
   Filter: (v < '3.5.1'::op_v)
(2 rows)
```

And that one changed nothing. The estimator for an ordinary less than needs a histogram of the column's values to work out what fraction falls below a bound, and to find the histogram it has to know how this operator orders values, which means finding it in an operator family. There is no family, so it gives up and returns the same half it started with.

```console runnable
$ psql -w -X -d learner -tAc "select attname, null_frac, avg_width, n_distinct, most_common_vals is null as no_mcv, histogram_bounds is null as no_hist from pg_stats where tablename = 'op_rel' order by attname"
id|0|4|-1|t|f
v|0|12|0|t|t
```

Which is the other half of the same fact. The statistics collector gathered the null fraction and the average width for our column and nothing else: no distinct count, no common values, no histogram. For the integer column beside it there is a distinct count and a histogram.

Collecting those needs a way to compare values, and the collector does not look for an operator named less than; it looks for an operator class. So the estimator and the statistics are both waiting on the same thing, and the lesson after next is where it arrives.

## Two things that cannot be changed after the fact

```console runnable
$ psql -w -X -d learner -c "alter operator = (op_v, op_v) set (negator = <)"
ERROR:  operator attribute "negator" cannot be changed if it has already been set
```

```console runnable
$ psql -w -X -d learner -c "alter operator <= (op_v, op_v) set (commutator = <#)"
ERROR:  operator does not exist: op_v <# op_v
```

The first refusal is the rule: a promise that has already been made cannot be unmade, because the server cannot know what has been planned or cached on the strength of it. An unset one may be set, which is why this statement exists at all.

The second is just a missing operator. A commutator has to exist, or be created as a shell by this statement's own reference, and that pair was dropped two sections ago.

## One flag that is checked and one that is not

```console runnable
$ psql -w -X -d learner -tAc "select oprcanmerge, oprcanhash from pg_operator where oprname = '=' and oprleft = 'op_v'::regtype"
f|f
```

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(*) from op_rel a join op_rel b on a.v = b.v"
               QUERY PLAN               
----------------------------------------
 Aggregate
   ->  Nested Loop
         Join Filter: (a.v = b.v)
         ->  Seq Scan on op_rel a
         ->  Materialize
               ->  Seq Scan on op_rel b
(6 rows)
```

Both join flags are false and the join is a nested loop with the condition as a filter, which means two thousand rows against two thousand rows and the function called four million times.

```console runnable
$ psql -w -X -d learner -q -c "drop operator = (op_v, op_v)" -c "create operator = (leftarg = op_v, rightarg = op_v, function = op_eq, commutator = =, negator = <>, merges, hashes)"
```

```console runnable
$ psql -w -X -d learner -tAc "select oprcanmerge, oprcanhash from pg_operator where oprname = '=' and oprleft = 'op_v'::regtype"
t|t
```

Both promises made.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(*) from op_rel a join op_rel b on a.v = b.v" 2>&1 | sed -E "s/hash operator [0-9]+/hash operator <the operator>/"
ERROR:  could not find hash function for hash operator <the operator>
```

That is the sharpest edge in the lesson. Declaring that the operator can be the condition of a hash join is a promise that there is a hash function for the type, and the planner believed it, chose a hash join, and then found there is nothing to hash with.

```console runnable
$ psql -w -X -d learner -c "set enable_hashjoin = off" -c "explain (costs off) select count(*) from op_rel a join op_rel b on a.v = b.v"
SET
               QUERY PLAN               
----------------------------------------
 Aggregate
   ->  Nested Loop
         Join Filter: (a.v = b.v)
         ->  Seq Scan on op_rel a
         ->  Materialize
               ->  Seq Scan on op_rel b
(6 rows)
```

With hash joins turned off the same query runs, which proves the failure was the plan rather than the data.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_amop where amopopr = (select oid from pg_operator where oprname = '=' and oprleft = 'op_v'::regtype)"
0
```

No row anywhere says this operator belongs to any access method's family. The merge flag was harmless because the planner checks the families before choosing a merge join and found nothing, so it quietly did not. The hash flag was not harmless because that path trusts the flag.

The rule that falls out is worth keeping: a flag that promises something about an operator class is only safe once the class exists. Both of these are declarations about the future, and the previous lesson's module said getting a merge or hash declaration wrong gives wrong answers rather than an error. Here it gave an error, which is the lucky case, and the modules in [[the-supplied-modules]] that ship operator classes are the ones that got all of this right.

```console runnable
$ psql -w -X -d learner -q -c "drop operator = (op_v, op_v)" -c "create operator = (leftarg = op_v, rightarg = op_v, function = op_eq, commutator = =, negator = <>, restrict = eqsel, join = eqjoinsel)"
```

## Four things six operators do not buy

```console runnable
$ psql -w -X -d learner -c "select * from op_rel order by v limit 1"
ERROR:  could not identify an ordering operator for type op_v
LINE 1: select * from op_rel order by v limit 1
                                      ^
HINT:  Use an explicit ordering operator or modify the query.
```

```console runnable
$ psql -w -X -d learner -c "create index on op_rel (v)"
ERROR:  data type op_v has no default operator class for access method "btree"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

```console runnable
$ psql -w -X -d learner -c "select max(v) from op_rel"
ERROR:  function max(op_v) does not exist
LINE 1: select max(v) from op_rel
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

```console runnable
$ psql -w -X -d learner -c "select distinct v from op_rel limit 1"
ERROR:  could not identify an equality operator for type op_v
LINE 1: select distinct v from op_rel limit 1
                        ^
```

```console runnable
$ psql -w -X -d learner -c "select v from op_rel group by v limit 1"
ERROR:  could not identify an equality operator for type op_v
LINE 1: select v from op_rel group by v limit 1
                                      ^
```

Five refusals, and the first thing to notice is that two of them changed since the lesson before this one. The equality refusals used to say there is no operator. Now they say the server could not identify an equality operator, which is a different complaint about the same gap: there is an operator named equals over this type and the server will not use it for this.

The reason is the same reason the histogram was missing. An ordering for a sort, an equality for a grouping, an aggregate's comparison and an index all reach for an operator class rather than for an operator. A class is a statement that these particular operators, in these particular roles, implement a particular kind of comparison for one of the methods [[access-method-interfaces]] goes through, and it is the thing that turns a row in the operator table into something the executor can use for anything beyond evaluating a condition.

So the operators are not useless, which the measurements above prove. They are exactly as useful as a function with better spelling plus two rewrites the planner can do. Everything structural is still waiting.

## A function in SQL disappears

```console runnable
$ psql -w -X -d learner -c 'create function op_same_major(op_v, op_v) returns boolean language sql immutable strict return op_major($1) = op_major($2)'
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "create operator ~= (leftarg = op_v, rightarg = op_v, function = op_same_major, commutator = ~=)"
CREATE OPERATOR
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from op_rel where v ~= '3.0.0'"
286
```

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select * from op_rel where v ~= '3.0.0'"
         QUERY PLAN          
-----------------------------
 Seq Scan on op_rel
   Filter: (op_major(v) = 3)
(2 rows)
```

The operator is not in the plan. The function it named is not in the plan either. What is in the plan is the body of that function with the arguments substituted, because a function in the SQL language whose body is a single expression is inlined by the planner, and inlining an operator's implementation removes the operator.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select * from op_rel where v = '3.5.1'"
          QUERY PLAN           
-------------------------------
 Seq Scan on op_rel
   Filter: (v = '3.5.1'::op_v)
(2 rows)
```

Which the operator beside it does not do, because its implementation is in plpgsql and plpgsql is never inlined.

```console runnable
$ psql -w -X -d learner -tAc "select proname, lanname, prosrc = '' as empty_source from pg_proc p join pg_language l on l.oid = p.prolang where proname in ('op_same_major','op_eq','op_cmp') order by proname"
op_cmp|c|f
op_eq|plpgsql|f
op_same_major|sql|t
```

Three implementations, three languages, and the SQL one has an empty source column because a standard body is stored parsed rather than as text.

Inlining is usually what you want: the body is cheaper evaluated directly than through a function call, and the planner can see into it, which is why the plan above shows a condition over a function of the column that an expression index could answer. What it costs is that the operator's own promises are no longer consulted, because by the time the planner is estimating rows there is no operator left. That includes both estimators and both join flags.

So the choice is real and it goes both ways. An operator whose implementation should be inlined is written in SQL. An operator that needs its own selectivity estimate, or that will be in an operator class, is not.

## An operator with one argument

```console runnable
$ psql -w -X -d learner -c "create operator # (rightarg = op_v, function = op_major)"
CREATE OPERATOR
```

```console runnable
$ psql -w -X -d learner -tAc "select oprname, oprleft::regtype::text, oprright::regtype, oprresult::regtype, oprkind from pg_operator where oprname = '#' and oprright = 'op_v'::regtype"
#|-|op_v|integer|l
```

The kind is l rather than b and the left argument is empty, which is a prefix operator: it goes in front of its one operand. The result is an integer rather than a boolean, which is fine, because nothing says an operator has to be a condition.

```console runnable
$ psql -w -X -d learner -tAc "select # '7.1.1'::op_v, # '10.2.3'::op_v"
7|10
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from op_rel where # v = 3"
286
```

A prefix operator reads reasonably when the thing it does is a projection rather than a test, and the server has several of its own. What it does not have any more is the other kind: an operator that goes after its operand was removed, so the only two kinds left are the one with an argument on each side and this one.

## What a name may be

```console runnable
$ psql -w -X -d learner -c "create operator abc (leftarg = op_v, rightarg = op_v, function = op_lt)"
ERROR:  syntax error at or near "("
LINE 1: create operator abc (leftarg = op_v, rightarg = op_v, functi...
                            ^
```

Letters are not operator characters, and the refusal is a syntax error rather than a complaint about the name, because the grammar for this statement expects an operator token in that position and did not get one.

```console runnable
$ psql -w -X -d learner -c "create operator <- (leftarg = op_v, rightarg = op_v, function = op_lt)"
ERROR:  syntax error at or near "-"
LINE 1: create operator <- (leftarg = op_v, rightarg = op_v, functio...
                         ^
```

That one looks like it should work and does not. The rule it breaks is that a name of more than one character may not end in a minus sign unless it also contains one of a handful of other characters, and the reason is the comment: two minus signs begin a comment, so allowing an arbitrary name to end in one would make the lexer ambiguous.

```console runnable
$ psql -w -X -d learner -c "select '1.0.0'::op_v <- '2.0.0'::op_v"
ERROR:  operator does not exist: - op_v
LINE 1: select '1.0.0'::op_v <- '2.0.0'::op_v
                              ^
HINT:  No operator matches the given name and argument type. You might need to add an explicit type cast.
```

And here is the ambiguity, shown directly. The name was never created, but the query did not fail to find it; it failed to find something else entirely, because the lexer split the two characters into a less than and a prefix minus, and then went looking for a prefix minus over our type.

That is the whole reason for the restriction. A name the lexer cannot read back is worse than a name it refuses.

```console runnable
$ psql -w -X -d learner -c "create operator <&> (leftarg = op_v, rightarg = op_v, function = op_lt)"
CREATE OPERATOR
```

```console runnable
$ psql -w -X -d learner -tAc "select '1.0.0'::op_v <&> '2.0.0'::op_v"
t
```

An ampersand in the middle makes it legal, and once the row exists the lexer finds it, because the rule is about the characters rather than about a list of names.

## A name that is already taken

```console runnable
$ psql -w -X -d learner -tAc "select oprname, oprleft::regtype, oprright::regtype, oprcode::regproc from pg_operator where oprname = '~~' order by oprleft::regtype::text"
~~|bytea|bytea|bytealike
~~|character|text|bpcharlike
~~|name|text|namelike
~~|text|text|textlike
```

Four operators with that name, all of them the server's own, all of them a pattern match over a string type. It is the spelling of the like comparison.

```console runnable
$ psql -w -X -d learner -q -c 'create function op_near(op_v, op_v) returns boolean language plpgsql immutable strict as $b$ begin return op_major($1) = op_major($2); end $b$' -c "create operator ~~ (leftarg = op_v, rightarg = op_v, function = op_near, commutator = ~~)"
```

```console runnable
$ psql -w -X -d learner -tAc "select oprname, oprleft::regtype, oprright::regtype, oprcode::regproc from pg_operator where oprname = '~~' order by oprleft::regtype::text"
~~|bytea|bytea|bytealike
~~|character|text|bpcharlike
~~|name|text|namelike
~~|op_v|op_v|op_near
~~|text|text|textlike
```

Five now, and ours is the only one over our type. Nothing refused it: the name is a column with no uniqueness constraint on it and overloading is the normal state of affairs.

```console runnable
$ psql -w -X -d learner -c "select '1.2.3' ~~ '1.9.9'"
 ?column? 
----------
 f
(1 row)
```

```console runnable
$ psql -w -X -d learner -tAc "select '1.2.3'::op_v ~~ '1.9.9'::op_v"
t
```

And this is the trap. Two string literals with no cast are of no type at all until the parser resolves them, and in resolving that condition it found the operator over text before anything else, so the comparison that ran was a pattern match and the answer is about pattern matching. With the casts, ours runs and the answer is about major versions.

Both of those are the parser working correctly. Picking a name the server already uses means every unqualified use is a search, and which candidate wins depends on the types of the arguments, which for a literal depends on what else is in the query.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_operator where oprname = '='"
64
```

```console runnable
$ psql -w -X -d learner -tAc "select '1.2.3'::op_v operator(public.=) '1.2.3'::op_v, op_eq('1.2.3','1.2.3')"
t|t
```

Sixty four operators named with an equals sign now, of which one is ours, and two spellings that bypass the search entirely. The qualified form names the schema, and calling the function directly names nothing else at all.

```console runnable
$ psql -w -X -d learner -c "\do+ public.="
                                         List of operators
 Schema | Name | Left arg type | Right arg type | Result type | Function | Leakproof? | Description 
--------+------+---------------+----------------+-------------+----------+------------+-------------
 public | =    | op_v          | op_v           | boolean     | op_eq    | no         | 
(1 row)
```

## Comments, and taking it apart

```console runnable
$ psql -w -X -d learner -c "comment on operator = (op_v, op_v) is 'two versions are the same'"
COMMENT
```

```console runnable
$ psql -w -X -d learner -tAc "select obj_description((select oid from pg_operator where oprname = '=' and oprleft = 'op_v'::regtype), 'pg_operator')"
two versions are the same
```

A comment on an operator is a row keyed by the operator's identifier, exactly as it was for a type.

```console runnable
$ psql -w -X -d learner -c "drop function op_eq(op_v, op_v)"
ERROR:  cannot drop function op_eq(op_v,op_v) because other objects depend on it
DETAIL:  operator =(op_v,op_v) depends on function op_eq(op_v,op_v)
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The function cannot go while the operator names it. That is a dependency row written when the operator was created, and it is the direction you would expect.

```console runnable
$ psql -w -X -d learner -c "drop operator = (op_v, op_v)"
DROP OPERATOR
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_proc where proname = 'op_eq'"
1
```

The other direction is not symmetric. Dropping the operator leaves the function, because the function did not depend on the operator and never knew about it. An operator is a layer over a function, and removing the layer leaves what was underneath.

```console runnable
$ psql -w -X -d learner -tAc "select obj_description((select oid from pg_operator where oprname = '<>' and oprleft = 'op_v'::regtype), 'pg_operator') is null"
t
```

The comment went with the operator, which is the usual rule for a description: it belongs to the object and does not outlive it. The row read here is a different operator's description, and it was never set.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_operator where oprleft = 'op_v'::regtype or oprright = 'op_v'::regtype"
9
```

```console runnable
$ psql -w -X -d learner -c "drop type op_v"
ERROR:  cannot drop type op_v because other objects depend on it
DETAIL:  function op_v_in(cstring) depends on type op_v
function op_v_out(op_v) depends on type op_v
function op_cmp(op_v,op_v) depends on type op_v
function op_major(op_v) depends on type op_v
function op_eq(op_v,op_v) depends on type op_v
function op_ne(op_v,op_v) depends on type op_v
operator <>(op_v,op_v) depends on function op_ne(op_v,op_v)
function op_lt(op_v,op_v) depends on type op_v
function op_le(op_v,op_v) depends on type op_v
function op_gt(op_v,op_v) depends on type op_v
function op_ge(op_v,op_v) depends on type op_v
operator >(op_v,op_v) depends on type op_v
operator >=(op_v,op_v) depends on type op_v
operator <(op_v,op_v) depends on type op_v
operator <=(op_v,op_v) depends on type op_v
column v of table op_rel depends on type op_v
function op_same_major(op_v,op_v) depends on type op_v
operator ~=(op_v,op_v) depends on type op_v
operator #(NONE,op_v) depends on type op_v
operator <&>(op_v,op_v) depends on type op_v
function op_near(op_v,op_v) depends on type op_v
operator ~~(op_v,op_v) depends on type op_v
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

Twenty two dependents, which is the whole of the lesson in one list: four conversion and accessor functions, six comparison functions, six comparison operators, the prefix one, the two odd ones, the inlined pair, and the column.

## The same question in MySQL

```console runnable
$ mysql learner -e "create operator = (leftarg = int, rightarg = int)"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'operator = (leftarg = int, rightarg = int)' at line 1
```

There is no statement, which by now is the expected answer. The type system is fixed in the grammar, the operator set is fixed in the grammar, and there is nothing to add a row to because there is no table.

```console runnable
$ mysql learner -e "select 1 <=> 1 as a, 1 <=> null as b, null <=> null as c; select count(*) as n from mysql.func"
a	b	c
1	0	1
n
0
```

What there is instead is a generous set of operators you did not write, including this one, which is an equality that treats two nulls as equal. It is a useful operator and it is useful because somebody compiled it in.

The empty function table is the only extension point in the neighbourhood, and the previous lesson established that it takes a compiled library with no signature checking and gives a function rather than an operator.

```console runnable
$ mysql learner -e "create table op_v (name varchar(10), v varchar(20)); insert into op_v values ('a','1.2.3'),('b','10.0.1'); select name, v from op_v order by v"
name	v
a	1.2.3
b	10.0.1
```

And the same ordering problem as every other engine, for the same reason, with no way to fix it short of storing the three numbers in three columns.

## And in SQLite

```console runnable
$ sqlite3 /var/tmp/op-lab/op.db "create operator x"
Error: in prepare, near "operator": syntax error
  create operator x
         ^--- error here
```

No statement there either.

```console runnable
$ sqlite3 /var/tmp/op-lab/op.db "select count(*) from pragma_collation_list"
5
```

```console runnable
$ sqlite3 /var/tmp/op-lab/op.db "select name from pragma_collation_list order by name"
BINARY
NOCASE
RTRIM
decimal
uint
```

What it has instead is five collations, and that is the nearest thing in the engine to an extensible comparison. A collation is one function taking two strings and saying which sorts first, registered by a program against its own connection, and every ordering and every comparison of text can be told to use one.

Three of those five are built in and two arrived with this build. It is a much smaller opening than an operator table, and it is in a different place: a collation changes how one type compares rather than adding a comparison between two types of your own.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_collation"
915
```

Which is the comparison worth making, because this server has nine hundred and fifteen of them and they are rows in a table. The collation is extensible in both engines. Only one of them puts the operators in a table as well.

## Clearing up

```console runnable
$ psql -w -X -d learner -c "drop table op_rel" -c "drop type op_v cascade"
DROP TABLE
NOTICE:  drop cascades to 21 other objects
DETAIL:  drop cascades to function op_v_in(cstring)
drop cascades to function op_v_out(op_v)
drop cascades to function op_cmp(op_v,op_v)
drop cascades to function op_major(op_v)
drop cascades to function op_eq(op_v,op_v)
drop cascades to function op_ne(op_v,op_v)
drop cascades to operator <>(op_v,op_v)
drop cascades to function op_lt(op_v,op_v)
drop cascades to function op_le(op_v,op_v)
drop cascades to function op_gt(op_v,op_v)
drop cascades to function op_ge(op_v,op_v)
drop cascades to operator >(op_v,op_v)
drop cascades to operator >=(op_v,op_v)
drop cascades to operator <(op_v,op_v)
drop cascades to operator <=(op_v,op_v)
drop cascades to function op_same_major(op_v,op_v)
drop cascades to operator ~=(op_v,op_v)
drop cascades to operator #(NONE,op_v)
drop cascades to operator <&>(op_v,op_v)
drop cascades to function op_near(op_v,op_v)
drop cascades to operator ~~(op_v,op_v)
DROP TYPE
```

The cascade lists everything the lesson built, and the order of the list is the dependency order.

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_operator where oprnamespace = 'public'::regnamespace), (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace), (select count(*) from pg_class where relnamespace = 'public'::regnamespace)"
0|0|0|0
```

```console runnable
$ mysql learner -e "drop table op_v; select count(*) as n from information_schema.tables where table_schema = 'learner'"
n
0
```

```console runnable
$ cd /var/tmp
```

```console runnable
$ rm -f /var/tmp/op-lab/semver.c /var/tmp/op-lab/semver.so /var/tmp/op-lab/op.db
```

```console runnable
$ rmdir /var/tmp/op-lab
```

```console runnable
$ /bin/ls -d /var/tmp/op-lab
ls: cannot access '/var/tmp/op-lab': No such file or directory
```

## What to remember

An operator is a row naming a function, plus a handful of columns of promises about that function, and nothing else. The function works the moment it is created; the operator is what makes the server use it for a condition.

Naming a commutator or a negator that does not exist yet creates a shell operator, which is a row with no code behind it and a refusal of its own.

Fill in both halves of a commutator and negator pair explicitly. Completing a shell without naming them leaves the pair inconsistent, and nothing refuses that.

The negator is what turns a negation around an operator into a single operator, which the planner can estimate and push down. That rewrite is visible in a plan.

The commutator is used for matching a condition against an index and not for a filter, so it does nothing until there is an operator class.

An operator with no restriction estimator is assumed to pass half the rows. Naming the server's own equality estimator is one statement and gets a real guess instead.

An estimator for an inequality needs a histogram, the statistics collector needs an operator class to build one, so a class is what the whole estimate chain is waiting on.

The merge flag is checked against the operator families before it is used, and the hash flag is believed, so declaring hashes with no hash class gives an error at plan time.

A function in the SQL language with a single expression body is inlined, which removes the operator from the plan along with both its estimators and both its flags.

An operator name is a run of characters from a fixed set, may not end in a plus or minus sign without one of the other characters, and may collide with one of the server's own, in which case an unqualified use is a search.
```quiz
id: q-ov-what
question: What is an operator, beyond the function it names?
options:
  - text: a catalog row giving the function a spelling plus a handful of columns of promises the planner reads
    correct: true
    explain: The function already worked before the operator existed; the row is what makes the server use it for a condition, and the promises are what it does with it.
  - text: a compiled entry point the parser dispatches to directly
    why: Nothing about an operator is compiled, and the implementation here was in plpgsql.
  - text: a function with a shorter name
    why: The commutator, the negator, the two estimators and the two join flags are all behaviour the function does not carry.
  - text: a kind of cast between two types
    why: A cast is a different catalog with a different purpose, and the operators in this lesson converted nothing.
```
```quiz
id: q-ov-shell
question: An operator is created naming a negator that does not exist. What happens?
options:
  - text: a shell operator is created for the negator, a row with no code and no result type, which refuses to be used
    correct: true
    explain: Operators come in pairs that point at each other and one of the pair has to be written first, so the server makes an incomplete row for the reference to point at.
  - text: the create statement is refused until the negator exists
    why: Then there would be no way to create either half of any pair.
  - text: the negator column is left empty and a notice is printed
    why: The row was there and pointing back, which the catalog read showed.
  - text: the operator is created and the negator reference is resolved by name at query time
    why: The column holds an identifier, not a name, which is why the row had to exist.
```
```quiz
id: q-ov-onesided
question: A shell is filled in by a create statement that does not name a commutator. What is the result?
options:
  - text: one half of the pair says its commutator is the other and the other says it has none, and nothing refuses that
    correct: true
    explain: The only symptom is a rewrite the planner could have done and did not, which is why both halves should name both promises.
  - text: the backlink the shell carried is kept, so the pair stays consistent
    why: The catalog read after the statement showed a zero where the link had been.
  - text: the statement is refused because the shell already declared a commutator
    why: It was accepted; this is a hole you can fall into rather than one the server guards.
  - text: the commutator is inferred from the argument types
    why: There is nothing to infer it from; two operators over the same two types need not be each other commutator.
```
```quiz
id: q-ov-negator
question: A query says not (v = x) and the plan shows v <> x. What did that?
options:
  - text: the planner read the negator column of the equality operator and replaced the negation with a single operator
    correct: true
    explain: A negation wrapped around a condition cannot be estimated or pushed into an index; the same condition as one operator can be both.
  - text: the parser normalised the expression before planning
    why: The parser keeps what was written; this is a planner rewrite driven by a catalog column.
  - text: the plpgsql function was rewritten to return the opposite
    why: The function is unchanged; a different operator with a different function was substituted.
  - text: the commutator was applied and then simplified
    why: The commutator swaps arguments, and the arguments in the plan are in the order they were written.
```
```quiz
id: q-ov-commutator
question: The plan for a condition with the constant on the left keeps it on the left, for a type you defined and for an integer. So what is the commutator for?
options:
  - text: matching a condition against an index, which needs the indexed column on the left, so it does nothing until there is an operator class
    correct: true
    explain: The integer case is the control, which proves the behaviour is not about the new type, and the column is only read on the index matching path.
  - text: nothing, and it can be left out
    why: It is read whenever an index could answer the condition, which is the next lesson but one.
  - text: deciding which argument the selectivity estimator looks at
    why: The estimator reads the clause as it stands and has no use for the commutator.
  - text: choosing which side of a join is hashed
    why: That decision is the planner comparing costs, and the hash side has nothing to do with this column.
```
```quiz
id: q-ov-selectivity
question: A new operator with no restriction estimator, used in a condition over a two thousand row table, is estimated at a thousand rows. Why?
options:
  - text: with no estimator the planner assumes half the rows pass, which is what it does for any condition it knows nothing about
    correct: true
    explain: Naming the server's own equality estimator replaced that with a real guess of half a percent, which was twenty times closer.
  - text: because the table has no statistics at all
    why: Analyze had run, and the integer column beside it had a distinct count and a histogram.
  - text: because the function is in plpgsql and the planner cannot see into it
    why: The estimate comes from the operator row, and attaching an estimator changed it without touching the function.
  - text: because half the rows really do match
    why: Seven rows matched, which is the point of the comparison.
```
```quiz
id: q-ov-histogram
question: Attaching the server's inequality estimator to a less than operator changed nothing. What is it waiting for?
options:
  - text: an operator class, because the estimator needs a histogram and the statistics collector needs a class to build one
    correct: true
    explain: The statistics for the column had a null fraction and an average width and nothing else, while the integer column beside it had a histogram.
  - text: a vacuum, because the statistics were stale
    why: Analyze had just run; the collector gathered what it could and what it could was two columns.
  - text: a commutator, because the estimator has to normalise the clause first
    why: The estimator reads the clause as given, and the equality estimator worked without one.
  - text: more rows, because two thousand is too few for a histogram
    why: The integer column in the same two thousand rows got a histogram.
```
```quiz
id: q-ov-hashes
question: Declaring hashes on an operator with no hash operator class gives an error at plan time, while declaring merges is harmless. Why the difference?
options:
  - text: the planner checks the operator families before choosing a merge join and trusts the flag before choosing a hash join
    correct: true
    explain: The merge path quietly found nothing and used a nested loop; the hash path believed the promise, chose the plan, and then had nothing to hash with.
  - text: a merge join does not need an operator class and a hash join does
    why: Both need one; only one of them checks before committing to the plan.
  - text: the merge flag is advisory and the hash flag is mandatory
    why: Both are declarations about the same kind of thing, and the difference is only in which path verifies.
  - text: hashes requires the function to be immutable and merges does not
    why: The function was immutable in both cases, and the error named a missing hash function for the type.
```
```quiz
id: q-ov-inline
question: An operator whose implementation is a single expression SQL function vanishes from the plan. What does that cost?
options:
  - text: the operator's own estimators and join flags are never consulted, because by planning time there is no operator left
    correct: true
    explain: What you gain is a condition the planner can see into, which an expression index could answer; what you lose is every promise the row carried.
  - text: nothing, because the inlined body is equivalent
    why: It is equivalent in what it computes and not in what the planner knows about it.
  - text: the function can no longer be called by name
    why: It can; inlining is a planner decision about one query, not a change to the function.
  - text: the operator cannot be dropped afterwards
    why: It drops normally, and dropping it leaves the function behind.
```

```task
id: p-ov-rows
title: "An operator as a row, and the shell that comes with it"
folder: /home/learner/lab/udo-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/udo-1
  rm -f /home/learner/lab/udo-1/before.txt /home/learner/lab/udo-1/operator.txt /home/learner/lab/udo-1/shell.txt /home/learner/lab/udo-1/four.txt
  cat > /home/learner/lab/udo-1/semver.c <<'SEMVER'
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
  The lab folder already holds `semver.c`, the source from the lesson before this one. Build it in a directory the server can read and define the type, then give it six comparison operators.

  1. `before.txt` -- the type row, every function in the schema with its language and symbol, three comparisons and one accessor reading, and the refusal an equality gets before there is an operator
  2. `operator.txt` -- an implementation in plpgsql and the operator built on it, then twelve columns of the row it made, the column count of the catalog it is in, and the operator answering twice
  3. `shell.txt` -- the two rows with which is a shell and what each points at, the refusal the shell gives, then the shell filled in, the two rows again, and the operator answering
  4. `four.txt` -- four more functions and four more operators, the six rows with their commutators and negators, three readings that prove the order is right, then a pair created one sided with the shell before and after it is filled in, the operator count, and the counts and the missing directory that prove nothing is left
hints:
  - 'The commutator of a less than is a greater than and the negator is a greater than or equal, and they are not the same operator.'
  - 'Naming an operator that does not exist yet creates a row with no code behind it.'
  - 'Completing a shell without naming its commutator leaves the pair with one link instead of two.'
  - 'Filter the shell pair query by the right argument type, because one of those two names is already a built in operator.'
solution: |
  cd /home/learner/lab/udo-1
  # SOLUTION
  cd /home/learner/lab/udo-1
  psql -w -X -q -d learner -c "drop type if exists ov_v cascade" > /dev/null 2>&1
  rm -rf /var/tmp/udo-lab-1
  mkdir -p /var/tmp/udo-lab-1
  chmod 755 /var/tmp/udo-lab-1
  cp semver.c /var/tmp/udo-lab-1/semver.c
  chmod 644 /var/tmp/udo-lab-1/semver.c
  cd /var/tmp/udo-lab-1
  gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c
  psql -w -X -q -d learner -c "create type ov_v" -c "create function ov_v_in(cstring) returns ov_v as '/var/tmp/udo-lab-1/semver', 'semver_in' language c immutable strict" -c "create function ov_v_out(ov_v) returns cstring as '/var/tmp/udo-lab-1/semver', 'semver_out' language c immutable strict" -c "create type ov_v (internallength = 12, input = ov_v_in, output = ov_v_out, alignment = int4, storage = plain)" -c "create function ov_cmp(ov_v, ov_v) returns int as '/var/tmp/udo-lab-1/semver', 'semver_cmp' language c immutable strict" -c "create function ov_major(ov_v) returns int as '/var/tmp/udo-lab-1/semver', 'semver_major' language c immutable strict" > /dev/null 2>&1
  cd /home/learner/lab/udo-1
  psql -w -X -d learner -tAc "select typname, typlen, typtype, typcategory from pg_type where typname = 'ov_v'" > before.txt 2>&1
  psql -w -X -d learner -tAc "select proname, lanname, prosrc from pg_proc p join pg_language l on l.oid = p.prolang where pronamespace = 'public'::regnamespace order by proname" >> before.txt 2>&1
  psql -w -X -d learner -tAc "select ov_cmp('1.2.3','1.10.0'), ov_cmp('2.0.0','2.0.0'), ov_cmp('10.0.0','9.9.9'), ov_major('7.1.1')" >> before.txt 2>&1
  psql -w -X -d learner -c "select '1.2.3'::ov_v = '1.2.3'::ov_v" >> before.txt 2>&1
  psql -w -X -q -d learner -c 'create function ov_eq(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) = 0; end $b$' > operator.txt 2>&1
  psql -w -X -d learner -c "create operator = (leftarg = ov_v, rightarg = ov_v, function = ov_eq, commutator = =, negator = <>)" >> operator.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprkind, oprcanmerge, oprcanhash, oprleft::regtype, oprright::regtype, oprresult::regtype, oprcom::regoper, oprnegate::regoper, oprcode::regproc, oprrest::regproc::text, oprjoin::regproc::text from pg_operator where oprname = '=' and oprleft = 'ov_v'::regtype" >> operator.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from information_schema.columns where table_name = 'pg_operator'" >> operator.txt 2>&1
  psql -w -X -d learner -tAc "select '1.2.3'::ov_v = '1.2.3'::ov_v, '1.2.3'::ov_v = '1.2.4'::ov_v" >> operator.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprcode = 0 as is_shell, oprresult::regtype::text, oprcom::regoper, oprnegate::regoper from pg_operator where oprleft = 'ov_v'::regtype order by oprname" > shell.txt 2>&1
  psql -w -X -d learner -c "select '1.2.3'::ov_v <> '1.2.4'::ov_v" >> shell.txt 2>&1
  psql -w -X -q -d learner -c 'create function ov_ne(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) <> 0; end $b$' -c "create operator <> (leftarg = ov_v, rightarg = ov_v, function = ov_ne, commutator = <>, negator = =)" >> shell.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprcode::regproc, oprcom::regoper, oprnegate::regoper from pg_operator where oprleft = 'ov_v'::regtype order by oprname" >> shell.txt 2>&1
  psql -w -X -d learner -tAc "select '1.2.3'::ov_v <> '1.2.4'::ov_v" >> shell.txt 2>&1
  psql -w -X -q -d learner -c 'create function ov_lt(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) < 0; end $b$' -c 'create function ov_le(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) <= 0; end $b$' -c 'create function ov_gt(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) > 0; end $b$' -c 'create function ov_ge(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) >= 0; end $b$' > four.txt 2>&1
  psql -w -X -q -d learner -c "create operator < (leftarg = ov_v, rightarg = ov_v, function = ov_lt, commutator = >, negator = >=)" -c "create operator > (leftarg = ov_v, rightarg = ov_v, function = ov_gt, commutator = <, negator = <=)" -c "create operator <= (leftarg = ov_v, rightarg = ov_v, function = ov_le, commutator = >=, negator = >)" -c "create operator >= (leftarg = ov_v, rightarg = ov_v, function = ov_ge, commutator = <=, negator = <)" >> four.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprcode::regproc, oprcom::regoper, oprnegate::regoper from pg_operator where oprleft = 'ov_v'::regtype order by oprname" >> four.txt 2>&1
  psql -w -X -d learner -tAc "select '1.0.0'::ov_v < '1.0.1'::ov_v, '2.0.0'::ov_v >= '10.0.0'::ov_v, '1.10.0'::ov_v > '1.9.0'::ov_v" >> four.txt 2>&1
  psql -w -X -q -d learner -c "create operator <# (leftarg = ov_v, rightarg = ov_v, function = ov_lt, commutator = #>)" >> four.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprcode = 0 as is_shell, oprcom::regoper from pg_operator where oprname in ('<#','#>') and oprright = 'ov_v'::regtype order by oprname" >> four.txt 2>&1
  psql -w -X -q -d learner -c "create operator #> (leftarg = ov_v, rightarg = ov_v, function = ov_gt)" >> four.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprcode = 0 as is_shell, oprcom::regoper from pg_operator where oprname in ('<#','#>') and oprright = 'ov_v'::regtype order by oprname" >> four.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_operator where oprleft = 'ov_v'::regtype or oprright = 'ov_v'::regtype" >> four.txt 2>&1
  psql -w -X -q -d learner -c "drop type ov_v cascade" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_operator where oprnamespace = 'public'::regnamespace), (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace)" >> four.txt 2>&1
  cd /var/tmp
  rm -f /var/tmp/udo-lab-1/semver.c /var/tmp/udo-lab-1/semver.so
  rmdir /var/tmp/udo-lab-1
  /bin/ls -d /var/tmp/udo-lab-1 >> /home/learner/lab/udo-1/four.txt 2>&1 || true
  cd /home/learner/lab/udo-1
checks:
  - name: "The type and the functions before any operator"
    run: cd /home/learner/lab/udo-1 && test -s before.txt && cat before.txt
    expect: |
      ov_v|12|b|U
      ov_cmp|c|semver_cmp
      ov_major|c|semver_major
      ov_v_in|c|semver_in
      ov_v_out|c|semver_out
      -1|0|1|7
      ERROR:  operator does not exist: ov_v = ov_v
      LINE 1: select '1.2.3'::ov_v = '1.2.3'::ov_v
                                   ^
      HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
  - name: "The operator as a row"
    run: cd /home/learner/lab/udo-1 && test -s operator.txt && cat operator.txt
    expect: |
      CREATE OPERATOR
      =|b|f|f|ov_v|ov_v|boolean|public.=|public.<>|ov_eq|-|-
      15
      t|f
  - name: "The shell and what fills it"
    run: cd /home/learner/lab/udo-1 && test -s shell.txt && cat shell.txt
    expect: |
      <>|t|-|0|public.=
      =|f|boolean|public.=|public.<>
      ERROR:  operator is only a shell: ov_v <> ov_v
      LINE 1: select '1.2.3'::ov_v <> '1.2.4'::ov_v
                                   ^
      <>|ov_ne|public.<>|public.=
      =|ov_eq|public.=|public.<>
      t
  - name: "Six operators and a one sided pair"
    run: cd /home/learner/lab/udo-1 && test -s four.txt && cat four.txt
    expect: |
      <|ov_lt|public.>|public.>=
      <=|ov_le|public.>=|public.>
      <>|ov_ne|public.<>|public.=
      =|ov_eq|public.=|public.<>
      >|ov_gt|public.<|public.<=
      >=|ov_ge|public.<=|public.<
      t|f|t
      #>|t|<#
      <#|f|public.#>
      #>|f|0
      <#|f|public.#>
      8
      0|0|0
      ls: cannot access '/var/tmp/udo-lab-1': No such file or directory
```

```task
id: p-ov-planner
title: "What the planner does with them"
folder: /home/learner/lab/udo-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/udo-2
  rm -f /home/learner/lab/udo-2/rewrite.txt /home/learner/lab/udo-2/rows.txt /home/learner/lab/udo-2/joins.txt /home/learner/lab/udo-2/refused.txt
  cat > /home/learner/lab/udo-2/semver.c <<'SEMVER'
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
  The lab folder already holds `semver.c`. Build it, define the type with four operators, and put two thousand rows in a table so the plans have something to estimate.

  1. `rewrite.txt` -- the four counts of the table, how many rows one version matches, then three plans for a negated condition and two for a condition with the constant on the left, one of them over the integer column
  2. `rows.txt` -- the estimator columns of every operator, two plans with their row estimates, the equality estimator attached and the plan again, the inequality estimator attached and that plan again, the statistics the collector gathered for both columns, and the refusal a second negator gives
  3. `joins.txt` -- the two join flags and the plan a join gets, then the same operator with both flags set, the flags again, the plan it now gets, the plan with hash joins turned off, and how many rows say this operator belongs to an operator family
  4. `refused.txt` -- the five things six operators still do not buy, then the four counts and the missing directory that prove nothing is left
hints:
  - 'A negation around an operator is rewritten using that operator negator, and the rewritten form is what the plan shows.'
  - 'An operator with no restriction estimator is assumed to let half the rows through.'
  - 'The inequality estimator needs a histogram, and the statistics the collector gathered will tell you whether there is one.'
  - 'One of the two join flags is checked against the operator families before it is used and the other is believed.'
solution: |
  cd /home/learner/lab/udo-2
  # SOLUTION
  cd /home/learner/lab/udo-2
  psql -w -X -q -d learner -c "drop table if exists ov_rel cascade" -c "drop type if exists ov_v cascade" > /dev/null 2>&1
  rm -rf /var/tmp/udo-lab-2
  mkdir -p /var/tmp/udo-lab-2
  chmod 755 /var/tmp/udo-lab-2
  cp semver.c /var/tmp/udo-lab-2/semver.c
  chmod 644 /var/tmp/udo-lab-2/semver.c
  cd /var/tmp/udo-lab-2
  gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c
  psql -w -X -q -d learner -c "create type ov_v" -c "create function ov_v_in(cstring) returns ov_v as '/var/tmp/udo-lab-2/semver', 'semver_in' language c immutable strict" -c "create function ov_v_out(ov_v) returns cstring as '/var/tmp/udo-lab-2/semver', 'semver_out' language c immutable strict" -c "create type ov_v (internallength = 12, input = ov_v_in, output = ov_v_out, alignment = int4, storage = plain)" -c "create function ov_cmp(ov_v, ov_v) returns int as '/var/tmp/udo-lab-2/semver', 'semver_cmp' language c immutable strict" -c "create function ov_major(ov_v) returns int as '/var/tmp/udo-lab-2/semver', 'semver_major' language c immutable strict" > /dev/null 2>&1
  psql -w -X -q -d learner -c 'create function ov_eq(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) = 0; end $b$' -c 'create function ov_ne(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) <> 0; end $b$' -c 'create function ov_lt(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) < 0; end $b$' -c 'create function ov_ge(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) >= 0; end $b$' > /dev/null 2>&1
  psql -w -X -q -d learner -c "create operator = (leftarg = ov_v, rightarg = ov_v, function = ov_eq, commutator = =, negator = <>)" -c "create operator <> (leftarg = ov_v, rightarg = ov_v, function = ov_ne, commutator = <>, negator = =)" -c "create operator < (leftarg = ov_v, rightarg = ov_v, function = ov_lt, negator = >=)" -c "create operator >= (leftarg = ov_v, rightarg = ov_v, function = ov_ge, negator = <)" > /dev/null 2>&1
  cd /home/learner/lab/udo-2
  psql -w -X -q -d learner -c "create table ov_rel (id int, v ov_v) with (autovacuum_enabled = false)" -c "insert into ov_rel select g, ((g % 7) + 1 || '.' || (g % 13) || '.' || (g % 3))::ov_v from generate_series(1, 2000) g" -c "analyze ov_rel" > rewrite.txt 2>&1
  psql -w -X -d learner -tAc "select count(*), count(distinct v::text), min(v::text), max(v::text) from ov_rel" >> rewrite.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from ov_rel where v = '3.5.1'" >> rewrite.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select * from ov_rel where not (v = '3.5.1')" >> rewrite.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select * from ov_rel where not (v < '3.5.1')" >> rewrite.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select * from ov_rel where not (v >= '3.5.1')" >> rewrite.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select * from ov_rel where '3.5.1' = v" >> rewrite.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select * from ov_rel where 500 = id" >> rewrite.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprrest::regproc::text, oprjoin::regproc::text from pg_operator where oprleft = 'ov_v'::regtype order by oprname" > rows.txt 2>&1
  psql -w -X -d learner -c "explain select * from ov_rel where v = '3.5.1'" >> rows.txt 2>&1
  psql -w -X -d learner -c "explain select * from ov_rel where v < '3.5.1'" >> rows.txt 2>&1
  psql -w -X -q -d learner -c "alter operator = (ov_v, ov_v) set (restrict = eqsel, join = eqjoinsel)" >> rows.txt 2>&1
  psql -w -X -d learner -c "explain select * from ov_rel where v = '3.5.1'" >> rows.txt 2>&1
  psql -w -X -q -d learner -c "alter operator < (ov_v, ov_v) set (restrict = scalarltsel, join = scalarltjoinsel)" >> rows.txt 2>&1
  psql -w -X -d learner -c "explain select * from ov_rel where v < '3.5.1'" >> rows.txt 2>&1
  psql -w -X -d learner -tAc "select attname, null_frac, avg_width, n_distinct, most_common_vals is null as no_mcv, histogram_bounds is null as no_hist from pg_stats where tablename = 'ov_rel' order by attname" >> rows.txt 2>&1
  psql -w -X -d learner -c "alter operator = (ov_v, ov_v) set (negator = <)" >> rows.txt 2>&1
  psql -w -X -d learner -tAc "select oprcanmerge, oprcanhash from pg_operator where oprname = '=' and oprleft = 'ov_v'::regtype" > joins.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select count(*) from ov_rel a join ov_rel b on a.v = b.v" >> joins.txt 2>&1
  psql -w -X -q -d learner -c "drop operator = (ov_v, ov_v)" -c "create operator = (leftarg = ov_v, rightarg = ov_v, function = ov_eq, commutator = =, negator = <>, merges, hashes)" >> joins.txt 2>&1
  psql -w -X -d learner -tAc "select oprcanmerge, oprcanhash from pg_operator where oprname = '=' and oprleft = 'ov_v'::regtype" >> joins.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select count(*) from ov_rel a join ov_rel b on a.v = b.v" 2>&1 | sed -E "s/hash operator [0-9]+/hash operator <the operator>/" >> joins.txt 2>&1
  psql -w -X -d learner -c "set enable_hashjoin = off" -c "explain (costs off) select count(*) from ov_rel a join ov_rel b on a.v = b.v" >> joins.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_amop where amopopr = (select oid from pg_operator where oprname = '=' and oprleft = 'ov_v'::regtype)" >> joins.txt 2>&1
  psql -w -X -d learner -c "select * from ov_rel order by v limit 1" > refused.txt 2>&1
  psql -w -X -d learner -c "create index on ov_rel (v)" >> refused.txt 2>&1
  psql -w -X -d learner -c "select max(v) from ov_rel" >> refused.txt 2>&1
  psql -w -X -d learner -c "select distinct v from ov_rel limit 1" >> refused.txt 2>&1
  psql -w -X -d learner -c "select v from ov_rel group by v limit 1" >> refused.txt 2>&1
  psql -w -X -q -d learner -c "drop table ov_rel" -c "drop type ov_v cascade" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_operator where oprnamespace = 'public'::regnamespace), (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace), (select count(*) from pg_class where relnamespace = 'public'::regnamespace)" >> refused.txt 2>&1
  cd /var/tmp
  rm -f /var/tmp/udo-lab-2/semver.c /var/tmp/udo-lab-2/semver.so
  rmdir /var/tmp/udo-lab-2
  /bin/ls -d /var/tmp/udo-lab-2 >> /home/learner/lab/udo-2/refused.txt 2>&1 || true
  cd /home/learner/lab/udo-2
checks:
  - name: "The negator and the commutator in a plan"
    run: cd /home/learner/lab/udo-2 && test -s rewrite.txt && cat rewrite.txt
    expect: |
      2000|273|1.0.0|7.9.2
      7
                 QUERY PLAN           
      --------------------------------
       Seq Scan on ov_rel
         Filter: (v <> '3.5.1'::ov_v)
      (2 rows)

                 QUERY PLAN           
      --------------------------------
       Seq Scan on ov_rel
         Filter: (v >= '3.5.1'::ov_v)
      (2 rows)

                QUERY PLAN           
      -------------------------------
       Seq Scan on ov_rel
         Filter: (v < '3.5.1'::ov_v)
      (2 rows)

                QUERY PLAN           
      -------------------------------
       Seq Scan on ov_rel
         Filter: ('3.5.1'::ov_v = v)
      (2 rows)

            QUERY PLAN      
      ----------------------
       Seq Scan on ov_rel
         Filter: (500 = id)
      (2 rows)
  - name: "How many rows the planner thinks it will get"
    run: cd /home/learner/lab/udo-2 && test -s rows.txt && cat rows.txt
    expect: |
      <|-|-
      <>|-|-
      =|-|-
      >=|-|-
                               QUERY PLAN                         
      ------------------------------------------------------------
       Seq Scan on ov_rel  (cost=0.00..531.00 rows=1000 width=16)
         Filter: (v = '3.5.1'::ov_v)
      (2 rows)

                               QUERY PLAN                         
      ------------------------------------------------------------
       Seq Scan on ov_rel  (cost=0.00..531.00 rows=1000 width=16)
         Filter: (v < '3.5.1'::ov_v)
      (2 rows)

                              QUERY PLAN                        
      ----------------------------------------------------------
       Seq Scan on ov_rel  (cost=0.00..531.00 rows=10 width=16)
         Filter: (v = '3.5.1'::ov_v)
      (2 rows)

                               QUERY PLAN                         
      ------------------------------------------------------------
       Seq Scan on ov_rel  (cost=0.00..531.00 rows=1000 width=16)
         Filter: (v < '3.5.1'::ov_v)
      (2 rows)

      id|0|4|-1|t|f
      v|0|12|0|t|t
      ERROR:  operator attribute "negator" cannot be changed if it has already been set
  - name: "One flag checked and one believed"
    run: cd /home/learner/lab/udo-2 && test -s joins.txt && cat joins.txt
    expect: |
      f|f
                     QUERY PLAN               
      ----------------------------------------
       Aggregate
         ->  Nested Loop
               Join Filter: (a.v = b.v)
               ->  Seq Scan on ov_rel a
               ->  Materialize
                     ->  Seq Scan on ov_rel b
      (6 rows)

      t|t
      ERROR:  could not find hash function for hash operator <the operator>
      SET
                     QUERY PLAN               
      ----------------------------------------
       Aggregate
         ->  Nested Loop
               Join Filter: (a.v = b.v)
               ->  Seq Scan on ov_rel a
               ->  Materialize
                     ->  Seq Scan on ov_rel b
      (6 rows)

      0
  - name: "And what is still refused"
    run: cd /home/learner/lab/udo-2 && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  could not identify an ordering operator for type ov_v
      LINE 1: select * from ov_rel order by v limit 1
                                            ^
      HINT:  Use an explicit ordering operator or modify the query.
      ERROR:  data type ov_v has no default operator class for access method "btree"
      HINT:  You must specify an operator class for the index or define a default operator class for the data type.
      ERROR:  function max(ov_v) does not exist
      LINE 1: select max(v) from ov_rel
                     ^
      HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
      ERROR:  could not identify an equality operator for type ov_v
      LINE 1: select distinct v from ov_rel limit 1
                              ^
      ERROR:  could not identify an equality operator for type ov_v
      LINE 1: select v from ov_rel group by v limit 1
                                            ^
      0|0|0|0
      ls: cannot access '/var/tmp/udo-lab-2': No such file or directory
```

```task
id: p-ov-names
title: "Inlining, names and the other engines"
folder: /home/learner/lab/udo-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/udo-3
  rm -f /home/learner/lab/udo-3/inline.txt /home/learner/lab/udo-3/names.txt /home/learner/lab/udo-3/taken.txt /home/learner/lab/udo-3/engines.txt
  cat > /home/learner/lab/udo-3/semver.c <<'SEMVER'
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
  The lab folder already holds `semver.c`. Build it, define the type with one equality operator, and put two thousand rows in a table.

  1. `inline.txt` -- an implementation in the SQL language and an operator over it, the rows it matches, the plan that operator gets and the plan the plpgsql one gets, and the three implementations with their language and whether the source column is empty
  2. `names.txt` -- a prefix operator with its row, two readings and a count through it, then a name made of letters, a name ending in a minus sign, what happens when that name is used anyway, and a legal name with its answer
  3. `taken.txt` -- the operators that already have the name you are about to use, yours added, both readings of a comparison with and without casts, the count of one overloaded name, two spellings that bypass the search, and the one line listing of your own operator
  4. `engines.txt` -- a comment on an operator and the description it wrote, the refusal dropping its function gives, the operator dropped and the function still there with the operator count, then the MySQL refusal and its null safe equality and function table count and a text ordering, the SQLite refusal and its collations, the collation count here, and the counts and the missing directory and the MySQL table count that prove nothing is left
hints:
  - 'A function in the SQL language with a single expression body is inlined, which takes the operator out of the plan with it.'
  - 'A prefix operator has no left argument, and its kind is not the one a two argument operator has.'
  - 'Two string literals with no cast are of no type until the parser resolves them, so the comparison that runs may not be yours.'
  - 'Dropping an operator leaves its function, because the dependency only runs one way.'
solution: |
  cd /home/learner/lab/udo-3
  # SOLUTION
  cd /home/learner/lab/udo-3
  psql -w -X -q -d learner -c "drop table if exists ov_rel cascade" -c "drop type if exists ov_v cascade" > /dev/null 2>&1
  mysql learner -e "drop table if exists ov_v" > /dev/null 2>&1
  rm -rf /var/tmp/udo-lab-3
  mkdir -p /var/tmp/udo-lab-3
  chmod 755 /var/tmp/udo-lab-3
  cp semver.c /var/tmp/udo-lab-3/semver.c
  chmod 644 /var/tmp/udo-lab-3/semver.c
  cd /var/tmp/udo-lab-3
  gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c
  psql -w -X -q -d learner -c "create type ov_v" -c "create function ov_v_in(cstring) returns ov_v as '/var/tmp/udo-lab-3/semver', 'semver_in' language c immutable strict" -c "create function ov_v_out(ov_v) returns cstring as '/var/tmp/udo-lab-3/semver', 'semver_out' language c immutable strict" -c "create type ov_v (internallength = 12, input = ov_v_in, output = ov_v_out, alignment = int4, storage = plain)" -c "create function ov_cmp(ov_v, ov_v) returns int as '/var/tmp/udo-lab-3/semver', 'semver_cmp' language c immutable strict" -c "create function ov_major(ov_v) returns int as '/var/tmp/udo-lab-3/semver', 'semver_major' language c immutable strict" > /dev/null 2>&1
  psql -w -X -q -d learner -c 'create function ov_eq(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) = 0; end $b$' -c 'create function ov_lt(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_cmp($1, $2) < 0; end $b$' -c "create operator = (leftarg = ov_v, rightarg = ov_v, function = ov_eq, commutator = =)" > /dev/null 2>&1
  cd /home/learner/lab/udo-3
  psql -w -X -q -d learner -c "create table ov_rel (id int, v ov_v) with (autovacuum_enabled = false)" -c "insert into ov_rel select g, ((g % 7) + 1 || '.' || (g % 13) || '.' || (g % 3))::ov_v from generate_series(1, 2000) g" -c "analyze ov_rel" > inline.txt 2>&1
  psql -w -X -d learner -c 'create function ov_same_major(ov_v, ov_v) returns boolean language sql immutable strict return ov_major($1) = ov_major($2)' >> inline.txt 2>&1
  psql -w -X -d learner -c "create operator ~= (leftarg = ov_v, rightarg = ov_v, function = ov_same_major, commutator = ~=)" >> inline.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from ov_rel where v ~= '3.0.0'" >> inline.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select * from ov_rel where v ~= '3.0.0'" >> inline.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select * from ov_rel where v = '3.5.1'" >> inline.txt 2>&1
  psql -w -X -d learner -tAc "select proname, lanname, prosrc = '' as empty_source from pg_proc p join pg_language l on l.oid = p.prolang where proname in ('ov_same_major','ov_eq','ov_cmp') order by proname" >> inline.txt 2>&1
  psql -w -X -d learner -c "create operator # (rightarg = ov_v, function = ov_major)" > names.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprleft::regtype::text, oprright::regtype, oprresult::regtype, oprkind from pg_operator where oprname = '#' and oprright = 'ov_v'::regtype" >> names.txt 2>&1
  psql -w -X -d learner -tAc "select # '7.1.1'::ov_v, # '10.2.3'::ov_v" >> names.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from ov_rel where # v = 3" >> names.txt 2>&1
  psql -w -X -d learner -c "create operator abc (leftarg = ov_v, rightarg = ov_v, function = ov_lt)" >> names.txt 2>&1
  psql -w -X -d learner -c "create operator <- (leftarg = ov_v, rightarg = ov_v, function = ov_lt)" >> names.txt 2>&1
  psql -w -X -d learner -c "select '1.0.0'::ov_v <- '2.0.0'::ov_v" >> names.txt 2>&1
  psql -w -X -q -d learner -c "create operator <&> (leftarg = ov_v, rightarg = ov_v, function = ov_lt)" >> names.txt 2>&1
  psql -w -X -d learner -tAc "select '1.0.0'::ov_v <&> '2.0.0'::ov_v" >> names.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprleft::regtype, oprright::regtype, oprcode::regproc from pg_operator where oprname = '~~' order by oprleft::regtype::text" > taken.txt 2>&1
  psql -w -X -q -d learner -c 'create function ov_near(ov_v, ov_v) returns boolean language plpgsql immutable strict as $b$ begin return ov_major($1) = ov_major($2); end $b$' -c "create operator ~~ (leftarg = ov_v, rightarg = ov_v, function = ov_near, commutator = ~~)" >> taken.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprleft::regtype, oprright::regtype, oprcode::regproc from pg_operator where oprname = '~~' order by oprleft::regtype::text" >> taken.txt 2>&1
  psql -w -X -d learner -c "select '1.2.3' ~~ '1.9.9'" >> taken.txt 2>&1
  psql -w -X -d learner -tAc "select '1.2.3'::ov_v ~~ '1.9.9'::ov_v" >> taken.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_operator where oprname = '='" >> taken.txt 2>&1
  psql -w -X -d learner -tAc "select '1.2.3'::ov_v operator(public.=) '1.2.3'::ov_v, ov_eq('1.2.3','1.2.3')" >> taken.txt 2>&1
  psql -w -X -d learner -c "\do+ public.=" >> taken.txt 2>&1
  psql -w -X -d learner -c "comment on operator = (ov_v, ov_v) is 'two versions are the same'" > engines.txt 2>&1
  psql -w -X -d learner -tAc "select obj_description((select oid from pg_operator where oprname = '=' and oprleft = 'ov_v'::regtype), 'pg_operator')" >> engines.txt 2>&1
  psql -w -X -d learner -c "drop function ov_eq(ov_v, ov_v)" >> engines.txt 2>&1
  psql -w -X -d learner -c "drop operator = (ov_v, ov_v)" >> engines.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_proc where proname = 'ov_eq'" >> engines.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_operator where oprleft = 'ov_v'::regtype or oprright = 'ov_v'::regtype" >> engines.txt 2>&1
  mysql learner -e "create operator = (leftarg = int, rightarg = int)" >> engines.txt 2>&1
  mysql learner -e "select 1 <=> 1 as a, 1 <=> null as b, null <=> null as c; select count(*) as n from mysql.func" >> engines.txt 2>&1
  mysql learner -e "create table ov_v (name varchar(10), v varchar(20)); insert into ov_v values ('a','1.2.3'),('b','10.0.1'); select name, v from ov_v order by v" >> engines.txt 2>&1
  sqlite3 /var/tmp/udo-lab-3/ov.db "create operator x" >> engines.txt 2>&1
  sqlite3 /var/tmp/udo-lab-3/ov.db "select count(*) from pragma_collation_list" >> engines.txt 2>&1
  sqlite3 /var/tmp/udo-lab-3/ov.db "select name from pragma_collation_list order by name" >> engines.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_collation" >> engines.txt 2>&1
  psql -w -X -q -d learner -c "drop table ov_rel" -c "drop type ov_v cascade" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_operator where oprnamespace = 'public'::regnamespace), (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace), (select count(*) from pg_class where relnamespace = 'public'::regnamespace)" >> engines.txt 2>&1
  mysql learner -e "drop table ov_v; select count(*) as n from information_schema.tables where table_schema = 'learner'" >> engines.txt 2>&1
  cd /var/tmp
  rm -f /var/tmp/udo-lab-3/semver.c /var/tmp/udo-lab-3/semver.so /var/tmp/udo-lab-3/ov.db
  rmdir /var/tmp/udo-lab-3
  /bin/ls -d /var/tmp/udo-lab-3 >> /home/learner/lab/udo-3/engines.txt 2>&1 || true
  cd /home/learner/lab/udo-3
checks:
  - name: "An implementation that disappears"
    run: cd /home/learner/lab/udo-3 && test -s inline.txt && cat inline.txt
    expect: |
      CREATE FUNCTION
      CREATE OPERATOR
      286
               QUERY PLAN          
      -----------------------------
       Seq Scan on ov_rel
         Filter: (ov_major(v) = 3)
      (2 rows)

                QUERY PLAN           
      -------------------------------
       Seq Scan on ov_rel
         Filter: (v = '3.5.1'::ov_v)
      (2 rows)

      ov_cmp|c|f
      ov_eq|plpgsql|f
      ov_same_major|sql|t
  - name: "A prefix operator and three names"
    run: cd /home/learner/lab/udo-3 && test -s names.txt && cat names.txt
    expect: |
      CREATE OPERATOR
      #|-|ov_v|integer|l
      7|10
      286
      ERROR:  syntax error at or near "("
      LINE 1: create operator abc (leftarg = ov_v, rightarg = ov_v, functi...
                                  ^
      ERROR:  syntax error at or near "-"
      LINE 1: create operator <- (leftarg = ov_v, rightarg = ov_v, functio...
                               ^
      ERROR:  operator does not exist: - ov_v
      LINE 1: select '1.0.0'::ov_v <- '2.0.0'::ov_v
                                    ^
      HINT:  No operator matches the given name and argument type. You might need to add an explicit type cast.
      t
  - name: "A name that was already taken"
    run: cd /home/learner/lab/udo-3 && test -s taken.txt && cat taken.txt
    expect: |
      ~~|bytea|bytea|bytealike
      ~~|character|text|bpcharlike
      ~~|name|text|namelike
      ~~|text|text|textlike
      ~~|bytea|bytea|bytealike
      ~~|character|text|bpcharlike
      ~~|name|text|namelike
      ~~|ov_v|ov_v|ov_near
      ~~|text|text|textlike
       ?column? 
      ----------
       f
      (1 row)

      t
      64
      t|t
                                               List of operators
       Schema | Name | Left arg type | Right arg type | Result type | Function | Leakproof? | Description 
      --------+------+---------------+----------------+-------------+----------+------------+-------------
       public | =    | ov_v          | ov_v           | boolean     | ov_eq    | no         | 
      (1 row)
  - name: "Taking it apart, and the other two engines"
    run: cd /home/learner/lab/udo-3 && test -s engines.txt && cat engines.txt
    expect: |
      COMMENT
      two versions are the same
      ERROR:  cannot drop function ov_eq(ov_v,ov_v) because other objects depend on it
      DETAIL:  operator =(ov_v,ov_v) depends on function ov_eq(ov_v,ov_v)
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      DROP OPERATOR
      1
      4
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'operator = (leftarg = int, rightarg = int)' at line 1
      a	b	c
      1	0	1
      n
      0
      name	v
      a	1.2.3
      b	10.0.1
      Error: in prepare, near "operator": syntax error
        create operator x
               ^--- error here
      5
      BINARY
      NOCASE
      RTRIM
      decimal
      uint
      915
      0|0|0|0
      n
      0
      ls: cannot access '/var/tmp/udo-lab-3': No such file or directory
```
