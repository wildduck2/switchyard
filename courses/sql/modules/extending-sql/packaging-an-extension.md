---
id: packaging-an-extension
title: "Packaging an extension"
summary: "Three files on disk and one statement in the database: the control file, the script and the makefile that turn four lessons of catalog work into something someone else can install."
minutes: 45
objectives:
  - "Write a control file, a version script and a PGXS makefile for an extension of your own."
  - "Install it with make and create it with one statement, and read the rows that statement wrote."
  - "Say what an extension membership dependency allows and what it forbids."
  - "Say what a trusted extension is, and who may install one."
  - "Explain what a configuration table is for, and why its data survives a dump."
  - "Compare the arrangement with the only loading mechanisms MySQL and SQLite offer."
---

The last four lessons built a type, six operators, an aggregate and an operator class, one statement at a time, by hand. Everything they built is gone now, because each lesson dropped what it made. That is the problem this lesson is about. A type that takes five lessons to build and disappears when you close the terminal is not something you can give anyone.

An extension is the answer, and it is three files. A control file that says what the thing is called and what version it is, one or more script files holding the statements, and a makefile that copies both into the directories the server reads. After that, installing the whole of the last four lessons in any database is one statement, and removing it is one statement.

Nothing in this lesson is new behaviour. Every object it creates is one you have already created by hand. What is new is a name for the set of them, a row that owns them, and a procedure for getting the files onto a machine.

The lab is a directory under the temporary filesystem with the three files in it, plus a second extension with no C in it at all, beside the course MySQL server and a SQLite file.

## The three files, and where they have to go

```console runnable
$ cd /var/tmp/ex-lab && /bin/ls -1
Makefile
pinlist--1.0.sql
pinlist.control
semver--1.0.sql
semver.c
semver.control
```

Six files, which are two extensions. The semver one is the type from the last four lessons: a control file, a version script and the C source. The pinlist one is a second extension used later in the lesson, and it has no C at all.

```console runnable
$ /usr/bin/stat -c '%a %U:%G %n' /var/tmp/ex-lab/semver.control /var/tmp/ex-lab/semver--1.0.sql /var/tmp/ex-lab/semver.c /var/tmp/ex-lab/Makefile
644 learner:learner /var/tmp/ex-lab/semver.control
644 learner:learner /var/tmp/ex-lab/semver--1.0.sql
644 learner:learner /var/tmp/ex-lab/semver.c
644 learner:learner /var/tmp/ex-lab/Makefile
```

Ordinary files, readable by everybody, in a directory the server can read. That mattered three lessons ago and it still does.

The server reads extensions out of two directories, and both are reported by the same program that reports the header location.

```console runnable
$ pg_config --sharedir
/usr/share/postgresql/18
```

```console runnable
$ pg_config --pkglibdir
/usr/lib/postgresql/18/lib
```

The first has an extension subdirectory holding every control file and every script on this machine.

```console runnable
$ /bin/ls /usr/share/postgresql/18/extension | /usr/bin/grep -c ''
244
```

```console runnable
$ /bin/ls /usr/share/postgresql/18/extension | /usr/bin/grep -c '\.control$'
60
```

Two hundred and forty four files, sixty of them control files, which is sixty extensions in a hundred and eighty four scripts. The server offers exactly what it finds there.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as available from pg_available_extensions"
60
```

Sixty available, which is the same number, because availability is a directory listing rather than a catalog.

## The control file

```console runnable
$ /bin/cat /var/tmp/ex-lab/semver.control
comment = 'three part version numbers with a real ordering'
default_version = '1.0'
module_pathname = '$libdir/semver'
relocatable = true
trusted = true
```

Five lines. The comment is what the listings show. The default version is which script runs when you say create extension with no version, and it has to match the script's file name exactly. The module pathname is what the script's placeholder expands to, written with a placeholder of its own that the server expands at load time, which is the form from the type lesson that makes a package portable. Relocatable says the extension may be moved to another schema afterwards, which the next lesson is about. Trusted says a user who is not a superuser may install it, which a section near the end of this lesson measures.

Two of the server's own, for comparison.

```console runnable
$ /bin/cat /usr/share/postgresql/18/extension/citext.control
# citext extension
comment = 'data type for case-insensitive character strings'
default_version = '1.8'
module_pathname = '$libdir/citext'
relocatable = true
trusted = true
```

```console runnable
$ /bin/cat /usr/share/postgresql/18/extension/hstore.control
# hstore extension
comment = 'data type for storing sets of (key, value) pairs'
default_version = '1.8'
module_pathname = '$libdir/hstore'
relocatable = true
trusted = true
```

The same five fields in the same order, with a comment line on top. These two are supplied modules from [[the-supplied-modules]], and nothing about their control files is different in kind from ours.

## The script

```console runnable
$ /usr/bin/grep -c '' /var/tmp/ex-lab/semver--1.0.sql
106
```

A hundred and six lines, which is the last four lessons with the exploration taken out.

```console runnable
$ /usr/bin/head -1 /var/tmp/ex-lab/semver--1.0.sql
\echo Use "CREATE EXTENSION semver" to load this file. \quit
```

That line is the guard, and it is the first line of every extension script the server ships. The command loads a file into psql, so the echo prints and the quit stops reading. What it stops is someone running the script by hand, which would create every object with no extension row owning any of them.

```console runnable
$ /usr/bin/sed -n '3,12p' /var/tmp/ex-lab/semver--1.0.sql
CREATE TYPE semver;

CREATE FUNCTION semver_in(cstring) RETURNS semver
    AS 'MODULE_PATHNAME', 'semver_in' LANGUAGE c IMMUTABLE STRICT;

CREATE FUNCTION semver_out(semver) RETURNS cstring
    AS 'MODULE_PATHNAME', 'semver_out' LANGUAGE c IMMUTABLE STRICT;

CREATE FUNCTION semver_recv(internal) RETURNS semver
    AS 'MODULE_PATHNAME', 'semver_recv' LANGUAGE c IMMUTABLE STRICT;
```

The shell of the type, the two conversion functions, the receive function. All of it is what the type lesson typed one statement at a time.

```console runnable
$ /usr/bin/grep -c MODULE_PATHNAME /var/tmp/ex-lab/semver--1.0.sql
13
```

Thirteen functions, each naming the same placeholder rather than a path. That word is substituted by the server when the script runs, with the value from the control file.

```console runnable
$ /usr/bin/sed -n '/CREATE OPERATOR CLASS/,/semver_cmp(semver, semver);/p' /var/tmp/ex-lab/semver--1.0.sql
CREATE OPERATOR CLASS semver_ops
    DEFAULT FOR TYPE semver USING btree AS
        OPERATOR 1 <,
        OPERATOR 2 <=,
        OPERATOR 3 =,
        OPERATOR 4 >=,
        OPERATOR 5 >,
        FUNCTION 1 semver_cmp(semver, semver);
```

```console runnable
$ /usr/bin/tail -7 /var/tmp/ex-lab/semver--1.0.sql
CREATE AGGREGATE max (semver) (
    SFUNC = semver_larger,
    STYPE = semver,
    SORTOP = >,
    COMBINEFUNC = semver_larger,
    PARALLEL = safe
);
```

The class from the lesson before, and an aggregate named after the built in one, which is how a type ships its own maximum. Nothing in the script is a statement you have not already written by hand.

And the guard, tried.

```console runnable
$ psql -w -X -d learner -f /var/tmp/ex-lab/semver--1.0.sql 2>&1 | /usr/bin/head -3
Use "CREATE EXTENSION semver" to load this file.
```

One line and nothing else happened. The rest of the file was never read.

## The C and the makefile

```console runnable
$ /usr/bin/grep -c '' /var/tmp/ex-lab/semver.c
194
```

```console runnable
$ /usr/bin/grep -c PG_FUNCTION_INFO_V1 /var/tmp/ex-lab/semver.c
13
```

A hundred and ninety four lines of C declaring thirteen functions, which is the type lesson's file plus the six comparison wrappers and a larger function the aggregate needs. Writing the comparisons in C rather than in SQL is deliberate: the operator lesson showed that a single expression SQL function is inlined by the planner, and an inlined implementation takes the operator out of the plan along with everything the operator promised.

```console runnable
$ /bin/cat /var/tmp/ex-lab/Makefile
MODULES = semver
EXTENSION = semver pinlist
DATA = semver--1.0.sql pinlist--1.0.sql
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
```

Six lines, and five of them are variables. Modules names a shared library to build from a source file of the same name. Extension names the control files to install, and this makefile has two of them. Data names the script files. The last two lines are the whole mechanism: ask the server's own configuration program where its makefile fragment is, and include it. That fragment is called PGXS, it ships with the server development package, and it knows how to compile against the server headers and where everything belongs.

```console runnable
$ cd /var/tmp/ex-lab && make 2>&1 | /usr/bin/awk '{print NR, $1, NF}'
1 gcc 46
2 gcc 47
3 /usr/bin/clang-21 24
```

Three commands. Two gcc calls with four dozen arguments each, which compile the source and link the library, and one clang call which produces a bitcode file. The bitcode is for the server's just in time compiler, which can inline a C function into a query plan if it has the bitcode for it, and PGXS builds it when the server was built with that support.

```console runnable
$ cd /var/tmp/ex-lab && /bin/ls -1
Makefile
pinlist--1.0.sql
pinlist.control
semver--1.0.sql
semver.bc
semver.c
semver.control
semver.o
semver.so
```

```console runnable
$ cd /var/tmp/ex-lab && make 2>&1 | /usr/bin/head -2
make: Nothing to be done for 'all'.
```

Three new files and nothing to do a second time, which is make doing what make does.

## Installing it

```console runnable
$ cd /var/tmp/ex-lab && sudo make install 2>&1 | /usr/bin/awk '{print NR, $1, NF}'
1 /bin/mkdir 3
2 /bin/mkdir 3
3 /bin/mkdir 3
4 /usr/bin/install 7
5 /usr/bin/install 7
6 /usr/bin/install 6
7 /bin/mkdir 3
8 /bin/mkdir 3
9 /usr/bin/install 6
10 cd 9
```

Ten commands, and they are all mkdir and install and one cd. There is no compiling here and no database involved. Installing an extension is copying files into two directories, and the only reason it needs a privileged command is that those directories belong to root.

```console runnable
$ /usr/bin/stat -c '%a %U:%G %n' /usr/lib/postgresql/18/lib/semver.so /usr/share/postgresql/18/extension/semver.control /usr/share/postgresql/18/extension/semver--1.0.sql
755 root:root /usr/lib/postgresql/18/lib/semver.so
644 root:root /usr/share/postgresql/18/extension/semver.control
644 root:root /usr/share/postgresql/18/extension/semver--1.0.sql
```

The library is executable and the two text files are not, all three owned by root, which is what an installed package looks like.

```console runnable
$ sudo /usr/bin/find /usr/lib/postgresql/18/lib/bitcode -name 'semver*' | /usr/bin/sort
/usr/lib/postgresql/18/lib/bitcode/semver
/usr/lib/postgresql/18/lib/bitcode/semver.index.bc
/usr/lib/postgresql/18/lib/bitcode/semver/semver.bc
```

The bitcode went to a directory of its own with an index beside it. That is the part of the install that exists purely for the just in time compiler.

## What the server now sees

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as available from pg_available_extensions"
62
```

Sixty two, up from sixty. Two files appeared in a directory and the server offers two more extensions. Nothing was restarted and nothing was told.

```console runnable
$ psql -w -X -d learner -tAc "select name, default_version, installed_version is null as not_installed, comment from pg_available_extensions where name = 'semver'"
semver|1.0|t|three part version numbers with a real ordering
```

```console runnable
$ psql -w -X -d learner -tAc "select version, superuser, trusted, relocatable from pg_available_extension_versions where name = 'semver'"
1.0|t|t|t
```

The first listing is one row per extension with its default version and whether it is installed in this database. The second is one row per version, and it carries the three flags the control file set, of which trusted and superuser are about who may install it.

## One statement

```console runnable
$ psql -w -X -d learner -c "create extension semver"
CREATE EXTENSION
```

That ran the script, in a transaction, with the placeholder substituted, and recorded the result.

```console runnable
$ psql -w -X -d learner -tAc "select string_agg(column_name, ' ' order by ordinal_position) from information_schema.columns where table_name = 'pg_extension'"
oid extname extowner extnamespace extrelocatable extversion extconfig extcondition
```

Eight columns. The name, the owner, the schema, whether it may be moved, which version is installed, and two columns about configuration tables that a later section is about.

```console runnable
$ psql -w -X -d learner -tAc "select extname, extnamespace::regnamespace, extrelocatable, extversion, extconfig is null as no_config from pg_extension where extname = 'semver'"
semver|public|t|1.0|t
```

```console runnable
$ psql -w -X -d learner -c "\dx semver"
                                 List of installed extensions
  Name  | Version | Default version | Schema |                   Description                   
--------+---------+-----------------+--------+-------------------------------------------------
 semver | 1.0     | 1.0             | public | three part version numbers with a real ordering
(1 row)
```

```console runnable
$ psql -w -X -d learner -c "\dx+ semver"
           Objects in extension "semver"
                 Object description                 
----------------------------------------------------
 function max(semver)
 function semver_cmp(semver,semver)
 function semver_eq(semver,semver)
 function semver_ge(semver,semver)
 function semver_gt(semver,semver)
 function semver_in(cstring)
 function semver_larger(semver,semver)
 function semver_le(semver,semver)
 function semver_lt(semver,semver)
 function semver_major(semver)
 function semver_ne(semver,semver)
 function semver_out(semver)
 function semver_recv(internal)
 function semver_send(semver)
 operator <(semver,semver)
 operator <=(semver,semver)
 operator <>(semver,semver)
 operator =(semver,semver)
 operator >(semver,semver)
 operator >=(semver,semver)
 operator class semver_ops for access method btree
 operator family semver_ops for access method btree
 type semver
 type semver[]
(24 rows)
```

Twenty four objects, listed in one place for the first time in five lessons. Fourteen functions, six operators, a class, a family and two types, because the array type came along with the base type as it always does.

```console runnable
$ psql -w -X -d learner -tAc "select classid::regclass, count(*) from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'semver') and deptype = 'e' group by classid order by count(*) desc"
pg_proc|14
pg_operator|6
pg_type|2
pg_opclass|1
pg_opfamily|1
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'semver') and deptype = 'e'"
24
```

The same twenty four as rows in the dependency catalog, with a type of dependency meaning extension membership. Those rows are what makes the extension a thing rather than a label.

## What the placeholder became

```console runnable
$ psql -w -X -d learner -tAc "select p.proname, l.lanname, p.probin, p.prosrc from pg_proc p join pg_language l on l.oid = p.prolang where p.proname = 'semver_in'"
semver_in|c|$libdir/semver|semver_in
```

The language is C, the body is a symbol name, and the library is the placeholder with the directory part still unexpanded. The server stores what the control file said and expands it when the library is first needed, which is why the same row works on a machine where the library lives somewhere else.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_proc where probin = '\$libdir/semver'"
13
```

Thirteen rows carry it, which is every function in the extension that has C behind it.

## Twice

```console runnable
$ psql -w -X -d learner -c "create extension semver" 2>&1 | /usr/bin/head -2
ERROR:  extension "semver" already exists
```

```console runnable
$ psql -w -X -d learner -c "create extension if not exists semver" 2>&1 | /usr/bin/head -2
NOTICE:  extension "semver" already exists, skipping
CREATE EXTENSION
```

The second form is the one to put in a script that may run more than once. Neither form runs the version script twice.
## Everything the module built, from one statement

The last four lessons each built part of this by hand. Here it is all at once, with a table to use it on.

```console runnable
$ psql -w -X -q -d learner -c "create table ex_rel (id int, pkg text, v semver) with (autovacuum_enabled = false)" -c "insert into ex_rel select g, 'p' || (g % 4), ((g % 7) + 1 || '.' || (g % 13) || '.' || (g % 3))::semver from generate_series(1, 2000) g" -c "analyze ex_rel"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as rows, count(distinct v) as versions from ex_rel"
2000|273
```

A count of distinct values over the type, which the type lesson could not do and the class lesson fixed. It works here because the script created the class.

```console runnable
$ psql -w -X -d learner -tAc "select v::text as version from ex_rel order by v desc limit 1"
7.12.2
```

Ten after nine, which is the whole reason the type exists.

```console runnable
$ psql -w -X -q -d learner -c "create index ex_rel_v on ex_rel (v)" -c "analyze ex_rel"
```

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select * from ex_rel where v = '3.5.1'"
                QUERY PLAN                 
-------------------------------------------
 Bitmap Heap Scan on ex_rel
   Recheck Cond: (v = '3.5.1'::semver)
   ->  Bitmap Index Scan on ex_rel_v
         Index Cond: (v = '3.5.1'::semver)
(4 rows)
```

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select max(v) from ex_rel"
                           QUERY PLAN                            
-----------------------------------------------------------------
 Result
   InitPlan 1
     ->  Limit
           ->  Index Only Scan Backward using ex_rel_v on ex_rel
                 Index Cond: (v IS NOT NULL)
(5 rows)
```

```console runnable
$ psql -w -X -d learner -tAc "select max(v)::text from ex_rel"
7.12.2
```

An index condition over our type, and a maximum with no aggregate node in it at all, because the script declared the sort operator and put the operator in a family. That rewrite took the whole of the aggregate lesson and the whole of the class lesson to earn, and it arrived here with the extension.

```console runnable
$ psql -w -X -d learner -tAc "select n_distinct, array_length(histogram_bounds::text::text[], 1) as hist from pg_stats where tablename = 'ex_rel' and attname = 'v'"
-0.1365|101
```

A negative distinct count, which is a fraction, and a hundred and one histogram bounds over a type the server first saw a minute ago. The statistics collector found a comparison because the class says which function that is.

## A member is not yours to drop

```console runnable
$ psql -w -X -d learner -c "drop function semver_cmp(semver, semver)" 2>&1 | /usr/bin/head -3
ERROR:  cannot drop function semver_cmp(semver,semver) because extension semver requires it
HINT:  You can drop extension semver instead.
```

```console runnable
$ psql -w -X -d learner -c "drop type semver" 2>&1 | /usr/bin/head -3
ERROR:  cannot drop type semver because extension semver requires it
HINT:  You can drop extension semver instead.
```

Neither of them. Those two objects are members of the extension, and the server will not let a member be dropped on its own, because the extension promises to recreate exactly the set it created. The hint says the only supported way out.

That is the dependency type the earlier count was about. It is not a restriction the script asked for; it is what membership means.

A member may be taken out, which is a different thing from dropping it.

```console runnable
$ psql -w -X -d learner -c "alter extension semver drop function semver_major(semver)"
ALTER EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'semver') and deptype = 'e'"
23
```

```console runnable
$ psql -w -X -d learner -c "alter extension semver add function semver_major(semver)"
ALTER EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'semver') and deptype = 'e'"
24
```

Twenty three and then twenty four again. The first statement did not touch the function at all; it removed the membership row, which leaves an ordinary function you may now drop or keep. The second put it back. That pair is how a package takes over an object that already existed, and how it disowns one it no longer wants to carry.

## Dropping it

```console runnable
$ psql -w -X -d learner -c "drop extension semver" 2>&1 | /usr/bin/head -4
ERROR:  cannot drop extension semver because other objects depend on it
DETAIL:  column v of table ex_rel depends on type semver
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

Not while something outside the extension depends on something inside it. The table's column is not a member, so it is not the extension's business to drop, and the server stops rather than guess.

```console runnable
$ psql -w -X -d learner -c "drop extension semver cascade" 2>&1 | /usr/bin/head -3
NOTICE:  drop cascades to column v of table ex_rel
DROP EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as columns_left from information_schema.columns where table_name = 'ex_rel'"
2
```

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_type where typname like 'semver%'), (select count(*) from pg_proc where proname like 'semver%'), (select count(*) from pg_opclass where opcname like 'semver%')"
0|0|0
```

The cascade took the column with it, which is the honest consequence of dropping a type a table is using, and nothing of the extension is left: no type, no function, no class. One statement removed what four lessons built, which is the symmetry the whole arrangement is for.

```console runnable
$ psql -w -X -q -d learner -c "drop table ex_rel"
```

## Two things that are not there

```console runnable
$ psql -w -X -d learner -c "create extension semver version '2.0'" 2>&1 | /usr/bin/head -2
ERROR:  extension "semver" has no installation script nor update path for version "2.0"
```

A version is a file name. There is no script for that version and no path of upgrades leading to it, so the request cannot be satisfied, and the message says both halves.

```console runnable
$ psql -w -X -d learner -c "create extension nosuchthing" 2>&1 | /usr/bin/head -3
ERROR:  extension "nosuchthing" is not available
HINT:  The extension must first be installed on the system where PostgreSQL is running.
```

And an extension that has no control file anywhere is not a thing the server knows about at all. The hint is pointing at this lesson: availability is a file on the machine, and no statement inside the database can create one.

## A schema of its own

```console runnable
$ psql -w -X -q -d learner -c "create schema vers"
```

```console runnable
$ psql -w -X -d learner -c "create extension semver with schema vers"
CREATE EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select extname, extnamespace::regnamespace, extrelocatable from pg_extension where extname = 'semver'"
semver|vers|t
```

The extension is relocatable, and this is the schema it was put in. Every object the script created went there.

```console runnable
$ psql -w -X -d learner -c "select '1.2.3'::semver" 2>&1 | /usr/bin/head -3
ERROR:  type "semver" does not exist
LINE 1: select '1.2.3'::semver
                        ^
```

```console runnable
$ psql -w -X -d learner -c "select '1.10.0'::vers.semver > '1.9.0'::vers.semver" 2>&1 | /usr/bin/head -3
ERROR:  operator does not exist: vers.semver > vers.semver
LINE 1: select '1.10.0'::vers.semver > '1.9.0'::vers.semver
                                     ^
```

The type can be named with its schema, and the operators cannot be named at all, because an operator is found by searching the path rather than by being written down. That is the one consequence of a schema of its own that surprises people.

```console runnable
$ psql -w -X -d learner -c "set search_path = public, vers" -c "select '1.10.0'::semver > '1.9.0'::semver"
SET
 ?column? 
----------
 t
(1 row)
```

```console runnable
$ psql -w -X -d learner -tAc "select n.nspname, count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.probin = '\$libdir/semver' group by n.nspname"
vers|13
```

With the schema on the path the same comparison works, and every C function in the extension is in that schema. Which is why most extensions that define operators are installed into a schema that is on everybody's path, and why the ones that are not say so in their documentation.

```console runnable
$ psql -w -X -q -d learner -c "drop extension semver" -c "drop schema vers"
```

## An extension with no C in it

```console runnable
$ /bin/cat /var/tmp/ex-lab/pinlist.control
comment = 'a table of pinned versions, in SQL only'
default_version = '1.0'
relocatable = true
```

Three lines. No module pathname, because there is no library, and not trusted, which the next section is about.

```console runnable
$ /bin/cat /var/tmp/ex-lab/pinlist--1.0.sql
\echo Use "CREATE EXTENSION pinlist" to load this file. \quit

CREATE TABLE pin_notes (
    k text PRIMARY KEY,
    note text NOT NULL
);

SELECT pg_extension_config_dump('pin_notes', '');

CREATE TABLE pin_scratch (
    k text PRIMARY KEY,
    note text NOT NULL
);
```

Two tables and one function call. Everything here is a statement you could type.

```console runnable
$ /usr/bin/grep -E 'MODULES|EXTENSION|DATA' /var/tmp/ex-lab/Makefile
MODULES = semver
EXTENSION = semver pinlist
DATA = semver--1.0.sql pinlist--1.0.sql
```

One makefile builds both. Modules names the library, extension names both control files, data names both scripts, and an extension with no library simply does not appear in the first variable. That is the whole difference between a package with C in it and one without.

```console runnable
$ psql -w -X -d learner -tAc "select version, superuser, trusted, relocatable from pg_available_extension_versions where name = 'pinlist'"
1.0|t|f|t
```

```console runnable
$ psql -w -X -d learner -c "create extension pinlist"
CREATE EXTENSION
```

No compiling involved anywhere, and the result is an extension exactly like the other one.

## A configuration table

The function call in the middle of that script is the one thing in this lesson that exists only for extensions.

```console runnable
$ psql -w -X -d learner -tAc "select array_length(extconfig, 1) as config_tables, extcondition from pg_extension where extname = 'pinlist'"
1|{""}
```

```console runnable
$ psql -w -X -d learner -tAc "select c.relname from pg_extension e, unnest(e.extconfig) t(oid) join pg_class c on c.oid = t.oid where e.extname = 'pinlist'"
pin_notes
```

One table is marked, with an empty condition, and that mark is in the extension's own row. Here is what it buys.

```console runnable
$ psql -w -X -d learner -tAc "select pg_extension_config_dump('pin_scratch', '')" 2>&1 | /usr/bin/head -2
ERROR:  pg_extension_config_dump() can only be called from an SQL script executed by CREATE EXTENSION
```

It cannot be called from anywhere else. The function records a fact about the script that is running, so the server only accepts it while a script is running.

```console runnable
$ psql -w -X -q -d learner -c "insert into pin_notes values ('a', 'keep me')" -c "insert into pin_scratch values ('b', 'do not keep me')"
```

```console runnable
$ pg_dump -d learner --inserts | /usr/bin/grep -c "CREATE EXTENSION IF NOT EXISTS pinlist"
1
```

```console runnable
$ pg_dump -d learner --inserts | /usr/bin/grep -c 'CREATE TABLE public.pin_notes'
0
```

```console runnable
$ pg_dump -d learner --inserts | /usr/bin/grep -c 'INSERT INTO public.pin_notes'
1
```

```console runnable
$ pg_dump -d learner --inserts | /usr/bin/grep -c 'INSERT INTO public.pin_scratch'
0
```

Four readings, and together they are the point. A dump of this database contains the statement that recreates the extension, which is how the two tables come back. It does not contain the statement that creates the marked table, because creating the extension creates it. It does contain the marked table's rows, and it does not contain the other table's rows.

So a configuration table is a table whose structure belongs to the extension and whose contents belong to you. Any extension with settings, a rule list or a dictionary in a table needs exactly this, or a dump and restore would silently reset it.

```console runnable
$ psql -w -X -d learner -c "drop extension pinlist"
DROP EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_class where relname like 'pin_%'"
0
```

Both tables went with the extension, marked or not. The mark changes what a dump keeps, not who owns the table.

## Who may install which

```console runnable
$ psql -w -X -d learner -c "create role ex_user login password 'labpass'" 2>&1 | sed -E "s/password '.*/password '<the password>'/"
CREATE ROLE
```

```console runnable
$ psql -w -X -q -d learner -c "grant create on database learner to ex_user"
```

A role with a password and the right to create objects in this database, which is what a trusted extension requires.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U ex_user -d learner -c "create extension pinlist" 2>&1 | /usr/bin/head -3
ERROR:  permission denied to create extension "pinlist"
HINT:  Must be superuser to create this extension.
```

The pinlist control file did not say trusted, so this is a superuser operation and the hint says so plainly.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U ex_user -d learner -c "create extension semver" 2>&1 | /usr/bin/head -3
CREATE EXTENSION
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U ex_user -d learner -tAc "select extname, extowner::regrole, extversion from pg_extension where extname = 'semver'"
semver|ex_user|1.0
```

The semver one did say trusted, and the same role installed it and owns it. Trusted is how an extension declares that its contents are safe for a user who is not a superuser to create, and the server enforces nothing else about it.

Which makes the flag a promise, and the promise is a real one here, because this extension has a C library in it. A trusted extension with C in it is trusted in the sense that an administrator put the library on the machine deliberately; the installation is still a privileged act, performed when the file was copied rather than when the statement ran. That is why installing the files needs root and creating the extension does not.

```console runnable
$ psql -w -X -d learner -tAc "select v.trusted, count(*) from pg_available_extension_versions v join pg_available_extensions a using (name) where v.version = a.default_version group by v.trusted order by v.trusted"
f|36
t|26
```

Sixty two available, and twenty six of them trusted. Which ones those are is a decision made by whoever packaged them, written in a text file, five lines long.

```console runnable
$ psql -w -X -q -d learner -c "drop extension semver" -c "revoke create on database learner from ex_user" -c "drop role ex_user"
```

## The test target

```console runnable
$ cd /var/tmp/ex-lab && make installcheck 2>&1 | /usr/bin/head -2
make: Nothing to be done for 'installcheck'.
```

PGXS has a target for running the extension's own tests against an installed copy, and ours declares none, so there is nothing to do. A real package sets a variable naming its test scripts and keeps the expected output beside them, and that target runs them through the same harness the server's own tests use. It is the one part of the arrangement this lesson does not use, and the reason to mention it is that it exists and costs nothing to adopt.

## MySQL

There is no packaging statement here in the sense this lesson means, because there is nothing to package. With no user defined types and no user defined operators, the set of objects an extension would carry does not exist. What this engine has instead is two mechanisms for loading compiled code, and both of them are a file name.

```console runnable
$ mysql learner -e "install component 'file://component_semver'" 2>&1 | /usr/bin/head -1
ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/component_semver.so' (errno: 11 /usr/lib/mysql/plugin/component_semver.so: cannot open shared object file: No such file or directory)
```

```console runnable
$ mysql learner -e "select count(*) as n from mysql.component"
n
0
```

A component is the newer of the two. The statement names a file, the server appends it to the plugin directory and opens it, and the refusal is the loader's rather than the parser's. The table that records components is empty on this server.

```console runnable
$ mysql learner -e "install plugin semver soname 'semver.so'" 2>&1 | /usr/bin/head -1
ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/semver.so' (errno: 11 /usr/lib/mysql/plugin/semver.so: cannot open shared object file: No such file or directory)
```

A plugin is the older mechanism and fails the same way for the same reason. Neither statement has a version, a schema, a dependency or a list of objects in it, because there is nothing to list: whatever the library registers, it registers in its own code at load time.

```console runnable
$ mysql learner -e "select plugin_type, count(*) as n from information_schema.plugins group by plugin_type order by plugin_type"
plugin_type	n
AUDIT	2
AUTHENTICATION	4
DAEMON	2
FTPARSER	1
INFORMATION SCHEMA	27
STORAGE ENGINE	13
```

```console runnable
$ mysql learner -e "show variables like 'plugin_dir'"
Variable_name	Value
plugin_dir	/usr/lib/mysql/plugin/
```

Forty nine plugins of six kinds, which is a generous set, and every one of them is a compiled library implementing one of a fixed list of interfaces decided by the server. There is no control file, no script, no catalog of members, and no statement that creates a named set of SQL objects.

## SQLite

```console runnable
$ sqlite3 /var/tmp/ex-lite.db "select load_extension('/usr/lib/postgresql/18/lib/semver')" 2>&1 | /usr/bin/head -2
Error: stepping, /usr/lib/postgresql/18/lib/semver.so: undefined symbol: psprintf
```

The engine has one loading mechanism, which is a function that opens a shared library and calls an entry point in it. The error is the one the type lesson got for the same reason: the library was built against the Postgres server and half of it lives in that binary.

```console runnable
$ sqlite3 /var/tmp/ex-lite.db "select count(*) as functions from pragma_function_list"
211
```

```console runnable
$ sqlite3 /var/tmp/ex-lite.db "select count(*) as recorded from sqlite_master"
0
```

Two hundred and eleven functions, which is the same number as before any of this, and nothing recorded in the database file. That second reading is the real difference. A loaded extension here is a property of one connection to one process, registered by a program at run time, and the database file carries no record of which extensions were used to build it. In Postgres the extension is a row in the database: a dump knows about it, a restore recreates it, and the version is written down.

## Taking it off the machine

```console runnable
$ cd /var/tmp/ex-lab && sudo make uninstall 2>&1 | /usr/bin/awk '{print NR, $1, NF}'
1 rm 4
2 rm 4
3 rm 3
4 rm 3
5 rm 3
```

```console runnable
$ /bin/ls /usr/share/postgresql/18/extension/semver.control /usr/lib/postgresql/18/lib/semver.so 2>&1 | /usr/bin/head -2
ls: cannot access '/usr/share/postgresql/18/extension/semver.control': No such file or directory
ls: cannot access '/usr/lib/postgresql/18/lib/semver.so': No such file or directory
```

```console runnable
$ sudo /usr/bin/find /usr/lib/postgresql/18/lib/bitcode -name 'semver*' | /usr/bin/grep -c ''
0
```

PGXS has an uninstall target, and it removes exactly the five files the install put there, including the bitcode. There is nothing else to undo, because installing never touched a database.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as available from pg_available_extensions"
60
```

Back to sixty available, which is the whole of what an uninstall means. Any database that still had the extension created would now have objects whose library is missing, which is why uninstalling a package and dropping it from every database are two separate jobs in that order.

```console runnable
$ cd /var/tmp/ex-lab && make clean 2>&1 | /usr/bin/head -3
rm -f semver.so semver.o  \
    semver.bc
```

```console runnable
$ cd /var/tmp/ex-lab && /bin/ls -1
Makefile
pinlist--1.0.sql
pinlist.control
semver--1.0.sql
semver.c
semver.control
```

```console runnable
$ cd /var/tmp && /bin/rm -rf /var/tmp/ex-lab /var/tmp/ex-lite.db
```

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_extension where extname in ('semver', 'pinlist')), (select count(*) from pg_type where typname like 'semver%'), (select count(*) from pg_roles where rolname = 'ex_user'), (select count(*) from pg_namespace where nspname = 'vers')"
0|0|0|0
```

```console runnable
$ mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner'"
n
0
```

```console runnable
$ /bin/ls /var/tmp/ex-lab
ls: cannot access '/var/tmp/ex-lab': No such file or directory
```

No extension, no type, no role, no schema, nothing in the other engine and no directory. Three files and one statement, undone.

## What to remember

An extension is three kinds of file: a control file naming the version, one script per version holding ordinary statements, and a makefile that copies them into the two directories the server reads.

The makefile is five variables and an include. Asking the server's own configuration program where its makefile fragment lives is what makes the build portable; nothing else in the file knows where anything is.

Installing is copying files, and it needs root because those directories belong to root. It involves no database and no server restart, and the server offers the new extension the moment the control file exists.

The first line of a script is a guard that prints a message and quits, so running the file by hand creates nothing. Every statement after it is one you could have typed, and the placeholder for the library path is substituted by the server from the control file.

One statement runs the script in a transaction and records the result, and every object the script created gets a membership row. Those rows are why a member cannot be dropped on its own and why one statement can remove the whole set.

Taking a member out of an extension does not touch the object, and adding one does not change it either. Membership is a row, so it can be granted and withdrawn, which is how a package adopts an object that already existed.

A configuration table is marked by a function that only works inside a script. Its structure comes back from the extension and its rows come back from the dump, which is the only way settings survive a restore.

Trusted in the control file is what lets a user who is not a superuser install it, given the right to create objects in the database. It is a promise made by whoever put the files on the machine, not something the server checks.

The other two engines load compiled libraries by file name and record nothing. There is no version, no member list and no dump that knows what was loaded, which is the difference between a package and a file.
```quiz
id: q-ex-files
question: What is an extension, as files on disk?
options:
  - text: A control file naming the version, one script file per version, and a makefile that copies them into the two directories the server reads
    correct: true
    explain: Those three kinds of file are the whole of it. The control file carries the metadata, the script carries ordinary statements, and the makefile is five variables and an include.
  - text: A compiled shared library with an entry point the server calls when the extension is created
    why: A library is optional. The pinlist and vtag extensions in this lesson have no C in them at all, and an extension with a library still needs the control file and the script.
  - text: A row in a catalog table that you insert by hand
    why: The row is what create extension writes, and it cannot be written until the files exist, because availability is a directory listing rather than a catalog.
  - text: A directory under the data directory holding the extension state
    why: Nothing about an extension lives in the data directory. The scripts live under the share directory and the library under the package library directory, both outside any database.
```
```quiz
id: q-ex-guard
question: Why does every extension script start with a line that echoes a message and quits?
options:
  - text: So that running the file through psql by hand creates nothing, rather than creating every object with no extension row owning any of them
    correct: true
    explain: The line is a psql meta-command, so it only has an effect when a client reads the file. Create extension reads the file itself and never sees it.
  - text: So that the server can tell which version of the script it is reading
    why: The version comes from the file name and the control file. The guard carries no version information at all.
  - text: Because the server refuses a script that does not identify itself
    why: Nothing refuses a script without the guard. The guard protects you from running the file the wrong way, which the server has no way to notice.
  - text: Because the first statement of a script runs outside the transaction
    why: The whole script runs in one transaction. The guard is about psql, not about transactions.
```
```quiz
id: q-ex-pathname
question: An extension script writes MODULE_PATHNAME where a library path would go. What ends up in the function row?
options:
  - text: The value from the control file, stored literally with its placeholder for the library directory still unexpanded
    correct: true
    explain: The row holds a string like the one the control file gave, and the server expands the directory part when the library is first needed, which is what makes the same row work on a machine where the library lives elsewhere.
  - text: The absolute path of the library as it was when the extension was created
    why: An absolute path would be the build machine's path. That is exactly what the placeholder exists to avoid, which is why every supplied module uses this form.
  - text: Nothing, because a C function's library is recorded in the extension row rather than the function row
    why: The extension row has eight columns and none of them is a library. Every C function names its own library in its own row.
  - text: The name of the extension, which the server turns into a path at load time
    why: The library name and the extension name need not match, and the server does not derive one from the other. It stores what the control file said.
```
```quiz
id: q-ex-install
question: What does make install do, and what does it need root for?
options:
  - text: It copies the library, the control file and the script into the server's two directories, which belong to root
    correct: true
    explain: No database is involved and nothing is compiled at that point. The server offers the new extension as soon as the control file exists, with no restart and nothing told to it.
  - text: It creates the extension in every database on the server
    why: Installing the files and creating the extension are two separate jobs. A freshly installed extension exists in no database until a statement creates it.
  - text: It compiles the source against the server headers, which live in a root owned directory
    why: Compiling is what make does, and it needs no privileges. The install target only copies files.
  - text: It registers the extension with the server process, which has to be done as the account the server runs as
    why: There is no registration step. The server reads the directory when it is asked, which is why the available count changed with nothing restarted.
```
```quiz
id: q-ex-member
question: Dropping a function that belongs to an extension is refused. Why?
options:
  - text: Because the object has a membership row saying it belongs to the extension, and the extension promises to recreate exactly the set it created
    correct: true
    explain: The refusal names the extension and the hint says to drop the extension instead. Membership is a row in the dependency catalog, one per object the script created.
  - text: Because the function is owned by root, like the files it came from
    why: Ownership is a role, and the function is owned by whoever created the extension. The refusal is about membership rather than privileges.
  - text: Because something else in the extension calls that function
    why: Internal use is a separate kind of dependency. Every member is protected this way, including ones nothing else uses.
  - text: Because the library is still loaded into the server process
    why: A loaded library stops nothing from being dropped, and the same refusal arrives for members of an extension with no library at all.
```
```quiz
id: q-ex-out
question: What does alter extension drop function do to the function?
options:
  - text: Nothing, it removes the membership row and leaves an ordinary function you may now drop or keep
    correct: true
    explain: The member count falls by one and the function is still there. The pair of statements for taking an object out and putting one in is how a package adopts an object that existed before it, and disowns one it no longer carries.
  - text: It drops the function, which is what the name says
    why: The statement is read as dropping the membership rather than the object. The function remained callable after it ran, and a separate statement was needed to drop it.
  - text: It marks the function so that a later drop of the extension will not remove it
    why: There is no such marking. The membership row is the only thing that connects them, and the statement removes it outright.
  - text: It is refused unless the extension has a newer version declaring the function optional
    why: Membership has nothing to do with versions. The statement is accepted at any time by the extension's owner.
```
```quiz
id: q-ex-config
question: What does marking a table as a configuration table change?
options:
  - text: A dump stops carrying the statement that creates the table and starts carrying its rows
    correct: true
    explain: Creating the extension creates the table, so the structure comes back that way, and the rows come back from the dump. Without the mark the rows would be silently lost on a restore.
  - text: It stops the table from being dropped when the extension is dropped
    why: Both tables went with the extension, marked or not. The mark changes what a dump keeps, not who owns the table.
  - text: It lets a user who is not a superuser write to the table
    why: Privileges on the table are granted the ordinary way. The mark is read by the dump program and by nothing else.
  - text: It makes the table's contents part of the extension's version, so an upgrade script can change them
    why: An upgrade script may change anything it likes with ordinary statements. The mark is about the dump, and the function that sets it can only be called from a script.
```
```quiz
id: q-ex-trusted
question: A control file says trusted. What does that allow?
options:
  - text: A user who is not a superuser, with the right to create objects in the database, may create the extension
    correct: true
    explain: Without the flag the same statement is refused with a hint saying a superuser is required. The role that created the trusted one owns it, and nothing else about it is different.
  - text: The server will load the extension's library without checking its magic block
    why: The magic block is checked for every library regardless. Trusted is about who may run create extension.
  - text: The extension may be installed on the machine by a user who is not root
    why: Copying files into the server's directories needs root either way. The flag is read when the statement runs, long after the files are in place.
  - text: The extension's script runs with the privileges of the role that created it
    why: It is the other way round, since a trusted script runs with more privilege than the caller has, which is precisely why the flag is a promise about the contents.
```
```quiz
id: q-ex-other
question: SQLite and MySQL both load compiled libraries by file name. What does neither of them record?
options:
  - text: Anything saying what was loaded, so there is no version, no member list and no dump that knows about it
    correct: true
    explain: The SQLite database file carried nothing after a load attempt, and MySQL's component table is empty. In Postgres the extension is a row in the database, so a dump knows about it and a restore recreates it.
  - text: The path the library was loaded from, which is why both statements take a bare file name
    why: Both engines have a directory setting and MySQL's refusal prints the full path it tried. The path is not the thing that is missing.
  - text: The functions the library registered, which is why neither engine can resolve them
    why: Both engines resolve what a loaded library registers perfectly well. What is missing is a persistent record that something was added.
  - text: The version of the engine the library was built against
    why: Neither engine checks that, and the failure in the lesson was a missing symbol at load time rather than a version mismatch.
```

```task
id: p-ex-build
title: "Three files, built and installed"
folder: /home/learner/lab/ex-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ex-1
  rm -f /home/learner/lab/ex-1/files.txt /home/learner/lab/ex-1/build.txt /home/learner/lab/ex-1/install.txt /home/learner/lab/ex-1/created.txt
  cat > /home/learner/lab/ex-1/semver.c <<'FSEMVER_C'
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/pqformat.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  typedef struct Semver
  {
      int32 major;
      int32 minor;
      int32 patch;
  } Semver;

  static Semver *
  semver_make(int32 a, int32 b, int32 c)
  {
      Semver *v = (Semver *) palloc(sizeof(Semver));

      v->major = a;
      v->minor = b;
      v->patch = c;
      return v;
  }

  PG_FUNCTION_INFO_V1(semver_in);

  Datum
  semver_in(PG_FUNCTION_ARGS)
  {
      char *str = PG_GETARG_CSTRING(0);
      int a, b, c, n = 0;

      if (sscanf(str, "%d.%d.%d%n", &a, &b, &c, &n) != 3 || str[n] != '\0')
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("invalid input syntax for type semver: %s", str)));

      if (a < 0 || b < 0 || c < 0)
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("semver parts must not be negative: %s", str)));

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_out);

  Datum
  semver_out(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_CSTRING(psprintf("%d.%d.%d", v->major, v->minor, v->patch));
  }

  PG_FUNCTION_INFO_V1(semver_recv);

  Datum
  semver_recv(PG_FUNCTION_ARGS)
  {
      StringInfo buf = (StringInfo) PG_GETARG_POINTER(0);
      int32 a = pq_getmsgint(buf, 4);
      int32 b = pq_getmsgint(buf, 4);
      int32 c = pq_getmsgint(buf, 4);

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_send);

  Datum
  semver_send(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);
      StringInfoData buf;

      pq_begintypsend(&buf);
      pq_sendint32(&buf, v->major);
      pq_sendint32(&buf, v->minor);
      pq_sendint32(&buf, v->patch);
      PG_RETURN_BYTEA_P(pq_endtypsend(&buf));
  }

  static int
  semver_compare(Semver *x, Semver *y)
  {
      if (x->major != y->major)
          return x->major < y->major ? -1 : 1;
      if (x->minor != y->minor)
          return x->minor < y->minor ? -1 : 1;
      if (x->patch != y->patch)
          return x->patch < y->patch ? -1 : 1;
      return 0;
  }

  PG_FUNCTION_INFO_V1(semver_cmp);

  Datum
  semver_cmp(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_INT32(semver_compare(x, y));
  }

  PG_FUNCTION_INFO_V1(semver_major);

  Datum
  semver_major(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_INT32(v->major);
  }

  PG_FUNCTION_INFO_V1(semver_lt);

  Datum
  semver_lt(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_BOOL(semver_compare(x, y) < 0);
  }

  PG_FUNCTION_INFO_V1(semver_le);

  Datum
  semver_le(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_BOOL(semver_compare(x, y) <= 0);
  }

  PG_FUNCTION_INFO_V1(semver_eq);

  Datum
  semver_eq(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_BOOL(semver_compare(x, y) == 0);
  }

  PG_FUNCTION_INFO_V1(semver_ne);

  Datum
  semver_ne(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_BOOL(semver_compare(x, y) != 0);
  }

  PG_FUNCTION_INFO_V1(semver_ge);

  Datum
  semver_ge(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_BOOL(semver_compare(x, y) >= 0);
  }

  PG_FUNCTION_INFO_V1(semver_gt);

  Datum
  semver_gt(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_BOOL(semver_compare(x, y) > 0);
  }

  PG_FUNCTION_INFO_V1(semver_larger);

  Datum
  semver_larger(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_POINTER(semver_compare(x, y) >= 0 ? x : y);
  }
  FSEMVER_C
  cat > /home/learner/lab/ex-1/semver.control <<'FSEMVER_CONTROL'
  comment = 'three part version numbers with a real ordering'
  default_version = '1.0'
  module_pathname = '$libdir/semver'
  relocatable = true
  trusted = true
  FSEMVER_CONTROL
  cat > /home/learner/lab/ex-1/semver--1.0.sql <<'FSEMVER__1_0_SQL'
  \echo Use "CREATE EXTENSION semver" to load this file. \quit

  CREATE TYPE semver;

  CREATE FUNCTION semver_in(cstring) RETURNS semver
      AS 'MODULE_PATHNAME', 'semver_in' LANGUAGE c IMMUTABLE STRICT;

  CREATE FUNCTION semver_out(semver) RETURNS cstring
      AS 'MODULE_PATHNAME', 'semver_out' LANGUAGE c IMMUTABLE STRICT;

  CREATE FUNCTION semver_recv(internal) RETURNS semver
      AS 'MODULE_PATHNAME', 'semver_recv' LANGUAGE c IMMUTABLE STRICT;

  CREATE FUNCTION semver_send(semver) RETURNS bytea
      AS 'MODULE_PATHNAME', 'semver_send' LANGUAGE c IMMUTABLE STRICT;

  CREATE TYPE semver (
      INTERNALLENGTH = 12,
      INPUT = semver_in,
      OUTPUT = semver_out,
      RECEIVE = semver_recv,
      SEND = semver_send,
      ALIGNMENT = int4,
      STORAGE = plain
  );

  CREATE FUNCTION semver_cmp(semver, semver) RETURNS int
      AS 'MODULE_PATHNAME', 'semver_cmp' LANGUAGE c IMMUTABLE STRICT;

  CREATE FUNCTION semver_major(semver) RETURNS int
      AS 'MODULE_PATHNAME', 'semver_major' LANGUAGE c IMMUTABLE STRICT;

  CREATE FUNCTION semver_larger(semver, semver) RETURNS semver
      AS 'MODULE_PATHNAME', 'semver_larger' LANGUAGE c IMMUTABLE STRICT;

  CREATE FUNCTION semver_lt(semver, semver) RETURNS boolean
      AS 'MODULE_PATHNAME', 'semver_lt' LANGUAGE c IMMUTABLE STRICT;

  CREATE FUNCTION semver_le(semver, semver) RETURNS boolean
      AS 'MODULE_PATHNAME', 'semver_le' LANGUAGE c IMMUTABLE STRICT;

  CREATE FUNCTION semver_eq(semver, semver) RETURNS boolean
      AS 'MODULE_PATHNAME', 'semver_eq' LANGUAGE c IMMUTABLE STRICT;

  CREATE FUNCTION semver_ne(semver, semver) RETURNS boolean
      AS 'MODULE_PATHNAME', 'semver_ne' LANGUAGE c IMMUTABLE STRICT;

  CREATE FUNCTION semver_ge(semver, semver) RETURNS boolean
      AS 'MODULE_PATHNAME', 'semver_ge' LANGUAGE c IMMUTABLE STRICT;

  CREATE FUNCTION semver_gt(semver, semver) RETURNS boolean
      AS 'MODULE_PATHNAME', 'semver_gt' LANGUAGE c IMMUTABLE STRICT;

  CREATE OPERATOR < (
      LEFTARG = semver, RIGHTARG = semver, FUNCTION = semver_lt,
      COMMUTATOR = >, NEGATOR = >=,
      RESTRICT = scalarltsel, JOIN = scalarltjoinsel
  );

  CREATE OPERATOR > (
      LEFTARG = semver, RIGHTARG = semver, FUNCTION = semver_gt,
      COMMUTATOR = <, NEGATOR = <=,
      RESTRICT = scalargtsel, JOIN = scalargtjoinsel
  );

  CREATE OPERATOR <= (
      LEFTARG = semver, RIGHTARG = semver, FUNCTION = semver_le,
      COMMUTATOR = >=, NEGATOR = >,
      RESTRICT = scalarlesel, JOIN = scalarlejoinsel
  );

  CREATE OPERATOR >= (
      LEFTARG = semver, RIGHTARG = semver, FUNCTION = semver_ge,
      COMMUTATOR = <=, NEGATOR = <,
      RESTRICT = scalargesel, JOIN = scalargejoinsel
  );

  CREATE OPERATOR = (
      LEFTARG = semver, RIGHTARG = semver, FUNCTION = semver_eq,
      COMMUTATOR = =, NEGATOR = <>,
      RESTRICT = eqsel, JOIN = eqjoinsel,
      MERGES
  );

  CREATE OPERATOR <> (
      LEFTARG = semver, RIGHTARG = semver, FUNCTION = semver_ne,
      COMMUTATOR = <>, NEGATOR = =,
      RESTRICT = neqsel, JOIN = neqjoinsel
  );

  CREATE OPERATOR CLASS semver_ops
      DEFAULT FOR TYPE semver USING btree AS
          OPERATOR 1 <,
          OPERATOR 2 <=,
          OPERATOR 3 =,
          OPERATOR 4 >=,
          OPERATOR 5 >,
          FUNCTION 1 semver_cmp(semver, semver);

  CREATE AGGREGATE max (semver) (
      SFUNC = semver_larger,
      STYPE = semver,
      SORTOP = >,
      COMBINEFUNC = semver_larger,
      PARALLEL = safe
  );
  FSEMVER__1_0_SQL
  cat > /home/learner/lab/ex-1/Makefile <<'FMAKEFILE'
  MODULES = semver
  EXTENSION = semver
  DATA = semver--1.0.sql
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  FMAKEFILE
goal: |
  The lab folder already holds the four files of an extension called `semver`: the C source from three lessons ago, a control file, a version script and a makefile. Read them, build them, install them, create the extension and take the whole thing back off the machine.

  1. `files.txt` -- the four file names, the line count and the number of declared functions in the source, the control file, the first line of the script, how many times the script names the library placeholder, and what happens when the script is run through psql by hand
  2. `build.txt` -- the makefile, the commands make runs reduced to one line each, the three files it produced, and what make says the second time
  3. `install.txt` -- whether the extension is available before the install, the install commands one line each, the mode and owner of the three installed files, the bitcode the install copied, then the availability again and the version row with its three flags
  4. `created.txt` -- the create statement, the extension row, the number of member objects and how they fall by catalog, how many functions carry the library placeholder, the type comparing ten against nine, a maximum over three values, the refusal dropping a member gets, then the drop and the uninstall and the proof that nothing is left
hints:
  - 'The makefile is five variables and an include, and the last two lines ask the server where its own makefile fragment is.'
  - 'Installing needs a privileged command because the two directories belong to root, and it involves no database at all.'
  - 'An extension membership row is a dependency row whose referenced catalog is the extension catalog and whose type is e.'
  - 'PGXS has an uninstall target that removes exactly what the install put there, and the extension has to be dropped before the files go.'
solution: |
  cd /home/learner/lab/ex-1
  psql -w -X -q -d learner -c "drop extension if exists semver cascade" > /dev/null 2>&1
  sudo rm -f /usr/share/postgresql/18/extension/semver.control /usr/share/postgresql/18/extension/semver--1.0.sql /usr/lib/postgresql/18/lib/semver.so /usr/lib/postgresql/18/lib/bitcode/semver.index.bc
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/semver
  rm -f semver.o semver.so semver.bc files.txt build.txt install.txt created.txt
  /bin/ls -1 Makefile semver.c semver.control semver--1.0.sql > files.txt 2>&1
  /usr/bin/grep -c '' semver.c >> files.txt 2>&1
  /usr/bin/grep -c PG_FUNCTION_INFO_V1 semver.c >> files.txt 2>&1
  /bin/cat semver.control >> files.txt 2>&1
  /usr/bin/head -1 semver--1.0.sql >> files.txt 2>&1
  /usr/bin/grep -c MODULE_PATHNAME semver--1.0.sql >> files.txt 2>&1
  psql -w -X -d learner -f semver--1.0.sql >> files.txt 2>&1
  /bin/cat Makefile > build.txt 2>&1
  make 2>&1 | /usr/bin/awk '{print NR, $1, NF}' >> build.txt 2>&1
  /bin/ls -1 semver.bc semver.o semver.so >> build.txt 2>&1
  make 2>&1 | /usr/bin/head -1 >> build.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as available from pg_available_extensions where name = 'semver'" > install.txt 2>&1
  sudo make install 2>&1 | /usr/bin/awk '{print NR, $1, NF}' >> install.txt 2>&1
  /usr/bin/stat -c '%a %U:%G %n' /usr/lib/postgresql/18/lib/semver.so /usr/share/postgresql/18/extension/semver.control /usr/share/postgresql/18/extension/semver--1.0.sql >> install.txt 2>&1
  sudo /usr/bin/find /usr/lib/postgresql/18/lib/bitcode -name 'semver*' | /usr/bin/sort >> install.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as available from pg_available_extensions where name = 'semver'" >> install.txt 2>&1
  psql -w -X -d learner -tAc "select version, superuser, trusted, relocatable from pg_available_extension_versions where name = 'semver'" >> install.txt 2>&1
  psql -w -X -d learner -c "create extension semver" > created.txt 2>&1
  psql -w -X -d learner -tAc "select extname, extnamespace::regnamespace, extrelocatable, extversion from pg_extension where extname = 'semver'" >> created.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'semver') and deptype = 'e'" >> created.txt 2>&1
  psql -w -X -d learner -tAc "select classid::regclass, count(*) from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'semver') and deptype = 'e' group by classid order by count(*) desc" >> created.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_proc where probin = '\$libdir/semver'" >> created.txt 2>&1
  psql -w -X -d learner -tAc "select '1.10.0'::semver > '1.9.0'::semver as ten_after_nine" >> created.txt 2>&1
  psql -w -X -d learner -tAc "select max(v)::text from (values ('1.9.0'::semver), ('1.10.0'::semver), ('1.2.3'::semver)) s(v)" >> created.txt 2>&1
  psql -w -X -d learner -c "drop function semver_cmp(semver, semver)" >> created.txt 2>&1
  psql -w -X -d learner -c "drop extension semver" >> created.txt 2>&1
  sudo make uninstall 2>&1 | /usr/bin/awk '{print NR, $1, NF}' >> created.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as available from pg_available_extensions where name = 'semver'" >> created.txt 2>&1
  /bin/ls /usr/share/postgresql/18/extension/semver.control >> created.txt 2>&1 || true
checks:
  - name: "The three files and the guard"
    run: cd /home/learner/lab/ex-1 && test -s files.txt && cat files.txt
    expect: |
      Makefile
      semver--1.0.sql
      semver.c
      semver.control
      194
      13
      comment = 'three part version numbers with a real ordering'
      default_version = '1.0'
      module_pathname = '$libdir/semver'
      relocatable = true
      trusted = true
      \echo Use "CREATE EXTENSION semver" to load this file. \quit
      13
      Use "CREATE EXTENSION semver" to load this file.
  - name: "What make builds"
    run: cd /home/learner/lab/ex-1 && test -s build.txt && cat build.txt
    expect: |
      MODULES = semver
      EXTENSION = semver
      DATA = semver--1.0.sql
      PG_CONFIG = pg_config
      PGXS := $(shell $(PG_CONFIG) --pgxs)
      include $(PGXS)
      1 gcc 46
      2 gcc 47
      3 /usr/bin/clang-21 24
      semver.bc
      semver.o
      semver.so
      make: Nothing to be done for 'all'.
  - name: "Where the install puts it"
    run: cd /home/learner/lab/ex-1 && test -s install.txt && cat install.txt
    expect: |
      0
      1 /bin/mkdir 3
      2 /bin/mkdir 3
      3 /bin/mkdir 3
      4 /usr/bin/install 6
      5 /usr/bin/install 6
      6 /usr/bin/install 6
      7 /bin/mkdir 3
      8 /bin/mkdir 3
      9 /usr/bin/install 6
      10 cd 9
      755 root:root /usr/lib/postgresql/18/lib/semver.so
      644 root:root /usr/share/postgresql/18/extension/semver.control
      644 root:root /usr/share/postgresql/18/extension/semver--1.0.sql
      /usr/lib/postgresql/18/lib/bitcode/semver
      /usr/lib/postgresql/18/lib/bitcode/semver.index.bc
      /usr/lib/postgresql/18/lib/bitcode/semver/semver.bc
      1
      1.0|t|t|t
  - name: "One statement, and taking it back"
    run: cd /home/learner/lab/ex-1 && test -s created.txt && cat created.txt
    expect: |
      CREATE EXTENSION
      semver|public|t|1.0
      24
      pg_proc|14
      pg_operator|6
      pg_type|2
      pg_opclass|1
      pg_opfamily|1
      13
      t
      1.10.0
      ERROR:  cannot drop function semver_cmp(semver,semver) because extension semver requires it
      HINT:  You can drop extension semver instead.
      DROP EXTENSION
      1 rm 3
      2 rm 3
      3 rm 3
      4 rm 3
      5 rm 3
      0
      ls: cannot access '/usr/share/postgresql/18/extension/semver.control': No such file or directory
```

```task
id: p-ex-members
title: "An extension with no C in it"
folder: /home/learner/lab/ex-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ex-2
  rm -f /home/learner/lab/ex-2/install.txt /home/learner/lab/ex-2/members.txt /home/learner/lab/ex-2/refuse.txt /home/learner/lab/ex-2/clean.txt
  cat > /home/learner/lab/ex-2/vtag.control <<'FVTAG_CONTROL'
  comment = 'a tag helper, in SQL only'
  default_version = '1.0'
  relocatable = true
  FVTAG_CONTROL
  cat > /home/learner/lab/ex-2/vtag--1.0.sql <<'FVTAG__1_0_SQL'
  \echo Use "CREATE EXTENSION vtag" to load this file. \quit

  CREATE FUNCTION vtag_major(text) RETURNS int
      LANGUAGE sql IMMUTABLE STRICT
      RETURN split_part($1, '.', 1)::int;

  CREATE FUNCTION vtag_label(text) RETURNS text
      LANGUAGE sql IMMUTABLE STRICT
      RETURN 'v' || $1;

  CREATE TABLE vtag_notes (
      k text PRIMARY KEY,
      note text NOT NULL
  );

  SELECT pg_extension_config_dump('vtag_notes', '');

  CREATE TABLE vtag_scratch (
      k text PRIMARY KEY,
      note text NOT NULL
  );

  CREATE VIEW vtag_both AS
      SELECT k, note, 'notes' AS src FROM vtag_notes
      UNION ALL
      SELECT k, note, 'scratch' AS src FROM vtag_scratch;
  FVTAG__1_0_SQL
  cat > /home/learner/lab/ex-2/Makefile <<'FMAKEFILE'
  EXTENSION = vtag
  DATA = vtag--1.0.sql
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  FMAKEFILE
goal: |
  The lab folder already holds an extension called `vtag` with no library in it at all: a control file, a version script of two functions, two tables and a view, and a makefile. Install it, create it, and read what membership means.

  1. `install.txt` -- whether it is available before the install, what make has to do for an extension with no library, the install commands one line each, the mode and owner of the two installed files, then the availability again and the version row with its three flags
  2. `members.txt` -- the create statement, the extension row, how the member objects fall by catalog, the total, and both functions answering
  3. `refuse.txt` -- the refusal dropping a member function gets, the error a second create gives and the notice the if not exists form gives instead, then the member taken out of the extension and the count, the same function dropped and the count again, and how many of the extension functions are left
  4. `clean.txt` -- the drop, the three counts that prove the tables and the functions went with it, the uninstall commands one line each, the availability again, and the missing control file
hints:
  - 'An extension with no library needs no MODULES line, and make has nothing to build.'
  - 'A table brings more than one member with it, because its row type is an object too.'
  - 'Taking a member out of an extension does not touch the object, so the drop afterwards is a separate statement.'
  - 'Every table and function the script created is a member, so one drop removes all of them.'
solution: |
  cd /home/learner/lab/ex-2
  psql -w -X -q -d learner -c "drop extension if exists vtag cascade" > /dev/null 2>&1
  sudo rm -f /usr/share/postgresql/18/extension/vtag.control /usr/share/postgresql/18/extension/vtag--1.0.sql
  rm -f install.txt members.txt refuse.txt clean.txt
  psql -w -X -d learner -tAc "select count(*) as available from pg_available_extensions where name = 'vtag'" > install.txt 2>&1
  make 2>&1 | /usr/bin/head -1 >> install.txt 2>&1
  sudo make install 2>&1 | /usr/bin/awk '{print NR, $1, NF}' >> install.txt 2>&1
  /usr/bin/stat -c '%a %U:%G %n' /usr/share/postgresql/18/extension/vtag.control /usr/share/postgresql/18/extension/vtag--1.0.sql >> install.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as available from pg_available_extensions where name = 'vtag'" >> install.txt 2>&1
  psql -w -X -d learner -tAc "select version, superuser, trusted, relocatable from pg_available_extension_versions where name = 'vtag'" >> install.txt 2>&1
  psql -w -X -d learner -c "create extension vtag" > members.txt 2>&1
  psql -w -X -d learner -tAc "select extname, extnamespace::regnamespace, extrelocatable, extversion from pg_extension where extname = 'vtag'" >> members.txt 2>&1
  psql -w -X -d learner -tAc "select classid::regclass, count(*) from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'vtag') and deptype = 'e' group by classid order by classid::regclass::text" >> members.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'vtag') and deptype = 'e'" >> members.txt 2>&1
  psql -w -X -d learner -tAc "select vtag_label('1.10.0') as label, vtag_major('1.10.0') as major" >> members.txt 2>&1
  psql -w -X -d learner -c "drop function vtag_major(text)" > refuse.txt 2>&1
  psql -w -X -d learner -c "create extension vtag" >> refuse.txt 2>&1
  psql -w -X -d learner -c "create extension if not exists vtag" >> refuse.txt 2>&1
  psql -w -X -d learner -c "alter extension vtag drop function vtag_major(text)" >> refuse.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'vtag') and deptype = 'e'" >> refuse.txt 2>&1
  psql -w -X -d learner -c "drop function vtag_major(text)" >> refuse.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'vtag') and deptype = 'e'" >> refuse.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as vtag_functions from pg_proc where proname like 'vtag%' and pronamespace = 'public'::regnamespace" >> refuse.txt 2>&1
  psql -w -X -d learner -c "drop extension vtag" > clean.txt 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_class where relname like 'vtag%'), (select count(*) from pg_proc where proname like 'vtag%' and pronamespace = 'public'::regnamespace), (select count(*) from pg_extension where extname = 'vtag')" >> clean.txt 2>&1
  sudo make uninstall 2>&1 | /usr/bin/awk '{print NR, $1, NF}' >> clean.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as available from pg_available_extensions where name = 'vtag'" >> clean.txt 2>&1
  /bin/ls /usr/share/postgresql/18/extension/vtag.control >> clean.txt 2>&1 || true
checks:
  - name: "Installing two text files"
    run: cd /home/learner/lab/ex-2 && test -s install.txt && cat install.txt
    expect: |
      0
      make: Nothing to be done for 'all'.
      1 /bin/mkdir 3
      2 /bin/mkdir 3
      3 /usr/bin/install 6
      4 /usr/bin/install 6
      644 root:root /usr/share/postgresql/18/extension/vtag.control
      644 root:root /usr/share/postgresql/18/extension/vtag--1.0.sql
      1
      1.0|t|f|t
  - name: "What the members are"
    run: cd /home/learner/lab/ex-2 && test -s members.txt && cat members.txt
    expect: |
      CREATE EXTENSION
      vtag|public|t|1.0
      pg_class|3
      pg_proc|2
      pg_type|6
      11
      v1.10.0|1
  - name: "A member taken out"
    run: cd /home/learner/lab/ex-2 && test -s refuse.txt && cat refuse.txt
    expect: |
      ERROR:  cannot drop function vtag_major(text) because extension vtag requires it
      HINT:  You can drop extension vtag instead.
      ERROR:  extension "vtag" already exists
      NOTICE:  extension "vtag" already exists, skipping
      CREATE EXTENSION
      ALTER EXTENSION
      10
      DROP FUNCTION
      10
      1
  - name: "Nothing left"
    run: cd /home/learner/lab/ex-2 && test -s clean.txt && cat clean.txt
    expect: |
      DROP EXTENSION
      0|0|0
      1 rm 3
      2 rm 3
      0
      ls: cannot access '/usr/share/postgresql/18/extension/vtag.control': No such file or directory
```

```task
id: p-ex-config
title: "A configuration table, who may install it, and the other engines"
folder: /home/learner/lab/ex-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ex-3
  rm -f /home/learner/lab/ex-3/config.txt /home/learner/lab/ex-3/who.txt /home/learner/lab/ex-3/engines.txt /home/learner/lab/ex-3/clean.txt
  cat > /home/learner/lab/ex-3/vcfg.control <<'FVCFG_CONTROL'
  comment = 'settings that survive a dump'
  default_version = '1.0'
  relocatable = true
  trusted = true
  FVCFG_CONTROL
  cat > /home/learner/lab/ex-3/vcfg--1.0.sql <<'FVCFG__1_0_SQL'
  \echo Use "CREATE EXTENSION vcfg" to load this file. \quit

  CREATE TABLE vcfg_settings (
      k text PRIMARY KEY,
      v text NOT NULL
  );

  SELECT pg_extension_config_dump('vcfg_settings', '');

  CREATE TABLE vcfg_cache (
      k text PRIMARY KEY,
      v text NOT NULL
  );

  CREATE FUNCTION vcfg_get(text) RETURNS text
      LANGUAGE sql STABLE STRICT
      RETURN (SELECT v FROM vcfg_settings WHERE k = $1);
  FVCFG__1_0_SQL
  cat > /home/learner/lab/ex-3/vplain.control <<'FVPLAIN_CONTROL'
  comment = 'one function, and not trusted'
  default_version = '1.0'
  relocatable = true
  FVPLAIN_CONTROL
  cat > /home/learner/lab/ex-3/vplain--1.0.sql <<'FVPLAIN__1_0_SQL'
  \echo Use "CREATE EXTENSION vplain" to load this file. \quit

  CREATE FUNCTION vplain_hello() RETURNS text
      LANGUAGE sql IMMUTABLE
      RETURN 'hello';
  FVPLAIN__1_0_SQL
  cat > /home/learner/lab/ex-3/Makefile <<'FMAKEFILE'
  EXTENSION = vcfg vplain
  DATA = vcfg--1.0.sql vplain--1.0.sql
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  FMAKEFILE
goal: |
  The lab folder already holds two extensions with no library in them: `vcfg`, which is trusted and has a configuration table in it, and `vplain`, which is one function and is not trusted. Install both and find out what each of those two facts changes, then ask the other two engines the same question.

  1. `config.txt` -- the install commands one line each, the trusted flag of both extensions, the create statement, the number of configuration tables in the extension row with its condition, the name of the marked table, the refusal the marking function gets outside a script, the value read back through the extension function, then the four counts that say what a dump of this database carries
  2. `who.txt` -- a role created with a password, the refusal it gets for the extension that is not trusted, the success it gets for the one that is, the owner of that extension, then the same extension created by a superuser instead with its owner
  3. `engines.txt` -- the MySQL component refusal and the number of components recorded, the MySQL plugin refusal and the plugin directory, then the SQLite load refusal, its function count and the number of objects its database file recorded
  4. `clean.txt` -- the uninstall commands one line each, the availability of both, the four counts and the MySQL table count that prove nothing is left in any of the three engines
hints:
  - 'A trusted extension needs the right to create objects in the database, which is granted on the database rather than on the schema.'
  - 'The function that marks a configuration table records a fact about the script that is running, so it only works while one is.'
  - 'Dump the database with inserts and count the lines that mention each table to see which contents survive.'
  - 'Neither other engine records what was loaded, so the counts to read are the ones that stayed the same.'
solution: |
  cd /home/learner/lab/ex-3
  psql -w -X -q -d learner -c "drop extension if exists vcfg cascade" -c "drop extension if exists vplain cascade" -c "revoke create on database learner from ex_user" -c "drop role if exists ex_user" > /dev/null 2>&1
  sudo rm -f /usr/share/postgresql/18/extension/vcfg.control /usr/share/postgresql/18/extension/vcfg--1.0.sql /usr/share/postgresql/18/extension/vplain.control /usr/share/postgresql/18/extension/vplain--1.0.sql
  rm -f config.txt who.txt engines.txt clean.txt lite.db
  sudo make install 2>&1 | /usr/bin/awk '{print NR, $1, NF}' > config.txt 2>&1
  psql -w -X -d learner -tAc "select name, default_version, trusted from pg_available_extension_versions v join pg_available_extensions a using (name) where name in ('vcfg', 'vplain') and v.version = a.default_version order by name" >> config.txt 2>&1
  psql -w -X -d learner -c "create extension vcfg" >> config.txt 2>&1
  psql -w -X -d learner -tAc "select array_length(extconfig, 1) as config_tables, extcondition from pg_extension where extname = 'vcfg'" >> config.txt 2>&1
  psql -w -X -d learner -tAc "select c.relname from pg_extension e, unnest(e.extconfig) t(oid) join pg_class c on c.oid = t.oid where e.extname = 'vcfg'" >> config.txt 2>&1
  psql -w -X -d learner -c "select pg_extension_config_dump('vcfg_cache', '')" >> config.txt 2>&1
  psql -w -X -q -d learner -c "insert into vcfg_settings values ('keep', 'yes')" -c "insert into vcfg_cache values ('drop', 'no')" >> config.txt 2>&1
  psql -w -X -d learner -tAc "select vcfg_get('keep') as setting" >> config.txt 2>&1
  pg_dump -d learner --inserts | /usr/bin/grep -c "CREATE EXTENSION IF NOT EXISTS vcfg" >> config.txt 2>&1
  pg_dump -d learner --inserts | /usr/bin/grep -c 'CREATE TABLE public.vcfg_settings' >> config.txt 2>&1
  pg_dump -d learner --inserts | /usr/bin/grep -c 'INSERT INTO public.vcfg_settings' >> config.txt 2>&1
  pg_dump -d learner --inserts | /usr/bin/grep -c 'INSERT INTO public.vcfg_cache' >> config.txt 2>&1
  psql -w -X -q -d learner -c "drop extension vcfg" > /dev/null 2>&1
  psql -w -X -d learner -c "create role ex_user login password 'labpass'" 2>&1 | sed -E "s/password '.*/password '<the password>'/" > who.txt 2>&1
  psql -w -X -q -d learner -c "grant create on database learner to ex_user"
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U ex_user -d learner -c "create extension vplain" >> who.txt 2>&1
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U ex_user -d learner -c "create extension vcfg" >> who.txt 2>&1
  psql -w -X -d learner -tAc "select extname, extowner::regrole, extversion from pg_extension where extname = 'vcfg'" >> who.txt 2>&1
  psql -w -X -d learner -c "create extension vplain" >> who.txt 2>&1
  psql -w -X -d learner -tAc "select extname, extowner::regrole from pg_extension where extname = 'vplain'" >> who.txt 2>&1
  psql -w -X -q -d learner -c "drop extension vcfg" -c "drop extension vplain" -c "revoke create on database learner from ex_user" -c "drop role ex_user" > /dev/null 2>&1
  mysql learner -e "install component 'file://component_vcfg'" > engines.txt 2>&1
  mysql learner -e "select count(*) as n from mysql.component" >> engines.txt 2>&1
  mysql learner -e "install plugin vcfg soname 'vcfg.so'" >> engines.txt 2>&1
  mysql learner -e "show variables like 'plugin_dir'" >> engines.txt 2>&1
  sqlite3 lite.db "select load_extension('/usr/lib/postgresql/18/lib/citext')" >> engines.txt 2>&1
  sqlite3 lite.db "select count(*) as functions from pragma_function_list" >> engines.txt 2>&1
  sqlite3 lite.db "select count(*) as recorded from sqlite_master" >> engines.txt 2>&1
  sudo make uninstall 2>&1 | /usr/bin/awk '{print NR, $1, NF}' > clean.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as available from pg_available_extensions where name in ('vcfg', 'vplain')" >> clean.txt 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_extension where extname in ('vcfg', 'vplain')), (select count(*) from pg_class where relname like 'vcfg%'), (select count(*) from pg_proc where proname like 'vcfg%' and pronamespace = 'public'::regnamespace), (select count(*) from pg_roles where rolname = 'ex_user')" >> clean.txt 2>&1
  rm -f lite.db
  mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner'" >> clean.txt 2>&1
  /bin/ls /usr/share/postgresql/18/extension/vcfg.control >> clean.txt 2>&1 || true
checks:
  - name: "What the mark buys"
    run: cd /home/learner/lab/ex-3 && test -s config.txt && cat config.txt
    expect: |
      1 /bin/mkdir 3
      2 /bin/mkdir 3
      3 /usr/bin/install 7
      4 /usr/bin/install 7
      vcfg|1.0|t
      vplain|1.0|f
      CREATE EXTENSION
      1|{""}
      vcfg_settings
      ERROR:  pg_extension_config_dump() can only be called from an SQL script executed by CREATE EXTENSION
      yes
      1
      0
      1
      0
  - name: "Trusted and not"
    run: cd /home/learner/lab/ex-3 && test -s who.txt && cat who.txt
    expect: |
      CREATE ROLE
      ERROR:  permission denied to create extension "vplain"
      HINT:  Must be superuser to create this extension.
      CREATE EXTENSION
      vcfg|ex_user|1.0
      CREATE EXTENSION
      vplain|learner
  - name: "The other two engines"
    run: cd /home/learner/lab/ex-3 && test -s engines.txt && cat engines.txt
    expect: |
      ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/component_vcfg.so' (errno: 11 /usr/lib/mysql/plugin/component_vcfg.so: cannot open shared object file: No such file or directory)
      n
      0
      ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/vcfg.so' (errno: 11 /usr/lib/mysql/plugin/vcfg.so: cannot open shared object file: No such file or directory)
      Variable_name	Value
      plugin_dir	/usr/lib/mysql/plugin/
      Error: stepping, /usr/lib/postgresql/18/lib/citext.so: undefined symbol: pg_detoast_datum_packed
      211
      0
  - name: "Nothing left anywhere"
    run: cd /home/learner/lab/ex-3 && test -s clean.txt && cat clean.txt
    expect: |
      1 rm 4
      2 rm 4
      0
      0|0|0|0
      n
      0
      ls: cannot access '/usr/share/postgresql/18/extension/vcfg.control': No such file or directory
```
