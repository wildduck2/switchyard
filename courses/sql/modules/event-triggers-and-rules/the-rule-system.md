---
id: the-rule-system
title: "The rule system"
summary: "Every view in the server is a rule, and this is what the rule stores, when the rewriter inlines it, and what it cannot do."
minutes: 40
objectives:
  - "Read the rule the catalogue stores for a view, and the query tree inside it"
  - "Say what the rewriter does to a query on a view, and when it cannot flatten one"
  - "Name the only rules a stock database ships, and what they are for"
  - "Say what cannot be done to a view's rule, and why"
  - "Say what the other two engines keep instead of a rule"
---

The server has a stage between the parser and the planner called the rewriter,
and the rule system is the only thing that stage does. Almost nobody writes a
rule by hand, and every single person who uses the server uses the rule system
constantly, because a view is a rule. Not a view implemented with a rule
underneath: a view is a relation with no storage plus one row in the rule
catalogue, and the whole of its behaviour comes from that row.

That is what this lesson reads. The next one writes a rule by hand and the one
after it argues about whether you should, so this one is about the rule you
already have, the stage that applies it, and the limits that follow from the
design.

The lab is the course database with one table of twenty rows and five views
over it, one of them over another view, plus a materialized view of the same
query for a contrast. Beside them are the course MySQL server and a SQLite
file, which do the same job for views with a choice of two algorithms and with
nothing at all respectively, and neither has a rule system to compare.

## Every view is a rule

The catalogue is `pg_rewrite`, and it is eight columns wide.

```console runnable
$ psql -w -d learner -tAc "select attname from pg_attribute where attrelid = 'pg_rewrite'::regclass and attnum > 0 order by attnum"
oid
rulename
ev_class
ev_type
ev_enabled
is_instead
ev_qual
ev_action
```

The name is the rule's own, the class is the relation it is attached to, the
type says which statement it fires for, the enabled column is the same four
state column the module on [[triggers]] read for a trigger, the instead flag
says whether the rule replaces the statement or adds to it, and the last two
hold the rule's condition and its body.

Here is the row for a plain view.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, ev_class::regclass as rel, ev_type, ev_enabled, is_instead, ev_qual from pg_rewrite where ev_class = 'rs_v1'::regclass"
_RETURN|rs_v1|1|O|t|<>
```

Everything about it is fixed by the fact that it is a view. The name is
`_RETURN`, which is the name the server gives the rule it creates for a view
and the name that makes it one. The type is 1, which is SELECT. The enabled
state is the ordinary one. The instead flag is true, because the rule replaces
the select rather than adding to it. And the condition is the empty tree, which
is what an unconditional rule has.

There is one such rule for every view in the database, and no view without one.

```console runnable
$ psql -w -d learner -tAc "select count(*) = (select count(*) from pg_class where relkind in ('v', 'm')) as one_rule_for_every_view from pg_rewrite where rulename = '_RETURN'"
t
```

The reading above counts materialized views as well, which is the subject of a
section further down. The other side of the same fact is the flag on the
relation itself.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select relname, relkind, relhasrules from pg_class where relname in ('rs_t1', 'rs_v1') order by relname"
rs_t1|r|f
rs_v1|v|t
```

The table has no rules and the view has one, which is the only difference
between the two rows that matters to the rewriter.

## What the rule stores

The body of the rule is not SQL.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pg_typeof(ev_action) as type, length(ev_action) > 1000 as long, substring(ev_action, 1, 42) as head from pg_rewrite where ev_class = 'rs_v1'::regclass"
pg_node_tree|t|({QUERY :commandType 1 :querySource 0 :can
```

The type is the server's own type for a serialized node tree, the value is over
a thousand characters long for a two column view over one table, and it begins
with the word QUERY and a command type. The rule body is the parse tree of the
view's query, written out in the server's internal notation, which is why the
rewriter can splice it into another query without parsing anything.

Nothing asks you to read that. There is a function that prints the rule back as
the statement that would create it.

```console runnable
$ psql -w -d learner -tAc "select pg_get_ruledef(oid) from pg_rewrite where ev_class = 'rs_v1'::regclass"
CREATE RULE "_RETURN" AS
    ON SELECT TO public.rs_v1 DO INSTEAD  SELECT id,
    name
   FROM rs_t1
  WHERE (qty > 50);
```

And another that prints just the query inside it, which is the one everybody
uses.

```console runnable
$ psql -w -d learner -tAc "select pg_get_viewdef('rs_v1', true)"
 SELECT id,
    name
   FROM rs_t1
  WHERE qty > 50;
```

The second function is the one a dump calls. Both of them reconstruct their
output from the tree rather than storing the text you typed, which is why the
spacing is the server's and the table name comes back qualified in the rule
definition and bare in the view definition.

## The two rules that are not views

A stock database contains exactly two rules that are not views, and they are
both on the same relation.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, ev_class::regclass as rel, ev_type, is_instead from pg_rewrite where rulename <> '_RETURN' order by 1"
pg_settings_n|pg_settings|2|t
pg_settings_u|pg_settings|2|f
```

The relation is the settings view, the type is 2 for UPDATE, and the two differ
in the instead flag: one of them replaces the update and one of them adds to
it. Together they are what makes an UPDATE against the settings view change a
setting. They are the only use of the rule system anybody ships, and they have
been there, unchanged, for longer than most of the features in this course.

The standard view for reading rules will not show you a view's rule at all.

```console runnable
$ psql -w -d learner -tAc "select count(*) as rs_v1_in_pg_rules from pg_rules where tablename = 'rs_v1'"
0
```

Its own definition says why.

```console runnable
$ psql -w -d learner -tAc "select definition from pg_views where viewname = 'pg_rules'"
 SELECT n.nspname AS schemaname,
    c.relname AS tablename,
    r.rulename,
    pg_get_ruledef(r.oid) AS definition
   FROM ((pg_rewrite r
     JOIN pg_class c ON ((c.oid = r.ev_class)))
     LEFT JOIN pg_namespace n ON ((n.oid = c.relnamespace)))
  WHERE (r.rulename <> '_RETURN'::name);
```

The last line throws away every rule named `_RETURN`, which is every view in
the database. So a query against the standard view answers the question what
rules has somebody written here, and the catalogue answers the question what
rules exist, and the two numbers are different by the number of views.

## The rewriter at work

Here is a query against the view, with the planner's output and the costs
turned off so the shape is all that is left.

```console runnable
$ psql -w -c "explain (costs off) select * from rs_v1"
      QUERY PLAN      
----------------------
 Seq Scan on rs_t1
   Filter: (qty > 50)
(2 rows)
```

There is no mention of the view anywhere in the plan. The rewriter replaced the
reference to the view with the view's own query tree before the planner ever
saw it, so the planner was handed a query about the table. This is the same
plan, line for line, as the query the view is made of.

```console runnable
$ psql -w -c "explain (costs off) select id, name from rs_t1 where qty > 50"
      QUERY PLAN      
----------------------
 Seq Scan on rs_t1
   Filter: (qty > 50)
(2 rows)
```

Ask for the verbose form and the output columns are the table's as well.

```console runnable
$ psql -w -c "explain (verbose, costs off) select * from rs_v1 where id < 10"
              QUERY PLAN               
---------------------------------------
 Bitmap Heap Scan on public.rs_t1
   Output: rs_t1.id, rs_t1.name
   Recheck Cond: (rs_t1.id < 10)
   Filter: (rs_t1.qty > 50)
   ->  Bitmap Index Scan on rs_t1_pkey
         Index Cond: (rs_t1.id < 10)
(6 rows)
```

So a view costs nothing at all at run time. It is not a layer the query passes
through: it is gone before the planning starts, and the module on
[[explain-and-the-planner]] has no node type for one because there is nothing
to have a node type for.

The same happens through two views. The text of the outer view names the inner
one.

```console runnable
$ psql -w -d learner -tAc "select pg_get_viewdef('rs_v2', true)"
 SELECT id
   FROM rs_v1
  WHERE id < 10;
```

The plan names neither.

```console runnable
$ psql -w -c "explain (costs off) select * from rs_v2"
              QUERY PLAN               
---------------------------------------
 Bitmap Heap Scan on rs_t1
   Recheck Cond: (id < 10)
   Filter: (qty > 50)
   ->  Bitmap Index Scan on rs_t1_pkey
         Index Cond: (id < 10)
(5 rows)
```

Both rules were applied, one after the other, until nothing but tables was
left. That is the loop the rewriter runs, and the reason a view over a view
over a view is a reasonable thing to build.

## When the view is not flattened

Flattening is not always allowed, and the planner says so in the shape of the
plan rather than in a message. Here is a view that groups.

```console runnable
$ psql -w -c "explain (costs off) select * from rs_v3 where total > 100"
            QUERY PLAN            
----------------------------------
 HashAggregate
   Group Key: rs_t1.name
   Filter: (sum(rs_t1.qty) > 100)
   ->  Seq Scan on rs_t1
(4 rows)
```

The condition the query put on the view's output column became a filter on the
aggregate, which is a HAVING clause in everything but spelling. Nothing was
pushed below the grouping, because a condition on a sum cannot be.

A view with a window function is the same story in a different node.

```console runnable
$ psql -w -c "explain (costs off) select * from rs_v4 where n < 3"
                          QUERY PLAN                          
--------------------------------------------------------------
 WindowAgg
   Window: w1 AS (ORDER BY rs_t1.id ROWS UNBOUNDED PRECEDING)
   Run Condition: (row_number() OVER w1 < 3)
   ->  Index Scan using rs_t1_pkey on rs_t1
(4 rows)
```

The run condition is the planner stopping the window early, which it may do
because the window function is ordered the way the condition wants. Again,
nothing was pushed under it.

And here is the case where the rewriter has to leave a boundary behind.

```console runnable
$ psql -w -d learner -tAc "select pg_get_viewdef('rs_v5', true)"
 SELECT id,
    name
   FROM rs_t1
  WHERE qty > 50
 LIMIT 5;
```

```console runnable
$ psql -w -c "explain (costs off) select * from rs_v5 where id < 10"
            QUERY PLAN            
----------------------------------
 Subquery Scan on rs_v5
   Filter: (rs_v5.id < 10)
   ->  Limit
         ->  Seq Scan on rs_t1
               Filter: (qty > 50)
(5 rows)
```

The subquery scan is the boundary. The view has a LIMIT, so the rows it
produces depend on which rows are read first, and pushing the outer condition
inside the limit would change which five rows the view returns. The planner has
no choice but to run the view's query as its own node and filter the result.
That is the one shape to recognise, because a filter above a subquery scan is a
condition that could not be used as an index condition.

## Writes are rewritten too

The rewriter is not only about SELECT. A simple view is automatically
updatable, which means an INSERT against it is rewritten into an INSERT against
the table.

```console runnable
$ psql -w -c "explain (costs off) insert into rs_v1 (id, name) values (99, 'x')"
   QUERY PLAN    
-----------------
 Insert on rs_t1
   ->  Result
(2 rows)
```

An UPDATE is rewritten too, and the view's own condition arrives as a filter,
so an update through a view cannot touch a row the view does not show.

```console runnable
$ psql -w -c "explain (costs off) update rs_v1 set name = 'y' where id = 6"
                 QUERY PLAN                 
--------------------------------------------
 Update on rs_t1
   ->  Index Scan using rs_t1_pkey on rs_t1
         Index Cond: (id = 6)
         Filter: (qty > 50)
(4 rows)
```

Not every view can be rewritten that way, and the server says so in a message
worth reading twice.

```console runnable
$ psql -w -c "update rs_v3 set total = 1" 2>&1; echo "exit $?"
ERROR:  cannot update view "rs_v3"
DETAIL:  Views containing GROUP BY are not automatically updatable.
HINT:  To enable updating the view, provide an INSTEAD OF UPDATE trigger or an unconditional ON UPDATE DO INSTEAD rule.
exit 1
```

The hint names the two ways out, a trigger and a rule, and the next two lessons
in this module are those two ways in that order. The module on [[views]] has
the full list of reasons a view is not automatically updatable.

## A view and a materialized view

A materialized view is the same query with the opposite decision about when to
run it, and the catalogue shows exactly where the two part company.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select relname, relkind, relfilenode = 0 as no_storage, coalesce(relam::regclass::text, 'none') as am from pg_class where relname in ('rs_v1', 'rs_m1') order by relname"
rs_m1|m|f|2
rs_v1|v|t|-
```

The view has no storage and no access method, because there is nothing to
store. The materialized view has both, because its rows are on disk.

What it also has, which almost nobody expects, is the same rule.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, ev_type, is_instead, ev_qual from pg_rewrite where ev_class = 'rs_m1'::regclass"
_RETURN|1|t|<>
```

Same name, same type, same instead flag, same empty condition. The definition
comes back from it the same way.

```console runnable
$ psql -w -d learner -tAc "select pg_get_viewdef('rs_m1', true)"
 SELECT id,
    qty
   FROM rs_t1
  WHERE qty > 100;
```

And it is never used.

```console runnable
$ psql -w -c "explain (costs off) select * from rs_m1"
    QUERY PLAN     
-------------------
 Seq Scan on rs_m1
(1 row)
```

The plan reads the materialized view's own storage. The rule is kept because
that is where the query lives, so that REFRESH has something to run and the
definition can be printed back, and the rewriter steps over it because the
relation has rows of its own. A view runs its query every time and is never
stale. A materialized view stores the answer and is stale until it is
refreshed. The rule is identical in both.

## What cannot be done to the rule

The rule is not yours to manage, and every door is closed in its own words.
Dropping it is refused because the view needs it.

```console runnable
$ psql -w -c "drop rule \"_RETURN\" on rs_v1" 2>&1; echo "exit $?"
ERROR:  cannot drop rule _RETURN on view rs_v1 because view rs_v1 requires it
HINT:  You can drop view rs_v1 instead.
exit 1
```

Disabling it is refused because the operation is not supported for views, which
is the server protecting you from a view that would return nothing at all.

```console runnable
$ psql -w -c "alter table rs_v1 disable rule \"_RETURN\"" 2>&1; echo "exit $?"
ERROR:  ALTER action DISABLE RULE cannot be performed on relation "rs_v1"
DETAIL:  This operation is not supported for views.
exit 1
```

A second SELECT rule on the same relation is refused in four blunt words.

```console runnable
$ psql -w -c "create rule rs_r1 as on select to rs_v1 do instead select id, name from rs_t1" 2>&1; echo "exit $?"
ERROR:  "rs_v1" is already a view
exit 1
```

And a SELECT rule on a table is refused outright.

```console runnable
$ psql -w -c "create rule rs_r1 as on select to rs_t2 do instead select id from rs_t1" 2>&1; echo "exit $?"
ERROR:  relation "rs_t2" cannot have ON SELECT rules
DETAIL:  This operation is not supported for tables.
exit 1
```

```console runnable
$ psql -w -d learner -tAc "select relkind from pg_class where relname = 'rs_t2'"
r
```

That last refusal is a change worth knowing about if you read older material.
There was a time when creating a `_RETURN` rule on a table was how you turned a
table into a view, and the server no longer allows it at all: the relation
stays a table.

Two more refusals come from the other end, where replacing a view is only
allowed if the column list is compatible. A column cannot be removed.

```console runnable
$ psql -w -c "create or replace view rs_v1 as select id from rs_t1 where qty > 50" 2>&1; echo "exit $?"
ERROR:  cannot drop columns from view
exit 1
```

And a column cannot be renamed by replacing the view, with a hint naming the
statement that does rename one.

```console runnable
$ psql -w -c "create or replace view rs_v1 as select name, id from rs_t1 where qty > 50" 2>&1; echo "exit $?"
ERROR:  cannot change name of view column "id" to "name"
HINT:  Use ALTER VIEW ... RENAME COLUMN ... to change name of view column instead.
exit 1
```

## What the rule depends on

A view is not a copy of a query, it is a reference to the objects the query
names, so the dependency system holds it in place.

```console runnable
$ psql -w -c "drop table rs_t1" 2>&1; echo "exit $?"
ERROR:  cannot drop table rs_t1 because other objects depend on it
DETAIL:  view rs_v1 depends on table rs_t1
view rs_v2 depends on view rs_v1
view rs_v3 depends on table rs_t1
view rs_v4 depends on table rs_t1
view rs_v5 depends on table rs_t1
materialized view rs_m1 depends on table rs_t1
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
exit 1
```

The detail lines are the whole lab in dependency order, including the view over
the view and the materialized view. The rows behind that are on the rule rather
than on the view.

```console runnable
$ psql -w -tA -F '|' -c "select refclassid::regclass as depends_on, deptype, count(*) as rows from pg_depend where objid = (select oid from pg_rewrite where ev_class = 'rs_v1'::regclass) group by 1, 2 order by 2"
pg_class|i|1
pg_class|n|3
```

One of them is the internal dependency that ties the rule to the view it
belongs to, which is what makes the rule impossible to drop on its own. The
other three are ordinary dependencies on the table and on the two columns the
query reads, which is what makes the table impossible to drop while the view
exists.

## Names under the view

Because the rule holds a tree rather than text, a column in it is a number
rather than a name. That has a consequence people meet by accident.

```console runnable
$ psql -w -q -c "alter table rs_t1 rename column name to label"
```

```console runnable
$ psql -w -d learner -tAc "select pg_get_viewdef('rs_v1', true)"
 SELECT id,
    label AS name
   FROM rs_t1
  WHERE qty > 50;
```

The view still works and still has its own column names.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from rs_v1 order by id limit 2"
6|n6
7|n7
```

```console runnable
$ psql -w -d learner -tAc "select attname from pg_attribute where attrelid = 'rs_v1'::regclass and attnum > 0 order by attnum"
id
name
```

The definition now reads label AS name: the base column is referred to by
number, so the rename followed it automatically, and the view's own output name
was stored separately and did not change. Nothing broke and nothing had to be
recreated.

```console runnable
$ psql -w -q -c "alter table rs_t1 rename column label to name"
```

Renaming the view's own column is the other direction, and it is the statement
the earlier hint named.

```console runnable
$ psql -w -c "alter view rs_v1 rename column name to label"
ALTER VIEW
```

```console runnable
$ psql -w -d learner -tAc "select pg_get_viewdef('rs_v1', true)"
 SELECT id,
    name AS label
   FROM rs_t1
  WHERE qty > 50;
```

```console runnable
$ psql -w -q -c "alter view rs_v1 rename column label to name"
```

## The options on a view

A view's options live where a table's options live, which is the relation row
rather than the rule.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select relname, coalesce(array_to_string(reloptions, ','), 'none') as options from pg_class where relname = 'rs_v1'"
rs_v1|none
```

```console runnable
$ psql -w -q -c "create or replace view rs_v1 with (security_barrier = true) as select id, name from rs_t1 where qty > 50"
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select relname, array_to_string(reloptions, ',') as options from pg_class where relname = 'rs_v1'"
rs_v1|security_barrier=true
```

The barrier option changes what the planner is allowed to do with a condition
from outside the view, which matters when the condition calls a function that
could leak the rows it sees, and the module on [[roles-and-security]] is where
that argument belongs. What matters here is that replacing the view to set the
option left the rule count alone.

```console runnable
$ psql -w -d learner -tAc "select count(*) as rules_on_rs_v1 from pg_rewrite where ev_class = 'rs_v1'::regclass"
1
```

Replacing a view edits its rule in place rather than creating a second one,
which is why the option is stored beside the view and not in the rule.

```console runnable
$ psql -w -q -c "create or replace view rs_v1 as select id, name from rs_t1 where qty > 50"
```

## The view that reads itself

The rule system has one more property worth knowing, and it is the kind of
thing you find out at the wrong moment. Make a view over the table.

```console runnable
$ psql -w -c "create or replace view rs_v6 as select id, name from rs_t1" 2>&1; echo "exit $?"
CREATE VIEW
exit 0
```

Now replace it with a view over itself.

```console runnable
$ psql -w -c "create or replace view rs_v6 as select id, name from rs_v6" 2>&1; echo "exit $?"
CREATE VIEW
exit 0
```

That was accepted. The definition is exactly what was asked for.

```console runnable
$ psql -w -d learner -tAc "select pg_get_viewdef('rs_v6', true)"
 SELECT id,
    name
   FROM rs_v6;
```

Reading it is not.

```console runnable
$ psql -w -c "select count(*) from rs_v6" 2>&1; echo "exit $?"
ERROR:  infinite recursion detected in rules for relation "rs_v6"
exit 1
```

The rewriter applied the rule, found a reference to the view in the result,
applied the rule again, and gave up at its limit. Even asking for the plan
fails, because the rewriter runs before the planner.

```console runnable
$ psql -w -c "explain (costs off) select * from rs_v6" 2>&1; echo "exit $?"
ERROR:  infinite recursion detected in rules for relation "rs_v6"
exit 1
```

There is no trick for recovering such a view, and there is nothing to recover:
drop it and create it again. The reason the creation was allowed is that
replacing a view checks the column list rather than the query, and a reference
to the view being replaced is a reference to a relation that exists.

Dropping the view takes its rule with it, which is the last thing to say about
the two being one object.

```console runnable
$ psql -w -d learner -tAc "select count(*) as rules_before from pg_rewrite where ev_class in ('rs_v1'::regclass, 'rs_v6'::regclass)"
2
```

```console runnable
$ psql -w -c "drop view rs_v6"
DROP VIEW
```

```console runnable
$ psql -w -d learner -tAc "select count(*) as rules_after from pg_rewrite where ev_class = 'rs_v1'::regclass"
1
```

## The same job in MySQL

MySQL has views and no rules, and it makes the choice the rewriter makes for
you into a clause you can write down.

```console runnable
$ mysql learner -e "create table rs_t1 (id int primary key, name varchar(20), qty int); insert into rs_t1 values (1, 'a', 10), (2, 'b', 100)"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "create view rs_v1 as select id, name from rs_t1 where qty > 50"; echo "exit $?"
exit 0
```

The standard view holds the same four answers Postgres keeps in different
places.

```console runnable
$ mysql learner -e "select table_name, check_option, is_updatable, security_type from information_schema.views where table_schema = 'learner' and table_name = 'rs_v1'"
TABLE_NAME	CHECK_OPTION	IS_UPDATABLE	SECURITY_TYPE
rs_v1	NONE	YES	DEFINER
```

The definition is stored rewritten, fully qualified and with every column
aliased to itself, which is the server's normalised form of what was typed.

```console runnable
$ mysql learner -e "select view_definition from information_schema.views where table_schema = 'learner' and table_name = 'rs_v1'"
VIEW_DEFINITION
select `learner`.`rs_t1`.`id` AS `id`,`learner`.`rs_t1`.`name` AS `name` from `learner`.`rs_t1` where (`learner`.`rs_t1`.`qty` > 50)
```

The statement that prints it back adds the clause that matters.

```console runnable
$ mysql learner -e "show create view rs_v1" | sed -E 's/DEFINER=[^ ]+ //'
View	Create View	character_set_client	collation_connection
rs_v1	CREATE ALGORITHM=UNDEFINED SQL SECURITY DEFINER VIEW `rs_v1` AS select `rs_t1`.`id` AS `id`,`rs_t1`.`name` AS `name` from `rs_t1` where (`rs_t1`.`qty` > 50)	latin1	latin1_swedish_ci
```

UNDEFINED is the server saying it will decide for itself, and what it decides
for a simple view is to merge it, which is a plan over the base table.

```console runnable
$ mysql learner -e "explain select * from rs_v1"
id	select_type	table	partitions	type	possible_keys	key	key_len	ref	rows	filtered	Extra
1	SIMPLE	rs_t1	NULL	ALL	NULL	NULL	NULL	NULL	2	50.00	Using where
```

Ask for the other algorithm and the view becomes a derived table.

```console runnable
$ mysql learner -e "create algorithm = temptable view rs_v2 as select id, name from rs_t1 where qty > 50"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "explain select * from rs_v2"
id	select_type	table	partitions	type	possible_keys	key	key_len	ref	rows	filtered	Extra
1	PRIMARY	<derived2>	NULL	ALL	NULL	NULL	NULL	NULL	2	100.00	NULL
2	DERIVED	rs_t1	NULL	ALL	NULL	NULL	NULL	NULL	2	50.00	Using where
```

The two rows are the view being run on its own and its result being scanned,
which is exactly the subquery scan Postgres produced for the view with a LIMIT,
asked for by name. A merge is the rewriter's flattening and a temporary table
is its boundary, and MySQL lets you choose per view while Postgres decides per
query from the shape of the view.

What it does not have is a definition that keeps the choice.

```console runnable
$ mysql learner -e "select table_name, substring(view_definition, 1, 30) as head from information_schema.views where table_schema = 'learner' order by table_name"
TABLE_NAME	head
rs_v1	select `learner`.`rs_t1`.`id` 
rs_v2	select `learner`.`rs_t1`.`id` 
```

Both definitions are the same text. The algorithm is not part of the query, it
is a property of the view, exactly as the barrier option is in Postgres.

And there is no rule system at all.

```console runnable
$ mysql learner -e "create rule rs_r1 as on select to rs_t1 do instead select 1" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'rule rs_r1 as on select to rs_t1 do instead select 1' at line 1
exit 1
```

```console runnable
$ mysql learner -e "drop view rs_v1, rs_v2; drop table rs_t1"; echo "exit $?"
exit 0
```

## And in SQLite

SQLite keeps the schema as the text of the statements that made it, so a view
is a row in that table and nothing else.

```console runnable
$ sqlite3 rs.db "create table rs_t1 (id integer primary key, name text, qty int)" "insert into rs_t1 values (1, 'a', 10), (2, 'b', 100)" "create view rs_v1 as select id, name from rs_t1 where qty > 50" "create view rs_v3 as select name, sum(qty) as total from rs_t1 group by name"
```

```console runnable
$ sqlite3 -table rs.db "select type, name from sqlite_master order by type, name"
+-------+-------+
| type  | name  |
+-------+-------+
| table | rs_t1 |
| view  | rs_v1 |
| view  | rs_v3 |
+-------+-------+
```

```console runnable
$ sqlite3 rs.db "select sql from sqlite_master where name = 'rs_v1'"
CREATE VIEW rs_v1 as select id, name from rs_t1 where qty > 50
```

The text is what was typed, down to the lower case keywords, which is the
opposite of both other engines.

The flattening happens anyway, because it is an optimizer transformation rather
than a rule system.

```console runnable
$ sqlite3 rs.db "explain query plan select * from rs_v1"
QUERY PLAN
`--SCAN rs_t1
```

Nothing in the plan mentions the view. And the boundary case is the same case,
reported in SQLite's own vocabulary.

```console runnable
$ sqlite3 rs.db "explain query plan select * from rs_v3 where total > 10"
QUERY PLAN
|--CO-ROUTINE rs_v3
|  |--SCAN rs_t1
|  `--USE TEMP B-TREE FOR GROUP BY
`--SCAN rs_v3
```

A co-routine is SQLite running the view's query as a separate program and
feeding its rows to the outer query one at a time, which is the same decision
as the subquery scan and the temporary table, under a third name.

There is no rule statement.

```console runnable
$ sqlite3 rs.db "create rule rs_r1 as on select to rs_t1 do instead select 1" 2>&1; echo "exit $?"
Error: in prepare, near "rule": syntax error
  create rule rs_r1 as on select to rs_t1 do instead select 1
         ^--- error here
exit 1
```

And a view is read only with nothing to make it otherwise, which is where the
next lesson starts.

```console runnable
$ sqlite3 rs.db "insert into rs_v1 values (9, 'z')" 2>&1; echo "exit $?"
Error: in prepare, cannot modify rs_v1 because it is a view
exit 1
```

```console runnable
$ psql -w -q -c "drop view rs_v1, rs_v2, rs_v3, rs_v4, rs_v5 cascade" -c "drop materialized view rs_m1" -c "drop table rs_t1, rs_t2 cascade" 2>/dev/null; psql -w -d learner -tAc "select count(*) as rs_left from pg_class where relname like 'rs#_%' escape '#'"
0
```

## What to remember

A view is a relation with no storage plus one row in the rule catalogue, named
`_RETURN`, of type SELECT, unconditional and INSTEAD. That row is the view.

The rule body is a serialized parse tree rather than SQL, which is why the
rewriter can splice it into another query without parsing, and why two
functions exist to print it back.

The rewriter replaces a reference to a view with the view's query before the
planner runs, so a view costs nothing and never appears in a plan. Two views
deep is two applications of the same loop.

A view that groups, or windows, or limits, cannot have an outer condition
pushed through it. The first two show up as a filter on the aggregate or a run
condition, and the third as a subquery scan with the filter above it.

Writes through a simple view are rewritten the same way, and the view's
condition becomes a filter so an update cannot reach a row the view does not
show.

A materialized view has the same rule and never uses it, because it has rows of
its own.

The rule cannot be dropped, cannot be disabled, cannot be joined by a second
SELECT rule, and cannot be created on a table at all.

The rule holds column numbers, so renaming a base column follows automatically
and the view keeps its own output names.

A view over itself is accepted at creation and fails at every read with an
infinite recursion message, including EXPLAIN. Drop it and start again.

The only rules a stock database ships are the two on the settings view that
make an UPDATE against it change a setting.

MySQL makes the same flatten or materialize choice an explicit clause per view,
and SQLite makes it in the optimizer with no rule system at all.

```quiz
id: rs-q1
question: What does a stock database store in pg_rewrite for a plain view created with CREATE VIEW?
options:
  - text: One row named _RETURN, of event type 1 for SELECT, with the instead flag true and an empty condition
    correct: true
    explain: That row is the view. The name _RETURN is the name the server gives the rule it builds for a view, the type is SELECT, the instead flag is true because the rule replaces the select rather than adding to it, and the condition is the empty tree because the rule is unconditional.
  - text: Nothing, because a view is stored in pg_class and pg_attribute only
    why: The relation row and the column rows exist too, but the query itself lives in the rule. Without the rule row there is nothing to read the view from.
  - text: One row per column the view selects
    why: The rule is one row holding the whole query tree. Column information is in pg_attribute, not in the rule catalogue.
  - text: Two rows, one for the select and one for the write path
    why: There is one rule, for SELECT. A view gets no rules for writes unless somebody writes them, which is the subject of the next lesson.
```

```quiz
id: rs-q2
question: A query against pg_rules returns no row for a view you just created. Why?
options:
  - text: Because the standard view throws away every rule named _RETURN
    correct: true
    explain: The last line of its own definition is a condition that the rule name is not _RETURN, which is every view in the database. So pg_rules answers the question what rules has somebody written here, and pg_rewrite answers the question what rules exist.
  - text: Because a view's rule is stored in a different catalogue
    why: It is in pg_rewrite with every other rule. The standard view filters it out rather than looking elsewhere.
  - text: Because the rule is created lazily on the first read of the view
    why: The rule is created with the view, inside the same statement. It is there before anything reads the view.
  - text: Because pg_rules only shows rules owned by the current role
    why: There is no such filter. The filter is on the rule name.
```

```quiz
id: rs-q3
question: Why does a plan for a query against a simple view never mention the view?
options:
  - text: Because the rewriter replaces the reference to the view with the view's query tree before the planner runs
    correct: true
    explain: The rewriter is a stage between the parser and the planner, and applying a view's rule is what it does. The planner is handed a query about the table, so the plan is the same plan the view's own query would produce.
  - text: Because the planner prints the base table for readability and plans the view separately
    why: There is nothing planned separately. The view is gone from the query tree by the time planning starts.
  - text: Because views are cached after their first execution
    why: Nothing about a view is cached. It is inlined every time the query is planned.
  - text: Because EXPLAIN without ANALYZE does not show every node
    why: The verbose form names the table too, with the table's own output columns. The view is not hidden, it is absent.
```

```quiz
id: rs-q4
question: A view selects five rows with LIMIT, and a query puts a condition on the view's id column. What does the plan look like?
options:
  - text: A subquery scan with the filter above it, over the view's own plan
    correct: true
    explain: Pushing the condition inside the limit would change which five rows the view returns, so the planner has no choice but to run the view's query as its own node and filter the result. A filter above a subquery scan is a condition that could not become an index condition.
  - text: An index scan on the base table with the condition as the index condition
    why: That is what happens when the condition can be pushed down. A LIMIT inside the view stops it.
  - text: A sequential scan on the base table with the condition as a filter
    why: Even a filter on the table would be wrong, because it would change which rows the limit keeps.
  - text: An error, because a view with LIMIT cannot be queried with a WHERE clause
    why: It can. The planner simply has to leave a boundary in the plan.
```

```quiz
id: rs-q5
question: What does a materialized view have in pg_rewrite?
options:
  - text: The same _RETURN rule a view has, which the planner never uses
    correct: true
    explain: The rule is where the query lives, so REFRESH has something to run and the definition can be printed back. The rewriter steps over it because the relation has rows of its own, which is why the plan reads the materialized view's storage.
  - text: No rule at all, because its rows are stored
    why: The rule is there. It is the only place the query is kept.
  - text: A rule of a different event type, for REFRESH
    why: There is no refresh event. The rule is an ordinary ON SELECT DO INSTEAD rule, identical to a view's.
  - text: A rule with the instead flag false, so the stored rows are read as well
    why: The flag is true, exactly as it is for a view. What makes the stored rows win is that the relation has storage, not the flag.
```

```quiz
id: rs-q6
question: What happens if you try to DROP RULE _RETURN on a view?
options:
  - text: It is refused, because the view requires the rule, with a hint saying you can drop the view instead
    correct: true
    explain: The rule and the view are one object with two faces. An internal dependency ties the rule to the view, so the rule cannot be dropped on its own, and the hint names the statement that removes both.
  - text: It succeeds and leaves a view that returns no rows
    why: That state is exactly what the refusal prevents. There is no way to reach it.
  - text: It succeeds and turns the view back into a table
    why: A view has no storage to become a table with. The drop does not happen at all.
  - text: It is refused because only a superuser may drop a rule
    why: Ownership is not the problem. The owner cannot drop it either.
```

```quiz
id: rs-q7
question: You run CREATE RULE "_RETURN" AS ON SELECT TO a table DO INSTEAD a query. What does the server do?
options:
  - text: Refuses it, saying the relation cannot have ON SELECT rules, and the relation stays a table
    correct: true
    explain: There was a time when this was how a table became a view, and the server no longer allows it at all. The detail line says the operation is not supported for tables, and the relkind is unchanged afterwards.
  - text: Converts the table into a view and discards its rows
    why: That is the old behaviour the server removed. It is refused now.
  - text: Accepts it and leaves the table with two ways to be read
    why: No ON SELECT rule may be created on a table, whatever its name.
  - text: Accepts it only if the table is empty
    why: The number of rows makes no difference. The refusal is about the kind of relation.
```

```quiz
id: rs-q8
question: A column the view reads is renamed on the base table. What happens to the view?
options:
  - text: Nothing breaks, and the definition shows the new base name aliased to the view's own column name, which did not change
    correct: true
    explain: The rule holds a parse tree in which a column is a number rather than a name, so the rename followed automatically. The view's output name was stored separately, so a client reading the view sees the same columns as before.
  - text: The view becomes invalid and must be recreated
    why: Nothing has to be recreated. The reference was never by name.
  - text: The view's own column is renamed too
    why: The view's output names are its own. Renaming one of them is a separate statement, ALTER VIEW RENAME COLUMN.
  - text: The rename is refused because the view depends on the column
    why: The dependency is on the column, not on its name, so a rename is allowed. A drop of the column is what the dependency refuses.
```

```quiz
id: rs-q9
question: CREATE OR REPLACE VIEW is used to make a view select from itself. What happens?
options:
  - text: The creation is accepted, and every later read fails with an infinite recursion message, including EXPLAIN
    correct: true
    explain: Replacing a view checks the column list rather than the query, and a reference to the view being replaced is a reference to a relation that exists. The rewriter then applies the rule, finds the view again in the result, and gives up at its limit. EXPLAIN fails too, because the rewriter runs before the planner.
  - text: The creation is refused, because a view may not reference itself
    why: Nothing checks for it. The statement reports success.
  - text: The creation is accepted and reads return no rows
    why: Reads do not return anything. They raise an error about recursion in the rules for the relation.
  - text: The creation is accepted and reads work, because the rewriter stops after one pass
    why: The rewriter loops until no rule applies, which never happens here.
```

```task
id: p-rs-rule
title: "The rule a view is"
folder: /home/learner/lab/rs-rule
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rs-rule
  rm -f /home/learner/lab/rs-rule/rule.txt /home/learner/lab/rs-rule/body.txt /home/learner/lab/rs-rule/matview.txt /home/learner/lab/rs-rule/shipped.txt
goal: |
  Read the rule the catalogue keeps for a view, the tree inside it, and the
  same rule on a materialized view that never uses it.

  1. `rule.txt` -- the rule row of one view with its name and event type and
     instead flag and condition, the count that says there is one such rule for
     every view in the database, and the rules flag on a table beside a view
  2. `body.txt` -- the type and a length test and the first characters of the
     rule body, and the two functions that print the rule and the query back
  3. `matview.txt` -- a view and a materialized view side by side with their
     storage and access method, the rule the materialized view has, and the plan
     that reads its own rows instead
  4. `shipped.txt` -- the only rules in the database that are not views, the
     count of the view in the standard rule view, and no relation left behind
hints:
  - 'The rule catalogue is pg_rewrite, and the rule belongs to the relation named in its class column.'
  - 'The body is a serialized node tree, so test its length rather than printing it, and take the first few characters with substring.'
  - 'A materialized view has storage, so compare relfilenode against zero and read the access method from relam.'
  - 'The standard rule view throws away every rule whose name is the one the server gives a view, which is why your count there is zero.'
solution: |
  cd /home/learner/lab/rs-rule
  rm -f rule.txt body.txt matview.txt shipped.txt
  psql -w -q -c "drop view if exists ra_v1 cascade" -c "drop materialized view if exists ra_m1" -c "drop table if exists ra_t1 cascade" 2>/dev/null
  psql -w -q -c "create table ra_t1 (id int primary key, name text, qty int)"
  psql -w -q -c "insert into ra_t1 select g, 'n' || g, g * 10 from generate_series(1, 10) g"
  psql -w -q -c "create view ra_v1 as select id, name from ra_t1 where qty > 50"
  psql -w -q -c "create materialized view ra_m1 as select id, name from ra_t1 where qty > 50"
  echo "the rule row:" > rule.txt
  psql -w -d learner -tA -F '|' -c "select rulename, ev_class::regclass as rel, ev_type, ev_enabled, is_instead, ev_qual from pg_rewrite where ev_class = 'ra_v1'::regclass" >> rule.txt
  echo "one rule for every view:" >> rule.txt
  psql -w -d learner -tAc "select count(*) = (select count(*) from pg_class where relkind in ('v', 'm')) as one_each from pg_rewrite where rulename = '_RETURN'" >> rule.txt
  echo "the flag on the relation:" >> rule.txt
  psql -w -d learner -tA -F '|' -c "select relname, relkind, relhasrules from pg_class where relname in ('ra_t1', 'ra_v1') order by relname" >> rule.txt
  echo "what the body is:" > body.txt
  psql -w -d learner -tA -F '|' -c "select pg_typeof(ev_action) as type, length(ev_action) > 1000 as long, substring(ev_action, 1, 42) as head from pg_rewrite where ev_class = 'ra_v1'::regclass" >> body.txt
  echo "the rule printed back:" >> body.txt
  psql -w -d learner -tAc "select pg_get_ruledef(oid) from pg_rewrite where ev_class = 'ra_v1'::regclass" >> body.txt
  echo "the query printed back:" >> body.txt
  psql -w -d learner -tAc "select pg_get_viewdef('ra_v1', true)" >> body.txt
  echo "the two relations:" > matview.txt
  psql -w -d learner -tA -F '|' -c "select relname, relkind, relfilenode = 0 as no_storage, coalesce(relam::regclass::text, 'none') as am from pg_class where relname in ('ra_v1', 'ra_m1') order by relname" >> matview.txt
  echo "the rule the matview has:" >> matview.txt
  psql -w -d learner -tA -F '|' -c "select rulename, ev_type, is_instead, ev_qual from pg_rewrite where ev_class = 'ra_m1'::regclass" >> matview.txt
  echo "the plan that ignores it:" >> matview.txt
  psql -w -c "explain (costs off) select * from ra_m1" >> matview.txt 2>&1
  echo "the rules that are not views:" > shipped.txt
  psql -w -d learner -tA -F '|' -c "select rulename, ev_class::regclass as rel, ev_type, is_instead from pg_rewrite where rulename <> '_RETURN' order by 1" >> shipped.txt
  echo "the view in pg_rules:" >> shipped.txt
  psql -w -d learner -tAc "select count(*) as in_pg_rules from pg_rules where tablename = 'ra_v1'" >> shipped.txt
  psql -w -q -c "drop view ra_v1" -c "drop materialized view ra_m1" -c "drop table ra_t1"
  echo "relations left:" >> shipped.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'ra#_%' escape '#'" >> shipped.txt
checks:
  - name: "the rule a view is"
    run: cd /home/learner/lab/rs-rule && test -s rule.txt && cat rule.txt
    expect: |
      the rule row:
      _RETURN|ra_v1|1|O|t|<>
      one rule for every view:
      t
      the flag on the relation:
      ra_t1|r|f
      ra_v1|v|t
  - name: "what the rule body holds"
    run: cd /home/learner/lab/rs-rule && test -s body.txt && cat body.txt
    expect: |
      what the body is:
      pg_node_tree|t|({QUERY :commandType 1 :querySource 0 :can
      the rule printed back:
      CREATE RULE "_RETURN" AS
          ON SELECT TO public.ra_v1 DO INSTEAD  SELECT id,
          name
         FROM ra_t1
        WHERE (qty > 50);
      the query printed back:
       SELECT id,
          name
         FROM ra_t1
        WHERE qty > 50;
  - name: "the same rule on a materialized view"
    run: cd /home/learner/lab/rs-rule && test -s matview.txt && cat matview.txt
    expect: |
      the two relations:
      ra_m1|m|f|2
      ra_v1|v|t|-
      the rule the matview has:
      _RETURN|1|t|<>
      the plan that ignores it:
          QUERY PLAN     
      -------------------
       Seq Scan on ra_m1
      (1 row)
  - name: "the rules that are not views"
    run: cd /home/learner/lab/rs-rule && test -s shipped.txt && cat shipped.txt
    expect: |
      the rules that are not views:
      pg_settings_n|pg_settings|2|t
      pg_settings_u|pg_settings|2|f
      the view in pg_rules:
      0
      relations left:
      0
```
```task
id: p-rs-rewrite
title: "What the rewriter does with a view"
folder: /home/learner/lab/rs-rewrite
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rs-rewrite
  rm -f /home/learner/lab/rs-rewrite/flat.txt /home/learner/lab/rs-rewrite/deep.txt /home/learner/lab/rs-rewrite/stuck.txt /home/learner/lab/rs-rewrite/writes.txt
goal: |
  Watch a view disappear from the plans of the queries that use it, and find
  the two shapes where it cannot.

  1. `flat.txt` -- the plan of a query against a simple view, the plan of the
     view's own query beside it, and the verbose plan with the table's own
     output columns
  2. `deep.txt` -- the text of a view over a view naming the inner one, and the
     plan of a query against it naming neither
  3. `stuck.txt` -- the plan of a view that groups with the condition arriving as
     a filter on the aggregate, and the text and plan of a view that limits with
     the boundary the planner had to leave
  4. `writes.txt` -- the plan of an insert and of an update through the simple
     view, the refusal an update against the grouped view gives, and no relation
     left behind
hints:
  - 'Turn the costs off in every explain, and the two plans can be compared line for line.'
  - 'Both rules are applied one after the other, so a view over a view is still a plan over the table.'
  - 'A condition on an aggregate cannot be pushed under the grouping, and a condition on a view with a limit cannot be pushed inside the limit.'
  - 'An update through a view carries the view condition as a filter, so a row the view does not show cannot be reached.'
solution: |
  cd /home/learner/lab/rs-rewrite
  rm -f flat.txt deep.txt stuck.txt writes.txt
  psql -w -q -c "drop view if exists rb_v1, rb_v2, rb_v3, rb_v5 cascade" -c "drop table if exists rb_t1 cascade" 2>/dev/null
  psql -w -q -c "create table rb_t1 (id int primary key, name text, qty int)"
  psql -w -q -c "insert into rb_t1 select g, 'n' || (g % 3), g * 10 from generate_series(1, 20) g"
  psql -w -q -c "create view rb_v1 as select id, name from rb_t1 where qty > 50"
  psql -w -q -c "create view rb_v2 as select id from rb_v1 where id < 10"
  psql -w -q -c "create view rb_v3 as select name, sum(qty) as total from rb_t1 group by name"
  psql -w -q -c "create view rb_v5 as select id, name from rb_t1 order by id limit 5"
  echo "the plan of the view:" > flat.txt
  psql -w -c "explain (costs off) select * from rb_v1" >> flat.txt 2>&1
  echo "the plan of its own query:" >> flat.txt
  psql -w -c "explain (costs off) select id, name from rb_t1 where qty > 50" >> flat.txt 2>&1
  echo "the verbose plan:" >> flat.txt
  psql -w -c "explain (verbose, costs off) select * from rb_v1" >> flat.txt 2>&1
  echo "the text of the outer view:" > deep.txt
  psql -w -d learner -tAc "select pg_get_viewdef('rb_v2', true)" >> deep.txt
  echo "the plan of the outer view:" >> deep.txt
  psql -w -c "explain (costs off) select * from rb_v2" >> deep.txt 2>&1
  echo "a view that groups:" > stuck.txt
  psql -w -c "explain (costs off) select * from rb_v3 where total > 100" >> stuck.txt 2>&1
  echo "a view that limits:" >> stuck.txt
  psql -w -d learner -tAc "select pg_get_viewdef('rb_v5', true)" >> stuck.txt
  psql -w -c "explain (costs off) select * from rb_v5 where id < 10" >> stuck.txt 2>&1
  echo "an insert through the view:" > writes.txt
  psql -w -c "explain (costs off) insert into rb_v1 (id, name) values (99, 'x')" >> writes.txt 2>&1
  echo "an update through the view:" >> writes.txt
  psql -w -c "explain (costs off) update rb_v1 set name = 'y' where id = 6" >> writes.txt 2>&1
  echo "an update through the grouped view:" >> writes.txt
  psql -w -c "update rb_v3 set total = 1" >> writes.txt 2>&1
  echo "exit $?" >> writes.txt
  psql -w -q -c "drop view rb_v1, rb_v2, rb_v3, rb_v5 cascade" -c "drop table rb_t1" 2>/dev/null
  echo "relations left:" >> writes.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'rb#_%' escape '#'" >> writes.txt
checks:
  - name: "the view that is not in its own plan"
    run: cd /home/learner/lab/rs-rewrite && test -s flat.txt && cat flat.txt
    expect: |
      the plan of the view:
            QUERY PLAN      
      ----------------------
       Seq Scan on rb_t1
         Filter: (qty > 50)
      (2 rows)

      the plan of its own query:
            QUERY PLAN      
      ----------------------
       Seq Scan on rb_t1
         Filter: (qty > 50)
      (2 rows)

      the verbose plan:
                 QUERY PLAN           
      --------------------------------
       Seq Scan on public.rb_t1
         Output: rb_t1.id, rb_t1.name
         Filter: (rb_t1.qty > 50)
      (3 rows)
  - name: "two views deep"
    run: cd /home/learner/lab/rs-rewrite && test -s deep.txt && cat deep.txt
    expect: |
      the text of the outer view:
       SELECT id
         FROM rb_v1
        WHERE id < 10;
      the plan of the outer view:
                    QUERY PLAN               
      ---------------------------------------
       Bitmap Heap Scan on rb_t1
         Recheck Cond: (id < 10)
         Filter: (qty > 50)
         ->  Bitmap Index Scan on rb_t1_pkey
               Index Cond: (id < 10)
      (5 rows)
  - name: "the two shapes that cannot be flattened"
    run: cd /home/learner/lab/rs-rewrite && test -s stuck.txt && cat stuck.txt
    expect: |
      a view that groups:
                  QUERY PLAN            
      ----------------------------------
       HashAggregate
         Group Key: rb_t1.name
         Filter: (sum(rb_t1.qty) > 100)
         ->  Seq Scan on rb_t1
      (4 rows)

      a view that limits:
       SELECT id,
          name
         FROM rb_t1
        ORDER BY id
       LIMIT 5;
                          QUERY PLAN                    
      --------------------------------------------------
       Subquery Scan on rb_v5
         Filter: (rb_v5.id < 10)
         ->  Limit
               ->  Index Scan using rb_t1_pkey on rb_t1
      (4 rows)
  - name: "writes through a view"
    run: cd /home/learner/lab/rs-rewrite && test -s writes.txt && cat writes.txt
    expect: |
      an insert through the view:
         QUERY PLAN    
      -----------------
       Insert on rb_t1
         ->  Result
      (2 rows)

      an update through the view:
                       QUERY PLAN                 
      --------------------------------------------
       Update on rb_t1
         ->  Index Scan using rb_t1_pkey on rb_t1
               Index Cond: (id = 6)
               Filter: (qty > 50)
      (4 rows)

      an update through the grouped view:
      ERROR:  cannot update view "rb_v3"
      DETAIL:  Views containing GROUP BY are not automatically updatable.
      HINT:  To enable updating the view, provide an INSTEAD OF UPDATE trigger or an unconditional ON UPDATE DO INSTEAD rule.
      exit 1
      relations left:
      0
```
```task
id: p-rs-limits
title: "What the rule cannot do, and what the others keep"
folder: /home/learner/lab/rs-limits
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rs-limits
  rm -f /home/learner/lab/rs-limits/refuse.txt /home/learner/lab/rs-limits/names.txt /home/learner/lab/rs-limits/self.txt /home/learner/lab/rs-limits/others.txt /home/learner/lab/rs-limits/rc.db
goal: |
  Find every door the server closes around a view's rule, the rename it
  follows by itself, the view that reads itself, and what the other two engines
  have instead.

  1. `refuse.txt` -- the four refusals with their exit statuses, for dropping the
     rule and disabling it and adding a second select rule and putting one on a
     table, and the kind of relation the table still is
  2. `names.txt` -- a base column renamed with the view definition and the
     view's own column names after it, and then the view's own column renamed
     with the definition after that
  3. `self.txt` -- a view replaced with a select from itself, its definition, the
     error a read and a request for a plan both give, and the rule counts before
     and after dropping it
  4. `others.txt` -- what MySQL records for a view with the plans of its two
     algorithms and what it says about CREATE RULE, what SQLite keeps for a view
     with what it says about CREATE RULE and about writing to a view, and no
     relation left behind
hints:
  - 'The rule is named in double quotes because the server named it in upper case, and both statements that touch it are refused.'
  - 'The rule holds column numbers rather than names, so one of the two renames needs no work at all and the other is its own statement.'
  - 'Replacing a view checks the column list rather than the query, so the creation is accepted and the reading is not.'
  - 'MySQL decides between merging a view and materializing it, and the choice is a clause on the view rather than part of its query.'
solution: |
  cd /home/learner/lab/rs-limits
  rm -f refuse.txt names.txt self.txt others.txt rc.db
  psql -w -q -c "drop view if exists rc_v1, rc_v6 cascade" -c "drop table if exists rc_t1, rc_t2 cascade" 2>/dev/null
  psql -w -q -c "create table rc_t1 (id int primary key, name text, qty int)"
  psql -w -q -c "create table rc_t2 (id int)"
  psql -w -q -c "insert into rc_t1 select g, 'n' || g, g * 10 from generate_series(1, 10) g"
  psql -w -q -c "create view rc_v1 as select id, name from rc_t1 where qty > 50"
  echo "dropping the rule:" > refuse.txt
  psql -w -c "drop rule \"_RETURN\" on rc_v1" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "disabling it:" >> refuse.txt
  psql -w -c "alter table rc_v1 disable rule \"_RETURN\"" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "a second rule on select:" >> refuse.txt
  psql -w -c "create rule rc_r1 as on select to rc_v1 do instead select id, name from rc_t1" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "the same rule on a table:" >> refuse.txt
  psql -w -c "create rule rc_r1 as on select to rc_t2 do instead select id from rc_t1" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "the kind of relation it still is:" >> refuse.txt
  psql -w -d learner -tAc "select relkind from pg_class where relname = 'rc_t2'" >> refuse.txt
  echo "the base column renamed:" > names.txt
  psql -w -c "alter table rc_t1 rename column name to label" >> names.txt 2>&1
  psql -w -d learner -tAc "select pg_get_viewdef('rc_v1', true)" >> names.txt
  echo "the columns of the view:" >> names.txt
  psql -w -d learner -tAc "select attname from pg_attribute where attrelid = 'rc_v1'::regclass and attnum > 0 order by attnum" >> names.txt
  psql -w -q -c "alter table rc_t1 rename column label to name"
  echo "the view column renamed:" >> names.txt
  psql -w -c "alter view rc_v1 rename column name to label" >> names.txt 2>&1
  psql -w -d learner -tAc "select pg_get_viewdef('rc_v1', true)" >> names.txt
  psql -w -q -c "alter view rc_v1 rename column label to name"
  echo "a view over itself:" > self.txt
  psql -w -c "create or replace view rc_v6 as select id, name from rc_t1" >> self.txt 2>&1
  psql -w -c "create or replace view rc_v6 as select id, name from rc_v6" >> self.txt 2>&1
  echo "exit $?" >> self.txt
  psql -w -d learner -tAc "select pg_get_viewdef('rc_v6', true)" >> self.txt
  echo "reading it:" >> self.txt
  psql -w -c "select count(*) from rc_v6" >> self.txt 2>&1
  echo "exit $?" >> self.txt
  echo "asking for its plan:" >> self.txt
  psql -w -c "explain (costs off) select * from rc_v6" >> self.txt 2>&1
  echo "exit $?" >> self.txt
  echo "rules before:" >> self.txt
  psql -w -d learner -tAc "select count(*) from pg_rewrite where ev_class in ('rc_v1'::regclass, 'rc_v6'::regclass)" >> self.txt
  psql -w -q -c "drop view rc_v6"
  echo "rules after:" >> self.txt
  psql -w -d learner -tAc "select count(*) from pg_rewrite where ev_class = 'rc_v1'::regclass" >> self.txt
  mysql learner -e "drop view if exists rc_v1, rc_v2; drop table if exists rc_t1" 2>/dev/null
  mysql learner -e "create table rc_t1 (id int primary key, name varchar(20), qty int); insert into rc_t1 values (1, 'a', 10), (2, 'b', 100); create view rc_v1 as select id, name from rc_t1 where qty > 50; create algorithm = temptable view rc_v2 as select id, name from rc_t1 where qty > 50"
  echo "what MySQL records:" > others.txt
  mysql learner -e "select table_name, check_option, is_updatable, security_type from information_schema.views where table_schema = 'learner' and table_name = 'rc_v1'" >> others.txt
  echo "the plan of the merged view:" >> others.txt
  mysql learner -e "explain select * from rc_v1" >> others.txt
  echo "the plan of the temporary table view:" >> others.txt
  mysql learner -e "explain select * from rc_v2" >> others.txt
  echo "a rule in MySQL:" >> others.txt
  mysql learner -e "create rule rc_r1 as on select to rc_t1 do instead select 1" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  mysql learner -e "drop view rc_v1, rc_v2; drop table rc_t1"
  sqlite3 rc.db "create table rc_t1 (id integer primary key, name text, qty int)" "insert into rc_t1 values (1, 'a', 10), (2, 'b', 100)" "create view rc_v1 as select id, name from rc_t1 where qty > 50"
  echo "what SQLite keeps:" >> others.txt
  sqlite3 -table rc.db "select type, name, sql from sqlite_master order by type, name" >> others.txt
  echo "a rule in SQLite:" >> others.txt
  sqlite3 rc.db "create rule rc_r1 as on select to rc_t1 do instead select 1" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  echo "writing to the view:" >> others.txt
  sqlite3 rc.db "insert into rc_v1 values (9, 'z')" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  psql -w -q -c "drop view rc_v1" -c "drop table rc_t1, rc_t2 cascade" 2>/dev/null
  echo "relations left:" >> others.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'rc#_%' escape '#'" >> others.txt
checks:
  - name: "the four doors that are closed"
    run: cd /home/learner/lab/rs-limits && test -s refuse.txt && cat refuse.txt
    expect: |
      dropping the rule:
      ERROR:  cannot drop rule _RETURN on view rc_v1 because view rc_v1 requires it
      HINT:  You can drop view rc_v1 instead.
      exit 1
      disabling it:
      ERROR:  ALTER action DISABLE RULE cannot be performed on relation "rc_v1"
      DETAIL:  This operation is not supported for views.
      exit 1
      a second rule on select:
      ERROR:  "rc_v1" is already a view
      exit 1
      the same rule on a table:
      ERROR:  relation "rc_t2" cannot have ON SELECT rules
      DETAIL:  This operation is not supported for tables.
      exit 1
      the kind of relation it still is:
      r
  - name: "the names under the view"
    run: cd /home/learner/lab/rs-limits && test -s names.txt && cat names.txt
    expect: |
      the base column renamed:
      ALTER TABLE
       SELECT id,
          label AS name
         FROM rc_t1
        WHERE qty > 50;
      the columns of the view:
      id
      name
      the view column renamed:
      ALTER VIEW
       SELECT id,
          name AS label
         FROM rc_t1
        WHERE qty > 50;
  - name: "the view that reads itself"
    run: cd /home/learner/lab/rs-limits && test -s self.txt && cat self.txt
    expect: |
      a view over itself:
      CREATE VIEW
      CREATE VIEW
      exit 0
       SELECT id,
          name
         FROM rc_v6;
      reading it:
      ERROR:  infinite recursion detected in rules for relation "rc_v6"
      exit 1
      asking for its plan:
      ERROR:  infinite recursion detected in rules for relation "rc_v6"
      exit 1
      rules before:
      2
      rules after:
      1
  - name: "the same job in the other two engines"
    run: cd /home/learner/lab/rs-limits && test -s others.txt && cat others.txt
    expect: |
      what MySQL records:
      TABLE_NAME	CHECK_OPTION	IS_UPDATABLE	SECURITY_TYPE
      rc_v1	NONE	YES	DEFINER
      the plan of the merged view:
      id	select_type	table	partitions	type	possible_keys	key	key_len	ref	rows	filtered	Extra
      1	SIMPLE	rc_t1	NULL	ALL	NULL	NULL	NULL	NULL	2	50.00	Using where
      the plan of the temporary table view:
      id	select_type	table	partitions	type	possible_keys	key	key_len	ref	rows	filtered	Extra
      1	PRIMARY	<derived2>	NULL	ALL	NULL	NULL	NULL	NULL	2	100.00	NULL
      2	DERIVED	rc_t1	NULL	ALL	NULL	NULL	NULL	NULL	2	50.00	Using where
      a rule in MySQL:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'rule rc_r1 as on select to rc_t1 do instead select 1' at line 1
      exit 1
      what SQLite keeps:
      +-------+-------+-----------------------------------------------------------------+
      | type  | name  |                               sql                               |
      +-------+-------+-----------------------------------------------------------------+
      | table | rc_t1 | CREATE TABLE rc_t1 (id integer primary key, name text, qty int) |
      | view  | rc_v1 | CREATE VIEW rc_v1 as select id, name from rc_t1 where qty > 50  |
      +-------+-------+-----------------------------------------------------------------+
      a rule in SQLite:
      Error: in prepare, near "rule": syntax error
        create rule rc_r1 as on select to rc_t1 do instead select 1
               ^--- error here
      exit 1
      writing to the view:
      Error: in prepare, cannot modify rc_v1 because it is a view
      exit 1
      relations left:
      0
```