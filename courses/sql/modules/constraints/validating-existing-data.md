---
id: validating-existing-data
title: "Validating existing data"
summary: "Every constraint so far was added to an empty table. This one goes on a table with rows in it that break the rule, in two steps that each take a different lock, with the data fixed in between and nothing stopped for longer than a statement."
minutes: 34
objectives:
  - Add a check or a foreign key to a table that breaks it, with NOT VALID
  - Name what a NOT VALID constraint still enforces and what it does not
  - Find the offending rows, since the validation error will not name them
  - Run VALIDATE CONSTRAINT and name the lock it takes and what that lock blocks
  - Say which constraint types have no NOT VALID, and what to do instead
  - Compare the two engines that have no validation step
sources:
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
  - title: "PostgreSQL explicit locking"
    url: https://www.postgresql.org/docs/18/explicit-locking.html
resources:
  - title: "PostgreSQL pg_constraint"
    url: https://www.postgresql.org/docs/18/catalog-pg-constraint.html
    kind: reference
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
    kind: reference
  - title: "MySQL CHECK constraints"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-table-check-constraints.html
    kind: reference
---

Every constraint in this module so far went on a table that was empty or nearly so, and the rule and
the data agreed from the start. Real tables are not like that. The rule arrives years late, the table
has millions of rows, some of them break it, and the statement that adds the constraint wants to read
every one of those rows while holding a lock that stops everything else.

PostgreSQL splits that statement in two. `NOT VALID` records the constraint and enforces it from now
on without looking at the rows that are already there. `VALIDATE CONSTRAINT` reads them, under a much
weaker lock, whenever you are ready. Between the two you fix the data, in batches, at your own pace.

## A constraint the table cannot pass

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS va_chk CASCADE"
$ psql -q -c "CREATE TABLE va_chk (id int PRIMARY KEY, name text, price numeric)"
$ psql -q -c "INSERT INTO va_chk SELECT g, 'item ' || g, case when g % 500 = 0 then -1 else g end FROM generate_series(1,1000) g"
$ psql -tA -F '|' -c "select count(*), count(*) filter (where price < 0) from va_chk"
1000|2
$ psql -c "ALTER TABLE va_chk ADD CONSTRAINT va_chk_price CHECK (price >= 0)" 2>&1 | head -3
ERROR:  check constraint "va_chk_price" of relation "va_chk" is violated by some row
```

A thousand rows, two of them negative, and the whole statement fails. Read the error again: it names
the constraint and the relation, and it does not name a row. There is no DETAIL line, no id, no
value. The server found a row that failed, stopped, and told you only that one exists, which is the
least useful possible answer and the first thing to know about this feature.

The statement also held an AccessExclusiveLock on the table while it scanned it, so on a large table
every reader and every writer waited for the scan, and then the scan failed.

## Adding it without the scan

```console runnable
$ psql -c "ALTER TABLE va_chk ADD CONSTRAINT va_chk_price CHECK (price >= 0) NOT VALID"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, contype, convalidated from pg_constraint where conrelid='va_chk'::regclass and contype='c'"
va_chk_price|c|f
$ psql -c "\d va_chk"
               Table "public.va_chk"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 name   | text    |           |          |
 price  | numeric |           |          |
Indexes:
    "va_chk_pkey" PRIMARY KEY, btree (id)
Check constraints:
    "va_chk_price" CHECK (price >= 0::numeric) NOT VALID
```

The constraint exists. `convalidated` is false, which is the only difference between this row in
`pg_constraint` and an ordinary one, and `\d` prints `NOT VALID` after the expression so that nobody
reading the schema mistakes it for a rule that holds.

The add still took an AccessExclusiveLock, because it changed the table's definition, but it held it
for the length of a catalog write rather than the length of a scan.

## What a NOT VALID constraint still does

```console runnable
$ psql -c "INSERT INTO va_chk VALUES (1001, 'bad', -5)" 2>&1 | head -3
ERROR:  new row for relation "va_chk" violates check constraint "va_chk_price"
DETAIL:  Failing row contains (1001, bad, -5).
$ psql -c "UPDATE va_chk SET name = 'renamed' WHERE id = 500" 2>&1 | head -3
ERROR:  new row for relation "va_chk" violates check constraint "va_chk_price"
DETAIL:  Failing row contains (500, renamed, -1).
```

The first refusal is the point of the whole exercise: the rule is live for everything the application
writes from now on, so the problem stops growing while you clean up behind it.

The second is the one that catches people out. That UPDATE set the name, a column the constraint does
not mention, on a row that was already in the table before the constraint existed. It was refused
anyway, and the DETAIL line shows why: an update writes a new row version, the new version is checked
like any other new row, and `-1` is still in it. A row that breaks a NOT VALID constraint is frozen
until somebody fixes the column that breaks it.

## Finding the rows yourself

The way out is to fix the column the constraint cares about, which is always allowed, because the new
row version satisfies the rule. One row at a time if you have to, in batches if there are many, and
the rest of the table carries on while you work:

```console runnable
$ psql -c "UPDATE va_chk SET price = 0 WHERE id = 500"
UPDATE 1
$ psql -tA -F '|' -c "select id, price from va_chk where price < 0 order by id"
1000|-1
$ psql -c "ALTER TABLE va_chk VALIDATE CONSTRAINT va_chk_price" 2>&1 | head -3
ERROR:  check constraint "va_chk_price" of relation "va_chk" is violated by some row
$ psql -q -c "UPDATE va_chk SET price = 0 WHERE price < 0"
$ psql -c "ALTER TABLE va_chk VALIDATE CONSTRAINT va_chk_price"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid='va_chk'::regclass and contype='c'"
va_chk_price|t
```

The query that finds the rows is the constraint's own expression, negated. Write it once, keep it,
and run it before every validation attempt, because the validation error is the same unhelpful
sentence every time and tells you nothing about how much work is left. Counting with that query is
how you know whether you have two rows to fix or two hundred thousand.

With the data clean the validation succeeds, `convalidated` flips to true, and the constraint is now
indistinguishable from one that was there when the table was created. Running it again is a no-op
rather than an error:

```console runnable
$ psql -c "ALTER TABLE va_chk VALIDATE CONSTRAINT va_chk_price"
ALTER TABLE
```

## The locks of each step

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS va_lk CASCADE"
$ psql -q -c "CREATE TABLE va_lk (id int PRIMARY KEY, price numeric)"
$ psql -q -c "INSERT INTO va_lk SELECT g, g FROM generate_series(1,100) g"
$ printf "BEGIN;\nALTER TABLE va_lk ADD CONSTRAINT va_lk_price CHECK (price >= 0);\nselect mode, granted from pg_locks where relation = 'va_lk'::regclass and locktype = 'relation' order by mode;\nROLLBACK;\n" | psql -q
        mode         | granted
---------------------+---------
 AccessExclusiveLock | t
(1 row)
$ printf "BEGIN;\nALTER TABLE va_lk ADD CONSTRAINT va_lk_price CHECK (price >= 0) NOT VALID;\nselect mode, granted from pg_locks where relation = 'va_lk'::regclass and locktype = 'relation' order by mode;\nCOMMIT;\n" | psql -q
        mode         | granted
---------------------+---------
 AccessExclusiveLock | t
(1 row)
$ printf "BEGIN;\nALTER TABLE va_lk VALIDATE CONSTRAINT va_lk_price;\nselect mode, granted from pg_locks where relation = 'va_lk'::regclass and locktype = 'relation' order by mode;\nCOMMIT;\n" | psql -q
           mode           | granted
--------------------------+---------
 ShareUpdateExclusiveLock | t
(1 row)
```

Both adds take the same lock mode, the strongest one, and the difference is entirely in how long they
hold it: the first one scans the table first, the second one does not. The validation takes
ShareUpdateExclusiveLock, four steps weaker, which is the same mode VACUUM and CREATE INDEX
CONCURRENTLY use. [[locking]] has the table of what conflicts with what.

## What the validation blocks

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS va_big CASCADE"
$ psql -q -c "CREATE TABLE va_big (id int PRIMARY KEY, price numeric)"
$ psql -q -c "INSERT INTO va_big SELECT g, g FROM generate_series(1,200000) g"
$ psql -q -c "ALTER TABLE va_big ADD CONSTRAINT va_big_price CHECK (price >= 0) NOT VALID"
$ (printf "BEGIN;\nALTER TABLE va_big VALIDATE CONSTRAINT va_big_price;\nSELECT pg_sleep(4);\nCOMMIT;\n" | psql -q > /dev/null 2>&1 &)
$ sleep 1
$ psql -c "UPDATE va_big SET price = price WHERE id = 1"
UPDATE 1
$ psql -c "set lock_timeout = '500ms'" -c "VACUUM va_big" 2>&1 | head -3
SET
ERROR:  canceling statement due to lock timeout
$ psql -tA -F '|' -c "select relation::regclass, mode from pg_locks where locktype = 'relation' and relation = 'va_big'::regclass order by mode"
va_big|ShareUpdateExclusiveLock
$ sleep 4
$ psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conname = 'va_big_price'"
va_big_price|t
$ psql -c "VACUUM va_big"
VACUUM
```

A background session validated the constraint on two hundred thousand rows and then held its
transaction open for four seconds, so the lock was visible while the foreground session worked.

The UPDATE went through, because RowExclusiveLock does not conflict with ShareUpdateExclusiveLock:
ordinary reads and writes continue all the way through a validation, which is the whole reason to do
it this way. VACUUM did not, because it wants the same mode the validation is holding, and the
`lock_timeout` turned a wait into an error so the demonstration is deterministic rather than a
guess. Once the transaction ended, the constraint was valid and the vacuum ran.

So the thing to plan around is not readers and writers, it is the other maintenance. A long
validation blocks autovacuum on that table, and blocks any DDL, for its whole duration.

## A foreign key, the same way

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS va_child, va_parent CASCADE"
$ psql -q -c "CREATE TABLE va_parent (id int PRIMARY KEY)"
$ psql -q -c "INSERT INTO va_parent SELECT g FROM generate_series(1,100) g"
$ psql -q -c "CREATE TABLE va_child (id int PRIMARY KEY, parent int)"
$ psql -q -c "INSERT INTO va_child SELECT g, case when g % 50 = 0 then g + 900 else g end FROM generate_series(1,100) g"
$ psql -tA -F '|' -c "select count(*) from va_child c left join va_parent p on p.id = c.parent where p.id is null"
2
$ psql -c "ALTER TABLE va_child ADD CONSTRAINT va_child_parent_fkey FOREIGN KEY (parent) REFERENCES va_parent (id)" 2>&1 | head -3
ERROR:  insert or update on table "va_child" violates foreign key constraint "va_child_parent_fkey"
DETAIL:  Key (parent)=(950) is not present in table "va_parent".
```

Here the error does name the value. A foreign key is validated with a single query, a left join
against the parent, and the first row that query returns becomes the DETAIL line, so you get one bad
key per attempt. That is more than a check constraint gives you and still less than you want.

```console runnable
$ psql -c "ALTER TABLE va_child ADD CONSTRAINT va_child_parent_fkey FOREIGN KEY (parent) REFERENCES va_parent (id) NOT VALID"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, contype, convalidated from pg_constraint where conrelid='va_child'::regclass and contype='f'"
va_child_parent_fkey|f|f
$ psql -c "INSERT INTO va_child VALUES (200, 999)" 2>&1 | head -3
ERROR:  insert or update on table "va_child" violates foreign key constraint "va_child_parent_fkey"
DETAIL:  Key (parent)=(999) is not present in table "va_parent".
$ psql -c "ALTER TABLE va_child VALIDATE CONSTRAINT va_child_parent_fkey" 2>&1 | head -3
ERROR:  insert or update on table "va_child" violates foreign key constraint "va_child_parent_fkey"
DETAIL:  Key (parent)=(950) is not present in table "va_parent".
$ psql -tA -F '|' -c "select c.id, c.parent from va_child c left join va_parent p on p.id = c.parent where p.id is null order by c.id"
50|950
100|1000
```

Write the left join yourself and you get all of them at once, which is the query the validation runs
and the one to run first. Two orphans here, and the choice of what to do with them is a data
question, not a schema one: adopt them under a new parent, null the column, or delete the rows.
Nulling is the cheapest answer and keeps the history, since a null references nothing and the
constraint has nothing to say about it.

```console runnable
$ psql -q -c "UPDATE va_child c SET parent = null WHERE NOT EXISTS (select 1 from va_parent p where p.id = c.parent)"
$ printf "BEGIN;\nALTER TABLE va_child VALIDATE CONSTRAINT va_child_parent_fkey;\nselect relation::regclass, mode from pg_locks where locktype = 'relation' and relation::regclass::text in ('va_child', 'va_parent') order by relation::regclass::text, mode;\nROLLBACK;\n" | psql -q
 relation  |           mode
-----------+--------------------------
 va_child  | AccessShareLock
 va_child  | ShareUpdateExclusiveLock
 va_parent | AccessShareLock
 va_parent | RowShareLock
(4 rows)
$ psql -c "ALTER TABLE va_child VALIDATE CONSTRAINT va_child_parent_fkey"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid='va_child'::regclass and contype='f'"
va_child_parent_fkey|t
```

Four locks for a foreign key where a check took one. The child gets the ShareUpdateExclusiveLock that
marks the validation, and an AccessShareLock because the validation really is a query; the parent gets
AccessShareLock for the join and RowShareLock, because the query ends in FOR KEY SHARE so that nobody
deletes a parent out from under the rows being validated. Writers on both tables carry on. The
transaction that measured the locks rolled back, which left the constraint invalid, and the next
statement validated it for real.

## Not null, which is new in this version

A not-null used to be a column property with no constraint behind it, so there was no way to add one
to a full table except the statement that scans it under the strongest lock:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS va_nn CASCADE"
$ psql -q -c "CREATE TABLE va_nn (id int PRIMARY KEY, email text)"
$ psql -q -c "INSERT INTO va_nn SELECT g, case when g % 50 = 0 then null else 'a' || g end FROM generate_series(1,100) g"
$ psql -c "ALTER TABLE va_nn ALTER COLUMN email SET NOT NULL" 2>&1 | head -3
ERROR:  column "email" of relation "va_nn" contains null values
$ psql -c "ALTER TABLE va_nn ADD CONSTRAINT va_nn_email_nn NOT NULL email NOT VALID"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, contype, convalidated, pg_get_constraintdef(oid) from pg_constraint where conrelid='va_nn'::regclass and contype='n'"
va_nn_email_nn|n|f|NOT NULL email NOT VALID
va_nn_id_not_null|n|t|NOT NULL id
```

PostgreSQL 18 made not-null a real constraint, with a row in `pg_constraint` under its own `contype`
letter `n` and a name you chose, which means it can be added NOT VALID like the others. The primary
key column has one too, created automatically and already valid.

The new constraint is enforced for new rows immediately, and the column is already marked not null in
`pg_attribute`, because a column whose constraint is unvalidated still refuses nulls from now on:

```console runnable
$ psql -tA -F '|' -c "select attname, attnotnull from pg_attribute where attrelid='va_nn'::regclass and attname = 'email'"
email|t
$ psql -c "INSERT INTO va_nn VALUES (200, null)" 2>&1 | head -3
ERROR:  null value in column "email" of relation "va_nn" violates not-null constraint
DETAIL:  Failing row contains (200, null).
$ psql -c "ALTER TABLE va_nn VALIDATE CONSTRAINT va_nn_email_nn" 2>&1 | head -3
ERROR:  column "email" of relation "va_nn" contains null values
$ psql -q -c "UPDATE va_nn SET email = 'filled' WHERE email is null"
$ psql -c "ALTER TABLE va_nn VALIDATE CONSTRAINT va_nn_email_nn"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid='va_nn'::regclass and contype='n'"
va_nn_email_nn|t
va_nn_id_not_null|t
```

The validation error is the same sentence `SET NOT NULL` gave, and it names the column rather than a
row, so finding the nulls is again your own query. Once it is valid, the plain `SET NOT NULL` is a
no-op that adds nothing: the constraint is already there and already true.

```console runnable
$ psql -c "ALTER TABLE va_nn ALTER COLUMN email SET NOT NULL"
ALTER TABLE
$ psql -c "\d va_nn"
               Table "public.va_nn"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 email  | text    |           | not null |
Indexes:
    "va_nn_pkey" PRIMARY KEY, btree (id)
```

## Where there is no NOT VALID

```console runnable
$ psql -c "ALTER TABLE va_lk ADD CONSTRAINT va_lk_uniq UNIQUE (id) NOT VALID" 2>&1 | head -3
ERROR:  UNIQUE constraints cannot be marked NOT VALID
LINE 1: ... TABLE va_lk ADD CONSTRAINT va_lk_uniq UNIQUE (id) NOT VALID
                                                              ^
$ psql -c "ALTER TABLE va_lk ADD CONSTRAINT va_lk_pk2 PRIMARY KEY (price) NOT VALID" 2>&1 | head -3
ERROR:  PRIMARY KEY constraints cannot be marked NOT VALID
LINE 1: ...va_lk ADD CONSTRAINT va_lk_pk2 PRIMARY KEY (price) NOT VALID
                                                              ^
```

Unique, primary key and exclusion constraints are all refused in the parser, in those words, and the
reason is the same for all three: the constraint is an index, and an index that does not contain
every row is not an index. There is no state in which the rule is recorded but unenforced.

What those three have instead is the concurrent build. `CREATE UNIQUE INDEX CONCURRENTLY` reads the
table twice without blocking writers, and `ALTER TABLE ADD CONSTRAINT USING INDEX` then adopts the
finished index, which is the two step shape in different clothes: the slow part runs under a weak
lock, the catalog change is instant. The unique lesson in this module measures it, and [[indexes]]
has the mechanics. An exclusion constraint has no concurrent route at all.

## What the planner does with it

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS va_pl CASCADE"
$ psql -q -c "CREATE TABLE va_pl (id int PRIMARY KEY, price numeric)"
$ psql -q -c "INSERT INTO va_pl SELECT g, g FROM generate_series(1,100) g"
$ psql -q -c "ALTER TABLE va_pl ADD CONSTRAINT va_pl_price CHECK (price >= 0) NOT VALID"
$ psql -c "set constraint_exclusion = on; explain (costs off) select id from va_pl where price < 0" 2>&1 | head -6
SET
            QUERY PLAN
----------------------------------
 Seq Scan on va_pl
   Filter: (price < '0'::numeric)
(2 rows)
$ psql -q -c "ALTER TABLE va_pl VALIDATE CONSTRAINT va_pl_price"
$ psql -c "set constraint_exclusion = on; explain (costs off) select id from va_pl where price < 0" 2>&1 | head -6
SET
        QUERY PLAN
--------------------------
 Result
   One-Time Filter: false
(2 rows)
```

The same query against the same rows, before and after the validation. With the constraint
unvalidated the planner scans the table, because an unvalidated constraint is not a fact and cannot
be used to prove anything. With it valid, the planner proves that `price < 0` and `price >= 0` cannot
both hold, and replaces the whole scan with a filter that is false once.

That proof needs the setting, which is `partition` by default, so on an ordinary table nothing
changes either way:

```console runnable
$ psql -c "explain (costs off) select id from va_pl where price < 0" 2>&1 | head -6
            QUERY PLAN
----------------------------------
 Seq Scan on va_pl
   Filter: (price < '0'::numeric)
(2 rows)
```

Partitioned tables are where this matters without touching the setting, and [[large-tables]] is where
that goes. The lesson here is smaller: validating a constraint is not only tidiness, it hands the
planner a fact it is allowed to use.

## It survives a dump

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS va_dump CASCADE"
$ psql -q -c "CREATE TABLE va_dump (id int PRIMARY KEY, price numeric)"
$ psql -q -c "INSERT INTO va_dump VALUES (1, -1)"
$ psql -q -c "ALTER TABLE va_dump ADD CONSTRAINT va_dump_price CHECK (price >= 0) NOT VALID"
$ pg_dump -s -t va_dump | grep -E 'ADD CONSTRAINT|CHECK'
    ADD CONSTRAINT va_dump_pkey PRIMARY KEY (id);
-- Name: va_dump va_dump_price; Type: CHECK CONSTRAINT; Schema: public; Owner: learner
    ADD CONSTRAINT va_dump_price CHECK ((price >= (0)::numeric)) NOT VALID;
```

The dump adds the constraint as a separate statement and keeps the `NOT VALID`, which is the only
thing it could sensibly do: the data in the dump breaks the rule, so a restore that validated it
would fail. It also means an unvalidated constraint is forever unless somebody notices. Nothing
validates it in the background, nothing warns about it, and the only trace is one boolean in
`pg_constraint`. [[the-catalogs]] is where to find every one of them in a database:
a query over `convalidated` is a sensible thing to put in a monitoring check.

## SQLite and MySQL

MySQL has no NOT VALID. It has something that sounds similar and is not:

```console runnable
$ mysql learner -e "drop table if exists va_mc;"
$ mysql learner -e "create table va_mc (id int primary key, price int); insert into va_mc values (1, 5), (2, -1); select count(*) from va_mc;"
count(*)
2
$ mysql learner -e "alter table va_mc add constraint va_mc_price check (price >= 0);" 2>&1 | head -3
ERROR 3819 (HY000) at line 1: Check constraint 'va_mc_price' is violated.
$ mysql learner -e "alter table va_mc add constraint va_mc_price check (price >= 0) not enforced;"
$ mysql learner -N -B -e "select cc.constraint_name, tc.enforced from information_schema.table_constraints tc join information_schema.check_constraints cc using (constraint_schema, constraint_name) where tc.table_schema = 'learner' and tc.table_name = 'va_mc';"
va_mc_price	NO
$ mysql learner -e "insert into va_mc values (3, -7); select id, price from va_mc order by id;"
id	price
1	5
2	-1
3	-7
```

`NOT ENFORCED` means the check is not checked at all, for old rows or new ones. The bad row goes
straight in, which is the opposite of what NOT VALID does, and the catalog records the state in an
`ENFORCED` column rather than a validated one. Turning it on later checks the whole table, and fails
the same way the original statement did:

```console runnable
$ mysql learner -e "alter table va_mc alter check va_mc_price enforced;" 2>&1 | head -3
ERROR 3819 (HY000) at line 1: Check constraint 'va_mc_price' is violated.
$ mysql learner -e "delete from va_mc where price < 0; alter table va_mc alter check va_mc_price enforced;"
$ mysql learner -e "insert into va_mc values (4, -2);" 2>&1 | head -2
ERROR 3819 (HY000) at line 1: Check constraint 'va_mc_price' is violated.
```

So the shape exists, with a window in which nothing is enforced instead of a window in which only new
rows are. For foreign keys MySQL has no such clause at all, and the usual trick is to turn the
checking off for the session, add the constraint and turn it back on:

```console runnable
$ mysql learner -e "create table va_mc2 (id int primary key, parent int); insert into va_mc2 values (1, 999);"
$ printf '%s\n' "set foreign_key_checks = 0;" "alter table va_mc2 add constraint va_mc2_fk foreign key (parent) references va_mc (id);" | mysql learner 2>&1 | head -3
$ mysql learner -e "insert into va_mc2 values (2, 998);" 2>&1 | head -2
ERROR 1452 (23000) at line 1: Cannot add or update a child row: a foreign key constraint fails (`learner`.`va_mc2`, CONSTRAINT `va_mc2_fk` FOREIGN KEY (`parent`) REFERENCES `va_mc` (`id`))
$ mysql learner -N -B -e "select c.id, c.parent from va_mc2 c left join va_mc p on p.id = c.parent where p.id is null;"
1	999
$ mysql learner -e "check table va_mc2;" 2>&1 | head -4
Table	Op	Msg_type	Msg_text
learner.va_mc2	check	status	OK
$ mysql learner -e "drop table if exists va_mc2; drop table if exists va_mc;"
```

That lands in the same place as NOT VALID: the constraint is live for new rows and the old orphan is
still there. The difference is the ending. There is no VALIDATE CONSTRAINT to run afterwards, nothing
records that this constraint was never checked, and `CHECK TABLE` reports OK because it verifies the
storage rather than your rules. The left join is the only validation available, and running it is on
you, forever.

SQLite cannot add a constraint to an existing table at all:

```console runnable
$ rm -f ~/lab/va.db
$ sqlite3 ~/lab/va.db "create table t (id integer primary key, price int); insert into t values (1, 5), (2, -1); select count(*) from t;"
2
$ sqlite3 ~/lab/va.db "alter table t add constraint t_price check (price >= 0);"
Error: in prepare, near "constraint": syntax error
  alter table t add constraint t_price check (price >= 0);
                    ^--- error here
$ sqlite3 ~/lab/va.db "pragma integrity_check;"
ok
```

Its ALTER TABLE adds and drops and renames columns, and that is all. `integrity_check` says the file
is fine, which it is: the pragma verifies pages, indexes and the format, and has no opinion about a
rule you have not written yet.

The documented way to change a table's constraints is to build the new table beside it, copy the rows
across, drop the old one and rename. The copy is the validation, because the new table's constraints
are checked as the rows arrive:

```console runnable
$ sqlite3 ~/lab/va.db "create table t_new (id integer primary key, price int check (price >= 0)); insert into t_new select id, price from t;"
Error: stepping, CHECK constraint failed: price >= 0 (19)
$ sqlite3 ~/lab/va.db "update t set price = 0 where price < 0; insert into t_new select id, price from t; drop table t; alter table t_new rename to t; select id, price from t;"
1|5
2|0
$ sqlite3 ~/lab/va.db "insert into t values (3, -1);"
Error: stepping, CHECK constraint failed: price >= 0 (19)
$ sqlite3 ~/lab/va.db "select sql from sqlite_master where name = 't';"
CREATE TABLE "t" (id integer primary key, price int check (price >= 0))
```

The first copy failed on the bad row, which told us more than PostgreSQL's validation error did. Fix
the data, copy again, swap the tables, and the new schema carries the check. The whole sequence
belongs in one transaction, with foreign keys turned off while the tables swap, and
[[changing-a-live-schema]] has the full twelve step recipe from the SQLite documentation. There is no
step in it that only takes a weak lock: a table rebuild is a table rebuild.

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS va_chk, va_lk, va_big, va_child, va_parent, va_nn, va_pl, va_dump CASCADE"
$ psql -tA -c "select count(*) from pg_tables where schemaname = 'public' and tablename like 'va%'"
0
$ rm -f ~/lab/va.db
```

Everything in this lesson is one idea in two statements, and the idea is older than the syntax: a
rule can be true of the future before it is true of the past. [[migrations]] is where the two
statements become a deployment, with the data fix between them, and [[changing-a-live-schema]] is
where the locks of each step decide whether the deployment is noticed.

```quiz
id: va-no-row
question: "A VALIDATE CONSTRAINT on a check constraint fails. What does the error tell you about the data?"
options:
  - text: "Only that at least one row fails, naming the constraint and the table but no row and no value"
    correct: true
  - text: "The primary key of the first failing row, in a DETAIL line"
    correct: false
  - text: "How many rows fail, so you can decide whether to fix them"
    correct: false
  - text: "The values of every column of the first failing row"
    correct: false
explain: "The sentence is violated by some row, and that is the whole of it. Finding the rows is a query you write yourself, which is the constraint expression negated. Run it before the validation, not after, because the error is the same whether one row fails or a million."
```

```quiz
id: va-update
question: "A table has a NOT VALID check that price is not negative, and a row left over from before with price -1. What happens to UPDATE t SET name = 'x' on that row?"
options:
  - text: "It is refused, because the update writes a new row version and new rows are checked"
    correct: true
  - text: "It succeeds, because the constraint is unvalidated and the row is old"
    correct: false
  - text: "It succeeds, because the constraint does not mention the name column"
    correct: false
  - text: "It is refused only if the table has a trigger that rewrites price"
    correct: false
explain: "There is no such thing as updating one column. The row is rewritten whole, the new version goes through every constraint on the table, and the old price travels with it. This is the most surprising thing about the NOT VALID window, and it means the bad rows are frozen until somebody fixes the column that breaks the rule."
```

```quiz
id: va-locks
question: "Which lock does ALTER TABLE VALIDATE CONSTRAINT take on the table?"
options:
  - text: "ShareUpdateExclusiveLock, the same mode VACUUM and CREATE INDEX CONCURRENTLY use"
    correct: true
  - text: "AccessExclusiveLock, the same as the ADD that scans the table"
    correct: false
  - text: "ShareLock, which blocks writers but not readers"
    correct: false
  - text: "No table lock at all, since it only reads"
    correct: false
explain: "Both forms of ADD CONSTRAINT take AccessExclusiveLock, and the difference between them is how long they hold it. The validation drops to ShareUpdateExclusiveLock, which conflicts with itself and with the stronger modes but not with ordinary reads and writes."
```

```quiz
id: va-blocks
question: "A validation is running on a large table. Which of these waits for it?"
options:
  - text: "VACUUM on that table, along with any other DDL"
    correct: true
  - text: "SELECT on that table"
    correct: false
  - text: "UPDATE and DELETE on that table"
    correct: false
  - text: "INSERT on tables that reference it"
    correct: false
explain: "ShareUpdateExclusiveLock conflicts with itself, so the other users of that mode wait, which means VACUUM, autovacuum, CREATE INDEX and every other ALTER TABLE. Readers and writers hold weaker modes and carry on. A long validation is therefore invisible to the application and very visible to maintenance."
```

```quiz
id: va-fk-detail
question: "How does the failure of a foreign key validation differ from the failure of a check validation?"
options:
  - text: "The foreign key names one offending key in a DETAIL line, because it is validated with a join query"
    correct: true
  - text: "The foreign key names every offending key, because it has an index to read"
    correct: false
  - text: "The foreign key names no constraint, only the two tables"
    correct: false
  - text: "There is no difference, since both run the same scan"
    correct: false
explain: "A foreign key validation is an ordinary SQL query, a join against the parent, and the first row it returns becomes the DETAIL line. A check validation scans the heap directly and reports only that a row failed. One bad key per attempt is still a slow way to clean a table, so write the left join yourself."
```

```quiz
id: va-not-valid-types
question: "Which constraint cannot be added NOT VALID?"
options:
  - text: "A unique constraint, and likewise a primary key or an exclusion constraint"
    correct: true
  - text: "A check constraint on more than one column"
    correct: false
  - text: "A not-null constraint, which is a column property rather than a constraint"
    correct: false
  - text: "A foreign key with ON DELETE CASCADE"
    correct: false
explain: "All three index backed constraints are refused in the parser, because the constraint is the index and an index missing rows is not an index. Their equivalent is CREATE INDEX CONCURRENTLY followed by ADD CONSTRAINT USING INDEX. Not-null became a real constraint in PostgreSQL 18 and can be added NOT VALID like a check."
```

```quiz
id: va-planner
question: "When does the planner use a check constraint to avoid scanning a table?"
options:
  - text: "Only when the constraint is validated and constraint_exclusion allows it"
    correct: true
  - text: "Whenever the constraint exists, validated or not"
    correct: false
  - text: "Never, since constraints are about writes and plans are about reads"
    correct: false
  - text: "Only on partitioned tables, where the constraint is the partition bound"
    correct: false
explain: "An unvalidated constraint is a promise about the future, not a fact about the rows, so the planner ignores it. A validated one is a fact, and with constraint_exclusion set to on it can prove a WHERE clause contradicts it and replace the scan with a one-time false filter. The default setting limits that proof to partitions, where it matters most."
```

```quiz
id: va-mysql
question: "How does MySQL's CHECK ... NOT ENFORCED differ from PostgreSQL's NOT VALID?"
options:
  - text: "NOT ENFORCED checks nothing at all, so new bad rows go in too"
    correct: true
  - text: "NOT ENFORCED checks the existing rows and skips the new ones"
    correct: false
  - text: "NOT ENFORCED is identical, with a different keyword"
    correct: false
  - text: "NOT ENFORCED applies to foreign keys only"
    correct: false
explain: "The two look alike and do opposite things. NOT VALID enforces the rule on everything written from now on, which is what stops the problem growing. NOT ENFORCED turns the rule off, and the catalog records it in an ENFORCED column. Turning it on later scans the table and fails the same way the original statement did."
```

```mistakes
- mistake: "Running ALTER TABLE ADD CONSTRAINT on a large table during business hours"
  fix: "The statement scans every row while holding AccessExclusiveLock, so every reader and writer waits for the scan, and if one row fails they waited for nothing. Add it NOT VALID, which holds the same lock for the length of a catalog write, and validate separately."
- mistake: "Expecting the validation error to name the bad rows"
  fix: "For a check it names the constraint and the table and nothing else. Keep the constraint expression negated as a query, run it first, count the rows, and only then validate. A foreign key does better and gives you one key per attempt, which is still worth replacing with your own left join."
- mistake: "Treating a NOT VALID constraint as switched off"
  fix: "It is fully enforced for everything written from now on, which is the point. New bad rows are refused, and so is any update to an existing bad row, because an update writes a new row version that is checked like an insert."
- mistake: "Forgetting that the old bad rows cannot be touched"
  fix: "An UPDATE of an unrelated column on a row that breaks the constraint is refused, with the whole row in the DETAIL line. If the application updates those rows, it starts failing the moment the constraint is added, so fix the data promptly rather than leaving the window open for weeks."
- mistake: "Leaving a constraint unvalidated forever"
  fix: "Nothing validates it in the background, nothing warns about it, and pg_dump carries the NOT VALID into the restored database. The only trace is convalidated in pg_constraint, so make a query over that column part of your monitoring."
- mistake: "Assuming an unvalidated constraint helps the planner"
  fix: "It cannot, because it is not a fact about the rows that are there. Validating turns the promise into a fact the planner may use, which on a partitioned table is the difference between reading one partition and reading all of them."
- mistake: "Scheduling a long validation next to a maintenance window"
  fix: "The validation takes ShareUpdateExclusiveLock, which conflicts with itself, so autovacuum, CREATE INDEX and every other ALTER TABLE on that table wait for it. Readers and writers are unaffected, which makes it easy to forget the maintenance is not."
- mistake: "Trying to add a unique constraint NOT VALID"
  fix: "Refused in the parser, along with primary key and exclusion. The constraint is an index, and a partial index is not a constraint. Build the index with CREATE INDEX CONCURRENTLY and adopt it with ADD CONSTRAINT USING INDEX instead."
- mistake: "Reading MySQL's NOT ENFORCED as the same feature"
  fix: "It disables the check entirely, old rows and new, so the problem keeps growing while you think it is contained. For foreign keys MySQL has nothing at all beyond turning foreign_key_checks off for the session, which leaves orphans that no later statement will ever find for you."
- mistake: "Looking for NOT VALID in SQLite"
  fix: "SQLite cannot add a constraint to an existing table in any form. The documented route is a table rebuild, where the copy into the new table is the validation, and integrity_check has no opinion about your rules because it only verifies pages and indexes."
```

## Practice

```task
id: xv-check
title: "A rule the table already breaks"
goal: |
  Work in `/home/learner/lab/constraints/validating/check`. The table `xv_items` already exists with
  300 rows, three of which have a negative price.

  Add a check constraint called `xv_items_price` saying the price is not negative, in the two step
  way, fixing the bad rows by setting their price to 0 rather than deleting them. Record what
  happened in four files:

  1. `add.txt`: the first line of the error from adding the constraint in one statement.
  2. `before.txt`: one line, `conname|convalidated`, right after adding it NOT VALID.
  3. `bad.txt`: the ids of the rows that break it, one per line, in order.
  4. `after.txt`: one line, `convalidated|rows`, once the data is fixed and the constraint validated.
folder: /home/learner/lab/constraints/validating/check
setup: |
  mkdir -p /home/learner/lab/constraints/validating/check
  rm -f /home/learner/lab/constraints/validating/check/*.txt
  psql -q -c "DROP TABLE IF EXISTS xv_items CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xv_items (id int PRIMARY KEY, price numeric)" 2>/dev/null
  psql -q -c "INSERT INTO xv_items SELECT g, case when g % 100 = 0 then -1 else g end FROM generate_series(1,300) g" 2>/dev/null
hints:
  - "NOT VALID goes at the end of the ADD CONSTRAINT clause, and VALIDATE CONSTRAINT is its own statement."
  - "The query that finds the rows is the constraint expression negated."
  - "Two scalar subqueries in one select give you the boolean and the count on one line."
checks:
  - name: "One statement is refused and names no row"
    run: cd /home/learner/lab/constraints/validating/check && test -s add.txt && cat add.txt
    expect: 'ERROR:  check constraint "xv_items_price" of relation "xv_items" is violated by some row'
  - name: "Added without checking the past"
    run: cd /home/learner/lab/constraints/validating/check && test -s before.txt && cat before.txt
    expect: "xv_items_price|f"
  - name: "The three rows found by hand"
    run: cd /home/learner/lab/constraints/validating/check && test -s bad.txt && cat bad.txt
    expect: |
      100
      200
      300
  - name: "Validated with every row still there"
    run: cd /home/learner/lab/constraints/validating/check && test -s after.txt && cat after.txt
    expect: "t|300"
solution: |
  cd /home/learner/lab/constraints/validating/check
  psql -c "ALTER TABLE xv_items ADD CONSTRAINT xv_items_price CHECK (price >= 0)" 2>&1 | head -1 > add.txt
  psql -q -c "ALTER TABLE xv_items ADD CONSTRAINT xv_items_price CHECK (price >= 0) NOT VALID"
  psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid='xv_items'::regclass and contype='c'" > before.txt
  psql -tA -c "select id from xv_items where NOT (price >= 0) order by id" > bad.txt
  psql -q -c "UPDATE xv_items SET price = 0 WHERE price < 0"
  psql -q -c "ALTER TABLE xv_items VALIDATE CONSTRAINT xv_items_price"
  psql -tA -F '|' -c "select (select convalidated from pg_constraint where conname = 'xv_items_price'), (select count(*) from xv_items)" > after.txt
```

```task
id: xv-fk
title: "Two orphans and a promise"
goal: |
  Work in `/home/learner/lab/constraints/validating/fk`. The tables `xv_parent` and `xv_child`
  already exist, with 100 rows each and two children whose parent is not there.

  Add a foreign key called `xv_child_parent_fkey` from `xv_child (parent)` to `xv_parent (id)` in the
  two step way, deleting the orphans. Record what happened in four files:

  1. `add.txt`: the first two lines of the error from adding it in one statement.
  2. `new.txt`: the first two lines of the error from inserting a child with id 200 and parent 999.
  3. `orph.txt`: two lines, `id|parent`, for the children whose parent is missing, ordered by id.
  4. `after.txt`: one line, `convalidated|rows`, once the orphans are gone and the constraint
     validated.
folder: /home/learner/lab/constraints/validating/fk
setup: |
  mkdir -p /home/learner/lab/constraints/validating/fk
  rm -f /home/learner/lab/constraints/validating/fk/*.txt
  psql -q -c "DROP TABLE IF EXISTS xv_child, xv_parent CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xv_parent (id int PRIMARY KEY)" 2>/dev/null
  psql -q -c "INSERT INTO xv_parent SELECT g FROM generate_series(1,100) g" 2>/dev/null
  psql -q -c "CREATE TABLE xv_child (id int PRIMARY KEY, parent int)" 2>/dev/null
  psql -q -c "INSERT INTO xv_child SELECT g, case when g % 50 = 0 then g + 900 else g end FROM generate_series(1,100) g" 2>/dev/null
hints:
  - "The one statement form names the first bad key it meets, which is not the same as all of them."
  - "A left join with p.id is null finds the orphans, and parent is not null keeps the nulls out of it."
  - "NOT EXISTS is the readable way to write the delete."
checks:
  - name: "One statement names one key"
    run: cd /home/learner/lab/constraints/validating/fk && test -s add.txt && cat add.txt
    expect: |
      ERROR:  insert or update on table "xv_child" violates foreign key constraint "xv_child_parent_fkey"
      DETAIL:  Key (parent)=(950) is not present in table "xv_parent".
  - name: "A new bad child is refused"
    run: cd /home/learner/lab/constraints/validating/fk && test -s new.txt && cat new.txt
    expect: |
      ERROR:  insert or update on table "xv_child" violates foreign key constraint "xv_child_parent_fkey"
      DETAIL:  Key (parent)=(999) is not present in table "xv_parent".
  - name: "Both orphans found at once"
    run: cd /home/learner/lab/constraints/validating/fk && test -s orph.txt && cat orph.txt
    expect: |
      50|950
      100|1000
  - name: "Validated with the orphans gone"
    run: cd /home/learner/lab/constraints/validating/fk && test -s after.txt && cat after.txt
    expect: "t|98"
solution: |
  cd /home/learner/lab/constraints/validating/fk
  psql -c "ALTER TABLE xv_child ADD CONSTRAINT xv_child_parent_fkey FOREIGN KEY (parent) REFERENCES xv_parent (id)" 2>&1 | head -2 > add.txt
  psql -q -c "ALTER TABLE xv_child ADD CONSTRAINT xv_child_parent_fkey FOREIGN KEY (parent) REFERENCES xv_parent (id) NOT VALID"
  psql -c "INSERT INTO xv_child VALUES (200, 999)" 2>&1 | head -2 > new.txt
  psql -tA -F '|' -c "select c.id, c.parent from xv_child c left join xv_parent p on p.id = c.parent where c.parent is not null and p.id is null order by c.id" > orph.txt
  psql -q -c "DELETE FROM xv_child c WHERE c.parent IS NOT NULL AND NOT EXISTS (select 1 from xv_parent p where p.id = c.parent)"
  psql -q -c "ALTER TABLE xv_child VALIDATE CONSTRAINT xv_child_parent_fkey"
  psql -tA -F '|' -c "select (select convalidated from pg_constraint where conname = 'xv_child_parent_fkey'), (select count(*) from xv_child)" > after.txt
```

```task
id: xv-locks
title: "Measuring both steps"
goal: |
  Work in `/home/learner/lab/constraints/validating/locks`. The table `xv_lk` already exists with
  200000 rows, none of which break anything.

  Add a check constraint called `xv_lk_price` saying the price is not negative, NOT VALID, and
  measure what each step holds and blocks. Record it in four files:

  1. `add.txt`: the lock mode the NOT VALID add holds on `xv_lk`, measured inside its own
     transaction, which commits.
  2. `val.txt`: the lock mode VALIDATE CONSTRAINT holds, measured inside a transaction that rolls
     back so the constraint stays unvalidated.
  3. `upd.txt`: the one line result of updating a row while a validation is running in another
     session.
  4. `vac.txt`: the first line of the error from running VACUUM against that same validation with
     lock_timeout set to 500ms.
folder: /home/learner/lab/constraints/validating/locks
setup: |
  mkdir -p /home/learner/lab/constraints/validating/locks
  rm -f /home/learner/lab/constraints/validating/locks/*.txt
  psql -q -c "DROP TABLE IF EXISTS xv_lk CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xv_lk (id int PRIMARY KEY, price numeric)" 2>/dev/null
  psql -q -c "INSERT INTO xv_lk SELECT g, g FROM generate_series(1,200000) g" 2>/dev/null
hints:
  - "A heredoc or printf piped into psql -qtA runs BEGIN, the statement, the pg_locks query and the ending as one session."
  - "Filter pg_locks on relation and locktype relation to see the table lock by itself."
  - "Start the background session with pg_sleep after the validation so the lock is still held when the next command runs."
checks:
  - name: "The add takes the strongest mode"
    run: cd /home/learner/lab/constraints/validating/locks && test -s add.txt && cat add.txt
    expect: "AccessExclusiveLock"
  - name: "The validation takes a far weaker one"
    run: cd /home/learner/lab/constraints/validating/locks && test -s val.txt && cat val.txt
    expect: "ShareUpdateExclusiveLock"
  - name: "A writer carries on through the validation"
    run: cd /home/learner/lab/constraints/validating/locks && test -s upd.txt && cat upd.txt
    expect: "UPDATE 1"
  - name: "The vacuum does not"
    run: cd /home/learner/lab/constraints/validating/locks && test -s vac.txt && cat vac.txt
    expect: "ERROR:  canceling statement due to lock timeout"
solution: |
  cd /home/learner/lab/constraints/validating/locks
  printf "BEGIN;\nALTER TABLE xv_lk ADD CONSTRAINT xv_lk_price CHECK (price >= 0) NOT VALID;\nselect mode from pg_locks where relation = 'xv_lk'::regclass and locktype = 'relation' order by mode;\nCOMMIT;\n" | psql -qtA > add.txt
  printf "BEGIN;\nALTER TABLE xv_lk VALIDATE CONSTRAINT xv_lk_price;\nselect mode from pg_locks where relation = 'xv_lk'::regclass and locktype = 'relation' order by mode;\nROLLBACK;\n" | psql -qtA > val.txt
  (printf "BEGIN;\nALTER TABLE xv_lk VALIDATE CONSTRAINT xv_lk_price;\nSELECT pg_sleep(4);\nCOMMIT;\n" | psql -q > /dev/null 2>&1 &)
  sleep 1
  psql -c "UPDATE xv_lk SET price = price WHERE id = 1" 2>&1 | head -1 > upd.txt
  psql -q -c "set lock_timeout = '500ms'" -c "VACUUM xv_lk" 2>&1 | head -1 > vac.txt
  sleep 4
```
