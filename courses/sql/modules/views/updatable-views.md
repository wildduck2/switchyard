---
id: updatable-views
title: "Updatable views"
summary: "An INSERT, UPDATE or DELETE on a simple view is rewritten into the same statement on the table underneath. PostgreSQL will do that automatically for a view over one table with no DISTINCT, GROUP BY, LIMIT, set operation, CTE or window function, the catalog says which views qualify, and an INSTEAD OF trigger covers the rest."
minutes: 45
objectives:
  - Insert, update and delete through a simple view
  - Read is_updatable and is_insertable_into out of information_schema.views
  - Read the bitmask pg_relation_is_updatable returns and say what the bits are
  - Find the columns of a view that cannot be written to, and why
  - Name the seven things that stop a view being automatically updatable
  - Read the DETAIL line each refusal prints and match it to the rule
  - Watch a write through a filtered view touch only the rows the view shows
  - Give a view its own column default with ALTER VIEW
  - Make a non-updatable view insertable with an INSTEAD OF trigger
  - Say what MySQL and SQLite allow a write through a view to do
sources:
  - title: "PostgreSQL updatable views"
    url: https://www.postgresql.org/docs/18/sql-createview.html
  - title: "PostgreSQL CREATE TRIGGER"
    url: https://www.postgresql.org/docs/18/sql-createtrigger.html
resources:
  - title: "PostgreSQL information_schema.views"
    url: https://www.postgresql.org/docs/18/infoschema-views.html
    kind: reference
  - title: "PostgreSQL pg_relation_is_updatable"
    url: https://www.postgresql.org/docs/18/functions-info.html
    kind: reference
  - title: "PostgreSQL rules versus triggers"
    url: https://www.postgresql.org/docs/18/rules-triggers.html
    kind: reference
  - title: "MySQL updatable views"
    url: https://dev.mysql.com/doc/refman/8.4/en/view-updatability.html
    kind: reference
  - title: "SQLite CREATE TRIGGER"
    url: https://sqlite.org/lang_createtrigger.html
    kind: reference
---

A view is a query, and a query has no rows of its own, so writing to a view means writing to
something else. PostgreSQL will do that for you when it can work out what the write means. For a
view that selects some columns of one table, with a WHERE clause and nothing else, an INSERT on the
view becomes an INSERT on the table, an UPDATE becomes an UPDATE, and a DELETE becomes a DELETE.
Nothing is stored on the view and no trigger is involved: the rewriter turns the statement into one
against the table before the planner sees it.

When the query is more complicated than that, the write has no single meaning. An insert into a
view that groups by customer would have to invent the rows the sum came from; an insert into a view
that joins two tables would have to decide which table the new row goes in. PostgreSQL does not
guess. It refuses, names the construct that stopped it, and tells you that an INSTEAD OF trigger
would let you define the write yourself.

This lesson writes through a simple view, reads the catalog columns that say in advance whether a
write will work, goes through the seven constructs that disqualify a view one at a time, and then
takes a view that cannot be written to and makes it insertable with a trigger.

## A write that goes through

A table of orders with a status, and a view of the open ones.

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE uv_t (id int PRIMARY KEY, customer text NOT NULL, amount numeric(10,2) CHECK (amount > 0), status text DEFAULT 'open')"
$ psql -q -c "INSERT INTO uv_t SELECT g, 'c' || g, g * 10, CASE WHEN g % 2 = 0 THEN 'paid' ELSE 'open' END FROM generate_series(1,10) g"
$ psql -q -c "CREATE TABLE uv_c (id int PRIMARY KEY, note text)"
$ psql -q -c "INSERT INTO uv_c VALUES (1, 'first'), (2, 'second'), (3, 'third')"
```

The second table is there for a join later in the lesson and has nothing to do with the view yet.

```console runnable
$ psql -c "CREATE VIEW uv_open AS SELECT id, customer, amount FROM uv_t WHERE status = 'open'"
CREATE VIEW
$ psql -tA -F '|' -c "select * from uv_open order by id"
1|c1|10.00
3|c3|30.00
5|c5|50.00
7|c7|70.00
9|c9|90.00
```

Five open orders, the odd-numbered ones. Now insert through the view.

```console runnable
$ psql -c "INSERT INTO uv_open (id, customer, amount) VALUES (11, 'c11', 110)"
INSERT 0 1
$ psql -tA -F '|' -c "select id, customer, amount, status from uv_t where id = 11"
11|c11|110.00|open
```

The tag is the one an insert on a table prints. The row is in the table, and its status is open -
not because the view's WHERE clause said so, but because the table's column default did. The view
names three columns and the insert named those three; the fourth was filled in by the table.

An update and a delete go the same way. [[writing-data]]

```console runnable
$ psql -c "UPDATE uv_open SET amount = 120 WHERE id = 11"
UPDATE 1
$ psql -tA -F '|' -c "select id, amount from uv_open where id = 11"
11|120.00
$ psql -c "DELETE FROM uv_open WHERE id = 11"
DELETE 1
$ psql -tAc "select count(*) from uv_t where id = 11"
0
```

RETURNING works as well, and returns the view's columns.

```console runnable
$ psql -tA -F '|' -c "INSERT INTO uv_open (id, customer, amount) VALUES (12, 'c12', 130) RETURNING id, customer, amount"
12|c12|130.00
INSERT 0 1
```

## A write sees what the view sees

The view's WHERE clause is part of the rewritten statement, so a write through the view can only
reach the rows the view shows. Order 2 is paid, so the view does not have it.

```console runnable
$ psql -c "DELETE FROM uv_open WHERE id = 2"
DELETE 0
$ psql -tA -F '|' -c "select id, status from uv_t where id = 2"
2|paid
```

DELETE 0, and the row is still there. The WHERE clause of your DELETE was ANDed with the view's,
which is the behaviour you want and also the thing to remember before writing a cleanup script
against a filtered view.

## What the catalog says before you try

information_schema.views carries five columns about writing. Three of them are about the automatic
rewriting and two are about triggers. [[the-catalogs]]

```console runnable
$ psql -tA -F '|' -c "select is_updatable, is_insertable_into, is_trigger_updatable, is_trigger_insertable_into, is_trigger_deletable from information_schema.views where table_name = 'uv_open'"
YES|YES|NO|NO|NO
```

YES to being updatable and insertable, NO to all three trigger columns, because this view has no
triggers. The standard splits updatable from insertable because a view can be one and not the
other, and the two trigger columns answer the same question for a view that has an INSTEAD OF
trigger instead of a rewrite.

The PostgreSQL function behind those columns answers with a bitmask.

```console runnable
$ psql -tAc "select pg_relation_is_updatable('uv_open'::regclass, true)"
28
$ psql -tAc "select pg_relation_is_updatable('uv_t'::regclass, true)"
28
```

Twenty-eight for the view, and twenty-eight for the table as well. The bits are 4 for UPDATE, 8 for
INSERT and 16 for DELETE, so 28 is all three, and a table gets the same answer because the question
is what statements will work, not what kind of object this is. The second argument says whether
INSTEAD OF triggers may count; pass false and only the automatic rewriting is considered.

Every column of a simple view can be written to.

```console runnable
$ psql -tA -F '|' -c "select column_name, is_updatable from information_schema.columns where table_name = 'uv_open' order by ordinal_position"
id|YES
customer|YES
amount|YES
```

## A column that is not a column

Updatability is per column as well as per view, because a view can mix columns of the table with
expressions over them.

```console runnable
$ psql -c "CREATE VIEW uv_calc AS SELECT id, customer, amount, amount * 1.2 AS with_tax FROM uv_t"
CREATE VIEW
$ psql -tA -F '|' -c "select column_name, is_updatable from information_schema.columns where table_name = 'uv_calc' order by ordinal_position"
id|YES
customer|YES
amount|YES
with_tax|NO
$ psql -tA -F '|' -c "select is_updatable, is_insertable_into from information_schema.views where table_name = 'uv_calc'"
YES|YES
```

Three YES and one NO. The view as a whole is still updatable and insertable: it selects from one
table and breaks none of the rules. It is the with_tax column that cannot be written, because there
is nothing to write it to.

Naming it in an insert is an error, and so is naming it in an update.

```console runnable
$ psql -c "INSERT INTO uv_calc (id, customer, amount, with_tax) VALUES (13, 'c13', 140, 168)" 2>&1 | head -3
ERROR:  cannot insert into column "with_tax" of view "uv_calc"
DETAIL:  View columns that are not columns of their base relation are not updatable.
$ psql -c "UPDATE uv_calc SET with_tax = 1 WHERE id = 1" 2>&1 | head -3
ERROR:  cannot update column "with_tax" of view "uv_calc"
DETAIL:  View columns that are not columns of their base relation are not updatable.
```

The DETAIL is the same for both, and it is the whole explanation: a view column that is not a
column of the base relation is not updatable. Leave it out and the insert works, with the expression
computed from what you did write.

```console runnable
$ psql -c "INSERT INTO uv_calc (id, customer, amount) VALUES (13, 'c13', 140)"
INSERT 0 1
$ psql -tA -F '|' -c "select id, amount, with_tax from uv_calc where id = 13"
13|140.00|168.000
```

A hundred and forty times 1.2, to three decimal places because that is what numeric multiplication
produces. A constant in the select list behaves the same way.

```console runnable
$ psql -c "CREATE VIEW uv_const AS SELECT id, customer, 'order'::text AS kind FROM uv_t"
CREATE VIEW
$ psql -tA -F '|' -c "select column_name, is_updatable from information_schema.columns where table_name = 'uv_const' order by ordinal_position"
id|YES
customer|YES
kind|NO
$ psql -c "INSERT INTO uv_const (id, customer) VALUES (14, 'c14')"
INSERT 0 1
$ psql -tA -F '|' -c "select id, customer, kind from uv_const where id = 14"
14|c14|order
```

The kind column is not updatable and the view is still insertable, so an insert that names the two
real columns works and the row reads back with the constant in place.

## The seven things that stop it

A view is automatically updatable when it selects from exactly one table or updatable view, and
contains no WITH, no DISTINCT, no GROUP BY or HAVING, no LIMIT or OFFSET, no set operation, and no
aggregate, window or set-returning function in the select list. Build one view for each of those.

```console runnable
$ psql -q -c "CREATE VIEW uv_d AS SELECT DISTINCT customer FROM uv_t" -c "CREATE VIEW uv_g AS SELECT customer, sum(amount) AS total FROM uv_t GROUP BY customer" -c "CREATE VIEW uv_l AS SELECT id, customer FROM uv_t ORDER BY id LIMIT 5"
$ psql -q -c "CREATE VIEW uv_j AS SELECT t.id, t.customer, c.note FROM uv_t t JOIN uv_c c ON c.id = t.id" -c "CREATE VIEW uv_u AS SELECT id FROM uv_t UNION ALL SELECT id FROM uv_c" -c "CREATE VIEW uv_w AS WITH x AS (SELECT id, customer FROM uv_t) SELECT id, customer FROM x" -c "CREATE VIEW uv_win AS SELECT id, row_number() OVER (ORDER BY id) AS rn FROM uv_t"
```

Now ask the catalog about all of them at once.

```console runnable
$ psql -tA -F '|' -c "select table_name, is_updatable, is_insertable_into from information_schema.views where table_name like 'uv_%' order by table_name"
uv_calc|YES|YES
uv_const|YES|YES
uv_d|NO|NO
uv_g|NO|NO
uv_j|NO|NO
uv_l|NO|NO
uv_open|YES|YES
uv_u|NO|NO
uv_w|NO|NO
uv_win|NO|NO
```

Three YES and seven NO, and no statement had to be attempted to find that out. This query is worth
remembering: it answers the question the application is really asking, which is whether a write
through this view will work, for every view in the schema at once.

Each refusal names the construct. DISTINCT first, with the hint that comes with every one of them.

```console runnable
$ psql -c "INSERT INTO uv_d (customer) VALUES ('c99')" 2>&1 | head -3
ERROR:  cannot insert into view "uv_d"
DETAIL:  Views containing DISTINCT are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
```

The hint names the two ways out, an INSTEAD OF trigger or an unconditional DO INSTEAD rule, and the
rest of this lesson uses the first of them. [[event-triggers-and-rules]]

GROUP BY, which is the one people meet first, because a summary view is the obvious thing to build.
[[grouping-and-aggregates]]

```console runnable
$ psql -c "INSERT INTO uv_g (customer, total) VALUES ('c99', 1)" 2>&1 | head -2
ERROR:  cannot insert into view "uv_g"
DETAIL:  Views containing GROUP BY are not automatically updatable.
```

LIMIT, which disqualifies the view even though the view has one table and no expressions.

```console runnable
$ psql -c "INSERT INTO uv_l (id, customer) VALUES (99, 'c99')" 2>&1 | head -2
ERROR:  cannot insert into view "uv_l"
DETAIL:  Views containing LIMIT or OFFSET are not automatically updatable.
```

A join, for an insert and then for an update, with the same DETAIL both times.

```console runnable
$ psql -c "INSERT INTO uv_j (id, customer, note) VALUES (99, 'c99', 'x')" 2>&1 | head -2
ERROR:  cannot insert into view "uv_j"
DETAIL:  Views that do not select from a single table or view are not automatically updatable.
$ psql -c "UPDATE uv_j SET customer = 'x' WHERE id = 1" 2>&1 | head -2
ERROR:  cannot update view "uv_j"
DETAIL:  Views that do not select from a single table or view are not automatically updatable.
```

Not selecting from a single table or view is the wording, and it covers a join, a subquery in the
FROM clause, and a function call in the FROM clause. A set operation gets its own message.

```console runnable
$ psql -c "INSERT INTO uv_u (id) VALUES (99)" 2>&1 | head -2
ERROR:  cannot insert into view "uv_u"
DETAIL:  Views containing UNION, INTERSECT, or EXCEPT are not automatically updatable.
```

A CTE gets one too, even a CTE that does nothing.

```console runnable
$ psql -c "INSERT INTO uv_w (id, customer) VALUES (99, 'c99')" 2>&1 | head -2
ERROR:  cannot insert into view "uv_w"
DETAIL:  Views containing WITH are not automatically updatable.
```

And a window function in the select list, which is the most surprising of the seven because the
column being written to has nothing to do with it. [[window-functions]]

```console runnable
$ psql -c "INSERT INTO uv_win (id) VALUES (99)" 2>&1 | head -2
ERROR:  cannot insert into view "uv_win"
DETAIL:  Views that return window functions are not automatically updatable.
```

## A view over a view

The rule says one table or updatable view, so a simple view over a simple view is updatable, and
the write goes through both.

```console runnable
$ psql -c "CREATE VIEW uv_open2 AS SELECT id, customer FROM uv_open"
CREATE VIEW
$ psql -tA -F '|' -c "select is_updatable, is_insertable_into from information_schema.views where table_name = 'uv_open2'"
YES|YES
$ psql -c "INSERT INTO uv_open2 (id, customer) VALUES (15, 'c15')"
INSERT 0 1
$ psql -tA -F '|' -c "select id, customer, amount, status from uv_t where id = 15"
15|c15||open
```

The outer view names two columns, so the insert could only name two, and amount came out null
because the table lets it. Everything the view does not mention is the table's business.

## The table still decides

The write ends up at the table, so the table's constraints apply, and the errors name the table and
not the view. A check constraint first. [[constraints]]

```console runnable
$ psql -c "INSERT INTO uv_open (id, customer, amount) VALUES (16, 'c16', -5)" 2>&1 | head -3
ERROR:  new row for relation "uv_t" violates check constraint "uv_t_amount_check"
DETAIL:  Failing row contains (16, c16, -5.00, open).
```

The relation in the message is uv_t, the constraint is the table's, and the failing row includes the
status column the view does not have. Leaving out a column the table requires is refused in the
same way.

```console runnable
$ psql -c "INSERT INTO uv_open (id, amount) VALUES (16, 5)" 2>&1 | head -3
ERROR:  null value in column "customer" of relation "uv_t" violates not-null constraint
DETAIL:  Failing row contains (16, null, 5.00, open).
```

This is worth being clear about, because it decides where to look when a write through a view fails:
a message that names the view is about the view's shape or its rules, and a message that names the
table is about the data.

## A default of the view's own

The table's defaults are in pg_attrdef, one row per column that has one.

```console runnable
$ psql -tA -F '|' -c "select attname, pg_get_expr(adbin, adrelid) from pg_attrdef join pg_attribute on attrelid = adrelid and attnum = adnum where adrelid = 'uv_t'::regclass"
status|'open'::text
```

One row: the status column. A view can have defaults as well, set with ALTER VIEW, and they are
stored in the same place against the view.

```console runnable
$ psql -c "ALTER VIEW uv_open ALTER COLUMN amount SET DEFAULT 42"
ALTER VIEW
$ psql -tA -F '|' -c "select attname, pg_get_expr(adbin, adrelid) from pg_attrdef join pg_attribute on attrelid = adrelid and attnum = adnum where adrelid = 'uv_open'::regclass"
amount|42
```

An insert through the view that leaves amount out now gets 42 from the view rather than nothing from
the table.

```console runnable
$ psql -c "INSERT INTO uv_open (id, customer) VALUES (17, 'c17')"
INSERT 0 1
$ psql -tA -F '|' -c "select id, customer, amount, status from uv_t where id = 17"
17|c17|42.00|open
```

Forty-two for amount, from the view's default, and open for status, from the table's. A view default
is useful exactly when the view is an interface over a table whose defaults you do not want to
change, and it is the only part of a write through a view that the view contributes itself. Take it away again,
so the rest of the lesson sees the table on its own.

```console runnable
$ psql -c "ALTER VIEW uv_open ALTER COLUMN amount DROP DEFAULT"
ALTER VIEW
```

## Making a view writable with a trigger

The grouped view is not insertable and never will be automatically, because there is no way to work
out what row a sum came from. An INSTEAD OF trigger says what the insert means. [[triggers]]

```console runnable
$ printf 'CREATE FUNCTION uv_g_ins() RETURNS trigger AS $fn$\nBEGIN\n  INSERT INTO uv_t (id, customer, amount)\n  VALUES ((SELECT max(id) + 1 FROM uv_t), NEW.customer, NEW.total);\n  RETURN NEW;\nEND;\n$fn$ LANGUAGE plpgsql;\n' > ~/lab/uv_fn.sql
$ cat ~/lab/uv_fn.sql
CREATE FUNCTION uv_g_ins() RETURNS trigger AS $fn$
BEGIN
  INSERT INTO uv_t (id, customer, amount)
  VALUES ((SELECT max(id) + 1 FROM uv_t), NEW.customer, NEW.total);
  RETURN NEW;
END;
$fn$ LANGUAGE plpgsql;
$ psql -q -f ~/lab/uv_fn.sql
```

The function takes the new row, makes up an id, and writes one order with the total as its amount.
Now the trigger.

```console runnable
$ psql -c "CREATE TRIGGER uv_g_ins_t INSTEAD OF INSERT ON uv_g FOR EACH ROW EXECUTE FUNCTION uv_g_ins()"
CREATE TRIGGER
```

Read the catalog again, and the five columns have changed.

```console runnable
$ psql -tA -F '|' -c "select is_updatable, is_insertable_into, is_trigger_updatable, is_trigger_insertable_into from information_schema.views where table_name = 'uv_g'"
NO|NO|NO|YES
```

Still NO for automatically updatable and insertable, because nothing about the view changed, and YES
for is_trigger_insertable_into. The bitmask shows the same split.

```console runnable
$ psql -tA -F '|' -c "select pg_relation_is_updatable('uv_g'::regclass, false), pg_relation_is_updatable('uv_g'::regclass, true)"
0|8
```

Zero without triggers, eight with them, and eight is the INSERT bit on its own: there is an INSTEAD
OF INSERT trigger and nothing else, so an insert will work and an update and a delete will not.

```console runnable
$ psql -c "INSERT INTO uv_g (customer, total) VALUES ('c20', 200)"
INSERT 0 1
$ psql -tA -F '|' -c "select id, customer, amount, status from uv_t where customer = 'c20'"
18|c20|200.00|open
```

The insert reported one row and the trigger wrote it. The id is 18, which is one past the largest id
in the table, and the status is open from the table's default, because the function did not name it.
An update through the same view is still refused, with the DETAIL it had before the trigger existed.

```console runnable
$ psql -c "UPDATE uv_g SET total = 1 WHERE customer = 'c20'" 2>&1 | head -2
ERROR:  cannot update view "uv_g"
DETAIL:  Views containing GROUP BY are not automatically updatable.
```

One last look at the two views side by side, with the rules and the triggers each one has.

```console runnable
$ psql -tA -F '|' -c "select relname, relkind, relhasrules, (select count(*) from pg_trigger where tgrelid = c.oid and not tgisinternal) from pg_class c where relname in ('uv_open', 'uv_g') order by relname"
uv_g|v|t|1
uv_open|v|t|0
```

Both views have rules, because every view does: that is the _RETURN rule from the last lesson. The
grouped view has one trigger as well, and that is the whole difference between a view you can insert
into and a view you cannot.

## The other engines

MySQL rewrites writes through a view much as PostgreSQL does, with its own list of disqualifying
constructs and its own answer in information_schema.

```console runnable
$ mysql learner -e "drop view if exists uv_m_v, uv_m_g, uv_m_j; drop table if exists uv_m_c, uv_m;"
$ mysql learner -e "create table uv_m (id int primary key, customer varchar(10) not null, amount decimal(10,2), status varchar(10) default 'open');"
$ mysql learner -e "insert into uv_m (id, customer, amount, status) values (1, 'c1', 10, 'open'), (2, 'c2', 20, 'paid'), (3, 'c3', 30, 'open');"
$ mysql learner -e "create view uv_m_v as select id, customer, amount from uv_m where status = 'open';"
```

Insert through it and ask for the row count, because the mysql client in batch mode does not print
one.

```console runnable
$ mysql learner -e "insert into uv_m_v (id, customer, amount) values (4, 'c4', 40); select row_count();"
row_count()
1
$ mysql learner -e "select id, customer, amount, status from uv_m where id = 4;"
id	customer	amount	status
4	c4	40.00	open
```

One row, and the status came from the table's default, exactly as in PostgreSQL. A delete aimed at a
row the view does not show reaches nothing.

```console runnable
$ mysql learner -e "delete from uv_m_v where id = 2; select row_count();"
row_count()
0
```

A grouped view is not insertable in MySQL either, and the error number is worth knowing by sight.

```console runnable
$ mysql learner -e "create view uv_m_g as select customer, sum(amount) as total from uv_m group by customer;"
$ mysql learner -e "insert into uv_m_g (customer, total) values ('c9', 1);" 2>&1 | head -2
ERROR 1471 (HY000) at line 1: The target table uv_m_g of the INSERT is not insertable-into
```

Where the two engines part company is the join. Build one.

```console runnable
$ mysql learner -e "create table uv_m_c (id int primary key, note varchar(10));"
$ mysql learner -e "insert into uv_m_c values (1, 'first'), (3, 'third');"
$ mysql learner -e "create view uv_m_j as select t.id, t.customer, c.note from uv_m t join uv_m_c c on c.id = t.id;"
$ mysql learner -B -e "select table_name, is_updatable from information_schema.views where table_schema = 'learner' order by table_name;"
TABLE_NAME	IS_UPDATABLE
uv_m_g	NO
uv_m_j	YES
uv_m_v	YES
```

MySQL says the join view is updatable, which PostgreSQL does not. An update that touches columns of
one table only goes through.

```console runnable
$ mysql learner -e "update uv_m_j set customer = 'cx' where id = 1; select row_count();"
row_count()
1
$ mysql learner -e "select id, customer from uv_m where id = 1;"
id	customer
1	cx
```

One row changed, in the table the column belongs to. MySQL allows an update through a multi-table
view as long as every column being written belongs to one key-preserved table, which is a real
feature and a real thing to be careful with. An insert that spans both tables is refused.

```console runnable
$ mysql learner -e "insert into uv_m_j (id, customer, note) values (9, 'c9', 'x');" 2>&1 | head -2
ERROR 1393 (HY000) at line 1: Can not modify more than one base table through a join view 'learner.uv_m_j'
$ mysql learner -e "drop view if exists uv_m_v, uv_m_g, uv_m_j; drop table if exists uv_m_c, uv_m;"
```

SQLite does none of this. A view there is read-only, full stop.

```console runnable
$ rm -f ~/lab/uv.db
$ sqlite3 ~/lab/uv.db "create table t (id integer primary key, customer text not null, amount real, status text default 'open'); insert into t (customer, amount, status) values ('c1', 10, 'open'), ('c2', 20, 'paid'); create view v as select id, customer, amount from t where status = 'open'; select * from v;"
1|c1|10.0
$ sqlite3 ~/lab/uv.db "insert into v (customer, amount) values ('c3', 30);" 2>&1 | head -2
Error: in prepare, cannot modify v because it is a view
```

No list of constructs and no catalog column, because the answer is always the same. What SQLite does
have is the trigger.

```console runnable
$ sqlite3 ~/lab/uv.db "create trigger v_ins instead of insert on v begin insert into t (customer, amount) values (new.customer, new.amount); end;"
$ sqlite3 ~/lab/uv.db "insert into v (customer, amount) values ('c3', 30); select id, customer, amount, status from t;"
1|c1|10.0|open
2|c2|20.0|paid
3|c3|30.0|open
```

The insert went through the trigger and the row is in the table. An update still fails, because an
INSTEAD OF INSERT trigger says nothing about updates.

```console runnable
$ sqlite3 ~/lab/uv.db "update v set amount = 99 where id = 1;" 2>&1 | head -2
Error: in prepare, cannot modify v because it is a view
$ sqlite3 ~/lab/uv.db "select type, name, tbl_name from sqlite_master where type = 'trigger';"
trigger|v_ins|v
```

One trigger, on the view. So the position across the three engines is that PostgreSQL rewrites what
it can and refuses the rest with a reason, MySQL rewrites slightly more including some joins, and
SQLite rewrites nothing and leaves all of it to triggers. [[other-engines]]

## Putting it away

```console runnable
$ rm -f ~/lab/uv.db ~/lab/uv_fn.sql
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
```

A write through a view is a rewritten write against the table, which is why the simple cases need no
code at all and the complicated ones cannot be guessed. Ask information_schema.views or
pg_relation_is_updatable before relying on either, because both answer in advance and the
alternative is finding out from a failed statement in production. The rules are worth knowing by
heart - one table or updatable view, no WITH, DISTINCT, GROUP BY, HAVING, LIMIT, OFFSET, set
operation or window function, and no writes to a column that is an expression - and the way out when
you break one is an INSTEAD OF trigger that defines the write yourself. [[from-application-code]]

One thing this lesson has carefully not done is stop a write that leaves the view. Inserting an
order with a status of paid through a view of open orders, or updating an order's amount out of the
range a view filters on, both succeed and both make the row vanish from the view that wrote it. The
next lesson is about WITH CHECK OPTION, which is the clause that refuses those.

```quiz
id: uv-rewrite
question: "An INSERT runs against a view that selects three columns of one table. What does PostgreSQL do with it?"
options:
  - text: Rewrites it into an INSERT on the table before planning, with the columns the view named
    correct: true
  - text: Runs an INSTEAD OF trigger that CREATE VIEW installed for this purpose
    correct: false
  - text: Inserts a row into the view, which keeps it until the next refresh
    correct: false
  - text: Refuses it, because a view has no rows to insert into
    correct: false
explain: "Automatic updating is rewriting, the same mechanism that turns a read of a view into a read of its definition. The statement that reaches the planner is an INSERT on the table, so the tag, the row count and the constraint errors are all the table's."
```
```quiz
id: uv-delete
question: "A view shows the orders whose status is open. A DELETE through it names an order that is paid. What happens?"
options:
  - text: It reports zero rows deleted and the order is untouched
    correct: true
  - text: It deletes the order, because the view's WHERE clause only affects reads
    correct: false
  - text: It fails with an error about a row that is not visible in the view
    correct: false
  - text: It deletes the order and the view reports one row, because the row existed when the statement started
    correct: false
explain: "The view's WHERE clause becomes part of the rewritten statement, so it is ANDed with yours. A write through a filtered view can only reach the rows the view shows, which is usually what you want and always worth checking before running a cleanup script against one."
```
```quiz
id: uv-bitmask
question: "pg_relation_is_updatable returns 28 for a view. What does that mean?"
options:
  - text: UPDATE, INSERT and DELETE will all work, because the bits are 4, 8 and 16
    correct: true
  - text: Twenty-eight columns of the view can be written to
    correct: false
  - text: The view is updatable at isolation level 28, an internal code
    correct: false
  - text: Nothing useful - the value is an oid and has to be looked up in the catalog
    correct: false
explain: "The result is a bitmask of the statements that will work, with 4 for UPDATE, 8 for INSERT and 16 for DELETE. A simple view and a plain table both answer 28. A view with only an INSTEAD OF INSERT trigger answers 8 when triggers are included and 0 when they are not."
```
```quiz
id: uv-column
question: "A view selects id, amount and amount * 1.2 AS with_tax from one table. Which writes work?"
options:
  - text: Any write that does not name with_tax, since the view itself is updatable and insertable
    correct: true
  - text: None, because one expression in the select list disqualifies the whole view
    correct: false
  - text: All of them, and a write to with_tax is divided by 1.2 on the way through
    correct: false
  - text: Only reads, because a view with an expression in it is read-only
    correct: false
explain: "Updatability is per column as well as per view. The view selects from one table and breaks none of the rules, so it is updatable, and information_schema.columns reports is_updatable NO for with_tax alone. Naming that column in an insert or an update is the only thing that fails."
```
```quiz
id: uv-rules
question: "Which of these views is automatically updatable?"
options:
  - text: SELECT id, customer FROM orders WHERE status = 'open'
    correct: true
  - text: SELECT DISTINCT customer FROM orders
    correct: false
  - text: SELECT customer, sum(amount) AS total FROM orders GROUP BY customer
    correct: false
  - text: SELECT o.id, c.note FROM orders o JOIN customers c ON c.id = o.id
    correct: false
explain: "The rule is one table or updatable view, with no WITH, DISTINCT, GROUP BY, HAVING, LIMIT, OFFSET, set operation or window function, and no aggregate or set-returning function in the select list. A WHERE clause breaks none of that, and each of the other three breaks exactly one, which the DETAIL line names."
```
```quiz
id: uv-viewview
question: "A simple view selects two columns from another simple view. Can you insert through the outer one?"
options:
  - text: Yes - the rule allows one table or one updatable view, and the write goes through both
    correct: true
  - text: No - a view over a view is never automatically updatable
    correct: false
  - text: Only if both views select every column of the table
    correct: false
  - text: Only with an INSTEAD OF trigger on the outer view
    correct: false
explain: "The single relation the view selects from may itself be an updatable view, and the rewriting is applied again. The insert can only name the columns the outer view has, and everything it does not name is left to the inner view and then to the table."
```
```quiz
id: uv-whichname
question: "A write through a view fails with a message naming the table rather than the view. What does that tell you?"
options:
  - text: The rewriting worked and the data was refused, by a constraint or a not-null column
    correct: true
  - text: The view is not automatically updatable
    correct: false
  - text: The view is out of date and has to be replaced
    correct: false
  - text: The write went to the table directly, bypassing the view
    correct: false
explain: "Messages about the view are about the view - its shape, its columns or its rules. Once the statement has been rewritten, what is running is a write against the table, so a check constraint or a not-null column reports the table's name and shows the failing row with the columns the view does not even have."
```
```quiz
id: uv-trigger
question: "An INSTEAD OF INSERT trigger is added to a grouped view. What does information_schema.views say afterwards?"
options:
  - text: is_insertable_into is still NO and is_trigger_insertable_into is YES
    correct: true
  - text: is_insertable_into becomes YES, because an insert now works
    correct: false
  - text: Both are YES, because the standard does not distinguish them
    correct: false
  - text: Both are still NO, because the standard does not know about triggers
    correct: false
explain: "The two sets of columns answer two different questions. Nothing about the view changed, so the automatic columns still say NO. The trigger columns say what will work because a trigger defines it, and an application that wants to know whether an insert will succeed has to look at both."
```
```quiz
id: uv-engines
question: "The same simple view is built in MySQL and in SQLite. What can you write through each?"
options:
  - text: MySQL rewrites the write like PostgreSQL, SQLite refuses every write until a trigger defines it
    correct: true
  - text: Both rewrite the write, with the same list of disqualifying constructs
    correct: false
  - text: MySQL refuses every write, SQLite rewrites simple ones
    correct: false
  - text: Neither allows writes through a view at all
    correct: false
explain: "MySQL has its own updatability rules and reports the answer in information_schema.views, and it goes further than PostgreSQL by allowing an update through a multi-table view when the columns belong to one key-preserved table. SQLite views are read-only, and an INSTEAD OF trigger is the only way to write through one."
```
```mistakes
- mistake: "Assuming a view is read-only because it is a view"
  fix: "A view over one table with a WHERE clause takes an insert, an update and a delete with no code at all, and RETURNING works too. The whole feature exists so that an application can be given a view instead of a table, so check information_schema.views before writing a trigger you do not need."
- mistake: "Assuming a write through a view will work because reads do"
  fix: "Ten views in a schema and only two of them writable is an ordinary situation. is_updatable and is_insertable_into answer it for every view at once and before any statement is attempted, which is the only sensible place to find out."
- mistake: "Running a cleanup DELETE against a filtered view and reading the row count as a success"
  fix: "The view's WHERE clause is ANDed with yours, so a DELETE that reports zero rows may have aimed at rows the view does not show. That is the safe direction, but it means the rows are still there and nothing said so."
- mistake: "Expecting a view's filter to stop a write that leaves the view"
  fix: "It does not. An insert of a row the view will not show, or an update that moves a row out of it, both succeed and the row disappears from the view that wrote it. WITH CHECK OPTION, in the next lesson, is the clause that refuses them."
- mistake: "Writing to a view column that is an expression"
  fix: "A column that is not a column of the base relation cannot be written, and the error says so for an insert and for an update. The view as a whole is still writable; leave that one column out of the statement and check information_schema.columns if you are not sure which they are."
- mistake: "Reaching for an INSTEAD OF trigger as soon as a write is refused"
  fix: "Read the DETAIL line first. A view that was given LIMIT or DISTINCT it does not need, or a join that could be a subquery in the select list, becomes automatically updatable once the construct is gone, and a rewrite nobody has to maintain beats a trigger that somebody does."
- mistake: "Thinking an INSTEAD OF INSERT trigger makes a view updatable"
  fix: "It makes it insertable. Updates and deletes need their own triggers, which is what the bitmask is telling you when it answers 8 rather than 28, and what is_trigger_updatable says when it stays NO."
- mistake: "Looking for the problem in the view when the error names the table"
  fix: "The rewriting already worked. A check constraint, a not-null column or a foreign key refused the data, and the failing row in the DETAIL includes the columns the view does not expose, which is usually enough to see which default filled one in."
- mistake: "Putting a column default on the table to serve one view"
  fix: "ALTER VIEW ... ALTER COLUMN ... SET DEFAULT gives the view its own default, stored in pg_attrdef against the view, and it applies to writes through that view only. The table's defaults still apply to the columns the view leaves out."
- mistake: "Porting a write through a join view from MySQL"
  fix: "MySQL allows an update through a multi-table view when every column written belongs to one key-preserved table. PostgreSQL refuses a join view outright, so that statement needs an INSTEAD OF trigger, and SQLite needs one for every view and every statement."
```

## Practice

```task
id: xu-through
title: "Writing through a view"
goal: |
  Work in `/home/learner/lab/views/write/through`. The table `xu_t (id int PRIMARY KEY, customer
  text NOT NULL, amount numeric(10,2), status text DEFAULT 'open')` holds six orders, ids 1 to 6,
  with the even ones paid. The view `xu_v` selects `id`, `customer` and `amount` where the status
  is open.

  Insert order 7 for customer `c7` with an amount of 70 through the view, naming those three
  columns and nothing else. Then delete order 2 through the view - it is paid, so the view does not
  show it - and ask the catalog what writes it thinks are possible.

  Write four files:

  1. `row.txt`: one line, `id|customer|amount|status` for order 7, read from the table.
  2. `del.txt`: one line, the tag the DELETE printed.
  3. `cat.txt`: one line, the five writing columns of `information_schema.views` for `xu_v`, in the
     order they appear in that view.
  4. `mask.txt`: one line, what `pg_relation_is_updatable` answers for the view with triggers
     included.
folder: /home/learner/lab/views/write/through
setup: |
  mkdir -p /home/learner/lab/views/write/through
  rm -f /home/learner/lab/views/write/through/*.txt
  psql -q -c "DROP VIEW IF EXISTS xu_v" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xu_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xu_t (id int PRIMARY KEY, customer text NOT NULL, amount numeric(10,2), status text DEFAULT 'open')" 2>/dev/null
  psql -q -c "INSERT INTO xu_t SELECT g, 'c' || g, g * 10, CASE WHEN g % 2 = 0 THEN 'paid' ELSE 'open' END FROM generate_series(1,6) g" 2>/dev/null
  psql -q -c "CREATE VIEW xu_v AS SELECT id, customer, amount FROM xu_t WHERE status = 'open'" 2>/dev/null
hints:
  - "The status column is not in the view, so the insert cannot name it and does not have to."
  - "A command tag is the line psql prints when it is not in quiet mode."
  - "The five columns are is_updatable, is_insertable_into, is_trigger_updatable, is_trigger_insertable_into and is_trigger_deletable."
checks:
  - name: The insert went through and the table filled in the status
    run: cd /home/learner/lab/views/write/through && test -s row.txt && cat row.txt
    expect: "7|c7|70.00|open"
  - name: The delete reached nothing, because the view does not show that order
    run: cd /home/learner/lab/views/write/through && test -s del.txt && cat del.txt
    expect: "DELETE 0"
  - name: The catalog calls the view updatable and knows of no triggers
    run: cd /home/learner/lab/views/write/through && test -s cat.txt && cat cat.txt
    expect: "YES|YES|NO|NO|NO"
  - name: All three write statements are possible
    run: cd /home/learner/lab/views/write/through && test -s mask.txt && cat mask.txt
    expect: "28"
solution: |
  cd /home/learner/lab/views/write/through
  psql -q -c "INSERT INTO xu_v (id, customer, amount) VALUES (7, 'c7', 70)"
  psql -q -tA -F '|' -c "select id, customer, amount, status from xu_t where id = 7" > row.txt
  psql -c "DELETE FROM xu_v WHERE id = 2" > del.txt
  psql -q -tA -F '|' -c "select is_updatable, is_insertable_into, is_trigger_updatable, is_trigger_insertable_into, is_trigger_deletable from information_schema.views where table_name = 'xu_v'" > cat.txt
  psql -q -tAc "select pg_relation_is_updatable('xu_v'::regclass, true)" > mask.txt
  cat row.txt del.txt cat.txt mask.txt
```
```task
id: xu-rules
title: "Which views can be written to"
goal: |
  Work in `/home/learner/lab/views/write/rules`. Two tables are set up for you - `xu_r (id int
  PRIMARY KEY, customer text, amount numeric(10,2))` with five rows, and `xu_c (id int PRIMARY KEY,
  note text)` with three.

  Build four views over them and find out which ones take a write. `xu_p` selects `id`, `customer`
  and `amount` from `xu_r`. `xu_d` selects the distinct customers. `xu_g` selects the customer and
  the sum of the amounts, grouped. `xu_j` joins the two tables and selects `id`, `customer` and
  `note`. Then build a fifth, `xu_e`, selecting `id`, `amount` and `amount * 2 AS doubled` from
  `xu_r`.

  Write four files:

  1. `cat.txt`: `table_name|is_updatable|is_insertable_into` for the four views, ordered by name.
  2. `details.txt`: three lines, the DETAIL line from an attempted insert into `xu_d`, then `xu_g`,
     then `xu_j`.
  3. `cols.txt`: `column_name|is_updatable` for every column of `xu_e`, in order.
  4. `err.txt`: two lines, the error and the detail from an insert into `xu_e` that names
     `doubled`.
folder: /home/learner/lab/views/write/rules
setup: |
  mkdir -p /home/learner/lab/views/write/rules
  rm -f /home/learner/lab/views/write/rules/*.txt
  psql -q -c "DROP VIEW IF EXISTS xu_p, xu_d, xu_g, xu_j, xu_e" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xu_r, xu_c CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xu_r (id int PRIMARY KEY, customer text, amount numeric(10,2))" 2>/dev/null
  psql -q -c "CREATE TABLE xu_c (id int PRIMARY KEY, note text)" 2>/dev/null
  psql -q -c "INSERT INTO xu_r SELECT g, 'c' || (g % 2), g * 10 FROM generate_series(1,5) g" 2>/dev/null
  psql -q -c "INSERT INTO xu_c VALUES (1, 'first'), (2, 'second'), (3, 'third')" 2>/dev/null
hints:
  - "The four views are in information_schema.views with every other view in the database, so the query needs a name filter of its own."
  - "The DETAIL line goes to standard error with the ERROR line, so redirect both streams before the pipe."
  - "An insert into a view with a column that is an expression only fails if the statement names that column."
checks:
  - name: One view of the four takes a write
    run: cd /home/learner/lab/views/write/rules && test -s cat.txt && cat cat.txt
    expect: |
      xu_d|NO|NO
      xu_g|NO|NO
      xu_j|NO|NO
      xu_p|YES|YES
  - name: Each refusal named the construct that caused it
    run: cd /home/learner/lab/views/write/rules && test -s details.txt && cat details.txt
    expect: |
      DETAIL:  Views containing DISTINCT are not automatically updatable.
      DETAIL:  Views containing GROUP BY are not automatically updatable.
      DETAIL:  Views that do not select from a single table or view are not automatically updatable.
  - name: The computed column is the only one that cannot be written
    run: cd /home/learner/lab/views/write/rules && test -s cols.txt && cat cols.txt
    expect: |
      id|YES
      amount|YES
      doubled|NO
  - name: Naming it in an insert is refused with the reason
    run: cd /home/learner/lab/views/write/rules && test -s err.txt && cat err.txt
    expect: |
      ERROR:  cannot insert into column "doubled" of view "xu_e"
      DETAIL:  View columns that are not columns of their base relation are not updatable.
solution: |
  cd /home/learner/lab/views/write/rules
  psql -q -c "CREATE VIEW xu_p AS SELECT id, customer, amount FROM xu_r"
  psql -q -c "CREATE VIEW xu_d AS SELECT DISTINCT customer FROM xu_r"
  psql -q -c "CREATE VIEW xu_g AS SELECT customer, sum(amount) AS total FROM xu_r GROUP BY customer"
  psql -q -c "CREATE VIEW xu_j AS SELECT r.id, r.customer, c.note FROM xu_r r JOIN xu_c c ON c.id = r.id"
  psql -q -c "CREATE VIEW xu_e AS SELECT id, amount, amount * 2 AS doubled FROM xu_r"
  psql -q -tA -F '|' -c "select table_name, is_updatable, is_insertable_into from information_schema.views where table_name in ('xu_p', 'xu_d', 'xu_g', 'xu_j') order by table_name" > cat.txt
  psql -c "INSERT INTO xu_d (customer) VALUES ('c9')" 2>&1 | grep '^DETAIL' > details.txt
  psql -c "INSERT INTO xu_g (customer, total) VALUES ('c9', 1)" 2>&1 | grep '^DETAIL' >> details.txt
  psql -c "INSERT INTO xu_j (id, customer, note) VALUES (9, 'c9', 'x')" 2>&1 | grep '^DETAIL' >> details.txt
  psql -q -tA -F '|' -c "select column_name, is_updatable from information_schema.columns where table_name = 'xu_e' order by ordinal_position" > cols.txt
  psql -c "INSERT INTO xu_e (id, amount, doubled) VALUES (9, 10, 20)" 2>&1 | head -2 > err.txt
  cat cat.txt details.txt cols.txt err.txt
```
```task
id: xu-trigger
title: "An insert the view has to be told about"
goal: |
  Work in `/home/learner/lab/views/write/trigger`. The table `xu_s (id int PRIMARY KEY, customer
  text, amount numeric(10,2))` holds four rows with ids 1 to 4, and the view `xu_sum` selects the
  customer and the sum of the amounts, grouped by customer.

  Show that an insert into the view is refused, then make it work. Write a function called
  `xu_sum_ins` that inserts one row into `xu_s`, with an id one past the largest there, the new
  row's customer, and its total as the amount. Hang it off the view as an INSTEAD OF INSERT
  trigger called `xu_sum_ins_t`. Then insert customer `c9` with a total of 90 through the view.

  Write four files:

  1. `before.txt`: one line, the DETAIL from the insert that was refused.
  2. `after.txt`: one line, `is_updatable|is_insertable_into|is_trigger_updatable|is_trigger_insertable_into` for the view once the trigger exists.
  3. `mask.txt`: one line, `pg_relation_is_updatable` for the view without triggers and with them, separated by a bar.
  4. `row.txt`: one line, `id|customer|amount` for the row the trigger wrote.
folder: /home/learner/lab/views/write/trigger
setup: |
  mkdir -p /home/learner/lab/views/write/trigger
  rm -f /home/learner/lab/views/write/trigger/*.txt /home/learner/lab/views/write/trigger/*.sql
  psql -q -c "DROP VIEW IF EXISTS xu_sum" 2>/dev/null
  psql -q -c "DROP FUNCTION IF EXISTS xu_sum_ins() CASCADE" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xu_s CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xu_s (id int PRIMARY KEY, customer text, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xu_s SELECT g, 'c' || g, g * 10 FROM generate_series(1,4) g" 2>/dev/null
  psql -q -c "CREATE VIEW xu_sum AS SELECT customer, sum(amount) AS total FROM xu_s GROUP BY customer" 2>/dev/null
hints:
  - "A function body with newlines in it is easiest written to a file with printf and then run with psql -f."
  - "An INSTEAD OF trigger has to be FOR EACH ROW, and the row it is given is NEW with the view's columns."
  - "The two bitmask answers come from the same function called twice, with false and then true."
checks:
  - name: The grouped view would not take an insert
    run: cd /home/learner/lab/views/write/trigger && test -s before.txt && cat before.txt
    expect: |
      DETAIL:  Views containing GROUP BY are not automatically updatable.
  - name: The trigger shows up in the two trigger columns only
    run: cd /home/learner/lab/views/write/trigger && test -s after.txt && cat after.txt
    expect: "NO|NO|NO|YES"
  - name: The bitmask is zero without triggers and the INSERT bit with them
    run: cd /home/learner/lab/views/write/trigger && test -s mask.txt && cat mask.txt
    expect: "0|8"
  - name: The trigger wrote the row it was given
    run: cd /home/learner/lab/views/write/trigger && test -s row.txt && cat row.txt
    expect: "5|c9|90.00"
solution: |
  cd /home/learner/lab/views/write/trigger
  psql -c "INSERT INTO xu_sum (customer, total) VALUES ('c9', 90)" 2>&1 | grep '^DETAIL' > before.txt
  printf 'CREATE FUNCTION xu_sum_ins() RETURNS trigger AS $fn$\nBEGIN\n  INSERT INTO xu_s (id, customer, amount)\n  VALUES ((SELECT max(id) + 1 FROM xu_s), NEW.customer, NEW.total);\n  RETURN NEW;\nEND;\n$fn$ LANGUAGE plpgsql;\n' > fn.sql
  psql -q -f fn.sql
  psql -q -c "CREATE TRIGGER xu_sum_ins_t INSTEAD OF INSERT ON xu_sum FOR EACH ROW EXECUTE FUNCTION xu_sum_ins()"
  psql -q -tA -F '|' -c "select is_updatable, is_insertable_into, is_trigger_updatable, is_trigger_insertable_into from information_schema.views where table_name = 'xu_sum'" > after.txt
  psql -q -tA -F '|' -c "select pg_relation_is_updatable('xu_sum'::regclass, false), pg_relation_is_updatable('xu_sum'::regclass, true)" > mask.txt
  psql -q -c "INSERT INTO xu_sum (customer, total) VALUES ('c9', 90)"
  psql -q -tA -F '|' -c "select id, customer, amount from xu_s where customer = 'c9'" > row.txt
  cat before.txt after.txt mask.txt row.txt
```
