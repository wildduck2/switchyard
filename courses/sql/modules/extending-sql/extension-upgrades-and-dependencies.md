---
id: extension-upgrades-and-dependencies
title: "Upgrades and dependencies"
summary: "An upgrade script is a file whose name says which version it takes you from and which it takes you to, and the server finds a path through them. Plus what requires means, and what relocatable costs."
minutes: 40
objectives:
  - "Ship an upgrade script and run it with alter extension update."
  - "Read the update paths the server works out from the file names it found."
  - "Say what happens when an upgrade script fails halfway."
  - "Declare a dependency on another extension and install it with cascade."
  - "Say what relocatable means, and what a fixed schema changes."
---

The lesson before this one installed an extension and created it. This one is about the second day: the version you shipped is in somebody's database, you have written the next one, and you need their database to catch up without their losing the rows they put in your table.

The answer is a second kind of script. An extension has one script per version it can be created at, and one script per step it can be upgraded along, and the difference between the two is entirely in the file name. The server reads the names, works out which steps exist, and finds a path from the version somebody has to the version they asked for.

Two other things in the control file turn out to belong here. An extension may say it requires another one, which changes what happens when it is created and what happens when the other one is dropped. And an extension may say it is not relocatable, which is a promise about its own script that costs the person installing it a choice.

The lab is four small extensions with no C in any of them, which keeps every reading about the mechanism rather than about compiling, beside the course MySQL server and a SQLite file. Every supplied module in [[the-supplied-modules]] is shipped exactly this way, and so is every extension in [[extensions]].

## The files

```console runnable
$ cd /var/tmp/up-lab && /bin/ls -1
Makefile
vdep--1.0.sql
vdep.control
vfixed--1.0.sql
vfixed.control
vodd--a--b.sql
vodd--a.sql
vodd--b--c.sql
vodd.control
vtag--1.0--1.1.sql
vtag--1.0.sql
vtag--1.1--1.2.sql
vtag.control
```

Thirteen files, which are four extensions. The interesting one is the first: vtag has one control file and three scripts.

```console runnable
$ /bin/cat /var/tmp/up-lab/vtag.control
comment = 'version tags, with an upgrade path'
default_version = '1.2'
relocatable = true
```

The default version is 1.2, and there is no script called vtag--1.2.sql. That is not a mistake, and a section below is about what the server does with it.

```console runnable
$ /usr/bin/head -1 /var/tmp/up-lab/vtag--1.0.sql
\echo Use "CREATE EXTENSION vtag" to load this file. \quit
```

The script for creating version 1.0 is the ordinary kind from the lesson before. The other two are the new kind.

```console runnable
$ /bin/cat /var/tmp/up-lab/vtag--1.0--1.1.sql
\echo Use "ALTER EXTENSION vtag UPDATE TO '1.1'" to load this file. \quit

INSERT INTO vtag_steps VALUES (2, 'the 1.0 to 1.1 script ran');

CREATE FUNCTION vtag_minor(text) RETURNS int
    LANGUAGE sql IMMUTABLE STRICT
    RETURN split_part($1, '.', 2)::int;
```

```console runnable
$ /bin/cat /var/tmp/up-lab/vtag--1.1--1.2.sql
\echo Use "ALTER EXTENSION vtag UPDATE TO '1.2'" to load this file. \quit

INSERT INTO vtag_steps VALUES (3, 'the 1.1 to 1.2 script ran');

ALTER TABLE vtag_steps ADD COLUMN note text;

DROP FUNCTION vtag_minor(text);

CREATE FUNCTION vtag_parts(text) RETURNS int[]
    LANGUAGE sql IMMUTABLE STRICT
    RETURN string_to_array($1, '.')::int[];
```

The name is the whole of the difference. Two version numbers separated by a double dash means a step: run this file to go from the first to the second. The guard says so in words, and the double dash in the name is why a version number may not contain one.

Inside, an upgrade script is ordinary statements with no restrictions and no special syntax. The first one inserts a row and creates a function. The second inserts a row, adds a column to a table that already has somebody's rows in it, drops a function and creates another. Those are exactly the four things a real upgrade does.

```console runnable
$ /bin/cat /var/tmp/up-lab/Makefile
EXTENSION = vtag vdep vfixed vodd
DATA = vtag--1.0.sql vtag--1.0--1.1.sql vtag--1.1--1.2.sql vdep--1.0.sql vfixed--1.0.sql vodd--a.sql vodd--a--b.sql vodd--b--c.sql
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
```

```console runnable
$ cd /var/tmp/up-lab && sudo make install 2>&1 | /usr/bin/awk '{print NR, $1, NF}'
1 /bin/mkdir 3
2 /bin/mkdir 3
3 /usr/bin/install 9
4 /usr/bin/install 13
```

```console runnable
$ /bin/ls -1 /usr/share/postgresql/18/extension/vtag*
/usr/share/postgresql/18/extension/vtag--1.0--1.1.sql
/usr/share/postgresql/18/extension/vtag--1.0.sql
/usr/share/postgresql/18/extension/vtag--1.1--1.2.sql
/usr/share/postgresql/18/extension/vtag.control
```

One makefile, four extensions, eight scripts, and the install copies all of them. There is nothing in the makefile that knows which scripts are upgrade scripts.

## What the server makes of the names

```console runnable
$ psql -w -X -d learner -tAc "select name, version, installed from pg_available_extension_versions where name in ('vtag', 'vdep', 'vfixed', 'vodd') order by name, version"
vdep|1.0|f
vfixed|1.0|f
vodd|a|f
vodd|b|f
vodd|c|f
vtag|1.0|f
vtag|1.1|f
vtag|1.2|f
```

One row per version, and vtag has three: the version it can be created at, and the two the steps lead to. The server worked that out from the file names, because nothing else says so.

```console runnable
$ psql -w -X -d learner -tAc "select name, default_version, installed_version is null as not_installed from pg_available_extensions where name = 'vtag'"
vtag|1.2|t
```

The default version is the one in the control file, and no version of it is installed in this database yet.

## Creating at a version with no script

```console runnable
$ psql -w -X -d learner -c "create extension vtag"
CREATE EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select extname, extversion from pg_extension where extname = 'vtag'"
vtag|1.2
```

Version 1.2, from a directory with no 1.2 script in it. What the server did was run the 1.0 script and then both upgrade scripts in order, and the extension records the trace.

```console runnable
$ psql -w -X -d learner -c "select * from vtag_steps order by n"
 n |           step            | note 
---+---------------------------+------
 1 | the 1.0 script ran        | 
 2 | the 1.0 to 1.1 script ran | 
 3 | the 1.1 to 1.2 script ran | 
(3 rows)
```

Three rows in the order they ran. And the table has the column the third script added.

```console runnable
$ psql -w -X -d learner -tAc "select string_agg(column_name, ' ' order by ordinal_position) as columns from information_schema.columns where table_name = 'vtag_steps'"
n step note
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'vtag') and deptype = 'e'"
5
```

```console runnable
$ psql -w -X -d learner -tAc "select string_agg(proname, ' ' order by proname) as functions from pg_proc where proname like 'vtag%' and pronamespace = 'public'::regnamespace"
vtag_major vtag_parts
```

Five members and two functions, where the function the second script created is gone because the third script dropped it. This is the state a fresh installation gets, and it is the same state an old installation reaches by upgrading, which is the whole point of the arrangement: there is one definition of what 1.2 looks like and two routes to it.

Shipping a 1.2 script as well would be an optimisation, and a second definition of the same version that can drift away from the first. Most extensions ship one base script and a chain of upgrades for exactly that reason.

## One step at a time

```console runnable
$ psql -w -X -q -d learner -c "drop extension vtag cascade"
```

```console runnable
$ psql -w -X -d learner -c "create extension vtag version '1.0'"
CREATE EXTENSION
```

```console runnable
$ psql -w -X -d learner -c "\dx vtag"
                          List of installed extensions
 Name | Version | Default version | Schema |            Description             
------+---------+-----------------+--------+------------------------------------
 vtag | 1.0     | 1.2             | public | version tags, with an upgrade path
(1 row)
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as steps from vtag_steps"
1
```

```console runnable
$ psql -w -X -d learner -tAc "select string_agg(proname, ' ' order by proname) as functions from pg_proc where proname like 'vtag%' and pronamespace = 'public'::regnamespace"
vtag_major
```

Version 1.0, one row, one function. This is what an old installation looks like.

```console runnable
$ psql -w -X -d learner -c "alter extension vtag update to '1.1'"
ALTER EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select extversion from pg_extension where extname = 'vtag'"
1.1
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as steps from vtag_steps"
2
```

```console runnable
$ psql -w -X -d learner -tAc "select string_agg(proname, ' ' order by proname) as functions from pg_proc where proname like 'vtag%' and pronamespace = 'public'::regnamespace"
vtag_major vtag_minor
```

One step ran, and only one. The row the script inserted is there beside the row from the original install, and the function it created exists.

```console runnable
$ psql -w -X -d learner -c "alter extension vtag update"
ALTER EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select extversion from pg_extension where extname = 'vtag'"
1.2
```

```console runnable
$ psql -w -X -d learner -c "select n, step from vtag_steps order by n"
 n |           step            
---+---------------------------
 1 | the 1.0 script ran
 2 | the 1.0 to 1.1 script ran
 3 | the 1.1 to 1.2 script ran
(3 rows)
```

```console runnable
$ psql -w -X -d learner -tAc "select string_agg(proname, ' ' order by proname) as functions from pg_proc where proname like 'vtag%' and pronamespace = 'public'::regnamespace"
vtag_major vtag_parts
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'vtag') and deptype = 'e'"
5
```

With no version named, the statement goes to the default version in the control file, along whatever path it has to take. Three rows, two functions, five members: the same state as the fresh install, reached the other way.

## The paths

```console runnable
$ psql -w -X -d learner -c "select * from pg_extension_update_paths('vtag') order by source, target"
 source | target |     path      
--------+--------+---------------
 1.0    | 1.1    | 1.0--1.1
 1.0    | 1.2    | 1.0--1.1--1.2
 1.1    | 1.0    | 
 1.1    | 1.2    | 1.1--1.2
 1.2    | 1.0    | 
 1.2    | 1.1    | 
(6 rows)
```

Every ordered pair of versions, with the path between them or nothing. Three of the six have a path, and all three go forwards.

```console runnable
$ psql -w -X -d learner -c "alter extension vtag update to '1.0'" 2>&1 | /usr/bin/head -2
ERROR:  extension "vtag" has no update path from version "1.2" to version "1.0"
```

```console runnable
$ psql -w -X -d learner -c "alter extension vtag update to '2.0'" 2>&1 | /usr/bin/head -2
ERROR:  extension "vtag" has no update path from version "1.2" to version "2.0"
```

Not back, and not to a version that does not exist. The message is the same in both cases because it is the same question: the server looked for a chain of file names and found none. A downgrade is not forbidden, it is simply a script nobody wrote, and an extension that ships one gets one more row in that listing.

```console runnable
$ psql -w -X -d learner -c "create extension vtag version '1.1'" 2>&1 | /usr/bin/head -2
ERROR:  extension "vtag" already exists
```

```console runnable
$ psql -w -X -d learner -c "alter extension vtag update to '1.2'" 2>&1 | /usr/bin/head -2
NOTICE:  version "1.2" of extension "vtag" is already installed
ALTER EXTENSION
```

And two statements that are not what you might expect. Create names a version to create at, and it is refused outright when the extension is already there, rather than being read as an upgrade. Update to the version you are already on is a notice rather than an error, which is what makes it safe to run from a deployment script.

## A version is a name

```console runnable
$ /bin/cat /var/tmp/up-lab/vodd.control
comment = 'two versions that are not numbers'
default_version = 'a'
relocatable = true
```

```console runnable
$ /usr/bin/head -1 /var/tmp/up-lab/vodd--a--b.sql
\echo Use "ALTER EXTENSION vodd UPDATE TO 'b'" to load this file. \quit
```

```console runnable
$ /usr/bin/tail -3 /var/tmp/up-lab/vodd--b--c.sql
    RETURN 3;

SELECT 1 / 0;
```

```console runnable
$ psql -w -X -d learner -tAc "select version from pg_available_extension_versions where name = 'vodd' order by version"
a
b
c
```

Three versions with no numbers in them at all, because the server never compares two versions. It matches file names, so a version is a string, and the only ordering that exists is the one your file names describe.

```console runnable
$ psql -w -X -q -d learner -c "create extension vodd"
```

```console runnable
$ psql -w -X -d learner -c "alter extension vodd update to 'b'"
ALTER EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select extversion from pg_extension where extname = 'vodd'"
b
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as vodd_functions from pg_proc where proname like 'vodd%' and pronamespace = 'public'::regnamespace"
2
```

## An upgrade script that fails

The third script for this extension creates a function and then divides by zero.

```console runnable
$ psql -w -X -d learner -c "alter extension vodd update to 'c'" 2>&1 | /usr/bin/head -2
ERROR:  division by zero
CONTEXT:  SQL statement "SELECT 1 / 0"
```

```console runnable
$ psql -w -X -d learner -tAc "select extversion from pg_extension where extname = 'vodd'"
b
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as vodd_functions from pg_proc where proname like 'vodd%' and pronamespace = 'public'::regnamespace"
2
```

```console runnable
$ psql -w -X -d learner -c "select vodd_three()" 2>&1 | /usr/bin/head -2
ERROR:  function vodd_three() does not exist
LINE 1: select vodd_three()
```

The version did not move, the function count did not change, and the function the script created does not exist. An update runs in one transaction, like every other statement, so a script that fails halfway leaves the database exactly as it was.

Which is the one piece of good news about upgrade scripts, and the reason to put the risky statement first rather than last: a failure costs you nothing except the time.

```console runnable
$ psql -w -X -q -d learner -c "drop extension vodd"
```

## The form that is gone

```console runnable
$ psql -w -X -d learner -c "create extension vdep from unpackaged" 2>&1 | /usr/bin/head -3
ERROR:  CREATE EXTENSION ... FROM is no longer supported
LINE 1: create extension vdep from unpackaged
                              ^
```

There used to be a third kind of script, named with the word unpackaged in place of a source version, for adopting a set of loose objects that had been created by hand before the extension existed. The statement that ran it was removed. What replaced it is the pair from the lesson before: create the extension empty and add the objects one at a time with alter extension add.

## Requiring another extension

```console runnable
$ /bin/cat /var/tmp/up-lab/vdep.control
comment = 'one function, built on vtag'
default_version = '1.0'
relocatable = true
requires = 'vtag'
```

```console runnable
$ /bin/cat /var/tmp/up-lab/vdep--1.0.sql
\echo Use "CREATE EXTENSION vdep" to load this file. \quit

CREATE FUNCTION vdep_is_major(text, int) RETURNS boolean
    LANGUAGE sql IMMUTABLE STRICT
    RETURN vtag_major($1) = $2;
```

One line in the control file and one function whose body calls a function from the other extension.

```console runnable
$ psql -w -X -q -d learner -c "drop extension vtag cascade"
```

```console runnable
$ psql -w -X -d learner -c "create extension vdep" 2>&1 | /usr/bin/head -3
ERROR:  required extension "vtag" is not installed
HINT:  Use CREATE EXTENSION ... CASCADE to install required extensions too.
```

The requirement is checked before the script runs, and the message names what is missing. The hint is the other half.

```console runnable
$ psql -w -X -d learner -c "create extension vdep cascade" 2>&1 | /usr/bin/head -3
NOTICE:  installing required extension "vtag"
CREATE EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select extname, extversion from pg_extension where extname in ('vtag', 'vdep') order by extname"
vdep|1.0
vtag|1.2
```

```console runnable
$ psql -w -X -d learner -tAc "select vdep_is_major('3.4.5', 3) as answer"
t
```

One statement, two extensions, and a notice for each one it had to install on the way. Cascade follows the whole graph, so an extension requiring an extension requiring a third gets all three.

```console runnable
$ psql -w -X -d learner -tAc "select d.deptype, (select extname from pg_extension where oid = d.objid) as dependent, (select extname from pg_extension where oid = d.refobjid) as required from pg_depend d where d.classid = 'pg_extension'::regclass and d.refclassid = 'pg_extension'::regclass"
n|vdep|vtag
```

A dependency row between two extensions, of the ordinary kind rather than the membership kind. Which has the consequence you would expect.

```console runnable
$ psql -w -X -d learner -c "drop extension vtag" 2>&1 | /usr/bin/head -3
ERROR:  cannot drop extension vtag because other objects depend on it
DETAIL:  extension vdep depends on extension vtag
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

```console runnable
$ psql -w -X -d learner -c "drop extension vtag cascade" 2>&1 | /usr/bin/head -3
NOTICE:  drop cascades to extension vdep
DROP EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as left_installed from pg_extension where extname in ('vtag', 'vdep')"
0
```

The required one cannot be dropped while something requires it, and the cascade takes the dependent extension with it. That is the same rule the lesson before met for members, applied one level up.
## What requires does for the script

A required extension may be in a schema of its own, and the script that requires it still has to be able to find its functions.

```console runnable
$ psql -w -X -q -d learner -c "create schema vers"
```

```console runnable
$ psql -w -X -q -d learner -c "create extension vtag with schema vers"
```

```console runnable
$ psql -w -X -d learner -c "create extension vdep"
CREATE EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select extname, extnamespace::regnamespace from pg_extension where extname in ('vtag', 'vdep') order by extname"
vdep|public
vtag|vers
```

The required extension is in a schema that is on nobody's path, the dependent one is in public, and its script ran anyway. The reason is in the next reading.

```console runnable
$ psql -w -X -d learner -tAc "select pg_get_function_arguments(oid) as arguments, pg_get_functiondef(oid) like '%vers.vtag_major%' as reference_is_qualified from pg_proc where proname = 'vdep_is_major'"
text, integer|t
```

The stored body names the function with its schema, which nothing in the script did. While an extension's script runs, the schemas of the extensions it requires are prepended to the search path, so the script can name their objects plainly, and the reference is resolved and stored qualified at that moment.

```console runnable
$ psql -w -X -d learner -tAc "select vdep_is_major('3.4.5', 3) as answer"
t
```

Which is why the function works afterwards, with the schema still on nobody's path. The resolution happened once, at creation time, and what is stored is not what you wrote.

## Relocating

```console runnable
$ psql -w -X -q -d learner -c "drop extension vdep" -c "drop extension vtag cascade" -c "drop schema vers"
```

```console runnable
$ psql -w -X -q -d learner -c "create extension vtag" -c "create schema vers"
```

```console runnable
$ psql -w -X -d learner -tAc "select extrelocatable from pg_extension where extname = 'vtag'"
t
```

```console runnable
$ psql -w -X -d learner -c "alter extension vtag set schema vers"
ALTER EXTENSION
```

```console runnable
$ psql -w -X -d learner -tAc "select extnamespace::regnamespace from pg_extension where extname = 'vtag'"
vers
```

```console runnable
$ psql -w -X -d learner -tAc "select n.nspname, count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.proname like 'vtag%' group by n.nspname"
vers|2
```

Every object moved: both functions and the table. That is what the relocatable flag in the control file promises, and the promise is about the script rather than about the objects, because the server moves the objects itself.

What it promises is that no object in the extension refers to its own schema by name. A function whose body names a table as vtag.vtag_steps would keep working after the move only by accident, and the server has no way to check, so relocatable is a claim you make about your own script.

```console runnable
$ psql -w -X -d learner -tAc "select relnamespace::regnamespace as steps_table_schema from pg_class where relname = 'vtag_steps'"
vers
```

```console runnable
$ psql -w -X -d learner -c "select count(*) from vtag_steps" 2>&1 | /usr/bin/head -3
ERROR:  relation "vtag_steps" does not exist
LINE 1: select count(*) from vtag_steps
                             ^
```

The table really is in the other schema, and a query that worked before the move does not work now, because the new schema is on nobody's path. Moving an extension is a real change to every query that used it unqualified, which is the cost of the convenience.

## An extension that may not be moved

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as steps from vers.vtag_steps"
3
```

Two lines instead of one. Not relocatable says the objects may not be moved afterwards, and a schema line says which schema they go in.

```console runnable
$ psql -w -X -q -d learner -c "drop extension vtag cascade" -c "drop schema vers"
```

```console runnable
$ /bin/cat /var/tmp/up-lab/vfixed.control
comment = 'one function, in a schema of its own'
default_version = '1.0'
relocatable = false
schema = 'vfix'
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as vfix_schema from pg_namespace where nspname = 'vfix'"
0
```

```console runnable
$ psql -w -X -d learner -c "create extension vfixed"
CREATE EXTENSION
```

The schema did not exist and now does. An extension with a schema line creates it if it has to, which is how a package that needs a schema of its own gets one without asking the person installing it to make it first.

```console runnable
$ psql -w -X -d learner -tAc "select extname, extnamespace::regnamespace, extrelocatable from pg_extension where extname = 'vfixed'"
vfixed|vfix|f
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as vfix_schema from pg_namespace where nspname = 'vfix'"
1
```

```console runnable
$ psql -w -X -q -d learner -c "create schema other"
```

Two refusals, and they are the two halves of the same declaration. It may not be moved, and it may not be put anywhere else to begin with. An extension declares this when its own script writes its schema into something, which is most commonly a function body or a check constraint, and the honest reason to declare it is that you know your script does that.

```console runnable
$ psql -w -X -d learner -c "alter extension vfixed set schema other" 2>&1 | /usr/bin/head -2
ERROR:  extension "vfixed" does not support SET SCHEMA
```

## MySQL

The engine has two statements for taking a loaded library away again, which is the nearest thing it has to this lesson.

```console runnable
$ psql -w -X -q -d learner -c "drop extension vfixed"
```

```console runnable
$ psql -w -X -d learner -c "create extension vfixed with schema other" 2>&1 | /usr/bin/head -2
ERROR:  extension "vfixed" must be installed in schema "vfix"
```

Both of them are about something that was loaded rather than something that exists in a version, and both messages say so. There is no version in either statement, no path from one version to another, and nothing to upgrade: the way to replace a plugin is to unload it, put a new file in the plugin directory and load it again.

```console runnable
$ psql -w -X -q -d learner -c "drop schema if exists other" -c "drop schema if exists vfix cascade"
```

```console runnable
$ mysql learner -e "uninstall component 'file://component_vtag'" 2>&1 | /usr/bin/head -1
ERROR 3537 (HY000) at line 1: Component specified by URN 'file://component_vtag' to unload has not been loaded before.
```

A version column does exist, and every one of the forty nine plugins has one. What it records is the version of the interface the library was compiled against, which the server checks when it loads the file, rather than a version of the thing you installed. It is the magic block from the type lesson in a column.

So the comparison is sharp here. Both engines refuse to load a library built for the wrong server. Only one of them has any concept of the thing you installed having a version, a previous version, and a script for getting from one to the other.

## SQLite

```console runnable
$ mysql learner -e "uninstall plugin vtag" 2>&1 | /usr/bin/head -1
ERROR 1305 (42000) at line 1: PLUGIN vtag does not exist
```

```console runnable
$ mysql learner -e "select plugin_name, plugin_version, plugin_library_version, load_option from information_schema.plugins where plugin_type = 'AUDIT' order by plugin_name"
plugin_name	plugin_version	plugin_library_version	load_option
mysqlx_cache_cleaner	1.0	NULL	ON
sha2_cache_cleaner	1.0	NULL	FORCE
```

```console runnable
$ mysql learner -e "select count(*) as versioned from information_schema.plugins where plugin_version is not null"
versioned
49
```

The only version number in a SQLite database file is a thirty two bit integer in the header that nothing in the engine reads or writes on its own. You set it, you read it, and what it means is entirely up to the program. Applications use it exactly the way this lesson uses an extension version, as a record of which migrations have been applied, with the migrations themselves kept in the program rather than in the database, which is the arrangement [[migrations]] is about.

And the last count is the same as it always is: nothing about what was loaded is recorded anywhere, so there is nothing for an upgrade to be an upgrade of.

## Taking it all away

```console runnable
$ sqlite3 /var/tmp/up-lite.db "pragma user_version"
0
```

```console runnable
$ sqlite3 /var/tmp/up-lite.db "pragma user_version = 3" "pragma user_version"
3
```

```console runnable
$ sqlite3 /var/tmp/up-lite.db "select count(*) as recorded from sqlite_master"
0
```

```console runnable
$ cd /var/tmp/up-lab && sudo make uninstall 2>&1 | /usr/bin/awk '{print NR, $1, NF}'
1 rm 6
2 rm 10
```

```console runnable
$ /bin/ls /usr/share/postgresql/18/extension/vtag.control 2>&1 | /usr/bin/head -1
ls: cannot access '/usr/share/postgresql/18/extension/vtag.control': No such file or directory
```

```console runnable
$ cd /var/tmp && /bin/rm -rf /var/tmp/up-lab /var/tmp/up-lite.db
```

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_extension where extname in ('vtag', 'vdep', 'vfixed', 'vodd')), (select count(*) from pg_available_extensions where name in ('vtag', 'vdep', 'vfixed', 'vodd')), (select count(*) from pg_class where relname like 'vtag%'), (select count(*) from pg_namespace where nspname in ('vers', 'vfix', 'other'))"
0|0|0|0
```

```console runnable
$ mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner'"
n
0
```

```console runnable
$ /bin/ls /var/tmp/up-lab
ls: cannot access '/var/tmp/up-lab': No such file or directory
```

No extension, no available version, no table, no schema, nothing in the other engine and no directory.

## What to remember

An extension has one script per version it can be created at and one per step it can be upgraded along, and the only difference between them is the file name: two versions separated by a double dash means a step from the first to the second.

The server works the available versions and the paths between them out of the file names it finds. Nothing else records them, which is why a version may not contain a double dash and why the listing of paths changes the moment you install another file.

A version is a name rather than a number. The server never compares two versions, it looks for a chain of file names, so the only ordering that exists is the one your names describe.

Creating an extension at a version with no script of its own runs the base script and then the upgrade scripts in order. That is the normal arrangement, and it means there is one definition of each version with two routes to it rather than two definitions that can drift apart.

An update runs in one transaction. A script that fails halfway leaves the version and every object exactly as they were, which is why the risky statement goes first.

Requiring another extension is one line in the control file. It is checked before the script runs, cascade installs the whole graph, and the requirement becomes a dependency row that stops the required extension from being dropped.

While a script runs, the schemas of the extensions it requires are on the search path, and references to their objects are resolved and stored qualified at that moment. What is stored is not what you wrote.

Relocatable is a promise that no object in the extension names its own schema. The server moves the objects and cannot check the promise, and a schema line in the control file is the opposite declaration, which creates the schema and refuses both moving the extension and putting it anywhere else.

Neither other engine has any of this. Both have a statement for unloading a library and neither records what was loaded, so there is no version for an upgrade to move from.
```quiz
id: q-up-name
question: What makes a file an upgrade script rather than a script for creating a version?
options:
  - text: Its name, which carries two versions separated by a double dash rather than one
    correct: true
    explain: Nothing inside the file says which kind it is, and nothing in the makefile distinguishes them. The server reads the names and works out which steps exist.
  - text: A line in the control file listing the upgrade scripts
    why: The control file names a default version and nothing else about the scripts. Adding a file to the directory is the whole of declaring a step.
  - text: The guard on its first line, which names the alter statement
    why: The guard is a psql meta-command that protects you from running the file by hand. Change its wording and the step still works.
  - text: A statement inside it that records the new version
    why: Nothing in the script records the version. The server writes the version into the extension row itself once the script has run.
```
```quiz
id: q-up-versions
question: Where does the server get the list of versions an extension offers?
options:
  - text: From the names of the script files in the extension directory, so a version exists when a file leads to it
    correct: true
    explain: It is a directory listing, which is why the three vtag files produce three versions and why installing another file changes the answer with nothing restarted.
  - text: From a list in the control file
    why: The control file names one version, the default. The other two in this lesson appear only because two upgrade scripts lead to them.
  - text: From a catalog table that the install populates
    why: The install is a file copy with no database involved. The catalogs record what is installed, not what is available.
  - text: From the version column of the extension row
    why: That column records which version this database has. It says nothing about which versions exist to move to.
```
```quiz
id: q-up-nodefault
question: The control file says the default version is 1.2 and there is no script called vtag--1.2.sql. What does create extension vtag do?
options:
  - text: Runs the script for 1.0 and then both upgrade scripts in order, leaving the extension at 1.2
    correct: true
    explain: The trace table ends with three rows, one per script. There is one definition of what 1.2 looks like and two routes to it.
  - text: Refuses, because the default version has no script
    why: A version is reachable when a chain of file names leads to it, and creating is allowed at any reachable version.
  - text: Creates version 1.0 and leaves the version at 1.0
    why: The version row says 1.2 afterwards. The statement goes to the version asked for, running whatever it has to.
  - text: Runs only the last upgrade script, since that is the one that mentions 1.2
    why: An upgrade script is a step from one version, so the step to 1.2 can only run once 1.1 exists.
```
```quiz
id: q-up-name2
question: An extension has versions called a, b and c. What does that tell you about how the server compares versions?
options:
  - text: It does not compare them at all, since a version is a name and the only ordering is the one the file names describe
    correct: true
    explain: There is no parsing of version numbers anywhere. The server looks for a chain of file names, which is why names with no numbers in them work exactly as well.
  - text: It sorts them as text, so a is before b
    why: Nothing sorts them. A step from a to b exists because a file is named that way, and a step from b to a would exist if somebody wrote one.
  - text: Such an extension is accepted but cannot be upgraded
    why: The update from a to b in this lesson works. Nothing about the names limits what you can do with them.
  - text: The server compares them as numbers and treats a letter as zero
    why: No comparison happens, so there is nothing to coerce. Two versions are either joined by a chain of file names or they are not.
```
```quiz
id: q-up-fail
question: An upgrade script creates a function and then hits an error. What is left afterwards?
options:
  - text: Nothing from the script, since an update runs in one transaction, and the version is still the one it started from
    correct: true
    explain: The version did not move, the function count did not change, and the function the script created does not exist. A failed upgrade costs you the time and nothing else.
  - text: The function, with the version left at the old value
    why: The create and the error were in the same transaction, so the create was rolled back with everything else.
  - text: The function and the new version, with the rest of the script skipped
    why: The server writes the version only once the script has finished. A script that failed never reached that point.
  - text: An extension marked as being mid-upgrade, which has to be repaired by hand
    why: There is no such state. The transaction rolled back, so the extension is exactly what it was before the statement.
```
```quiz
id: q-up-already
question: What is the difference between creating an extension that is already installed and updating it to the version it is already on?
options:
  - text: The create is refused outright, and the update is a notice followed by a successful statement
    correct: true
    explain: Which is what makes the update form safe to run from a deployment script that does not know which version is out there.
  - text: Both are refused, with the same message
    why: The update prints a notice saying the version is already installed and then succeeds, doing nothing.
  - text: The create is read as an upgrade to the version it names
    why: It is refused with a message saying the extension already exists. Create never upgrades.
  - text: Both succeed, and the create runs the script a second time
    why: Nothing runs a script twice. A second create is an error, and the if not exists form is a notice.
```
```quiz
id: q-up-requires
question: What does a requires line in a control file change?
options:
  - text: The requirement is checked before the script runs, cascade will install the missing extension, and a dependency row then stops the required extension from being dropped
    correct: true
    explain: Three consequences from one line, and the third is the one people meet later, when a drop they expected to work is refused.
  - text: It makes the required extension's objects members of this extension too
    why: Membership is per object and per extension. The required extension keeps its own members, which is why dropping it with cascade removes the dependent extension rather than the objects.
  - text: It installs the required extension automatically
    why: A plain create is refused with a hint. Cascade is what installs it, and the hint exists to tell you so.
  - text: It makes the two extensions upgrade together
    why: Each has its own version and its own scripts. A requirement says nothing about versions moving in step.
```
```quiz
id: q-up-searchpath
question: A script requires another extension that lives in a schema on nobody's search path, and names its function plainly. Why does that work?
options:
  - text: While a script runs, the schemas of the extensions it requires are on the search path, and the reference is resolved and stored qualified at that moment
    correct: true
    explain: The stored body names the function with its schema, which nothing in the script did. What is stored is not what you wrote, which is why it keeps working afterwards.
  - text: The server resolves the name again each time the function is called
    why: Then it would fail after the script finished, since the schema is on nobody's path. Resolution happened once.
  - text: Requiring an extension puts its schema on the path permanently
    why: The path is changed only for the duration of the script. Afterwards a query naming the object plainly is refused.
  - text: The function is copied into the requiring extension's schema
    why: There is one copy of the function, in the required extension's schema, and one dependency row pointing at it.
```
```quiz
id: q-up-reloc
question: What does the relocatable flag in a control file promise?
options:
  - text: That no object in the extension refers to its own schema by name, so the server may move every object into another schema
    correct: true
    explain: The server moves the objects itself and cannot check the promise, which makes relocatable a claim about your own script, exactly like the trusted flag.
  - text: That the extension may be installed in any schema, but not moved afterwards
    why: Those are the two halves of one declaration. An extension that is not relocatable refuses both, and one that is allows both.
  - text: That the server will rewrite any reference to the old schema when it moves the objects
    why: Nothing is rewritten. A function body naming its own schema would keep pointing at the schema the objects left, with no error.
  - text: That the extension's files may be installed anywhere on disk
    why: The flag is about the schema its objects live in. Where the files live is decided by the install.
```

```task
id: p-up-chain
title: "A chain of upgrade scripts"
folder: /home/learner/lab/up-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/up-1
  rm -f /home/learner/lab/up-1/files.txt /home/learner/lab/up-1/fresh.txt /home/learner/lab/up-1/steps.txt /home/learner/lab/up-1/paths.txt
  cat > /home/learner/lab/up-1/vtag.control <<'FVTAG_CONTROL'
  comment = 'version tags, with an upgrade path'
  default_version = '1.2'
  relocatable = true
  FVTAG_CONTROL
  cat > /home/learner/lab/up-1/vtag--1.0.sql <<'FVTAG__1_0_SQL'
  \echo Use "CREATE EXTENSION vtag" to load this file. \quit

  CREATE TABLE vtag_steps (
      n int PRIMARY KEY,
      step text NOT NULL
  );

  INSERT INTO vtag_steps VALUES (1, 'the 1.0 script ran');

  SELECT pg_extension_config_dump('vtag_steps', '');

  CREATE FUNCTION vtag_major(text) RETURNS int
      LANGUAGE sql IMMUTABLE STRICT
      RETURN split_part($1, '.', 1)::int;
  FVTAG__1_0_SQL
  cat > /home/learner/lab/up-1/vtag--1.0--1.1.sql <<'FVTAG__1_0__1_1_SQL'
  \echo Use "ALTER EXTENSION vtag UPDATE TO '1.1'" to load this file. \quit

  INSERT INTO vtag_steps VALUES (2, 'the 1.0 to 1.1 script ran');

  CREATE FUNCTION vtag_minor(text) RETURNS int
      LANGUAGE sql IMMUTABLE STRICT
      RETURN split_part($1, '.', 2)::int;
  FVTAG__1_0__1_1_SQL
  cat > /home/learner/lab/up-1/vtag--1.1--1.2.sql <<'FVTAG__1_1__1_2_SQL'
  \echo Use "ALTER EXTENSION vtag UPDATE TO '1.2'" to load this file. \quit

  INSERT INTO vtag_steps VALUES (3, 'the 1.1 to 1.2 script ran');

  ALTER TABLE vtag_steps ADD COLUMN note text;

  DROP FUNCTION vtag_minor(text);

  CREATE FUNCTION vtag_parts(text) RETURNS int[]
      LANGUAGE sql IMMUTABLE STRICT
      RETURN string_to_array($1, '.')::int[];
  FVTAG__1_1__1_2_SQL
  cat > /home/learner/lab/up-1/Makefile <<'FMAKEFILE'
  EXTENSION = vtag
  DATA = vtag--1.0.sql vtag--1.0--1.1.sql vtag--1.1--1.2.sql
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  FMAKEFILE
goal: |
  The lab folder already holds an extension called `vtag` with no library in it: a control file whose default version is 1.2, a script for creating version 1.0, two upgrade scripts, and a makefile. Install it and find out what the server makes of those file names.

  1. `files.txt` -- the five file names, the control file, the first line of each of the three scripts, the makefile line that lists them, the install commands reduced to one line each, the installed files, then every version the server now offers with whether it is installed, and the default version with whether any of it is installed yet
  2. `fresh.txt` -- the create statement with no version named, the version row it produced, the table the scripts wrote their trace into, that table's columns, the number of member objects, and the functions that exist
  3. `steps.txt` -- the same extension created at version 1.0 instead, the one line listing of it, the number of trace rows and the functions at that version, then one step up with the version and the rows and the functions again, then the statement with no target version at all with the same three readings
  4. `paths.txt` -- how many of the version pairs have a path between them and the whole listing, the two refusals a backward step and an unknown version get, the refusal a create gets when the extension is already there and the notice an update to the current version gets instead, then the drop and the uninstall and the proof that no version is left
hints:
  - 'An upgrade script is named with two versions separated by a double dash, and the server reads the available versions out of the file names.'
  - 'A version with no script of its own is reached by running the base script and then the upgrades in order.'
  - 'The statement with no target version goes to the default version in the control file.'
  - 'The function that lists the paths takes the extension name and returns one row per ordered pair of versions.'
solution: |
  cd /home/learner/lab/up-1
  psql -w -X -q -d learner -c "drop extension if exists vtag cascade" > /dev/null 2>&1
  sudo rm -f /usr/share/postgresql/18/extension/vtag.control /usr/share/postgresql/18/extension/vtag--1.0.sql /usr/share/postgresql/18/extension/vtag--1.0--1.1.sql /usr/share/postgresql/18/extension/vtag--1.1--1.2.sql
  rm -f files.txt fresh.txt steps.txt paths.txt
  /bin/ls -1 Makefile vtag.control vtag--1.0.sql vtag--1.0--1.1.sql vtag--1.1--1.2.sql > files.txt 2>&1
  /bin/cat vtag.control >> files.txt 2>&1
  /usr/bin/head -1 vtag--1.0.sql >> files.txt 2>&1
  /usr/bin/head -1 vtag--1.0--1.1.sql >> files.txt 2>&1
  /usr/bin/head -1 vtag--1.1--1.2.sql >> files.txt 2>&1
  /usr/bin/grep '^DATA' Makefile >> files.txt 2>&1
  sudo make install 2>&1 | /usr/bin/awk '{print NR, $1, NF}' >> files.txt 2>&1
  /bin/ls -1 /usr/share/postgresql/18/extension/vtag* >> files.txt 2>&1
  psql -w -X -d learner -tAc "select version, installed from pg_available_extension_versions where name = 'vtag' order by version" >> files.txt 2>&1
  psql -w -X -d learner -tAc "select default_version, installed_version is null as not_installed from pg_available_extensions where name = 'vtag'" >> files.txt 2>&1
  psql -w -X -d learner -c "create extension vtag" > fresh.txt 2>&1
  psql -w -X -d learner -tAc "select extversion from pg_extension where extname = 'vtag'" >> fresh.txt 2>&1
  psql -w -X -d learner -c "select * from vtag_steps order by n" >> fresh.txt 2>&1
  psql -w -X -d learner -tAc "select string_agg(column_name, ' ' order by ordinal_position) as columns from information_schema.columns where table_name = 'vtag_steps'" >> fresh.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as members from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'vtag') and deptype = 'e'" >> fresh.txt 2>&1
  psql -w -X -d learner -tAc "select string_agg(proname, ' ' order by proname) as functions from pg_proc where proname like 'vtag%' and pronamespace = 'public'::regnamespace" >> fresh.txt 2>&1
  psql -w -X -q -d learner -c "drop extension vtag cascade" > /dev/null 2>&1
  psql -w -X -d learner -c "create extension vtag version '1.0'" > steps.txt 2>&1
  psql -w -X -d learner -c "\dx vtag" >> steps.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as steps from vtag_steps" >> steps.txt 2>&1
  psql -w -X -d learner -tAc "select string_agg(proname, ' ' order by proname) as functions from pg_proc where proname like 'vtag%' and pronamespace = 'public'::regnamespace" >> steps.txt 2>&1
  psql -w -X -d learner -c "alter extension vtag update to '1.1'" >> steps.txt 2>&1
  psql -w -X -d learner -tAc "select extversion from pg_extension where extname = 'vtag'" >> steps.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as steps from vtag_steps" >> steps.txt 2>&1
  psql -w -X -d learner -tAc "select string_agg(proname, ' ' order by proname) as functions from pg_proc where proname like 'vtag%' and pronamespace = 'public'::regnamespace" >> steps.txt 2>&1
  psql -w -X -d learner -c "alter extension vtag update" >> steps.txt 2>&1
  psql -w -X -d learner -tAc "select extversion from pg_extension where extname = 'vtag'" >> steps.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as steps from vtag_steps" >> steps.txt 2>&1
  psql -w -X -d learner -tAc "select string_agg(proname, ' ' order by proname) as functions from pg_proc where proname like 'vtag%' and pronamespace = 'public'::regnamespace" >> steps.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as paths_that_exist from pg_extension_update_paths('vtag') where path is not null" > paths.txt 2>&1
  psql -w -X -d learner -c "select * from pg_extension_update_paths('vtag') order by source, target" >> paths.txt 2>&1
  psql -w -X -d learner -c "alter extension vtag update to '1.0'" >> paths.txt 2>&1
  psql -w -X -d learner -c "alter extension vtag update to '2.0'" >> paths.txt 2>&1
  psql -w -X -d learner -c "create extension vtag version '1.1'" >> paths.txt 2>&1
  psql -w -X -d learner -c "alter extension vtag update to '1.2'" >> paths.txt 2>&1
  psql -w -X -d learner -c "drop extension vtag cascade" >> paths.txt 2>&1
  sudo make uninstall 2>&1 | /usr/bin/awk '{print NR, $1, NF}' >> paths.txt 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_available_extensions where name = 'vtag'), (select count(*) from pg_class where relname like 'vtag%')" >> paths.txt 2>&1
checks:
  - name: "The files and what the server offers"
    run: cd /home/learner/lab/up-1 && test -s files.txt && cat files.txt
    expect: |
      Makefile
      vtag--1.0--1.1.sql
      vtag--1.0.sql
      vtag--1.1--1.2.sql
      vtag.control
      comment = 'version tags, with an upgrade path'
      default_version = '1.2'
      relocatable = true
      \echo Use "CREATE EXTENSION vtag" to load this file. \quit
      \echo Use "ALTER EXTENSION vtag UPDATE TO '1.1'" to load this file. \quit
      \echo Use "ALTER EXTENSION vtag UPDATE TO '1.2'" to load this file. \quit
      DATA = vtag--1.0.sql vtag--1.0--1.1.sql vtag--1.1--1.2.sql
      1 /bin/mkdir 3
      2 /bin/mkdir 3
      3 /usr/bin/install 6
      4 /usr/bin/install 8
      /usr/share/postgresql/18/extension/vtag--1.0--1.1.sql
      /usr/share/postgresql/18/extension/vtag--1.0.sql
      /usr/share/postgresql/18/extension/vtag--1.1--1.2.sql
      /usr/share/postgresql/18/extension/vtag.control
      1.0|f
      1.1|f
      1.2|f
      1.2|t
  - name: "A version with no script of its own"
    run: cd /home/learner/lab/up-1 && test -s fresh.txt && cat fresh.txt
    expect: |
      CREATE EXTENSION
      1.2
       n |           step            | note 
      ---+---------------------------+------
       1 | the 1.0 script ran        | 
       2 | the 1.0 to 1.1 script ran | 
       3 | the 1.1 to 1.2 script ran | 
      (3 rows)

      n step note
      5
      vtag_major vtag_parts
  - name: "One step at a time"
    run: cd /home/learner/lab/up-1 && test -s steps.txt && cat steps.txt
    expect: |
      CREATE EXTENSION
                                List of installed extensions
       Name | Version | Default version | Schema |            Description             
      ------+---------+-----------------+--------+------------------------------------
       vtag | 1.0     | 1.2             | public | version tags, with an upgrade path
      (1 row)

      1
      vtag_major
      ALTER EXTENSION
      1.1
      2
      vtag_major vtag_minor
      ALTER EXTENSION
      1.2
      3
      vtag_major vtag_parts
  - name: "The paths and the refusals"
    run: cd /home/learner/lab/up-1 && test -s paths.txt && cat paths.txt
    expect: |
      3
       source | target |     path      
      --------+--------+---------------
       1.0    | 1.1    | 1.0--1.1
       1.0    | 1.2    | 1.0--1.1--1.2
       1.1    | 1.0    | 
       1.1    | 1.2    | 1.1--1.2
       1.2    | 1.0    | 
       1.2    | 1.1    | 
      (6 rows)

      ERROR:  extension "vtag" has no update path from version "1.2" to version "1.0"
      ERROR:  extension "vtag" has no update path from version "1.2" to version "2.0"
      ERROR:  extension "vtag" already exists
      NOTICE:  version "1.2" of extension "vtag" is already installed
      ALTER EXTENSION
      DROP EXTENSION
      1 rm 3
      2 rm 5
      0|0
```

```task
id: p-up-depends
title: "One extension that needs another"
folder: /home/learner/lab/up-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/up-2
  rm -f /home/learner/lab/up-2/dep.txt /home/learner/lab/up-2/cascade.txt /home/learner/lab/up-2/schema.txt /home/learner/lab/up-2/fail.txt
  cat > /home/learner/lab/up-2/vtag.control <<'FVTAG_CONTROL'
  comment = 'version tags, with an upgrade path'
  default_version = '1.2'
  relocatable = true
  FVTAG_CONTROL
  cat > /home/learner/lab/up-2/vtag--1.0.sql <<'FVTAG__1_0_SQL'
  \echo Use "CREATE EXTENSION vtag" to load this file. \quit

  CREATE TABLE vtag_steps (
      n int PRIMARY KEY,
      step text NOT NULL
  );

  INSERT INTO vtag_steps VALUES (1, 'the 1.0 script ran');

  SELECT pg_extension_config_dump('vtag_steps', '');

  CREATE FUNCTION vtag_major(text) RETURNS int
      LANGUAGE sql IMMUTABLE STRICT
      RETURN split_part($1, '.', 1)::int;
  FVTAG__1_0_SQL
  cat > /home/learner/lab/up-2/vtag--1.0--1.1.sql <<'FVTAG__1_0__1_1_SQL'
  \echo Use "ALTER EXTENSION vtag UPDATE TO '1.1'" to load this file. \quit

  INSERT INTO vtag_steps VALUES (2, 'the 1.0 to 1.1 script ran');

  CREATE FUNCTION vtag_minor(text) RETURNS int
      LANGUAGE sql IMMUTABLE STRICT
      RETURN split_part($1, '.', 2)::int;
  FVTAG__1_0__1_1_SQL
  cat > /home/learner/lab/up-2/vtag--1.1--1.2.sql <<'FVTAG__1_1__1_2_SQL'
  \echo Use "ALTER EXTENSION vtag UPDATE TO '1.2'" to load this file. \quit

  INSERT INTO vtag_steps VALUES (3, 'the 1.1 to 1.2 script ran');

  ALTER TABLE vtag_steps ADD COLUMN note text;

  DROP FUNCTION vtag_minor(text);

  CREATE FUNCTION vtag_parts(text) RETURNS int[]
      LANGUAGE sql IMMUTABLE STRICT
      RETURN string_to_array($1, '.')::int[];
  FVTAG__1_1__1_2_SQL
  cat > /home/learner/lab/up-2/vdep.control <<'FVDEP_CONTROL'
  comment = 'one function, built on vtag'
  default_version = '1.0'
  relocatable = true
  requires = 'vtag'
  FVDEP_CONTROL
  cat > /home/learner/lab/up-2/vdep--1.0.sql <<'FVDEP__1_0_SQL'
  \echo Use "CREATE EXTENSION vdep" to load this file. \quit

  CREATE FUNCTION vdep_is_major(text, int) RETURNS boolean
      LANGUAGE sql IMMUTABLE STRICT
      RETURN vtag_major($1) = $2;
  FVDEP__1_0_SQL
  cat > /home/learner/lab/up-2/vodd.control <<'FVODD_CONTROL'
  comment = 'two versions that are not numbers'
  default_version = 'a'
  relocatable = true
  FVODD_CONTROL
  cat > /home/learner/lab/up-2/vodd--a.sql <<'FVODD__A_SQL'
  \echo Use "CREATE EXTENSION vodd" to load this file. \quit

  CREATE FUNCTION vodd_one() RETURNS int
      LANGUAGE sql IMMUTABLE
      RETURN 1;
  FVODD__A_SQL
  cat > /home/learner/lab/up-2/vodd--a--b.sql <<'FVODD__A__B_SQL'
  \echo Use "ALTER EXTENSION vodd UPDATE TO 'b'" to load this file. \quit

  CREATE FUNCTION vodd_two() RETURNS int
      LANGUAGE sql IMMUTABLE
      RETURN 2;
  FVODD__A__B_SQL
  cat > /home/learner/lab/up-2/vodd--b--c.sql <<'FVODD__B__C_SQL'
  \echo Use "ALTER EXTENSION vodd UPDATE TO 'c'" to load this file. \quit

  CREATE FUNCTION vodd_three() RETURNS int
      LANGUAGE sql IMMUTABLE
      RETURN 3;

  SELECT 1 / 0;
  FVODD__B__C_SQL
  cat > /home/learner/lab/up-2/Makefile <<'FMAKEFILE'
  EXTENSION = vtag vdep vodd
  DATA = vtag--1.0.sql vtag--1.0--1.1.sql vtag--1.1--1.2.sql vdep--1.0.sql vodd--a.sql vodd--a--b.sql vodd--b--c.sql
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  FMAKEFILE
goal: |
  The lab folder already holds three extensions with no library in any of them. `vtag` is the one from the first task. `vdep` is one function whose body calls a function from `vtag`, and its control file says so. `vodd` has three versions whose names are not numbers, and the script for its third version fails halfway through.

  1. `dep.txt` -- the control file of `vdep` and its script, the install commands one line each, every version of both extensions the server now offers, and the refusal a plain create gets with the hint that comes with it
  2. `cascade.txt` -- the same create with cascade and the notice it prints, the two extension rows, the function answering, the dependency row between the two extensions, then the refusal dropping the required one gets, the same drop with cascade, and the count that proves both went
  3. `schema.txt` -- the dependent extension created while the required one lives in a schema of its own, the schema of each, whether the stored function body names the other function with its schema, and the answer the function still gives
  4. `fail.txt` -- the three versions of `vodd`, the create and one step up with the version and the function count, then the step whose script fails with the version and the count again and the refusal the function that script tried to create gets, the refusal the old create from form gets, and the uninstall with the three counts that prove nothing is left
hints:
  - 'A required extension is named in the control file, and cascade installs the whole graph in one statement.'
  - 'The dependency between two extensions is an ordinary dependency row rather than a membership row.'
  - 'While a script runs, the schemas of the extensions it requires are on the search path, and references are stored resolved.'
  - 'An update runs in one transaction, so a script that fails halfway leaves the version and every object as they were.'
solution: |
  cd /home/learner/lab/up-2
  psql -w -X -q -d learner -c "drop extension if exists vdep cascade" -c "drop extension if exists vtag cascade" -c "drop extension if exists vodd cascade" -c "drop schema if exists vers cascade" > /dev/null 2>&1
  sudo rm -f /usr/share/postgresql/18/extension/vtag.control /usr/share/postgresql/18/extension/vtag--1.0.sql /usr/share/postgresql/18/extension/vtag--1.0--1.1.sql /usr/share/postgresql/18/extension/vtag--1.1--1.2.sql /usr/share/postgresql/18/extension/vdep.control /usr/share/postgresql/18/extension/vdep--1.0.sql /usr/share/postgresql/18/extension/vodd.control /usr/share/postgresql/18/extension/vodd--a.sql /usr/share/postgresql/18/extension/vodd--a--b.sql /usr/share/postgresql/18/extension/vodd--b--c.sql
  rm -f dep.txt cascade.txt schema.txt fail.txt
  /bin/cat vdep.control > dep.txt 2>&1
  /bin/cat vdep--1.0.sql >> dep.txt 2>&1
  sudo make install 2>&1 | /usr/bin/awk '{print NR, $1, NF}' >> dep.txt 2>&1
  psql -w -X -d learner -tAc "select name, version from pg_available_extension_versions where name in ('vdep', 'vtag') order by name, version" >> dep.txt 2>&1
  psql -w -X -d learner -c "create extension vdep" >> dep.txt 2>&1
  psql -w -X -d learner -c "create extension vdep cascade" > cascade.txt 2>&1
  psql -w -X -d learner -tAc "select extname, extversion from pg_extension where extname in ('vtag', 'vdep') order by extname" >> cascade.txt 2>&1
  psql -w -X -d learner -tAc "select vdep_is_major('3.4.5', 3) as answer" >> cascade.txt 2>&1
  psql -w -X -d learner -tAc "select d.deptype, (select extname from pg_extension where oid = d.objid) as dependent, (select extname from pg_extension where oid = d.refobjid) as required from pg_depend d where d.classid = 'pg_extension'::regclass and d.refclassid = 'pg_extension'::regclass" >> cascade.txt 2>&1
  psql -w -X -d learner -c "drop extension vtag" >> cascade.txt 2>&1
  psql -w -X -d learner -c "drop extension vtag cascade" >> cascade.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as left_installed from pg_extension where extname in ('vtag', 'vdep')" >> cascade.txt 2>&1
  psql -w -X -q -d learner -c "create schema vers" -c "create extension vtag with schema vers" > /dev/null 2>&1
  psql -w -X -d learner -c "create extension vdep" > schema.txt 2>&1
  psql -w -X -d learner -tAc "select extname, extnamespace::regnamespace from pg_extension where extname in ('vtag', 'vdep') order by extname" >> schema.txt 2>&1
  psql -w -X -d learner -tAc "select pg_get_functiondef(oid) like '%vers.vtag_major%' as reference_is_qualified from pg_proc where proname = 'vdep_is_major'" >> schema.txt 2>&1
  psql -w -X -d learner -tAc "select vdep_is_major('9.1.2', 9) as answer" >> schema.txt 2>&1
  psql -w -X -q -d learner -c "drop extension vdep" -c "drop extension vtag cascade" -c "drop schema vers" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select version from pg_available_extension_versions where name = 'vodd' order by version" > fail.txt 2>&1
  psql -w -X -d learner -c "create extension vodd" >> fail.txt 2>&1
  psql -w -X -d learner -c "alter extension vodd update to 'b'" >> fail.txt 2>&1
  psql -w -X -d learner -tAc "select extversion from pg_extension where extname = 'vodd'" >> fail.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as vodd_functions from pg_proc where proname like 'vodd%' and pronamespace = 'public'::regnamespace" >> fail.txt 2>&1
  psql -w -X -d learner -c "alter extension vodd update to 'c'" >> fail.txt 2>&1
  psql -w -X -d learner -tAc "select extversion from pg_extension where extname = 'vodd'" >> fail.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as vodd_functions from pg_proc where proname like 'vodd%' and pronamespace = 'public'::regnamespace" >> fail.txt 2>&1
  psql -w -X -d learner -c "select vodd_three()" >> fail.txt 2>&1
  psql -w -X -d learner -c "create extension vdep from unpackaged" >> fail.txt 2>&1
  psql -w -X -q -d learner -c "drop extension vodd" > /dev/null 2>&1
  sudo make uninstall 2>&1 | /usr/bin/awk '{print NR, $1, NF}' >> fail.txt 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_extension where extname in ('vtag', 'vdep', 'vodd')), (select count(*) from pg_available_extensions where name in ('vtag', 'vdep', 'vodd')), (select count(*) from pg_class where relname like 'vtag%')" >> fail.txt 2>&1
checks:
  - name: "A requirement and a refusal"
    run: cd /home/learner/lab/up-2 && test -s dep.txt && cat dep.txt
    expect: |
      comment = 'one function, built on vtag'
      default_version = '1.0'
      relocatable = true
      requires = 'vtag'
      \echo Use "CREATE EXTENSION vdep" to load this file. \quit

      CREATE FUNCTION vdep_is_major(text, int) RETURNS boolean
          LANGUAGE sql IMMUTABLE STRICT
          RETURN vtag_major($1) = $2;
      1 /bin/mkdir 3
      2 /bin/mkdir 3
      3 /usr/bin/install 8
      4 /usr/bin/install 12
      vdep|1.0
      vtag|1.0
      vtag|1.1
      vtag|1.2
      ERROR:  required extension "vtag" is not installed
      HINT:  Use CREATE EXTENSION ... CASCADE to install required extensions too.
  - name: "Cascade, and the dependency it leaves"
    run: cd /home/learner/lab/up-2 && test -s cascade.txt && cat cascade.txt
    expect: |
      NOTICE:  installing required extension "vtag"
      CREATE EXTENSION
      vdep|1.0
      vtag|1.2
      t
      n|vdep|vtag
      ERROR:  cannot drop extension vtag because other objects depend on it
      DETAIL:  extension vdep depends on extension vtag
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      NOTICE:  drop cascades to extension vdep
      DROP EXTENSION
      0
  - name: "The required extension in its own schema"
    run: cd /home/learner/lab/up-2 && test -s schema.txt && cat schema.txt
    expect: |
      CREATE EXTENSION
      vdep|public
      vtag|vers
      t
      t
  - name: "Names for versions, and a script that fails"
    run: cd /home/learner/lab/up-2 && test -s fail.txt && cat fail.txt
    expect: |
      a
      b
      c
      CREATE EXTENSION
      ALTER EXTENSION
      b
      2
      ERROR:  division by zero
      CONTEXT:  SQL statement "SELECT 1 / 0"
      extension script file "vodd--b--c.sql", near line 7
      b
      2
      ERROR:  function vodd_three() does not exist
      LINE 1: select vodd_three()
                     ^
      HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
      ERROR:  CREATE EXTENSION ... FROM is no longer supported
      LINE 1: create extension vdep from unpackaged
                                    ^
      1 rm 5
      2 rm 9
      0|0|0
```

```task
id: p-up-schema
title: "Moving an extension, and the other engines"
folder: /home/learner/lab/up-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/up-3
  rm -f /home/learner/lab/up-3/move.txt /home/learner/lab/up-3/fixed.txt /home/learner/lab/up-3/engines.txt /home/learner/lab/up-3/clean.txt
  cat > /home/learner/lab/up-3/vtag.control <<'FVTAG_CONTROL'
  comment = 'version tags, with an upgrade path'
  default_version = '1.2'
  relocatable = true
  FVTAG_CONTROL
  cat > /home/learner/lab/up-3/vtag--1.0.sql <<'FVTAG__1_0_SQL'
  \echo Use "CREATE EXTENSION vtag" to load this file. \quit

  CREATE TABLE vtag_steps (
      n int PRIMARY KEY,
      step text NOT NULL
  );

  INSERT INTO vtag_steps VALUES (1, 'the 1.0 script ran');

  SELECT pg_extension_config_dump('vtag_steps', '');

  CREATE FUNCTION vtag_major(text) RETURNS int
      LANGUAGE sql IMMUTABLE STRICT
      RETURN split_part($1, '.', 1)::int;
  FVTAG__1_0_SQL
  cat > /home/learner/lab/up-3/vtag--1.0--1.1.sql <<'FVTAG__1_0__1_1_SQL'
  \echo Use "ALTER EXTENSION vtag UPDATE TO '1.1'" to load this file. \quit

  INSERT INTO vtag_steps VALUES (2, 'the 1.0 to 1.1 script ran');

  CREATE FUNCTION vtag_minor(text) RETURNS int
      LANGUAGE sql IMMUTABLE STRICT
      RETURN split_part($1, '.', 2)::int;
  FVTAG__1_0__1_1_SQL
  cat > /home/learner/lab/up-3/vtag--1.1--1.2.sql <<'FVTAG__1_1__1_2_SQL'
  \echo Use "ALTER EXTENSION vtag UPDATE TO '1.2'" to load this file. \quit

  INSERT INTO vtag_steps VALUES (3, 'the 1.1 to 1.2 script ran');

  ALTER TABLE vtag_steps ADD COLUMN note text;

  DROP FUNCTION vtag_minor(text);

  CREATE FUNCTION vtag_parts(text) RETURNS int[]
      LANGUAGE sql IMMUTABLE STRICT
      RETURN string_to_array($1, '.')::int[];
  FVTAG__1_1__1_2_SQL
  cat > /home/learner/lab/up-3/vfixed.control <<'FVFIXED_CONTROL'
  comment = 'one function, in a schema of its own'
  default_version = '1.0'
  relocatable = false
  schema = 'vfix'
  FVFIXED_CONTROL
  cat > /home/learner/lab/up-3/vfixed--1.0.sql <<'FVFIXED__1_0_SQL'
  \echo Use "CREATE EXTENSION vfixed" to load this file. \quit

  CREATE FUNCTION vfixed_hello() RETURNS text
      LANGUAGE sql IMMUTABLE
      RETURN 'hello from a fixed schema';
  FVFIXED__1_0_SQL
  cat > /home/learner/lab/up-3/Makefile <<'FMAKEFILE'
  EXTENSION = vtag vfixed
  DATA = vtag--1.0.sql vtag--1.0--1.1.sql vtag--1.1--1.2.sql vfixed--1.0.sql
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  FMAKEFILE
goal: |
  The lab folder already holds two extensions with no library in them: `vtag` from the first task, which says it is relocatable, and `vfixed`, whose control file says it is not and names the schema it must live in. Install both and find out what each of those declarations is worth, then ask the other two engines what they record about a version.

  1. `move.txt` -- the install commands one line each, the relocatable flag of `vtag`, the statement that moves it into another schema, the extension schema afterwards, where its functions and its table ended up, the refusal a query that worked before the move now gets, and the same count read with the schema named
  2. `fixed.txt` -- the control file of `vfixed`, whether the schema it names exists before the create, the create statement, the extension schema and its relocatable flag, whether the schema exists now, the refusal a move gets, and the refusal creating it in another schema gets
  3. `engines.txt` -- the two MySQL refusals for unloading something that was never loaded, the version columns of the audit plugins and how many of the plugins carry a version, then the one version number a SQLite file has, before and after it is set, beside the application id and the number of objects the file recorded
  4. `clean.txt` -- the uninstall commands one line each, the missing control file, the four counts that prove no extension and no version and no table and no schema are left, the MySQL table count, and the missing SQLite file
hints:
  - 'Relocatable means the server may move every object in the extension, which it does with one statement.'
  - 'After a move, a query that named an object without its schema is looking in a schema the object left.'
  - 'An extension whose control file names a schema creates that schema if it has to.'
  - 'The only version number in a SQLite file is an integer in the header that the engine never reads on its own.'
solution: |
  cd /home/learner/lab/up-3
  psql -w -X -q -d learner -c "drop extension if exists vtag cascade" -c "drop extension if exists vfixed cascade" -c "drop schema if exists vers cascade" -c "drop schema if exists other cascade" -c "drop schema if exists vfix cascade" > /dev/null 2>&1
  sudo rm -f /usr/share/postgresql/18/extension/vtag.control /usr/share/postgresql/18/extension/vtag--1.0.sql /usr/share/postgresql/18/extension/vtag--1.0--1.1.sql /usr/share/postgresql/18/extension/vtag--1.1--1.2.sql /usr/share/postgresql/18/extension/vfixed.control /usr/share/postgresql/18/extension/vfixed--1.0.sql
  rm -f move.txt fixed.txt engines.txt clean.txt /var/tmp/up3-lite.db
  sudo make install 2>&1 | /usr/bin/awk '{print NR, $1, NF}' > move.txt 2>&1
  psql -w -X -q -d learner -c "create extension vtag" -c "create schema vers" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select extrelocatable from pg_extension where extname = 'vtag'" >> move.txt 2>&1
  psql -w -X -d learner -c "alter extension vtag set schema vers" >> move.txt 2>&1
  psql -w -X -d learner -tAc "select extnamespace::regnamespace from pg_extension where extname = 'vtag'" >> move.txt 2>&1
  psql -w -X -d learner -tAc "select n.nspname, count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.proname like 'vtag%' group by n.nspname" >> move.txt 2>&1
  psql -w -X -d learner -tAc "select relnamespace::regnamespace as steps_table_schema from pg_class where relname = 'vtag_steps'" >> move.txt 2>&1
  psql -w -X -d learner -c "select count(*) from vtag_steps" >> move.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as steps from vers.vtag_steps" >> move.txt 2>&1
  psql -w -X -q -d learner -c "drop extension vtag cascade" -c "drop schema vers" > /dev/null 2>&1
  /bin/cat vfixed.control > fixed.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as vfix_schema from pg_namespace where nspname = 'vfix'" >> fixed.txt 2>&1
  psql -w -X -d learner -c "create extension vfixed" >> fixed.txt 2>&1
  psql -w -X -d learner -tAc "select extnamespace::regnamespace, extrelocatable from pg_extension where extname = 'vfixed'" >> fixed.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) as vfix_schema from pg_namespace where nspname = 'vfix'" >> fixed.txt 2>&1
  psql -w -X -q -d learner -c "create schema other" > /dev/null 2>&1
  psql -w -X -d learner -c "alter extension vfixed set schema other" >> fixed.txt 2>&1
  psql -w -X -q -d learner -c "drop extension vfixed" > /dev/null 2>&1
  psql -w -X -d learner -c "create extension vfixed with schema other" >> fixed.txt 2>&1
  psql -w -X -q -d learner -c "drop schema other" -c "drop schema if exists vfix cascade" > /dev/null 2>&1
  mysql learner -e "uninstall component 'file://component_vtag'" > engines.txt 2>&1
  mysql learner -e "uninstall plugin vtag" >> engines.txt 2>&1
  mysql learner -e "select plugin_name, plugin_version, plugin_library_version, load_option from information_schema.plugins where plugin_type = 'AUDIT' order by plugin_name" >> engines.txt 2>&1
  mysql learner -e "select count(*) as versioned from information_schema.plugins where plugin_version is not null" >> engines.txt 2>&1
  sqlite3 /var/tmp/up3-lite.db "pragma user_version" >> engines.txt 2>&1
  sqlite3 /var/tmp/up3-lite.db "pragma user_version = 3" "pragma user_version" >> engines.txt 2>&1
  sqlite3 /var/tmp/up3-lite.db "pragma application_id" >> engines.txt 2>&1
  sqlite3 /var/tmp/up3-lite.db "select count(*) as recorded from sqlite_master" >> engines.txt 2>&1
  sudo make uninstall 2>&1 | /usr/bin/awk '{print NR, $1, NF}' > clean.txt 2>&1
  /bin/ls /usr/share/postgresql/18/extension/vtag.control >> clean.txt 2>&1
  rm -f /var/tmp/up3-lite.db
  psql -w -X -d learner -tAc "select (select count(*) from pg_extension where extname in ('vtag', 'vfixed')), (select count(*) from pg_available_extensions where name in ('vtag', 'vfixed')), (select count(*) from pg_class where relname like 'vtag%'), (select count(*) from pg_namespace where nspname in ('vers', 'vfix', 'other'))" >> clean.txt 2>&1
  mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner'" >> clean.txt 2>&1
  /bin/ls /var/tmp/up3-lite.db >> clean.txt 2>&1 || true
checks:
  - name: "A relocatable extension moved"
    run: cd /home/learner/lab/up-3 && test -s move.txt && cat move.txt
    expect: |
      1 /bin/mkdir 3
      2 /bin/mkdir 3
      3 /usr/bin/install 7
      4 /usr/bin/install 9
      t
      ALTER EXTENSION
      vers
      vers|2
      vers
      ERROR:  relation "vtag_steps" does not exist
      LINE 1: select count(*) from vtag_steps
                                   ^
      3
  - name: "One that may not be moved"
    run: cd /home/learner/lab/up-3 && test -s fixed.txt && cat fixed.txt
    expect: |
      comment = 'one function, in a schema of its own'
      default_version = '1.0'
      relocatable = false
      schema = 'vfix'
      0
      CREATE EXTENSION
      vfix|f
      1
      ERROR:  extension "vfixed" does not support SET SCHEMA
      ERROR:  extension "vfixed" must be installed in schema "vfix"
  - name: "What the other engines record"
    run: cd /home/learner/lab/up-3 && test -s engines.txt && cat engines.txt
    expect: |
      ERROR 3537 (HY000) at line 1: Component specified by URN 'file://component_vtag' to unload has not been loaded before.
      ERROR 1305 (42000) at line 1: PLUGIN vtag does not exist
      plugin_name	plugin_version	plugin_library_version	load_option
      mysqlx_cache_cleaner	1.0	NULL	ON
      sha2_cache_cleaner	1.0	NULL	FORCE
      versioned
      49
      0
      3
      0
      0
  - name: "Nothing left"
    run: cd /home/learner/lab/up-3 && test -s clean.txt && cat clean.txt
    expect: |
      1 rm 4
      2 rm 6
      ls: cannot access '/usr/share/postgresql/18/extension/vtag.control': No such file or directory
      0|0|0|0
      n
      0
      ls: cannot access '/var/tmp/up3-lite.db': No such file or directory
```
