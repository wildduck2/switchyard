---
id: foreign-data-wrappers-inside
title: "Foreign data wrappers from the inside"
objective: "Walk the wrapper callbacks for a scan, a pushed down join and a write, and read what postgres_fdw does with them."
objectives:
  - "Create a wrapper, a server, a user mapping and a foreign table, and say what each one holds."
  - "Read a Foreign Scan plan and the remote SQL the wrapper built from your query."
  - "Say which parts of a statement a wrapper can take and which stay local."
  - "Register a wrapper of your own, and say what the other two engines offer instead."
---

A table access method owns the pages of a relation. A foreign data wrapper owns nothing: it answers a scan with rows it got from somewhere else.

That is the last of the access method interfaces in this module and the only one with implementations you can watch doing something interesting, because a wrapper does not just return rows. It decides how much of your query it can get the other end to run. The same `select` can arrive at the remote server as one condition, or as a whole join with a group by and a limit on it, or not at all, and the plan tells you which happened in one line.

The interface is a handler returning a structure of callbacks, exactly like the two access methods before it, and the callbacks come in three groups: plan a scan and tell the planner what it will cost, run the scan and return rows, and modify rows. On top of that sit four catalogue objects, because unlike a table method, a wrapper needs to know *where* and *as whom*: the wrapper, a server, a user mapping, and the foreign table itself.

This lesson builds a server that talks to the cluster it is running in. A loopback server is not a toy here: it is the only way to see the remote SQL arrive and the rows come back without a second machine, and every number in the lesson is reproducible because both ends are the same server.

## The lab

A cluster of its own, with a schema called `remote` standing in for the far end.

```console runnable
$ cd /home/learner/lab && rm -rf fdw && mkdir -p fdw && cd fdw && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5621" "unix_socket_directories = '/home/learner/lab/fdw'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/fdw -p 5621 -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -tAc "select current_setting('port') as the_port, version() like 'PostgreSQL 18%' as eighteen"
5621|t
```

## The wrappers a build ships

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select fdwname, fdwhandler::regproc as handler, fdwvalidator::regproc as validator from pg_foreign_data_wrapper order by fdwname"
 fdwname | handler | validator 
---------+---------+-----------
(0 rows)
```

None. A wrapper is not built into the server the way the heap and the B-tree are: every one of them arrives as an extension, so a bare cluster has no `pg_foreign_data_wrapper` rows at all.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select name, default_version, comment from pg_available_extensions where name in ('postgres_fdw', 'file_fdw', 'dblink') order by name"
     name     | default_version |                           comment                            
--------------+-----------------+--------------------------------------------------------------
 dblink       | 1.2             | connect to other PostgreSQL databases from within a database
 file_fdw     | 1.0             | foreign-data wrapper for flat file access
 postgres_fdw | 1.2             | foreign-data wrapper for remote PostgreSQL servers
(3 rows)
```

Three are available in this build and all three are in the `contrib` set that ships with the server. `postgres_fdw` talks to another PostgreSQL server, `file_fdw` reads a flat file on the server's own disk, and `dblink` is the older thing that `postgres_fdw` replaced, kept because it does something different, which the lesson comes back to.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "create extension postgres_fdw" -c "create extension file_fdw" -c "create extension dblink" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select fdwname, fdwhandler::regproc as handler, fdwvalidator::regproc as validator from pg_foreign_data_wrapper order by fdwname"
   fdwname    |       handler        |       validator        
--------------+----------------------+------------------------
 dblink_fdw   | -                    | dblink_fdw_validator
 file_fdw     | file_fdw_handler     | file_fdw_validator
 postgres_fdw | postgres_fdw_handler | postgres_fdw_validator
(3 rows)
```

Three rows now, and the two columns to read are the handler and the validator.

`fdwhandler` is the function that returns the callbacks. `postgres_fdw` and `file_fdw` each have one; `dblink_fdw` has a dash, meaning oid zero, meaning no handler at all. That wrapper exists only so that a `dblink` connection string can be stored as a server's options; nothing will ever scan through it, and a later section shows exactly what happens when you try.

`fdwvalidator` is the function that checks the options. All three have one, including the handlerless wrapper, because validating a server's options is useful even when nothing scans it. That is the division worth remembering: the handler answers queries, the validator answers `create server` and `create foreign table`.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select p.proname, p.prosrc, l.lanname, pg_get_function_arguments(p.oid) as arguments from pg_proc p join pg_language l on l.oid = p.prolang where p.prorettype = 'fdw_handler'::regtype order by p.proname"
       proname        |        prosrc        | lanname  | arguments 
----------------------+----------------------+----------+-----------
 fdw_handler_in       | fdw_handler_in       | internal | cstring
 file_fdw_handler     | file_fdw_handler     | c        | 
 postgres_fdw_handler | postgres_fdw_handler | c        | 
(3 rows)
```

Three functions return `fdw_handler` and only two of them are handlers. `fdw_handler_in` is the input function of the type itself, which exists because `fdw_handler` is a type like any other and every type needs one. This is the same shape as the sampling methods in the last lesson and the two access methods before them: the return type is the declaration. A C function returning `fdw_handler` implements the wrapper interface, and the catalogue checks that return type when you create a wrapper.

Both real handlers are language `c`, with their C symbol in `prosrc`, and neither takes an argument. The handler is called once per query that touches a foreign table of that wrapper, and what it returns is a structure whose fields are the callbacks the rest of this lesson exercises.

## Four objects before a row

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "create schema remote" -c "create table remote.orders (id int primary key, customer int, amount numeric(10,2), placed date)" -c "insert into remote.orders select i, i % 500, (i % 977) + 0.5, date '2026-01-01' + (i % 365) from generate_series(1, 20000) as i" -c "create table remote.customers (id int primary key, name text)" -c "insert into remote.customers select i, 'customer ' || i from generate_series(0, 499) as i" -c "analyze remote.orders" -c "analyze remote.customers"
```

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -tAc "select (select count(*) from remote.orders) as orders, (select count(*) from remote.customers) as customers, pg_relation_size('remote.orders') / 8192 as order_pages"
20000|500|128
```

Twenty thousand rows in a hundred and twenty eight pages, and five hundred customers. Nothing foreign yet: these are ordinary tables in a schema called `remote`, and the point of the loopback is that the wrapper will reach them the long way round, over a socket, through a second backend, as though they were on another machine.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "create server loopback foreign data wrapper postgres_fdw options (host '/home/learner/lab/fdw', port '5621', dbname 'postgres')" -c "create user mapping for learner server loopback options (user 'learner')"
CREATE SERVER
CREATE USER MAPPING
```

Two statements and the two objects they make.

A server is a named set of options belonging to one wrapper. Here the options are a host, a port and a database name, which is what `postgres_fdw`'s validator accepts, and the host is a directory because this cluster listens on a Unix socket in its own data folder.

A user mapping says which remote credentials a *local* role uses on that server. There is one per local role per server, which is the whole of the security model: two local roles can reach the same server as two different remote users, and a local role with no mapping cannot use the server at all.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "import foreign schema remote limit to (orders, customers) from server loopback into public"
IMPORT FOREIGN SCHEMA
```

`import foreign schema` asks the wrapper to look at the far end and write the `create foreign table` statements itself. That is a callback of its own, and only a wrapper that can describe a remote schema has it; `file_fdw` does not, because a CSV file has no catalogue to import.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select s.srvname, s.srvowner::regrole as owner, f.fdwname, s.srvoptions from pg_foreign_server s join pg_foreign_data_wrapper f on f.oid = s.srvfdw"
 srvname  |  owner  |   fdwname    |                       srvoptions                       
----------+---------+--------------+--------------------------------------------------------
 loopback | learner | postgres_fdw | {host=/home/learner/lab/fdw,port=5621,dbname=postgres}
(1 row)
```

The server, its owner, the wrapper it belongs to, and the options as a text array. `srvoptions` is where every `key=value` from the statement went, unparsed: the catalogue stores them as text and the validator is what decided they were legal.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select u.umuser::regrole as local_role, s.srvname, u.umoptions from pg_user_mapping u join pg_foreign_server s on s.oid = u.umserver"
 local_role | srvname  |   umoptions    
------------+----------+----------------
 learner    | loopback | {user=learner}
(1 row)
```

One mapping, from the local role `learner` to the remote user `learner`, with the remote user name in `umoptions`. A password would go here too, which is why `pg_user_mapping` is not readable by ordinary roles and why this lesson joins to it as the owner.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select t.ftrelid::regclass as foreign_table, s.srvname, t.ftoptions from pg_foreign_table t join pg_foreign_server s on s.oid = t.ftserver order by 1"
 foreign_table | srvname  |                 ftoptions                 
---------------+----------+-------------------------------------------
 customers     | loopback | {schema_name=remote,table_name=customers}
 orders        | loopback | {schema_name=remote,table_name=orders}
(2 rows)
```

Two foreign tables, each naming its server and carrying the options that say what to read over there. `schema_name` and `table_name` are `postgres_fdw`'s options, and they are how a local table called `orders` in `public` can point at `remote.orders`. The local name and the remote name are independent, and a later section separates the local column names from the remote ones too.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select relname, relkind, relpages, reltuples, relam from pg_class where relnamespace = 'public'::regnamespace and relkind = 'f' order by relname"
  relname  | relkind | relpages | reltuples | relam 
-----------+---------+----------+-----------+-------
 customers | f       |        0 |        -1 |     0
 orders    | f       |        0 |        -1 |     0
(2 rows)
```

The same tables in `pg_class`, with four columns worth reading.

`relkind` is `f`, its own kind, not `r`. `relpages` is 0 and `reltuples` is -1, which is the pair that means "nobody has analyzed this", and it stays that way until you ask: a foreign table has no pages here to count. `relam` is 0, no access method, which is the honest answer, because there is no table access method under a foreign table at all. That is the line this module has been drawing: the heap owns pages, an index method owns pages, and a wrapper owns none.

## A scan, and the SQL the wrapper wrote

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select id, amount from orders where id = 42"
                              QUERY PLAN                              
----------------------------------------------------------------------
 Foreign Scan on public.orders
   Output: id, amount
   Remote SQL: SELECT id, amount FROM remote.orders WHERE ((id = 42))
(3 rows)
```

A node named `Foreign Scan`, and the line that makes this interface readable: `Remote SQL`. The wrapper took the condition `id = 42`, wrote it back out as SQL, and the far end will do the filtering.

The planner did not decide that. The wrapper did, through a callback that is handed the list of conditions and separates them into the ones it will send and the ones it is giving back. Note the doubled parentheses around `(id = 42)`: that is deparsed output, written by `postgres_fdw`'s own code rather than by the parser, and the extra parentheses are how it guarantees it never changes the precedence of what you wrote.

Note also that only `id` and `amount` are selected. The wrapper asks for the columns the query needs, not `select *`.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -tAc "select id, amount, placed from orders where id = 42"
42|42.50|2026-02-12
```

The row itself, so that the rest of the lesson has a value to look for.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select id from orders where amount > 900 and customer = 3"
                                           QUERY PLAN                                            
-------------------------------------------------------------------------------------------------
 Foreign Scan on public.orders
   Output: id
   Remote SQL: SELECT id FROM remote.orders WHERE ((amount > 900::numeric)) AND ((customer = 3))
(3 rows)
```

Two conditions, both sent, joined with `AND`, and `900` came out as `900::numeric` because the remote column is `numeric` and the wrapper deparses with explicit casts rather than hoping the far end resolves the literal the same way.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select id from orders where amount::text like '9%'"
                     QUERY PLAN                     
----------------------------------------------------
 Foreign Scan on public.orders
   Output: id
   Filter: ((orders.amount)::text ~~ '9%'::text)
   Remote SQL: SELECT id, amount FROM remote.orders
(4 rows)
```

The first thing that did not go. `amount::text like '9%'` has stayed behind as a `Filter:` on the local node, and the remote SQL has lost its `WHERE` clause entirely but gained a column: `amount` is now selected even though the query does not output it, because the local filter needs it.

The reason is in the wrapper's safety check. `postgres_fdw` will only send an expression when every operator and function in it is either built in or belongs to a schema you listed in the server's `extensions` option, and `::text` on a numeric is a built-in cast while `~~` is a built-in operator, so the shape is fine. What is not fine is the collation: the result of a cast to `text` has an indeterminate collation here, and `like` depends on it, so the wrapper refuses to send a comparison whose answer could differ at the other end. A condition the wrapper will not send is not lost, it is applied locally, and the cost is that every row crossed the wire.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select id, amount * 2 as doubled from orders where id < 5 order by id"
                                           QUERY PLAN                                           
------------------------------------------------------------------------------------------------
 Foreign Scan on public.orders
   Output: id, (amount * '2'::numeric)
   Remote SQL: SELECT id, amount FROM remote.orders WHERE ((id < 5)) ORDER BY id ASC NULLS LAST
(3 rows)
```

Two halves of the same reading. The output expression `amount * 2` stayed local, which you can see because `Output:` holds the multiplication while the remote SQL selects a bare `amount`. The `order by` went, as `ORDER BY id ASC NULLS LAST`, with the nulls behaviour spelled out for the same reason the casts were: the far end must sort exactly the way this end would.

So a wrapper does not have to be able to compute your expressions. It has to be able to fetch the inputs.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (analyze, verbose, costs off, timing off, buffers off, summary off) select id from orders where id < 5"
                         QUERY PLAN                          
-------------------------------------------------------------
 Foreign Scan on public.orders (actual rows=4.00 loops=1)
   Output: id
   Remote SQL: SELECT id FROM remote.orders WHERE ((id < 5))
(3 rows)
```

`explain analyze` on a foreign scan reports what came back, and `actual rows=4.00` is four rows for `id < 5`, counted locally as the wrapper handed them up. There is no second plan here and no timing from the far end: from this side a `Foreign Scan` is one node that produced rows, and if you want the remote plan you ask the remote server for it.

## What else the wrapper takes

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select count(*) from orders"
                    QUERY PLAN                    
--------------------------------------------------
 Foreign Scan
   Output: (count(*))
   Relations: Aggregate on (public.orders)
   Remote SQL: SELECT count(*) FROM remote.orders
(4 rows)
```

`count(*)` and there is no local aggregate node at all. Two new lines say so: the node has no `on public.orders` after its name, and `Relations: Aggregate on (public.orders)` names what was pushed. The remote SQL is `SELECT count(*) FROM remote.orders`, so one row crossed the wire instead of twenty thousand.

Aggregate pushdown is a separate callback from scan pushdown, and the wrapper has to check more before using it: every aggregate, every grouping expression and every `having` clause has to be safe to send, and the aggregate must not be one whose transition the far end might do differently.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select customer, sum(amount) from orders group by customer order by 2 desc limit 5"
                                                           QUERY PLAN                                                           
--------------------------------------------------------------------------------------------------------------------------------
 Foreign Scan
   Output: customer, (sum(amount))
   Relations: Aggregate on (public.orders)
   Remote SQL: SELECT customer, sum(amount) FROM remote.orders GROUP BY 1 ORDER BY sum(amount) DESC NULLS FIRST LIMIT 5::bigint
(4 rows)
```

A group by, an ordering and a limit, all four of them in one remote statement: `GROUP BY 1 ORDER BY sum(amount) DESC NULLS FIRST LIMIT 5::bigint`. The grouping column came out as an ordinal, which is deparsing being careful again, and the limit arrived as a `bigint` cast because that is the type of the parse node.

Five rows crossed the wire for a query over twenty thousand.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select id from orders order by id limit 3"
                                      QUERY PLAN                                       
---------------------------------------------------------------------------------------
 Foreign Scan on public.orders
   Output: id
   Remote SQL: SELECT id FROM remote.orders ORDER BY id ASC NULLS LAST LIMIT 3::bigint
(3 rows)
```

An ordering and a limit without an aggregate, both sent. A limit is worth sending for the same reason a condition is: it changes how many rows the far end has to produce.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select distinct customer from orders"
                                       QUERY PLAN                                        
-----------------------------------------------------------------------------------------
 Unique
   Output: customer
   ->  Foreign Scan on public.orders
         Output: customer
         Remote SQL: SELECT customer FROM remote.orders ORDER BY customer ASC NULLS LAST
(5 rows)
```

The first split plan in the section. `distinct` left a local `Unique` node, and under it the remote SQL gained an `ORDER BY customer ASC NULLS LAST` it was never asked for. The wrapper cannot send `distinct`, so the planner chose the next best thing: ask the far end for the rows in order, which it can do, and remove the duplicates here, where a `Unique` node over sorted input is nearly free.

That is the division of labour this interface exists for. The wrapper says what it can do; the planner decides what to do with what is left.

## The planner knows nothing until you analyze

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain select * from orders where customer = 3"
                          QUERY PLAN                           
---------------------------------------------------------------
 Foreign Scan on orders  (cost=100.00..131.37 rows=8 width=28)
(1 row)
```

Costs back on, and the numbers are the point. `cost=100.00..131.37 rows=8` is a guess made with no statistics at all: 100.00 is a flat startup cost `postgres_fdw` charges for establishing and using a connection, and `rows=8` came out of the planner's default guesses for a table whose size it does not know.

Remember `relpages` was 0 and `reltuples` was -1. The planner has nothing to scale.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select o.id, c.name from orders o join customers c on c.id = o.customer where o.id < 10"
                                     QUERY PLAN                                     
------------------------------------------------------------------------------------
 Merge Join
   Output: o.id, c.name
   Merge Cond: (o.customer = c.id)
   ->  Sort
         Output: o.id, o.customer
         Sort Key: o.customer
         ->  Foreign Scan on public.orders o
               Output: o.id, o.customer
               Remote SQL: SELECT id, customer FROM remote.orders WHERE ((id < 10))
   ->  Sort
         Output: c.name, c.id
         Sort Key: c.id
         ->  Foreign Scan on public.customers c
               Output: c.name, c.id
               Remote SQL: SELECT id, name FROM remote.customers
(15 rows)
```

With no statistics, the join is not pushed down. Both foreign tables are scanned separately, both results are sorted locally, and a local `Merge Join` puts them together. Twenty thousand rows and five hundred rows crossed the wire to produce nine.

The wrapper was willing; this is a plain inner join on an equality, which `postgres_fdw` can certainly deparse. What stopped it is cost: a pushed-down join is a path like any other, the planner costed it against the local join, and with `rows=8` for one side and a default guess for the other it picked wrong.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "analyze orders" -c "analyze customers" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select relname, relpages, reltuples from pg_class where relnamespace = 'public'::regnamespace and relkind = 'f' order by relname"
  relname  | relpages | reltuples 
-----------+----------+-----------
 customers |        4 |       500
 orders    |      128 |     20000
(2 rows)
```

`analyze` on a foreign table is another callback. The wrapper fetched a sample from the far end, and now the local `pg_class` row carries the remote table's real size: 128 pages and 20000 rows for `orders`, 4 and 500 for `customers`. Those pages are not local pages; they are what the far end reported, stored locally so the planner can use them.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select attname, n_distinct, array_length(histogram_bounds, 1) as histogram_bounds from pg_stats where schemaname = 'public' and tablename = 'orders' order by attname"
 attname  | n_distinct | histogram_bounds 
----------+------------+------------------
 amount   |        977 |              101
 customer |        500 |              101
 id       |         -1 |              101
 placed   |        365 |              101
(4 rows)
```

Real statistics, computed from the sampled rows and stored in the local catalogue exactly as for an ordinary table: a distinct count per column, a hundred and one histogram boundaries each, and `-1` for `id` meaning every value is distinct.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "analyze verbose orders" 2>&1 | grep "rows in sample"
INFO:  "orders": table contains 20000 rows, 20000 rows in sample
```

How the sample was taken, and the honest answer for a table of this size: twenty thousand rows in the sample out of twenty thousand rows in the table. `postgres_fdw` fetched the whole table and sampled locally, which is the default (`analyze_sampling` defaults to `auto`); the server option can be set to `system` or `bernoulli` to make the far end use `TABLESAMPLE` from the last lesson, or to `random` or `off`.

So analyzing a large foreign table can be expensive, and the option exists because of that.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain select * from orders where customer = 3"
                           QUERY PLAN                           
----------------------------------------------------------------
 Foreign Scan on orders  (cost=100.00..486.40 rows=40 width=18)
(1 row)
```

The same statement, the same plan shape, different numbers: `rows=40` now, and a total cost of 486.40 instead of 131.37. Forty is twenty thousand divided by five hundred distinct customers, which is the estimate an ordinary table would get, from statistics an ordinary `analyze` collected.

The startup cost is still 100.00. That part is not an estimate about your data, it is what the wrapper charges for talking to another server at all, and it is why a foreign scan loses to a local scan on small tables and wins on large ones.

## A join pushed down whole

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select o.id, c.name from orders o join customers c on c.id = o.customer where o.id < 10"
                                                                 QUERY PLAN                                                                 
--------------------------------------------------------------------------------------------------------------------------------------------
 Foreign Scan
   Output: o.id, c.name
   Relations: (public.orders o) INNER JOIN (public.customers c)
   Remote SQL: SELECT r1.id, r2.name FROM (remote.orders r1 INNER JOIN remote.customers r2 ON (((r1.customer = r2.id)) AND ((r1.id < 10))))
(4 rows)
```

The same join as before, with statistics, and now the whole thing went.

`Relations: (public.orders o) INNER JOIN (public.customers c)` names what was pushed, and the remote SQL shows the wrapper's own deparsing of a join: aliases `r1` and `r2` it invented, the join condition and the `where` clause both inside the `ON`, which is legal for an inner join and is how the wrapper writes it.

Nine rows cross the wire instead of twenty thousand and five hundred.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -tAc "select count(*) as rows_the_join_returns from orders o join customers c on c.id = o.customer where o.id < 10"
9
```

Nine, which is what the plan produced and what the statistics made possible.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select count(*), c.name from orders o join customers c on c.id = o.customer group by c.name order by 1 desc, 2 limit 3"
                                                   QUERY PLAN                                                   
----------------------------------------------------------------------------------------------------------------
 Limit
   Output: (count(*)), c.name
   ->  Sort
         Output: (count(*)), c.name
         Sort Key: (count(*)) DESC, c.name
         ->  HashAggregate
               Output: count(*), c.name
               Group Key: c.name
               ->  Hash Join
                     Output: c.name
                     Hash Cond: (o.customer = c.id)
                     ->  Foreign Scan on public.orders o
                           Output: o.id, o.customer, o.amount, o.placed
                           Remote SQL: SELECT customer FROM remote.orders
                     ->  Hash
                           Output: c.name, c.id
                           ->  Foreign Scan on public.customers c
                                 Output: c.name, c.id
                                 Remote SQL: SELECT id, name FROM remote.customers ORDER BY name ASC NULLS LAST
(19 rows)
```

An aggregate over that join, and it is back to local work: a `Hash Join` over two foreign scans, a local `HashAggregate`, a local `Sort` and a local `Limit`. The join could be pushed and the aggregate could be pushed, and neither was.

The reason is the one thing `postgres_fdw` will not guess about. To cost an aggregate over a pushed-down join it needs to know what the remote server thinks that join costs, and by default it does not ask: `use_remote_estimate` is off, so the wrapper uses local statistics for scans and simply declines to build the fancier paths.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "alter server loopback options (add use_remote_estimate 'true')" -c "select srvoptions from pg_foreign_server where srvname = 'loopback'"
ALTER SERVER
                                   srvoptions                                    
---------------------------------------------------------------------------------
 {host=/home/learner/lab/fdw,port=5621,dbname=postgres,use_remote_estimate=true}
(1 row)
```

One server option, and `srvoptions` now carries it.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select count(*), c.name from orders o join customers c on c.id = o.customer group by c.name order by 1 desc, 2 limit 3"
                                                                                                    QUERY PLAN                                                                                                    
------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
 Foreign Scan
   Output: (count(*)), c.name
   Relations: Aggregate on ((public.orders o) INNER JOIN (public.customers c))
   Remote SQL: SELECT count(*), r2.name FROM (remote.orders r1 INNER JOIN remote.customers r2 ON (((r1.customer = r2.id)))) GROUP BY 2 ORDER BY count(*) DESC NULLS FIRST, r2.name ASC NULLS LAST LIMIT 3::bigint
(4 rows)
```

The same statement, and everything went: `Relations: Aggregate on ((public.orders o) INNER JOIN (public.customers c))`, with the join, the grouping, both ordering keys and the limit in one remote statement.

What changed is that the planner now asks. With `use_remote_estimate` on, `postgres_fdw` sends `EXPLAIN` to the far end for the paths it is considering and uses the costs that come back. That is a round trip per path at plan time, which is why it is off by default, and it is the right setting when the far end is a real database with statistics of its own.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select count(*) from orders o left join customers c on c.id = o.customer"
                                                    QUERY PLAN                                                    
------------------------------------------------------------------------------------------------------------------
 Foreign Scan
   Output: (count(*))
   Relations: Aggregate on ((public.orders o) LEFT JOIN (public.customers c))
   Remote SQL: SELECT count(*) FROM (remote.orders r1 LEFT JOIN remote.customers r2 ON (((r2.id = r1.customer))))
(4 rows)
```

A left join, also pushed, and the deparsed `ON` has flipped to `r2.id = r1.customer` because an outer join cannot move its condition into a `where`. A wrapper that handles outer joins has to get this right: the side that may produce nulls determines where the condition can go.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "create table local_tags (customer int, tag text)" -c "insert into local_tags select i, 'tag ' || i from generate_series(0, 20) as i" -c "analyze local_tags" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select o.id, t.tag from orders o join local_tags t on t.customer = o.customer where o.id < 10"
                                                  QUERY PLAN                                                   
---------------------------------------------------------------------------------------------------------------
 Merge Join
   Output: o.id, t.tag
   Merge Cond: (o.customer = t.customer)
   ->  Foreign Scan on public.orders o
         Output: o.id, o.customer, o.amount, o.placed
         Remote SQL: SELECT id, customer FROM remote.orders WHERE ((id < 10)) ORDER BY customer ASC NULLS LAST
   ->  Sort
         Output: t.tag, t.customer
         Sort Key: t.customer
         ->  Seq Scan on public.local_tags t
               Output: t.tag, t.customer
(11 rows)
```

One local table in the join and the pushdown stops at the obvious place. `local_tags` is an ordinary heap table, so there is a `Seq Scan` on it, a local `Merge Join`, and the foreign side was asked for its rows *in order*: `ORDER BY customer ASC NULLS LAST` on the remote SQL.

That ordering is the wrapper and the planner cooperating. The planner wanted sorted input for the merge join; the wrapper had said it can produce a sorted path; so instead of sorting locally the far end sorts. Two relations on two servers cannot be joined by either one, and this is what the interface does with that: push down as much of each side as possible, including its ordering, and do the join in the middle.

## One connection per server per session

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select count(*) from orders" -c "select server_name, user_name, valid, used_in_xact, closed from postgres_fdw_get_connections()"
 count 
-------
 20000
(1 row)

 server_name | user_name | valid | used_in_xact | closed 
-------------+-----------+-------+--------------+--------
 loopback    | learner   | t     | f            | 
(1 row)
```

Twenty thousand, and then the connection that fetched it. `postgres_fdw_get_connections()` is a function the extension ships, and it reports the connection cache of this backend: one entry, for server `loopback` as remote user `learner`, `valid` true, and `used_in_xact` false because the query finished and its transaction ended.

A connection is cached per server per user mapping per local session, and it outlives the statement that opened it. That is a design decision with consequences: a connection is a remote backend sitting idle, and a thousand local sessions touching a foreign table mean a thousand remote backends.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "begin" -c "select count(*) from orders" -c "select server_name, valid, used_in_xact from postgres_fdw_get_connections()" -c "commit"
BEGIN
 count 
-------
 20000
(1 row)

 server_name | valid | used_in_xact 
-------------+-------+--------------
 loopback    | t     | t
(1 row)

COMMIT
```

Inside an explicit transaction, `used_in_xact` is true. The wrapper opened a remote transaction to match the local one, and it will commit or roll it back when the local transaction ends. There is no two-phase commit here by default: a local commit sends a remote commit, and a failure between the two is a failure you have to reason about.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select count(*) from orders" -c "select postgres_fdw_disconnect_all()" -c "select count(*) as connections_left from postgres_fdw_get_connections()"
 count 
-------
 20000
(1 row)

 postgres_fdw_disconnect_all 
-----------------------------
 t
(1 row)

 connections_left 
------------------
                0
(1 row)
```

`postgres_fdw_disconnect_all()` drops every cached connection in this session, returns true if it dropped any, and the cache is then empty. The next statement will reconnect.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select proname, pg_get_function_arguments(oid) as arguments from pg_proc where proname like 'postgres_fdw_%' order by proname"
           proname            |                                                                                  arguments                                                                                  
------------------------------+-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------
 postgres_fdw_disconnect      | text
 postgres_fdw_disconnect_all  | 
 postgres_fdw_get_connections | check_conn boolean DEFAULT false, OUT server_name text, OUT user_name text, OUT valid boolean, OUT used_in_xact boolean, OUT closed boolean, OUT remote_backend_pid integer
 postgres_fdw_handler         | 
 postgres_fdw_validator       | text[], oid
(5 rows)
```

The five functions the extension ships, which is the whole of its SQL surface. Three are for connection management, one is the handler, one is the validator. Everything else `postgres_fdw` does, it does through callbacks that nothing in SQL can call.

## Writes

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) insert into orders values (100001, 1, 1.50, date '2026-06-01')"
                                          QUERY PLAN                                           
-----------------------------------------------------------------------------------------------
 Insert on public.orders
   Remote SQL: INSERT INTO remote.orders(id, customer, amount, placed) VALUES ($1, $2, $3, $4)
   Batch Size: 1
   ->  Result
         Output: 100001, 1, 1.50::numeric(10,2), '2026-06-01'::date
(5 rows)
```

An `Insert` node over a `Result`, and two new lines. The remote SQL is a parameterised `INSERT`, with `$1` to `$4` for the four columns, which the wrapper will execute once per row with the values bound.

`Batch Size: 1` is the number of rows per round trip.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "insert into orders values (100001, 1, 1.50, date '2026-06-01')" -c "select id, amount from remote.orders where id = 100001"
INSERT 0 1
   id   | amount 
--------+--------
 100001 |   1.50
(1 row)
```

The insert for real, and the row is there in the `remote` schema, which is the proof that the wrapper wrote through to the other end rather than storing anything locally.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) insert into orders values (100002, 1, 1.50, date '2026-06-01') returning id"
                                                 QUERY PLAN                                                 
------------------------------------------------------------------------------------------------------------
 Insert on public.orders
   Output: orders.id
   Remote SQL: INSERT INTO remote.orders(id, customer, amount, placed) VALUES ($1, $2, $3, $4) RETURNING id
   Batch Size: 1
   ->  Result
         Output: 100002, 1, 1.50::numeric(10,2), '2026-06-01'::date
(6 rows)
```

`returning id` appended to the remote statement. The wrapper has to ask the far end for the row it just wrote, because the values a remote default or trigger produced are not knowable from here.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "alter server loopback options (add batch_size '100')" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) insert into orders select i, 1, 1.50, date '2026-06-01' from generate_series(100002, 100010) as i" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "alter server loopback options (drop batch_size)"
                                          QUERY PLAN                                           
-----------------------------------------------------------------------------------------------
 Insert on public.orders
   Remote SQL: INSERT INTO remote.orders(id, customer, amount, placed) VALUES ($1, $2, $3, $4)
   Batch Size: 100
   ->  Function Scan on pg_catalog.generate_series i
         Output: i.i, 1, 1.50::numeric(10,2), '2026-06-01'::date
         Function Call: generate_series(100002, 100010)
(6 rows)
```

`Batch Size: 100`, after one server option. The wrapper now builds a multi-row `INSERT` and sends up to a hundred rows per round trip, which is the difference between one network round trip and a hundred for a bulk load. The option exists on the server and on the foreign table, and a `returning` clause or a row trigger turns it back off, because both need to know which row is which.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) update orders set amount = 2.50 where id = 100001"
                                           QUERY PLAN                                            
-------------------------------------------------------------------------------------------------
 Update on public.orders
   ->  Foreign Update on public.orders
         Remote SQL: UPDATE remote.orders SET amount = 2.50::numeric(10,2) WHERE ((id = 100001))
(3 rows)
```

An `Update on public.orders` with a `Foreign Update on public.orders` under it, and that inner node is the thing to recognise. It is called a *direct modify*: the wrapper worked out that the whole update can be one remote statement, so there is no scan at all, local or remote. `UPDATE remote.orders SET amount = 2.50 WHERE ((id = 100001))` goes over once and the far end does everything.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "update orders set amount = 2.50 where id = 100001" -c "delete from orders where id = 100001"
UPDATE 1
DELETE 1
```

Both run for real.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) update orders set amount = amount + 1 where amount::text like '9%'"
                                         QUERY PLAN                                          
---------------------------------------------------------------------------------------------
 Update on public.orders
   Remote SQL: UPDATE remote.orders SET amount = $2 WHERE ctid = $1
   ->  Foreign Scan on public.orders
         Output: (amount + '1'::numeric), ctid, orders.*
         Filter: ((orders.amount)::text ~~ '9%'::text)
         Remote SQL: SELECT id, customer, amount, placed, ctid FROM remote.orders FOR UPDATE
(6 rows)
```

The same update with a condition the wrapper cannot send, and the shape is completely different. There is no `Foreign Update` node: instead the top node's remote SQL is `UPDATE remote.orders SET amount = $2 WHERE ctid = $1`, and under it a `Foreign Scan` selects every column *plus* `ctid` and ends with `FOR UPDATE`.

That is the general path, and it is two statements per row. The scan fetches candidate rows with their remote `ctid` and locks them; the local `Filter` throws away the ones the wrapper could not filter remotely; and each survivor is updated by its `ctid`. A wrapper whose rows have no stable address cannot do this at all, which is why the interface has a callback for "give me a row identifier" and why `postgres_fdw` uses the remote heap's own tid.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) delete from orders where id = 100001"
                             QUERY PLAN                              
---------------------------------------------------------------------
 Delete on public.orders
   ->  Foreign Delete on public.orders
         Remote SQL: DELETE FROM remote.orders WHERE ((id = 100001))
(3 rows)
```

A delete by key is a direct modify too, `Foreign Delete`, one statement.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -tAc "select count(*) as rows_in_the_remote_table from remote.orders"
20000
```

Twenty thousand, which is where the table started: the inserts and deletes above balanced out, so every number later in the lesson still matches.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select id from orders where id = 1 for update" -c "explain (verbose, costs off) select id from orders where id = 1 for share"
                                            QUERY PLAN                                            
--------------------------------------------------------------------------------------------------
 Foreign Scan on public.orders
   Output: id, orders.*
   Remote SQL: SELECT id, customer, amount, placed FROM remote.orders WHERE ((id = 1)) FOR UPDATE
(3 rows)

                                           QUERY PLAN                                            
-------------------------------------------------------------------------------------------------
 Foreign Scan on public.orders
   Output: id, orders.*
   Remote SQL: SELECT id, customer, amount, placed FROM remote.orders WHERE ((id = 1)) FOR SHARE
(3 rows)
```

`for update` and `for share` deparse to `FOR UPDATE` and `FOR SHARE` on the remote statement. A row lock is not something this end can take on a row that lives over there, so the wrapper passes the request along, and the remote transaction the wrapper opened is what holds it.

## What a wrapper is told it may not do

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "alter server loopback options (add updatable 'false')" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "insert into orders values (100001, 1, 1.50, date '2026-06-01')" 2>&1 | head -1; psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "alter server loopback options (drop updatable)"
ERROR:  foreign table "orders" does not allow inserts
```

`updatable 'false'` on the server, and the error names the table, not the server. That option is not a capability the wrapper discovered; it is a declaration you made, and the server believes it. The callback behind it is the one the planner asks before building any modify path at all, and `postgres_fdw` answers it from the option.

It is a safety switch for a server you have read-only credentials on, and it is also honest: the wrapper has no way to find out whether your remote user may write, short of trying.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "create table remote.trunc_me (id int)" -c "insert into remote.trunc_me select i from generate_series(1, 10) as i" -c "create foreign table trunc_me (id int) server loopback options (schema_name 'remote', table_name 'trunc_me')" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "alter foreign table trunc_me options (add truncatable 'false')" -c "truncate trunc_me" 2>&1 | head -2
ALTER FOREIGN TABLE
ERROR:  foreign table "trunc_me" does not allow truncates
```

The same shape one level down, on a foreign table and for truncates. `truncatable` is its own option because `truncate` is its own callback: a wrapper can perfectly well support writes and not support emptying a table in one statement.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "alter foreign table trunc_me options (drop truncatable)" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "truncate trunc_me" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -tAc "select count(*) as rows_in_the_remote_table_now from remote.trunc_me"
TRUNCATE TABLE
0
```

With the option dropped, `truncate` goes through and the remote table is empty. So the refusal above was the option talking, not a missing feature.

## The local definition is a promise

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "create foreign table ghost (id int) server loopback options (schema_name 'remote', table_name 'nosuchtable')" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select * from ghost" 2>&1 | head -3
CREATE FOREIGN TABLE
ERROR:  relation "remote.nosuchtable" does not exist
CONTEXT:  remote SQL command: EXPLAIN SELECT id FROM remote.nosuchtable
```

A foreign table pointing at a remote table that does not exist, and `create foreign table` *succeeded*. Nothing checked.

The failure comes at query time, and read the two lines: the error is the remote server's own `relation "remote.nosuchtable" does not exist`, and the `CONTEXT:` line says which remote command produced it, `EXPLAIN SELECT id FROM remote.nosuchtable`. That is `postgres_fdw` planning the scan: with `use_remote_estimate` on it explains the statement at the far end before running it, and the context line is the wrapper telling you exactly what it sent.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "create foreign table wrongtype (id int, customer text) server loopback options (schema_name 'remote', table_name 'orders')" -c "select customer, customer || ' as text' as proof from wrongtype where id = 1"
CREATE FOREIGN TABLE
 customer |   proof   
----------+-----------
 1        | 1 as text
(1 row)
```

The same looseness about types. `customer` is declared `text` locally over a remote `int`, and it works: the value comes back as `1` and concatenating a string to it succeeds. The wire format did the conversion, because a foreign table's column types describe how *this* server should interpret what arrives, and `int` arrives as text that `text` accepts.

That is a sharp edge rather than a feature. A declaration that happens to be convertible works silently and a condition on it may push down with the wrong semantics, which is why `import foreign schema` exists: let the wrapper write the definition rather than writing it yourself.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "create foreign table renamed (order_id int options (column_name 'id'), who int options (column_name 'customer')) server loopback options (schema_name 'remote', table_name 'orders')" -c "explain (verbose, costs off) select order_id, who from renamed where order_id = 7"
CREATE FOREIGN TABLE
                              QUERY PLAN                               
-----------------------------------------------------------------------
 Foreign Scan on public.renamed
   Output: order_id, who
   Remote SQL: SELECT id, customer FROM remote.orders WHERE ((id = 7))
(3 rows)
```

Local column names that are not the remote ones. `order_id` carries `column_name 'id'` and `who` carries `column_name 'customer'`, and the remote SQL proves the mapping is applied where it matters: the condition on `order_id` was deparsed as `id = 7`.

Column options are the fourth place in the catalogue a wrapper keeps options, after the wrapper, the server and the table.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select attname, attfdwoptions from pg_attribute where attrelid = 'public.renamed'::regclass and attnum > 0 order by attnum"
 attname  |     attfdwoptions      
----------+------------------------
 order_id | {column_name=id}
 who      | {column_name=customer}
(2 rows)
```

And there they are, in `pg_attribute.attfdwoptions`, one array per column.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "create server bad foreign data wrapper postgres_fdw options (nosuch 'x')" 2>&1 | head -1; psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "create server bad foreign data wrapper postgres_fdw options (host 'x', table_name 'y')" 2>&1 | head -1; psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "create foreign table ft2 (id int) server loopback options (nosuch 'x')" 2>&1 | head -1
ERROR:  invalid option "nosuch"
ERROR:  invalid option "table_name"
ERROR:  invalid option "nosuch"
```

Three refusals from the validator, and what they tell you is where the option namespace is. `nosuch` is not a `postgres_fdw` server option. `table_name` *is* a `postgres_fdw` option, but for a foreign table, not a server, so the same word is invalid in the wrong place. And `nosuch` on a foreign table is refused by the same function in its other mode.

One validator checks all four kinds of options, and it is told which kind it is validating. That is the second half of the interface: the handler answers queries, the validator answers DDL, and a wrapper with a validator and no handler can still police its options.

## Importing a schema, and what depends on what

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "import foreign schema remote except (orders) from server loopback into public" 2>&1 | head -2
ERROR:  relation "customers" already exists
CONTEXT:  importing foreign table "customers"
```

`import foreign schema ... except (orders)` would have imported `customers`, which already exists, and the statement fails on the collision with a `CONTEXT:` line naming the table it was importing when it failed. The import is one statement and one transaction, so nothing was created.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "create schema mirror" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "import foreign schema remote from server loopback into mirror" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select ftrelid::regclass as foreign_table, ftoptions from pg_foreign_table t join pg_class c on c.oid = t.ftrelid where c.relnamespace = 'mirror'::regnamespace order by 1"
IMPORT FOREIGN SCHEMA
  foreign_table   |                 ftoptions                 
------------------+-------------------------------------------
 mirror.customers | {schema_name=remote,table_name=customers}
 mirror.orders    | {schema_name=remote,table_name=orders}
 mirror.trunc_me  | {schema_name=remote,table_name=trunc_me}
(3 rows)
```

The same import into an empty schema, and three foreign tables arrive, including the `trunc_me` from the truncate section. `import foreign schema` asks the far end for every table in the named schema, so it finds whatever is there now.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "drop server loopback" 2>&1 | head -5
ERROR:  cannot drop server loopback because other objects depend on it
DETAIL:  user mapping for learner on server loopback depends on server loopback
foreign table customers depends on server loopback
foreign table orders depends on server loopback
foreign table trunc_me depends on server loopback
```

What depends on a server, listed by the dependency machinery: the user mapping and all three foreign tables. The same thing the table access method lesson showed for a method a table was created with, for the same reason: dropping the server would leave objects pointing at options that no longer exist, so the catalogue records the dependency and refuses.

## A wrapper over a file

```console runnable
$ printf '%s\n' "id,label" "1,one" "2,two" "3,three" > /home/learner/lab/fdw/rows.csv && cat /home/learner/lab/fdw/rows.csv
id,label
1,one
2,two
3,three
```

Four lines of CSV on the server's own disk.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "create server csvsrv foreign data wrapper file_fdw" -c "create foreign table rows_csv (id int, label text) server csvsrv options (filename '/home/learner/lab/fdw/rows.csv', format 'csv', header 'true')" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select * from rows_csv"
 id | label 
----+-------
  1 | one
  2 | two
  3 | three
(3 rows)
```

A server with no options at all, a foreign table with three, and the rows come back. `file_fdw`'s options are `filename`, `format` and `header`, which are the `copy` options, because that is what the wrapper is: `copy from` behind the foreign table interface.

The server has no options because there is nothing to connect to. A wrapper decides what a server means for it, and for this one a server is just a thing to hang foreign tables on.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (analyze, verbose, costs off, timing off, buffers off, summary off) select label from rows_csv where id = 2"
                         QUERY PLAN                         
------------------------------------------------------------
 Foreign Scan on public.rows_csv (actual rows=1.00 loops=1)
   Output: label
   Filter: (rows_csv.id = 2)
   Rows Removed by Filter: 2
   Foreign File: /home/learner/lab/fdw/rows.csv
(5 rows)
```

The plan is the opposite of every `postgres_fdw` plan in this lesson. There is no `Remote SQL` line, because there is no remote SQL: a CSV file cannot evaluate anything. The condition `id = 2` is a local `Filter`, `Rows Removed by Filter: 2` counts the rows it threw away, and `Foreign File:` names what was read.

That is the same interface answering with much less. `file_fdw` implements the scan callbacks and the cost estimate and nothing else, and the planner does not mind: it asked what the wrapper could take, got "nothing", and put the conditions above the node.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "insert into rows_csv values (4, 'four')" 2>&1 | head -1
ERROR:  cannot insert into foreign table "rows_csv"
```

And no writes: `cannot insert into foreign table "rows_csv"`. This wrapper does not implement the modify callbacks at all, so the error comes from the server finding no modify support rather than from an option.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select s.srvname, f.fdwname, s.srvoptions from pg_foreign_server s join pg_foreign_data_wrapper f on f.oid = s.srvfdw order by 1"
 srvname  |   fdwname    |                                   srvoptions                                    
----------+--------------+---------------------------------------------------------------------------------
 csvsrv   | file_fdw     | 
 loopback | postgres_fdw | {host=/home/learner/lab/fdw,port=5621,dbname=postgres,use_remote_estimate=true}
(2 rows)
```

Two servers now, on two different wrappers, and the options column shows how different they are: one has a host, a port, a database and an estimate setting, the other has nothing. Both are `pg_foreign_server` rows and the shape of the catalogue does not change.

## A wrapper of your own

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "create foreign data wrapper mywrapper handler postgres_fdw_handler validator postgres_fdw_validator" -c "select fdwname, fdwhandler::regproc as handler, fdwvalidator::regproc as validator from pg_foreign_data_wrapper order by fdwname"
CREATE FOREIGN DATA WRAPPER
   fdwname    |       handler        |       validator        
--------------+----------------------+------------------------
 dblink_fdw   | -                    | dblink_fdw_validator
 file_fdw     | file_fdw_handler     | file_fdw_validator
 mywrapper    | postgres_fdw_handler | postgres_fdw_validator
 postgres_fdw | postgres_fdw_handler | postgres_fdw_validator
(4 rows)
```

A fourth wrapper, created in one statement, naming `postgres_fdw`'s handler and validator as its own. This is the same trick as registering a second name for the heap access method in the first lesson of this module: a handler has to be a C function, so you cannot write a new one in SQL, but the catalogue is perfectly happy to let you point a new name at an existing one.

`mywrapper` is now a complete wrapper. A server created on it would behave exactly like `loopback`.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "create foreign data wrapper wrong handler now" 2>&1 | head -1; psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "create foreign data wrapper wrong validator now" 2>&1 | head -1
ERROR:  function now must return type fdw_handler
ERROR:  function now(text[], oid) does not exist
```

Two refusals, and they are different in kind. `handler now` is refused by return type, `function now must return type fdw_handler`, which is the catalogue checking the declaration. `validator now` is refused by *signature*: a validator must take `text[]` and `oid`, so the server looked for `now(text[], oid)`, did not find it, and said so.

So the handler is checked by what it returns and the validator by what it takes.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "create foreign data wrapper nohandler" -c "select fdwname, fdwhandler, fdwvalidator from pg_foreign_data_wrapper where fdwname in ('nohandler', 'dblink_fdw') order by fdwname"
CREATE FOREIGN DATA WRAPPER
  fdwname   | fdwhandler | fdwvalidator 
------------+------------+--------------
 dblink_fdw |          0 |        16440
 nohandler  |          0 |            0
(2 rows)
```

A wrapper with neither, which is legal: both columns are zero, exactly like the `dblink_fdw` row this lesson started with.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -q -c "create server s3 foreign data wrapper nohandler" -c "create foreign table ft3 (id int) server s3" && psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select * from ft3" 2>&1 | head -1
ERROR:  foreign-data wrapper "nohandler" has no handler
```

And the error you get for scanning through it: `foreign-data wrapper "nohandler" has no handler`. The server and the foreign table were created without complaint, because nothing needs a handler until a query does.

That is what `dblink_fdw` is, and now you can read that dash in the first reading as a design rather than an omission.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "drop foreign data wrapper mywrapper" -c "drop foreign data wrapper nohandler cascade" 2>&1 | head -5
DROP FOREIGN DATA WRAPPER
NOTICE:  drop cascades to 2 other objects
DETAIL:  drop cascades to server s3
drop cascades to foreign table ft3
DROP FOREIGN DATA WRAPPER
```

Both wrappers dropped, with `cascade` taking the server and the foreign table that depended on the handlerless one. Dependencies run wrapper to server to foreign table, so dropping a wrapper is as disruptive as it sounds.

## dblink: a function, not a table

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "select * from dblink('host=/home/learner/lab/fdw port=5621 dbname=postgres user=learner', 'select id, amount from remote.orders where id = 42') as t(id int, amount numeric)"
 id | amount 
----+--------
 42 |  42.50
(1 row)
```

The same row, `42` and `42.50`, fetched by the thing `postgres_fdw` replaced.

Everything about this call is different. The connection string is an argument, not a server. The SQL is a string you wrote, not SQL the wrapper deparsed from your query. And the column list is an argument too, in the `as t(...)` clause, because a function has no way to know the shape of what the remote query will return.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -c "explain (verbose, costs off) select * from dblink('host=/home/learner/lab/fdw port=5621 dbname=postgres user=learner', 'select id from remote.orders where id = 42') as t(id int)"
                                                                       QUERY PLAN                                                                       
--------------------------------------------------------------------------------------------------------------------------------------------------------
 Function Scan on public.dblink t
   Output: id
   Function Call: dblink('host=/home/learner/lab/fdw port=5621 dbname=postgres user=learner'::text, 'select id from remote.orders where id = 42'::text)
(3 rows)
```

The plan says what it is: `Function Scan on public.dblink`, with the whole call in `Function Call:`. There is no `Foreign Scan`, no `Remote SQL` line, no pushdown to decide about, and no statistics, because this is a set-returning function and the planner's only estimate for one is the function's declared row count.

```console runnable
$ psql -w -X -h /home/learner/lab/fdw -p 5621 -d postgres -tAc "select count(*) as dblink_functions from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'dblink'"
41
```

Forty one functions, which is the other half of why `dblink` still exists. It is not one call: it is explicit connect and disconnect, a cursor interface, asynchronous queries you send and collect later, and helpers that build `insert` and `update` statements. A wrapper gives you a table; `dblink` gives you a remote session you drive by hand. When you need to run a remote statement whose text you are generating, or to hold a remote cursor open across several local statements, this is the tool with those handles.

## MySQL: FEDERATED is compiled in and switched off

```console runnable
$ mysql learner -e "select engine, support, transactions, comment from information_schema.engines where engine in ('FEDERATED', 'InnoDB') order by engine"
engine	support	transactions	comment
FEDERATED	NO	NULL	Federated MySQL storage engine
InnoDB	DEFAULT	YES	Supports transactions, row-level locking, and foreign keys
```

The engine census, and `FEDERATED` is the other engine's answer to this whole lesson: not a wrapper interface, but a *storage engine* whose tables live on another server of the same kind.

`support` is `NO`. The engine is in the build and it is not available.

```console runnable
$ mysql learner -e "select plugin_name, plugin_status, plugin_type from information_schema.plugins where plugin_name in ('FEDERATED', 'ndbcluster') order by 1"
plugin_name	plugin_status	plugin_type
FEDERATED	DISABLED	STORAGE ENGINE
ndbcluster	DISABLED	STORAGE ENGINE
```

The plugin view says why in one word: `plugin_status` is `DISABLED`. It is a storage engine plugin, present and switched off, exactly like `ndbcluster` beside it, and turning it on means a server option and a restart.

That is the first structural difference. Here a wrapper is an extension you install in a database with one statement; there a federated table needs an engine enabled in the server.

```console runnable
$ mysql learner -e "create table fed (id int) engine=federated connection='mysql://learner@127.0.0.1:3306/learner/orders'" 2>&1 | head -1
ERROR 1286 (42000) at line 1: Unknown storage engine 'federated'
```

`ERROR 1286 (42000): Unknown storage engine 'federated'`. A disabled engine is simply not a name the parser can use, and there is no plan to look at and no remote SQL to read, because the table could not be created at all.

```console runnable
$ mysql learner -e "create server fedsrv foreign data wrapper mysql options (host '127.0.0.1', database 'learner', user 'learner', port 3306)" && mysql learner -e "select Server_name, Host, Db, Username, Port, Wrapper from mysql.servers"
Server_name	Host	Db	Username	Port	Wrapper
fedsrv	127.0.0.1	learner	learner	3306	mysql
```

And now the half that does work. `CREATE SERVER` is in that engine's grammar, it accepts a wrapper name, and the row lands in a real catalogue table, `mysql.servers`, with columns for host, database, user, port, socket, wrapper and owner.

A server there is a fixed set of columns rather than an open list of options, which is the second structural difference: a wrapper here decides what its options are and validates them itself, so `postgres_fdw` has `fetch_size` and `file_fdw` has `filename` and neither word means anything to the other.

```console runnable
$ mysql learner -e "create server anything foreign data wrapper nosuchwrapper options (host 'x')" && mysql learner -N -e "select Server_name, Wrapper from mysql.servers order by Server_name"
anything	nosuchwrapper
fedsrv	mysql
```

The third difference, and the sharpest. A server was created on wrapper `nosuchwrapper`, which does not exist, and the statement succeeded. There is no catalogue of wrappers to check against and no validator to call, so the wrapper name is just a string in a column. Here, `create server` on a wrapper that does not exist is a missing object, and the options go through that wrapper's validator before anything is stored.

```console runnable
$ mysql learner -e "drop server fedsrv; drop server anything" && mysql learner -N -e "select count(*) as servers_left from mysql.servers; select count(*) as learner_tables_left from information_schema.tables where table_schema = 'learner'"
0
0
```

Both servers dropped, nothing left behind, and no tables left in the schema.

## SQLite: ATTACH instead of a wrapper

```console runnable
$ cd /home/learner/lab/fdw && rm -f one.db two.db && sqlite3 one.db "create table a (id integer primary key, v int); insert into a select value, value % 10 from generate_series(1, 100); select count(*) as rows_in_a from a" && sqlite3 two.db "create table b (id integer primary key, label text); insert into b select value, 'row ' || value from generate_series(1, 100); select count(*) as rows_in_b from b"
100
100
```

Two files, a hundred rows each.

```console runnable
$ cd /home/learner/lab/fdw && sqlite3 one.db "select count(*) from two.b" 2>&1 | head -1
Error: in prepare, no such table: two.b
```

One file is one database, and a table in another file is simply not a name: `no such table: two.b`. There is no wrapper interface here and nothing to install one into.

```console runnable
$ cd /home/learner/lab/fdw && sqlite3 one.db "attach '/home/learner/lab/fdw/two.db' as two; select seq, name, file from pragma_database_list"
0|main|/home/learner/lab/fdw/one.db
2|two|/home/learner/lab/fdw/two.db
```

`attach` is what that engine has instead, and `pragma_database_list` is the result: the database you opened is `main` with sequence 0, the attached one is `two` with sequence 2, and both rows name the file they came from.

An attachment is not a connection. It is the same process opening a second file, under a schema name you chose, for the life of this connection only. No server, no credentials, no catalogue row that survives.

```console runnable
$ cd /home/learner/lab/fdw && sqlite3 one.db "attach '/home/learner/lab/fdw/two.db' as two; select a.v, two.b.label from a join two.b on two.b.id = a.id where a.id = 7; select count(*) as joined_rows from a join two.b on two.b.id = a.id"
7|row 7
100
```

A cross-database join, and it works exactly like a join inside one file: the row for `id = 7`, and a hundred rows joined in all.

```console runnable
$ cd /home/learner/lab/fdw && sqlite3 one.db "attach '/home/learner/lab/fdw/two.db' as two; explain query plan select a.v, two.b.label from a join two.b on two.b.id = a.id"
QUERY PLAN
|--SCAN a
`--SEARCH two.b USING INTEGER PRIMARY KEY (rowid=?)
```

The plan, and the thing to notice is what is *not* in it. `SCAN a` then `SEARCH two.b USING INTEGER PRIMARY KEY (rowid=?)` is one ordinary nested loop using the second database's primary key. There is no node saying the data came from elsewhere, because as far as the query planner is concerned it did not: both files are open in this process, both their B-trees are reachable, and the schema name is a prefix.

That is the deepest difference of the three. A pushdown question cannot arise here, because there is no other end to push to.

```console runnable
$ cd /home/learner/lab/fdw && sqlite3 one.db "attach '/home/learner/lab/fdw/three.db' as three; select name from pragma_database_list order by name" && ls /home/learner/lab/fdw/three.db
main
three
/home/learner/lab/fdw/three.db
```

Attaching a file that does not exist creates it, which follows from the file being the database.

```console runnable
$ cd /home/learner/lab/fdw && sqlite3 one.db "select compile_options from pragma_compile_options where compile_options like 'MAX_ATTACHED%' or compile_options like '%VTAB%' order by 1"
ENABLE_DBPAGE_VTAB
ENABLE_DBSTAT_VTAB
ENABLE_STMTVTAB
MAX_ATTACHED=10
```

And the limit, which is the only thing resembling a server setting in this section: `MAX_ATTACHED=10`, a compile-time maximum on how many databases one connection may have open at once. The three virtual table options beside it are the real extension point in this engine, and the lesson on the table access method interface covered them: a virtual table module answers a scan with whatever it likes, which is as close as this engine comes to a foreign data wrapper.

## The three engines side by side

This server has a foreign data wrapper interface with four catalogue objects under it, and the wrapper is an extension installed per database: a wrapper row with a handler and a validator, a server with whatever options that wrapper's validator accepts, a user mapping per local role, and a foreign table with options of its own and options per column. The handler returns callbacks for planning, scanning, estimating cost, analyzing, importing a schema and modifying rows, and the wrapper decides how much of the query it takes, which the plan reports as a `Relations:` line and a `Remote SQL:` line. It took a condition, two conditions, an ordering, a limit, an aggregate, a whole inner join, a whole outer join and an aggregate over a join; it refused a cast whose collation it could not guarantee; it wrote one `UPDATE` when it could and one `UPDATE ... WHERE ctid = $1` per row when it could not; and a second wrapper over a CSV file answered the same interface with no pushdown at all.

MySQL has a storage engine, `FEDERATED`, compiled into the build and disabled, so a federated table cannot be created here at all; its `CREATE SERVER` works independently of that, storing a fixed set of columns in `mysql.servers` with no catalogue of wrappers behind it, which is why a server naming a wrapper that does not exist is accepted without complaint.

SQLite has `ATTACH`: one process opening a second file under a schema name, with cross-database joins planned as though everything were local, no server, no credentials, no options, and a compile-time limit of ten attachments. Its extension point for anything further is the virtual table module.

What is the same in all three is which half of the system is being extended. In none of them does the foreign thing decide the plan: it reports what it can do and what that would cost, and the planner above it decides what to ask for. That is why the same interface can be a wrapper that pushes a four-clause query across a network, a wrapper that pushes nothing and reads a file, and an engine with no interface at all.

## Clearing up

```console runnable
$ cd /home/learner/lab/fdw && rm -f one.db two.db three.db rows.csv && pg_ctl -D /home/learner/lab/fdw/pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf fdw && echo dropped && pgrep -c postgres
dropped
9
```

The lab cluster is gone and the nine processes left are the course cluster's.

```quiz
id: q-fdw-four-objects
question: A foreign table in this server needs four catalogue objects. What does the user mapping add that the server does not?
options:
  - text: Which remote credentials one local role uses on that server, one row per local role per server
    correct: true
    explain: That is the whole security model - two local roles can reach the same server as two different remote users, and a local role with no mapping cannot use it at all.
  - text: The host and port to connect to
    why: Those are the server's options; the mapping holds only the identity used on it.
  - text: The remote schema and table name to read
    why: Those are the foreign table's options.
  - text: Whether the foreign table may be written to
    why: That is the updatable option, on the server or the table, not on the mapping.
```
```quiz
id: q-fdw-remote-sql-line
question: A plan reads `Foreign Scan on public.orders` and a Remote SQL line holding `SELECT id, amount FROM remote.orders WHERE ((id = 42))`. Who decided that the condition would be sent?
options:
  - text: The wrapper, through a callback that splits the conditions into the ones it will send and the ones it hands back
    correct: true
    explain: The planner then puts whatever came back above the node as a Filter - it never decides what the far end can evaluate.
  - text: The planner, which sends every condition it can write as SQL
    why: The planner does not know what the far end supports; it asks the wrapper.
  - text: The remote server, which rewrote the statement on arrival
    why: The statement arrived in that form; the deparsing happened locally.
  - text: The validator, when the foreign table was created
    why: The validator only checks options at DDL time.
```
```quiz
id: q-fdw-filter-stayed-local
question: The condition `where amount::text like '9%'` left a local Filter and the remote SQL selected `amount` although the query never outputs it. Why was the column added?
options:
  - text: The local filter needs the value, so the wrapper fetched the inputs of the expression it could not send
    correct: true
    explain: A condition the wrapper will not send is applied locally, and the price is that every row crossed the wire.
  - text: postgres_fdw always selects every column of the foreign table
    why: It selects only the columns the query needs, which is why earlier plans fetched two columns out of four.
  - text: The cast forced a full column fetch for type resolution
    why: The cast is evaluated locally on each row; it does not require the whole column.
  - text: Statistics on amount were being collected at the same time
    why: Analyze is a separate operation and does not add columns to a scan.
```
```quiz
id: q-fdw-startup-cost
question: Both `explain` outputs for the same statement began at `cost=100.00`. What is that hundred?
options:
  - text: A flat startup cost postgres_fdw charges for establishing and using a connection, independent of your data
    correct: true
    explain: It is why a foreign scan loses to a local scan on small tables and wins on large ones.
  - text: The estimated number of rows before analyze ran
    why: The row estimate was printed separately, as rows=8 and then rows=40.
  - text: The number of pages the far end reported
    why: The far end reported 128 pages, and only after analyze.
  - text: A penalty the planner applies to any disabled path
    why: No path was disabled; a disabled path is reported on its own line.
```
```quiz
id: q-fdw-join-needed-analyze
question: With no statistics the join was a local Merge Join over two foreign scans. Analyze made the same statement push the whole join down. What had stopped it?
options:
  - text: Cost - a pushed-down join is a path like any other, and with default row guesses the planner costed the local join as cheaper
    correct: true
    explain: The wrapper was willing the whole time; a plain inner join on an equality is something postgres_fdw can certainly deparse.
  - text: The wrapper cannot deparse a join until it has local statistics
    why: Deparsing does not depend on statistics; the plan it produced afterwards is the same SQL it could have written before.
  - text: Foreign tables cannot be joined remotely unless they were imported together
    why: Both were imported in the same statement, and the import has nothing to do with it.
  - text: use_remote_estimate had to be switched on first
    why: That option was still off when the join pushed down; it was needed only for the aggregate over the join.
```
```quiz
id: q-fdw-use-remote-estimate
question: The aggregate over the pushed-down join stayed local until `use_remote_estimate 'true'` was added. What does that option change?
options:
  - text: The wrapper sends EXPLAIN to the far end at plan time and uses the costs that come back
    correct: true
    explain: That is a round trip per path considered, which is why it is off by default and right when the far end is a real database with statistics of its own.
  - text: It allows aggregates to be deparsed, which is otherwise forbidden
    why: An aggregate over a single table pushed down with the option off.
  - text: It makes analyze fetch its sample from the far end
    why: Analyze already fetches from the far end; analyze_sampling is the option about how.
  - text: It replaces the local statistics with remote ones in pg_stats
    why: pg_stats is unchanged; the option affects costing at plan time only.
```
```quiz
id: q-fdw-ctid-update
question: One update produced a `Foreign Update` node and one produced `UPDATE remote.orders SET amount = $2 WHERE ctid = $1` over a scan ending in `FOR UPDATE`. What separates the two?
options:
  - text: Whether the whole update can be one remote statement - if a condition has to be applied locally, the wrapper fetches rows with their remote ctid and updates them one at a time
    correct: true
    explain: A wrapper whose rows have no stable address cannot do the second shape at all, which is why the interface has a callback for a row identifier.
  - text: Whether the target column is indexed at the far end
    why: Indexes affect how the far end runs the statement, not which shape the wrapper builds.
  - text: Whether batch_size is set on the server
    why: batch_size applies to inserts.
  - text: Whether the update was inside an explicit transaction
    why: Both ran the same way; the wrapper opens a remote transaction either way.
```
```quiz
id: q-fdw-no-handler
question: The wrapper `dblink_fdw` has a dash in the handler column and a validator. What follows from that?
options:
  - text: Nothing can scan through it, but its options are still checked - a scan gets "foreign-data wrapper has no handler"
    correct: true
    explain: The handler answers queries and the validator answers DDL, so a wrapper with only a validator can still police the options of a server created on it.
  - text: The extension is installed but its library failed to load
    why: The library loaded; the wrapper simply ships without a handler by design.
  - text: It falls back to postgres_fdw's handler at query time
    why: There is no fallback; the oid is zero and the query fails.
  - text: Foreign tables cannot be created on it
    why: The server and the foreign table were created without complaint; only the query failed.
```
```quiz
id: q-fdw-mysql-server
question: In the other server engine, `CREATE SERVER ... FOREIGN DATA WRAPPER nosuchwrapper` succeeded. Why can that not happen here?
options:
  - text: Here a wrapper is a catalogue row, so the name must resolve, and its validator then checks the options before anything is stored
    correct: true
    explain: There the wrapper name is a string in a column of mysql.servers, with no catalogue of wrappers behind it and no validator to call.
  - text: Here the statement would be a syntax error, because wrapper names are in the grammar
    why: The name is resolved as a catalogue object, which is why a new wrapper can be created at runtime.
  - text: There the engine validated it and found a built-in wrapper of that name
    why: No such wrapper exists; the value was simply stored.
  - text: Here CREATE SERVER requires a user mapping in the same statement
    why: The mapping is a separate statement, and a server without one is legal.
```

## What to remember

- A foreign data wrapper is an extension, not a built-in: a bare cluster has no `pg_foreign_data_wrapper` rows. This build ships `postgres_fdw`, `file_fdw` and `dblink`.
- A wrapper row has two function columns. `fdwhandler` returns the callbacks and answers queries; `fdwvalidator` checks options and answers DDL. Either may be zero - `dblink_fdw` has no handler at all, and a scan through a wrapper without one says `foreign-data wrapper "nohandler" has no handler`.
- The return type is the declaration, as with every other access method interface. Three functions return `fdw_handler` here and only two are handlers; the third, `fdw_handler_in`, is the type's own input function.
- Four catalogue objects sit under a foreign table. The wrapper, a server (`pg_foreign_server.srvoptions`), a user mapping per local role (`pg_user_mapping.umoptions`), and the foreign table (`pg_foreign_table.ftoptions`), plus per-column options in `pg_attribute.attfdwoptions`.
- A foreign table is `relkind` `f` with `relpages` 0, `reltuples` -1 and `relam` 0. No access method, because there are no local pages.
- A `Foreign Scan` plan carries a `Remote SQL:` line holding the SQL the wrapper deparsed from your query, and a `Relations:` line when more than the scan was pushed down. Deparsed SQL has doubled parentheses and explicit casts, so that precedence and types cannot shift at the far end.
- The wrapper, not the planner, decides which conditions go. Two conditions on indexed and unindexed columns both went; `amount::text like '9%'` stayed as a local `Filter:` because the cast's collation is indeterminate, and the remote SQL then fetched `amount` to filter on locally.
- An output expression stays local and its inputs are fetched. `amount * 2` appeared in `Output:` while the remote SQL selected a bare `amount`.
- `count(*)`, a `group by` with a `sum`, an `order by` and a `limit` all push down, the last two with `NULLS LAST`/`NULLS FIRST` spelled out. `distinct` does not - it leaves a local `Unique` over a remote `ORDER BY` the query never asked for.
- Before `analyze`, a foreign table's estimate is a guess - `cost=100.00..131.37 rows=8`. The 100.00 is a flat startup cost for using a connection. After `analyze` the same statement reads `cost=100.00..486.40 rows=40`, and 40 is 20000 rows over 500 distinct customers.
- `analyze` on a foreign table is a callback. It stored the far end's real 128 pages and 20000 rows locally, with a histogram per column, and `analyze verbose` reported `20000 rows in sample` because the default `analyze_sampling` of `auto` fetched the whole table. Set it to `system` or `bernoulli` to sample at the far end.
- A join pushes down once statistics exist, reported as `Relations: (public.orders o) INNER JOIN (public.customers c)` with aliases `r1` and `r2` the wrapper invented. An *aggregate over* a join needs `use_remote_estimate 'true'`, which makes the wrapper send `EXPLAIN` to the far end at plan time - a round trip per path, which is why it is off by default.
- A local table in the join stops the pushdown and changes what the remote side is asked for: the far end sorted (`ORDER BY customer ASC NULLS LAST`) so the local `Merge Join` did not have to.
- Connections are cached per server per user mapping per local session. `postgres_fdw_get_connections()` shows `valid` and `used_in_xact`; `postgres_fdw_disconnect_all()` drops them all. A cached connection is an idle remote backend.
- An insert is a parameterised remote `INSERT` with `Batch Size: 1`, which `batch_size '100'` raises to a hundred rows per round trip. `returning` is appended to the remote statement, because remote defaults and triggers are not knowable from here.
- An update or delete the wrapper can express in one statement becomes a `Foreign Update` or `Foreign Delete` node - a direct modify, with no scan. Otherwise it is `UPDATE remote.orders SET amount = $2 WHERE ctid = $1` over a `Foreign Scan` ending in `FOR UPDATE`, which is two statements per row and needs a stable row identifier.
- `updatable 'false'` on the server and `truncatable 'false'` on the table are declarations you make, not capabilities the wrapper discovered. The errors name the table - `does not allow inserts`, `does not allow truncates`.
- The local definition is a promise nobody checks. A foreign table over `remote.nosuchtable` is created happily and fails at query time with the remote error plus a `CONTEXT:` line naming the remote command. A column declared `text` over a remote `int` works silently. `column_name` maps a local name to a remote one, and `import foreign schema` is how you avoid writing any of it by hand.
- One validator checks all four kinds of options and is told which kind. `nosuch` is invalid as a server option, and `table_name` is invalid as a server option while being valid on a foreign table.
- A server has dependents - its user mapping and every foreign table on it - so `drop server` without `cascade` lists them and refuses.
- `file_fdw` answers the same interface with much less. No `Remote SQL` line at all, a local `Filter:` with `Rows Removed by Filter`, a `Foreign File:` line, no writes, and a server with no options, because a CSV file cannot evaluate anything.
- A wrapper of your own is one statement - `create foreign data wrapper mywrapper handler postgres_fdw_handler validator postgres_fdw_validator` - because a handler must be a C function and the catalogue will let a new name point at an existing one. The handler is checked by return type and the validator by signature, `text[], oid`.
- `dblink` is a function, not a table. Its plan is a `Function Scan` with the connection string and the SQL as arguments and the column list in `as t(...)`. Forty one functions ship with it, including explicit connect, cursors and asynchronous queries - the handles a wrapper does not give you.
- MySQL's answer is the `FEDERATED` storage engine, compiled into the build and `DISABLED`, so `engine=federated` gets `ERROR 1286 ... Unknown storage engine`. Its `CREATE SERVER` works regardless and stores a fixed set of columns in `mysql.servers`, with no catalogue of wrappers behind it - a server naming a wrapper that does not exist is accepted.
- SQLite has `ATTACH`: one process opening a second file under a schema name, for the life of the connection. Cross-database joins are planned as if local (`SCAN a` then `SEARCH two.b USING INTEGER PRIMARY KEY`), attaching a missing file creates it, and `MAX_ATTACHED=10` is the compile-time limit. Its real extension point is the virtual table module.

## Practical tasks

```task
id: p-fdw-the-four-objects-and-the-scans
title: "The four objects, the scans, and what the wrapper pushed down"
folder: /home/learner/lab/fdw-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fdw-t1
  cd /home/learner/lab/fdw-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f objects.txt scans.txt pushdown.txt stats.txt initdb.log lab.log rows.csv one.db two.db three.db
  mysql learner -N -e "drop server if exists fedsrv" > /dev/null 2>&1 || true
  mysql learner -N -e "drop server if exists anything" > /dev/null 2>&1 || true
goal: |
  1. Build a cluster of your own in `pgd` on port 5622 with its socket in this folder, no log line prefix and autovacuum off, start it, create `postgres_fdw`, `file_fdw` and `dblink`, make a schema `remote` holding `orders (id int primary key, customer int, amount numeric(10,2), placed date)` of twenty thousand rows where `customer` is the key modulo five hundred, `amount` is the key modulo 977 plus a half and `placed` is the first of January 2026 plus the key modulo 365, and `customers (id int primary key, name text)` of five hundred rows named customer and the key, analyze both, then a server `loopback` on `postgres_fdw` pointing at this socket, port and database, a user mapping for `learner` as remote user `learner`, and `orders` and `customers` imported into `public`. Stop the cluster and remove the directory at the end.
  2. Record in `objects.txt` the port and how many wrappers a bare cluster has, then, once the three extensions exist, every wrapper with its handler and its validator, then every function returning the wrapper handler type with its source, its language and its arguments, then the rows of both remote tables and the pages `remote.orders` holds, then the server with its owner, its wrapper and its options, then the user mapping with its local role and its options, then both foreign tables with their server and their options, then both of them in `pg_class` with their kind, pages, tuples and access method.
  3. Record in `scans.txt` the verbose plan with costs off that an equality on `id` gets, then the row it returns, then the plan two conditions get, then the plan a condition on a cast to text gets, then the plan an output expression with an ordering gets, then the same plan run for real with timing, buffers and summary off. Record in `pushdown.txt` the verbose plans with costs off that a count, a grouping with an ordering and a limit, an ordering with a limit, and a `distinct` get.
  4. Record in `stats.txt` both foreign tables' pages and tuples before anything is analyzed, then the plan with costs on that an equality on `customer` gets, then, once both are analyzed, their pages and tuples again, then every column of `orders` with its distinct count and how many histogram boundaries it has, then the line a verbose analyze prints about its sample, then the plan with costs on that the same equality gets.
hints:
  - 'A bare cluster has no wrappers at all, because every one of them is an extension'
  - 'One of the functions returning the handler type is the type own input function, not a handler'
  - 'A foreign table has no pages of its own, so two of its pg_class columns say so and a third is zero'
  - 'The hundred at the front of every cost here is what the wrapper charges for using a connection'
solution: |
  cd /home/learner/lab/fdw-t1
  W=/home/learner/lab/fdw-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5622" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5622 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5622 -d postgres"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from pg_foreign_data_wrapper) as wrappers_in_a_bare_cluster" >> objects.txt
  $Q -q -c "create extension postgres_fdw" -c "create extension file_fdw" -c "create extension dblink"
  $Q -tAc "select fdwname, fdwhandler::regproc as handler, fdwvalidator::regproc as validator from pg_foreign_data_wrapper order by fdwname" >> objects.txt
  $Q -tAc "select p.proname, p.prosrc, l.lanname, pg_get_function_arguments(p.oid) as arguments from pg_proc p join pg_language l on l.oid = p.prolang where p.prorettype = 'fdw_handler'::regtype order by p.proname" >> objects.txt
  $Q -q -c "create schema remote"
  $Q -q -c "create table remote.orders (id int primary key, customer int, amount numeric(10,2), placed date)"
  $Q -q -c "insert into remote.orders select i, i % 500, (i % 977) + 0.5, date '2026-01-01' + (i % 365) from generate_series(1, 20000) as i"
  $Q -q -c "create table remote.customers (id int primary key, name text)"
  $Q -q -c "insert into remote.customers select i, 'customer ' || i from generate_series(0, 499) as i"
  $Q -q -c "analyze remote.orders" -c "analyze remote.customers"
  $Q -q -c "create server loopback foreign data wrapper postgres_fdw options (host '$W', port '5622', dbname 'postgres')"
  $Q -q -c "create user mapping for learner server loopback options (user 'learner')"
  $Q -q -c "import foreign schema remote limit to (orders, customers) from server loopback into public"
  $Q -tAc "select (select count(*) from remote.orders) as orders, (select count(*) from remote.customers) as customers, pg_relation_size('remote.orders') / 8192 as order_pages" >> objects.txt
  $Q -tAc "select s.srvname, s.srvowner::regrole as owner, f.fdwname, s.srvoptions from pg_foreign_server s join pg_foreign_data_wrapper f on f.oid = s.srvfdw order by 1" >> objects.txt
  $Q -tAc "select u.umuser::regrole as local_role, s.srvname, u.umoptions from pg_user_mapping u join pg_foreign_server s on s.oid = u.umserver" >> objects.txt
  $Q -tAc "select t.ftrelid::regclass as foreign_table, s.srvname, t.ftoptions from pg_foreign_table t join pg_foreign_server s on s.oid = t.ftserver order by 1" >> objects.txt
  $Q -tAc "select relname, relkind, relpages, reltuples, relam from pg_class where relnamespace = 'public'::regnamespace and relkind = 'f' order by relname" >> objects.txt
  $Q -tc "explain (verbose, costs off) select id, amount from orders where id = 42" | grep -vE "^$" | sed -E "s/^ //" >> scans.txt
  $Q -tAc "select id, amount, placed from orders where id = 42" >> scans.txt
  $Q -tc "explain (verbose, costs off) select id from orders where amount > 900 and customer = 3" | grep -vE "^$" | sed -E "s/^ //" >> scans.txt
  $Q -tc "explain (verbose, costs off) select id from orders where amount::text like '9%'" | grep -vE "^$" | sed -E "s/^ //" >> scans.txt
  $Q -tc "explain (verbose, costs off) select id, amount * 2 as doubled from orders where id < 5 order by id" | grep -vE "^$" | sed -E "s/^ //" >> scans.txt
  $Q -tc "explain (analyze, verbose, costs off, timing off, buffers off, summary off) select id from orders where id < 5" | grep -vE "^$" | sed -E "s/^ //" >> scans.txt
  $Q -tc "explain (verbose, costs off) select count(*) from orders" | grep -vE "^$" | sed -E "s/^ //" >> pushdown.txt
  $Q -tc "explain (verbose, costs off) select customer, sum(amount) from orders group by customer order by 2 desc limit 5" | grep -vE "^$" | sed -E "s/^ //" >> pushdown.txt
  $Q -tc "explain (verbose, costs off) select id from orders order by id limit 3" | grep -vE "^$" | sed -E "s/^ //" >> pushdown.txt
  $Q -tc "explain (verbose, costs off) select distinct customer from orders" | grep -vE "^$" | sed -E "s/^ //" >> pushdown.txt
  $Q -tAc "select relname, relpages, reltuples from pg_class where relnamespace = 'public'::regnamespace and relkind = 'f' order by relname" >> stats.txt
  $Q -tc "explain select * from orders where customer = 3" | grep -vE "^$" | sed -E "s/^ //" >> stats.txt
  $Q -q -c "analyze orders" -c "analyze customers"
  $Q -tAc "select relname, relpages, reltuples from pg_class where relnamespace = 'public'::regnamespace and relkind = 'f' order by relname" >> stats.txt
  $Q -tAc "select attname, n_distinct, array_length(histogram_bounds, 1) as histogram_bounds from pg_stats where schemaname = 'public' and tablename = 'orders' order by attname" >> stats.txt
  $Q -c "analyze verbose orders" 2>&1 | grep "rows in sample" >> stats.txt
  $Q -tc "explain select * from orders where customer = 3" | grep -vE "^$" | sed -E "s/^ //" >> stats.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "The wrappers, the handlers and the four objects"
    run: cd /home/learner/lab/fdw-t1 && test -s objects.txt && cat objects.txt
    expect: |
      5622|0
      dblink_fdw|-|dblink_fdw_validator
      file_fdw|file_fdw_handler|file_fdw_validator
      postgres_fdw|postgres_fdw_handler|postgres_fdw_validator
      fdw_handler_in|fdw_handler_in|internal|cstring
      file_fdw_handler|file_fdw_handler|c|
      postgres_fdw_handler|postgres_fdw_handler|c|
      20000|500|128
      loopback|learner|postgres_fdw|{host=/home/learner/lab/fdw-t1,port=5622,dbname=postgres}
      learner|loopback|{user=learner}
      customers|loopback|{schema_name=remote,table_name=customers}
      orders|loopback|{schema_name=remote,table_name=orders}
      customers|f|0|-1|0
      orders|f|0|-1|0
  - name: "A scan and the SQL the wrapper wrote"
    run: cd /home/learner/lab/fdw-t1 && test -s scans.txt && cat scans.txt
    expect: |
      Foreign Scan on public.orders
        Output: id, amount
        Remote SQL: SELECT id, amount FROM remote.orders WHERE ((id = 42))
      42|42.50|2026-02-12
      Foreign Scan on public.orders
        Output: id
        Remote SQL: SELECT id FROM remote.orders WHERE ((amount > 900::numeric)) AND ((customer = 3))
      Foreign Scan on public.orders
        Output: id
        Filter: ((orders.amount)::text ~~ '9%'::text)
        Remote SQL: SELECT id, amount FROM remote.orders
      Foreign Scan on public.orders
        Output: id, (amount * '2'::numeric)
        Remote SQL: SELECT id, amount FROM remote.orders WHERE ((id < 5)) ORDER BY id ASC NULLS LAST
      Foreign Scan on public.orders (actual rows=4.00 loops=1)
        Output: id
        Remote SQL: SELECT id FROM remote.orders WHERE ((id < 5))
  - name: "What else the wrapper took"
    run: cd /home/learner/lab/fdw-t1 && test -s pushdown.txt && cat pushdown.txt
    expect: |
      Foreign Scan
        Output: (count(*))
        Relations: Aggregate on (public.orders)
        Remote SQL: SELECT count(*) FROM remote.orders
      Foreign Scan
        Output: customer, (sum(amount))
        Relations: Aggregate on (public.orders)
        Remote SQL: SELECT customer, sum(amount) FROM remote.orders GROUP BY 1 ORDER BY sum(amount) DESC NULLS FIRST LIMIT 5::bigint
      Foreign Scan on public.orders
        Output: id
        Remote SQL: SELECT id FROM remote.orders ORDER BY id ASC NULLS LAST LIMIT 3::bigint
      Unique
        Output: customer
        ->  Foreign Scan on public.orders
              Output: customer
              Remote SQL: SELECT customer FROM remote.orders ORDER BY customer ASC NULLS LAST
  - name: "What analyze changed"
    run: cd /home/learner/lab/fdw-t1 && test -s stats.txt && cat stats.txt
    expect: |
      customers|0|-1
      orders|0|-1
      Foreign Scan on orders  (cost=100.00..131.37 rows=8 width=28)
      customers|4|500
      orders|128|20000
      amount|977|101
      customer|500|101
      id|-1|101
      placed|365|101
      INFO:  "orders": table contains 20000 rows, 20000 rows in sample
      Foreign Scan on orders  (cost=100.00..486.40 rows=40 width=18)
```

```task
id: p-fdw-joins-connections-and-writes
title: "Joins, connections and writes"
folder: /home/learner/lab/fdw-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fdw-t2
  cd /home/learner/lab/fdw-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f joins.txt conns.txt writes.txt refusals.txt initdb.log lab.log rows.csv one.db two.db three.db
  mysql learner -N -e "drop server if exists fedsrv" > /dev/null 2>&1 || true
  mysql learner -N -e "drop server if exists anything" > /dev/null 2>&1 || true
goal: |
  1. Build a cluster of your own in `pgd` on port 5623 with its socket in this folder, no log line prefix and autovacuum off, start it, create `postgres_fdw`, build the same `remote` schema and loopback server as the first task with `orders` and `customers` imported into `public`, and stop the cluster and remove the directory at the end.
  2. Record in `joins.txt` the port and the rows `orders` returns through the wrapper, then the verbose plan with costs off that a join of the two foreign tables with a condition on `o.id` gets before they are analyzed, then the same plan once both are analyzed, then the rows that join returns, then the plan an aggregate over that join with a grouping, an ordering and a limit gets, then the server options once `use_remote_estimate` is added, then that aggregate plan again, then the plan a left joined count gets, then the plan a join to a local table of twenty one rows gets.
  3. Record in `conns.txt` a count through the wrapper beside the cached connection with its server, remote user, validity and whether it is used in a transaction, then the same inside an explicit transaction, then a count followed by disconnecting every connection and how many are left, then every function the extension ships with its arguments.
  4. Record in `writes.txt` the verbose plan with costs off that an insert of one row gets, then the insert run for real beside the row read from the remote table, then the plan an insert with `returning` gets, then the plan an insert of nine rows gets with a batch size of a hundred on the server, then the plans an update by key, an update with a condition the wrapper cannot send, and a delete by key get, then the update and the delete run for real, then the plans `for update` and `for share` get, then the rows left in the remote table. Record in `refusals.txt` the first line of the refusal an insert gets with `updatable` false on the server, then the refusal a truncate gets with `truncatable` false on a foreign table, then what the truncate prints and how many rows are left once the option is dropped, then the first line of three refusals from the validator: an invalid server option, a table option given to a server, and an invalid foreign table option.
hints:
  - 'The join does not push down until the planner knows how big the two tables are'
  - 'An aggregate over a pushed down join needs the wrapper to ask the far end what that join costs'
  - 'An update the wrapper can write as one statement gets a node of its own, and the other shape is two statements per row'
  - 'updatable and truncatable are declarations you make, so the errors name the table rather than the server'
solution: |
  cd /home/learner/lab/fdw-t2
  W=/home/learner/lab/fdw-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5623" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5623 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5623 -d postgres"
  $Q -q -c "create extension postgres_fdw"
  $Q -q -c "create schema remote"
  $Q -q -c "create table remote.orders (id int primary key, customer int, amount numeric(10,2), placed date)"
  $Q -q -c "insert into remote.orders select i, i % 500, (i % 977) + 0.5, date '2026-01-01' + (i % 365) from generate_series(1, 20000) as i"
  $Q -q -c "create table remote.customers (id int primary key, name text)"
  $Q -q -c "insert into remote.customers select i, 'customer ' || i from generate_series(0, 499) as i"
  $Q -q -c "analyze remote.orders" -c "analyze remote.customers"
  $Q -q -c "create server loopback foreign data wrapper postgres_fdw options (host '$W', port '5623', dbname 'postgres')"
  $Q -q -c "create user mapping for learner server loopback options (user 'learner')"
  $Q -q -c "import foreign schema remote limit to (orders, customers) from server loopback into public"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from orders) as rows_through_the_wrapper" >> joins.txt
  $Q -tc "explain (verbose, costs off) select o.id, c.name from orders o join customers c on c.id = o.customer where o.id < 10" | grep -vE "^$" | sed -E "s/^ //" >> joins.txt
  $Q -q -c "analyze orders" -c "analyze customers"
  $Q -tc "explain (verbose, costs off) select o.id, c.name from orders o join customers c on c.id = o.customer where o.id < 10" | grep -vE "^$" | sed -E "s/^ //" >> joins.txt
  $Q -tAc "select count(*) as rows_the_join_returns from orders o join customers c on c.id = o.customer where o.id < 10" >> joins.txt
  $Q -tc "explain (verbose, costs off) select count(*), c.name from orders o join customers c on c.id = o.customer group by c.name order by 1 desc, 2 limit 3" | grep -vE "^$" | sed -E "s/^ //" >> joins.txt
  $Q -q -c "alter server loopback options (add use_remote_estimate 'true')"
  $Q -tAc "select srvoptions from pg_foreign_server where srvname = 'loopback'" >> joins.txt
  $Q -tc "explain (verbose, costs off) select count(*), c.name from orders o join customers c on c.id = o.customer group by c.name order by 1 desc, 2 limit 3" | grep -vE "^$" | sed -E "s/^ //" >> joins.txt
  $Q -tc "explain (verbose, costs off) select count(*) from orders o left join customers c on c.id = o.customer" | grep -vE "^$" | sed -E "s/^ //" >> joins.txt
  $Q -q -c "create table local_tags (customer int, tag text)" -c "insert into local_tags select i, 'tag ' || i from generate_series(0, 20) as i" -c "analyze local_tags"
  $Q -tc "explain (verbose, costs off) select o.id, t.tag from orders o join local_tags t on t.customer = o.customer where o.id < 10" | grep -vE "^$" | sed -E "s/^ //" >> joins.txt
  $Q -tA -c "select count(*) from orders" -c "select server_name, user_name, valid, used_in_xact from postgres_fdw_get_connections()" >> conns.txt
  $Q -tA -c "begin" -c "select count(*) from orders" -c "select server_name, valid, used_in_xact from postgres_fdw_get_connections()" -c "commit" >> conns.txt
  $Q -tA -c "select count(*) from orders" -c "select postgres_fdw_disconnect_all()" -c "select count(*) as connections_left from postgres_fdw_get_connections()" >> conns.txt
  $Q -tAc "select proname, pg_get_function_arguments(oid) as arguments from pg_proc where proname like 'postgres_fdw_%' order by proname" >> conns.txt
  $Q -tc "explain (verbose, costs off) insert into orders values (100001, 1, 1.50, date '2026-06-01')" | grep -vE "^$" | sed -E "s/^ //" >> writes.txt
  $Q -tA -c "insert into orders values (100001, 1, 1.50, date '2026-06-01')" -c "select id, amount from remote.orders where id = 100001" >> writes.txt
  $Q -tc "explain (verbose, costs off) insert into orders values (100002, 1, 1.50, date '2026-06-01') returning id" | grep -vE "^$" | sed -E "s/^ //" >> writes.txt
  $Q -q -c "alter server loopback options (add batch_size '100')"
  $Q -tc "explain (verbose, costs off) insert into orders select i, 1, 1.50, date '2026-06-01' from generate_series(100002, 100010) as i" | grep -vE "^$" | sed -E "s/^ //" >> writes.txt
  $Q -q -c "alter server loopback options (drop batch_size)"
  $Q -tc "explain (verbose, costs off) update orders set amount = 2.50 where id = 100001" | grep -vE "^$" | sed -E "s/^ //" >> writes.txt
  $Q -tc "explain (verbose, costs off) update orders set amount = amount + 1 where amount::text like '9%'" | grep -vE "^$" | sed -E "s/^ //" >> writes.txt
  $Q -tc "explain (verbose, costs off) delete from orders where id = 100001" | grep -vE "^$" | sed -E "s/^ //" >> writes.txt
  $Q -tA -c "update orders set amount = 2.50 where id = 100001" -c "delete from orders where id = 100001" >> writes.txt
  $Q -tc "explain (verbose, costs off) select id from orders where id = 1 for update" | grep -vE "^$" | sed -E "s/^ //" >> writes.txt
  $Q -tc "explain (verbose, costs off) select id from orders where id = 1 for share" | grep -vE "^$" | sed -E "s/^ //" >> writes.txt
  $Q -tAc "select count(*) as rows_in_the_remote_table from remote.orders" >> writes.txt
  $Q -q -c "alter server loopback options (add updatable 'false')"
  $Q -c "insert into orders values (100001, 1, 1.50, date '2026-06-01')" 2>&1 | head -1 >> refusals.txt
  $Q -q -c "alter server loopback options (drop updatable)"
  $Q -q -c "create table remote.trunc_me (id int)" -c "insert into remote.trunc_me select i from generate_series(1, 10) as i" -c "create foreign table trunc_me (id int) server loopback options (schema_name 'remote', table_name 'trunc_me')"
  $Q -q -c "alter foreign table trunc_me options (add truncatable 'false')"
  $Q -c "truncate trunc_me" 2>&1 | head -1 >> refusals.txt
  $Q -q -c "alter foreign table trunc_me options (drop truncatable)"
  $Q -tA -c "truncate trunc_me" -c "select count(*) as rows_in_the_remote_table_now from remote.trunc_me" >> refusals.txt
  $Q -c "create server bad foreign data wrapper postgres_fdw options (nosuch 'x')" 2>&1 | head -1 >> refusals.txt
  $Q -c "create server bad foreign data wrapper postgres_fdw options (host 'x', table_name 'y')" 2>&1 | head -1 >> refusals.txt
  $Q -c "create foreign table ft2 (id int) server loopback options (nosuch 'x')" 2>&1 | head -1 >> refusals.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "The join, before and after statistics and remote estimates"
    run: cd /home/learner/lab/fdw-t2 && test -s joins.txt && cat joins.txt
    expect: |
      5623|20000
      Merge Join
        Output: o.id, c.name
        Merge Cond: (o.customer = c.id)
        ->  Sort
              Output: o.id, o.customer
              Sort Key: o.customer
              ->  Foreign Scan on public.orders o
                    Output: o.id, o.customer
                    Remote SQL: SELECT id, customer FROM remote.orders WHERE ((id < 10))
        ->  Sort
              Output: c.name, c.id
              Sort Key: c.id
              ->  Foreign Scan on public.customers c
                    Output: c.name, c.id
                    Remote SQL: SELECT id, name FROM remote.customers
      Foreign Scan
        Output: o.id, c.name
        Relations: (public.orders o) INNER JOIN (public.customers c)
        Remote SQL: SELECT r1.id, r2.name FROM (remote.orders r1 INNER JOIN remote.customers r2 ON (((r1.customer = r2.id)) AND ((r1.id < 10))))
      9
      Limit
        Output: (count(*)), c.name
        ->  Sort
              Output: (count(*)), c.name
              Sort Key: (count(*)) DESC, c.name
              ->  HashAggregate
                    Output: count(*), c.name
                    Group Key: c.name
                    ->  Hash Join
                          Output: c.name
                          Hash Cond: (o.customer = c.id)
                          ->  Foreign Scan on public.orders o
                                Output: o.id, o.customer, o.amount, o.placed
                                Remote SQL: SELECT customer FROM remote.orders
                          ->  Hash
                                Output: c.name, c.id
                                ->  Foreign Scan on public.customers c
                                      Output: c.name, c.id
                                      Remote SQL: SELECT id, name FROM remote.customers ORDER BY name ASC NULLS LAST
      {host=/home/learner/lab/fdw-t2,port=5623,dbname=postgres,use_remote_estimate=true}
      Foreign Scan
        Output: (count(*)), c.name
        Relations: Aggregate on ((public.orders o) INNER JOIN (public.customers c))
        Remote SQL: SELECT count(*), r2.name FROM (remote.orders r1 INNER JOIN remote.customers r2 ON (((r1.customer = r2.id)))) GROUP BY 2 ORDER BY count(*) DESC NULLS FIRST, r2.name ASC NULLS LAST LIMIT 3::bigint
      Foreign Scan
        Output: (count(*))
        Relations: Aggregate on ((public.orders o) LEFT JOIN (public.customers c))
        Remote SQL: SELECT count(*) FROM (remote.orders r1 LEFT JOIN remote.customers r2 ON (((r2.id = r1.customer))))
      Merge Join
        Output: o.id, t.tag
        Merge Cond: (o.customer = t.customer)
        ->  Foreign Scan on public.orders o
              Output: o.id, o.customer, o.amount, o.placed
              Remote SQL: SELECT id, customer FROM remote.orders WHERE ((id < 10)) ORDER BY customer ASC NULLS LAST
        ->  Sort
              Output: t.tag, t.customer
              Sort Key: t.customer
              ->  Seq Scan on public.local_tags t
                    Output: t.tag, t.customer
  - name: "The connection cache"
    run: cd /home/learner/lab/fdw-t2 && test -s conns.txt && cat conns.txt
    expect: |
      20000
      loopback|learner|t|f
      BEGIN
      20000
      loopback|t|t
      COMMIT
      20000
      t
      0
      postgres_fdw_disconnect|text
      postgres_fdw_disconnect_all|
      postgres_fdw_get_connections|check_conn boolean DEFAULT false, OUT server_name text, OUT user_name text, OUT valid boolean, OUT used_in_xact boolean, OUT closed boolean, OUT remote_backend_pid integer
      postgres_fdw_handler|
      postgres_fdw_validator|text[], oid
  - name: "Inserts, updates, deletes and row locks"
    run: cd /home/learner/lab/fdw-t2 && test -s writes.txt && cat writes.txt
    expect: |
      Insert on public.orders
        Remote SQL: INSERT INTO remote.orders(id, customer, amount, placed) VALUES ($1, $2, $3, $4)
        Batch Size: 1
        ->  Result
              Output: 100001, 1, 1.50::numeric(10,2), '2026-06-01'::date
      INSERT 0 1
      100001|1.50
      Insert on public.orders
        Output: orders.id
        Remote SQL: INSERT INTO remote.orders(id, customer, amount, placed) VALUES ($1, $2, $3, $4) RETURNING id
        Batch Size: 1
        ->  Result
              Output: 100002, 1, 1.50::numeric(10,2), '2026-06-01'::date
      Insert on public.orders
        Remote SQL: INSERT INTO remote.orders(id, customer, amount, placed) VALUES ($1, $2, $3, $4)
        Batch Size: 100
        ->  Function Scan on pg_catalog.generate_series i
              Output: i.i, 1, 1.50::numeric(10,2), '2026-06-01'::date
              Function Call: generate_series(100002, 100010)
      Update on public.orders
        ->  Foreign Update on public.orders
              Remote SQL: UPDATE remote.orders SET amount = 2.50::numeric(10,2) WHERE ((id = 100001))
      Update on public.orders
        Remote SQL: UPDATE remote.orders SET amount = $2 WHERE ctid = $1
        ->  Foreign Scan on public.orders
              Output: (amount + '1'::numeric), ctid, orders.*
              Filter: ((orders.amount)::text ~~ '9%'::text)
              Remote SQL: SELECT id, customer, amount, placed, ctid FROM remote.orders FOR UPDATE
      Delete on public.orders
        ->  Foreign Delete on public.orders
              Remote SQL: DELETE FROM remote.orders WHERE ((id = 100001))
      UPDATE 1
      DELETE 1
      Foreign Scan on public.orders
        Output: id, orders.*
        Remote SQL: SELECT id, customer, amount, placed FROM remote.orders WHERE ((id = 1)) FOR UPDATE
      Foreign Scan on public.orders
        Output: id, orders.*
        Remote SQL: SELECT id, customer, amount, placed FROM remote.orders WHERE ((id = 1)) FOR SHARE
      20000
  - name: "What the wrapper was told it may not do"
    run: cd /home/learner/lab/fdw-t2 && test -s refusals.txt && cat refusals.txt
    expect: |
      ERROR:  foreign table "orders" does not allow inserts
      ERROR:  foreign table "trunc_me" does not allow truncates
      TRUNCATE TABLE
      0
      ERROR:  invalid option "nosuch"
      ERROR:  invalid option "table_name"
      ERROR:  invalid option "nosuch"
```

```task
id: p-fdw-definitions-other-wrappers-and-the-other-engines
title: "Definitions, other wrappers, and the other engines"
folder: /home/learner/lab/fdw-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fdw-t3
  cd /home/learner/lab/fdw-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f define.txt wrappers.txt mysql.txt sqlite.txt initdb.log lab.log rows.csv one.db two.db three.db
  mysql learner -N -e "drop server if exists fedsrv" > /dev/null 2>&1 || true
  mysql learner -N -e "drop server if exists anything" > /dev/null 2>&1 || true
goal: |
  1. Build a cluster of your own in `pgd` on port 5624 with its socket in this folder, no log line prefix and autovacuum off, start it, create `postgres_fdw`, `file_fdw` and `dblink`, build the same `remote` schema and loopback server as the first task with `orders` and `customers` imported into `public`, analyze both foreign tables and add `use_remote_estimate` to the server, and stop the cluster and remove the directory at the end.
  2. Record in `define.txt` the port and the rows `orders` returns, then the first three lines a scan of a foreign table over a remote table that does not exist gets, then the value and a concatenation from a column declared text over a remote integer, then the plan a foreign table whose columns are renamed with `column_name` gets for a condition on the local name, then that table's columns with their own options, then the first two lines a second import of the same schema gets, then both foreign tables an import into a schema `mirror` creates with their options, then the first two lines `drop server` gets.
  3. Record in `wrappers.txt` the three rows a CSV file of an `id` and a `label` column returns through `file_fdw`, then the plan with costs off that an equality on `id` gets run for real with timing, buffers and summary off, then the refusal an insert gets, then both servers with their wrapper and their options, then, once a wrapper of your own is registered over the `postgres_fdw` handler and validator, every wrapper with its handler and its validator, then the refusal a wrapper gets when handed `now` as a handler and as a validator, then whether the handler and validator of `dblink_fdw` and of a wrapper created with neither are zero, then the refusal a scan gets through the one with no handler, then what dropping your wrapper and cascading the other print, then the row `dblink` returns for the same key, the plan that call gets, and how many functions the extension ships.
  4. Record in `mysql.txt` the federated and InnoDB engines of the other server with their support, transactions and comment, then the two disabled storage engine plugins with their status, then the first line a table asking for the federated engine gets, then a server created on wrapper `mysql` as `mysql.servers` holds it, then both servers once one is created on a wrapper that does not exist, then the servers and the learner tables left once both are dropped. Record in `sqlite.txt` the rows two files of a hundred rows each hold, then the first line a query across the files gets before either is attached, then the database list once the second is attached, then one joined row and the joined rows in all, then the plan that join gets, then the database list and the file once a database that does not exist is attached, then the compile options about attachments and virtual tables.
hints:
  - 'Nothing checks a foreign table definition against the far end until a query runs'
  - 'The validator is one function told which kind of options it is looking at, which is why the same word can be valid in one place and not another'
  - 'A CSV file cannot evaluate anything, so that plan has no remote SQL line at all'
  - 'The other server stores a wrapper name as a string in a column, with no catalogue of wrappers behind it'
solution: |
  cd /home/learner/lab/fdw-t3
  W=/home/learner/lab/fdw-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5624" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5624 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5624 -d postgres"
  $Q -q -c "create extension postgres_fdw" -c "create extension file_fdw" -c "create extension dblink"
  $Q -q -c "create schema remote"
  $Q -q -c "create table remote.orders (id int primary key, customer int, amount numeric(10,2), placed date)"
  $Q -q -c "insert into remote.orders select i, i % 500, (i % 977) + 0.5, date '2026-01-01' + (i % 365) from generate_series(1, 20000) as i"
  $Q -q -c "create table remote.customers (id int primary key, name text)"
  $Q -q -c "insert into remote.customers select i, 'customer ' || i from generate_series(0, 499) as i"
  $Q -q -c "analyze remote.orders" -c "analyze remote.customers"
  $Q -q -c "create server loopback foreign data wrapper postgres_fdw options (host '$W', port '5624', dbname 'postgres')"
  $Q -q -c "create user mapping for learner server loopback options (user 'learner')"
  $Q -q -c "import foreign schema remote limit to (orders, customers) from server loopback into public"
  $Q -q -c "analyze orders" -c "analyze customers"
  $Q -q -c "alter server loopback options (add use_remote_estimate 'true')"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from orders) as rows_through_the_wrapper" >> define.txt
  $Q -q -c "create foreign table ghost (id int) server loopback options (schema_name 'remote', table_name 'nosuchtable')"
  $Q -c "select * from ghost" 2>&1 | head -3 >> define.txt
  $Q -q -c "create foreign table wrongtype (id int, customer text) server loopback options (schema_name 'remote', table_name 'orders')"
  $Q -tAc "select customer, customer || ' as text' as proof from wrongtype where id = 1" >> define.txt
  $Q -q -c "create foreign table renamed (order_id int options (column_name 'id'), who int options (column_name 'customer')) server loopback options (schema_name 'remote', table_name 'orders')"
  $Q -tc "explain (verbose, costs off) select order_id, who from renamed where order_id = 7" | grep -vE "^$" | sed -E "s/^ //" >> define.txt
  $Q -tAc "select attname, attfdwoptions from pg_attribute where attrelid = 'public.renamed'::regclass and attnum > 0 order by attnum" >> define.txt
  $Q -c "import foreign schema remote except (orders) from server loopback into public" 2>&1 | head -2 >> define.txt
  $Q -q -c "create schema mirror"
  $Q -q -c "import foreign schema remote from server loopback into mirror"
  $Q -tAc "select ftrelid::regclass as foreign_table, ftoptions from pg_foreign_table t join pg_class c on c.oid = t.ftrelid where c.relnamespace = 'mirror'::regnamespace order by 1" >> define.txt
  $Q -c "drop server loopback" 2>&1 | head -2 >> define.txt
  printf '%s\n' "id,label" "1,one" "2,two" "3,three" > rows.csv
  $Q -q -c "create server csvsrv foreign data wrapper file_fdw" -c "create foreign table rows_csv (id int, label text) server csvsrv options (filename '/home/learner/lab/fdw-t3/rows.csv', format 'csv', header 'true')"
  $Q -tAc "select * from rows_csv" >> wrappers.txt
  $Q -tc "explain (analyze, verbose, costs off, timing off, buffers off, summary off) select label from rows_csv where id = 2" | grep -vE "^$" | sed -E "s/^ //" >> wrappers.txt
  $Q -c "insert into rows_csv values (4, 'four')" 2>&1 | head -1 >> wrappers.txt
  $Q -tAc "select s.srvname, f.fdwname, s.srvoptions from pg_foreign_server s join pg_foreign_data_wrapper f on f.oid = s.srvfdw order by 1" >> wrappers.txt
  $Q -q -c "create foreign data wrapper mywrapper handler postgres_fdw_handler validator postgres_fdw_validator"
  $Q -tAc "select fdwname, fdwhandler::regproc as handler, fdwvalidator::regproc as validator from pg_foreign_data_wrapper order by fdwname" >> wrappers.txt
  $Q -c "create foreign data wrapper wrong handler now" 2>&1 | head -1 >> wrappers.txt
  $Q -c "create foreign data wrapper wrong validator now" 2>&1 | head -1 >> wrappers.txt
  $Q -q -c "create foreign data wrapper nohandler"
  $Q -tAc "select fdwname, fdwhandler = 0 as handler_is_zero, fdwvalidator = 0 as validator_is_zero from pg_foreign_data_wrapper where fdwname in ('nohandler', 'dblink_fdw') order by fdwname" >> wrappers.txt
  $Q -q -c "create server s3 foreign data wrapper nohandler" -c "create foreign table ft3 (id int) server s3"
  $Q -c "select * from ft3" 2>&1 | head -1 >> wrappers.txt
  $Q -c "drop foreign data wrapper mywrapper" 2>&1 | head -1 >> wrappers.txt
  $Q -c "drop foreign data wrapper nohandler cascade" 2>&1 | head -4 >> wrappers.txt
  $Q -tAc "select * from dblink('host=$W port=5624 dbname=postgres user=learner', 'select id, amount from remote.orders where id = 42') as t(id int, amount numeric)" >> wrappers.txt
  $Q -tc "explain (verbose, costs off) select * from dblink('host=$W port=5624 dbname=postgres user=learner', 'select id from remote.orders where id = 42') as t(id int)" | grep -vE "^$" | sed -E "s/^ //" >> wrappers.txt
  $Q -tAc "select count(*) as dblink_functions from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'dblink'" >> wrappers.txt
  rm -f rows.csv
  mysql learner -e "select engine, support, transactions, comment from information_schema.engines where engine in ('FEDERATED', 'InnoDB') order by engine" >> mysql.txt
  mysql learner -e "select plugin_name, plugin_status, plugin_type from information_schema.plugins where plugin_name in ('FEDERATED', 'ndbcluster') order by 1" >> mysql.txt
  mysql learner -e "create table fed (id int) engine=federated connection='mysql://learner@127.0.0.1:3306/learner/orders'" 2>&1 | head -1 >> mysql.txt
  mysql learner -e "create server fedsrv foreign data wrapper mysql options (host '127.0.0.1', database 'learner', user 'learner', port 3306)"
  mysql learner -e "select Server_name, Host, Db, Username, Port, Wrapper from mysql.servers" >> mysql.txt
  mysql learner -e "create server anything foreign data wrapper nosuchwrapper options (host 'x')"
  mysql learner -N -e "select Server_name, Wrapper from mysql.servers order by Server_name" >> mysql.txt
  mysql learner -e "drop server fedsrv; drop server anything"
  mysql learner -N -e "select count(*) as servers_left from mysql.servers; select count(*) as learner_tables_left from information_schema.tables where table_schema = 'learner'" >> mysql.txt
  rm -f one.db two.db three.db
  sqlite3 one.db "create table a (id integer primary key, v int); insert into a select value, value % 10 from generate_series(1, 100); select count(*) as rows_in_a from a" >> sqlite.txt
  sqlite3 two.db "create table b (id integer primary key, label text); insert into b select value, 'row ' || value from generate_series(1, 100); select count(*) as rows_in_b from b" >> sqlite.txt
  sqlite3 one.db "select count(*) from two.b" 2>&1 | head -1 >> sqlite.txt
  sqlite3 one.db "attach '/home/learner/lab/fdw-t3/two.db' as two; select seq, name, file from pragma_database_list" >> sqlite.txt
  sqlite3 one.db "attach '/home/learner/lab/fdw-t3/two.db' as two; select a.v, two.b.label from a join two.b on two.b.id = a.id where a.id = 7; select count(*) as joined_rows from a join two.b on two.b.id = a.id" >> sqlite.txt
  sqlite3 one.db "attach '/home/learner/lab/fdw-t3/two.db' as two; explain query plan select a.v, two.b.label from a join two.b on two.b.id = a.id" >> sqlite.txt
  sqlite3 one.db "attach '/home/learner/lab/fdw-t3/three.db' as three; select name from pragma_database_list order by name" >> sqlite.txt
  ls three.db >> sqlite.txt
  sqlite3 one.db "select compile_options from pragma_compile_options where compile_options like 'MAX_ATTACHED%' or compile_options like '%VTAB%' order by 1" >> sqlite.txt
  rm -f one.db two.db three.db
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "A definition nobody checked"
    run: cd /home/learner/lab/fdw-t3 && test -s define.txt && cat define.txt
    expect: |
      5624|20000
      ERROR:  relation "remote.nosuchtable" does not exist
      CONTEXT:  remote SQL command: EXPLAIN SELECT id FROM remote.nosuchtable
      1|1 as text
      Foreign Scan on public.renamed
        Output: order_id, who
        Remote SQL: SELECT id, customer FROM remote.orders WHERE ((id = 7))
      order_id|{column_name=id}
      who|{column_name=customer}
      ERROR:  relation "customers" already exists
      CONTEXT:  importing foreign table "customers"
      mirror.customers|{schema_name=remote,table_name=customers}
      mirror.orders|{schema_name=remote,table_name=orders}
      ERROR:  cannot drop server loopback because other objects depend on it
      DETAIL:  user mapping for learner on server loopback depends on server loopback
  - name: "A file, a wrapper of your own, and dblink"
    run: cd /home/learner/lab/fdw-t3 && test -s wrappers.txt && cat wrappers.txt
    expect: |
      1|one
      2|two
      3|three
      Foreign Scan on public.rows_csv (actual rows=1.00 loops=1)
        Output: label
        Filter: (rows_csv.id = 2)
        Rows Removed by Filter: 2
        Foreign File: /home/learner/lab/fdw-t3/rows.csv
      ERROR:  cannot insert into foreign table "rows_csv"
      csvsrv|file_fdw|
      loopback|postgres_fdw|{host=/home/learner/lab/fdw-t3,port=5624,dbname=postgres,use_remote_estimate=true}
      dblink_fdw|-|dblink_fdw_validator
      file_fdw|file_fdw_handler|file_fdw_validator
      mywrapper|postgres_fdw_handler|postgres_fdw_validator
      postgres_fdw|postgres_fdw_handler|postgres_fdw_validator
      ERROR:  function now must return type fdw_handler
      ERROR:  function now(text[], oid) does not exist
      dblink_fdw|t|f
      nohandler|t|t
      ERROR:  foreign-data wrapper "nohandler" has no handler
      DROP FOREIGN DATA WRAPPER
      NOTICE:  drop cascades to 2 other objects
      DETAIL:  drop cascades to server s3
      drop cascades to foreign table ft3
      DROP FOREIGN DATA WRAPPER
      42|42.50
      Function Scan on public.dblink t
        Output: id
        Function Call: dblink('host=/home/learner/lab/fdw-t3 port=5624 dbname=postgres user=learner'::text, 'select id from remote.orders where id = 42'::text)
      41
  - name: "The other server engine"
    run: cd /home/learner/lab/fdw-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      engine	support	transactions	comment
      FEDERATED	NO	NULL	Federated MySQL storage engine
      InnoDB	DEFAULT	YES	Supports transactions, row-level locking, and foreign keys
      plugin_name	plugin_status	plugin_type
      FEDERATED	DISABLED	STORAGE ENGINE
      ndbcluster	DISABLED	STORAGE ENGINE
      ERROR 1286 (42000) at line 1: Unknown storage engine 'federated'
      Server_name	Host	Db	Username	Port	Wrapper
      fedsrv	127.0.0.1	learner	learner	3306	mysql
      anything	nosuchwrapper
      fedsrv	mysql
      0
      0
  - name: "The file based engine"
    run: cd /home/learner/lab/fdw-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      100
      100
      Error: in prepare, no such table: two.b
      0|main|/home/learner/lab/fdw-t3/one.db
      2|two|/home/learner/lab/fdw-t3/two.db
      7|row 7
      100
      QUERY PLAN
      |--SCAN a
      `--SEARCH two.b USING INTEGER PRIMARY KEY (rowid=?)
      main
      three
      three.db
      ENABLE_DBPAGE_VTAB
      ENABLE_DBSTAT_VTAB
      ENABLE_STMTVTAB
      MAX_ATTACHED=10
```
