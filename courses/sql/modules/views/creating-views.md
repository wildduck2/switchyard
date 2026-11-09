---
id: creating-views
title: "Creating views"
summary: "A view is a stored query with a name. PostgreSQL keeps the parse tree, not the rows, so reading a view runs its query every time, and CREATE OR REPLACE VIEW will change the query but not the shape of the answer."
minutes: 45
objectives:
  - Create a view and read it like a table
  - Show that a view holds no rows, has no file and has no size
  - Read a view definition back out of pg_get_viewdef and pg_views
  - Find the rule that makes a view work in pg_rewrite
  - See the planner flatten a view into the query that reads it
  - Watch a star in a view definition get expanded once and frozen
  - Name the four changes CREATE OR REPLACE VIEW refuses to make
  - Rename a view column and a view with ALTER VIEW
  - Name a view's columns in the CREATE statement instead of with AS
  - Say what MySQL and SQLite store for a view and where they differ
sources:
  - title: "PostgreSQL CREATE VIEW"
    url: https://www.postgresql.org/docs/18/sql-createview.html
  - title: "PostgreSQL views in the tutorial"
    url: https://www.postgresql.org/docs/18/tutorial-views.html
resources:
  - title: "PostgreSQL ALTER VIEW"
    url: https://www.postgresql.org/docs/18/sql-alterview.html
    kind: reference
  - title: "PostgreSQL rules on SELECT"
    url: https://www.postgresql.org/docs/18/rules-views.html
    kind: reference
  - title: "PostgreSQL pg_views"
    url: https://www.postgresql.org/docs/18/view-pg-views.html
    kind: reference
  - title: "MySQL CREATE VIEW"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-view.html
    kind: reference
  - title: "SQLite CREATE VIEW"
    url: https://sqlite.org/lang_createview.html
    kind: reference
---

A view is a query you have given a name. After that the name can be used wherever a table name can
be used, and every read of it runs the query again. Nothing is stored: no rows, no file, no size.
That one fact explains almost everything else in this lesson, including why a view costs nothing to
create and why it costs the full query to read.

The thing to be careful about is the difference between a view's definition and a view's shape. The
definition is the query, and you can change it with CREATE OR REPLACE VIEW whenever you like. The
shape is the list of columns the view answers with, their names and their types, and that is what
everything reading the view depends on. PostgreSQL lets you change the definition freely and
refuses almost every change to the shape, which is the opposite of what people expect the first
time they try it.

This lesson builds one table and then builds views over it until every part of the mechanism has
been looked at: where the definition is stored, what the planner does with it, what a star expands
to, what a replace will and will not do, and what the other two engines keep instead.

## A query with a name

Start with a table of a thousand orders, a quarter of them paid.

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE vw_order (id int PRIMARY KEY, customer text, amount numeric(10,2), status text, made date)"
$ psql -q -c "INSERT INTO vw_order SELECT g, 'c' || (g % 5), g * 1.25, CASE WHEN g % 4 = 0 THEN 'paid' ELSE 'open' END, date '2026-01-01' + (g % 30) FROM generate_series(1,1000) g"
$ psql -tA -F '|' -c "select count(*), count(*) filter (where status = 'paid') from vw_order"
1000|250
```

Now the view. The syntax is CREATE VIEW, a name, AS, and a query. The query can be anything a
SELECT can be.

```console runnable
$ psql -c "CREATE VIEW vw_paid AS SELECT id, customer, amount FROM vw_order WHERE status = 'paid'"
CREATE VIEW
```

The tag says CREATE VIEW and nothing else happened. No rows were read, no rows were copied. The
statement took as long as it takes to parse the query and write one catalog row, whether the table
behind it holds a thousand rows or a billion.

Read it like a table.

```console runnable
$ psql -tA -F '|' -c "select * from vw_paid order by id limit 3"
4|c4|5.00
8|c3|10.00
12|c2|15.00
$ psql -tAc "select count(*) from vw_paid"
250
```

Two hundred and fifty, the same number the FILTER counted on the table. The three rows are the
first three paid orders. Every one of those reads ran the view's query over the whole table.

## A view has no rows of its own

pg_class has a row for the view, as it has for every relation. Four columns of it are enough to see
what a view is not. [[the-catalogs]]

```console runnable
$ psql -tA -F '|' -c "select relkind, pg_relation_filenode(oid), pg_relation_size(oid), reltuples from pg_class where relname = 'vw_paid'"
v||0|-1
```

The relkind is v, for view. The filenode is empty: there is no file. The size is zero bytes. And
reltuples is minus one, which is PostgreSQL's way of saying nobody has ever counted, because there
is nothing to count. Compare that with a table, whose filenode names a file on disk that grows with
every insert.

The view does have columns, though, and they are real catalog rows with names and types.

```console runnable
$ psql -tA -F '|' -c "select attname, format_type(atttypid, atttypmod), attnotnull from pg_attribute where attrelid = 'vw_paid'::regclass and attnum > 0 order by attnum"
id|integer|f
customer|text|f
amount|numeric(10,2)|f
```

Three columns, with the types they inherited from the expressions in the SELECT list. The last
column of the output is attnotnull, and it is false for all three even though id is the table's
primary key and cannot be null. A view's columns are never marked not null, because a view's column
is the output of an expression, and PostgreSQL does not try to prove what an expression can produce.

## Where the definition is kept

The definition comes back out with pg_get_viewdef, which rebuilds it from the stored parse tree
rather than handing back the text you typed. Pass true for the second argument and it comes back
pretty-printed.

```console runnable
$ psql -tAc "select pg_get_viewdef('vw_paid'::regclass, true)"
 SELECT id,
    customer,
    amount
   FROM vw_order
  WHERE status = 'paid'::text;
```

Two things have changed on the way through. The string literal has grown an explicit cast to text,
because that is what the parse tree holds, and the query has been laid out the way PostgreSQL lays
out a query rather than the way you typed it. Ask for it without the pretty flag and the WHERE
clause gains the parentheses the parse tree implies.

```console runnable
$ psql -tAc "select pg_get_viewdef('vw_paid'::regclass)"
 SELECT id,
    customer,
    amount
   FROM vw_order
  WHERE (status = 'paid'::text);
```

This is why a comment inside a view definition does not survive, and why the formatting you chose
does not either. What is stored is the tree, and the text is regenerated from the tree on demand.

The same definition shows up in two catalog views. pg_views is the PostgreSQL one, and
information_schema.views is the standard's.

```console runnable
$ psql -tA -F '|' -c "select schemaname, viewname, viewowner from pg_views where viewname = 'vw_paid'"
public|vw_paid|learner
$ psql -tA -F '|' -c "select table_name, is_updatable, is_insertable_into, check_option from information_schema.views where table_name = 'vw_paid'"
vw_paid|YES|YES|NONE
```

The schema, the name and the owner, and from the standard view the two updatability columns and the
check option, which is NONE here because this view was created without one. Those three columns are
the next two lessons of this module; for now it is enough to see that the standard view answers YES
for a view this simple.

## The rule underneath

A view is implemented as a rule on SELECT. That is not an implementation detail you can ignore,
because it is why the view's column list is fixed, and it is what the error messages later in this
lesson are really about. [[event-triggers-and-rules]]

```console runnable
$ psql -tA -F '|' -c "select rulename, ev_type, is_instead from pg_rewrite where ev_class = 'vw_paid'::regclass"
_RETURN|1|t
```

One rule, called _RETURN, on event type 1, which is SELECT, and it is an INSTEAD rule. Reading the
view does not read the view; the rewriter replaces the reference with the rule's query and the
planner never sees a view at all.

## The planner does not see a view

Two queries, one through the view and one written out by hand, planned side by side.

```console runnable
$ psql -c "explain (costs off) select count(*) from vw_paid"
               QUERY PLAN
-----------------------------------------
 Aggregate
   ->  Seq Scan on vw_order
         Filter: (status = 'paid'::text)
(3 rows)
$ psql -c "explain (costs off) select count(*) from vw_order where status = 'paid'"
               QUERY PLAN
-----------------------------------------
 Aggregate
   ->  Seq Scan on vw_order
         Filter: (status = 'paid'::text)
(3 rows)
```

The same three lines. There is no view node, no materialization step, nothing to say a view was
involved: the rewriter inlined the definition and the planner planned the result. A view therefore
costs exactly what its query costs, and a view over a view over a view costs what the flattened
query costs. It also means an index on the table behind a view is used by a read of the view,
because by planning time there is only the table. [[explain-and-the-planner]]

## A star is expanded once, and then frozen

A view can be defined with a star, and the star is resolved when the view is created.

```console runnable
$ psql -c "CREATE VIEW vw_all AS SELECT * FROM vw_order"
CREATE VIEW
$ psql -tAc "select pg_get_viewdef('vw_all'::regclass, true)"
 SELECT id,
    customer,
    amount,
    status,
    made
   FROM vw_order;
```

Five named columns, not a star. Now add a column to the table and look at the view again.

```console runnable
$ psql -q -c "ALTER TABLE vw_order ADD COLUMN note text DEFAULT 'n'"
$ psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'vw_all'::regclass and attnum > 0 order by attnum"
id
customer
amount
status
made
$ psql -tA -F '|' -c "select * from vw_all order by id limit 1"
1|c1|1.25|open|2026-01-02
```

The view still has five columns, and a select of everything from it returns five values. The new
column is invisible to it. This is the single most common surprise with views: a definition written
with a star does not track the table, because there was never a star in the stored tree.

A replace picks the sixth column up.

```console runnable
$ psql -c "CREATE OR REPLACE VIEW vw_all AS SELECT * FROM vw_order"
CREATE VIEW
$ psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'vw_all'::regclass and attnum > 0 order by attnum"
id
customer
amount
status
made
note
```

Six columns now. The lesson is that a star in a view definition is shorthand for the columns that
existed at creation time, and the only thing that re-expands it is running the CREATE OR REPLACE
again. A migration that adds a column and expects the views to follow has to say so. [[migrations]]

## What a replace refuses

CREATE OR REPLACE VIEW replaces the query. It does not replace the view. Everything that depends on
the view's shape has to go on working, so the shape is what cannot change.

Renaming a column is refused, and the error says where to go instead.

```console runnable
$ psql -c "CREATE OR REPLACE VIEW vw_paid AS SELECT id AS order_id, customer, amount FROM vw_order WHERE status = 'paid'" 2>&1 | head -3
ERROR:  cannot change name of view column "id" to "order_id"
HINT:  Use ALTER VIEW ... RENAME COLUMN ... to change name of view column instead.
```

Changing a column's type is refused, even widening it from integer to bigint.

```console runnable
$ psql -c "CREATE OR REPLACE VIEW vw_paid AS SELECT id::bigint, customer, amount FROM vw_order WHERE status = 'paid'" 2>&1 | head -2
ERROR:  cannot change data type of view column "id" from integer to bigint
```

Dropping a column is refused, with the shortest message of the three.

```console runnable
$ psql -c "CREATE OR REPLACE VIEW vw_paid AS SELECT id, customer FROM vw_order WHERE status = 'paid'" 2>&1 | head -2
ERROR:  cannot drop columns from view
```

Reordering is refused too, for the same reason, and it fails as a rename: the first column of the
new list is compared against the first column of the old one, and when the names do not match you
get the message from the first of those three errors.

What is allowed is adding columns at the end.

```console runnable
$ psql -c "CREATE OR REPLACE VIEW vw_paid AS SELECT id, customer, amount, made FROM vw_order WHERE status = 'paid'"
CREATE VIEW
$ psql -tA -F '|' -c "select attname, format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'vw_paid'::regclass and attnum > 0 order by attnum"
id|integer
customer|text
amount|numeric(10,2)
made|date
```

Four columns: the three that were there, in order, plus the new one after them. Code that selected
the first three by name is unaffected, and code that selected a star from the view gets one more
field, which is why a star against a view is no safer than a star against a table.

The query itself can change as much as you like, as long as the output list is the same.

```console runnable
$ psql -c "CREATE OR REPLACE VIEW vw_paid AS SELECT id, customer, amount, made FROM vw_order WHERE status = 'paid' AND amount > 100"
CREATE VIEW
$ psql -tAc "select count(*) from vw_paid"
230
```

The same four columns, a narrower WHERE clause, and two hundred and thirty rows instead of two
hundred and fifty. Nothing about the view's shape changed, so nothing was refused.

## Renaming with ALTER VIEW

The hint in the first refusal pointed at ALTER VIEW, which does change the shape, deliberately and
one column at a time.

```console runnable
$ psql -c "ALTER VIEW vw_paid RENAME COLUMN made TO ordered_on"
ALTER VIEW
$ psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'vw_paid'::regclass and attnum > 0 order by attnum"
id
customer
amount
ordered_on
```

The fourth column is now called ordered_on. Read the definition back and you can see what the
rename actually did.

```console runnable
$ psql -tAc "select pg_get_viewdef('vw_paid'::regclass, true)"
 SELECT id,
    customer,
    amount,
    made AS ordered_on
   FROM vw_order
  WHERE status = 'paid'::text AND amount > 100::numeric;
```

The column in the table is still called made, and the view's output column is called ordered_on, so
the regenerated definition carries an AS. A view column's name is a property of the view, not of the
expression behind it, and ALTER VIEW RENAME COLUMN sets that property.

Which means you can set it at creation time as well, by listing the names before AS.

```console runnable
$ psql -c "CREATE VIEW vw_named (order_id, who, total) AS SELECT id, customer, amount FROM vw_order"
CREATE VIEW
$ psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'vw_named'::regclass and attnum > 0 order by attnum"
order_id
who
total
$ psql -tAc "select pg_get_viewdef('vw_named'::regclass, true)"
 SELECT id AS order_id,
    customer AS who,
    amount AS total
   FROM vw_order;
```

Three columns called order_id, who and total, and a definition that spells out the three AS clauses
the column list implied. The two forms are the same thing; the list is useful when the expressions
are long, or when the view is the published interface and you want its names in one place at the
top of the statement.

## A view can be any query

Nothing so far needed the query to be simple. An aggregate works exactly the same way.

```console runnable
$ psql -c "CREATE VIEW vw_by_customer AS SELECT customer, count(*) AS orders, sum(amount) AS total FROM vw_order GROUP BY customer"
CREATE VIEW
$ psql -tA -F '|' -c "select * from vw_by_customer order by customer"
c0|200|125625.00
c1|200|124625.00
c2|200|124875.00
c3|200|125125.00
c4|200|125375.00
```

Five customers, two hundred orders each, and the money they spent. This view is read-only, though,
and the standard catalog view says so. [[grouping-and-aggregates]]

```console runnable
$ psql -tA -F '|' -c "select table_name, is_updatable, is_insertable_into from information_schema.views where table_name in ('vw_paid', 'vw_by_customer', 'vw_named') order by table_name"
vw_by_customer|NO|NO
vw_named|YES|YES
vw_paid|YES|YES
```

NO and NO for the grouped view, YES and YES for the other two. That is the subject of the next
lesson; what matters here is that the catalog answers the question, so you never have to guess
whether a write through a view will work.

## The definition stores what the search_path resolved

A view definition is stored as a tree of object identifiers, not as text, so the schema a table name
resolved to at creation time is baked in. Build a second schema to see it.

```console runnable
$ psql -q -c "CREATE SCHEMA vws" -c "CREATE TABLE vws.item (id int, label text)" -c "INSERT INTO vws.item VALUES (1, 'a'), (2, 'b')"
$ psql -q -c "SET search_path = vws, public" -c "CREATE VIEW public.vw_item AS SELECT id, label FROM item"
```

That view was created in a session whose search_path put vws first, and the query said item with no
schema on it. Read the definition back.

```console runnable
$ psql -tAc "select pg_get_viewdef('public.vw_item'::regclass, true)"
 SELECT id,
    label
   FROM vws.item;
```

It says vws.item. The name was resolved once, when the view was created, and what is stored is the
table's identity. So the view works from a session with a completely different search_path.

```console runnable
$ psql -tAc "show search_path"
"$user", public
$ psql -tA -F '|' -c "select * from vw_item order by id"
1|a
2|b
```

A search_path of user and public, which does not contain vws at all, and the view still answers. A
view is therefore a good way to hide where a table lives, and a bad thing to write without thinking
about which table an unqualified name is going to resolve to on the day you run the CREATE.
[[databases-and-tablespaces]]

## Comments and options

A view takes a comment like any other object, which is worth doing when the view is the interface
other people read.

```console runnable
$ psql -c "COMMENT ON VIEW vw_paid IS 'orders over a hundred that have been paid'"
COMMENT
$ psql -tAc "select obj_description('vw_paid'::regclass, 'pg_class')"
orders over a hundred that have been paid
```

And it takes options. The one that matters most is security_invoker, which decides whose privileges
are used to read the tables underneath. The default is the owner's; set it to true and the caller's
are used instead. [[roles-and-security]]

```console runnable
$ psql -c "ALTER VIEW vw_paid SET (security_invoker = true)"
ALTER VIEW
$ psql -tA -F '|' -c "select relname, reloptions from pg_class where relname = 'vw_paid'"
vw_paid|{security_invoker=true}
```

The option shows up in reloptions as a string. RESET takes it away again, and reloptions goes back
to being null rather than to an empty list.

```console runnable
$ psql -c "ALTER VIEW vw_paid RESET (security_invoker)"
ALTER VIEW
$ psql -tA -F '|' -c "select relname, reloptions from pg_class where relname = 'vw_paid'"
vw_paid|
```

## Recursive and temporary views

CREATE RECURSIVE VIEW takes a column list and a query that refers to the view itself, which makes
the recursive CTE from the subqueries module available under a name.

```console runnable
$ psql -c "CREATE RECURSIVE VIEW vw_nums (n) AS VALUES (1) UNION ALL SELECT n + 1 FROM vw_nums WHERE n < 5"
CREATE VIEW
$ psql -tAc "select n from vw_nums order by n"
1
2
3
4
5
```

One to five. The stored definition is not a recursive view at all, though.

```console runnable
$ psql -tAc "select pg_get_viewdef('vw_nums'::regclass, true)"
 WITH RECURSIVE vw_nums(n) AS (
         VALUES (1)
        UNION ALL
         SELECT vw_nums_1.n + 1
           FROM vw_nums vw_nums_1
          WHERE vw_nums_1.n < 5
        )
 SELECT n
   FROM vw_nums;
```

PostgreSQL rewrote it into an ordinary view whose query is a WITH RECURSIVE, with the inner
reference aliased so the names do not collide. CREATE RECURSIVE VIEW is syntax, not a different kind
of object. [[subqueries-ctes-and-sets]]

A temporary view lives in the session's temporary schema and goes away with the session.

```console runnable
$ psql -q -c "CREATE TEMP VIEW vw_tmp AS SELECT 1 AS one" -c "SELECT count(*) FROM pg_views WHERE viewname = 'vw_tmp'"
 count
-------
     1
(1 row)
$ psql -tAc "select count(*) from pg_views where viewname = 'vw_tmp'"
0
```

One from inside the session that created it, zero from the next session, because each psql call in
this lesson is its own session and the temporary schema went with the first one. A temporary view
over permanent tables is a useful thing for working through a problem, and a useless thing to put
in a migration.

## Dropping and renaming

Six views have been built in this lesson. Ask pg_class for every relation of kind v in either
schema.

```console runnable
$ psql -tA -F '|' -c "select n.nspname, c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace where c.relkind = 'v' and n.nspname in ('public', 'vws') order by 1, 2"
public|vw_all
public|vw_by_customer
public|vw_item
public|vw_named
public|vw_nums
public|vw_paid
```

All six are in public, including vw_item, whose table is in vws: a view lives in the schema it was
created in, which has nothing to do with where the tables it reads live.

DROP VIEW IF EXISTS prints a notice rather than an error when there is nothing to drop, which is
what makes it safe at the top of a script.

```console runnable
$ psql -c "DROP VIEW IF EXISTS vw_nope" 2>&1
NOTICE:  view "vw_nope" does not exist, skipping
DROP VIEW
```

The whole view can be renamed too, with the same ALTER VIEW statement that renamed a column.

```console runnable
$ psql -c "ALTER VIEW vw_named RENAME TO vw_customer_order"
ALTER VIEW
$ psql -tA -F '|' -c "select viewname from pg_views where schemaname = 'public' order by viewname"
vw_all
vw_by_customer
vw_customer_order
vw_item
vw_nums
vw_paid
```

Six views in public, with vw_customer_order where vw_named used to be. Nothing about the view
changed except its name, and anything that referenced the old name is now broken, exactly as it
would be for a table.

A view that reads a table in another schema is a dependent of that schema, so dropping the schema
takes the view with it. [[changing-a-live-schema]]

```console runnable
$ psql -q -c "DROP SCHEMA vws CASCADE"
NOTICE:  drop cascades to 2 other objects
DETAIL:  drop cascades to table vws.item
drop cascades to view vw_item
$ psql -tA -F '|' -c "select viewname from pg_views where schemaname = 'public' order by viewname"
vw_all
vw_by_customer
vw_customer_order
vw_nums
vw_paid
```

Five views left: the one over vws.item went when its schema did, and the notice named it.

## The other engines

MySQL stores a view much as PostgreSQL does, and its information_schema.views answers the same
questions. Start with the same shape of view.

```console runnable
$ mysql learner -e "drop view if exists vw_m_v, vw_m_s; drop table if exists vw_m;"
$ mysql learner -e "create table vw_m (id int primary key, amount decimal(10,2), status varchar(10));"
$ mysql learner -e "insert into vw_m values (1, 10.00, 'paid'), (2, 20.00, 'open'), (3, 30.00, 'paid');"
$ mysql learner -e "create view vw_m_v as select id, amount from vw_m where status = 'paid';"
$ mysql learner -e "select * from vw_m_v;"
id	amount
1	10.00
3	30.00
```

The columns come back under the names of the table's columns, as they do in PostgreSQL. The catalog
row holds the definition, fully qualified and quoted.

```console runnable
$ mysql learner -E -e "select table_name, is_updatable, check_option, view_definition from information_schema.views where table_schema = 'learner';"
*************************** 1. row ***************************
     TABLE_NAME: vw_m_v
   IS_UPDATABLE: YES
   CHECK_OPTION: NONE
VIEW_DEFINITION: select `learner`.`vw_m`.`id` AS `id`,`learner`.`vw_m`.`amount` AS `amount` from `learner`.`vw_m` where (`learner`.`vw_m`.`status` = 'paid')
```

Now the difference that matters. MySQL's CREATE OR REPLACE VIEW replaces the whole view, shape
included, so the rename PostgreSQL refused goes straight through.

```console runnable
$ mysql learner -e "create or replace view vw_m_v as select id as order_id, amount as total from vw_m where status = 'paid';"
$ mysql learner -e "select * from vw_m_v;"
order_id	total
1	10.00
3	30.00
```

Two columns called order_id and total, where PostgreSQL would have said it cannot change the name of
a view column. The convenience is real and so is the hazard: whatever was selecting id and amount
from that view is now selecting columns that do not exist, and MySQL did not mention it.

The star is frozen in MySQL too, and SHOW CREATE VIEW is where you can see it.

```console runnable
$ mysql learner -e "create view vw_m_s as select * from vw_m;"
$ mysql learner -e "alter table vw_m add column note varchar(10);"
$ mysql learner -e "select * from vw_m_s;"
id	amount	status
1	10.00	paid
2	20.00	open
3	30.00	paid
```

Three columns, not four. The note column added after the view was created is not there.

```console runnable
$ mysql learner -E -e "show create view vw_m_s;"
*************************** 1. row ***************************
                View: vw_m_s
         Create View: CREATE ALGORITHM=UNDEFINED DEFINER=`learner`@`localhost` SQL SECURITY DEFINER VIEW `vw_m_s` AS select `vw_m`.`id` AS `id`,`vw_m`.`amount` AS `amount`,`vw_m`.`status` AS `status` from `vw_m`
character_set_client: latin1
collation_connection: latin1_swedish_ci
```

The stored statement spells out the three columns, and carries the algorithm, the definer and the
SQL SECURITY mode as well, which is MySQL's equivalent of the security_invoker option. The two
character set lines at the end are the client's settings at creation time, kept so the view can be
parsed the same way later.

```console runnable
$ mysql learner -e "drop view if exists vw_m_v, vw_m_s; drop table if exists vw_m;"
```

SQLite keeps the text. Create the same view and read sqlite_master.

```console runnable
$ rm -f ~/lab/vw.db
$ sqlite3 ~/lab/vw.db "create table t (id integer primary key, amount real, status text); insert into t (amount, status) values (10.0, 'paid'), (20.0, 'open'), (30.0, 'paid'); create view v as select id, amount from t where status = 'paid'; select * from v;"
1|10.0
3|30.0
$ sqlite3 ~/lab/vw.db "select sql from sqlite_master where name = 'v';"
CREATE VIEW v as select id, amount from t where status = 'paid'
```

That is the statement as typed, down to the lower-case keywords: SQLite stores the SQL text and
re-parses it when the view is used. There is no CREATE OR REPLACE VIEW at all, so changing a
definition means dropping the view and creating it again.

```console runnable
$ sqlite3 ~/lab/vw.db "create or replace view v as select id from t;" 2>&1 | head -3
Error: in prepare, near "or": syntax error
  create or replace view v as select id from t;
         ^--- error here
```

And a SQLite view is read-only unless you give it a trigger, which the error says in as many words.

```console runnable
$ sqlite3 ~/lab/vw.db "insert into v (id, amount) values (4, 40.0);" 2>&1 | head -2
Error: in prepare, cannot modify v because it is a view
```

The column names and types come out of pragma_table_info, which works on views as well as tables.

```console runnable
$ sqlite3 ~/lab/vw.db "select name, type from pragma_table_info('v');"
id|INTEGER
amount|REAL
```

Because the definition is text that gets re-parsed, a star in a SQLite view is not frozen. Create
one, add a column to the table, and read it.

```console runnable
$ sqlite3 ~/lab/vw.db "create view vs as select * from t; select sql from sqlite_master where name = 'vs';"
CREATE VIEW vs as select * from t
$ sqlite3 ~/lab/vw.db "alter table t add column note text; select * from vs limit 1;"
1|10.0|paid|
$ sqlite3 ~/lab/vw.db "select name from pragma_table_info('vs');"
id
amount
status
note
```

Four values and four columns, including the one added after the view was created. This is the
cleanest illustration of the difference between storing a tree and storing text: the same statement
means something different the next time it is parsed. It is convenient until the day a column is
added that the view's consumers were not expecting. [[other-engines]]

## Putting it away

```console runnable
$ rm -f ~/lab/vw.db
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
```

A view is a stored query, and almost every question about views answers itself once that is fixed in
mind. It holds no rows, so it costs nothing to create and the full query to read. Its definition is
a parse tree, so the text comes back regenerated, a star comes back expanded, and an unqualified
table name comes back with the schema it resolved to. Its shape is what other code depends on, so
CREATE OR REPLACE VIEW will change the query and refuse to rename, retype, drop or reorder a column,
and ALTER VIEW is the deliberate way to do those things. The next lesson takes the two columns of
information_schema.views that said YES here and asks what PostgreSQL will let you write through a
view without being told how.

```quiz
id: cv-cost
question: "A table holds a billion rows. How long does CREATE VIEW over it take, and what does it write?"
options:
  - text: As long as it takes to parse the query and write a few catalog rows, and it writes no data
    correct: true
  - text: As long as a full scan, because the view has to be populated before it can be read
    correct: false
  - text: As long as a full scan the first time it is read, after which the result is kept
    correct: false
  - text: It depends on the WHERE clause, because only the matching rows are copied into the view
    correct: false
explain: "A view stores the query, not the result. The CREATE writes a pg_class row, one pg_attribute row per output column and a pg_rewrite row for the rule, and reads none of the table. The cost arrives later, on every read, because every read runs the query again."
```
```quiz
id: cv-filenode
question: "For a view, pg_relation_filenode is null, pg_relation_size is 0 and reltuples is -1. What does the last of those three mean?"
options:
  - text: Nobody has ever counted, which for a view is permanent because there is nothing to count
    correct: true
  - text: The view has no rows at the moment but will have some once it is read
    correct: false
  - text: The row count could not be determined because the view has no statistics target
    correct: false
  - text: The view is invalid and has to be recreated
    correct: false
explain: "Minus one is the value reltuples carries when no ANALYZE has ever set it. A table gets a real number the first time it is analysed or vacuumed; a view never does, because the planner has no use for a row count on an object that is replaced by its definition before planning starts."
```
```quiz
id: cv-star
question: "A view was created as SELECT star FROM orders when orders had five columns. A sixth column is added to the table. What does the view return?"
options:
  - text: Five columns, because the star was expanded when the view was created
    correct: true
  - text: Six columns, because the star is expanded every time the view is read
    correct: false
  - text: Five columns until the next ANALYZE, then six
    correct: false
  - text: An error, because the stored column list no longer matches the table
    correct: false
explain: "The star is expanded at creation time and what is stored is the list of columns it expanded to. The view keeps answering with those five columns, and the only thing that picks the sixth one up is running CREATE OR REPLACE VIEW with the same star again."
```
```quiz
id: cv-replace
question: "Which of these does CREATE OR REPLACE VIEW allow?"
options:
  - text: Changing the query completely, as long as the output columns keep their names, types and order
    correct: true
  - text: Renaming an output column, since the query is being replaced anyway
    correct: false
  - text: Widening an output column from integer to bigint
    correct: false
  - text: Dropping the last output column
    correct: false
explain: "Replace means replace the query. The shape of the answer is what other code depends on, so columns cannot be renamed, retyped, dropped or reordered; new ones may only be added at the end. Everything else about the query, including the tables it reads, is free to change."
```
```quiz
id: cv-reorder
question: "A view answers with id, customer and amount. The replace lists customer, id and amount instead, with the same types. What happens?"
options:
  - text: It is refused as a rename, because the first new column is compared with the first old one
    correct: true
  - text: It succeeds, because the set of columns is unchanged
    correct: false
  - text: It succeeds and the old order is kept, because the order is a property of the view
    correct: false
  - text: It is refused with a message about the number of columns
    correct: false
explain: "Columns are compared by position. Position one was id and is now customer, so the error is the one about not being able to change the name of a view column, and it names id and customer. Reordering is a rename of every column that moved."
```
```quiz
id: cv-plan
question: "EXPLAIN on a count through a view and on the same count written against the table produce identical plans. Why?"
options:
  - text: The rewriter replaces the view reference with its definition before the planner runs
    correct: true
  - text: The planner recognises the view and looks up a plan cached when it was created
    correct: false
  - text: EXPLAIN resolves views for readability but the executor still goes through the view
    correct: false
  - text: They are identical only because this view has no WHERE clause of its own
    correct: false
explain: "A view is a rule on SELECT, and the rewriter applies it between parsing and planning. By the time the planner sees the query there is no view in it, which is why a view costs exactly what its query costs and why an index on the table underneath is used by a read of the view."
```
```quiz
id: cv-searchpath
question: "A view is created by a session whose search_path is reporting, public, and its query says FROM item with no schema. What does the stored definition read?"
options:
  - text: FROM reporting.item, because the name was resolved once and the identity was stored
    correct: true
  - text: FROM item, and it is resolved against the reader's search_path on every read
    correct: false
  - text: FROM public.item, because a view definition is always qualified against public
    correct: false
  - text: FROM item, and reading it from a session without reporting in the path fails
    correct: false
explain: "The definition is a tree of object identifiers, not text. An unqualified name is resolved when the CREATE runs and what is stored is the table's oid, so the view keeps reading the same table from any session. It also means the search_path in effect at creation time decides which table you got, permanently."
```
```quiz
id: cv-rename
question: "A view column has to be renamed. What does that?"
options:
  - text: ALTER VIEW ... RENAME COLUMN, which sets the name on the view and adds an AS to the definition
    correct: true
  - text: CREATE OR REPLACE VIEW with the new name in the SELECT list
    correct: false
  - text: ALTER TABLE on the table underneath, which the view follows
    correct: false
  - text: Nothing - the view has to be dropped and created again
    correct: false
explain: "A view column's name belongs to the view, not to the expression behind it, and ALTER VIEW RENAME COLUMN is the statement that sets it. The definition that comes back afterwards shows the table's column with an AS clause carrying the view's name."
```
```quiz
id: cv-engines
question: "The same star view is created in PostgreSQL and in SQLite, and then a column is added to the table. What do the two views return?"
options:
  - text: PostgreSQL keeps the old column list, SQLite picks the new column up
    correct: true
  - text: Both keep the old column list, because both expand the star at creation time
    correct: false
  - text: Both pick the new column up, because a star is a star
    correct: false
  - text: PostgreSQL picks it up, SQLite refuses to use the view until it is recreated
    correct: false
explain: "PostgreSQL stores a parse tree, so the star was expanded once and the view's column list is fixed. SQLite stores the statement as text and parses it again every time the view is used, so the star re-expands and the new column appears. MySQL stores an expanded list like PostgreSQL."
```
```mistakes
- mistake: "Expecting a view defined with a star to follow the table"
  fix: "The star was expanded when the view was created and the stored definition names the columns that existed then. A migration that adds a column has to run CREATE OR REPLACE VIEW for every view that should see it, and a view nobody replaced keeps answering with the old shape forever."
- mistake: "Thinking a view makes a slow query fast"
  fix: "A view is the query, so reading it costs what the query costs, every time. If the result needs to be stored, that is a materialized view, and the two later lessons in this module are about what that buys and what it costs."
- mistake: "Trying to rename a view column with CREATE OR REPLACE VIEW"
  fix: "Replace changes the query and never the shape, so the statement is refused with a message about not being able to change the name of a view column. The hint in that message names ALTER VIEW RENAME COLUMN, which is the statement that does it."
- mistake: "Reordering the SELECT list in a replace and expecting it not to matter"
  fix: "Columns are matched by position, so moving one is a rename of everything from there on and the statement is refused. Add new columns at the end, where they break nothing, and leave the existing order alone."
- mistake: "Keeping a comment in a view definition"
  fix: "What is stored is the parse tree, so the text, the layout and every comment are lost and pg_get_viewdef hands back a regenerated statement. Put the explanation in COMMENT ON VIEW, which is stored, or keep the definition in a file under version control."
- mistake: "Writing an unqualified table name in a view definition without checking the search_path"
  fix: "The name is resolved once, when the CREATE runs, and the view then reads whatever it resolved to for the rest of its life. Qualify the tables in a view definition, or set the search_path explicitly in the script that creates it."
- mistake: "Assuming a view can be read by anybody who can read the view"
  fix: "By default the tables underneath are read with the view owner's privileges, which is what makes a view useful for exposing part of a table. Set security_invoker to true when you want the caller's privileges used instead, and know which one you have before relying on either."
- mistake: "Putting a temporary view in a migration"
  fix: "A temporary view lives in the session's temporary schema and goes away with the session, so the next connection does not have it. They are for working through a problem interactively; a migration needs a permanent view, in a named schema, created by a script."
- mistake: "Renaming a view and expecting the readers to follow"
  fix: "ALTER VIEW RENAME TO changes the name and nothing else, and every query that named the old one now fails on a relation that does not exist. A rename of a published view is the same two-deploy problem as a rename of a published table."
- mistake: "Carrying a view definition between engines unchanged"
  fix: "MySQL replaces the whole view including its column names, so a rename that PostgreSQL refuses goes through and breaks the readers silently. SQLite has no CREATE OR REPLACE VIEW at all, re-expands a star, and refuses to let you write through a view without a trigger."
```

## Practice

```task
id: xv-store
title: "What a view stores"
goal: |
  Work in `/home/learner/lab/views/create/store`. The table `xv_t (id int PRIMARY KEY, label text,
  amount numeric(10,2))` holds two hundred rows, with `amount` running from 1.25 to 250.00.

  Create two views over it. `xv_v` selects `id` and `label` where `amount` is greater than 100.
  `xv_all` selects everything with a star. Then add a column called `extra` to the table, and show
  what each view does about it.

  Write four files:

  1. `class.txt`: one line, `relkind|pg_relation_size(oid)|reltuples` for `xv_v` from pg_class.
  2. `def.txt`: the pretty-printed definition of `xv_v` from `pg_get_viewdef`.
  3. `star.txt`: the column names of `xv_all`, in order, after the new column was added.
  4. `fresh.txt`: the column names of `xv_all` after a CREATE OR REPLACE with the same star.
folder: /home/learner/lab/views/create/store
setup: |
  mkdir -p /home/learner/lab/views/create/store
  rm -f /home/learner/lab/views/create/store/*.txt
  psql -q -c "DROP VIEW IF EXISTS xv_v, xv_all" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xv_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xv_t (id int PRIMARY KEY, label text, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xv_t SELECT g, 'r' || g, g * 1.25 FROM generate_series(1,200) g" 2>/dev/null
hints:
  - "pg_relation_filenode and pg_relation_size both take the oid, and pg_class has it as a hidden column you can select by name."
  - "pg_get_viewdef takes a regclass and a boolean, and the boolean is what pretty-prints it."
  - "The column names of any relation are in pg_attribute, with attnum greater than zero and ordered by it."
checks:
  - name: The view has no file, no size and no counted rows
    run: cd /home/learner/lab/views/create/store && test -s class.txt && cat class.txt
    expect: "v|0|-1"
  - name: The definition came back regenerated, with the cast spelled out
    run: cd /home/learner/lab/views/create/store && test -s def.txt && cat def.txt
    expect: |2
       SELECT id,
          label
         FROM xv_t
        WHERE amount > 100::numeric;
  - name: The star view kept the three columns it was created with
    run: cd /home/learner/lab/views/create/store && test -s star.txt && cat star.txt
    expect: |
      id
      label
      amount
  - name: The replace expanded the star again and picked the new column up
    run: cd /home/learner/lab/views/create/store && test -s fresh.txt && cat fresh.txt
    expect: |
      id
      label
      amount
      extra
solution: |
  cd /home/learner/lab/views/create/store
  psql -q -c "CREATE VIEW xv_v AS SELECT id, label FROM xv_t WHERE amount > 100"
  psql -q -c "CREATE VIEW xv_all AS SELECT * FROM xv_t"
  psql -q -tA -F '|' -c "select relkind, pg_relation_size(oid), reltuples from pg_class where relname = 'xv_v'" > class.txt
  psql -q -tAc "select pg_get_viewdef('xv_v'::regclass, true)" > def.txt
  psql -q -c "ALTER TABLE xv_t ADD COLUMN extra text"
  psql -q -tAc "select attname from pg_attribute where attrelid = 'xv_all'::regclass and attnum > 0 order by attnum" > star.txt
  psql -q -c "CREATE OR REPLACE VIEW xv_all AS SELECT * FROM xv_t"
  psql -q -tAc "select attname from pg_attribute where attrelid = 'xv_all'::regclass and attnum > 0 order by attnum" > fresh.txt
  cat class.txt def.txt star.txt fresh.txt
```
```task
id: xv-replace
title: "What replace will not do"
goal: |
  Work in `/home/learner/lab/views/create/replace`. The table `xv_r (id int PRIMARY KEY, name text,
  total numeric(10,2))` holds three rows, and the view `xv_rv` selects `id` and `name` from it.

  Try the three changes CREATE OR REPLACE VIEW refuses - renaming `id` to `row_id`, casting `id` to
  bigint, and dropping `name` - then make the one change it allows by appending `total` to the end
  of the list. Finally rename a column the way the hint tells you to, calling `name` `who`.

  Write four files:

  1. `refused.txt`: three lines, the ERROR line from each of the three refused statements, in the
     order above.
  2. `hint.txt`: one line, the HINT the first of them printed.
  3. `cols.txt`: the column names of the view after the append, in order.
  4. `def.txt`: the definition of the view after the rename, pretty-printed.
folder: /home/learner/lab/views/create/replace
setup: |
  mkdir -p /home/learner/lab/views/create/replace
  rm -f /home/learner/lab/views/create/replace/*.txt
  psql -q -c "DROP VIEW IF EXISTS xv_rv" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xv_r CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xv_r (id int PRIMARY KEY, name text, total numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xv_r VALUES (1, 'a', 10.00), (2, 'b', 20.00), (3, 'c', 30.00)" 2>/dev/null
  psql -q -c "CREATE VIEW xv_rv AS SELECT id, name FROM xv_r" 2>/dev/null
hints:
  - "An ERROR line goes to standard error, so the redirection has to catch both streams before the pipe."
  - "Appending means listing the existing columns in the existing order and putting the new one after them."
  - "The statement the hint names is ALTER VIEW, and it takes one column at a time."
checks:
  - name: All three changes to the shape were refused
    run: cd /home/learner/lab/views/create/replace && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  cannot change name of view column "id" to "row_id"
      ERROR:  cannot change data type of view column "id" from integer to bigint
      ERROR:  cannot drop columns from view
  - name: The first refusal pointed at ALTER VIEW
    run: cd /home/learner/lab/views/create/replace && test -s hint.txt && cat hint.txt
    expect: |
      HINT:  Use ALTER VIEW ... RENAME COLUMN ... to change name of view column instead.
  - name: A column appended at the end was allowed
    run: cd /home/learner/lab/views/create/replace && test -s cols.txt && cat cols.txt
    expect: |
      id
      name
      total
  - name: The rename put an AS in the definition
    run: cd /home/learner/lab/views/create/replace && test -s def.txt && cat def.txt
    expect: |2
       SELECT id,
          name AS who,
          total
         FROM xv_r;
solution: |
  cd /home/learner/lab/views/create/replace
  psql -c "CREATE OR REPLACE VIEW xv_rv AS SELECT id AS row_id, name FROM xv_r" 2>&1 | grep '^ERROR' > refused.txt
  psql -c "CREATE OR REPLACE VIEW xv_rv AS SELECT id::bigint, name FROM xv_r" 2>&1 | grep '^ERROR' >> refused.txt
  psql -c "CREATE OR REPLACE VIEW xv_rv AS SELECT id FROM xv_r" 2>&1 | grep '^ERROR' >> refused.txt
  psql -c "CREATE OR REPLACE VIEW xv_rv AS SELECT id AS row_id, name FROM xv_r" 2>&1 | grep '^HINT' > hint.txt
  psql -q -c "CREATE OR REPLACE VIEW xv_rv AS SELECT id, name, total FROM xv_r"
  psql -q -tAc "select attname from pg_attribute where attrelid = 'xv_rv'::regclass and attnum > 0 order by attnum" > cols.txt
  psql -q -c "ALTER VIEW xv_rv RENAME COLUMN name TO who"
  psql -q -tAc "select pg_get_viewdef('xv_rv'::regclass, true)" > def.txt
  cat refused.txt hint.txt cols.txt def.txt
```
```task
id: xv-engines
title: "A star in three engines"
goal: |
  Work in `/home/learner/lab/views/create/engines`. Build the same two-column table in all three
  engines, with a view over it defined with a star, and then add a column to the table.

  In PostgreSQL the table is `xv_e (id int PRIMARY KEY, v text)` and the view is `xv_ev`; it is
  already created for you. In MySQL use the database `learner`, the table `xv_m` and the view
  `xv_mv`. In SQLite use a file called `e.db` in the task folder, with a table `t` and a view `tv`.

  Add a column called `extra` to each of the three tables after the view exists, then read the
  view's column names back. In MySQL, also replace the view with one that renames both columns to
  `thing` and `word`, which PostgreSQL would refuse.

  Write four files:

  1. `pg.txt`: the column names of `xv_ev`, in order.
  2. `lite.txt`: the column names of `tv`, in order.
  3. `mysql.txt`: the column names of `xv_mv` after the replace, in order.
  4. `pgerr.txt`: one line, the ERROR PostgreSQL printed for the same renaming replace on `xv_ev`.
folder: /home/learner/lab/views/create/engines
setup: |
  mkdir -p /home/learner/lab/views/create/engines
  rm -f /home/learner/lab/views/create/engines/*.txt /home/learner/lab/views/create/engines/e.db
  psql -q -c "DROP VIEW IF EXISTS xv_ev" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xv_e CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xv_e (id int PRIMARY KEY, v text)" 2>/dev/null
  psql -q -c "INSERT INTO xv_e VALUES (1, 'a'), (2, 'b')" 2>/dev/null
  psql -q -c "CREATE VIEW xv_ev AS SELECT * FROM xv_e" 2>/dev/null
  mysql learner -e "drop view if exists xv_mv; drop table if exists xv_m;" 2>/dev/null
hints:
  - "pragma_table_info is a table-valued function in SQLite and it works on a view as well as a table."
  - "MySQL keeps a view's columns in information_schema.columns like any other relation, and ordinal_position is the order."
  - "mysql -N -B prints the rows without the header and without the box, one per line."
checks:
  - name: The PostgreSQL view kept the two columns it was created with
    run: cd /home/learner/lab/views/create/engines && test -s pg.txt && cat pg.txt
    expect: |
      id
      v
  - name: The SQLite view re-expanded its star
    run: cd /home/learner/lab/views/create/engines && test -s lite.txt && cat lite.txt
    expect: |
      id
      v
      extra
  - name: MySQL replaced the view's column names without complaint
    run: cd /home/learner/lab/views/create/engines && test -s mysql.txt && cat mysql.txt
    expect: |
      thing
      word
  - name: PostgreSQL refused the same rename
    run: cd /home/learner/lab/views/create/engines && test -s pgerr.txt && cat pgerr.txt
    expect: |
      ERROR:  cannot change name of view column "id" to "thing"
solution: |
  cd /home/learner/lab/views/create/engines
  psql -q -c "ALTER TABLE xv_e ADD COLUMN extra text"
  psql -q -tAc "select attname from pg_attribute where attrelid = 'xv_ev'::regclass and attnum > 0 order by attnum" > pg.txt
  sqlite3 e.db "create table t (id integer primary key, v text); insert into t (v) values ('a'), ('b'); create view tv as select * from t;"
  sqlite3 e.db "alter table t add column extra text;"
  sqlite3 e.db "select name from pragma_table_info('tv');" > lite.txt
  mysql learner -e "create table xv_m (id int primary key, v varchar(10)); insert into xv_m values (1, 'a'), (2, 'b'); create view xv_mv as select * from xv_m;"
  mysql learner -e "alter table xv_m add column extra varchar(10);"
  mysql learner -e "create or replace view xv_mv as select id as thing, v as word from xv_m;"
  mysql learner -N -B -e "select column_name from information_schema.columns where table_schema = 'learner' and table_name = 'xv_mv' order by ordinal_position;" > mysql.txt
  psql -c "CREATE OR REPLACE VIEW xv_ev AS SELECT id AS thing, v AS word FROM xv_e" 2>&1 | grep '^ERROR' > pgerr.txt
  cat pg.txt lite.txt mysql.txt pgerr.txt
```
