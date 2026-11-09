---
id: postgres-fdw
title: "postgres_fdw and the other way in"
summary: "Query another database as if it were a table here, and read the plan to see what was pushed down and what was not."
minutes: 30
objectives:
  - Build the three objects a foreign table needs and fix the authentication failure the first query gives you
  - Read a plan for the remote SQL line and tell a pushed predicate from a local filter
  - Turn on remote estimates and watch a join and an aggregate move to the other server
  - Name the things that never ship, and why a plpgsql function and a stable operator are among them
  - Write through a foreign table and tell a one statement update from a row by row one
  - Compare the wrapper with dblink, with file_fdw, and with what the other two engines offer
---

A foreign table is a table in this database whose rows live somewhere else. The definition is here, in the catalogue, with columns and types and a name you can write in a query like any other. The data is not. When a query touches it the server opens a connection to the other place, sends it a statement, reads the rows back and feeds them into the plan as if they had come off a disk page.

That arrangement is the standard's, not Postgres own invention, which is why the vocabulary is odd: a foreign data wrapper, a foreign server, a user mapping, a foreign table. Four kinds of object for what a person would describe as one thing. The wrapper is code, and it arrives as an extension, which is why this lesson belongs here beside the others in the module and not in the one on [[the-supplied-modules]].

This lesson builds one working foreign table over a second database on the same machine, then spends most of its length on the only question that matters once it works, which is what the other server is asked to do and what this one does by hand. The answer is a line in the plan, and the lesson is mostly about reading that line.

The lab is the course database, a second database created and dropped on the way through, two of the older alternatives to the wrapper, the course MySQL and a SQLite file.

## Three wrappers, none of them installed

The server ships three things that read data from outside the database. Two are wrappers in the standard's sense and one is a function library.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select name, default_version, trusted, a.installed_version is null as not_installed from pg_available_extensions a join pg_available_extension_versions v using (name) where name in ('postgres_fdw', 'dblink', 'file_fdw') and v.version = a.default_version order by name"
dblink|1.2|f|t
file_fdw|1.0|f|t
postgres_fdw|1.2|f|t
```

Neither is installed, and none of the three is trusted, so each needs a superuser to install it. That is the right default for this category of extension: a wrapper opens network connections from inside the server process, on behalf of whoever ran the query, and deciding which machines a database may talk to is not a decision to hand to anybody who can create a table.

Before anything is installed there are no wrappers at all.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as wrappers, (select count(*) from pg_foreign_server) as servers, (select count(*) from pg_foreign_table) as foreign_tables from pg_foreign_data_wrapper"
0|0|0
```

## What the wrapper installs

```console runnable
$ psql -w -d learner -q -c "create extension postgres_fdw"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select classid::regclass as catalogue, count(*) as objects from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'postgres_fdw') group by 1 order by 2 desc"
pg_proc|5
pg_foreign_data_wrapper|1
```

Six objects, which is the smallest an extension in this module has been. Five functions and one wrapper, where a wrapper is itself a catalogue object rather than a function or a type.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select fdwname, fdwhandler::regproc::text as handler, fdwvalidator::regproc::text as validator, fdwoptions is null as no_options from pg_foreign_data_wrapper"
postgres_fdw|postgres_fdw_handler|postgres_fdw_validator|t
```

Two of the five functions are named in that row. The handler is the entry point: the planner and the executor call it to get a table of function pointers, and everything the wrapper does during a query goes through that table. The validator is called when somebody writes an option, and it is the reason a misspelled option is refused at the moment you type it rather than at the moment a query runs. The wrapper itself carries no options here, which means every option in this lesson is attached to a server, a user mapping or a table.

## Something to point at

A foreign table needs a real server on the other end. The one in this lesson is a second database in the same cluster, reached over the same socket as the course database, which is the arrangement that lets the lesson measure everything without a network.

```console runnable
$ createdb fd_remote
```

```console runnable
$ psql -w -d fd_remote -q -c "create table fd_t1 (id int primary key, tag text, amount numeric(10,2))"
```

```console runnable
$ psql -w -d fd_remote -q -c "insert into fd_t1 select g, 't' || (g % 50), (g % 997) + 0.5 from generate_series(1, 20000) g"
```

```console runnable
$ psql -w -d fd_remote -q -c "create index fd_t1_tag on fd_t1 (tag)"
```

```console runnable
$ psql -w -d fd_remote -q -c "create table fd_t2 (tag text primary key, label text)"
```

```console runnable
$ psql -w -d fd_remote -q -c "insert into fd_t2 select 't' || g, 'label ' || g from generate_series(0, 49) g"
```

```console runnable
$ psql -w -d fd_remote -q -c "vacuum (analyze) fd_t1, fd_t2"
```

```console runnable
$ psql -w -d fd_remote -q -tA -F '|' -c "select (select count(*) from fd_t1) as big_table, (select count(*) from fd_t2) as small_table, pg_relation_size('fd_t1') as big_bytes"
20000|50|892928
```

Twenty thousand rows in fifty tags, and a small table of labels to join to. Read from the other side those are two ordinary tables.

Read from this side they do not exist.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as the_same_tables_here from pg_tables where schemaname = 'public' and tablename in ('fd_t1', 'fd_t2')"
0
```

That zero is the whole point of the lesson. Nothing about the course database knows that second database holds anything. The next three statements are what change that.

## The three objects

A server says where. A user mapping says who. A foreign table says what.

```console runnable
$ psql -w -d learner -q -c "create server fd_srv foreign data wrapper postgres_fdw options (host '/var/run/postgresql', port '5432', dbname 'fd_remote')"
```

The options are the connection: this one goes over the Unix socket directory rather than a host name, which is why there is no password anywhere in it. A server pointed at another machine would carry a host and a port and the same dbname, and the wrapper accepts nearly every connection option the client library does.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select srvname, srvoptions from pg_foreign_server"
fd_srv|{host=/var/run/postgresql,port=5432,dbname=fd_remote}
```

```console runnable
$ psql -w -d learner -q -c "create user mapping for current_user server fd_srv options (user 'learner')"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select umuser::regrole::text as local_role, srvname, umoptions from pg_user_mapping u join pg_foreign_server s on s.oid = u.umserver"
learner|fd_srv|{user=learner}
```

A user mapping is per local role and per server. It says that when this role runs a query against that server, these are the credentials to connect with. There is one mapping here for the role that is running the lesson.

```console runnable
$ psql -w -d learner -q -c "create foreign table fd_f1 (id int, tag text, amount numeric(10,2)) server fd_srv options (schema_name 'public', table_name 'fd_t1')"
```

The column list is written by hand and nothing checks it against the other side yet. The options say which schema and which table over there this definition stands for, and they are separate options because the name here and the name there are allowed to differ.

## The first query, and why it fails

```console runnable
$ psql -w -d learner -q -tA -c "select count(*) from fd_f1" 2>&1
ERROR:  could not connect to server "fd_srv"
DETAIL:  connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  Peer authentication failed for user "learner"
```

That is not a mistake in the three statements. It is the single most useful error in the lesson, and understanding it is understanding where a foreign table runs.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select setting as socket_directory, (select setting from pg_settings where name = 'port') as port from pg_settings where name = 'unix_socket_directories'"
/var/run/postgresql|5432
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select type, database[1] as database, user_name[1] as user_name, auth_method from pg_hba_file_rules where database = '{all}' order by line_number limit 3"
local|all|postgres|peer
local|all|all|peer
host|all|all|scram-sha-256
```

The connection is made over that socket, and the second rule in the file says that a local connection to any database by any user is authenticated by peer, which means the server asks the operating system which user owns the other end of the socket and insists it matches the database role being asked for. The other end of the socket is not psql. It is the backend serving this query, and a backend runs as the operating system user the server runs as, which is postgres. So a mapping that asks to connect as learner is asking peer authentication to agree that postgres is learner, and it will not.

The fix is to map the local role to the remote role the server process can actually authenticate as. There is more about the rule being read here in the module on [[client-authentication]].

```console runnable
$ psql -w -d learner -q -c "alter user mapping for current_user server fd_srv options (set user 'postgres')"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as rows_seen, sum(amount)::text as total, count(distinct tag) as tags from fd_f1"
20000|9941950.00|50
```

Three statements and an authentication fact later, twenty thousand rows in another database are a table in this one.

## Importing a schema

Writing the column list by hand is fine for one table and a poor idea for forty. The wrapper can read the other side's catalogue and write the definitions for you.

```console runnable
$ psql -w -d learner -q -c "create schema fd_imported"
```

```console runnable
$ psql -w -d learner -q -c "import foreign schema public from server fd_srv into fd_imported"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select foreign_table_name, (select count(*) from information_schema.columns c where c.table_schema = t.foreign_table_schema and c.table_name = t.foreign_table_name) as columns from information_schema.foreign_tables t where t.foreign_table_schema = 'fd_imported' order by 1"
fd_t1|3
fd_t2|2
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select c.relname, a.attname, format_type(a.atttypid, a.atttypmod) as type, a.attnotnull from pg_attribute a join pg_class c on c.oid = a.attrelid where c.relnamespace = 'fd_imported'::regnamespace and a.attnum > 0 order by 1, a.attnum"
fd_t1|id|integer|t
fd_t1|tag|text|f
fd_t1|amount|numeric(10,2)|f
fd_t2|tag|text|t
fd_t2|label|text|f
```

Both tables, with the types the other side really has, and the not null flags taken from its primary keys. The statement has a limiting clause and an except clause for choosing which tables to take, and it can be run again after the other side changes, into a fresh schema, so the two can be compared.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select ftrelid::regclass::text as foreign_table, ftoptions from pg_foreign_table order by 1"
fd_f1|{schema_name=public,table_name=fd_t1}
fd_imported.fd_t1|{schema_name=public,table_name=fd_t1}
fd_imported.fd_t2|{schema_name=public,table_name=fd_t2}
```

Every foreign table carries the same two options the one written by hand carried, because that is what the import wrote.

```console runnable
$ psql -w -d learner -q -c "drop schema fd_imported cascade"
NOTICE:  drop cascades to 2 other objects
DETAIL:  drop cascades to foreign table fd_imported.fd_t1
drop cascades to foreign table fd_imported.fd_t2
```

The imported copies go away and the hand written one stays, which is the arrangement the rest of the lesson uses.

## What goes over the wire

Everything from here on is one question asked of different queries. The plan answers it.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select count(*) from fd_f1" 2>&1 | grep -v "Time:"
               QUERY PLAN                
-----------------------------------------
 Foreign Scan (actual rows=1.00 loops=1)
   Relations: Aggregate on (fd_f1)
(4 rows)
```

A count of twenty thousand rows produced one row, and the node is a Foreign Scan whose Relations line says Aggregate rather than naming a table. The count was done over there. Verbose says it exactly.

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select count(*) from fd_f1"
                   QUERY PLAN                    
-------------------------------------------------
 Foreign Scan
   Output: (count(*))
   Relations: Aggregate on (public.fd_f1)
   Remote SQL: SELECT count(*) FROM public.fd_t1
(4 rows)
```

That Remote SQL line is the whole lesson. It is the statement the other server was sent, printed by the wrapper, and reading it is how you find out whether your query is being answered or merely fed.

A where clause with two conditions:

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select id, tag from fd_f1 where tag = 't7' and amount > 500"
                                            QUERY PLAN                                             
---------------------------------------------------------------------------------------------------
 Foreign Scan on public.fd_f1
   Output: id, tag
   Remote SQL: SELECT id, tag FROM public.fd_t1 WHERE ((amount > 500::numeric)) AND ((tag = 't7'))
(3 rows)
```

Both conditions went, and they came back in the other order, which is worth knowing only so that the order in the line does not surprise you: the wrapper rebuilds the clause from the planner's list rather than from your text. More about how that list is built is in the module on [[explain-and-the-planner]].

A list becomes an array:

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select count(*) from fd_f1 where tag in ('t1', 't2')"
                                       QUERY PLAN                                        
-----------------------------------------------------------------------------------------
 Foreign Scan
   Output: (count(*))
   Relations: Aggregate on (public.fd_f1)
   Remote SQL: SELECT count(*) FROM public.fd_t1 WHERE ((tag = ANY ('{t1,t2}'::text[])))
(4 rows)
```

That is the same rewriting the planner does for a local query, shipped as it stands.

Now the first thing that does not go:

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select tag, count(*) from fd_f1 group by tag order by 1 limit 3"
                                     QUERY PLAN                                     
------------------------------------------------------------------------------------
 Limit
   Output: tag, (count(*))
   ->  GroupAggregate
         Output: tag, count(*)
         Group Key: fd_f1.tag
         ->  Foreign Scan on public.fd_f1
               Output: id, tag, amount
               Remote SQL: SELECT tag FROM public.fd_t1 ORDER BY tag ASC NULLS LAST
(8 rows)
```

The grouping stayed here. The other server was asked for one column of twenty thousand rows in order, and this server grouped them, counted them and threw away all but three. The work was done in the wrong place, and nothing in the query says so.

## The option that decides the rest

The reason the grouping stayed is that the planner did not know what it would cost over there. Without being told otherwise, the wrapper estimates a remote query from local statistics and a guess, and a guess is not enough to justify handing over a whole aggregate. There is an option that replaces the guess with a question.

A second foreign table first, so there is something to join:

```console runnable
$ psql -w -d learner -q -c "create foreign table fd_f2 (tag text, label text) server fd_srv options (schema_name 'public', table_name 'fd_t2')"
```

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select f1.id, f2.label from fd_f1 f1 join fd_f2 f2 on f2.tag = f1.tag where f1.id < 5"
                                 QUERY PLAN                                  
-----------------------------------------------------------------------------
 Hash Join
   Output: f1.id, f2.label
   Hash Cond: (f2.tag = f1.tag)
   ->  Foreign Scan on public.fd_f2 f2
         Output: f2.tag, f2.label
         Remote SQL: SELECT tag, label FROM public.fd_t2
   ->  Hash
         Output: f1.id, f1.tag
         ->  Foreign Scan on public.fd_f1 f1
               Output: f1.id, f1.tag
               Remote SQL: SELECT id, tag FROM public.fd_t1 WHERE ((id < 5))
(11 rows)
```

A hash join, with both sides fetched whole and joined here. Fifty rows and four rows met in this server's memory after crossing the socket.

```console runnable
$ psql -w -d learner -q -c "alter foreign table fd_f1 options (add use_remote_estimate 'true')"
```

```console runnable
$ psql -w -d learner -q -c "alter foreign table fd_f2 options (add use_remote_estimate 'true')"
```

That option tells the wrapper to ask the other server to plan the query before choosing a plan here, which costs a round trip at planning time and buys real numbers. Watch what changes.

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select tag, count(*) from fd_f1 group by tag order by 1 limit 3"
                                                 QUERY PLAN                                                  
-------------------------------------------------------------------------------------------------------------
 Foreign Scan
   Output: tag, (count(*))
   Relations: Aggregate on (public.fd_f1)
   Remote SQL: SELECT tag, count(*) FROM public.fd_t1 GROUP BY 1 ORDER BY tag ASC NULLS LAST LIMIT 3::bigint
(4 rows)
```

The grouping, the ordering and the limit all went. The other server returns three rows.

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select f1.id, f2.label from fd_f1 f1 join fd_f2 f2 on f2.tag = f1.tag where f1.id < 5"
                                                            QUERY PLAN                                                             
-----------------------------------------------------------------------------------------------------------------------------------
 Foreign Scan
   Output: f1.id, f2.label
   Relations: (public.fd_f1 f1) INNER JOIN (public.fd_f2 f2)
   Remote SQL: SELECT r1.id, r2.label FROM (public.fd_t1 r1 INNER JOIN public.fd_t2 r2 ON (((r1.tag = r2.tag)) AND ((r1.id < 5))))
(4 rows)
```

The join went. One statement, one connection, four rows back, and the where clause folded into the join condition because that is where the other server's planner wants it.

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select count(*) from fd_f1 f1 join fd_f2 f2 on f2.tag = f1.tag"
                                                QUERY PLAN                                                
----------------------------------------------------------------------------------------------------------
 Foreign Scan
   Output: (count(*))
   Relations: Aggregate on ((public.fd_f1 f1) INNER JOIN (public.fd_f2 f2))
   Remote SQL: SELECT count(*) FROM (public.fd_t1 r1 INNER JOIN public.fd_t2 r2 ON (((r1.tag = r2.tag))))
(4 rows)
```

And a count over a join is an aggregate over a join, done entirely over there, returning one row.

Nothing about the query text changed between those plans. The option changed, and with it the planner's willingness to believe that the other end can do the work. In a real deployment this is the first thing to set and the first thing to check, which is the same advice the module on [[query-tuning]] gives about statistics generally.

## Two servers never join

A join goes remote only when both sides are reachable in one statement, which means one server.

```console runnable
$ psql -w -d learner -q -c "create server fd_srv2 foreign data wrapper postgres_fdw options (host '/var/run/postgresql', port '5432', dbname 'fd_remote')"
```

```console runnable
$ psql -w -d learner -q -c "create user mapping for current_user server fd_srv2 options (user 'postgres')"
```

```console runnable
$ psql -w -d learner -q -c "create foreign table fd_f3 (tag text, label text) server fd_srv2 options (schema_name 'public', table_name 'fd_t2', use_remote_estimate 'true')"
```

The same remote database, the same remote table, the same option, reached through a second server object.

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select f1.id, f3.label from fd_f1 f1 join fd_f3 f3 on f3.tag = f1.tag where f1.id < 5"
                                 QUERY PLAN                                  
-----------------------------------------------------------------------------
 Hash Join
   Output: f1.id, f3.label
   Hash Cond: (f3.tag = f1.tag)
   ->  Foreign Scan on public.fd_f3 f3
         Output: f3.tag, f3.label
         Remote SQL: SELECT tag, label FROM public.fd_t2
   ->  Hash
         Output: f1.id, f1.tag
         ->  Foreign Scan on public.fd_f1 f1
               Output: f1.id, f1.tag
               Remote SQL: SELECT id, tag FROM public.fd_t1 WHERE ((id < 5))
(11 rows)
```

A hash join. As far as the planner is concerned those are two different places, and there is no statement it could write that touches both, so it fetches both and joins here. That the two servers happen to point at the same database is not something it checks or is entitled to assume.

```console runnable
$ psql -w -d learner -q -c "drop foreign table fd_f3"
```

```console runnable
$ psql -w -d learner -q -c "drop server fd_srv2 cascade"
NOTICE:  drop cascades to user mapping for learner on server fd_srv2
```

## And neither does a local table

```console runnable
$ psql -w -d learner -q -c "create table fd_l1 (tag text primary key, note text)"
```

```console runnable
$ psql -w -d learner -q -c "insert into fd_l1 select 't' || g, 'note ' || g from generate_series(0, 9) g"
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) fd_l1"
```

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select f1.id, l.note from fd_f1 f1 join fd_l1 l on l.tag = f1.tag where f1.id < 5"
                                 QUERY PLAN                                  
-----------------------------------------------------------------------------
 Nested Loop
   Output: f1.id, l.note
   Join Filter: (f1.tag = l.tag)
   ->  Seq Scan on public.fd_l1 l
         Output: l.tag, l.note
   ->  Materialize
         Output: f1.id, f1.tag
         ->  Foreign Scan on public.fd_f1 f1
               Output: f1.id, f1.tag
               Remote SQL: SELECT id, tag FROM public.fd_t1 WHERE ((id < 5))
(10 rows)
```

A nested loop over a sequential scan of the local table, with the foreign side materialized so it is fetched once rather than for every outer row. The predicate on the foreign table went over, which is the part that matters; the join itself cannot, because half of it is here.

This is the shape of most real queries against a foreign table, and it is the reason the predicate pushdown in the previous section is worth caring about. The join will be local. What you are buying is that only the rows you need cross the wire.

## What else never goes

A function of your own, written in SQL and immutable:

```console runnable
$ psql -w -d learner -q -c "create function fd_shout(t text) returns text language sql immutable return upper(t)"
```

The same function written in plpgsql:

```console runnable
$ psql -w -d learner -q -c "create function fd_loud(t text) returns text language plpgsql immutable as 'begin return upper(t); end'"
```

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select id from fd_f1 where fd_shout(tag) = 'T7'"
                                 QUERY PLAN                                  
-----------------------------------------------------------------------------
 Foreign Scan on public.fd_f1
   Output: id
   Remote SQL: SELECT id FROM public.fd_t1 WHERE ((upper(tag) = 'T7'::text))
(3 rows)
```

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select id from fd_f1 where fd_loud(tag) = 'T7'"
                   QUERY PLAN                   
------------------------------------------------
 Foreign Scan on public.fd_f1
   Output: id
   Filter: (fd_loud(fd_f1.tag) = 'T7'::text)
   Remote SQL: SELECT id, tag FROM public.fd_t1
(4 rows)
```

Two functions that do the same thing, and only one of them went. The difference is not the language in the way it looks. A single expression SQL function is inlined by the planner, so by the time the wrapper sees the clause the function is gone and what remains is a call to upper, which is a built in the wrapper knows the other side has. The plpgsql one is a real function call to an object that exists only in this database, so the wrapper cannot ship it and must fetch the column and filter here. Note the second Remote SQL line asks for tag as well as id, which it did not need to in the first plan: a local filter on a column means that column crosses the wire.

A volatile function:

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select id from fd_f1 where tag = 't7' and random() < 2"
                           QUERY PLAN                           
----------------------------------------------------------------
 Foreign Scan on public.fd_f1
   Output: id
   Filter: (random() < '2'::double precision)
   Remote SQL: SELECT id FROM public.fd_t1 WHERE ((tag = 't7'))
(4 rows)
```

The volatile call stayed and the shippable predicate went, in the same plan. The wrapper splits a where clause rather than giving up on it.

A limit on a plain foreign scan:

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select id, tag from fd_f1 order by id limit 5"
                                   QUERY PLAN                                    
---------------------------------------------------------------------------------
 Limit
   Output: id, tag
   ->  Foreign Scan on public.fd_f1
         Output: id, tag
         Remote SQL: SELECT id, tag FROM public.fd_t1 ORDER BY id ASC NULLS LAST
(5 rows)
```

The ordering went and the limit did not, so twenty thousand ordered rows were read across the socket and five were kept. A limit ships with a grouping, as the earlier plan showed, and does not ship on its own here.

A window function:

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select id, row_number() over (order by id) from fd_f1 limit 3"
                                    QUERY PLAN                                    
----------------------------------------------------------------------------------
 Limit
   Output: id, (row_number() OVER w1)
   ->  WindowAgg
         Output: id, row_number() OVER w1
         Window: w1 AS (ORDER BY fd_f1.id ROWS UNBOUNDED PRECEDING)
         ->  Foreign Scan on public.fd_f1
               Output: id
               Remote SQL: SELECT id FROM public.fd_t1 ORDER BY id ASC NULLS LAST
(8 rows)
```

The ordering went again and the window stayed, which is the same split: the other server is good for a sorted stream and the window is computed here.

## An extension's own functions

The wrapper ships a function when it is confident the other side has it under the same name with the same meaning. For built ins that is a list compiled into the wrapper. For anything else there is an option.

```console runnable
$ psql -w -d learner -q -c "create extension pg_trgm"
```

```console runnable
$ psql -w -d fd_remote -q -c "create extension pg_trgm"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select proname, provolatile from pg_proc where oid in (select oprcode from pg_operator where oprname = '%' and format_type(oprleft, null) = 'text') union all select proname, provolatile from pg_proc where proname = 'similarity' and pronamespace = 'public'::regnamespace"
similarity_op|s
similarity|i
```

Two volatility letters, and they decide the next three plans. The function is immutable. The operator's underlying function is stable, because it reads a session setting to decide what counts as similar enough.

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select id from fd_f1 where similarity(tag, 't7') > 0.3"
                               QUERY PLAN                                
-------------------------------------------------------------------------
 Foreign Scan on public.fd_f1
   Output: id
   Filter: (similarity(fd_f1.tag, 't7'::text) > '0.3'::double precision)
   Remote SQL: SELECT id, tag FROM public.fd_t1
(4 rows)
```

Neither went, because the wrapper has no reason to think the other side has anything called similarity.

```console runnable
$ psql -w -d learner -q -c "alter server fd_srv options (add extensions 'pg_trgm')"
```

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select id from fd_f1 where similarity(tag, 't7') > 0.3"
                                                   QUERY PLAN                                                   
----------------------------------------------------------------------------------------------------------------
 Foreign Scan on public.fd_f1
   Output: id
   Remote SQL: SELECT id FROM public.fd_t1 WHERE ((public.similarity(tag, 't7'::text) > 0.3::double precision))
(3 rows)
```

The function shipped, written out with its schema so that the other side's search path cannot change which function it means. The option is a promise you are making: it says the named extensions are installed over there at a compatible version, and the wrapper does not verify it.

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select id from fd_f1 where tag % 't7'"
                   QUERY PLAN                   
------------------------------------------------
 Foreign Scan on public.fd_f1
   Output: id
   Filter: (fd_f1.tag % 't7'::text)
   Remote SQL: SELECT id, tag FROM public.fd_t1
(4 rows)
```

The operator did not ship even with the extension named, and the volatility letters are why. A stable function may return different answers in different sessions, and the wrapper would be sending it to a session whose settings it does not control. So an operator that looks like the function and reads like the function behaves differently here, and the only way to find out is the plan.

```console runnable
$ psql -w -d learner -q -c "alter server fd_srv options (drop extensions)"
```

```console runnable
$ psql -w -d learner -q -c "drop extension pg_trgm cascade"
```

```console runnable
$ psql -w -d fd_remote -q -c "drop extension pg_trgm"
```

## What a foreign table is not

It is not a table. Three statements make that concrete.

```console runnable
$ psql -w -d learner -q -c "create index fd_i1 on fd_f1 (tag)" 2>&1
ERROR:  cannot create index on relation "fd_f1"
DETAIL:  This operation is not supported for foreign tables.
```

There is nothing here to index. The remote table's indexes do the work, and they do it over there, which is why the predicate pushdown in this lesson matters more than any index you could wish for.

A constraint, though, is accepted:

```console runnable
$ psql -w -d learner -q -c "alter foreign table fd_f1 add constraint fd_c1 check (amount > 0)"
```

```console runnable
$ psql -w -d fd_remote -q -c "insert into fd_t1 values (90003, 'bad', -5)"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as with_the_constraint from fd_f1 where amount <= 0"
1
```

The row is found, because a check constraint on a foreign table is not enforced anywhere. It is an assertion: you are telling the planner something is true about the data over there. Turn on the setting that uses assertions like that one and watch what happens.

```console runnable
$ psql -w -d learner -q -c "set constraint_exclusion = on" -c "explain (verbose, costs off) select count(*) from fd_f1 where amount <= 0"
           QUERY PLAN           
--------------------------------
 Aggregate
   Output: count(*)
   ->  Result
         One-Time Filter: false
(4 rows)
```

```console runnable
$ psql -w -d learner -q -c "set constraint_exclusion = on" -c "select count(*) as with_exclusion_on from fd_f1 where amount <= 0"
 with_exclusion_on 
-------------------
                 0
(1 row)
```

```console runnable
$ psql -w -d fd_remote -q -tA -c "select count(*) as really_there from fd_t1 where amount <= 0"
1
```

The row exists, and the query said zero. No error, no warning. The constraint promised no row has a non positive amount, the planner believed it, and the scan was removed entirely. That is the cost of a constraint you declare and the other side does not enforce, and it is the reason to declare one only where something else guarantees it.

```console runnable
$ psql -w -d learner -q -c "alter foreign table fd_f1 drop constraint fd_c1"
```

```console runnable
$ psql -w -d fd_remote -q -c "delete from fd_t1 where id = 90003"
```

Statistics, on the other hand, are real and worth having:

```console runnable
$ psql -w -d learner -q -c "analyze fd_f1"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select relname, reltuples::int as estimated_rows, relpages from pg_class where relname = 'fd_f1'"
fd_f1|20000|109
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_stats where tablename = 'fd_f1') as stats_rows, (select count(*) from pg_stat_user_tables where relname = 'fd_f1') as in_stat_tables"
3|0
```

The analyze fetched the remote table, sampled it and wrote local statistics, which is where the estimated row count and the three per column rows come from. The page count is the remote table's, reported by the wrapper. The row in the statistics view that counts scans and tuples is absent, because nothing in this server scans this table; see the module on [[monitoring]] for what that view does cover.

## Writing through it

```console runnable
$ psql -w -d learner -q -c "insert into fd_f1 values (90001, 'new', 1.25)"
```

```console runnable
$ psql -w -d fd_remote -q -tA -c "select count(*) as really_there from fd_t1 where id = 90001"
1
```

The row is really there, in the other database, written by a statement in this one.

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) update fd_f1 set amount = amount + 1 where tag = 'new'"
                                            QUERY PLAN                                            
--------------------------------------------------------------------------------------------------
 Update on public.fd_f1
   ->  Foreign Update on public.fd_f1
         Remote SQL: UPDATE public.fd_t1 SET amount = (amount + 1::numeric) WHERE ((tag = 'new'))
(3 rows)
```

One statement. The whole update was described to the other server and it did the work.

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) update fd_f1 set amount = amount + 1 where fd_loud(tag) = 'NEW'"
                                  QUERY PLAN                                   
-------------------------------------------------------------------------------
 Update on public.fd_f1
   Remote SQL: UPDATE public.fd_t1 SET amount = $2 WHERE ctid = $1
   ->  Foreign Scan on public.fd_f1
         Output: (amount + '1'::numeric), ctid, fd_f1.*
         Filter: (fd_loud(fd_f1.tag) = 'NEW'::text)
         Remote SQL: SELECT id, tag, amount, ctid FROM public.fd_t1 FOR UPDATE
(6 rows)
```

Two statements, and the second one has placeholders. The filter cannot ship, so the wrapper selected every candidate row with its physical location, locked it, filtered here, and then updated row by row by that location. For one row that is fine. For a million it is a million round trips, and the plan is the only place it says so.

```console runnable
$ psql -w -d learner -q -c "delete from fd_f1 where id = 90001"
```

```console runnable
$ psql -w -d fd_remote -q -tA -c "select count(*) as after_delete from fd_t1 where id = 90001"
0
```

## Transactions

```console runnable
$ psql -w -d learner -q -c "begin" -c "insert into fd_f1 values (90002, 'rolled', 2.5)" -c "rollback"
```

```console runnable
$ psql -w -d fd_remote -q -tA -c "select count(*) as after_rollback from fd_t1 where id = 90002"
0
```

A local rollback rolled the remote work back. The wrapper opens a remote transaction when the local one first touches the server and ends it to match: the remote side commits when this one does and rolls back when this one does.

What that is not is a distributed transaction.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select setting as max_prepared_transactions, (select count(*) from pg_prepared_xacts) as prepared_now from pg_settings where name = 'max_prepared_transactions'"
0|0
```

With prepared transactions unavailable the wrapper cannot do two phase commit, and even with them available it does not. The remote commit happens during the local commit, after the point of no return, so a remote failure at that moment leaves a local transaction committed and a remote one not. The window is small and it is real, and it is the reason a foreign table is a good way to read another database and a poor way to keep two of them in step. The module on [[transactions]] has the local half of this story.

## Two options worth knowing

```console runnable
$ psql -w -d learner -q -c "alter server fd_srv options (add fetch_size '200', add batch_size '100')"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select srvoptions from pg_foreign_server where srvname = 'fd_srv'"
{host=/var/run/postgresql,port=5432,dbname=fd_remote,fetch_size=200,batch_size=100}
```

The first says how many rows to fetch per round trip on a read, and the default of a hundred is low for a wide scan. The second batches inserts, and without it every inserted row is its own statement. Both can go on a table instead of a server, and a table's setting wins.

There is also a setting the extension registers, which only exists in a session that has loaded the wrapper's library:

```console runnable
$ psql -w -d learner -q -c "select count(*) from fd_f1" -c "select name, setting = '' as empty_by_default from pg_settings where name like 'postgres_fdw%'"
 count 
-------
 20000
(1 row)

             name              | empty_by_default 
-------------------------------+------------------
 postgres_fdw.application_name | t
(1 row)
```

It is empty by default, and setting it to something that identifies your application makes the remote server's activity view say which application the connection is really working for rather than naming the database server itself.

## Who may use it

```console runnable
$ psql -w -d learner -q -c "create role fd_plain login"
```

```console runnable
$ psql -w -d learner -q -c "grant select on fd_f1 to fd_plain"
```

```console runnable
$ psql -w -d learner -q -c "set role fd_plain" -c "select count(*) from fd_f1" 2>&1
ERROR:  user mapping not found for user "fd_plain", server "fd_srv"
```

Select on the table is not enough. The mapping is what carries the credentials, and there is no mapping for this role.

```console runnable
$ psql -w -d learner -q -c "grant usage on foreign server fd_srv to fd_plain"
```

```console runnable
$ psql -w -d learner -q -c "set role fd_plain" -c "select count(*) from fd_f1" 2>&1
ERROR:  user mapping not found for user "fd_plain", server "fd_srv"
```

Usage on the server is not enough either, and the message does not change: it is the one that lets a role create a foreign table or a mapping on that server, not the one that lets a query through.

```console runnable
$ psql -w -d learner -q -c "create user mapping for fd_plain server fd_srv options (user 'postgres')"
```

```console runnable
$ psql -w -d learner -q -c "set role fd_plain" -c "select count(*) from fd_f1" 2>&1
ERROR:  password or GSSAPI delegated credentials required
DETAIL:  Non-superusers must delegate GSSAPI credentials, provide a password, or enable SCRAM pass-through in user mapping.
```

With a mapping, a different refusal, and this one is the security rule. A superuser's mapping may connect however the server's rules allow, including peer and trust, because a superuser could read the file anyway. A role that is not a superuser must present something it could only have if it is who it says it is, which means a password in the mapping or delegated credentials. An unprivileged role cannot be given a mapping that borrows the server's own operating system identity, which is exactly the hole the rule exists to close. The module on [[roles-and-security]] has the rest of the privilege picture.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as mappings from pg_user_mapping"
2
```

```console runnable
$ psql -w -d learner -q -c "drop user mapping for fd_plain server fd_srv"
```

```console runnable
$ psql -w -d learner -q -c "drop owned by fd_plain"
```

```console runnable
$ psql -w -d learner -q -c "drop role fd_plain"
```

## Truncate, and what is left

```console runnable
$ psql -w -d learner -q -c "truncate fd_f1"
```

```console runnable
$ psql -w -d fd_remote -q -tA -c "select count(*) as after_truncate from fd_t1"
0
```

A truncate on a foreign table truncates the remote table. It is the bluntest statement in the lesson and it crosses the wire like everything else.

```console runnable
$ psql -w -d fd_remote -q -c "insert into fd_t1 select g, 't' || (g % 50), (g % 997) + 0.5 from generate_series(1, 20000) g"
```

```console runnable
$ psql -w -d fd_remote -q -tA -c "select count(*) as put_back from fd_t1"
20000
```

## Dropping it

```console runnable
$ psql -w -d learner -q -c "drop extension postgres_fdw" 2>&1
ERROR:  cannot drop extension postgres_fdw because other objects depend on it
DETAIL:  server fd_srv depends on foreign-data wrapper postgres_fdw
user mapping for learner on server fd_srv depends on server fd_srv
foreign table fd_f1 depends on server fd_srv
foreign table fd_f2 depends on server fd_srv
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

Four dependents, in the order they depend on each other: the server on the wrapper, the mapping and both tables on the server. Nothing can be dropped out from under something that needs it.

```console runnable
$ psql -w -d learner -q -c "drop extension postgres_fdw cascade" 2>&1
NOTICE:  drop cascades to 4 other objects
DETAIL:  drop cascades to server fd_srv
drop cascades to user mapping for learner on server fd_srv
drop cascades to foreign table fd_f1
drop cascades to foreign table fd_f2
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_foreign_server) as servers, (select count(*) from pg_foreign_table) as foreign_tables, (select count(*) from pg_user_mapping) as mappings"
0|0|0
```

One statement with cascade took the server, the mapping and two foreign tables with it. Note what it did not take: the remote tables, which are in another database and were never this extension's to drop.

## The older way, dblink

Before there were wrappers there was a function that ran a query somewhere else and gave you the rows.

```console runnable
$ psql -w -d learner -q -c "create extension dblink"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as functions, count(distinct proname) as names from pg_proc where pronamespace = 'public'::regnamespace and proname like 'dblink%'"
41|21
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as rows_seen from dblink('dbname=fd_remote', 'select id, tag from fd_t1') as t(id int, tag text)"
20000
```

Twenty thousand rows, from a statement you wrote yourself, with the column list declared at the call site. It works, and the plan says why it is not the same thing.

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select count(*) from dblink('dbname=fd_remote', 'select id, tag from fd_t1') as t(id int, tag text) where tag = 't7'"
                                         QUERY PLAN                                         
--------------------------------------------------------------------------------------------
 Aggregate
   Output: count(*)
   ->  Function Scan on public.dblink t
         Output: id, tag
         Function Call: dblink('dbname=fd_remote'::text, 'select id, tag from fd_t1'::text)
         Filter: (t.tag = 't7'::text)
(6 rows)
```

A function scan with a filter. The query text is a string the planner cannot see into, so the where clause is applied here, to every row, after all of them have crossed the wire. There is no pushdown because there is nothing to push down into: you already wrote the remote statement, and if you want the filter over there you put it in the string.

The column list is a promise too:

```console runnable
$ psql -w -d learner -q -tA -c "select count(*) from dblink('dbname=fd_remote', 'select id, tag from fd_t1') as t(id int, amount numeric)" 2>&1 | head -1
ERROR:  invalid input syntax for type numeric: "t1"
```

A declaration that does not match what comes back is a run time error on the first row that disagrees, which is the same failure mode as a hand written foreign table definition with the checking moved from install time to query time.

The extension can also hold a connection open by name:

```console runnable
$ psql -w -d learner -q -tA -c "select dblink_connect('fd_conn', 'dbname=fd_remote')"
OK
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as named_connections from dblink_get_connections()"
1
```

That is what it is still for: a query against another database that you want to write yourself, a connection you want to keep across several calls, or something there is no declarative way to express. For reading a table, the wrapper is better in every respect.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select fdwname, (select count(*) from pg_foreign_server s where s.srvfdw = w.oid) as servers from pg_foreign_data_wrapper w order by 1"
dblink_fdw|0
```

The extension installs a wrapper of its own with no server behind it, which exists so the connection string can be kept in a server object rather than written into every call.

```console runnable
$ psql -w -d learner -q -c "drop extension dblink"
```

## A file as a table, file_fdw

The same four objects, with a file on the other end.

```console runnable
$ psql -w -d learner -q -c "create extension file_fdw"
```

```console runnable
$ psql -w -d learner -q -c "create server fd_csv foreign data wrapper file_fdw"
```

A server with no options, because there is no server: the options that matter are on the table.

```console runnable
$ printf 'id,tag\n1,red\n2,green\n3,blue\n' > /var/tmp/fd.csv
```

```console runnable
$ chmod 644 /var/tmp/fd.csv
```

```console runnable
$ psql -w -d learner -q -c "create foreign table fd_f4 (id int, tag text) server fd_csv options (filename '/var/tmp/fd.csv', format 'csv', header 'true')"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select * from fd_f4 order by id"
1|red
2|green
3|blue
```

The options are the ones the bulk copy command takes, which is what this wrapper is: a copy from a file, wearing a table. The module on [[loading-and-unloading-data]] has that command itself.

```console runnable
$ psql -w -d learner -q -c "explain (verbose, costs off) select id from fd_f4 where tag = 'red'"
             QUERY PLAN              
-------------------------------------
 Foreign Scan on public.fd_f4
   Output: id
   Filter: (fd_f4.tag = 'red'::text)
   Foreign File: /var/tmp/fd.csv
(4 rows)
```

Nothing is pushed down, ever. The plan names the file instead of a remote statement, and every filter is applied here after the whole file has been parsed. That is the right trade for what it is for, which is reading a file the server can see as a table so that a query, a view or an insert can treat it as one, without a loading step.

```console runnable
$ psql -w -d learner -q -c "create foreign table fd_f5 (id int) server fd_csv options (filename '/var/tmp/fd-nosuch.csv', format 'csv')"
```

```console runnable
$ psql -w -d learner -q -tA -c "select count(*) from fd_f5" 2>&1 | head -2
ERROR:  could not open file "/var/tmp/fd-nosuch.csv" for reading: No such file or directory
HINT:  COPY FROM instructs the PostgreSQL server process to read a file. You may want a client-side facility such as psql's \copy.
```

The file is read by the server process, as that hint says, which is why creating one of these needs a superuser or a specific role: it is a way to read any file the server account can read. There is more on that distinction in the module on [[databases-and-tablespaces]].

```console runnable
$ psql -w -d learner -q -c "drop foreign table fd_f4, fd_f5"
```

```console runnable
$ psql -w -d learner -q -c "drop server fd_csv"
```

```console runnable
$ psql -w -d learner -q -c "drop extension file_fdw"
```

```console runnable
$ rm -f /var/tmp/fd.csv
```

## The same question in MySQL

MySQL has had a federated storage engine for twenty years. It is compiled in and switched off.

```console runnable
$ mysql learner -t -e "select engine, support from information_schema.engines where engine in ('FEDERATED', 'InnoDB') order by engine"
+-----------+---------+
| engine    | support |
+-----------+---------+
| FEDERATED | NO      |
| InnoDB    | DEFAULT |
+-----------+---------+
```

```console runnable
$ mysql learner -tN -e "select count(*) as lab_servers from mysql.servers"
+---+
| 0 |
+---+
```

```console runnable
$ mysql learner -e "create table fd_t1 (id int) engine = federated connection = 'nowhere'" 2>&1 | head -1
ERROR 1286 (42000) at line 1: Unknown storage engine 'federated'
```

The engine is not loaded, so the table cannot be created at all. On a server where it is enabled, the arrangement is a table whose engine is federated and whose connection string holds the credentials and the remote table name, with the remote server optionally kept in a catalogue table of servers so the string can name it instead. There is no wrapper interface, so there is no way to write a new one, and the engine's own documentation is frank that it pushes down very little and has no transaction support. Where a Postgres deployment reaches for a foreign table, a MySQL one generally reaches for replication or for something outside the database.

```console runnable
$ mysql learner -tN -e "select count(*) as fd_tables from information_schema.tables where table_schema = 'learner' and table_name like 'fd\_%'"
+---+
| 0 |
+---+
```

## And in SQLite

SQLite has no network, so the question is different: what it has is more than one file open at once.

```console runnable
$ sqlite3 fd.db "create table fd_t1 (id integer primary key, tag text)"
```

```console runnable
$ sqlite3 fd.db "insert into fd_t1 select value, 't' || value from generate_series(1, 2000)"
```

```console runnable
$ sqlite3 fd_side.db "create table fd_t2 (tag text primary key, label text)"
```

```console runnable
$ sqlite3 fd_side.db "insert into fd_t2 select 't' || value, 'label ' || value from generate_series(1, 50)"
```

```console runnable
$ sqlite3 fd.db "attach database 'fd_side.db' as side; select count(*) as joined from fd_t1 a join side.fd_t2 b on b.tag = a.tag"
50
```

```console runnable
$ sqlite3 fd.db "attach database 'fd_side.db' as side; select name, seq from pragma_database_list"
main|0
side|2
```

Two files, one connection, and a join across them.

```console runnable
$ sqlite3 fd.db "attach database 'fd_side.db' as side; explain query plan select a.id, b.label from fd_t1 a join side.fd_t2 b on b.tag = a.tag"
QUERY PLAN
|--SCAN a
`--SEARCH b USING INDEX sqlite_autoindex_fd_t2_1 (tag=?)
```

The plan is an ordinary plan. The second file's index is used for the inner side exactly as it would be if both tables were in one file, because to the query planner they are: the attached database is another schema in the same connection, and a statement can touch any of them. A transaction spans all attached files, with a master journal coordinating the commit, which makes this the one arrangement in the lesson that really does give atomic writes across two stores.

What it is not is remote. Both files are on this disk, opened by this process. For anything across a network SQLite offers a run time loadable extension or nothing, which is the same answer as the module on [[other-engines]] gives for most of its questions about that engine.

## Clearing up

```console runnable
$ psql -w -d learner -q -c "drop table fd_l1"
```

```console runnable
$ psql -w -d learner -q -c "drop function fd_shout(text)"
```

```console runnable
$ psql -w -d learner -q -c "drop function fd_loud(text)"
```

```console runnable
$ dropdb fd_remote
```

```console runnable
$ rm -f fd.db fd_side.db
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname in ('postgres_fdw', 'dblink', 'file_fdw', 'pg_trgm')) as extensions_left, (select count(*) from pg_foreign_data_wrapper) as wrappers_left, (select count(*) from pg_database where datname = 'fd_remote') as databases_left, (select count(*) from pg_class where relname like 'fd#_%' escape '#') as relations_left"
0|0|0|0
```

```console runnable
$ ls fd.db /var/tmp/fd.csv 2>&1 | sed 's/.*: //' | sort -u
No such file or directory
```

## What to remember

A foreign table is four objects: a wrapper, which arrives as an extension and is code; a server, which says where; a user mapping, which says who; and the table, which says what. Three of the four are catalogue rows with an options array, and nearly everything you can configure is one of those options.

The connection to the other server is made by the backend, which runs as the operating system user the server runs as. That is why a mapping naming your own role fails peer authentication, and why an unprivileged role must supply a password rather than borrow the server's identity.

The Remote SQL line in a verbose plan is the only honest answer to what the other server was asked to do. Read it before you tune anything. A clause that is not in it is being applied here, over every row that crossed the wire.

Predicates and ordering ship by default. Joins and aggregates generally do not until use_remote_estimate is set, because without it the planner is guessing at the remote cost. Setting it costs a planning round trip and is usually worth it.

Some things never ship: a function that exists only in this database, anything volatile, a join whose other half is local or on a second server, and an extension's operator whose underlying function is stable even when the extension is named in the server's options. The volatility letter in the catalogue is what decides the last one.

A write with a shippable where clause is one remote statement. A write whose where clause cannot ship becomes a remote select for update followed by one update per row, keyed by physical location. The plan shows both, and the difference between them is the difference between one round trip and a million.

A check constraint on a foreign table is an assertion, not a constraint. Nothing enforces it, and with constraint exclusion turned on the planner will remove a scan and return a wrong answer with no complaint. An index is refused outright, statistics are real and worth collecting with analyze, and a truncate reaches the other side.

The remote transaction matches the local one, but the remote commit happens inside the local commit rather than before it, and there is no two phase commit. A foreign table is a good way to read another database and a poor way to keep two of them consistent.

dblink runs a statement you wrote and filters its results here, with the column list checked at run time; file_fdw reads a file the server can see and pushes nothing down. MySQL's federated engine exists and is switched off by default, and SQLite's attach gives you several files in one connection and one transaction across all of them, which is closer to a second schema than to a second server.
```quiz
id: fd-q1
question: A user mapping names the same role that is running the query, and the first query against the foreign table fails peer authentication for that role. Why?
options:
  - text: The connection is opened by the backend, which runs as the operating system user the server runs as, not as the role in the mapping
    correct: true
    explain: A foreign table is read by the server process serving your query. When that process opens a local socket connection, peer authentication asks the operating system who owns the other end and gets the account the server runs as, which is postgres. A mapping asking to connect as learner therefore asks peer to agree that postgres is learner, and it will not. Mapping the local role to the remote role the server process can authenticate as is the fix, and it is also why an unprivileged role is not allowed to do the same thing.
  - text: The role has no password, so there is nothing for the server to check
    why: Peer authentication never looks at a password. The rule in force for a local connection is peer, and the failure message says so.
  - text: The mapping needs the host option as well as the user option
    why: The host is on the server object and it is correct, which is why the error is an authentication failure rather than a connection failure.
  - text: A user mapping may only ever name a superuser
    why: A mapping may name any role. What has to work is the authentication rule for the connection it makes, which here means the account the server process runs as.
```
```quiz
id: fd-q2
question: A verbose plan over a foreign table shows a Remote SQL line, and your where clause is not in it but appears as a Filter above the scan. What does that tell you?
options:
  - text: The predicate is being applied here, so every row the other server returns crosses the wire before being thrown away
    correct: true
    explain: The Remote SQL line is the statement the other server was sent. A clause that is not in it was not sent, so the rows it would have removed were fetched first and discarded here. The lesson shows this twice, with a plpgsql function and with a volatile one, and in both plans the fetched column list grows to include the column the local filter needs.
  - text: The predicate is applied twice, once there and once here, as a recheck
    why: There is no recheck on a foreign scan. A clause is either in the remote statement or in the local filter, never both.
  - text: The plan is only an estimate and the real execution pushes it down
    why: The Remote SQL line is the text the wrapper will send, not an estimate. Execution sends exactly that.
  - text: The column is not indexed on the other side
    why: Pushdown has nothing to do with remote indexes. It depends on whether the wrapper can prove the expression means the same thing over there.
```
```quiz
id: fd-q3
question: Before one option was set, a group by with a limit kept its aggregate local and a two table join was a hash join. After it was set, both shipped whole. Which option, and why did it change the plan?
options:
  - text: use_remote_estimate, which makes the planner ask the other server to cost the query instead of guessing
    correct: true
    explain: Without it the wrapper estimates a remote query from local statistics and a built in guess, and a guess is not a good enough reason to hand over an entire aggregate or join. With it the planner issues an explain against the other server during planning and compares real numbers, at the cost of a round trip per candidate plan. The lesson shows the grouping, the ordering and the limit all moving over, and the join becoming a single remote statement with the where clause folded into the join condition.
  - text: fetch_size, which controls how many rows come back per round trip
    why: That option changes how a result set is read, not what statement is sent. The lesson sets it separately and no plan changes.
  - text: extensions, which lists what is installed on the other server
    why: That option governs whether an extension's functions may be shipped. It has no bearing on joins or aggregates of built in operators.
  - text: batch_size, which groups inserted rows into fewer statements
    why: That option only affects writes. Both plans in question are reads.
```
```quiz
id: fd-q4
question: Two functions wrap upper. One is a single expression SQL function and ships to the other server; the other is plpgsql and does not. What is the real difference?
options:
  - text: The SQL one is inlined by the planner, so the wrapper never sees a function call, only upper
    correct: true
    explain: A single expression SQL function is substituted into the query during planning. By the time the wrapper inspects the where clause the function is gone and what remains is a call to a built in it knows the other side has. A plpgsql function is a real call to an object that exists only in this database, so there is no statement the wrapper could write that would mean the same thing over there, and the column has to be fetched and filtered here.
  - text: The plpgsql one is not really immutable, so the wrapper refuses it
    why: Both are declared immutable and the wrapper takes that at face value. The declaration is not what differs.
  - text: plpgsql functions are always slower, so the planner keeps them local
    why: Speed is not the test. Shippability is about whether the other server can be asked for the same thing at all.
  - text: The SQL one was listed in the server's extensions option
    why: Neither function belongs to an extension. The extensions option is set later in the lesson, for a different pair of readings.
```
```quiz
id: fd-q5
question: With pg_trgm named in the server's extensions option, the similarity function shipped but the similarity operator did not. Where does that difference come from?
options:
  - text: The function is immutable and the operator's underlying function is stable, and the wrapper will not ship anything stable
    correct: true
    explain: The lesson reads both volatility letters out of the catalogue and they differ, with i for the function and s for the operator's function, which is stable because it reads a session setting to decide what counts as similar. A stable expression may give different answers in different sessions, and the wrapper would be sending it to a session whose settings it does not control, so it keeps it local. Two things that look alike and read alike behave differently, and the plan is the only place it shows.
  - text: The operator is not part of the extension, so naming the extension did not cover it
    why: The operator is installed by the same extension. Membership is not what decides this.
  - text: An operator can never be shipped, only a function call
    why: The lesson ships plenty of operators, including equality, a comparison and an array membership test.
  - text: The other server did not have the extension installed
    why: The lesson installs it in both databases. The option is a promise the wrapper does not verify, and here the promise was true.
```
```quiz
id: fd-q6
question: An update against a foreign table whose where clause cannot be shipped produces a plan with two Remote SQL lines, the second holding placeholders. What is actually sent?
options:
  - text: A select of the candidate rows with their physical location, locked for update, followed by one update per row keyed by that location
    correct: true
    explain: The plan shows the select fetching id, tag, amount and ctid with a for update clause, the filter applied here, and then an update whose where clause compares ctid against a parameter. For one row that is fine. For a million it is a million round trips, where a shippable where clause would have been one statement, which the lesson shows directly above it. The plan is the only place the difference is visible.
  - text: The whole table is copied here, updated locally and copied back
    why: Nothing is copied back. The rows are updated in place over there, one statement at a time.
  - text: One statement with the filter rewritten into something the other server understands
    why: If the filter could be rewritten it would have shipped. The placeholders exist precisely because it could not.
  - text: The update is refused, because a foreign table cannot be updated without a key
    why: The update succeeds. The physical row location is what identifies the row, and no key is required.
```
```quiz
id: fd-q7
question: A check constraint is added to a foreign table, a row that violates it is inserted on the other side, and a count with constraint exclusion turned on returns zero while the row is really there. Why is there no error?
options:
  - text: A check constraint on a foreign table is an assertion the planner is entitled to believe, and nothing enforces it
    correct: true
    explain: The constraint is a promise about data this server does not own. With constraint exclusion on, the planner compared the query's predicate with the constraint, concluded no row could match, and replaced the scan with a one time filter of false. The answer is wrong and there is no warning, because from the planner's point of view you told it the truth. Declare such a constraint only where something else really guarantees it.
  - text: The default setting ignores constraints on foreign tables and the query was run with the default
    why: The lesson shows both readings. With the default the row is found; the zero comes from the session where exclusion is on.
  - text: The row was inserted after the constraint, so it was never checked
    why: Order does not matter. The constraint is never checked at all, before or after, because the data is not here.
  - text: The remote table has its own constraint which disagreed
    why: The remote table has no constraints beyond its primary key. The promise exists only in this database's catalogue.
```
```quiz
id: fd-q8
question: A local rollback rolled the remote insert back, yet the lesson says a foreign table is a poor way to keep two databases consistent. What is missing?
options:
  - text: Two phase commit, so the remote commit happens inside the local commit and a failure at that moment leaves the two sides disagreeing
    correct: true
    explain: The wrapper opens a remote transaction when the local one first touches the server and ends it to match, which is why the rollback worked. What it does not do is prepare the remote transaction and commit it in a second round, so the remote commit is issued during the local commit, after the point of no return. A failure in that window leaves this side committed and the other not. The lesson reads max_prepared_transactions as zero, which rules it out on this server anyway.
  - text: A remote transaction is never opened at all, so the rollback was a coincidence
    why: The remote transaction is real, which is exactly why the rolled back insert left nothing behind.
  - text: Savepoints, which the wrapper does not support
    why: Subtransactions are mirrored remotely. The gap is at commit time, not inside the transaction.
  - text: Nothing is missing, and the arrangement is fully atomic across both databases
    why: The lesson says the window is small and real. Two sides committing independently cannot be atomic.
```
```quiz
id: fd-q9
question: A role that is not a superuser has select on the foreign table, usage on the server and a user mapping, and the query is still refused. What does the server want?
options:
  - text: A credential the role could only have itself, which in practice means a password in the mapping
    correct: true
    explain: A superuser's mapping may connect however the server's authentication rules allow, including peer or trust, because a superuser could read the data anyway. An unprivileged role must not be able to borrow the server's own operating system identity through a mapping somebody else wrote for it, which is exactly what a peer authenticated local connection would be. So the rule is that such a role must present a password, delegated credentials or pass through authentication, and the refusal names all three.
  - text: Select on the remote table, granted on the other side to the same role name
    why: The remote side sees only the role named in the mapping. The local role name never reaches it.
  - text: The usage grant on the foreign data wrapper as well as on the server
    why: Neither grant changes this. The lesson shows that the server grant alone does not even get past the missing mapping message.
  - text: Membership in a group that owns the foreign table
    why: Ownership is not the question. The refusal is about what the connection may authenticate with.
```

```task
id: p-fd-wrapper
title: "Build a foreign table and read what one statement installed"
folder: /home/learner/lab/fd-wrapper
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fd-wrapper
  rm -f /home/learner/lab/fd-wrapper/one.txt /home/learner/lab/fd-wrapper/two.txt /home/learner/lab/fd-wrapper/three.txt /home/learner/lab/fd-wrapper/four.txt
  psql -w -d learner -q -c "drop schema if exists fd_imported cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop foreign table if exists fd_f1 cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop user mapping if exists for current_user server fd_srv" > /dev/null 2>&1
  psql -w -d learner -q -c "drop server if exists fd_srv cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists postgres_fdw cascade" > /dev/null 2>&1
  dropdb --if-exists fd_remote > /dev/null 2>&1
goal: |
  Work in `/home/learner/lab/fd-wrapper`. Drop anything an earlier run left behind, then record:

  1. `one.txt` -- the three wrappers the server ships with their default version, whether each is trusted and whether each is installed; the wrapper, server and foreign table counts before anything is installed; then install postgres_fdw and record its objects per catalogue and the one wrapper row with its handler, its validator and whether it carries options.
  2. `two.txt` -- a second database called `fd_remote` holding `fd_t1` of twenty thousand rows and `fd_t2` of fifty, with both row counts; the count of those two table names in the course database; a server pointed at the second database with its options read back; a user mapping naming your own role with its row; a foreign table over `fd_t1` and the error its first query gives; the first three rules for all databases in the authentication file; then the mapping corrected and the row count, total and distinct tag count the foreign table gives.
  3. `three.txt` -- an import of the whole remote schema into a schema of your own, the imported tables with their column counts, every imported column with its type and not null flag, the options on every foreign table in the database, the notice the schema drop prints and the number of foreign tables left.
  4. `four.txt` -- what creating an index on a foreign table says; the estimated rows and pages after analyzing it; the per column statistics row count beside its row count in the table statistics view; the refusal for dropping the extension and the notice for dropping it with cascade; and the counts that prove the extension, the wrapper, the server and the second database are all gone.
hints:
  - 'The trusted flag lives on pg_available_extension_versions, not on pg_available_extensions.'
  - 'A server option list is one array in pg_foreign_server; the mapping has its own in pg_user_mapping.'
  - 'The first query fails because the connection is opened by the backend, which runs as the server account.'
  - 'import foreign schema needs a schema that already exists, and cascade is needed to drop it again.'
solution: |
  cd /home/learner/lab/fd-wrapper
  rm -f one.txt two.txt three.txt four.txt
  psql -w -d learner -q -tA -F '|' -c "select name, default_version, trusted, a.installed_version is null as not_installed from pg_available_extensions a join pg_available_extension_versions v using (name) where name in ('postgres_fdw', 'dblink', 'file_fdw') and v.version = a.default_version order by name" > one.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as wrappers, (select count(*) from pg_foreign_server) as servers, (select count(*) from pg_foreign_table) as foreign_tables from pg_foreign_data_wrapper" >> one.txt
  psql -w -d learner -q -c "create extension postgres_fdw"
  psql -w -d learner -q -tA -F '|' -c "select classid::regclass as catalogue, count(*) as objects from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'postgres_fdw') group by 1 order by 2 desc" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select fdwname, fdwhandler::regproc::text as handler, fdwvalidator::regproc::text as validator, fdwoptions is null as no_options from pg_foreign_data_wrapper" >> one.txt
  createdb fd_remote
  psql -w -d fd_remote -q -c "create table fd_t1 (id int primary key, tag text, amount numeric(10,2))"
  psql -w -d fd_remote -q -c "insert into fd_t1 select g, 't' || (g % 50), (g % 997) + 0.5 from generate_series(1, 20000) g"
  psql -w -d fd_remote -q -c "create index fd_t1_tag on fd_t1 (tag)"
  psql -w -d fd_remote -q -c "create table fd_t2 (tag text primary key, label text)"
  psql -w -d fd_remote -q -c "insert into fd_t2 select 't' || g, 'label ' || g from generate_series(0, 49) g"
  psql -w -d fd_remote -q -c "vacuum (analyze) fd_t1, fd_t2"
  psql -w -d fd_remote -q -tA -F '|' -c "select (select count(*) from fd_t1) as big_table, (select count(*) from fd_t2) as small_table" > two.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as the_same_tables_here from pg_tables where schemaname = 'public' and tablename in ('fd_t1', 'fd_t2')" >> two.txt
  psql -w -d learner -q -c "create server fd_srv foreign data wrapper postgres_fdw options (host '/var/run/postgresql', port '5432', dbname 'fd_remote')"
  psql -w -d learner -q -tA -F '|' -c "select srvname, srvoptions from pg_foreign_server" >> two.txt
  psql -w -d learner -q -c "create user mapping for current_user server fd_srv options (user 'learner')"
  psql -w -d learner -q -tA -F '|' -c "select umuser::regrole::text as local_role, srvname, umoptions from pg_user_mapping u join pg_foreign_server s on s.oid = u.umserver" >> two.txt
  psql -w -d learner -q -c "create foreign table fd_f1 (id int, tag text, amount numeric(10,2)) server fd_srv options (schema_name 'public', table_name 'fd_t1')"
  psql -w -d learner -q -tA -c "select count(*) from fd_f1" >> two.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select type, database[1] as database, user_name[1] as user_name, auth_method from pg_hba_file_rules where database = '{all}' order by line_number limit 3" >> two.txt
  psql -w -d learner -q -c "alter user mapping for current_user server fd_srv options (set user 'postgres')"
  psql -w -d learner -q -tA -F '|' -c "select count(*) as rows_seen, sum(amount)::text as total, count(distinct tag) as tags from fd_f1" >> two.txt
  psql -w -d learner -q -c "create schema fd_imported"
  psql -w -d learner -q -c "import foreign schema public from server fd_srv into fd_imported"
  psql -w -d learner -q -tA -F '|' -c "select foreign_table_name, (select count(*) from information_schema.columns c where c.table_schema = t.foreign_table_schema and c.table_name = t.foreign_table_name) as columns from information_schema.foreign_tables t where t.foreign_table_schema = 'fd_imported' order by 1" > three.txt
  psql -w -d learner -q -tA -F '|' -c "select c.relname, a.attname, format_type(a.atttypid, a.atttypmod) as type, a.attnotnull from pg_attribute a join pg_class c on c.oid = a.attrelid where c.relnamespace = 'fd_imported'::regnamespace and a.attnum > 0 order by 1, a.attnum" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select ftrelid::regclass::text as foreign_table, ftoptions from pg_foreign_table order by 1" >> three.txt
  psql -w -d learner -q -c "drop schema fd_imported cascade" >> three.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select count(*) as foreign_tables_left from pg_foreign_table" >> three.txt
  echo "== an index on a foreign table" > four.txt
  psql -w -d learner -q -c "create index fd_i1 on fd_f1 (tag)" >> four.txt 2>&1
  psql -w -d learner -q -c "analyze fd_f1"
  psql -w -d learner -q -tA -F '|' -c "select relname, reltuples::int as estimated_rows, relpages from pg_class where relname = 'fd_f1'" >> four.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_stats where tablename = 'fd_f1') as stats_rows, (select count(*) from pg_stat_user_tables where relname = 'fd_f1') as in_stat_tables" >> four.txt
  psql -w -d learner -q -c "drop extension postgres_fdw" >> four.txt 2>&1
  psql -w -d learner -q -c "drop extension postgres_fdw cascade" >> four.txt 2>&1
  dropdb fd_remote
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname = 'postgres_fdw') as extensions_left, (select count(*) from pg_foreign_data_wrapper) as wrappers_left, (select count(*) from pg_foreign_server) as servers_left, (select count(*) from pg_database where datname = 'fd_remote') as databases_left" >> four.txt
checks:
  - name: "one.txt holds the three wrappers and what the extension installed"
    run: cd /home/learner/lab/fd-wrapper && test -s one.txt && cat one.txt
    expect: |
      dblink|1.2|f|t
      file_fdw|1.0|f|t
      postgres_fdw|1.2|f|t
      0|0|0
      pg_proc|5
      pg_foreign_data_wrapper|1
      postgres_fdw|postgres_fdw_handler|postgres_fdw_validator|t
  - name: "two.txt holds the server, the mapping, the failure and the working count"
    run: cd /home/learner/lab/fd-wrapper && test -s two.txt && cat two.txt
    expect: |
      20000|50
      0
      fd_srv|{host=/var/run/postgresql,port=5432,dbname=fd_remote}
      learner|fd_srv|{user=learner}
      ERROR:  could not connect to server "fd_srv"
      DETAIL:  connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  Peer authentication failed for user "learner"
      local|all|postgres|peer
      local|all|all|peer
      host|all|all|scram-sha-256
      20000|9941950.00|50
  - name: "three.txt holds the imported schema and its options"
    run: cd /home/learner/lab/fd-wrapper && test -s three.txt && cat three.txt
    expect: |
      fd_t1|3
      fd_t2|2
      fd_t1|id|integer|t
      fd_t1|tag|text|f
      fd_t1|amount|numeric(10,2)|f
      fd_t2|tag|text|t
      fd_t2|label|text|f
      fd_f1|{schema_name=public,table_name=fd_t1}
      fd_imported.fd_t1|{schema_name=public,table_name=fd_t1}
      fd_imported.fd_t2|{schema_name=public,table_name=fd_t2}
      NOTICE:  drop cascades to 2 other objects
      DETAIL:  drop cascades to foreign table fd_imported.fd_t1
      drop cascades to foreign table fd_imported.fd_t2
      1
  - name: "four.txt holds the refusals, the statistics and the counts"
    run: cd /home/learner/lab/fd-wrapper && test -s four.txt && cat four.txt
    expect: |
      == an index on a foreign table
      ERROR:  cannot create index on relation "fd_f1"
      DETAIL:  This operation is not supported for foreign tables.
      fd_f1|20000|109
      3|0
      ERROR:  cannot drop extension postgres_fdw because other objects depend on it
      DETAIL:  server fd_srv depends on foreign-data wrapper postgres_fdw
      user mapping for learner on server fd_srv depends on server fd_srv
      foreign table fd_f1 depends on server fd_srv
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      NOTICE:  drop cascades to 3 other objects
      DETAIL:  drop cascades to server fd_srv
      drop cascades to user mapping for learner on server fd_srv
      drop cascades to foreign table fd_f1
      0|0|0|0
```

```task
id: p-fd-pushdown
title: "Read the remote SQL line and move the work to the other server"
folder: /home/learner/lab/fd-pushdown
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fd-pushdown
  rm -f /home/learner/lab/fd-pushdown/one.txt /home/learner/lab/fd-pushdown/two.txt /home/learner/lab/fd-pushdown/three.txt /home/learner/lab/fd-pushdown/four.txt
  psql -w -d learner -q -c "drop foreign table if exists fd_f1, fd_f2 cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop function if exists fd_shout(text)" > /dev/null 2>&1
  psql -w -d learner -q -c "drop function if exists fd_loud(text)" > /dev/null 2>&1
  psql -w -d learner -q -c "drop user mapping if exists for current_user server fd_srv" > /dev/null 2>&1
  psql -w -d learner -q -c "drop server if exists fd_srv cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists postgres_fdw cascade" > /dev/null 2>&1
  dropdb --if-exists fd_remote > /dev/null 2>&1
  createdb fd_remote
  psql -w -d fd_remote -q -c "create table fd_t1 (id int primary key, tag text, amount numeric(10,2))" > /dev/null 2>&1
  psql -w -d fd_remote -q -c "insert into fd_t1 select g, 't' || (g % 50), (g % 997) + 0.5 from generate_series(1, 20000) g" > /dev/null 2>&1
  psql -w -d fd_remote -q -c "create index fd_t1_tag on fd_t1 (tag)" > /dev/null 2>&1
  psql -w -d fd_remote -q -c "create table fd_t2 (tag text primary key, label text)" > /dev/null 2>&1
  psql -w -d fd_remote -q -c "insert into fd_t2 select 't' || g, 'label ' || g from generate_series(0, 49) g" > /dev/null 2>&1
  psql -w -d fd_remote -q -c "vacuum (analyze) fd_t1, fd_t2" > /dev/null 2>&1
  psql -w -d learner -q -c "create extension postgres_fdw" > /dev/null 2>&1
  psql -w -d learner -q -c "create server fd_srv foreign data wrapper postgres_fdw options (host '/var/run/postgresql', port '5432', dbname 'fd_remote')" > /dev/null 2>&1
  psql -w -d learner -q -c "create user mapping for current_user server fd_srv options (user 'postgres')" > /dev/null 2>&1
  psql -w -d learner -q -c "create foreign table fd_f1 (id int, tag text, amount numeric(10,2)) server fd_srv options (schema_name 'public', table_name 'fd_t1')" > /dev/null 2>&1
  psql -w -d learner -q -c "create foreign table fd_f2 (tag text, label text) server fd_srv options (schema_name 'public', table_name 'fd_t2')" > /dev/null 2>&1
goal: |
  The second database `fd_remote`, the server `fd_srv`, the mapping and the foreign tables `fd_f1` and `fd_f2` are already in place. Work in `/home/learner/lab/fd-pushdown`, drop anything an earlier run left behind, then record:

  1. `one.txt` -- a run plan for a count over the foreign table and the same count with verbose; a verbose plan for a where clause with two conditions and one for a list; then a verbose plan for a grouping with an ordering and a limit, and one for a join between the two foreign tables with a predicate, both before any remote estimates are asked for. Label each plan.
  2. `two.txt` -- the same grouping and the same join after turning on remote estimates for both foreign tables, a count over the join, and then a join to a local table of ten rows you create yourself. Label each plan.
  3. `three.txt` -- the verbose plans for the same predicate written as a single expression SQL function and as a plpgsql function, for a volatile call beside a shippable one, for an ordered limit and for a window function. Label each plan.
  4. `four.txt` -- an insert through the foreign table and the count that proves the row is really in the other database; the verbose plans for an update with a shippable where clause and for one whose where clause cannot ship; the counts after a delete and after a rolled back insert; the prepared transaction setting with the number prepared now; the remote count after a truncate; and the counts that prove the extension, the foreign tables and the second database are gone.
hints:
  - 'The option is use_remote_estimate and it goes on each foreign table with alter foreign table.'
  - 'Verbose is what prints the remote SQL line; costs off keeps the plans stable.'
  - 'A single expression SQL function is inlined before the wrapper ever sees it.'
  - 'An update whose filter stays local is driven by a remote select for update.'
solution: |
  cd /home/learner/lab/fd-pushdown
  rm -f one.txt two.txt three.txt four.txt
  echo "== a count, run" > one.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select count(*) from fd_f1" 2>&1 | grep -v "Time:" >> one.txt
  echo "== the same count, verbose" >> one.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select count(*) from fd_f1" >> one.txt
  echo "== two predicates" >> one.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select id, tag from fd_f1 where tag = 't7' and amount > 500" >> one.txt
  echo "== a list" >> one.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select count(*) from fd_f1 where tag in ('t1', 't2')" >> one.txt
  echo "== a grouping with no remote estimate" >> one.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select tag, count(*) from fd_f1 group by tag order by 1 limit 3" >> one.txt
  echo "== a join with no remote estimate" >> one.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select f1.id, f2.label from fd_f1 f1 join fd_f2 f2 on f2.tag = f1.tag where f1.id < 5" >> one.txt
  psql -w -d learner -q -c "alter foreign table fd_f1 options (add use_remote_estimate 'true')"
  psql -w -d learner -q -c "alter foreign table fd_f2 options (add use_remote_estimate 'true')"
  echo "== the same grouping" > two.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select tag, count(*) from fd_f1 group by tag order by 1 limit 3" >> two.txt
  echo "== the same join" >> two.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select f1.id, f2.label from fd_f1 f1 join fd_f2 f2 on f2.tag = f1.tag where f1.id < 5" >> two.txt
  echo "== a count over the join" >> two.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select count(*) from fd_f1 f1 join fd_f2 f2 on f2.tag = f1.tag" >> two.txt
  psql -w -d learner -q -c "create table fd_l1 (tag text primary key, note text)"
  psql -w -d learner -q -c "insert into fd_l1 select 't' || g, 'note ' || g from generate_series(0, 9) g"
  psql -w -d learner -q -c "vacuum (analyze) fd_l1"
  echo "== a join to a local table" >> two.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select f1.id, l.note from fd_f1 f1 join fd_l1 l on l.tag = f1.tag where f1.id < 5" >> two.txt
  psql -w -d learner -q -c "create function fd_shout(t text) returns text language sql immutable return upper(t)"
  psql -w -d learner -q -c "create function fd_loud(t text) returns text language plpgsql immutable as 'begin return upper(t); end'"
  echo "== an inlined sql function" > three.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select id from fd_f1 where fd_shout(tag) = 'T7'" >> three.txt
  echo "== the same thing in plpgsql" >> three.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select id from fd_f1 where fd_loud(tag) = 'T7'" >> three.txt
  echo "== a volatile call beside a shippable one" >> three.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select id from fd_f1 where tag = 't7' and random() < 2" >> three.txt
  echo "== an ordered limit" >> three.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select id, tag from fd_f1 order by id limit 5" >> three.txt
  echo "== a window function" >> three.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select id, row_number() over (order by id) from fd_f1 limit 3" >> three.txt
  psql -w -d learner -q -c "insert into fd_f1 values (90001, 'new', 1.25)"
  psql -w -d fd_remote -q -tA -c "select count(*) as really_there from fd_t1 where id = 90001" > four.txt
  echo "== an update with a shippable where" >> four.txt
  psql -w -d learner -q -c "explain (verbose, costs off) update fd_f1 set amount = amount + 1 where tag = 'new'" >> four.txt
  echo "== an update with a where that cannot ship" >> four.txt
  psql -w -d learner -q -c "explain (verbose, costs off) update fd_f1 set amount = amount + 1 where fd_loud(tag) = 'NEW'" >> four.txt
  psql -w -d learner -q -c "delete from fd_f1 where id = 90001"
  psql -w -d fd_remote -q -tA -c "select count(*) as after_delete from fd_t1 where id = 90001" >> four.txt
  psql -w -d learner -q -c "begin" -c "insert into fd_f1 values (90002, 'rolled', 2.5)" -c "rollback"
  psql -w -d fd_remote -q -tA -c "select count(*) as after_rollback from fd_t1 where id = 90002" >> four.txt
  psql -w -d learner -q -tA -F '|' -c "select setting as max_prepared_transactions, (select count(*) from pg_prepared_xacts) as prepared_now from pg_settings where name = 'max_prepared_transactions'" >> four.txt
  psql -w -d learner -q -c "truncate fd_f1"
  psql -w -d fd_remote -q -tA -c "select count(*) as after_truncate from fd_t1" >> four.txt
  psql -w -d learner -q -c "drop table fd_l1"
  psql -w -d learner -q -c "drop function fd_shout(text)"
  psql -w -d learner -q -c "drop function fd_loud(text)"
  psql -w -d learner -q -c "drop extension postgres_fdw cascade" > /dev/null 2>&1
  dropdb fd_remote
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname = 'postgres_fdw') as extensions_left, (select count(*) from pg_foreign_table) as foreign_tables_left, (select count(*) from pg_database where datname = 'fd_remote') as databases_left" >> four.txt
checks:
  - name: "one.txt holds the five plans before remote estimates"
    run: cd /home/learner/lab/fd-pushdown && test -s one.txt && cat one.txt
    expect: |
      == a count, run
                     QUERY PLAN                
      -----------------------------------------
       Foreign Scan (actual rows=1.00 loops=1)
         Relations: Aggregate on (fd_f1)
      (4 rows)

      == the same count, verbose
                         QUERY PLAN                    
      -------------------------------------------------
       Foreign Scan
         Output: (count(*))
         Relations: Aggregate on (public.fd_f1)
         Remote SQL: SELECT count(*) FROM public.fd_t1
      (4 rows)

      == two predicates
                                                  QUERY PLAN                                             
      ---------------------------------------------------------------------------------------------------
       Foreign Scan on public.fd_f1
         Output: id, tag
         Remote SQL: SELECT id, tag FROM public.fd_t1 WHERE ((amount > 500::numeric)) AND ((tag = 't7'))
      (3 rows)

      == a list
                                             QUERY PLAN                                        
      -----------------------------------------------------------------------------------------
       Foreign Scan
         Output: (count(*))
         Relations: Aggregate on (public.fd_f1)
         Remote SQL: SELECT count(*) FROM public.fd_t1 WHERE ((tag = ANY ('{t1,t2}'::text[])))
      (4 rows)

      == a grouping with no remote estimate
                                           QUERY PLAN                                     
      ------------------------------------------------------------------------------------
       Limit
         Output: tag, (count(*))
         ->  GroupAggregate
               Output: tag, count(*)
               Group Key: fd_f1.tag
               ->  Foreign Scan on public.fd_f1
                     Output: id, tag, amount
                     Remote SQL: SELECT tag FROM public.fd_t1 ORDER BY tag ASC NULLS LAST
      (8 rows)

      == a join with no remote estimate
                                       QUERY PLAN                                  
      -----------------------------------------------------------------------------
       Hash Join
         Output: f1.id, f2.label
         Hash Cond: (f2.tag = f1.tag)
         ->  Foreign Scan on public.fd_f2 f2
               Output: f2.tag, f2.label
               Remote SQL: SELECT tag, label FROM public.fd_t2
         ->  Hash
               Output: f1.id, f1.tag
               ->  Foreign Scan on public.fd_f1 f1
                     Output: f1.id, f1.tag
                     Remote SQL: SELECT id, tag FROM public.fd_t1 WHERE ((id < 5))
      (11 rows)
  - name: "two.txt holds the grouping, the join and the local join after"
    run: cd /home/learner/lab/fd-pushdown && test -s two.txt && cat two.txt
    expect: |
      == the same grouping
                                                       QUERY PLAN                                                  
      -------------------------------------------------------------------------------------------------------------
       Foreign Scan
         Output: tag, (count(*))
         Relations: Aggregate on (public.fd_f1)
         Remote SQL: SELECT tag, count(*) FROM public.fd_t1 GROUP BY 1 ORDER BY tag ASC NULLS LAST LIMIT 3::bigint
      (4 rows)

      == the same join
                                                                  QUERY PLAN                                                             
      -----------------------------------------------------------------------------------------------------------------------------------
       Foreign Scan
         Output: f1.id, f2.label
         Relations: (public.fd_f1 f1) INNER JOIN (public.fd_f2 f2)
         Remote SQL: SELECT r1.id, r2.label FROM (public.fd_t1 r1 INNER JOIN public.fd_t2 r2 ON (((r1.tag = r2.tag)) AND ((r1.id < 5))))
      (4 rows)

      == a count over the join
                                                      QUERY PLAN                                                
      ----------------------------------------------------------------------------------------------------------
       Foreign Scan
         Output: (count(*))
         Relations: Aggregate on ((public.fd_f1 f1) INNER JOIN (public.fd_f2 f2))
         Remote SQL: SELECT count(*) FROM (public.fd_t1 r1 INNER JOIN public.fd_t2 r2 ON (((r1.tag = r2.tag))))
      (4 rows)

      == a join to a local table
                                       QUERY PLAN                                  
      -----------------------------------------------------------------------------
       Nested Loop
         Output: f1.id, l.note
         Join Filter: (f1.tag = l.tag)
         ->  Seq Scan on public.fd_l1 l
               Output: l.tag, l.note
         ->  Materialize
               Output: f1.id, f1.tag
               ->  Foreign Scan on public.fd_f1 f1
                     Output: f1.id, f1.tag
                     Remote SQL: SELECT id, tag FROM public.fd_t1 WHERE ((id < 5))
      (10 rows)
  - name: "three.txt holds the five plans for what does and does not ship"
    run: cd /home/learner/lab/fd-pushdown && test -s three.txt && cat three.txt
    expect: |
      == an inlined sql function
                                       QUERY PLAN                                  
      -----------------------------------------------------------------------------
       Foreign Scan on public.fd_f1
         Output: id
         Remote SQL: SELECT id FROM public.fd_t1 WHERE ((upper(tag) = 'T7'::text))
      (3 rows)

      == the same thing in plpgsql
                         QUERY PLAN                   
      ------------------------------------------------
       Foreign Scan on public.fd_f1
         Output: id
         Filter: (fd_loud(fd_f1.tag) = 'T7'::text)
         Remote SQL: SELECT id, tag FROM public.fd_t1
      (4 rows)

      == a volatile call beside a shippable one
                                 QUERY PLAN                           
      ----------------------------------------------------------------
       Foreign Scan on public.fd_f1
         Output: id
         Filter: (random() < '2'::double precision)
         Remote SQL: SELECT id FROM public.fd_t1 WHERE ((tag = 't7'))
      (4 rows)

      == an ordered limit
                                         QUERY PLAN                                    
      ---------------------------------------------------------------------------------
       Limit
         Output: id, tag
         ->  Foreign Scan on public.fd_f1
               Output: id, tag
               Remote SQL: SELECT id, tag FROM public.fd_t1 ORDER BY id ASC NULLS LAST
      (5 rows)

      == a window function
                                          QUERY PLAN                                    
      ----------------------------------------------------------------------------------
       Limit
         Output: id, (row_number() OVER w1)
         ->  WindowAgg
               Output: id, row_number() OVER w1
               Window: w1 AS (ORDER BY fd_f1.id ROWS UNBOUNDED PRECEDING)
               ->  Foreign Scan on public.fd_f1
                     Output: id
                     Remote SQL: SELECT id FROM public.fd_t1 ORDER BY id ASC NULLS LAST
      (8 rows)
  - name: "four.txt holds the writes, the transaction readings and the counts"
    run: cd /home/learner/lab/fd-pushdown && test -s four.txt && cat four.txt
    expect: |
      1
      == an update with a shippable where
                                                  QUERY PLAN                                            
      --------------------------------------------------------------------------------------------------
       Update on public.fd_f1
         ->  Foreign Update on public.fd_f1
               Remote SQL: UPDATE public.fd_t1 SET amount = (amount + 1::numeric) WHERE ((tag = 'new'))
      (3 rows)

      == an update with a where that cannot ship
                                        QUERY PLAN                                   
      -------------------------------------------------------------------------------
       Update on public.fd_f1
         Remote SQL: UPDATE public.fd_t1 SET amount = $2 WHERE ctid = $1
         ->  Foreign Scan on public.fd_f1
               Output: (amount + '1'::numeric), ctid, fd_f1.*
               Filter: (fd_loud(fd_f1.tag) = 'NEW'::text)
               Remote SQL: SELECT id, tag, amount, ctid FROM public.fd_t1 FOR UPDATE
      (6 rows)

      0
      0
      0|0
      0
      0|0|0
```

```task
id: p-fd-others
title: "The traps, the two older wrappers and the same question elsewhere"
folder: /home/learner/lab/fd-others
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fd-others
  rm -f /home/learner/lab/fd-others/one.txt /home/learner/lab/fd-others/two.txt /home/learner/lab/fd-others/three.txt /home/learner/lab/fd-others/four.txt
  rm -f /home/learner/lab/fd-others/fd.db /home/learner/lab/fd-others/fd_side.db /var/tmp/fd-task.csv
  psql -w -d learner -q -c "drop foreign table if exists fd_f1, fd_f4, fd_f5 cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop user mapping if exists for current_user server fd_srv" > /dev/null 2>&1
  psql -w -d learner -q -c "drop user mapping if exists for fd_plain server fd_srv" > /dev/null 2>&1
  psql -w -d learner -q -c "drop server if exists fd_srv cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop server if exists fd_csv cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop owned by fd_plain cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop role if exists fd_plain" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists postgres_fdw cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists dblink cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists file_fdw cascade" > /dev/null 2>&1
  mysql learner -e "drop table if exists fd_t1" > /dev/null 2>&1
  dropdb --if-exists fd_remote > /dev/null 2>&1
  createdb fd_remote
  psql -w -d fd_remote -q -c "create table fd_t1 (id int primary key, tag text, amount numeric(10,2))" > /dev/null 2>&1
  psql -w -d fd_remote -q -c "insert into fd_t1 select g, 't' || (g % 50), (g % 997) + 0.5 from generate_series(1, 20000) g" > /dev/null 2>&1
  psql -w -d fd_remote -q -c "vacuum (analyze) fd_t1" > /dev/null 2>&1
  psql -w -d learner -q -c "create extension postgres_fdw" > /dev/null 2>&1
  psql -w -d learner -q -c "create server fd_srv foreign data wrapper postgres_fdw options (host '/var/run/postgresql', port '5432', dbname 'fd_remote')" > /dev/null 2>&1
  psql -w -d learner -q -c "create user mapping for current_user server fd_srv options (user 'postgres')" > /dev/null 2>&1
  psql -w -d learner -q -c "create foreign table fd_f1 (id int, tag text, amount numeric(10,2)) server fd_srv options (schema_name 'public', table_name 'fd_t1')" > /dev/null 2>&1
goal: |
  The second database `fd_remote`, the server `fd_srv`, the mapping and the foreign table `fd_f1` are already in place. Work in `/home/learner/lab/fd-others`, drop anything an earlier run left behind, then record:

  1. `one.txt` -- a check constraint added to the foreign table, a violating row inserted on the other side, the count that finds it, the labelled plan and the count with constraint exclusion turned on, and the count that proves the row really is there; then a login role with select on the foreign table and what its query says, the same after granting usage on the server, the same again once it has a mapping, the number of mappings, and the refusal and the notice for dropping the extension.
  2. `two.txt` -- the dblink function and name counts, the number of rows one call returns, a labelled verbose plan showing where its filter is applied, what a wrong column declaration produces, a named connection with the number open, and the wrapper the extension installs with how many servers use it.
  3. `three.txt` -- file_fdw installed with a server and a foreign table over a three line comma separated file you write yourself, the rows it returns, a labelled verbose plan over it, and what a foreign table over a file that is not there says.
  4. `four.txt` -- the MySQL support column for the federated engine beside InnoDB, the number of rows in its server catalogue, and what creating a federated table says; then two SQLite files, the count a join across them returns, the attached database list, and the query plan for that join; then the counts that prove nothing is left in any of the three engines and no file anywhere.
hints:
  - 'A check constraint on a foreign table is an assertion, so turn constraint_exclusion on in the same session as the query.'
  - 'Two psql -c arguments share one session, which is how a setting and a query meet.'
  - 'A dblink call declares its own column list, and a mismatch is a run time cast error.'
  - 'file_fdw takes the options of the bulk copy command, so a header line needs the header option.'
solution: |
  cd /home/learner/lab/fd-others
  rm -f one.txt two.txt three.txt four.txt fd.db fd_side.db
  psql -w -d learner -q -c "alter foreign table fd_f1 add constraint fd_c1 check (amount > 0)"
  psql -w -d fd_remote -q -c "insert into fd_t1 values (90003, 'bad', -5)"
  psql -w -d learner -q -tA -F '|' -c "select count(*) as with_the_constraint from fd_f1 where amount <= 0" > one.txt
  echo "== the plan with constraint exclusion on" >> one.txt
  psql -w -d learner -q -c "set constraint_exclusion = on" -c "explain (verbose, costs off) select count(*) from fd_f1 where amount <= 0" >> one.txt
  psql -w -d learner -q -c "set constraint_exclusion = on" -c "select count(*) as with_exclusion_on from fd_f1 where amount <= 0" >> one.txt
  psql -w -d fd_remote -q -tA -c "select count(*) as really_there from fd_t1 where amount <= 0" >> one.txt
  psql -w -d learner -q -c "alter foreign table fd_f1 drop constraint fd_c1"
  psql -w -d fd_remote -q -c "delete from fd_t1 where id = 90003"
  psql -w -d learner -q -c "create role fd_plain login"
  psql -w -d learner -q -c "grant select on fd_f1 to fd_plain"
  psql -w -d learner -q -c "set role fd_plain" -c "select count(*) from fd_f1" >> one.txt 2>&1
  psql -w -d learner -q -c "grant usage on foreign server fd_srv to fd_plain"
  psql -w -d learner -q -c "set role fd_plain" -c "select count(*) from fd_f1" >> one.txt 2>&1
  psql -w -d learner -q -c "create user mapping for fd_plain server fd_srv options (user 'postgres')"
  psql -w -d learner -q -c "set role fd_plain" -c "select count(*) from fd_f1" >> one.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select count(*) as mappings from pg_user_mapping" >> one.txt
  psql -w -d learner -q -c "drop user mapping for fd_plain server fd_srv"
  psql -w -d learner -q -c "drop owned by fd_plain"
  psql -w -d learner -q -c "drop role fd_plain"
  psql -w -d learner -q -c "drop extension postgres_fdw" >> one.txt 2>&1
  psql -w -d learner -q -c "drop extension postgres_fdw cascade" >> one.txt 2>&1
  psql -w -d learner -q -c "create extension dblink"
  psql -w -d learner -q -tA -F '|' -c "select count(*) as functions, count(distinct proname) as names from pg_proc where pronamespace = 'public'::regnamespace and proname like 'dblink%'" > two.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as rows_seen from dblink('dbname=fd_remote', 'select id, tag from fd_t1') as t(id int, tag text)" >> two.txt
  echo "== where the filter happens" >> two.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select count(*) from dblink('dbname=fd_remote', 'select id, tag from fd_t1') as t(id int, tag text) where tag = 't7'" >> two.txt
  psql -w -d learner -q -tA -c "select count(*) from dblink('dbname=fd_remote', 'select id, tag from fd_t1') as t(id int, amount numeric)" 2>&1 | head -1 >> two.txt
  psql -w -d learner -q -tA -c "select dblink_connect('fd_conn', 'dbname=fd_remote')" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as named_connections from dblink_get_connections()" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select fdwname, (select count(*) from pg_foreign_server s where s.srvfdw = w.oid) as servers from pg_foreign_data_wrapper w order by 1" >> two.txt
  psql -w -d learner -q -c "drop extension dblink"
  psql -w -d learner -q -c "create extension file_fdw"
  psql -w -d learner -q -c "create server fd_csv foreign data wrapper file_fdw"
  printf 'id,tag\n1,red\n2,green\n3,blue\n' > /var/tmp/fd-task.csv
  chmod 644 /var/tmp/fd-task.csv
  psql -w -d learner -q -c "create foreign table fd_f4 (id int, tag text) server fd_csv options (filename '/var/tmp/fd-task.csv', format 'csv', header 'true')"
  psql -w -d learner -q -tA -F '|' -c "select * from fd_f4 order by id" > three.txt
  echo "== the plan over a file" >> three.txt
  psql -w -d learner -q -c "explain (verbose, costs off) select id from fd_f4 where tag = 'red'" >> three.txt
  psql -w -d learner -q -c "create foreign table fd_f5 (id int) server fd_csv options (filename '/var/tmp/fd-nosuch.csv', format 'csv')"
  psql -w -d learner -q -tA -c "select count(*) from fd_f5" 2>&1 | head -2 >> three.txt
  psql -w -d learner -q -c "drop foreign table fd_f4, fd_f5"
  psql -w -d learner -q -c "drop server fd_csv"
  psql -w -d learner -q -c "drop extension file_fdw"
  rm -f /var/tmp/fd-task.csv
  mysql learner -t -e "select engine, support from information_schema.engines where engine in ('FEDERATED', 'InnoDB') order by engine" > four.txt
  mysql learner -tN -e "select count(*) as lab_servers from mysql.servers" >> four.txt
  mysql learner -e "create table fd_t1 (id int) engine = federated connection = 'nowhere'" 2>&1 | head -1 >> four.txt
  sqlite3 fd.db "create table fd_t1 (id integer primary key, tag text)"
  sqlite3 fd.db "insert into fd_t1 select value, 't' || value from generate_series(1, 2000)"
  sqlite3 fd_side.db "create table fd_t2 (tag text primary key, label text)"
  sqlite3 fd_side.db "insert into fd_t2 select 't' || value, 'label ' || value from generate_series(1, 50)"
  sqlite3 fd.db "attach database 'fd_side.db' as side; select count(*) as joined from fd_t1 a join side.fd_t2 b on b.tag = a.tag" >> four.txt
  sqlite3 fd.db "attach database 'fd_side.db' as side; select name, seq from pragma_database_list" >> four.txt
  sqlite3 fd.db "attach database 'fd_side.db' as side; explain query plan select a.id, b.label from fd_t1 a join side.fd_t2 b on b.tag = a.tag" >> four.txt
  dropdb fd_remote
  rm -f fd.db fd_side.db
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname in ('postgres_fdw', 'dblink', 'file_fdw')) as extensions_left, (select count(*) from pg_foreign_data_wrapper) as wrappers_left, (select count(*) from pg_roles where rolname = 'fd_plain') as roles_left, (select count(*) from pg_database where datname = 'fd_remote') as databases_left" >> four.txt
  mysql learner -tN -e "select count(*) as fd_tables from information_schema.tables where table_schema = 'learner' and table_name like 'fd\_%'" >> four.txt
  ls fd.db /var/tmp/fd-task.csv 2>&1 | sed 's/.*: //' | sort -u >> four.txt
checks:
  - name: "one.txt holds the assertion trap, the privilege ladder and the drop refusal"
    run: cd /home/learner/lab/fd-others && test -s one.txt && cat one.txt
    expect: |
      1
      == the plan with constraint exclusion on
                 QUERY PLAN           
      --------------------------------
       Aggregate
         Output: count(*)
         ->  Result
               One-Time Filter: false
      (4 rows)

       with_exclusion_on 
      -------------------
                       0
      (1 row)

      1
      ERROR:  user mapping not found for user "fd_plain", server "fd_srv"
      ERROR:  user mapping not found for user "fd_plain", server "fd_srv"
      ERROR:  password or GSSAPI delegated credentials required
      DETAIL:  Non-superusers must delegate GSSAPI credentials, provide a password, or enable SCRAM pass-through in user mapping.
      2
      ERROR:  cannot drop extension postgres_fdw because other objects depend on it
      DETAIL:  server fd_srv depends on foreign-data wrapper postgres_fdw
      user mapping for learner on server fd_srv depends on server fd_srv
      foreign table fd_f1 depends on server fd_srv
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      NOTICE:  drop cascades to 3 other objects
      DETAIL:  drop cascades to server fd_srv
      drop cascades to user mapping for learner on server fd_srv
      drop cascades to foreign table fd_f1
  - name: "two.txt holds the dblink readings and its plan"
    run: cd /home/learner/lab/fd-others && test -s two.txt && cat two.txt
    expect: |
      41|21
      20000
      == where the filter happens
                                               QUERY PLAN                                         
      --------------------------------------------------------------------------------------------
       Aggregate
         Output: count(*)
         ->  Function Scan on public.dblink t
               Output: id, tag
               Function Call: dblink('dbname=fd_remote'::text, 'select id, tag from fd_t1'::text)
               Filter: (t.tag = 't7'::text)
      (6 rows)

      ERROR:  invalid input syntax for type numeric: "t1"
      OK
      1
      dblink_fdw|0
  - name: "three.txt holds the file wrapper, its rows and its plan"
    run: cd /home/learner/lab/fd-others && test -s three.txt && cat three.txt
    expect: |
      1|red
      2|green
      3|blue
      == the plan over a file
                    QUERY PLAN              
      --------------------------------------
       Foreign Scan on public.fd_f4
         Output: id
         Filter: (fd_f4.tag = 'red'::text)
         Foreign File: /var/tmp/fd-task.csv
      (4 rows)

      ERROR:  could not open file "/var/tmp/fd-nosuch.csv" for reading: No such file or directory
      HINT:  COPY FROM instructs the PostgreSQL server process to read a file. You may want a client-side facility such as psql's \copy.
  - name: "four.txt holds the other two engines and the counts that prove nothing is left"
    run: cd /home/learner/lab/fd-others && test -s four.txt && cat four.txt
    expect: |
      +-----------+---------+
      | engine    | support |
      +-----------+---------+
      | FEDERATED | NO      |
      | InnoDB    | DEFAULT |
      +-----------+---------+
      +---+
      | 0 |
      +---+
      ERROR 1286 (42000) at line 1: Unknown storage engine 'federated'
      50
      main|0
      side|2
      QUERY PLAN
      |--SCAN a
      `--SEARCH b USING INDEX sqlite_autoindex_fd_t2_1 (tag=?)
      0|0|0|0
      +---+
      | 0 |
      +---+
      No such file or directory
```
