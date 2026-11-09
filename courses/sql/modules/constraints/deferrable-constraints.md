---
id: deferrable-constraints
title: "Deferrable constraints"
summary: "Moving a check from the row to the statement to the commit. The swap that needs it, the three states a constraint can be in rather than two, what SET CONSTRAINTS can and cannot reach, and the two tables that cannot be filled in any order without it."
minutes: 32
objectives:
  - Swap two unique values with DEFERRABLE INITIALLY DEFERRED and read the error when it still fails
  - Separate the three states a constraint can be in, and say which check each one moves
  - Use SET CONSTRAINTS inside a transaction, and name what it refuses and what it silently skips
  - Say which constraint types can be deferred and which cannot
  - Fill two tables that reference each other in one transaction
  - Name what deferral costs, including the one statement that will not use a deferrable constraint
sources:
  - title: "PostgreSQL SET CONSTRAINTS"
    url: https://www.postgresql.org/docs/18/sql-set-constraints.html
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
resources:
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
    kind: reference
  - title: "PostgreSQL pg_constraint"
    url: https://www.postgresql.org/docs/18/catalog-pg-constraint.html
    kind: reference
  - title: "SQLite deferred foreign key constraints"
    url: https://www.sqlite.org/foreignkeys.html
    kind: reference
---

Every constraint so far has been checked as the row was written. That is the right moment almost
always, and it makes two ordinary things impossible: swapping two unique values, and filling two
tables that reference each other. Both are legal at the end and illegal in the middle, and a check
that runs in the middle cannot tell the difference.

Deferral moves the check later: to the end of the statement, or to the commit. The data is briefly
wrong, visibly wrong, and then it is right, and nobody outside the transaction ever sees it.

## The swap that cannot happen

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS df_sw, df_swd, df_imm CASCADE"
$ psql -q -c "CREATE TABLE df_sw (id int PRIMARY KEY, n int UNIQUE)"
$ psql -q -c "INSERT INTO df_sw VALUES (1,1),(2,2)"
$ psql -c "UPDATE df_sw SET n = 3 - n"
ERROR:  duplicate key value violates unique constraint "df_sw_n_key"
DETAIL:  Key (n)=(2) already exists.
```

One statement, two rows, and the result would have been perfectly unique. The expression `3 - n`
turns 1 into 2 and 2 into 1, so the finished table has one of each, but the rows are rewritten one at
a time and the first one collides with a value that is still there. This is the same refusal the
unique lesson measured, and the reason it cannot be worked around with an order by or a temporary
value is that there is no order in which two values can trade places one row at a time.

## One clause, and it works

```console runnable
$ psql -c "CREATE TABLE df_swd (id int PRIMARY KEY, n int UNIQUE DEFERRABLE INITIALLY DEFERRED)"
CREATE TABLE
$ psql -q -c "INSERT INTO df_swd VALUES (1,1),(2,2)"
$ psql -c "UPDATE df_swd SET n = 3 - n"
UPDATE 2
$ psql -tA -F '|' -c "select id, n from df_swd order by id"
1|2
2|1
```

The same statement, on the same data, with one clause added to the constraint. `\d` prints the clause
on the index line:

```console runnable
$ psql -c "\d df_swd"
               Table "public.df_swd"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 n      | integer |           |          |
Indexes:
    "df_swd_pkey" PRIMARY KEY, btree (id)
    "df_swd_n_key" UNIQUE CONSTRAINT, btree (n) DEFERRABLE INITIALLY DEFERRED

```

And the catalog keeps two booleans for it, one per word:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, condeferrable, condeferred, pg_get_constraintdef(oid) from pg_constraint where conrelid='df_swd'::regclass order by conname"
df_swd_id_not_null|n|f|f|NOT NULL id
df_swd_n_key|u|t|t|UNIQUE (n) DEFERRABLE INITIALLY DEFERRED
df_swd_pkey|p|f|f|PRIMARY KEY (id)
```

`condeferrable` says the check may be postponed and `condeferred` says it is postponed by default.
The primary key of the same table has both false, because deferral is per constraint and nothing is
deferrable unless it says so. [[the-catalogs]] has the two columns beside the rest of the row.

## The error arrives at commit

Deferral does not make the rule weaker. It moves when the rule is applied, and if the data is still
wrong at the end, the commit is the thing that fails:

```console runnable
$ printf "BEGIN;\nUPDATE df_swd SET n = 1;\nselect id, n from df_swd order by id;\nCOMMIT;\n" | psql -q
 id | n
----+---
  1 | 1
  2 | 1
(2 rows)

ERROR:  duplicate key value violates unique constraint "df_swd_n_key"
DETAIL:  Key (n)=(1) already exists.
$ psql -tA -F '|' -c "select id, n from df_swd order by id"
1|2
2|1
```

Three things happened there. The update was accepted, the select inside the transaction saw two rows
with the same value in a unique column, and the commit raised the error the update would have raised.
A failed commit rolls the whole transaction back, so the table is as it was: deferral never leaves bad
data behind, it only lets the transaction look at some.

That middle step is worth sitting with. Inside a transaction with a deferred constraint, your own
queries read data the constraint forbids, and anything you compute from it is computed from an invalid
table. Nobody else sees it, because nobody else sees uncommitted rows at all, which [[transactions]]
goes into. Your own code does.

## Three states, not two

A constraint is in one of three states, and only the first two are commonly known.
`DEFERRABLE INITIALLY IMMEDIATE` is the middle one, and it is not the same as not deferrable:

```console runnable
$ psql -c "CREATE TABLE df_imm (id int PRIMARY KEY, n int UNIQUE DEFERRABLE INITIALLY IMMEDIATE)"
CREATE TABLE
$ psql -q -c "INSERT INTO df_imm VALUES (1,1),(2,2)"
$ printf "BEGIN;\nUPDATE df_imm SET n = 2 WHERE id = 1;\nUPDATE df_imm SET n = 1 WHERE id = 2;\nCOMMIT;\n" | psql -q
ERROR:  duplicate key value violates unique constraint "df_imm_n_key"
DETAIL:  Key (n)=(2) already exists.
ERROR:  current transaction is aborted, commands ignored until end of transaction block
$ psql -tA -F '|' -c "select id, n from df_imm order by id"
1|1
2|2
```

Two statements that would have swapped the values, and the first one is refused at its end, because
immediate means checked at the end of each statement. The second statement then runs inside an
aborted transaction and is ignored, which is the second error. Nothing changed.

Now the same two statements with the check moved to commit time for this transaction only:

```console runnable
$ printf "BEGIN;\nSET CONSTRAINTS ALL DEFERRED;\nUPDATE df_imm SET n = 2 WHERE id = 1;\nUPDATE df_imm SET n = 1 WHERE id = 2;\nCOMMIT;\n" | psql -q
$ psql -tA -F '|' -c "select id, n from df_imm order by id"
1|2
2|1
```

Silence and a swap. `SET CONSTRAINTS` lasts for the transaction that issued it, and the next statement
outside that transaction is immediate again:

```console runnable
$ psql -c "UPDATE df_imm SET n = 1 WHERE id = 1"
ERROR:  duplicate key value violates unique constraint "df_imm_n_key"
DETAIL:  Key (n)=(1) already exists.
```

So `DEFERRABLE INITIALLY IMMEDIATE` is a constraint that behaves immediately until a transaction asks
otherwise, which is the setting to reach for when one job needs the deferral and nothing else should
change. But it is already weaker than not deferrable in one way that surprises people, because the
whole table swap in a single statement works under it:

```console runnable
$ psql -c "UPDATE df_imm SET n = 3 - n"
UPDATE 2
$ psql -tA -F '|' -c "select id, n from df_imm order by id"
1|1
2|2
```

That is the heart of it. For a non-deferrable unique constraint the index refuses the colliding row as
it is inserted, part way through the statement. Marking it deferrable at all moves the check to a
separate pass that runs once the statement has finished, so a statement that leaves the table unique
is accepted however it got there. `INITIALLY DEFERRED` moves that pass again, from the end of the
statement to the commit, which is what the two-statement case needs:

```console runnable
$ printf "BEGIN;\nUPDATE df_swd SET n = 2 WHERE id = 2;\nUPDATE df_swd SET n = 1 WHERE id = 1;\nCOMMIT;\n" | psql -q
$ psql -tA -F '|' -c "select id, n from df_swd order by id"
1|1
2|2
```

No `SET CONSTRAINTS` needed, because that constraint was declared deferred in the first place.

## What SET CONSTRAINTS can reach

It can only reach constraints that were declared deferrable. Name one that was not and it says so:

```console runnable
$ printf "BEGIN;\nSET CONSTRAINTS df_sw_n_key DEFERRED;\nROLLBACK;\n" | psql -q
ERROR:  constraint "df_sw_n_key" is not deferrable
```

And the `ALL` form does not raise that error. It quietly applies to the constraints it can and leaves
the others immediate:

```console runnable
$ printf "BEGIN;\nSET CONSTRAINTS ALL DEFERRED;\nUPDATE df_sw SET n = 3 - n;\nROLLBACK;\n" | psql -q
ERROR:  duplicate key value violates unique constraint "df_sw_n_key"
DETAIL:  Key (n)=(2) already exists.
$ psql -tA -F '|' -c "select id, n from df_sw order by id"
1|1
2|2
```

`SET CONSTRAINTS ALL DEFERRED` at the top of a migration script is therefore not the blanket it looks
like: a table whose constraints were created without the clause is unaffected, with no warning. The
deferrability has to be in the schema, which means a migration of its own, which is the practical
reason deferral is usually decided when the table is created. [[migrations]] has the shape of that
change.

## What can be deferred

Foreign keys, unique constraints, primary keys and exclusion constraints can. Checks and not-null
constraints cannot, and the errors say it in those words:

```console runnable
$ psql -c "CREATE TABLE df_ck (a int, CONSTRAINT df_ck_pos CHECK (a > 0) DEFERRABLE)"
ERROR:  CHECK constraints cannot be marked DEFERRABLE
LINE 1: ... df_ck (a int, CONSTRAINT df_ck_pos CHECK (a > 0) DEFERRABLE...
                                                             ^
$ psql -c "CREATE TABLE df_nn2 (a int, CONSTRAINT df_nn_req NOT NULL a DEFERRABLE)"
ERROR:  NOT NULL constraints cannot be marked DEFERRABLE
LINE 1: ...LE df_nn2 (a int, CONSTRAINT df_nn_req NOT NULL a DEFERRABLE...
                                                             ^
```

The column level spelling gets a parse error instead, because the clause is only allowed after a
constraint that could take it:

```console runnable
$ psql -c "CREATE TABLE df_ck (a int CHECK (a > 0) DEFERRABLE)"
ERROR:  misplaced DEFERRABLE clause
LINE 1: CREATE TABLE df_ck (a int CHECK (a > 0) DEFERRABLE)
                                                ^
```

That is a real limit and not an oversight. A check constraint is a property of one row, so there is no
intermediate state to tolerate: nothing you can do to another row makes `a > 0` true for this one.
The deferrable constraints are exactly the ones whose truth depends on more than the row in front of
them. A primary key is deferrable, and its not-null half is not:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS df_pk CASCADE"
$ psql -c "CREATE TABLE df_pk (a int PRIMARY KEY DEFERRABLE INITIALLY DEFERRED)"
CREATE TABLE
$ psql -tA -F '|' -c "select conname, contype, condeferrable, condeferred from pg_constraint where conrelid='df_pk'::regclass order by conname"
df_pk_a_not_null|n|f|f
df_pk_pkey|p|t|t
```

Two rows from two words again, and the deferral landed on the half that can take it. So a deferred
primary key still refuses a null immediately and lets two rows hold the same key until commit.

Deferrability can be changed afterwards on a foreign key, in place, without rebuilding anything:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS df_c, df_p CASCADE"
$ psql -q -c "CREATE TABLE df_p (id int PRIMARY KEY)"
$ psql -q -c "CREATE TABLE df_c (id int PRIMARY KEY, parent int REFERENCES df_p (id))"
$ psql -c "ALTER TABLE df_c ALTER CONSTRAINT df_c_parent_fkey DEFERRABLE INITIALLY DEFERRED"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, condeferrable, condeferred, pg_get_constraintdef(oid) from pg_constraint where conrelid='df_c'::regclass and contype='f'"
df_c_parent_fkey|t|t|FOREIGN KEY (parent) REFERENCES df_p(id) DEFERRABLE INITIALLY DEFERRED
```

A catalog change and nothing else, with no scan and no rebuild. For anything but a foreign key, there
is no such statement:

```console runnable
$ psql -c "ALTER TABLE df_swd ALTER CONSTRAINT df_swd_n_key NOT DEFERRABLE"
ERROR:  constraint "df_swd_n_key" of relation "df_swd" is not a foreign key constraint
```

A unique or primary key constraint has to be dropped and recreated to change its deferrability, which
on a large table means building the index again. Decide it when you write the table, or accept the
rebuild later.

## The two tables that need each other

Here is the other thing deferral makes possible. Two tables, each referencing the other:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS df_b, df_a CASCADE"
$ psql -q -c "CREATE TABLE df_a (id int PRIMARY KEY, b_id int)"
$ psql -q -c "CREATE TABLE df_b (id int PRIMARY KEY, a_id int REFERENCES df_a (id) DEFERRABLE INITIALLY DEFERRED)"
$ psql -c "ALTER TABLE df_a ADD CONSTRAINT df_a_b_fkey FOREIGN KEY (b_id) REFERENCES df_b (id) DEFERRABLE INITIALLY DEFERRED"
ALTER TABLE
```

The second reference has to be added with `ALTER TABLE`, because the table it points at does not exist
yet when the first one is created, which is the ordering problem in miniature. Now there is no first
row:

```console runnable
$ psql -c "INSERT INTO df_a VALUES (1, 1)"
ERROR:  insert or update on table "df_a" violates foreign key constraint "df_a_b_fkey"
DETAIL:  Key (b_id)=(1) is not present in table "df_b".
```

Deferred, and it failed anyway, because a statement on its own is its own transaction and that
transaction committed. The deferral bought nothing, since there was nowhere to put the second row.
Inside one transaction there is:

```console runnable
$ printf "BEGIN;\nINSERT INTO df_a VALUES (1,1);\nINSERT INTO df_b VALUES (1,1);\nCOMMIT;\n" | psql -q
$ psql -tA -F '|' -c "select (select count(*) from df_a), (select count(*) from df_b)"
1|1
$ psql -tA -F '|' -c "select conrelid::regclass, conname, condeferred from pg_constraint where contype='f' and conrelid in ('df_a'::regclass,'df_b'::regclass) order by conname"
df_a|df_a_b_fkey|t
df_b|df_b_a_id_fkey|t
```

Two rows that point at each other, written in an order where each was briefly wrong. Without deferral
this schema cannot hold a single row, which is worth knowing before you draw it: a mutual reference is
a design that commits you to deferral and to writing both rows in one transaction forever.
[[modelling]] has the usual alternative, which is to make one of the two directions nullable.

## What deferral costs

The first cost is a statement that refuses to use the constraint at all:

```console runnable
$ psql -c "INSERT INTO df_swd VALUES (3,2) ON CONFLICT (n) DO NOTHING"
ERROR:  ON CONFLICT does not support deferrable unique constraints/exclusion constraints as arbiters
```

`ON CONFLICT` needs to know about the collision while it is inserting the row, and a deferrable
constraint has nothing to say until later, so it cannot be the arbiter. A table whose unique
constraint is deferrable cannot be upserted on that column, which is often discovered long after the
clause was added. [[writing-data]] is where upserts live.

The second cost is memory and time. A deferred check queues an event for every row the statement
touched and runs them at commit, so a transaction that updates a million rows under a deferred
constraint carries a million queued events and then does all the checking in one burst at the end,
holding its row locks the whole time. The queue spills to disk when it outgrows memory, and the commit
that looked instant is where the work happens. [[locking]] has what is being held while it does.

The third cost is the one from earlier: inside the transaction, your own queries see data the
constraint forbids. Deferral is for the transaction that knows what it is doing, which is why
`INITIALLY IMMEDIATE` plus an explicit `SET CONSTRAINTS` in the one job that needs it is usually a
better default than `INITIALLY DEFERRED` everywhere.

## The same job in SQLite

SQLite defers foreign keys and nothing else. The clause is in the declaration:

```console runnable
$ rm -f ~/lab/df.db
$ sqlite3 ~/lab/df.db "create table p (id integer primary key); create table c (id integer primary key, parent int references p (id) deferrable initially deferred); insert into p values (1);"
$ sqlite3 ~/lab/df.db "pragma foreign_keys = on; insert into c values (1, 9);"
Error: stepping, FOREIGN KEY constraint failed (19)
```

A single statement is its own transaction there too, so the deferred check runs at its commit and
fails. Inside an explicit transaction the same insert survives long enough to be repaired:

```console runnable
$ sqlite3 ~/lab/df.db "pragma foreign_keys = on; begin; insert into c values (2, 9); delete from c where id = 2; commit; select count(*) from c;"
0
$ sqlite3 ~/lab/df.db "pragma foreign_keys = on; begin; insert into c values (3, 9); commit;"
Error: stepping, FOREIGN KEY constraint failed (19)
```

Repaired in the first case, and refused at `commit` in the second, which is the same two outcomes as
PostgreSQL with a different sentence. There is also a pragma that defers every foreign key for the
connection, whatever the declarations say:

```console runnable
$ sqlite3 ~/lab/df.db "pragma defer_foreign_keys;"
0
$ sqlite3 ~/lab/df.db "pragma foreign_keys = on; pragma defer_foreign_keys = 1; begin; insert into c values (4,9); delete from c where id = 4; commit; select count(*) from c;"
0
$ sqlite3 ~/lab/df.db "pragma foreign_keys = on; pragma defer_foreign_keys = 1; begin; insert into c values (5,9); commit;"
Error: stepping, FOREIGN KEY constraint failed (19)
```

Off by default, it is the closest thing to `SET CONSTRAINTS ALL DEFERRED`, and it resets itself at the
end of each transaction. Unique constraints get no deferral at all, and the clause on one is accepted
and ignored:

```console runnable
$ sqlite3 ~/lab/df.db "create table u (a int unique deferrable initially deferred);"
$ sqlite3 ~/lab/df.db "insert into u values (1),(2); begin; update u set a = 3 - a; commit; select a from u order by a;"
Error: stepping, UNIQUE constraint failed: u.a (19)
```

No error on the declaration and no deferral in the behaviour, so the swap fails exactly as it would
without the words. The pragma that reads a table's foreign keys does not report deferrability either:

```console runnable
$ sqlite3 ~/lab/df.db "pragma foreign_key_list(c);"
0|0|p|parent|id|NO ACTION|NO ACTION|NONE
```

So on SQLite the only way to know whether a constraint is deferred is to read the schema text out of
`sqlite_master`.

## The same job in MySQL

MySQL has no deferral. The clause is a parse error rather than something it ignores:

```console runnable
$ mysql learner -e "drop table if exists df_mc; drop table if exists df_msw; drop table if exists df_mp;"
$ mysql learner -e "create table df_mp (id int primary key); create table df_mc (id int primary key, parent int, foreign key (parent) references df_mp (id) deferrable initially deferred);"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'deferrable initially deferred)' at line 1
```

Which at least tells you, unlike the silent acceptance on SQLite. So the swap has no answer:

```console runnable
$ mysql learner -e "create table df_msw (id int primary key, n int unique); insert into df_msw values (1,1),(2,2);"
$ mysql learner -e "update df_msw set n = 3 - n;"
ERROR 1062 (23000) at line 1: Duplicate entry '2' for key 'df_msw.n'
$ mysql learner -e "select id, n from df_msw order by id;"
id	n
1	1
2	2
```

The usual workaround is a third value nobody uses, which needs three statements and a value you can be
sure is free. For references rather than unique values, MySQL has a blunter instrument, a session
switch that turns the checking off:

```console runnable
$ mysql learner -e "create table df_mc (id int primary key, parent int, foreign key (parent) references df_mp (id));"
$ mysql learner -e "set foreign_key_checks = 0; insert into df_mc values (1, 9); set foreign_key_checks = 1; select id, parent from df_mc;"
id	parent
1	9
$ mysql learner -e "select count(*) from df_mc where parent not in (select id from df_mp);"
count(*)
1
```

That is not deferral. Nothing is checked at the end, the bad row is committed and kept, and turning the
switch back on does not look at it. It is the right tool for restoring a dump, where the data was
consistent when it was taken, and the wrong tool for anything where the row might really be wrong.
[[loading-and-unloading-data]] uses it for exactly that, and [[other-engines]] has the rest of the
differences.

```console runnable
$ mysql learner -e "drop table if exists df_mc; drop table if exists df_msw; drop table if exists df_mp;"
```

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS df_sw, df_swd, df_imm, df_pk, df_c, df_p CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS df_b, df_a CASCADE"
$ rm -f ~/lab/df.db
$ psql -tA -c "select count(*) from pg_class where relname like 'df\_%'"
0
```

The mutual pair needed a statement of its own, and only because naming both tables at once is the
only order that works.

```quiz
id: df-swap
question: "Why is UPDATE t SET n = 3 - n refused on a table with a plain unique constraint on n holding the values 1 and 2?"
options:
  - text: "The rows are rewritten one at a time, and the first new value collides with one that is still there"
    correct: true
  - text: "The expression is not immutable, so the index cannot be maintained"
    correct: false
  - text: "An UPDATE that touches every row is treated as a delete and an insert"
    correct: false
  - text: "The statement would leave two rows with the same value"
    correct: false
explain: "The finished table is perfectly unique. The refusal comes from the middle of the statement, where the first row has already been given 2 and the second row still holds it. No ordering fixes that, because two values cannot trade places one row at a time, which is why the only answer is to move the check."
```

```quiz
id: df-commit-time
question: "A transaction updates a row so that a deferred unique constraint is violated, then selects the table, then commits. What does it see and what happens?"
options:
  - text: "The select shows the duplicate rows, and the commit fails and rolls the whole transaction back"
    correct: true
  - text: "The select shows the duplicate rows, and the commit silently discards one of them"
    correct: false
  - text: "The select is refused, because the constraint is violated"
    correct: false
  - text: "The commit succeeds, since a deferred constraint is advisory"
    correct: false
explain: "Deferral moves when the rule is applied, never whether. The transaction reads data the constraint forbids, which matters because anything it computes from that read is computed from an invalid table, and then the commit raises the error the update would have raised. A failed commit rolls everything back, so nothing invalid is ever stored."
```

```quiz
id: df-three-states
question: "A unique constraint is DEFERRABLE INITIALLY IMMEDIATE. Which of these works without SET CONSTRAINTS?"
options:
  - text: "A single UPDATE that swaps two values, because the check now runs at the end of the statement"
    correct: true
  - text: "Nothing, since INITIALLY IMMEDIATE behaves exactly like NOT DEFERRABLE"
    correct: false
  - text: "Two separate UPDATE statements in one transaction that swap the values"
    correct: false
  - text: "Both the single statement and the two statements, since the transaction has not committed"
    correct: false
explain: "There are three states, not two. Not deferrable means the index refuses the row as it is written, part way through the statement. Deferrable and initially immediate moves the check to a pass that runs once the statement is finished, so a statement that leaves the table unique is accepted. Initially deferred moves that pass again, to the commit, which is what two separate statements need."
```

```quiz
id: df-set-constraints-all
question: "A migration script begins with SET CONSTRAINTS ALL DEFERRED. What does that do to a unique constraint that was created without a DEFERRABLE clause?"
options:
  - text: "Nothing, and nothing is reported, because the ALL form skips constraints that are not deferrable"
    correct: true
  - text: "It defers it for the transaction, which is what ALL means"
    correct: false
  - text: "It raises an error, so the script stops"
    correct: false
  - text: "It defers it and reports a notice"
    correct: false
explain: "Naming that constraint explicitly gives an error saying it is not deferrable, but the ALL form applies to what it can and leaves the rest alone, silently. Deferrability has to be in the schema, and for a unique or primary key constraint it can only be changed by dropping and recreating the constraint, which rebuilds the index."
```

```quiz
id: df-what-can-defer
question: "Which of these constraint types cannot be marked DEFERRABLE?"
options:
  - text: "CHECK and NOT NULL, because their truth depends only on the row in front of them"
    correct: true
  - text: "Primary keys, because the index must always be consistent"
    correct: false
  - text: "Exclusion constraints, because they are implemented with an index"
    correct: false
  - text: "Foreign keys declared with ON DELETE CASCADE"
    correct: false
explain: "The server says it in those words, CHECK constraints cannot be marked DEFERRABLE, and the same for NOT NULL. Deferral exists for rules whose truth depends on more than one row, so there is no intermediate state to tolerate for a check: nothing you do to another row makes this row pass. Foreign keys, unique constraints, primary keys and exclusion constraints can all be deferred."
```

```quiz
id: df-alter-constraint
question: "An existing foreign key needs to become deferrable. What does it take?"
options:
  - text: "ALTER TABLE ALTER CONSTRAINT, which changes a catalog row with no scan and no rebuild"
    correct: true
  - text: "Dropping and recreating the constraint, which rescans the child table"
    correct: false
  - text: "Nothing, since SET CONSTRAINTS can defer any constraint"
    correct: false
  - text: "A new index on the referencing column"
    correct: false
explain: "ALTER CONSTRAINT exists for foreign keys and only for foreign keys, and the same statement on a unique constraint is refused with is not a foreign key constraint. So a foreign key is cheap to change your mind about and a unique constraint is not, because changing that one means building its index again."
```

```quiz
id: df-onconflict
question: "What breaks when a unique constraint is made deferrable?"
options:
  - text: "INSERT ON CONFLICT on that column, which cannot use a deferrable constraint as its arbiter"
    correct: true
  - text: "Queries that use the index, which can no longer be trusted"
    correct: false
  - text: "The index is no longer used for planning"
    correct: false
  - text: "Nothing, the clause only affects when the check runs"
    correct: false
explain: "An upsert has to know about the collision while it is inserting the row, and a deferrable constraint has nothing to say until the end of the statement or the commit, so it is refused as an arbiter. The deferral also queues an event for every row touched and runs them all at commit, which is memory and a burst of work at the end rather than a cost spread across the statement."
```

```quiz
id: df-mysql-fkchecks
question: "MySQL has no deferral. What does SET foreign_key_checks = 0 do instead?"
options:
  - text: "It turns the checking off for the session, so a bad row is written and kept, with nothing checked at the end"
    correct: true
  - text: "It defers every foreign key to the end of the transaction"
    correct: false
  - text: "It defers the checks and validates them when the switch is turned back on"
    correct: false
  - text: "It makes foreign keys advisory until the server restarts"
    correct: false
explain: "The row is inserted, committed and kept, and turning the switch back on does not look at it. That is the right tool for restoring a dump whose data was consistent when it was taken, and the wrong tool for anything where the row might really be wrong. MySQL rejects the DEFERRABLE clause as a syntax error, which is at least louder than SQLite accepting it on a unique constraint and ignoring it."
```

```mistakes
- mistake: "Reaching for a temporary value to swap two unique numbers"
  fix: "Three statements, a value you have to prove is free, and a window where the data is wrong and committed. One clause on the constraint does it in one statement, and the wrongness never leaves the transaction."
- mistake: "Treating a deferred constraint as a weaker constraint"
  fix: "It is the same rule applied later. If the data is still wrong at the end, the commit fails and the whole transaction rolls back, so nothing invalid is ever stored. What changes is that your own queries inside the transaction can read rows the constraint forbids."
- mistake: "Assuming DEFERRABLE INITIALLY IMMEDIATE behaves exactly like a plain constraint"
  fix: "Marking it deferrable at all moves the check out of the index insertion and into a pass at the end of the statement, so a single statement that leaves the table unique is accepted however it got there. Only the multi-statement case needs the deferral turned on."
- mistake: "Putting SET CONSTRAINTS ALL DEFERRED at the top of a script and assuming it covers everything"
  fix: "It silently skips every constraint that was not declared deferrable, and most are not. Name the constraint to find out, which raises an error if it is not deferrable, or check condeferrable in pg_constraint."
- mistake: "Writing DEFERRABLE on a CHECK or a NOT NULL"
  fix: "Both are refused, in one case as a parse error about a misplaced clause. A row level rule has no intermediate state to tolerate. If the rule really needs to hold only at the end, it is a constraint on the table rather than the row, and that means unique, exclusion or a foreign key."
- mistake: "Deciding deferrability later for a unique constraint on a large table"
  fix: "ALTER CONSTRAINT works on foreign keys only. Changing a unique or primary key constraint means dropping and recreating it, which builds the index again under a lock. Decide when you create the table."
- mistake: "Making a unique constraint deferrable on a table that is upserted"
  fix: "INSERT ON CONFLICT cannot use a deferrable constraint as its arbiter and is refused outright. If you need both, keep the constraint immediate and find another way to do the swap, or move the upsert to a different column."
- mistake: "Deferring a constraint across a transaction that writes millions of rows"
  fix: "Every touched row queues an event until commit, the queue spills to disk, and all the checking happens in one burst while the transaction still holds its locks. Deferral is for a few rows that need an order, not for bulk work."
- mistake: "Drawing two tables that reference each other without planning for it"
  fix: "With both references enforced immediately the schema cannot hold a single row. It commits you to deferral and to writing both rows in one transaction, forever. Usually one of the two directions should be nullable instead."
- mistake: "Porting a deferred constraint to MySQL and trusting foreign_key_checks to stand in"
  fix: "That switch does not defer anything. The bad row is committed and kept, and nothing rechecks it when the switch goes back on. SQLite does defer foreign keys, per declaration or with the defer_foreign_keys pragma, but accepts and ignores the clause on a unique constraint."
```

## Practice

```task
id: xd-swap
title: "Trading two values"
goal: |
  Work in `/home/learner/lab/constraints/deferrable-constraints/swap`. Nothing exists yet.

  Create two tables, each with `id int` as its primary key and an `n int` column holding the rows
  1 and 1 and 2 and 2: `xd_plain`, whose `n` is UNIQUE, and `xd_def`, whose `n` is UNIQUE
  DEFERRABLE INITIALLY DEFERRED. Then try to swap the two values in each and read what you get, in
  four files:

  1. `plain.txt`: the first two lines of the error from running the swap as one UPDATE against
     `xd_plain`.
  2. `swap.txt`: two lines, `id|n`, from `xd_def` after the same statement against it.
  3. `commit.txt`: the first two lines of the error from a transaction that sets every `n` in
     `xd_def` to 1 and commits.
  4. `arb.txt`: the first line of the error from an INSERT of the row 3 and 2 into `xd_def` with
     ON CONFLICT on `n` DO NOTHING.
folder: /home/learner/lab/constraints/deferrable-constraints/swap
setup: |
  mkdir -p /home/learner/lab/constraints/deferrable-constraints/swap
  rm -f /home/learner/lab/constraints/deferrable-constraints/swap/*.txt
  psql -q -c "DROP TABLE IF EXISTS xd_plain, xd_def CASCADE" 2>/dev/null
hints:
  - "The swap is SET n = 3 - n, with no WHERE clause."
  - "printf with BEGIN, the update and COMMIT, piped into psql, runs the transaction."
  - "Redirect standard error before piping to head, for each error you capture."
checks:
  - name: "The plain constraint refuses mid statement"
    run: cd /home/learner/lab/constraints/deferrable-constraints/swap && test -s plain.txt && cat plain.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xd_plain_n_key"
      DETAIL:  Key (n)=(2) already exists.
  - name: "The deferred one swapped them"
    run: cd /home/learner/lab/constraints/deferrable-constraints/swap && test -s swap.txt && cat swap.txt
    expect: |
      1|2
      2|1
  - name: "A real duplicate still fails, at commit"
    run: cd /home/learner/lab/constraints/deferrable-constraints/swap && test -s commit.txt && cat commit.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xd_def_n_key"
      DETAIL:  Key (n)=(1) already exists.
  - name: "An upsert cannot use it"
    run: cd /home/learner/lab/constraints/deferrable-constraints/swap && test -s arb.txt && cat arb.txt
    expect: "ERROR:  ON CONFLICT does not support deferrable unique constraints/exclusion constraints as arbiters"
solution: |
  cd /home/learner/lab/constraints/deferrable-constraints/swap
  psql -q -c "CREATE TABLE xd_plain (id int PRIMARY KEY, n int UNIQUE)"
  psql -q -c "INSERT INTO xd_plain VALUES (1,1),(2,2)"
  psql -c "UPDATE xd_plain SET n = 3 - n" 2>&1 | head -2 > plain.txt
  psql -q -c "CREATE TABLE xd_def (id int PRIMARY KEY, n int UNIQUE DEFERRABLE INITIALLY DEFERRED)"
  psql -q -c "INSERT INTO xd_def VALUES (1,1),(2,2)"
  psql -q -c "UPDATE xd_def SET n = 3 - n"
  psql -tA -F '|' -c "select id, n from xd_def order by id" > swap.txt
  printf "BEGIN;\nUPDATE xd_def SET n = 1;\nCOMMIT;\n" | psql -q 2>&1 | head -2 > commit.txt
  psql -c "INSERT INTO xd_def VALUES (3,2) ON CONFLICT (n) DO NOTHING" 2>&1 | head -1 > arb.txt
```

```task
id: xd-three-states
title: "Immediate until asked"
goal: |
  Work in `/home/learner/lab/constraints/deferrable-constraints/states`. Nothing exists yet.

  Create `xd_imm` with `id int` as its primary key and an `n int` column that is UNIQUE DEFERRABLE
  INITIALLY IMMEDIATE, holding the rows 1 and 1 and 2 and 2. Then show all three behaviours of that
  one constraint, in four files:

  1. `mid.txt`: the first two lines of the error from a transaction that sets `n` to 2 where the id
     is 1 and then `n` to 1 where the id is 2, and commits.
  2. `after.txt`: two lines, `id|n`, showing the table was left alone.
  3. `ok.txt`: two lines, `id|n`, after the same transaction with SET CONSTRAINTS ALL DEFERRED as its
     first statement.
  4. `again.txt`: the first two lines of the error from setting `n` to 1 where the id is 1, outside
     any transaction, which proves the setting did not outlive it.
folder: /home/learner/lab/constraints/deferrable-constraints/states
setup: |
  mkdir -p /home/learner/lab/constraints/deferrable-constraints/states
  rm -f /home/learner/lab/constraints/deferrable-constraints/states/*.txt
  psql -q -c "DROP TABLE IF EXISTS xd_imm CASCADE" 2>/dev/null
hints:
  - "The two updates go in one printf, between BEGIN and COMMIT, each on its own line."
  - "SET CONSTRAINTS ALL DEFERRED comes after BEGIN, as a statement of its own."
  - "After the deferred transaction the rows are swapped, which is what the last error needs."
checks:
  - name: "Immediate means at the end of each statement"
    run: cd /home/learner/lab/constraints/deferrable-constraints/states && test -s mid.txt && cat mid.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xd_imm_n_key"
      DETAIL:  Key (n)=(2) already exists.
  - name: "Nothing changed"
    run: cd /home/learner/lab/constraints/deferrable-constraints/states && test -s after.txt && cat after.txt
    expect: |
      1|1
      2|2
  - name: "Deferred for one transaction, and the swap holds"
    run: cd /home/learner/lab/constraints/deferrable-constraints/states && test -s ok.txt && cat ok.txt
    expect: |
      1|2
      2|1
  - name: "The next statement is immediate again"
    run: cd /home/learner/lab/constraints/deferrable-constraints/states && test -s again.txt && cat again.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xd_imm_n_key"
      DETAIL:  Key (n)=(1) already exists.
solution: |
  cd /home/learner/lab/constraints/deferrable-constraints/states
  psql -q -c "CREATE TABLE xd_imm (id int PRIMARY KEY, n int UNIQUE DEFERRABLE INITIALLY IMMEDIATE)"
  psql -q -c "INSERT INTO xd_imm VALUES (1,1),(2,2)"
  printf "BEGIN;\nUPDATE xd_imm SET n = 2 WHERE id = 1;\nUPDATE xd_imm SET n = 1 WHERE id = 2;\nCOMMIT;\n" | psql -q 2>&1 | head -2 > mid.txt
  psql -tA -F '|' -c "select id, n from xd_imm order by id" > after.txt
  printf "BEGIN;\nSET CONSTRAINTS ALL DEFERRED;\nUPDATE xd_imm SET n = 2 WHERE id = 1;\nUPDATE xd_imm SET n = 1 WHERE id = 2;\nCOMMIT;\n" | psql -q
  psql -tA -F '|' -c "select id, n from xd_imm order by id" > ok.txt
  psql -c "UPDATE xd_imm SET n = 1 WHERE id = 1" 2>&1 | head -2 > again.txt
```

```task
id: xd-mutual
title: "Two tables that need each other"
goal: |
  Work in `/home/learner/lab/constraints/deferrable-constraints/mutual`. Nothing exists yet.

  Create `xd_a` with `id int` as its primary key and a `b_id int` column, and `xd_b` with `id int`
  as its primary key and an `a_id int` column referencing `xd_a (id)` DEFERRABLE INITIALLY DEFERRED.
  Then add a constraint called `xd_a_b_fkey` to `xd_a`, a foreign key on `b_id` referencing
  `xd_b (id)`, also DEFERRABLE INITIALLY DEFERRED. Show why one row cannot be written on its own and
  two can, in four files:

  1. `single.txt`: the first two lines of the error from inserting the row 1 and 1 into `xd_a` by
     itself.
  2. `both.txt`: one line, two counts separated by a bar, after a transaction that inserts the row
     1 and 1 into each table and commits.
  3. `cat.txt`: two lines, `table|conname|condeferred`, for the two foreign keys, ordered by
     constraint name.
  4. `ck.txt`: the first line of the error from creating a table whose CHECK constraint is declared
     DEFERRABLE.
folder: /home/learner/lab/constraints/deferrable-constraints/mutual
setup: |
  mkdir -p /home/learner/lab/constraints/deferrable-constraints/mutual
  rm -f /home/learner/lab/constraints/deferrable-constraints/mutual/*.txt
  psql -q -c "DROP TABLE IF EXISTS xd_b, xd_a, xd_ck CASCADE" 2>/dev/null
hints:
  - "The second reference has to be added with ALTER TABLE, since xd_b does not exist yet when xd_a is created."
  - "Two scalar subqueries in one select give both counts on one line."
  - "Any table with a named CHECK constraint and DEFERRABLE after it will do for the last file."
checks:
  - name: "One row on its own cannot be written"
    run: cd /home/learner/lab/constraints/deferrable-constraints/mutual && test -s single.txt && cat single.txt
    expect: |
      ERROR:  insert or update on table "xd_a" violates foreign key constraint "xd_a_b_fkey"
      DETAIL:  Key (b_id)=(1) is not present in table "xd_b".
  - name: "Both rows in one transaction"
    run: cd /home/learner/lab/constraints/deferrable-constraints/mutual && test -s both.txt && cat both.txt
    expect: "1|1"
  - name: "Both references are deferred"
    run: cd /home/learner/lab/constraints/deferrable-constraints/mutual && test -s cat.txt && cat cat.txt
    expect: |
      xd_a|xd_a_b_fkey|t
      xd_b|xd_b_a_id_fkey|t
  - name: "A check cannot be deferred"
    run: cd /home/learner/lab/constraints/deferrable-constraints/mutual && test -s ck.txt && cat ck.txt
    expect: "ERROR:  CHECK constraints cannot be marked DEFERRABLE"
solution: |
  cd /home/learner/lab/constraints/deferrable-constraints/mutual
  psql -q -c "CREATE TABLE xd_a (id int PRIMARY KEY, b_id int)"
  psql -q -c "CREATE TABLE xd_b (id int PRIMARY KEY, a_id int REFERENCES xd_a (id) DEFERRABLE INITIALLY DEFERRED)"
  psql -q -c "ALTER TABLE xd_a ADD CONSTRAINT xd_a_b_fkey FOREIGN KEY (b_id) REFERENCES xd_b (id) DEFERRABLE INITIALLY DEFERRED"
  psql -c "INSERT INTO xd_a VALUES (1,1)" 2>&1 | head -2 > single.txt
  printf "BEGIN;\nINSERT INTO xd_a VALUES (1,1);\nINSERT INTO xd_b VALUES (1,1);\nCOMMIT;\n" | psql -q
  psql -tA -F '|' -c "select (select count(*) from xd_a), (select count(*) from xd_b)" > both.txt
  psql -tA -F '|' -c "select conrelid::regclass, conname, condeferred from pg_constraint where contype='f' and conrelid in ('xd_a'::regclass,'xd_b'::regclass) order by conname" > cat.txt
  psql -c "CREATE TABLE xd_ck (a int, CONSTRAINT xd_ck_pos CHECK (a > 0) DEFERRABLE)" 2>&1 | head -1 > ck.txt
```
