---
id: do-instead-rules
title: "DO INSTEAD rules"
summary: "Make a view writable with a rule, read everything the rule does that a trigger would not, and then do the same job with an INSTEAD OF trigger."
minutes: 45
objectives:
  - "Write ON INSERT, ON UPDATE and ON DELETE rules that make a join view writable"
  - "Explain why NEW in a rule is a macro, and show the cost of that with a sequence"
  - "Name the statements a relation with rules cannot take at all"
  - "Do the same job with an INSTEAD OF trigger, and say what the trigger gets for free"
  - "Say what the other two engines offer for writing through a view"
---

The lesson before this one read the rule every view already has. This one
writes rules by hand, for the one job rules were kept for after triggers
arrived: making a view that the server will not write to writable.

That job has two solutions in this server, a rule and an INSTEAD OF trigger,
and the lesson does the same work twice so the two can be compared on
measurements rather than on advice. The rule comes first because it is older
and because its surprises are the reason the trigger exists.

The lab is the course database with two tables, a join view over them in three
copies so that a rule, a trigger and a conditional rule can each have one, a
log table with a sequence so the order of writes can be read back, a small
table to make read only, and a sequence to catch a rule evaluating the same
expression twice. The trigger function is written into
`/home/learner/lab/do-instead/dr1.sql` so it can be read before it is created.
Beside them are the course MySQL server and a SQLite file, which answer the
same question in two quite different ways.

## The view that refuses

The view joins two tables.

```console runnable
$ psql -w -d learner -tAc "select pg_get_viewdef('dr_v1', true)"
 SELECT a.id,
    a.note,
    b.extra
   FROM dr_t1 a
     JOIN dr_t2 b ON b.id = a.id;
```

The module on [[views]] has the whole list of reasons a view is not
automatically updatable, and this is the first of them. Every write against
this view is refused, and each refusal names the command it refused.

```console runnable
$ psql -w -c "insert into dr_v1 (id, note) values (1, 'one')" 2>&1; echo "exit $?"
ERROR:  cannot insert into view "dr_v1"
DETAIL:  Views that do not select from a single table or view are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
exit 1
```

```console runnable
$ psql -w -c "update dr_v1 set note = 'x'" 2>&1; echo "exit $?"
ERROR:  cannot update view "dr_v1"
DETAIL:  Views that do not select from a single table or view are not automatically updatable.
HINT:  To enable updating the view, provide an INSTEAD OF UPDATE trigger or an unconditional ON UPDATE DO INSTEAD rule.
exit 1
```

```console runnable
$ psql -w -c "delete from dr_v1" 2>&1; echo "exit $?"
ERROR:  cannot delete from view "dr_v1"
DETAIL:  Views that do not select from a single table or view are not automatically updatable.
HINT:  To enable deleting from the view, provide an INSTEAD OF DELETE trigger or an unconditional ON DELETE DO INSTEAD rule.
exit 1
```

Read the hint rather than the error. Each one names two ways to make the view
take that command, an INSTEAD OF trigger and an unconditional ON INSERT DO
INSTEAD rule, and the word unconditional in it is a promise the server will
hold you to later in this lesson.

## Three rules make it writable

A rule for each command, each one naming the table the write should land on.

```console runnable
$ psql -w -c "create rule dr_ri as on insert to dr_v1 do instead insert into dr_t1 values (new.id, new.note)"
CREATE RULE
```

```console runnable
$ psql -w -c "create rule dr_ru as on update to dr_v1 do instead update dr_t1 set note = new.note where id = old.id"
CREATE RULE
```

```console runnable
$ psql -w -c "create rule dr_rd as on delete to dr_v1 do instead delete from dr_t1 where id = old.id"
CREATE RULE
```

The references to `new` and `old` are what makes these rules rather than
statements. In an insert rule `new` stands for the row the client offered, in a
delete rule `old` stands for the row the view would have produced, and in an
update rule both are available.

The catalogue now has four rules on one view.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, ev_type, ev_enabled, is_instead, ev_qual from pg_rewrite where ev_class = 'dr_v1'::regclass order by rulename"
_RETURN|1|O|t|<>
dr_rd|4|O|t|<>
dr_ri|3|O|t|<>
dr_ru|2|O|t|<>
```

The event types are the numbers to remember: 1 for SELECT, 2 for UPDATE, 3 for
INSERT and 4 for DELETE. All four rules are enabled, all four are INSTEAD
rules, and all four have the empty condition. The first of them is the view
itself, which is the lesson before this one.

Unlike the view's own rule, a rule you write is printed back by the standard
rule view.

```console runnable
$ psql -w -d learner -tAc "select definition from pg_rules where tablename = 'dr_v1' and rulename = 'dr_ri'"
CREATE RULE dr_ri AS
    ON INSERT TO public.dr_v1 DO INSTEAD  INSERT INTO dr_t1 (id, note)
  VALUES (new.id, new.note);
```

What comes back is not what was typed. The target list was expanded into a
column list, the table name was qualified, and the whole statement was
reconstructed from the parse tree, exactly as the view definition was in the
lesson before.

The flag on the relation says which side the rules are on.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select relname, relkind, relhasrules from pg_class where relname in ('dr_t1', 'dr_v1') order by relname"
dr_t1|r|f
dr_v1|v|t
```

The rules belong to the view, not to the table they write to, which is worth
saying out loud because a reader looking for them on the table will not find
them.

## The writes go through

The same insert that was refused a moment ago.

```console runnable
$ psql -w -c "insert into dr_v1 (id, note) values (1, 'one')" 2>&1; echo "exit $?"
INSERT 0 1
exit 0
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from dr_t1 order by id"
1|one
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from dr_v1 order by id"
1|one|e1
```

The row landed in the table, and the view produces it joined to its other
table, which is the whole point of the exercise. The update and the delete work
the same way.

```console runnable
$ psql -w -c "update dr_v1 set note = 'ONE' where id = 1" 2>&1; echo "exit $?"
UPDATE 1
exit 0
```

```console runnable
$ psql -w -c "delete from dr_v1 where id = 1" 2>&1; echo "exit $?"
DELETE 1
exit 0
```

```console runnable
$ psql -w -d learner -tAc "select count(*) from dr_t1"
0
```

The command tags are the tags of the statements the rules ran, so a client
reading them learns how many rows the rule's action touched. That is true here
and it is not true in general, which the next section is about.

## What the client is told

Add a RETURNING clause to the insert and the server refuses it.

```console runnable
$ psql -w -c "insert into dr_v1 (id, note) values (2, 'two') returning id" 2>&1; echo "exit $?"
ERROR:  cannot perform INSERT RETURNING on relation "dr_v1"
HINT:  You need an unconditional ON INSERT DO INSTEAD rule with a RETURNING clause.
exit 1
```

The hint is precise. A rule's action is a statement, so for the client to be
given a row back, the action itself has to produce one, which means the rule
has to be written with its own RETURNING clause.

```console runnable
$ psql -w -c "drop rule dr_ri on dr_v1" -c "create rule dr_ri as on insert to dr_v1 do instead insert into dr_t1 values (new.id, new.note) returning id, note, 'from the rule'::text"
DROP RULE
CREATE RULE
```

```console runnable
$ psql -w -c "insert into dr_v1 (id, note) values (2, 'two') returning id, note, extra" 2>&1; echo "exit $?"
 id | note |     extra     
----+------+---------------
  2 | two  | from the rule
(1 row)

INSERT 0 1
exit 0
```

Now look at the third column. The client asked for `extra`, which in this view
comes from the other table, and what came back is a string the rule's RETURNING
clause made up. The returning list of the rule's action is matched to the
view's columns by position, so what the client is told is whatever the rule
says, in the shape of the view. Nothing checks that the two agree.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from dr_t1 order by id"
2|two
```

The stored row has the note it should have. The lie was only in the answer.

## NEW is a macro, not a value

This is the surprise that costs people data, and it needs two rules to show.
Clear both tables, then add a second rule that also writes to the log.

```console runnable
$ psql -w -q -c "delete from dr_t1" -c "delete from dr_log"
```

```console runnable
$ psql -w -c "create rule dr_rc as on insert to dr_v1 do also insert into dr_log (id, what) values (new.id, 'copy')"
CREATE RULE
```

Now insert a row whose id comes from a sequence.

```console runnable
$ psql -w -c "insert into dr_v1 (id, note) values (nextval('dr_s1'), 'seq') returning id" 2>&1; echo "exit $?"
 id 
----
  2
(1 row)

INSERT 0 1
exit 0
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select 'dr_t1' as rel, id, note as text from dr_t1 union all select 'dr_log', id, what from dr_log order by 1, 2"
dr_log|1|copy
dr_t1|2|seq
```

```console runnable
$ psql -w -d learner -tAc "select last_value from dr_s1"
2
```

Read those three readings together. The sequence was advanced twice. The log
row has 1 and the table row has 2, and the client was told 2. One statement
with one call to `nextval` in it produced two different values, because `new.id`
is not a value the rewriter computed once and passed to both actions: it is a
reference to the expression in the original statement, spliced into each action
and evaluated there.

Any volatile function does this. A rule with three actions mentioning
`new.created_at` calls `clock_timestamp()` three times, a rule mentioning
`new.id` three times draws three sequence values, and a rule over a column
whose default is `random()` stores three different numbers. Nothing warns you,
and the only evidence is that the data does not agree with itself.

## A rule is a statement, not a row

The other half of the same fact. Clear the tables and insert five rows with one
statement.

```console runnable
$ psql -w -q -c "delete from dr_t1" -c "delete from dr_log"
```

```console runnable
$ psql -w -c "insert into dr_v1 (id, note) select g, 'n' from generate_series(1, 5) g" 2>&1; echo "exit $?"
INSERT 0 5
exit 0
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from dr_t1) as dr_t1_rows, (select count(*) from dr_log) as dr_log_rows"
5|5
```

Five rows in the table and five in the log, from two rule actions that each ran
once. The rule did not fire five times: the rewriter spliced its actions into
the statement, and each action was executed once over all five rows. That is
why a rule cannot count calls, cannot keep a running total in a variable, and
cannot refuse one row out of five, and it is also why a rule is the cheaper of
the two mechanisms when it fits, which the next lesson in this module is about.

The rules on the view now carry two different flags.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, is_instead from pg_rewrite where ev_class = 'dr_v1'::regclass and rulename <> '_RETURN' order by rulename"
dr_rc|f
dr_rd|t
dr_ri|t
dr_ru|t
```

## DO ALSO, and the order the actions run in

The rule just added is a DO ALSO rule, which is what a rule is when INSTEAD is
left out. Its flag is false, and the difference is whether the original
statement still happens. Add a second one to see the order.

```console runnable
$ psql -w -q -c "delete from dr_t1" -c "delete from dr_log"
```

```console runnable
$ psql -w -c "create rule dr_rz as on insert to dr_v1 do also insert into dr_log (id, what) values (new.id, 'second')"
CREATE RULE
```

```console runnable
$ psql -w -c "insert into dr_v1 (id, note) values (3, 'three')" 2>&1; echo "exit $?"
INSERT 0 1
exit 0
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select row_number() over (order by seq) as n, id, what from dr_log order by seq"
1|3|copy
2|3|second
```

```console runnable
$ psql -w -d learner -tAc "select count(*) from dr_t1"
1
```

Both ALSO actions ran, in the order of the rule names, and the INSTEAD rule's
action ran too, which is why the table has its row. So INSTEAD does not mean
instead of the other rules: it means instead of the statement the client sent.
The rules themselves all apply, and their order is the order of their names,
which is a thing to know before naming a rule.

```console runnable
$ psql -w -c "drop rule dr_rz on dr_v1"
DROP RULE
```

## DO INSTEAD NOTHING

A rule's action list may be empty, which makes the statement do nothing at all.
On a table, that is how a relation is made read only without a trigger and
without a privilege.

```console runnable
$ psql -w -c "create rule dr_rn as on delete to dr_t3 do instead nothing"
CREATE RULE
```

```console runnable
$ psql -w -c "delete from dr_t3" 2>&1; echo "exit $?"
DELETE 0
exit 0
```

```console runnable
$ psql -w -d learner -tAc "select count(*) from dr_t3"
5
```

The delete reported zero rows, the table still has its five, and the exit
status is zero: nothing refused anything, the statement was simply replaced by
nothing. A client that does not read its row count cannot tell this from a
delete that matched no rows.

The rule's action is not the empty tree the earlier rules had.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, ev_type, is_instead, substring(ev_action, 1, 42) as head from pg_rewrite where ev_class = 'dr_t3'::regclass"
dr_rn|4|t|({QUERY :commandType 7 :querySource 0 :can
```

It is one query whose command type is the one that means nothing, which is the
rewriter's way of writing down a statement with no effect.

A rule on a table can be turned off, and this is the one place in the rule
system where the four state enabled column from the module on [[triggers]] is
usable.

```console runnable
$ psql -w -c "alter table dr_t3 disable rule dr_rn" 2>&1; echo "exit $?"
ALTER TABLE
exit 0
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, ev_enabled from pg_rewrite where ev_class = 'dr_t3'::regclass"
dr_rn|D
```

```console runnable
$ psql -w -c "delete from dr_t3" 2>&1; echo "exit $?"
DELETE 5
exit 0
```

With the rule disabled the delete removes all five rows. On a view, the same
statement is refused.

```console runnable
$ psql -w -c "alter table dr_v1 disable rule dr_ri" 2>&1; echo "exit $?"
ERROR:  ALTER action DISABLE RULE cannot be performed on relation "dr_v1"
DETAIL:  This operation is not supported for views.
exit 1
```

So a rule on a view cannot be disabled at all, not the view's own and not one
you wrote, and the only way to stop one is to drop it.

## What a rule will not let you do

Three statements are refused outright on any relation that has rules, and the
reasons are worth reading because none of them is about this view.

```console runnable
$ psql -w -c "insert into dr_v1 (id, note) values (4, 'four') on conflict do nothing" 2>&1; echo "exit $?"
ERROR:  INSERT with ON CONFLICT clause cannot be used with table that has INSERT or UPDATE rules
exit 1
```

```console runnable
$ psql -w -c "merge into dr_v1 using (select 1 as id) s on s.id = dr_v1.id when not matched then insert (id, note) values (1, 'm')" 2>&1; echo "exit $?"
ERROR:  cannot execute MERGE on relation "dr_v1"
DETAIL:  MERGE is not supported for relations with rules.
exit 1
```

```console runnable
$ psql -w -c "copy dr_v1 (id, note) from stdin" < /dev/null 2>&1; echo "exit $?"
ERROR:  cannot copy to view "dr_v1"
HINT:  To enable copying to a view, provide an INSTEAD OF INSERT trigger.
exit 1
```

The first two are features the rule system was never taught, and the module on
[[writing-data]] has both of them. The third is the one to remember, because
its hint names only one of the two mechanisms: a view with a perfectly good
INSTEAD rule cannot be the target of COPY, and the only way to load a file into
a view is an INSTEAD OF INSERT trigger, which the module on
[[loading-and-unloading-data]] uses without saying why.

And the check option, which the module on [[views]] uses to stop a write that
would make a row disappear from the view, is not available either.

```console runnable
$ psql -w -c "create or replace view dr_v1 with (check_option = cascaded) as select a.id, a.note, b.extra from dr_t1 a join dr_t2 b on b.id = a.id" 2>&1; echo "exit $?"
ERROR:  WITH CHECK OPTION is supported only on automatically updatable views
HINT:  Views that do not select from a single table or view are not automatically updatable.
exit 1
```

A view made writable with a rule has to check that for itself, inside the
rule's action, or not at all.

## A condition makes the view unwritable

Rules take a WHERE clause of their own, which is the one thing about them that
looks most like a feature and is most of a trap.

```console runnable
$ psql -w -c "create rule dr_rq as on insert to dr_v2 where new.id < 10 do instead insert into dr_t1 values (new.id, new.note)"
CREATE RULE
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select rulename, ev_type, is_instead, ev_qual = '<>' as unconditional from pg_rewrite where ev_class = 'dr_v2'::regclass order by rulename"
_RETURN|1|t|t
dr_rq|3|t|f
```

The condition is stored, and the rule is an INSTEAD rule. Now insert a row that
satisfies the condition.

```console runnable
$ psql -w -c "insert into dr_v2 (id, note) values (5, 'low')" 2>&1; echo "exit $?"
ERROR:  cannot insert into view "dr_v2"
DETAIL:  Views with conditional DO INSTEAD rules are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
exit 1
```

The row matched the condition and the statement was still refused, because the
question the server asks is not whether this row matches but whether the view
is updatable at all, and a view whose only INSTEAD rule is conditional is not.
This is what the word unconditional in every one of those hints was about.

The empty action list is the other way to spell the same statement.

```console runnable
$ psql -w -c "drop rule dr_rq on dr_v2" -c "create rule dr_rq as on insert to dr_v2 do instead nothing"
DROP RULE
CREATE RULE
```

```console runnable
$ psql -w -c "insert into dr_v2 (id, note) values (5, 'gone')" 2>&1; echo "exit $?"
INSERT 0 0
exit 0
```

```console runnable
$ psql -w -d learner -tAc "select count(*) from dr_t1 where id = 5"
0
```

An insert against that view is accepted, reports zero rows, and stores nothing.

## A rule that calls itself

A DO ALSO rule whose action writes to the table the rule is on is accepted.

```console runnable
$ psql -w -c "create rule dr_rr as on insert to dr_t2 do also insert into dr_t2 values (new.id + 100, new.extra)"
CREATE RULE
```

```console runnable
$ psql -w -c "insert into dr_t2 values (99, 'e99')" 2>&1; echo "exit $?"
ERROR:  infinite recursion detected in rules for relation "dr_t2"
exit 1
```

```console runnable
$ psql -w -c "drop rule dr_rr on dr_t2"
DROP RULE
```

The rewriter applied the rule to the statement, found the rule's own table in
the result, applied it again, and gave up at its limit, exactly as it did for
the view that read itself in the lesson before. A rule cannot recurse, which
means a rule cannot walk a tree, cannot cascade through a hierarchy and cannot
do anything else that needs to happen an unknown number of times.

## The same job with an INSTEAD OF trigger

Here is the other mechanism, on a second copy of the same view. The function is
an ordinary trigger function, written into a file first.

```console runnable
$ cat dr1.sql
create function dr_ins() returns trigger language plpgsql as $$
begin
  insert into dr_t1 values (new.id, new.note);
  insert into dr_log (id, what) values (new.id, 'trigger');
  return new;
end;
$$;
```

```console runnable
$ psql -w -q -f dr1.sql
```

```console runnable
$ psql -w -c "create trigger dr_tr1 instead of insert on dr_v3 for each row execute function dr_ins()"
CREATE TRIGGER
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select tgname, tgtype, tgenabled from pg_trigger where tgrelid = 'dr_v3'::regclass and not tgisinternal"
dr_tr1|69|O
```

The type column is the trigger's shape as a bit field, which the module on
[[triggers]] reads bit by bit, and the enabled column is the same one the rule
on a table had.

```console runnable
$ psql -w -q -c "delete from dr_t1" -c "delete from dr_log"
```

```console runnable
$ psql -w -c "insert into dr_v3 (id, note) values (6, 'six') returning id, note, extra" 2>&1; echo "exit $?"
 id | note | extra 
----+------+-------
  6 | six  | 
(1 row)

INSERT 0 1
exit 0
```

Compare that reading with the one from the rule. The RETURNING clause worked
with nothing added to the trigger, because the trigger returns a row and the
server hands that row to the client. The `extra` column came back empty, which
is honest: the trigger returned the row it was given, and the row it was given
has nothing in that column. A client that wants the view's own value has to
read the view.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from dr_t1) as dr_t1_rows, (select count(*) from dr_log) as dr_log_rows"
1|1
```

One row in the table and one in the log, which is the same as the rule did.
Five rows is where they part company.

```console runnable
$ psql -w -q -c "delete from dr_t1" -c "delete from dr_log"
```

```console runnable
$ psql -w -c "insert into dr_v3 (id, note) select g, 'n' from generate_series(1, 5) g" 2>&1; echo "exit $?"
INSERT 0 5
exit 0
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from dr_t1) as dr_t1_rows, (select count(*) from dr_log) as dr_log_rows"
5|5
```

Five rows and five log rows again, but this time from five calls rather than
one. The trigger ran once per row, which is why its body can count, can keep
state and can refuse a single row, and also why it costs five function calls
where the rule cost none.

## COPY, which only the trigger can do

The file is two lines.

```console runnable
$ psql -w -q -c "delete from dr_t1" -c "delete from dr_log"
```

```console runnable
$ cat dr.tsv
11	c11
12	c12
```

```console runnable
$ psql -w -c "copy dr_v3 (id, note) from stdin" < dr.tsv 2>&1; echo "exit $?"
COPY 2
exit 0
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from dr_t1) as dr_t1_rows, (select count(*) from dr_log) as dr_log_rows"
2|2
```

COPY went through the trigger row by row, which is what the hint on that
refusal meant. This is the one capability that is not a matter of taste: a view
that has to be loadable from a file needs the trigger.

## The expression is evaluated once

The same sequence test that caught the rule.

```console runnable
$ psql -w -q -c "delete from dr_t1" -c "delete from dr_log" -c "alter sequence dr_s1 restart with 1"
```

```console runnable
$ psql -w -c "insert into dr_v3 (id, note) values (nextval('dr_s1'), 'seq')" 2>&1; echo "exit $?"
INSERT 0 1
exit 0
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select 'dr_t1' as rel, id from dr_t1 union all select 'dr_log', id from dr_log order by 1, 2"
dr_log|1
dr_t1|1
```

```console runnable
$ psql -w -d learner -tAc "select last_value from dr_s1"
1
```

Both rows have 1 and the sequence advanced once. The statement's expressions
are evaluated before the trigger is called, and the trigger body sees their
values in `new`, so the body may mention `new.id` as often as it likes. That is
the single clearest difference between the two mechanisms, and it is the reason
the manual steers everybody to triggers.

## When both exist, the rule wins

Put a rule on the view that already has the trigger.

```console runnable
$ psql -w -q -c "delete from dr_t1" -c "delete from dr_log"
```

```console runnable
$ psql -w -c "create rule dr_rw as on insert to dr_v3 do instead insert into dr_t1 values (new.id, new.note)"
CREATE RULE
```

```console runnable
$ psql -w -c "insert into dr_v3 (id, note) values (8, 'eight')" 2>&1; echo "exit $?"
INSERT 0 1
exit 0
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from dr_t1) as dr_t1_rows, (select count(*) from dr_log) as dr_log_rows"
1|0
```

The row is in the table and the log is empty, so the trigger never ran. An
unconditional INSTEAD rule replaces the statement before the executor is
reached, and a trigger that fires instead of a statement that no longer exists
does not fire. Both mechanisms on one view is not belt and braces: it is one
mechanism and one dead body of code.

## What the rule depends on, and dropping it

A rule you wrote and a rule the view is are held in place differently.

```console runnable
$ psql -w -tA -F '|' -c "select refclassid::regclass as depends_on, deptype, count(*) as n from pg_depend where objid = (select oid from pg_rewrite where rulename = 'dr_ri' and ev_class = 'dr_v1'::regclass) group by 1, 2 order by 2"
pg_class|a|1
pg_class|n|4
```

```console runnable
$ psql -w -tA -F '|' -c "select refclassid::regclass as depends_on, deptype, count(*) as n from pg_depend where objid = (select oid from pg_rewrite where rulename = '_RETURN' and ev_class = 'dr_v1'::regclass) group by 1, 2 order by 2"
pg_class|i|1
pg_class|n|4
```

The dependency types are the difference. The view's own rule is internal, which
is what made it impossible to drop in the lesson before. The rule you wrote is
automatic, which means it is dropped when the view is and may also be dropped
on its own.

```console runnable
$ psql -w -c "drop rule dr_ri on dr_v1" 2>&1; echo "exit $?"
DROP RULE
exit 0
```

```console runnable
$ psql -w -c "insert into dr_v1 (id, note) values (9, 'nine')" 2>&1; echo "exit $?"
ERROR:  cannot insert into view "dr_v1"
DETAIL:  Views that do not select from a single table or view are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
exit 1
```

```console runnable
$ psql -w -d learner -tAc "select count(*) from dr_v1"
1
```

The view still reads, because its own rule was never touched. What it no longer
does is take an insert, and the refusal is the one from the start of the
lesson, because a DO ALSO rule does not make a view writable. Only an
unconditional INSTEAD rule does.

## The same job in MySQL

MySQL has no rule system and no trigger on a view, and the way it writes
through a view is a third thing again, which is that the server works out for
itself whether a view can be written to.

```console runnable
$ mysql learner -e "create table dr_t1 (id int primary key, note varchar(20)); create table dr_t2 (id int primary key, extra varchar(20)); insert into dr_t2 values (1, 'e1'), (2, 'e2'); create view dr_v1 as select id, note from dr_t1; create view dr_v2 as select a.id, a.note, b.extra from dr_t1 a join dr_t2 b on b.id = a.id"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "select table_name, is_updatable from information_schema.views where table_schema = 'learner' and table_name like 'dr#_%' escape '#' order by table_name"
TABLE_NAME	IS_UPDATABLE
dr_v1	YES
dr_v2	YES
```

Both views are updatable, including the join, which is a wider promise than
Postgres makes for an automatically updatable view.

```console runnable
$ mysql learner -e "insert into dr_v1 values (1, 'one'); insert into dr_v2 (id, note) values (2, 'two')"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "select id, note from dr_t1 order by id"
id	note
1	one
2	two
```

Both inserts went in and both rows are in the base table, the second one
through the join view, because the insert named columns of one table only and
the server could see where they belonged. There is no rule and no trigger
anywhere in that.

What it will not let you do is attach anything to the view. The timing does not
exist.

```console runnable
$ mysql learner -e "create trigger dr_tr1 instead of insert on dr_v2 for each row set @x = 1" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'instead of insert on dr_v2 for each row set @x = 1' at line 1
exit 1
```

And the ordinary timing is refused because the target is not a table.

```console runnable
$ mysql learner -e "create trigger dr_tr1 before insert on dr_v2 for each row set @x = 1" 2>&1; echo "exit $?"
ERROR 1347 (HY000) at line 1: 'learner.dr_v2' is not BASE TABLE
exit 1
```

```console runnable
$ mysql learner -e "create rule dr_r1 as on insert to dr_t1 do instead insert into dr_t2 values (1, 'x')" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'rule dr_r1 as on insert to dr_t1 do instead insert into dr_t2 values (1, 'x')' at line 1
exit 1
```

So the comparison is not between two mechanisms, it is between a mechanism you
write and a rule the server applies. MySQL covers the common cases without
being asked and leaves no way to cover the rest.

## And in SQLite

SQLite has no rule system either, and it has the trigger.

```console runnable
$ sqlite3 dr.db "create table dr_t1 (id integer primary key, note text)" "create table dr_t2 (id integer primary key, extra text)" "insert into dr_t2 values (1, 'e1'), (2, 'e2')" "create view dr_v1 as select a.id, a.note, b.extra from dr_t1 a join dr_t2 b on b.id = a.id"
```

```console runnable
$ sqlite3 dr.db "insert into dr_v1 (id, note) values (1, 'one')" 2>&1; echo "exit $?"
Error: in prepare, cannot modify dr_v1 because it is a view
exit 1
```

```console runnable
$ sqlite3 dr.db "create trigger dr_tr1 instead of insert on dr_v1 begin insert into dr_t1 values (new.id, new.note); end" 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 dr.db "insert into dr_v1 (id, note) values (1, 'one')" 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 -table dr.db "select id, note from dr_t1"
+----+------+
| id | note |
+----+------+
| 1  | one  |
+----+------+
```

```console runnable
$ sqlite3 dr.db "select type, name, tbl_name from sqlite_master where type = 'trigger'"
trigger|dr_tr1|dr_v1
```

The trigger is a row in the schema table whose table column is the view, which
is how a view in SQLite is made writable, and it is the same mechanism Postgres
calls an INSTEAD OF trigger down to the keyword. It fires per row as well.

```console runnable
$ sqlite3 dr.db "insert into dr_v1 (id, note) select 5, 'five' union all select 6, 'six'" 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 dr.db "select count(*) as n from dr_t1"
3
```

Three rows in the table from one statement that offered two, which is two calls
rather than one.

```console runnable
$ sqlite3 dr.db "create rule dr_r1 as on insert to dr_t1 do instead select 1" 2>&1; echo "exit $?"
Error: in prepare, near "rule": syntax error
  create rule dr_r1 as on insert to dr_t1 do instead select 1
         ^--- error here
exit 1
```

```console runnable
$ mysql learner -e "drop view dr_v1, dr_v2; drop table dr_t1, dr_t2" 2>/dev/null; psql -w -q -c "drop view dr_v1, dr_v2, dr_v3 cascade" -c "drop table dr_t1, dr_t2, dr_t3, dr_log cascade" -c "drop sequence dr_s1" -c "drop function dr_ins()" 2>/dev/null; psql -w -d learner -tAc "select count(*) as dr_left from pg_class where relname like 'dr#_%' escape '#'"
0
```

## What to remember

A view the server will not write to is made writable by an unconditional ON
INSERT, ON UPDATE or ON DELETE rule whose action names the table, or by an
INSTEAD OF trigger. The hints on the refusals name both.

In a rule, `new` and `old` are references to the original statement spliced
into every action, not values. A volatile expression in the statement is
evaluated once per mention, so a sequence advances twice if two actions mention
it.

A rule's actions are statements, executed once each over all the rows of the
statement. A trigger's body runs once per row. That is the whole difference in
cost and the whole difference in what each can do.

RETURNING works through a rule only if the rule's action has its own RETURNING
clause, and what it returns is matched to the view's columns by position, so it
can be wrong. Through a trigger it works with nothing added, and returns the
row the trigger returned.

DO ALSO keeps the original statement and INSTEAD replaces it, but INSTEAD never
replaces the other rules. All applicable rules run, in the order of their
names.

An empty action list makes a statement do nothing and report zero rows with a
zero exit status, which is how a table is made read only and how a write is
silently thrown away.

A rule on a table can be disabled. A rule on a view cannot, so the only way to
stop one is to drop it.

A relation with rules refuses ON CONFLICT and MERGE outright, and a view with
rules cannot be the target of COPY, whose refusal names only the trigger.

A view whose only INSTEAD rule has a condition is not updatable at all, even
for a row the condition matches. The check option is refused on such a view
too.

When a view has both an INSTEAD rule and an INSTEAD OF trigger for the same
command, the rule replaces the statement and the trigger never runs.

MySQL decides for itself whether a view is writable, covers a join view that
writes to one table, and allows nothing to be attached to a view. SQLite has
the same INSTEAD OF trigger Postgres has, and no rules.

```quiz
id: dr-q1
question: An insert against a join view is refused. What do the hints on the refusals say will make the view take the command?
options:
  - text: An INSTEAD OF INSERT trigger, or an unconditional ON INSERT DO INSTEAD rule
    correct: true
    explain: Each refusal names both mechanisms, for the command it refused. The word unconditional is not decoration, because a view whose only INSTEAD rule has a WHERE clause is still not updatable.
  - text: A BEFORE INSERT trigger on the view
    why: A view has no row to act before writing. The timing that works on a view is INSTEAD OF.
  - text: A grant of the insert privilege on the view
    why: The refusal is not about privileges. The server does not know where the row should go.
  - text: Recreating the view with the check option
    why: The check option is only available on an automatically updatable view, and this view is not one.
```

```quiz
id: dr-q2
question: A view's only ON INSERT DO INSTEAD rule has a WHERE clause. What happens to an insert whose row satisfies that clause?
options:
  - text: It is refused, because a view with conditional DO INSTEAD rules is not updatable at all
    correct: true
    explain: The server asks whether the view is updatable rather than whether this row matches, and the detail line says conditional DO INSTEAD rules. The condition is read when the rule runs, which is never, because the statement does not get that far.
  - text: It is rewritten by the rule, because the row matches
    why: Nothing evaluates the condition. The view is rejected as a target before any row is considered.
  - text: It is accepted and reports zero rows
    why: That is what an empty action list does. A conditional rule gives an error instead.
  - text: It falls through to the view and inserts into the first table named
    why: There is no such fallback. The server refuses the statement.
```

```quiz
id: dr-q3
question: A view has an ON INSERT DO INSTEAD rule with two actions, each mentioning new.id. A client inserts one row whose id is nextval of a sequence. What is stored?
options:
  - text: Two different values, because the sequence is advanced once per mention
    correct: true
    explain: In a rule, new.id is a reference to the expression in the original statement, spliced into each action and evaluated there. One call to nextval in the statement text becomes two calls, and nothing warns about it.
  - text: The same value in both actions, computed once by the rewriter
    why: The rewriter does not compute anything. It rewrites the query tree, and the expression is evaluated wherever it ends up.
  - text: An error, because a volatile function may not be used with a rule
    why: It is allowed, which is the problem. The statement succeeds and the data does not agree with itself.
  - text: The value in the first action and null in the second
    why: Both actions have the full expression, so both evaluate it.
```

```quiz
id: dr-q4
question: One statement inserts five rows through a view with a DO INSTEAD rule whose action writes to a log table. How many times does the log action run?
options:
  - text: Once, over all five rows
    correct: true
    explain: A rule's action is a statement, spliced into the statement the client sent, so it is executed once and writes five rows. That is why a rule cannot count calls, cannot keep state between rows and cannot refuse one row out of five.
  - text: Five times, once per row
    why: That is what an INSTEAD OF trigger does. A rule is a transformation of the statement.
  - text: Twice, once for the statement and once for the rows
    why: There is no such split. Each action runs once.
  - text: Once per row of the log table
    why: The log table has nothing to do with how often the action runs.
```

```quiz
id: dr-q5
question: What is needed for INSERT RETURNING to work against a view made writable by a rule?
options:
  - text: The rule's own action must have a RETURNING clause, and what it returns is matched to the view's columns by position
    correct: true
    explain: The hint on the refusal says an unconditional ON INSERT DO INSTEAD rule with a RETURNING clause. Nothing checks that the returned list agrees with the view, so a column the rule makes up is handed back in the place of the view's own.
  - text: Nothing, because RETURNING always reads the row back from the view
    why: It never reads the view. Without a RETURNING clause in the rule's action the statement is refused outright.
  - text: The view must have the check option
    why: The check option is unrelated, and is refused on such a view anyway.
  - text: A trigger as well as the rule
    why: A trigger would never run, because the rule replaces the statement.
```

```quiz
id: dr-q6
question: A view has one unconditional ON INSERT DO INSTEAD rule and two ON INSERT DO ALSO rules. What runs on an insert?
options:
  - text: All three actions, in the order of the rule names, and not the client's statement
    correct: true
    explain: INSTEAD means instead of the statement the client sent, not instead of the other rules. Every applicable rule applies, and their order is the order of their names, which is a reason to think about what a rule is called.
  - text: Only the INSTEAD rule's action
    why: The ALSO rules still apply. Their actions are added to the statement.
  - text: All three actions and the client's statement as well
    why: The INSTEAD rule is what removes the original statement.
  - text: The two ALSO actions in creation order, then the INSTEAD action
    why: The order is by name, not by when the rules were created.
```

```quiz
id: dr-q7
question: Which rule can be turned off with ALTER TABLE DISABLE RULE?
options:
  - text: A rule on a table, which then shows the disabled state in its enabled column
    correct: true
    explain: On a table it works, and the enabled column is the same four state column a trigger has. On a view the statement is refused with a detail line saying the operation is not supported for views, whether the rule is one you wrote or the view's own.
  - text: Any rule, on a table or a view
    why: On a view it is refused outright.
  - text: Only a DO ALSO rule
    why: The flag makes no difference. The kind of relation does.
  - text: None, because rules have no enabled state
    why: They have the same four state column triggers have. It is just unusable on a view.
```

```quiz
id: dr-q8
question: A view has a working unconditional ON INSERT DO INSTEAD rule. What does COPY into that view do?
options:
  - text: It is refused, with a hint saying an INSTEAD OF INSERT trigger is needed
    correct: true
    explain: This is the one capability that is not a matter of taste. The hint names only the trigger, so a view that has to be loadable from a file cannot be done with a rule at all. ON CONFLICT and MERGE are refused on any relation with rules too.
  - text: It works, because the rule turns every row into an insert
    why: COPY never reaches the rewriter in a form the rule system handles. The statement is refused.
  - text: It works but writes nothing
    why: Nothing is written and nothing is accepted either. It is an error.
  - text: It is refused, saying the view has no storage
    why: The message is about copying to a view, and its hint names the trigger.
```

```quiz
id: dr-q9
question: A view has both an unconditional ON INSERT DO INSTEAD rule and an INSTEAD OF INSERT trigger. What happens on an insert?
options:
  - text: The rule's action runs and the trigger never fires
    correct: true
    explain: An unconditional INSTEAD rule replaces the statement in the rewriter, which runs before the executor, so there is no statement left for a trigger to fire instead of. Two mechanisms on one view is one mechanism and one dead body of code.
  - text: The trigger fires and the rule is ignored
    why: The rewriter runs first, and by the time the executor could call a trigger the original statement is gone.
  - text: Both run, so the row is written twice
    why: Only the rule's action runs. The log the trigger writes to stays empty.
  - text: The statement is refused as ambiguous
    why: Nothing complains. That is what makes it worth knowing.
```

```task
id: p-dr-writable
title: "Three rules make a view writable"
folder: /home/learner/lab/dr-rules
timeout: 300
setup: |
  mkdir -p /home/learner/lab/dr-rules
  rm -f /home/learner/lab/dr-rules/refuse.txt /home/learner/lab/dr-rules/rules.txt /home/learner/lab/dr-rules/writes.txt /home/learner/lab/dr-rules/returning.txt
goal: |
  Take a view the server refuses to write to, attach the three rules that
  replace the three statements, and find out what the client is told afterwards.

  1. `refuse.txt` -- the definition of a view over a join, and the three
     refusals an insert and an update and a delete against it give, each with
     its exit status
  2. `rules.txt` -- the three rules created, their catalogue rows with the
     event type and the enabled state and the instead flag and the condition,
     the insert rule printed back, and which of the two relations has the rules
  3. `writes.txt` -- the insert with its command tag, the row read from the
     table and through the view, the update and the delete with their tags,
     and the rows left at the end
  4. `returning.txt` -- the refusal a returning clause gives while the rule has
     none, the rule replaced with one that has its own returning list, what the
     client is told then, what was stored, and no relation left behind
hints:
  - 'A view over a join is not automatically updatable, and each refusal names a detail line and a hint of its own.'
  - 'The three rules are on insert and on update and on delete, each one unconditional and each one DO INSTEAD.'
  - 'The rules belong to the view rather than to the table, which the rules flag on both relations says.'
  - 'A returning clause through a rule comes back from the rule action rather than from the view, so the columns are matched by position.'
solution: |
  cd /home/learner/lab/dr-rules
  rm -f refuse.txt rules.txt writes.txt returning.txt
  psql -w -q -c "drop view if exists ta_v1 cascade" -c "drop table if exists ta_t1, ta_t2 cascade" 2>/dev/null
  psql -w -q -c "create table ta_t1 (id int primary key, note text)"
  psql -w -q -c "create table ta_t2 (id int primary key, extra text)"
  psql -w -q -c "insert into ta_t2 select g, 'e' || g from generate_series(1, 20) g"
  psql -w -q -c "create view ta_v1 as select a.id, a.note, b.extra from ta_t1 a join ta_t2 b on b.id = a.id"
  echo "the view:" > refuse.txt
  psql -w -d learner -tAc "select pg_get_viewdef('ta_v1', true)" >> refuse.txt
  echo "an insert:" >> refuse.txt
  psql -w -c "insert into ta_v1 (id, note) values (1, 'one')" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "an update:" >> refuse.txt
  psql -w -c "update ta_v1 set note = 'x'" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "a delete:" >> refuse.txt
  psql -w -c "delete from ta_v1" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "the three rules:" > rules.txt
  psql -w -c "create rule ta_ri as on insert to ta_v1 do instead insert into ta_t1 values (new.id, new.note)" >> rules.txt 2>&1
  psql -w -c "create rule ta_ru as on update to ta_v1 do instead update ta_t1 set note = new.note where id = old.id" >> rules.txt 2>&1
  psql -w -c "create rule ta_rd as on delete to ta_v1 do instead delete from ta_t1 where id = old.id" >> rules.txt 2>&1
  echo "the catalogue rows:" >> rules.txt
  psql -w -d learner -tA -F '|' -c "select rulename, ev_type, ev_enabled, is_instead, ev_qual from pg_rewrite where ev_class = 'ta_v1'::regclass order by rulename" >> rules.txt
  echo "the insert rule printed back:" >> rules.txt
  psql -w -d learner -tAc "select definition from pg_rules where tablename = 'ta_v1' and rulename = 'ta_ri'" >> rules.txt
  echo "which relation has the rules:" >> rules.txt
  psql -w -d learner -tA -F '|' -c "select relname, relkind, relhasrules from pg_class where relname in ('ta_t1', 'ta_v1') order by relname" >> rules.txt
  echo "the insert:" > writes.txt
  psql -w -c "insert into ta_v1 (id, note) values (1, 'one')" >> writes.txt 2>&1
  echo "exit $?" >> writes.txt
  echo "the row in the table and through the view:" >> writes.txt
  psql -w -d learner -tA -F '|' -c "select * from ta_t1 order by id" >> writes.txt
  psql -w -d learner -tA -F '|' -c "select * from ta_v1 order by id" >> writes.txt
  echo "the update:" >> writes.txt
  psql -w -c "update ta_v1 set note = 'ONE' where id = 1" >> writes.txt 2>&1
  echo "exit $?" >> writes.txt
  echo "the delete:" >> writes.txt
  psql -w -c "delete from ta_v1 where id = 1" >> writes.txt 2>&1
  echo "exit $?" >> writes.txt
  echo "rows left:" >> writes.txt
  psql -w -d learner -tAc "select count(*) from ta_t1" >> writes.txt
  echo "returning without one in the rule:" > returning.txt
  psql -w -c "insert into ta_v1 (id, note) values (2, 'two') returning id" >> returning.txt 2>&1
  echo "exit $?" >> returning.txt
  echo "the rule with one:" >> returning.txt
  psql -w -c "drop rule ta_ri on ta_v1" -c "create rule ta_ri as on insert to ta_v1 do instead insert into ta_t1 values (new.id, new.note) returning id, note, 'from the rule'::text" >> returning.txt 2>&1
  echo "what the client is told:" >> returning.txt
  psql -w -c "insert into ta_v1 (id, note) values (2, 'two') returning id, note, extra" >> returning.txt 2>&1
  echo "exit $?" >> returning.txt
  echo "what was stored:" >> returning.txt
  psql -w -d learner -tA -F '|' -c "select * from ta_t1 order by id" >> returning.txt
  psql -w -q -c "drop view ta_v1 cascade" -c "drop table ta_t1, ta_t2 cascade" 2>/dev/null
  echo "relations left:" >> returning.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'ta#_%' escape '#'" >> returning.txt
checks:
  - name: "the view that refuses"
    run: cd /home/learner/lab/dr-rules && test -s refuse.txt && cat refuse.txt
    expect: |
      the view:
       SELECT a.id,
          a.note,
          b.extra
         FROM ta_t1 a
           JOIN ta_t2 b ON b.id = a.id;
      an insert:
      ERROR:  cannot insert into view "ta_v1"
      DETAIL:  Views that do not select from a single table or view are not automatically updatable.
      HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
      exit 1
      an update:
      ERROR:  cannot update view "ta_v1"
      DETAIL:  Views that do not select from a single table or view are not automatically updatable.
      HINT:  To enable updating the view, provide an INSTEAD OF UPDATE trigger or an unconditional ON UPDATE DO INSTEAD rule.
      exit 1
      a delete:
      ERROR:  cannot delete from view "ta_v1"
      DETAIL:  Views that do not select from a single table or view are not automatically updatable.
      HINT:  To enable deleting from the view, provide an INSTEAD OF DELETE trigger or an unconditional ON DELETE DO INSTEAD rule.
      exit 1
  - name: "the three rules"
    run: cd /home/learner/lab/dr-rules && test -s rules.txt && cat rules.txt
    expect: |
      the three rules:
      CREATE RULE
      CREATE RULE
      CREATE RULE
      the catalogue rows:
      _RETURN|1|O|t|<>
      ta_rd|4|O|t|<>
      ta_ri|3|O|t|<>
      ta_ru|2|O|t|<>
      the insert rule printed back:
      CREATE RULE ta_ri AS
          ON INSERT TO public.ta_v1 DO INSTEAD  INSERT INTO ta_t1 (id, note)
        VALUES (new.id, new.note);
      which relation has the rules:
      ta_t1|r|f
      ta_v1|v|t
  - name: "the writes that go through"
    run: cd /home/learner/lab/dr-rules && test -s writes.txt && cat writes.txt
    expect: |
      the insert:
      INSERT 0 1
      exit 0
      the row in the table and through the view:
      1|one
      1|one|e1
      the update:
      UPDATE 1
      exit 0
      the delete:
      DELETE 1
      exit 0
      rows left:
      0
  - name: "what the client is told"
    run: cd /home/learner/lab/dr-rules && test -s returning.txt && cat returning.txt
    expect: |
      returning without one in the rule:
      ERROR:  cannot perform INSERT RETURNING on relation "ta_v1"
      HINT:  You need an unconditional ON INSERT DO INSTEAD rule with a RETURNING clause.
      exit 1
      the rule with one:
      DROP RULE
      CREATE RULE
      what the client is told:
       id | note |     extra     
      ----+------+---------------
        2 | two  | from the rule
      (1 row)

      INSERT 0 1
      exit 0
      what was stored:
      2|two
      relations left:
      0
```
```task
id: p-dr-traps
title: "What a rule is, and what it is not"
folder: /home/learner/lab/dr-traps
timeout: 300
setup: |
  mkdir -p /home/learner/lab/dr-traps
  rm -f /home/learner/lab/dr-traps/macro.txt /home/learner/lab/dr-traps/batch.txt /home/learner/lab/dr-traps/also.txt /home/learner/lab/dr-traps/nothing.txt
goal: |
  Find the three things about a rule that surprise everybody once, that the
  new row is a macro rather than a value, that the action is a statement rather
  than a row, and that a rule with no action at all is still a rule.

  1. `macro.txt` -- one insert through a view with two rule actions and one
     call to nextval in it, what the two tables hold afterwards, and where the
     sequence got to
  2. `batch.txt` -- five rows in one statement with the count each table holds
     afterwards, and the two kinds of rule on the view with their instead flags
  3. `also.txt` -- a second DO ALSO rule, one insert, the order the actions ran
     in, and the table the DO INSTEAD action still wrote to
  4. `nothing.txt` -- a DO INSTEAD NOTHING rule on a table with the tag its
     delete gives and the rows left, the first characters of the action it
     stores, the rule disabled on a table and the delete that then works, the
     refusal the same statement gives on a view, and no relation left behind
hints:
  - 'The new row is substituted into each action as an expression, so an expression in the statement is evaluated once per action that uses it.'
  - 'A rule action runs once for the whole statement rather than once per row, so five rows still mean one action.'
  - 'A DO ALSO rule adds to the statement rather than replacing it, and several of them run in the order of their names.'
  - 'Disabling a rule is an alter table statement, and it works on a table and is refused on a view.'
solution: |
  cd /home/learner/lab/dr-traps
  rm -f macro.txt batch.txt also.txt nothing.txt
  psql -w -q -c "drop view if exists tb_v1 cascade" -c "drop table if exists tb_t1, tb_t2, tb_t3, tb_log cascade" -c "drop sequence if exists tb_s1" 2>/dev/null
  psql -w -q -c "create table tb_t1 (id int primary key, note text)"
  psql -w -q -c "create table tb_t2 (id int primary key, extra text)"
  psql -w -q -c "create table tb_t3 (id int primary key, note text)"
  psql -w -q -c "create table tb_log (seq bigserial primary key, id int, what text)"
  psql -w -q -c "insert into tb_t2 select g, 'e' || g from generate_series(1, 20) g"
  psql -w -q -c "insert into tb_t3 select g, 'keep' from generate_series(1, 5) g"
  psql -w -q -c "create view tb_v1 as select a.id, a.note, b.extra from tb_t1 a join tb_t2 b on b.id = a.id"
  psql -w -q -c "create sequence tb_s1"
  psql -w -q -c "create rule tb_ri as on insert to tb_v1 do instead insert into tb_t1 values (new.id, new.note)"
  psql -w -q -c "create rule tb_rc as on insert to tb_v1 do also insert into tb_log (id, what) values (new.id, 'copy')"
  echo "one statement with one call to nextval:" > macro.txt
  psql -w -c "insert into tb_v1 (id, note) values (nextval('tb_s1'), 'seq')" >> macro.txt 2>&1
  echo "exit $?" >> macro.txt
  echo "what the two tables hold:" >> macro.txt
  psql -w -d learner -tA -F '|' -c "select 'tb_t1' as rel, id, note as text from tb_t1 union all select 'tb_log', id, what from tb_log order by 1, 2" >> macro.txt
  echo "where the sequence got to:" >> macro.txt
  psql -w -d learner -tAc "select last_value from tb_s1" >> macro.txt
  psql -w -q -c "delete from tb_t1" -c "delete from tb_log"
  echo "five rows in one statement:" > batch.txt
  psql -w -c "insert into tb_v1 (id, note) select g, 'n' from generate_series(1, 5) g" >> batch.txt 2>&1
  echo "exit $?" >> batch.txt
  echo "what each table holds:" >> batch.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from tb_t1) as tb_t1_rows, (select count(*) from tb_log) as tb_log_rows" >> batch.txt
  echo "the two kinds of rule on the view:" >> batch.txt
  psql -w -d learner -tA -F '|' -c "select rulename, is_instead from pg_rewrite where ev_class = 'tb_v1'::regclass and rulename <> '_RETURN' order by rulename" >> batch.txt
  psql -w -q -c "delete from tb_t1" -c "delete from tb_log"
  echo "a second also rule:" > also.txt
  psql -w -c "create rule tb_rz as on insert to tb_v1 do also insert into tb_log (id, what) values (new.id, 'second')" >> also.txt 2>&1
  echo "one insert:" >> also.txt
  psql -w -c "insert into tb_v1 (id, note) values (3, 'three')" >> also.txt 2>&1
  echo "exit $?" >> also.txt
  echo "the order the actions ran in:" >> also.txt
  psql -w -d learner -tA -F '|' -c "select row_number() over (order by seq) as n, id, what from tb_log order by seq" >> also.txt
  echo "and the table the instead rule wrote to:" >> also.txt
  psql -w -d learner -tAc "select count(*) from tb_t1" >> also.txt
  echo "a rule with no action at all:" > nothing.txt
  psql -w -c "create rule tb_rn as on delete to tb_t3 do instead nothing" >> nothing.txt 2>&1
  psql -w -c "delete from tb_t3" >> nothing.txt 2>&1
  echo "exit $?" >> nothing.txt
  echo "rows left:" >> nothing.txt
  psql -w -d learner -tAc "select count(*) from tb_t3" >> nothing.txt
  echo "the action it stores:" >> nothing.txt
  psql -w -d learner -tA -F '|' -c "select rulename, ev_type, is_instead, substring(ev_action, 1, 42) as head from pg_rewrite where ev_class = 'tb_t3'::regclass" >> nothing.txt
  echo "turning it off on a table:" >> nothing.txt
  psql -w -c "alter table tb_t3 disable rule tb_rn" >> nothing.txt 2>&1
  echo "exit $?" >> nothing.txt
  psql -w -d learner -tA -F '|' -c "select rulename, ev_enabled from pg_rewrite where ev_class = 'tb_t3'::regclass" >> nothing.txt
  psql -w -c "delete from tb_t3" >> nothing.txt 2>&1
  echo "exit $?" >> nothing.txt
  echo "and on a view:" >> nothing.txt
  psql -w -c "alter table tb_v1 disable rule tb_ri" >> nothing.txt 2>&1
  echo "exit $?" >> nothing.txt
  psql -w -q -c "drop view tb_v1 cascade" -c "drop table tb_t1, tb_t2, tb_t3, tb_log cascade" -c "drop sequence tb_s1" 2>/dev/null
  echo "relations left:" >> nothing.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'tb#_%' escape '#'" >> nothing.txt
checks:
  - name: "the new row is a macro"
    run: cd /home/learner/lab/dr-traps && test -s macro.txt && cat macro.txt
    expect: |
      one statement with one call to nextval:
      INSERT 0 1
      exit 0
      what the two tables hold:
      tb_log|1|copy
      tb_t1|2|seq
      where the sequence got to:
      2
  - name: "one action for the whole statement"
    run: cd /home/learner/lab/dr-traps && test -s batch.txt && cat batch.txt
    expect: |
      five rows in one statement:
      INSERT 0 5
      exit 0
      what each table holds:
      5|5
      the two kinds of rule on the view:
      tb_rc|f
      tb_ri|t
  - name: "the order the actions run in"
    run: cd /home/learner/lab/dr-traps && test -s also.txt && cat also.txt
    expect: |
      a second also rule:
      CREATE RULE
      one insert:
      INSERT 0 1
      exit 0
      the order the actions ran in:
      1|3|copy
      2|3|second
      and the table the instead rule wrote to:
      1
  - name: "a rule with no action"
    run: cd /home/learner/lab/dr-traps && test -s nothing.txt && cat nothing.txt
    expect: |
      a rule with no action at all:
      CREATE RULE
      DELETE 0
      exit 0
      rows left:
      5
      the action it stores:
      tb_rn|4|t|({QUERY :commandType 7 :querySource 0 :can
      turning it off on a table:
      ALTER TABLE
      exit 0
      tb_rn|D
      DELETE 5
      exit 0
      and on a view:
      ERROR:  ALTER action DISABLE RULE cannot be performed on relation "tb_v1"
      DETAIL:  This operation is not supported for views.
      exit 1
      relations left:
      0
```
```task
id: p-dr-trigger
title: "The same job with a trigger, and what the others do"
folder: /home/learner/lab/dr-trigger
timeout: 300
setup: |
  mkdir -p /home/learner/lab/dr-trigger
  rm -f /home/learner/lab/dr-trigger/forbid.txt /home/learner/lab/dr-trigger/trigger.txt /home/learner/lab/dr-trigger/once.txt /home/learner/lab/dr-trigger/others.txt /home/learner/lab/dr-trigger/tc.db /home/learner/lab/dr-trigger/tc.tsv /home/learner/lab/dr-trigger/tc1.sql
goal: |
  Meet the four statements a rule forbids, do the same job with an INSTEAD OF
  trigger instead, and see which of the two wins when a view has both.

  1. `forbid.txt` -- the four refusals a view with an insert rule gives, for an
     insert with ON CONFLICT and a merge and a copy and the check option, each
     with its exit status
  2. `trigger.txt` -- the function body, the trigger with its catalogue row and
     type number, an insert with a returning clause and the rows it left, five
     rows in one statement with the rows they left, and a file loaded with copy
  3. `once.txt` -- one insert with one call to nextval through the trigger with
     what the two tables hold and where the sequence got to, then a rule added
     beside the trigger and which of the two ran
  4. `others.txt` -- what MySQL says about a simple view and a join view with
     the writes through both and what it says about a trigger on a view, what
     SQLite says about a write to a view and about the same write once an
     INSTEAD OF trigger exists, and no relation left behind
hints:
  - 'A view with a rule on it refuses all four statements, and only the copy refusal names a way out.'
  - 'An INSTEAD OF trigger is created for each row and its body returns the new row, which is what makes the returning clause work.'
  - 'The trigger fires once per row while a rule action runs once per statement, so the sequence tells you which one you have.'
  - 'When a view has both, the rewriter runs first and the trigger never sees the statement at all.'
solution: |
  cd /home/learner/lab/dr-trigger
  rm -f forbid.txt trigger.txt once.txt others.txt tc.db tc.tsv tc1.sql
  psql -w -q -c "drop view if exists tc_v1, tc_v2 cascade" -c "drop table if exists tc_t1, tc_t2, tc_log cascade" -c "drop sequence if exists tc_s1" -c "drop function if exists tc_ins() cascade" 2>/dev/null
  psql -w -q -c "create table tc_t1 (id int primary key, note text)"
  psql -w -q -c "create table tc_t2 (id int primary key, extra text)"
  psql -w -q -c "create table tc_log (id int, what text)"
  psql -w -q -c "insert into tc_t2 select g, 'e' || g from generate_series(1, 20) g"
  psql -w -q -c "create view tc_v1 as select a.id, a.note, b.extra from tc_t1 a join tc_t2 b on b.id = a.id"
  psql -w -q -c "create view tc_v2 as select a.id, a.note, b.extra from tc_t1 a join tc_t2 b on b.id = a.id"
  psql -w -q -c "create sequence tc_s1"
  psql -w -q -c "create rule tc_ri as on insert to tc_v1 do instead insert into tc_t1 values (new.id, new.note)"
  printf '11\tc11\n12\tc12\n' > tc.tsv
  echo "on conflict:" > forbid.txt
  psql -w -c "insert into tc_v1 (id, note) values (1, 'one') on conflict do nothing" >> forbid.txt 2>&1
  echo "exit $?" >> forbid.txt
  echo "merge:" >> forbid.txt
  psql -w -c "merge into tc_v1 using (select 1 as id) s on s.id = tc_v1.id when not matched then insert (id, note) values (1, 'm')" >> forbid.txt 2>&1
  echo "exit $?" >> forbid.txt
  echo "copy:" >> forbid.txt
  psql -w -c "copy tc_v1 (id, note) from stdin" < /dev/null >> forbid.txt 2>&1
  echo "exit $?" >> forbid.txt
  echo "the check option:" >> forbid.txt
  psql -w -c "create or replace view tc_v1 with (check_option = cascaded) as select a.id, a.note, b.extra from tc_t1 a join tc_t2 b on b.id = a.id" >> forbid.txt 2>&1
  echo "exit $?" >> forbid.txt
  cat > tc1.sql <<'SQ1'
  create function tc_ins() returns trigger language plpgsql as $$
  begin
    insert into tc_t1 values (new.id, new.note);
    insert into tc_log values (new.id, 'trigger');
    return new;
  end;
  $$;
  SQ1
  echo "the function:" > trigger.txt
  cat tc1.sql >> trigger.txt
  psql -w -q -f tc1.sql
  echo "the trigger:" >> trigger.txt
  psql -w -c "create trigger tc_tr1 instead of insert on tc_v2 for each row execute function tc_ins()" >> trigger.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select tgname, tgtype, tgenabled from pg_trigger where tgrelid = 'tc_v2'::regclass and not tgisinternal" >> trigger.txt
  echo "an insert with returning:" >> trigger.txt
  psql -w -c "insert into tc_v2 (id, note) values (6, 'six') returning id, note, extra" >> trigger.txt 2>&1
  echo "exit $?" >> trigger.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from tc_t1) as tc_t1_rows, (select count(*) from tc_log) as tc_log_rows" >> trigger.txt
  psql -w -q -c "delete from tc_t1" -c "delete from tc_log"
  echo "five rows in one statement:" >> trigger.txt
  psql -w -c "insert into tc_v2 (id, note) select g, 'n' from generate_series(1, 5) g" >> trigger.txt 2>&1
  echo "exit $?" >> trigger.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from tc_t1) as tc_t1_rows, (select count(*) from tc_log) as tc_log_rows" >> trigger.txt
  psql -w -q -c "delete from tc_t1" -c "delete from tc_log"
  echo "a file loaded through it:" >> trigger.txt
  cat tc.tsv >> trigger.txt
  psql -w -c "copy tc_v2 (id, note) from stdin" < tc.tsv >> trigger.txt 2>&1
  echo "exit $?" >> trigger.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from tc_t1) as tc_t1_rows, (select count(*) from tc_log) as tc_log_rows" >> trigger.txt
  psql -w -q -c "delete from tc_t1" -c "delete from tc_log"
  echo "one statement with one call to nextval:" > once.txt
  psql -w -c "insert into tc_v2 (id, note) values (nextval('tc_s1'), 'seq')" >> once.txt 2>&1
  echo "exit $?" >> once.txt
  psql -w -d learner -tA -F '|' -c "select 'tc_t1' as rel, id from tc_t1 union all select 'tc_log', id from tc_log order by 1, 2" >> once.txt
  echo "where the sequence got to:" >> once.txt
  psql -w -d learner -tAc "select last_value from tc_s1" >> once.txt
  psql -w -q -c "delete from tc_t1" -c "delete from tc_log"
  echo "a rule beside the trigger:" >> once.txt
  psql -w -c "create rule tc_rw as on insert to tc_v2 do instead insert into tc_t1 values (new.id, new.note)" >> once.txt 2>&1
  psql -w -c "insert into tc_v2 (id, note) values (8, 'eight')" >> once.txt 2>&1
  echo "exit $?" >> once.txt
  echo "which of them ran:" >> once.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from tc_t1) as tc_t1_rows, (select count(*) from tc_log) as tc_log_rows" >> once.txt
  mysql learner -e "drop view if exists tc_v1, tc_v2; drop table if exists tc_t1, tc_t2" 2>/dev/null
  mysql learner -e "create table tc_t1 (id int primary key, note varchar(20)); create table tc_t2 (id int primary key, extra varchar(20)); insert into tc_t2 values (1, 'e1'), (2, 'e2'); create view tc_v1 as select id, note from tc_t1; create view tc_v2 as select a.id, a.note, b.extra from tc_t1 a join tc_t2 b on b.id = a.id"
  echo "what MySQL says about its views:" > others.txt
  mysql learner -e "select table_name, is_updatable from information_schema.views where table_schema = 'learner' and table_name like 'tc#_%' escape '#' order by table_name" >> others.txt
  echo "writing through both of them:" >> others.txt
  mysql learner -e "insert into tc_v1 values (1, 'one'); insert into tc_v2 (id, note) values (2, 'two')" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  mysql learner -e "select id, note from tc_t1 order by id" >> others.txt
  echo "attaching something to the view:" >> others.txt
  mysql learner -e "create trigger tc_tr1 instead of insert on tc_v2 for each row set @x = 1" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  mysql learner -e "create trigger tc_tr1 before insert on tc_v2 for each row set @x = 1" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  mysql learner -e "drop view tc_v1, tc_v2; drop table tc_t1, tc_t2" 2>/dev/null
  sqlite3 tc.db "create table tc_t1 (id integer primary key, note text)" "create table tc_t2 (id integer primary key, extra text)" "insert into tc_t2 values (1, 'e1'), (2, 'e2')" "create view tc_v1 as select a.id, a.note, b.extra from tc_t1 a join tc_t2 b on b.id = a.id"
  echo "what SQLite says about a write to a view:" >> others.txt
  sqlite3 tc.db "insert into tc_v1 (id, note) values (1, 'one')" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  echo "with an instead of trigger:" >> others.txt
  sqlite3 tc.db "create trigger tc_tr1 instead of insert on tc_v1 begin insert into tc_t1 values (new.id, new.note); end" >> others.txt 2>&1
  sqlite3 tc.db "insert into tc_v1 (id, note) values (1, 'one')" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  sqlite3 tc.db "select type, name, tbl_name from sqlite_master where type = 'trigger'" >> others.txt
  echo "two rows in one statement:" >> others.txt
  sqlite3 tc.db "insert into tc_v1 (id, note) select 5, 'five' union all select 6, 'six'" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  sqlite3 tc.db "select count(*) as n from tc_t1" >> others.txt
  psql -w -q -c "drop view tc_v1, tc_v2 cascade" -c "drop table tc_t1, tc_t2, tc_log cascade" -c "drop sequence tc_s1" -c "drop function tc_ins()" 2>/dev/null
  echo "relations left:" >> others.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'tc#_%' escape '#'" >> others.txt
checks:
  - name: "what a rule will not let you do"
    run: cd /home/learner/lab/dr-trigger && test -s forbid.txt && cat forbid.txt
    expect: |
      on conflict:
      ERROR:  INSERT with ON CONFLICT clause cannot be used with table that has INSERT or UPDATE rules
      exit 1
      merge:
      ERROR:  cannot execute MERGE on relation "tc_v1"
      DETAIL:  MERGE is not supported for relations with rules.
      exit 1
      copy:
      ERROR:  cannot copy to view "tc_v1"
      HINT:  To enable copying to a view, provide an INSTEAD OF INSERT trigger.
      exit 1
      the check option:
      ERROR:  WITH CHECK OPTION is supported only on automatically updatable views
      HINT:  Views that do not select from a single table or view are not automatically updatable.
      exit 1
  - name: "the same job with a trigger"
    run: cd /home/learner/lab/dr-trigger && test -s trigger.txt && cat trigger.txt
    expect: |
      the function:
      create function tc_ins() returns trigger language plpgsql as $$
      begin
        insert into tc_t1 values (new.id, new.note);
        insert into tc_log values (new.id, 'trigger');
        return new;
      end;
      $$;
      the trigger:
      CREATE TRIGGER
      tc_tr1|69|O
      an insert with returning:
       id | note | extra 
      ----+------+-------
        6 | six  | 
      (1 row)

      INSERT 0 1
      exit 0
      1|1
      five rows in one statement:
      INSERT 0 5
      exit 0
      5|5
      a file loaded through it:
      11	c11
      12	c12
      COPY 2
      exit 0
      2|2
  - name: "once per row, and which one wins"
    run: cd /home/learner/lab/dr-trigger && test -s once.txt && cat once.txt
    expect: |
      one statement with one call to nextval:
      INSERT 0 1
      exit 0
      tc_log|1
      tc_t1|1
      where the sequence got to:
      1
      a rule beside the trigger:
      CREATE RULE
      INSERT 0 1
      exit 0
      which of them ran:
      1|0
  - name: "the same job in the other two engines"
    run: cd /home/learner/lab/dr-trigger && test -s others.txt && cat others.txt
    expect: |
      what MySQL says about its views:
      TABLE_NAME	IS_UPDATABLE
      tc_v1	YES
      tc_v2	YES
      writing through both of them:
      exit 0
      id	note
      1	one
      2	two
      attaching something to the view:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'instead of insert on tc_v2 for each row set @x = 1' at line 1
      exit 1
      ERROR 1347 (HY000) at line 1: 'learner.tc_v2' is not BASE TABLE
      exit 1
      what SQLite says about a write to a view:
      Error: in prepare, cannot modify tc_v1 because it is a view
      exit 1
      with an instead of trigger:
      exit 0
      trigger|tc_tr1|tc_v1
      two rows in one statement:
      exit 0
      3
      relations left:
      0
```
