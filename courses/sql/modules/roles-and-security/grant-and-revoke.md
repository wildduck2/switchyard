---
id: grant-and-revoke
title: Grant and revoke
summary: Every privilege a role holds on a table, a column, a schema, a database, a function and a sequence, read out of the access control list the catalog stores and the one psql prints.
minutes: 55
objectives:
  - Read an access control list out of pg_class.relacl and name its grantee, its grantor and every letter
  - Grant and revoke at table level and at column level, and know which of the two a revoke takes with it
  - Explain why a grant on a table is not enough without USAGE on the schema the table lives in
  - Use WITH GRANT OPTION, and know what CASCADE is for and why a plain revoke is refused without it
  - Grant to PUBLIC and on a database and a function and a sequence, reading each catalog column
  - Compare the Postgres access control list with the MySQL grant tables and with having no privileges at all in SQLite
---

The previous lesson was about who a role is. This one is about what a role may do, which is a separate question with a separate answer stored in a separate place. Nothing in `pg_authid` says anything about a table. The eight attributes there are cluster-wide powers, and a role with every one of them turned off can still own half the database, because what a role may do to a particular object is recorded on that object.

That is the sentence the whole lesson rests on. A privilege is not a property of the role and it is not a row in some central permissions table. It is a string stored in a column of the catalog row of the thing being protected, so the privileges on a table live in `pg_class`, the privileges on a column live in `pg_attribute`, the privileges on a schema live in `pg_namespace`, the privileges on a database live in `pg_database` and the privileges on a function live in `pg_proc`. There is no one place to look, and the first half of this lesson is about learning to read that string wherever it turns up, because it is always the same string.

## The lab

One cluster of its own on port 5996, at the default logging level, with a database called shop in it. The table is `orders` with four columns, an integer primary key, a customer name, an amount and a cost price, and three rows in it. Beside it a sequence called `order_ids`, a schema called `reports` holding a table called `daily` with one row, and a function called `ping` that takes nothing and returns the integer one.

Four roles. Two of them cannot log in and exist only to hold privileges, `app_read` and `app_write`, which is the shape the previous lesson arrived at for a group. Two of them can log in, `analyst` and `lead`, and they start with nothing at all granted to them anywhere. Everything in the lesson is granted by `learner`, which owns every object in the database.

## A table with nothing on it

The column is called `relacl` and the a stands for access, so the whole name is the access control list of the relation. Here it is for the table and for the sequence, both freshly created.

```console runnable
$ psql -w -p 5996 -d shop -c "select relname, relacl from pg_class where relname in ('orders', 'order_ids') order by 1"
  relname  | relacl 
-----------+--------
 order_ids | 
 orders    | 
(2 rows)
```

Both are empty, and empty here means null rather than a list with nothing in it, which matters because a null access control list does not mean nobody has any privileges. It means nobody has been granted anything, and in that state the owner has everything and nobody else has anything, which is the default the server applies when it finds no list at all. The owner's privileges are not written down because they do not need to be.

The psql command for the same thing is backslash d p, for display privileges.

```console runnable
$ psql -w -p 5996 -d shop -c "\dp orders"
                             Access privileges
 Schema |  Name  | Type  | Access privileges | Column privileges | Policies 
--------+--------+-------+-------------------+-------------------+----------
 public | orders | table |                   |                   | 
(1 row)
```

Three of the six columns are empty for exactly the reason the catalog column was null. The last of them is for the row-level policies a later lesson in this module is about, and it will stay empty until then.

What that state means for somebody who is not the owner is the first measurement worth taking, so here is `analyst` trying to count the rows.

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select count(*) from orders" 2>&1 | head -2
ERROR:  permission denied for table orders
```

The message names the table and nothing else. It does not say which privilege was wanted, it does not say who the owner is and it does not say what would have to be granted, which is deliberate and is the same reticence the previous lesson found in the authentication messages. A client is told that it may not and is not told anything that would help it work out what the server is protecting.

## One privilege, and the letter that records it

Now the grant. The statement names the privilege, the object and the grantee, in that order, and the word on is the one that makes the middle of it an object rather than a role.

```console runnable
$ psql -w -p 5996 -d shop -c "grant select on orders to app_read"
GRANT
```

The tag is the whole of the server's reply. Here is what it did to the catalog.

```console runnable
$ psql -w -p 5996 -d shop -c "select relacl from pg_class where relname = 'orders'"
                    relacl                     
-----------------------------------------------
 {learner=arwdDxtm/learner,app_read=r/learner}
(1 row)
```

That string is the access control list with two entries in it, separated by a comma, and each entry has the same three parts. Before the equals sign is the grantee, the role the privileges belong to. After it are the privileges themselves, one letter each. After the slash is the grantor, the role that granted them.

So `learner=arwdDxtm/learner` says that the owner holds eight privileges granted by itself, which is the state that was implied by the null a moment ago and is now written down because the server had to write the list out in order to add anything to it. And `app_read=r/learner` says that `app_read` holds one privilege, the r, granted by `learner`.

The letters are worth learning because they are what you will actually be reading. Lower case a is INSERT, r is SELECT, w is UPDATE, d is DELETE, D is TRUNCATE, x is REFERENCES, t is TRIGGER and m is MAINTAIN. The r for SELECT is the one that catches people, since it is read rather than select, and the a for INSERT is append rather than add.

The psql rendering of the same list puts one entry per line.

```console runnable
$ psql -w -p 5996 -d shop -c "\dp orders"
                                 Access privileges
 Schema |  Name  | Type  |    Access privileges     | Column privileges | Policies 
--------+--------+-------+--------------------------+-------------------+----------
 public | orders | table | learner=arwdDxtm/learner+|                   | 
        |        |       | app_read=r/learner       |                   | 
(1 row)
```

The plus sign at the end of a line is not part of the privilege. It is how psql marks a cell that continues onto the next line, and it will appear on every multi-entry list in this lesson.

If reading the letters is tiresome there is a function that takes the list apart.

```console runnable
$ psql -w -p 5996 -d shop -c "select grantor::regrole, grantee::regrole, privilege_type, is_grantable from pg_class, aclexplode(relacl) where relname = 'orders' order by 2, 3"
 grantor | grantee  | privilege_type | is_grantable 
---------+----------+----------------+--------------
 learner | learner  | DELETE         | f
 learner | learner  | INSERT         | f
 learner | learner  | MAINTAIN       | f
 learner | learner  | REFERENCES     | f
 learner | learner  | SELECT         | f
 learner | learner  | TRIGGER        | f
 learner | learner  | TRUNCATE       | f
 learner | learner  | UPDATE         | f
 learner | app_read | SELECT         | f
(9 rows)
```

Four columns, one row per privilege. The grantor and the grantee come back as oids, which is why both are cast to `regrole` to print a name instead of a number. The privilege type is the long name the letter stands for, and the last column is about the grant option, which the last third of the lesson is about.

Nine rows, of which eight belong to the owner. That is the owner's eight privileges on a table, and they are the complete set, which is a useful thing to know because it means a table has exactly eight privileges to argue about and this is the list.

## More than one, and all of them

A single statement can name several privileges.

```console runnable
$ psql -w -p 5996 -d shop -c "grant insert, update, delete on orders to app_write"
GRANT
```

```console runnable
$ psql -w -p 5996 -d shop -c "select relacl from pg_class where relname = 'orders'"
                               relacl                                
---------------------------------------------------------------------
 {learner=arwdDxtm/learner,app_read=r/learner,app_write=awd/learner}
(1 row)
```

A third entry, with three letters in it, in the order the server stores them rather than the order they were written. Nothing here is a set of privileges that belong together. Those three were granted in one statement for convenience and the server records three separate privileges, which is why a later revoke can take one of them away and leave the other two.

There is a word for all of them.

```console runnable
$ psql -w -p 5996 -d shop -c "grant all privileges on orders to lead"
GRANT
```

```console runnable
$ psql -w -p 5996 -d shop -c "\dp orders"
                                 Access privileges
 Schema |  Name  | Type  |    Access privileges     | Column privileges | Policies 
--------+--------+-------+--------------------------+-------------------+----------
 public | orders | table | learner=arwdDxtm/learner+|                   | 
        |        |       | app_read=r/learner      +|                   | 
        |        |       | app_write=awd/learner   +|                   | 
        |        |       | lead=arwdDxtm/learner    |                   | 
(1 row)
```

The entry for `lead` has the same eight letters the owner has, which is what ALL PRIVILEGES means on a table. It is not a special marker in the list and it is not a privilege in itself. The server expanded it at grant time into the eight privileges that existed when the statement ran, and the list records those eight.

```console runnable
$ psql -w -p 5996 -d shop -c "select privilege_type from pg_class, aclexplode(relacl) where relname = 'orders' and grantee::regrole::text = 'lead' order by 1"
 privilege_type 
----------------
 DELETE
 INSERT
 MAINTAIN
 REFERENCES
 SELECT
 TRIGGER
 TRUNCATE
 UPDATE
(8 rows)
```

Eight rows and the same eight names. Worth noticing that ALL PRIVILEGES is resolved once, at the moment of the grant, so a role granted everything on a table today does not automatically acquire a ninth privilege that a future major version of the server might invent. The list holds letters, not an intention.

The matching revoke takes the lot.

```console runnable
$ psql -w -p 5996 -d shop -c "revoke all privileges on orders from lead"
REVOKE
```

## Who the grantee actually is

Both of the roles granted so far cannot log in, so nothing measured has used any of those privileges yet. The previous lesson's mechanism is what connects them to a session.

```console runnable
$ psql -w -q -p 5996 -d shop -c "grant app_read to analyst"
```

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select count(*) from orders"
 count 
-------
     3
(1 row)
```

The count works, and it works for a role that was never named in any grant on this table. The privileges belong to `app_read` and `analyst` inherits them through the membership, which is the whole reason for a role that cannot log in. There is nothing special about such a role in the privilege system, and if the grant had been made directly to `analyst` the reading would be identical. What the membership buys is that the grant was made once and will apply to the next five roles that join.

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select cost_price from orders limit 1"
 cost_price 
------------
       4.50
(1 row)
```

Every column comes with it, including the cost price, because a table-level SELECT is a privilege on the table and the table has four columns.

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "insert into orders values (4, 'di', 39.99, 19.00)" 2>&1 | head -2
ERROR:  permission denied for table orders
```

The refusal for a write is the same sentence as the refusal for a read was before any grant existed, naming the table and no privilege. That is the message for any privilege the session has not got on that table, so it tells you nothing about which one was missing.

## Taking it back, and taking back what was never there

```console runnable
$ psql -w -p 5996 -d shop -c "revoke select on orders from app_read"
REVOKE
```

```console runnable
$ psql -w -p 5996 -d shop -c "select relacl from pg_class where relname = 'orders'"
                      relacl                      
--------------------------------------------------
 {learner=arwdDxtm/learner,app_write=awd/learner}
(1 row)
```

The entry for `app_read` is gone rather than present with no letters in it, so an entry only exists while it holds something. And a revoke of something that is not there is not an error.

```console runnable
$ psql -w -p 5996 -d shop -c "revoke select on orders from app_read"
REVOKE
```

The same tag the first revoke produced, with nothing to do. That is worth knowing because it means a tidy-up script can revoke the same privilege from the same role twice without special handling, and it also means the tag is no evidence that anything happened. REVOKE does not report a count.

## A column at a time

Everything so far has been the whole table. A grant can name columns instead.

```console runnable
$ psql -w -p 5996 -d shop -c "grant select (id, customer, amount) on orders to app_read"
GRANT
```

```console runnable
$ psql -w -p 5996 -d shop -c "select relacl from pg_class where relname = 'orders'"
                      relacl                      
--------------------------------------------------
 {learner=arwdDxtm/learner,app_write=awd/learner}
(1 row)
```

The table's own list is untouched, which is the first surprise. A column privilege is not recorded on the table at all, because the catalog has somewhere better to put it.

```console runnable
$ psql -w -p 5996 -d shop -c "select attname, attacl from pg_attribute where attrelid = 'orders'::regclass and attacl is not null order by attnum"
 attname  |        attacl        
----------+----------------------
 id       | {app_read=r/learner}
 customer | {app_read=r/learner}
 amount   | {app_read=r/learner}
(3 rows)
```

One row per granted column, in `pg_attribute`, the catalog of columns, each holding the same kind of string the table's list held. The fourth column of the table has no row here, which is how a column privilege manages to be narrower than the table.

psql reads both places and puts them in separate columns.

```console runnable
$ psql -w -p 5996 -d shop -c "\dp orders"
                                  Access privileges
 Schema |  Name  | Type  |    Access privileges     |  Column privileges   | Policies 
--------+--------+-------+--------------------------+----------------------+----------
 public | orders | table | learner=arwdDxtm/learner+| id:                 +| 
        |        |       | app_write=awd/learner    |   app_read=r/learner+| 
        |        |       |                          | customer:           +| 
        |        |       |                          |   app_read=r/learner+| 
        |        |       |                          | amount:             +| 
        |        |       |                          |   app_read=r/learner | 
(1 row)
```

That is the column privileges cell of the command that was empty every previous time it was run. The table-level list on the left now holds only the owner and `app_write`, and the three column entries are on the right with the column name above each one.

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select id, customer, amount from orders order by id limit 2"
 id | customer | amount 
----+----------+--------
  1 | ana      |   9.99
  2 | bo       |  19.99
(2 rows)
```

The three granted columns read back for a role holding no table-level privilege whatever.

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select cost_price from orders limit 1" 2>&1 | head -2
ERROR:  permission denied for table orders
```

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select * from orders limit 1" 2>&1 | head -2
ERROR:  permission denied for table orders
```

Both refusals name the table rather than the column, which is the Postgres convention and is slightly unhelpful when the statement had nineteen columns in it. The second of the two is the same refusal because the star expands to every column of the table and one of those columns is the one that was not granted.

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select count(*) from orders"
 count 
-------
     3
(1 row)
```

And this is the question people get wrong. The count succeeds. A statement that names no column at all still needs a privilege somewhere, and the rule the server applies is that it needs SELECT on at least one column of the table, which a role with three column grants has. So a role restricted to three columns can still count the rows, and that is correct rather than a hole, because the number of rows is not the content of a column. If the row count itself is the secret, column privileges are the wrong tool and the lesson on row-level security later in this module is the right one.

The two functions that answer the question without a statement are worth keeping.

```console runnable
$ psql -w -p 5996 -d shop -c "select has_table_privilege('app_read', 'orders', 'select') as table_level, has_column_privilege('app_read', 'orders', 'customer', 'select') as customer, has_column_privilege('app_read', 'orders', 'cost_price', 'select') as cost_price"
 table_level | customer | cost_price 
-------------+----------+------------
 f           | t        | f
(1 row)
```

Three readings in one row. The table-level answer is false, the granted column is true, the ungranted column is false. These are the functions to reach for when somebody reports that an application cannot see a column, because they answer for any role and any column without connecting as that role.

## The revoke that takes the columns with it

Here is the trap. The table-level privilege is granted again, so the role now holds both kinds at once.

```console runnable
$ psql -w -p 5996 -d shop -c "grant select on orders to app_read"
GRANT
```

And then the table-level privilege alone is revoked.

```console runnable
$ psql -w -p 5996 -d shop -c "revoke select on orders from app_read"
REVOKE
```

```console runnable
$ psql -w -p 5996 -d shop -c "select count(*) as column_grants_left from pg_attribute where attrelid = 'orders'::regclass and attacl is not null"
 column_grants_left 
--------------------
                  0
(1 row)
```

The column grants are gone. Nothing in that revoke mentioned a column, and all three rows in `pg_attribute` were removed anyway, because revoking a privilege on a table also revokes that privilege on every column of the table. The server treats the table as containing its columns for the purposes of a revoke, and there is no way to spell a revoke that takes the table-level privilege and leaves the column-level ones.

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select count(id) from orders"
ERROR:  permission denied for table orders
```

So the role that could read three columns and count the rows two sections ago can now do neither, and the statement that removed its access was aimed at a privilege it was not relying on. That is the shape of the mistake, and it happens because the obvious cleanup after granting too much is to revoke the thing you granted too much of.

The explicit revoke of the column list afterwards has nothing left to do.

```console runnable
$ psql -w -p 5996 -d shop -c "revoke select (id, customer, amount) on orders from app_read"
REVOKE
```

```console runnable
$ psql -w -p 5996 -d shop -c "select count(*) as column_grants_left from pg_attribute where attrelid = 'orders'::regclass and attacl is not null"
 column_grants_left 
--------------------
                  0
(1 row)
```

The right order is the other way round. Grant the columns, never grant the table, and if a table-level grant has to be made temporarily then re-grant the columns after revoking it.

## A schema is a privilege too

The table-level grant goes back on, quietly, so that the next section starts from a role that can read `orders`.

```console runnable
$ psql -w -q -p 5996 -d shop -c "grant select on orders to app_read"
```

Now the same role, which has just been shown reading a table in this database, tries to read a different table in a different schema.

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select count(*) from reports.daily" 2>&1 | head -2
ERROR:  permission denied for schema reports
LINE 1: select count(*) from reports.daily
```

Two lines, and the first of them names a schema rather than a table. The second is psql echoing the statement with a marker under the part the server was complaining about, which is how every error with a position in it is printed and which is useful when the statement is longer than one line.

The obvious fix is to grant the table.

```console runnable
$ psql -w -p 5996 -d shop -c "grant select on reports.daily to app_read"
GRANT
```

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select count(*) from reports.daily" 2>&1 | head -2
ERROR:  permission denied for schema reports
LINE 1: select count(*) from reports.daily
```

The same refusal, naming the schema again. The grant on the table was accepted and recorded and is doing nothing, because a schema is an object with privileges of its own and reaching a table inside it requires one of them.

```console runnable
$ psql -w -p 5996 -d shop -c "select nspname, nspacl from pg_namespace where nspname in ('public', 'reports') order by 1"
 nspname |                            nspacl                             
---------+---------------------------------------------------------------
 public  | {pg_database_owner=UC/pg_database_owner,=U/pg_database_owner}
 reports | 
(2 rows)
```

Two readings. The `reports` schema has a null list, which by now means the owner has everything and nobody else has anything. The `public` schema has a list with two entries, and both are worth reading slowly.

The first is `pg_database_owner=UC/pg_database_owner`, which holds two privileges, U for USAGE and C for CREATE, and belongs to a role that is not really a role. `pg_database_owner` is a predefined role whose membership is implicit and is whoever owns the current database, which is how a schema in a template database can be owned by whoever ends up owning the copy.

The second is `=U/pg_database_owner`, and the empty space before the equals sign is the point. An entry with no grantee is the privilege granted to PUBLIC, which is the pseudo-role meaning every role in the cluster. So every role may use the `public` schema, and no role other than the database owner may create in it.

```console runnable
$ psql -w -p 5996 -d shop -c "grant usage on schema reports to app_read"
GRANT
```

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select count(*) from reports.daily"
 count 
-------
     1
(1 row)
```

USAGE on the schema plus SELECT on the table is what it takes, and both grants are now in place. That is the rule to carry away. Two privileges on two objects, and the failure of either produces a refusal that names the object the privilege was missing on, so the message tells you which of the two to grant.

```console runnable
$ psql -w -p 5996 -d shop -c "select nspacl from pg_namespace where nspname = 'reports'"
                 nspacl                  
-----------------------------------------
 {learner=UC/learner,app_read=U/learner}
(1 row)
```

A list on the schema, with the owner's two privileges written out and the single U for the role that was granted USAGE.

## All tables is a snapshot

There is a form of the grant that saves naming every table.

```console runnable
$ psql -w -p 5996 -d shop -c "grant select on all tables in schema reports to app_read"
GRANT
```

That took effect on the one table the schema holds. Now a second table is created in the same schema, after the grant.

```console runnable
$ psql -w -q -p 5996 -d shop -c "create table reports.weekly (week int, total numeric(10,2))"
```

```console runnable
$ psql -w -p 5996 -d shop -U analyst -c "select count(*) from reports.weekly" 2>&1 | head -2
ERROR:  permission denied for table weekly
```

```console runnable
$ psql -w -p 5996 -d shop -c "select relname, (relacl is null) as no_grants from pg_class where relname in ('daily', 'weekly') order by 1"
 relname | no_grants 
---------+-----------
 daily   | f
 weekly  | t
(2 rows)
```

The new table has a null list and the old one does not, which is what the words all tables actually mean. They mean every table that exists at this moment, and the server expands the statement into one grant per table and records nothing about the instruction itself. There is no rule left behind that applies to the next table, so the grant has to be run again after every migration that adds one, and a reporting role that silently stops seeing new tables is almost always this.

What you wanted instead is the default privileges statement, which does leave a rule behind, and that is the subject of the next lesson in this module.

## The public schema is not what it was

```console runnable
$ psql -w -p 5996 -d shop -U lead -c "create table mine (id int)" 2>&1 | head -2
ERROR:  permission denied for schema public
LINE 1: create table mine (id int)
```

A role that can log in, in a database it can connect to, cannot create a table. That has been the behaviour since PostgreSQL 15, and before that version the `public` schema granted CREATE to PUBLIC so that any role could create objects in any database it could reach. The list read a moment ago is the new default, with U for everybody and C for the database owner alone.

```console runnable
$ psql -w -p 5996 -d shop -c "grant create on schema public to lead"
GRANT
```

```console runnable
$ psql -w -p 5996 -d shop -U lead -c "create table mine (id int)"
CREATE TABLE
```

```console runnable
$ psql -w -p 5996 -d shop -c "select relname, pg_get_userbyid(relowner) as owner from pg_class where relname = 'mine'"
 relname | owner 
---------+-------
 mine    | lead
(1 row)
```

The owner of a table is whoever ran the statement that created it, not whoever owns the schema it was created in, which is the subject of the next lesson and is the reason that lesson exists.

```console runnable
$ psql -w -q -p 5996 -d shop -U lead -c "drop table mine"
```

```console runnable
$ psql -w -q -p 5996 -d shop -c "revoke create on schema public from lead"
```

## With grant option

Everything so far was granted by the owner. A grant can carry the right to grant it onward.

```console runnable
$ psql -w -p 5996 -d shop -c "grant select on orders to lead with grant option"
GRANT
```

```console runnable
$ psql -w -p 5996 -d shop -c "select relacl from pg_class where relname = 'orders'"
                                       relacl                                        
-------------------------------------------------------------------------------------
 {learner=arwdDxtm/learner,app_write=awd/learner,app_read=r/learner,lead=r*/learner}
(1 row)
```

The entry for `lead` is `r*/learner`, and the asterisk after the letter is the grant option. It is per privilege rather than per entry, so a role can hold five privileges with the option on one of them, and in that case only one of the five letters would have an asterisk.

```console runnable
$ psql -w -p 5996 -d shop -U lead -c "grant select on orders to app_write"
GRANT
```

The grant was made by `lead`, which owns nothing and was granted one privilege, and it succeeded.

```console runnable
$ psql -w -p 5996 -d shop -c "select grantee::regrole, grantor::regrole, is_grantable from pg_class, aclexplode(relacl) where relname = 'orders' and privilege_type = 'SELECT' order by 1"
  grantee  | grantor | is_grantable 
-----------+---------+--------------
 learner   | learner | f
 app_read  | learner | f
 app_write | lead    | f
 lead      | learner | t
(4 rows)
```

Four rows, and the third one is the new grant with `lead` in the grantor column. That column is why the grantor is recorded at all. The list is not a set of privileges, it is a set of grants, each one with a grantor, and the same privilege granted to the same role by two different grantors is two entries.

Now the interesting part, which is taking it back.

```console runnable
$ psql -w -p 5996 -d shop -c "revoke grant option for select on orders from lead" 2>&1 | head -3
ERROR:  dependent privileges exist
HINT:  Use CASCADE to revoke them too.
```

```console runnable
$ psql -w -p 5996 -d shop -c "revoke select on orders from lead" 2>&1 | head -3
ERROR:  dependent privileges exist
HINT:  Use CASCADE to revoke them too.
```

Both refused, with the same two lines. The first statement tried to remove only the option, leaving the privilege, and the second tried to remove the privilege altogether, and the server would not do either because a grant made by `lead` depends on the option `lead` was holding. If the option went away the dependent grant would be left with no grantor that has the right to have made it, and the server does not keep privileges whose justification has gone.

The hint names the answer.

```console runnable
$ psql -w -p 5996 -d shop -c "revoke select on orders from lead cascade"
REVOKE
```

```console runnable
$ psql -w -p 5996 -d shop -c "select relacl from pg_class where relname = 'orders'"
                               relacl                                
---------------------------------------------------------------------
 {learner=arwdDxtm/learner,app_write=awd/learner,app_read=r/learner}
(1 row)
```

Both entries are gone, the one that was revoked and the one that depended on it. That is what CASCADE means here and it is worth being careful with, because the dependent grant that disappears was made by somebody else and its disappearance is not reported. The list is the only place to look afterwards, and the count of entries before and after is the only evidence of how much the cascade took.

## The grantee that is everybody

The empty grantee in the `public` schema's list has a statement of its own.

```console runnable
$ psql -w -p 5996 -d shop -c "grant select on orders to public"
GRANT
```

```console runnable
$ psql -w -p 5996 -d shop -c "select relacl from pg_class where relname = 'orders'"
                                     relacl                                     
--------------------------------------------------------------------------------
 {learner=arwdDxtm/learner,app_write=awd/learner,app_read=r/learner,=r/learner}
(1 row)
```

```console runnable
$ psql -w -p 5996 -d shop -c "\dp orders"
                                 Access privileges
 Schema |  Name  | Type  |    Access privileges     | Column privileges | Policies 
--------+--------+-------+--------------------------+-------------------+----------
 public | orders | table | learner=arwdDxtm/learner+|                   | 
        |        |       | app_write=awd/learner   +|                   | 
        |        |       | app_read=r/learner      +|                   | 
        |        |       | =r/learner               |                   | 
(1 row)
```

The last entry is `=r/learner`, with nothing before the equals sign, and that is PUBLIC. It is not a role in `pg_authid` and the previous lesson's listing of twenty-one roles did not include it, because it is not a role at all but a word in the grammar that means every role. The grant was recorded as an entry with no grantee and the server treats a missing grantee as a match for everybody.

```console runnable
$ psql -w -p 5996 -d shop -U lead -c "select count(*) from orders"
 count 
-------
     3
(1 row)
```

The role that had every one of its privileges cascaded away two sections ago can read the table again, having been granted nothing. That is the thing to watch for. A privilege granted to PUBLIC is held by every role that exists and every role that will ever be created, and it does not appear in any per-role reading, so the question of what a role may do cannot be answered by looking at what was granted to that role.

```console runnable
$ psql -w -p 5996 -d shop -c "revoke select on orders from public"
REVOKE
```

## On a database, and on a function, and on a sequence

A table is not the only kind of object with a list, and the rest of them are worth seeing because the string is identical and the letters are not.

```console runnable
$ psql -w -p 5996 -d shop -c "select datname, datacl from pg_database where datname in ('shop', 'template1') order by 1"
  datname  |              datacl              
-----------+----------------------------------
 shop      | 
 template1 | {=c/learner,learner=CTc/learner}
(2 rows)
```

The database created for this lesson has a null list and `template1` has one, with the same empty grantee for PUBLIC holding a lower case c, which on a database is CONNECT. The other entry holds C for CREATE, meaning the right to create a schema, T for TEMPORARY, meaning the right to create temporary tables, and c again.

So a database has three privileges rather than eight, and the null list on the new database means the default applies, which includes CONNECT for PUBLIC. That is why every role in this lesson has been able to connect to shop without anything being granted.

```console runnable
$ psql -w -p 5996 -d shop -c "revoke connect on database shop from public"
REVOKE
```

```console runnable
$ psql -w -p 5996 -d shop -c "select datacl from pg_database where datname = 'shop'"
              datacl              
----------------------------------
 {=T/learner,learner=CTc/learner}
(1 row)
```

Now there is a list, because the server had to write one out in order to record the absence. The PUBLIC entry is still there and holds T, having lost its c, and the owner's entry is unchanged.

```console runnable
$ psql -w -p 5996 -d shop -U lead -c "select 1" 2>&1 | head -2
psql: error: connection to server on socket "/home/learner/lab/gr/.s.PGSQL.5996" failed: FATAL:  permission denied for database "shop"
DETAIL:  User does not have CONNECT privilege.
```

Two lines from psql, and the second is the DETAIL that the previous lesson had to read out of the server log. Here the server is willing to say which privilege was missing, because a connection refused for want of CONNECT tells an attacker only that the database exists, which they had to know in order to name it.

Revoking CONNECT from PUBLIC is the first thing to do on a database that is not meant to be readable by every role in the cluster, and it is routinely forgotten, because the default on a fresh database is that anybody may connect.

```console runnable
$ psql -w -p 5996 -d shop -c "grant connect on database shop to public"
GRANT
```

A function next.

```console runnable
$ psql -w -p 5996 -d shop -c "select proname, (proacl is null) as no_grants from pg_proc where proname = 'ping'"
 proname | no_grants 
---------+-----------
 ping    | t
(1 row)
```

```console runnable
$ psql -w -p 5996 -d shop -U lead -c "select ping()"
 ping 
------
    1
(1 row)
```

A null list and a role that may run it. That is the default for a function and it is the opposite of the default for a table, because a function is created with EXECUTE granted to PUBLIC. There is no entry anywhere saying so and the null is the whole of the record.

```console runnable
$ psql -w -p 5996 -d shop -c "revoke execute on function ping() from public"
REVOKE
```

```console runnable
$ psql -w -p 5996 -d shop -c "select proacl from pg_proc where proname = 'ping'"
       proacl        
---------------------
 {learner=X/learner}
(1 row)
```

The list exists now and holds one entry, the owner's, with X for EXECUTE, and the PUBLIC entry that was never written down is now absent in a way that counts.

```console runnable
$ psql -w -p 5996 -d shop -U lead -c "select ping()" 2>&1 | head -2
ERROR:  permission denied for function ping
```

That is the pattern for a function that must not be callable by everybody. The revoke from PUBLIC is not optional and not implied by anything, and a function created to do something privileged is callable by every role in the database until that statement runs.

```console runnable
$ psql -w -q -p 5996 -d shop -c "grant execute on function ping() to public"
```

And a sequence, which has three privileges of its own.

```console runnable
$ psql -w -p 5996 -d shop -c "grant usage, select on sequence order_ids to app_write"
GRANT
```

```console runnable
$ psql -w -p 5996 -d shop -c "select relacl from pg_class where relname = 'order_ids'"
                   relacl                   
--------------------------------------------
 {learner=rwU/learner,app_write=rU/learner}
(1 row)
```

The owner holds r for SELECT, w for UPDATE and U for USAGE, and the grantee holds the two that matter, because USAGE is what the next value function needs and SELECT is what reading the current value needs. A role that may insert into a table whose primary key has a default drawn from a sequence needs USAGE on that sequence as well, and forgetting it produces a refusal naming the sequence rather than the table.

## The one that arrived in version seventeen

```console runnable
$ psql -w -p 5996 -d shop -c "grant maintain on orders to app_write"
GRANT
```

```console runnable
$ psql -w -p 5996 -d shop -c "select privilege_type from pg_class, aclexplode(relacl) where relname = 'orders' and grantee::regrole::text = 'app_write' order by 1"
 privilege_type 
----------------
 DELETE
 INSERT
 MAINTAIN
 UPDATE
(4 rows)
```

MAINTAIN is the m that has been in the owner's eight letters all lesson, and it is new in PostgreSQL 17. It allows VACUUM, ANALYZE, REINDEX, CLUSTER, REFRESH MATERIALIZED VIEW and LOCK TABLE, which before that version could be done only by the owner or a superuser, so a maintenance job of the kind [[mvcc-and-vacuum]] is about needed one of those two. Now it can be a role holding one privilege, and the reason this matters for reading older documentation is that any list of eight privileges on a table is from before 17 and any list of seven is wrong.

## The two views that answer in words

The catalog columns are the truth but they are not a pleasant interface, and the SQL standard defines views over them.

```console runnable
$ psql -w -p 5996 -d shop -c "select grantee, privilege_type, is_grantable from information_schema.table_privileges where table_name = 'orders' and grantee <> 'learner' order by 1, 2"
  grantee  | privilege_type | is_grantable 
-----------+----------------+--------------
 app_read  | SELECT         | NO
 app_write | DELETE         | NO
 app_write | INSERT         | NO
 app_write | UPDATE         | NO
(4 rows)
```

One row per grant rather than one string, with the grant option as a word. Three rows for `app_write` where the catalog reading a moment ago had four, and the missing one is MAINTAIN, because the view is defined by the SQL standard and MAINTAIN is not a standard privilege. That is the cost of the standard view and it is worth knowing before using one of these to audit anything.

```console runnable
$ psql -w -p 5996 -d shop -c "select grantee, column_name, privilege_type from information_schema.column_privileges where table_name = 'orders' and grantee <> 'learner' order by 1, 2, 3"
  grantee  | column_name | privilege_type 
-----------+-------------+----------------
 app_read  | amount      | SELECT
 app_read  | cost_price  | SELECT
 app_read  | customer    | SELECT
 app_read  | id          | SELECT
 app_write | amount      | INSERT
 app_write | amount      | UPDATE
 app_write | cost_price  | INSERT
 app_write | cost_price  | UPDATE
 app_write | customer    | INSERT
 app_write | customer    | UPDATE
 app_write | id          | INSERT
 app_write | id          | UPDATE
(12 rows)
```

Twelve rows for a table that has had no column grants since the trap two sections ago. The view expands every table-level grant into one row per column, which is to say it reports the effective privilege on each column rather than how the grant was written. That is the right answer to the question can this role read this column and the wrong answer to the question was this granted per column, and `pg_attribute` is where to look for the second.

Finally, the psql command takes a pattern, so a whole schema at once is one line.

```console runnable
$ psql -w -p 5996 -d shop -c "\dp reports.*"
                                 Access privileges
 Schema  |  Name  | Type  |    Access privileges     | Column privileges | Policies 
---------+--------+-------+--------------------------+-------------------+----------
 reports | daily  | table | learner=arwdDxtm/learner+|                   | 
         |        |       | app_read=r/learner       |                   | 
 reports | weekly | table |                          |                   | 
(2 rows)
```

Both tables, with the one that was created after the all tables grant still holding nothing.

## The same job in MySQL

The grammar is nearly identical and the storage is the opposite. Postgres keeps the privileges on the object, so finding out what a role may do means visiting every object. MySQL keeps the privileges in tables in the `mysql` schema, one table per level, so finding out what an account may do means reading five tables and finding out who may touch a given table means reading the same five.

The account is `labapp` at localhost, created for this lesson with a password, and the table is `gr_orders` with the same four columns as the Postgres one.

```console runnable
$ mysql learner -e "show grants for labapp@localhost"
Grants for labapp@localhost
GRANT USAGE ON *.* TO `labapp`@`localhost`
```

That is an account with no privileges. USAGE on everything is not a privilege, it is MySQL's way of writing down that the account exists and may connect and may do nothing else, and it is what the listing shows for every account that has been granted nothing. The two names in backticks are the two halves of the account name the previous lesson was about, and every grant in this section applies to that pair rather than to the user part alone.

```console runnable
$ mysql learner -e "grant select (id, customer, amount) on learner.gr_orders to labapp@localhost"
```

```console runnable
$ mysql learner -e "show grants for labapp@localhost"
Grants for labapp@localhost
GRANT USAGE ON *.* TO `labapp`@`localhost`
GRANT SELECT (`amount`, `customer`, `id`) ON `learner`.`gr_orders` TO `labapp`@`localhost`
```

The column grant, which has the same spelling as the Postgres one with the column list after the privilege. The listing prints the columns in alphabetical order rather than table order, which is a rendering choice and not a reordering of anything stored.

```console runnable
$ mysql learner -e "select user, host, db, table_name, table_priv, column_priv from mysql.tables_priv where user = 'labapp'"
user	host	db	table_name	table_priv	column_priv
labapp	localhost	learner	gr_orders		Select
```

```console runnable
$ mysql learner -e "select column_name, column_priv from mysql.columns_priv where user = 'labapp' order by column_name"
column_name	column_priv
amount	Select
customer	Select
id	Select
```

Two tables and the division between them is the one Postgres makes between `pg_class` and `pg_attribute`. The table-level row has an empty privileges column and a column privileges column that names SELECT, which is MySQL recording that this account has no table-level privilege and does have at least one column-level one. The second table holds one row per column, exactly as `pg_attribute` did.

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u labapp -e "select id, customer, amount from learner.gr_orders order by id limit 2"
id	customer	amount
1	ana	9.99
2	bo	19.99
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u labapp -e "select cost_price from learner.gr_orders limit 1" 2>&1 | head -2
ERROR 1143 (42000) at line 1: SELECT command denied to user 'labapp'@'localhost' for column 'cost_price' in table 'gr_orders'
```

This is where MySQL is better than Postgres, and it is the only place in the lesson where that is true. The refusal names the column, the table, the account and the statement, where the Postgres refusal named the table alone. On a table with forty columns and a reporting account that was granted thirty-nine of them, this message saves an afternoon.

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u labapp -e "select count(*) from learner.gr_orders" 2>&1 | head -2
count(*)
3
```

And the same rule about a statement that names no column. The count succeeds for an account holding three column privileges, which is the same answer the Postgres cluster gave for the same reason.

```console runnable
$ mysql learner -e "grant select on learner.gr_orders to labapp@localhost"
```

```console runnable
$ mysql learner -e "show grants for labapp@localhost"
Grants for labapp@localhost
GRANT USAGE ON *.* TO `labapp`@`localhost`
GRANT SELECT, SELECT (`amount`, `customer`, `id`) ON `learner`.`gr_orders` TO `labapp`@`localhost`
```

Now both grants are in place, and the listing renders them as one line with SELECT twice, once bare for the table and once with a column list. That is two grants in two tables printed as one statement, and it is the clearest illustration in the lesson that what is listed is not what is stored.

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u labapp -e "select cost_price from learner.gr_orders limit 1"
cost_price
4.50
```

The fourth column is readable now, because the table-level privilege covers every column and the narrower grant is not a restriction on the wider one. A column grant only ever adds.

```console runnable
$ mysql learner -e "revoke select on learner.gr_orders from labapp@localhost"
```

```console runnable
$ mysql learner -e "show grants for labapp@localhost"
Grants for labapp@localhost
GRANT USAGE ON *.* TO `labapp`@`localhost`
```

```console runnable
$ mysql learner -e "select count(*) as column_rows_left from mysql.columns_priv where user = 'labapp'"
column_rows_left
0
```

The same trap as in Postgres, with the same outcome. The table-level revoke mentioned no column and the column rows are gone, so both engines treat a revoke on a table as reaching the columns of the table. Being the same in both is worth more than either behaviour on its own, because it means the rule can be remembered once.

```console runnable
$ mysql learner -e "grant select, insert on learner.* to labapp@localhost"
```

```console runnable
$ mysql learner -e "select user, host, db, select_priv, insert_priv, update_priv from mysql.db where user = 'labapp'"
user	host	db	select_priv	insert_priv	update_priv
labapp	localhost	learner	Y	Y	N
```

```console runnable
$ mysql learner -e "show grants for labapp@localhost"
Grants for labapp@localhost
GRANT USAGE ON *.* TO `labapp`@`localhost`
GRANT SELECT, INSERT ON `learner`.* TO `labapp`@`localhost`
```

A grant on everything in one database, which Postgres has no equivalent of. The row is in a third table, keyed by account and database, with one column per privilege holding Y or N, and that shape is why MySQL can answer what may this account do without visiting any object. It is also why the privileges available at each level are fixed at the number of columns the table has.

```console runnable
$ mysql learner -e "grant select on *.* to labapp@localhost"
```

```console runnable
$ mysql learner -e "select user, host, select_priv, insert_priv, grant_priv from mysql.user where user = 'labapp'"
user	host	select_priv	insert_priv	grant_priv
labapp	localhost	Y	N	N
```

```console runnable
$ mysql learner -e "show grants for labapp@localhost"
Grants for labapp@localhost
GRANT SELECT ON *.* TO `labapp`@`localhost`
GRANT SELECT, INSERT ON `learner`.* TO `labapp`@`localhost`
```

A fourth table, the account table from the previous lesson, which holds the global privileges in exactly the same shape. And the listing has changed in a way worth noticing. The USAGE line is gone, replaced by a line granting SELECT on everything, because USAGE was only ever the rendering of an account with no global privileges and once there is one it is printed instead.

```console runnable
$ mysql learner -e "grant select on learner.gr_orders to labapp@localhost with grant option"
```

```console runnable
$ mysql learner -e "select table_priv, grantor from mysql.tables_priv where user = 'labapp'"
table_priv	grantor
Select,Grant	learner@localhost
```

The grant option, which MySQL stores as another word in the same privileges column rather than as an asterisk against one privilege, and that is a real difference rather than a spelling one. In Postgres the option is per privilege, so a role can hold five privileges and be able to pass on one. In MySQL the Grant word sits beside the others in the list for that account and table, so it applies to all of them, and there is no way to say that this account may pass on its SELECT and not its UPDATE.

The grantor is recorded here too, as a whole account name rather than a role name, and MySQL has no equivalent of the dependency refusal the Postgres cascade section produced. A revoke that leaves a grant somebody else made is allowed.

```console runnable
$ mysql learner -e "select grantee, privilege_type, is_grantable from information_schema.table_privileges where table_name = 'gr_orders'"
grantee	privilege_type	is_grantable
'labapp'@'localhost'	SELECT	YES
```

The standard view, with the same two columns, reporting the grantee as a quoted account name because that is what a grantee is here.

```console runnable
$ mysql learner -e "revoke all privileges, grant option from labapp@localhost"
```

```console runnable
$ mysql learner -e "show grants for labapp@localhost"
Grants for labapp@localhost
GRANT USAGE ON *.* TO `labapp`@`localhost`
```

```console runnable
$ mysql learner -e "select count(*) as rows_left from mysql.tables_priv where user = 'labapp'"
rows_left
0
```

One statement to put an account back to nothing, which Postgres has no equivalent of for the reason the whole section started with. There is no such statement in Postgres because there is nowhere to run it, and the nearest thing is the DROP OWNED BY from the previous lesson, which visits every object in one database and has to be repeated for each database in the cluster.

```console runnable
$ mysql learner -e "drop user labapp@localhost"
```

```console runnable
$ mysql learner -e "drop table gr_orders"
```

## And in SQLite

There is no account, there is no grant and there is no privilege, which the previous lesson established and which leaves this lesson with nothing to measure of the kind it has been measuring. What there is instead is worth knowing, because the questions do not go away.

```console runnable
$ cd lite
```

```console runnable
$ sqlite3 shop.db "select count(*) from orders;"
3
```

```console runnable
$ sqlite3 "file:shop.db?mode=ro" "select count(*) from orders;"
3
```

The second reading opened the same file through a URI with a mode on it, and the connection is read only. That is the closest thing to a privilege in the library and it is a property of the connection rather than of the file or of anybody holding anything.

```console runnable
$ sqlite3 "file:shop.db?mode=ro" "insert into orders values (4, 39.99);" 2>&1 | head -2
Error: stepping, attempt to write a readonly database (8)
```

```console runnable
$ sqlite3 shop.db "pragma query_only = 1; insert into orders values (4, 39.99);" 2>&1 | head -2
Error: stepping, attempt to write a readonly database (8)
```

Two ways of saying the same thing, with the same message and the same code. The first was decided when the database was opened and cannot be undone by the connection that chose it. The second is a pragma, so a program that opens a database normally can put itself into a read-only state for a while, which is what an embedding application does when it wants to run a report and be sure the report cannot write.

Neither of them is a privilege, because both are chosen by the code doing the reading. There is nobody to grant anything to and nobody to enforce anything against, and a program that can open the file can open it writable instead by passing a different string.

```console runnable
$ sqlite3 shop.db "create view cheap_orders as select id from orders where amount < 20; select count(*) from cheap_orders;"
2
```

A view, of the kind [[views]] is about, which is the one piece of the column-privilege machinery that does survive into SQLite. If a program must see three of four columns, a view over those three is the structure that expresses it, and the difference from a column grant is that nothing stops the program reading the table instead. The boundary is the file, as the previous lesson concluded, and inside the file there are no boundaries at all.

```console runnable
$ cd ..
```

## What to remember

A privilege is stored on the object, not on the role, so the question of what a role may do has no single place to look and the question of who may touch this table has one.

The access control list is one string per object with one entry per grant, and each entry is grantee, equals sign, letters, slash, grantor.

The eight letters on a table are a for INSERT, r for SELECT, w for UPDATE, d for DELETE, D for TRUNCATE, x for REFERENCES, t for TRIGGER and m for MAINTAIN, and r for select is the one that catches everybody.

A null access control list is not the absence of privileges, it is the absence of grants, and what the default then allows differs per object kind.

ALL PRIVILEGES is expanded at grant time into the privileges that exist at that moment and is not recorded as an intention.

A column grant lives in pg_attribute and leaves the table's own list untouched, and a role holding only column grants can still count the rows of the table.

Revoking a privilege on a table also revokes it on every column of that table, in Postgres and in MySQL both, and there is no way to spell a revoke that does not.

A grant on a table in a schema does nothing until USAGE on that schema is granted as well, and the refusal names which of the two was missing.

GRANT on ALL TABLES IN SCHEMA is a snapshot of the tables that exist, so a table created afterwards has nothing.

Since PostgreSQL 15 the public schema grants only USAGE to PUBLIC, so a role that can log in cannot create a table there without being granted CREATE.

WITH GRANT OPTION is per privilege and is marked with an asterisk after the letter, and a revoke that would orphan a grant made under it is refused until CASCADE is given.

PUBLIC is an entry with an empty grantee and is held by every role that exists or ever will, so it will never show up in a reading of what was granted to one role.

CONNECT on a new database is granted to PUBLIC by default and EXECUTE on a new function is too, and both are the revoke that gets forgotten.

MySQL stores privileges in five tables keyed by account rather than on the objects, which is why it can revoke everything in one statement and why its grant option cannot be per privilege.

SQLite has nothing of any of this, and a read-only connection or a pragma or a view is a choice the reading program makes rather than a limit imposed on it.

```quiz
id: gr-q1
question: Where does Postgres store the privileges a role holds on a table
options:
  - text: In the relacl column of the table's own row in pg_class, as one string with one entry per grant
    correct: true
    explain: The privilege is a property of the object, which is why the lesson read five different catalogs for five kinds of object and why there is no single place that answers what one role may do.
  - text: In pg_authid, beside the role's eight attributes
    why: The twelve columns of pg_authid say nothing about any object. A role with every attribute off can still hold privileges everywhere.
  - text: In pg_auth_members, one row per privilege
    why: That catalog holds memberships, which are roles granted to roles. A privilege on a table is not a membership.
  - text: In information_schema.table_privileges, which is the stored table the catalog views read
    why: That is a view, and the lesson found it missing the MAINTAIN privilege because it is defined by the SQL standard. The catalog column is the truth.
```

```quiz
id: gr-q2
question: In the entry app_read=r/learner, which part is the grantor
options:
  - text: The part after the slash, so learner granted it
    correct: true
    explain: Every entry is grantee, equals sign, letters, slash, grantor. The grantor is recorded because a revoke has to know which grants it may undo, which is what made the cascade section possible.
  - text: The part before the equals sign, so app_read granted it
    why: That is the grantee, the role the privileges belong to. An empty space there means PUBLIC.
  - text: The letter r, which is short for the role that granted it
    why: The letters are the privileges. Lower case r is SELECT, which is read rather than anything to do with a role.
  - text: There is no grantor in the string and it is recorded in pg_shdepend
    why: The grantor is in the string, after the slash, and the lesson read it out of the list with aclexplode as its own column.
```

```quiz
id: gr-q3
question: Which letter in an access control list means SELECT
options:
  - text: Lower case r, for read
    correct: true
    explain: And a is INSERT for append, w is UPDATE for write, d is DELETE, upper case D is TRUNCATE, x is REFERENCES, t is TRIGGER and m is MAINTAIN. The r is the one that catches everybody.
  - text: Lower case s
    why: There is no s in the list at all. The eight letters on a table are a, r, w, d, D, x, t and m.
  - text: Upper case S
    why: The only upper case letters on a table are D for TRUNCATE and, on other object kinds, C for CREATE, T for TEMPORARY, U for USAGE and X for EXECUTE.
  - text: Lower case a, since SELECT is the first privilege alphabetically
    why: Lower case a is INSERT, for append. The letters are not alphabetical and are not in statement order.
```

```quiz
id: gr-q4
question: A table's relacl reads null. What does that tell you
options:
  - text: Nothing has been granted on it, so the owner has everything and nobody else has anything
    correct: true
    explain: A null is the absence of grants rather than the absence of privileges, and the owner's eight privileges are not written down until the server has to write the list out in order to record something else.
  - text: Nobody at all may touch the table, including its owner
    why: The owner always holds all eight. The first grant in the lesson made the owner's entry appear in the string without granting the owner anything.
  - text: Everybody may do everything, since there is no list restricting them
    why: The reverse. With no grants, a role that is not the owner is refused, which is the first refusal the lesson measured.
  - text: The table is new and the list will be filled in by the next checkpoint
    why: The list is not lazily written. It is null until a grant or revoke gives the server something to record, and that may be never.
```

```quiz
id: gr-q5
question: A role holds SELECT on three columns of a table and SELECT on the table. You revoke SELECT on the table. What happens to the three column grants
options:
  - text: They are removed as well, because revoking a privilege on a table also revokes it on every column of the table
    correct: true
    explain: The count of rows in pg_attribute went from three to zero and the role could no longer count the rows. MySQL does the same thing, which is why the rule is worth remembering once.
  - text: They survive, since the revoke named no column
    why: The lesson measured this and they did not. There is no way to spell a revoke that takes the table-level privilege and leaves the column-level ones.
  - text: The revoke is refused because dependent privileges exist
    why: That refusal belongs to the grant option, where a grant made by somebody else depends on the one being revoked. A column grant is not a dependent grant.
  - text: They survive in pg_attribute but stop being effective
    why: The rows were gone. A reading of pg_attribute afterwards counted zero.
```

```quiz
id: gr-q6
question: A role has SELECT on three of the four columns of a table and nothing at table level. What does select count from that table with a star do
options:
  - text: It succeeds, because a statement that names no column needs SELECT on at least one column of the table and the role has three
    correct: true
    explain: Both engines did this. If the number of rows is itself the secret then column privileges are the wrong tool, and the lesson on row-level security later in this module is the right one.
  - text: It is refused, because the star expands to every column and one of them was not granted
    why: That is what a select with a star does, and the lesson measured both. A count with a star names no column at all, which is a different rule.
  - text: It succeeds and returns only the rows where the ungranted column is null
    why: Column privileges never filter rows. They decide whether a column may be named.
  - text: It is refused, because any count needs the MAINTAIN privilege
    why: MAINTAIN is for VACUUM, ANALYZE, REINDEX, CLUSTER, REFRESH MATERIALIZED VIEW and LOCK TABLE, and arrived in PostgreSQL 17. It has nothing to do with reading.
```

```quiz
id: gr-q7
question: You grant SELECT on a table in a schema called reports and the role is still refused. Why
options:
  - text: Reaching an object inside a schema needs USAGE on the schema, which is a privilege on a different object
    correct: true
    explain: The refusal named the schema rather than the table both times, which is how the message tells you which of the two grants is missing. The pair is USAGE on the schema plus the privilege on the object.
  - text: The grant does not take effect until the role reconnects
    why: Privileges are checked per statement. The same session would see the new grant on its next statement.
  - text: A grant on a table in a schema other than public has to name the schema in the grantee
    why: The grantee is a role. The statement did name the schema as part of the object and was accepted and recorded.
  - text: The role needs CREATE on the schema, since reading a table creates a temporary one
    why: CREATE on a schema is the right to create objects in it, and reading needs USAGE. The lesson granted USAGE alone and the read worked.
```

```quiz
id: gr-q8
question: A role was granted SELECT WITH GRANT OPTION and used it to grant SELECT to somebody else. What does a plain revoke of its SELECT do
options:
  - text: It is refused, with an error saying dependent privileges exist and a hint naming CASCADE
    correct: true
    explain: The grant made under the option depends on the option, and the server will not leave a privilege whose justification is gone. CASCADE removes both, and the disappearance of the dependent grant is not reported.
  - text: It succeeds and the dependent grant is left in place with the original owner as its grantor
    why: The server does not rewrite somebody else's grant. It refuses until it is told to cascade.
  - text: It succeeds and silently removes the dependent grant
    why: That is what adding CASCADE does. Without it the statement is an error and nothing changes.
  - text: It removes only the asterisk, leaving the privilege
    why: That is what revoking the grant option for a privilege tries to do, and the lesson measured it being refused for exactly the same reason.
```

```quiz
id: gr-q9
question: What is the practical consequence of MySQL keeping privileges in tables keyed by account rather than on the objects
options:
  - text: One statement can take every privilege away from an account, and the grant option cannot be per privilege
    correct: true
    explain: Revoking all privileges and the grant option emptied every grant table for that account in one statement, where the nearest Postgres equivalent visits every object in one database and has to be repeated per database.
  - text: MySQL cannot grant privileges on a single column
    why: It can, and the row lands in a table of column privileges. Its refusal even names the column, which the Postgres one does not.
  - text: A MySQL privilege applies to the user part of the account name rather than to the user and host pair
    why: Every grant in the lesson applied to the pair, which is the previous lesson's point about an account being a user and a host together.
  - text: MySQL has no equivalent of PUBLIC because there is nowhere to store it
    why: Storage is not what makes that true. USAGE on everything is how MySQL writes down an account with no privileges, and it is not a grant to everybody.
```

```task
id: gr-acl
title: Three entries and one string
folder: /home/learner/lab/gr-acl
timeout: 300
setup: |
  d=/home/learner/lab/gr-acl
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6010 with a table called orders in it, grant a read role SELECT and a write role the three writing privileges, and read the access control list out of the catalog. Write four files:

  1. `acl.txt` -- the whole relacl string of the table after both grants
  2. `letters.txt` -- the privilege names the write role holds, one per line, in name order
  3. `denied.txt` -- the part of the refusal a login role with no grants gets that names the table
  4. `back.txt` -- the relacl string after revoking all privileges from the write role
hints:
  - 'The column is an array of aclitem, so cast it to text before selecting it if you want one line out of psql.'
  - 'The function that takes the list apart is aclexplode, and it is used by selecting from pg_class and the function together.'
  - 'The grantee comes back as an oid, so cast it to regrole and then to text to compare it with a role name.'
  - 'A role with nothing granted to it anywhere still has to be able to log in and connect before it can be refused the table.'
solution: |
  cd /home/learner/lab/gr-acl
  rm -f acl.txt letters.txt denied.txt back.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6010" "unix_socket_directories = '/home/learner/lab/gr-acl'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/gr-acl
  timeout 90 sh -c 'until psql -w -p 6010 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6010 -d postgres -c "create table orders (id int primary key, customer text, amount numeric(10,2))"
  psql -w -q -p 6010 -d postgres -c "insert into orders values (1, 'ana', 9.99), (2, 'bo', 19.99), (3, 'cy', 29.99)"
  psql -w -q -p 6010 -d postgres -c "create role app_read"
  psql -w -q -p 6010 -d postgres -c "create role app_write"
  psql -w -q -p 6010 -d postgres -c "create role analyst login"
  psql -w -q -p 6010 -d postgres -c "grant select on orders to app_read"
  psql -w -q -p 6010 -d postgres -c "grant insert, update, delete on orders to app_write"
  psql -w -q -A -t -p 6010 -d postgres -c "select relacl::text from pg_class where relname = 'orders'" > acl.txt
  psql -w -q -A -t -p 6010 -d postgres -c "select privilege_type from pg_class, aclexplode(relacl) where relname = 'orders' and grantee::regrole::text = 'app_write' order by 1" > letters.txt
  psql -w -p 6010 -d postgres -U analyst -c "select count(*) from orders" 2>&1 | grep -o 'permission denied for table orders' > denied.txt
  psql -w -q -p 6010 -d postgres -c "revoke all privileges on orders from app_write"
  psql -w -q -A -t -p 6010 -d postgres -c "select relacl::text from pg_class where relname = 'orders'" > back.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "the owner and two grantees"
    run: cd /home/learner/lab/gr-acl && test -s acl.txt && cat acl.txt
    expect: |
      {learner=arwdDxtm/learner,app_read=r/learner,app_write=awd/learner}
  - name: "three letters in long form"
    run: cd /home/learner/lab/gr-acl && test -s letters.txt && cat letters.txt
    expect: |
      DELETE
      INSERT
      UPDATE
  - name: "what a role with nothing is told"
    run: cd /home/learner/lab/gr-acl && test -s denied.txt && cat denied.txt
    expect: |
      permission denied for table orders
  - name: "the entry is gone rather than empty"
    run: cd /home/learner/lab/gr-acl && test -s back.txt && cat back.txt
    expect: |
      {learner=arwdDxtm/learner,app_read=r/learner}
```

```task
id: gr-columns
title: Three columns and the revoke that took them
folder: /home/learner/lab/gr-columns
timeout: 300
setup: |
  d=/home/learner/lab/gr-columns
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6011 with a table of four columns, grant SELECT on three of them to a role a login role is a member of, and then show what a table-level revoke does to those three grants. Write four files:

  1. `cols.txt` -- one line per granted column, the column name and its access control list separated by a space, in column order
  2. `allowed.txt` -- the row count the login role gets from a count with a star, holding only the three column grants
  3. `refused.txt` -- the part of the refusal naming the table that it gets for the fourth column
  4. `gone.txt` -- the number of column grants left after granting the table-level SELECT and then revoking it
hints:
  - 'Column privileges are in pg_attribute, found by attrelid cast from the table name, and only the granted columns have a list.'
  - 'Concatenating the list onto the column name needs a cast to text, because the column is an array of aclitem.'
  - 'A count with a star needs SELECT on at least one column of the table rather than on the table itself.'
  - 'Grant the table-level privilege and revoke it again in two statements, then count the rows in pg_attribute that still have a list.'
solution: |
  cd /home/learner/lab/gr-columns
  rm -f cols.txt allowed.txt refused.txt gone.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6011" "unix_socket_directories = '/home/learner/lab/gr-columns'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/gr-columns
  timeout 90 sh -c 'until psql -w -p 6011 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6011 -d postgres -c "create table orders (id int primary key, customer text, amount numeric(10,2), cost_price numeric(10,2))"
  psql -w -q -p 6011 -d postgres -c "insert into orders values (1, 'ana', 9.99, 4.50), (2, 'bo', 19.99, 9.00), (3, 'cy', 29.99, 14.00)"
  psql -w -q -p 6011 -d postgres -c "create role app_read"
  psql -w -q -p 6011 -d postgres -c "create role analyst login"
  psql -w -q -p 6011 -d postgres -c "grant app_read to analyst"
  psql -w -q -p 6011 -d postgres -c "grant select (id, customer, amount) on orders to app_read"
  psql -w -q -A -t -p 6011 -d postgres -c "select attname || ' ' || attacl::text from pg_attribute where attrelid = 'orders'::regclass and attacl is not null order by attnum" > cols.txt
  psql -w -q -A -t -p 6011 -d postgres -U analyst -c "select count(*) from orders" > allowed.txt
  psql -w -p 6011 -d postgres -U analyst -c "select cost_price from orders limit 1" 2>&1 | grep -o 'permission denied for table orders' > refused.txt
  psql -w -q -p 6011 -d postgres -c "grant select on orders to app_read"
  psql -w -q -p 6011 -d postgres -c "revoke select on orders from app_read"
  psql -w -q -A -t -p 6011 -d postgres -c "select count(*) from pg_attribute where attrelid = 'orders'::regclass and attacl is not null" > gone.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "one list per column"
    run: cd /home/learner/lab/gr-columns && test -s cols.txt && cat cols.txt
    expect: |
      id {app_read=r/learner}
      customer {app_read=r/learner}
      amount {app_read=r/learner}
  - name: "a count that names no column"
    run: cd /home/learner/lab/gr-columns && test -s allowed.txt && cat allowed.txt
    expect: |
      3
  - name: "the one that was not granted"
    run: cd /home/learner/lab/gr-columns && test -s refused.txt && cat refused.txt
    expect: |
      permission denied for table orders
  - name: "what the table-level revoke took with it"
    run: cd /home/learner/lab/gr-columns && test -s gone.txt && cat gone.txt
    expect: |
      0
```

```task
id: gr-chain
title: A grant passed on and a refusal that names the column
folder: /home/learner/lab/gr-chain
timeout: 300
setup: |
  d=/home/learner/lab/gr-chain
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6012, grant SELECT to one role with the grant option and have that role grant it onward, then take it back. Finish on the course MySQL server, where the same column grant produces a better refusal. Write four files:

  1. `chain.txt` -- one line per SELECT grant on the table, the grantee and the grantor separated by a space, in line order
  2. `refused.txt` -- the part of the error a plain revoke of that role's SELECT produces
  3. `cleared.txt` -- the relacl string after revoking it with CASCADE
  4. `mysqlcol.txt` -- the part of the MySQL refusal that names the column and the table, for an account granted three of four columns
hints:
  - 'The role that passes the grant on has to be able to log in and does not need to own anything.'
  - 'Ordering the concatenated grantee and grantor by the first column sorts the lines by grantee name under the C collation.'
  - 'The two words to grep for in the error are about privileges that depend on the one being revoked.'
  - 'A MySQL account named with localhost can be reached over 127.0.0.1 on this server, and the password goes in the environment rather than on the command line.'
solution: |
  cd /home/learner/lab/gr-chain
  rm -f chain.txt refused.txt cleared.txt mysqlcol.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6012" "unix_socket_directories = '/home/learner/lab/gr-chain'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/gr-chain
  timeout 90 sh -c 'until psql -w -p 6012 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6012 -d postgres -c "create table orders (id int primary key, customer text, amount numeric(10,2))"
  psql -w -q -p 6012 -d postgres -c "insert into orders values (1, 'ana', 9.99), (2, 'bo', 19.99), (3, 'cy', 29.99)"
  psql -w -q -p 6012 -d postgres -c "create role app_read"
  psql -w -q -p 6012 -d postgres -c "create role app_write"
  psql -w -q -p 6012 -d postgres -c "create role lead login"
  psql -w -q -p 6012 -d postgres -c "grant select on orders to app_read"
  psql -w -q -p 6012 -d postgres -c "grant select on orders to lead with grant option"
  psql -w -q -p 6012 -d postgres -U lead -c "grant select on orders to app_write"
  psql -w -q -A -t -p 6012 -d postgres -c "select grantee::regrole::text || ' ' || grantor::regrole::text from pg_class, aclexplode(relacl) where relname = 'orders' and privilege_type = 'SELECT' order by 1" > chain.txt
  psql -w -p 6012 -d postgres -c "revoke select on orders from lead" 2>&1 | grep -o 'dependent privileges exist' > refused.txt
  psql -w -q -p 6012 -d postgres -c "revoke select on orders from lead cascade"
  psql -w -q -A -t -p 6012 -d postgres -c "select relacl::text from pg_class where relname = 'orders'" > cleared.txt
  mysql learner -e "drop user if exists grchain@localhost"
  mysql learner -e "drop table if exists grchain_orders"
  mysql learner -e "create table grchain_orders (id int primary key, customer varchar(20), amount decimal(10,2), cost_price decimal(10,2))"
  mysql learner -e "insert into grchain_orders values (1, 'ana', 9.99, 4.50)"
  mysql learner -e "create user grchain@localhost identified by 'labpass'"
  mysql learner -e "grant select (id, customer, amount) on learner.grchain_orders to grchain@localhost"
  MYSQL_PWD=labpass mysql -h 127.0.0.1 -u grchain -e "select cost_price from learner.grchain_orders limit 1" 2>&1 | grep -o "for column 'cost_price' in table 'grchain_orders'" > mysqlcol.txt
  mysql learner -e "drop user grchain@localhost"
  mysql learner -e "drop table grchain_orders"
  pg_ctl -D p -m fast stop
checks:
  - name: "who granted what to whom"
    run: cd /home/learner/lab/gr-chain && test -s chain.txt && cat chain.txt
    expect: |
      app_read learner
      app_write lead
      lead learner
      learner learner
  - name: "the revoke that would orphan a grant"
    run: cd /home/learner/lab/gr-chain && test -s refused.txt && cat refused.txt
    expect: |
      dependent privileges exist
  - name: "both entries gone"
    run: cd /home/learner/lab/gr-chain && test -s cleared.txt && cat cleared.txt
    expect: |
      {learner=arwdDxtm/learner,app_read=r/learner}
  - name: "the engine that names the column"
    run: cd /home/learner/lab/gr-chain && test -s mysqlcol.txt && cat mysqlcol.txt
    expect: |
      for column 'cost_price' in table 'grchain_orders'
```
