---
id: create-extension
title: "CREATE EXTENSION"
summary: "Install, version and drop an extension, and read from the catalogue exactly what it put in your database."
minutes: 26
objectives:
  - "Tell what is available on the system from what is installed in this database"
  - "Read a control file and say what each of its keys decides"
  - "List every object an extension owns, and the ones that own it back"
  - "Install an older version and walk it forward, and know why there is no way back"
  - "Say which schema an extension lives in and what that does to a query"
  - "Judge who is allowed to install one, and in which database it then exists"
---

An extension is a packaged set of objects that a single statement puts into one database. The statement is short and the thing it does is not: it runs a script as the owner of the extension, creates every type and function and operator and operator class the script names, and records in the catalogue that all of them belong together under one name and one version. Everything else about extensions follows from that one arrangement, and this lesson is the arrangement rather than any particular extension. The ones in the next lesson are the useful ones; this one is about installing, versioning, moving, and getting rid of them, and about the four or five readings that explain most of the surprises.

The lab is the course database and a handful of extensions the server already ships, with a second database and a second role created and dropped on the way through, and the course MySQL server and a SQLite file at the end.

## What is on the system and what is in the database

Two different questions, and the distinction is the whole of the first section. What is available is a property of the machine the server runs on, and what is installed is a property of one database.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_available_extensions) as available, (select count(*) from pg_available_extension_versions) as versions, (select count(*) from pg_extension) as installed"
60|131|1
```

Sixty extensions are available in a hundred and thirty one versions between them, and one is installed. The one is the procedural language, which `initdb` puts in every new database.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select extname, extversion, extrelocatable, n.nspname as schema from pg_extension e join pg_namespace n on n.oid = e.extnamespace order by extname"
plpgsql|1.0|f|pg_catalog
```

It is installed at version one point zero, it is not relocatable, and it lives in the system catalogue schema rather than in a schema of yours. All three of those facts come back later.

Availability is a directory of files. The server reads them at the moment a statement asks about an extension, and the directory is printed by the program that reports how the server was built.

```console runnable
$ P1=$(pg_config --sharedir)
```

```console runnable
$ echo "$P1"
/usr/share/postgresql/18
```

```console runnable
$ ls $P1/extension | wc -l
244
```

```console runnable
$ ls $P1/extension/*.control | wc -l
60
```

Two hundred and forty four files, of which sixty are control files. One control file per extension is where the sixty in the first reading comes from, and the other hundred and eighty four files are the scripts, which the next sections read.

The catalogue view over those files tells you the default version, the comment the control file carries, and whether this database has it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select name, default_version, installed_version is null as not_installed, left(comment, 44) as comment from pg_available_extensions where name in ('citext', 'cube', 'earthdistance', 'hstore', 'pgcrypto', 'postgres_fdw') order by name"
citext|1.8|t|data type for case-insensitive character str
cube|1.5|t|data type for multidimensional cubes
earthdistance|1.2|t|calculate great-circle distances on the surf
hstore|1.8|t|data type for storing sets of (key, value) p
pgcrypto|1.4|t|cryptographic functions
postgres_fdw|1.2|t|foreign-data wrapper for remote PostgreSQL s
```

Six extensions, none of them installed here, each with the version the server would install if you did not ask for one.

## What a control file says

Five keys and one comment line, and every one of the five decides something a later section measures.

```console runnable
$ cat $P1/extension/hstore.control
# hstore extension
comment = 'data type for storing sets of (key, value) pairs'
default_version = '1.8'
module_pathname = '$libdir/hstore'
relocatable = true
trusted = true
```

The comment is what the catalogue prints. The default version is what a statement with no version clause installs. The module path is where the compiled code lives, written with the placeholder `$libdir` that the server resolves to its own library directory. Relocatable says whether the extension can be moved to another schema after it is installed, and trusted says whether somebody who is not a superuser may install it.

Two of those keys are worth a count across all sixty, because the exceptions are short lists.

```console runnable
$ grep -l "relocatable = false" $P1/extension/*.control | sed 's|.*/||' | sed 's|.control||'
plperl
plperlu
plpgsql
plpython3u
pltcl
pltclu
xml2
```

Seven extensions cannot be relocated, and they are the procedural languages and one older module. Everything else can be moved.

```console runnable
$ grep -h "^trusted" $P1/extension/*.control | sort | uniq -c
     25 trusted = true
```

Twenty five of the sixty say they are trusted. The other thirty five say nothing, which means not trusted, which means a superuser.

```console runnable
$ grep -h "^requires" $P1/extension/*.control | sort | uniq -c
      1 requires = 'cube'
      1 requires = 'hstore,plperl'
      1 requires = 'hstore,plperlu'
      1 requires = 'hstore,plpython3u'
      1 requires = 'ltree,plpython3u'
      2 requires = 'plperl'
      2 requires = 'plperlu'
      1 requires = 'plpython3u'
```

Ten control files require another extension, in eight distinct spellings. One of them is the line this lesson uses later, and the rest name a procedural language, because they are the bindings that make a type usable from inside one.

The catalogue has both facts per version, so they can be read without going to the files at all.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select name, trusted, superuser from pg_available_extensions a join pg_available_extension_versions v using (name) where name in ('citext', 'dblink', 'hstore', 'postgres_fdw') and v.version = a.default_version order by name"
citext|t|t
dblink|f|t
hstore|t|t
postgres_fdw|f|t
```

The column that says superuser is the one that is easy to read backwards: it is true for all four of these, and it means the extension is marked as needing a superuser, which the trusted flag then overrides for the two that have it. A trusted extension can be installed by somebody with ordinary privileges on the database, and the last part of the lesson does exactly that.

## Installing one and reading what it added

```console runnable
$ psql -w -d learner -q -c "create extension hstore"
```

Nothing is printed, which is the usual shape of a successful statement. What it did is in the catalogue.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select extname, extversion, extrelocatable, (select nspname from pg_namespace where oid = extnamespace) as schema, extconfig is null as no_config_tables from pg_extension where extname = 'hstore'"
hstore|1.8|t|public|t
```

The version is the default from the control file, it is relocatable, it went into the schema at the front of the search path, and it owns no configuration tables, which is a thing some extensions have and this one does not.

Now the part worth doing once in your life: ask the dependency catalogue what the extension owns.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select classid::regclass as catalogue, count(*) as objects from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') group by 1 order by 2 desc"
pg_proc|60
pg_operator|20
pg_type|4
pg_opclass|4
pg_opfamily|4
pg_cast|3
```

Ninety five objects from one statement. Sixty functions, twenty operators, four types, four operator classes, four operator families and three casts. The four types are not four things a person would name.

```console runnable
$ psql -w -d learner -q -tA -c "select pg_describe_object(classid, objid, objsubid) from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_type'::regclass order by 1"
type ghstore
type ghstore[]
type hstore
type hstore[]
```

Two of them are the type the extension is for and its array, and two are the index signature type and its array, which exist so that one of those operator classes can work. This is what makes an extension different from a schema full of functions somebody wrote: the whole set is one unit with one name, and the catalogue knows it.

And it works, which is the point of installing it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'a=>1, b=>2'::hstore -> 'b' as one_value, akeys('a=>1, b=>2'::hstore)::text as the_keys"
2|{a,b}
```

The statement that installed it is not idempotent.

```console runnable
$ psql -w -d learner -q -c "create extension hstore" 2>&1
ERROR:  extension "hstore" already exists
```

There is a clause for that, and it says what it did rather than failing.

```console runnable
$ psql -w -d learner -q -c "create extension if not exists hstore" 2>&1
NOTICE:  extension "hstore" already exists, skipping
```

A name the server has no control file for is a different error, and the hint is the useful part, because it names the thing that has to be true before the statement can work at all.

```console runnable
$ psql -w -d learner -q -c "create extension nosuchthing" 2>&1
ERROR:  extension "nosuchthing" is not available
HINT:  The extension must first be installed on the system where PostgreSQL is running.
```

The same pair exists for dropping.

```console runnable
$ psql -w -d learner -q -c "drop extension if exists nosuchthing" 2>&1
NOTICE:  extension "nosuchthing" does not exist, skipping
```

```console runnable
$ psql -w -d learner -q -c "drop extension hstore"
```

## Where the code actually is

An extension is two things in the file system, and neither of them is in the database. There is a shared library, which is where the compiled functions are, and there are SQL scripts, which are what the installing statement runs.

```console runnable
$ P2=$(pg_config --pkglibdir)
```

```console runnable
$ echo "$P2"
/usr/lib/postgresql/18/lib
```

```console runnable
$ ls $P2/*.so | wc -l
91
```

```console runnable
$ ls $P2/hstore.so
/usr/lib/postgresql/18/lib/hstore.so
```

Ninety one libraries in the server's own library directory, one of which is the one the control file named with `$libdir`.

The scripts are next to the control file.

```console runnable
$ ls $P1/extension/hstore--*.sql | sed 's|.*/||'
hstore--1.1--1.2.sql
hstore--1.2--1.3.sql
hstore--1.3--1.4.sql
hstore--1.4--1.5.sql
hstore--1.4.sql
hstore--1.5--1.6.sql
hstore--1.6--1.7.sql
hstore--1.7--1.8.sql
```

Read that list carefully, because it answers a question the next section would otherwise raise. There are eight scripts and only one of them is a base script, the one for version one point four. There is no script for the default version at all. The upgrade scripts chain one point one to one point two to one point three and so on up to one point eight.

A base script begins with a line that stops somebody running it by hand.

```console runnable
$ head -4 $P1/extension/hstore--1.4.sql
/* contrib/hstore/hstore--1.4.sql */

-- complain if script is sourced in psql, rather than via CREATE EXTENSION
\echo Use "CREATE EXTENSION hstore" to load this file. \quit
```

```console runnable
$ grep -c . $P1/extension/hstore--1.4.sql
458
```

```console runnable
$ grep -c MODULE_PATHNAME $P1/extension/hstore--1.4.sql
57
```

Four hundred and fifty eight lines, with fifty seven of them naming the placeholder that the server replaces with the module path while it reads the script. That is how a SQL function declaration finds its C implementation, and it is why the library and the script have to be installed together and at the same version.

An upgrade script is usually much shorter, because it is the difference rather than the whole.

```console runnable
$ cat $P1/extension/hstore--1.4--1.5.sql
/* contrib/hstore/hstore--1.4--1.5.sql */

-- complain if script is sourced in psql, rather than via ALTER EXTENSION
\echo Use "ALTER EXTENSION hstore UPDATE TO '1.5'" to load this file. \quit

ALTER OPERATOR #<=# (hstore, hstore) SET (
       RESTRICT = scalarlesel,
       JOIN = scalarlejoinsel
);

ALTER OPERATOR #>=# (hstore, hstore) SET (
       RESTRICT = scalargesel,
       JOIN = scalargejoinsel
);
```

Two statements. That is the entire difference between those two versions of the extension, and it is a change to the planner estimates of two operators rather than anything a query would notice.

## The version is a row in the catalogue

Since the base script is one point four and the default is one point eight, the statement with no version clause runs the base script and then four upgrade scripts in order. You can see that by asking for the base version on purpose.

```console runnable
$ psql -w -d learner -q -c "create extension hstore version '1.4'"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select extversion, (select count(*) from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_proc'::regclass) as functions from pg_extension where extname = 'hstore'"
1.4|57
```

Fifty seven functions at one point four. Walk it forward one step.

```console runnable
$ psql -w -d learner -q -c "alter extension hstore update to '1.5'"
```

```console runnable
$ psql -w -d learner -q -tA -c "select extversion from pg_extension where extname = 'hstore'"
1.5
```

Or all the way, with no target, which means the default.

```console runnable
$ psql -w -d learner -q -c "alter extension hstore update"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select extversion, (select default_version from pg_available_extensions where name = 'hstore') as the_default, (select count(*) from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_proc'::regclass) as functions from pg_extension where extname = 'hstore'"
1.8|1.8|60
```

One point eight, which is the default, and sixty functions, which is three more than one point four had. The upgrade scripts added them. This is the whole mechanism: a version is a string in one catalogue row, and moving between two versions means the server has a script whose name holds both of them.

Asking for the version you already have is a notice rather than an error.

```console runnable
$ psql -w -d learner -q -c "alter extension hstore update to '1.8'" 2>&1
NOTICE:  version "1.8" of extension "hstore" is already installed
```

Asking to go backwards is an error, and the message is exact about why.

```console runnable
$ psql -w -d learner -q -c "alter extension hstore update to '1.4'" 2>&1
ERROR:  extension "hstore" has no update path from version "1.8" to version "1.4"
```

There is no downgrade script, and there is nothing in the design that says there has to be. The function that lists the paths says so for every pair.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select source, target, coalesce(path, 'no path') as path from pg_extension_update_paths('hstore') where source = '1.4' order by target"
1.4|1.1|no path
1.4|1.2|no path
1.4|1.3|no path
1.4|1.5|1.4--1.5
1.4|1.6|1.4--1.5--1.6
1.4|1.7|1.4--1.5--1.6--1.7
1.4|1.8|1.4--1.5--1.6--1.7--1.8
```

Three of those targets have no path, because they are older than the base script and nothing leads back to them. Four have a path, and the path is the list of scripts the server would run. An upgrade of an extension in a real database is this list, which is why reading it before an upgrade is worth the one statement it takes.

```console runnable
$ psql -w -d learner -q -c "drop extension hstore"
```

## Which schema it lives in

An extension puts its objects in a schema, and the statement can name it. This is where most of the confusion about extensions comes from, because a type in a schema that is not on your search path does not exist as far as a query is concerned.

```console runnable
$ psql -w -d learner -q -c "create schema ce_s1"
```

```console runnable
$ psql -w -d learner -q -c "create extension hstore with schema ce_s1"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select extname, (select nspname from pg_namespace where oid = extnamespace) as schema from pg_extension where extname = 'hstore'"
hstore|ce_s1
```

The catalogue says the extension is in that schema. A query that writes the type name unqualified does not agree.

```console runnable
$ psql -w -d learner -q -tA -c "select 'a=>1'::hstore" 2>&1
ERROR:  type "hstore" does not exist
LINE 1: select 'a=>1'::hstore
                       ^
```

Qualifying the type is not enough on its own, which is the reading worth having.

```console runnable
$ psql -w -d learner -q -tA -c "select 'a=>1'::ce_s1.hstore -> 'a'" 2>&1
ERROR:  operator does not exist: ce_s1.hstore -> unknown
LINE 1: select 'a=>1'::ce_s1.hstore -> 'a'
                                    ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

The cast worked and the operator did not, because the operator is in that schema too, and an operator cannot be schema qualified in the middle of an expression the way a type can. The only practical answer is to put the schema on the search path.

```console runnable
$ psql -w -d learner -q -tA -c "set search_path = public, ce_s1" -c "select 'a=>1'::hstore -> 'a'"
1
```

A relocatable extension can be moved afterwards, which rewrites the schema of every object it owns.

```console runnable
$ psql -w -d learner -q -c "alter extension hstore set schema public"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select extname, (select nspname from pg_namespace where oid = extnamespace) as schema from pg_extension where extname = 'hstore'"
hstore|public
```

```console runnable
$ psql -w -d learner -q -c "drop schema ce_s1"
```

A non-relocatable one refuses, and the message is about the extension rather than about the schema.

```console runnable
$ psql -w -d learner -q -c "alter extension plpgsql set schema public" 2>&1
ERROR:  extension "plpgsql" does not support SET SCHEMA
```

```console runnable
$ psql -w -d learner -q -c "drop extension hstore"
```

Nothing stops an extension going into the system catalogue schema, which is always on the search path and therefore never needs qualifying.

```console runnable
$ psql -w -d learner -q -c "create extension hstore schema pg_catalog"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select extname, (select nspname from pg_namespace where oid = extnamespace) as schema from pg_extension where extname = 'hstore'"
hstore|pg_catalog
```

```console runnable
$ psql -w -d learner -q -tA -c "select 'a=>1'::hstore -> 'a'"
1
```

That is tempting and it is the wrong habit, because the system schema belongs to the server and an upgrade of the server is entitled to have its own opinion about what is in there. The reason to know it is allowed is that you will meet a database where somebody did it.

```console runnable
$ psql -w -d learner -q -c "drop extension hstore"
```

## What belongs to the extension

```console runnable
$ psql -w -d learner -q -c "create extension hstore"
```

An object an extension owns cannot be dropped on its own. The refusal is the one you want, because it stops a single careless statement from leaving the extension half installed.

```console runnable
$ psql -w -d learner -q -c "drop function hstore(text, text)" 2>&1
ERROR:  cannot drop function hstore(text,text) because extension hstore requires it
HINT:  You can drop extension hstore instead.
```

The ownership is a dependency row rather than a property of the object, which means it can be given and taken. A function of your own can join the extension.

```console runnable
$ psql -w -d learner -q -c "create function ce_f1(h hstore) returns int language sql immutable return array_length(akeys(h), 1)"
```

```console runnable
$ psql -w -d learner -q -c "alter extension hstore add function ce_f1(hstore)"
```

```console runnable
$ psql -w -d learner -q -tA -c "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_proc'::regclass"
61
```

Sixty one now, and the function of mine is protected exactly as the extension's own are.

```console runnable
$ psql -w -d learner -q -c "drop function ce_f1(hstore)" 2>&1
ERROR:  cannot drop function ce_f1(hstore) because extension hstore requires it
HINT:  You can drop extension hstore instead.
```

```console runnable
$ psql -w -d learner -q -c "alter extension hstore drop function ce_f1(hstore)"
```

```console runnable
$ psql -w -d learner -q -tA -c "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_proc'::regclass"
60
```

```console runnable
$ psql -w -d learner -q -c "drop function ce_f1(hstore)"
```

That pair of statements is how an extension is built up by somebody packaging one, and it is also how a function that was added to an extension by mistake is taken back out. The important half is the first: once something is a member, dropping the extension drops it too, with no warning, because that is what membership means.

## What depends on it

Ownership points one way. The other way round is an ordinary dependency, and it is the one that stops an extension being dropped at all.

```console runnable
$ psql -w -d learner -q -c "create table ce_t1 (id int primary key, h hstore)"
```

```console runnable
$ psql -w -d learner -q -c "drop extension hstore" 2>&1
ERROR:  cannot drop extension hstore because other objects depend on it
DETAIL:  column h of table ce_t1 depends on type hstore
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The detail line names the column, not the table, which is worth noticing because the cascade is narrower than it looks.

```console runnable
$ psql -w -d learner -q -tA -c "select count(*) as columns_before from information_schema.columns where table_name = 'ce_t1'"
2
```

```console runnable
$ psql -w -d learner -q -c "drop extension hstore cascade" 2>&1
NOTICE:  drop cascades to column h of table ce_t1
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as table_still_there, (select count(*) from information_schema.columns where table_name = 'ce_t1') as columns_after from pg_tables where tablename = 'ce_t1'"
1|1
```

The table is still there with one column. The cascade dropped the column that used the type and left everything else alone. That is the right behaviour and it is also a quiet way to lose data, so a cascade on an extension in a database with real tables is a statement to think about rather than type.

```console runnable
$ psql -w -d learner -q -c "drop table ce_t1"
```

## One extension that needs another

The requires key in a control file is a dependency between extensions, and the catalogue carries it per version.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select version, requires::text from pg_available_extension_versions where name = 'earthdistance' order by version"
1.1|{cube}
1.2|{cube}
```

```console runnable
$ psql -w -d learner -q -c "create extension earthdistance" 2>&1
ERROR:  required extension "cube" is not installed
HINT:  Use CREATE EXTENSION ... CASCADE to install required extensions too.
```

The hint names the clause. The clause installs what is needed first, and says so.

```console runnable
$ psql -w -d learner -q -c "create extension earthdistance cascade" 2>&1
NOTICE:  installing required extension "cube"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select extname, extversion from pg_extension where extname in ('cube', 'earthdistance') order by extname"
cube|1.5
earthdistance|1.2
```

Both are installed, at their own versions, as two separate extensions rather than one. And the dependency works in the other direction when you try to take the first one away.

```console runnable
$ psql -w -d learner -q -c "drop extension cube" 2>&1
ERROR:  cannot drop extension cube because other objects depend on it
DETAIL:  extension earthdistance depends on extension cube
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

```console runnable
$ psql -w -d learner -q -c "drop extension cube cascade" 2>&1
NOTICE:  drop cascades to extension earthdistance
```

```console runnable
$ psql -w -d learner -q -tA -c "select count(*) as left_installed from pg_extension where extname in ('cube', 'earthdistance')"
0
```

A cascade here dropped a whole extension rather than a column, which is the same word doing something much larger. This is the reason the modules in the module on [[the-supplied-modules]] are worth installing one at a time and reading what each one brought.

## Who may install one

Installing an extension runs a script as the extension owner, and that script can create a function in C. That is why the default is a superuser and why the trusted flag exists at all.

```console runnable
$ psql -w -d learner -q -c "create role ce_r1 login password 'labpass' nosuperuser" 2>&1 | sed -E "s/password '.*/password '<the password>'/"
```

```console runnable
$ psql -w -d learner -q -c "grant create on database learner to ce_r1"
```

```console runnable
$ psql -w -d learner -q -c "grant create on schema public to ce_r1"
```

Two privileges, which are what the documentation means by having the right to create objects in the database and in the target schema. With those, a role that is not a superuser can install a trusted extension.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U ce_r1 -d learner -q -c "create extension citext" 2>&1
```

Nothing printed, which means it worked. The same role and the same privileges against an extension that is not trusted.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U ce_r1 -d learner -q -c "create extension postgres_fdw" 2>&1
ERROR:  permission denied to create extension "postgres_fdw"
HINT:  Must be superuser to create this extension.
```

That is the whole of the trust mechanism. The flag is in the control file, the privileges are ordinary ones, and the server does the rest. The role that installed it owns it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select extname, (select rolname from pg_roles where oid = extowner) as owner from pg_extension where extname = 'citext'"
citext|ce_r1
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'ABC'::citext = 'abc' as the_type_works"
t
```

An extension can also carry a comment of your own, which replaces the one from the control file in every listing.

```console runnable
$ psql -w -d learner -q -c "comment on extension citext is 'mine for the lesson'"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select e.extname, e.extversion, n.nspname as schema, coalesce(d.description, '') as comment from pg_extension e join pg_namespace n on n.oid = e.extnamespace left join pg_description d on d.objoid = e.oid order by e.extname"
citext|1.8|public|mine for the lesson
plpgsql|1.0|pg_catalog|PL/pgSQL procedural language
```

That listing is what the psql command for extensions prints, and it is the one to read first in a database somebody else built, because it says what is installed, at what version, in which schema. The module on [[roles-and-security]] has the rest of the argument about who should be allowed to do this.

## Per database, not per cluster

The last reading in this engine, and the one that catches people moving a schema from one database to another.

```console runnable
$ createdb ce_d1
```

```console runnable
$ psql -w -d ce_d1 -q -tA -F '|' -c "select (select count(*) from pg_extension where extname = 'citext') as installed_here, (select count(*) from pg_available_extensions where name = 'citext') as available_here"
0|1
```

Available here, because availability is a property of the machine. Not installed here, because installation is a property of a database.

```console runnable
$ psql -w -d ce_d1 -q -tA -c "select 'ABC'::citext = 'abc'" 2>&1
ERROR:  type "citext" does not exist
LINE 1: select 'ABC'::citext = 'abc'
                      ^
```

The type does not exist in the new database even though another database in the same cluster has it, and even though the library and the script are sitting on the disk. An extension has to be installed once per database, which is why a template database is the usual place to put the ones every database needs, and why a dump of one database carries the statement rather than the objects. The module on [[backup-and-restore]] is where that last part matters.

```console runnable
$ dropdb ce_d1
```

```console runnable
$ psql -w -d learner -q -c "drop extension citext"
```

```console runnable
$ psql -w -d learner -q -c "revoke create on schema public from ce_r1"
```

```console runnable
$ psql -w -d learner -q -c "revoke create on database learner from ce_r1"
```

```console runnable
$ psql -w -d learner -q -c "drop role ce_r1"
```

## The same question in MySQL

There is no extension object. There are plugins, which are loaded into the server rather than installed into a database, and components, which are a newer mechanism for the same thing, and loadable functions, which are a C function given a SQL name.

```console runnable
$ mysql learner -t -e "select count(*) as plugins, (select count(*) from mysql.component) as components, (select count(*) from mysql.func) as loadable_functions from information_schema.plugins"
+---------+------------+--------------------+
| plugins | components | loadable_functions |
+---------+------------+--------------------+
|      49 |          0 |                  0 |
+---------+------------+--------------------+
```

Forty nine plugins, no components, no loadable functions. The plugins are not what a Postgres extension is, as their types make clear.

```console runnable
$ mysql learner -t -e "select plugin_type, count(*) as n from information_schema.plugins group by plugin_type order by plugin_type"
+--------------------+----+
| plugin_type        | n  |
+--------------------+----+
| AUDIT              |  2 |
| AUTHENTICATION     |  4 |
| DAEMON             |  2 |
| FTPARSER           |  1 |
| INFORMATION SCHEMA | 27 |
| STORAGE ENGINE     | 13 |
+--------------------+----+
```

Most of them are the information schema tables and the storage engines, which is to say the server itself. Only one of the forty nine came from a file at all.

```console runnable
$ mysql learner -t -e "select plugin_name, plugin_status, plugin_type from information_schema.plugins where plugin_library is not null order by plugin_name"
+-------------+---------------+----------------+
| plugin_name | plugin_status | plugin_type    |
+-------------+---------------+----------------+
| auth_socket | ACTIVE        | AUTHENTICATION |
+-------------+---------------+----------------+
```

```console runnable
$ mysql learner -t -e "select @@plugin_dir as plugin_dir"
+------------------------+
| plugin_dir             |
+------------------------+
| /usr/lib/mysql/plugin/ |
+------------------------+
```

```console runnable
$ ls /usr/lib/mysql/plugin/*.so | wc -l
27
```

Twenty seven libraries in the plugin directory and one of them loaded. The statement that loads one takes the file name rather than a package name, and the error is about the file.

```console runnable
$ mysql learner -e "install plugin ce_nosuch soname 'ce_nosuch.so'" 2>&1
ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/ce_nosuch.so' (errno: 11 /usr/lib/mysql/plugin/ce_nosuch.so: cannot open shared object file: No such file or directory)
```

A loadable function is the same shape and the same error.

```console runnable
$ mysql learner -e "create function ce_f1 returns integer soname 'ce_nosuch.so'" 2>&1
ERROR 1126 (HY000) at line 1: Can't open shared library 'ce_nosuch.so' (errno: 11 /usr/lib/mysql/plugin/ce_nosuch.so: cannot open shared object file: No such file or directory)
```

The differences from an extension are worth saying plainly. A plugin is loaded for the whole server rather than installed in one database, so there is no listing like the one above that tells you what a given schema depends on. There is no version string the server tracks and no upgrade path between two versions of a plugin. There is no dependency recorded between a plugin and the tables that use what it provides, so nothing refuses a drop. And there is no trusted flag, because installing one is a server privilege and never an ordinary one.

## And in SQLite

Closest to the opposite arrangement: almost everything is compiled in, and what can be loaded is a file the application chooses.

```console runnable
$ sqlite3 ce.db "select count(*) as builtin_functions from pragma_function_list()"
211
```

```console runnable
$ sqlite3 ce.db "select count(*) as modules from pragma_module_list()"
18
```

Two hundred and eleven functions and eighteen modules, and the modules are the interesting half, because that is where the virtual tables are.

```console runnable
$ sqlite3 ce.db "select name from pragma_module_list() where name like 'fts%' or name like 'rtree%' order by name"
fts3
fts3tokenize
fts4
fts4aux
fts5
fts5vocab
rtree
rtree_i32
```

The full text search engines from the module on [[text-search]] and the spatial index are modules in this list, which is to say they are extensions that are part of the build rather than things you install. Loading one at run time is possible, and whether it is possible is a property of how the library was compiled.

```console runnable
$ sqlite3 ce.db "select compile_options from pragma_compile_options() where compile_options like '%LOAD_EXTENSION%'"
ENABLE_LOAD_EXTENSION
```

```console runnable
$ sqlite3 ce.db "select load_extension('ce_nosuch')" 2>&1
Error: stepping, ce_nosuch.so: cannot open shared object file: No such file or directory
```

The error is a file that is not there, which is the honest version of what loading an extension in this engine is: a shared library the process opens. There is no catalogue of what is available, no version, no dependency, and no privilege, because there is no server and no second user to protect anything from.

## Clearing up

```console runnable
$ rm -f ce.db
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname <> 'plpgsql') as extensions_left, (select count(*) from pg_tables where schemaname = 'public' and tablename like 'ce%') as tables_left, (select count(*) from pg_roles where rolname like 'ce%') as roles_left, (select count(*) from pg_namespace where nspname like 'ce%') as schemas_left"
0|0|0|0
```

```console runnable
$ ls ce.db 2>&1 | sed 's/.*: //'
No such file or directory
```

## What to remember

An extension is one name over a set of objects in one database, and the catalogue records every object it owns, which is what makes it a unit rather than a convention.

Availability is a directory of control files on the machine, and installation is a row in one database, so an extension has to be installed once per database however many databases share the cluster.

The control file decides the default version, whether the extension can be moved to another schema, whether somebody who is not a superuser may install it, and which other extensions have to be there first.

An extension is installed by running a base script and then every upgrade script between that version and the one asked for, which is why the version in the catalogue is a string and why there is usually no way back.

An object an extension owns cannot be dropped on its own, and an object that depends on an extension stops the extension being dropped, so a cascade is the only way through and it is worth reading what it says it will take.

A type in a schema that is not on the search path does not exist as far as a query is concerned, and the operators are in that schema too, which qualifying the type does not fix.

MySQL has plugins loaded into the server with no version, no dependency and no per database installation, and SQLite has a list of compiled in modules and a file an application may open.
```quiz
id: ce-q1
question: A database nobody has touched reports sixty available extensions and one installed. What is the one, and why is it there?
options:
  - text: The procedural language, which initdb puts into every new database before anybody asks for it
    correct: true
    explain: The one installed row is plpgsql at version 1.0, in the system catalogue schema, and marked as not relocatable. Every database made from the standard template has it, which is why a trigger function in that language works in a brand new database with no setup. Availability is the sixty control files on disk and is a property of the machine; installation is a row in one database and is a property of that database.
  - text: The extension the server was compiled with, which is part of the binary rather than a package
    why: Nothing about the row says it is compiled in. It has a control file and scripts in the share directory exactly like the other fifty nine, and it can be dropped.
  - text: A placeholder the catalogue keeps so the view is never empty
    why: The row names a real extension with a real version, and the lesson installs and drops other extensions alongside it, which changes the count.
  - text: The one extension the database owner installed when the database was created
    why: Nobody ran a statement. It arrives with the template the new database was copied from.
```
```quiz
id: ce-q2
question: A control file carries a line saying the extension is trusted. What does that let somebody who is not a superuser do?
options:
  - text: Install it, provided they hold the right to create objects in the database and in the schema it is going into
    correct: true
    explain: Twenty five of the sixty control files on this server say trusted. With create on the database and create on the target schema, a plain login role installs one of those and becomes its owner, which the lesson measures by installing citext as a role created for the purpose. The same role asking for an extension with no trusted line is refused, and the hint says a superuser is needed.
  - text: Move it to another schema after it has been installed
    why: That is the relocatable line, which is a different key and answers a different question. Seven of the sixty say they cannot be moved.
  - text: Drop it even though another role owns it
    why: Dropping is governed by ownership like any other object. Trust is only about who may run the installing statement.
  - text: Install it in every database in the cluster with one statement
    why: No statement does that. An extension is installed once per database however it was marked.
```
```quiz
id: ce-q3
question: There are eight scripts for hstore on disk, the only base script is the one for version 1.4, and the default version is 1.8. What does a create extension statement with no version clause run?
options:
  - text: The base script for 1.4 and then the four upgrade scripts in order up to 1.8
    correct: true
    explain: Installing 1.4 on purpose gives fifty seven functions. Updating with no target walks the chain to the default and leaves sixty, which are the three the upgrade scripts added. That is the whole mechanism, and it is why the share directory holds one base script and a chain of differences rather than one file per version.
  - text: Only the base script, after which the version string is set to the default
    why: The function count would then be the one the base script produces. It is not; three more functions exist after the chain has run.
  - text: A base script for 1.8 built from the upgrade scripts while the statement runs
    why: Nothing writes a script. The server reads the existing files in order and applies them to the database.
  - text: The newest upgrade script on its own, since each one holds the whole extension
    why: The upgrade script from 1.4 to 1.5 is two statements that change planner estimates on two operators. It could not create an extension on its own.
```
```quiz
id: ce-q4
question: Asking an installed extension to move from 1.8 back to 1.4 fails with a message about no update path. Why?
options:
  - text: Moving between two versions needs a script whose name holds both of them, and there is no script from 1.8 to 1.4
    correct: true
    explain: The update path function says the same thing for every pair. From 1.4 there is a path to 1.5, 1.6, 1.7 and 1.8, and no path at all to 1.1, 1.2 or 1.3, because those are older than the base script and nothing leads back to them. Nobody is obliged to ship a downgrade script, and in practice nobody does, which is why reading the paths before an upgrade is worth the one statement it takes.
  - text: A downgrade needs cascade, because the objects the later versions added have to go first
    why: Cascade drops objects that depend on what is being dropped. It has no part in moving an extension between versions, and adding it does not change the message.
  - text: Only a superuser may move an extension backwards
    why: The statement was run by a superuser in the lesson. The refusal is about the files on disk rather than about privilege.
  - text: Any target other than the default version in the control file is refused
    why: Installing 1.4 on purpose and then updating to 1.5 both work, and neither is the default.
```
```quiz
id: ce-q5
question: With hstore installed in a schema that is not on the search path, casting a string to the fully qualified type name works, but putting the lookup operator after that cast fails. Why?
options:
  - text: The operator is in that schema as well, and an operator written plainly is looked up on the search path
    correct: true
    explain: The cast names the schema, so the type is found. The operator does not, so the server looks for it on the search path, does not find it, and reports that no operator matches those argument types. There is a spelling that qualifies an operator explicitly, but nobody writes expressions that way, so the practical answer is to put the schema on the search path, after which the unqualified spelling works.
  - text: The cast is the only object the extension put in that schema
    why: The extension put ninety five objects there, twenty of them operators. The catalogue lists them against the extension in one query.
  - text: The operator belongs to the type rather than to the extension, so it went to the public schema
    why: Operators are ordinary schema objects created by the installing script, and the dependency catalogue shows all twenty belonging to the extension.
  - text: Operators are resolved while planning, which happens before the search path is read
    why: The search path is a setting read during parsing and name resolution. Setting it in the same session changes the answer immediately, which the lesson shows.
```
```quiz
id: ce-q6
question: A function of your own is added to an extension with alter extension add, and later the extension is dropped. What happens to the function?
options:
  - text: It goes with the extension, because membership is what a drop follows
    correct: true
    explain: Adding the function writes a dependency row saying the extension owns it, which the member count proves by going from sixty to sixty one. From that moment the function cannot be dropped on its own, and dropping the extension takes it with no warning. Taking the membership back with alter extension drop returns it to being an ordinary function, which is the only way to separate the two again.
  - text: It survives, because it was created separately and the extension only borrowed it
    why: The member count and the refusal to drop it on its own both say the relationship is the same one the extension has with its own functions.
  - text: The drop of the extension is refused until the membership is taken back
    why: Membership points from the extension to the object, so it is dropped rather than refused. A refusal comes from a dependency pointing the other way, such as a table column using the extension type.
  - text: It survives but changes owner to the database superuser
    why: Nothing reassigns ownership. The object is dropped.
```
```quiz
id: ce-q7
question: A table holds an id column and a column of an extension type. Dropping the extension with cascade prints one notice. What is left behind?
options:
  - text: The table with its id column, and no column of the extension type
    correct: true
    explain: The notice names the column rather than the table, and the column count goes from two to one while the table is still listed. That is the right behaviour and it is also a quiet way to lose data, because the data in the dropped column is gone with it. It is the reason a cascade on an extension in a database with real tables is a statement to read twice rather than type.
  - text: Nothing, because the cascade drops everything that depended on the extension, the table included
    why: The table itself does not depend on the extension. Only the one column does, and the cascade is exactly that narrow.
  - text: The table with both columns, the second one now holding text
    why: Nothing converts a column to another type. The column is dropped.
  - text: Nothing in the database, and the control file is removed from the share directory as well
    why: No statement in the server writes to the share directory. The files stay and the extension can be installed again immediately.
```
```quiz
id: ce-q8
question: earthdistance was installed with cascade, which brought cube in with it. Dropping cube with cascade then prints one notice. What did that cascade drop?
options:
  - text: The whole earthdistance extension, with every object in it
    correct: true
    explain: The notice says the drop cascades to the extension, and the count of the two afterwards is zero. This is the same word doing something much larger than it did to a column, because the dependency recorded by the requires line is between two extensions rather than between an object and a type. It is a good reason to install packaged modules one at a time and read what each one brought.
  - text: Only the earthdistance functions whose arguments or results are cube values
    why: There is no partial state for an extension. The dependency is on the extension, so the extension goes.
  - text: Nothing beyond cube, because the requires line only matters while installing
    why: The first attempt to drop cube with no cascade is refused and the detail line names earthdistance, so the dependency is recorded and enforced afterwards too.
  - text: earthdistance, because the two were really one extension with two names
    why: The catalogue lists them as two rows with two versions and two sets of objects. Cascade drops the second one; it does not reveal that they were one.
```
```quiz
id: ce-q9
question: In a database created a moment ago, the catalogue says citext is available and not installed, and a query that casts to the type fails. What has to happen before that query works?
options:
  - text: The create extension statement has to be run in that database, because an installation is recorded per database
    correct: true
    explain: Availability is the control file on the machine, so it is the same in every database in the cluster. Installation is a row in one database. That is why the extensions every database needs are usually installed into the template, and why a dump of a database carries the create extension statement rather than the objects it made.
  - text: The server has to be restarted so the new database can see the libraries
    why: The library is already loaded on demand by any database that installs the extension. Nothing about a new database requires a restart.
  - text: The role running the query has to be granted usage on the type
    why: The error says the type does not exist rather than that permission was denied. There is no type in that database to grant anything on.
  - text: The extension has to be dropped and installed again in the first database so the cluster agrees
    why: The two databases are independent. What is installed in one has no bearing on the other, in either direction.
```

```task
id: p-ce-available
title: "What is available, what is installed, and what one statement adds"
folder: /home/learner/lab/ce-avail
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ce-avail
  rm -f /home/learner/lab/ce-avail/one.txt /home/learner/lab/ce-avail/two.txt /home/learner/lab/ce-avail/three.txt /home/learner/lab/ce-avail/four.txt
  psql -w -d learner -q -c "drop extension if exists hstore cascade" > /dev/null 2>&1
goal: |
  Nothing is installed in this database except the procedural language that came
  with it. Read the two different questions apart, read a control file, then install one
  extension and account for every object it put in the database.

  1. `one.txt` -- how many extensions are available, in how many versions, and how many
     are installed, the one installed row with its version and its schema, the directory
     the control files live in and how many files and how many control files are in it,
     and the default version of six named extensions with whether each is installed
  2. `two.txt` -- the whole of the hstore control file, the names of every extension that
     says it cannot be relocated, how many control files say they are trusted, the
     requires lines with how many files carry each one, and the trusted and superuser
     columns for four named extensions
  3. `three.txt` -- after installing hstore, its catalogue row with the version and the
     schema and whether it has configuration tables, how many objects it owns in each
     catalogue, the names of the types it created, and one value read out of the type
  4. `four.txt` -- what installing it a second time says, what the if not exists spelling
     says instead, what a name with no control file says and the hint that comes with it,
     what dropping a name that is not there says, and the count after it is dropped
hints:
  - 'Availability and installation are two different catalogues, so count them separately.'
  - 'The share directory is printed by the program that reports how the server was built.'
  - 'Every object an extension owns has a row in the dependency catalogue pointing at it.'
  - 'The two clauses that make a statement idempotent turn an error into a notice.'
solution: |
  cd /home/learner/lab/ce-avail
  rm -f one.txt two.txt three.txt four.txt
  P1=$(pg_config --sharedir)
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_available_extensions) as available, (select count(*) from pg_available_extension_versions) as versions, (select count(*) from pg_extension) as installed" > one.txt
  psql -w -d learner -q -tA -F '|' -c "select extname, extversion, extrelocatable, (select nspname from pg_namespace where oid = extnamespace) as schema from pg_extension order by extname" >> one.txt
  echo "$P1" >> one.txt
  ls $P1/extension | wc -l >> one.txt
  ls $P1/extension/*.control | wc -l >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select name, default_version, installed_version is null as not_installed from pg_available_extensions where name in ('citext', 'cube', 'earthdistance', 'hstore', 'pgcrypto', 'postgres_fdw') order by name" >> one.txt
  cat $P1/extension/hstore.control > two.txt
  grep -l "relocatable = false" $P1/extension/*.control | sed 's|.*/||' | sed 's|.control||' >> two.txt
  grep -h "^trusted" $P1/extension/*.control | sort | uniq -c >> two.txt
  grep -h "^requires" $P1/extension/*.control | sort | uniq -c >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select name, trusted, superuser from pg_available_extensions a join pg_available_extension_versions v using (name) where name in ('citext', 'dblink', 'hstore', 'postgres_fdw') and v.version = a.default_version order by name" >> two.txt
  psql -w -d learner -q -c "create extension hstore"
  psql -w -d learner -q -tA -F '|' -c "select extname, extversion, extrelocatable, (select nspname from pg_namespace where oid = extnamespace) as schema, extconfig is null as no_config_tables from pg_extension where extname = 'hstore'" > three.txt
  psql -w -d learner -q -tA -F '|' -c "select classid::regclass as catalogue, count(*) as objects from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') group by 1 order by 2 desc" >> three.txt
  psql -w -d learner -q -tA -c "select pg_describe_object(classid, objid, objsubid) from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_type'::regclass order by 1" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select 'a=>1, b=>2'::hstore -> 'b' as one_value, akeys('a=>1, b=>2'::hstore)::text as the_keys" >> three.txt
  psql -w -d learner -q -c "create extension hstore" > four.txt 2>&1
  psql -w -d learner -q -c "create extension if not exists hstore" >> four.txt 2>&1
  psql -w -d learner -q -c "create extension nosuchthing" >> four.txt 2>&1
  psql -w -d learner -q -c "drop extension if exists nosuchthing" >> four.txt 2>&1
  psql -w -d learner -q -c "drop extension hstore"
  psql -w -d learner -q -tA -c "select count(*) as hstore_left from pg_extension where extname = 'hstore'" >> four.txt
checks:
  - name: "available against installed"
    run: cd /home/learner/lab/ce-avail && test -s one.txt && cat one.txt
    expect: |
      60|131|1
      plpgsql|1.0|f|pg_catalog
      /usr/share/postgresql/18
      244
      60
      citext|1.8|t
      cube|1.5|t
      earthdistance|1.2|t
      hstore|1.8|t
      pgcrypto|1.4|t
      postgres_fdw|1.2|t
  - name: "what a control file says"
    run: cd /home/learner/lab/ce-avail && test -s two.txt && cat two.txt
    expect: |
      # hstore extension
      comment = 'data type for storing sets of (key, value) pairs'
      default_version = '1.8'
      module_pathname = '$libdir/hstore'
      relocatable = true
      trusted = true
      plperl
      plperlu
      plpgsql
      plpython3u
      pltcl
      pltclu
      xml2
           25 trusted = true
            1 requires = 'cube'
            1 requires = 'hstore,plperl'
            1 requires = 'hstore,plperlu'
            1 requires = 'hstore,plpython3u'
            1 requires = 'ltree,plpython3u'
            2 requires = 'plperl'
            2 requires = 'plperlu'
            1 requires = 'plpython3u'
      citext|t|t
      dblink|f|t
      hstore|t|t
      postgres_fdw|f|t
  - name: "what one statement added"
    run: cd /home/learner/lab/ce-avail && test -s three.txt && cat three.txt
    expect: |
      hstore|1.8|t|public|t
      pg_proc|60
      pg_operator|20
      pg_type|4
      pg_opclass|4
      pg_opfamily|4
      pg_cast|3
      type ghstore
      type ghstore[]
      type hstore
      type hstore[]
      2|{a,b}
  - name: "the four messages"
    run: cd /home/learner/lab/ce-avail && test -s four.txt && cat four.txt
    expect: |
      ERROR:  extension "hstore" already exists
      NOTICE:  extension "hstore" already exists, skipping
      ERROR:  extension "nosuchthing" is not available
      HINT:  The extension must first be installed on the system where PostgreSQL is running.
      NOTICE:  extension "nosuchthing" does not exist, skipping
      0
```

```task
id: p-ce-version
title: "The files on disk, the version in the catalogue, and the schema"
folder: /home/learner/lab/ce-version
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ce-version
  rm -f /home/learner/lab/ce-version/one.txt /home/learner/lab/ce-version/two.txt /home/learner/lab/ce-version/three.txt /home/learner/lab/ce-version/four.txt
  psql -w -d learner -q -c "drop extension if exists hstore cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop schema if exists cv_s1 cascade" > /dev/null 2>&1
goal: |
  An extension is a shared library and a set of scripts outside the database, and a
  version string inside it. Find the files, walk one extension forward through its
  versions, and then put it somewhere other than the public schema and see what that
  does to a query.

  1. `one.txt` -- the library directory with how many libraries are in it and the one
     belonging to hstore, the names of every hstore script, the first four lines of the
     base script with how many non empty lines it has and how many name the placeholder
     for the library, and the whole of the script that goes from 1.4 to 1.5
  2. `two.txt` -- the version and the function count after installing 1.4 on purpose, the
     version after one step forward, and the version with the default beside it and the
     function count after going all the way
  3. `three.txt` -- what asking for the version already installed says, what asking to go
     backwards says, and every update path out of 1.4 with the scripts each one would run
  4. `four.txt` -- the schema in the catalogue after installing into one of your own, what
     an unqualified cast says, what a qualified cast with the lookup operator after it
     says, the same expression once the schema is on the search path, the schema after
     moving the extension, what the procedural language says to the same move, and the
     counts after clearing up
hints:
  - 'The two directories come from the program that reports how the server was built.'
  - 'There is one base script and a chain of upgrade scripts, so read the names first.'
  - 'An update with no target means the default version in the control file.'
  - 'A type can be written with its schema in front of it and an operator cannot.'
solution: |
  cd /home/learner/lab/ce-version
  rm -f one.txt two.txt three.txt four.txt
  P1=$(pg_config --sharedir)
  P2=$(pg_config --pkglibdir)
  echo "$P2" > one.txt
  ls $P2/*.so | wc -l >> one.txt
  ls $P2/hstore.so >> one.txt
  ls $P1/extension/hstore--*.sql | sed 's|.*/||' >> one.txt
  head -4 $P1/extension/hstore--1.4.sql >> one.txt
  grep -c . $P1/extension/hstore--1.4.sql >> one.txt
  grep -c MODULE_PATHNAME $P1/extension/hstore--1.4.sql >> one.txt
  cat $P1/extension/hstore--1.4--1.5.sql >> one.txt
  psql -w -d learner -q -c "create extension hstore version '1.4'"
  psql -w -d learner -q -tA -F '|' -c "select extversion, (select count(*) from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_proc'::regclass) as functions from pg_extension where extname = 'hstore'" > two.txt
  psql -w -d learner -q -c "alter extension hstore update to '1.5'"
  psql -w -d learner -q -tA -c "select extversion from pg_extension where extname = 'hstore'" >> two.txt
  psql -w -d learner -q -c "alter extension hstore update"
  psql -w -d learner -q -tA -F '|' -c "select extversion, (select default_version from pg_available_extensions where name = 'hstore') as the_default, (select count(*) from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_proc'::regclass) as functions from pg_extension where extname = 'hstore'" >> two.txt
  psql -w -d learner -q -c "alter extension hstore update to '1.8'" > three.txt 2>&1
  psql -w -d learner -q -c "alter extension hstore update to '1.4'" >> three.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select source, target, coalesce(path, 'no path') as path from pg_extension_update_paths('hstore') where source = '1.4' order by target" >> three.txt
  psql -w -d learner -q -c "drop extension hstore"
  psql -w -d learner -q -c "create schema cv_s1"
  psql -w -d learner -q -c "create extension hstore with schema cv_s1"
  psql -w -d learner -q -tA -F '|' -c "select extname, (select nspname from pg_namespace where oid = extnamespace) as schema from pg_extension where extname = 'hstore'" > four.txt
  psql -w -d learner -q -tA -c "select 'a=>1'::hstore" >> four.txt 2>&1
  psql -w -d learner -q -tA -c "select 'a=>1'::cv_s1.hstore -> 'a'" >> four.txt 2>&1
  psql -w -d learner -q -tA -c "set search_path = public, cv_s1" -c "select 'a=>1'::hstore -> 'a'" >> four.txt
  psql -w -d learner -q -c "alter extension hstore set schema public"
  psql -w -d learner -q -tA -F '|' -c "select extname, (select nspname from pg_namespace where oid = extnamespace) as schema from pg_extension where extname = 'hstore'" >> four.txt
  psql -w -d learner -q -c "drop schema cv_s1"
  psql -w -d learner -q -c "alter extension plpgsql set schema public" >> four.txt 2>&1
  psql -w -d learner -q -c "drop extension hstore"
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname = 'hstore') as hstore_left, (select count(*) from pg_namespace where nspname = 'cv_s1') as schema_left" >> four.txt
checks:
  - name: "the library and the scripts"
    run: cd /home/learner/lab/ce-version && test -s one.txt && cat one.txt
    expect: |
      /usr/lib/postgresql/18/lib
      91
      /usr/lib/postgresql/18/lib/hstore.so
      hstore--1.1--1.2.sql
      hstore--1.2--1.3.sql
      hstore--1.3--1.4.sql
      hstore--1.4--1.5.sql
      hstore--1.4.sql
      hstore--1.5--1.6.sql
      hstore--1.6--1.7.sql
      hstore--1.7--1.8.sql
      /* contrib/hstore/hstore--1.4.sql */

      -- complain if script is sourced in psql, rather than via CREATE EXTENSION
      \echo Use "CREATE EXTENSION hstore" to load this file. \quit
      458
      57
      /* contrib/hstore/hstore--1.4--1.5.sql */

      -- complain if script is sourced in psql, rather than via ALTER EXTENSION
      \echo Use "ALTER EXTENSION hstore UPDATE TO '1.5'" to load this file. \quit

      ALTER OPERATOR #<=# (hstore, hstore) SET (
             RESTRICT = scalarlesel,
             JOIN = scalarlejoinsel
      );

      ALTER OPERATOR #>=# (hstore, hstore) SET (
             RESTRICT = scalargesel,
             JOIN = scalargejoinsel
      );
  - name: "walking the version forward"
    run: cd /home/learner/lab/ce-version && test -s two.txt && cat two.txt
    expect: |
      1.4|57
      1.5
      1.8|1.8|60
  - name: "the two refusals and the paths"
    run: cd /home/learner/lab/ce-version && test -s three.txt && cat three.txt
    expect: |
      NOTICE:  version "1.8" of extension "hstore" is already installed
      ERROR:  extension "hstore" has no update path from version "1.8" to version "1.4"
      1.4|1.1|no path
      1.4|1.2|no path
      1.4|1.3|no path
      1.4|1.5|1.4--1.5
      1.4|1.6|1.4--1.5--1.6
      1.4|1.7|1.4--1.5--1.6--1.7
      1.4|1.8|1.4--1.5--1.6--1.7--1.8
  - name: "which schema it lives in"
    run: cd /home/learner/lab/ce-version && test -s four.txt && cat four.txt
    expect: |
      hstore|cv_s1
      ERROR:  type "hstore" does not exist
      LINE 1: select 'a=>1'::hstore
                             ^
      ERROR:  operator does not exist: cv_s1.hstore -> unknown
      LINE 1: select 'a=>1'::cv_s1.hstore -> 'a'
                                          ^
      HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
      1
      hstore|public
      ERROR:  extension "plpgsql" does not support SET SCHEMA
      0|0
```

```task
id: p-ce-depends
title: "Membership, dependents, privilege, and the other two engines"
folder: /home/learner/lab/ce-deps
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ce-deps
  rm -f /home/learner/lab/ce-deps/one.txt /home/learner/lab/ce-deps/two.txt /home/learner/lab/ce-deps/three.txt /home/learner/lab/ce-deps/four.txt /home/learner/lab/ce-deps/cm.db
  psql -w -d learner -q -c "drop extension if exists hstore cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists cube cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists citext cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop table if exists cm_t1" > /dev/null 2>&1
  psql -w -d learner -q -c "revoke all on schema public from cm_r1" > /dev/null 2>&1
  psql -w -d learner -q -c "revoke all on database learner from cm_r1" > /dev/null 2>&1
  psql -w -d learner -q -c "drop role if exists cm_r1" > /dev/null 2>&1
  dropdb --if-exists cm_d1 > /dev/null 2>&1
goal: |
  An extension owns objects and objects depend on it, and the two directions behave
  differently. Measure both, then find out who is allowed to install one and in which
  database it then exists, and finish with the same question in the other two engines.

  1. `one.txt` -- what dropping one of the extension functions on its own says, the member
     count after a function of your own is added to the extension, what dropping that
     function then says, and the member count after the membership is taken back
  2. `two.txt` -- what dropping the extension says while a table column uses its type, the
     column count before, what the cascade says, the table and column count after, then
     the versions of earthdistance with what each one requires, what installing it says
     with and without cascade, both extensions with their versions, what dropping the
     required one says with and without cascade, and how many are left
  3. `three.txt` -- a login role with create on the database and on the public schema
     installing a trusted extension, the count that proves it worked, what the same role
     gets for an extension that is not trusted, the owner of the installed one, the type
     working, and the listing of every installed extension with its comment; then a second
     database with the installed and available counts and what a cast to the type says
  4. `four.txt` -- how many plugins and components and loadable functions the MySQL server
     has, the plugins grouped by type, the only one that came from a file, how many
     libraries are in the plugin directory, and what loading a plugin and a function that
     are not there says; then how many functions and modules SQLite has compiled in, the
     module names for its text search and spatial indexes, the compile option for loading
     one at run time, what loading a library that is not there says, and nothing left
     behind anywhere
hints:
  - 'An extension owning an object and an object depending on an extension are two different rows.'
  - 'A cascade on a type takes the column, and a cascade on an extension takes the extension.'
  - 'A trusted extension needs create on the database and create on the schema, and nothing more.'
  - 'In MySQL the thing to look at is the plugin library column, and in SQLite the module list.'
solution: |
  cd /home/learner/lab/ce-deps
  rm -f one.txt two.txt three.txt four.txt
  psql -w -d learner -q -c "create extension hstore"
  psql -w -d learner -q -c "drop function hstore(text, text)" > one.txt 2>&1
  psql -w -d learner -q -c "create function cm_f1(h hstore) returns int language sql immutable return array_length(akeys(h), 1)"
  psql -w -d learner -q -c "alter extension hstore add function cm_f1(hstore)"
  psql -w -d learner -q -tA -c "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_proc'::regclass" >> one.txt
  psql -w -d learner -q -c "drop function cm_f1(hstore)" >> one.txt 2>&1
  psql -w -d learner -q -c "alter extension hstore drop function cm_f1(hstore)"
  psql -w -d learner -q -tA -c "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_proc'::regclass" >> one.txt
  psql -w -d learner -q -c "drop function cm_f1(hstore)"
  psql -w -d learner -q -c "create table cm_t1 (id int primary key, h hstore)"
  psql -w -d learner -q -c "drop extension hstore" > two.txt 2>&1
  psql -w -d learner -q -tA -c "select count(*) as columns_before from information_schema.columns where table_name = 'cm_t1'" >> two.txt
  psql -w -d learner -q -c "drop extension hstore cascade" >> two.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select count(*) as table_still_there, (select count(*) from information_schema.columns where table_name = 'cm_t1') as columns_after from pg_tables where tablename = 'cm_t1'" >> two.txt
  psql -w -d learner -q -c "drop table cm_t1"
  psql -w -d learner -q -tA -F '|' -c "select version, requires::text from pg_available_extension_versions where name = 'earthdistance' order by version" >> two.txt
  psql -w -d learner -q -c "create extension earthdistance" >> two.txt 2>&1
  psql -w -d learner -q -c "create extension earthdistance cascade" >> two.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select extname, extversion from pg_extension where extname in ('cube', 'earthdistance') order by extname" >> two.txt
  psql -w -d learner -q -c "drop extension cube" >> two.txt 2>&1
  psql -w -d learner -q -c "drop extension cube cascade" >> two.txt 2>&1
  psql -w -d learner -q -tA -c "select count(*) as left_installed from pg_extension where extname in ('cube', 'earthdistance')" >> two.txt
  psql -w -d learner -q -c "create role cm_r1 login password 'labpass' nosuperuser" | sed -E "s/password '.*/password '<the password>'/"
  psql -w -d learner -q -c "grant create on database learner to cm_r1"
  psql -w -d learner -q -c "grant create on schema public to cm_r1"
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U cm_r1 -d learner -q -c "create extension citext" > three.txt 2>&1
  psql -w -d learner -q -tA -c "select count(*) as citext_installed from pg_extension where extname = 'citext'" >> three.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U cm_r1 -d learner -q -c "create extension postgres_fdw" >> three.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select extname, (select rolname from pg_roles where oid = extowner) as owner from pg_extension where extname = 'citext'" >> three.txt
  psql -w -d learner -q -tA -c "select 'ABC'::citext = 'abc' as the_type_works" >> three.txt
  psql -w -d learner -q -c "comment on extension citext is 'mine for the task'"
  psql -w -d learner -q -tA -F '|' -c "select e.extname, e.extversion, n.nspname as schema, coalesce(d.description, '') as comment from pg_extension e join pg_namespace n on n.oid = e.extnamespace left join pg_description d on d.objoid = e.oid order by e.extname" >> three.txt
  createdb cm_d1
  psql -w -d cm_d1 -q -tA -F '|' -c "select (select count(*) from pg_extension where extname = 'citext') as installed_here, (select count(*) from pg_available_extensions where name = 'citext') as available_here" >> three.txt
  psql -w -d cm_d1 -q -tA -c "select 'ABC'::citext = 'abc'" >> three.txt 2>&1
  dropdb cm_d1
  psql -w -d learner -q -c "drop extension citext"
  psql -w -d learner -q -c "revoke create on schema public from cm_r1"
  psql -w -d learner -q -c "revoke create on database learner from cm_r1"
  psql -w -d learner -q -c "drop role cm_r1"
  mysql learner -t -e "select count(*) as plugins, (select count(*) from mysql.component) as components, (select count(*) from mysql.func) as loadable_functions from information_schema.plugins" > four.txt
  mysql learner -t -e "select plugin_type, count(*) as n from information_schema.plugins group by plugin_type order by plugin_type" >> four.txt
  mysql learner -t -e "select plugin_name, plugin_status, plugin_type from information_schema.plugins where plugin_library is not null order by plugin_name" >> four.txt
  ls /usr/lib/mysql/plugin/*.so | wc -l >> four.txt
  mysql learner -e "install plugin cm_nosuch soname 'cm_nosuch.so'" >> four.txt 2>&1
  mysql learner -e "create function cm_fn1 returns integer soname 'cm_nosuch.so'" >> four.txt 2>&1
  sqlite3 cm.db "select count(*) as builtin_functions from pragma_function_list()" >> four.txt
  sqlite3 cm.db "select count(*) as modules from pragma_module_list()" >> four.txt
  sqlite3 cm.db "select name from pragma_module_list() where name like 'fts%' or name like 'rtree%' order by name" >> four.txt
  sqlite3 cm.db "select compile_options from pragma_compile_options() where compile_options like '%LOAD_EXTENSION%'" >> four.txt
  sqlite3 cm.db "select load_extension('cm_nosuch')" >> four.txt 2>&1
  rm -f cm.db
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname <> 'plpgsql') as extensions_left, (select count(*) from pg_roles where rolname like 'cm%') as roles_left" >> four.txt
  ls cm.db 2>&1 | sed 's/.*: //' >> four.txt
checks:
  - name: "what the extension owns"
    run: cd /home/learner/lab/ce-deps && test -s one.txt && cat one.txt
    expect: |
      ERROR:  cannot drop function hstore(text,text) because extension hstore requires it
      HINT:  You can drop extension hstore instead.
      61
      ERROR:  cannot drop function cm_f1(hstore) because extension hstore requires it
      HINT:  You can drop extension hstore instead.
      60
  - name: "what depends on it"
    run: cd /home/learner/lab/ce-deps && test -s two.txt && cat two.txt
    expect: |
      ERROR:  cannot drop extension hstore because other objects depend on it
      DETAIL:  column h of table cm_t1 depends on type hstore
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      2
      NOTICE:  drop cascades to column h of table cm_t1
      1|1
      1.1|{cube}
      1.2|{cube}
      ERROR:  required extension "cube" is not installed
      HINT:  Use CREATE EXTENSION ... CASCADE to install required extensions too.
      NOTICE:  installing required extension "cube"
      cube|1.5
      earthdistance|1.2
      ERROR:  cannot drop extension cube because other objects depend on it
      DETAIL:  extension earthdistance depends on extension cube
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      NOTICE:  drop cascades to extension earthdistance
      0
  - name: "who may install one, and where it exists"
    run: cd /home/learner/lab/ce-deps && test -s three.txt && cat three.txt
    expect: |
      1
      ERROR:  permission denied to create extension "postgres_fdw"
      HINT:  Must be superuser to create this extension.
      citext|cm_r1
      t
      citext|1.8|public|mine for the task
      plpgsql|1.0|pg_catalog|PL/pgSQL procedural language
      0|1
      ERROR:  type "citext" does not exist
      LINE 1: select 'ABC'::citext = 'abc'
                            ^
  - name: "the same question in the other two engines"
    run: cd /home/learner/lab/ce-deps && test -s four.txt && cat four.txt
    expect: |
      +---------+------------+--------------------+
      | plugins | components | loadable_functions |
      +---------+------------+--------------------+
      |      49 |          0 |                  0 |
      +---------+------------+--------------------+
      +--------------------+----+
      | plugin_type        | n  |
      +--------------------+----+
      | AUDIT              |  2 |
      | AUTHENTICATION     |  4 |
      | DAEMON             |  2 |
      | FTPARSER           |  1 |
      | INFORMATION SCHEMA | 27 |
      | STORAGE ENGINE     | 13 |
      +--------------------+----+
      +-------------+---------------+----------------+
      | plugin_name | plugin_status | plugin_type    |
      +-------------+---------------+----------------+
      | auth_socket | ACTIVE        | AUTHENTICATION |
      +-------------+---------------+----------------+
      27
      ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/cm_nosuch.so' (errno: 11 /usr/lib/mysql/plugin/cm_nosuch.so: cannot open shared object file: No such file or directory)
      ERROR 1126 (HY000) at line 1: Can't open shared library 'cm_nosuch.so' (errno: 11 /usr/lib/mysql/plugin/cm_nosuch.so: cannot open shared object file: No such file or directory)
      211
      18
      fts3
      fts3tokenize
      fts4
      fts4aux
      fts5
      fts5vocab
      rtree
      rtree_i32
      ENABLE_LOAD_EXTENSION
      Error: stepping, cm_nosuch.so: cannot open shared object file: No such file or directory
      0|0
      No such file or directory
```
