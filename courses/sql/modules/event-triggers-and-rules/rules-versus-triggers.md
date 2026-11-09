---
id: rules-versus-triggers
title: "Rules against triggers"
summary: "The same job written as a rule and as a trigger, what each one costs, what only one of them can do, and why the manual steers you to the trigger."
minutes: 50
objectives:
  - "Write the same logging job as a rule and as a trigger, and read both catalogue rows"
  - "Measure what each one costs by counting function calls and reading the plan"
  - "Name the statements a rule action may not contain, and the events it cannot see"
  - "Explain which problems only a rule solves, and which only a trigger solves"
  - "Say what replica mode does to a rule, and why an error from inside one is hard to place"
---

The module on [[triggers]] built an audit table out of a function that fires
for every row. The two lessons before this one built the same kind of thing
out of rules. Both work. The server ships both. The manual tells you to use
the trigger, and this lesson is about why, and about the handful of jobs where
that advice is wrong.

Everything here is one table with a rule on it and one table with a trigger on
it, doing the same work, read from both ends. The lab is the course database
with two small tables, two log tables, a table that already holds the row a
later section needs to collide with, a view, and five function bodies written
into files first so they can be read before they are created. The course MySQL
and a SQLite file come in at the end, and this time both land in the same
place, because neither has a rule system and neither will let you attach
anything to a read.

## The same job written twice

The function is the one from the module on triggers, nine lines of nothing
much. It writes the new row into a log and returns null, which is all an after
trigger's return value is good for.

```console runnable
$ cat rt1.sql
create function rt_row() returns trigger language plpgsql as $$
begin
  insert into rt_tlog (id, what) values (new.id, 'trigger ' || tg_name);
  return null;
end;
$$;
```

The rule does the same job in one statement with no function at all.

```console runnable
$ psql -w -c "create rule rt_r1 as on insert to rt_t1 do also insert into rt_log (id, what) values (new.id, 'rule')"
CREATE RULE
```

```console runnable
$ psql -w -c "create trigger rt_tr1 after insert on rt_t2 for each row execute function rt_row()"
CREATE TRIGGER
```

Two catalogue rows for two mechanisms. The rule's row says the event is three,
which is insert, that the state is the ordinary one, and that the instead flag
is false, so the rule adds to the statement rather than replacing it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, ev_class::regclass::text as rel, ev_type, ev_enabled, is_instead from pg_rewrite where ev_class = 'rt_t1'::regclass"
rt_r1|rt_t1|3|O|f
```

The trigger's row says the type is five, which is after and for each row, and
the state is the same ordinary one. The two enabled columns hold the same four
values and mean the same thing.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select tgname, tgrelid::regclass::text as rel, tgtype, tgenabled from pg_trigger where tgrelid = 'rt_t2'::regclass and not tgisinternal"
rt_tr1|rt_t2|5|O
```

Both can be printed back, and the two functions that do it are named the same
way. The rule comes back as the statement that would create it, with the query
inside it reconstructed from the tree rather than from the text that was typed.

```console runnable
$ psql -w -d learner -tAc "select pg_get_ruledef(oid) from pg_rewrite where rulename = 'rt_r1'"
CREATE RULE rt_r1 AS
    ON INSERT TO public.rt_t1 DO  INSERT INTO rt_log (id, what)
  VALUES (new.id, 'rule'::text);
```

```console runnable
$ psql -w -d learner -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'rt_tr1'"
CREATE TRIGGER rt_tr1 AFTER INSERT ON public.rt_t2 FOR EACH ROW EXECUTE FUNCTION rt_row()
```

Now one row through each.

```console runnable
$ psql -w -c "insert into rt_t1 values (1, 'one')"
INSERT 0 1
```

```console runnable
$ psql -w -c "insert into rt_t2 values (1, 'one')"
INSERT 0 1
```

Both logs hold one row.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from rt_log) as rule_log, (select count(*) from rt_tlog) as trigger_log"
1|1
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, what from rt_log union all select id, what from rt_tlog order by 2"
1|rule
1|trigger rt_tr1
```

So far the two mechanisms are interchangeable, and everything that follows is
about the ways in which they are not.

## What the plan says about each

Five rows through the rule, with the costs and the timings turned off so the
plan is stable. One statement in, two plans out. The rewriter turned the insert
into two inserts, and the planner planned both.

```console runnable
$ psql -w -q -d learner -c "delete from rt_t1" -c "delete from rt_log" -c "explain (analyze, timing off, costs off, buffers off) insert into rt_t1 select g, 'n' from generate_series(1, 5) g" | grep -v "Time:"
                             QUERY PLAN                              
---------------------------------------------------------------------
 Insert on rt_t1 (actual rows=0.00 loops=1)
   ->  Function Scan on generate_series g (actual rows=5.00 loops=1)
 
 Insert on rt_log (actual rows=0.00 loops=1)
   ->  Function Scan on generate_series g (actual rows=5.00 loops=1)
(9 rows)
```

The same five rows through the trigger. One plan, and one line underneath it
that is the only place the planner reports a trigger at all, with the number of
calls it made.

```console runnable
$ psql -w -q -d learner -c "delete from rt_t2" -c "delete from rt_tlog" -c "explain (analyze, timing off, costs off, buffers off) insert into rt_t2 select g, 'n' from generate_series(1, 5) g" | grep -v "Time:"
                             QUERY PLAN                              
---------------------------------------------------------------------
 Insert on rt_t2 (actual rows=0.00 loops=1)
   ->  Function Scan on generate_series g (actual rows=5.00 loops=1)
 Trigger rt_tr1: calls=5
(5 rows)
```

That is the whole cost argument in two readings. The rule's work is a second
plan, planned once and executed once. The trigger's work is five calls into a
procedural language, each one with a function call and a plan of its own that
the planner does not show you.

A statement trigger with a transition table is the middle ground. It is one
call for the whole statement, and the rows arrive in a named relation the body
can read like a table.

```console runnable
$ cat rt2.sql
create function rt_stmt() returns trigger language plpgsql as $$
begin
  insert into rt_tlog (id, what) select id, 'statement' from inserted;
  return null;
end;
$$;
```

```console runnable
$ psql -w -c "create trigger rt_st1 after insert on rt_t2 referencing new table as inserted for each statement execute function rt_stmt()"
CREATE TRIGGER
```

```console runnable
$ psql -w -q -d learner -c "delete from rt_t2" -c "delete from rt_tlog" -c "explain (analyze, timing off, costs off, buffers off) insert into rt_t2 select g, 'n' from generate_series(1, 5) g" | grep -v "Time:"
                             QUERY PLAN                              
---------------------------------------------------------------------
 Insert on rt_t2 (actual rows=0.00 loops=1)
   ->  Function Scan on generate_series g (actual rows=5.00 loops=1)
 Trigger rt_st1: calls=1
 Trigger rt_tr1: calls=5
(6 rows)
```

The tally says both wrote five rows. The difference is in the calls line above
it, one against five.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select what, count(*) as rows_logged from rt_tlog group by what order by what"
statement|5
trigger rt_tr1|5
```

```console runnable
$ psql -w -c "drop trigger rt_st1 on rt_t2"
DROP TRIGGER
```

## Two thousand rows

Clear the tables and the statistics counters, so the function call counts start
from nothing.

```console runnable
$ psql -w -q -c "delete from rt_t1" -c "delete from rt_t2" -c "delete from rt_log" -c "delete from rt_tlog" -c "select pg_stat_reset()" > /dev/null
```

Two thousand rows the rule way.

```console runnable
$ psql -w -c "set track_functions = 'all'" -c "insert into rt_t1 select g, 'n' from generate_series(1, 2000) g"
SET
INSERT 0 2000
```

Two thousand rows the trigger way.

```console runnable
$ psql -w -c "set track_functions = 'all'" -c "insert into rt_t2 select g, 'n' from generate_series(1, 2000) g"
SET
INSERT 0 2000
```

Both logs hold two thousand rows, so both jobs were done.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from rt_log) as rule_log, (select count(*) from rt_tlog) as trigger_log"
2000|2000
```

The counter that matters is the one the server keeps for function calls. The
trigger's function was called two thousand times. The rule's work needed no
function, so there is nothing for it in this view at all.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where schemaname = 'public' and funcname like 'rt#_%' escape '#' order by funcname"
rt_row|2000
```

## A rule is about the statement, a trigger is about the row

The clearest statement of the difference is a statement that touches no rows at
all. Clear everything first.

```console runnable
$ psql -w -q -c "delete from rt_t1" -c "delete from rt_t2" -c "delete from rt_log" -c "delete from rt_tlog" > /dev/null
```

An insert that generates no rows reports zero, which is what any insert of
nothing reports.

```console runnable
$ psql -w -c "insert into rt_t1 select g, 'n' from generate_series(1, 0) g"
INSERT 0 0
```

The rule fired, in the only sense in which a rule fires. Its action was
rewritten into the statement and executed, and it inserted nothing, because the
rows it was built to copy were not there. A row trigger would not have been
called once. Neither mechanism wrote a log row, and they got there by
completely different routes.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from rt_t1) as rows_inserted, (select count(*) from rt_log) as rule_log"
0|0
```

A rule can carry a condition, and the condition is not a filter the server
evaluates before deciding to run the action. It becomes part of the rewritten
statement.

```console runnable
$ psql -w -c "create rule rt_r2 as on insert to rt_t1 where new.id > 5 do also insert into rt_log (id, what) values (new.id, 'big')"
CREATE RULE
```

```console runnable
$ psql -w -d learner -tAc "select definition from pg_rules where rulename = 'rt_r2'"
CREATE RULE rt_r2 AS
    ON INSERT TO public.rt_t1
   WHERE (new.id > 5) DO  INSERT INTO rt_log (id, what)
  VALUES (new.id, 'big'::text);
```

Ask for the plan of an insert whose condition is false, and the second action
is still planned. The condition arrives as a one-time filter that will throw
the whole node away.

```console runnable
$ psql -w -c "explain (costs off) insert into rt_t1 values (3, 'three')"
           QUERY PLAN           
--------------------------------
 Insert on rt_t1
   ->  Result
 
 Insert on rt_log
   ->  Result
 
 Insert on rt_log
   ->  Result
         One-Time Filter: false
(9 rows)
```

For a row the condition matches, the same plan comes back without that line,
because the planner worked the condition out while planning and found it true.

```console runnable
$ psql -w -c "explain (costs off) insert into rt_t1 values (9, 'nine')"
    QUERY PLAN    
------------------
 Insert on rt_t1
   ->  Result
 
 Insert on rt_log
   ->  Result
 
 Insert on rt_log
   ->  Result
(8 rows)
```

So the rows land where the conditions say, and the ordering is by rule name
rather than by the order the rules were created in.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "insert into rt_t1 values (3, 'three')" -c "insert into rt_t1 values (9, 'nine')" -c "select row_number() over (order by seq) as n, id, what from rt_log order by seq"
1|3|rule
2|9|rule
3|9|big
```

The module on [[triggers]] has a condition clause of its own, and it is a
different thing. A trigger's condition is evaluated for each row at run time.
A rule's condition is a piece of SQL spliced into the statement, so it is
planned, and a condition that is constant is decided before the statement runs.

## What a rule may not contain

The four events in the rule system are select and insert and update and delete.
There is no fifth, and the statement that empties a table is not one of them.

```console runnable
$ psql -w -c "create rule rt_x1 as on truncate to rt_t1 do instead nothing" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "truncate"
LINE 1: create rule rt_x1 as on truncate to rt_t1 do instead nothing
                                ^
exit 1
```

A rule action is a statement, but not any statement. Data definition is out.

```console runnable
$ psql -w -c "create rule rt_x2 as on insert to rt_t1 do also create table rt_junk (x int)" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "create"
LINE 1: create rule rt_x2 as on insert to rt_t1 do also create table...
                                                        ^
exit 1
```

So is the statement that empties a table, from the other side.

```console runnable
$ psql -w -c "create rule rt_x3 as on insert to rt_t1 do also truncate rt_log" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "truncate"
LINE 1: create rule rt_x3 as on insert to rt_t1 do also truncate rt_...
                                                        ^
exit 1
```

So is a copy.

```console runnable
$ psql -w -c "create rule rt_x4 as on insert to rt_t1 do also copy rt_log to stdout" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "copy"
LINE 1: create rule rt_x4 as on insert to rt_t1 do also copy rt_log ...
                                                        ^
exit 1
```

There is no deferral. A rule happens during rewriting, and rewriting has
already finished by the time anything could be deferred to.

```console runnable
$ psql -w -c "create rule rt_x5 as on insert to rt_t1 deferrable do also select 1" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "deferrable"
LINE 1: create rule rt_x5 as on insert to rt_t1 deferrable do also s...
                                                ^
exit 1
```

A common table expression in the action cannot see the new row, because the
macro is substituted into the query and a WITH query is planned on its own.

```console runnable
$ psql -w -c "create rule rt_x6 as on insert to rt_t1 do also with x as (select new.id as i) insert into rt_log (id, what) select i, 'cte' from x" 2>&1; echo "exit $?"
ERROR:  cannot refer to NEW within WITH query
exit 1
```

Each event has one row available to it and not the other, and the server says
so in six words.

```console runnable
$ psql -w -c "create rule rt_x7 as on insert to rt_t1 do also insert into rt_log (id, what) values (old.id, 'old')" 2>&1; echo "exit $?"
ERROR:  ON INSERT rule cannot use OLD
exit 1
```

```console runnable
$ psql -w -c "create rule rt_x8 as on delete to rt_t1 do also insert into rt_log (id, what) values (new.id, 'new')" 2>&1; echo "exit $?"
ERROR:  ON DELETE rule cannot use NEW
exit 1
```

What a rule may contain, then, is a select or an insert or an update or a
delete or a notify, and it may contain several of them in brackets, in which
case they run in the order they were written.

```console runnable
$ psql -w -c "create rule rt_r3 as on insert to rt_t1 do also (insert into rt_log (id, what) values (new.id, 'first'); insert into rt_log (id, what) values (new.id, 'second'))"
CREATE RULE
```

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "delete from rt_log" -c "insert into rt_t1 values (11, 'eleven')" -c "select row_number() over (order by seq) as n, id, what from rt_log order by seq"
1|11|rule
2|11|big
3|11|first
4|11|second
```

That last reading is worth a second look. Four log rows from one insert of one
row, from three rules, one of which holds two actions, all of them in name
order. Nothing in the statement the client sent says any of this will happen.

## The two things only a rule can do

A rule can notify, with no function anywhere.

```console runnable
$ psql -w -c "create rule rt_r4 as on delete to rt_t1 do also notify rt_chan"
CREATE RULE
```

```console runnable
$ psql -w -d learner -tAc "select definition from pg_rules where rulename = 'rt_r4'"
CREATE RULE rt_r4 AS
    ON DELETE TO public.rt_t1 DO
 NOTIFY rt_chan;
```

A session listening on the channel is told, and the delete reports its own
ordinary tag.

```console runnable
$ psql -w -c "listen rt_chan" -c "delete from rt_t1" 2>&1 | sed -E 's/process with PID [0-9]+/process with PID <pid>/'
LISTEN
DELETE 3
Asynchronous notification "rt_chan" received from server process with PID <pid>.
```

The other thing is the one the whole lesson before this one was about. A rule
can fire for a read, and the mechanism that does it is called a view. There is
no trigger timing for a read, and the grammar says so before the server gets
involved.

```console runnable
$ psql -w -c "create trigger rt_x9 before select on rt_t1 for each row execute function rt_row()" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "select"
LINE 1: create trigger rt_x9 before select on rt_t1 for each row exe...
                                    ^
exit 1
```

## What only a trigger can do

A trigger fires for the statement that empties a table, which no rule can see.

```console runnable
$ psql -w -c "create trigger rt_tt1 after truncate on rt_t1 for each statement execute function rt_tnote()"
CREATE TRIGGER
```

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "delete from rt_tlog" -c "truncate rt_t1" -c "select coalesce(id::text, 'none') as id, what from rt_tlog order by seq"
none|truncate rt_tt1
```

A trigger can be a constraint, which means it can be deferred to the end of the
transaction. The module on [[triggers]] took that apart.

```console runnable
$ psql -w -c "create constraint trigger rt_ct1 after insert on rt_t2 deferrable initially deferred for each row execute function rt_row()"
CREATE TRIGGER
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select tgname, tgdeferrable, tginitdeferred, tgconstraint <> 0 as is_constraint from pg_trigger where tgrelid = 'rt_t2'::regclass and not tgisinternal order by tgname"
rt_ct1|t|t|t
rt_tr1|f|f|f
```

Everything the lesson before this one found is on this list too. A returning
clause works through a trigger with nothing added and needs a hand-written
returning list in a rule. A copy works through a trigger and is refused through
a rule. An insert with an on conflict clause and a merge are both refused
outright on a relation with rules. The check option is only available on a view
the server made updatable by itself.

The one thing a trigger cannot be is turned off on a view, which is where the
two mechanisms end up in the same place.

```console runnable
$ psql -w -c "create trigger rt_tv1 instead of insert on rt_v1 for each row execute function rt_row()"
CREATE TRIGGER
```

```console runnable
$ psql -w -c "alter table rt_v1 disable trigger rt_tv1" 2>&1; echo "exit $?"
ERROR:  ALTER action DISABLE TRIGGER cannot be performed on relation "rt_v1"
DETAIL:  This operation is not supported for views.
exit 1
```

## When a view has both, and when a table has both

The lesson before this one found that a rule on a view wins over a trigger on
the same view. On a table the same thing happens, for the same reason. Clear
both sides first.

```console runnable
$ psql -w -q -d learner -tA -c "drop trigger rt_tv1 on rt_v1" -c "drop trigger rt_ct1 on rt_t2" -c "drop trigger rt_tt1 on rt_t1" -c "drop rule rt_r1 on rt_t1" -c "drop rule rt_r2 on rt_t1" -c "drop rule rt_r3 on rt_t1" -c "drop rule rt_r4 on rt_t1" -c "select count(*) as rules_left from pg_rewrite where ev_class = 'rt_t1'::regclass and rulename <> '_RETURN'"
0
```

A rule that sends the write somewhere else, and a trigger on the table the
client named.

```console runnable
$ psql -w -c "create rule rt_r5 as on insert to rt_t1 do instead insert into rt_t2 values (new.id, new.note)"
CREATE RULE
```

```console runnable
$ psql -w -c "create trigger rt_tr2 after insert on rt_t1 for each row execute function rt_row()"
CREATE TRIGGER
```

```console runnable
$ psql -w -q -d learner -c "delete from rt_t1" -c "delete from rt_t2" -c "delete from rt_tlog" > /dev/null
```

```console runnable
$ psql -w -c "insert into rt_t1 values (1, 'one')"
INSERT 0 1
```

The row is in the other table, and the trigger on the table the client wrote to
never ran, because by the time the executor started there was no insert into
that table left to fire it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from rt_t1) as in_rt_t1, (select count(*) from rt_t2) as in_rt_t2, (select count(*) from rt_tlog) as trigger_log"
0|1|1
```

Put the trigger on the table the rule writes to instead and it fires, because
the rewritten statement is an ordinary insert into an ordinary table.

```console runnable
$ psql -w -c "create trigger rt_tr3 after insert on rt_t2 for each row execute function rt_row()"
CREATE TRIGGER
```

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "delete from rt_t1" -c "delete from rt_t2" -c "delete from rt_tlog" -c "insert into rt_t1 values (2, 'two')" -c "select id, what from rt_tlog order by seq"
2|trigger rt_tr1
2|trigger rt_tr3
```

## What replica mode does to a rule

This is the reading to take away from the lesson if you take away one. The
module on [[replication]] has a setting that tells a session it is replaying
somebody else's work rather than doing its own, and an ordinary trigger does
not fire in that mode.

```console runnable
$ psql -w -q -d learner -c "delete from rt_t1" -c "delete from rt_t2" -c "delete from rt_tlog" > /dev/null
```

```console runnable
$ psql -w -c "set session_replication_role = replica" -c "insert into rt_t1 values (3, 'three')"
SET
INSERT 0 1
```

The insert reported one row. Look at where the row went.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from rt_t1) as in_rt_t1, (select count(*) from rt_t2) as in_rt_t2, (select count(*) from rt_tlog) as trigger_log"
1|0|0
```

It went into the table the client named. The rule did not apply, because a rule
has the same four enabled states a trigger has and the ordinary one means
origin sessions only. So in replica mode the statement the rule was written to
replace runs as written, and the destination of every write through that table
changes with no error and no notice anywhere.

The fix is the same statement a trigger needs.

```console runnable
$ psql -w -c "alter table rt_t1 enable replica rule rt_r5"
ALTER TABLE
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, ev_enabled from pg_rewrite where ev_class = 'rt_t1'::regclass and rulename <> '_RETURN'"
rt_r5|R
```

```console runnable
$ psql -w -q -d learner -c "delete from rt_t1" -c "delete from rt_t2" -c "delete from rt_tlog" > /dev/null
```

```console runnable
$ psql -w -c "set session_replication_role = replica" -c "insert into rt_t1 values (4, 'four')"
SET
INSERT 0 1
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from rt_t1) as in_rt_t1, (select count(*) from rt_t2) as in_rt_t2, (select count(*) from rt_tlog) as trigger_log"
0|1|0
```

Now the rule applies in replica mode and the trigger still does not, which is
exactly what the two states say.

```console runnable
$ psql -w -c "alter table rt_t1 enable always rule rt_r5"
ALTER TABLE
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, ev_enabled from pg_rewrite where ev_class = 'rt_t1'::regclass and rulename <> '_RETURN'"
rt_r5|A
```

The fourth state is the one that always applies, and both mechanisms have all
four. The trap is that the default state of a rule sounds like something that
is always on, and it is not.

## Why an error from inside a rule is hard to place

Put everything back and start from an empty table.

```console runnable
$ psql -w -q -d learner -tA -c "alter table rt_t1 enable rule rt_r5" -c "drop rule rt_r5 on rt_t1" -c "drop trigger rt_tr2 on rt_t1" -c "drop trigger rt_tr3 on rt_t2" -c "select count(*) as rules_left from pg_rewrite where ev_class = 'rt_t1'::regclass and rulename <> '_RETURN'"
0
```

A rule that writes a row into a table that already holds that key.

```console runnable
$ psql -w -c "create rule rt_r6 as on insert to rt_t1 do also insert into rt_u (id, what) values (new.id, 'rule')"
CREATE RULE
```

```console runnable
$ psql -w -q -d learner -c "delete from rt_t1" > /dev/null
```

The insert against the first table is refused, and the message names a
constraint on a table the client never mentioned, with no line anywhere saying
that a rule was involved.

```console runnable
$ psql -w -c "insert into rt_t1 values (5, 'five')" 2>&1; echo "exit $?"
ERROR:  duplicate key value violates unique constraint "rt_u_pkey"
DETAIL:  Key (id)=(5) already exists.
exit 1
```

The base insert was rolled back with it, so nothing happened at all.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from rt_t1) as in_rt_t1, (select count(*) from rt_u) as in_rt_u"
0|1
```

The same collision through a trigger carries two more lines. One names the
statement inside the body, and one names the function and the line number in
it. From there the trigger is one query away in the catalogue.

```console runnable
$ psql -w -q -d learner -tA -c "drop rule rt_r6 on rt_t1" -c "select count(*) as rules_left from pg_rewrite where ev_class = 'rt_t1'::regclass and rulename <> '_RETURN'"
0
```

```console runnable
$ psql -w -c "create trigger rt_tr4 after insert on rt_t1 for each row execute function rt_dup()"
CREATE TRIGGER
```

```console runnable
$ psql -w -c "insert into rt_t1 values (5, 'five')" 2>&1; echo "exit $?"
ERROR:  duplicate key value violates unique constraint "rt_u_pkey"
DETAIL:  Key (id)=(5) already exists.
CONTEXT:  SQL statement "insert into rt_u (id, what) values (new.id, 'trigger')"
PL/pgSQL function rt_dup() line 3 at SQL statement
exit 1
```

```console runnable
$ psql -w -q -d learner -tA -c "drop trigger rt_tr4 on rt_t1" -c "select count(*) as triggers_left from pg_trigger where tgrelid = 'rt_t1'::regclass and not tgisinternal"
0
```

Both mechanisms depend on what their action uses, and both say so when you try
to drop it. A rule that calls a function holds an ordinary dependency on it.

```console runnable
$ psql -w -c "create rule rt_r7 as on insert to rt_t1 do also insert into rt_log (id, what) values (rt_note(new.id), 'rule')"
CREATE RULE
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select r.rulename, d.deptype, d.refclassid::regclass::text as refers_to from pg_depend d join pg_rewrite r on r.oid = d.objid where r.rulename = 'rt_r7' order by 3"
rt_r7|a|pg_class
rt_r7|n|pg_class
rt_r7|n|pg_class
rt_r7|n|pg_class
rt_r7|n|pg_proc
```

```console runnable
$ psql -w -c "drop function rt_note(int)" 2>&1; echo "exit $?"
ERROR:  cannot drop function rt_note(integer) because other objects depend on it
DETAIL:  rule rt_r7 on table rt_t1 depends on function rt_note(integer)
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
exit 1
```

A trigger holds the same kind of dependency on its function, and the detail
lines name every trigger that would break.

```console runnable
$ psql -w -c "create trigger rt_tr5 after insert on rt_t2 for each row execute function rt_row()"
CREATE TRIGGER
```

```console runnable
$ psql -w -c "drop function rt_row()" 2>&1; echo "exit $?"
ERROR:  cannot drop function rt_row() because other objects depend on it
DETAIL:  trigger rt_tr1 on table rt_t2 depends on function rt_row()
trigger rt_tr5 on table rt_t2 depends on function rt_row()
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
exit 1
```

## Where the server itself uses each

Every view in the database is a rule, which is one row in the rule catalogue
for every view and materialized view there is.

```console runnable
$ psql -w -d learner -tAc "select (select count(*) from pg_rewrite where rulename = '_RETURN') = (select count(*) from pg_class where relkind in ('v', 'm')) as one_rule_for_every_view"
t
```

Beyond those, a stock database ships exactly two rules, both on the settings
view, both for update, and they are what makes an update against that view
change a setting.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, ev_class::regclass::text as rel, ev_type, is_instead from pg_rewrite where rulename <> '_RETURN' and ev_class::regclass::text like 'pg#_%' escape '#' order by rulename"
pg_settings_n|pg_settings|2|t
pg_settings_u|pg_settings|2|f
```

The number of triggers the server puts on its own tables is zero.

```console runnable
$ psql -w -d learner -tAc "select count(*) from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'pg_catalog' and not t.tgisinternal"
0
```

So the server uses the rule system constantly for one job, which is views, uses
it twice for one special case, and uses triggers for nothing of its own at all.

## The same job in MySQL

MySQL has no rules, and no statement-level trigger either, so there is nothing
to choose between. Make a table and a log.

```console runnable
$ mysql learner -e "create table rt_t1 (id int primary key, note varchar(20)); create table rt_log (seq int auto_increment primary key, id int, what varchar(20))"
```

The level clause is not optional and not a choice. For each statement is a
syntax error.

```console runnable
$ mysql learner -e "create trigger rt_tr1 after insert on rt_t1 for each statement insert into rt_log (id, what) values (1, 'statement')" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'statement insert into rt_log (id, what) values (1, 'statement')' at line 1
exit 1
```

```console runnable
$ mysql learner -e "create trigger rt_tr1 after insert on rt_t1 for each row insert into rt_log (id, what) values (new.id, 'row')" 2>&1; echo "exit $?"
exit 0
```

The standard view says the orientation is row, and it says that for every
trigger in every MySQL database there has ever been.

```console runnable
$ mysql learner -e "select trigger_name, event_manipulation, action_orientation, action_timing from information_schema.triggers where trigger_schema = 'learner' and event_object_table = 'rt_t1'"
TRIGGER_NAME	EVENT_MANIPULATION	ACTION_ORIENTATION	ACTION_TIMING
rt_tr1	INSERT	ROW	AFTER
```

Five rows in one statement means five calls, which is the only shape MySQL has.

```console runnable
$ mysql learner -e "insert into rt_t1 values (1, 'a'), (2, 'b'), (3, 'c'), (4, 'd'), (5, 'e'); select count(*) as rows_logged from rt_log"
rows_logged
5
```

The statement that empties a table does not fire a delete trigger here either,
and that matters more in MySQL than in Postgres, because a trigger is the only
mechanism there is.

```console runnable
$ mysql learner -e "create trigger rt_tr2 after delete on rt_t1 for each row insert into rt_log (id, what) values (old.id, 'deleted')"
```

```console runnable
$ mysql learner -e "truncate table rt_t1" 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "select (select count(*) from rt_t1) as in_rt_t1, (select count(*) from rt_log where what = 'deleted') as deleted_rows"
in_rt_t1	deleted_rows
0	0
```

The same rows removed by a delete fire it twice.

```console runnable
$ mysql learner -e "insert into rt_t1 values (1, 'a'), (2, 'b'); delete from rt_t1; select (select count(*) from rt_t1) as in_rt_t1, (select count(*) from rt_log where what = 'deleted') as deleted_rows"
in_rt_t1	deleted_rows
0	2
```

There is no trigger for a read.

```console runnable
$ mysql learner -e "create trigger rt_tr3 after select on rt_t1 for each row insert into rt_log (id, what) values (1, 'read')" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'select on rt_t1 for each row insert into rt_log (id, what) values (1, 'read')' at line 1
exit 1
```

And no rules.

```console runnable
$ mysql learner -e "create rule rt_r1 as on insert to rt_t1 do also select 1" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'rule rt_r1 as on insert to rt_t1 do also select 1' at line 1
exit 1
```

## And in SQLite

SQLite is in the same position with fewer words. A table and a log.

```console runnable
$ sqlite3 rt.db "create table rt_t1 (id integer primary key, note text)" "create table rt_log (seq integer primary key autoincrement, id int, what text)"
```

For each statement is a syntax error, and the engine points at the word.

```console runnable
$ sqlite3 rt.db "create trigger rt_tr1 after insert on rt_t1 for each statement begin insert into rt_log (id, what) values (1, 'statement'); end" 2>&1; echo "exit $?"
Error: in prepare, near "statement": syntax error
  ate trigger rt_tr1 after insert on rt_t1 for each statement begin insert into 
                                      error here ---^
exit 1
```

```console runnable
$ sqlite3 rt.db "create trigger rt_tr1 after insert on rt_t1 begin insert into rt_log (id, what) values (new.id, 'row'); end" 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 -table rt.db "select type, name, tbl_name from sqlite_master where type = 'trigger'"
+---------+--------+----------+
|  type   |  name  | tbl_name |
+---------+--------+----------+
| trigger | rt_tr1 | rt_t1    |
+---------+--------+----------+
```

Three rows in one statement, three log rows.

```console runnable
$ sqlite3 rt.db "insert into rt_t1 select 1, 'a' union all select 2, 'b' union all select 3, 'c'" "select count(*) as rows_logged from rt_log"
3
```

There is no statement that empties a table, so a delete with no condition is
the only way, and it fires the trigger once per row.

```console runnable
$ sqlite3 rt.db "create trigger rt_tr2 after delete on rt_t1 begin insert into rt_log (id, what) values (old.id, 'deleted'); end" "delete from rt_t1" "select count(*) as deleted_rows from rt_log where what = 'deleted'"
3
```

```console runnable
$ sqlite3 rt.db "truncate table rt_t1" 2>&1; echo "exit $?"
Error: in prepare, near "truncate": syntax error
  truncate table rt_t1
  ^--- error here
exit 1
```

And no rules.

```console runnable
$ sqlite3 rt.db "create rule rt_r1 as on insert to rt_t1 do also select 1" 2>&1; echo "exit $?"
Error: in prepare, near "rule": syntax error
  create rule rt_r1 as on insert to rt_t1 do also select 1
         ^--- error here
exit 1
```

```console runnable
$ psql -w -q -c "drop view rt_v1 cascade" -c "drop table rt_t1, rt_t2, rt_log, rt_tlog, rt_u cascade" -c "drop function rt_row(), rt_stmt(), rt_dup(), rt_tnote(), rt_note(int)" 2>/dev/null
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_class where relname like 'rt#_%' escape '#') as relations_left, (select count(*) from pg_proc where proname like 'rt#_%' escape '#') as functions_left"
0|0
```

## What to remember

A rule is rewritten into the statement before planning, so its work shows up as
a second plan and costs one more plan rather than one function call per row.

A trigger is called by the executor, once per row or once per statement, and
the only place the planner reports it is the calls line under the plan of a
statement explained with analyze.

A rule action may be a select or an insert or an update or a delete or a notify,
and nothing else. There is no rule for the statement that empties a table, and
no deferral.

A rule is about the statement, so a statement that touches no rows still has
the action rewritten into it, and a condition in a rule is planned rather than
evaluated per row.

A rule and a trigger on the same relation for the same command are not a pair.
The rule replaces the statement during rewriting and the trigger never runs.

A rule has the same four enabled states a trigger has, and in replica mode the
ordinary state means the rule does not apply, so the destination of a write can
change with no error anywhere.

An error raised inside a rule action names a relation the client never
mentioned and says nothing about the rule. The same error through a trigger
carries the statement and the function and the line.

Only a rule can act on a read, and the one way anybody does that is a view.
Only a trigger can see a truncate, be deferred, make a returning clause work by
itself, or let a copy through.

MySQL and SQLite both have per-row triggers and nothing else. Neither has a
rule system, neither has a trigger for a read, and in both of them the trigger
is the only answer to every question this lesson asks.

```quiz
id: rt-q1
question: One insert against a table with a DO ALSO rule on it is explained with analyze. What does the output hold?
options:
  - text: Two plans, one for the statement and one for the rule action
    correct: true
    explain: The rewriter turned one statement into two before the planner saw either of them, so the planner planned both and the output holds both. There is no line anywhere in it naming the rule.
  - text: One plan with a line underneath it naming the rule and its call count
    why: That line exists, but only for a trigger. The planner has no node and no summary line for a rule.
  - text: One plan, because the rule action runs after the statement has finished
    why: A rule action is not a second phase of execution. It is a second statement, planned with the first.
  - text: Two plans only if the rule has a condition
    why: The condition changes what is inside the second plan, not whether there is one.
```

```quiz
id: rt-q2
question: Two thousand rows go in through a DO ALSO rule, and two thousand through an after row trigger that does the same job. What do the function call counters say?
options:
  - text: Two thousand calls for the trigger and nothing at all for the rule
    correct: true
    explain: The trigger calls its function once per row. The rule needed no function, so the view that counts function calls has no row for that side of the comparison at all.
  - text: One call each, because both are one statement
    why: The trigger is called for each row. Only the rule side is once per statement.
  - text: Two thousand each, because the rule action runs per row too
    why: A rule action is rewritten into the statement once. It is not called per row, and it is not a function.
  - text: Nothing for either, because the counters only track functions called from SQL
    why: A trigger function is tracked like any other, as long as the setting that tracks them is on.
```

```quiz
id: rt-q3
question: An insert that generates no rows runs against a table carrying a DO ALSO rule and a table carrying an after row trigger. What happened on each side?
options:
  - text: The rule action ran and wrote nothing, and the trigger was never called
    correct: true
    explain: The action was rewritten into the statement and executed over the same empty set of rows, so it inserted nothing. The trigger is called per row, and there were no rows.
  - text: Neither ran, because the server skips both when a statement affects no rows
    why: Nothing is skipped on the rule side. The action is part of the statement and runs with it.
  - text: Both ran once, with null values for the new row
    why: A row trigger is not called at all without a row, and there is no such thing as one call of a rule action.
  - text: The rule was skipped and the trigger was called once with an empty row
    why: It is the other way round, and a row trigger is never called with an empty row.
```

```quiz
id: rt-q4
question: A rule carries a condition on the new row. Where is that condition evaluated?
options:
  - text: In the rewritten statement, so it is planned with everything else
    correct: true
    explain: The condition is spliced into the action, which is why a condition that is constant for the statement shows up as a one-time filter in the plan and the whole node is thrown away.
  - text: Once per row by the executor, before it decides to run the action
    why: That is how a trigger condition works. A rule has no per-row decision to make.
  - text: By the rewriter, which drops the action when the condition is false
    why: The rewriter does not evaluate anything. It substitutes, and the planner and executor do the rest.
  - text: Never, because a rule condition is only documentation
    why: It is part of the query. A row that does not match it gets no row from that action.
```

```quiz
id: rt-q5
question: Which of these may a rule action be?
options:
  - text: A select, an insert, an update, a delete, or a notify
    correct: true
    explain: Those five, and several of them in brackets. Everything else is a syntax error, including data definition, the statement that empties a table, and a copy.
  - text: Any single statement the server accepts
    why: Data definition, truncate and copy are all syntax errors in a rule action.
  - text: Any statement except data definition
    why: Truncate and copy are not data definition and are refused too.
  - text: A single statement only, never more than one
    why: Several statements in brackets are allowed, and they run in the order they were written.
```

```quiz
id: rt-q6
question: Which pair is right about what each mechanism can see?
options:
  - text: Only a rule can act on a read, and only a trigger can see a truncate
    correct: true
    explain: There is no trigger timing for a read, which is a syntax error in the grammar, and there is no rule event for a truncate, which is a syntax error too. The mechanism that acts on a read is a view.
  - text: Both can act on a read, and only a trigger can see a truncate
    why: A trigger on a read is a syntax error at the event name. The feature does not exist.
  - text: Only a rule can act on a read, and both can see a truncate
    why: The rule events are select, insert, update and delete. Truncate is not one of them.
  - text: Neither can act on a read, because the rewriter runs before the planner
    why: The rewriter running first is exactly how a rule acts on a read. Every view in the database is one.
```

```quiz
id: rt-q7
question: A session sets the replication role to replica and inserts a row into a table whose writes a DO INSTEAD rule redirects elsewhere. What happens?
options:
  - text: The rule does not apply and the row lands in the table the client named
    correct: true
    explain: A rule has the same four enabled states a trigger has, and the ordinary state means origin sessions only. The statement runs as written, with no error and nothing in the tag to say the destination changed.
  - text: The rule applies as usual, because rewriting happens before anything about replication is considered
    why: The rewriter checks the rule state against the session role. Only a replica or always state applies in replica mode.
  - text: The statement is refused, because the rule cannot be applied
    why: Nothing is refused. The statement simply runs without the rule.
  - text: The row lands nowhere, because the rule replaced the statement and was then skipped
    why: The replacement never happens. There is nothing left half done.
```

```quiz
id: rt-q8
question: A rule action inserts a row that collides with a primary key. What does the client see?
options:
  - text: The constraint violation on a table the statement never mentioned, with nothing naming the rule
    correct: true
    explain: There is no context line for a rule, so the only clue is a relation name the client did not type. The same collision through a trigger carries the statement inside the body and the function and its line number.
  - text: The violation with a context line naming the rule and the relation it is on
    why: No such line is printed. That is most of what makes a rule hard to debug.
  - text: A warning, with the base insert going through
    why: The action is part of the statement, so the whole statement is rolled back.
  - text: The violation named against the table the client wrote to
    why: The constraint belongs to the relation the action wrote to, and that is the name in the message.
```

```quiz
id: rt-q9
question: A table has an unconditional ON INSERT DO INSTEAD rule that writes elsewhere, and an after insert row trigger of its own. An insert runs. Which of them did the work?
options:
  - text: The rule, and the trigger was never called
    correct: true
    explain: The rewriter replaced the insert before the executor started, so there was no insert into that table left to fire a trigger on it. A trigger on the table the rule writes to does fire, because the rewritten statement is an ordinary insert.
  - text: Both, with the trigger firing on the rewritten statement
    why: The trigger belongs to the relation it was created on. The rewritten statement names a different one.
  - text: The trigger, because the executor runs after the rewriter
    why: The executor runs the statement the rewriter produced, and that statement does not touch the table the trigger is on.
  - text: Neither, because a relation with rules cannot have triggers
    why: It can have both. They just do not combine the way people expect.
```

```task
id: p-rvt-cost
title: "The same job twice, and what each one costs"
folder: /home/learner/lab/rvt-cost
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rvt-cost
  rm -f /home/learner/lab/rvt-cost/both.txt /home/learner/lab/rvt-cost/plans.txt /home/learner/lab/rvt-cost/calls.txt /home/learner/lab/rvt-cost/nothing.txt /home/learner/lab/rvt-cost/ua1.sql
goal: |
  Write one logging job as a rule and the same job as a trigger, then measure
  the two with the plan and with the function call counters.

  1. `both.txt` -- the trigger function body, the rule and the trigger created,
     both catalogue rows, both printed back, and one row through each with what
     the two logs hold
  2. `plans.txt` -- the plan of five rows through the rule and the plan of five
     rows through the trigger, with the costs and timings off, and what each log
     holds afterwards
  3. `calls.txt` -- two thousand rows each way with their tags, what each log
     holds, and the function call counts
  4. `nothing.txt` -- an insert of no rows through each side with what the logs
     hold, a rule with a condition and its definition, the plan when the
     condition is false, the rows two inserts leave, and no relation left behind
hints:
  - 'Turn the costs and the timings off in every explain, and filter the two timing lines out so the plan is stable.'
  - 'The rule needs no function at all, so one side of the comparison has a function body and the other does not.'
  - 'Clear the statistics counters before the two thousand row inserts, and turn on the setting that tracks function calls in the same session as the insert.'
  - 'A condition in a rule is planned rather than evaluated per row, so a condition that is false for the statement shows up in the plan as a one-time filter.'
solution: |
  cd /home/learner/lab/rvt-cost
  rm -f both.txt plans.txt calls.txt nothing.txt ua1.sql
  psql -w -q -c "drop table if exists ua_t1, ua_t2, ua_log, ua_tlog cascade" -c "drop function if exists ua_row() cascade" 2>/dev/null
  psql -w -q -c "create table ua_t1 (id int primary key, note text)"
  psql -w -q -c "create table ua_t2 (id int primary key, note text)"
  psql -w -q -c "create table ua_log (seq bigserial primary key, id int, what text)"
  psql -w -q -c "create table ua_tlog (seq bigserial primary key, id int, what text)"
  cat > ua1.sql <<'SQ1'
  create function ua_row() returns trigger language plpgsql as $$
  begin
    insert into ua_tlog (id, what) values (new.id, 'trigger ' || tg_name);
    return null;
  end;
  $$;
  SQ1
  psql -w -q -f ua1.sql
  echo "the function:" > both.txt
  cat ua1.sql >> both.txt
  echo "the rule and the trigger:" >> both.txt
  psql -w -c "create rule ua_r1 as on insert to ua_t1 do also insert into ua_log (id, what) values (new.id, 'rule')" >> both.txt 2>&1
  psql -w -c "create trigger ua_tr1 after insert on ua_t2 for each row execute function ua_row()" >> both.txt 2>&1
  echo "the two catalogue rows:" >> both.txt
  psql -w -d learner -tA -F '|' -c "select rulename, ev_type, ev_enabled, is_instead from pg_rewrite where ev_class = 'ua_t1'::regclass" >> both.txt
  psql -w -d learner -tA -F '|' -c "select tgname, tgtype, tgenabled from pg_trigger where tgrelid = 'ua_t2'::regclass and not tgisinternal" >> both.txt
  echo "both printed back:" >> both.txt
  psql -w -d learner -tAc "select pg_get_ruledef(oid) from pg_rewrite where rulename = 'ua_r1'" >> both.txt
  psql -w -d learner -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'ua_tr1'" >> both.txt
  echo "one row through each:" >> both.txt
  psql -w -c "insert into ua_t1 values (1, 'one')" >> both.txt 2>&1
  psql -w -c "insert into ua_t2 values (1, 'one')" >> both.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select (select count(*) from ua_log) as rule_log, (select count(*) from ua_tlog) as trigger_log" >> both.txt
  echo "the plan of the rule side:" > plans.txt
  psql -w -q -d learner -c "delete from ua_t1" -c "delete from ua_log" -c "explain (analyze, timing off, costs off, buffers off) insert into ua_t1 select g, 'n' from generate_series(1, 5) g" 2>&1 | grep -v "Time:" >> plans.txt
  echo "the plan of the trigger side:" >> plans.txt
  psql -w -q -d learner -c "delete from ua_t2" -c "delete from ua_tlog" -c "explain (analyze, timing off, costs off, buffers off) insert into ua_t2 select g, 'n' from generate_series(1, 5) g" 2>&1 | grep -v "Time:" >> plans.txt
  echo "what each log holds:" >> plans.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from ua_log) as rule_log, (select count(*) from ua_tlog) as trigger_log" >> plans.txt
  psql -w -q -c "delete from ua_t1" -c "delete from ua_t2" -c "delete from ua_log" -c "delete from ua_tlog" -c "select pg_stat_reset()" > /dev/null
  echo "two thousand rows the rule way:" > calls.txt
  psql -w -c "set track_functions = 'all'" -c "insert into ua_t1 select g, 'n' from generate_series(1, 2000) g" >> calls.txt 2>&1
  echo "two thousand rows the trigger way:" >> calls.txt
  psql -w -c "set track_functions = 'all'" -c "insert into ua_t2 select g, 'n' from generate_series(1, 2000) g" >> calls.txt 2>&1
  echo "what each log holds:" >> calls.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from ua_log) as rule_log, (select count(*) from ua_tlog) as trigger_log" >> calls.txt
  echo "the function call counts:" >> calls.txt
  psql -w -d learner -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where schemaname = 'public' and funcname like 'ua#_%' escape '#' order by funcname" >> calls.txt
  psql -w -q -c "delete from ua_t1" -c "delete from ua_t2" -c "delete from ua_log" -c "delete from ua_tlog" > /dev/null
  echo "an insert of no rows:" > nothing.txt
  psql -w -c "insert into ua_t1 select g, 'n' from generate_series(1, 0) g" >> nothing.txt 2>&1
  psql -w -c "insert into ua_t2 select g, 'n' from generate_series(1, 0) g" >> nothing.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select (select count(*) from ua_log) as rule_log, (select count(*) from ua_tlog) as trigger_log" >> nothing.txt
  echo "a rule with a condition:" >> nothing.txt
  psql -w -c "create rule ua_r2 as on insert to ua_t1 where new.id > 5 do also insert into ua_log (id, what) values (new.id, 'big')" >> nothing.txt 2>&1
  psql -w -d learner -tAc "select definition from pg_rules where rulename = 'ua_r2'" >> nothing.txt
  echo "the plan when the condition is false:" >> nothing.txt
  psql -w -c "explain (costs off) insert into ua_t1 values (3, 'three')" >> nothing.txt 2>&1
  echo "the rows two inserts leave:" >> nothing.txt
  psql -w -q -d learner -tA -F '|' -c "insert into ua_t1 values (3, 'three')" -c "insert into ua_t1 values (9, 'nine')" -c "select row_number() over (order by seq) as n, id, what from ua_log order by seq" >> nothing.txt
  psql -w -q -c "drop table ua_t1, ua_t2, ua_log, ua_tlog cascade" -c "drop function ua_row()" 2>/dev/null
  psql -w -q -c "select pg_stat_reset()" > /dev/null
  echo "relations left:" >> nothing.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'ua#_%' escape '#'" >> nothing.txt
checks:
  - name: "the same job written twice"
    run: cd /home/learner/lab/rvt-cost && test -s both.txt && cat both.txt
    expect: |
      the function:
      create function ua_row() returns trigger language plpgsql as $$
      begin
        insert into ua_tlog (id, what) values (new.id, 'trigger ' || tg_name);
        return null;
      end;
      $$;
      the rule and the trigger:
      CREATE RULE
      CREATE TRIGGER
      the two catalogue rows:
      ua_r1|3|O|f
      ua_tr1|5|O
      both printed back:
      CREATE RULE ua_r1 AS
          ON INSERT TO public.ua_t1 DO  INSERT INTO ua_log (id, what)
        VALUES (new.id, 'rule'::text);
      CREATE TRIGGER ua_tr1 AFTER INSERT ON public.ua_t2 FOR EACH ROW EXECUTE FUNCTION ua_row()
      one row through each:
      INSERT 0 1
      INSERT 0 1
      1|1
  - name: "what the plan says about each"
    run: cd /home/learner/lab/rvt-cost && test -s plans.txt && cat plans.txt
    expect: |
      the plan of the rule side:
                                   QUERY PLAN                              
      ---------------------------------------------------------------------
       Insert on ua_t1 (actual rows=0.00 loops=1)
         ->  Function Scan on generate_series g (actual rows=5.00 loops=1)

       Insert on ua_log (actual rows=0.00 loops=1)
         ->  Function Scan on generate_series g (actual rows=5.00 loops=1)
      (9 rows)

      the plan of the trigger side:
                                   QUERY PLAN                              
      ---------------------------------------------------------------------
       Insert on ua_t2 (actual rows=0.00 loops=1)
         ->  Function Scan on generate_series g (actual rows=5.00 loops=1)
       Trigger ua_tr1: calls=5
      (5 rows)

      what each log holds:
      5|5
  - name: "two thousand rows each way"
    run: cd /home/learner/lab/rvt-cost && test -s calls.txt && cat calls.txt
    expect: |
      two thousand rows the rule way:
      SET
      INSERT 0 2000
      two thousand rows the trigger way:
      SET
      INSERT 0 2000
      what each log holds:
      2000|2000
      the function call counts:
      ua_row|2000
  - name: "the statement that touches no rows"
    run: cd /home/learner/lab/rvt-cost && test -s nothing.txt && cat nothing.txt
    expect: |
      an insert of no rows:
      INSERT 0 0
      INSERT 0 0
      0|0
      a rule with a condition:
      CREATE RULE
      CREATE RULE ua_r2 AS
          ON INSERT TO public.ua_t1
         WHERE (new.id > 5) DO  INSERT INTO ua_log (id, what)
        VALUES (new.id, 'big'::text);
      the plan when the condition is false:
                 QUERY PLAN           
      --------------------------------
       Insert on ua_t1
         ->  Result

       Insert on ua_log
         ->  Result

       Insert on ua_log
         ->  Result
               One-Time Filter: false
      (9 rows)

      the rows two inserts leave:
      1|3|rule
      2|9|rule
      3|9|big
      relations left:
      0
```
```task
id: p-rvt-limits
title: "What a rule may not hold, and what only a trigger sees"
folder: /home/learner/lab/rvt-limits
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rvt-limits
  rm -f /home/learner/lab/rvt-limits/refuse.txt /home/learner/lab/rvt-limits/actions.txt /home/learner/lab/rvt-limits/events.txt /home/learner/lab/rvt-limits/replica.txt /home/learner/lab/rvt-limits/ub1.sql
goal: |
  Find the edges of the rule system, the two things a rule action can do that
  look impossible, the events only a trigger sees, and what replica mode does to
  a rule.

  1. `refuse.txt` -- six refusals with their exit statuses, for a rule on the
     event that empties a table, a data definition action, a copy action, a
     deferral, a common table expression, and the row the event does not have
  2. `actions.txt` -- a rule with two actions in it and the order they ran in,
     then a rule that notifies with its definition and what a listening session
     is told
  3. `events.txt` -- a trigger on a read refused, a trigger on the statement
     that empties a table with the row it logged, a trigger that is a constraint
     with its catalogue row, and a trigger on a view that cannot be turned off
  4. `replica.txt` -- a rule that redirects a write with a trigger on the table
     the client named, where the row lands in replica mode, the state that makes
     the rule apply there with the row it then redirects, the state that always
     applies, and no relation left behind
hints:
  - 'The four rule events are select and insert and update and delete, and a rule action may only be a select or an insert or an update or a delete or a notify.'
  - 'Several actions go in brackets separated by a semicolon, and they run in the order they were written.'
  - 'Mask the process identifier out of the notification line, because it is different every time the server is started.'
  - 'A rule has the same four enabled states a trigger has, and the ordinary one means origin sessions only.'
solution: |
  cd /home/learner/lab/rvt-limits
  rm -f refuse.txt actions.txt events.txt replica.txt ub1.sql
  psql -w -q -c "drop view if exists ub_v1 cascade" -c "drop table if exists ub_t1, ub_t2, ub_log, ub_tlog cascade" -c "drop function if exists ub_row(), ub_tnote() cascade" 2>/dev/null
  psql -w -q -c "create table ub_t1 (id int primary key, note text)"
  psql -w -q -c "create table ub_t2 (id int primary key, note text)"
  psql -w -q -c "create table ub_log (seq bigserial primary key, id int, what text)"
  psql -w -q -c "create table ub_tlog (seq bigserial primary key, id int, what text)"
  psql -w -q -c "create view ub_v1 as select id, note from ub_t1"
  cat > ub1.sql <<'SQ1'
  create function ub_row() returns trigger language plpgsql as $$
  begin
    insert into ub_tlog (id, what) values (new.id, 'trigger ' || tg_name);
    return null;
  end;
  $$;
  create function ub_tnote() returns trigger language plpgsql as $$
  begin
    insert into ub_tlog (id, what) values (null, 'truncate ' || tg_name);
    return null;
  end;
  $$;
  SQ1
  psql -w -q -f ub1.sql
  echo "a rule on the event that empties a table:" > refuse.txt
  psql -w -c "create rule ub_x1 as on truncate to ub_t1 do instead nothing" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "a data definition action:" >> refuse.txt
  psql -w -c "create rule ub_x2 as on insert to ub_t1 do also create table ub_junk (x int)" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "a copy action:" >> refuse.txt
  psql -w -c "create rule ub_x3 as on insert to ub_t1 do also copy ub_log to stdout" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "a deferral:" >> refuse.txt
  psql -w -c "create rule ub_x4 as on insert to ub_t1 deferrable do also select 1" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "a common table expression:" >> refuse.txt
  psql -w -c "create rule ub_x5 as on insert to ub_t1 do also with x as (select new.id as i) insert into ub_log (id, what) select i, 'cte' from x" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "the row the event does not have:" >> refuse.txt
  psql -w -c "create rule ub_x6 as on insert to ub_t1 do also insert into ub_log (id, what) values (old.id, 'old')" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "two actions in one rule:" > actions.txt
  psql -w -c "create rule ub_r1 as on insert to ub_t1 do also (insert into ub_log (id, what) values (new.id, 'first'); insert into ub_log (id, what) values (new.id, 'second'))" >> actions.txt 2>&1
  echo "the order they ran in:" >> actions.txt
  psql -w -q -d learner -tA -F '|' -c "insert into ub_t1 values (1, 'one')" -c "select row_number() over (order by seq) as n, id, what from ub_log order by seq" >> actions.txt
  echo "a rule that notifies:" >> actions.txt
  psql -w -c "create rule ub_r2 as on delete to ub_t1 do also notify ub_chan" >> actions.txt 2>&1
  psql -w -d learner -tAc "select definition from pg_rules where rulename = 'ub_r2'" >> actions.txt
  echo "what the listening session is told:" >> actions.txt
  psql -w -c "listen ub_chan" -c "delete from ub_t1" 2>&1 | sed -E 's/process with PID [0-9]+/process with PID <pid>/' >> actions.txt
  echo "a trigger on a read:" > events.txt
  psql -w -c "create trigger ub_x7 before select on ub_t1 for each row execute function ub_row()" >> events.txt 2>&1
  echo "exit $?" >> events.txt
  echo "a trigger on the statement that empties a table:" >> events.txt
  psql -w -c "create trigger ub_tt1 after truncate on ub_t1 for each statement execute function ub_tnote()" >> events.txt 2>&1
  psql -w -q -d learner -tA -F '|' -c "delete from ub_tlog" -c "truncate ub_t1" -c "select coalesce(id::text, 'none') as id, what from ub_tlog order by seq" >> events.txt
  echo "a trigger that is a constraint:" >> events.txt
  psql -w -c "create constraint trigger ub_ct1 after insert on ub_t2 deferrable initially deferred for each row execute function ub_row()" >> events.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select tgname, tgdeferrable, tginitdeferred, tgconstraint <> 0 as is_constraint from pg_trigger where tgrelid = 'ub_t2'::regclass and not tgisinternal order by tgname" >> events.txt
  echo "a trigger on a view, turned off:" >> events.txt
  psql -w -c "create trigger ub_tv1 instead of insert on ub_v1 for each row execute function ub_row()" >> events.txt 2>&1
  psql -w -c "alter table ub_v1 disable trigger ub_tv1" >> events.txt 2>&1
  echo "exit $?" >> events.txt
  psql -w -q -c "drop trigger ub_tv1 on ub_v1" -c "drop trigger ub_ct1 on ub_t2" -c "drop trigger ub_tt1 on ub_t1" -c "drop rule ub_r1 on ub_t1" -c "drop rule ub_r2 on ub_t1" 2>/dev/null
  echo "a rule that redirects a write, and a trigger on the table it was aimed at:" > replica.txt
  psql -w -c "create rule ub_r3 as on insert to ub_t1 do instead insert into ub_t2 values (new.id, new.note)" >> replica.txt 2>&1
  psql -w -c "create trigger ub_tr1 after insert on ub_t1 for each row execute function ub_row()" >> replica.txt 2>&1
  echo "in replica mode:" >> replica.txt
  psql -w -q -c "delete from ub_t1" -c "delete from ub_t2" -c "delete from ub_tlog" > /dev/null
  psql -w -c "set session_replication_role = replica" -c "insert into ub_t1 values (3, 'three')" >> replica.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select (select count(*) from ub_t1) as in_ub_t1, (select count(*) from ub_t2) as in_ub_t2, (select count(*) from ub_tlog) as trigger_log" >> replica.txt
  echo "the state that applies there:" >> replica.txt
  psql -w -c "alter table ub_t1 enable replica rule ub_r3" >> replica.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select rulename, ev_enabled from pg_rewrite where ev_class = 'ub_t1'::regclass and rulename <> '_RETURN'" >> replica.txt
  psql -w -q -c "delete from ub_t1" -c "delete from ub_t2" -c "delete from ub_tlog" > /dev/null
  psql -w -c "set session_replication_role = replica" -c "insert into ub_t1 values (4, 'four')" >> replica.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select (select count(*) from ub_t1) as in_ub_t1, (select count(*) from ub_t2) as in_ub_t2, (select count(*) from ub_tlog) as trigger_log" >> replica.txt
  echo "and the state that always applies:" >> replica.txt
  psql -w -c "alter table ub_t1 enable always rule ub_r3" >> replica.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select rulename, ev_enabled from pg_rewrite where ev_class = 'ub_t1'::regclass and rulename <> '_RETURN'" >> replica.txt
  psql -w -q -c "drop view ub_v1 cascade" -c "drop table ub_t1, ub_t2, ub_log, ub_tlog cascade" -c "drop function ub_row(), ub_tnote()" 2>/dev/null
  echo "relations left:" >> replica.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'ub#_%' escape '#'" >> replica.txt
checks:
  - name: "what a rule action may not be"
    run: cd /home/learner/lab/rvt-limits && test -s refuse.txt && cat refuse.txt
    expect: |
      a rule on the event that empties a table:
      ERROR:  syntax error at or near "truncate"
      LINE 1: create rule ub_x1 as on truncate to ub_t1 do instead nothing
                                      ^
      exit 1
      a data definition action:
      ERROR:  syntax error at or near "create"
      LINE 1: create rule ub_x2 as on insert to ub_t1 do also create table...
                                                              ^
      exit 1
      a copy action:
      ERROR:  syntax error at or near "copy"
      LINE 1: create rule ub_x3 as on insert to ub_t1 do also copy ub_log ...
                                                              ^
      exit 1
      a deferral:
      ERROR:  syntax error at or near "deferrable"
      LINE 1: create rule ub_x4 as on insert to ub_t1 deferrable do also s...
                                                      ^
      exit 1
      a common table expression:
      ERROR:  cannot refer to NEW within WITH query
      exit 1
      the row the event does not have:
      ERROR:  ON INSERT rule cannot use OLD
      exit 1
  - name: "what a rule action can do"
    run: cd /home/learner/lab/rvt-limits && test -s actions.txt && cat actions.txt
    expect: |
      two actions in one rule:
      CREATE RULE
      the order they ran in:
      1|1|first
      2|1|second
      a rule that notifies:
      CREATE RULE
      CREATE RULE ub_r2 AS
          ON DELETE TO public.ub_t1 DO
       NOTIFY ub_chan;
      what the listening session is told:
      LISTEN
      DELETE 1
      Asynchronous notification "ub_chan" received from server process with PID <pid>.
  - name: "the events only a trigger sees"
    run: cd /home/learner/lab/rvt-limits && test -s events.txt && cat events.txt
    expect: |
      a trigger on a read:
      ERROR:  syntax error at or near "select"
      LINE 1: create trigger ub_x7 before select on ub_t1 for each row exe...
                                          ^
      exit 1
      a trigger on the statement that empties a table:
      CREATE TRIGGER
      none|truncate ub_tt1
      a trigger that is a constraint:
      CREATE TRIGGER
      ub_ct1|t|t|t
      a trigger on a view, turned off:
      CREATE TRIGGER
      ERROR:  ALTER action DISABLE TRIGGER cannot be performed on relation "ub_v1"
      DETAIL:  This operation is not supported for views.
      exit 1
  - name: "what replica mode does to a rule"
    run: cd /home/learner/lab/rvt-limits && test -s replica.txt && cat replica.txt
    expect: |
      a rule that redirects a write, and a trigger on the table it was aimed at:
      CREATE RULE
      CREATE TRIGGER
      in replica mode:
      SET
      INSERT 0 1
      1|0|0
      the state that applies there:
      ALTER TABLE
      ub_r3|R
      SET
      INSERT 0 1
      0|1|0
      and the state that always applies:
      ALTER TABLE
      ub_r3|A
      relations left:
      0
```
```task
id: p-rvt-order
title: "Which one ran, and what each error says"
folder: /home/learner/lab/rvt-order
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rvt-order
  rm -f /home/learner/lab/rvt-order/wins.txt /home/learner/lab/rvt-order/errors.txt /home/learner/lab/rvt-order/depends.txt /home/learner/lab/rvt-order/others.txt /home/learner/lab/rvt-order/uc.db /home/learner/lab/rvt-order/uc1.sql
goal: |
  Put a rule and a trigger on one table and find out which of them did the
  work, read the error each one gives for the same collision, and see what the
  other two engines offer instead.

  1. `wins.txt` -- an unconditional DO INSTEAD rule and a trigger on one table,
     one insert, where the row went and what the trigger logged, and a trigger
     on the table the rule writes to that does fire
  2. `errors.txt` -- the key collision a rule action causes with its exit status
     and what is in each table afterwards, then the same collision from inside a
     trigger with the two extra lines it carries
  3. `depends.txt` -- a rule that calls a function with its dependency rows and
     the refusal dropping that function gives, the same for a trigger, the
     boolean that says every view is a rule, the only two shipped rules that are
     not views, and the number of triggers the server puts on its own tables
  4. `others.txt` -- what MySQL says about a statement level trigger and what
     its only level is, five rows in one statement, the statement that empties a
     table against the same rows deleted, a trigger on a read and a rule, then
     the same four answers from SQLite and no relation left behind
hints:
  - 'The rewriter runs before the executor, so a rule that replaces the statement leaves nothing for a trigger on that table to fire on.'
  - 'An error from inside a rule action has no context lines at all, which is why the only clue is a relation name the statement never mentioned.'
  - 'Both mechanisms hold an ordinary dependency on the function their action calls, and the detail line of the refusal names the dependent object.'
  - 'Neither of the other two engines has a rule system, a statement level trigger, or a trigger on a read.'
solution: |
  cd /home/learner/lab/rvt-order
  rm -f wins.txt errors.txt depends.txt others.txt uc.db uc1.sql
  psql -w -q -c "drop table if exists uc_t1, uc_t2, uc_log, uc_tlog, uc_u cascade" -c "drop function if exists uc_row(), uc_dup(), uc_note(int) cascade" 2>/dev/null
  psql -w -q -c "create table uc_t1 (id int primary key, note text)"
  psql -w -q -c "create table uc_t2 (id int primary key, note text)"
  psql -w -q -c "create table uc_log (seq bigserial primary key, id int, what text)"
  psql -w -q -c "create table uc_tlog (seq bigserial primary key, id int, what text)"
  psql -w -q -c "create table uc_u (id int primary key, what text)"
  psql -w -q -c "insert into uc_u values (5, 'already here')"
  cat > uc1.sql <<'SQ1'
  create function uc_row() returns trigger language plpgsql as $$
  begin
    insert into uc_tlog (id, what) values (new.id, 'trigger ' || tg_name);
    return null;
  end;
  $$;
  create function uc_dup() returns trigger language plpgsql as $$
  begin
    insert into uc_u (id, what) values (new.id, 'trigger');
    return null;
  end;
  $$;
  create function uc_note(n int) returns int language sql immutable as $$
    select n;
  $$;
  SQ1
  psql -w -q -f uc1.sql
  echo "the rule and the trigger on one table:" > wins.txt
  psql -w -c "create rule uc_r1 as on insert to uc_t1 do instead insert into uc_t2 values (new.id, new.note)" >> wins.txt 2>&1
  psql -w -c "create trigger uc_tr1 after insert on uc_t1 for each row execute function uc_row()" >> wins.txt 2>&1
  echo "one insert:" >> wins.txt
  psql -w -c "insert into uc_t1 values (1, 'one')" >> wins.txt 2>&1
  echo "where the row went and what the trigger logged:" >> wins.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from uc_t1) as in_uc_t1, (select count(*) from uc_t2) as in_uc_t2, (select count(*) from uc_tlog) as trigger_log" >> wins.txt
  echo "a trigger on the table the rule writes to:" >> wins.txt
  psql -w -c "create trigger uc_tr2 after insert on uc_t2 for each row execute function uc_row()" >> wins.txt 2>&1
  psql -w -q -d learner -tA -F '|' -c "delete from uc_t1" -c "delete from uc_t2" -c "delete from uc_tlog" -c "insert into uc_t1 values (2, 'two')" -c "select id, what from uc_tlog order by seq" >> wins.txt
  psql -w -q -c "drop rule uc_r1 on uc_t1" -c "drop trigger uc_tr1 on uc_t1" -c "drop trigger uc_tr2 on uc_t2" -c "delete from uc_t1" 2>/dev/null
  echo "a rule that collides with a key:" > errors.txt
  psql -w -c "create rule uc_r2 as on insert to uc_t1 do also insert into uc_u (id, what) values (new.id, 'rule')" >> errors.txt 2>&1
  psql -w -c "insert into uc_t1 values (5, 'five')" >> errors.txt 2>&1
  echo "exit $?" >> errors.txt
  echo "what is in each table:" >> errors.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from uc_t1) as in_uc_t1, (select count(*) from uc_u) as in_uc_u" >> errors.txt
  echo "the same collision from inside a trigger:" >> errors.txt
  psql -w -q -c "drop rule uc_r2 on uc_t1" 2>/dev/null
  psql -w -c "create trigger uc_tr3 after insert on uc_t1 for each row execute function uc_dup()" >> errors.txt 2>&1
  psql -w -c "insert into uc_t1 values (5, 'five')" >> errors.txt 2>&1
  echo "exit $?" >> errors.txt
  psql -w -q -c "drop trigger uc_tr3 on uc_t1" 2>/dev/null
  echo "a rule that calls a function:" > depends.txt
  psql -w -c "create rule uc_r3 as on insert to uc_t1 do also insert into uc_log (id, what) values (uc_note(new.id), 'rule')" >> depends.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select r.rulename, d.deptype, d.refclassid::regclass::text as refers_to from pg_depend d join pg_rewrite r on r.oid = d.objid where r.rulename = 'uc_r3' order by 3" >> depends.txt
  psql -w -c "drop function uc_note(int)" >> depends.txt 2>&1
  echo "exit $?" >> depends.txt
  echo "a trigger that calls a function:" >> depends.txt
  psql -w -c "create trigger uc_tr4 after insert on uc_t2 for each row execute function uc_row()" >> depends.txt 2>&1
  psql -w -c "drop function uc_row()" >> depends.txt 2>&1
  echo "exit $?" >> depends.txt
  echo "what the server keeps for itself:" >> depends.txt
  psql -w -d learner -tAc "select (select count(*) from pg_rewrite where rulename = '_RETURN') = (select count(*) from pg_class where relkind in ('v', 'm')) as one_rule_for_every_view" >> depends.txt
  psql -w -d learner -tA -F '|' -c "select rulename, ev_class::regclass::text as rel, ev_type, is_instead from pg_rewrite where rulename <> '_RETURN' and ev_class::regclass::text like 'pg#_%' escape '#' order by rulename" >> depends.txt
  psql -w -d learner -tAc "select count(*) from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'pg_catalog' and not t.tgisinternal" >> depends.txt
  mysql learner -e "drop table if exists uc_t1, uc_log" 2>/dev/null
  mysql learner -e "create table uc_t1 (id int primary key, note varchar(20)); create table uc_log (seq int auto_increment primary key, id int, what varchar(20))"
  echo "a statement level trigger in MySQL:" > others.txt
  mysql learner -e "create trigger uc_tr1 after insert on uc_t1 for each statement insert into uc_log (id, what) values (1, 'statement')" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  echo "the only level it has:" >> others.txt
  mysql learner -e "create trigger uc_tr1 after insert on uc_t1 for each row insert into uc_log (id, what) values (new.id, 'row')" >> others.txt 2>&1
  mysql learner -e "select trigger_name, event_manipulation, action_orientation, action_timing from information_schema.triggers where trigger_schema = 'learner' and event_object_table = 'uc_t1'" >> others.txt
  echo "five rows in one statement:" >> others.txt
  mysql learner -e "insert into uc_t1 values (1, 'a'), (2, 'b'), (3, 'c'), (4, 'd'), (5, 'e'); select count(*) as rows_logged from uc_log" >> others.txt
  echo "the statement that empties a table:" >> others.txt
  mysql learner -e "create trigger uc_tr2 after delete on uc_t1 for each row insert into uc_log (id, what) values (old.id, 'deleted')" >> others.txt 2>&1
  mysql learner -e "truncate table uc_t1" >> others.txt 2>&1
  mysql learner -e "select (select count(*) from uc_t1) as in_uc_t1, (select count(*) from uc_log where what = 'deleted') as deleted_rows" >> others.txt
  echo "the same rows deleted instead:" >> others.txt
  mysql learner -e "insert into uc_t1 values (1, 'a'), (2, 'b'); delete from uc_t1; select (select count(*) from uc_t1) as in_uc_t1, (select count(*) from uc_log where what = 'deleted') as deleted_rows" >> others.txt
  echo "a trigger on a read, and a rule:" >> others.txt
  mysql learner -e "create trigger uc_tr3 after select on uc_t1 for each row insert into uc_log (id, what) values (1, 'read')" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  mysql learner -e "create rule uc_r1 as on insert to uc_t1 do also select 1" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  mysql learner -e "drop table uc_t1, uc_log" 2>/dev/null
  sqlite3 uc.db "create table uc_t1 (id integer primary key, note text)" "create table uc_log (seq integer primary key autoincrement, id int, what text)"
  echo "a statement level trigger in SQLite:" >> others.txt
  sqlite3 uc.db "create trigger uc_tr1 after insert on uc_t1 for each statement begin insert into uc_log (id, what) values (1, 'statement'); end" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  echo "the only level it has:" >> others.txt
  sqlite3 uc.db "create trigger uc_tr1 after insert on uc_t1 begin insert into uc_log (id, what) values (new.id, 'row'); end" >> others.txt 2>&1
  sqlite3 uc.db "insert into uc_t1 select 1, 'a' union all select 2, 'b' union all select 3, 'c'" "select count(*) as rows_logged from uc_log" >> others.txt
  echo "a delete with no condition:" >> others.txt
  sqlite3 uc.db "create trigger uc_tr2 after delete on uc_t1 begin insert into uc_log (id, what) values (old.id, 'deleted'); end" "delete from uc_t1" "select count(*) as deleted_rows from uc_log where what = 'deleted'" >> others.txt
  echo "the statement it does not have, and a rule:" >> others.txt
  sqlite3 uc.db "truncate table uc_t1" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  sqlite3 uc.db "create rule uc_r1 as on insert to uc_t1 do also select 1" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  psql -w -q -c "drop table uc_t1, uc_t2, uc_log, uc_tlog, uc_u cascade" -c "drop function uc_row(), uc_dup(), uc_note(int)" 2>/dev/null
  echo "relations left:" >> others.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'uc#_%' escape '#'" >> others.txt
checks:
  - name: "which one did the work"
    run: cd /home/learner/lab/rvt-order && test -s wins.txt && cat wins.txt
    expect: |
      the rule and the trigger on one table:
      CREATE RULE
      CREATE TRIGGER
      one insert:
      INSERT 0 1
      where the row went and what the trigger logged:
      0|1|0
      a trigger on the table the rule writes to:
      CREATE TRIGGER
      2|trigger uc_tr2
  - name: "what each error says"
    run: cd /home/learner/lab/rvt-order && test -s errors.txt && cat errors.txt
    expect: |
      a rule that collides with a key:
      CREATE RULE
      ERROR:  duplicate key value violates unique constraint "uc_u_pkey"
      DETAIL:  Key (id)=(5) already exists.
      exit 1
      what is in each table:
      0|1
      the same collision from inside a trigger:
      CREATE TRIGGER
      ERROR:  duplicate key value violates unique constraint "uc_u_pkey"
      DETAIL:  Key (id)=(5) already exists.
      CONTEXT:  SQL statement "insert into uc_u (id, what) values (new.id, 'trigger')"
      PL/pgSQL function uc_dup() line 3 at SQL statement
      exit 1
  - name: "what each one depends on"
    run: cd /home/learner/lab/rvt-order && test -s depends.txt && cat depends.txt
    expect: |
      a rule that calls a function:
      CREATE RULE
      uc_r3|a|pg_class
      uc_r3|n|pg_class
      uc_r3|n|pg_class
      uc_r3|n|pg_class
      uc_r3|n|pg_proc
      ERROR:  cannot drop function uc_note(integer) because other objects depend on it
      DETAIL:  rule uc_r3 on table uc_t1 depends on function uc_note(integer)
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      exit 1
      a trigger that calls a function:
      CREATE TRIGGER
      ERROR:  cannot drop function uc_row() because other objects depend on it
      DETAIL:  trigger uc_tr4 on table uc_t2 depends on function uc_row()
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      exit 1
      what the server keeps for itself:
      t
      pg_settings_n|pg_settings|2|t
      pg_settings_u|pg_settings|2|f
      0
  - name: "the same questions in the other two engines"
    run: cd /home/learner/lab/rvt-order && test -s others.txt && cat others.txt
    expect: |
      a statement level trigger in MySQL:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'statement insert into uc_log (id, what) values (1, 'statement')' at line 1
      exit 1
      the only level it has:
      TRIGGER_NAME	EVENT_MANIPULATION	ACTION_ORIENTATION	ACTION_TIMING
      uc_tr1	INSERT	ROW	AFTER
      five rows in one statement:
      rows_logged
      5
      the statement that empties a table:
      in_uc_t1	deleted_rows
      0	0
      the same rows deleted instead:
      in_uc_t1	deleted_rows
      0	2
      a trigger on a read, and a rule:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'select on uc_t1 for each row insert into uc_log (id, what) values (1, 'read')' at line 1
      exit 1
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'rule uc_r1 as on insert to uc_t1 do also select 1' at line 1
      exit 1
      a statement level trigger in SQLite:
      Error: in prepare, near "statement": syntax error
        ate trigger uc_tr1 after insert on uc_t1 for each statement begin insert into 
                                            error here ---^
      exit 1
      the only level it has:
      3
      a delete with no condition:
      3
      the statement it does not have, and a rule:
      Error: in prepare, near "truncate": syntax error
        truncate table uc_t1
        ^--- error here
      exit 1
      Error: in prepare, near "rule": syntax error
        create rule uc_r1 as on insert to uc_t1 do also select 1
               ^--- error here
      exit 1
      relations left:
      0
```
