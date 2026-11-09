---
id: selective-restores
title: "Selective restores"
summary: "Restore one table or one schema out of an archive, and see what the selection leaves behind."
minutes: 50
objectives:
  - "Read a dump's entry list and preview a selection before running it"
  - "Restore one table or one schema and name the entries the selection left out"
  - "Write and edit a list file to restore exactly the entries you choose"
  - "Use the three sections and the data-only form, and say when triggers have to be disabled"
  - "Say what selective restore costs in MySQL and SQLite, which have no entry list"
---

The previous lesson said the custom format's table of contents is what lets a restore reorder or skip part of its work. This lesson is the skipping.

The usual reason to want it is that somebody dropped one table out of forty, and the last night's dump of all forty is sitting on disk. Restoring the whole thing into the live database would replace thirty nine tables nobody asked about. What is wanted is one table, with its rows, out of an archive that holds everything.

The thing to understand before any of the switches, which are read one by one in [[the-command-line-programs]], is that selection is by entry and nothing else. `pg_restore` picks entries out of the list and runs them. It does not work out what those entries depend on, and it will not add anything you did not select. Every surprise in this lesson is a consequence of that one sentence.

## A database with something to choose from

Two schemas this time, so that selecting by schema has something to mean.

```console runnable
$ createdb shop
```

```console runnable
$ psql -w -q -d shop -c "create schema app" -c "create schema audit"
```

```console runnable
$ psql -w -q -d shop -c "create table app.customer (id int primary key, name text not null)" -c "create table app.orders (id int primary key, customer_id int not null references app.customer(id), total numeric(10,2) not null, placed date not null)"
```

```console runnable
$ psql -w -q -d shop -c "create index orders_placed on app.orders (placed)" -c "create view app.recent as select o.id, c.name from app.orders o join app.customer c on c.id = o.customer_id" -c "create sequence app.ticket start 100"
```

```console runnable
$ psql -w -q -d shop -c "create table audit.log (id bigserial primary key, at timestamptz not null default now(), what text not null)" -c "create function app.total_for(cid int) returns numeric language sql as 'select coalesce(sum(total), 0) from app.orders where customer_id = cid'"
```

```console runnable
$ psql -w -q -d shop -c "insert into app.customer select g, 'name ' || g from generate_series(1, 200) g" -c "insert into app.orders select g, 1 + (g % 200), (g % 997) + 0.5, '2025-01-01'::date + (g % 300) from generate_series(1, 2000) g" -c "insert into audit.log (what) select 'event ' || g from generate_series(1, 50) g"
```

Two tables and a view and a sequence and a function in one schema, a table with a sequence behind its key in the other, and two thousand two hundred and fifty rows between them.

```console runnable
$ pg_dump -d shop -F c -f shop.dump; echo "exit $?"
exit 0
```

## The entry list is the index

```console runnable
$ pg_restore -l shop.dump | sed -n '/Selected TOC/,$p'
; Selected TOC Entries:
;
6; 2615 16385 SCHEMA - app learner
7; 2615 16386 SCHEMA - audit learner
227; 1255 16429 FUNCTION app total_for(integer) learner
221; 1259 16387 TABLE app customer learner
222; 1259 16396 TABLE app orders learner
223; 1259 16411 VIEW app recent learner
224; 1259 16415 SEQUENCE app ticket learner
226; 1259 16417 TABLE audit log learner
225; 1259 16416 SEQUENCE audit log_id_seq learner
3509; 0 0 SEQUENCE OWNED BY audit log_id_seq learner
3340; 2604 16420 DEFAULT audit log id learner
3498; 0 16387 TABLE DATA app customer learner
3499; 0 16396 TABLE DATA app orders learner
3502; 0 16417 TABLE DATA audit log learner
3510; 0 0 SEQUENCE SET app ticket learner
3511; 0 0 SEQUENCE SET audit log_id_seq learner
3343; 2606 16395 CONSTRAINT app customer customer_pkey learner
3345; 2606 16404 CONSTRAINT app orders orders_pkey learner
3348; 2606 16428 CONSTRAINT audit log log_pkey learner
3346; 1259 16410 INDEX app orders_placed learner
3349; 2606 16405 FK CONSTRAINT app orders orders_customer_id_fkey learner
```

```console runnable
$ pg_restore -l shop.dump | grep -c '^[0-9]'
21
```

Twenty one entries. Read them as the pieces a restore is made of rather than as a list of objects, because several of these are not objects anybody would name.

The two schemas come first, and their schema column is a dash, because a schema does not live in a schema. The function, the two tables, the view and the two sequences are next, in the order their dependencies require. Then two entries that exist only because the key of the audit table is a `bigserial`: the ownership link between the sequence and the column, and the default that reads from it.

Then the three table data entries, which are the rows. Then the two sequence values. Then the three primary keys, the index, and the foreign key.

So the one table somebody wants back is not one entry. The customer table is a table entry, a data entry and a constraint entry, and it needs its schema to exist before any of those will run.

## Previewing a selection

The list switch and the selection switches work together, which is the first thing to learn, because it turns a selective restore into something you can read before you run it.

```console runnable
$ pg_restore -l -t customer shop.dump | grep '^[0-9]'
221; 1259 16387 TABLE app customer learner
3498; 0 16387 TABLE DATA app customer learner
```

That is what the table switch means by the customer table: the definition and the rows. Not the primary key, which is a constraint entry, and not the schema.

```console runnable
$ pg_restore -l -n audit shop.dump | grep '^[0-9]'
226; 1259 16417 TABLE audit log learner
225; 1259 16416 SEQUENCE audit log_id_seq learner
3509; 0 0 SEQUENCE OWNED BY audit log_id_seq learner
3340; 2604 16420 DEFAULT audit log id learner
3502; 0 16417 TABLE DATA audit log learner
3511; 0 0 SEQUENCE SET audit log_id_seq learner
3348; 2606 16428 CONSTRAINT audit log log_pkey learner
```

The schema switch is wider. Everything whose schema column says audit, which here is seven entries including the sequence, the ownership link, the default and the constraint.

```console runnable
$ pg_restore -l -n app shop.dump | grep -c SCHEMA
0
```

And not the schema itself. The entry that creates the audit schema has a dash in its schema column, so no schema selection ever matches it. That single fact is behind most of the failures people hit with this switch.

## One table, and what does not come with it

Into an empty database, the obvious thing fails.

```console runnable
$ createdb r1
```

```console runnable
$ pg_restore -d r1 -t customer shop.dump 2>&1 | grep -E 'does not exist|errors ignored' | head -4
pg_restore: error: could not execute query: ERROR:  schema "app" does not exist
pg_restore: error: could not execute query: ERROR:  schema "app" does not exist
pg_restore: error: could not execute query: ERROR:  schema "app" does not exist
pg_restore: warning: errors ignored on restore: 3
```

Three errors, all the same one. The table entry, the owner change and the data entry each needed a schema that the selection did not include, so each of them failed, and `pg_restore` carried on through all three and reported them at the end.

The fix is not a different switch. It is to make the schema first.

```console runnable
$ createdb r2
```

```console runnable
$ psql -w -q -d r2 -c "create schema app"
```

```console runnable
$ pg_restore -d r2 -t customer shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r2 -c "\d app.customer"
               Table "app.customer"
 Column |  Type   | Collation | Nullable | Default 
--------+---------+-----------+----------+---------
 id     | integer |           | not null | 
 name   | text    |           | not null | 
```

```console runnable
$ psql -w -d r2 -tAq -c "select count(*) from app.customer"
200
```

Two hundred rows in a table with no primary key. That is the shape of a selective restore: exactly what was selected, and nothing that was not.

The same with the other table makes the point harder.

```console runnable
$ createdb r3
```

```console runnable
$ psql -w -q -d r3 -c "create schema app"
```

```console runnable
$ pg_restore -d r3 -t orders shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r3 -c "\d app.orders"
                      Table "app.orders"
   Column    |     Type      | Collation | Nullable | Default 
-------------+---------------+-----------+----------+---------
 id          | integer       |           | not null | 
 customer_id | integer       |           | not null | 
 total       | numeric(10,2) |           | not null | 
 placed      | date          |           | not null | 
```

```console runnable
$ psql -w -d r3 -tAq -c "select count(*) from app.orders"
2000
```

Two thousand rows, no primary key, no index on the date, and no foreign key to the customers. A table restored this way answers queries and enforces nothing, and if nobody looks at the definition afterwards, the next thing to notice will be a duplicate id in production.

## How the patterns match

The table switch matches a name, not a qualified name.

```console runnable
$ pg_restore -d r3 --strict-names -t app.customer shop.dump 2>&1; echo "exit $?"
pg_restore: error: table "app.customer" not found
exit 1
```

That is the error `--strict-names` gives, and without it there would have been no error at all, which is the next thing to see.

```console runnable
$ pg_restore -d r3 -t nosuch shop.dump 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ pg_restore -d r3 --strict-names -t nosuch shop.dump 2>&1; echo "exit $?"
pg_restore: error: table "nosuch" not found
exit 1
```

Exit status zero, no output, nothing restored, and a successful looking command. A restore script that names a table with a typo in it reports success and does nothing. `--strict-names` turns every pattern that matched no entry into an error, and it belongs on every selective restore in a script.

The two selections can be combined, and they intersect.

```console runnable
$ createdb r4
```

```console runnable
$ psql -w -q -d r4 -c "create schema app" -c "create schema audit"
```

```console runnable
$ pg_restore -d r4 -n audit -t log shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r4 -tAq -c "select count(*) from audit.log"
50
```

Fifty rows, which is the audit log restored by naming its schema and its name together.

```console runnable
$ pg_restore -d r4 -n audit -t customer shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ pg_restore -d r4 --strict-names -n audit -t customer shop.dump 2>&1; echo "exit $?"
pg_restore: error: table "customer" not found
exit 1
```

The same two switches with a table that exists in the other schema restore nothing at all, quietly, and `--strict-names` reports it as a table that was not found. The message names the table because that is the pattern that came up empty, and the reason it came up empty is the schema beside it.

The schema switch on its own, into a database whose schemas already exist, is the straightforward case.

```console runnable
$ pg_restore -d r4 -n app shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r4 -c "\dt app.*"
           List of tables
 Schema |   Name   | Type  |  Owner  
--------+----------+-------+---------
 app    | customer | table | learner
 app    | orders   | table | learner
(2 rows)
```

```console runnable
$ psql -w -d r4 -tAq -c "select count(*) from app.orders"
2000
```

```console runnable
$ psql -w -d r4 -c "\df app.*"
                         List of functions
 Schema |   Name    | Result data type | Argument data types | Type 
--------+-----------+------------------+---------------------+------
 app    | total_for | numeric          | cid integer         | func
(1 row)
```

Both tables with their rows, the view, the sequence and the function, out of one switch and with no errors, because the entry that would have collided with the existing schema is the one entry a schema selection never matches. This is as close as the switches come to restoring half a database, and it is the form to reach for when a whole application schema has to go back.

## A list file

The switches are patterns, and patterns choose by name. The list file chooses by entry, which is the only way to say exactly what you mean.

```console runnable
$ pg_restore -l shop.dump > full.list
```

```console runnable
$ wc -l full.list
36 full.list
```

```console runnable
$ grep -c '^[0-9]' full.list
21
```

Thirty six lines, of which twenty one are entries and the rest is the header the previous lesson read. The file is the archive's own listing, saved, and it is meant to be edited.

Here is the customer table with the pieces the pattern switch left out.

```console runnable
$ grep -E 'SCHEMA - app|TABLE app customer|TABLE DATA app customer|CONSTRAINT app customer' full.list > cust.list
```

```console runnable
$ cat cust.list
6; 2615 16385 SCHEMA - app learner
221; 1259 16387 TABLE app customer learner
3498; 0 16387 TABLE DATA app customer learner
3343; 2606 16395 CONSTRAINT app customer customer_pkey learner
```

Four lines: the schema, the table, the rows, the primary key. Nothing else from the archive.

```console runnable
$ createdb r5
```

```console runnable
$ pg_restore -d r5 -L cust.list shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r5 -c "\d app.customer"
               Table "app.customer"
 Column |  Type   | Collation | Nullable | Default 
--------+---------+-----------+----------+---------
 id     | integer |           | not null | 
 name   | text    |           | not null | 
Indexes:
    "customer_pkey" PRIMARY KEY, btree (id)
```

```console runnable
$ psql -w -d r5 -tAq -c "select count(*) from app.customer"
200
```

Two hundred rows in a table that has its primary key, into a database that had nothing in it, with no errors and no preparation. That is the difference between selecting by pattern and selecting by entry.

The order in the file is the order of the restore, and a line can be turned off without being deleted.

```console runnable
$ sed -E 's/^(.*TABLE DATA app customer.*)/;\1/' cust.list > nodata.list
```

```console runnable
$ cat nodata.list
6; 2615 16385 SCHEMA - app learner
221; 1259 16387 TABLE app customer learner
;3498; 0 16387 TABLE DATA app customer learner
3343; 2606 16395 CONSTRAINT app customer customer_pkey learner
```

A semicolon at the start of a line is a comment, which is why the listing writes its header that way.

```console runnable
$ createdb r6
```

```console runnable
$ pg_restore -d r6 -L nodata.list shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r6 -tAq -c "select count(*) from app.customer"
0
```

The table and its primary key, and no rows. The same list file therefore covers both of the things people want, which are a table with its data and a table without it, and the difference is one character.

Going the other way is a line filter.

```console runnable
$ grep -v ' audit ' full.list > noaudit.list
```

```console runnable
$ diff full.list noaudit.list | grep '^<'
< 7; 2615 16386 SCHEMA - audit learner
< 226; 1259 16417 TABLE audit log learner
< 225; 1259 16416 SEQUENCE audit log_id_seq learner
< 3509; 0 0 SEQUENCE OWNED BY audit log_id_seq learner
< 3340; 2604 16420 DEFAULT audit log id learner
< 3502; 0 16417 TABLE DATA audit log learner
< 3511; 0 0 SEQUENCE SET audit log_id_seq learner
< 3348; 2606 16428 CONSTRAINT audit log log_pkey learner
```

```console runnable
$ createdb r7
```

```console runnable
$ pg_restore -d r7 -L noaudit.list shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r7 -tAq -c "select count(*) from pg_tables where schemaname in ('app', 'audit')"
2
```

```console runnable
$ psql -w -d r7 -tAq -c "select count(*) from app.orders"
2000
```

Eight entries dropped, two tables left in two schemas, and the orders table has its rows. A list file built by deleting the lines you do not want is how a restore of everything except one schema is written, and it is also a record of what was restored that can be kept beside the log.

## The three sections

Every entry in an archive belongs to one of three sections, and the section switch restores one of them.

```console runnable
$ createdb r8
```

```console runnable
$ pg_restore -d r8 --section=pre-data shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r8 -c "\d app.orders"
                      Table "app.orders"
   Column    |     Type      | Collation | Nullable | Default 
-------------+---------------+-----------+----------+---------
 id          | integer       |           | not null | 
 customer_id | integer       |           | not null | 
 total       | numeric(10,2) |           | not null | 
 placed      | date          |           | not null | 
```

```console runnable
$ psql -w -d r8 -tAq -c "select count(*) from app.orders"
0
```

Pre-data is the schemas, the tables, the view, the sequences and the function. The definitions, in other words, with no rows and no indexes. Note the exit status: it included the schema entries, which is why this one does not need a prepared database.

```console runnable
$ pg_restore -d r8 --section=data shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r8 -tAq -c "select count(*) from app.orders"
2000
```

Data is the three table data entries and the two sequence values.

```console runnable
$ pg_restore -d r8 --section=post-data shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r8 -c "\d app.orders"
                      Table "app.orders"
   Column    |     Type      | Collation | Nullable | Default 
-------------+---------------+-----------+----------+---------
 id          | integer       |           | not null | 
 customer_id | integer       |           | not null | 
 total       | numeric(10,2) |           | not null | 
 placed      | date          |           | not null | 
Indexes:
    "orders_pkey" PRIMARY KEY, btree (id)
    "orders_placed" btree (placed)
Foreign-key constraints:
    "orders_customer_id_fkey" FOREIGN KEY (customer_id) REFERENCES app.customer(id)
```

Post-data is the primary keys, the index and the foreign key.

The three in that order are a full restore, which is exactly how a full restore runs. The reason the switch exists is that the sections are the natural places to stop. Loading the data of a table from [[large-tables]] through a slow link and building its indexes locally afterwards is pre-data, then data, then post-data, with the second step taking an afternoon. It is also the honest way to see what a dump is made of.

## Data only, and the triggers in the way

The data-only form is a section switch with a shorter name, and with a selection beside it, it is the thing to use when one table's rows have to go back into a table that is already there.

```console runnable
$ psql -w -q -d r8 -c "truncate app.orders"
```

```console runnable
$ psql -w -d r8 -tAq -c "select count(*) from app.orders"
0
```

```console runnable
$ pg_restore -d r8 -a -t orders shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r8 -tAq -c "select count(*) from app.orders"
2000
```

Two thousand rows back into a table that kept its definition, its primary key, its index and its foreign key. Nothing was dropped and nothing was created.

Doing it twice is the obvious failure.

```console runnable
$ pg_restore -d r8 -a -t orders shop.dump 2>&1 | grep -E 'ERROR|DETAIL|errors ignored'
pg_restore: error: COPY failed for table "orders": ERROR:  duplicate key value violates unique constraint "orders_pkey"
DETAIL:  Key (id)=(1) already exists.
pg_restore: warning: errors ignored on restore: 1
```

The copy failed on the primary key, which is correct of it. A data-only restore adds rows; it does not replace them. Emptying the table first is the caller's job, and `--clean` is no help here because there is no object to drop.

The less obvious failure is the foreign key.

```console runnable
$ psql -w -q -d r8 -c "truncate app.orders, app.customer"
```

```console runnable
$ pg_restore -d r8 -a -t orders shop.dump 2>&1 | grep -E 'COPY failed|DETAIL|errors ignored'
pg_restore: error: COPY failed for table "orders": ERROR:  insert or update on table "orders" violates foreign key constraint "orders_customer_id_fkey"
DETAIL:  Key (customer_id)=(2) is not present in table "customer".
pg_restore: warning: errors ignored on restore: 1
```

```console runnable
$ psql -w -d r8 -tAq -c "select count(*) from app.orders"
0
```

With both tables empty, the rows of the orders table refer to customers that are not there yet, and every row is checked as it arrives, so the whole copy fails and nothing is loaded. This is the case the switch for it exists for.

```console runnable
$ pg_restore -d r8 -a --disable-triggers -t orders shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r8 -c "select count(*) as orders from app.orders" -c "select count(*) as customers from app.customer"
 orders 
--------
   2000
(1 row)

 customers 
-----------
         0
(1 row)
```

Two thousand orders and no customers. The switch turned off the triggers that enforce the foreign key for the length of the copy, which is what makes a one-table data load possible, and which is also why the database is now in a state it would never have reached on its own. It needs superuser rights for that reason, and the rule that goes with it is that a restore with triggers disabled is finished only when the other tables are back too.

A full restore does not need the switch, because a full restore builds the foreign key after the data.

## Filter files

The newest way to say the same things is a file of include and exclude lines, which exists because a command line with forty table switches on it is not a thing anybody can read.

```console runnable
$ printf '%s\n' 'include table customer' 'include table orders' > one.filter
```

```console runnable
$ cat one.filter
include table customer
include table orders
```

```console runnable
$ createdb r9
```

```console runnable
$ psql -w -q -d r9 -c "create schema app"
```

```console runnable
$ pg_restore -d r9 --filter=one.filter shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r9 -c "\dt app.*"
           List of tables
 Schema |   Name   | Type  |  Owner  
--------+----------+-------+---------
 app    | customer | table | learner
 app    | orders   | table | learner
(2 rows)
```

```console runnable
$ psql -w -d r9 -tAq -c "select count(*) from app.orders"
2000
```

The same two tables and the same two thousand rows. The patterns follow the same rules as the switches, which means the names are unqualified and the schema still has to exist.

Exclusion is the more useful direction.

```console runnable
$ printf '%s\n' 'exclude schema audit' > noaudit.filter
```

```console runnable
$ createdb r10
```

```console runnable
$ pg_restore -d r10 --filter=noaudit.filter shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r10 -tAq -c "select count(*) from pg_tables where schemaname in ('app', 'audit')"
2
```

Two tables in the two schemas, which is to say the app schema with its contents and the audit schema with nothing in it, out of a file with one line in it.

The file is checked, in both of the ways that matter.

```console runnable
$ printf '%s\n' 'include table nosuch' > bad.filter
```

```console runnable
$ pg_restore -d r10 --strict-names --filter=bad.filter shop.dump 2>&1; echo "exit $?"
pg_restore: error: table "nosuch" not found
exit 1
```

```console runnable
$ printf '%s\n' 'restore table customer' > worse.filter
```

```console runnable
$ pg_restore -d r10 --filter=worse.filter shop.dump 2>&1; echo "exit $?"
pg_restore: error: invalid format in filter read from file "worse.filter" on line 1: invalid filter command (expected "include" or "exclude")
exit 1
```

A pattern that matches nothing is an error under `--strict-names`, exactly as on the command line. A line whose first word is not one of the two is an error on its own, with the file and the line number and what was expected, before anything is restored.

## One transaction per few entries

A restore is one transaction per entry by default and one transaction in total with the single transaction switch. The third choice is a number.

```console runnable
$ createdb r11
```

```console runnable
$ pg_restore -d r11 --transaction-size=5 shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d r11 -tAq -c "select count(*) from app.orders"
2000
```

```console runnable
$ pg_restore -d r11 --transaction-size=5 shop.dump > ts.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ head -3 ts.out
pg_restore: error: could not execute query: ERROR:  schema "app" already exists
Command was: CREATE SCHEMA app;
```

Five entries per transaction, which for a restore of millions of rows is the setting that keeps the number of transactions down without holding one open for an hour. The second run is the thing to notice: the switch implies stopping at the first error, so the status is one and the output is the first thing that went wrong rather than a list of everything that did.

## By hand, out of a directory dump

```console runnable
$ pg_dump -d shop -F d -f dd
```

```console runnable
$ ls dd
3498.dat.gz
3499.dat.gz
3502.dat.gz
toc.dat
```

```console runnable
$ pg_restore -l dd | grep 'TABLE DATA'
3498; 0 16387 TABLE DATA app customer learner
3499; 0 16396 TABLE DATA app orders learner
3502; 0 16417 TABLE DATA audit log learner
```

```console runnable
$ zcat dd/3498.dat.gz | head -3
1	name 1
2	name 2
3	name 3
```

```console runnable
$ zcat dd/3498.dat.gz | wc -l
203
```

The data of one table is one file, named by its entry, holding the same tab separated text a plain dump would have held. The two hundred and three lines are two hundred rows, the end of data marker, and two blank lines. A single table can therefore be pulled out of a directory dump with no Postgres program at all, which is occasionally the fastest way to answer what was in a column last Tuesday.

## The same job in MySQL

There is no entry list, because there is no archive. A MySQL dump is a text file, so everything in this lesson has to happen either when the dump is taken or with a text editor afterwards.

The same three tables, in a database of their own on the course server.

```console runnable
$ mysql -e "create database sr_shop"
```

```console runnable
$ mysql sr_shop -e "create table customer (id int primary key, name varchar(40) not null)"
```

```console runnable
$ mysql sr_shop -e "create table orders (id int primary key, customer_id int not null, total decimal(10,2) not null, placed date not null, constraint sr_fk foreign key (customer_id) references customer(id))"
```

```console runnable
$ mysql sr_shop -e "create table log (id int primary key auto_increment, what varchar(40) not null)"
```

```console runnable
$ mysql sr_shop -e "set session cte_max_recursion_depth = 5000; insert into customer select g, concat('name ', g) from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 200) select g from s) x"
```

```console runnable
$ mysql sr_shop -e "set session cte_max_recursion_depth = 5000; insert into orders select g, 1 + (g % 200), (g % 997) + 0.5, date_add('2025-01-01', interval (g % 300) day) from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 2000) select g from s) x"
```

```console runnable
$ mysql sr_shop -e "insert into log (what) select concat('event ', g) from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 50) select g from s) x"
```

Naming a table on the dump command line is the normal way to get one table.

```console runnable
$ mysqldump sr_shop customer > my_cust.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -c '' my_cust.sql
51
```

```console runnable
$ grep -n -E '^(DROP|CREATE TABLE|INSERT)' my_cust.sql | cut -c 1-46
22:DROP TABLE IF EXISTS `customer`;
25:CREATE TABLE `customer` (
38:INSERT INTO `customer` VALUES (1,'name 1'),
```

Fifty one lines, with the drop and the create and the one extended insert the previous lesson measured. This is a complete, self-contained dump of one table, which is more than `pg_restore -t` gives you, because the drop is included and the definition carries its own keys.

There is a line in the header worth knowing about.

```console runnable
$ grep -n 'FOREIGN_KEY_CHECKS' my_cust.sql | cut -c 1-78
14:/*!40014 SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHEC
44:/*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;
```

Every MySQL dump turns foreign key checking off for the length of the restore and turns it back on at the end. The switch Postgres makes you ask for, and which needs superuser rights, is on by default here and cannot be seen unless you read the file. It is why a single-table MySQL dump of a child table reloads without complaining about its parent, and why a reload that half worked can leave rows that refer to nothing.

The exclusion form names the table with its database.

```console runnable
$ mysqldump sr_shop --ignore-table=sr_shop.log > my_nolog.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -o 'Table structure for table .[a-z]*.' my_nolog.sql
Table structure for table `customer`
Table structure for table `orders`
```

The row filter has no equivalent on the Postgres side at all.

```console runnable
$ mysqldump sr_shop orders --where="placed < '2025-01-10'" > my_where.sql
```

```console runnable
$ awk '/^INSERT/ {print "the insert is " length($0) " characters"}' my_where.sql
the insert is 1813 characters
```

One insert of eighteen hundred characters instead of sixty thousand, because the dump ran the condition as a `WHERE` clause against the table. There is no switch anywhere in `pg_dump` or `pg_restore` that dumps or restores part of a table's rows.

Data without the definition is a switch too.

```console runnable
$ mysqldump --no-create-info sr_shop customer > my_data.sql
```

```console runnable
$ grep -c -E '^(DROP|CREATE TABLE)' my_data.sql
0
```

```console runnable
$ grep -c '^INSERT' my_data.sql
1
```

No drop and no create, one insert, which is the data-only equivalent and the thing to feed into a table that already exists.

And if what you have is yesterday's dump of everything, the selection is a text operation.

```console runnable
$ mysqldump sr_shop > my_all.sql
```

```console runnable
$ grep -n 'Table structure for table' my_all.sql | cut -c 1-44
19:-- Table structure for table `customer`
43:-- Table structure for table `log`
67:-- Table structure for table `orders`
```

The tables are in alphabetical order, each one introduced by a comment, which is what makes the extraction possible.

```console runnable
$ sed -n '/Table structure for table .log./,/UNLOCK TABLES/p' my_all.sql > my_log.sql
```

```console runnable
$ wc -l my_log.sql
22 my_log.sql
```

```console runnable
$ grep -c -E '^(DROP|CREATE TABLE|INSERT)' my_log.sql
3
```

Twenty two lines holding the drop, the create and the insert for the one table. This works, people do it, and it is the argument for the archive formats in one line: the same job in Postgres is a four line list file that cannot pick up the wrong table because somebody's data happened to contain the marker comment.

Reloading one table into a database that does not have it.

```console runnable
$ mysql -e "create database sr_copy"
```

```console runnable
$ mysql sr_copy < my_cust.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql -NB sr_copy -e "show tables"
customer
```

```console runnable
$ mysql -NB sr_copy -e "select count(*) from customer"
200
```

One table and two hundred rows, which is a selective restore by having selected at dump time.

```console runnable
$ mysql sr_copy -e "truncate customer"
```

```console runnable
$ mysql sr_copy < my_data.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql -NB sr_copy -e "select count(*) from customer"
200
```

```console runnable
$ mysql sr_copy < my_data.sql 2>&1; echo "exit $?"
ERROR 1062 (23000) at line 24: Duplicate entry '1' for key 'customer.PRIMARY'
exit 1
```

```console runnable
$ mysql -NB sr_copy -e "select count(*) from customer"
200
```

The data-only file over an emptied table gives two hundred rows and a zero status, and over a table that still has them gives the duplicate key error with its line number and a status of one, which is the same shape of failure `pg_restore` reported and a better message than its own.

## And in SQLite

```console runnable
$ sqlite3 s.db "create table customer (id integer primary key, name text not null)" "create table orders (id integer primary key, customer_id int not null references customer(id), total real not null)" "create table log (id integer primary key, what text not null)"
```

```console runnable
$ printf '%s\n' "import sqlite3" "c = sqlite3.connect('s.db')" "c.executemany('insert into customer values (?, ?)', [(g, 'name %d' % g) for g in range(1, 201)])" "c.executemany('insert into orders values (?, ?, ?)', [(g, 1 + g % 200, (g % 997) + 0.5) for g in range(1, 2001)])" "c.executemany('insert into log values (?, ?)', [(g, 'event %d' % g) for g in range(1, 51)])" "c.commit()" "c.close()" > fill.py
```

```console runnable
$ python3 fill.py
```

```console runnable
$ sqlite3 s.db ".tables"
customer  log       orders  
```

The dump command takes a table name.

```console runnable
$ sqlite3 s.db ".dump customer" > one.sql; echo "exit $?"
exit 0
```

```console runnable
$ wc -l one.sql
204 one.sql
```

```console runnable
$ head -3 one.sql
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE customer (id integer primary key, name text not null);
```

```console runnable
$ tail -2 one.sql
INSERT INTO customer VALUES(200,'name 200');
COMMIT;
```

The pragma and the transaction and the definition, then the rows, then the commit. It is the same file the full dump would have produced with everything else removed, and it is the only selection SQLite offers.

The definition on its own has its own command.

```console runnable
$ sqlite3 s.db ".schema customer"
CREATE TABLE customer (id integer primary key, name text not null);
```

And the trap from the top of the lesson is here too.

```console runnable
$ sqlite3 s.db ".dump nosuch" > none.sql; echo "exit $?"
exit 0
```

```console runnable
$ cat none.sql
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
COMMIT;
```

A table that does not exist is not an error. The file is a transaction with nothing in it, the status is zero, and a script that checked only the status would report a successful dump of nothing at all.

```console runnable
$ sqlite3 t.db ".read one.sql"
```

```console runnable
$ sqlite3 t.db "select count(*) from customer" ".tables"
200
customer
```

Two hundred rows and one table in a database that did not exist a moment ago, which is as selective as it gets when the unit of recovery is a file.

## What to remember

A selective restore selects entries. It does not work out what they depend on, and it adds nothing you did not ask for.

The table switch gives a table's definition and its rows, and not its primary key, its indexes, its foreign keys or its schema. A table restored that way enforces nothing until the rest is put back.

The schema switch gives everything whose schema column matches, and never the entry that creates the schema, because that entry has no schema of its own.

Patterns are unqualified names. A pattern that matches nothing is silent and successful, so `--strict-names` belongs on every selective restore that runs unattended. Two selections together intersect.

A list file is the archive's own listing, saved and edited. Deleting a line drops the entry, a leading semicolon comments it out, and the order in the file is the order of the restore. It is the only way to say exactly which entries you mean, and it is a record of what was restored.

The three sections are pre-data for definitions, data for rows and sequence values, and post-data for keys and indexes. In that order they are a full restore.

A data-only restore adds rows to a table that is already there. It fails on a primary key if the rows are already in, and it fails on a foreign key if the other table is empty, which is what the trigger-disabling switch is for, and that switch leaves the database in a state it could not have reached on its own.

MySQL has no entry list, so selection happens at dump time with a table name, an ignore switch, a row condition or a no-definition switch, and afterwards with a text editor. Every MySQL dump disables foreign key checking for the length of the restore whether you asked or not.

SQLite dumps one table by name and says nothing at all when that name does not exist.

```quiz
id: sr-q1
question: A custom dump is restored with the table switch naming one table, into a database where that table's schema already exists. What is in the database afterwards?
options:
  - text: The table and its rows, with no primary key, no indexes and no foreign keys
    correct: true
  - text: The table, its rows and everything that belongs to it
    why: Constraints and indexes are their own entries and no table pattern selects them.
  - text: The table definition only, since data is a separate section
    why: The table data entry matches the pattern too, as the preview shows.
  - text: Nothing, because the restore needs the schema entry as well
    why: The schema entry is what the selection cannot supply, and the prepared schema is why this case works.
explain: Which is why the table came back able to answer queries and unable to refuse a duplicate id.
```

```quiz
id: sr-q2
question: Why does restoring with the schema switch fail in an empty database but succeed in one where the schema was created by hand?
options:
  - text: Because the entry that creates a schema has no schema of its own, so no schema selection ever matches it
    correct: true
  - text: Because the schema switch only selects tables
    why: It selects everything whose schema column matches, including sequences, defaults and constraints.
  - text: Because the restore drops the schema first and cannot recreate it
    why: Nothing is dropped unless the clean switch is given.
  - text: Because an empty database has no public schema either
    why: Every new database has one. The failure names the selected schema, not public.
explain: The same fact explains why the prepared case reported no errors at all.
```

```quiz
id: sr-q3
question: A nightly script restores one table by name and the name has a typo in it. What happens?
options:
  - text: Nothing is restored, nothing is printed, and the exit status is zero
    correct: true
  - text: The restore fails with a message naming the table
    why: Only under strict names. Without it an empty selection is not an error.
  - text: Everything in the dump is restored, since an empty selection means no filter
    why: An empty selection restores nothing. It does not widen.
  - text: The restore fails because the target table does not exist
    why: A restore creates its tables. The target not existing is the normal case.
explain: Which is the whole argument for putting strict names on any selective restore nobody is watching.
```

```quiz
id: sr-q4
question: A dump holds app.customer and audit.log. What does a restore with the schema switch naming audit and the table switch naming customer do?
options:
  - text: Nothing, because the two selections intersect and no entry is in both
    correct: true
  - text: Restores audit.log and app.customer, because the selections add up
    why: They intersect. An entry has to match every selection given.
  - text: Restores app.customer, because the table switch is more specific
    why: Neither switch wins. Both have to match.
  - text: Fails with an error about the schema not matching the table
    why: It is silent unless strict names is given, and then the message names the table.
explain: And the error strict names prints names the table, which is why the message looks wrong until you remember the schema beside it.
```

```quiz
id: sr-q5
question: What does a semicolon at the start of a line in a list file do?
options:
  - text: Comments the line out, so that entry is not restored
    correct: true
  - text: Marks the entry as data only
    why: There is no such marker. A semicolon is a comment and nothing else.
  - text: Nothing, since the file is parsed by entry id
    why: A commented line is skipped. The row count after commenting the data line was zero.
  - text: Makes the restore stop at that line
    why: The restore continues with the next line. Stopping is the exit-on-error switch.
explain: Which is also why the listing's own header lines all start with one.
```

```quiz
id: sr-q6
question: Which section holds the foreign keys and the indexes?
options:
  - text: post-data, which is why restoring pre-data and data leaves a table with no keys at all
    correct: true
  - text: pre-data, with the table definitions they belong to
    why: Pre-data is definitions only. The table came back with no indexes listed.
  - text: data, because a constraint is enforced against the rows
    why: Data is the table data entries and the sequence values.
  - text: They have no section and are always restored
    why: Every entry is in exactly one of the three sections.
explain: And the three sections in order are precisely a full restore.
```

```quiz
id: sr-q7
question: A data-only restore of one child table is run while its parent table is empty. What happens, and what is the fix?
options:
  - text: Every row fails the foreign key and the copy loads nothing, and the fix is the switch that disables triggers for the restore
    correct: true
  - text: The rows load and the foreign key is checked later
    why: The constraint is enforced as each row arrives, so the copy fails as a whole.
  - text: The rows load because a data-only restore skips constraints
    why: It skips creating them. The ones already on the table are still enforced.
  - text: The restore drops the foreign key and recreates it afterwards
    why: Nothing is dropped. The disabling switch turns the triggers off and leaves the constraint in place.
explain: And that switch needs superuser rights, because it leaves a state the database could not have reached on its own.
```

```quiz
id: sr-q8
question: A restore is run twice with the transaction size switch, and the second run prints one error and stops. Why did it not carry on like an ordinary restore?
options:
  - text: Because the transaction size switch implies stopping at the first error
    correct: true
  - text: Because the error happened inside a transaction that had to be rolled back
    why: An ordinary restore also runs each entry in a transaction and carries on regardless.
  - text: Because the error was fatal rather than ignorable
    why: It was the same already-exists error an ordinary restore counts and ignores.
  - text: Because five entries is too few to make progress
    why: The first run with the same number restored everything.
explain: Which makes it the middle choice between one transaction per entry and one transaction for the whole restore.
```

```quiz
id: sr-q9
question: What is true of selecting one table out of a MySQL dump?
options:
  - text: It has to be decided when the dump is taken, or done afterwards with a text editor on the file
    correct: true
  - text: The client has a table switch for reloading one table from a full dump
    why: There is no such switch. The client runs the file it is given.
  - text: A full dump can be listed and one table restored from the listing
    why: There is no entry list, because there is no archive.
  - text: Foreign key checks make a single-table reload impossible
    why: Every MySQL dump turns them off for the length of the restore, whether you asked or not.
explain: Which is why the dump switches for one table, for ignoring a table, for a row condition and for data only all exist.
```

```task
id: sr-one
title: "One table out of a dump"
goal: |
  In this folder, build a cluster on port 5812 with autovacuum off, create a database called shop in it with a schema called app holding a customer table of 200 rows with a primary key and an orders table of 500 rows with a primary key and a foreign key to it, and dump that database in custom format into shop.dump. Then write four files.

  1. `ignored.txt` -- the number in the warning when the customer table alone is restored into an untouched new database, the number only.
  2. `rows.txt` -- the row count after the same restore into a database where the app schema was created first, the number only.
  3. `indexes.txt` -- how many indexes that restored table has, the number only.
  4. `strict.txt` -- the line pg_restore prints for a table name that is not in the dump when strict names is given.
folder: /home/learner/lab/sr-lab/one
setup: |
  mkdir -p /home/learner/lab/sr-lab/one
  rm -f /home/learner/lab/sr-lab/one/ignored.txt /home/learner/lab/sr-lab/one/rows.txt /home/learner/lab/sr-lab/one/indexes.txt /home/learner/lab/sr-lab/one/strict.txt
  if [ -f /home/learner/lab/sr-lab/one/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/sr-lab/one/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The warning line ends with the count, so awk can print its last field.'
  - 'A selective restore cannot create the schema its table lives in.'
  - 'pg_indexes has one row per index, with a schemaname and a tablename to filter on.'
  - 'Strict names turns a pattern that matched nothing into an error, and the error goes to standard error.'
checks:
  - name: what the first attempt reported
    run: cd /home/learner/lab/sr-lab/one && test -s ignored.txt && cat ignored.txt
    expect: |
      3
  - name: the rows it did restore
    run: cd /home/learner/lab/sr-lab/one && test -s rows.txt && cat rows.txt
    expect: |
      200
  - name: and what it left out
    run: cd /home/learner/lab/sr-lab/one && test -s indexes.txt && cat indexes.txt
    expect: |
      0
  - name: a name that is not there
    run: cd /home/learner/lab/sr-lab/one && test -s strict.txt && cat strict.txt
    expect: |
      pg_restore: error: table "nosuch" not found
solution: |
  cd /home/learner/lab/sr-lab/one
  rm -f ignored.txt rows.txt indexes.txt strict.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log shop.dump
  T=/home/learner/lab/sr-lab/one
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5812 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5812 PGDATABASE=postgres
  createdb shop
  psql -w -q -d shop -c "create schema app"
  psql -w -q -d shop -c "create table app.customer (id int primary key, name text not null)" -c "create table app.orders (id int primary key, customer_id int not null references app.customer(id), total numeric(10,2) not null)"
  psql -w -q -d shop -c "insert into app.customer select g, 'name ' || g from generate_series(1, 200) g" -c "insert into app.orders select g, 1 + (g % 200), (g % 97) + 0.5 from generate_series(1, 500) g"
  pg_dump -d shop -F c -f shop.dump
  createdb bare
  pg_restore -d bare -t customer shop.dump 2>&1 | awk '/errors ignored/ {print $NF}' > ignored.txt
  createdb prepared
  psql -w -q -d prepared -c "create schema app"
  pg_restore -d prepared -t customer shop.dump
  psql -w -d prepared -tAq -c "select count(*) from app.customer" > rows.txt
  psql -w -d prepared -tAq -c "select count(*) from pg_indexes where schemaname = 'app' and tablename = 'customer'" > indexes.txt
  pg_restore -d prepared --strict-names -t nosuch shop.dump 2> strict.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: sr-list
title: "A list file, edited"
goal: |
  In this folder, build a cluster on port 5813 with autovacuum off, create a database called shop in it with a schema called app holding a customer table of 200 rows with a primary key, a schema called audit holding a log table of 50 rows with a primary key, and dump it in custom format into shop.dump. Save the listing as full.list and then write four files.

  1. `entries.txt` -- how many entries the listing holds, the number only.
  2. `withkey.txt` -- after restoring the customer table from a list file holding only its schema, its table, its data and its constraint, the row count on the first line and the name of its index on the second.
  3. `nodata.txt` -- the row count after the same list file with the data line commented out, the number only.
  4. `noaudit.txt` -- how many tables are in the app and audit schemas after a restore from the listing with every audit line removed, the number only.
folder: /home/learner/lab/sr-lab/list
setup: |
  mkdir -p /home/learner/lab/sr-lab/list
  rm -f /home/learner/lab/sr-lab/list/entries.txt /home/learner/lab/sr-lab/list/withkey.txt /home/learner/lab/sr-lab/list/nodata.txt /home/learner/lab/sr-lab/list/noaudit.txt
  if [ -f /home/learner/lab/sr-lab/list/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/sr-lab/list/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'An entry line in the listing starts with a digit, and the header lines start with a semicolon.'
  - 'grep with a few alternatives is enough to build a four line list file out of the full one.'
  - 'A semicolon in front of a line comments it out, and sed can put one there.'
  - 'pg_tables has a schemaname column, and the count wanted is over both schemas.'
checks:
  - name: how many entries
    run: cd /home/learner/lab/sr-lab/list && test -s entries.txt && cat entries.txt
    expect: |
      8
  - name: the table with its key
    run: cd /home/learner/lab/sr-lab/list && test -s withkey.txt && cat withkey.txt
    expect: |
      200
      customer_pkey
  - name: the same list without the rows
    run: cd /home/learner/lab/sr-lab/list && test -s nodata.txt && cat nodata.txt
    expect: |
      0
  - name: and everything except one schema
    run: cd /home/learner/lab/sr-lab/list && test -s noaudit.txt && cat noaudit.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/sr-lab/list
  rm -f entries.txt withkey.txt nodata.txt noaudit.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log shop.dump full.list cust.list nodata.list noaudit.list
  T=/home/learner/lab/sr-lab/list
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5813 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5813 PGDATABASE=postgres
  createdb shop
  psql -w -q -d shop -c "create schema app" -c "create schema audit"
  psql -w -q -d shop -c "create table app.customer (id int primary key, name text not null)" -c "create table audit.log (id int primary key, what text not null)"
  psql -w -q -d shop -c "insert into app.customer select g, 'name ' || g from generate_series(1, 200) g" -c "insert into audit.log select g, 'event ' || g from generate_series(1, 50) g"
  pg_dump -d shop -F c -f shop.dump
  pg_restore -l shop.dump > full.list
  grep -c '^[0-9]' full.list > entries.txt
  grep -E 'SCHEMA - app|TABLE app customer|TABLE DATA app customer|CONSTRAINT app customer' full.list > cust.list
  createdb one
  pg_restore -d one -L cust.list shop.dump
  psql -w -d one -tAq -c "select count(*) from app.customer" > withkey.txt
  psql -w -d one -tAq -c "select indexname from pg_indexes where schemaname = 'app' and tablename = 'customer'" >> withkey.txt
  sed -E 's/^(.*TABLE DATA app customer.*)/;\1/' cust.list > nodata.list
  createdb two
  pg_restore -d two -L nodata.list shop.dump
  psql -w -d two -tAq -c "select count(*) from app.customer" > nodata.txt
  grep -v ' audit ' full.list > noaudit.list
  createdb three
  pg_restore -d three -L noaudit.list shop.dump
  psql -w -d three -tAq -c "select count(*) from pg_tables where schemaname in ('app', 'audit')" > noaudit.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: sr-data
title: "Rows only, and the keys in the way"
goal: |
  In this folder, build a cluster on port 5814 with autovacuum off, create a database called shop in it with a customer table of 200 rows and an orders table of 500 rows with a primary key, an index on its date and a foreign key to the customers, and dump it in custom format into shop.dump. Then write four files.

  1. `twice.txt` -- the exit status of a data-only restore of the orders table into a restored copy that already holds those rows on the first line, and the name of the constraint in the error on the second.
  2. `fk.txt` -- how many rows that same restore loads when both tables have been emptied first, the number only.
  3. `disabled.txt` -- the orders count on the first line and the customers count on the second after the same restore with triggers disabled.
  4. `sections.txt` -- into a fresh database, the row count after a pre-data restore followed by a data restore on the first line, and the number of indexes on the orders table after the post-data restore on the second.
folder: /home/learner/lab/sr-lab/data
setup: |
  mkdir -p /home/learner/lab/sr-lab/data
  rm -f /home/learner/lab/sr-lab/data/twice.txt /home/learner/lab/sr-lab/data/fk.txt /home/learner/lab/sr-lab/data/disabled.txt /home/learner/lab/sr-lab/data/sections.txt
  if [ -f /home/learner/lab/sr-lab/data/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/sr-lab/data/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The exit status has to be read on the same line as the command that produced it.'
  - 'The constraint name is inside the error line, and grep -o can take it out.'
  - 'A data-only restore adds rows, so the table has to be emptied before each attempt that expects a count.'
  - 'The three sections are named pre-data, data and post-data.'
checks:
  - name: the same rows twice
    run: cd /home/learner/lab/sr-lab/data && test -s twice.txt && cat twice.txt
    expect: |
      1
      orders_pkey
  - name: the parent that was not there
    run: cd /home/learner/lab/sr-lab/data && test -s fk.txt && cat fk.txt
    expect: |
      0
  - name: with the triggers off
    run: cd /home/learner/lab/sr-lab/data && test -s disabled.txt && cat disabled.txt
    expect: |
      500
      0
  - name: and the sections in order
    run: cd /home/learner/lab/sr-lab/data && test -s sections.txt && cat sections.txt
    expect: |
      500
      2
solution: |
  cd /home/learner/lab/sr-lab/data
  rm -f twice.txt fk.txt disabled.txt sections.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log shop.dump
  T=/home/learner/lab/sr-lab/data
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5814 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5814 PGDATABASE=postgres
  createdb shop
  psql -w -q -d shop -c "create table customer (id int primary key, name text not null)" -c "create table orders (id int primary key, customer_id int not null references customer(id), placed date not null)"
  psql -w -q -d shop -c "create index orders_placed on orders (placed)"
  psql -w -q -d shop -c "insert into customer select g, 'name ' || g from generate_series(1, 200) g" -c "insert into orders select g, 1 + (g % 200), '2025-01-01'::date + (g % 300) from generate_series(1, 500) g"
  pg_dump -d shop -F c -f shop.dump
  createdb copy
  pg_restore -d copy shop.dump
  pg_restore -d copy -a -t orders shop.dump > twice.out 2>&1; echo "$?" > twice.txt
  grep -o 'orders_pkey' twice.out | head -1 >> twice.txt
  psql -w -q -d copy -c "truncate orders, customer"
  pg_restore -d copy -a -t orders shop.dump > fk.out 2>&1
  psql -w -d copy -tAq -c "select count(*) from orders" > fk.txt
  pg_restore -d copy -a --disable-triggers -t orders shop.dump
  psql -w -d copy -tAq -c "select count(*) from orders" > disabled.txt
  psql -w -d copy -tAq -c "select count(*) from customer" >> disabled.txt
  createdb staged
  pg_restore -d staged --section=pre-data shop.dump
  pg_restore -d staged --section=data shop.dump
  psql -w -d staged -tAq -c "select count(*) from orders" > sections.txt
  pg_restore -d staged --section=post-data shop.dump
  psql -w -d staged -tAq -c "select count(*) from pg_indexes where tablename = 'orders'" >> sections.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
