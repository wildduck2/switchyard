---
id: views-as-an-interface
title: "Views as an interface"
summary: "A view is the only thing in PostgreSQL that lets the storage change while the readers do not. Renames, table moves and new columns pass under it; type changes, column drops and reordering do not, and nullability, constraints and the plan were never part of the promise."
minutes: 45
objectives:
  - Keep a stable set of column names over a table whose columns get renamed
  - Watch a view follow its table through a rename and a move to another schema
  - Know the one change CREATE OR REPLACE VIEW allows and the three it refuses
  - Read the column dependencies that make the promise and that block the table
  - Replace a view and change a column type in one transaction
  - Name what the shape does not carry - nullability, constraints, defaults
  - Use a view as a privilege boundary, and turn that off with security_invoker
  - Run two versions of an interface over one table
  - Watch the plan change behind an unchanged interface
  - Compare a stored parse tree against the stored text the other engines keep
sources:
  - title: "PostgreSQL CREATE VIEW"
    url: https://www.postgresql.org/docs/18/sql-createview.html
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
resources:
  - title: "PostgreSQL GRANT"
    url: https://www.postgresql.org/docs/18/sql-grant.html
    kind: reference
  - title: "PostgreSQL dependency tracking"
    url: https://www.postgresql.org/docs/18/ddl-depend.html
    kind: reference
  - title: "MySQL view syntax and restrictions"
    url: https://dev.mysql.com/doc/refman/8.4/en/view-restrictions.html
    kind: reference
---

Every table in a database that anybody else uses has two jobs. One is to store rows the way the
storage wants them: short column names, a history of renames, columns split in two because somebody
needed a first name on its own. The other is to be the thing applications select from, which wants
the opposite - names that mean something, a shape that does not move, and a promise that next
Tuesday's migration will not break the dashboard.

A view is how you let those two jobs come apart. The table is private, the view is public, and the
rewriter resolves one into the other on every query. This lesson is about exactly how much that
buys, because the promise is real but it is narrower than people assume, and the places it leaks are
all measurable.

Start with a table whose column names are the storage's business and a view that gives them the
public ones.

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE iv_t (id int PRIMARY KEY, cust text NOT NULL, amt numeric(10,2), st text)"
$ psql -q -c "INSERT INTO iv_t SELECT g, 'c' || g, g * 1.25, CASE WHEN g % 4 = 0 THEN 'paid' ELSE 'open' END FROM generate_series(1,1000) g"
$ psql -c "CREATE VIEW iv_order AS SELECT id, cust AS customer, amt AS amount, st AS status FROM iv_t"
CREATE VIEW
$ psql -tA -F '|' -c "select count(*), count(*) filter (where status = 'paid') from iv_order"
1000|250
```

A thousand orders, two hundred and fifty of them paid, read through four column names that do not
appear in the table at all. The definition says how.

```console runnable
$ psql -tAc "select pg_get_viewdef('iv_order'::regclass, true)"
 SELECT id,
    cust AS customer,
    amt AS amount,
    st AS status
   FROM iv_t;
```

Three of the four columns are renamed by an AS. That regenerated text is the first clue about what is
stored: PostgreSQL did not keep the string you typed, it kept a parse tree, and printing a definition
builds new text out of it. The next section is what that fact is worth.

## A rename nobody downstream notices

Rename the table's column, which is the most common thing a migration does and the thing a
hand-written query layer dreads.

```console runnable
$ psql -c "ALTER TABLE iv_t RENAME COLUMN cust TO customer_name"
ALTER TABLE
$ psql -tAc "select pg_get_viewdef('iv_order'::regclass, true)"
 SELECT id,
    customer_name AS customer,
    amt AS amount,
    st AS status
   FROM iv_t;
```

The view's definition now reads `customer_name AS customer`. Nobody edited it. The parse tree stores
a reference to column number two of that table, not the name `cust`, so a rename changes what the
printed definition says and changes nothing about what the view does. Prove it on the public side.

```console runnable
$ psql -tA -F '|' -c "select column_name, data_type from information_schema.columns where table_name = 'iv_order' order by ordinal_position"
id|integer
customer|text
amount|numeric
status|text
$ psql -tA -F '|' -c "select id, customer, amount, status from iv_order where customer = 'c777'"
777|c777|971.25|open
```

Four columns, the same names, the same types, the same row. A reader asking for `customer` has no way
to find out that the column behind it has been called something else since this morning. This is the
whole feature in one measurement, and everything else in the lesson is a boundary on it.

## The table can move house

Renaming the table itself is the same story.

```console runnable
$ psql -c "ALTER TABLE iv_t RENAME TO iv_order_row"
ALTER TABLE
$ psql -tAc "select count(*) from iv_order"
1000
```

The view does not care. And moving the table to another schema entirely, which is how a storage
layer gets separated from a public one, is also the same story.

```console runnable
$ psql -q -c "CREATE SCHEMA store"
$ psql -c "ALTER TABLE iv_order_row SET SCHEMA store"
ALTER TABLE
$ psql -tAc "select count(*) from iv_order"
1000
$ psql -tAc "select pg_get_viewdef('iv_order'::regclass, true)"
 SELECT id,
    customer_name AS customer,
    amt AS amount,
    st AS status
   FROM store.iv_order_row;
```

The count is unchanged and the printed definition now says `FROM store.iv_order_row`. The dependency
is on the table's identity - its oid - and names are a presentation detail that gets regenerated
every time you ask. Compare that with what [[changing-a-live-schema]] had to say about renames
breaking everything that holds a name: a view is the thing that makes a rename safe, and this is why.

## Adding to the interface

Storage changes sometimes add rather than rename. Split the customer into two columns and fill them.

```console runnable
$ psql -q -c "ALTER TABLE store.iv_order_row ADD COLUMN first_name text, ADD COLUMN last_name text"
$ psql -q -c "UPDATE store.iv_order_row SET first_name = 'f' || id, last_name = 'l' || id"
```

Those columns are in the table and invisible in the view, which is the default and usually correct -
a view publishes what it names and nothing else. Publishing one more thing is a CREATE OR REPLACE
VIEW with an extra entry on the end.

```console runnable
$ psql -c "CREATE OR REPLACE VIEW iv_order AS SELECT id, customer_name AS customer, amt AS amount, st AS status, first_name || ' ' || last_name AS full_name FROM store.iv_order_row"
CREATE VIEW
$ psql -tA -F '|' -c "select id, customer, amount, status, full_name from iv_order where id = 7"
7|c7|8.75|open|f7 l7
```

A new column appended, built out of two base columns the reader will never see, and the four existing
columns untouched. That is the one change CREATE OR REPLACE is allowed to make, and the next three
blocks are the three it is not.

```console runnable
$ psql -c "CREATE OR REPLACE VIEW iv_order AS SELECT id, customer_name AS customer, amt AS amount, st AS state, first_name || ' ' || last_name AS full_name FROM store.iv_order_row" 2>&1 | head -3
ERROR:  cannot change name of view column "status" to "state"
HINT:  Use ALTER VIEW ... RENAME COLUMN ... to change name of view column instead.
```

Renaming a column is refused, with a hint naming the statement that does it. The existing columns are
matched up by position, so column four is still `status` and offering `state` instead is a change to
the contract rather than a new definition.

```console runnable
$ psql -c "CREATE OR REPLACE VIEW iv_order AS SELECT id, customer_name AS customer, amt::int AS amount, st AS status, first_name || ' ' || last_name AS full_name FROM store.iv_order_row" 2>&1 | head -2
ERROR:  cannot change data type of view column "amount" from numeric(10,2) to integer
```

Changing a type is refused, and the message spells out both types. A reader that parsed a numeric
would get an integer and nobody told it.

```console runnable
$ psql -c "CREATE OR REPLACE VIEW iv_order AS SELECT id, customer_name AS customer, amt AS amount, st AS status FROM store.iv_order_row" 2>&1 | head -2
ERROR:  cannot drop columns from view
```

Dropping a column is refused in four words. Which means the interface can only grow in place -
anything else is a DROP and a CREATE, and the next sections are about what that costs.

```console runnable
$ psql -c "CREATE OR REPLACE VIEW iv_order AS SELECT id, customer_name AS customer, amt AS amount, st AS status, first_name || ' ' || last_name AS full_name, 1 AS version FROM store.iv_order_row"
CREATE VIEW
$ psql -tAc "select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_name = 'iv_order'"
id,customer,amount,status,full_name,version
```

Appending works again, this time a constant, and the view now publishes six columns. A version number
as a literal column is a cheap trick worth knowing: a client can ask the interface what it is talking
to.

## The dependency that makes the promise

The reason a rename slides under a view is a recorded dependency, and the same record is what stops
the storage changing in ways the view could not survive.

```console runnable
$ psql -c "ALTER TABLE store.iv_order_row DROP COLUMN st" 2>&1 | head -4
ERROR:  cannot drop column st of table store.iv_order_row because other objects depend on it
DETAIL:  view iv_order depends on column st of table store.iv_order_row
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The column cannot be dropped, the view is named in the detail, and the hint offers CASCADE - which
would drop the view, not save it. Type changes are refused in the same spirit.

```console runnable
$ psql -c "ALTER TABLE store.iv_order_row ALTER COLUMN amt TYPE float8" 2>&1 | head -3
ERROR:  cannot alter type of a column used by a view or rule
DETAIL:  rule _RETURN on view iv_order depends on column "amt"
```

This time the thing that depends on the column is named as `rule _RETURN on view iv_order`, which is
the rewrite rule a view actually is. Count the dependencies and you get the shape of the lock.

```console runnable
$ psql -tAc "select count(*) from pg_depend d join pg_rewrite r on r.oid = d.objid where r.ev_class = 'iv_order'::regclass and d.refobjid = 'store.iv_order_row'::regclass and d.refobjsubid > 0"
6
```

Six columns of that table are pinned by this one view, which is every column the definition mentions:
the id, the renamed customer, the amount, the status, and the two halves of the name. [[the-catalogs]]
is where that join comes from, and `pg_depend` is worth knowing by name the first time a drop is
refused for a reason you cannot see.

## Changing a type means replacing the view

Since the type change is refused while the view exists, the migration is drop, change, recreate - and
it belongs in one transaction, because a view that does not exist for two seconds is an outage for
everybody reading it.

```console runnable
$ psql -c "BEGIN; DROP VIEW iv_order; ALTER TABLE store.iv_order_row ALTER COLUMN amt TYPE float8; CREATE VIEW iv_order AS SELECT id, customer_name AS customer, amt AS amount, st AS status, first_name || ' ' || last_name AS full_name, 1 AS version FROM store.iv_order_row; COMMIT"
BEGIN
DROP VIEW
ALTER TABLE
CREATE VIEW
COMMIT
$ psql -tA -F '|' -c "select column_name, data_type from information_schema.columns where table_name = 'iv_order' order by ordinal_position"
id|integer
customer|text
amount|double precision
status|text
full_name|text
version|integer
```

Five tags, one transaction, and afterwards the public column is a double precision where it was a
numeric. Readers saw either the old interface or the new one. That is the pattern for every change
CREATE OR REPLACE refuses, and it has a cost worth stating plainly: everything attached to the view
goes when the view goes - its privileges, its comment, any view built on top of it - so the same
transaction has to put all of it back. See [[migrations]] for the general version.

## What the shape does not carry

A view publishes names and types. It does not publish nullability.

```console runnable
$ psql -tA -F '|' -c "select column_name, is_nullable from information_schema.columns where table_name = 'iv_order' order by ordinal_position"
id|YES
customer|YES
amount|YES
status|YES
full_name|YES
version|YES
$ psql -tA -F '|' -c "select column_name, is_nullable from information_schema.columns where table_schema = 'store' and table_name = 'iv_order_row' order by ordinal_position"
id|NO
customer_name|NO
amt|YES
st|YES
first_name|YES
last_name|YES
```

Every column of the view says YES, including `customer`, whose base column says NO. The view's
columns are expressions, and an expression is nullable as far as the catalog is concerned - so a
client that generates its own types from the interface will decide every field is optional. The
constraint is still there, though, and it is still enforced.

```console runnable
$ psql -c "INSERT INTO iv_order (id, customer, status) VALUES (2001, NULL, 'open')" 2>&1 | head -3
ERROR:  null value in column "customer_name" of relation "iv_order_row" violates not-null constraint
DETAIL:  Failing row contains (2001, null, null, open, null, null).
```

The refusal names the base table and the base column, and the failing row is printed in the table's
shape with six values rather than the view's three. A write through a view meets the table's rules
with the table's vocabulary. That is the honest summary of the leak: the constraints are invisible in
the interface and present in the behaviour, which is the worst combination for anybody generating
code from the catalog. [[constraints]] has what is enforced; [[from-application-code]] has what to do
about it.

## Who may read what

The other half of the word interface is access. A view is a privilege boundary by default: the
reader needs rights on the view and no rights at all on what the view reads.

```console runnable
$ psql -q -c "CREATE ROLE iv_reader"
$ psql -q -c "GRANT USAGE ON SCHEMA public TO iv_reader" -c "GRANT SELECT ON iv_order TO iv_reader"
$ psql -q -tAc "SET ROLE iv_reader; select count(*) from iv_order"
1000
```

A role with USAGE on the public schema and SELECT on one view reads a thousand rows out of a table in
a schema it has never been granted anything on. The query runs with the view owner's rights, which is
what makes this work, and it is why a view over a table in another schema is the standard way to
publish part of something.

```console runnable
$ psql -q -c "SET ROLE iv_reader; select count(*) from store.iv_order_row" 2>&1 | head -3
ERROR:  permission denied for schema store
LINE 1: SET ROLE iv_reader; select count(*) from store.iv_order_row
                                                 ^
```

Reached directly, the same table is refused at the schema. So the view is not a convenience over an
accessible table, it is the only route this role has.

```console runnable
$ psql -tA -F '|' -c "select relname, reloptions from pg_class where relname = 'iv_order'"
iv_order|
$ psql -q -c "ALTER VIEW iv_order SET (security_invoker = true)"
$ psql -q -c "SET ROLE iv_reader; select count(*) from iv_order" 2>&1 | head -3
ERROR:  permission denied for table iv_order_row
```

`reloptions` is empty, which is the default, and the default is the behaviour above. Set
`security_invoker` and the view runs with the rights of whoever is reading it instead, which turns the
boundary off: the same role now needs SELECT on `iv_order_row` and does not have it. Note which name
the refusal uses - the base table's, so the error itself tells the reader what the view was hiding.

```console runnable
$ psql -q -c "ALTER VIEW iv_order RESET (security_invoker)"
$ psql -q -tAc "SET ROLE iv_reader; select count(*) from iv_order"
1000
```

Reset the option and the boundary is back. Both behaviours are useful and the choice is not about
convenience: a view that exists to publish a subset of a private table wants the default, and a view
that exists to be a convenience over tables the reader can already read wants
`security_invoker = true` so that row-level policies and grants keep applying to them.
[[roles-and-security]] is the whole subject.

## Two versions of one table

An interface that cannot change is not much use either. Two views over the same table, in a schema of
their own, is how a change gets made without a flag day.

```console runnable
$ psql -q -c "CREATE SCHEMA api"
$ psql -q -c "CREATE VIEW api.order_v1 AS SELECT id, customer_name AS customer, amt AS amount FROM store.iv_order_row"
$ psql -q -c "CREATE VIEW api.order_v2 AS SELECT id, first_name || ' ' || last_name AS name, amt AS amount, st AS status FROM store.iv_order_row"
$ psql -tA -F '|' -c "select table_name, count(*) from information_schema.columns where table_schema = 'api' group by 1 order by 1"
order_v1|3
order_v2|4
```

Three columns in version one, four in version two with the name assembled differently. Both read the
same rows. A client moves when it is ready, and the schema is a namespace that makes the versions
look like what they are.

```console runnable
$ psql -q -tA -F '|' -c "SET search_path = api; select id, name, amount, status from order_v2 where id = 7"
7|f7 l7|8.75|open
$ psql -c "DROP VIEW api.order_v1"
DROP VIEW
$ psql -tAc "select count(*) from api.order_v2"
1000
```

Reading through `search_path` means a client never writes the storage schema's name at all. Dropping
version one when its last reader is gone is a one-line statement that touches nothing else, because
nothing else depended on it - the table has no idea how many views are pointed at it.

## The plan is not part of the interface

The last thing a view insulates readers from is the one most worth having: how the query runs.

```console runnable
$ psql -c "explain (costs off) select count(*) from iv_order where customer = 'c777'"
                   QUERY PLAN
------------------------------------------------
 Aggregate
   ->  Seq Scan on iv_order_row
         Filter: (customer_name = 'c777'::text)
(3 rows)
```

A sequential scan over a thousand rows with a filter, which is what the rewriter produced after
inlining the definition. Now index the base column the view renames and look again.

```console runnable
$ psql -q -c "CREATE INDEX iv_cust ON store.iv_order_row (customer_name)"
$ psql -q -c "ANALYZE store.iv_order_row"
$ psql -c "explain (costs off) select count(*) from iv_order where customer = 'c777'"
                     QUERY PLAN
-----------------------------------------------------
 Aggregate
   ->  Index Only Scan using iv_cust on iv_order_row
         Index Cond: (customer_name = 'c777'::text)
(3 rows)
```

An index only scan on the base table, with the base column's name in the condition, under exactly the
same six-column interface. Nothing a client sees changed and the work the server does changed
completely. That is the freedom the indirection buys, and it is the one leak that is a feature -
[[indexes]] and [[explain-and-the-planner]] are where that work gets done.

## Other engines

The question that decides how far a view can be trusted as an interface is what the engine stores
when you create one. PostgreSQL stores a parse tree. MySQL stores text.

```console runnable
$ mysql learner -e "drop view if exists iv_mv; drop table if exists iv_m;"
$ mysql learner -e "create table iv_m (id int primary key, cust varchar(20), amt decimal(10,2)); insert into iv_m values (1, 'c1', 10), (2, 'c2', 20); create view iv_mv as select id, cust as customer, amt as amount from iv_m;"
$ mysql learner -B -N -e "select concat(id, '|', customer, '|', amount) from iv_mv"
1|c1|10.00
2|c2|20.00
```

Two rows through a view with the same renaming shape. Now rename the base column, exactly as above.

```console runnable
$ mysql learner -e "alter table iv_m rename column cust to customer_name;"
$ mysql learner -B -N -e "select concat(id, '|', customer, '|', amount) from iv_mv" 2>&1 | head -2
ERROR 1356 (HY000) at line 1: View 'learner.iv_mv' references invalid table(s) or column(s) or function(s) or definer/invoker of view lack rights to use them
```

The rename is accepted and the view is broken: error 1356, and a message that offers four possible
causes because the engine cannot tell which one it is. The stored text still says `cust`, and nothing
checked it until somebody read the view. A MySQL migration that renames a column has to find and
recreate every view over it.

SQLite stores text too, and handles this differently.

```console runnable
$ mysql learner -e "drop view if exists iv_mv; drop table if exists iv_m;"
$ rm -f ~/lab/iv.db
$ sqlite3 ~/lab/iv.db "create table t (id int primary key, cust text, amt real); insert into t values (1, 'c1', 10.0), (2, 'c2', 20.0); create view v as select id, cust as customer, amt as amount from t; select id || '|' || customer || '|' || amount from v;"
1|c1|10.0
2|c2|20.0
```

Two rows, the same shape. Rename the column.

```console runnable
$ sqlite3 ~/lab/iv.db "alter table t rename column cust to customer_name; select id || '|' || customer || '|' || amount from v;"
1|c1|10.0
2|c2|20.0
$ sqlite3 ~/lab/iv.db "select sql from sqlite_master where name = 'v';"
CREATE VIEW v as select id, customer_name as customer, amt as amount from t
```

The view still works - and the stored SQL has been edited. SQLite rewrote the view's text when the
column was renamed, which gets to the same place as PostgreSQL by the opposite route: not a reference
that was never a name, but a name that got found and replaced. The difference shows up at the edges,
because a text rewrite can only fix what it can parse and recognise, while a parse tree had nothing
to fix. [[other-engines]] collects the rest.

```console runnable
$ rm -f ~/lab/iv.db
$ psql -q -c "DROP OWNED BY iv_reader" -c "DROP ROLE iv_reader"
$ psql -q -c "DROP VIEW api.order_v2" -c "DROP SCHEMA api" -c "DROP VIEW iv_order" -c "DROP TABLE store.iv_order_row" -c "DROP SCHEMA store"
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
```

So the promise, stated exactly. A view fixes the names, the types and the order of the columns a
reader sees, and under it you may rename columns, rename the table, move it to another schema, add
columns, add indexes and change the plan. You may append a column to the interface. You may not
rename, retype, reorder or remove one without replacing the view, and the view's existence blocks the
column drops and type changes that would have broken it. Nullability, defaults and constraints are
not published, but they are enforced. And who may read the table is a separate question the view
answers by default and `security_invoker` hands back.

That is a smaller promise than it first sounds like and a much better deal than the alternative,
which is every consumer knowing your column names.


```quiz
id: iv-rename
question: "A view selects a table's column with an alias. The table's column is renamed. What happens?"
options:
  - text: Nothing the reader can see; the printed definition shows the new base name and the view's own column keeps its name and type
    correct: true
  - text: The view breaks until it is recreated, because its definition names the old column
    correct: false
  - text: The view's column is renamed to match the base column
    correct: false
  - text: The rename is refused, because a view depends on that column
    correct: false
explain: "PostgreSQL stores a parse tree that refers to the column by number, not the text you typed, and regenerates the definition on demand. A rename changes what that regenerated text says and changes nothing about the view's shape or behaviour."
```
```quiz
id: iv-move
question: "The table under a view is renamed and then moved to another schema. What does the view do?"
options:
  - text: It keeps working, and its printed definition shows the new schema-qualified name
    correct: true
  - text: It keeps working only while the old schema stays on the search_path
    correct: false
  - text: It breaks on the move, because the schema is part of the stored definition
    correct: false
  - text: The move is refused while the view exists
    correct: false
explain: "The dependency is on the table's oid, which survives both operations. Names in a view's definition are regenerated from the catalog every time you ask for them."
```
```quiz
id: iv-replace
question: "Which change can CREATE OR REPLACE VIEW make to an existing view?"
options:
  - text: Append a column to the end of the list, and change the query however it likes
    correct: true
  - text: Rename an existing column, since the new definition replaces the old one
    correct: false
  - text: Change an existing column's type, as long as the values convert
    correct: false
  - text: Remove a column that nothing reads any more
    correct: false
explain: "Existing columns are matched by position and must keep their names and types. Appending is allowed. Everything else is refused, which means a view's published shape can only grow in place."
```
```quiz
id: iv-depend
question: "ALTER TABLE DROP COLUMN on a column a view selects is refused, and the hint suggests CASCADE. What would CASCADE do?"
options:
  - text: Drop the view along with the column
    correct: true
  - text: Drop the column and rewrite the view without it
    correct: false
  - text: Drop the column and leave the view broken until it is recreated
    correct: false
  - text: Nothing; CASCADE is not accepted on a column drop
    correct: false
explain: "CASCADE drops the dependent objects, and the view is a dependent object. The recorded dependency that makes a rename invisible is the same one that will not let the column disappear underneath it."
```
```quiz
id: iv-retype
question: "A base column's type has to change, and a view selects it. What is the sequence?"
options:
  - text: Drop the view, change the type, recreate the view - all in one transaction, and put back everything that was attached to it
    correct: true
  - text: CREATE OR REPLACE the view with a cast, then change the type
    correct: false
  - text: ALTER VIEW the column's type first, then the table's
    correct: false
  - text: ALTER TABLE with CASCADE, which recreates the view for you
    correct: false
explain: "The type change is refused while the view exists, and the view cannot be replaced with a different type for that column, so the only route is drop and recreate. One transaction keeps readers from ever meeting a missing view, and the privileges, comments and dependent views that went with the old one have to be restored by that same transaction."
```
```quiz
id: iv-nullable
question: "A view selects a base column that is NOT NULL. What does information_schema say about the view's column, and what happens on an insert of a null through the view?"
options:
  - text: It says the column is nullable, and the insert is refused by the table's constraint
    correct: true
  - text: It says the column is not nullable, and the insert is refused
    correct: false
  - text: It says the column is nullable, and the insert succeeds
    correct: false
  - text: It says the column is not nullable, which is why the insert is refused
    correct: false
explain: "A view's columns are expressions, so the catalog reports every one of them as nullable whatever the base column says. The constraint is still enforced, and the refusal names the base table and base column rather than the view's."
```
```quiz
id: iv-privs
question: "A role has SELECT on a view and nothing at all on the table behind it. What can it read, with the view's options at their defaults?"
options:
  - text: The view, because the query runs with the view owner's rights
    correct: true
  - text: Nothing, because reading a view reads the table
    correct: false
  - text: The view and the table, because the grant on the view implies one on the table
    correct: false
  - text: The view, but only the columns the role has been granted on the table
    correct: false
explain: "By default a view is a privilege boundary: rights are checked against its owner, so a view is the standard way to publish part of a table nobody else may read. ALTER VIEW SET security_invoker = true switches to the reader's own rights, and then they need SELECT on the base table."
```
```quiz
id: iv-plan
question: "An index is created on the base column a view renames. What changes?"
options:
  - text: The plan for a query through the view, and nothing a reader of the interface can see
    correct: true
  - text: Nothing, because the view's definition was fixed when it was created
    correct: false
  - text: The view's column list, which now includes the indexed column
    correct: false
  - text: Nothing until the view is recreated against the index
    correct: false
explain: "The rewriter inlines the view before the planner runs, so the planner sees the base table and every index on it. Tuning behind a stable interface is the one thing about a view that is free."
```
```quiz
id: iv-engines
question: "The same rename - a base column a view selects - in all three engines. What happens?"
options:
  - text: PostgreSQL regenerates the definition from a parse tree, SQLite rewrites the stored text, and MySQL leaves the stale text and fails with error 1356 on the next read
    correct: true
  - text: All three keep working, because all three track the dependency
    correct: false
  - text: All three break, and the view has to be recreated by hand
    correct: false
  - text: PostgreSQL and MySQL keep working; SQLite has no views
    correct: false
explain: "What the engine stores decides the answer. A parse tree has no name to go stale. SQLite stores text and edits it on a rename. MySQL stores text and does not, so the view stays broken until somebody recreates it - and nothing says so until the next read."
```

```mistakes
- mistake: "Believing a view makes any schema change safe"
  fix: "It makes renames and moves safe. A type change or a column drop is refused outright while the view exists, which is a different kind of protection - the storage is pinned by its own interface until you replace the view."
- mistake: "Trying to rename a view's column with CREATE OR REPLACE VIEW"
  fix: "Existing columns are matched by position and the names have to match, so a new alias is refused with a hint naming the right statement. ALTER VIEW ... RENAME COLUMN is what renames one, and it changes the interface, so the consumers need telling either way."
- mistake: "Reordering the select list of an existing view"
  fix: "Positions are the identity of the columns, so a reorder reads as a rename of each position and is refused with a message about one pair of names that looks nothing like the change you made. Append at the end or replace the view."
- mistake: "Dropping and recreating a view without putting back what hung off it"
  fix: "The privileges, the comment and any view built on top go with it. Script the whole set, run it in one transaction, and check afterwards that the grants are as they were - a missing GRANT shows up as an outage in whoever had it."
- mistake: "Generating client types from the view and trusting the nullability"
  fix: "Every view column reports as nullable, including the ones over NOT NULL base columns, so a generator makes every field optional. Read the base table for that, or put the real contract in the generator's input rather than inferring it from the interface."
- mistake: "Expecting an error through a view to be phrased in the view's vocabulary"
  fix: "A write through a view is rewritten to a write against the table, and the refusal names the table, the base column and the row in the table's shape. A client that pattern-matches on error text will not recognise names it has never been shown."
- mistake: "Granting SELECT on the base table as well, to be safe"
  fix: "That is the one grant that undoes the boundary - once the reader can read the table, the view is a convenience and not an interface. Grant on the view, leave the table alone, and let the view's owner be the one with access."
- mistake: "Turning on security_invoker without knowing who reads the view"
  fix: "It switches the rights check to the reader, so every consumer suddenly needs SELECT on the base tables. It is the right setting for a view that is a convenience over tables the reader already has, and it breaks a view that exists to publish a subset."
- mistake: "Treating a view as a performance boundary"
  fix: "The definition is inlined before planning, so a view neither caches nor slows anything by itself, and a plan change behind it is invisible in the shape and very visible in the latency. Measure the query through the view, because that is what the client runs."
- mistake: "Keeping one view forever instead of versioning it"
  fix: "A change that CREATE OR REPLACE refuses means every consumer moves on the same day. Two views in a schema of their own let them move one at a time, and the old one is dropped when its last reader is gone - a statement that touches nothing else."
```

## Practice

```task
id: xi-rename
title: "A rename and a move under a stable shape"
goal: |
  Work in `/home/learner/lab/views/interface/rename`. The table `xi_t (id int PRIMARY KEY, cust text
  NOT NULL, amt numeric(10,2))` holds two hundred rows, and the view `xi_v` publishes them as `id`,
  `customer` and `amount`.

  Record the interface, then change the storage underneath it: rename `cust` to `customer_name`,
  create a schema called `xi_store`, and move the table into it. Then record the interface again,
  and read the view to prove it still answers.

  Write four files:

  1. `before.txt`: one line, the view's column names in order, comma separated.
  2. `after.txt`: the same line, written after both changes.
  3. `def.txt`: one line, the FROM line of the view's regenerated definition with its leading spaces
     removed.
  4. `rows.txt`: one line, the number of rows in the view and the sum of its amounts.
folder: /home/learner/lab/views/interface/rename
setup: |
  mkdir -p /home/learner/lab/views/interface/rename
  rm -f /home/learner/lab/views/interface/rename/*.txt
  psql -q -c "DROP VIEW IF EXISTS xi_v" -c "DROP SCHEMA IF EXISTS xi_store CASCADE" -c "DROP TABLE IF EXISTS xi_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xi_t (id int PRIMARY KEY, cust text NOT NULL, amt numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xi_t SELECT g, 'c' || g, g * 2.50 FROM generate_series(1,200) g" 2>/dev/null
  psql -q -c "CREATE VIEW xi_v AS SELECT id, cust AS customer, amt AS amount FROM xi_t" 2>/dev/null
hints:
  - "string_agg over information_schema.columns, ordered by ordinal_position, puts the whole shape on one line."
  - "ALTER TABLE ... SET SCHEMA moves a table; the schema has to exist first."
  - "pg_get_viewdef prints several lines; grep the one with FROM in it and strip the indentation."
checks:
  - name: The shape before the change
    run: cd /home/learner/lab/views/interface/rename && test -s before.txt && cat before.txt
    expect: "id,customer,amount"
  - name: The same shape after a rename and a move
    run: cd /home/learner/lab/views/interface/rename && test -s after.txt && cat after.txt
    expect: "id,customer,amount"
  - name: The definition followed the table
    run: cd /home/learner/lab/views/interface/rename && test -s def.txt && cat def.txt
    expect: "FROM xi_store.xi_t;"
  - name: And the view still answers
    run: cd /home/learner/lab/views/interface/rename && test -s rows.txt && cat rows.txt
    expect: "200|50250.00"
solution: |
  cd /home/learner/lab/views/interface/rename
  psql -q -tAc "select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_name = 'xi_v'" > before.txt
  psql -q -c "ALTER TABLE xi_t RENAME COLUMN cust TO customer_name"
  psql -q -c "CREATE SCHEMA xi_store"
  psql -q -c "ALTER TABLE xi_t SET SCHEMA xi_store"
  psql -q -tAc "select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_name = 'xi_v'" > after.txt
  psql -q -tAc "select pg_get_viewdef('xi_v'::regclass, true)" | grep FROM | sed -e 's/^ *//' > def.txt
  psql -q -tA -F '|' -c "select count(*), sum(amount) from xi_v" > rows.txt
  cat before.txt after.txt def.txt rows.txt
```

```task
id: xi-replace
title: "What a replacement may change"
goal: |
  Work in `/home/learner/lab/views/interface/replace`. The table `xi_r` holds fifty rows and the view
  `xi_rv` publishes `id`, `customer` and `amount`.

  Find the edges of CREATE OR REPLACE VIEW by trying all four kinds of change against the same view:
  rename `amount` to nothing and `customer` to `client`; keep the names but cast the amount to `int`;
  leave the amount out altogether; and finally append a fourth column `tax`, twenty per cent of the
  amount, keeping the first three exactly as they are.

  Write four files:

  1. `name.txt`: the error and the hint from the rename attempt, two lines.
  2. `type.txt`: one line, the error from the cast attempt.
  3. `drop.txt`: one line, the error from leaving a column out.
  4. `cols.txt`: one line, the view's column names in order after the append succeeded.
folder: /home/learner/lab/views/interface/replace
setup: |
  mkdir -p /home/learner/lab/views/interface/replace
  rm -f /home/learner/lab/views/interface/replace/*.txt
  psql -q -c "DROP VIEW IF EXISTS xi_rv" -c "DROP TABLE IF EXISTS xi_r CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xi_r (id int PRIMARY KEY, cust text, amt numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xi_r SELECT g, 'c' || g, g * 4.00 FROM generate_series(1,50) g" 2>/dev/null
  psql -q -c "CREATE VIEW xi_rv AS SELECT id, cust AS customer, amt AS amount FROM xi_r" 2>/dev/null
hints:
  - "The errors go to standard error; redirect and keep the first line or two."
  - "Twenty per cent of a numeric is amt * 0.2, and the column it produces is new, so it goes last."
  - "The successful statement prints CREATE VIEW, which is not one of the four files."
checks:
  - name: A new name for an existing column is refused with the statement that does it
    run: cd /home/learner/lab/views/interface/replace && test -s name.txt && cat name.txt
    expect: |
      ERROR:  cannot change name of view column "customer" to "client"
      HINT:  Use ALTER VIEW ... RENAME COLUMN ... to change name of view column instead.
  - name: A new type for an existing column is refused with both types named
    run: cd /home/learner/lab/views/interface/replace && test -s type.txt && cat type.txt
    expect: 'ERROR:  cannot change data type of view column "amount" from numeric(10,2) to integer'
  - name: Leaving a column out is refused in four words
    run: cd /home/learner/lab/views/interface/replace && test -s drop.txt && cat drop.txt
    expect: "ERROR:  cannot drop columns from view"
  - name: Appending one is allowed
    run: cd /home/learner/lab/views/interface/replace && test -s cols.txt && cat cols.txt
    expect: "id,customer,amount,tax"
solution: |
  cd /home/learner/lab/views/interface/replace
  psql -c "CREATE OR REPLACE VIEW xi_rv AS SELECT id, cust AS client, amt AS amount FROM xi_r" 2>&1 | head -2 > name.txt
  psql -c "CREATE OR REPLACE VIEW xi_rv AS SELECT id, cust AS customer, amt::int AS amount FROM xi_r" 2>&1 | head -1 > type.txt
  psql -c "CREATE OR REPLACE VIEW xi_rv AS SELECT id, cust AS customer FROM xi_r" 2>&1 | head -1 > drop.txt
  psql -q -c "CREATE OR REPLACE VIEW xi_rv AS SELECT id, cust AS customer, amt AS amount, amt * 0.2 AS tax FROM xi_r"
  psql -q -tAc "select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_name = 'xi_rv'" > cols.txt
  cat name.txt type.txt drop.txt cols.txt
```

```task
id: xi-grant
title: "A view that publishes part of a private table"
goal: |
  Work in `/home/learner/lab/views/interface/grant`. The schema `xi_priv` holds a table
  `xi_p (id int PRIMARY KEY, secret text, amount numeric(10,2))` with a hundred rows, and the role
  `xi_reader` exists with no privileges on anything.

  Publish two of those three columns and nothing else. Create a view `xi_pv` in the public schema
  selecting `id` and `amount`, grant the role USAGE on the public schema and SELECT on the view, and
  read the view as that role. Then show both sides of the boundary: that the role cannot reach the
  table directly, that setting `security_invoker` on the view takes the view away from it too, and
  that resetting the option gives it back.

  Write four files:

  1. `view.txt`: one line, the row count and the sum of amounts the role reads through the view.
  2. `table.txt`: one line, what the role gets when it selects from the table itself.
  3. `invoker.txt`: one line, what it gets from the view with `security_invoker` turned on.
  4. `back.txt`: one line, the row count it reads once the option is reset.
folder: /home/learner/lab/views/interface/grant
setup: |
  mkdir -p /home/learner/lab/views/interface/grant
  rm -f /home/learner/lab/views/interface/grant/*.txt
  psql -q -c "DROP OWNED BY xi_reader" 2>/dev/null
  psql -q -c "DROP ROLE IF EXISTS xi_reader" 2>/dev/null
  psql -q -c "DROP VIEW IF EXISTS xi_pv" -c "DROP SCHEMA IF EXISTS xi_priv CASCADE" 2>/dev/null
  psql -q -c "CREATE SCHEMA xi_priv" 2>/dev/null
  psql -q -c "CREATE TABLE xi_priv.xi_p (id int PRIMARY KEY, secret text, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xi_priv.xi_p SELECT g, 's' || g, g * 1.00 FROM generate_series(1,100) g" 2>/dev/null
  psql -q -c "CREATE ROLE xi_reader" 2>/dev/null
hints:
  - "SET ROLE and the query in one -c string run as that role for the rest of the statement."
  - "The denial on the table comes from the schema, not the table, so the name in it is the schema's."
  - "ALTER VIEW ... SET (security_invoker = true) and ALTER VIEW ... RESET (security_invoker)."
checks:
  - name: The role reads what the view publishes
    run: cd /home/learner/lab/views/interface/grant && test -s view.txt && cat view.txt
    expect: "100|5050.00"
  - name: And cannot reach the table it comes from
    run: cd /home/learner/lab/views/interface/grant && test -s table.txt && cat table.txt
    expect: "ERROR:  permission denied for schema xi_priv"
  - name: With security_invoker the view needs the reader's own rights
    run: cd /home/learner/lab/views/interface/grant && test -s invoker.txt && cat invoker.txt
    expect: "ERROR:  permission denied for table xi_p"
  - name: Resetting the option restores the boundary
    run: cd /home/learner/lab/views/interface/grant && test -s back.txt && cat back.txt
    expect: "100"
solution: |
  cd /home/learner/lab/views/interface/grant
  psql -q -c "CREATE VIEW xi_pv AS SELECT id, amount FROM xi_priv.xi_p"
  psql -q -c "GRANT USAGE ON SCHEMA public TO xi_reader" -c "GRANT SELECT ON xi_pv TO xi_reader"
  psql -q -tA -F '|' -c "SET ROLE xi_reader; select count(*), sum(amount) from xi_pv" > view.txt
  psql -q -c "SET ROLE xi_reader; select count(*) from xi_priv.xi_p" 2>&1 | head -1 > table.txt
  psql -q -c "ALTER VIEW xi_pv SET (security_invoker = true)"
  psql -q -c "SET ROLE xi_reader; select count(*) from xi_pv" 2>&1 | head -1 > invoker.txt
  psql -q -c "ALTER VIEW xi_pv RESET (security_invoker)"
  psql -q -tAc "SET ROLE xi_reader; select count(*) from xi_pv" > back.txt
  cat view.txt table.txt invoker.txt back.txt
```
