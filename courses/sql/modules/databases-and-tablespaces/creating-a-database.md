---
id: creating-a-database
title: "Creating a database"
summary: "A database is the outermost container PostgreSQL has: its own schemas, its own catalog, its own directory on disk, and no way to join across to another one. Creating it is a file copy of a template, which is why the encoding, the locale and everything already installed come from whichever template you name."
minutes: 40
objectives:
  - Read the four databases initdb leaves behind, and every column that describes them
  - Create a database and read its owner, encoding, collation, tablespace and limits back
  - Hit the refusal that proves a database is a hard boundary, not a namespace
  - See that a database is a directory named after its oid
  - Watch a table added to template1 appear in the next database created
  - Say why template0 refuses connections and when you must use it as the parent
  - Pick an encoding and a locale, and read the mismatch error when they disagree
  - Use the libc, builtin and ICU locale providers, and watch the sort order change
  - Keep people out with CONNECTION LIMIT and ALLOW_CONNECTIONS, and find the hole
  - Drop a database that is in use, in a transaction, and while connected to it
sources:
  - title: "PostgreSQL CREATE DATABASE"
    url: https://www.postgresql.org/docs/18/sql-createdatabase.html
  - title: "PostgreSQL Managing Databases"
    url: https://www.postgresql.org/docs/18/managing-databases.html
resources:
  - title: "PostgreSQL DROP DATABASE"
    url: https://www.postgresql.org/docs/18/sql-dropdatabase.html
    kind: reference
  - title: "PostgreSQL pg_database"
    url: https://www.postgresql.org/docs/18/catalog-pg-database.html
    kind: reference
  - title: "PostgreSQL locale support"
    url: https://www.postgresql.org/docs/18/locale.html
    kind: reference
  - title: "MySQL CREATE DATABASE"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-database.html
    kind: reference
---

Everything in this course so far has happened inside one database. Tables, views, indexes and
transactions all live in it, and the word "database" was doing no work: there was only one, and
connecting to the server meant connecting to it.

That is not actually how a PostgreSQL server is arranged. One running server - a *cluster*, in the
documentation's word, one set of processes and one directory on disk - holds several databases, and a
connection picks exactly one of them and stays there. The databases share the server's memory, its
WAL, its background workers, its roles and its tablespaces. They share nothing else. A query cannot
read a table in another database, a transaction cannot span two, and the catalog you read with
`information_schema` or `pg_class` describes the one you are connected to and no other.

This lesson creates databases and takes them apart: what a new one inherits, from where, and what
each of the half dozen properties on it actually does.

Start with what is already there. The lab's server was set up with `initdb`, which leaves four
databases behind, and psql's list command prints them with the properties worth seeing first.

```console runnable
$ psql -tA -F '|' -c "select current_database(), current_user"
learner|learner
$ psql -c "\l"
                                                 List of databases
   Name    |  Owner   | Encoding | Locale Provider | Collate |  Ctype  | Locale | ICU Rules |   Access privileges
-----------+----------+----------+-----------------+---------+---------+--------+-----------+-----------------------
 learner   | learner  | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           |
 postgres  | postgres | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           |
 template0 | postgres | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           | =c/postgres          +
           |          |          |                 |         |         |        |           | postgres=CTc/postgres
 template1 | postgres | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           | =c/postgres          +
           |          |          |                 |         |         |        |           | postgres=CTc/postgres
(4 rows)
$ psql -tA -F '|' -c "select datname, pg_encoding_to_char(encoding), datcollate, datlocprovider, datistemplate, datallowconn, datconnlimit from pg_database order by datname"
learner|UTF8|C.UTF-8|c|f|t|-1
postgres|UTF8|C.UTF-8|c|f|t|-1
template0|UTF8|C.UTF-8|c|t|f|-1
template1|UTF8|C.UTF-8|c|t|t|-1
```

Four databases, two of which you have never used. Read the columns in the order psql prints them.

`learner` is the lab database, owned by the `learner` role, and it is the one every lesson so far has
connected to. `postgres` is a convention, not a requirement: tools that need to connect somewhere
before they know which database they want - `createdb` and `dropdb` among them - connect to
`postgres`, because something has to exist and you should not have to guess a name. It is an ordinary
empty database, and deleting it breaks those tools and nothing else.

`template0` and `template1` are the parents. Every `CREATE DATABASE` is a copy of an existing
database, and if you do not say which, you get `template1`. The `datistemplate` column is what makes
a database eligible to be copied by a non-superuser and what protects it from being dropped;
`datallowconn` is why `template0` shows `f` where the other three show `t`.

The catalog read spells out the rest. `pg_encoding_to_char(encoding)` turns the stored integer into
the name `UTF8`. `datcollate` is the collation the server uses to sort text in this database;
`datlocprovider` is a single letter saying which library provides it - `c` for the operating system's
libc, `b` for the small one built into PostgreSQL, `i` for ICU. `datconnlimit` of `-1` means no limit
on concurrent connections.

Now make one. `CREATE DATABASE` takes a name and nothing else is required.

```console runnable
$ psql -c "CREATE DATABASE shop"
CREATE DATABASE
$ psql -tA -F '|' -c "select datname, (select rolname from pg_roles where oid = datdba), pg_encoding_to_char(encoding), datcollate, datistemplate, datallowconn, datconnlimit, (select spcname from pg_tablespace where oid = dattablespace) from pg_database where datname = 'shop'"
shop|learner|UTF8|C.UTF-8|f|t|-1|pg_default
```

The tag is the statement's name, and the row that comes back is every default the statement filled
in. The owner is `learner`, because the role that runs `CREATE DATABASE` owns what it creates. The
encoding, the collation and the locale provider are not defaults in the sense of being written in a
configuration file somewhere - they are `template1`'s, because the new database *is* a copy of
`template1`. `datistemplate` is `f`, so nobody can use `shop` as a parent and anybody who owns it can
drop it. `datallowconn` is `t`. `datconnlimit` is `-1`. The tablespace is `pg_default`, the one that
lives inside the data directory; putting a database somewhere else on disk is this module's own
later business.

Connect to it with `psql -d shop` and you are somewhere else entirely.

```console runnable
$ psql -d shop -tA -F '|' -c "select current_database(), current_schema, (select count(*) from information_schema.tables where table_schema = 'public')"
shop|public|0
$ psql -d shop -c "select count(*) from learner.public.pg_class" 2>&1 | head -3
ERROR:  cross-database references are not implemented: "learner.public.pg_class"
LINE 1: select count(*) from learner.public.pg_class
                             ^
```

`current_database()` says `shop`, `current_schema` says `public` - a brand new database has a `public`
schema and nothing in it, so `information_schema.tables` for that schema counts zero.

Then the refusal that defines the whole lesson. A three-part name in SQL is
`database.schema.table`, and PostgreSQL parses it, accepts the first part only when it names the
database you are already in, and otherwise says what it does not implement. There is no SQL you can
write, no privilege you can grant and no setting you can turn on that lets one query read two
databases. If two sets of tables need to be joined, they belong in two schemas of one database, not
in two databases - which is why the schema, not the database, is the unit people usually want. (The
exception is a foreign data wrapper: `postgres_fdw` opens a second connection to the other database
and makes its tables look local. That is a second connection doing the work, not a cross-database
query, and it belongs to the [[extensions]] module.)

The hard boundary is not an abstraction. A database is a directory.

```console runnable
$ psql -d shop -tA -F '|' -c "select current_setting('data_directory'), (select count(*) from pg_ls_dir('base') d join pg_database p on d = p.oid::text)"
/var/lib/postgresql/18/main|5
```

`pg_ls_dir` is a superuser function that lists a directory under the data directory, and `base` is
where databases live. Every entry in it is named after a row in `pg_database` - the directory's name
is the database's `oid` as text - and joining the two counts five: the four from `initdb` plus `shop`.
Inside such a directory are the files of that database's tables, named after their own oids. This is
why `CREATE DATABASE` is fast and why it is a copy: the server makes a directory and copies the
template's files into it.

Copies have a consequence people discover by accident. Whatever is in the template at the moment you
copy it is in the new database afterwards, and whatever you add to the template later is not.

```console runnable
$ psql -d template1 -c "CREATE TABLE audit_note (id int, note text)"
CREATE TABLE
$ psql -c "CREATE DATABASE shop_new"
CREATE DATABASE
$ psql -d shop_new -tAc "select count(*) from audit_note"
0
$ psql -d shop -tAc "select count(*) from audit_note" 2>&1 | head -2
ERROR:  relation "audit_note" does not exist
LINE 1: select count(*) from audit_note
```

A table created in `template1`, a database created after that, and the table is there - empty,
because the copy copied its zero rows too. `shop` was created before the table existed and does not
have it; the error names the relation and points at the line. Extensions, functions, roles'
default privileges and search path settings all behave the same way, and installing an extension into
`template1` so that every new database has it is the subject of the next lesson.

That is also the reason there are two templates instead of one. `template1` is the one you are
expected to customise. `template0` is the one that must stay exactly as `initdb` made it, so there is
always a pristine parent available - and the way PostgreSQL keeps it that way is to refuse
connections to it at all.

```console runnable
$ psql -d template0 -c "select 1" 2>&1 | head -2
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  database "template0" is not currently accepting connections
$ psql -c "CREATE DATABASE shop_bare TEMPLATE template0"
CREATE DATABASE
$ psql -d shop_bare -tAc "select count(*) from audit_note" 2>&1 | head -2
ERROR:  relation "audit_note" does not exist
LINE 1: select count(*) from audit_note
$ psql -d template1 -q -c "DROP TABLE audit_note"
```

The connection failure is not an SQL error. It comes from the server during startup of the session,
psql reports it with the socket it tried, and the word is `FATAL`: `database "template0" is not
currently accepting connections`. `datallowconn` is `f` and that is the entire mechanism. You cannot
connect, so you cannot change anything, so it stays pristine.

Copying it works even though connecting to it does not, and `shop_bare` therefore has no
`audit_note`: `template0` never saw it.

Then the `DROP TABLE` puts `template1` back the way it was, which is a habit worth having - a stray
table in `template1` is a stray table in every database anybody creates from now on.

So far the encoding and the locale came along with the template. Choosing them yourself is where
`template0` stops being trivia and becomes the only workable parent.

```console runnable
$ psql -c "CREATE DATABASE latin_shop ENCODING 'LATIN1'" 2>&1 | head -3
ERROR:  encoding "LATIN1" does not match locale "C.UTF-8"
DETAIL:  The chosen LC_CTYPE setting requires encoding "UTF8".
$ psql -c "CREATE DATABASE latin_shop TEMPLATE template0 ENCODING 'LATIN1' LC_COLLATE 'C' LC_CTYPE 'C'"
CREATE DATABASE
$ psql -tA -F '|' -c "select datname, pg_encoding_to_char(encoding), datcollate, datctype, datlocprovider from pg_database where datname = 'latin_shop'"
latin_shop|LATIN1|C|C|c
```

The first statement asks for `LATIN1` and keeps the inherited locale, and PostgreSQL refuses: the
`ERROR` names the encoding, the `DETAIL` names the setting that disagrees and what it requires. A
locale of `C.UTF-8` is a promise about how bytes decode, and `LATIN1` is a different promise. They
cannot both describe one database.

Say both and it works - but only from `template0`. From `template1` the server would also have to
believe that `template1`'s existing contents are valid `LATIN1`, and it refuses on principle unless
the parent is the pristine one. Hence the shape of that second statement: `TEMPLATE template0`,
then `ENCODING`, then `LC_COLLATE` and `LC_CTYPE` set to `C`, the locale that sorts by byte value and
is compatible with every encoding.

The row back shows all four decisions: encoding `LATIN1`, collate `C`, ctype `C`, provider `c` for
libc.

`C` and `C.UTF-8` are libc locales, and libc is one of three providers PostgreSQL 18 can use. The
other two are worth knowing because the locale is not a label - it decides the answers queries give.

```console runnable
$ psql -c "CREATE DATABASE builtin_shop TEMPLATE template0 LOCALE_PROVIDER builtin BUILTIN_LOCALE 'C'"
CREATE DATABASE
$ psql -tA -F '|' -c "select datname, datlocprovider, datcollate, datlocale from pg_database where datname = 'builtin_shop'"
builtin_shop|b|C.UTF-8|C
```

`LOCALE_PROVIDER builtin` with `BUILTIN_LOCALE 'C'` gives provider `b`: a locale implemented inside
PostgreSQL itself, with exactly the semantics of `C` - sort by byte value, ASCII-only case rules -
and the advantage that it cannot change when the operating system's libc is upgraded. `datcollate`
still reads `C.UTF-8` because that column keeps the libc names the database was built with;
`datlocale` is the column the builtin and ICU providers use, and it reads `C`.

ICU is the interesting one. It is a full Unicode collation library, and its locale names are
language tags.

```console runnable
$ psql -c "CREATE DATABASE icu_shop TEMPLATE template0 LOCALE_PROVIDER icu ICU_LOCALE 'de-DE' LOCALE 'C.UTF-8'"
CREATE DATABASE
$ psql -tA -F '|' -c "select datname, datlocprovider, datcollate, datlocale from pg_database where datname = 'icu_shop'"
icu_shop|i|C.UTF-8|de-DE
```

Provider `i`, and `datlocale` holds `de-DE`. Note that `LOCALE 'C.UTF-8'` was still required: ICU
provides the collation, but the database still needs libc's `LC_CTYPE` for the things ICU does not
do, so both get recorded.

Now watch what the choice actually buys. The same three strings, inserted into a table in each
database, sorted by the database's own collation.

```console runnable
$ psql -q -d shop -c "CREATE TABLE w (s text)" -c "INSERT INTO w VALUES ('apple'), ('Banana'), ('cherry')"
$ psql -q -d icu_shop -c "CREATE TABLE w (s text)" -c "INSERT INTO w VALUES ('apple'), ('Banana'), ('cherry')"
$ psql -d shop -tA -F '|' -c "select string_agg(s, ',' order by s), 'a' < 'B' from w"
Banana,apple,cherry|f
$ psql -d icu_shop -tA -F '|' -c "select string_agg(s, ',' order by s), 'a' < 'B' from w"
apple,Banana,cherry|t
$ psql -d shop -q -c "DROP TABLE w"
```

In the `C.UTF-8` database, `Banana,apple,cherry`: a capital B is byte 66 and a lowercase a is byte 97,
so every capitalised word sorts before every lowercase one, and `'a' < 'B'` is false. In the ICU
`de-DE` database, `apple,Banana,cherry`: ICU compares letters first and case only as a tiebreaker,
so the words come out in the order a person would expect them, and `'a' < 'B'` is true.

Nothing in those two queries differs. Same SQL, same rows, same types, different answer - because
sorting text is a property of the database, fixed when it was created. Which means `ORDER BY`,
`GROUP BY` on text, every comparison in a `WHERE` clause, every b-tree index on a text column and
every unique constraint over text depend on a decision made by whoever typed `CREATE DATABASE`. It
is not quite irrevocable - a column or a query can name a different collation explicitly, which is
the [[localization]] module's subject - but the database's own default cannot be changed afterwards.
To move `shop` to ICU you would create a new database and copy the data in.

There is one piece of collation maintenance you can do in place.

```console runnable
$ psql -c "ALTER DATABASE shop REFRESH COLLATION VERSION" 2>&1 | head -3
NOTICE:  version has not changed
ALTER DATABASE
```

When an operating system upgrade changes libc's collation rules, text indexes built under the old
rules can be subtly wrong - two strings that used to compare one way now compare the other, and a
b-tree that was sorted is no longer sorted. PostgreSQL records a collation version per database and
warns when they disagree. `REFRESH COLLATION VERSION` says "I have rebuilt my indexes, record the
new version"; here nothing has changed, and the `NOTICE` says so before the tag.

Two more clauses on `CREATE DATABASE` are worth a look. The first picks how the copy is made.

```console runnable
$ psql -c "CREATE DATABASE copy_shop TEMPLATE template0 STRATEGY = file_copy"
CREATE DATABASE
$ psql -c "CREATE DATABASE rsync_shop TEMPLATE template0 STRATEGY = rsync" 2>&1 | head -3
ERROR:  invalid create database strategy "rsync"
HINT:  Valid strategies are "wal_log" and "file_copy".
```

`STRATEGY = file_copy` is the old behaviour: copy the directory, and checkpoint before and after so
that crash recovery does not need the copied blocks in the WAL. `wal_log`, the default since
PostgreSQL 15, writes every copied block to the WAL instead - slower for a big template, but no
checkpoints, and the new database arrives on a replica properly. The invalid value is worth seeing
because the `HINT` is the list of what is accepted, which is how PostgreSQL usually documents an
enumerated option.

The second clause is the owner.

```console runnable
$ psql -q -c "CREATE ROLE shopkeeper"
$ psql -c "CREATE DATABASE shop_owned OWNER shopkeeper"
CREATE DATABASE
$ psql -tA -F '|' -c "select datname, (select rolname from pg_roles where oid = datdba), datacl from pg_database where datname in ('shop', 'shop_owned') order by datname"
shop|learner|
shop_owned|shopkeeper|
$ psql -tA -F '|' -c "select has_database_privilege('public', 'shop', 'CONNECT'), has_database_privilege('shopkeeper', 'shop_owned', 'CREATE')"
t|t
```

`OWNER shopkeeper` makes a role that cannot log in the owner of the database, which is the normal
arrangement: a group role owns the objects, and the login roles that need them are granted
membership. `datdba` holds the owner's oid and the subselect turns it into a name.

`datacl` is empty for both - and empty does not mean nobody has rights. A null ACL means the
built-in defaults apply, and the built-in default on a database is `CONNECT` and `TEMP` for everyone
plus everything for the owner. `has_database_privilege` is how you ask without parsing an ACL
string: `public` - the pseudo-role meaning everyone - may `CONNECT` to `shop`, and `shopkeeper` may
`CREATE` in `shop_owned`, which is the right to create schemas in it. The first `REVOKE` or `GRANT`
on the database is what makes `datacl` non-null, and that is the [[roles-and-security]] module's
work.

That default `CONNECT` for everyone is the hole in most people's mental model of a private database,
and the two per-database switches that look like they close it are worth testing properly. For that
you need somebody who is not a superuser, so create a login role with a password and connect over
TCP as that role.

```console runnable
$ psql -q -c "CREATE ROLE clerk LOGIN PASSWORD 'labpass'"
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U clerk -d shop -tA -F '|' -c "select current_user, current_database()"
clerk|shop
$ psql -c "ALTER DATABASE shop CONNECTION LIMIT 0"
ALTER DATABASE
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U clerk -d shop -tAc "select 1" 2>&1 | head -2
psql: error: connection to server at "127.0.0.1", port 5432 failed: FATAL:  too many connections for database "shop"
$ psql -d shop -tA -F '|' -c "select current_user, usesuper from pg_user where usename = current_user"
learner|t
$ psql -c "ALTER DATABASE shop CONNECTION LIMIT -1"
ALTER DATABASE
```

The first connection works: `clerk` has no privileges on anything in `shop`, but `CONNECT` was never
revoked, so the session opens and `current_user` and `current_database()` answer.

`CONNECTION LIMIT 0` then says no concurrent connections at all, and the next attempt dies before
any SQL runs: `FATAL: too many connections for database "shop"`. That is the limit doing its job.

And then the hole. The same limit, the same database, a superuser: `psql -d shop` connects anyway.
Connection limits do not apply to superusers - by design, so that the person who has to fix the
problem can still get in - and `usesuper` is `t` for `learner`, which is why every connection in this
lesson has worked without a password. A `CONNECTION LIMIT` keeps applications out of a database. It
is not a lock.

Setting it back to `-1` restores the default. The other switch is blunter.

```console runnable
$ psql -c "ALTER DATABASE shop WITH ALLOW_CONNECTIONS false"
ALTER DATABASE
$ psql -d shop -c "select 1" 2>&1 | head -2
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  database "shop" is not currently accepting connections
$ psql -c "ALTER DATABASE shop WITH ALLOW_CONNECTIONS true"
ALTER DATABASE
```

`ALLOW_CONNECTIONS false` is the same flag `template0` uses, and it stops superusers too: the
`FATAL` is the one `template0` gave, with `shop` in it. This is the switch to reach for when a
database must be taken out of service - before a restore, say, or while deciding whether to drop it -
and the only way back in is another database and an `ALTER DATABASE` from there. Turn it on while
connected to the database itself and the session you are in survives, because the flag is checked
when a connection starts.

The flag that makes a database a parent is the third of the three.

```console runnable
$ psql -c "ALTER DATABASE shop_bare WITH IS_TEMPLATE true"
ALTER DATABASE
$ psql -c "DROP DATABASE shop_bare" 2>&1 | head -2
ERROR:  cannot drop a template database
$ psql -c "CREATE DATABASE from_bare TEMPLATE shop_bare"
CREATE DATABASE
$ psql -q -c "ALTER DATABASE shop_bare WITH IS_TEMPLATE false" -c "DROP DATABASE from_bare"
```

`IS_TEMPLATE true` has two effects. Anybody who may connect to the database may now copy it, which
is how `CREATE DATABASE from_bare TEMPLATE shop_bare` works - and that is the real mechanism behind
"clone my test database", with no dump and no restore, just a file copy. And `DROP DATABASE` refuses
with `cannot drop a template database`, which is exactly the protection `template0` and `template1`
rely on. Turning the flag off makes the database droppable again.

There is one more thing `CREATE DATABASE` will not do, and it surprises people writing migration
scripts.

```console runnable
$ psql -c "BEGIN; CREATE DATABASE nope; COMMIT" 2>&1 | head -3
BEGIN
ERROR:  CREATE DATABASE cannot run inside a transaction block
```

`BEGIN` is accepted, and then the statement is refused outright. `CREATE DATABASE` copies directories
on disk, which no transaction can undo, so it cannot run inside one. The same is true of `DROP
DATABASE`, `CREATE TABLESPACE` and a handful of others. A migration tool that wraps everything in a
transaction - most of them do - cannot create a database, which is why creating the database is
nearly always a separate step outside the tool. See [[migrations]].

Dropping is where the rest of the refusals live.

```console runnable
$ psql -d shop -c "DROP DATABASE shop" 2>&1 | head -2
ERROR:  cannot drop the currently open database
$ (psql -d shop -c "select pg_sleep(30)" > /dev/null 2>&1 &) ; sleep 1
$ psql -c "DROP DATABASE shop" 2>&1 | head -3
ERROR:  database "shop" is being accessed by other users
DETAIL:  There is 1 other session using the database.
$ psql -c "DROP DATABASE shop WITH (FORCE)"
DROP DATABASE
$ psql -tAc "select count(*) from pg_database where datname = 'shop'"
0
```

Three attempts, three different outcomes. Connected to `shop`, dropping `shop` is refused: a drop
deletes the directory the session is reading from. From another database it is refused again, this
time because somebody else is in there - the `DETAIL` counts the sessions, and that background
`pg_sleep` is one of them. That second refusal does not come back instantly: the server waits about
five seconds for the other backends to go away before giving up, so a session that is just finishing
lets the drop through and a session that is sitting there does not. `WITH (FORCE)`, added in
PostgreSQL 13, terminates those sessions and then
drops the database; without it you get to hunt the connections down with `pg_terminate_backend`
yourself. The count afterwards is zero, and every table, view, index, schema and function that was in
`shop` went with it. There is no recycle bin.

The two command-line wrappers do the same work from a shell prompt.

```console runnable
$ createdb -e boutique
SELECT pg_catalog.set_config('search_path', '', false);
CREATE DATABASE boutique;
$ psql -tA -F '|' -c "select datname, pg_encoding_to_char(encoding), datcollate from pg_database where datname = 'boutique'"
boutique|UTF8|C.UTF-8
$ dropdb -e boutique
SELECT pg_catalog.set_config('search_path', '', false);
DROP DATABASE boutique;
$ psql -c "DROP DATABASE IF EXISTS boutique"
NOTICE:  database "boutique" does not exist, skipping
DROP DATABASE
```

`createdb` and `dropdb` are thin clients: they connect to the `postgres` database and send one
statement. `-e` echoes it, which is the fastest way to see what a flag turns into - here the
`set_config` psql-style preamble, then the bare `CREATE DATABASE boutique;`. Every clause this lesson
has used has a flag: `-O` for the owner, `-T` for the template, `-E` for the encoding,
`--locale-provider` and `--icu-locale` for the provider. The row back confirms the defaults came from
`template1` again.

`DROP DATABASE IF EXISTS` on something already gone gives the `NOTICE` and the tag rather than an
error, which is what makes it safe at the top of a script. More of these programs in
[[the-command-line-programs]].

Clean up and the cluster is back to the four databases it started with.

```console runnable
$ psql -q -c "DROP DATABASE shop_new" -c "DROP DATABASE shop_bare" -c "DROP DATABASE latin_shop" -c "DROP DATABASE builtin_shop" -c "DROP DATABASE icu_shop" -c "DROP DATABASE copy_shop" -c "DROP DATABASE shop_owned"
$ psql -q -c "DROP ROLE shopkeeper" -c "DROP ROLE clerk"
$ psql -tA -F '|' -c "select datname from pg_database order by datname"
learner
postgres
template0
template1
```

The other engines draw the line in two completely different places, and the vocabulary collides.

```console runnable
$ mysql -e "drop schema if exists shop_m; create database shop_m; show databases;" 2>&1 | head -8
Database
information_schema
learner
mysql
performance_schema
shop_m
sys
$ mysql -e "show create database shop_m;" 2>&1 | head -3
Database	Create Database
shop_m	CREATE DATABASE `shop_m` /*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci */ /*!80016 DEFAULT ENCRYPTION='N' */
$ mysql -B -N -e "select database()"
NULL
$ mysql shop_m -B -N -e "select database(), schema()"
shop_m	shop_m
$ mysql -e "drop schema shop_m;"
```

In MySQL, `CREATE DATABASE` and `CREATE SCHEMA` are the same statement - `schema` is documented as a
synonym for `database` - so what MySQL calls a database is what PostgreSQL calls a schema. There is
no outer container above it. `SHOW DATABASES` lists them alongside `information_schema`,
`performance_schema`, `mysql` and `sys`, and a query may join across them freely, because they are
namespaces in one catalog rather than separate catalogs. `SHOW CREATE DATABASE` prints the two things
that are actually per-database: the character set and the collation, the same two decisions
PostgreSQL records as encoding and collate. And `database()` returning `NULL` when no database was
named on the command line, then both `database()` and `schema()` returning `shop_m` when one was, is
the collision stated by MySQL itself: the two functions are aliases.

SQLite goes the other way. A database is a file, and the connection opens one.

```console runnable
$ rm -f /home/learner/lab/one.db /home/learner/lab/two.db
$ sqlite3 /home/learner/lab/one.db "create table t (a int); insert into t values (1), (2); select count(*) from t;"
2
$ sqlite3 /home/learner/lab/one.db -cmd "attach '/home/learner/lab/two.db' as two" "create table two.t (b int); insert into two.t values (9); select (select count(*) from main.t), (select count(*) from two.t);"
2|1
$ sqlite3 /home/learner/lab/one.db -cmd "attach '/home/learner/lab/two.db' as two" -cmd ".databases" "select 1"
main: /home/learner/lab/one.db r/w
two: /home/learner/lab/two.db r/w
1
$ sqlite3 /home/learner/lab/one.db ".databases"
main: /home/learner/lab/one.db r/w
$ sqlite3 /home/learner/lab/one.db "select count(*) from two.t" 2>&1 | head -2
Error: in prepare, no such table: two.t
$ rm -f /home/learner/lab/one.db /home/learner/lab/two.db
```

`ATTACH DATABASE` adds a second file to the current connection under a name, and then the two really
can be queried together - `main.t` and `two.t` in one statement, with cross-file joins, and
transactions that span both. That is the one thing PostgreSQL will not do, and SQLite does it because
both files are read by the same process, with no server and no second connection involved.

What it does not do is remember. The `.databases` command inside the attaching session lists both;
a new `sqlite3` invocation lists only `main`, and `two.t` is gone - `no such table`. An attachment
belongs to a connection, not to a file, which is the mirror image of PostgreSQL's arrangement, where
the database is permanent and the connection picks one.

So, the shape of it. A PostgreSQL cluster holds databases; a database holds schemas; a schema holds
tables. The connection fixes the database and cannot cross it. Creating a database copies a template,
which is why its encoding, its collation, its extensions and its contents come from whichever
template you named, and why `template0` exists for the cases where you need the encoding and the
locale to be yours. The properties that matter afterwards are the owner, the connection limit, the
`allow_connections` flag and the template flag, and of those only the last two actually keep anybody
out. Everything else about the layout - which schemas, which tablespaces, which search path - is the
rest of this module.

```quiz
id: db-template
question: "CREATE DATABASE shop is run with no other clauses. Where do its encoding, its collation and its contents come from?"
options:
  - text: From template1, because a database is created by copying one and template1 is the default parent
    correct: true
  - text: From postgresql.conf, which holds the defaults for new databases
    correct: false
  - text: From the server's own locale environment, read fresh at CREATE DATABASE time
    correct: false
  - text: From template0, which is the pristine parent every new database starts from
    correct: false
explain: "Every CREATE DATABASE copies an existing database. Without a TEMPLATE clause that database is template1, so whatever encoding, collation, extensions and tables template1 has are what the new database starts with."
```
```quiz
id: db-template0
question: "Why does template0 refuse connections?"
options:
  - text: So that it cannot be modified, which keeps one pristine parent available for databases that need a different encoding or locale
    correct: true
  - text: Because it is a dump rather than a real database, and connecting to it would corrupt it
    correct: false
  - text: Because its files are read-only on disk and a session needs to write to its catalog
    correct: false
  - text: To stop two CREATE DATABASE statements copying it at once
    correct: false
explain: "datallowconn is false on template0 and that is the whole mechanism. You cannot connect, so you cannot change it, so it stays exactly as initdb made it - which is what makes it the only acceptable parent when you are choosing an encoding and a locale yourself."
```
```quiz
id: db-cross
question: "A session connected to shop runs select count(*) from learner.public.orders. What happens?"
options:
  - text: An error saying cross-database references are not implemented
    correct: true
  - text: It works, because the three-part name is standard SQL
    correct: false
  - text: It works if the role has CONNECT on the other database
    correct: false
  - text: An error saying the relation does not exist
    correct: false
explain: "PostgreSQL parses the three-part name and accepts the first part only when it names the current database. There is no privilege and no setting that makes a query read two databases - that is what a foreign data wrapper is for, and it works by opening a second connection."
```
```quiz
id: db-encoding
question: "CREATE DATABASE latin_shop ENCODING 'LATIN1' fails against a UTF8 template with a message about the locale. What fixes it?"
options:
  - text: Naming template0 as the template and giving a compatible LC_COLLATE and LC_CTYPE, such as C
    correct: true
  - text: Setting client_encoding to LATIN1 before running the statement
    correct: false
  - text: Running ALTER DATABASE latin_shop SET ENCODING after creating it with the default
    correct: false
  - text: Granting the role the right to choose an encoding
    correct: false
explain: "An encoding and a locale are two halves of one decision, and a C.UTF-8 locale requires UTF8. Both have to be given together, and PostgreSQL only trusts that the copied contents are valid in the new encoding when the parent is template0."
```
```quiz
id: db-locale
question: "Two databases hold the same three strings. One sorts them Banana, apple, cherry and the other apple, Banana, cherry. What differs, and can it be changed afterwards?"
options:
  - text: The collation the database was created with, and no - the default cannot be altered after creation
    correct: true
  - text: The client encoding of the two sessions, and yes - set client_encoding
    correct: false
  - text: The ORDER BY clauses, which must name different collations
    correct: false
  - text: The locale provider, and yes - ALTER DATABASE SET LOCALE_PROVIDER switches it
    correct: false
explain: "A byte-order C locale puts every capital before every lowercase letter; an ICU language locale compares letters first and case as a tiebreaker. The database's default collation is fixed at creation, so changing it means creating another database and copying the data over - though a column or a query can always name a collation explicitly."
```
```quiz
id: db-connlimit
question: "ALTER DATABASE shop CONNECTION LIMIT 0 is set. Who can still connect?"
options:
  - text: Superusers, because connection limits do not apply to them
    correct: true
  - text: Nobody, which is what makes it the way to take a database out of service
    correct: false
  - text: The database owner only
    correct: false
  - text: Anybody already holding a connection, and nobody new
    correct: false
explain: "The limit is checked for ordinary roles and skipped for superusers by design, so that whoever has to fix the problem can still get in. A connection limit keeps applications out. ALLOW_CONNECTIONS false is the switch that stops everyone."
```
```quiz
id: db-istemplate
question: "What does ALTER DATABASE x WITH IS_TEMPLATE true change?"
options:
  - text: Anybody who may connect to x may now copy it with CREATE DATABASE, and DROP DATABASE refuses until the flag is off
    correct: true
  - text: It makes x read-only, so its contents cannot drift from the copies made of it
    correct: false
  - text: It stops connections to x, the way template0 is protected
    correct: false
  - text: It marks x for use by createdb only, not by CREATE DATABASE
    correct: false
explain: "The flag does two things - it allows the copy and it blocks the drop. Together they are the protection template0 and template1 rely on, and the flag is also the cheapest way to clone a test database, since a copy is a file copy and not a dump and restore."
```
```quiz
id: db-txn
question: "A migration tool wraps every step in BEGIN and COMMIT. Its step runs CREATE DATABASE. What happens?"
options:
  - text: An error saying CREATE DATABASE cannot run inside a transaction block
    correct: true
  - text: It works, and a rollback would delete the new database
    correct: false
  - text: It works, and a rollback would leave the new database behind
    correct: false
  - text: It works only if the transaction is the first thing in the session
    correct: false
explain: "Creating a database copies directories on disk, which no rollback can undo, so the statement refuses to run in a transaction at all. DROP DATABASE and CREATE TABLESPACE are the same, which is why creating a database is nearly always a step outside the migration tool."
```
```quiz
id: db-drop
question: "DROP DATABASE shop is refused with a detail counting one other session. What does WITH (FORCE) do?"
options:
  - text: Terminates the other sessions and then drops the database
    correct: true
  - text: Drops the database and leaves the other sessions reading the deleted files
    correct: false
  - text: Waits for the other sessions to finish and then drops the database
    correct: false
  - text: Drops the database but keeps its directory on disk until the server restarts
    correct: false
explain: "FORCE terminates the backends connected to the database first, the way pg_terminate_backend would, and then performs the drop. Without it you get to find and terminate those connections yourself, and anything reconnecting in the gap starts the wait again."
```

```mistakes
- mistake: "Using a database where a schema was wanted"
  fix: "Two databases cannot be joined, cannot share a transaction, and need two connections and two pools. If the tables ever have to be queried together, make them two schemas of one database - the schema is the unit people usually mean when they say database."
- mistake: "Customising template1 and forgetting it is the default parent"
  fix: "A table, an extension or a search_path setting left in template1 is in every database anybody creates from then on. Install deliberately, and put template1 back when the experiment is over."
- mistake: "Expecting a new database to get its encoding from the server or the environment"
  fix: "It gets it from the template, which is why asking for an encoding that disagrees with the inherited locale is refused. Name template0 and give the encoding and both locale settings together."
- mistake: "Planning to change the collation later"
  fix: "The database default is fixed at creation. Changing it means a new database and a data copy, so the sort order a text index and a unique constraint depend on is decided by whoever first typed CREATE DATABASE. Decide it on purpose."
- mistake: "Treating CONNECTION LIMIT as a lock"
  fix: "Superusers walk straight past it and existing sessions are unaffected. It is a cap on application connections. ALLOW_CONNECTIONS false is the one that stops everybody, including you."
- mistake: "Assuming an empty datacl means a private database"
  fix: "A null ACL means the built-in defaults apply, and the default on a database is CONNECT and TEMP for PUBLIC. Any role that can authenticate can open a session there until that grant is revoked."
- mistake: "Dropping the postgres database because nothing uses it"
  fix: "createdb, dropdb and several other tools connect to it when they have no other database to connect to. It is an ordinary empty database, and removing it breaks those programs and nothing else - which is usually enough."
- mistake: "Putting CREATE DATABASE in a migration"
  fix: "Migration tools run steps in transactions and the statement refuses to run in one. Create the database in the provisioning step, outside the tool, and let the migrations run inside it."
- mistake: "Reaching for WITH (FORCE) by reflex"
  fix: "It terminates every session in the database without asking what they were doing. On a database somebody is working in, find out whose connections they are first - the detail line counts them, and pg_stat_activity names them."
- mistake: "Thinking a drop is recoverable"
  fix: "DROP DATABASE deletes the directory and everything in it, with no recycle bin and no undo. The protection is IS_TEMPLATE while it matters, a backup before it stops mattering, and reading the name twice."
```

## Practice

```task
id: xd-create
title: "A database with an owner and a locale of its own"
goal: |
  Work in `/home/learner/lab/databases/create`. Nothing exists yet.

  Create a role called `xd_owner` that cannot log in, then create a database called `xd_shop` that
  belongs to it, built from `template0` with the ICU locale provider, the ICU locale `de-DE` and
  `LOCALE 'C.UTF-8'`.

  Then prove three things about it. Read its catalog row. Put the three strings `apple`, `Banana` and
  `cherry` in a table there and sort them, which is the ICU locale's visible effect. And from inside
  `xd_shop`, try to count rows in `learner.public.pg_class` to see what the boundary between two
  databases actually is.

  Write four files:

  1. `row.txt`: one line, `datname`, the owner's name, `datlocprovider` and `datlocale`, pipe separated.
  2. `order.txt`: one line, the three strings sorted by the database's own collation, comma separated.
  3. `boundary.txt`: one line, the part of the refusal that names what is not implemented, with no
     relation name and no ERROR prefix.
  4. `tablespace.txt`: one line, the name of the tablespace the new database landed in.
folder: /home/learner/lab/databases/create
setup: |
  mkdir -p /home/learner/lab/databases/create
  rm -f /home/learner/lab/databases/create/*.txt
  psql -q -c "DROP DATABASE IF EXISTS xd_shop" 2>/dev/null
  psql -q -c "DROP ROLE IF EXISTS xd_owner" 2>/dev/null
hints:
  - "CREATE DATABASE takes OWNER, TEMPLATE, LOCALE_PROVIDER, ICU_LOCALE and LOCALE in one clause list."
  - "datdba holds an oid; a subselect against pg_roles turns it into a name, and so does dattablespace against pg_tablespace."
  - "grep -o prints just the matching text, which is the easy way to keep one phrase out of an error line."
checks:
  - name: The database belongs to the role and carries the ICU locale
    run: cd /home/learner/lab/databases/create && test -s row.txt && cat row.txt
    expect: "xd_shop|xd_owner|i|de-DE"
  - name: And sorts text the way the locale says
    run: cd /home/learner/lab/databases/create && test -s order.txt && cat order.txt
    expect: "apple,Banana,cherry"
  - name: The boundary between two databases
    run: cd /home/learner/lab/databases/create && test -s boundary.txt && cat boundary.txt
    expect: "cross-database references are not implemented"
  - name: The files landed in the default tablespace
    run: cd /home/learner/lab/databases/create && test -s tablespace.txt && cat tablespace.txt
    expect: "pg_default"
solution: |
  cd /home/learner/lab/databases/create
  psql -q -c "CREATE ROLE xd_owner"
  psql -q -c "CREATE DATABASE xd_shop OWNER xd_owner TEMPLATE template0 LOCALE_PROVIDER icu ICU_LOCALE 'de-DE' LOCALE 'C.UTF-8'"
  psql -q -tA -F '|' -c "select datname, (select rolname from pg_roles where oid = datdba), datlocprovider, datlocale from pg_database where datname = 'xd_shop'" > row.txt
  psql -q -d xd_shop -c "CREATE TABLE w (s text)"
  psql -q -d xd_shop -c "INSERT INTO w VALUES ('apple'), ('Banana'), ('cherry')"
  psql -q -d xd_shop -tAc "select string_agg(s, ',' order by s) from w" > order.txt
  psql -d xd_shop -c "select count(*) from learner.public.pg_class" 2>&1 | grep -o "cross-database references are not implemented" > boundary.txt
  psql -q -tAc "select (select spcname from pg_tablespace where oid = dattablespace) from pg_database where datname = 'xd_shop'" > tablespace.txt
  cat row.txt order.txt boundary.txt tablespace.txt
```

```task
id: xd-template
title: "A database of your own as a template"
goal: |
  Work in `/home/learner/lab/databases/template`. Nothing exists yet.

  Build a template by hand. Create a database called `xd_tpl`, put a table `seed (id int)` in it with
  three rows, and mark the database as a template.

  Then show what the flag does. Try to drop `xd_tpl` and keep the refusal. Create `xd_kid` from it and
  count the rows that came along. Add a fourth row to `xd_tpl` afterwards and compare the two counts,
  which is how a copy differs from a link. Finally take connections away from `xd_tpl` with
  `ALLOW_CONNECTIONS false` and try to connect.

  Write four files:

  1. `drop.txt`: one line, the message the drop was refused with, without the ERROR prefix.
  2. `kid.txt`: one line, the number of rows `xd_kid` inherited.
  3. `split.txt`: one line, the row count in `xd_kid` and then in `xd_tpl` after the fourth row, pipe
     separated.
  4. `conn.txt`: one line, the part of the connection failure that says what the database is not doing.
folder: /home/learner/lab/databases/template
setup: |
  mkdir -p /home/learner/lab/databases/template
  rm -f /home/learner/lab/databases/template/*.txt
  psql -q -c "DROP DATABASE IF EXISTS xd_kid" 2>/dev/null
  psql -q -c "ALTER DATABASE xd_tpl WITH IS_TEMPLATE false ALLOW_CONNECTIONS true" 2>/dev/null
  psql -q -c "DROP DATABASE IF EXISTS xd_tpl" 2>/dev/null
hints:
  - "ALTER DATABASE x WITH IS_TEMPLATE true takes the flag on and off; the same statement takes ALLOW_CONNECTIONS."
  - "A connection failure is not an SQL error - psql prints it on stderr, so redirect it before grepping."
  - "grep -o keeps one phrase out of a longer line, and sed -e 's/^ERROR:  //' takes a prefix off."
checks:
  - name: A template database refuses to be dropped
    run: cd /home/learner/lab/databases/template && test -s drop.txt && cat drop.txt
    expect: "cannot drop a template database"
  - name: The child inherited the rows
    run: cd /home/learner/lab/databases/template && test -s kid.txt && cat kid.txt
    expect: "3"
  - name: A copy is a copy, not a link
    run: cd /home/learner/lab/databases/template && test -s split.txt && cat split.txt
    expect: "3|4"
  - name: And connections can be taken away
    run: cd /home/learner/lab/databases/template && test -s conn.txt && cat conn.txt
    expect: "is not currently accepting connections"
solution: |
  cd /home/learner/lab/databases/template
  psql -q -c "CREATE DATABASE xd_tpl"
  psql -q -d xd_tpl -c "CREATE TABLE seed (id int)"
  psql -q -d xd_tpl -c "INSERT INTO seed VALUES (1), (2), (3)"
  psql -q -c "ALTER DATABASE xd_tpl WITH IS_TEMPLATE true"
  psql -c "DROP DATABASE xd_tpl" 2>&1 | sed -e 's/^ERROR:  //' | head -1 > drop.txt
  psql -q -c "CREATE DATABASE xd_kid TEMPLATE xd_tpl"
  psql -q -d xd_kid -tAc "select count(*) from seed" > kid.txt
  psql -q -d xd_tpl -c "INSERT INTO seed VALUES (4)"
  echo "$(psql -q -d xd_kid -tAc 'select count(*) from seed')|$(psql -q -d xd_tpl -tAc 'select count(*) from seed')" > split.txt
  psql -q -c "ALTER DATABASE xd_tpl WITH ALLOW_CONNECTIONS false"
  psql -d xd_tpl -c "select 1" 2>&1 | grep -o "is not currently accepting connections" > conn.txt
  cat drop.txt kid.txt split.txt conn.txt
```

```task
id: xd-force
title: "Keeping people out, and getting them out"
goal: |
  Work in `/home/learner/lab/databases/force`. Nothing exists yet.

  Create a database `xd_live` and a login role `xd_clerk` with the password `labpass`, and connect to
  `xd_live` as that role over TCP to prove it can.

  Then take the database away from it. Set `CONNECTION LIMIT 0` and try the same connection again.
  Connect yourself while that limit is in force, and record whether you are a superuser. Put the limit
  back, open a background session that sits in `pg_sleep`, wait until it shows up in
  `pg_stat_activity`, and try to drop the database. Then drop it with `WITH (FORCE)`.

  Write four files:

  1. `limit.txt`: one line, the part of the refusal that says what there are too many of.
  2. `super.txt`: one line, your role name and whether it is a superuser, pipe separated.
  3. `busy.txt`: one line, the DETAIL of the refused drop, without its prefix.
  4. `gone.txt`: one line, the number of rows left in `pg_database` for that name.
folder: /home/learner/lab/databases/force
setup: |
  mkdir -p /home/learner/lab/databases/force
  rm -f /home/learner/lab/databases/force/*.txt
  psql -q -c "DROP DATABASE IF EXISTS xd_live WITH (FORCE)" 2>/dev/null
  psql -q -c "DROP ROLE IF EXISTS xd_clerk" 2>/dev/null
hints:
  - "PGPASSWORD in front of psql, with -h 127.0.0.1 and -U, connects as another role over TCP."
  - "Put a psql in the background with a subshell and a redirect, then poll pg_stat_activity in a bounded loop until the session count is one."
  - "pg_user has a usesuper column, and current_user names the role you are."
checks:
  - name: The connection limit stops an ordinary role
    run: cd /home/learner/lab/databases/force && test -s limit.txt && cat limit.txt
    expect: "too many connections for database"
  - name: And does not stop a superuser
    run: cd /home/learner/lab/databases/force && test -s super.txt && cat super.txt
    expect: "learner|t"
  - name: A drop names the sessions in the way
    run: cd /home/learner/lab/databases/force && test -s busy.txt && cat busy.txt
    expect: "There is 1 other session using the database."
  - name: And FORCE clears them out
    run: cd /home/learner/lab/databases/force && test -s gone.txt && cat gone.txt
    expect: "0"
solution: |
  cd /home/learner/lab/databases/force
  psql -q -c "CREATE DATABASE xd_live"
  psql -q -c "CREATE ROLE xd_clerk LOGIN PASSWORD 'labpass'"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xd_clerk -d xd_live -tAc "select current_user"
  psql -q -c "ALTER DATABASE xd_live CONNECTION LIMIT 0"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xd_clerk -d xd_live -tAc "select 1" 2>&1 | grep -o "too many connections for database" > limit.txt
  psql -q -d xd_live -tA -F '|' -c "select current_user, usesuper from pg_user where usename = current_user" > super.txt
  psql -q -c "ALTER DATABASE xd_live CONNECTION LIMIT -1"
  (psql -q -d xd_live -c "select pg_sleep(30)" > /dev/null 2>&1 &)
  for i in 1 2 3 4 5 6 7 8 9 10; do N=$(psql -q -tAc "select count(*) from pg_stat_activity where datname = 'xd_live'"); [ "$N" = 1 ] && break; sleep 1; done
  psql -c "DROP DATABASE xd_live" 2>&1 | grep '^DETAIL' | sed -e 's/^DETAIL:  //' > busy.txt
  psql -q -c "DROP DATABASE xd_live WITH (FORCE)"
  psql -q -tAc "select count(*) from pg_database where datname = 'xd_live'" > gone.txt
  psql -q -c "DROP ROLE xd_clerk"
  cat limit.txt super.txt busy.txt gone.txt
```
