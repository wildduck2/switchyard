---
id: with-check-option
title: "WITH CHECK OPTION"
summary: "A write through a view can produce a row the view cannot see. WITH CHECK OPTION refuses those writes, LOCAL and CASCADED decide how far up a chain of views the condition is checked, and none of it is a constraint: it binds writes through the view and nothing else."
minutes: 40
objectives:
  - Watch a write through a plain view produce a row the view cannot see
  - Add WITH CHECK OPTION and read it back from the catalog and from reloptions
  - Read the error a refused write prints, including the failing row
  - Know why a null in a filtered column is refused
  - Tell LOCAL from CASCADED on a chain of views, and read which view refused
  - Change or remove a check option with ALTER VIEW
  - Know that an inner view's own check option is enforced either way
  - Say why WITH CHECK OPTION needs an automatically updatable view
  - Tell a check option from a check constraint, and say which one a direct write meets
  - Reproduce the behaviour in MySQL, and build it out of a trigger in SQLite
sources:
  - title: "PostgreSQL CREATE VIEW"
    url: https://www.postgresql.org/docs/18/sql-createview.html
  - title: "PostgreSQL ALTER VIEW"
    url: https://www.postgresql.org/docs/18/sql-alterview.html
resources:
  - title: "PostgreSQL CHECK constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
    kind: reference
  - title: "MySQL view check option"
    url: https://dev.mysql.com/doc/refman/8.4/en/view-check-option.html
    kind: reference
  - title: "SQLite RAISE in a trigger"
    url: https://sqlite.org/lang_createtrigger.html
    kind: reference
---

The last lesson ended on a loose end. A write through a view is rewritten into a write against the
table, and the rewriting does not care whether the row it produces is one the view would show. So
an insert can put a row into the table through a view that will never see it again, and an update
can move a row out of the view that was updating it. Both statements report success.

WITH CHECK OPTION closes that. It is a clause on CREATE VIEW, and it means every row a write
through this view produces must satisfy the view's own WHERE clause. If it does not, the statement
fails. Nothing else about the view changes: reads are unaffected, the definition is unaffected, and
a write that goes straight to the table is unaffected, which is the part people get wrong.

This lesson watches the hole, closes it, and then takes apart the two words that decide how far the
checking goes when views are stacked on views.

## A write that leaves the view

Four orders, two in the north, and a view of the northern ones with no check option.

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE wc_t (id int PRIMARY KEY, customer text, amount numeric(10,2), region text)"
$ psql -q -c "INSERT INTO wc_t VALUES (1, 'c1', 100.00, 'north'), (2, 'c2', 200.00, 'north'), (3, 'c3', 30.00, 'south'), (4, 'c4', 40.00, 'south')"
$ psql -q -c "CREATE VIEW wc_plain AS SELECT id, customer, amount, region FROM wc_t WHERE region = 'north'"
$ psql -tAc "select count(*) from wc_plain"
2
```

Two rows. Now insert a southern order through it.

```console runnable
$ psql -c "INSERT INTO wc_plain VALUES (5, 'c5', 50.00, 'south')"
INSERT 0 1
$ psql -tAc "select count(*) from wc_plain"
2
$ psql -tA -F '|' -c "select id, region from wc_t where id = 5"
5|south
```

The insert succeeded and the view still shows two rows. The row is in the table, in the south, put
there by a statement against a view that cannot read it back. Nothing is corrupt and nothing warned
anybody.

An update can do the same thing to a row that was visible.

```console runnable
$ psql -c "UPDATE wc_plain SET region = 'south' WHERE id = 1"
UPDATE 1
$ psql -tA -F '|' -c "select id, region from wc_t where id = 1"
1|south
$ psql -tAc "select count(*) from wc_plain"
1
```

UPDATE 1, and now the view shows one row instead of two. The row left through the statement that
was updating it, which is the version of this that hurts: an application that updates a row and
then reads it back through the same view gets nothing, and the row is fine.

```console runnable
$ psql -q -c "UPDATE wc_t SET region = 'north' WHERE id IN (1, 5)" -c "DELETE FROM wc_t WHERE id = 5"
```

## The clause

Put the two rows back and build the same view with the clause on the end.

```console runnable
$ psql -c "CREATE VIEW wc_v AS SELECT id, customer, amount, region FROM wc_t WHERE region = 'north' WITH CHECK OPTION"
CREATE VIEW
$ psql -tA -F '|' -c "select table_name, check_option, is_updatable from information_schema.views where table_name in ('wc_plain', 'wc_v') order by table_name"
wc_plain|NONE|YES
wc_v|CASCADED|YES
```

The check option shows up in information_schema.views as CASCADED, which is what a bare WITH CHECK
OPTION means: the standard's default is CASCADED, not LOCAL, and it matters as soon as views are
stacked. The plain view says NONE. Both are still updatable, because a check option does not change
that. [[the-catalogs]]

In the PostgreSQL catalog it is a relation option rather than a column of its own.

```console runnable
$ psql -tA -F '|' -c "select relname, reloptions from pg_class where relname in ('wc_plain', 'wc_v') order by relname"
wc_plain|
wc_v|{check_option=cascaded}
```

## What it refuses

The same southern insert, through the view with the clause.

```console runnable
$ psql -c "INSERT INTO wc_v VALUES (6, 'c6', 60.00, 'south')" 2>&1 | head -3
ERROR:  new row violates check option for view "wc_v"
DETAIL:  Failing row contains (6, c6, 60.00, south).
```

The error names the view whose condition failed and the DETAIL shows the whole row, including the
columns the statement did not name. Make the row northern and it goes in.

```console runnable
$ psql -c "INSERT INTO wc_v VALUES (6, 'c6', 60.00, 'north')"
INSERT 0 1
```

An update that moves the row out is refused in the same words.

```console runnable
$ psql -c "UPDATE wc_v SET region = 'south' WHERE id = 6" 2>&1 | head -3
ERROR:  new row violates check option for view "wc_v"
DETAIL:  Failing row contains (6, c6, 60.00, south).
```

The failing row in that DETAIL is the row as it would have been after the update, which is the only
useful thing to print and worth recognising when the statement changed one column of several.

An update that leaves the row inside the view is fine.

```console runnable
$ psql -c "UPDATE wc_v SET amount = 65.00 WHERE id = 6"
UPDATE 1
$ psql -tA -F '|' -c "select id, amount, region from wc_v order by id"
1|100.00|north
2|200.00|north
6|65.00|north
```

## A null is not true

The view filters on a region of north. An insert that does not mention the region at all produces a
row whose region is null.

```console runnable
$ psql -c "INSERT INTO wc_v (id, customer, amount) VALUES (7, 'c7', 70.00)" 2>&1 | head -3
ERROR:  new row violates check option for view "wc_v"
DETAIL:  Failing row contains (7, c7, 70.00, null).
```

Refused, and the DETAIL shows why: the region is null, and null equals north is not true. This is
the one place where a check option and a check constraint behave differently on the same condition.
A CHECK constraint passes when its condition is unknown, deliberately, so that a null column does
not have to satisfy anything. A check option requires the view's condition to be true, because the
question it is asking is whether the row would be visible, and a row whose filter is unknown is not
visible. [[filtering-in-depth]]

## A row the view cannot see is not touched at all

The check option is about the rows a write produces, not the rows it finds. Order 3 is in the south,
so the view does not show it, and an update aimed at it is not an error.

```console runnable
$ psql -c "UPDATE wc_v SET region = 'south' WHERE id = 3" 2>&1 | head -2
UPDATE 0
$ psql -tA -F '|' -c "select id, region from wc_t where id = 3"
3|south
```

UPDATE 0, and the row is untouched. That is the behaviour from the last lesson - the view's WHERE
clause is ANDed with yours - and it is unchanged by the check option. A statement that finds nothing
has produced no rows to check.

```console runnable
$ psql -q -c "DELETE FROM wc_t WHERE id = 6"
```

## LOCAL and CASCADED

The two words only differ when a view selects from another view. Build an inner view with a filter
of its own and no check option, then two outer views over it that differ in one word.

```console runnable
$ psql -q -c "CREATE VIEW wc_in AS SELECT id, customer, amount, region FROM wc_t WHERE amount > 50"
$ psql -c "CREATE VIEW wc_lo AS SELECT id, customer, amount, region FROM wc_in WHERE region = 'north' WITH LOCAL CHECK OPTION"
CREATE VIEW
$ psql -c "CREATE VIEW wc_ca AS SELECT id, customer, amount, region FROM wc_in WHERE region = 'north' WITH CASCADED CHECK OPTION"
CREATE VIEW
$ psql -tA -F '|' -c "select table_name, check_option from information_schema.views where table_name like 'wc_%' order by table_name"
wc_ca|CASCADED
wc_in|NONE
wc_lo|LOCAL
wc_plain|NONE
wc_v|CASCADED
```

Five views now: the two plain ones with NONE, the first checked view with CASCADED, and the new pair
with LOCAL and CASCADED. Insert through the LOCAL one a row that satisfies its own filter and
breaks the inner view's.

```console runnable
$ psql -c "INSERT INTO wc_lo VALUES (8, 'c8', 10.00, 'north')"
INSERT 0 1
$ psql -tA -F '|' -c "select id, amount, region from wc_t where id = 8"
8|10.00|north
$ psql -tAc "select count(*) from wc_lo"
2
```

The insert succeeded, the row is in the table, and the view that accepted it shows two rows, which
do not include it. LOCAL checked its own condition, the region, and said nothing about the inner
view's condition on the amount, so the row went through and landed outside both views. LOCAL is
weaker than it looks.

The same insert through the CASCADED one.

```console runnable
$ psql -c "INSERT INTO wc_ca VALUES (9, 'c9', 10.00, 'north')" 2>&1 | head -3
ERROR:  new row violates check option for view "wc_in"
DETAIL:  Failing row contains (9, c9, 10.00, north).
```

Refused, and the error names wc_in, the inner view, because that is the condition that failed.
CASCADED means check this view's condition and the conditions of every view underneath it, so the
message is about whichever one the row broke. A row that satisfies both goes in.

```console runnable
$ psql -c "INSERT INTO wc_ca VALUES (9, 'c9', 90.00, 'north')"
INSERT 0 1
```

And a row that breaks the outer condition is refused by the outer view, with its name in the
message.

```console runnable
$ psql -c "INSERT INTO wc_ca VALUES (10, 'c10', 90.00, 'south')" 2>&1 | head -3
ERROR:  new row violates check option for view "wc_ca"
DETAIL:  Failing row contains (10, c10, 90.00, south).
```

So the name in the error is the view that refused, which on a chain is how you find out which filter
you crossed.

```console runnable
$ psql -q -c "DELETE FROM wc_t WHERE id IN (8, 9)"
```

## Changing it afterwards

A check option is a relation option, so ALTER VIEW can set it, change it and take it away without
touching the definition.

```console runnable
$ psql -c "ALTER VIEW wc_lo SET (check_option = cascaded)"
ALTER VIEW
$ psql -tA -F '|' -c "select table_name, check_option from information_schema.views where table_name = 'wc_lo'"
wc_lo|CASCADED
```

The LOCAL view is a CASCADED view now, and the insert that went through before is refused by the
inner view.

```console runnable
$ psql -c "INSERT INTO wc_lo VALUES (11, 'c11', 10.00, 'north')" 2>&1 | head -2
ERROR:  new row violates check option for view "wc_in"
DETAIL:  Failing row contains (11, c11, 10.00, north).
```

RESET takes the option off, and the catalog goes back to NONE with no relation options at all.

```console runnable
$ psql -c "ALTER VIEW wc_lo RESET (check_option)"
ALTER VIEW
$ psql -tA -F '|' -c "select table_name, check_option, (select reloptions from pg_class where relname = 'wc_lo') from information_schema.views where table_name = 'wc_lo'"
wc_lo|NONE|
```

This is how a check option gets added to a view that is already in production. It is a catalog
change, not a rewrite: no rows are read and nothing is locked for longer than the statement takes.
What it does change is which writes succeed, so it belongs in a migration with the same care as a
constraint. [[migrations]]

## An inner check option is not optional

LOCAL sounds like a way to ignore what is underneath. It is not. If an inner view has a check
option of its own, that option applies to every write that reaches it, whatever the outer view says.

```console runnable
$ psql -q -c "CREATE VIEW wc_inner_chk AS SELECT id, customer, amount, region FROM wc_t WHERE amount > 50 WITH CHECK OPTION"
$ psql -c "CREATE VIEW wc_outer AS SELECT id, customer, amount, region FROM wc_inner_chk WHERE region = 'north' WITH LOCAL CHECK OPTION"
CREATE VIEW
$ psql -c "INSERT INTO wc_outer VALUES (12, 'c12', 10.00, 'north')" 2>&1 | head -3
ERROR:  new row violates check option for view "wc_inner_chk"
DETAIL:  Failing row contains (12, c12, 10.00, north).
```

The outer view says LOCAL and the write was still refused by the inner view, because the inner
view's own clause was checked when the write passed through it. LOCAL and CASCADED decide whether
the outer view checks conditions that are not its own; they cannot switch off a check the inner view
asked for itself.

## It needs an automatically updatable view

A check option has to be checked against the view's condition, which only means something if the
write is being rewritten. Put the clause on a grouped view and the CREATE is refused.

```console runnable
$ psql -c "CREATE VIEW wc_bad AS SELECT customer, sum(amount) AS total FROM wc_t GROUP BY customer WITH CHECK OPTION" 2>&1 | head -3
ERROR:  WITH CHECK OPTION is supported only on automatically updatable views
HINT:  Views containing GROUP BY are not automatically updatable.
```

The error says what is supported and the hint says which rule this view broke, in the same words as
the insert refusals from the last lesson. A view with an INSTEAD OF trigger is in the same position:
the trigger decides what the write does, so there is nothing for a check option to check, and a
trigger that wants the view's filter enforced has to enforce it itself. [[triggers]]

## A check option is not a check constraint

They look similar and they are not the same thing. Put a constraint on the table that allows two
regions.

```console runnable
$ psql -q -c "ALTER TABLE wc_t ADD CONSTRAINT wc_region_chk CHECK (region IN ('north', 'south'))"
$ psql -c "INSERT INTO wc_v VALUES (13, 'c13', 130.00, 'east')" 2>&1 | head -3
ERROR:  new row for relation "wc_t" violates check constraint "wc_region_chk"
DETAIL:  Failing row contains (13, c13, 130.00, east).
```

Through the view, a third region is refused by the constraint rather than by the check option,
because the constraint is checked at the table. The relation in the message is the table and the
name is the constraint's.

The same insert straight to the table is refused in exactly the same way.

```console runnable
$ psql -c "INSERT INTO wc_t VALUES (13, 'c13', 130.00, 'east')" 2>&1 | head -3
ERROR:  new row for relation "wc_t" violates check constraint "wc_region_chk"
DETAIL:  Failing row contains (13, c13, 130.00, east).
```

That is the difference. A constraint binds every write to the table, from any statement, any view
and any session. A check option binds writes that go through one view, and a write that goes round
the view is not checked at all.

```console runnable
$ psql -c "INSERT INTO wc_t VALUES (13, 'c13', 130.00, 'south')"
INSERT 0 1
$ psql -tAc "select count(*) from wc_v"
2
```

A southern row inserted straight into the table is accepted, and the checked view still shows two
rows. Nothing was violated: the check option never promised that the view's rows are all the rows
the table has, only that a write through the view cannot add one it would not show.

So the two are for different jobs. A constraint is for a rule about the data. A check option is for
a rule about an interface - this view is the slice of the table you are allowed to write to, and a
write that would land outside the slice is a bug in the caller. [[constraints]]

```console runnable
$ psql -q -c "DELETE FROM wc_t WHERE id = 13"
```

## What it does not change

RETURNING works as before, and returns the row that passed.

```console runnable
$ psql -tA -F '|' -c "INSERT INTO wc_v VALUES (14, 'c14', 140.00, 'north') RETURNING id, region"
14|north
INSERT 0 1
$ psql -q -c "DELETE FROM wc_t WHERE id = 14"
```

The definition does not mention the clause at all.

```console runnable
$ psql -tA -F '|' -c "select pg_get_viewdef('wc_v'::regclass, true)"
 SELECT id,
    customer,
    amount,
    region
   FROM wc_t
  WHERE region = 'north'::text;
```

That is worth knowing: pg_get_viewdef gives you the query and nothing else, so a script that saves
view definitions and replays them loses every check option unless it reads reloptions as well. The
rule count is unchanged too.

```console runnable
$ psql -tAc "select count(*) from pg_rewrite where ev_class = 'wc_v'::regclass"
1
```

One rule, the _RETURN rule, exactly as a view with no check option has. And the plan of an update
through the checked view is the same as the plan of an update through the plain one.

```console runnable
$ psql -c "EXPLAIN (costs off) UPDATE wc_v SET amount = 1 WHERE id = 1"
                QUERY PLAN
------------------------------------------
 Update on wc_t
   ->  Index Scan using wc_t_pkey on wc_t
         Index Cond: (id = 1)
         Filter: (region = 'north'::text)
(4 rows)
$ psql -c "EXPLAIN (costs off) UPDATE wc_plain SET amount = 1 WHERE id = 1"
                QUERY PLAN
------------------------------------------
 Update on wc_t
   ->  Index Scan using wc_t_pkey on wc_t
         Index Cond: (id = 1)
         Filter: (region = 'north'::text)
(4 rows)
```

Both become an update on the table with the view's filter applied, and neither plan has a node for
the check. The check option is evaluated per row as the rows are produced, which is why it costs
nothing to have on a view nobody writes to. [[explain-and-the-planner]]

## The other engines

MySQL has the same clause, with the same two words, and reports it in the same catalog column.

```console runnable
$ mysql learner -e "drop view if exists wc_m_v, wc_m_in, wc_m_lo; drop table if exists wc_m;"
$ mysql learner -e "create table wc_m (id int primary key, amount decimal(10,2), region varchar(10));"
$ mysql learner -e "insert into wc_m values (1, 100, 'north'), (2, 30, 'south');"
$ mysql learner -e "create view wc_m_v as select id, amount, region from wc_m where region = 'north' with check option;"
$ mysql learner -B -e "select table_name, is_updatable, check_option from information_schema.views where table_schema = 'learner';"
TABLE_NAME	IS_UPDATABLE	CHECK_OPTION
wc_m_v	YES	CASCADED
```

CASCADED from a bare WITH CHECK OPTION, exactly as in PostgreSQL. The refusal is error 1369.

```console runnable
$ mysql learner -e "insert into wc_m_v values (3, 300, 'south');" 2>&1 | head -2
ERROR 1369 (HY000) at line 1: CHECK OPTION failed 'learner.wc_m_v'
```

A row that satisfies the filter goes in, and an update that would move it out is refused with the
same error.

```console runnable
$ mysql learner -e "insert into wc_m_v values (3, 300, 'north'); select row_count();"
row_count()
1
$ mysql learner -e "update wc_m_v set region = 'south' where id = 3;" 2>&1 | head -2
ERROR 1369 (HY000) at line 1: CHECK OPTION failed 'learner.wc_m_v'
$ mysql learner -e "drop view if exists wc_m_v; drop table if exists wc_m;"
```

SQLite has no check option, because it has no automatic updating for the clause to attach to.

```console runnable
$ rm -f ~/lab/wc.db
$ sqlite3 ~/lab/wc.db "create table t (id integer primary key, amount real, region text); insert into t values (1, 100, 'north'), (2, 30, 'south'); create view v as select id, amount, region from t where region = 'north' with check option;" 2>&1 | head -3
Error: in prepare, near "with": syntax error
   id, amount, region from t where region = 'north' with check option;
                                      error here ---^
```

A syntax error on the word with. What SQLite has instead is the trigger from the last lesson plus
RAISE, which is the same rule written out by hand.

```console runnable
$ sqlite3 ~/lab/wc.db "create view v as select id, amount, region from t where region = 'north'; create trigger v_ins instead of insert on v begin select case when new.region <> 'north' then raise(abort, 'row would not be visible in v') end; insert into t values (new.id, new.amount, new.region); end;"
$ sqlite3 ~/lab/wc.db "insert into v values (3, 300, 'south');" 2>&1 | head -2
Error: stepping, row would not be visible in v (19)
```

The message is the one the trigger raised, and the 19 is SQLITE_CONSTRAINT. A row that satisfies the
condition goes through the trigger and into the table.

```console runnable
$ sqlite3 ~/lab/wc.db "insert into v values (3, 300, 'north'); select id, amount, region from t;"
1|100.0|north
2|30.0|south
3|300.0|north
```

It works, and it is worth seeing what it cost: one trigger per statement type, each one repeating
the view's filter in a place where nothing keeps the two in step. That is the argument for the
clause. [[other-engines]]

## Putting it away

```console runnable
$ rm -f ~/lab/wc.db
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
```

WITH CHECK OPTION is the clause that makes a view an interface you can trust in both directions. Its
rule is simple - every row a write through this view produces must satisfy the view's WHERE clause -
and the three things worth remembering are the ones that are easy to get wrong. A bare clause means
CASCADED, so a chain of views is checked all the way down and the error names the view that refused.
A null in a filtered column is a failure, because the question is visibility and not validity. And
it is not a constraint: it binds writes through the view, the table underneath is still free to hold
rows the view will never show, and a write that goes round the view meets nothing.

The next lesson is the other half of this module. So far a view has recomputed its query on every
read, which is cheap to create and expensive to read. A materialized view stores the rows instead,
and everything about it is a trade of one of those for the other.

```quiz
id: wc-hole
question: "A view shows the orders in the north. With no check option, what does an insert of a southern order through that view do?"
options:
  - text: It succeeds, and the row is in the table where the view cannot see it
    correct: true
  - text: It fails, because the row would not satisfy the view's WHERE clause
    correct: false
  - text: It succeeds and the row is visible in the view until the session ends
    correct: false
  - text: It succeeds and the region is silently rewritten to north
    correct: false
explain: "The rewriting turns the statement into an insert on the table and does not consider whether the new row is one the view would show. The row lands in the table, the view still shows what it showed before, and nothing reports anything. That is the hole WITH CHECK OPTION closes."
```
```quiz
id: wc-default
question: "A view is created with a bare WITH CHECK OPTION and no other word. Which option is that?"
options:
  - text: CASCADED, so conditions of the views underneath are checked as well
    correct: true
  - text: LOCAL, so only this view's own condition is checked
    correct: false
  - text: Neither - the bare form is a syntax error and one of the two words is required
    correct: false
  - text: It depends on whether the view selects from a table or from another view
    correct: false
explain: "The standard's default is CASCADED and PostgreSQL follows it, which information_schema.views reports and pg_class stores as check_option=cascaded in reloptions. On a view over a table the two words make no difference; the moment a view is built on another view, the bare form is the stronger one."
```
```quiz
id: wc-error
question: "A write through an outer view with CASCADED is refused because the inner view's condition failed. Which name is in the error?"
options:
  - text: The inner view's, because the error names the view whose condition the row broke
    correct: true
  - text: The outer view's, because that is the view the statement named
    correct: false
  - text: The table's, because that is where the row would have gone
    correct: false
  - text: Both views, in the DETAIL line
    correct: false
explain: "The message is about the condition that failed, so it carries the name of the view that owns that condition. On a chain this is how you find out which filter the row crossed, and the DETAIL shows the row as it would have been so you can see which column did it."
```
```quiz
id: wc-null
question: "A view filters on region = 'north' and has a check option. An insert leaves the region out, so it would be null. What happens?"
options:
  - text: It is refused, because the condition has to be true and null equals north is not
    correct: true
  - text: It succeeds, because a null never violates a condition
    correct: false
  - text: It succeeds and the region is filled in from the view's filter
    correct: false
  - text: It is refused with a not-null violation on the region column
    correct: false
explain: "A CHECK constraint passes when its condition is unknown; a check option requires it to be true. The question a check option asks is whether the row would be visible in the view, and a row whose filter evaluates to null would not be, so it is refused and the DETAIL shows the null."
```
```quiz
id: wc-notfound
question: "A view shows northern orders and has a check option. An UPDATE through it names a southern order. What happens?"
options:
  - text: It reports zero rows and is not an error, because the statement found nothing to produce
    correct: true
  - text: It is refused by the check option, because the row does not satisfy the view's condition
    correct: false
  - text: It updates the row, because the check option only looks at the new value
    correct: false
  - text: It is refused with an error about a row that is not visible
    correct: false
explain: "The view's WHERE clause is still ANDed with the statement's, so an invisible row is never found. A check option examines the rows a write produces, and a statement that produces none has nothing to check. Zero rows updated is the answer, and the row is untouched."
```
```quiz
id: wc-local
question: "An outer view has LOCAL CHECK OPTION and sits on an inner view with a filter and no check option. What does a write through the outer view have to satisfy?"
options:
  - text: The outer view's condition only, so the row can land outside the inner view and outside both
    correct: true
  - text: Both conditions, because the inner view's filter is part of the rewritten statement
    correct: false
  - text: The inner view's condition only, because that is where the table is
    correct: false
  - text: Neither - LOCAL means the check option is recorded but not enforced
    correct: false
explain: "LOCAL checks this view's own condition and nothing else. A row that satisfies the outer filter and breaks the inner one is written, and it is then invisible in the view that accepted it, which makes LOCAL weaker than it sounds. CASCADED is the one that checks the whole chain."
```
```quiz
id: wc-innerown
question: "The inner view has a check option of its own. The outer view says LOCAL. Is the inner condition enforced?"
options:
  - text: Yes - the inner view's clause applies to every write that passes through it
    correct: true
  - text: No - LOCAL on the outer view switches off checking below it
    correct: false
  - text: Only if the outer view is CASCADED
    correct: false
  - text: Only for inserts, not for updates
    correct: false
explain: "LOCAL and CASCADED decide whether a view checks conditions that are not its own. They cannot waive a check another view asked for. A write through the outer view is still a write through the inner view, so the inner view's own clause is checked and the error names it."
```
```quiz
id: wc-constraint
question: "A view of northern orders has a check option. What stops a southern row being inserted straight into the table?"
options:
  - text: Nothing - a check option binds writes through the view and no other statement
    correct: true
  - text: The check option, which is enforced on the table like a constraint
    correct: false
  - text: The check option, but only for sessions that can see the view
    correct: false
  - text: A trigger CREATE VIEW installed on the table for the purpose
    correct: false
explain: "A constraint is a rule about the data and binds every write to the table. A check option is a rule about an interface and binds writes that go through it. The table is free to hold rows the view will never show, and that is not a violation of anything the clause promised."
```
```quiz
id: wc-viewdef
question: "A migration saves view definitions with pg_get_viewdef, drops the views, changes a column and replays the definitions. What is lost?"
options:
  - text: The check options, because pg_get_viewdef returns the query and not the relation options
    correct: true
  - text: Nothing - pg_get_viewdef returns the whole CREATE VIEW statement
    correct: false
  - text: The check options and the column names, both of which live in reloptions
    correct: false
  - text: Only a LOCAL check option, since CASCADED is part of the query
    correct: false
explain: "The definition is the query. A check option is stored in pg_class.reloptions as check_option=local or check_option=cascaded, along with the other view options, and a recipe that reads only pg_get_viewdef replays views that no longer refuse anything. The same applies to the grants and the comments."
```
```mistakes
- mistake: "Assuming a view's filter keeps writes inside the view"
  fix: "It does not. Without the clause an insert can add a row the view will never show and an update can move a row out of the view that was updating it, and both report success. WITH CHECK OPTION is what makes the filter apply to writes."
- mistake: "Writing LOCAL because it sounds safer than CASCADED"
  fix: "LOCAL checks one view's condition and ignores every condition underneath, so a row can satisfy the view you wrote through and still be invisible in it. CASCADED is the default for a reason; choose LOCAL only when you mean that the inner views' filters are somebody else's business."
- mistake: "Expecting a check option to pass a null the way a check constraint does"
  fix: "A constraint passes an unknown condition and a check option requires a true one. An insert that leaves a filtered column out is refused, and the DETAIL shows the null. If the column should be allowed to be null, the view's filter has to say so."
- mistake: "Treating a check option as a constraint on the table"
  fix: "It binds writes through the view only. The table can hold rows the view will never show, other views can write them, and a direct INSERT meets nothing. A rule that has to hold for all the data is a CHECK constraint on the table."
- mistake: "Looking for the problem in the view when the error names the table and a constraint"
  fix: "That is the table's constraint refusing the data after the rewriting worked. A check option failure says new row violates check option for view, and names a view. The two messages look alike and point in opposite directions."
- mistake: "Adding WITH CHECK OPTION to a view with an INSTEAD OF trigger"
  fix: "There is nothing for it to check, because the trigger decides what the write does, and PostgreSQL refuses the clause on any view that is not automatically updatable. A trigger that wants the view's filter enforced has to raise the error itself."
- mistake: "Saving view definitions and replaying them without the options"
  fix: "pg_get_viewdef returns the query only, so the replayed views have no check option and refuse nothing. Read reloptions alongside the definition, or keep the CREATE VIEW statements in version control where the clause is part of the text."
- mistake: "Expecting a refused write to tell you about a row that was already outside the view"
  fix: "A statement that produces no rows produces nothing to check, so an update aimed at a row the view cannot see reports zero rows and no error. The row count is the only sign that the statement did nothing."
- mistake: "Thinking a check option costs something on reads"
  fix: "It costs nothing. The plan of a read is unchanged, the plan of a write is the same update on the table with the view's filter, and the condition is evaluated per produced row. A check option on a view nobody writes to is free."
- mistake: "Porting the clause to SQLite"
  fix: "SQLite has no WITH CHECK OPTION and the word with is a syntax error there. The equivalent is an INSTEAD OF trigger per statement type that tests the condition and calls RAISE, with the view's filter repeated in each one and nothing keeping them in step."
```

## Practice

```task
id: xw-escape
title: "The row that leaves the view"
goal: |
  Work in `/home/learner/lab/views/check/escape`. The table `xw_t (id int PRIMARY KEY, label text,
  region text)` holds four rows, ids 1 to 4, with the odd ones in the north and the even ones in
  the south. The view `xw_plain` selects all three columns where the region is north, with no check
  option.

  Insert row 5, labelled `e5`, in the south, through `xw_plain`. Show that the view did not grow
  and that the row is in the table. Then build `xw_v` over the same filter with a check option, and
  try the same insert through it with id 6 and label `e6`.

  Write four files:

  1. `count.txt`: one line, how many rows `xw_plain` shows after the insert.
  2. `row.txt`: one line, `id|region` for row 5, read from the table.
  3. `err.txt`: two lines, the error and the detail the insert through `xw_v` printed.
  4. `opt.txt`: two lines, `table_name|check_option` for the two views, ordered by name.
folder: /home/learner/lab/views/check/escape
setup: |
  mkdir -p /home/learner/lab/views/check/escape
  rm -f /home/learner/lab/views/check/escape/*.txt
  psql -q -c "DROP VIEW IF EXISTS xw_plain, xw_v" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xw_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xw_t (id int PRIMARY KEY, label text, region text)" 2>/dev/null
  psql -q -c "INSERT INTO xw_t SELECT g, 'e' || g, CASE WHEN g % 2 = 1 THEN 'north' ELSE 'south' END FROM generate_series(1,4) g" 2>/dev/null
  psql -q -c "CREATE VIEW xw_plain AS SELECT id, label, region FROM xw_t WHERE region = 'north'" 2>/dev/null
hints:
  - "The clause goes at the very end of the CREATE VIEW statement, after the query."
  - "Both the error and its detail go to standard error, so redirect both streams."
  - "The catalog column is check_option, and it reads NONE for a view that has none."
checks:
  - name: The view did not grow
    run: cd /home/learner/lab/views/check/escape && test -s count.txt && cat count.txt
    expect: "2"
  - name: The row went into the table anyway
    run: cd /home/learner/lab/views/check/escape && test -s row.txt && cat row.txt
    expect: "5|south"
  - name: The checked view refused the same insert and showed the row
    run: cd /home/learner/lab/views/check/escape && test -s err.txt && cat err.txt
    expect: |
      ERROR:  new row violates check option for view "xw_v"
      DETAIL:  Failing row contains (6, e6, south).
  - name: A bare clause means CASCADED
    run: cd /home/learner/lab/views/check/escape && test -s opt.txt && cat opt.txt
    expect: |
      xw_plain|NONE
      xw_v|CASCADED
solution: |
  cd /home/learner/lab/views/check/escape
  psql -q -c "INSERT INTO xw_plain VALUES (5, 'e5', 'south')"
  psql -q -tAc "select count(*) from xw_plain" > count.txt
  psql -q -tA -F '|' -c "select id, region from xw_t where id = 5" > row.txt
  psql -q -c "CREATE VIEW xw_v AS SELECT id, label, region FROM xw_t WHERE region = 'north' WITH CHECK OPTION"
  psql -c "INSERT INTO xw_v VALUES (6, 'e6', 'south')" 2>&1 | head -2 > err.txt
  psql -q -tA -F '|' -c "select table_name, check_option from information_schema.views where table_name in ('xw_plain', 'xw_v') order by table_name" > opt.txt
  cat count.txt row.txt err.txt opt.txt
```
```task
id: xw-chain
title: "LOCAL and CASCADED on a chain"
goal: |
  Work in `/home/learner/lab/views/check/chain`. The table `xw_c (id int PRIMARY KEY, amount
  numeric(10,2), region text)` holds four rows - ids 1 and 2 are northern with amounts of 100 and
  200, ids 3 and 4 are southern with amounts of 30 and 40. The view `xw_in` selects all three
  columns where the amount is greater than 50, with no check option.

  Build two views over `xw_in`, both selecting all three columns where the region is north - `xw_lo`
  with a LOCAL check option and `xw_ca` with a CASCADED one. Then insert row 8 with an amount of 10
  in the north through `xw_lo`, then row 9 with the same amount and region through `xw_ca`, then row
  10 with an amount of 90 in the south through `xw_ca`. Finally change `xw_lo` to CASCADED with
  ALTER VIEW and try row 11 with an amount of 10 in the north through it.

  Write four files:

  1. `cat.txt`: three lines, `table_name|check_option` for the three views, ordered by name.
  2. `local.txt`: one line, `count|id|region` - how many rows `xw_lo` shows, and the id and region
     of row 8 from the table.
  3. `errs.txt`: two lines, the ERROR line from each of the two refused inserts through `xw_ca`, in
     the order above.
  4. `after.txt`: two lines, the check option `xw_lo` has after the ALTER, then the ERROR line the
     last insert printed.
folder: /home/learner/lab/views/check/chain
setup: |
  mkdir -p /home/learner/lab/views/check/chain
  rm -f /home/learner/lab/views/check/chain/*.txt
  psql -q -c "DROP VIEW IF EXISTS xw_lo, xw_ca, xw_in" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xw_c CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xw_c (id int PRIMARY KEY, amount numeric(10,2), region text)" 2>/dev/null
  psql -q -c "INSERT INTO xw_c VALUES (1, 100.00, 'north'), (2, 200.00, 'north'), (3, 30.00, 'south'), (4, 40.00, 'south')" 2>/dev/null
  psql -q -c "CREATE VIEW xw_in AS SELECT id, amount, region FROM xw_c WHERE amount > 50" 2>/dev/null
hints:
  - "The two words go between WITH and CHECK OPTION."
  - "A scalar subquery in the select list is one way to get a count and a row's columns onto one line."
  - "ALTER VIEW takes the option as a relation option, the way a table takes fillfactor."
checks:
  - name: The three views report three different check options
    run: cd /home/learner/lab/views/check/chain && test -s cat.txt && cat cat.txt
    expect: |
      xw_ca|CASCADED
      xw_in|NONE
      xw_lo|LOCAL
  - name: LOCAL let in a row its own view cannot show
    run: cd /home/learner/lab/views/check/chain && test -s local.txt && cat local.txt
    expect: "2|8|north"
  - name: CASCADED refused both, naming the view whose condition failed
    run: cd /home/learner/lab/views/check/chain && test -s errs.txt && cat errs.txt
    expect: |
      ERROR:  new row violates check option for view "xw_in"
      ERROR:  new row violates check option for view "xw_ca"
  - name: The same insert is refused once the option is changed
    run: cd /home/learner/lab/views/check/chain && test -s after.txt && cat after.txt
    expect: |
      CASCADED
      ERROR:  new row violates check option for view "xw_in"
solution: |
  cd /home/learner/lab/views/check/chain
  psql -q -c "CREATE VIEW xw_lo AS SELECT id, amount, region FROM xw_in WHERE region = 'north' WITH LOCAL CHECK OPTION"
  psql -q -c "CREATE VIEW xw_ca AS SELECT id, amount, region FROM xw_in WHERE region = 'north' WITH CASCADED CHECK OPTION"
  psql -q -tA -F '|' -c "select table_name, check_option from information_schema.views where table_name in ('xw_in', 'xw_lo', 'xw_ca') order by table_name" > cat.txt
  psql -q -c "INSERT INTO xw_lo VALUES (8, 10.00, 'north')"
  psql -q -tA -F '|' -c "select (select count(*) from xw_lo), id, region from xw_c where id = 8" > local.txt
  psql -c "INSERT INTO xw_ca VALUES (9, 10.00, 'north')" 2>&1 | grep '^ERROR' > errs.txt
  psql -c "INSERT INTO xw_ca VALUES (10, 90.00, 'south')" 2>&1 | grep '^ERROR' >> errs.txt
  psql -q -c "ALTER VIEW xw_lo SET (check_option = cascaded)"
  psql -q -tAc "select check_option from information_schema.views where table_name = 'xw_lo'" > after.txt
  psql -c "INSERT INTO xw_lo VALUES (11, 10.00, 'north')" 2>&1 | grep '^ERROR' >> after.txt
  cat cat.txt local.txt errs.txt after.txt
```
```task
id: xw-not-a-constraint
title: "A check option is not a constraint"
goal: |
  Work in `/home/learner/lab/views/check/constraint`. The table `xw_k (id int PRIMARY KEY, region
  text)` holds two rows - 1 in the north and 2 in the south - and carries a check constraint called
  `xw_region_chk` that allows the regions north and south. The view `xw_kv` selects both columns
  where the region is north, with a check option.

  Through the view, try row 3 in the region `east`, then row 3 in the south, then row 4 with the
  region left out of the statement. Then insert row 5 in the south straight into the table.

  Write four files:

  1. `cerr.txt`: one line, the ERROR from the insert of the eastern row.
  2. `verr.txt`: one line, the ERROR from the insert of the southern row.
  3. `null.txt`: one line, the DETAIL from the insert that left the region out.
  4. `direct.txt`: one line, `table|view` - the number of rows in the table and in the view after
     the direct insert.
folder: /home/learner/lab/views/check/constraint
setup: |
  mkdir -p /home/learner/lab/views/check/constraint
  rm -f /home/learner/lab/views/check/constraint/*.txt
  psql -q -c "DROP VIEW IF EXISTS xw_kv" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xw_k CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xw_k (id int PRIMARY KEY, region text)" 2>/dev/null
  psql -q -c "INSERT INTO xw_k VALUES (1, 'north'), (2, 'south')" 2>/dev/null
  psql -q -c "ALTER TABLE xw_k ADD CONSTRAINT xw_region_chk CHECK (region IN ('north', 'south'))" 2>/dev/null
  psql -q -c "CREATE VIEW xw_kv AS SELECT id, region FROM xw_k WHERE region = 'north' WITH CHECK OPTION" 2>/dev/null
hints:
  - "One of the three refusals comes from the table and names a constraint, and two come from the view."
  - "An insert that does not name a column produces a null in it, and a null is not true."
  - "Two scalar subqueries in one select list give you two counts on one line."
checks:
  - name: The constraint refused the region it does not allow
    run: cd /home/learner/lab/views/check/constraint && test -s cerr.txt && cat cerr.txt
    expect: |
      ERROR:  new row for relation "xw_k" violates check constraint "xw_region_chk"
  - name: The check option refused the region the view does not show
    run: cd /home/learner/lab/views/check/constraint && test -s verr.txt && cat verr.txt
    expect: |
      ERROR:  new row violates check option for view "xw_kv"
  - name: A missing region is a failure, not a pass
    run: cd /home/learner/lab/views/check/constraint && test -s null.txt && cat null.txt
    expect: |
      DETAIL:  Failing row contains (4, null).
  - name: A write straight to the table met nothing
    run: cd /home/learner/lab/views/check/constraint && test -s direct.txt && cat direct.txt
    expect: "3|1"
solution: |
  cd /home/learner/lab/views/check/constraint
  psql -c "INSERT INTO xw_kv VALUES (3, 'east')" 2>&1 | grep '^ERROR' > cerr.txt
  psql -c "INSERT INTO xw_kv VALUES (3, 'south')" 2>&1 | grep '^ERROR' > verr.txt
  psql -c "INSERT INTO xw_kv (id) VALUES (4)" 2>&1 | grep '^DETAIL' > null.txt
  psql -q -c "INSERT INTO xw_k VALUES (5, 'south')"
  psql -q -tA -F '|' -c "select (select count(*) from xw_k), (select count(*) from xw_kv)" > direct.txt
  cat cerr.txt verr.txt null.txt direct.txt
```
