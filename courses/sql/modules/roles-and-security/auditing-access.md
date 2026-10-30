---
id: auditing-access
title: Auditing access
summary: Record who read and changed what with the server log, a trigger and an event trigger, and measure exactly what each of the three cannot see.
minutes: 60
objectives:
  - Turn on statement and connection logging, and read what the server writes about who ran what
  - Name the four things the statement log does not record, each one measured
  - Write an audit trigger that records the row values and the role, and make it work for a role with no privilege on the audit table
  - Explain why a trigger's audit row disappears on a rollback and the log line does not
  - Catch truncate and schema changes, which an ordinary row trigger never sees
  - Say which account a MySQL trigger thinks is running it, and why it is usually the wrong one
---

The previous lesson built a role with exactly the privileges its queries need. This one is about the question that comes next, which is what actually happened: who connected, what they ran, which rows changed, and when.

There are three mechanisms and none of them answers the whole question. The server log records statements as text, which means it sees reads as well as writes and sees them even when they fail, and it does not see values that were substituted in or rows that were affected. A trigger records rows, which means it sees the old and new values of everything that changed and cannot see a read at all. An event trigger records schema changes, which neither of the other two usefully captures.

Each of them also has a specific blind spot that matters more than its general limitations, and this lesson measures all three. The log cannot see inside a function. A trigger's audit rows are part of the transaction that wrote them, so a rollback takes the evidence with it. And in MySQL, a trigger asking who is running it gets the wrong answer by default.

## The lab

One cluster on port 5987 whose log line prefix has been set to the role and the database and nothing else, so that every line in this lesson is reproducible, and a second MySQL server of its own on port 3307 with its general log turned on, which the course server's cannot be. A database called `shop`, a schema called `app` with one table of three rows in it, and a role called `app` that may read and write that table.

```console runnable
$ psql -c "select name, setting from pg_settings where name in ('log_statement', 'log_connections', 'log_disconnections', 'log_line_prefix', 'log_min_duration_statement', 'log_parameter_max_length') order by 1"
            name            | setting  
----------------------------+----------
 log_connections            | 
 log_disconnections         | off
 log_line_prefix            | [%u@%d] 
 log_min_duration_statement | -1
 log_parameter_max_length   | -1
 log_statement              | none
(6 rows)
```

Six settings and that is most of what the server offers. Every one of them is at its default: no statement logging, no connection logging, a line prefix, no duration threshold, and a parameter length of minus one meaning parameters are logged in full when there are any.

```console runnable
$ psql -tAc "select count(*) from pg_available_extensions where name like 'pgaudit%'"
0
```

And zero, which is worth knowing before going any further. The serious auditing tool for Postgres is an extension called pgaudit which can log by object and by privilege class rather than by statement text, and it is not part of the base installation, so everything in the Postgres half of this lesson is what you have when you cannot install anything.

```console runnable
$ psql -c "select count(*) as items, (select count(*) from pg_roles where rolname = 'app') as the_role from app.items"
 items | the_role 
-------+----------
     3 |        1
(1 row)
```

```console runnable
$ grep -c 'statement:' pg.log
0
```

Three rows, one role, and not a single statement in the log, because the default is to log none.

## What the server writes down by itself

```console runnable
$ psql -c "alter system set log_statement = 'mod'"
ALTER SYSTEM
```

```console runnable
$ psql -tAc "select pg_reload_conf()"
t
```

```console runnable
$ until [ "$(psql -tAc "show log_statement")" = "mod" ]; do sleep 1; done
```

The system-wide form writes the setting into a file beside the configuration file and the reload makes the server read it, which is the right way to change this on a running server. The wait loop is there because a reload returns before the server has acted on it.

```console runnable
$ cp pg.log b1.log
```

```console runnable
$ psql -U app -tAc "select count(*) from app.items"
3
```

```console runnable
$ psql -U app -c "insert into app.items values (4, 'd-4', 7.00)"
INSERT 0 1
```

```console runnable
$ psql -U app -c "update app.items set price = 8.00 where id = 4"
UPDATE 1
```

```console runnable
$ psql -U app -c "delete from app.items where id = 4"
DELETE 1
```

```console runnable
$ until [ "$(grep -c 'statement:' pg.log)" -ge "$(( $(grep -c 'statement:' b1.log) + 3 ))" ]; do sleep 1; done
```

```console runnable
$ grep 'statement:' pg.log | tail -4
[app@shop] LOG:  statement: insert into app.items values (4, 'd-4', 7.00)
[app@shop] LOG:  statement: update app.items set price = 8.00 where id = 4
[app@shop] LOG:  statement: delete from app.items where id = 4
```

Three lines for four statements. The setting named `mod` means log statements that modify data, so the three writes are there with the role and the database in front of each one, and the read is not.

```console runnable
$ grep -c 'select count(\*) from app.items' pg.log
0
```

Zero occurrences of the select, confirmed rather than assumed. For an audit that has to answer who read what, `mod` is the wrong setting, and it is the one most installations use because the other one is expensive.

```console runnable
$ psql -c "alter system set log_statement = 'all'"
ALTER SYSTEM
```

```console runnable
$ psql -tAc "select pg_reload_conf()"
t
```

```console runnable
$ until [ "$(psql -tAc "show log_statement")" = "all" ]; do sleep 1; done
```

```console runnable
$ cp pg.log b2.log
```

```console runnable
$ psql -U app -tAc "select count(*) from app.items"
3
```

```console runnable
$ until [ "$(grep -c 'statement:' pg.log)" -gt "$(grep -c 'statement:' b2.log)" ]; do sleep 1; done
```

```console runnable
$ grep 'statement: select count' pg.log | tail -1
[app@shop] LOG:  statement: select count(*) from app.items
```

Now the read is there too. That is the whole of the statement log: two settings, one of which logs writes and one of which logs everything, with the second one writing a line for every statement every session runs including the ones a connection pool sends to check that the connection is alive.

## What the statement log does not say

Four things, and each of them is the reason somebody has had to say that the logs were on and did not help.

The first is the one that surprises people, because it is not a limitation of the setting but of what a statement is.

```console runnable
$ psql -c "create function app.add_item(integer, text) returns void as 'insert into app.items values (\$1, \$2, 1.00)' language sql"
CREATE FUNCTION
```

```console runnable
$ psql -c "grant execute on function app.add_item(integer, text) to app"
GRANT
```

```console runnable
$ cp pg.log b3.log
```

```console runnable
$ psql -U app -c "select app.add_item(5, 'e-5')"
 add_item 
----------
 
(1 row)
```

```console runnable
$ until [ "$(grep -c 'statement:' pg.log)" -gt "$(grep -c 'statement:' b3.log)" ]; do sleep 1; done
```

```console runnable
$ grep 'statement:' pg.log | tail -1
[app@shop] LOG:  statement: select app.add_item(5, 'e-5')
```

One line, and it is the call. The function inserted a row and the insert is not in the log.

```console runnable
$ grep -c "insert into app.items values (5" pg.log
0
```

Zero. The statement log records statements the client sent, and a statement inside a function body was never sent by a client, so with everything logged the server still has no record of what that function did. Which means that an application whose writes all go through functions, which is a perfectly ordinary way to build one, produces a statement log that says a function was called and nothing about the rows it changed.

The second is the number of rows.

```console runnable
$ cp pg.log b4.log
```

```console runnable
$ psql -U app -c "update app.items set price = 9.00 where price < 100"
UPDATE 4
```

```console runnable
$ psql -U app -c "update app.items set price = 9.00 where price > 1000"
UPDATE 0
```

```console runnable
$ until [ "$(grep -c 'update app.items set price = 9.00' pg.log)" -ge "$(( $(grep -c 'update app.items set price = 9.00' b4.log) + 2 ))" ]; do sleep 1; done
```

```console runnable
$ grep 'update app.items set price = 9.00' pg.log | tail -2
[app@shop] LOG:  statement: update app.items set price = 9.00 where price < 100
[app@shop] LOG:  statement: update app.items set price = 9.00 where price > 1000
```

Two identical lines for two statements, one of which changed three rows and one of which changed none. The log records what was asked, not what happened, so a statement that found nothing and a statement that rewrote the table look the same. The command tags that said `UPDATE 3` and `UPDATE 0` went to the client and were never written down.

The third is that the log says what was sent rather than what was meant: when a client uses the extended protocol the statement text holds placeholders and the values arrive in a separate detail line, which can be truncated or turned off with the parameter length setting, so a log can hold a statement whose effect cannot be reconstructed from it.

The fourth is who, when the application connects as one role. Every line so far has said `app` because that is the role in the connection, and if six people use an application that connects as `app` then the log says `app` six times. Nothing the server can see distinguishes them, and the fix has to come from the application, which is a section further down.

## Connections

The other half of what the server records has nothing to do with statements.

```console runnable
$ psql -c "alter system set log_connections = 'all'"
ALTER SYSTEM
```

```console runnable
$ psql -c "alter system set log_disconnections = on"
ALTER SYSTEM
```

```console runnable
$ psql -tAc "select pg_reload_conf()"
t
```

```console runnable
$ until [ "$(psql -tAc "show log_disconnections")" = "on" ]; do sleep 1; done
```

```console runnable
$ cp pg.log b5.log
```

```console runnable
$ psql -U app -tAc "select 1"
1
```

```console runnable
$ until [ "$(grep -c 'disconnection:' pg.log)" -gt "$(grep -c 'disconnection:' b5.log)" ]; do sleep 1; done
```

```console runnable
$ grep -E 'connection received|connection authenticated|connection authorized|disconnection:' pg.log | tail -4 | sed -E 's/session time: [0-9:.]+/session time: <how long it lasted>/'
[[unknown]@[unknown]] LOG:  connection received: host=[local]
[app@shop] LOG:  connection authenticated: user="app" method=trust (/home/learner/lab/au9/d/pg_hba.conf:1)
[app@shop] LOG:  connection authorized: user=app database=shop application_name=psql
[app@shop] LOG:  disconnection: session time: <how long it lasted> user=app database=shop host=[local]
```

Four lines for one session, which is the part of the audit the statement log cannot give you at all. The first is written before the server knows who is asking, which is why its prefix has the unknown role and the unknown database in it. The second names the authentication method and the file and the line number of the record that matched, which is the pg_hba reading of the sixth lesson of this module arriving in the log by itself. The third names the role and the database and the application name the client sent. And the fourth is written at the end with the length of the session in it, which has been masked here because it is different every time.

These two settings cost almost nothing, because a session logs four lines however long it lives and however many statements it runs, which makes them the first thing to turn on and the last thing to turn off.

## A trigger

The other mechanism records rows rather than statements, which is a different question with a different answer. The mechanics of writing one are the subject of [[triggers]]; what matters here is what it can and cannot see.

```console runnable
$ psql -c "create table app.audit (id serial primary key, at timestamptz not null default now(), who text, act text, row jsonb)"
CREATE TABLE
```

An ordinary table with a timestamp that defaults to the transaction's start, the role, the kind of change, and the row itself as a document, which is the shape every audit table in this style has.

```console runnable
$ psql -c "create function app.note_change() returns trigger as 'begin insert into app.audit (who, act, row) values (session_user, tg_op, case when tg_op = ''DELETE'' then to_jsonb(old) else to_jsonb(new) end); return null; end' language plpgsql"
CREATE FUNCTION
```

```console runnable
$ psql -c "create trigger t_items after insert or update or delete on app.items for each row execute function app.note_change()"
CREATE TRIGGER
```

The function reads the two record variables the server gives a row trigger and writes whichever of them exists, since a delete has no new row and an insert has no old one. Returning null from an after trigger is the convention, because nothing is going to look at what it returns.

```console runnable
$ psql -U app -c "insert into app.items values (6, 'f-6', 2.00)" 2>&1
ERROR:  permission denied for table audit
CONTEXT:  SQL statement "insert into app.audit (who, act, row) values (session_user, tg_op, case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end)"
PL/pgSQL function note_change() line 1 at SQL statement
```

And the first attempt fails, which is the thing to know before writing one of these. The trigger body runs as the role that ran the statement, the role has no privilege on the audit table, and the error comes back to the client with the function's own statement in the context lines. An application that cannot write its own audit row cannot write anything.

```console runnable
$ psql -c "alter function app.note_change() security definer"
ALTER FUNCTION
```

```console runnable
$ psql -U app -c "insert into app.items values (6, 'f-6', 2.00)"
INSERT 0 1
```

The marking is the fix, and it is the same marking the fourth lesson of this module warned about at length: the body now runs with the function owner's privileges rather than the caller's. Here that is exactly what is wanted, because the point of an audit table is that the role being audited cannot write to it directly, and a definer function is the only way to let it write one row through a path it does not control.

```console runnable
$ psql -c "select who, act, row from app.audit order by id"
 who |  act   |                  row                   
-----+--------+----------------------------------------
 app | INSERT | {"id": 6, "sku": "f-6", "price": 2.00}
(1 row)
```

The role, the operation, and the row as it now stands. That is already more than the statement log has: the values are in it rather than in a statement that produced them.

```console runnable
$ psql -c "truncate app.audit"
TRUNCATE TABLE
```

```console runnable
$ psql -U app -c "update app.items set price = price + 1 where id <= 3"
UPDATE 3
```

```console runnable
$ psql -tAc "select count(*) from app.audit"
3
```

```console runnable
$ psql -c "select act, row ->> 'id' as id, row ->> 'price' as price from app.audit order by id"
  act   | id | price 
--------+----+-------
 UPDATE | 1  | 10.00
 UPDATE | 2  | 10.00
 UPDATE | 3  | 10.00
(3 rows)
```

Three rows changed, three audit rows, one per row rather than one per statement, with the new value of each. This is the thing a trigger gives you that nothing else does, and it is also what makes an audit trigger expensive on a bulk update, because a statement that rewrites a million rows writes a million audit rows inside the same transaction.

## The rollback that takes the evidence

This is the measurement the lesson exists for, and it is the one difference between the two mechanisms that cannot be worked around.

```console runnable
$ psql -c "truncate app.audit"
TRUNCATE TABLE
```

```console runnable
$ cp pg.log b6.log
```

```console runnable
$ psql -U app -c "begin" -c "delete from app.items where id = 1" -c "rollback"
BEGIN
DELETE 1
ROLLBACK
```

```console runnable
$ psql -tAc "select count(*) from app.audit"
0
```

Zero. The delete ran, the trigger fired, the audit row was written, and the rollback undid all three, because the audit row was written by the same transaction as the change it was recording and a transaction is all or nothing. The row that was deleted is back and there is no record that anybody tried.

```console runnable
$ until [ "$(grep -c 'delete from app.items where id = 1' pg.log)" -gt "$(grep -c 'delete from app.items where id = 1' b6.log)" ]; do sleep 1; done
```

```console runnable
$ grep -c 'delete from app.items where id = 1' pg.log
1
```

And the log has it, because the log is written by the server as the statement runs and is not part of the transaction at all.

So the two mechanisms fail in opposite directions. A trigger records exactly what changed and loses every attempt that was rolled back, which includes every attempt that failed and every attempt somebody abandoned. The log records every attempt and cannot tell you which of them took effect. An audit that has to answer both questions needs both, and the way to get a trigger's detail outside the transaction is to write it somewhere the transaction does not reach, which means another connection, which means an extension.

## What a trigger cannot see

```console runnable
$ psql -c "create trigger t_read after select on app.items for each row execute function app.note_change()" 2>&1
ERROR:  syntax error at or near "select"
LINE 1: create trigger t_read after select on app.items for each row...
                                    ^
```

There is no such thing. The grammar has no select trigger, and the reason is that a trigger is part of the write path, so there is nowhere to put one. Reads can only be audited by the log or by a view with a function in it, and no arrangement of triggers will do it.

```console runnable
$ psql -c "truncate app.audit"
TRUNCATE TABLE
```

```console runnable
$ psql -c "truncate app.items"
TRUNCATE TABLE
```

```console runnable
$ psql -tAc "select count(*) from app.audit"
0
```

The table was emptied and the audit table is empty too. A truncate is not a row operation, it does not fire row triggers, and the previous lesson established that it is also not stopped by a policy. So a role holding truncate can empty a table with the audit trigger in place and leave nothing behind.

```console runnable
$ psql -c "create function app.note_trunc() returns trigger as 'begin insert into app.audit (who, act, row) values (session_user, tg_op, null); return null; end' language plpgsql security definer"
CREATE FUNCTION
```

```console runnable
$ psql -c "create trigger t_trunc after truncate on app.items for each statement execute function app.note_trunc()"
CREATE TRIGGER
```

```console runnable
$ psql -c "insert into app.items values (1, 'a-1', 1.00), (2, 'b-2', 2.00)"
INSERT 0 2
```

```console runnable
$ psql -c "truncate app.audit"
TRUNCATE TABLE
```

```console runnable
$ psql -c "truncate app.items"
TRUNCATE TABLE
```

```console runnable
$ psql -c "select who, act, row from app.audit"
   who   |   act    | row 
---------+----------+-----
 learner | TRUNCATE | 
(1 row)
```

One row with no values in it, which is all a truncate trigger can give you because there were no rows to pass it. It fires once per statement rather than once per row, which is why it needs the statement-level form, and it is the piece people forget: an audit trigger without a truncate trigger beside it has a hole in it exactly the size of the table.

## Who the trigger thinks you are

The log says `app` and so does the trigger, because that is the role in the connection. The application knows better, and there is a way for it to say so.

```console runnable
$ psql -c "create or replace function app.note_change() returns trigger as 'begin insert into app.audit (who, act, row) values (coalesce(current_setting(''app.actor'', true), session_user), tg_op, to_jsonb(new)); return null; end' language plpgsql security definer"
CREATE FUNCTION
```

```console runnable
$ psql -c "truncate app.audit"
TRUNCATE TABLE
```

```console runnable
$ psql -U app -c "set app.actor = 'alice'" -c "insert into app.items values (7, 'g-7', 3.00)"
SET
INSERT 0 1
```

```console runnable
$ psql -U app -c "insert into app.items values (8, 'h-8', 4.00)"
INSERT 0 1
```

```console runnable
$ psql -c "select who, act from app.audit order by id"
  who  |  act   
-------+--------
 alice | INSERT
 app   | INSERT
(2 rows)
```

Two rows, one naming a person and one naming the role. The setting is an ordinary session parameter in a namespace the server does not use, set by the client, and the second argument to the reading function asks for a null rather than an error when nothing has set it, so the trigger falls back to the role.

This is the standard way to get a human name into an audit trail from an application behind a connection pool, and the thing to be clear about is what it is worth. The value is whatever the client said. A session that forgets to set it is recorded as the role, which is honest, and a session that sets it to somebody else's name is recorded as that person, which is not. It is a record of what the application claimed, which is useful when the application is trusted and worthless as evidence against it.

## Schema changes need a third mechanism

Neither of the first two sees a schema change usefully. The statement log has the text of the statement if everything is being logged, and a row trigger on a table knows nothing about the table being altered under it.

```console runnable
$ psql -c "create table app.ddl_audit (who text, tag text, obj text)"
CREATE TABLE
```

```console runnable
$ psql -c "create function app.note_ddl() returns event_trigger as 'declare r record; begin for r in select * from pg_event_trigger_ddl_commands() loop insert into app.ddl_audit values (session_user, r.command_tag, r.object_identity); end loop; end' language plpgsql"
CREATE FUNCTION
```

```console runnable
$ psql -c "create event trigger t_ddl on ddl_command_end execute function app.note_ddl()"
CREATE EVENT TRIGGER
```

```console runnable
$ psql -c "create table app.t2 (id int)"
CREATE TABLE
```

```console runnable
$ psql -c "select * from app.ddl_audit"
   who   |     tag      |  obj   
---------+--------------+--------
 learner | CREATE TABLE | app.t2
(1 row)
```

The role, the command tag, and the identity of the object, written by a trigger that fires on the end of any data definition statement in the database, which is the kind of trigger [[event-triggers-and-rules]] is about. The function it calls reads a set-returning function that exists only inside such a trigger and returns one row per object the statement touched, which matters because one statement can touch several.

```console runnable
$ psql -c "insert into app.t2 values (1)"
INSERT 0 1
```

```console runnable
$ psql -tAc "select count(*) from app.ddl_audit"
1
```

And it does not fire for data, which is the division of labour: an event trigger for the schema, a row trigger for the rows, the log for the attempts. Two things to know about it are that it is per database rather than per cluster, so a cluster with four databases needs four of them, and that creating one requires a superuser, which makes it the one mechanism in this lesson an application owner cannot set up for itself.

## The same job in MySQL

The two mechanisms are both here and the general log is the one that is different, because it is not a file by default on this instance but a table, which makes it queryable.

```console runnable
$ mysql -S my/my.sock -u root -NB -e "select @@general_log as on_off, @@log_output as destination"
1	TABLE
```

```console runnable
$ mysql -S my/my.sock -u root -e "truncate table mysql.general_log"
```

```console runnable
$ MYSQL_PWD=labpass mysql -S my/my.sock -u app shop -NB -e "select count(*) from items"
3
```

```console runnable
$ MYSQL_PWD=labpass mysql -S my/my.sock -u app shop -e "insert into items values (4, 'd-4', 7.00)"
```

```console runnable
$ mysql -S my/my.sock -u root -t -e "select user_host, command_type, argument from mysql.general_log where user_host like 'app%' order by event_time, thread_id"
+-------------------------+--------------+-------------------------------------------+
| user_host               | command_type | argument                                  |
+-------------------------+--------------+-------------------------------------------+
| app[app] @ localhost [] | Query        | select @@version_comment limit 1          |
| app[app] @ localhost [] | Query        | select count(*) from items                |
| app[app] @ localhost [] | Quit         |                                           |
| app[app] @ localhost [] | Query        | select @@version_comment limit 1          |
| app[app] @ localhost [] | Query        | insert into items values (4, 'd-4', 7.00) |
| app[app] @ localhost [] | Quit         |                                           |
+-------------------------+--------------+-------------------------------------------+
```

Six rows for two statements, which is the first thing to know about it. Every connection asks the server for its version banner before it runs anything, every disconnection is recorded as its own entry, and the two statements that were actually wanted are in among them. The account is in a single column as the account the server matched, the account the client asked to be, and the client host, which is more than the Postgres prefix gives you and in a shape that is harder to filter.

It logs everything, with no setting equivalent to the Postgres one that logs only writes, so the choice on a real server is all of it or none of it. On a busy server that is the reason this is off by default and the reason it is a table here only because the lesson turned it into one.

```console runnable
$ MYSQL_PWD=labpass mysql -S my/my.sock -u app -e "select count(*) from mysql.general_log" 2>&1
ERROR 1142 (42000) at line 1: SELECT command denied to user 'app'@'localhost' for table 'general_log'
```

Which is the thing to check if you ever put it in a table: the log of what every account did is a table like any other, and the account being audited must not be able to read it, let alone empty it.

```console runnable
$ mysql -S my/my.sock -u root -t -e "select schema_name, digest_text, count_star from performance_schema.events_statements_summary_by_digest where digest_text like 'SELECT COUNT%FROM%items%'"
+-------------+---------------------------------+------------+
| schema_name | digest_text                     | count_star |
+-------------+---------------------------------+------------+
| shop        | SELECT COUNT ( * ) FROM `items` |          1 |
+-------------+---------------------------------+------------+
```

The other reading worth having is the digest table, which is not an audit trail but a count. One row per statement shape with the literals replaced, so it answers which statements ran and how often and says nothing about who or when. It is the right tool for finding a query nobody knew the application was making, which is the subject of [[monitoring]], and the wrong tool for an audit, and it is on by default where the general log is not.

```console runnable
$ mysql -S my/my.sock -u root -NB -e "select count(*) from information_schema.plugins where plugin_name like '%audit%'"
0
```

And there is no audit plugin here, which in MySQL is the piece that does the job properly: the commercial audit plugin and the ones that ship with the forks write a filtered, per-account log without the general log's cost. On an instance without one, auditing in MySQL is the general log or a trigger.

```console runnable
$ mysql -S my/my.sock -u root shop -e "create table audit_log (who varchar(80), act varchar(10), id int)"
```

```console runnable
$ mysql -S my/my.sock -u root shop -e "create trigger t_del after delete on items for each row insert into audit_log values (current_user(), 'DELETE', old.id)"
```

```console runnable
$ MYSQL_PWD=labpass mysql -S my/my.sock -u app shop -e "delete from items where id = 4"
```

```console runnable
$ mysql -S my/my.sock -u root shop -t -e "select * from audit_log"
+----------------+--------+------+
| who            | act    | id   |
+----------------+--------+------+
| root@localhost | DELETE |    4 |
+----------------+--------+------+
```

Which is wrong, and is the single sharpest thing in the MySQL half. The account that ran the delete was the application one, and the trigger recorded the administrative one, because a trigger body in MySQL runs with the privileges of the account that defined it and the function that names the privilege-holding account returns the definer. The previous lesson measured the same pair of functions on a view; a trigger behaves the same way, and the consequence here is worse because a view returning the wrong rows is noticed and an audit trail naming the wrong account is believed.

```console runnable
$ mysql -S my/my.sock -u root shop -e "drop trigger t_del"
```

```console runnable
$ mysql -S my/my.sock -u root shop -e "create trigger t_del after delete on items for each row insert into audit_log values (user(), 'DELETE', old.id)"
```

```console runnable
$ mysql -S my/my.sock -u root shop -e "truncate audit_log"
```

```console runnable
$ MYSQL_PWD=labpass mysql -S my/my.sock -u app shop -e "delete from items where id = 3"
```

```console runnable
$ mysql -S my/my.sock -u root shop -t -e "select * from audit_log"
+---------------+--------+------+
| who           | act    | id   |
+---------------+--------+------+
| app@localhost | DELETE |    3 |
+---------------+--------+------+
```

The other function is the one that answers who connected, and it is not affected by the definer, so an audit trigger in MySQL uses that one. The rule is short enough to remember: the privilege-holding account for a privilege question, the connected account for an audit question.

```console runnable
$ MYSQL_PWD=labpass mysql -S my/my.sock -u app shop -e "truncate items" 2>&1
ERROR 1142 (42000) at line 1: DROP command denied to user 'app'@'localhost' for table 'items'
```

```console runnable
$ mysql -S my/my.sock -u root shop -e "truncate items"
```

```console runnable
$ mysql -S my/my.sock -u root shop -NB -e "select count(*) as audit_rows, (select count(*) from items) as items from audit_log"
1	0
```

And the same hole as in Postgres, with the difference that in MySQL the account was refused because a truncate is checked against the drop privilege, which the previous lesson established. The administrative account truncated it instead and the audit table still holds one row from the earlier delete and the item table is empty, which is the measurement: a truncate emptied the table and the trigger did not fire, because row triggers are not statement triggers and MySQL has no statement-level trigger to add. There is no fix for this in MySQL other than not granting the privilege.

## And in SQLite

```console runnable
$ sqlite3 shop.db "select current_user" 2>&1
Error: in prepare, no such column: current_user
  select current_user
         ^--- error here
```

There is no account, so there is nothing for an audit trail to record, and the reading that would give you a name is not an error about privileges but an error about a column that does not exist.

```console runnable
$ sqlite3 shop.db "create table audit_log (act text, id int); create trigger t_del after delete on items begin insert into audit_log values ('DELETE', old.id); end;"
```

```console runnable
$ sqlite3 shop.db "delete from items where id = 2; select * from audit_log;"
DELETE|2
```

The trigger works, because a trigger is just a rule attached to a table and needs nobody to be logged in. What it records is what changed, which is the useful half, and it cannot record who, because the only who there is lives outside the file.

```console runnable
$ stat -c '%a %U %n' shop.db
644 learner shop.db
```

So an audit trail for a SQLite database is a trigger for the what and the operating system for the who, which means the process that opened the file, which means that if two people share one account then the file cannot tell them apart. Every SQLite section of this module has ended on the file's mode and this one ends there too: the audit question in SQLite is answered by whatever wrote down who ran the program.

## What to remember

The statement log and a trigger answer different questions. The log records attempts, including the ones that failed and the ones that were rolled back, and does not tell you what changed. A trigger records what changed and loses everything that did not commit.

`log_statement = 'mod'` logs data-changing statements and not reads, `'all'` logs everything including the select, and neither of them logs a statement that runs inside a function body.

A log line is the statement text, so two updates that changed three rows and no rows produce identical lines and the log cannot tell you which was which.

Connection logging is separate from statement logging and comes in four lines, with the authenticated line naming the file and line number of the rule that matched, which is the reading to use when somebody asks how an account got in.

An audit trigger's function needs `security definer`, or the audited role is refused on the audit table and the statement it was auditing fails with it.

An audit row written by a trigger is inside the transaction, so a rollback takes the evidence with it while the log keeps the attempt.

There is no select trigger, so reads can only be audited by the log.

A row trigger does not fire for a truncate. A statement-level `after truncate` trigger catches it and can record only that it happened, and without one the audit trail has a hole the size of the table.

`coalesce(current_setting('app.actor', true), session_user)` gets a human name from the application into the audit row, and it records what the application claimed rather than what happened.

Schema changes need an event trigger, which fires on any data definition statement in the database, is created only by a superuser, and is per database rather than per cluster.

MySQL's general log records every statement with no way to narrow it to writes, records the version banner and the disconnection of every connection as entries of their own, and must not be readable by the account being audited.

A MySQL trigger body runs as its definer, so an audit trigger must use the connected-account function and not the privilege-holding one.

MySQL has no statement-level trigger, so the truncate hole there has no fix other than not granting the privilege, which in MySQL means not granting drop.

SQLite has no account to record, so an audit trail there is a trigger for what changed and the operating system for who did it.

```quiz
id: au-q1
question: An audit has to answer who read which customer records. Which statement logging setting can do it?
options:
  - text: Only the one that logs everything, since the setting for modifications does not log a select at all
    correct: true
    explain: The setting named for modifications logs inserts, updates and deletes, so a read leaves no line anywhere and the count of its occurrences in the log is zero.
  - text: The one for modifications, since a select of restricted data counts as access
    why: That setting logs data-changing statements only, and a select is not one.
  - text: Either, since the difference between them is only how much they write
    why: The difference is which statements are written down, and reads are in only one of the two.
  - text: Neither, since reads are recorded by the connection settings instead
    why: Connection logging records sessions, not statements.
```
```quiz
id: au-q2
question: An application does all its writing through functions. With everything logged, what does the statement log hold for one of those calls?
options:
  - text: The call and nothing else, because the statements inside the body were never sent by a client
    correct: true
    explain: The statement log records what clients send, so a function that changes twenty rows leaves one line naming the function and no record of what it did.
  - text: The call and each statement the body ran, since logging is done by the executor
    why: A grep for the body's statement in the log returns zero.
  - text: Only the statements inside the body, since the call itself produced no rows
    why: The call is logged like any other statement the client sent.
  - text: Nothing, since a function call is not a data-changing statement
    why: With everything logged the call is there.
```
```quiz
id: au-q3
question: Two update statements with the same text ran, one changing three rows and one changing none. What does the log show?
options:
  - text: Two identical lines, because the log records what was asked rather than what happened
    correct: true
    explain: The row counts went to the client in the command tag and were never written down, so a statement that found nothing and one that rewrote the table look the same in the log.
  - text: Two lines with the row count appended to each
    why: The log line is the statement text, with no result in it.
  - text: One line, since the server collapses repeated statements
    why: Every statement gets its own line.
  - text: Two lines, the second marked as having changed nothing
    why: Nothing in a statement log line reports the outcome.
```
```quiz
id: au-q4
question: An audit trigger's function is refused on the audit table when the audited role runs a statement, and the statement fails with it. What fixes it?
options:
  - text: Marking the function as a security definer so its body runs with the owner's privileges
    correct: true
    explain: That is the only way to let a role write one audit row through a path it does not control, which is the point of an audit table the role cannot write to directly.
  - text: Granting the audited role insert on the audit table
    why: That works and defeats the purpose, since the role can then write its own audit rows and delete them.
  - text: Making the trigger a statement-level trigger instead of a row trigger
    why: The level of the trigger has nothing to do with whose privileges its body runs with.
  - text: Returning null from the trigger function
    why: Returning null is already the convention for an after trigger and changes no privilege.
```
```quiz
id: au-q5
question: A role deletes a row inside a transaction and rolls it back. What does the audit trail hold afterwards?
options:
  - text: A log line for the delete and no audit row, because the audit row was part of the transaction
    correct: true
    explain: The log is written by the server as the statement runs and survives the rollback, while the trigger's row was undone with everything else the transaction did.
  - text: Both, since the trigger fired and the row was written
    why: The row was written and then rolled back with the change it was recording.
  - text: Neither, since nothing was committed
    why: The log line is not part of the transaction and stays.
  - text: An audit row and no log line, since the statement had no effect
    why: The statement was sent and logged whatever happened to it afterwards.
```
```quiz
id: au-q6
question: Reads have to be audited and the installation has no extensions. What will a trigger do for you?
options:
  - text: Nothing, because there is no trigger that fires on a select
    correct: true
    explain: A trigger is part of the write path, so the grammar has no select trigger and reads can only be audited by the statement log.
  - text: A row trigger fires on a select if it is declared for each statement
    why: The statement level changes how often a trigger fires, not which commands it fires on.
  - text: A before trigger can see a read where an after trigger cannot
    why: Neither timing has a select to attach to.
  - text: A trigger on the audit table records reads of the audited table
    why: A read of one table causes no write anywhere.
```
```quiz
id: au-q7
question: A role holding truncate empties an audited table. What does the row trigger record?
options:
  - text: Nothing, since a truncate is not a row operation and does not fire row triggers
    correct: true
    explain: A statement-level trigger declared for truncate catches it and can record only that it happened, because there were no rows to pass it.
  - text: One row per row removed, as a delete would
    why: A truncate does not pass rows to a trigger, which is why it is fast.
  - text: One row naming the statement
    why: A row trigger does not fire at all, so there is nothing to record it.
  - text: Nothing, and there is no way to catch it in either engine
    why: Postgres has a statement-level truncate trigger, although MySQL does not.
```
```quiz
id: au-q8
question: Somebody has to be able to say which tables were created or altered last month. Which mechanism records it?
options:
  - text: An event trigger, which fires at the end of any data definition statement in the database
    correct: true
    explain: It is created only by a superuser and is per database rather than per cluster, so a cluster with four databases needs four of them.
  - text: A row trigger on the system catalog that holds the table list
    why: A trigger cannot be created on a system catalog.
  - text: The statement log, which records a create table like anything else
    why: It records the statement text when everything is logged, which is a record of attempts and not of what exists.
  - text: An event trigger, which applies to the whole cluster once created
    why: An event trigger lives in one database.
```
```quiz
id: au-q9
question: A MySQL audit trigger records the administrative account for a delete the application account ran. Why?
options:
  - text: The trigger body runs as its definer, so the function naming the privilege-holding account returns the definer
    correct: true
    explain: The other function names the account that connected and is not affected by the definer, which makes it the one an audit trigger has to use.
  - text: The application account has no privilege on the audit table, so the server substituted the owner
    why: A missing privilege would produce a refusal, not a different name in the row.
  - text: MySQL records the account that created the table being audited
    why: The table's creator is not involved in either reading.
  - text: The two functions mean the same thing and the row is simply wrong
    why: They answer two different questions and only one of them is wrong here.
```

```task
id: au-log
title: What the log says and does not say
folder: /home/learner/lab/au-log
timeout: 300
setup: |
  mkdir -p /home/learner/lab/au-log
  rm -f /home/learner/lab/au-log/writes.txt /home/learner/lab/au-log/read.txt /home/learner/lab/au-log/inside.txt /home/learner/lab/au-log/conn.txt
goal: |
  Build a cluster on port 6031 whose log line prefix is the role and the database in brackets, which trusts every role over its socket, which logs data-changing statements only, and which logs connections and disconnections. Create a role app that can log in, a database shop, a schema app holding a table items with an integer key and a text sku column and three rows, and a function app.add_item taking an integer and a text that inserts one row. Grant the application role usage on the schema, select and insert and update on the table, and execute on the function.

  Then measure what the log holds, as the application role throughout.

  Produce four files:

  1. `writes.txt` -- the two statement log lines for an insert and an update the role ran, in that order
  2. `read.txt` -- the number of log lines holding the role's select, which is one number
  3. `inside.txt` -- two numbers, the number of log lines holding the call of the function and the number holding the insert inside its body, measured with every statement logged
  4. `conn.txt` -- the authenticated and authorized lines for one of the role's sessions, with whatever is in brackets after the method replaced by the words the matching record in brackets

  Wait for the log rather than sleeping, since a line appears after the statement returns.
hints:
  - 'Put the logging settings in postgresql.conf before the first start so the early statements are logged too.'
  - 'Switch to logging everything with alter system and a reload, then wait until show reports the new value.'
  - 'Copy the log before each measurement and wait until the count of matching lines has grown.'
  - 'The function body needs a dollar placeholder, which has to survive the shell on its way to psql.'
solution: |
  cd /home/learner/lab/au-log
  rm -f writes.txt read.txt inside.txt conn.txt pg.log b1.log b2.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = '[%u@%d] '" "autovacuum = off" "port = 6031" "unix_socket_directories = '/home/learner/lab/au-log'" "listen_addresses = ''" "log_statement = 'mod'" "log_connections = 'all'" "log_disconnections = on" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l pg.log start > /dev/null
  export PGHOST=/home/learner/lab/au-log
  export PGPORT=6031
  export PGDATABASE=postgres
  psql -w -q -c "create role app login"
  psql -w -q -c "create database shop"
  export PGDATABASE=shop
  psql -w -q -c "create schema app" -c "create table app.items (id int primary key, sku text)" -c "insert into app.items values (1, 'a-1'), (2, 'b-2'), (3, 'c-3')"
  psql -w -q -c "create function app.add_item(integer, text) returns void as 'insert into app.items values (\$1, \$2)' language sql"
  psql -w -q -c "grant usage on schema app to app" -c "grant select, insert, update on app.items to app" -c "grant execute on function app.add_item(integer, text) to app"
  cp pg.log b1.log
  psql -w -U app -tAc "select count(*) from app.items" > /dev/null
  psql -w -U app -q -c "insert into app.items values (4, 'd-4')" -c "update app.items set sku = 'd-4x' where id = 4"
  until [ "$(grep -c 'statement:' pg.log)" -ge "$(( $(grep -c 'statement:' b1.log) + 2 ))" ]; do sleep 1; done
  grep -E "statement: (insert into app.items|update app.items)" pg.log | tail -2 > writes.txt
  grep -c "select count(\*) from app.items" pg.log > read.txt
  psql -w -q -c "alter system set log_statement = 'all'" > /dev/null
  psql -w -tAc "select pg_reload_conf()" > /dev/null
  until [ "$(psql -w -tAc "show log_statement")" = "all" ]; do sleep 1; done
  cp pg.log b2.log
  psql -w -U app -tAc "select app.add_item(5, 'e-5')" > /dev/null
  until [ "$(grep -c 'statement:' pg.log)" -gt "$(grep -c 'statement:' b2.log)" ]; do sleep 1; done
  grep -c "select app.add_item(5" pg.log > inside.txt
  grep -c "insert into app.items values (5" pg.log >> inside.txt
  grep -E "connection authenticated|connection authorized" pg.log | tail -2 | sed -E "s#\(/[^)]*\)#(the matching record)#" > conn.txt
checks:
  - name: "the two writes"
    run: cd /home/learner/lab/au-log && test -s writes.txt && cat writes.txt
    expect: |
      [app@shop] LOG:  statement: insert into app.items values (4, 'd-4')
      [app@shop] LOG:  statement: update app.items set sku = 'd-4x' where id = 4
  - name: "and not the read"
    run: cd /home/learner/lab/au-log && test -s read.txt && cat read.txt
    expect: |
      0
  - name: "the call but nothing from inside it"
    run: cd /home/learner/lab/au-log && test -s inside.txt && cat inside.txt
    expect: |
      1
      0
  - name: "how the session got in"
    run: cd /home/learner/lab/au-log && test -s conn.txt && cat conn.txt
    expect: |
      [app@shop] LOG:  connection authenticated: user="app" method=trust (the matching record)
      [app@shop] LOG:  connection authorized: user=app database=shop application_name=psql
```

```task
id: au-trigger
title: The rows a trigger keeps and the one it loses
folder: /home/learner/lab/au-trigger
timeout: 300
setup: |
  mkdir -p /home/learner/lab/au-trigger
  rm -f /home/learner/lab/au-trigger/denied.txt /home/learner/lab/au-trigger/rows.txt /home/learner/lab/au-trigger/gone.txt /home/learner/lab/au-trigger/trunc.txt
goal: |
  Build a cluster on port 6032 with an empty log line prefix, trusting every role over its socket, logging data-changing statements. Create a role app that can log in, a database shop, and inside it a schema app holding a table items with an integer key and a text sku column and three rows, and a table audit with a generated key and a text who column and a text act column and a jsonb row column. Grant the application role usage on the schema and select, insert, update, delete and truncate on the table, and nothing at all on the audit table.

  Write a row trigger that records the role, the operation and the row as a document, and take it through four measurements as the application role.

  Produce four files:

  1. `denied.txt` -- the first line of the refusal the role gets before the trigger function has been marked, which is the error line alone
  2. `rows.txt` -- the audit rows from one update that changed three rows, each as the operation and the row's key separated by a space, in key order
  3. `gone.txt` -- two numbers, the number of audit rows after a delete that was rolled back and the number of log lines holding that delete
  4. `trunc.txt` -- the one audit row a truncate by the role leaves, as the role and the operation separated by a space

  The audit table is emptied before each measurement so each file holds only its own rows.
hints:
  - 'The trigger function writes whichever of the two record variables exists, since a delete has no new row.'
  - 'The refusal has three lines and only the first is wanted.'
  - 'Send the transaction as three statements in one psql invocation so they share a session.'
  - 'A truncate needs a trigger declared for each statement, and it has no rows to pass it.'
solution: |
  cd /home/learner/lab/au-trigger
  rm -f denied.txt rows.txt gone.txt trunc.txt pg.log b1.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6032" "unix_socket_directories = '/home/learner/lab/au-trigger'" "listen_addresses = ''" "log_statement = 'mod'" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l pg.log start > /dev/null
  export PGHOST=/home/learner/lab/au-trigger
  export PGPORT=6032
  export PGDATABASE=postgres
  psql -w -q -c "create role app login"
  psql -w -q -c "create database shop"
  export PGDATABASE=shop
  psql -w -q -c "create schema app" -c "create table app.items (id int primary key, sku text)" -c "insert into app.items values (1, 'a-1'), (2, 'b-2'), (3, 'c-3')"
  psql -w -q -c "create table app.audit (id serial primary key, who text, act text, row jsonb)"
  psql -w -q -c "grant usage on schema app to app" -c "grant select, insert, update, delete, truncate on app.items to app"
  psql -w -q -c "create function app.note_change() returns trigger as 'begin insert into app.audit (who, act, row) values (session_user, tg_op, case when tg_op = ''DELETE'' then to_jsonb(old) else to_jsonb(new) end); return null; end' language plpgsql"
  psql -w -q -c "create trigger t_items after insert or update or delete on app.items for each row execute function app.note_change()"
  psql -w -U app -c "update app.items set sku = 'x' where id = 1" 2>&1 | head -1 > denied.txt
  psql -w -q -c "alter function app.note_change() security definer"
  psql -w -U app -q -c "update app.items set sku = 'x' where id <= 3"
  psql -w -tAc "select act || ' ' || (row ->> 'id') from app.audit order by id" > rows.txt
  psql -w -q -c "truncate app.audit"
  cp pg.log b1.log
  psql -w -U app -c "begin" -c "delete from app.items where id = 1" -c "rollback" > /dev/null
  until [ "$(grep -c 'delete from app.items where id = 1' pg.log)" -gt "$(grep -c 'delete from app.items where id = 1' b1.log)" ]; do sleep 1; done
  psql -w -tAc "select count(*) from app.audit" > gone.txt
  grep -c 'delete from app.items where id = 1' pg.log >> gone.txt
  psql -w -q -c "create function app.note_trunc() returns trigger as 'begin insert into app.audit (who, act, row) values (session_user, tg_op, null); return null; end' language plpgsql security definer"
  psql -w -q -c "create trigger t_trunc after truncate on app.items for each statement execute function app.note_trunc()"
  psql -w -q -c "truncate app.audit"
  psql -w -U app -q -c "truncate app.items"
  psql -w -tAc "select who || ' ' || act from app.audit" > trunc.txt
checks:
  - name: "the trigger cannot write for the role"
    run: cd /home/learner/lab/au-trigger && test -s denied.txt && cat denied.txt
    expect: |
      ERROR:  permission denied for table audit
  - name: "one audit row per row changed"
    run: cd /home/learner/lab/au-trigger && test -s rows.txt && cat rows.txt
    expect: |
      UPDATE 1
      UPDATE 2
      UPDATE 3
  - name: "the rollback takes the evidence"
    run: cd /home/learner/lab/au-trigger && test -s gone.txt && cat gone.txt
    expect: |
      0
      1
  - name: "what a truncate leaves"
    run: cd /home/learner/lab/au-trigger && test -s trunc.txt && cat trunc.txt
    expect: |
      app TRUNCATE
```

```task
id: au-who
title: Who the audit row names
folder: /home/learner/lab/au-who
timeout: 300
setup: |
  mkdir -p /home/learner/lab/au-who
  rm -f /home/learner/lab/au-who/actor.txt /home/learner/lab/au-who/ddl.txt /home/learner/lab/au-who/dml.txt /home/learner/lab/au-who/mysql.txt
goal: |
  Build a cluster on port 6033 with an empty log line prefix and a socket record that trusts everybody. Create a role app that can log in, a database shop, and inside it a schema app with a table items and an audit table shaped as in the previous task. Write the audit trigger so that the who column takes an application-supplied session setting called app.actor when one has been set and the role otherwise, and mark the function so the role can write through it.

  Then add an event trigger that records the role, the command tag and the object identity of every data definition statement in the database.

  On the course MySQL server, in the database learner, create a table auw_items with two rows, an audit table auw_audit, and an account labwho at localhost with the password labpass granted select and insert and delete on the item table and nothing on the audit table. Write the audit trigger twice, once with the function that names the privilege-holding account and once with the function that names the connected account, with one delete by the account in between. Drop the account at the end.

  Produce four files:

  1. `actor.txt` -- the two who values from two inserts by the role, the first with the setting set to alice and the second with nothing set, in that order
  2. `ddl.txt` -- the event trigger's row for one create table, as the role and the tag and the object separated by spaces
  3. `dml.txt` -- the number of event trigger rows after an insert, which is one number
  4. `mysql.txt` -- the two audit rows, each as the account and the operation and the key separated by spaces, in the order they were written
hints:
  - 'The reading function takes a second argument that asks for a null rather than an error when nothing has set the value.'
  - 'Create the event trigger after everything else exists, or it will record the setup too.'
  - 'The event trigger function loops over a set-returning function that works only inside such a trigger.'
  - 'The MySQL audit table needs no grant, because the trigger body does not run as the account that fired it.'
solution: |
  cd /home/learner/lab/au-who
  rm -f actor.txt ddl.txt dml.txt mysql.txt pg.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6033" "unix_socket_directories = '/home/learner/lab/au-who'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l pg.log start > /dev/null
  export PGHOST=/home/learner/lab/au-who
  export PGPORT=6033
  export PGDATABASE=postgres
  psql -w -q -c "create role app login"
  psql -w -q -c "create database shop"
  export PGDATABASE=shop
  psql -w -q -c "create schema app" -c "create table app.items (id int primary key, sku text)" -c "create table app.audit (id serial primary key, who text, act text, row jsonb)"
  psql -w -q -c "grant usage on schema app to app" -c "grant select, insert on app.items to app"
  psql -w -q -c "create function app.note_change() returns trigger as 'begin insert into app.audit (who, act, row) values (coalesce(current_setting(''app.actor'', true), session_user), tg_op, to_jsonb(new)); return null; end' language plpgsql security definer"
  psql -w -q -c "create trigger t_items after insert on app.items for each row execute function app.note_change()"
  psql -w -q -c "create table app.ddl_audit (who text, tag text, obj text)"
  psql -w -q -c "create function app.note_ddl() returns event_trigger as 'declare r record; begin for r in select * from pg_event_trigger_ddl_commands() loop insert into app.ddl_audit values (session_user, r.command_tag, r.object_identity); end loop; end' language plpgsql"
  psql -w -U app -c "set app.actor = 'alice'" -c "insert into app.items values (7, 'g-7')" > /dev/null
  psql -w -U app -q -c "insert into app.items values (8, 'h-8')"
  psql -w -tAc "select who from app.audit order by id" > actor.txt
  psql -w -q -c "create event trigger t_ddl on ddl_command_end execute function app.note_ddl()"
  psql -w -q -c "create table app.t2 (id int)"
  psql -w -tAc "select who || ' ' || tag || ' ' || obj from app.ddl_audit" > ddl.txt
  psql -w -q -c "insert into app.t2 values (1)"
  psql -w -tAc "select count(*) from app.ddl_audit" > dml.txt
  mysql learner -e "drop table if exists auw_items"
  mysql learner -e "drop table if exists auw_audit"
  mysql learner -e "drop user if exists labwho@localhost"
  mysql learner -e "create table auw_items (id int primary key, sku varchar(10))"
  mysql learner -e "insert into auw_items values (1, 'a-1'), (2, 'b-2')"
  mysql learner -e "create table auw_audit (seq int auto_increment primary key, who varchar(80), act varchar(10), id int)"
  mysql learner -e "create user labwho@localhost identified by 'labpass'"
  mysql learner -e "grant select, insert, delete on learner.auw_items to labwho@localhost"
  mysql learner -e "create trigger t_auw after delete on auw_items for each row insert into auw_audit (who, act, id) values (current_user(), 'DELETE', old.id)"
  MYSQL_PWD=labpass mysql -h localhost -u labwho learner -e "delete from auw_items where id = 1"
  mysql learner -e "drop trigger t_auw"
  mysql learner -e "create trigger t_auw after delete on auw_items for each row insert into auw_audit (who, act, id) values (user(), 'DELETE', old.id)"
  MYSQL_PWD=labpass mysql -h localhost -u labwho learner -e "delete from auw_items where id = 2"
  mysql learner -NB -e "select concat(who, ' ', act, ' ', id) from auw_audit order by seq" > mysql.txt
  mysql learner -e "drop user labwho@localhost"
checks:
  - name: "the name the application claimed, then the role"
    run: cd /home/learner/lab/au-who && test -s actor.txt && cat actor.txt
    expect: |
      alice
      app
  - name: "the schema change"
    run: cd /home/learner/lab/au-who && test -s ddl.txt && cat ddl.txt
    expect: |
      learner CREATE TABLE app.t2
  - name: "and not the data change"
    run: cd /home/learner/lab/au-who && test -s dml.txt && cat dml.txt
    expect: |
      1
  - name: "the definer, then the account that connected"
    run: cd /home/learner/lab/au-who && test -s mysql.txt && cat mysql.txt
    expect: |
      learner@localhost DELETE 1
      labwho@localhost DELETE 2
```
