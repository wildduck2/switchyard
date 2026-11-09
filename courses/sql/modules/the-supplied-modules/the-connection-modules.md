---
id: the-connection-modules
title: The connection modules
summary: dblink in depth, the wrapper with no handler, tcn notifications out of a trigger, passwordcheck on the way in, and what the other two engines offer instead.
minutes: 55
objectives:
  - Install dblink and read the whole of what it adds, including the one function that carries a privilege check in the catalogue
  - Open, name, reuse and close connections, and find out which account you are at the other end
  - Query another database as a table, send a statement, read a cursor, and work asynchronously with four functions
  - Put a connection string in a foreign server instead of a query, and see what a wrapper with no handler can and cannot do
  - Send a notification out of a trigger with tcn and reject a weak password with passwordcheck
---

Every module in the five lessons before this one answered a question about the database it was installed into. The four in this lesson point outwards. One of them opens a connection to another server and runs statements on it. One of them turns a row change into a notification that a listening client hears. One of them stands in the way of a password it does not like. And one of them is the foreign data wrapper the course has already used, here only as the thing to measure the others against.

The lab is the course database with one small table built and dropped on the way through, a foreign server and a user mapping, a role that lives for three statements, two SQLite files, and the course MySQL for the comparison at the end. Nothing in the lesson connects to a machine other than this one: the other end of every connection is the same server, because what the lesson is about is the mechanism rather than the distance.

## The modules on the shelf

Four of the five pieces this lesson uses are extensions. The fifth is not, and the gap between those two statements is where the lesson starts.

```console runnable
$ psql -w -X -d learner -c "select a.name, a.default_version, v.trusted, v.superuser, a.comment from pg_available_extensions a join pg_available_extension_versions v using (name) where v.version = a.default_version and a.name in ('dblink','postgres_fdw','file_fdw','tcn') order by 1"
     name     | default_version | trusted | superuser |                           comment                            
--------------+-----------------+---------+-----------+--------------------------------------------------------------
 dblink       | 1.2             | f       | t         | connect to other PostgreSQL databases from within a database
 file_fdw     | 1.0             | f       | t         | foreign-data wrapper for flat file access
 postgres_fdw | 1.2             | f       | t         | foreign-data wrapper for remote PostgreSQL servers
 tcn          | 1.0             | t       | t         | Triggered change notifications
(4 rows)
```

Four rows. The first column is the module name, the second the version the install statement will give you if you do not name one, the third and fourth the two flags that decide who may install it, and the last the one line description the control file carries.

Three of the four are false in the trusted column. A trusted extension can be installed by any role with create privilege on the database; an untrusted one needs a superuser. Of the four here only tcn is trusted, and tcn is the only one of the four that cannot reach outside the database: all it does is turn a trigger into a notification. The other three can read a file on the server or open a connection to another server, which is work the operating system account the server runs as is allowed to do and the role calling the function may not be. That is the whole content of the trusted column, and the module on [[extensions]] has the longer version of it.

The superuser column is true for all four, which looks redundant beside the trusted column and is not: trusted says a non-superuser may install it, superuser says the control file demands one in the absence of that. Read the two together and the rule is that tcn is installable by an ordinary owner and the other three are not.

```console runnable
$ /bin/ls /usr/lib/postgresql/18/lib/passwordcheck.so /usr/lib/postgresql/18/lib/auth_delay.so
/usr/lib/postgresql/18/lib/auth_delay.so
/usr/lib/postgresql/18/lib/passwordcheck.so
```

Two shared libraries in the directory the server loads libraries from. Both are part of the same supplied collection as the four extensions above.

```console runnable
$ psql -w -X -d learner -c "select count(*) as control_files from pg_available_extensions where name in ('passwordcheck','auth_delay')"
 control_files 
---------------
             0
(1 row)
```

Neither of them has a control file, so the catalogue of available extensions has never heard of them, and the install statement cannot be used on either. They are libraries to load, not extensions to install, and the module on [[configuration]] is where the three settings that load one are read. The lesson comes back to the second of them at the end.

## What one statement added

```console runnable
$ psql -w -X -q -d learner -c "create extension dblink"
```

```console runnable
$ psql -w -X -d learner -c "select d.classid::regclass::text as catalogue, count(*) from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname = 'dblink' group by 1 order by 1"
        catalogue        | count 
-------------------------+-------
 pg_foreign_data_wrapper |     1
 pg_proc                 |    41
 pg_type                 |     2
(3 rows)
```

Three catalogues, which is a smaller spread than the data type modules managed and a much bigger count in one of them. The two types are an artifact rather than a feature: a set returning C function needs a composite type for its result, and these two are the row types of the two functions that return more than one column. Nothing in the lesson ever names them.

The one foreign data wrapper is the interesting row, and the lesson comes back to it twice.

```console runnable
$ psql -w -X -d learner -c "select count(*) as functions, count(distinct proname) as names from pg_proc d where pronamespace = 'public'::regnamespace and exists (select 1 from pg_depend dd join pg_extension e on e.oid = dd.refobjid where dd.objid = d.oid and dd.refclassid = 'pg_extension'::regclass and e.extname = 'dblink')"
 functions | names 
-----------+-------
        41 |    21
(1 row)
```

Forty one functions under twenty one names.

```console runnable
$ psql -w -X -d learner -c "select proname, min(pronargs) as fewest, max(pronargs) as most, count(*) as overloads, bool_or(proretset) as returns_a_set from pg_proc d where pronamespace = 'public'::regnamespace and exists (select 1 from pg_depend dd join pg_extension e on e.oid = dd.refobjid where dd.objid = d.oid and dd.refclassid = 'pg_extension'::regclass and e.extname = 'dblink') group by 1 order by 1"
         proname         | fewest | most | overloads | returns_a_set 
-------------------------+--------+------+-----------+---------------
 dblink                  |      1 |    3 |         4 | t
 dblink_build_sql_delete |      4 |    4 |         1 | f
 dblink_build_sql_insert |      5 |    5 |         1 | f
 dblink_build_sql_update |      5 |    5 |         1 | f
 dblink_cancel_query     |      1 |    1 |         1 | f
 dblink_close            |      1 |    3 |         4 | f
 dblink_connect          |      1 |    2 |         2 | f
 dblink_connect_u        |      1 |    2 |         2 | f
 dblink_current_query    |      0 |    0 |         1 | f
 dblink_disconnect       |      0 |    1 |         2 | f
 dblink_error_message    |      1 |    1 |         1 | f
 dblink_exec             |      1 |    3 |         4 | f
 dblink_fdw_validator    |      2 |    2 |         1 | f
 dblink_fetch            |      2 |    4 |         4 | t
 dblink_get_connections  |      0 |    0 |         1 | f
 dblink_get_notify       |      0 |    1 |         2 | t
 dblink_get_pkey         |      1 |    1 |         1 | t
 dblink_get_result       |      1 |    2 |         2 | t
 dblink_is_busy          |      1 |    1 |         1 | f
 dblink_open             |      2 |    4 |         4 | f
 dblink_send_query       |      2 |    2 |         1 | f
(21 rows)
```

The twenty one names, with the fewest and most arguments any of their signatures take, how many signatures there are, and whether any of them returns a set.

The four names with four signatures each are the ones that can be called either with a connection name or with a connection string, and either with or without a trailing flag that says whether a failure should be an error or a notice. Two by two is four. The pattern is worth knowing because it means almost every function in the module has a form that takes a string and opens a connection for the duration of the call, and a form that takes the name of a connection you opened earlier.

Five of the twenty one return a set, and they are the five that produce rows rather than a status: the main function, the fetch, the result reader, the notification reader and the primary key reader. Everything else returns a single value, which is either a status string or a flag.

```console runnable
$ psql -w -X -d learner -c "select proname, pronargs, proacl::text as who_may_execute from pg_proc where pronamespace = 'public'::regnamespace and proname like 'dblink%' and proacl is not null order by 1"
     proname      | pronargs |   who_may_execute   
------------------+----------+---------------------
 dblink_connect_u |        1 | {learner=X/learner}
 dblink_connect_u |        2 | {learner=X/learner}
(2 rows)
```

One name has an access control list, in both its signatures, and it is not the one you would guess. The ordinary connect function has no entry, which means the default applies and the default for a function is that everybody may execute it. The variant with the underscore u on the end is the one that is locked to the role that installed the module.

The difference between the two is what happens when the caller is not a superuser, and the lesson spends a section on it below. For now the reading is that the module ships one function it does not trust anybody with, and expresses that by revoking it in the catalogue rather than by checking inside the C code, which is the opposite of the choice the page reader in the module on [[extensions]] made.

```console runnable
$ psql -w -X -d learner -c "select fdwname, fdwhandler::regproc::text as handler, fdwvalidator::regproc::text as validator from pg_foreign_data_wrapper order by 1"
  fdwname   | handler |      validator       
------------+---------+----------------------
 dblink_fdw | -       | dblink_fdw_validator
(1 row)
```

The wrapper the module added has a validator and no handler. A validator is the function that checks the options you write on a server or a user mapping; a handler is the function that produces a plan and fetches rows. This wrapper has the first and not the second, which means it can hold a connection string and can never be read from. That sentence is the single oddest thing in the module, and there is a section on it below.

## Opening a connection

```console runnable
$ psql -w -X -q -d learner -c "create table cn_log (id int primary key, note text not null)" -c "insert into cn_log values (1, 'first'), (2, 'second')"
```

A two row table to have something to ask for.

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('dbname=learner') as unnamed" -c "select coalesce(dblink_get_connections()::text, 'nothing listed') as connections" -c "select dblink_disconnect() as closed"
 unnamed 
---------
 OK
(1 row)

  connections   
----------------
 nothing listed
(1 row)

 closed 
--------
 OK
(1 row)
```

Three statements. The first opens a connection with no name, the second asks for the list of open connections, and the third closes the unnamed one.

The middle answer is the point. The function that lists connections returned null, not an empty array, and null is what the coalesce call turned into the words in the output. An unnamed connection exists, works, and does not appear in the list. There is exactly one of it per session, and the functions that take a connection string rather than a name use it implicitly, which is why the next section's queries work without any connect statement at all.

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('one', 'dbname=learner') as first_name" -c "select dblink_connect('two', 'dbname=learner') as second_name" -c "select dblink_get_connections() as connections" -c "select dblink_disconnect('one')" -c "select dblink_disconnect('two')"
 first_name 
------------
 OK
(1 row)

 second_name 
-------------
 OK
(1 row)

 connections 
-------------
 {one,two}
(1 row)

 dblink_disconnect 
-------------------
 OK
(1 row)

 dblink_disconnect 
-------------------
 OK
(1 row)
```

Give a connection a name and it shows up. Two names, one array, both closed by name.

A name is a label inside your own backend and nothing else. It is not visible to any other session, it does not appear in the server's own view of activity, and two sessions may each have a connection called one without any relationship between them.

```console runnable
$ psql -w -X -d learner -c "select dblink_get_connections() is null as none_in_a_new_session"
 none_in_a_new_session 
-----------------------
 t
(1 row)
```

A new session has none. The connections live in the backend process that opened them, so starting another psql gets you a clean slate, and the list function returns null rather than an empty array for the same reason it did above.

```console runnable
$ psql -w -X -d learner -c "begin" -c "select dblink_connect('t', 'dbname=learner')" -c "rollback" -c "select dblink_get_connections() as after_a_rollback" -c "select dblink_disconnect('t')"
BEGIN
 dblink_connect 
----------------
 OK
(1 row)

ROLLBACK
 after_a_rollback 
------------------
 {t}
(1 row)

 dblink_disconnect 
-------------------
 OK
(1 row)
```

A connection opened inside a transaction survives the rollback that transaction ends with. This is the first appearance of the rule that runs through the whole lesson: the local transaction has no authority over the other end. Rolling back undid nothing about the connection, because opening a connection is not a change to this database and there is nothing in the write ahead log to undo. The module on [[transactions]] is where the local rules are, and this is the lesson where they stop applying.

## Who you are at the other end

```console runnable
$ psql -w -X -d learner -c "select current_user as the_local_user" -c "select * from dblink('dbname=learner', 'select current_user, current_setting(''is_superuser'')') as t(remote_user text, is_superuser text)"
 the_local_user 
----------------
 learner
(1 row)

 remote_user | is_superuser 
-------------+--------------
 postgres    | on
(1 row)
```

Two readings of the same question, and they disagree.

Locally the role is learner, which is who typed the command. At the other end of a connection the role is postgres and that role is a superuser. Nothing in the connection string asked for that. The string said dbname and nothing else, so libpq filled in the user name the way it always does when you do not give one, from the operating system account of the process making the connection. The process making the connection is a backend of the server, and the server runs as postgres, so that is the account that arrived at the other end, and the local socket's peer authentication was happy because the operating system account and the requested role matched.

That is worth sitting with. A connection opened with a string that carries no credentials connects as the account the server itself runs as. On this machine that account is a superuser. It is the reason the module is not trusted, the reason one of its functions is revoked, and the reason a non-superuser calling the other one is refused outright, which the lesson gets to below.

## Asking for rows

```console runnable
$ psql -w -X -d learner -c "select * from dblink('dbname=learner', 'select 1 as a, current_database() as b') as t(a int, b text)"
 a |    b    
---+---------
 1 | learner
(1 row)
```

The function takes a connection string or a connection name and a query, and returns rows. What it does not return is a shape: the column definition list after the table alias is how you say what the rows look like, and the server has no way to check it against the remote query until the rows arrive.

```console runnable
$ psql -w -X -d learner -c "select * from dblink('dbname=learner', 'select 1') as t(a text)"
 a 
---
 1
(1 row)
```

The same remote query read as text rather than as an integer, which is allowed because every value arrives as text on the wire and the definition list decides what it is parsed as.

```console runnable
$ psql -w -X -d learner -c "select * from dblink('dbname=learner', 'select 1') as t(a int, b int)" 2>&1 | head -2
ERROR:  remote query result rowtype does not match the specified FROM clause rowtype
```

A definition list with the wrong number of columns is an error about the row type. The function compared the count it was told against the count that came back and refused.

```console runnable
$ psql -w -X -d learner -c "select * from dblink('dbname=learner', 'select ''x''') as t(a int)" 2>&1 | head -2
ERROR:  invalid input syntax for type integer: "x"
```

A definition list with the wrong type is a conversion error, and it is the ordinary one that any bad cast would give. The string x arrived and the list said integer, so the parse failed with the same message a plain cast would have produced.

The two errors together are the price of the arrangement. The planner cannot know the shape of a query it has never sent, so you supply the shape and find out whether you were right at execution time. Everything the lesson does below with a foreign table exists to move that check earlier.

```console runnable
$ psql -w -X -d learner -c "select * from dblink('dbname=learner', 'select nosuch') as t(a int)" 2>&1 | head -3
ERROR:  column "nosuch" does not exist
CONTEXT:  while executing query on unnamed dblink connection
```

An error at the other end arrives here as an error, with its own message, followed by a context line naming the connection it happened on. The context line is the only way to tell a remote failure from a local one when the message could be either, and on an unnamed connection it says so in those words.

## What the planner knows about it

```console runnable
$ psql -w -X -d learner -c "explain (costs on) select * from dblink('dbname=learner', 'select id from cn_log where id = 2') as t(id int)"
                           QUERY PLAN                            
-----------------------------------------------------------------
 Function Scan on dblink t  (cost=0.00..10.00 rows=1000 width=4)
(1 row)
```

A function scan with a cost of ten and an estimate of a thousand rows. Those two numbers are the default for a set returning function with no estimate of its own, and they have nothing to do with the remote table: it has two rows and the query has an equality on its primary key. The planner has no statistics, no row estimate and no way to get either, because all it can see is a function call with two string arguments.

On a query that only reads remote rows this does not matter. It matters as soon as the result is joined to a local table, because a thousand estimated rows against a real two will choose the wrong join every time. That is the argument for a foreign table, and the comparison is in a section below.

## A statement, and the transaction it is not in

```console runnable
$ psql -w -X -d learner -c "begin" -c "select dblink_exec('dbname=learner', 'insert into cn_log values (3, ''from dblink'')') as status" -c "rollback" -c "select id, note from cn_log order by id"
BEGIN
   status   
------------
 INSERT 0 1
(1 row)

ROLLBACK
 id |    note     
----+-------------
  1 | first
  2 | second
  3 | from dblink
(3 rows)
```

Four statements. A transaction opens, a statement runs at the other end and reports that it inserted one row, the transaction rolls back, and the table has three rows in it.

The insert happened on a different connection, in a transaction of its own, and committed when that statement finished. The local rollback had nothing to do with it. There is no two phase commit here and nothing that resembles one: the module's exec function is a way to run a statement somewhere else, not a way to extend your transaction to another server.

This is the one fact about the module that costs people data. A procedure that writes locally and remotely in what looks like one transaction has two, and an error between them leaves the remote half committed. The row the insert left behind stays in the table for the rest of the lesson, which is why the next section reads three rows out of a cursor.

## A cursor

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('c', 'dbname=learner')" -c "select dblink_open('c', 'cur', 'select id, note from cn_log order by id') as opened" -c "select * from dblink_fetch('c', 'cur', 2) as t(id int, note text)" -c "select * from dblink_fetch('c', 'cur', 2) as t(id int, note text)" -c "select count(*) as past_the_end from dblink_fetch('c', 'cur', 2) as t(id int, note text)" -c "select dblink_close('c', 'cur') as closed" -c "select dblink_disconnect('c')"
 dblink_connect 
----------------
 OK
(1 row)

 opened 
--------
 OK
(1 row)

 id |  note  
----+--------
  1 | first
  2 | second
(2 rows)

 id |    note     
----+-------------
  3 | from dblink
(1 row)

 past_the_end 
--------------
            0
(1 row)

 closed 
--------
 OK
(1 row)

 dblink_disconnect 
-------------------
 OK
(1 row)
```

Open, fetch, fetch, fetch, close. The open call names the cursor and gives it a query; each fetch names the cursor and a row count and takes the same column definition list the main function does. Two rows, then one, then nothing.

The third fetch returned no rows rather than an error, which is how a cursor says it is finished. Counting rather than printing it is the only way to show the difference between an empty result and no result at all, since both print nothing.

A cursor is worth the extra statements when the remote result is too large to want in one go. The plain function materialises the whole remote result before your query sees a single row of it, because it has to: it is a function returning a set, and the rows have to exist before they can be returned. A cursor moves that decision to you.

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('c', 'dbname=learner')" -c "select * from dblink_fetch('c', 'nosuch', 1) as t(a int)" -c "select dblink_disconnect('c')" 2>&1 | head -7
 dblink_connect 
----------------
 OK
(1 row)

ERROR:  cursor "nosuch" does not exist
CONTEXT:  while fetching from cursor "nosuch" on dblink connection named "c"
```

A name that is not a cursor is an error from the other end, with the same context line as before and the cursor name in it twice.

## Not waiting

Four functions turn the whole arrangement inside out.

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('a', 'dbname=learner')" -c "select dblink_send_query('a', 'select pg_sleep(1), 42 as answer') as sent" -c "select dblink_is_busy('a') as busy" -c "select * from dblink_get_result('a') as t(slept text, answer int)" -c "select dblink_is_busy('a') as busy_now" -c "select count(*) as more_results from dblink_get_result('a') as t(a text)" -c "select dblink_disconnect('a')"
 dblink_connect 
----------------
 OK
(1 row)

 sent 
------
    1
(1 row)

 busy 
------
    1
(1 row)

 slept | answer 
-------+--------
       |     42
(1 row)

 busy_now 
----------
        0
(1 row)

 more_results 
--------------
            0
(1 row)

 dblink_disconnect 
-------------------
 OK
(1 row)
```

Six statements. The send call queues a query and returns one for success without waiting for it. The busy call returns one while the query is still running. The result reader blocks until the rows arrive and returns them with the usual definition list. The busy call then returns zero. And a second read of the result returns no rows at all.

The last two are the ones to remember. A connection goes back to not busy when the result has been read, not when the query finished, and the result can be read exactly once. Asking twice is not an error, it is an empty answer, which is the libpq convention showing through: a null result means there is nothing more to collect.

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('a', 'dbname=learner')" -c "select dblink_send_query('a', 'select 1') as first_send" -c "select dblink_send_query('a', 'select 2') as second_send" -c "select dblink_disconnect('a')"
 dblink_connect 
----------------
 OK
(1 row)

 first_send 
------------
          1
(1 row)

NOTICE:  could not send query: another command is already in progress
 second_send 
-------------
           0
(1 row)

 dblink_disconnect 
-------------------
 OK
(1 row)
```

A second send while the first query is still in flight is a notice, not an error, and the function returns zero. The connection carries one query at a time. If you want two in flight you need two connections, which is the next block.

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('a', 'dbname=learner')" -c "select dblink_connect('b', 'dbname=learner')" -c "select dblink_send_query('a', 'select 1 as n, pg_sleep(1)') as sent_a" -c "select dblink_send_query('b', 'select 2 as n, pg_sleep(1)') as sent_b" -c "select n as from_a from dblink_get_result('a') as t(n int, s text)" -c "select n as from_b from dblink_get_result('b') as t(n int, s text)" -c "select dblink_disconnect('a')" -c "select dblink_disconnect('b')"
 dblink_connect 
----------------
 OK
(1 row)

 dblink_connect 
----------------
 OK
(1 row)

 sent_a 
--------
      1
(1 row)

 sent_b 
--------
      1
(1 row)

 from_a 
--------
      1
(1 row)

 from_b 
--------
      2
(1 row)

 dblink_disconnect 
-------------------
 OK
(1 row)

 dblink_disconnect 
-------------------
 OK
(1 row)
```

Two connections, two sends, and both answers collected. The two queries each slept for a second and the whole thing took about a second rather than two, because the second send did not wait for the first result. This is the only kind of parallelism the module offers, and it is entirely manual: you open the connections, you send the queries, you remember which name is which, and you collect the results in whatever order you like.

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('a', 'dbname=learner')" -c "select dblink_send_query('a', 'select pg_sleep(10)')" -c "select dblink_cancel_query('a') as cancelled" -c "select count(*) from dblink_get_result('a') as t(a text)" -c "select dblink_error_message('a') as message" -c "select dblink_disconnect('a')" 2>&1
 dblink_connect 
----------------
 OK
(1 row)

 dblink_send_query 
-------------------
                 1
(1 row)

 cancelled 
-----------
 OK
(1 row)

ERROR:  canceling statement due to user request
CONTEXT:  while executing query on dblink connection named "a"
                     message                     
-------------------------------------------------
 ERROR:  canceling statement due to user request
(1 row)

 dblink_disconnect 
-------------------
 OK
(1 row)
```

A ten second query, cancelled.

The cancel function returned the two letters it returns for any success, which is a statement about the cancel request being delivered rather than about the query. The query itself ended as an error, and that error arrived where the result would have, with the context line naming the connection. The error message function then repeated it, because it reports the last error on that connection rather than the state of the connection now.

Reading that correctly matters: the message function returning something other than its all clear value does not mean the connection is broken. It said the same words the error said, the connection was still usable, and the disconnect that followed was ordinary.

## Notifications coming back

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('c', 'dbname=learner')" -c "select dblink_exec('c', 'listen cn_chan') as listening" -c "select dblink_exec('c', 'notify cn_chan, ''a payload''') as notifying" -c "select notify_name, extra from dblink_get_notify('c')" -c "select count(*) as nothing_more from dblink_get_notify('c')" -c "select dblink_disconnect('c')"
 dblink_connect 
----------------
 OK
(1 row)

 listening 
-----------
 LISTEN
(1 row)

 notifying 
-----------
 NOTIFY
(1 row)

 notify_name |   extra   
-------------+-----------
 cn_chan     | a payload
(1 row)

 nothing_more 
--------------
            0
(1 row)

 dblink_disconnect 
-------------------
 OK
(1 row)
```

A connection, a listen executed at the other end, a notify executed at the other end, and then the notification read locally.

The reader has two columns worth looking at here, the channel name and the payload. It also has a middle column holding the process identifier of the backend that sent it, which this lesson never prints because it is different on every run. Read it a second time and there is nothing: the notifications are drained by the read, like the async result above.

What makes this useful rather than a curiosity is that the notification was raised by a statement running somewhere else. A client that cannot keep a connection open to the other server can still ask this server to hold one and collect what arrives on it.

```console runnable
$ psql -w -X -d learner -c "select notify_name from dblink_get_notify('c') as t(notify_name text, be_pid int, extra text)" 2>&1 | head -3
ERROR:  a column definition list is redundant for a function with OUT parameters
LINE 1: ...lect notify_name from dblink_get_notify('c') as t(notify_nam...
                                                             ^
```

The reader is the one set returning function in the module that declares its own columns, so giving it a definition list is refused outright. Every other function in the module needs one and this one must not have one, which is a difference worth knowing before the error finds you: the module's other set returning functions return an unspecified record and this one has three named output parameters.

## Statements written for you

Three functions in the module produce SQL text rather than running it. They exist for the job of copying a changed row from one server to another, and they read a local table to do it.

```console runnable
$ psql -w -X -d learner -c "select * from dblink_get_pkey('cn_log')"
 position | colname 
----------+---------
        1 | id
(1 row)
```

The primary key reader gives the position and name of each column in the table's primary key. Everything below takes that position list as an argument.

```console runnable
$ psql -w -X -d learner -c "select dblink_build_sql_insert('cn_log', '1', 1, '{1}', '{9}') as insert_statement"
                insert_statement                 
-------------------------------------------------
 INSERT INTO cn_log(id,note) VALUES('9','first')
(1 row)
```

Five arguments: the table, the list of key column positions, how many of them there are, the key values to look the local row up by, and the key values to write into the statement. The function read the local row with id one, which is the row whose note is the word first, and produced an insert statement carrying that note and the new key.

```console runnable
$ psql -w -X -d learner -c "select dblink_build_sql_update('cn_log', '1', 1, '{1}', '{9}') as update_statement"
                     update_statement                      
-----------------------------------------------------------
 UPDATE cn_log SET id = '9', note = 'first' WHERE id = '9'
(1 row)
```

The same five arguments produce an update. Both the set list and the where clause use the new key, which is correct for the job the function is for and surprising if you expected otherwise: the statement is meant for a server that already has the row under the new key, and the where clause finds it there.

```console runnable
$ psql -w -X -d learner -c "select dblink_build_sql_delete('cn_log', '1', 1, '{2}') as delete_statement"
         delete_statement          
-----------------------------------
 DELETE FROM cn_log WHERE id = '2'
(1 row)
```

The delete needs no new key and no local row, only the key to remove.

All three return text. Nothing was sent anywhere, and the statements are built from the local table's column list and the local row's values, which means the remote table has to look like the local one for them to work. They are the one part of the module that feels like a half finished replication tool, because that is what they are.

## When the connection does not happen

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('bad', 'this is not a conninfo')" 2>&1 | head -2
ERROR:  could not establish connection
DETAIL:  missing "=" after "this" in connection info string
```

A connection string that is not one fails inside libpq, before any server is involved, and the detail line names the first word it could not parse.

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('bad', 'dbname=nosuchdb')" 2>&1 | head -2
ERROR:  could not establish connection
DETAIL:  connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  database "nosuchdb" does not exist
```

A database that does not exist fails at the server, and the detail line carries the whole of the remote failure: the socket it tried, and the error the server sent back.

```console runnable
$ psql -w -X -d learner -c "select * from dblink('nosuchconn', 'select 1') as t(a int)" 2>&1 | head -2
ERROR:  could not establish connection
DETAIL:  missing "=" after "nosuchconn" in connection info string
```

This one is the trap. The function takes either a connection name or a connection string as its first argument, and it cannot tell them apart except by trying. A name that was never opened is therefore read as a connection string, and the error is the parse failure from two blocks above rather than anything about a missing connection. The detail line naming your connection name as the word it wanted an equals sign after is the only clue.

## A server instead of a string

A connection string in a query is a connection string in a query. Everybody who can read the query can read the string, and changing the host means finding every copy. The module accepts the name of a foreign server in place of the string, which moves both problems into the catalogue.

```console runnable
$ psql -w -X -q -d learner -c "create server cn_srv foreign data wrapper dblink_fdw options (dbname 'learner')" -c "create user mapping for learner server cn_srv options (user 'learner')"
```

A server and a user mapping. The server carries the options that are the same for everybody, the mapping carries the ones that are per role, and the wrapper named on the server is the one with no handler. Its validator is what checked these options.

```console runnable
$ psql -w -X -d learner -c "select srvname, fdwname, srvoptions::text as server_options, (select umoptions::text from pg_user_mapping) as mapping_options from pg_foreign_server s join pg_foreign_data_wrapper w on w.oid = s.srvfdw order by 1"
 srvname |  fdwname   |  server_options  | mapping_options 
---------+------------+------------------+-----------------
 cn_srv  | dblink_fdw | {dbname=learner} | {user=learner}
(1 row)
```

One server, one wrapper, the server's options and the mapping's options.

```console runnable
$ psql -w -X -d learner -c "select dblink_connect('s', 'cn_srv') as by_server_name" 2>&1 | head -3
ERROR:  could not establish connection
DETAIL:  connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  Peer authentication failed for user "learner"
```

And connecting by server name fails.

This is worth reading carefully, because the string with no user in it worked earlier and this one does not. The mapping said user equals learner, so that is the role the connection asked for, and the local socket is set up for peer authentication, which requires the operating system account making the connection to match the role being requested. The account making the connection is the one the server runs as, which is postgres, not learner. The section above where the remote role came back as postgres is the same fact seen from the other side: with no user option the connection inherits that account and succeeds, and the moment you name a different role the mismatch is refused. The module on [[client-authentication]] is where peer authentication is set out.

```console runnable
$ psql -w -X -q -d learner -c "alter user mapping for learner server cn_srv options (set user 'postgres')"
```

```console runnable
$ psql -w -X -d learner -c "select umoptions::text as mapping_options from pg_user_mapping" -c "select dblink_connect('s', 'cn_srv') as by_server_name" -c "select * from dblink('s', 'select current_database(), current_user') as t(db text, who text)" -c "select dblink_disconnect('s')"
 mapping_options 
-----------------
 {user=postgres}
(1 row)

 by_server_name 
----------------
 OK
(1 row)

   db    |   who    
---------+----------
 learner | postgres
(1 row)

 dblink_disconnect 
-------------------
 OK
(1 row)
```

Change the mapping to name the account the server actually runs as and the connection works, by server name, with no string in the query at all.

On a real pair of servers the mapping would carry a user and a password, the password would be in the catalogue where only the mapping's owner can read it, and the query would carry nothing but the server name. That is the whole reason to prefer this form, and it is the same arrangement the module on [[extensions]] uses for the foreign data wrapper.

```console runnable
$ psql -w -X -d learner -c "create foreign table cn_remote (id int) server cn_srv"
CREATE FOREIGN TABLE
```

Now the strange part. A foreign table on a wrapper with no handler is created without complaint. The create statement checked the wrapper exists, checked the server exists, checked the options against the validator, and wrote the catalogue row.

```console runnable
$ psql -w -X -d learner -c "select * from cn_remote" 2>&1 | head -2
ERROR:  foreign-data wrapper "dblink_fdw" has no handler
```

And reading it fails, because there is no handler to produce a plan with. The refusal is as late as it could possibly be: not at create time, not at plan time in any way you can see before the error, but on execution.

So the wrapper exists to hold connection options for the connect function and for nothing else. It is a way of putting a conninfo string in the catalogue, wearing the clothes of a foreign data wrapper because that is where the catalogue keeps connection options. Anybody who writes a foreign table on it has misread what it is for, and the server will let them do it.

```console runnable
$ psql -w -X -q -d learner -c "drop foreign table cn_remote"
```

## What a role without a password may do

```console runnable
$ psql -w -X -q -d learner -c "create role cn_user"
```

```console runnable
$ psql -w -X -d learner -c "set role cn_user" -c "select current_user" -c "select dblink_connect('dbname=learner')" 2>&1 | head -8
SET
 current_user 
--------------
 cn_user
(1 row)

ERROR:  password or GSSAPI delegated credentials required
DETAIL:  Non-superusers must provide a password in the connection string or send delegated GSSAPI credentials.
```

A role with no superuser attribute, and the ordinary connect function refuses it. The message is about a password; the detail line says why in one sentence.

The reason is the section above. A connection string with no credentials connects as the operating system account of the server, which is usually a superuser, and the whole point of the restriction is that a non-superuser must not be able to borrow that. Requiring a password in the string means the role has to present a credential that belongs to the account it is asking for, which it can only do if somebody gave it one.

```console runnable
$ psql -w -X -d learner -c "set role cn_user" -c "select dblink_connect_u('dbname=learner')" 2>&1 | head -3
SET
ERROR:  permission denied for function dblink_connect_u
```

The other function is the one that does not apply that check, which is exactly why it is revoked. Its name ends in u for unrestricted. The permission denied here is the catalogue entry from the first section doing its work, and the reason the module ships the function at all is that a superuser can grant it to a role that genuinely needs it, having thought about what that role could then reach.

```console runnable
$ psql -w -X -d learner -c "set role cn_user" -c "select dblink_connect('cn_srv')" 2>&1 | head -3
SET
ERROR:  user mapping not found for user "cn_user", server "cn_srv"
```

And a role with no mapping on the server cannot use the server either, which is the third refusal and the one that makes the server form safe to hand out: a role can only connect through a server that somebody made a mapping for it on, and the mapping is where the credential lives. The module on [[roles-and-security]] has the general form of this.

```console runnable
$ psql -w -X -q -d learner -c "drop role cn_user" -c "drop user mapping for learner server cn_srv" -c "drop server cn_srv"
```

## The wrapper that has a handler

```console runnable
$ psql -w -X -q -d learner -c "create extension postgres_fdw" -c "create server cn_pg foreign data wrapper postgres_fdw options (dbname 'learner')" -c "create user mapping for learner server cn_pg options (user 'postgres')" -c "create foreign table cn_f_log (id int, note text) server cn_pg options (table_name 'cn_log')"
```

```console runnable
$ psql -w -X -d learner -c "select id, note from cn_f_log order by id"
 id |    note     
----+-------------
  1 | first
  2 | second
  3 | from dblink
(3 rows)
```

The same three rows, through a foreign table on the other wrapper. Note what is not here: no connection string, no column definition list, no function call. The table has columns, and they were declared once in the catalogue rather than in every query.

```console runnable
$ psql -w -X -d learner -c "explain (costs on, verbose off) select id from cn_f_log where id = 2"
                           QUERY PLAN                            
-----------------------------------------------------------------
 Foreign Scan on cn_f_log  (cost=100.00..149.71 rows=15 width=4)
(1 row)
```

A foreign scan, with a cost that starts at a hundred and an estimate of fifteen rows. Fifteen is wrong too, but it is wrong in a way that came from somewhere: the planner applied its default selectivity for an equality against a table it has no statistics for. Compare it with the thousand rows the function scan estimated and the difference is that this estimate can be improved by running analyze on the foreign table, and that one cannot be improved at all.

```console runnable
$ psql -w -X -d learner -c "explain (verbose on, costs off) select id from cn_f_log where id = 2" | head -5
                         QUERY PLAN                          
-------------------------------------------------------------
 Foreign Scan on public.cn_f_log
   Output: id
   Remote SQL: SELECT id FROM public.cn_log WHERE ((id = 2))
```

And the plan carries the statement it is going to send. The where clause went with it, because the wrapper knows the remote server speaks the same SQL and can decide what it is safe to push across. The function form sends whatever string you wrote and nothing else can be decided about it.

```console runnable
$ psql -w -X -d learner -c "select w.fdwname, w.fdwhandler::regproc::text as handler, count(s.oid) as servers from pg_foreign_data_wrapper w left join pg_foreign_server s on s.srvfdw = w.oid group by 1,2 order by 1"
   fdwname    |       handler        | servers 
--------------+----------------------+---------
 dblink_fdw   | -                    |       0
 postgres_fdw | postgres_fdw_handler |       1
(2 rows)
```

Two wrappers, one with a handler and one without, and the server count beside each. Everything in the last four blocks follows from that first column.

The module on [[extensions]] has the lesson on the wrapper with the handler, and the lesson on reading a file as a table is in the module on [[loading-and-unloading-data]]. What this lesson adds is the contrast: the function form is for a query you compose at runtime against a server you may not know in advance, and the foreign table form is for a table you will query many times and want the planner to understand.

```console runnable
$ psql -w -X -q -d learner -c "drop foreign table cn_f_log" -c "drop user mapping for learner server cn_pg" -c "drop server cn_pg" -c "drop extension postgres_fdw"
```

## A notification out of a trigger

```console runnable
$ psql -w -X -q -d learner -c "create extension tcn"
```

```console runnable
$ psql -w -X -d learner -c "select proname, pg_get_function_result(oid) as result, provolatile from pg_proc d where pronamespace = 'public'::regnamespace and exists (select 1 from pg_depend dd join pg_extension e on e.oid = dd.refobjid where dd.objid = d.oid and dd.refclassid = 'pg_extension'::regclass and e.extname = 'tcn')"
            proname            | result  | provolatile 
-------------------------------+---------+-------------
 triggered_change_notification | trigger | v
(1 row)
```

One function, returning a trigger, volatile. That is the whole module: no types, no operators, no views, one function to hang on a table.

```console runnable
$ psql -w -X -q -d learner -c "create trigger cn_log_tcn after insert or update or delete on cn_log for each row execute function triggered_change_notification()"
```

```console runnable
$ psql -w -X -d learner -c "listen tcn" -c "insert into cn_log values (4, 'fourth')" -c "update cn_log set note = 'changed' where id = 4" -c "delete from cn_log where id = 4" 2>&1 | sed -E 's/PID [0-9]+/PID <the backend that wrote the row>/'
LISTEN
INSERT 0 1
Asynchronous notification "tcn" with payload ""cn_log",I,"id"='4'" received from server process with PID <the backend that wrote the row>.
UPDATE 1
Asynchronous notification "tcn" with payload ""cn_log",U,"id"='4'" received from server process with PID <the backend that wrote the row>.
DELETE 1
Asynchronous notification "tcn" with payload ""cn_log",D,"id"='4'" received from server process with PID <the backend that wrote the row>.
```

A listen, three statements and three notifications.

The channel is tcn, which is the default when the trigger is created with no argument. The payload is the table name, a letter for the operation, and then the primary key column and its value. Insert, update and delete give I, U and D. Everything in the payload is quoted the way an identifier is quoted, which is deliberate: a client that reads the payload can paste the key straight into a query.

The process identifier at the end of each line is psql telling you which backend the notification came from, and it is masked in this lesson because it is a different number every run.

What the payload does not contain is the row. It names the row and nothing else, which is the design: a notification is limited in length, a row is not, and a client that wants the new values has to come and read them. That makes the module a cache invalidation tool rather than a replication one.

```console runnable
$ psql -w -X -q -d learner -c "drop trigger cn_log_tcn on cn_log" -c "create trigger cn_log_tcn after insert on cn_log for each row execute function triggered_change_notification('cn_channel')"
```

```console runnable
$ psql -w -X -d learner -c "listen cn_channel" -c "insert into cn_log values (5, 'fifth')" 2>&1 | sed -E 's/PID [0-9]+/PID <the backend that wrote the row>/'
LISTEN
INSERT 0 1
Asynchronous notification "cn_channel" with payload ""cn_log",I,"id"='5'" received from server process with PID <the backend that wrote the row>.
```

A trigger created with one argument notifies on that channel instead. One table can have several of these on different channels, and a client listens to the one it cares about.

```console runnable
$ psql -w -X -q -d learner -c "drop trigger cn_log_tcn on cn_log" -c "delete from cn_log where id > 2" -c "create table cn_nokey (id int, note text)" -c "create trigger cn_nokey_tcn after insert on cn_nokey for each row execute function triggered_change_notification()"
```

```console runnable
$ psql -w -X -d learner -c "insert into cn_nokey values (1, 'x')" 2>&1 | head -2
ERROR:  triggered_change_notification: must be called on a table with a primary key
```

A table with no primary key is refused, and it is refused at insert time rather than at create trigger time, because the function is what checks and the function does not run until a row changes. That is the ordinary shape of a trigger function's complaints and it is worth seeing once: a trigger that was accepted is not a trigger that works.

The reason for the requirement is the payload. The notification names the row by its key, and a table with no key has nothing to name it by.

```console runnable
$ psql -w -X -q -d learner -c "drop table cn_nokey" -c "drop extension tcn"
```

## A guard on the way in

The second of the two libraries from the first section hooks the statement that sets a password.

```console runnable
$ sed -E "s/'[^']*'/'<a three letter password>'/" cn-pw.sql
create role cn_weak login password '<a three letter password>';
```

The file holds one statement creating a role with a three letter password, shown here with the password itself replaced.

```console runnable
$ psql -w -X -d learner -c "load 'passwordcheck'" -f cn-pw.sql 2>&1 | head -3
LOAD
psql:cn-pw.sql:1: ERROR:  password is too short
DETAIL:  password must be at least "passwordcheck.min_password_length" (8) bytes long
```

A bare load statement puts the library in this backend, and the next statement is refused. The detail line names the setting that decided, and the length it wants.

```console runnable
$ psql -w -X -d learner -c "select count(*) as roles_created from pg_roles where rolname = 'cn_weak'"
 roles_created 
---------------
             0
(1 row)
```

No role was created. The check runs before the password is stored and the whole statement failed, which is the only useful place for a check like this to run.

```console runnable
$ psql -w -X -d learner -c "select count(*) as settings from pg_settings where name like 'passwordcheck%'"
 settings 
----------
        0
(1 row)
```

```console runnable
$ psql -w -X -d learner -c "load 'passwordcheck'" -c "select name, setting, context from pg_settings where name like 'passwordcheck%'"
LOAD
               name                | setting |  context  
-----------------------------------+---------+-----------
 passwordcheck.min_password_length | 8       | superuser
(1 row)
```

And the setting the detail line named does not exist until the library is loaded, which is the same behaviour the statement statistics module showed in the lesson on the diagnostic modules: a library's settings are registered by its initialisation code, so they appear in a session that has loaded it and are absent from one that has not.

Loaded this way the check is worth nothing as a policy, because it only applies to the session that loaded it and any role that can set a password can simply not load it. The library is of use only in the preload setting, where it is in every backend from the start and no session can drop it. That is the whole reason the module on [[configuration]] spends a section on which of the three preload settings needs a restart.

## The same questions in MySQL

```console runnable
$ mysql learner -e "select engine, support, comment from information_schema.engines where engine in ('FEDERATED','CSV','InnoDB','BLACKHOLE') order by engine"
engine	support	comment
BLACKHOLE	YES	/dev/null storage engine (anything you write to it disappears)
CSV	YES	CSV storage engine
FEDERATED	NO	Federated MySQL storage engine
InnoDB	DEFAULT	Supports transactions, row-level locking, and foreign keys
```

Four of the engines this server was built with. The question here is the equivalent of the connection module, and the answer is the row in the middle: there is an engine whose tables live on another server, and this build says no in the support column.

```console runnable
$ mysql learner -e "select plugin_name, plugin_status from information_schema.plugins where plugin_name in ('FEDERATED','CSV') order by 1"
plugin_name	plugin_status
CSV	ACTIVE
FEDERATED	DISABLED
```

The plugin view says why. The engine is compiled in and disabled, which is the state a storage engine is in when the server was built with it and started without it. Turning it on needs a server option and a restart, which is not something to do to a running course server.

```console runnable
$ mysql learner -e "create table cn_m_fed (id int primary key, note varchar(20)) engine=federated connection='mysql://learner@127.0.0.1:3306/learner/cn_log'" 2>&1 | head -2
ERROR 1286 (42000) at line 1: Unknown storage engine 'federated'
```

So the create statement fails, and it fails with the message for an engine that is not there rather than anything about federation. The connection string in that statement is the whole of the configuration a federated table takes: a user, a host, a port, a database and a table at the other end, written into the table definition. One table, one remote table, fixed at create time.

That is a narrower thing than either of the Postgres forms. There is no function that takes a query string, and no planner line showing what was pushed across.

```console runnable
$ mysql learner -e "create table cn_m_csv (id int not null, note varchar(20) not null) engine=csv; insert into cn_m_csv values (1, 'in a file'); select id, note from cn_m_csv"
id	note
1	in a file
```

The comma separated engine is a different answer to a different question, and it works. A table in that engine is a file of comma separated values in the data directory, which is as close as this server comes to reading a file as a table, with two differences worth knowing: the columns must be declared not null, and the file is written as well as read.

```console runnable
$ mysql learner -e "select table_name, engine, row_format from information_schema.tables where table_schema = 'learner' and table_name = 'cn_m_csv'"
TABLE_NAME	ENGINE	ROW_FORMAT
cn_m_csv	CSV	Dynamic
```

The engine and the row format of the table that was just created, which is how you confirm from the catalogue that the rows are not in the ordinary place.

```console runnable
$ mysql learner -e "show variables like 'local_infile'; show variables like 'secure_file_priv'"
Variable_name	Value
local_infile	OFF
Variable_name	Value
secure_file_priv	/var/lib/mysql-files/
```

The two variables that govern reading a file from the client side and from the server side. The first is off, so a client cannot ask the server to read a local file. The second names the one directory the server will read from and write to, which is the arrangement that replaces reading an arbitrary path.

## The same questions in SQLite

```console runnable
$ sqlite3 /home/learner/disc/cn1/cn-one.db "create table a (id int primary key, note text)" "insert into a values (1,'in the first file')"
```

```console runnable
$ sqlite3 /home/learner/disc/cn1/cn-two.db "create table b (id int primary key, note text)" "insert into b values (1,'in the second file')"
```

Two files, a table in each.

```console runnable
$ sqlite3 /home/learner/disc/cn1/cn-one.db "attach database '/home/learner/disc/cn1/cn-two.db' as two" "select a.note, b.note from a join two.b b on b.id = a.id" "pragma database_list"
in the first file|in the second file
0|main|/home/learner/disc/cn1/cn-one.db
2|two|/home/learner/disc/cn1/cn-two.db
```

One statement attaches the second file to the connection under a name, and then one query joins across both. The database listing shows the two of them with their numbers and paths.

This is the whole of what SQLite offers here, and it is both more and less than the other two engines. More, because there is no module to install, no connection string, no credential and no server: a file is attached and its tables are in the same namespace as yours. Less, because the other file has to be a file this process can open, so there is no remote anything.

```console runnable
$ sqlite3 /home/learner/disc/cn1/cn-one.db "attach database '/home/learner/disc/cn1/cn-two.db' as two" "explain query plan select a.note from a join two.b b on b.id = a.id"
QUERY PLAN
|--SCAN a
`--SEARCH b USING COVERING INDEX sqlite_autoindex_b_1 (id=?)
```

The plan is the one that makes the point. Both tables are in the same plan, the join is an ordinary nested loop, and the inner side used the index the other file's table has. There is no boundary in the plan at all, because there is no boundary: one process is reading two files.

```console runnable
$ sqlite3 /home/learner/disc/cn1/cn-one.db "attach database 'file:/home/learner/disc/cn1/cn-two.db?mode=ro' as ro" "select count(*) as rows_read from ro.b"
1
```

A read only attachment, which is the thing to reach for when the other file is somebody else's. The mode goes in a URI rather than in an option, and the count proves it worked.

```console runnable
$ sqlite3 :memory: "select count(*) as csv_module from pragma_module_list() where name = 'csv'"
0
```

```console runnable
$ sqlite3 :memory: ".load /var/tmp/nosuch" 2>&1 | head -2
Error: /var/tmp/nosuch.so: cannot open shared object file: No such file or directory
```

The comma separated module the other engine has as a storage engine exists for SQLite too, as a loadable extension, and this build does not include it. The second block is what a missing extension looks like: the loader appended the shared library suffix to the name and could not find the file. Nothing in this lesson installs one, and the module on [[other-engines]] is where what each build includes is compared.

## Clearing up

```console runnable
$ psql -w -X -q -d learner -c "drop table cn_log" -c "drop extension dblink"
```

```console runnable
$ psql -w -X -d learner -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'cn%') as relations, (select count(*) from pg_foreign_server) as servers, (select count(*) from pg_foreign_data_wrapper) as wrappers, (select count(*) from pg_roles where rolname like 'cn%') as roles"
 extensions | relations | servers | wrappers | roles 
------------+-----------+---------+----------+-------
          1 |         0 |       0 |        0 |     0
(1 row)
```

Five counts: the one extension the database started with, no tables of this lesson's, no foreign servers, no foreign data wrappers, and no roles. The wrapper count is zero because the wrapper came with the module and went with it.

```console runnable
$ mysql learner -e "drop table cn_m_csv"
```

```console runnable
$ mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'cn%'"
tables_left
0
```

And the other engine is clean too.

## What to remember

A connection string with no user name connects as the operating system account the server runs as, which on an ordinary installation is a superuser, and that single fact explains every privilege rule in the module.

The connect function with the plain name refuses a non-superuser with no password in the string; the one whose name ends in u does not make that check, and is revoked in the catalogue so that granting it is a decision somebody has to make.

An unnamed connection works and does not appear in the list of connections, because the list only reports the named ones and returns null rather than an empty array when there are none.

Connections belong to the backend, not to the transaction: one opened inside a transaction survives its rollback, and one opened in another session is invisible to yours.

A statement run at the other end commits at the other end, and a local rollback does not touch it. There is no two phase commit anywhere in this module.

The column definition list is checked when the rows arrive, so a wrong count is an error about the row type and a wrong type is an ordinary conversion error.

The planner estimates a thousand rows for the function form whatever the remote query says, and that estimate cannot be improved; the foreign table form gets a real estimate that analyze can sharpen, and its plan shows the statement it will send.

A connection is busy until its result has been read, the result can be read once, and reading again gives no rows rather than an error.

The first argument of most functions in the module is either a connection name or a connection string, and a name that was never opened is read as a string, so the error you get for a missing connection is a parse failure naming your connection name.

The wrapper the module adds has a validator and no handler, so it can hold connection options for the connect function, a foreign table on it is accepted, and reading that table fails at execution with a complaint about the missing handler.

The notification module names the changed row by its primary key and never carries the row, which makes it a way to invalidate a cache rather than a way to copy data, and it refuses a table with no primary key when the first row changes.

A password check library loaded into one session only guards that session, so the only useful place for it is the preload setting, where no session can be without it.
```quiz
id: cn-q1
question: A superuser calls the module's main function with the connection string dbname=learner and asks the other end for current_user. The answer is postgres, not the role that typed the command. Why?
options:
  - text: The string named no user, so libpq used the operating system account of the process making the connection, which is the account the server runs as
    correct: true
    explain: The connection is made by a backend of the server, and a backend runs as the account that started the server, which on this installation is postgres. With no user option in the string, libpq defaults the role to that account name, and the local socket's peer authentication is satisfied because the two match. This is why the module is not trusted and why a non-superuser calling it must supply a password.
  - text: The module always connects as the role that owns the extension
    why: Nothing about the owner of the extension is consulted. Name a user in the string or in a user mapping and that is the role the connection asks for, which is what the mapping section of the lesson shows failing.
  - text: The connection was made with the superuser variant of the connect function, which escalates
    why: The variant whose name ends in u skips a privilege check on the caller. It does not change which account the connection is made as, and the block in question used the plain function.
  - text: current_user inside a remote query always reports the account that owns the data directory
    why: It reports the role the session is running as, exactly as it does locally. A connection that named a different role would report that role, or be refused by the authentication method.
```
```quiz
id: cn-q2
question: One function in the module has an access control list in the catalogue and the obvious candidate does not. Which one is restricted, and what does the restriction buy?
options:
  - text: The variant whose name ends in u, because it is the one that does not require a non-superuser to supply a password
    correct: true
    explain: The plain connect function refuses a caller with no superuser attribute unless the connection string carries a password, which stops that caller borrowing the server's own operating system account. The unrestricted variant skips that check, so it is revoked from the public and executable only by the role that installed the module. Granting it is then a decision a superuser makes about a role they have thought about.
  - text: The plain connect function, because it is the one that can open a connection at all
    why: It has no access control list, so the default applies and every role may execute it. What protects it is the check it makes on the caller at run time, not a catalogue entry.
  - text: The function that runs a statement at the other end, because that is the one that writes
    why: It has no entry either. Any role may call it, and whether the statement succeeds depends on the role the connection was made as.
  - text: The validator function for the wrapper, because it parses options
    why: A validator is called by the server when options are set and is of no use to anybody calling it directly. It carries no access control list.
```
```quiz
id: cn-q3
question: A transaction opens, runs an insert at the other end with the module's exec function, and rolls back. What is in the remote table?
options:
  - text: The row, because the remote statement ran in its own transaction on its own connection and committed when it finished
    correct: true
    explain: The connection is a separate session with a transaction of its own. The local rollback undoes local work and knows nothing about the other end. There is no two phase commit in the module, so a procedure that writes in both places has two transactions and an error between them leaves the remote half committed.
  - text: Nothing, because the module joins the remote statement to the local transaction
    why: Nothing in the module does that. Joining two servers into one transaction needs a prepared transaction on each and a coordinator to commit them, which the module neither provides nor pretends to.
  - text: Nothing, because the rollback closed the connection and discarded the queued statement
    why: The statement was not queued, it ran and reported that it inserted a row. A rollback does not even close the connection, as the lesson shows with a connection opened inside a transaction that survives it.
  - text: The row, but only until the next checkpoint, when the uncommitted change is discarded
    why: A checkpoint writes committed data to disk and has nothing to do with visibility. The remote transaction committed, so the row is as permanent as any other.
```
```quiz
id: cn-q4
question: An explain of a query through the module's main function reports a cost of ten and an estimate of a thousand rows, against a two row remote table with an equality on its primary key. What would improve that estimate?
options:
  - text: Nothing, because the planner can only see a function call with two string arguments and has no way to learn anything about the remote query
    correct: true
    explain: The thousand rows and the cost of ten are the defaults for a set returning function with no estimate of its own. The planner cannot parse the query string, cannot ask the other end about it, and has no statistics to fall back on. The foreign table form is the one that gets a real estimate, because the catalogue knows which remote table it reads and analyze can collect statistics for it.
  - text: Running analyze on the local table named in the remote query
    why: The local table is not what the query reads. The remote server reads its own copy, and the local statistics play no part in the estimate for a function scan.
  - text: Declaring the function's row estimate with a support function
    why: The module's function has no support function and you cannot add one to somebody else's C function. Even a correct estimate would be a constant, not something derived from the query string.
  - text: Adding a column definition list that matches the remote query exactly
    why: The definition list is already correct in that block. It tells the server the shape of the rows, not how many there will be.
```
```quiz
id: cn-q5
question: A query is sent asynchronously, the busy flag reads one, the result is read, and the busy flag reads zero. A second read of the result returns no rows. What does that tell you about the connection?
options:
  - text: The connection became free when the result was read rather than when the query finished, and a result can only be collected once
    correct: true
    explain: The busy flag reports whether there is an uncollected result, not whether the remote query is still running. Reading the result both collects the rows and clears the state, which is why the flag goes to zero only after the read. The second read returning an empty set rather than an error is the libpq convention showing through, where a null result means there is nothing more to collect.
  - text: The second read failed silently because the connection had already been closed
    why: The connection was still open, and the disconnect that followed in the same block succeeded. An empty result is not a failure.
  - text: The result was cached locally, and the cache was invalidated by the busy flag going to zero
    why: Nothing is cached. The rows were returned to the query that read them and the connection has no further results to give.
  - text: The query ran twice and the second run returned no rows
    why: Nothing was sent a second time. Reading a result does not re-execute anything.
```
```quiz
id: cn-q6
question: A session opens a connection called a, then calls the main function with the first argument nosuchconn. The error complains that an equals sign is missing after nosuchconn. What happened?
options:
  - text: The first argument is either a connection name or a connection string, and a name that was never opened is tried as a string
    correct: true
    explain: Most functions in the module accept both forms in the same argument and have no way to tell them apart except by looking for an open connection with that name. When there is none, the value is passed to libpq as a connection string, and libpq reports the parse failure. The detail line naming your connection name as the word it wanted an equals sign after is the only clue that the name was the problem.
  - text: The connection name must contain an equals sign, which the module uses as a separator
    why: Connection names are ordinary identifiers, as the names one and two in the lesson show. The equals sign belongs to the key value syntax of a connection string.
  - text: The connection called a was still open and the module refuses a second connection in one session
    why: The lesson opens two named connections at once in an earlier block. There is no limit of one.
  - text: The name was right but the connection had expired, and the error is how the module reports a dead connection
    why: There is no expiry. A connection lasts until it is disconnected or the session ends, and a broken one gives an error about the connection rather than about parsing a string.
```
```quiz
id: cn-q7
question: The wrapper the module adds has a validator and no handler. A foreign table is created on a server using it, and the create statement succeeds. What happens next?
options:
  - text: Reading the table fails at execution with a complaint that the wrapper has no handler
    correct: true
    explain: The create statement checks that the wrapper and server exist and passes the options to the validator, all of which succeed. The handler is what produces a plan and fetches rows, and it is only looked for when the table is read. So the catalogue accepts a table that can never be queried, and the wrapper's real purpose is to hold a connection string for the connect function rather than to carry a table at all.
  - text: Reading the table returns no rows, because there is no handler to produce any
    why: An absent handler is an error, not an empty result. The server has no way to scan the table and says so.
  - text: Reading the table falls back to the module's main function with the server's options
    why: There is no such fallback. The connect function takes a server name deliberately and explicitly; nothing connects the foreign table machinery to it.
  - text: The create statement should have failed, and accepting it is a bug in the validator
    why: The validator's job is to check the options, which were valid. Whether a wrapper can carry a table is not something the create statement checks.
```
```quiz
id: cn-q8
question: A trigger from the notification module fires on an update and the payload reads as the table name, the letter U, and the primary key column with its value. What is the payload missing, and what does that make the module good for?
options:
  - text: The row itself, which is why the module suits cache invalidation rather than copying data
    correct: true
    explain: The notification names the changed row and nothing more. A listening client that wants the new values has to connect and read them, which is exactly what a cache wants to be told to do. It also explains the one requirement the function has, which is a primary key, since without one there is no way to name the row. A notification has a length limit and a row does not.
  - text: The name of the role that made the change, which the module leaves out for privacy
    why: Nothing about privacy is involved and no role name is omitted deliberately. The payload is the table, the operation and the key, by design.
  - text: The old values, which are available in a second notification sent after the first
    why: One row change sends one notification. There is no second one, and no old values anywhere in the payload.
  - text: The transaction identifier, without which a client cannot tell whether the change committed
    why: Notifications are only delivered at commit, so a client that receives one already knows the change committed. That is a property of the notification mechanism rather than of this module.
```
```quiz
id: cn-q9
question: A session runs a bare load of the password checking library and the next create role with a short password is refused. Why is that arrangement worth nothing as a policy?
options:
  - text: The library is only in the backend that loaded it, so any session that does not load it is unaffected
    correct: true
    explain: A bare load maps the library into one backend. The hook it installs is therefore in that backend only, and a role that can set a password can simply open a session and not load it. The only useful place for the library is the preload setting, which puts it in every backend from the start and leaves no session able to be without it. That setting needs a restart, which is the cost of a policy that actually holds.
  - text: The check only inspects the password's length, which any attacker can satisfy
    why: The length is what this library's one setting controls, and a longer password is genuinely better. The problem with the arrangement is where the library is loaded, not what it checks.
  - text: The refusal happened after the role was created, so the weak password was stored anyway
    why: The count after the refusal is zero. The check runs before the password is stored and the whole statement failed.
  - text: Loading a library in a session needs a superuser, so an ordinary role could not have loaded it in the first place
    why: That is true of this library's setting rather than of the load, and it is beside the point. The question is what stops a role from skipping the check, and the answer is that nothing does.
```

```task
id: p-cn-module
title: "The module, a connection, and who you are at the other end"
folder: /home/learner/lab/conn-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/conn-1
  cd /home/learner/lab/conn-1
  rm -f modules.txt connections.txt remote.txt done.txt
  psql -w -X -q -d learner -c "drop table if exists cn1_log" -c "drop extension if exists dblink" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table cn1_log (id int primary key, note text not null)" -c "insert into cn1_log values (1, 'first'), (2, 'second')" > /dev/null 2>&1
goal: |
  Read the connection modules off the shelf, install the one that opens connections, and find out what a connection string with no user name connects as, writing four files in /home/learner/lab/conn-1. The table cn1_log of two rows is already there and nothing is installed. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `modules.txt` -- the four extensions with their default version, trusted and superuser flags and comment, then the two libraries that have no control file listed from the library directory with the count of control files they have, then the catalogue bill of the module you installed, then its function and distinct name counts, then the names of the ones that return a set, then every function that has an access control list with its argument count, then the wrapper the module added with its handler and validator.
  2. `connections.txt` -- an unnamed connection with the list of connections while it is open and its close, then two named connections with the list and both closes, then whether a new session sees any, then a connection opened inside a transaction that rolls back, with the list after the rollback and its close.
  3. `remote.txt` -- the local role and then the role and superuser setting at the other end of a connection string that names only a database, then a two column remote query read through a column definition list, then the error for a definition list with too many columns, then the error for one with the wrong type, then a remote error with the line that says where it happened, then what a connection name that was never opened gives, then the plan for a query through the function with its cost and row estimate.
  4. `done.txt` -- the count of extensions, of this task's relations and of foreign data wrappers after the module has been dropped.
hints:
  - 'The trusted flag is on pg_available_extension_versions, which has a row per version, so join it to pg_available_extensions and keep only the row whose version is the default one.'
  - 'The bill is the rows of pg_depend whose refclassid is pg_extension and whose deptype is e, grouped by classid cast to regclass.'
  - 'A function with no access control list does not appear in a query that filters on proacl is not null, which is the point of that reading.'
  - 'The list of connections returns null rather than an empty array when there is nothing named, so wrap it in coalesce to a string to see the difference.'
solution: |
  cd /home/learner/lab/conn-1
  rm -f modules.txt connections.txt remote.txt done.txt
  echo "on the shelf:" > modules.txt
  psql -w -X -d learner -tA -F '|' -c "select a.name, a.default_version, v.trusted, v.superuser, a.comment from pg_available_extensions a join pg_available_extension_versions v using (name) where v.version = a.default_version and a.name in ('dblink','postgres_fdw','file_fdw','tcn') order by 1" >> modules.txt
  echo "two libraries and no control files:" >> modules.txt
  ls /usr/lib/postgresql/18/lib/passwordcheck.so /usr/lib/postgresql/18/lib/auth_delay.so >> modules.txt
  psql -w -X -d learner -tAc "select count(*) from pg_available_extensions where name in ('passwordcheck','auth_delay')" >> modules.txt
  psql -w -X -q -d learner -c "create extension dblink"
  echo "the bill:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select d.classid::regclass::text, count(*) from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname = 'dblink' group by 1 order by 1" >> modules.txt
  echo "functions and names:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*) as functions, count(distinct proname) as names from pg_proc d where pronamespace = 'public'::regnamespace and exists (select 1 from pg_depend dd join pg_extension e on e.oid = dd.refobjid where dd.objid = d.oid and dd.refclassid = 'pg_extension'::regclass and e.extname = 'dblink')" >> modules.txt
  echo "the ones that return a set:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select distinct proname from pg_proc d where pronamespace = 'public'::regnamespace and proretset and exists (select 1 from pg_depend dd join pg_extension e on e.oid = dd.refobjid where dd.objid = d.oid and dd.refclassid = 'pg_extension'::regclass and e.extname = 'dblink') order by 1" >> modules.txt
  echo "who may execute:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select proname, pronargs, proacl::text from pg_proc where pronamespace = 'public'::regnamespace and proname like 'dblink%' and proacl is not null order by 1, 2" >> modules.txt
  echo "the wrapper:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select fdwname, fdwhandler::regproc::text, fdwvalidator::regproc::text from pg_foreign_data_wrapper order by 1" >> modules.txt
  echo "an unnamed connection:" > connections.txt
  psql -w -X -d learner -tA -F '|' -c "select dblink_connect('dbname=learner')" -c "select coalesce(dblink_get_connections()::text, 'nothing listed')" -c "select dblink_disconnect()" >> connections.txt
  echo "two named ones:" >> connections.txt
  psql -w -X -d learner -tA -F '|' -c "select dblink_connect('one', 'dbname=learner')" -c "select dblink_connect('two', 'dbname=learner')" -c "select dblink_get_connections()" -c "select dblink_disconnect('one')" -c "select dblink_disconnect('two')" >> connections.txt
  echo "a new session:" >> connections.txt
  psql -w -X -d learner -tAc "select dblink_get_connections() is null" >> connections.txt
  echo "after a rollback:" >> connections.txt
  psql -w -X -q -d learner -tA -F '|' -c "begin" -c "select dblink_connect('t', 'dbname=learner')" -c "rollback" -c "select dblink_get_connections()" -c "select dblink_disconnect('t')" >> connections.txt
  echo "the local role and the remote one:" > remote.txt
  psql -w -X -d learner -tA -F '|' -c "select current_user" -c "select * from dblink('dbname=learner', 'select current_user, current_setting(''is_superuser'')') as t(remote_user text, is_superuser text)" >> remote.txt
  echo "two columns:" >> remote.txt
  psql -w -X -d learner -tA -F '|' -c "select * from dblink('dbname=learner', 'select 1 as a, current_database() as b') as t(a int, b text)" >> remote.txt
  echo "the wrong count:" >> remote.txt
  psql -w -X -d learner -tA -c "select * from dblink('dbname=learner', 'select 1') as t(a int, b int)" >> remote.txt 2>&1
  echo "the wrong type:" >> remote.txt
  psql -w -X -d learner -tA -c "select * from dblink('dbname=learner', 'select ''x''') as t(a int)" >> remote.txt 2>&1
  echo "a remote error:" >> remote.txt
  psql -w -X -d learner -tA -c "select * from dblink('dbname=learner', 'select nosuch') as t(a int)" >> remote.txt 2>&1
  echo "a name that was never opened:" >> remote.txt
  psql -w -X -d learner -tA -c "select * from dblink('nosuchconn', 'select 1') as t(a int)" >> remote.txt 2>&1
  echo "the plan:" >> remote.txt
  psql -w -X -d learner -tAc "explain (costs on) select * from dblink('dbname=learner', 'select id from cn1_log where id = 2') as t(id int)" >> remote.txt
  psql -w -X -q -d learner -c "drop table cn1_log" -c "drop extension dblink"
  echo "left behind:" > done.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'cn1%') as relations, (select count(*) from pg_foreign_data_wrapper) as wrappers" >> done.txt
checks:
  - name: "the modules, the bill and the wrapper"
    run: cd /home/learner/lab/conn-1 && test -s modules.txt && cat modules.txt
    expect: |
      on the shelf:
      dblink|1.2|f|t|connect to other PostgreSQL databases from within a database
      file_fdw|1.0|f|t|foreign-data wrapper for flat file access
      postgres_fdw|1.2|f|t|foreign-data wrapper for remote PostgreSQL servers
      tcn|1.0|t|t|Triggered change notifications
      two libraries and no control files:
      /usr/lib/postgresql/18/lib/auth_delay.so
      /usr/lib/postgresql/18/lib/passwordcheck.so
      0
      the bill:
      pg_foreign_data_wrapper|1
      pg_proc|41
      pg_type|2
      functions and names:
      41|21
      the ones that return a set:
      dblink
      dblink_fetch
      dblink_get_notify
      dblink_get_pkey
      dblink_get_result
      who may execute:
      dblink_connect_u|1|{learner=X/learner}
      dblink_connect_u|2|{learner=X/learner}
      the wrapper:
      dblink_fdw|-|dblink_fdw_validator
  - name: "connections named, unnamed and rolled back"
    run: cd /home/learner/lab/conn-1 && test -s connections.txt && cat connections.txt
    expect: |
      an unnamed connection:
      OK
      nothing listed
      OK
      two named ones:
      OK
      OK
      {one,two}
      OK
      OK
      a new session:
      t
      after a rollback:
      OK
      {t}
      OK
  - name: "the remote role, three errors and the plan"
    run: cd /home/learner/lab/conn-1 && test -s remote.txt && cat remote.txt
    expect: |
      the local role and the remote one:
      learner
      postgres|on
      two columns:
      1|learner
      the wrong count:
      ERROR:  remote query result rowtype does not match the specified FROM clause rowtype
      the wrong type:
      ERROR:  invalid input syntax for type integer: "x"
      a remote error:
      ERROR:  column "nosuch" does not exist
      CONTEXT:  while executing query on unnamed dblink connection
      a name that was never opened:
      ERROR:  could not establish connection
      DETAIL:  missing "=" after "nosuchconn" in connection info string
      the plan:
      Function Scan on dblink t  (cost=0.00..10.00 rows=1000 width=4)
  - name: "nothing left behind"
    run: cd /home/learner/lab/conn-1 && test -s done.txt && cat done.txt
    expect: |
      left behind:
      1|0|0
```

```task
id: p-cn-async
title: "A statement, a cursor and four functions that do not wait"
folder: /home/learner/lab/conn-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/conn-2
  cd /home/learner/lab/conn-2
  rm -f exec.txt cursor.txt async.txt done.txt
  psql -w -X -q -d learner -c "drop table if exists cn2_log" -c "drop extension if exists dblink" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create extension dblink" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table cn2_log (id int primary key, note text not null)" -c "insert into cn2_log values (1, 'first'), (2, 'second')" > /dev/null 2>&1
goal: |
  Run a statement at the other end of a connection and find out what a local rollback does to it, read a remote result through a cursor, and work through the asynchronous functions, writing four files in /home/learner/lab/conn-2. The table cn2_log of two rows is already there and the module is already installed. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `exec.txt` -- a transaction that runs an insert at the other end and rolls back, with the status the statement returned, then every row in the table, then the same shape done locally with the row count that proves the difference.
  2. `cursor.txt` -- a connection, a cursor opened on the whole table, two fetches of two rows, a count of what a third fetch returns, the close and the disconnect, then the error for a cursor name that does not exist with the line that says where it happened.
  3. `async.txt` -- a query sent without waiting with the busy flag before and after reading the result and a count of what a second read returns, then a second send while the connection is busy, then two connections with a query in flight on each and both answers, then a cancel with what the result reader and the error message function say afterwards.
  4. `done.txt` -- the primary key of the table and the three statements the module can build from it, then the count of extensions and of this task's relations after the module has been dropped.
hints:
  - 'The exec function takes a connection string in its first argument just as the main function does, so the statement needs no connect call of its own.'
  - 'A fetch needs the same column definition list the main function needs, and the only way to show that a fetch past the end returned nothing rather than something is to count the rows.'
  - 'The busy flag reports whether there is an uncollected result, so read it before the result and again after.'
  - 'The error from a cancelled query arrives where the result would have, so capture standard error into the file for that block.'
solution: |
  cd /home/learner/lab/conn-2
  rm -f exec.txt cursor.txt async.txt done.txt
  echo "a statement and a rollback:" > exec.txt
  psql -w -X -q -d learner -tA -F '|' -c "begin" -c "select dblink_exec('dbname=learner', 'insert into cn2_log values (3, ''from dblink'')')" -c "rollback" >> exec.txt
  echo "what is in the table:" >> exec.txt
  psql -w -X -d learner -tA -F '|' -c "select id, note from cn2_log order by id" >> exec.txt
  echo "the same statement locally:" >> exec.txt
  psql -w -X -q -d learner -tA -F '|' -c "begin" -c "insert into cn2_log values (4, 'local')" -c "rollback" -c "select count(*) from cn2_log" >> exec.txt
  echo "two fetches and one past the end:" > cursor.txt
  psql -w -X -d learner -tA -F '|' -c "select dblink_connect('c', 'dbname=learner')" -c "select dblink_open('c', 'cur', 'select id, note from cn2_log order by id')" -c "select * from dblink_fetch('c', 'cur', 2) as t(id int, note text)" -c "select * from dblink_fetch('c', 'cur', 2) as t(id int, note text)" -c "select count(*) as past_the_end from dblink_fetch('c', 'cur', 2) as t(id int, note text)" -c "select dblink_close('c', 'cur')" -c "select dblink_disconnect('c')" >> cursor.txt
  echo "a cursor that does not exist:" >> cursor.txt
  psql -w -X -q -d learner -tA -c "select dblink_connect('c', 'dbname=learner')" -c "select * from dblink_fetch('c', 'nosuch', 1) as t(a int)" -c "select dblink_disconnect('c')" >> cursor.txt 2>&1
  echo "sent, busy, read, not busy, nothing more:" > async.txt
  psql -w -X -d learner -tA -F '|' -c "select dblink_connect('a', 'dbname=learner')" -c "select dblink_send_query('a', 'select pg_sleep(1), 42 as answer') as sent" -c "select dblink_is_busy('a') as busy" -c "select * from dblink_get_result('a') as t(slept text, answer int)" -c "select dblink_is_busy('a') as busy_now" -c "select count(*) as more_results from dblink_get_result('a') as t(a text)" -c "select dblink_disconnect('a')" >> async.txt
  echo "a second send while busy:" >> async.txt
  psql -w -X -d learner -tA -F '|' -c "select dblink_connect('a', 'dbname=learner')" -c "select dblink_send_query('a', 'select 1') as first_send" -c "select dblink_send_query('a', 'select 2') as second_send" -c "select dblink_disconnect('a')" >> async.txt 2>&1
  echo "two connections in flight:" >> async.txt
  psql -w -X -d learner -tA -F '|' -c "select dblink_connect('a', 'dbname=learner')" -c "select dblink_connect('b', 'dbname=learner')" -c "select dblink_send_query('a', 'select 1 as n, pg_sleep(1)')" -c "select dblink_send_query('b', 'select 2 as n, pg_sleep(1)')" -c "select n as from_a from dblink_get_result('a') as t(n int, s text)" -c "select n as from_b from dblink_get_result('b') as t(n int, s text)" -c "select dblink_disconnect('a')" -c "select dblink_disconnect('b')" >> async.txt
  echo "a cancel:" >> async.txt
  psql -w -X -d learner -tA -F '|' -c "select dblink_connect('a', 'dbname=learner')" -c "select dblink_send_query('a', 'select pg_sleep(10)')" -c "select dblink_cancel_query('a') as cancelled" -c "select count(*) from dblink_get_result('a') as t(a text)" -c "select dblink_error_message('a') as message" -c "select dblink_disconnect('a')" >> async.txt 2>&1
  echo "the primary key and three statements:" > done.txt
  psql -w -X -d learner -tA -F '|' -c "select * from dblink_get_pkey('cn2_log')" -c "select dblink_build_sql_insert('cn2_log', '1', 1, '{1}', '{9}')" -c "select dblink_build_sql_update('cn2_log', '1', 1, '{1}', '{9}')" -c "select dblink_build_sql_delete('cn2_log', '1', 1, '{2}')" >> done.txt
  psql -w -X -q -d learner -c "drop table cn2_log" -c "drop extension dblink"
  echo "left behind:" >> done.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'cn2%') as relations" >> done.txt
checks:
  - name: "a remote statement outliving a local rollback"
    run: cd /home/learner/lab/conn-2 && test -s exec.txt && cat exec.txt
    expect: |
      a statement and a rollback:
      INSERT 0 1
      what is in the table:
      1|first
      2|second
      3|from dblink
      the same statement locally:
      3
  - name: "a cursor read to the end and one that does not exist"
    run: cd /home/learner/lab/conn-2 && test -s cursor.txt && cat cursor.txt
    expect: |
      two fetches and one past the end:
      OK
      OK
      1|first
      2|second
      3|from dblink
      0
      OK
      OK
      a cursor that does not exist:
      OK
      ERROR:  cursor "nosuch" does not exist
      CONTEXT:  while fetching from cursor "nosuch" on dblink connection named "c"
      OK
  - name: "four functions that do not wait"
    run: cd /home/learner/lab/conn-2 && test -s async.txt && cat async.txt
    expect: |
      sent, busy, read, not busy, nothing more:
      OK
      1
      1
      |42
      0
      0
      OK
      a second send while busy:
      OK
      1
      NOTICE:  could not send query: another command is already in progress
      0
      OK
      two connections in flight:
      OK
      OK
      1
      1
      1
      2
      OK
      OK
      a cancel:
      OK
      1
      OK
      ERROR:  canceling statement due to user request
      CONTEXT:  while executing query on dblink connection named "a"
      ERROR:  canceling statement due to user request
      OK
  - name: "the three built statements and nothing left behind"
    run: cd /home/learner/lab/conn-2 && test -s done.txt && cat done.txt
    expect: |
      the primary key and three statements:
      1|id
      INSERT INTO cn2_log(id,note) VALUES('9','first')
      UPDATE cn2_log SET id = '9', note = 'first' WHERE id = '9'
      DELETE FROM cn2_log WHERE id = '2'
      left behind:
      1|0
```

```task
id: p-cn-server
title: "A server, a notification and the other engines"
folder: /home/learner/lab/conn-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/conn-3
  cd /home/learner/lab/conn-3
  rm -f server.txt tcn.txt engines.txt done.txt cn3-one.db cn3-two.db
  psql -w -X -q -d learner -c "drop foreign table if exists cn3_remote" -c "drop user mapping if exists for learner server cn3_srv" -c "drop server if exists cn3_srv" -c "drop table if exists cn3_log" -c "drop table if exists cn3_nokey" -c "drop role if exists cn3_user" -c "drop extension if exists tcn" -c "drop extension if exists dblink" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table cn3_log (id int primary key, note text not null)" -c "insert into cn3_log values (1, 'first'), (2, 'second')" > /dev/null 2>&1
  mysql learner -e "drop table if exists cn3_m_csv; drop table if exists cn3_m_fed" > /dev/null 2>&1
goal: |
  Put a connection string in a foreign server instead of a query, send a notification out of a trigger, and ask the other two engines the same question, writing four files in /home/learner/lab/conn-3. The table cn3_log of two rows is already there and nothing is installed. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `server.txt` -- the server and its mapping with the wrapper and both option lists, then what connecting by server name gives while the mapping names the role you are, then the changed mapping with the connection and the database and role it reports, then a foreign table created on that wrapper and the error reading it gives, then a role with no password and the three refusals it gets from the two connect functions and the server.
  2. `tcn.txt` -- the one function the notification module adds with its result type and volatility, then an insert, an update and a delete with the notification each one produced, then the same on a channel named in the trigger, then what a table with no primary key gives, then the count of password check settings in a session that has loaded nothing and the setting itself in one that has.
  3. `engines.txt` -- three MySQL engines with their support column and two of them with their plugin status, then a table on the one that is off and a table on the one that is on with its rows and its engine from the catalogue, then the two variables that govern reading a file, then two SQLite files with one attached to the other and a query joining both with the database listing, then the plan for that join, then a read only attachment with its row count and the count of comma separated modules this build has.
  4. `done.txt` -- the counts of extensions, of this task's relations, of foreign servers and of this task's roles, then the count of tables left in the other engine, then the listing that proves the first SQLite file is gone.
hints:
  - 'A user mapping that names a role other than the account the server runs as cannot pass peer authentication on the local socket, which is the refusal the task wants, and altering the mapping to name that account fixes it.'
  - 'A foreign table on a wrapper with no handler is created without complaint, so the error you are after comes from selecting from it.'
  - 'The notification carries the process identifier of the backend that sent it, which is different every run, so replace it with a fixed string before the file is written.'
  - 'The notification module needs a primary key and complains when the first row changes rather than when the trigger is created.'
solution: |
  cd /home/learner/lab/conn-3
  rm -f server.txt tcn.txt engines.txt done.txt
  psql -w -X -q -d learner -c "create extension dblink" -c "create server cn3_srv foreign data wrapper dblink_fdw options (dbname 'learner')" -c "create user mapping for learner server cn3_srv options (user 'learner')"
  echo "the server and the mapping:" > server.txt
  psql -w -X -d learner -tA -F '|' -c "select s.srvname, w.fdwname, s.srvoptions::text, (select umoptions::text from pg_user_mapping) from pg_foreign_server s join pg_foreign_data_wrapper w on w.oid = s.srvfdw order by 1" >> server.txt
  echo "connecting by server name:" >> server.txt
  psql -w -X -d learner -tA -c "select dblink_connect('s', 'cn3_srv')" >> server.txt 2>&1
  psql -w -X -q -d learner -c "alter user mapping for learner server cn3_srv options (set user 'postgres')"
  echo "the mapping changed:" >> server.txt
  psql -w -X -d learner -tA -F '|' -c "select umoptions::text from pg_user_mapping" -c "select dblink_connect('s', 'cn3_srv')" -c "select * from dblink('s', 'select current_database(), current_user') as t(db text, who text)" -c "select dblink_disconnect('s')" >> server.txt
  echo "a foreign table on a wrapper with no handler:" >> server.txt
  psql -w -X -d learner -c "create foreign table cn3_remote (id int) server cn3_srv" >> server.txt 2>&1
  psql -w -X -d learner -tA -c "select * from cn3_remote" >> server.txt 2>&1
  psql -w -X -q -d learner -c "drop foreign table cn3_remote" -c "create role cn3_user"
  echo "three refusals for a role with no password:" >> server.txt
  psql -w -X -q -d learner -tA -c "set role cn3_user" -c "select current_user" -c "select dblink_connect('dbname=learner')" >> server.txt 2>&1
  psql -w -X -q -d learner -tA -c "set role cn3_user" -c "select dblink_connect_u('dbname=learner')" >> server.txt 2>&1
  psql -w -X -q -d learner -tA -c "set role cn3_user" -c "select dblink_connect('cn3_srv')" >> server.txt 2>&1
  psql -w -X -q -d learner -c "drop role cn3_user" -c "drop user mapping for learner server cn3_srv" -c "drop server cn3_srv" -c "drop extension dblink"
  psql -w -X -q -d learner -c "create extension tcn"
  echo "the whole module:" > tcn.txt
  psql -w -X -d learner -tA -F '|' -c "select proname, pg_get_function_result(oid), provolatile from pg_proc d where pronamespace = 'public'::regnamespace and exists (select 1 from pg_depend dd join pg_extension e on e.oid = dd.refobjid where dd.objid = d.oid and dd.refclassid = 'pg_extension'::regclass and e.extname = 'tcn')" >> tcn.txt
  psql -w -X -q -d learner -c "create trigger cn3_log_tcn after insert or update or delete on cn3_log for each row execute function triggered_change_notification()"
  echo "three changes on the default channel:" >> tcn.txt
  psql -w -X -q -d learner -c "listen tcn" -c "insert into cn3_log values (4, 'fourth')" -c "update cn3_log set note = 'changed' where id = 4" -c "delete from cn3_log where id = 4" 2>&1 | sed -E 's/PID [0-9]+/PID <the backend>/' >> tcn.txt
  psql -w -X -q -d learner -c "drop trigger cn3_log_tcn on cn3_log" -c "create trigger cn3_log_tcn after insert on cn3_log for each row execute function triggered_change_notification('cn3_channel')"
  echo "a channel of its own:" >> tcn.txt
  psql -w -X -q -d learner -c "listen cn3_channel" -c "insert into cn3_log values (5, 'fifth')" 2>&1 | sed -E 's/PID [0-9]+/PID <the backend>/' >> tcn.txt
  echo "a table with no primary key:" >> tcn.txt
  psql -w -X -q -d learner -c "drop trigger cn3_log_tcn on cn3_log" -c "create table cn3_nokey (id int, note text)" -c "create trigger cn3_nokey_tcn after insert on cn3_nokey for each row execute function triggered_change_notification()"
  psql -w -X -d learner -tA -c "insert into cn3_nokey values (1, 'x')" >> tcn.txt 2>&1
  psql -w -X -q -d learner -c "drop table cn3_nokey" -c "drop extension tcn"
  echo "the setting the password check brings:" >> tcn.txt
  psql -w -X -d learner -tAc "select count(*) from pg_settings where name like 'passwordcheck%'" >> tcn.txt
  psql -w -X -q -d learner -tA -F '|' -c "load 'passwordcheck'" -c "select name, setting, context from pg_settings where name like 'passwordcheck%'" >> tcn.txt
  echo "the engines:" > engines.txt
  mysql learner -e "select engine, support from information_schema.engines where engine in ('FEDERATED','CSV','InnoDB') order by engine" >> engines.txt
  mysql learner -e "select plugin_name, plugin_status from information_schema.plugins where plugin_name in ('FEDERATED','CSV') order by 1" >> engines.txt
  echo "a table on the one that is off:" >> engines.txt
  mysql learner -e "create table cn3_m_fed (id int primary key, note varchar(20)) engine=federated connection='mysql://learner@127.0.0.1:3306/learner/cn3_log'" >> engines.txt 2>&1
  echo "a table on the one that is on:" >> engines.txt
  mysql learner -e "create table cn3_m_csv (id int not null, note varchar(20) not null) engine=csv; insert into cn3_m_csv values (1, 'in a file'); select id, note from cn3_m_csv" >> engines.txt
  mysql learner -e "select table_name, engine from information_schema.tables where table_schema = 'learner' and table_name = 'cn3_m_csv'" >> engines.txt
  echo "two variables:" >> engines.txt
  mysql learner -e "show variables like 'local_infile'; show variables like 'secure_file_priv'" >> engines.txt
  echo "two files joined:" >> engines.txt
  sqlite3 /home/learner/lab/conn-3/cn3-one.db "create table a (id int primary key, note text)" "insert into a values (1,'in the first file')" >> engines.txt
  sqlite3 /home/learner/lab/conn-3/cn3-two.db "create table b (id int primary key, note text)" "insert into b values (1,'in the second file')" >> engines.txt
  sqlite3 /home/learner/lab/conn-3/cn3-one.db "attach database '/home/learner/lab/conn-3/cn3-two.db' as two" "select a.note, b.note from a join two.b b on b.id = a.id" "pragma database_list" >> engines.txt
  echo "the plan:" >> engines.txt
  sqlite3 /home/learner/lab/conn-3/cn3-one.db "attach database '/home/learner/lab/conn-3/cn3-two.db' as two" "explain query plan select a.note from a join two.b b on b.id = a.id" >> engines.txt
  echo "read only, and no comma separated module:" >> engines.txt
  sqlite3 /home/learner/lab/conn-3/cn3-one.db "attach database 'file:/home/learner/lab/conn-3/cn3-two.db?mode=ro' as ro" "select count(*) from ro.b" >> engines.txt
  sqlite3 :memory: "select count(*) from pragma_module_list() where name = 'csv'" >> engines.txt
  mysql learner -e "drop table cn3_m_csv"
  psql -w -X -q -d learner -c "drop table cn3_log"
  rm -f /home/learner/lab/conn-3/cn3-one.db /home/learner/lab/conn-3/cn3-two.db
  echo "left behind:" > done.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'cn3%') as relations, (select count(*) from pg_foreign_server) as servers, (select count(*) from pg_roles where rolname like 'cn3%') as roles" >> done.txt
  mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'cn3%'" >> done.txt
  ls /home/learner/lab/conn-3/cn3-one.db >> done.txt 2>&1 || true
checks:
  - name: "a server, a mapping and three refusals"
    run: cd /home/learner/lab/conn-3 && test -s server.txt && cat server.txt
    expect: |
      the server and the mapping:
      cn3_srv|dblink_fdw|{dbname=learner}|{user=learner}
      connecting by server name:
      ERROR:  could not establish connection
      DETAIL:  connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  Peer authentication failed for user "learner"
      the mapping changed:
      {user=postgres}
      OK
      learner|postgres
      OK
      a foreign table on a wrapper with no handler:
      CREATE FOREIGN TABLE
      ERROR:  foreign-data wrapper "dblink_fdw" has no handler
      three refusals for a role with no password:
      cn3_user
      ERROR:  password or GSSAPI delegated credentials required
      DETAIL:  Non-superusers must provide a password in the connection string or send delegated GSSAPI credentials.
      ERROR:  permission denied for function dblink_connect_u
      ERROR:  user mapping not found for user "cn3_user", server "cn3_srv"
  - name: "notifications out of a trigger"
    run: cd /home/learner/lab/conn-3 && test -s tcn.txt && cat tcn.txt
    expect: |
      the whole module:
      triggered_change_notification|trigger|v
      three changes on the default channel:
      Asynchronous notification "tcn" with payload ""cn3_log",I,"id"='4'" received from server process with PID <the backend>.
      Asynchronous notification "tcn" with payload ""cn3_log",U,"id"='4'" received from server process with PID <the backend>.
      Asynchronous notification "tcn" with payload ""cn3_log",D,"id"='4'" received from server process with PID <the backend>.
      a channel of its own:
      Asynchronous notification "cn3_channel" with payload ""cn3_log",I,"id"='5'" received from server process with PID <the backend>.
      a table with no primary key:
      ERROR:  triggered_change_notification: must be called on a table with a primary key
      the setting the password check brings:
      0
      passwordcheck.min_password_length|8|superuser
  - name: "the other two engines"
    run: cd /home/learner/lab/conn-3 && test -s engines.txt && cat engines.txt
    expect: |
      the engines:
      engine	support
      CSV	YES
      FEDERATED	NO
      InnoDB	DEFAULT
      plugin_name	plugin_status
      CSV	ACTIVE
      FEDERATED	DISABLED
      a table on the one that is off:
      ERROR 1286 (42000) at line 1: Unknown storage engine 'federated'
      a table on the one that is on:
      id	note
      1	in a file
      TABLE_NAME	ENGINE
      cn3_m_csv	CSV
      two variables:
      Variable_name	Value
      local_infile	OFF
      Variable_name	Value
      secure_file_priv	/var/lib/mysql-files/
      two files joined:
      in the first file|in the second file
      0|main|/home/learner/lab/conn-3/cn3-one.db
      2|two|/home/learner/lab/conn-3/cn3-two.db
      the plan:
      QUERY PLAN
      |--SCAN a
      `--SEARCH b USING COVERING INDEX sqlite_autoindex_b_1 (id=?)
      read only, and no comma separated module:
      1
      0
  - name: "nothing left in any engine"
    run: cd /home/learner/lab/conn-3 && test -s done.txt && cat done.txt
    expect: |
      left behind:
      1|0|0|0
      tables_left
      0
      ls: cannot access '/home/learner/lab/conn-3/cn3-one.db': No such file or directory
```
