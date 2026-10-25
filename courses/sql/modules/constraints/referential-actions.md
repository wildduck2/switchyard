---
id: referential-actions
title: "Referential actions"
summary: "What a reference does when the row it points at goes away. The five choices, provoked one at a time, the difference between NO ACTION and RESTRICT that only a transaction can show, the action that fails on its own write, and the engine that reports an action it does not perform."
minutes: 34
objectives:
  - Provoke each of CASCADE, SET NULL, SET DEFAULT, RESTRICT and NO ACTION and read what each one did
  - Explain the difference between NO ACTION and RESTRICT, and show it inside a transaction
  - Predict what SET NULL does to a NOT NULL column and what SET DEFAULT does to a default that is not there
  - Separate the delete action from the update action, and name the update that fires neither
  - Read the five letters of confdeltype and the words the standard views use instead
  - Name what SQLite and MySQL do differently with the same declaration
sources:
  - title: "PostgreSQL foreign keys"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
resources:
  - title: "PostgreSQL pg_constraint"
    url: https://www.postgresql.org/docs/18/catalog-pg-constraint.html
    kind: reference
  - title: "SQLite ON DELETE and ON UPDATE actions"
    url: https://www.sqlite.org/foreignkeys.html
    kind: reference
  - title: "MySQL referential actions"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-table-foreign-keys.html
    kind: reference
---

The previous lesson left every reference at its default, which is to refuse a delete while anything
still points at the row. That is one of five answers to the same question, and the other four do the
deleting or the rewriting for you. The choice is written once, in the constraint, and then it runs
on every delete and every key update for the life of the table, which makes it one of the few schema
decisions that quietly changes what a statement means.

This lesson provokes all five, in both directions, and ends with the two engines that read the same
declaration differently.

## The default is to refuse

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ra_child, ra_na, ra_re, ra_cas, ra_sn, ra_snn CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS ra_parent CASCADE"
$ psql -q -c "CREATE TABLE ra_parent (id int PRIMARY KEY, label text)"
$ psql -q -c "INSERT INTO ra_parent SELECT g, chr(96+g) FROM generate_series(1,10) g"
$ psql -c "CREATE TABLE ra_child (id int PRIMARY KEY, parent int REFERENCES ra_parent (id))"
CREATE TABLE
$ psql -q -c "INSERT INTO ra_child VALUES (1,1),(2,1)"
$ psql -c "DELETE FROM ra_parent WHERE id = 1"
ERROR:  update or delete on table "ra_parent" violates foreign key constraint "ra_child_parent_fkey" on table "ra_child"
DETAIL:  Key (id)=(1) is still referenced from table "ra_child".
$ psql -c "UPDATE ra_parent SET id = 11 WHERE id = 1"
ERROR:  update or delete on table "ra_parent" violates foreign key constraint "ra_child_parent_fkey" on table "ra_child"
DETAIL:  Key (id)=(1) is still referenced from table "ra_child".
```

The same error twice, because the delete action and the update action are both `NO ACTION` and both
refuse. `update or delete` in one message is the clue that one trigger handles both. The catalog
stores the two as separate letters:

```console runnable
$ psql -tA -F '|' -c "select confupdtype, confdeltype, pg_get_constraintdef(oid) from pg_constraint where conrelid='ra_child'::regclass and contype='f'"
a|a|FOREIGN KEY (parent) REFERENCES ra_parent(id)
$ psql -tA -F '|' -c "select update_rule, delete_rule from information_schema.referential_constraints where constraint_name='ra_child_parent_fkey'"
NO ACTION|NO ACTION
```

`a` for no action, in the catalog, and the words in the standard view. The definition says nothing
about either, because the default is not printed:

```console runnable
$ psql -c "\d ra_child"
              Table "public.ra_child"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 parent | integer |           |          |
Indexes:
    "ra_child_pkey" PRIMARY KEY, btree (id)
Foreign-key constraints:
    "ra_child_parent_fkey" FOREIGN KEY (parent) REFERENCES ra_parent(id)

```

So a constraint line with no `ON DELETE` in it is a constraint that refuses. That is the right
default: it makes you say out loud what should happen to the children, rather than discovering it
after they are gone.

## NO ACTION and RESTRICT are not the same word twice

Both refuse, and almost every schema uses them interchangeably. The difference shows only inside a
transaction. `NO ACTION` checks at the end of the statement, or at commit if the constraint is
deferred, which leaves room to tidy up:

```console runnable
$ psql -q -c "CREATE TABLE ra_na (id int PRIMARY KEY, parent int REFERENCES ra_parent (id) DEFERRABLE INITIALLY DEFERRED)"
$ psql -q -c "INSERT INTO ra_na VALUES (1,2)"
$ printf "BEGIN;\nDELETE FROM ra_parent WHERE id = 2;\nDELETE FROM ra_na WHERE parent = 2;\nCOMMIT;\n" | psql -q
$ psql -tA -F '|' -c "select (select count(*) from ra_na), (select count(*) from ra_parent where id = 2)"
0|0
```

The parent went first and the child second, in an order that was briefly inconsistent, and the
transaction committed because by commit time there was nothing left pointing anywhere. `RESTRICT`
refuses to wait:

```console runnable
$ psql -q -c "CREATE TABLE ra_re (id int PRIMARY KEY, parent int REFERENCES ra_parent (id) ON DELETE RESTRICT DEFERRABLE INITIALLY DEFERRED)"
$ psql -q -c "INSERT INTO ra_re VALUES (1,3)"
$ printf "BEGIN;\nDELETE FROM ra_parent WHERE id = 3;\nDELETE FROM ra_re WHERE parent = 3;\nCOMMIT;\n" | psql -q -v ON_ERROR_STOP=1
ERROR:  update or delete on table "ra_parent" violates RESTRICT setting of foreign key constraint "ra_re_parent_fkey" on table "ra_re"
DETAIL:  Key (id)=(3) is referenced from table "ra_re".
$ psql -tA -c "select count(*) from ra_parent where id = 3"
1
```

A different sentence, with the words `violates RESTRICT setting` in it and a detail line that drops
the word still, and it arrives on the `DELETE` rather than at commit. The constraint was declared
deferred and `RESTRICT` ignored that, which is the whole of the difference: `RESTRICT` means check
now, always, and [[transactions]] is where the deferral it refuses to honour lives.

```console runnable
$ psql -tA -F '|' -c "select conname, confdeltype, pg_get_constraintdef(oid) from pg_constraint where conrelid='ra_re'::regclass and contype='f'"
ra_re_parent_fkey|r|FOREIGN KEY (parent) REFERENCES ra_parent(id) ON DELETE RESTRICT DEFERRABLE INITIALLY DEFERRED
```

Letter `r`, and this time the definition prints the action because it is not the default. Use
`NO ACTION` unless you specifically want to forbid the tidy-up-later pattern; the next lesson is
about the deferral that makes the difference visible.

## CASCADE

```console runnable
$ psql -q -c "CREATE TABLE ra_cas (id int PRIMARY KEY, parent int REFERENCES ra_parent (id) ON DELETE CASCADE)"
$ psql -q -c "INSERT INTO ra_cas VALUES (1,4),(2,4),(3,10)"
$ psql -c "DELETE FROM ra_parent WHERE id = 4"
DELETE 1
$ psql -tA -F '|' -c "select id, parent from ra_cas order by id"
3|10
```

`DELETE 1` for a statement that deleted three rows. The tag counts the rows removed from the table
you named, and the two children went silently, which is the single most important thing to know about
`CASCADE`: nothing in the output of a successful cascade tells you how much it took. [[writing-data]]
has the rest of what the command tags do and do not count.

```console runnable
$ psql -c "\d ra_cas"
               Table "public.ra_cas"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 parent | integer |           |          |
Indexes:
    "ra_cas_pkey" PRIMARY KEY, btree (id)
Foreign-key constraints:
    "ra_cas_parent_fkey" FOREIGN KEY (parent) REFERENCES ra_parent(id) ON DELETE CASCADE

```

`CASCADE` belongs on children that have no meaning without their parent: the lines of an order, the
options of a poll, the tags on a post. It does not belong on anything a person would miss, and it
never belongs on a table that is itself a parent unless you have followed the chain to the end.

## SET NULL

```console runnable
$ psql -q -c "CREATE TABLE ra_sn (id int PRIMARY KEY, parent int REFERENCES ra_parent (id) ON DELETE SET NULL)"
$ psql -q -c "INSERT INTO ra_sn VALUES (1,5),(2,5)"
$ psql -c "DELETE FROM ra_parent WHERE id = 5"
DELETE 1
$ psql -tA -F '|' -c "select id, parent from ra_sn order by id"
1|
2|
```

The rows survive and forget. This is the action for a reference that is genuinely optional: an
employee whose department is dissolved, a ticket whose category is retired. The row still means
something without the parent, and the null says the reference is gone rather than wrong.

It needs a nullable column, and the server does not check that in advance:

```console runnable
$ psql -q -c "CREATE TABLE ra_snn (id int PRIMARY KEY, parent int NOT NULL REFERENCES ra_parent (id) ON DELETE SET NULL)"
$ psql -q -c "INSERT INTO ra_snn VALUES (1,6)"
$ psql -c "DELETE FROM ra_parent WHERE id = 6"
ERROR:  null value in column "parent" of relation "ra_snn" violates not-null constraint
DETAIL:  Failing row contains (1, null).
CONTEXT:  SQL statement "UPDATE ONLY "public"."ra_snn" SET "parent" = NULL WHERE $1 OPERATOR(pg_catalog.=) "parent""
```

The declaration was accepted, and the collision only happens when the action fires. The `CONTEXT`
line is the useful part: it shows the statement the constraint generated, an `UPDATE ONLY` on the
child, which is a direct look at the internal triggers from the previous lesson and the closest this
course gets to reading one without [[triggers]]. A combination like this
behaves exactly like `RESTRICT` and is harder to read, so if you want a refusal, write one.

## SET DEFAULT

```console runnable
$ psql -q -c "INSERT INTO ra_parent SELECT g, 'p' FROM generate_series(11,16) g"
$ psql -c "CREATE TABLE ra_sd (id int PRIMARY KEY, parent int DEFAULT 16 REFERENCES ra_parent (id) ON DELETE SET DEFAULT)"
CREATE TABLE
$ psql -q -c "INSERT INTO ra_sd VALUES (1,11),(2,11)"
$ psql -c "DELETE FROM ra_parent WHERE id = 11"
DELETE 1
$ psql -tA -F '|' -c "select id, parent from ra_sd order by id"
1|16
2|16
```

The orphans were adopted by row 16, which is the one good use for this action: a catch-all row, named
something like unassigned, that owns everything whose real owner has gone. The default has to be a
real parent, and if it is not, the action fails on its own write:

```console runnable
$ psql -q -c "CREATE TABLE ra_sd2 (id int PRIMARY KEY, parent int DEFAULT 99 REFERENCES ra_parent (id) ON DELETE SET DEFAULT)"
$ psql -q -c "INSERT INTO ra_sd2 VALUES (1,12)"
$ psql -c "DELETE FROM ra_parent WHERE id = 12"
ERROR:  insert or update on table "ra_sd2" violates foreign key constraint "ra_sd2_parent_fkey"
DETAIL:  Key (parent)=(99) is not present in table "ra_parent".
```

The child side error from the previous lesson, raised by a statement that touched only the parent, and
with the key 99 that appears nowhere in anything anyone wrote. Nothing warns you at declaration time
that 99 is not in `ra_parent`, and nothing stops you deleting row 99 later either, which is why the
catch-all row usually gets a check constraint or a trigger of its own to keep it alive. A default of
null makes this action a slower spelling of `SET NULL`.

## The other direction

Every action can also be written for `ON UPDATE`, where it fires when the referenced key itself
changes:

```console runnable
$ psql -q -c "CREATE TABLE ra_up (id int PRIMARY KEY, parent int REFERENCES ra_parent (id) ON UPDATE CASCADE ON DELETE CASCADE)"
$ psql -q -c "INSERT INTO ra_up VALUES (1,13),(2,13)"
$ psql -c "UPDATE ra_parent SET id = 23 WHERE id = 13"
UPDATE 1
$ psql -tA -F '|' -c "select id, parent from ra_up order by id"
1|23
2|23
```

One parent row renumbered and two children rewritten to follow it. `ON UPDATE CASCADE` is the action
that makes a natural key survivable: change a country code or a product number and every reference
follows. It is also the reason a surrogate key is easier, since a key that never changes never fires
anything. [[modelling]] weighs the two.

The action fires on the key, not on the row:

```console runnable
$ psql -q -c "CREATE TABLE ra_upn (id int PRIMARY KEY, parent int REFERENCES ra_parent (id) ON UPDATE SET NULL)"
$ psql -q -c "INSERT INTO ra_upn VALUES (1,14)"
$ psql -c "UPDATE ra_parent SET label = 'z' WHERE id = 14"
UPDATE 1
$ psql -tA -F '|' -c "select id, parent from ra_upn order by id"
1|14
$ psql -c "UPDATE ra_parent SET id = 24 WHERE id = 14"
UPDATE 1
$ psql -tA -F '|' -c "select id, parent from ra_upn order by id"
1|
```

Rewriting the label left the child alone, because the referenced column did not change. Rewriting the
id fired the action. So the cost of an update action is paid only by statements that touch the key,
and a table whose key is never updated carries an update clause that never runs. Asking for
`ON UPDATE SET NULL` is a strange thing to want, since it throws away a reference that could have
followed, but it exists and the catalog records it.

## Only some of the columns

With a composite reference, `SET NULL` and `SET DEFAULT` can name a subset of the referencing
columns, which PostgreSQL 15 added:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ra_cl CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS ra_clp CASCADE"
$ psql -q -c "CREATE TABLE ra_clp (a int, b int, PRIMARY KEY (a, b))"
$ psql -q -c "INSERT INTO ra_clp VALUES (1,1)"
$ psql -c "CREATE TABLE ra_cl (id int PRIMARY KEY, x int, y int, FOREIGN KEY (x, y) REFERENCES ra_clp (a, b) ON DELETE SET NULL (y))"
CREATE TABLE
$ psql -q -c "INSERT INTO ra_cl VALUES (1,1,1)"
$ psql -c "DELETE FROM ra_clp WHERE a = 1"
DELETE 1
$ psql -tA -F '|' -c "select id, x, y from ra_cl order by id"
1|1|
```

Only `y` was nulled, and `x` kept the 1 it had. The row no longer references anything, because under
the default matching one null in the pair turns the check off, so it is legal and it keeps whatever
the other column was for. The catalog records which columns in a list of its own:

```console runnable
$ psql -tA -F '|' -c "select confdeltype, confdelsetcols, pg_get_constraintdef(oid) from pg_constraint where conrelid='ra_cl'::regclass and contype='f'"
n|{3}|FOREIGN KEY (x, y) REFERENCES ra_clp(a, b) ON DELETE SET NULL (y)
```

`confdelsetcols` is `{3}`, the attribute number of `y` in `ra_cl`, which is the third column because
`id` is the first. An empty value there means all of the referencing columns, which is what every
reference written before version 15 has.

## The cascade goes all the way down

An action fires other actions. Three tables, each cascading into the next:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ra_c3, ra_c2, ra_c1 CASCADE"
$ psql -q -c "CREATE TABLE ra_c1 (id int PRIMARY KEY)"
$ psql -q -c "CREATE TABLE ra_c2 (id int PRIMARY KEY, up int REFERENCES ra_c1 (id) ON DELETE CASCADE)"
$ psql -q -c "CREATE TABLE ra_c3 (id int PRIMARY KEY, up int REFERENCES ra_c2 (id) ON DELETE CASCADE)"
$ psql -q -c "INSERT INTO ra_c1 VALUES (1)"
$ psql -q -c "INSERT INTO ra_c2 VALUES (1,1),(2,1)"
$ psql -q -c "INSERT INTO ra_c3 VALUES (1,1),(2,1),(3,2)"
$ psql -c "DELETE FROM ra_c1 WHERE id = 1"
DELETE 1
$ psql -tA -F '|' -c "select (select count(*) from ra_c1), (select count(*) from ra_c2), (select count(*) from ra_c3)"
0|0|0
```

One row named, six rows gone, and the tag still says `DELETE 1`. The cascade from `ra_c1` deleted two
rows from `ra_c2`, and each of those deletes fired the cascade on `ra_c3`. There is no depth limit and
no report. Before you add `ON DELETE CASCADE`, follow the chain downwards to its end and decide
whether you would be happy for one statement to reach that far; the dependency listing from a rolled
back `DROP TABLE` is one way to find the next link. And since every one of those deletes searches a
child table by its referencing column, a chain without those indexes is a chain of sequential scans.
[[indexes]] is the lesson, and the previous one is the warning.

## The whole table of choices

Ten children of one parent, one row each:

```console runnable
$ psql -tA -F '|' -c "select conrelid::regclass, confupdtype, confdeltype from pg_constraint where confrelid='ra_parent'::regclass order by conrelid::regclass::text"
ra_cas|a|c
ra_child|a|a
ra_na|a|a
ra_re|a|r
ra_sd|a|d
ra_sd2|a|d
ra_sn|a|n
ra_snn|a|n
ra_up|c|c
ra_upn|n|a
```

Five letters for five actions: `a` no action, `r` restrict, `c` cascade, `n` set null, `d` set
default. Two columns, because the two directions are independent, and the default for both is `a`.
[[the-catalogs]] is where to look the letters up when you meet them in a schema diff. The standard
view spells them out, and covers every reference in the database at once:

```console runnable
$ psql -tA -F '|' -c "select constraint_name, update_rule, delete_rule from information_schema.referential_constraints where constraint_name like 'ra\_%' order by constraint_name"
ra_c2_up_fkey|NO ACTION|CASCADE
ra_c3_up_fkey|NO ACTION|CASCADE
ra_cas_parent_fkey|NO ACTION|CASCADE
ra_child_parent_fkey|NO ACTION|NO ACTION
ra_cl_x_y_fkey|NO ACTION|SET NULL
ra_na_parent_fkey|NO ACTION|NO ACTION
ra_re_parent_fkey|NO ACTION|RESTRICT
ra_sd2_parent_fkey|NO ACTION|SET DEFAULT
ra_sd_parent_fkey|NO ACTION|SET DEFAULT
ra_sn_parent_fkey|NO ACTION|SET NULL
ra_snn_parent_fkey|NO ACTION|SET NULL
ra_up_parent_fkey|CASCADE|CASCADE
ra_upn_parent_fkey|SET NULL|NO ACTION
```

That query is the one to run against a database you have inherited. Every `CASCADE` in the delete
column is a statement that can reach further than it looks, and the rows are the same in every engine
that implements the view, which makes it the one portable way to audit this.

## The same job in SQLite

SQLite parses all five actions and performs them, if enforcement is on:

```console runnable
$ rm -f ~/lab/ra.db
$ sqlite3 ~/lab/ra.db "create table p (id integer primary key); create table c (id integer primary key, parent int references p (id) on delete cascade); insert into p values (1); insert into c values (1,1);"
$ sqlite3 ~/lab/ra.db "pragma foreign_keys = on; delete from p where id = 1; select count(*) from c;"
0
```

The cascade ran and the child is gone. Now the same two statements on a connection that forgot the
pragma:

```console runnable
$ sqlite3 ~/lab/ra.db "insert into p values (2); insert into c values (2,2); delete from p where id = 2; select count(*) from c;"
1
```

The parent was deleted, the cascade did not run, and the child is still there pointing at a row that
no longer exists. This is worse than the plain enforcement gap from the previous lesson: there, a
connection without the pragma could write a bad row, and here a connection without the pragma leaves
a bad row behind while performing a delete that looked ordinary. The check finds it afterwards:

```console runnable
$ sqlite3 ~/lab/ra.db "pragma foreign_keys = on; pragma foreign_key_check;"
c|2|p|0
$ sqlite3 ~/lab/ra.db "pragma foreign_key_list(c);"
0|0|p|parent|id|NO ACTION|CASCADE|NONE
```

Mind the order in that last line. The two action columns are the update rule first and the delete
rule second, which is the opposite of the order you wrote them in, and this constraint has
`on delete cascade`. Declared the other way round it reads the other way round:

```console runnable
$ sqlite3 ~/lab/ra.db "create table c2 (id integer primary key, parent int references p (id) on delete set null on update restrict); pragma foreign_key_list(c2);"
0|0|p|parent|id|RESTRICT|SET NULL|NONE
```

## The same job in MySQL

InnoDB performs `CASCADE`, `SET NULL`, `RESTRICT` and `NO ACTION`, in both directions, with no
pragma to remember:

```console runnable
$ mysql learner -e "drop table if exists ra_mc; drop table if exists ra_msd; drop table if exists ra_mp;"
$ mysql learner -e "create table ra_mp (id int primary key); create table ra_mc (id int primary key, parent int, foreign key (parent) references ra_mp (id) on delete cascade on update cascade);"
$ mysql learner -e "insert into ra_mp values (1); insert into ra_mc values (1,1); update ra_mp set id = 2 where id = 1; select id, parent from ra_mc;"
id	parent
1	2
$ mysql learner -e "delete from ra_mp where id = 2; select count(*) from ra_mc;"
count(*)
0
```

Both directions behaved, and the actions show in the table definition where PostgreSQL keeps them in
a catalog:

```console runnable
$ mysql learner -e "show create table ra_mc\G"
*************************** 1. row ***************************
       Table: ra_mc
Create Table: CREATE TABLE `ra_mc` (
  `id` int NOT NULL,
  `parent` int DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `parent` (`parent`),
  CONSTRAINT `ra_mc_ibfk_1` FOREIGN KEY (`parent`) REFERENCES `ra_mp` (`id`) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

The fifth action is the trap. InnoDB does not implement `SET DEFAULT`, and rather than refuse the
declaration it takes it:

```console runnable
$ mysql learner -e "create table ra_msd (id int primary key, parent int default 9, foreign key (parent) references ra_mp (id) on delete set default);"
$ mysql learner -e "insert into ra_mp values (1),(9); insert into ra_msd values (1,1);"
$ mysql learner -e "delete from ra_mp where id = 1;"
ERROR 1451 (23000) at line 1: Cannot delete or update a parent row: a foreign key constraint fails (`learner`.`ra_msd`, CONSTRAINT `ra_msd_ibfk_1` FOREIGN KEY (`parent`) REFERENCES `ra_mp` (`id`))
$ mysql learner -e "select id, parent from ra_msd;"
id	parent
1	1
```

Error 1451, which is the refusal, from a constraint that says it will set a default. The child was not
adopted and the parent was not deleted. And the standard view, the one portable audit, reports the
action that was asked for rather than the one that runs:

```console runnable
$ mysql learner -N -B -e "select constraint_name, update_rule, delete_rule from information_schema.referential_constraints where constraint_schema='learner' order by constraint_name;"
ra_mc_ibfk_1	CASCADE	CASCADE
ra_msd_ibfk_1	NO ACTION	SET DEFAULT
```

So a schema ported to MySQL keeps the words `SET DEFAULT` in the DDL and in the catalog, and behaves
like `NO ACTION`. Test the behaviour rather than the declaration whenever a schema crosses engines,
and remember that MySQL also treats `NO ACTION` and `RESTRICT` as the same immediate check, since it
has no deferral to distinguish them with. [[other-engines]] has the rest.

```console runnable
$ mysql learner -e "drop table if exists ra_mc; drop table if exists ra_msd; drop table if exists ra_mp;"
```

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ra_child, ra_na, ra_re, ra_cas, ra_sn, ra_snn, ra_sd, ra_sd2, ra_up, ra_upn CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS ra_parent, ra_cl, ra_clp, ra_c3, ra_c2, ra_c1 CASCADE"
$ rm -f ~/lab/ra.db
$ psql -tA -c "select count(*) from pg_class where relname like 'ra\_%'"
0
```

Ten children and one parent in the first statement, and the parent could only go once they had,
because two of those constraints were the kind that refuses.

```quiz
id: ra-default
question: "A foreign key is declared with no ON DELETE clause. What happens when someone deletes a parent row that has children?"
options:
  - text: "The delete is refused, because the default action is NO ACTION"
    correct: true
  - text: "The children are deleted too, since cascading is the usual default"
    correct: false
  - text: "The referencing column in each child is set to null"
    correct: false
  - text: "The delete succeeds and the children are left pointing at nothing"
    correct: false
explain: "NO ACTION is the default for both directions, and pg_get_constraintdef does not print it, so a constraint line with no ON DELETE in it is a constraint that refuses. That is the safe default because it forces whoever adds the reference to decide what should happen to the children, instead of finding out after they are gone."
```

```quiz
id: ra-restrict-vs-no-action
question: "Where does RESTRICT differ from NO ACTION?"
options:
  - text: "RESTRICT always checks immediately, so a transaction cannot delete the parent and then tidy up the children"
    correct: true
  - text: "RESTRICT refuses the delete and NO ACTION allows it with a warning"
    correct: false
  - text: "RESTRICT applies to deletes only and NO ACTION to updates as well"
    correct: false
  - text: "There is no difference in PostgreSQL, only in the standard"
    correct: false
explain: "Both refuse. NO ACTION checks at the end of the statement, or at commit when the constraint is deferred, which leaves room for a transaction that removes the parent first and the children second. RESTRICT ignores the deferral and checks on the statement itself, with a message that says violates RESTRICT setting and a detail line without the word still."
```

```quiz
id: ra-cascade-tag
question: "DELETE FROM parent WHERE id = 4 removes one parent row and, through ON DELETE CASCADE, two child rows. What does psql report?"
options:
  - text: "DELETE 1, because the tag counts only the rows removed from the table that was named"
    correct: true
  - text: "DELETE 3, the total number of rows removed"
    correct: false
  - text: "DELETE 1 and a notice naming the child table"
    correct: false
  - text: "DELETE 2, because the cascade is reported separately"
    correct: false
explain: "Nothing in the output of a successful cascade says how far it reached. Actions fire other actions with no depth limit and no report, so a three table chain can remove six rows and still print DELETE 1. Follow the chain downwards before you add the clause, and remember each of those deletes searches a child by its referencing column, which wants an index."
```

```quiz
id: ra-set-null-notnull
question: "A referencing column is NOT NULL and its foreign key says ON DELETE SET NULL. What happens?"
options:
  - text: "The declaration is accepted, and a parent delete fails with a not-null violation when the action fires"
    correct: true
  - text: "The declaration is refused, because the two rules contradict each other"
    correct: false
  - text: "The action is skipped and the delete is refused as if it were NO ACTION, with the foreign key error"
    correct: false
  - text: "The column is set to its default instead"
    correct: false
explain: "Nothing checks the combination in advance. When the action fires, the UPDATE it generates is refused by the not-null constraint, and the CONTEXT line of that error shows the generated statement, an UPDATE ONLY on the child. The effect is the same as RESTRICT but much harder to read, so write the refusal you meant."
```

```quiz
id: ra-set-default-missing
question: "ON DELETE SET DEFAULT is declared on a column whose default is 99, and no parent row has that key. When is the problem noticed?"
options:
  - text: "When the action fires, as a child side foreign key error naming the key 99"
    correct: true
  - text: "At declaration time, since the default is checked against the parent"
    correct: false
  - text: "Never, because the action writes the default without checking it"
    correct: false
  - text: "At the next VALIDATE CONSTRAINT"
    correct: false
explain: "The action writes the default into the child, and that write is checked like any other. The result is an insert or update on table child violates error raised by a statement that touched only the parent, naming a key nobody typed. Point SET DEFAULT at a real catch-all row, and keep something in place to stop that row being deleted."
```

```quiz
id: ra-update-key-only
question: "A parent table has ON UPDATE CASCADE. Which statement fires it?"
options:
  - text: "Only an update that changes a referenced column"
    correct: true
  - text: "Any update to a parent row that has children"
    correct: false
  - text: "Any update to the parent table, including one that matches no rows"
    correct: false
  - text: "Only an update that changes the whole primary key of a composite reference"
    correct: false
explain: "Rewriting a non-key column such as a label leaves the children untouched, because the value they reference did not change. So an ON UPDATE clause costs nothing on a table whose key is never updated, and a surrogate key that never changes is a key whose update actions never run."
```

```quiz
id: ra-setnull-cols
question: "What does ON DELETE SET NULL (y) do on a reference over columns x and y?"
options:
  - text: "Nulls only y, leaving x as it was, which is enough to stop the row referencing anything"
    correct: true
  - text: "Nulls both columns, with y named only for documentation"
    correct: false
  - text: "Nulls y and sets x to its default"
    correct: false
  - text: "Refuses the delete unless y is already null"
    correct: false
explain: "PostgreSQL 15 added the column list, and pg_constraint records it in confdelsetcols as attribute numbers. Under the default matching, one null in the pair turns the check off, so nulling one column is enough, and whatever the other column meant on its own is kept. An empty confdelsetcols means all of the referencing columns."
```

```quiz
id: ra-mysql-set-default
question: "A schema with ON DELETE SET DEFAULT is loaded into MySQL on InnoDB. What happens?"
options:
  - text: "The declaration is accepted and reported as SET DEFAULT, but a parent delete is refused with error 1451"
    correct: true
  - text: "The declaration is refused, so the table is never created"
    correct: false
  - text: "The action works exactly as in PostgreSQL"
    correct: false
  - text: "The action is ignored and the delete leaves orphaned children"
    correct: false
explain: "InnoDB does not implement SET DEFAULT. It keeps the words in the DDL and in information_schema.referential_constraints, where the portable audit query reads them, and then behaves like NO ACTION. That makes the declaration a lie that no catalog query can catch, so test the behaviour whenever a schema crosses engines."
```

```mistakes
- mistake: "Adding ON DELETE CASCADE because it makes a cleanup script simpler"
  fix: "The clause runs on every delete for the life of the table, including the one somebody runs by hand in the wrong window. Reserve it for children that have no meaning without their parent, and write the cleanup script instead when they do."
- mistake: "Reading DELETE 1 as proof that one row was removed"
  fix: "The tag counts only the table you named. A cascade can empty three tables and still report DELETE 1, with no notice and no depth limit. Count the children yourself before and after if you need the number."
- mistake: "Using RESTRICT and NO ACTION as synonyms"
  fix: "They differ only inside a transaction, which is exactly where it matters. NO ACTION can be deferred, so a transaction may delete the parent and then the children. RESTRICT checks on the statement whatever the constraint says about deferral."
- mistake: "Putting ON DELETE SET NULL on a column that is NOT NULL"
  fix: "The declaration is accepted and the first parent delete fails on the generated UPDATE, with a not-null violation and a CONTEXT line. If you want the delete refused, say RESTRICT or leave the default."
- mistake: "Pointing ON DELETE SET DEFAULT at a default that is not a parent row"
  fix: "The action writes the default and the write is checked, so the delete fails with a child side error naming a key nobody typed. Create the catch-all row first, and protect it from being deleted."
- mistake: "Assuming an ON UPDATE action fires whenever the parent row is updated"
  fix: "It fires only when a referenced column changes. Rewriting any other column of the parent costs nothing, which is why an ON UPDATE clause on a surrogate key is free and why one on a natural key is the thing that makes the key changeable at all."
- mistake: "Adding a cascade chain and leaving the referencing columns unindexed"
  fix: "Every delete in the chain searches the next table down by its referencing column. With no index, each link is a sequential scan, and the whole chain runs inside one statement holding row locks the entire time."
- mistake: "Writing ON DELETE SET NULL on a composite reference and expecting one column to survive"
  fix: "Without a column list every referencing column is nulled. Name the one you want cleared, as SET NULL (col), and check confdelsetcols if you are reading somebody else's schema."
- mistake: "Auditing referential actions by reading the CREATE TABLE statements"
  fix: "The actions live in the catalog whether or not the DDL you have is current. Query information_schema.referential_constraints for update_rule and delete_rule across the whole database, or confupdtype and confdeltype for the five letters."
- mistake: "Trusting a cascade to work the same way in SQLite"
  fix: "With the foreign_keys pragma off, which is the default and lives on the connection, the action does not run at all, and the parent delete succeeds leaving the child behind. That is worse than the missing check, because the orphan arrives during a statement that looked ordinary. Run foreign_key_check after turning the pragma on."
```

## Practice

```task
id: xr-four-actions
title: "Four answers to one delete"
goal: |
  Work in `/home/learner/lab/constraints/referential-actions/four`. Nothing exists yet.

  Create a parent table `xr_parent` with `id int` as its primary key and a `label text` column,
  holding five rows whose ids are 1 to 5 and whose label is p. Then give it four children, each with
  `id int` as its primary key and a `parent int` column referencing `xr_parent (id)`, and provoke
  each one, in four files:

  1. `noact.txt`: the first two lines of the error from deleting parent 1, which is referenced by
     `xr_na`, whose reference has no action at all.
  2. `cas.txt`: the rows left in `xr_cas`, which has ON DELETE CASCADE and holds the three rows
     1 and 2, 2 and 2, 3 and 5, after parent 2 is deleted. One line, `id|parent`.
  3. `sn.txt`: the row in `xr_sn`, which has ON DELETE SET NULL and holds the row 1 and 3, after
     parent 3 is deleted. One line, `id|parent`.
  4. `sd.txt`: the row in `xr_sd`, whose parent column defaults to 5 and which has ON DELETE SET
     DEFAULT and holds the row 1 and 4, after parent 4 is deleted. One line, `id|parent`.
folder: /home/learner/lab/constraints/referential-actions/four
setup: |
  mkdir -p /home/learner/lab/constraints/referential-actions/four
  rm -f /home/learner/lab/constraints/referential-actions/four/*.txt
  psql -q -c "DROP TABLE IF EXISTS xr_na, xr_cas, xr_sn, xr_sd, xr_parent CASCADE" 2>/dev/null
hints:
  - "generate_series fills the parent, with the label written as a constant."
  - "DEFAULT 5 goes before REFERENCES in the column definition of xr_sd."
  - "Create each child, insert its rows, delete its parent, then read it back, one at a time."
checks:
  - name: "No action means refuse"
    run: cd /home/learner/lab/constraints/referential-actions/four && test -s noact.txt && cat noact.txt
    expect: |
      ERROR:  update or delete on table "xr_parent" violates foreign key constraint "xr_na_parent_fkey" on table "xr_na"
      DETAIL:  Key (id)=(1) is still referenced from table "xr_na".
  - name: "The cascade took two rows with it"
    run: cd /home/learner/lab/constraints/referential-actions/four && test -s cas.txt && cat cas.txt
    expect: "3|5"
  - name: "Set null kept the row and forgot the parent"
    run: cd /home/learner/lab/constraints/referential-actions/four && test -s sn.txt && cat sn.txt
    expect: "1|"
  - name: "Set default handed the row to five"
    run: cd /home/learner/lab/constraints/referential-actions/four && test -s sd.txt && cat sd.txt
    expect: "1|5"
solution: |
  cd /home/learner/lab/constraints/referential-actions/four
  psql -q -c "CREATE TABLE xr_parent (id int PRIMARY KEY, label text)"
  psql -q -c "INSERT INTO xr_parent SELECT g, 'p' FROM generate_series(1,5) g"
  psql -q -c "CREATE TABLE xr_na (id int PRIMARY KEY, parent int REFERENCES xr_parent (id))"
  psql -q -c "INSERT INTO xr_na VALUES (1,1)"
  psql -c "DELETE FROM xr_parent WHERE id = 1" 2>&1 | head -2 > noact.txt
  psql -q -c "CREATE TABLE xr_cas (id int PRIMARY KEY, parent int REFERENCES xr_parent (id) ON DELETE CASCADE)"
  psql -q -c "INSERT INTO xr_cas VALUES (1,2),(2,2),(3,5)"
  psql -q -c "DELETE FROM xr_parent WHERE id = 2"
  psql -tA -F '|' -c "select id, parent from xr_cas order by id" > cas.txt
  psql -q -c "CREATE TABLE xr_sn (id int PRIMARY KEY, parent int REFERENCES xr_parent (id) ON DELETE SET NULL)"
  psql -q -c "INSERT INTO xr_sn VALUES (1,3)"
  psql -q -c "DELETE FROM xr_parent WHERE id = 3"
  psql -tA -F '|' -c "select id, parent from xr_sn order by id" > sn.txt
  psql -q -c "CREATE TABLE xr_sd (id int PRIMARY KEY, parent int DEFAULT 5 REFERENCES xr_parent (id) ON DELETE SET DEFAULT)"
  psql -q -c "INSERT INTO xr_sd VALUES (1,4)"
  psql -q -c "DELETE FROM xr_parent WHERE id = 4"
  psql -tA -F '|' -c "select id, parent from xr_sd order by id" > sd.txt
```

```task
id: xr-restrict-and-no-action
title: "The one word that will not wait"
goal: |
  Work in `/home/learner/lab/constraints/referential-actions/wait`. Nothing exists yet.

  Create `xr_rp` with `id int` as its primary key, holding the rows 1 and 2. Give it two children,
  each with `id int` as its primary key and a `parent int` column referencing `xr_rp (id)`, both
  DEFERRABLE INITIALLY DEFERRED: `xr_rna` with no action named, holding the row 1 and 1, and
  `xr_rre` with ON DELETE RESTRICT, holding the row 1 and 2. Then run the same transaction against
  each, deleting the parent first and the child second, and record what happened, in four files:

  1. `na.txt`: one line, `children|parents`, after the transaction against `xr_rna`, counting the
     rows in `xr_rna` and the rows in `xr_rp` whose id is 1.
  2. `re.txt`: the first two lines of the error from the transaction against `xr_rre`.
  3. `left.txt`: the number of rows in `xr_rp` whose id is 2.
  4. `cat.txt`: two lines, `conname|confdeltype`, for the two constraints, ordered by name.
folder: /home/learner/lab/constraints/referential-actions/wait
setup: |
  mkdir -p /home/learner/lab/constraints/referential-actions/wait
  rm -f /home/learner/lab/constraints/referential-actions/wait/*.txt
  psql -q -c "DROP TABLE IF EXISTS xr_rna, xr_rre, xr_rp CASCADE" 2>/dev/null
hints:
  - "printf with BEGIN, the two deletes and COMMIT, piped into psql, runs the whole transaction."
  - "Add -v ON_ERROR_STOP=1 to the psql that must stop at the first error."
  - "Two scalar subqueries in one select give the two counts on one line."
checks:
  - name: "Deferred no action allowed the tidy up"
    run: cd /home/learner/lab/constraints/referential-actions/wait && test -s na.txt && cat na.txt
    expect: "0|0"
  - name: "Restrict refused on the statement"
    run: cd /home/learner/lab/constraints/referential-actions/wait && test -s re.txt && cat re.txt
    expect: |
      ERROR:  update or delete on table "xr_rp" violates RESTRICT setting of foreign key constraint "xr_rre_parent_fkey" on table "xr_rre"
      DETAIL:  Key (id)=(2) is referenced from table "xr_rre".
  - name: "The second parent is still there"
    run: cd /home/learner/lab/constraints/referential-actions/wait && test -s left.txt && cat left.txt
    expect: "1"
  - name: "Two letters for two words"
    run: cd /home/learner/lab/constraints/referential-actions/wait && test -s cat.txt && cat cat.txt
    expect: |
      xr_rna_parent_fkey|a
      xr_rre_parent_fkey|r
solution: |
  cd /home/learner/lab/constraints/referential-actions/wait
  psql -q -c "CREATE TABLE xr_rp (id int PRIMARY KEY)"
  psql -q -c "INSERT INTO xr_rp VALUES (1),(2)"
  psql -q -c "CREATE TABLE xr_rna (id int PRIMARY KEY, parent int REFERENCES xr_rp (id) DEFERRABLE INITIALLY DEFERRED)"
  psql -q -c "INSERT INTO xr_rna VALUES (1,1)"
  printf "BEGIN;\nDELETE FROM xr_rp WHERE id = 1;\nDELETE FROM xr_rna WHERE parent = 1;\nCOMMIT;\n" | psql -q
  psql -tA -F '|' -c "select (select count(*) from xr_rna), (select count(*) from xr_rp where id = 1)" > na.txt
  psql -q -c "CREATE TABLE xr_rre (id int PRIMARY KEY, parent int REFERENCES xr_rp (id) ON DELETE RESTRICT DEFERRABLE INITIALLY DEFERRED)"
  psql -q -c "INSERT INTO xr_rre VALUES (1,2)"
  printf "BEGIN;\nDELETE FROM xr_rp WHERE id = 2;\nDELETE FROM xr_rre WHERE parent = 2;\nCOMMIT;\n" | psql -q -v ON_ERROR_STOP=1 2>&1 | head -2 > re.txt
  psql -tA -c "select count(*) from xr_rp where id = 2" > left.txt
  psql -tA -F '|' -c "select conname, confdeltype from pg_constraint where confrelid='xr_rp'::regclass order by conname" > cat.txt
```

```task
id: xr-update-and-chain
title: "Following a key, and a chain"
goal: |
  Work in `/home/learner/lab/constraints/referential-actions/chain`. Nothing exists yet.

  Build two things. First `xr_up_p`, with `id int` as its primary key and a `label text` column,
  holding the row 1 and a, and `xr_up_c`, with `id int` as its primary key and a `parent int`
  column referencing it with ON UPDATE CASCADE, holding the rows 1 and 1 and 2 and 1. Second a chain
  of three tables, `xr_c1` with `id int` as its primary key, `xr_c2` with `id int` as its primary
  key and an `up int` column referencing `xr_c1` with ON DELETE CASCADE, and `xr_c3` the same
  against `xr_c2`, holding one row in the first, the rows 1 and 1 and 2 and 1 in the second, and the
  rows 1 and 1, 2 and 1 and 3 and 2 in the third. Then record four files:

  1. `touch.txt`: two lines, `id|parent`, from `xr_up_c` after the parent label is changed to b.
  2. `up.txt`: two lines, `id|parent`, from `xr_up_c` after the parent id is changed to 7.
  3. `chain.txt`: one line, three counts separated by bars, for the three chain tables after the one
     row of `xr_c1` is deleted.
  4. `rules.txt`: three lines, `constraint|update rule|delete rule`, from
     `information_schema.referential_constraints`, for the three constraints named
     `xr_c2_up_fkey`, `xr_c3_up_fkey` and `xr_up_c_parent_fkey`, ordered by name.
folder: /home/learner/lab/constraints/referential-actions/chain
setup: |
  mkdir -p /home/learner/lab/constraints/referential-actions/chain
  rm -f /home/learner/lab/constraints/referential-actions/chain/*.txt
  psql -q -c "DROP TABLE IF EXISTS xr_up_c, xr_up_p, xr_c3, xr_c2, xr_c1 CASCADE" 2>/dev/null
hints:
  - "Change the label first and read the child back before changing the id."
  - "Three scalar subqueries in one select give the three counts on one line."
  - "An IN list of the three names keeps the last query away from the other tables."
checks:
  - name: "A non-key update fired nothing"
    run: cd /home/learner/lab/constraints/referential-actions/chain && test -s touch.txt && cat touch.txt
    expect: |
      1|1
      2|1
  - name: "The children followed the key"
    run: cd /home/learner/lab/constraints/referential-actions/chain && test -s up.txt && cat up.txt
    expect: |
      1|7
      2|7
  - name: "One delete emptied three tables"
    run: cd /home/learner/lab/constraints/referential-actions/chain && test -s chain.txt && cat chain.txt
    expect: "0|0|0"
  - name: "The rules in words"
    run: cd /home/learner/lab/constraints/referential-actions/chain && test -s rules.txt && cat rules.txt
    expect: |
      xr_c2_up_fkey|NO ACTION|CASCADE
      xr_c3_up_fkey|NO ACTION|CASCADE
      xr_up_c_parent_fkey|CASCADE|NO ACTION
solution: |
  cd /home/learner/lab/constraints/referential-actions/chain
  psql -q -c "CREATE TABLE xr_up_p (id int PRIMARY KEY, label text)"
  psql -q -c "INSERT INTO xr_up_p VALUES (1,'a')"
  psql -q -c "CREATE TABLE xr_up_c (id int PRIMARY KEY, parent int REFERENCES xr_up_p (id) ON UPDATE CASCADE)"
  psql -q -c "INSERT INTO xr_up_c VALUES (1,1),(2,1)"
  psql -q -c "UPDATE xr_up_p SET label = 'b' WHERE id = 1"
  psql -tA -F '|' -c "select id, parent from xr_up_c order by id" > touch.txt
  psql -q -c "UPDATE xr_up_p SET id = 7 WHERE id = 1"
  psql -tA -F '|' -c "select id, parent from xr_up_c order by id" > up.txt
  psql -q -c "CREATE TABLE xr_c1 (id int PRIMARY KEY)"
  psql -q -c "CREATE TABLE xr_c2 (id int PRIMARY KEY, up int REFERENCES xr_c1 (id) ON DELETE CASCADE)"
  psql -q -c "CREATE TABLE xr_c3 (id int PRIMARY KEY, up int REFERENCES xr_c2 (id) ON DELETE CASCADE)"
  psql -q -c "INSERT INTO xr_c1 VALUES (1)"
  psql -q -c "INSERT INTO xr_c2 VALUES (1,1),(2,1)"
  psql -q -c "INSERT INTO xr_c3 VALUES (1,1),(2,1),(3,2)"
  psql -q -c "DELETE FROM xr_c1 WHERE id = 1"
  psql -tA -F '|' -c "select (select count(*) from xr_c1), (select count(*) from xr_c2), (select count(*) from xr_c3)" > chain.txt
  psql -tA -F '|' -c "select constraint_name, update_rule, delete_rule from information_schema.referential_constraints where constraint_name in ('xr_up_c_parent_fkey','xr_c2_up_fkey','xr_c3_up_fkey') order by constraint_name" > rules.txt
```
