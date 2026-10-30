---
id: filtering-a-subscription
title: "Filtering a subscription"
summary: "Publish part of a table instead of all of it, with a WHERE clause for the rows and a column list for the columns, and meet everything the two of them then forbid."
minutes: 60
objectives:
  - "Add a row filter to a publication, read it out of two catalogs, and watch the initial copy honour it"
  - "Name the expressions a filter may not contain and the DETAIL line each refusal gives"
  - "Explain why a filter column must be in the replica identity, and what an update across the filter turns into"
  - "Publish some of the columns, and meet the four things a column list then makes impossible"
  - "Change a filter under a running subscription, and say which rows that will never fix"
---

The lesson before this one published whole tables. A publication named a table, a subscription named the publication, and every row and every column of that table crossed to the other server.

This lesson publishes part of a table. There are two mechanisms and they are independent: a WHERE clause attached to a table in a publication decides which rows are sent, and a column list attached to a table in a publication decides which columns are sent. You can use either, both, or neither, and you set both in the same place, which is the publication.

Both are evaluated on the publisher, before anything is written to the network. That is worth saying plainly, because the other engine in this lesson does it the other way round: a MySQL replica receives every change the source has and throws away the ones its own filters reject. Postgres never sends them. The Postgres way costs the publisher some decoding work and saves the bandwidth; the MySQL way costs the bandwidth and lets each replica decide for itself.

And both of them change what you are allowed to do on the publisher. A filter or a list that does not cover the column a row is identified by will make UPDATE and DELETE fail on a table that worked perfectly a minute earlier, in an error that names neither the publication nor the subscriber. That rule, and the two different DETAIL lines it produces, is the part of this lesson to remember.

The lab is the same shape as the last one: two servers under /home/learner/lab/fs, a publisher on port 5911 and a subscriber on 5912, each with its own socket. The publisher holds 2000 orders whose amounts run from 0.00 to 225.00 in steps of 25, so that half of them are over 100 and a filter means something, and a small audit table with no primary key. Later, two MySQL servers on 3307 and 3308 filter on the receiving side, and two SQLite files show what a row filter and a column list look like when the whole of replication is three triggers and a text file.

## A publication that carries some of the rows

Ten of the two thousand orders have an id over 1990.

```console runnable
$ psql -p 5911 -Xw -c "select count(*) as total, count(*) filter (where id > 1990) as matching from orders"
 total | matching 
-------+----------
  2000 |       10
(1 row)
```

A filter is a WHERE clause written after the table name in the publication. The parentheses are part of the syntax rather than a matter of taste, and the expression is checked when the publication is created.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_top for table orders where (id > 1990)"
CREATE PUBLICATION
```

The view to read it back from is pg_publication_tables, which has one row per published table and expands everything the publication decided about that table.

```console runnable
$ psql -p 5911 -Xw -c "select pubname, schemaname, tablename, attnames, rowfilter from pg_publication_tables where pubname = 'pub_top'"
 pubname | schemaname | tablename |    attnames     |  rowfilter  
---------+------------+-----------+-----------------+-------------
 pub_top | public     | orders    | {id,amount,pad} | (id > 1990)
(1 row)
```

Two columns there are the whole subject of this lesson. attnames is the list of columns that will be sent, which here is every column the table has because no column list was given. rowfilter is the filter, printed back as the server stores it rather than as you typed it: the integer constant has been resolved and the expression has been parenthesised by the parser.

Underneath that view is pg_publication_rel, one row per table in a publication, and it holds the two things in their raw form. prqual is a stored expression tree, which is why it has to be read through pg_get_expr with the table it belongs to, and prattrs is the column list, which is null when there is not one.

```console runnable
$ psql -p 5911 -Xw -c "select prrelid::regclass as tbl, pg_get_expr(prqual, prrelid) as filter, prattrs is null as no_column_list from pg_publication_rel"
  tbl   |   filter    | no_column_list 
--------+-------------+----------------
 orders | (id > 1990) | t
(1 row)
```

Before creating the subscription, turn on statement logging on the publisher. The reload is a line in the log rather than an instant effect, so wait for it.

```console runnable
$ psql -p 5911 -Xw -c "alter system set log_statement = 'all'" -c "select pg_reload_conf()"
ALTER SYSTEM
 pg_reload_conf 
----------------
 t
(1 row)
```

```console runnable
$ timeout 30 sh -c 'until grep -q "received SIGHUP" p1/pg.log; do sleep 1; done'; echo "exit $?"
exit 0
```

Now the subscription, which is the same statement as in the last lesson. Nothing on this side mentions the filter, and nothing on this side can see it.

```console runnable
$ psql -p 5912 -Xw -c "create subscription sub_top connection 'host=/home/learner/lab/fs port=5911 dbname=shop user=learner' publication pub_top"
NOTICE:  created replication slot "sub_top" on publisher
CREATE SUBSCRIPTION
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select srsubstate from pg_subscription_rel")" = "r" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

Ten rows arrived rather than two thousand, and the lowest id is 1991.

```console runnable
$ psql -p 5912 -Xw -c "select count(*) as copied, min(id) as lowest, max(id) as highest from orders"
 copied | lowest | highest 
--------+--------+---------
     10 |   1991 |    2000
(1 row)
```

That is the point of turning the logging on. The initial copy is not a special kind of copy that gets filtered afterwards.

```console runnable
$ grep -m1 "statement: COPY (" p1/pg.log
LOG:  statement: COPY (SELECT id, amount, pad FROM ONLY public.orders WHERE (id > 1990)) TO STDOUT
```

It is a SELECT with the filter in its WHERE clause and the published columns in its select list, run over the replication connection and streamed straight into the subscriber's table. Everything in this lesson is visible in that one line: the column list becomes the select list, the row filter becomes the WHERE clause, and ONLY means the copy does not descend into child tables of a partitioned or inherited table.

```console runnable
$ psql -p 5911 -Xw -c "alter system reset log_statement" -c "select pg_reload_conf()"
ALTER SYSTEM
 pg_reload_conf 
----------------
 t
(1 row)
```

A row inserted above the line arrives like any other insert.

```console runnable
$ psql -p 5911 -Xw -c "insert into orders (id, amount, pad) values (2001, 40.00, 'above the line')"
INSERT 0 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select count(*) from orders where id = 2001")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

A row below it does not, and neither does a delete of a row below it. Both statements succeed on the publisher and nothing crosses.

```console runnable
$ psql -p 5911 -Xw -c "delete from orders where id = 500" -c "insert into orders (id, amount, pad) values (500, 40.00, 'below the line')"
DELETE 1
INSERT 0 1
```

```console runnable
$ sleep 4; psql -p 5912 -Xw -c "select count(*) as id_500_here from orders where id = 500"
 id_500_here 
-------------
           0
(1 row)
```

An update to a row above the line arrives as an update.

```console runnable
$ psql -p 5911 -Xw -c "update orders set pad = 'changed up there' where id = 1995"
UPDATE 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select pad from orders where id = 1995")" = "changed up there" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

So does a delete.

```console runnable
$ psql -p 5911 -Xw -c "delete from orders where id = 1995"
DELETE 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select count(*) from orders where id = 1995")" = "0" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

Which leaves ten rows here: the ten that were copied, plus the one inserted above the line, minus the one deleted.

```console runnable
$ psql -p 5912 -Xw -c "select count(*) as rows_here from orders"
 rows_here 
-----------
        10
(1 row)
```

That update and that delete both worked, and the next two sections are about why that was not a given.

## What a filter is allowed to say

A filter is evaluated by a walsender decoding the log, which is the machinery [[logical-decoding]] takes apart on its own, inside a process that has no transaction of the user's, no snapshot of the user's, and no business running arbitrary code. So the expression is restricted, and the restriction is checked when the publication is created rather than when a row is published.

A volatile function is refused.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_vol for table orders where (random() < 0.5)"
ERROR:  invalid publication WHERE expression
LINE 1: ...reate publication pub_vol for table orders where (random() <...
                                                             ^
DETAIL:  User-defined or built-in mutable functions are not allowed.
```

So is a stable one. version() changes between restarts rather than between rows, but the rule does not care about the difference.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_ver for table orders where (pad = version())"
ERROR:  invalid publication WHERE expression
LINE 1: ...publication pub_ver for table orders where (pad = version())
                                                             ^
DETAIL:  User-defined or built-in mutable functions are not allowed.
```

So is a function you wrote yourself, even one you declared immutable.

```console runnable
$ psql -p 5911 -Xw -c "create function keep(t text) returns boolean as 'select true' language sql immutable"
CREATE FUNCTION
```

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_udf for table orders where (keep(pad))"
ERROR:  invalid publication WHERE expression
LINE 1: ...reate publication pub_udf for table orders where (keep(pad))
                                                             ^
DETAIL:  User-defined or built-in mutable functions are not allowed.
```

The wording of that DETAIL line is worth reading twice, because keep() is immutable and the message says mutable. The rule is that a user-defined function is not allowed at all; the message is written as though the two halves of it were one condition.

A subquery is refused with a different DETAIL line, the one that lists what is allowed instead of what is not.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_sub for table orders where (id in (select id from audit))"
ERROR:  invalid publication WHERE expression
LINE 1: ...reate publication pub_sub for table orders where (id in (sel...
                                                             ^
DETAIL:  Only columns, constants, built-in operators, built-in data types, built-in collations, and immutable built-in functions are allowed.
```

An aggregate gets the same line.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_agg for table orders where (amount > (select avg(amount) from orders))"
ERROR:  invalid publication WHERE expression
LINE 1: ...lication pub_agg for table orders where (amount > (select av...
                                                             ^
DETAIL:  Only columns, constants, built-in operators, built-in data types, built-in collations, and immutable built-in functions are allowed.
```

And a system column gets a third.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_sys for table orders where (ctid is not null)"
ERROR:  invalid publication WHERE expression
LINE 1: ...reate publication pub_sys for table orders where (ctid is no...
                                                             ^
DETAIL:  System columns are not allowed.
```

What is left after all that is a lot: columns, constants, the built-in operators, and the built-in immutable functions. A filter can mention more than one column and combine conditions however you like.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_ok for table orders where (id > 1990 and pad is not null)"
CREATE PUBLICATION
```

Read the filters back and the whole of what each publication will carry is in two columns.

```console runnable
$ psql -p 5911 -Xw -c "select pubname, rowfilter from pg_publication_tables where tablename = 'orders' order by pubname"
 pubname |              rowfilter              
---------+-------------------------------------
 pub_ok  | ((id > 1990) AND (pad IS NOT NULL))
 pub_top | (id > 1990)
(2 rows)
```

```console runnable
$ psql -p 5911 -Xw -c "drop publication pub_ok" -c "drop function keep(text)"
DROP PUBLICATION
DROP FUNCTION
```

## The filter and the row's identity

The filter in the last section was on id, which is the primary key. Put one on a column that is not, and the table stops accepting updates.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_amt for table orders where (amount > 100)"
CREATE PUBLICATION
```

Nothing is subscribed to that publication. It is one catalog row on the publisher and no connection anywhere, and it is enough.

The reason is in the replica identity, which the last lesson spent a section on: it is what an update or a delete sends to say which row it means. The default is the primary key.

```console runnable
$ psql -p 5911 -Xw -c "select relreplident::text as identity from pg_class where relname = 'orders'"
 identity 
----------
 d
(1 row)
```

An update therefore puts two things in the log: the identity of the row as it was, and the columns of the row as it now is. For the decoder to apply a row filter to an update it has to evaluate that filter twice, once against the old row and once against the new one, because the answers decide whether the change is sent at all. The new row is there in full. The old row is only its identity. So a filter that mentions a column outside the identity is a filter the decoder cannot evaluate on the old row, and rather than guess later, the server refuses the statement now.

```console runnable
$ psql -p 5911 -Xw -c "update orders set amount = 300.00 where id = 7"
ERROR:  cannot update table "orders"
DETAIL:  Column used in the publication WHERE expression is not part of the replica identity.
```

A delete is refused the same way, with the verb changed and the same DETAIL line.

```console runnable
$ psql -p 5911 -Xw -c "delete from orders where id = 7"
ERROR:  cannot delete from table "orders"
DETAIL:  Column used in the publication WHERE expression is not part of the replica identity.
```

An insert is fine, because an insert carries the whole new row and there is no old row to ask about.

```console runnable
$ psql -p 5911 -Xw -c "insert into orders (id, amount, pad) values (9001, 300.00, 'an insert carries the whole row')"
INSERT 0 1
```

Which is also why the refusal is per operation rather than per table. A publication that publishes inserts and nothing else never has to evaluate the filter against an old row, so it never triggers the rule.

```console runnable
$ psql -p 5911 -Xw -c "drop publication pub_amt"
DROP PUBLICATION
```

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_amt_ins for table orders where (amount > 100) with (publish = 'insert')"
CREATE PUBLICATION
```

```console runnable
$ psql -p 5911 -Xw -c "update orders set amount = 300.00 where id = 7"
UPDATE 1
```

That is worth knowing before you need it: if what you want is an append-only feed of the rows that match some condition, a publication declared with publish = insert can filter on any column in the table and costs nothing. It is also a warning. Whether an UPDATE on your table succeeds now depends on the set of publications that exist on that server and on the actions each one declares, and nothing in the error mentions either.

```console runnable
$ psql -p 5911 -Xw -c "drop publication pub_amt_ins"
DROP PUBLICATION
```

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_amt for table orders where (amount > 100)"
CREATE PUBLICATION
```

The general fix is the one the error is asking for: make the filter's columns part of the identity. For a key column that is already true. For anything else the blunt instrument is to publish the whole old row with every change.

```console runnable
$ psql -p 5911 -Xw -c "alter table orders replica identity full"
ALTER TABLE
```

```console runnable
$ psql -p 5911 -Xw -c "select relreplident::text as identity from pg_class where relname = 'orders'"
 identity 
----------
 f
(1 row)
```

Now the update is accepted, and so is the delete.

```console runnable
$ psql -p 5911 -Xw -c "update orders set amount = 300.00 where id = 7"
UPDATE 1
```

```console runnable
$ psql -p 5911 -Xw -c "delete from orders where id = 9001"
DELETE 1
```

That is not free. Replica identity full writes every column of the old row into the WAL for every update and every delete, and on the other side it means finding the row by comparing every column, which is a sequential scan per changed row unless the subscriber has an index that fits. A filter on an indexed key column is cheaper than a filter on an ordinary one, and that is usually the better design rather than the setting.

Nine hundred and ninety-nine of the two thousand rows now match the filter, which is the subset the next section ships.

```console runnable
$ psql -p 5911 -Xw -c "select count(*) as total, count(*) filter (where amount > 100) as matching from orders"
 total | matching 
-------+----------
  2000 |      999
(1 row)
```

## A row that moves

A row filter is not a one-off selection made at the moment of the copy. It is evaluated for every change, which means a row can cross the filter in either direction, and what the subscriber is sent then is not what the publisher did.

Start the subscription over, with the old one gone and the subscriber's table empty, and reset the subscriber's statistics so the counters below start from nothing.

```console runnable
$ psql -p 5912 -Xw -c "drop subscription sub_top"
NOTICE:  dropped replication slot "sub_top" on publisher
DROP SUBSCRIPTION
```

```console runnable
$ psql -p 5911 -Xw -c "drop publication pub_top"
DROP PUBLICATION
```

```console runnable
$ psql -p 5912 -Xw -c "truncate orders" -c "select pg_stat_reset()"
TRUNCATE TABLE
 pg_stat_reset 
---------------
 
(1 row)
```

```console runnable
$ psql -p 5912 -Xw -c "create subscription sub_amt connection 'host=/home/learner/lab/fs port=5911 dbname=shop user=learner' publication pub_amt"
NOTICE:  created replication slot "sub_amt" on publisher
CREATE SUBSCRIPTION
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select srsubstate from pg_subscription_rel")" = "r" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

The copy brings the 999 matching rows, and the cheapest row in the subset costs 125.00.

```console runnable
$ psql -p 5912 -Xw -c "select count(*) as copied, min(amount) as lowest from orders"
 copied | lowest 
--------+--------
    999 | 125.00
(1 row)
```

The counters are the instrument for the rest of this section. pg_stat_user_tables on the subscriber counts what the apply worker did to the table, and after the initial copy it has inserted 999 rows and updated and deleted nothing.

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select sum(n_tup_ins) from pg_stat_user_tables")" = "999" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5912 -Xw -c "select n_tup_ins, n_tup_upd, n_tup_del from pg_stat_user_tables where relname = 'orders'"
 n_tup_ins | n_tup_upd | n_tup_del 
-----------+-----------+-----------
       999 |         0 |         0
(1 row)
```

Two rows on the publisher: one under the filter and one over it.

```console runnable
$ psql -p 5911 -Xw -c "select id, amount from orders where id in (1, 5) order by id"
 id | amount 
----+--------
  1 |  25.00
  5 | 125.00
(2 rows)
```

Raise the low one over the line.

```console runnable
$ psql -p 5911 -Xw -c "update orders set amount = 125.00 where id = 1"
UPDATE 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select sum(n_tup_ins) from pg_stat_user_tables")" = "1000" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

The row is now on the subscriber, which has never seen it before.

```console runnable
$ psql -p 5912 -Xw -c "select id, amount from orders where id = 1"
 id | amount 
----+--------
  1 | 125.00
(1 row)
```

And the counter says how it got there. The publisher ran an UPDATE; the subscriber performed an INSERT.

```console runnable
$ psql -p 5912 -Xw -c "select n_tup_ins, n_tup_upd, n_tup_del from pg_stat_user_tables where relname = 'orders'"
 n_tup_ins | n_tup_upd | n_tup_del 
-----------+-----------+-----------
      1000 |         0 |         0
(1 row)
```

That is the rule, and it is the whole of what a filter does to an update. If the old row did not match and the new row does, the update is transformed into an insert, because the subscriber has no row to update. If the old row matched and the new one does not, it is transformed into a delete, because the row must not stay.

```console runnable
$ psql -p 5911 -Xw -c "update orders set amount = 10.00 where id = 1"
UPDATE 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select sum(n_tup_del) from pg_stat_user_tables")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5912 -Xw -c "select count(*) as id_1_here from orders where id = 1"
 id_1_here 
-----------
         0
(1 row)
```

The row is gone from the subscriber and still on the publisher, under the line. Nothing was lost; the subset simply no longer contains it.

An update where neither the old row nor the new row matches is not sent at all.

```console runnable
$ psql -p 5911 -Xw -c "update orders set amount = 20.00 where id = 1"
UPDATE 1
```

```console runnable
$ sleep 4; psql -p 5912 -Xw -c "select n_tup_ins, n_tup_upd, n_tup_del from pg_stat_user_tables where relname = 'orders'"
 n_tup_ins | n_tup_upd | n_tup_del 
-----------+-----------+-----------
      1000 |         0 |         1
(1 row)
```

The three counters are exactly where they were. The publisher updated a row and the subscriber was not told, which is correct and is also the reason a count on one side and a count on the other will not agree.

An update where both rows match is the ordinary case and arrives as an update.

```console runnable
$ psql -p 5911 -Xw -c "update orders set amount = 175.00 where id = 5"
UPDATE 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select sum(n_tup_upd) from pg_stat_user_tables")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5912 -Xw -c "select amount as id_5_amount from orders where id = 5"
 id_5_amount 
-------------
      175.00
(1 row)
```

None of the four is a conflict. The transformed insert goes into a table that has no such row, the transformed delete finds the row it means, and nothing is logged or counted anywhere.

```console runnable
$ psql -p 5912 -Xw -c "select confl_insert_exists > 0 as any_insert_exists, confl_update_missing > 0 as any_update_missing, confl_delete_missing > 0 as any_delete_missing, apply_error_count > 0 as any_errors from pg_stat_subscription_stats where subname = 'sub_amt'"
 any_insert_exists | any_update_missing | any_delete_missing | any_errors 
-------------------+--------------------+--------------------+------------
 f                 | f                  | f                  | f
(1 row)
```

```console runnable
$ grep -c "conflict=" s1/pg.log
0
```

That is worth being clear about, because the two conflicts in the last lesson were an insert that found a row already there and an update that found none. A filter does not produce either. It produces a subscriber whose row count is less than the publisher's, by design, with no error and no counter to say so, and the only description of which rows should be there is the filter in the publisher's catalog.

## Changing a filter

A filter is a catalog row on the publisher, so changing it is an ALTER on the publisher and nothing on the subscriber. ALTER PUBLICATION SET TABLE replaces everything the publication said about that table, which means the filter you want has to be written out in full rather than amended.

```console runnable
$ psql -p 5911 -Xw -c "alter publication pub_amt set table orders where (amount > 200)"
ALTER PUBLICATION
```

```console runnable
$ psql -p 5911 -Xw -c "select rowfilter from pg_publication_tables where pubname = 'pub_amt'"
         rowfilter         
---------------------------
 (amount > (200)::numeric)
(1 row)
```

The new filter applies to the next change decoded. A row between the old line and the new one is not sent.

```console runnable
$ psql -p 5911 -Xw -c "insert into orders (id, amount, pad) values (7001, 150.00, 'between the old filter and the new one')"
INSERT 0 1
```

```console runnable
$ sleep 4; psql -p 5912 -Xw -c "select count(*) as id_7001_here from orders where id = 7001"
 id_7001_here 
--------------
            0
(1 row)
```

A row over the new line is.

```console runnable
$ psql -p 5911 -Xw -c "insert into orders (id, amount, pad) values (7002, 250.00, 'over the new one')"
INSERT 0 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select count(*) from orders where id = 7002")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

Now widen it instead, back below where it started, and ask the subscription to refresh.

```console runnable
$ psql -p 5911 -Xw -c "alter publication pub_amt set table orders where (amount > 50)"
ALTER PUBLICATION
```

```console runnable
$ psql -p 5912 -Xw -c "alter subscription sub_amt refresh publication"
ALTER SUBSCRIPTION
```

Nothing arrives. Four hundred rows on the publisher now match the filter and are not on the subscriber, and no amount of refreshing will bring them.

```console runnable
$ sleep 4; psql -p 5912 -Xw -c "select count(*) as low_rows_here from orders where amount between 51 and 100"
 low_rows_here 
---------------
             0
(1 row)
```

```console runnable
$ psql -p 5911 -Xw -c "select count(*) as low_rows_there from orders where amount between 51 and 100"
 low_rows_there 
----------------
            400
(1 row)
```

This is the most important sentence in the section. REFRESH PUBLICATION compares the list of tables in the publications against the list in pg_subscription_rel and copies the tables that are new to it. A table that is already being replicated is not re-copied, whatever its filter now says, so widening a filter leaves a permanent hole exactly the size of the rows that were excluded while the old filter was in force. Narrowing one leaves rows on the subscriber that no longer belong in the subset, and nothing deletes those either.

Changes from now on do follow the new filter, which is what makes the hole so easy to miss: the subscription is working perfectly and will go on working, and the only thing wrong with it is a set of rows nobody will notice until someone runs a count on both sides.

```console runnable
$ psql -p 5911 -Xw -c "insert into orders (id, amount, pad) values (7003, 75.00, 'matches the new filter')"
INSERT 0 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select count(*) from orders where id = 7003")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5912 -Xw -c "select count(*) as rows_here from orders"
 rows_here 
-----------
      1001
(1 row)
```

The one operation a filter does not apply to is TRUNCATE.

```console runnable
$ psql -p 5911 -Xw -c "truncate orders"
TRUNCATE TABLE
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select count(*) from orders")" = "0" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5912 -Xw -c "select count(*) as after_truncate from orders"
 after_truncate 
----------------
              0
(1 row)
```

A truncate is not a row change; it is a statement about the table. The decoder has no rows to evaluate the filter against, so a published truncate empties the subscriber's copy of the table in full, including rows the filter never would have sent. If the subscriber's table holds a subset you care about, a truncate on the publisher takes all of it.

The last rule about filters is what happens when one subscription names two publications that both publish the same table. Create a second publication for the same table with no filter at all.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_plain for table orders"
CREATE PUBLICATION
```

```console runnable
$ psql -p 5912 -Xw -c "alter subscription sub_amt set publication pub_amt, pub_plain"
ALTER SUBSCRIPTION
```

```console runnable
$ psql -p 5911 -Xw -c "insert into orders (id, amount, pad) values (8001, 1.00, 'under every filter there is')"
INSERT 0 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select count(*) from orders where id = 8001")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5912 -Xw -c "select id, amount from orders order by id"
  id  | amount 
------+--------
 8001 |   1.00
(1 row)
```

The row with amount 1.00 arrived, which no filter in this lesson would have let through. Filters for one table across several publications are combined with OR, and a publication with no filter is the condition that is always true, so adding one unfiltered publication to a subscription turns every filter it had into nothing. There is no AND form and no precedence to learn. If you want two conditions, write them in one filter.

```console runnable
$ psql -p 5912 -Xw -c "alter subscription sub_amt set publication pub_amt"
ALTER SUBSCRIPTION
```

```console runnable
$ psql -p 5911 -Xw -c "drop publication pub_plain"
DROP PUBLICATION
```

## A publication that carries some of the columns

The other half of the subject is a list of columns, written in parentheses after the table name, before the WHERE clause if there is one. Here is a table with three columns on the publisher and the same three on the subscriber, except that the subscriber has a default for the third.

```console runnable
$ psql -p 5911 -Xw -c "create table items (sku int primary key, name text, cost numeric)" -c "insert into items values (1, 'first', 1.00), (2, 'second', 2.00), (3, 'third', 3.00)"
CREATE TABLE
INSERT 0 3
```

```console runnable
$ psql -p 5912 -Xw -c "create table items (sku int primary key, name text, cost numeric default 9.99)"
CREATE TABLE
```

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_items for table items (sku, name)"
CREATE PUBLICATION
```

The column list shows up in the same view as the filter, in the attnames column, which is now shorter than the table.

```console runnable
$ psql -p 5911 -Xw -c "select pubname, tablename, attnames, rowfilter is null as no_filter from pg_publication_tables where tablename = 'items'"
  pubname  | tablename |  attnames  | no_filter 
-----------+-----------+------------+-----------
 pub_items | items     | {sku,name} | t
(1 row)
```

In the underlying catalog it is prattrs, an int2vector of attribute numbers rather than names, which is why it prints as a pair of digits: the first and second columns of the table.

```console runnable
$ psql -p 5911 -Xw -c "select prrelid::regclass as tbl, prattrs, pg_get_expr(prqual, prrelid) is null as no_filter from pg_publication_rel where prattrs is not null"
  tbl  | prattrs | no_filter 
-------+---------+-----------
 items | 1 2     | t
(1 row)
```

```console runnable
$ psql -p 5912 -Xw -c "select pg_stat_reset()"
 pg_stat_reset 
---------------
 
(1 row)
```

```console runnable
$ psql -p 5912 -Xw -c "create subscription sub_items connection 'host=/home/learner/lab/fs port=5911 dbname=shop user=learner' publication pub_items"
NOTICE:  created replication slot "sub_items" on publisher
CREATE SUBSCRIPTION
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select count(*) from items")" = "3" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

Three rows arrived with two columns each. The third column on the subscriber is not null.

```console runnable
$ psql -p 5912 -Xw -c "select sku, name, cost from items order by sku"
 sku |  name  | cost 
-----+--------+------
   1 | first  | 9.99
   2 | second | 9.99
   3 | third  | 9.99
(3 rows)
```

It is the subscriber's own default. A column that is not in the publication's list is not sent, and the apply worker inserts the row without mentioning that column at all, so the subscriber's table fills it the way it would for any client that left it out. A column with no default would be null; a column that is NOT NULL with no default would make the insert fail, which is the one way a column list can break an initial copy.

An update to a column outside the list is more surprising. Change the cost on the publisher.

```console runnable
$ psql -p 5911 -Xw -c "update items set cost = 2.00 where sku = 1"
UPDATE 1
```

```console runnable
$ timeout 20 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select sum(n_tup_upd) from pg_stat_user_tables")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5912 -Xw -c "select n_tup_ins, n_tup_upd from pg_stat_user_tables where relname = 'items'"
 n_tup_ins | n_tup_upd 
-----------+-----------
         3 |         1
(1 row)
```

The subscriber performed an update. Nothing it holds changed, because the only columns it was sent were the two it already had, but the change was decoded, sent, applied and counted. A column list is not a filter on changes: every update to a published row produces a record on the wire, whether or not any published column moved. If the column you expect to change is outside the list, what you get is a write on the subscriber that writes the same values back.

An update to a column inside the list arrives as you would expect.

```console runnable
$ psql -p 5912 -Xw -c "select cost as cost_here from items where sku = 1"
 cost_here 
-----------
      9.99
(1 row)
```

```console runnable
$ psql -p 5911 -Xw -c "update items set name = 'first changed' where sku = 1"
UPDATE 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select name from items where sku = 1")" = "first changed" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5912 -Xw -c "select sku, name, cost from items where sku = 1"
 sku |     name      | cost 
-----+---------------+------
   1 | first changed | 9.99
(1 row)
```

## What a column list has to include

A column list has the same rule as a row filter, for the same reason, with its own wording. Leave the identity out of the list and the table stops accepting updates.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_cost for table items (name, cost)"
CREATE PUBLICATION
```

The list is sku and name in the publication the subscription uses, and name and cost in this new one, which nothing is subscribed to. That is enough.

```console runnable
$ psql -p 5911 -Xw -c "update items set name = 'second changed' where sku = 2"
ERROR:  cannot update table "items"
DETAIL:  Column list used by the publication does not cover the replica identity.
```

An update has to send the identity of the old row, and the only columns it is allowed to send are the ones in the list. A list without the identity in it is a list that cannot express which row changed, so the statement is refused where it is run.

```console runnable
$ psql -p 5911 -Xw -c "delete from items where sku = 3"
ERROR:  cannot delete from table "items"
DETAIL:  Column list used by the publication does not cover the replica identity.
```

A delete is refused with the verb changed. An insert is accepted, because an insert needs no identity: there is no row on the other side to find.

```console runnable
$ psql -p 5911 -Xw -c "insert into items values (4, 'fourth', 4.00)"
INSERT 0 1
```

```console runnable
$ psql -p 5911 -Xw -c "drop publication pub_cost"
DROP PUBLICATION
```

The second rule is about the subscriber's table, and it is the one that stops a working subscription dead. Take the third column away on the subscriber, then put it in the publication's list.

```console runnable
$ psql -p 5912 -Xw -c "alter table items drop column cost"
ALTER TABLE
```

```console runnable
$ psql -p 5911 -Xw -c "alter publication pub_items set table items (sku, name, cost)"
ALTER PUBLICATION
```

The publisher is perfectly happy.

```console runnable
$ psql -p 5911 -Xw -c "update items set name = 'second changed' where sku = 2"
UPDATE 1
```

The subscriber is not.

```console runnable
$ timeout 60 sh -c 'until grep -q "missing replicated column" s1/pg.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -m1 -A 1 "logical replication target relation" s1/pg.log | sed -E 's/origin "pg_[0-9]+"/origin <the subscription>/; s/in transaction [0-9]+, finished at [0-9A-F]+\/[0-9A-F]+/in transaction <a number>, finished at <a position>/'
ERROR:  logical replication target relation "public.items" is missing replicated column: "cost"
CONTEXT:  processing remote data for replication origin <the subscription> during message type "UPDATE" in transaction <a number>, finished at <a position>
```

A relation that is missing a replicated column is the same error the last lesson produced by dropping a column on the publisher, and it has the same consequence: the apply worker exits, retries, fails again, and nothing else in that subscription moves while it does. The CONTEXT line is the one every apply error has, naming the origin, the kind of message that could not be applied and the position in the publisher's log at which that transaction committed.

```console runnable
$ psql -p 5912 -Xw -c "select name as name_here from items where sku = 2"
 name_here 
-----------
 second
(1 row)
```

The name has not changed, and will not, until the subscriber's table can hold what is being sent. Give the column back.

```console runnable
$ psql -p 5912 -Xw -c "alter table items add column cost numeric default 9.99"
ALTER TABLE
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select name from items where sku = 2")" = "second changed" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5912 -Xw -c "select sku, name, cost from items order by sku"
 sku |      name      | cost 
-----+----------------+------
   1 | first changed  | 9.99
   2 | second changed | 2.00
   3 | third          | 9.99
   4 | fourth         | 9.99
(4 rows)
```

It repaired itself within one retry interval, with no statement run against the subscription at all. The rule the two errors add up to is the one from the last lesson: add columns on the subscriber before the publisher, and take them away on the publisher before the subscriber.

The third rule is about two publications. Filters across publications are combined with OR; column lists are not combined at all.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_other for table items (sku, cost)"
CREATE PUBLICATION
```

```console runnable
$ psql -p 5912 -Xw -c "alter subscription sub_items set publication pub_items, pub_other"
ERROR:  cannot use different column lists for table "public.items" in different publications
```

That refusal arrives at the moment you add the second publication to the subscription, from the publisher, through a query the subscriber runs there to find out what it is subscribing to. Two publications may both publish a table with the same list, or with no list, but not with different lists, and the subscription is the place the contradiction surfaces.

The fourth rule is a dependency, and it will surprise someone one day during a perfectly ordinary migration. Narrow the subscription's publication back to two columns, so that only the other publication still names the third, and try to drop it.

```console runnable
$ psql -p 5911 -Xw -c "alter publication pub_items set table items (sku, name)"
ALTER PUBLICATION
```

```console runnable
$ psql -p 5911 -Xw -c "alter table items drop column cost"
ERROR:  cannot drop column cost of table items because other objects depend on it
DETAIL:  publication of table items in publication pub_other depends on column cost of table items
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

A column list is recorded as a dependency on the column, in the same catalog as a view's or a constraint's. The DETAIL line names the publication, which is the thing you have to deal with before the DDL will run, and the HINT offers to drop the publication for you, which on a server where something is subscribed to it is not what you want.

```console runnable
$ psql -p 5911 -Xw -c "drop publication pub_other"
DROP PUBLICATION
```

```console runnable
$ psql -p 5911 -Xw -c "alter table items drop column cost"
ALTER TABLE
```

```console runnable
$ psql -p 5911 -Xw -c "insert into items values (5, 'fifth')"
INSERT 0 1
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -p 5912 -XtAw -c "select count(*) from items where sku = 5")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5912 -Xw -c "select sku, name, cost from items order by sku"
 sku |      name      | cost 
-----+----------------+------
   1 | first changed  | 9.99
   2 | second changed | 2.00
   3 | third          | 9.99
   4 | fourth         | 9.99
   5 | fifth          | 9.99
(5 rows)
```

The column is gone from the publisher and still on the subscriber, where it holds its default for every row. A column only the subscriber has is harmless, which is the other half of the rule above.

## Where a filter may not go

Both mechanisms are per table, and the two publication forms that do not name tables therefore cannot have either. A FOR ALL TABLES publication takes no column list.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_everything for all tables (sku, name)"
ERROR:  syntax error at or near "("
LINE 1: create publication pub_everything for all tables (sku, name)
                                                         ^
```

And no filter.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_everything for all tables where (sku > 1)"
ERROR:  syntax error at or near "where"
LINE 1: create publication pub_everything for all tables where (sku ...
                                                         ^
```

Neither does a schema publication.

```console runnable
$ psql -p 5911 -Xw -c "create publication pub_sch for tables in schema public where (sku > 1)"
ERROR:  syntax error at or near "where"
LINE 1: ...e publication pub_sch for tables in schema public where (sku...
                                                             ^
```

That is a syntax error rather than a check, which is the clearest statement of the rule there is: a filter and a list are properties of a table inside a publication, and those two forms are rules evaluated against the catalog rather than lists of tables. If you want a filter on every table in a schema, you name the tables.

Setting a table with neither clause clears both.

```console runnable
$ psql -p 5911 -Xw -c "alter publication pub_items set table items"
ALTER PUBLICATION
```

```console runnable
$ psql -p 5911 -Xw -c "select pubname, tablename, attnames, rowfilter from pg_publication_tables order by pubname, tablename"
  pubname  | tablename |    attnames     |        rowfilter         
-----------+-----------+-----------------+--------------------------
 pub_amt   | orders    | {id,amount,pad} | (amount > (50)::numeric)
 pub_items | items     | {sku,name}      | 
(2 rows)
```

That last query is the one to keep. One row per published table, with the columns that will be sent and the condition they will be sent under, for every publication on the server; a null filter means every row and an attnames that matches the table means every column.

On the subscriber the matching question is which publications a subscription names and how many tables it is actually replicating.

```console runnable
$ psql -p 5912 -Xw -c "select subname, (select count(*) from pg_subscription_rel r where r.srsubid = s.oid) as tables, subpublications from pg_subscription s order by subname"
  subname  | tables | subpublications 
-----------+--------+-----------------
 sub_amt   |      1 | {pub_amt}
 sub_items |      1 | {pub_items}
(2 rows)
```

## The same job in MySQL

MySQL filters replication too, and the one structural difference decides everything else: the filters live on the replica. The source writes its binary log once, for every table and every column, and sends all of it to every replica that asks. Each replica then decides what to apply.

Two servers again, each with its own data directory, port, socket and server id.

```console runnable
$ /usr/sbin/mysqld --no-defaults --initialize-insecure --datadir=$M/d1 --log-error=$M/d1-init.err --innodb-buffer-pool-size=64M > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ /usr/sbin/mysqld --no-defaults --initialize-insecure --datadir=$M/d2 --log-error=$M/d2-init.err --innodb-buffer-pool-size=64M > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ /usr/sbin/mysqld --no-defaults --datadir=$M/d1 --socket=$M/d1.sock --port=3307 --pid-file=$M/d1.pid --log-error=$M/d1.err --server-id=1 --log-bin=$M/d1-bin --gtid-mode=ON --enforce-gtid-consistency=ON --innodb-buffer-pool-size=64M > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ /usr/sbin/mysqld --no-defaults --datadir=$M/d2 --socket=$M/d2.sock --port=3308 --pid-file=$M/d2.pid --log-error=$M/d2.err --server-id=2 --log-bin=$M/d2-bin --relay-log=$M/d2-relay --gtid-mode=ON --enforce-gtid-consistency=ON --innodb-buffer-pool-size=64M > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 90 sh -c 'until ss -ltn | grep -q ":3307"; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until ss -ltn | grep -q ":3308"; do sleep 1; done'; echo "exit $?"
exit 0
```

The source gets three tables: the orders to replicate, an audit table and a log table.

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "create database shop; create table shop.orders (id bigint primary key, amount decimal(10,2), pad varchar(60)); insert into shop.orders values (1, 1.00, 'first'), (2, 250.00, 'second'); create table shop.audit (id bigint primary key, note varchar(40)); insert into shop.audit values (1, 'made'); create table shop.logs (id bigint primary key, line varchar(40)); insert into shop.logs values (1, 'started')"
```

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "create user repl@'%' identified by 'labpass'; grant replication slave on *.* to repl@'%'"
```

Point the replica at it without starting it.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "change replication source to source_host='127.0.0.1', source_port=3307, source_user='repl', source_password='labpass', source_auto_position=1, get_source_public_key=1"
```

The filters are one statement, and they are a property of the replica rather than of a channel or a connection. Two forms are enough to show the pair that matter: an exact table name and a pattern.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "change replication filter replicate_ignore_table = (shop.audit), replicate_wild_ignore_table = ('shop.log%')"
```

They are readable in the performance schema, which is the only place that tells you who set them.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "select filter_name, filter_rule, configured_by from performance_schema.replication_applier_global_filters"
+-----------------------------+-------------+---------------------------+
| filter_name                 | filter_rule | configured_by             |
+-----------------------------+-------------+---------------------------+
| REPLICATE_IGNORE_TABLE      | shop.audit  | CHANGE_REPLICATION_FILTER |
| REPLICATE_WILD_IGNORE_TABLE | shop.log%   | CHANGE_REPLICATION_FILTER |
+-----------------------------+-------------+---------------------------+
```

CHANGE_REPLICATION_FILTER in the configured_by column means somebody ran the statement above; the alternative is STARTUP_OPTIONS, which means the filter is in the server's configuration file and will come back after a restart. A filter set with the statement does not survive one, and that asymmetry is worth writing on the wall of any room where a MySQL replica is being repaired.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "start replica"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql -S $M/d2.sock -u root -NB -e "select count(*) from shop.orders" 2>/dev/null)" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

The replica has the orders and has never heard of the other two tables.

```console runnable
$ mysql -S $M/d2.sock -u root shop -t -e "select table_name from information_schema.tables where table_schema = 'shop' order by table_name"
+------------+
| TABLE_NAME |
+------------+
| orders     |
+------------+
```

```console runnable
$ mysql -S $M/d1.sock -u root shop -t -e "select table_name from information_schema.tables where table_schema = 'shop' order by table_name"
+------------+
| TABLE_NAME |
+------------+
| audit      |
| logs       |
| orders     |
+------------+
```

The filters are table level, so CREATE TABLE for a filtered table is filtered as well, which is why the tables are missing rather than empty. Now write to a filtered table and an unfiltered one in one statement.

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "insert into shop.audit values (2, 'made later'); insert into shop.orders values (3, 300.00, 'third')"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql -S $M/d2.sock -u root -NB -e "select count(*) from shop.orders")" = "3" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

The orders row arrived. The audit row did not, and yet the two servers agree, exactly, on every transaction that has ever been executed.

```console runnable
$ [ "$(mysql -S $M/d1.sock -u root -NB -e "select @@gtid_executed")" = "$(mysql -S $M/d2.sock -u root -NB -e "select @@gtid_executed")" ]; echo "both servers have executed the same transactions: $?"
both servers have executed the same transactions: 0
```

That is the whole of the difference from Postgres in one reading. The filtered transaction was received, recorded as executed under the source's identifier, and applied as nothing. Its contents crossed the network: they are in the source's binary log, and the replica read them.

```console runnable
$ mysqlbinlog --verbose --base64-output=decode-rows $M/d1-bin.000001 | grep -A 3 "^### INSERT INTO .shop...audit." | grep "^###"
### INSERT INTO `shop`.`audit`
### SET
###   @1=1
###   @2='made'
### INSERT INTO `shop`.`audit`
### SET
###   @1=2
###   @2='made later'
```

A Postgres publisher with a row filter never puts those bytes on the wire at all. A MySQL source has no idea its replica is filtering, cannot be told, and would send the same stream to a replica that filters nothing.

The per-channel view holds the same rules once the replica is running, which is where a server with several channels shows which filters each one has.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "select filter_name, filter_rule from performance_schema.replication_applier_filters where channel_name = ''"
+-----------------------------+-------------+
| filter_name                 | filter_rule |
+-----------------------------+-------------+
| REPLICATE_IGNORE_TABLE      | shop.audit  |
| REPLICATE_WILD_IGNORE_TABLE | shop.log%   |
+-----------------------------+-------------+
```

There is no column list in MySQL. The nearest thing is a replica whose table simply has fewer columns than the source's, which MySQL allows as long as the extra columns are at the end.

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "alter table shop.orders drop column pad"
```

```console runnable
$ mysql -S $M/d1.sock -u root -t -e "insert into shop.orders values (4, 400.00, 'fourth')"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql -S $M/d2.sock -u root -NB -e "select count(*) from shop.orders")" = "4" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql -S $M/d2.sock -u root -t -e "select id, amount from shop.orders order by id"
+----+--------+
| id | amount |
+----+--------+
|  1 |   1.00 |
|  2 | 250.00 |
|  3 | 300.00 |
|  4 | 400.00 |
+----+--------+
```

The row arrived with its third column dropped on the floor, no error, no warning and no counter. Postgres refuses that outright: the error in the last section, naming the missing replicated column, is what a Postgres subscriber does with a table that cannot hold what it is sent. MySQL applies what fits. Which of the two you prefer depends on whether you would rather find out from a stopped replica or from a report.

```console runnable
$ mysql -S $M/d2.sock -u root -e "show replica status\G" | grep -E "Replica_SQL_Running:|Last_SQL_Errno|Replicate_Ignore_Table|Replicate_Wild_Ignore_Table"
          Replica_SQL_Running: Yes
       Replicate_Ignore_Table: shop.audit
  Replicate_Wild_Ignore_Table: shop.log%
               Last_SQL_Errno: 0
```

## And in SQLite

SQLite has no replication, so the whole of this lesson is three triggers and a text file again, which is exactly why it is worth doing: a row filter and a column list are both one line of SQL here, in a trigger of the kind [[triggers]] is about, and the rules they imply are the same rules.

A table to replicate, and a change log that is the publication.

```console runnable
$ sqlite3 lite/s.db "create table orders (id integer primary key, amount real, pad text)"
```

```console runnable
$ sqlite3 lite/s.db "create table changes (seq integer primary key, op text, id integer, amount real)"
```

The log has no pad column. That is the column list: the log records the id and the amount of every change and not the third column, so nothing downstream can ever know what pad held.

The insert trigger has a WHEN clause. That is the row filter.

```console runnable
$ sqlite3 lite/s.db "create trigger orders_ai after insert on orders when new.amount > 100 begin insert into changes (op, id, amount) values ('I', new.id, new.amount); end"
```

The update trigger is the interesting one, because it has to do by hand what the Postgres decoder did for us.

```console runnable
$ sqlite3 lite/s.db "create trigger orders_au after update on orders when old.amount > 100 or new.amount > 100 begin insert into changes (op, id, amount) select case when old.amount <= 100 then 'I' when new.amount <= 100 then 'D' else 'U' end, new.id, new.amount; end"
```

Its WHEN clause fires only if the old row or the new row is over the line, and its CASE decides which of the three operations to log: if the old row was under the line the change becomes an insert, if the new row is under it the change becomes a delete, and otherwise it is an update. That is the transformation from the middle of this lesson, written out in nine words of SQL, and seeing it as something somebody had to write is the best way to remember that it happens.

The delete trigger has the same WHEN clause as the insert trigger.

```console runnable
$ sqlite3 lite/s.db "create trigger orders_ad after delete on orders when old.amount > 100 begin insert into changes (op, id, amount) values ('D', old.id, old.amount); end"
```

Four rows, of which two are over the line.

```console runnable
$ sqlite3 lite/s.db "insert into orders values (1, 50.0, 'first'), (2, 150.0, 'second'), (3, 250.0, 'third'), (4, 20.0, 'fourth')"
```

```console runnable
$ sqlite3 -header -column lite/s.db "select seq, op, id, amount from changes order by seq"
seq  op  id  amount
---  --  --  ------
1    I   2   150.0 
2    I   3   250.0 
```

Now move rows across the filter in every direction: one up over it, one down under it, one that stays under it, and one that moves within it. Then delete one.

```console runnable
$ sqlite3 lite/s.db "update orders set amount = 300.0 where id = 1"
```

```console runnable
$ sqlite3 lite/s.db "update orders set amount = 10.0 where id = 2"
```

```console runnable
$ sqlite3 lite/s.db "update orders set amount = 30.0 where id = 4"
```

```console runnable
$ sqlite3 lite/s.db "update orders set amount = 275.0 where id = 3"
```

```console runnable
$ sqlite3 lite/s.db "delete from orders where id = 3"
```

Six rows of log for seven statements, and the log reads as the whole story.

```console runnable
$ sqlite3 -header -column lite/s.db "select seq, op, id, amount from changes order by seq"
seq  op  id  amount
---  --  --  ------
1    I   2   150.0 
2    I   3   250.0 
3    I   1   300.0 
4    D   2   10.0  
5    U   3   275.0 
6    D   3   275.0 
```

The insert that was under the line is not there. The update that crossed upward is an I. The update that crossed downward is a D. The update that stayed under the line produced nothing at all. The update inside the filter is a U, and the delete is a D.

The other side is a second file whose third column has a default of its own.

```console runnable
$ sqlite3 lite/t.db "create table orders (id integer primary key, amount real, pad text default 'filled in by this copy')"
```

Turn the log into statements and apply them.

```console runnable
$ sqlite3 lite/s.db ".mode list" "select case op when 'I' then 'insert into orders (id, amount) values (' || id || ', ' || amount || ');' when 'U' then 'update orders set amount = ' || amount || ' where id = ' || id || ';' when 'D' then 'delete from orders where id = ' || id || ';' end from changes order by seq" > lite/ship.sql
```

```console runnable
$ cat lite/ship.sql
insert into orders (id, amount) values (2, 150.0);
insert into orders (id, amount) values (3, 250.0);
insert into orders (id, amount) values (1, 300.0);
delete from orders where id = 2;
update orders set amount = 275.0 where id = 3;
delete from orders where id = 3;
```

```console runnable
$ sqlite3 lite/t.db < lite/ship.sql
```

```console runnable
$ sqlite3 -header -column lite/t.db "select id, amount, pad from orders order by id"
id  amount  pad                   
--  ------  ----------------------
1   300.0   filled in by this copy
```

The copy holds one row, with the amount from the log and the pad from its own default, which is what a Postgres subscriber does with a column outside the list. And one row is right: of the three rows the source still holds, exactly one is over the line.

```console runnable
$ sqlite3 -header -column lite/s.db "select id, amount, pad from orders order by id"
id  amount  pad   
--  ------  ------
1   300.0   first 
2   10.0    second
4   30.0    fourth
```

```console runnable
$ sqlite3 -header -column lite/s.db "select id, amount from orders where amount > 100 order by id"
id  amount
--  ------
1   300.0 
```

The two sides agree about the subset, having never exchanged a byte about anything else.

What the column list costs is the same thing it costs in Postgres. A table on the other side that insists on the missing column cannot be filled from this log at all.

```console runnable
$ sqlite3 lite/t.db "create table strict_orders (id integer primary key, amount real, pad text not null)"
```

```console runnable
$ sqlite3 lite/t.db "insert into strict_orders (id, amount) values (1, 300.0)"; echo "exit $?"
Error: stepping, NOT NULL constraint failed: strict_orders.pad (19)
exit 19
```

And the last difference is the one Postgres gets wrong from this point of view. A delete of every row fires the delete trigger once per row, so the filter applies to it like any other change.

```console runnable
$ sqlite3 lite/s.db "delete from orders"
```

```console runnable
$ sqlite3 -header -column lite/s.db "select seq, op, id, amount from changes where seq > 6 order by seq"
seq  op  id  amount
---  --  --  ------
7    D   1   300.0 
```

```console runnable
$ sqlite3 lite/s.db "select count(*) as rows_left from orders"
0
```

One row was logged, not three, because only one of the three was over the line. A published TRUNCATE in Postgres is not a row change and empties the subscriber's table whatever the filter said. Here the mechanism has no truncate in it, so the question cannot come up, and the filter holds.

## What to remember

A row filter is a WHERE clause on a table inside a publication, and a column list is a list of columns on a table inside a publication. Both are properties of the publication rather than of the subscription, both are evaluated on the publisher before anything is sent, and both are read back from pg_publication_tables, where rowfilter and attnames say everything about what a subscriber will get.

The initial copy honours both, because the initial copy is a SELECT: turn on statement logging on the publisher and you can read the COPY with the column list as its select list and the filter as its WHERE clause.

A filter may mention columns, constants, built-in operators and built-in immutable functions, and nothing else. A volatile function, a stable one, a function you wrote, a subquery, an aggregate and a system column are each refused when the publication is created, with one of three DETAIL lines.

A filter's columns and a column list both have to cover the replica identity, or UPDATE and DELETE on that table are refused on the publisher with an error that mentions neither the publication nor any subscriber. The two refusals have different DETAIL lines, one naming the publication WHERE expression and one naming the column list. An insert is always allowed, so a publication declared with publish = insert is exempt from the whole rule.

An update whose old row is outside the filter and whose new row is inside it is sent to the subscriber as an insert; one that crosses the other way is sent as a delete; one where neither row matches is not sent at all. None of the three is a conflict, and none of them is counted anywhere.

A column outside the column list is not sent, so the subscriber fills it with its own default, or null, or fails the insert if the column is NOT NULL with no default. An update to a column outside the list is still decoded, sent, applied and counted on the subscriber, where it writes the values that were already there.

Changing a filter changes what happens next and never what happened before. REFRESH PUBLICATION only copies tables that are new to the subscription, so widening a filter leaves a permanent hole the size of the rows the old filter excluded, with nothing anywhere reporting it.

TRUNCATE ignores row filters entirely. A truncate on the publisher empties the subscriber's whole copy of the table, including rows the filter would never have sent.

Filters for one table in several publications are combined with OR, and a publication with no filter is the condition that is always true, so one unfiltered publication added to a subscription cancels every filter it had. Column lists are not combined at all: two publications with different lists for one table cannot be used by one subscription, and the refusal arrives when you add the second one.

A column named in a column list cannot be dropped on the publisher. The DDL is refused with a DETAIL line naming the publication, and a HINT offering a CASCADE that would drop the publication instead.

MySQL filters on the replica, with CHANGE REPLICATION FILTER, so every change crosses the network and the replica's executed transaction set matches the source's exactly whether or not the rows were applied. A filter set by statement does not survive a restart; one set in the configuration file does, and the performance schema's configured_by column tells you which you have. MySQL has no column list, and a replica whose table is missing the last columns applies what fits and says nothing, where a Postgres subscriber stops with an error naming the missing column.

```quiz
id: fs-q1
question: A publication has a row filter on a column that is not part of the table's replica identity. What stops working, and where?
options:
  - text: UPDATE and DELETE on that table, on the publisher, as soon as the publication exists
    correct: true
    explain: The check runs in the publisher's executor before the statement touches a row, so it fails whether or not anything is subscribed. INSERT keeps working, because an insert carries the whole new row and there is no old row whose filter value has to be known.
  - text: Nothing, until a subscription is created
    why: A publication is a catalog row and the check reads it. No connection or subscriber is involved.
  - text: The apply worker on the subscriber, which stops with an error
    why: The subscriber never sees the change at all. The statement that would have produced it was refused on the publisher.
  - text: The initial copy, which cannot evaluate the filter
    why: The copy is a SELECT over the current rows, where every column is available. It is the old row of an update that is the problem.
```

```quiz
id: fs-q2
question: A row is updated on the publisher from an amount of 20 to an amount of 300, under a publication that publishes rows where amount is over 100. The subscriber has never held that row. What does the subscriber do?
options:
  - text: It inserts the row
    correct: true
    explain: The filter is evaluated against both versions of the row. Old false and new true means the change is transformed into an insert, because there is nothing on the subscriber to update. The reverse case, old true and new false, is transformed into a delete.
  - text: It updates the row and reports an update_missing conflict
    why: That is what would happen if the update were sent as an update. The transformation exists precisely so that it is not.
  - text: Nothing, because the row was not in the subset when the update began
    why: Being in the subset afterwards is enough. Only an update where neither version matches is dropped.
  - text: It inserts the row and counts an insert_exists conflict
    why: There is no conflict at all, since the row is absent and the insert succeeds. Nothing is counted.
```

```quiz
id: fs-q3
question: A publication's filter is widened from amount over 200 to amount over 50, and the subscription is refreshed. What happens to the rows between 51 and 200 that were on the publisher all along?
options:
  - text: Nothing ever brings them, and no error says so
    correct: true
    explain: REFRESH PUBLICATION compares the list of tables, not the contents of them, and a table already in pg_subscription_rel is not re-copied. Changes from then on do follow the new filter, so the subscription looks healthy and has a permanent hole the size of the rows the old filter excluded.
  - text: The refresh copies them, which is what a refresh is for
    why: A refresh copies tables that are new to the subscription. An existing table is left exactly as it is.
  - text: They arrive the next time each of them is updated
    why: That is true of the ones that are updated, which is not a plan. A row nobody touches again never arrives.
  - text: The apply worker reports them as missing rows
    why: Nothing on either side compares the two tables. There is no counter for rows that were never sent.
```

```quiz
id: fs-q4
question: A subscriber's table is missing a column that the publication's column list names. What happens?
options:
  - text: The apply worker errors with a line naming the missing replicated column, and the subscription stops making progress
    correct: true
    explain: The error is logged on the subscriber with the CONTEXT line every apply error has, the worker exits and retries, and nothing else in that subscription is applied in the meantime. Adding the column back repairs it within one retry interval with no other action.
  - text: The column is silently dropped and the rest of the row is applied
    why: That is what MySQL does with a replica whose table has fewer columns. Postgres refuses the row.
  - text: The publisher stops publishing the table
    why: The publisher knows nothing about the subscriber's schema. The failure is entirely on the apply side.
  - text: Only that one change is skipped, and later changes carry on
    why: There is no partial progress. The apply worker is one stream of transactions in commit order, so the failing one blocks everything behind it.
```

```quiz
id: fs-q5
question: Two publications in a subscription both publish the same table. One has a filter on amount, the other has no filter. Which rows does the subscriber receive?
options:
  - text: All of them, because the filters are combined with OR and no filter is always true
    correct: true
    explain: Filters for one table across the publications a subscription names are ORed, so the publication without one makes the other irrelevant. There is no AND form, so two conditions have to be written into one filter.
  - text: Only the rows matching the filter, because the strictest condition wins
    why: Nothing in logical replication intersects filters. The permissive publication decides the outcome.
  - text: The subscription is refused, because the two publications disagree
    why: That is the rule for column lists, not for filters. Differing filters are legal and are ORed.
  - text: Whichever publication is listed first decides
    why: Order in the subscription's publication list has no meaning for filters.
```

```quiz
id: fs-q6
question: What does an UPDATE to a column that is NOT in the publication's column list do on the subscriber?
options:
  - text: It performs an update that writes the columns it already had, and counts it
    correct: true
    explain: A column list limits what is sent, not which changes are sent. Every update to a published row produces a record, and the subscriber applies the listed columns, so n_tup_upd rises for a write that changed nothing.
  - text: Nothing at all, because no published column changed
    why: There is no change detection. The decoder does not compare the old and new values of the listed columns.
  - text: It errors, because the change mentions a column the subscriber was not sent
    why: The unlisted column is not in the message at all, so there is nothing for the subscriber to object to.
  - text: It updates the row and sets the unlisted column to its default
    why: A column that is not in the message is left exactly as it is on the subscriber. Only an insert takes a default.
```

```quiz
id: fs-q7
question: A migration tries to drop a column on the publisher and the DDL is refused, with a DETAIL line saying a publication of that table depends on the column. What is the right fix?
options:
  - text: Change the publication's column list so it no longer names the column, then drop it
    correct: true
    explain: A column list is a recorded dependency, like a view's. ALTER PUBLICATION SET TABLE with a list that leaves the column out removes the dependency, and the DDL then runs. Doing it in that order also means the subscriber stops being sent a column that is about to vanish.
  - text: Use DROP COLUMN with CASCADE, as the hint suggests
    why: The CASCADE drops the publication, which on a server with a subscriber attached is a much larger event than the column drop.
  - text: Drop the subscription first, since the dependency comes from it
    why: The dependency is recorded on the publisher by the publication. The subscription is on another server and has no entry in that catalog.
  - text: Set the publication to publish inserts only
    why: The actions a publication declares have nothing to do with the dependency. The column is named in the list either way.
```

```quiz
id: fs-q8
question: A MySQL replica is filtering a table out with CHANGE REPLICATION FILTER. How do its executed transactions compare with the source's?
options:
  - text: They match exactly, because a filtered transaction is still received and recorded as executed
    correct: true
    explain: MySQL filters on the receiving side, so the bytes cross the network, the transaction is recorded under the source's identifier, and the rows are applied as nothing. Comparing the two servers' transaction sets therefore says nothing about whether their data matches.
  - text: The replica is behind by one transaction for every filtered change
    why: Nothing is left outstanding. A filtered transaction is complete as far as the applier is concerned.
  - text: The source never records transactions a replica will filter
    why: The source has no idea the replica filters anything, and sends the same stream to every replica.
  - text: The replica's set contains its own identifier for the filtered transactions
    why: The transaction keeps the identifier it was given by the server that originated it.
```

```quiz
id: fs-q9
question: A publication has a row filter, and somebody runs TRUNCATE on the published table. What does the subscriber's copy look like afterwards?
options:
  - text: Empty, including the rows the filter would never have sent
    correct: true
    explain: A truncate is a statement about the table rather than a row change, so there are no rows for the decoder to evaluate the filter against. If the subscriber's table is a subset you care about, a truncate on the publisher takes all of it.
  - text: Only the rows matching the filter are removed
    why: The filter is never consulted. There is no row-by-row decision to make.
  - text: Unchanged, because a truncate is not published
    why: It is published by default, since pubtruncate is on unless the publication says otherwise.
  - text: The apply worker stops with an error, because a truncate cannot be filtered
    why: It is applied without complaint. Nothing about the combination is treated as a problem.
```

```task
id: fs-filter
title: A publication that carries some of the rows
folder: /home/learner/lab/fs-filter
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fs-filter
  rm -f /home/learner/lab/fs-filter/filter.txt /home/learner/lab/fs-filter/copied.txt /home/learner/lab/fs-filter/refused.txt /home/learner/lab/fs-filter/moved.txt
goal: |
  Build a publisher on port 5931 and a subscriber on port 5932, publish only the expensive half of a table, and record what the filter did. The publisher's table is t with a bigint primary key and a numeric amount, and it holds a thousand rows whose amounts run from nothing to two hundred and twenty five in steps of twenty five. Write four files:

  1. `filter.txt` -- one line with the publication's name, the filter as the catalog stores it, and the number of columns the publication carries
  2. `refused.txt` -- what the publisher says when a row is updated while the filter reads a column that is not part of the replica identity
  3. `copied.txt` -- one line with the number of rows the subscriber holds after the initial copy and the per-table state letter
  4. `moved.txt` -- one line with the subscriber's row count and its total insert count after one row's amount is raised from below the filter to above it
hints:
  - The publisher needs wal_level set to logical before its first start. The filter itself goes in the CREATE PUBLICATION statement, in brackets after the word where.
  - pg_publication_tables holds the filter as text in rowfilter and the published columns in attnames, which is an array even when the publication has no column list at all.
  - The refusal is about the old row rather than the new one. It happens at the moment of the update on the publisher, with no subscription needed, and ALTER TABLE ... REPLICA IDENTITY FULL is what makes it go away.
  - A row whose amount crosses into the filter arrives on the subscriber as an insert, so the subscriber's row count and its insert count both go up by one. Poll for the insert count rather than sleeping, because the counter is flushed a moment after the row.
solution: |
  cd /home/learner/lab/fs-filter
  rm -f filter.txt copied.txt refused.txt moved.txt p.log s.log
  for d in s p; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p s
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  initdb -D s -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "unix_socket_directories = '/home/learner/lab/fs-filter'" >> p/postgresql.conf
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/fs-filter'" >> s/postgresql.conf
  pg_ctl -D p -l p.log -o "-p 5931" start
  pg_ctl -D s -l s.log -o "-p 5932" start
  export PGHOST=/home/learner/lab/fs-filter PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -p 5931 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  timeout 90 sh -c 'until psql -w -p 5932 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5931 -c "create table t (id bigint primary key, amount numeric(10,2))" -c "insert into t select g, (g % 10) * 25 from generate_series(1, 1000) g" > /dev/null
  psql -w -q -p 5932 -c "create table t (id bigint primary key, amount numeric(10,2))" > /dev/null
  psql -w -q -p 5931 -c "create publication pub_f for table t where (amount > 100)" > /dev/null
  psql -w -p 5931 -tA -c "select pubname || ' ' || rowfilter || ' ' || array_length(attnames, 1)::text from pg_publication_tables where pubname = 'pub_f'" > filter.txt
  psql -w -p 5931 -c "update t set amount = 300 where id = 1" > refused.txt 2>&1
  psql -w -q -p 5931 -c "alter table t replica identity full" > /dev/null
  psql -w -q -p 5932 -c "create subscription sub_f connection 'host=/home/learner/lab/fs-filter port=5931 dbname=postgres user=learner' publication pub_f" > /dev/null 2>&1
  timeout 120 sh -c 'until [ "$(psql -w -p 5932 -tAq -c "select count(*) from t")" = "500" ]; do sleep 1; done'
  timeout 120 sh -c 'until [ "$(psql -w -p 5932 -tAq -c "select srsubstate from pg_subscription_rel")" = "r" ]; do sleep 1; done'
  psql -w -p 5932 -tA -c "select (select count(*) from t) || ' ' || (select srsubstate::text from pg_subscription_rel)" > copied.txt
  psql -w -q -p 5931 -c "update t set amount = 125 where id = 1" > /dev/null
  timeout 120 sh -c 'until [ "$(psql -w -p 5932 -tAq -c "select sum(n_tup_ins) from pg_stat_user_tables")" = "501" ]; do sleep 1; done'
  psql -w -p 5932 -tA -c "select (select count(*) from t) || ' ' || (select sum(n_tup_ins)::text from pg_stat_user_tables)" > moved.txt
  psql -w -q -p 5932 -c "drop subscription sub_f" > /dev/null
  pg_ctl -D s -m fast stop
  pg_ctl -D p -m fast stop
checks:
  - name: "the filter, as the catalog stores it"
    run: cd /home/learner/lab/fs-filter && test -s filter.txt && cat filter.txt
    expect: |
      pub_f (amount > (100)::numeric) 2
  - name: "a filter the old row cannot answer"
    run: cd /home/learner/lab/fs-filter && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  cannot update table "t"
      DETAIL:  Column used in the publication WHERE expression is not part of the replica identity.
  - name: "the copy, and the state letter"
    run: cd /home/learner/lab/fs-filter && test -s copied.txt && cat copied.txt
    expect: |
      500 r
  - name: "the update that arrived as an insert"
    run: cd /home/learner/lab/fs-filter && test -s moved.txt && cat moved.txt
    expect: |
      501 501
```

```task
id: fs-columns
title: A publication that carries some of the columns
folder: /home/learner/lab/fs-columns
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fs-columns
  rm -f /home/learner/lab/fs-columns/list.txt /home/learner/lab/fs-columns/default.txt /home/learner/lab/fs-columns/refused.txt /home/learner/lab/fs-columns/missing.txt
goal: |
  Build a publisher on port 5933 and a subscriber on port 5934 with a table called items that has an integer sku as its primary key, a name and a numeric cost, three rows on the publisher and a cost column on the subscriber that defaults to 9.99. Publish the sku and the name only, and record what happened to the column you did not publish. Write four files:

  1. `list.txt` -- one line with the published columns by name and then the same columns as the numbers the catalog stores
  2. `default.txt` -- one line with the number of distinct costs on the subscriber after the initial copy and the lowest of them
  3. `refused.txt` -- what the publisher says when a row is updated while a column list leaves the primary key out
  4. `missing.txt` -- the one line the subscriber logs when the publication starts carrying a column the subscriber has not got
hints:
  - A column list goes in brackets after the table name in CREATE PUBLICATION, and it has to include enough of the table to identify a row.
  - pg_publication_tables holds the names in attnames. The numbers are in prattrs in pg_publication_rel, which is a vector of column positions and needs casting to text before it will concatenate.
  - A column the publication does not carry is never sent at all, so the subscriber's copy of the row gets whatever that column's default on the subscriber says. Nothing warns you about this.
  - To make the last file happen, drop the column on the subscriber, add it to the publication's column list, and update a row. No refresh is needed, and the apply worker stops with one ERROR line naming the column.
solution: |
  cd /home/learner/lab/fs-columns
  rm -f list.txt default.txt refused.txt missing.txt p.log s.log
  for d in s p; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p s
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  initdb -D s -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "unix_socket_directories = '/home/learner/lab/fs-columns'" >> p/postgresql.conf
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/fs-columns'" >> s/postgresql.conf
  pg_ctl -D p -l p.log -o "-p 5933" start
  pg_ctl -D s -l s.log -o "-p 5934" start
  export PGHOST=/home/learner/lab/fs-columns PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -p 5933 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  timeout 90 sh -c 'until psql -w -p 5934 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5933 -c "create table items (sku int primary key, name text, cost numeric(10,2))" -c "insert into items values (1, 'bolt', 4.50), (2, 'nut', 1.25), (3, 'washer', 0.75)" > /dev/null
  psql -w -q -p 5934 -c "create table items (sku int primary key, name text, cost numeric(10,2) default 9.99)" > /dev/null
  psql -w -q -p 5933 -c "create publication pub_i for table items (sku, name)" > /dev/null
  psql -w -p 5933 -tA -c "select (select attnames::text from pg_publication_tables where pubname = 'pub_i') || ' ' || (select prattrs::text from pg_publication_rel)" > list.txt
  psql -w -q -p 5934 -c "create subscription sub_i connection 'host=/home/learner/lab/fs-columns port=5933 dbname=postgres user=learner' publication pub_i" > /dev/null 2>&1
  timeout 120 sh -c 'until [ "$(psql -w -p 5934 -tAq -c "select count(*) from items")" = "3" ]; do sleep 1; done'
  psql -w -p 5934 -tA -c "select count(distinct cost)::text || ' ' || min(cost)::text from items" > default.txt
  psql -w -q -p 5933 -c "create publication pub_x for table items (name, cost)" > /dev/null
  psql -w -p 5933 -c "update items set name = 'bolt2' where sku = 1" > refused.txt 2>&1
  psql -w -q -p 5933 -c "drop publication pub_x" > /dev/null
  psql -w -q -p 5934 -c "alter table items drop column cost" > /dev/null
  psql -w -q -p 5933 -c "alter publication pub_i set table items (sku, name, cost)" > /dev/null
  psql -w -q -p 5933 -c "update items set name = 'bolt2' where sku = 1" > /dev/null
  timeout 120 sh -c 'until grep -q "missing replicated column" s.log; do sleep 1; done'
  grep -m1 "missing replicated column" s.log > missing.txt
  psql -w -q -p 5934 -c "drop subscription sub_i" > /dev/null
  pg_ctl -D s -m fast stop
  pg_ctl -D p -m fast stop
checks:
  - name: "the column list, by name and by number"
    run: cd /home/learner/lab/fs-columns && test -s list.txt && cat list.txt
    expect: |
      {sku,name} 1 2
  - name: "the column that was never sent"
    run: cd /home/learner/lab/fs-columns && test -s default.txt && cat default.txt
    expect: |
      1 9.99
  - name: "a list that cannot say which row"
    run: cd /home/learner/lab/fs-columns && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  cannot update table "items"
      DETAIL:  Column list used by the publication does not cover the replica identity.
  - name: "a column the subscriber has not got"
    run: cd /home/learner/lab/fs-columns && test -s missing.txt && cat missing.txt
    expect: |
      ERROR:  logical replication target relation "public.items" is missing replicated column: "cost"
```

```task
id: fs-change
title: Changing a filter, and what that does not fix
folder: /home/learner/lab/fs-change
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fs-change
  rm -f /home/learner/lab/fs-change/narrowed.txt /home/learner/lab/fs-change/hole.txt /home/learner/lab/fs-change/truncated.txt /home/learner/lab/fs-change/ored.txt
goal: |
  Build a publisher on port 5935 and a subscriber on port 5936 holding the same table t as the first task, a bigint primary key and a numeric amount and a thousand rows whose amounts run from nothing to two hundred and twenty five in steps of twenty five. Publish the rows over two hundred, widen the filter later, and record what the widening did and did not do. Write four files:

  1. `narrowed.txt` -- one line with the subscriber's count of a row written under the filter at 150.00 and its count of a row written at 250.00, in that order
  2. `hole.txt` -- one line with the publisher's count of rows matching the widened filter and the subscriber's total row count, taken after the filter has been widened, the subscription refreshed and one new matching row written
  3. `truncated.txt` -- the subscriber's row count after the publisher's table is truncated
  4. `ored.txt` -- one line with the id and the amount of a row below every filter, written after a second publication with no filter at all has been added to the subscription
hints:
  - To prove a row did not arrive, write a row that does match after it and wait for that one. A row that never comes has no event to wait for.
  - ALTER PUBLICATION ... SET TABLE t WHERE (...) changes the filter, and ALTER SUBSCRIPTION ... REFRESH PUBLICATION is what you run next. Neither of them goes back for rows that were skipped while the old filter was in force.
  - TRUNCATE is not a row change and has no row to test a filter against, so it travels whole.
  - A table in two publications is replicated when either filter matches, which makes one unfiltered publication the same as no filter at all. ALTER SUBSCRIPTION ... SET PUBLICATION takes the whole list.
solution: |
  cd /home/learner/lab/fs-change
  rm -f narrowed.txt hole.txt truncated.txt ored.txt p.log s.log
  for d in s p; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p s
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  initdb -D s -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "unix_socket_directories = '/home/learner/lab/fs-change'" >> p/postgresql.conf
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/fs-change'" >> s/postgresql.conf
  pg_ctl -D p -l p.log -o "-p 5935" start
  pg_ctl -D s -l s.log -o "-p 5936" start
  export PGHOST=/home/learner/lab/fs-change PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -p 5935 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  timeout 90 sh -c 'until psql -w -p 5936 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5935 -c "create table t (id bigint primary key, amount numeric(10,2))" -c "insert into t select g, (g % 10) * 25 from generate_series(1, 1000) g" > /dev/null
  psql -w -q -p 5936 -c "create table t (id bigint primary key, amount numeric(10,2))" > /dev/null
  psql -w -q -p 5935 -c "create publication pub_c for table t where (amount > 200)" > /dev/null
  psql -w -q -p 5936 -c "create subscription sub_c connection 'host=/home/learner/lab/fs-change port=5935 dbname=postgres user=learner' publication pub_c" > /dev/null 2>&1
  timeout 120 sh -c 'until [ "$(psql -w -p 5936 -tAq -c "select count(*) from t")" = "100" ]; do sleep 1; done'
  psql -w -q -p 5935 -c "insert into t values (1001, 150.00)" -c "insert into t values (1002, 250.00)" > /dev/null
  timeout 120 sh -c 'until [ "$(psql -w -p 5936 -tAq -c "select count(*) from t")" = "101" ]; do sleep 1; done'
  psql -w -p 5936 -tA -c "select (count(*) filter (where id = 1001))::text || ' ' || (count(*) filter (where id = 1002))::text from t" > narrowed.txt
  psql -w -q -p 5935 -c "alter publication pub_c set table t where (amount > 100)" > /dev/null
  psql -w -q -p 5936 -c "alter subscription sub_c refresh publication" > /dev/null
  psql -w -q -p 5935 -c "insert into t values (1003, 150.00)" > /dev/null
  timeout 120 sh -c 'until [ "$(psql -w -p 5936 -tAq -c "select count(*) from t")" = "102" ]; do sleep 1; done'
  printf '%s %s\n' "$(psql -w -p 5935 -tAq -c "select count(*) from t where amount > 100")" "$(psql -w -p 5936 -tAq -c "select count(*) from t")" > hole.txt
  psql -w -q -p 5935 -c "truncate t" > /dev/null
  timeout 120 sh -c 'until [ "$(psql -w -p 5936 -tAq -c "select count(*) from t")" = "0" ]; do sleep 1; done'
  psql -w -p 5936 -tA -c "select count(*) from t" > truncated.txt
  psql -w -q -p 5935 -c "create publication pub_plain for table t" > /dev/null
  psql -w -q -p 5936 -c "alter subscription sub_c set publication pub_c, pub_plain" > /dev/null
  psql -w -q -p 5935 -c "insert into t values (2001, 1.00)" > /dev/null
  timeout 120 sh -c 'until [ "$(psql -w -p 5936 -tAq -c "select count(*) from t")" = "1" ]; do sleep 1; done'
  psql -w -p 5936 -tA -c "select id::text || ' ' || amount::text from t" > ored.txt
  psql -w -q -p 5936 -c "drop subscription sub_c" > /dev/null
  pg_ctl -D s -m fast stop
  pg_ctl -D p -m fast stop
checks:
  - name: "the row the filter did not match"
    run: cd /home/learner/lab/fs-change && test -s narrowed.txt && cat narrowed.txt
    expect: |
      0 1
  - name: "what a refresh will not fix"
    run: cd /home/learner/lab/fs-change && test -s hole.txt && cat hole.txt
    expect: |
      503 102
  - name: "a truncate takes the lot"
    run: cd /home/learner/lab/fs-change && test -s truncated.txt && cat truncated.txt
    expect: |
      0
  - name: "one unfiltered publication is enough"
    run: cd /home/learner/lab/fs-change && test -s ored.txt && cat ored.txt
    expect: |
      2001 1.00
```
