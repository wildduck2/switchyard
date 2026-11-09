---
id: the-search-path
title: "The search path"
summary: "An unqualified name is resolved against a list of schemas, in order, and the first schema that has an object by that name answers. Everything surprising about schema resolution - where a CREATE lands, why a table named pg_language is ignored, why a temporary table shadows a permanent one - falls out of that one rule and the two schemas the server puts on the list without being asked."
minutes: 40
objectives:
  - Read the path three ways and say what each reading leaves out
  - Watch resolution pick the first schema on the list that has the name
  - Predict which schema an unqualified CREATE puts its table in
  - Explain the $user element and what happens when that schema exists
  - Find pg_catalog and the temporary schema on the effective path
  - Make an empty path and read the two refusals it produces
  - Scope a change to a transaction with SET LOCAL and undo one with RESET
  - Attach a path to a database, a role and a role in a database, and read which one wins
  - Quote the list wrongly and recognise the one-schema result
  - Pin a function's path in its own definition
  - Compare USE in MySQL and ATTACH in SQLite
sources:
  - title: "PostgreSQL Schema Search Path"
    url: https://www.postgresql.org/docs/18/ddl-schemas.html#DDL-SCHEMAS-PATH
  - title: "PostgreSQL Client Connection Defaults"
    url: https://www.postgresql.org/docs/18/runtime-config-client.html#GUC-SEARCH-PATH
resources:
  - title: "PostgreSQL Schema Information Functions"
    url: https://www.postgresql.org/docs/18/functions-info.html#FUNCTIONS-INFO-SCHEMA
    kind: reference
  - title: "PostgreSQL ALTER ROLE"
    url: https://www.postgresql.org/docs/18/sql-alterrole.html
    kind: reference
  - title: "PostgreSQL Writing SECURITY DEFINER Functions Safely"
    url: https://www.postgresql.org/docs/18/sql-createfunction.html#SQL-CREATEFUNCTION-SECURITY
    kind: reference
---

Every name you write in SQL is either qualified or not. `public.orders` names a schema and a table
in it, and there is nothing left to decide. `orders` names a table and leaves the schema out, so the
server has to decide, and the rule it uses is `search_path`: a list of schemas, consulted left to
right, where the first schema that contains an object of that name answers the query. Nothing else
in schema resolution is complicated. What makes it feel complicated is that two of the schemas on
the effective list are put there by the server, one element of the written list is not a schema name
at all, and the default value can come from four different places.

Start by reading the value.

```console runnable
$ psql -tAc "show search_path"
"$user", public
$ psql -tA -F '|' -c "select current_schema, current_schemas(false), current_schemas(true)"
public|{public}|{pg_catalog,public}
$ psql -tA -F '|' -c "select setting, boot_val, reset_val, source, context from pg_settings where name = 'search_path'"
"$user", public|"$user", public|"$user", public|default|user
```

Three readings of the same setting, and each one tells you something the others do not.

`show search_path` prints the written value: two elements, `"$user"` and `public`. The quoting on
the first one is load-bearing - it is a literal placeholder, not a schema called `$user`, and the
double quotes are there because a bare `$` is not a valid identifier start. `current_schema` prints
the one schema an unqualified `CREATE` would use right now, which is `public`. `current_schemas(false)`
prints the written list with the placeholder resolved and anything that does not exist removed:
there is no schema named `learner` in this database, so the first element evaporates and only
`{public}` is left. `current_schemas(true)` takes the `true` to mean *include the implicit schemas*,
and that is where `pg_catalog` appears, in front, without anybody having asked for it.

The `pg_settings` row says where the value came from. `setting`, `boot_val` and `reset_val` are all
the same here, and `source` is `default`, meaning nobody has set this: it is the value compiled into
the server. `context` is `user`, meaning any session can change it for itself at any time without
being a superuser and without reloading anything. Those two columns are the ones to check when a
session has a path you did not expect - [[configuration]] goes through the whole set of them.

## The first schema on the list that has the name wins

One table name in two schemas is enough to watch resolution happen.

```console runnable
$ psql -q -c "CREATE SCHEMA app" -c "CREATE TABLE public.t (where_am_i text)" -c "INSERT INTO public.t VALUES ('public')" -c "CREATE TABLE app.t (where_am_i text)" -c "INSERT INTO app.t VALUES ('app'), ('app')"
$ psql -tA -F '|' -c "select count(*), (select where_am_i from t limit 1) from t"
1|public
```

Two tables called `t`, one in `public` with a single row saying `public` and one in `app` with two
rows saying `app`. The path is still the default, which effectively reads `public`, so an
unqualified `t` is `public.t` and the count is `1`. Nothing has been hidden, renamed or shadowed:
`app.t` is still there, still queryable, just not reachable by the unqualified name right now.

Put `app` in front and the same text means a different table.

```console runnable
$ psql -tA -F '|' -c "SET search_path = app, public; select current_schema, count(*), (select where_am_i from t limit 1) from t"
SET
app|2|app
$ psql -tA -F '|' -c "SET search_path = app, public; select current_schemas(false), current_schemas(true)"
SET
{app,public}|{pg_catalog,app,public}
```

The same statement, `select count(*) from t`, now returns `2` and reports `app`. `current_schema`
has moved to `app`, because it is the first element of the path that exists. `current_schemas(false)`
is `{app,public}` - both elements exist now, so neither is dropped - and `current_schemas(true)`
shows what resolution actually walks: `pg_catalog` first, then `app`, then `public`.

That is the whole rule. Resolution is a left to right scan for the first schema that has an object
with the name, and it stops at the first hit. `public.t` was never shadowed in any permanent sense
- it was second in line, and something before it answered.

## Where an unqualified CREATE lands

Reading uses the whole list. Writing uses exactly one element of it.

```console runnable
$ psql -q -c "SET search_path = app, public; CREATE TABLE made_here (x int)"
$ psql -tA -F '|' -c "select table_schema, table_name from information_schema.tables where table_name = 'made_here'"
app|made_here
```

`CREATE TABLE made_here (x int)` with no schema qualification put the table in `app`, because `app`
is the first existing element of the path and that is what `current_schema` reports. This is the
single most common way a table ends up somewhere nobody expects: the path was set by a connection
string, a role default or a tool, and an unqualified `CREATE TABLE` in a migration file went
wherever the path pointed. [[migrations]] has the habit that avoids it, which is to write the schema
in the migration and not rely on the path at all.

## The $user element

The first element of the default path is not a schema name. It is a placeholder that stands for the
name of the current user, resolved per session, and in a fresh cluster it usually resolves to nothing
because no schema by that name exists. Create one and the default path stops being a one-element
list.

```console runnable
$ psql -c "CREATE SCHEMA learner"
CREATE SCHEMA
$ psql -tA -F '|' -c "select current_schema, current_schemas(false)"
learner|{learner,public}
$ psql -q -c "CREATE TABLE u (x int)"
$ psql -tA -F '|' -c "select table_schema, table_name from information_schema.tables where table_name = 'u'"
learner|u
$ psql -tA -F '|' -c "select count(*), (select where_am_i from t limit 1) from t"
1|public
```

Nothing was configured. `CREATE SCHEMA learner` alone changed where an unqualified `CREATE TABLE`
goes, because the session is connected as `learner`, the placeholder resolves to `learner`, and that
schema now exists so it stops being dropped from the list. `current_schemas(false)` reads
`{learner,public}` and the new table `u` landed in `learner`.

The last command in that block is the control. Resolution did not break - `t` still resolves to
`public.t` and still counts `1`, because `learner` does not contain a `t` and the scan moves on to
the next element. A schema at the front of the path only intercepts the names it actually has.

This is the per-user schema pattern, and it is what the `"$user"` default is for: give every role a
schema of its own, and unqualified objects land in the user's own space without anybody writing
`SET search_path` anywhere. Drop the schema and the default path goes back to one effective element.

```console runnable
$ psql -q -c "DROP SCHEMA learner CASCADE"
NOTICE:  drop cascades to table u
$ psql -tA -F '|' -c "select current_schema, current_schemas(false)"
public|{public}
```

`DROP SCHEMA learner CASCADE` says what it took with it - `drop cascades to table u` - and
`current_schema` is back to `public`.

## pg_catalog is on the path whether you put it there or not

`current_schemas(true)` has been showing `pg_catalog` in front of everything, and that is not a
display convenience.

```console runnable
$ psql -tAc "select 'pg_catalog' = any(current_schemas(true))"
t
$ psql -tAc "SET search_path = public, pg_catalog; select current_schemas(true)"
SET
{public,pg_catalog}
```

The first query asks whether `pg_catalog` is anywhere on the effective path and gets `t` without
`pg_catalog` appearing in the written value at all. The server places it implicitly, and it places
it first, which is why `select count(*) from pg_language` finds the system catalog and not something
of yours - and why `length`, `now` and every other built-in resolve from any session regardless of
what the path says.

Implicitly first, but not unconditionally first. Name `pg_catalog` in the written path and it goes
exactly where you put it.

```console runnable
$ psql -tAc "select count(*) from pg_language"
4
$ psql -q -c "CREATE TABLE public.pg_language (x int)"
$ psql -tAc "select count(*) from pg_language"
4
$ psql -tAc "SET search_path = public, pg_catalog; select count(*) from pg_language"
SET
0
$ psql -tAc "select count(*) from public.pg_language"
0
$ psql -q -c "DROP TABLE public.pg_language"
```

Read that sequence carefully, because it is the one case where the path can hide a system catalog.
`pg_language` has four rows. A table called `pg_language` is then created in `public` with no rows
in it. The unqualified count still returns `4`, because the implicit `pg_catalog` is in front of
`public` and answers first. Put `pg_catalog` last in the written path and the same unqualified
statement returns `0` - resolution now reaches `public.pg_language` before the catalog, and that
table is empty. The fully qualified `public.pg_language` returns `0` throughout, which confirms the
empty table was always there and the difference was purely which one the bare name reached.

So naming `pg_catalog` in the path is how you move it, and moving it off the front is almost never
what you want. The reason to name it at all is the opposite case - putting it first *explicitly*, in
a context where you want nothing else in front of it, which is the hardening pattern at the end of
this lesson.

## The temporary schema goes in front of everything

The second implicit schema is the session's own temporary schema, and it is placed ahead of
`pg_catalog`.

```console runnable
$ psql -tA -F '|' -c "CREATE TEMP TABLE t (where_am_i text); INSERT INTO t VALUES ('temp'); select count(*), (select where_am_i from t limit 1) from t"
CREATE TABLE
INSERT 0 1
1|temp
$ psql -tA -F '|' -c "CREATE TEMP TABLE t (x int); select (current_schemas(true))[1] like 'pg_temp%', 'pg_catalog' = any(current_schemas(true))"
CREATE TABLE
t|t
$ psql -tA -F '|' -c "CREATE TEMP TABLE t (x int); select count(*) from pg_namespace where oid = pg_my_temp_schema()"
CREATE TABLE
1
```

A temporary table named `t` makes the unqualified `t` resolve to the temporary one: one row, saying
`temp`, while `public.t` still has its own row untouched. The second command confirms the position
directly - the first element of the effective path matches `pg_temp%`, and `pg_catalog` is still on
the list behind it. The third shows the schema is real and in `pg_namespace`, found through
`pg_my_temp_schema()`, which returns the oid of the schema belonging to this session and `0` when
the session has no temporary objects.

Each of those three commands is a separate `psql` process, so each one gets a fresh session, a fresh
temporary schema and a fresh `t` - which is exactly why the second and third can create `t` again
without a name clash. The temporary schema's name is per session, its contents disappear when the
session ends, and [[creating-tables]] covers what `CREATE TEMP TABLE` does beyond this.

One consequence is worth stating plainly: a temporary table can shadow a permanent table of the same
name for the rest of the session, including inside functions that were written long before. If a
query starts returning the wrong rows after an unrelated piece of code created a temporary table,
this is the mechanism.

## An empty path

`search_path` can be set to the empty string, which means no schemas at all. The server still
supplies the implicit ones.

```console runnable
$ psql -c "SET search_path = ''; CREATE TABLE z (x int)" 2>&1 | head -3
SET
ERROR:  no schema has been selected to create in
LINE 1: SET search_path = ''; CREATE TABLE z (x int)
$ psql -tAc "SET search_path = ''; select count(*) from pg_language"
SET
4
$ psql -tA -F '|' -c "SET search_path = ''; select current_schema, current_schemas(false), current_schemas(true)"
SET
|{}|{pg_catalog}
```

`CREATE TABLE z (x int)` with an empty path fails with `no schema has been selected to create in`,
which is the refusal you get whenever `current_schema` is null. The system catalog still answers -
`pg_language` returns `4` - because `pg_catalog` is implicit and does not depend on the written
value. The third command reads all three: `current_schema` is empty, `current_schemas(false)` is
`{}`, and `current_schemas(true)` is `{pg_catalog}` and nothing else.

Unqualified user tables are simply unreachable.

```console runnable
$ psql -c "SET search_path = ''; select count(*) from t" 2>&1 | head -3
SET
ERROR:  relation "t" does not exist
LINE 1: SET search_path = ''; select count(*) from t
$ psql -tAc "SET search_path = ''; select count(*) from public.t"
SET
1
```

`select count(*) from t` gets `relation "t" does not exist` even though `public.t` is sitting right
there with a row in it, and qualifying it returns `1`. This is not a trick - it is the recommended
setting for anything security sensitive, because an empty path means every object name in the
statement resolves to exactly what it says and nothing can be intercepted by a schema somebody added
in front. `createdb` and `dropdb` set it on every connection, which is the
`SELECT pg_catalog.set_config('search_path', '', false)` line their echoed SQL shows.

## A schema that is not there is skipped

A path may name schemas that do not exist, and the server does not complain.

```console runnable
$ psql -tA -F '|' -c "SET search_path = nosuch, public; select count(*) from t"
SET
1
$ psql -tAc "SET search_path = nosuch, public; select current_schemas(false)"
SET
{public}
```

`SET search_path = nosuch, public` is accepted, the query runs, and `t` resolves to `public.t` for a
count of `1`. `current_schemas(false)` reads `{public}` - the missing element is dropped from the
effective list rather than raising an error. The same is true for a schema you have no `USAGE`
privilege on: not an error, just skipped, and the name resolves to whatever is behind it.

That is deliberate, because the default path names `"$user"`, which usually does not exist, and
because a path set once at the role level has to survive databases where some of its schemas are
absent. The cost is that a typo in a path is silent. `SET search_path = pulbic` is accepted happily
and every unqualified name after it stops resolving.

## SET LOCAL and RESET

`SET` lasts for the session. Two narrower forms exist.

```console runnable
$ psql -tA -F '|' -c "BEGIN; SET LOCAL search_path = app; SELECT current_schema; COMMIT; SELECT current_schema"
BEGIN
SET
app
COMMIT
public
$ psql -tA -F '|' -c "SET search_path = app; RESET search_path; select current_schema"
SET
RESET
public
```

`SET LOCAL search_path = app` inside a transaction applies until the transaction ends, and
`current_schema` is back to `public` after the `COMMIT` in the same `psql` session - so a function or
a migration step can change the path for its own work without leaking the change to whatever runs
next on that connection. [[transactions]] covers the rest of what `LOCAL` means.

`RESET search_path` puts the parameter back to the value this session would have started with, which
is the `reset_val` column from the first block. It is not the same as setting it to the default
string: if a role default is in force, `RESET` goes back to the role default, not to
`"$user", public`.

## Where a session default comes from

Nothing above changed what a *new* session sees. That comes from the parameter's value at connection
time, and four levels can supply it. Start with the one that looks right and is not.

```console runnable
$ psql -c "ALTER DATABASE learner SET search_path = 'dbpath, public'"
ALTER DATABASE
$ psql -tAc "show search_path"
"dbpath, public"
$ psql -tA -F '|' -c "select current_schemas(false), (select count(*) from pg_namespace where nspname = 'dbpath, public')"
{}|0
```

`ALTER DATABASE learner SET search_path = 'dbpath, public'` was accepted, and `show search_path`
prints `"dbpath, public"` - with quotes around the whole thing. That is one element, not two: a
single schema whose name is literally `dbpath, public`, comma and space included. The proof is the
next line. `current_schemas(false)` is `{}`, so the one element does not exist, and the count of
`pg_namespace` rows with that exact name is `0`. Every unqualified name in that session resolves to
nothing but the implicit schemas.

A single-quoted string in `ALTER DATABASE ... SET` is one value. Write the list unquoted and the
parser splits it.

```console runnable
$ psql -c "ALTER DATABASE learner SET search_path = dbpath, public"
ALTER DATABASE
$ psql -tAc "show search_path"
dbpath, public
$ psql -tA -F '|' -c "select current_schemas(false), current_schema"
{public}|public
```

Same statement without the quotes and `show search_path` prints `dbpath, public` with no quoting,
`current_schemas(false)` is `{public}`, and `current_schema` is `public` - two elements, the first of
which does not exist and is dropped. That is the behaviour wanted. If a connection comes up and every
bare table name has stopped resolving, print `show search_path` and look for quotes around the whole
list.

Now stack the other three levels on top.

```console runnable
$ psql -c "ALTER ROLE learner SET search_path = rolepath, public"
ALTER ROLE
$ psql -tAc "show search_path"
rolepath, public
$ psql -c "ALTER ROLE learner IN DATABASE learner SET search_path = bothpath, public"
ALTER ROLE
$ psql -tAc "show search_path"
bothpath, public
$ psql -tAc "SET search_path = sessionpath, public; show search_path"
SET
sessionpath, public
```

Four levels set, each one overriding the one before, and `show search_path` after each says which is
in force. `ALTER DATABASE ... SET` applies to every session in that database. `ALTER ROLE ... SET`
applies to that role in every database and beats the database setting. `ALTER ROLE ... IN DATABASE
... SET` applies to that role in that one database and beats both. A plain `SET` in the session beats
all three. The order is fixed: database, then role, then role in database, then session, then
`SET LOCAL` inside a transaction.

The first three are stored, so they can be read back.

```console runnable
$ psql -tA -F '|' -c "select coalesce(d.datname, 'ALL'), coalesce(r.rolname, 'ALL'), s.setconfig from pg_db_role_setting s left join pg_database d on d.oid = s.setdatabase left join pg_roles r on r.oid = s.setrole order by 1, 2"
ALL|learner|{"search_path=rolepath, public"}
learner|ALL|{"search_path=dbpath, public"}
learner|learner|{"search_path=bothpath, public"}
$ psql -tA -F '|' -c "select source, setting from pg_settings where name = 'search_path'"
database user|bothpath, public
```

`pg_db_role_setting` holds one row per combination, with `setdatabase` and `setrole` as oids and `0`
standing for *all*, which the join turns into the literal `ALL`. The three rows say exactly what was
written: the role setting with no database, the database setting with no role, and the pair. The
`setconfig` column is an array of `name=value` strings, one per parameter attached to that
combination, so a second `ALTER ... SET` of a different parameter adds an element rather than
replacing the row. [[the-catalogs]] has the rest of this table.

`pg_settings.source` names the winner. With the role-in-database row present it reads
`database user`, which is this server's name for that level - not `database`, not `user`, but the
combination of the two. The names for the other levels are `database`, `user`, `session` and
`default`, and reading that one column answers "why does this connection have this path" faster than
guessing.

Take them off in the reverse order and watch each lower level resurface.

```console runnable
$ psql -c "ALTER ROLE learner IN DATABASE learner RESET search_path"
ALTER ROLE
$ psql -tAc "show search_path"
rolepath, public
$ psql -c "ALTER ROLE learner RESET search_path"
ALTER ROLE
$ psql -tAc "show search_path"
dbpath, public
$ psql -c "ALTER DATABASE learner RESET search_path"
ALTER DATABASE
$ psql -tAc "show search_path"
"$user", public
$ psql -tAc "select count(*) from pg_db_role_setting"
0
```

`RESET` on the role in the database and the role setting is in force again. `RESET` on the role and
the database setting is. `RESET` on the database and the path is `"$user", public`, the compiled-in
default, with `pg_db_role_setting` empty - `RESET` deletes the entry rather than storing an empty
one, so the table holds only what has actually been set.

## A function can carry its own path

A function body contains unqualified names too, and by default they resolve against whatever path
the caller happened to have. A function can pin its own instead.

```console runnable
$ psql -q -c "CREATE FUNCTION app.safe() RETURNS text LANGUAGE sql SET search_path = pg_catalog, pg_temp AS 'select current_schema'"
$ psql -tA -F '|' -c "select proname, proconfig from pg_proc where proname = 'safe'"
safe|{"search_path=pg_catalog, pg_temp"}
$ psql -tAc "select app.safe()"
pg_catalog
$ psql -tAc "SET search_path = app, public; select safe()"
SET
pg_catalog
```

`CREATE FUNCTION ... SET search_path = pg_catalog, pg_temp` attaches the parameter to the function.
`pg_proc.proconfig` shows it in the same `name=value` form `pg_db_role_setting` uses. The function
returns `pg_catalog` when called with the default path, and `pg_catalog` again when called from a
session whose path is `app, public`: the attached value is applied for the duration of the call and
the caller's value is restored afterwards.

Without the clause the body sees the caller's path.

```console runnable
$ psql -q -c "CREATE FUNCTION app.loose() RETURNS text LANGUAGE sql AS 'select current_schema'"
$ psql -tAc "SET search_path = app, public; select loose()"
SET
app
$ psql -tA -F '|' -c "select proname, proconfig from pg_proc where proname = 'loose'"
loose|
```

`app.loose()` returns `app`, following the caller, and its `proconfig` is null. For a function that
only reads its own schema's tables that is harmless. For a `SECURITY DEFINER` function it is the
classic hole: the body runs with the owner's privileges but resolves names with the caller's path,
so a caller who can create a schema and put a function or operator in front of yours chooses what
the body actually executes. `pg_catalog, pg_temp` is the standard answer, with `pg_temp` written last
on purpose so the session's temporary schema cannot intercept anything -
[[roles-and-security]] and [[functions-and-procedures]] both come back to this.

## Putting the database back

```console runnable
$ psql -q -c "DROP SCHEMA app CASCADE" -c "DROP TABLE public.t"
NOTICE:  drop cascades to 4 other objects
DETAIL:  drop cascades to table app.t
drop cascades to table app.made_here
drop cascades to function app.safe()
drop cascades to function app.loose()
$ psql -tA -F '|' -c "show search_path"
"$user", public
$ psql -tAc "select count(*) from information_schema.tables where table_schema = 'public'"
0
```

`DROP SCHEMA app CASCADE` lists the four objects it took - two tables and two functions - and
`public.t` goes with its own statement. `show search_path` is the default value again and the
`public` schema has no tables, so the next lesson starts where this one did.

## The same question in MySQL and SQLite

MySQL has one namespace level where PostgreSQL has two, and `USE` picks the one you are in.

```console runnable
$ mysql -B -N -e "select database()"
NULL
$ mysql learner -B -N -e "select database(); create table sp_m (x int); insert into sp_m values (1); select count(*) from sp_m;"
learner
1
```

`select database()` with no database selected returns `NULL`. Connect to one and it returns
`learner`, and an unqualified `sp_m` is `learner.sp_m`. There is no list and no ordering: the
current database is the only place an unqualified name is looked for, and the only way to reach
another one is to qualify it.

```console runnable
$ mysql -e "drop database if exists sp_other; create database sp_other;" 2>&1 | head -2
$ mysql learner -B -N -e "create table sp_other.sp_m (y int); insert into sp_other.sp_m values (1), (2); select (select count(*) from sp_m), (select count(*) from sp_other.sp_m);"
1	2
$ mysql sp_other -B -N -e "select database(), (select count(*) from sp_m)"
sp_other	2
$ mysql learner -e "drop table sp_m;" ; mysql -e "drop database sp_other;"
```

Two tables named `sp_m`, one row in `learner.sp_m` and two in `sp_other.sp_m`. From the `learner`
connection the bare name gives `1` and the qualified name gives `2`. Connect to `sp_other` and the
bare name gives `2`. Changing which table a bare name means requires changing which database you are
connected to - there is no in-session list to reorder, which also means there is nothing to shadow
and nothing to harden. The trade is a flat namespace: [[other-engines]] has what that costs when you
want two copies of a schema in one place.

SQLite names its one open database `main`, and `ATTACH` adds more.

```console runnable
$ rm -f /home/learner/lab/sp.db /home/learner/lab/sp2.db
$ sqlite3 /home/learner/lab/sp.db "create table t (where_am_i text); insert into t values ('main'); select where_am_i from t;"
main
$ sqlite3 /home/learner/lab/sp2.db "create table t (where_am_i text); insert into t values ('two');"
$ sqlite3 /home/learner/lab/sp.db -cmd "attach '/home/learner/lab/sp2.db' as two" "select (select where_am_i from t), (select where_am_i from two.t);"
main|two
$ sqlite3 /home/learner/lab/sp.db "create temp table t (where_am_i text); insert into t values ('temp'); select where_am_i from t; select where_am_i from main.t;"
temp
main
$ rm -f /home/learner/lab/sp.db /home/learner/lab/sp2.db
```

An unqualified `t` is `main.t`, and `two.t` reaches the attached file. The resolution rule is close
to PostgreSQL's - SQLite looks in `temp`, then `main`, then each attached database in attach order,
and the first match answers - so a temporary table shadows a permanent one here too: `t` returns
`temp` while `main.t` still returns `main`. What is missing is any way to reorder the list or to set
a default other than `main`.

So, four facts to carry out of this lesson. An unqualified name is answered by the first schema on
the path that has it, and `current_schemas(true)` is the list resolution actually walks. An
unqualified `CREATE` uses one element, the one `current_schema` reports. Two schemas are on the path
without being written there, the temporary schema in front and `pg_catalog` behind it, and naming
either one in the path moves it. And a session's default comes from the last of database, role, role
in database and session that set one, which `pg_settings.source` will tell you outright.

```quiz
id: sp-first
question: "The path is app, public. Both schemas contain a table called t, with two rows in app.t and one in public.t. What does select count(*) from t return?"
options:
  - text: 2, because app is first on the path and the scan stops at the first schema that has the name
    correct: true
  - text: 3, because both tables are on the path and the rows are added together
    correct: false
  - text: 1, because public is the schema an unqualified name belongs to
    correct: false
  - text: An error, because the name t is ambiguous across two schemas on the path
    correct: false
explain: "Resolution walks the path left to right and stops at the first schema containing an object with that name. app is first, app.t answers, and public.t is simply not reached. There is no ambiguity error and no union - that only happens with an explicit join or set operation."
```
```quiz
id: sp-create
question: "The path is reports, staging, public, and none of the three has a table called audit. Where does CREATE TABLE audit (id int) put it?"
options:
  - text: In reports, the first existing schema on the path
    correct: true
  - text: In public, because an unqualified CREATE always uses public
    correct: false
  - text: In the last schema on the path, public
    correct: false
  - text: Nowhere - an unqualified CREATE is refused when the path has more than one schema
    correct: false
explain: "Reading uses the whole path, writing uses one element: the first one that exists, which is what current_schema reports. Check current_schema before an unqualified CREATE, or qualify the name in the statement and the question never comes up."
```
```quiz
id: sp-user
question: "The default path is $user, public and the session is connected as the role clerk. A schema called clerk is then created. What changes?"
options:
  - text: Unqualified objects now get created in clerk, because the placeholder resolves to a schema that exists
    correct: true
  - text: Nothing, until somebody runs SET search_path to name clerk explicitly
    correct: false
  - text: The path becomes invalid, because $user is a literal schema name and clerk is a different name
    correct: false
  - text: public is dropped from the path, since the role now has a schema of its own
    correct: false
explain: "The first element of the default path is a placeholder for the current role's name. It is resolved per session, and when no schema by that name exists it is dropped from the effective list. Creating the schema makes it the first existing element, so current_schema moves to it - with nothing configured anywhere."
```
```quiz
id: sp-catalog
question: "Nothing in the path mentions pg_catalog. Where is it on the effective path, and what moves it?"
options:
  - text: Implicitly in front of the written schemas, and naming it in the path puts it exactly where you name it
    correct: true
  - text: It is not on the path at all - system catalogs are reached by a separate mechanism
    correct: false
  - text: Implicitly at the end, so a table of your own with a catalog name wins
    correct: false
  - text: Implicitly in front, and it cannot be moved from there
    correct: false
explain: "pg_catalog is added implicitly at the front, which is why built-in functions and system catalogs resolve from any session. Writing it into the path overrides the implicit placement: with pg_catalog last, a table of your own called pg_language is reached before the catalog of that name."
```
```quiz
id: sp-temp
question: "A session creates a temporary table called orders while a permanent public.orders exists. What does an unqualified orders mean for the rest of that session?"
options:
  - text: The temporary table, because the temporary schema is placed ahead of pg_catalog and the written path
    correct: true
  - text: The permanent table, because temporary tables are only reachable as pg_temp.orders
    correct: false
  - text: The permanent table, unless pg_temp is written into the path
    correct: false
  - text: Neither - the duplicate name is refused when the temporary table is created
    correct: false
explain: "The session's temporary schema is implicit and goes in front of everything, including pg_catalog. A temporary table shadows a permanent one of the same name for the rest of the session, which is why a function that must not be fooled pins its own path and writes pg_temp last."
```
```quiz
id: sp-empty
question: "A session runs SET search_path = '' and then select count(*) from pg_class. What happens?"
options:
  - text: It works, because pg_catalog is implicit and does not depend on the written value
    correct: true
  - text: It fails, because an empty path removes every schema including the system ones
    correct: false
  - text: It fails, because current_schema is null and every name needs a schema
    correct: false
  - text: It works, but only for tables, not for built-in functions
    correct: false
explain: "An empty path means no written schemas, not no schemas at all. pg_catalog is still added implicitly, so system catalogs and built-in functions resolve exactly as before. What stops working is every unqualified name of your own, and every unqualified CREATE, since current_schema is null."
```
```quiz
id: sp-missing
question: "SET search_path = reprots, public is run - the first name is a typo. What does the server do?"
options:
  - text: Accepts it and drops the missing schema from the effective path
    correct: true
  - text: Refuses the statement with an error naming the schema that does not exist
    correct: false
  - text: Accepts it and creates the schema
    correct: false
  - text: Accepts it but refuses every statement afterwards until the path is corrected
    correct: false
explain: "Elements that do not exist, and elements you have no USAGE privilege on, are skipped silently. The default path relies on this, since $user usually resolves to nothing. The cost is that a typo in a path produces no error at all - only names that stop resolving, or resolve to something further down the list."
```
```quiz
id: sp-levels
question: "A path is set with ALTER DATABASE, another with ALTER ROLE, and a third with ALTER ROLE IN DATABASE. A new session by that role in that database gets which one?"
options:
  - text: The role in database one, and pg_settings.source reads database user
    correct: true
  - text: The database one, because the database is the outermost scope
    correct: false
  - text: The role one, because a role setting is more specific than a database setting
    correct: false
  - text: All three concatenated, in the order they were set
    correct: false
explain: "The levels override in a fixed order - database, then role, then role in database, then anything the session sets, then SET LOCAL inside a transaction. The most specific stored level wins, and pg_settings.source names it: database for the first, user for the second, database user for the pair."
```
```quiz
id: sp-quoted
question: "ALTER DATABASE app SET search_path = 'reports, public' is run with the whole list inside single quotes. What does a new session get?"
options:
  - text: One element, a schema whose name is literally reports, public - so neither schema is on the path
    correct: true
  - text: Two elements, reports and public, exactly as if the quotes were not there
    correct: false
  - text: An error, because a list of schemas cannot be given as a single string
    correct: false
  - text: Two elements, but in the reverse order
    correct: false
explain: "A single-quoted string is one value, so the comma becomes part of a schema name. show search_path prints the whole thing inside double quotes, current_schemas(false) comes back empty, and no row in pg_namespace has that name. Writing the list unquoted lets the parser split it."
```
```mistakes
- mistake: "Writing an unqualified CREATE TABLE in a migration"
  fix: "It lands in whatever current_schema is when the migration runs, which depends on the connection string, the role default and the database default. Qualify every object name in migration files, or set the path at the top of the script and treat it as part of the migration."
- mistake: "Assuming public is where an unqualified name resolves"
  fix: "public is just the last element of a default nobody has changed. Run show search_path and select current_schema before concluding anything about where a name points."
- mistake: "Expecting an error after a typo in SET search_path"
  fix: "Missing schemas are dropped from the effective path without a word. select current_schemas(false) after setting it is the check - an element you wrote that is not in the output either does not exist or is one you cannot use."
- mistake: "Quoting the whole list in ALTER ROLE SET search_path"
  fix: "The quoted form is one schema name containing a comma. Write the elements unquoted, or quote them individually, and confirm with show search_path that the output is not wrapped in double quotes."
- mistake: "Putting pg_catalog last to make a table of your own win"
  fix: "It works, and it means every built-in name in that session can be intercepted by anything in a schema in front of it. If a name of yours collides with a catalog name, qualify it or rename it."
- mistake: "Writing a SECURITY DEFINER function without pinning its path"
  fix: "The body runs with the owner's privileges and the caller's path, so a caller who can create a schema decides which function or operator the body calls. SET search_path = pg_catalog, pg_temp on the function, with pg_temp last, closes it."
- mistake: "Treating RESET search_path as a way back to $user, public"
  fix: "RESET restores the value the session started with, which is whatever the database and role levels supplied. To get the compiled-in default in that session, set it explicitly."
- mistake: "Using SET inside a function or a transaction and leaving it set"
  fix: "A plain SET lasts for the session, so the next statement on a pooled connection inherits it. SET LOCAL inside a transaction ends with the transaction, and a parameter attached to the function is restored when the call returns."
- mistake: "Debugging a query that suddenly returns the wrong rows without checking for a temporary table"
  fix: "The temporary schema is in front of everything, so an unrelated CREATE TEMP TABLE with a colliding name changes what a bare name means for the rest of the session. select (current_schemas(true))[1] shows whether a temporary schema is at the front."
- mistake: "Reading pg_db_role_setting and expecting a row for a database with no settings"
  fix: "RESET deletes the entry rather than storing an empty one, and only combinations that have something set appear at all. An absent row means the level supplies nothing, which is what sends the question up to the next level."
```

## Practice

```task
id: xs-order
title: "Which schema answers"
goal: |
  Work in `/home/learner/lab/databases/order`. Create two schemas, `xa` and `xb`, each with a table
  called `t` holding one row - the text `a` in `xa.t` and the text `b` in `xb.t`.

  Then show that the order of the path decides which one a bare `t` means. Read the row with `xa`
  first on the path, read it again with `xb` first, and print the list resolution actually walks in
  the second case - the one that includes the implicit schemas.

  Finally, with `xb` still first, create a table called `landed` without naming a schema, and report
  which schema it ended up in. Clean both schemas up afterwards.

  Write four files:

  1. `first.txt`: one line, the row a bare `t` returns with the path `xa, xb`.
  2. `second.txt`: one line, the row a bare `t` returns with the path `xb, xa`.
  3. `walk.txt`: one line, the effective path including the implicit schemas, with `xb` first.
  4. `landed.txt`: one line, the schema the unqualified CREATE TABLE put `landed` in.
folder: /home/learner/lab/databases/order
setup: |
  mkdir -p /home/learner/lab/databases/order
  rm -f /home/learner/lab/databases/order/*.txt
  psql -q -c "DROP SCHEMA IF EXISTS xa CASCADE" -c "DROP SCHEMA IF EXISTS xb CASCADE" 2>/dev/null
hints:
  - "SET and the query can go in one psql -c string, separated by a semicolon."
  - "psql -q suppresses the SET command tag so only the row reaches the file."
  - "current_schemas(true) is the reading that includes the implicit schemas; current_schemas(false) is the one that does not."
checks:
  - name: With xa first the bare name is xa.t
    run: cd /home/learner/lab/databases/order && test -s first.txt && cat first.txt
    expect: "a"
  - name: With xb first the same text means xb.t
    run: cd /home/learner/lab/databases/order && test -s second.txt && cat second.txt
    expect: "b"
  - name: And the effective path has pg_catalog in front of both
    run: cd /home/learner/lab/databases/order && test -s walk.txt && cat walk.txt
    expect: "{pg_catalog,xb,xa}"
  - name: The unqualified CREATE used the first element
    run: cd /home/learner/lab/databases/order && test -s landed.txt && cat landed.txt
    expect: "xb"
solution: |
  cd /home/learner/lab/databases/order
  psql -q -c "CREATE SCHEMA xa" -c "CREATE SCHEMA xb"
  psql -q -c "CREATE TABLE xa.t (s text)" -c "INSERT INTO xa.t VALUES ('a')"
  psql -q -c "CREATE TABLE xb.t (s text)" -c "INSERT INTO xb.t VALUES ('b')"
  psql -q -tAc "SET search_path = xa, xb; select s from t" > first.txt
  psql -q -tAc "SET search_path = xb, xa; select s from t" > second.txt
  psql -q -tAc "SET search_path = xb, xa; select current_schemas(true)" > walk.txt
  psql -q -c "SET search_path = xb, xa; CREATE TABLE landed (x int)"
  psql -q -tAc "select table_schema from information_schema.tables where table_name = 'landed'" > landed.txt
  psql -q -c "DROP SCHEMA xa CASCADE" -c "DROP SCHEMA xb CASCADE"
  cat first.txt second.txt walk.txt landed.txt
```
```task
id: xs-empty
title: "An empty path and what still works"
goal: |
  Work in `/home/learner/lab/databases/empty`. Create a schema `xs` with a table `note` in it
  holding one row.

  Then set the path to the empty string and collect four results. An unqualified `CREATE TABLE`
  refuses - keep the error line with the `ERROR:  ` prefix taken off. An unqualified select from
  `note` refuses too - keep that line the same way, and with the double quotes around the relation
  name removed. The same select with the schema written out works - keep the count. And a system
  catalog is still reachable, which you can show by asking whether a row exists in `pg_language` for
  the `plpgsql` language.

  Drop the schema afterwards.

  Write four files:

  1. `create.txt`: one line, the refusal from the unqualified CREATE TABLE, prefix removed.
  2. `select.txt`: one line, the refusal from the unqualified select, prefix removed and the double
     quotes taken out.
  3. `qualified.txt`: one line, the count the qualified select returns.
  4. `catalog.txt`: one line, `t` or `f`, whether plpgsql is in pg_language with the path empty.
folder: /home/learner/lab/databases/empty
setup: |
  mkdir -p /home/learner/lab/databases/empty
  rm -f /home/learner/lab/databases/empty/*.txt
  psql -q -c "DROP SCHEMA IF EXISTS xs CASCADE" 2>/dev/null
hints:
  - "SET search_path = '' needs the two single quotes inside the double-quoted psql string."
  - "grep for a line starting with ERROR, then sed the prefix off and tr the double quotes out."
  - "select exists (select 1 from ...) returns t or f on one line."
checks:
  - name: An unqualified CREATE has nowhere to go
    run: cd /home/learner/lab/databases/empty && test -s create.txt && cat create.txt
    expect: "no schema has been selected to create in"
  - name: And an unqualified name does not resolve
    run: cd /home/learner/lab/databases/empty && test -s select.txt && cat select.txt
    expect: "relation note does not exist"
  - name: The same table is there when the schema is written out
    run: cd /home/learner/lab/databases/empty && test -s qualified.txt && cat qualified.txt
    expect: "1"
  - name: The system catalog is still on the path
    run: cd /home/learner/lab/databases/empty && test -s catalog.txt && cat catalog.txt
    expect: "t"
solution: |
  cd /home/learner/lab/databases/empty
  psql -q -c "CREATE SCHEMA xs" -c "CREATE TABLE xs.note (id int)" -c "INSERT INTO xs.note VALUES (1)"
  psql -c "SET search_path = ''; CREATE TABLE z (x int)" 2>&1 | grep '^ERROR' | sed -e 's/^ERROR:  //' > create.txt
  psql -c "SET search_path = ''; select count(*) from note" 2>&1 | grep '^ERROR' | sed -e 's/^ERROR:  //' | tr -d '"' > select.txt
  psql -q -tAc "SET search_path = ''; select count(*) from xs.note" > qualified.txt
  psql -q -tAc "SET search_path = ''; select exists (select 1 from pg_language where lanname = 'plpgsql')" > catalog.txt
  psql -q -c "DROP SCHEMA xs CASCADE"
  cat create.txt select.txt qualified.txt catalog.txt
```
```task
id: xs-levels
title: "Four levels and the one in force"
goal: |
  Work in `/home/learner/lab/databases/levels`. Nothing is attached to the `learner` database or the
  `learner` role to start with.

  Attach a path to the database with `ALTER DATABASE`, then read what a new session gets. Attach a
  different one to the role with `ALTER ROLE`, then read it again - and read the `pg_settings`
  column that names which level the value came from. Then take both off again and show the catalog
  table that stores them is empty.

  Use `dbonly, public` for the database and `roleonly, public` for the role, and write the lists
  unquoted so the parser splits them into two elements each.

  Write four files:

  1. `db.txt`: one line, the path a new session gets with only the database level set.
  2. `role.txt`: one line, the path a new session gets once the role level is set too.
  3. `source.txt`: one line, the source column for search_path at that point.
  4. `gone.txt`: one line, the number of rows left in the catalog that stores these after both are
     reset.
folder: /home/learner/lab/databases/levels
setup: |
  mkdir -p /home/learner/lab/databases/levels
  rm -f /home/learner/lab/databases/levels/*.txt
  psql -q -c "ALTER ROLE learner RESET search_path" 2>/dev/null
  psql -q -c "ALTER DATABASE learner RESET search_path" 2>/dev/null
hints:
  - "Every psql invocation is a new session, so show search_path after an ALTER reads the new default."
  - "pg_settings has a source column; the level names are default, database, user and database user."
  - "pg_db_role_setting is the table that stores these, and RESET deletes the row rather than emptying it."
checks:
  - name: The database level supplies the path
    run: cd /home/learner/lab/databases/levels && test -s db.txt && cat db.txt
    expect: "dbonly, public"
  - name: The role level overrides it
    run: cd /home/learner/lab/databases/levels && test -s role.txt && cat role.txt
    expect: "roleonly, public"
  - name: And the server names that level
    run: cd /home/learner/lab/databases/levels && test -s source.txt && cat source.txt
    expect: "user"
  - name: Resetting both leaves nothing stored
    run: cd /home/learner/lab/databases/levels && test -s gone.txt && cat gone.txt
    expect: "0"
solution: |
  cd /home/learner/lab/databases/levels
  psql -q -c "ALTER DATABASE learner SET search_path = dbonly, public"
  psql -q -tAc "show search_path" > db.txt
  psql -q -c "ALTER ROLE learner SET search_path = roleonly, public"
  psql -q -tAc "show search_path" > role.txt
  psql -q -tAc "select source from pg_settings where name = 'search_path'" > source.txt
  psql -q -c "ALTER ROLE learner RESET search_path"
  psql -q -c "ALTER DATABASE learner RESET search_path"
  psql -q -tAc "select count(*) from pg_db_role_setting" > gone.txt
  cat db.txt role.txt source.txt gone.txt
```
