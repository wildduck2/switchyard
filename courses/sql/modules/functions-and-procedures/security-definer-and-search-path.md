---
id: security-definer-and-search-path
title: "SECURITY DEFINER and search_path"
summary: "A function that runs as its author is the only way to lend out a privilege. It is also the only place where a name you did not write decides what your code reads."
minutes: 48
objectives:
  - "Create a SECURITY DEFINER function and read its kind out of the catalogue."
  - "Show that an unqualified name in the body resolves against the caller's search_path, for functions as well as tables."
  - "Pin a function's own search_path with a SET clause and prove the pin held."
  - "Lock a definer function down by revoking the default EXECUTE grant from PUBLIC."
  - "Say what a definer function does to row level security, and what FORCE ROW LEVEL SECURITY does about it."
---

Every function in the previous five lessons ran with the privileges of whoever
called it. That is the default and it is almost always what you want: the
function is a shorthand for a query the caller could have typed, so it should
be able to read exactly what the caller could have read.

This lesson is about the one clause that changes that. A `SECURITY DEFINER`
function runs with the privileges of the role that owns it, whoever calls it.
That is the only mechanism in the language for lending out one carefully
chosen piece of access without handing over the privilege it rests on: the
table stays unreadable and the function that reads it becomes callable.

It is also the one place where the resolution of a plain name stops being a
convenience and becomes the whole security question. A procedural body that
says `s_t1` does not mean a particular table; it means whatever `s_t1`
resolves to on the `search_path` in force when the body runs, and that path
belongs to the caller. The second half of the lesson is that sentence
measured from four directions, and the one clause that fixes it.

The lab is the course database with a small table, a second schema holding a
table and a function of the same names, and two roles that own nothing. Every
function body is in a file under the home directory so it can be read before
it is created, and the course MySQL and a SQLite file stand in for the two
comparisons.

## What the server already has

Start with the two numbers that say how the server itself uses this feature.

```console runnable
$ psql -tA -F '|' -c "select count(*) filter (where prosecdef) as definer, count(*) filter (where not prosecdef) as invoker from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('pg_catalog', 'information_schema')"
0|3413
```

Not one of the three thousand four hundred and thirteen functions in
`pg_catalog` and `information_schema` is a definer function. The column is
`prosecdef` in `pg_proc`, a plain boolean, and for every function the server
ships it is false.

```console runnable
$ psql -tAc "select count(*) as functions_with_a_set_clause from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('pg_catalog', 'information_schema') and p.proconfig is not null"
0
```

And none of them carries a `SET` clause either, which is the other half of
what this lesson is about. Both numbers being zero is worth pausing on: the
server has no use for either clause, because the server's own functions are
written in C and enforce their privileges in the C code. Everything in this
lesson is a feature for application code, which means every definer function
you will ever meet was written by somebody in your position, and the mistakes
in this lesson are mistakes that are in production somewhere right now.

One more reading before any function exists, because it decides how much the
rest of the lesson matters.

```console runnable
$ psql -tA -F '|' -c "select nspname, nspowner::regrole::text as owner, nspacl::text as acl from pg_namespace where nspname = 'public'"
public|pg_database_owner|{pg_database_owner=UC/pg_database_owner,=U/pg_database_owner}
```

The `public` schema is owned by the role `pg_database_owner` and its access
control list has two entries. The first gives that owner `U` and `C`, usage
and create. The second has an empty grantee, which is how the server writes
`PUBLIC`, and gives only `U`. So everybody may use the schema and nobody but
the owner may create in it.

```console runnable
$ psql -tA -F '|' -c "select has_schema_privilege('s_r1', 'public', 'CREATE')::text as may_create, has_schema_privilege('s_r1', 'public', 'USAGE')::text as may_use"
false|true
```

Confirmed for one of the lab roles by name: it may use `public` and it may not
create there. That is the default since PostgreSQL 15 and it is the reason the
shadowing this lesson demonstrates needs a schema somebody deliberately made
writable. On an older cluster, or on one where somebody granted create on
the `public` schema to everybody to make a tutorial work, any role at all can
put a table in front of yours, and the readings in the middle of this lesson
stop being a thought experiment.

## Writing one

The lab directory holds every body as a file.

```console runnable
$ cd /home/learner/lab/sd
```

```console runnable
$ cat b1.sql
create function s_def() returns bigint
  language sql
  security definer
as 'select count(*) from s_t1';

create function s_inv() returns bigint
  language sql
as 'select count(*) from s_t1';
```

Two functions with the same body and the same language, differing by one
clause. The `security definer` line is the whole difference.

```console runnable
$ psql -tA -F '|' -c "select p.proname, p.prosecdef, p.proowner::regrole::text as owner, l.lanname from pg_proc p join pg_language l on l.oid = p.prolang where p.proname in ('s_def', 's_inv') order by 1"
s_def|t|learner|sql
s_inv|f|learner|sql
```

The catalogue row says `t` for the definer one and `f` for the other, both are
owned by `learner`, and both are written in `sql`. Note what the owner column
means now: for `s_inv` it is bookkeeping, telling you who may alter and drop
the function. For `s_def` it is the identity the body will run as.

```console runnable
$ psql -tA -F '|' -c "select routine_name, security_type from information_schema.routines where routine_schema = 'public' and routine_name in ('s_def', 's_inv') order by 1"
s_def|DEFINER
s_inv|INVOKER
```

The same fact through the standard view, which spells the boolean out as
`DEFINER` and `INVOKER`. That is the wording the SQL standard uses and the
wording MySQL uses, so it is the vocabulary to think in; `prosecdef` is just
how Postgres stores it.

```console runnable
$ psql -c "select pg_get_functiondef('s_def'::regproc)"
                pg_get_functiondef                
--------------------------------------------------
 CREATE OR REPLACE FUNCTION public.s_def()       +
  RETURNS bigint                                 +
  LANGUAGE sql                                   +
  SECURITY DEFINER                               +
 AS $function$select count(*) from s_t1$function$+
 
(1 row)
```

Printed back, the clause appears on its own line between the language and the
body. Nothing else about the function changed.

```console runnable
$ psql -x -c "\df+ s_def"
List of functions
-[ RECORD 1 ]-------+------------------
Schema              | public
Name                | s_def
Result data type    | bigint
Argument data types | 
Type                | func
Volatility          | volatile
Parallel            | unsafe
Owner               | learner
Security            | definer
Leakproof?          | no
Access privileges   | learner=X/learner+
                    | s_r1=X/learner
Language            | sql
Internal name       | 
Description         | 
```

The client's own listing, read as a record rather than a row because it is
fifteen columns wide, which is a use of the expanded display the module on
[[psql-in-depth]] covers. The `Security` field says `definer`. Two other fields on
this listing matter later: `Leakproof?` says no, which has its own section at
the end, and `Access privileges` already has two entries because the lab
granted one. A function with no entries there is the interesting case and it
comes next.

## What it is for

The table is readable by its owner and by nobody else.

```console runnable
$ psql -tAc "select count(*) as rows_the_owner_sees from s_t1"
3
```

Three rows, read by `learner`, who owns it.

```console runnable
$ psql -tA -F '|' -c "select proname, proacl::text from pg_proc where proname in ('s_def', 's_inv') order by 1"
s_def|{learner=X/learner,s_r1=X/learner}
s_inv|{learner=X/learner,s_r1=X/learner}
```

Both functions are executable by `learner` and by `s_r1`. The letter is `X`,
which is the privilege abbreviation for execute, and the part after the slash
is the role that granted it.

Now call each one as the other role. `set role` changes the privileges of the
session without opening a new connection, which is the cheapest way to see a
grant from the other side; the module on [[roles-and-security]] is where that
statement and the grants it reveals are taken apart.

```console runnable
$ psql -q -tA -c "set role s_r1" -c "select s_def() as through_the_definer"
3
```

Three. The role that cannot read the table got the count out of it, because
the function ran as `learner`.

```console runnable
$ psql -c "set role s_r1" -c "select s_inv() as through_the_invoker"
SET
ERROR:  permission denied for table s_t1
CONTEXT:  SQL function "s_inv" statement 1
```

The same body, the same grant, and a refusal. The error names the table rather
than the function, and the `CONTEXT` line tells you where the refused
statement was: inside the SQL function `s_inv`. That context line is the only
clue that the failure happened inside a function at all.

```console runnable
$ psql -c "set role s_r1" -c "select count(*) from s_t1"
SET
ERROR:  permission denied for table s_t1
```

And the same refusal with no context, because this time the statement was the
caller's own. Three readings, one feature: the definer function is the only
one of the three that worked, and the privilege it used was its owner's.

## Who the body thinks it is

If the body runs as somebody else, it is worth asking what the body can see
about who that is.

```console runnable
$ cat b2.sql
create function s_who() returns text
  language sql
  security definer
as 'select current_user || '' / '' || session_user || '' / '' || current_role';

create function s_who2() returns text
  language sql
as 'select current_user || '' / '' || session_user || '' / '' || current_role';
```

```console runnable
$ psql -q -tA -F '|' -c "set role s_r1" -c "select s_who() as definer, s_who2() as invoker"
learner / learner / learner|s_r1 / learner / s_r1
```

Called by `s_r1`, the definer function reports `learner` three times and the
invoker function reports `s_r1`, `learner`, `s_r1`. So `current_user` is the
role whose privileges are being used and it changed; `session_user` is the
role that connected and it did not; and `current_role` is an exact synonym of
`current_user`, which is worth knowing because the two names invite you to
think they differ.

```console runnable
$ psql -q -tA -F '|' -c "select s_who() as definer, s_who2() as invoker"
learner / learner / learner|learner / learner / learner
```

Called by the owner, all six values are the same, which is the reason this
distinction is easy to miss in development and expensive to miss in
production. `session_user` is the one to log, because it is the only one of the
three that a definer function cannot change.

## Everybody may call it

Here is the fact that turns a definer function from a feature into a hazard,
and it has nothing to do with the clause.

```console runnable
$ psql -c "create function s_fresh() returns int language sql as 'select 1'"
CREATE FUNCTION
```

```console runnable
$ psql -tA -F '|' -c "select proname, (proacl is null)::text as acl_is_null from pg_proc where proname = 's_fresh'"
s_fresh|true
```

A brand new function has a null access control list. Null does not mean no
grants; it means nobody has changed the defaults, and the defaults are in the
catalogue too, where the module on [[the-catalogs]] reads the rest of this
row.

```console runnable
$ psql -tAc "select acldefault('f', 'learner'::regrole)::text as the_default_acl"
{=X/learner,learner=X/learner}
```

The default access control list for a function owned by `learner` has two
entries: the owner may execute it, and so may `PUBLIC`, which is the entry
with the empty grantee. So the answer to who may call a function you just
created is everybody.

```console runnable
$ psql -q -tA -c "set role s_r1" -c "select s_fresh() as no_grant_needed"
1
```

Proved by calling it as a role nobody granted anything to. One.

```console runnable
$ psql -c "revoke execute on function s_fresh() from public"
REVOKE
```

```console runnable
$ psql -tA -F '|' -c "select proname, proacl::text from pg_proc where proname = 's_fresh'"
s_fresh|{learner=X/learner}
```

After revoking from `PUBLIC` the list materialises with one entry: the owner.
This is the pattern to internalise, because the two clauses in this lesson
compose badly by default. A function with `security definer` and no revoke is
a privilege granted to everyone who can connect, and nothing warns you.

```console runnable
$ psql -q -c "set role s_r1" -c "select s_fresh()"
ERROR:  permission denied for function s_fresh
```

```console runnable
$ psql -c "drop function s_fresh()"
DROP FUNCTION
```

The refusal names the function, which is the one error message in this area
that is unambiguous. The habit worth building is that a revoke of execute
from `PUBLIC` belongs in the same script as the `create function` that needs
it, every time.

## What it may not do

Two settings a definer function is forbidden to touch, and one it may.

```console runnable
$ cat b8.sql
create function s_setrole() returns text
  language plpgsql
  security definer
as $$
begin
  set local role s_r1;
  return current_user;
end;
$$;

create function s_sa() returns text
  language plpgsql
  security definer
as $$
begin
  set local session_authorization = 's_r1';
  return current_user;
end;
$$;

create function s_selfset() returns text
  language plpgsql
  security definer
  set search_path = public, pg_temp
as $$
begin
  set local search_path = s_alt, public;
  return current_setting('search_path');
end;
$$;
```

```console runnable
$ psql -c "select s_setrole()"
ERROR:  cannot set parameter "role" within security-definer function
CONTEXT:  SQL statement "set local role s_r1"
PL/pgSQL function s_setrole() line 3 at SQL statement
```

Changing `role` inside a definer function is refused outright, with the
message saying so in as many words and a two line context stack because the
failing thing was a SQL statement inside the body. The reason is that
`set role` is how a session changes its own privileges, and a body already
running with somebody else's privileges must not be able to take a third set.

```console runnable
$ psql -c "select s_sa()"
ERROR:  cannot set parameter "session_authorization" within security-definer function
CONTEXT:  SQL statement "set local session_authorization = 's_r1'"
PL/pgSQL function s_sa() line 3 at SQL statement
```

The same refusal for `session_authorization`, which is the stronger of the
two statements because it changes `session_user` as well. Both are blocked,
and both are blocked only inside a definer function; the same body with the
clause removed would run them.

```console runnable
$ psql -tA -c "select s_selfset() as inside_the_body" -c "select current_setting('search_path') as after_it_returned"
s_alt, public
"$user", public
```

The path, on the other hand, the body may change freely. A
`set local search_path` inside the body won, the function returned the value
it set, and
the session's own path afterwards is untouched, because `local` scopes the
change to the transaction and the function's own `SET` clause is restored on
return in any case. That matters for the sections below: pinning a path on the
function is a default for the body, not a cage around it.

## The name in the body is not the name you wrote

Now the second half of the lesson. This body does not qualify its table.

```console runnable
$ cat b3.sql
create function s_pl() returns bigint
  language plpgsql
  security definer
as $$
declare
  n bigint;
begin
  select count(*) into n from s_t1;
  return n;
end;
$$;
```

```console runnable
$ psql -tAc "select s_pl() as on_the_default_path"
3
```

Three, which is right.

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows_in_public from public.s_t1" -c "select count(*) as rows_in_s_alt from s_alt.s_t1"
3
1
```

There are two tables called `s_t1` in this database. The one in `public` has
three rows and the one in `s_alt` has one. Nothing about the function says
which it meant.

```console runnable
$ psql -q -tAc "show search_path"
"$user", public
```

The session's path is the default, which is a schema named after the connected
user, which does not exist here and is silently skipped, followed by `public`.
So `s_t1` found the three row table.

```console runnable
$ psql -q -tA -c "set search_path = s_alt, public" -c "select s_pl() as with_s_alt_first"
1
```

One. The same function, the same owner, the same privileges, a different
answer, because the caller changed the path before calling it. Read that again
with the previous section in mind: the body is running with the author's
privileges and reading a table the caller chose. The author wrote a count
over `s_t1` and the server ran a count over `s_alt.s_t1`.

This is the entire reason the `SET` clause exists, and in a function that is
not a definer function it is a correctness bug. In one that is, it is the
mechanism by which a definer function does work on an object its author never
intended to touch, with its author's privileges, and the author's code is not
wrong in any way a reviewer would notice.

## It is not only tables

The obvious reading of the previous section is that you should qualify your
table names. That is necessary and it is not sufficient, because the path
resolves more than tables.

```console runnable
$ cat b6.sql
create function s_help() returns text
  language sql
as 'select ''the public one''::text';

create function s_alt.s_help() returns text
  language sql
as 'select ''the other one''::text';

create function s_callfn() returns text
  language plpgsql
  security definer
as $$
begin
  return s_help();
end;
$$;

create function s_callpin() returns text
  language plpgsql
  security definer
  set search_path = public, pg_temp
as $$
begin
  return s_help();
end;
$$;
```

Two functions called `s_help`, one in each schema, and two bodies that call it
by its bare name.

```console runnable
$ psql -tAc "select s_callfn() as on_the_default_path"
the public one
```

On the default path, the public one.

```console runnable
$ psql -q -tA -c "set search_path = s_alt, public" -c "select s_callfn() as with_s_alt_first"
the other one
```

With `s_alt` first, the other one. The function the body called was chosen by
the caller. Everything the path resolves is in scope here: tables, views,
functions, operators, types and casts. A body that qualifies every table and
calls `lower()` unqualified is still choosing its `lower()` at run time.

```console runnable
$ psql -q -tA -c "set search_path = s_alt, public" -c "select s_callpin() as with_a_pinned_path"
the public one
```

And with a pinned path, the public one again, whatever the caller set. One
clause, which the rest of the lesson is about, fixes the table case and the
function case and every other case at once, which is why it is the fix rather
than qualification.

## Where pg_catalog sits

Before pinning anything, it is worth knowing exactly how the path is
assembled, because two schemas are on it that you never put there.

```console runnable
$ psql -tAc "select abs(-5) as plainly"
5
```

The built in absolute value function, five.

```console runnable
$ psql -q -tA -c "set search_path = s_alt, public" -c "select abs(-5) as s_alt_first"
5
```

With `s_alt` first, still five, although `s_alt` contains a function called
`abs` taking an integer and returning nine hundred and ninety nine.

```console runnable
$ psql -q -tA -c "set search_path = s_alt, pg_catalog, public" -c "select abs(-5) as pg_catalog_named_second"
999
```

Name `pg_catalog` explicitly in the middle of the path and the answer is nine
hundred and ninety nine. So the rule is not that `pg_catalog` wins; the rule
is where it sits.

```console runnable
$ psql -q -tA -c "set search_path = pg_catalog, s_alt, public" -c "select abs(-5) as pg_catalog_named_first"
5
```

Name it first and the built in wins again. The rule is this: if `pg_catalog`
does not appear in the path, the server searches it first; if it does appear,
it is searched in the position you gave it. The practical consequence is that
you cannot shadow a built in by accident, and you can shadow one on purpose by
writing a path that puts a schema ahead of `pg_catalog`.

```console runnable
$ psql -tAc "select current_schemas(true)::text as the_effective_path"
{pg_catalog,public}
```

`current_schemas(true)` is the function that shows the assembled path, with
the implicit entries included. The default path of two entries becomes two
entries here, because the user named schema does not exist and is dropped, and
`pg_catalog` is prepended.

```console runnable
$ psql -q -tA -c "set search_path = s_alt, public" -c "show search_path" -c "select current_schemas(true)::text as the_effective_path"
s_alt, public
{pg_catalog,s_alt,public}
```

With the path set to two schemas, `show search_path` reports what you set and
`current_schemas(true)` reports what the server will use. These are two
different things and only the second one decides anything. When you are
reasoning about what a body will read, read the second.

## The temporary schema

The other schema you never put on the path is the one holding temporary
tables, and it behaves differently from `pg_catalog` in exactly the way that
matters.

```console runnable
$ cat b7.sql
create function s_sch1() returns text language sql security definer
  as 'select regexp_replace(current_schemas(true)::text, ''pg_temp_[0-9]+'', ''pg_temp'')';
create function s_sch2() returns text language sql security definer set search_path = public
  as 'select regexp_replace(current_schemas(true)::text, ''pg_temp_[0-9]+'', ''pg_temp'')';
create function s_sch3() returns text language sql security definer set search_path = public, pg_temp
  as 'select regexp_replace(current_schemas(true)::text, ''pg_temp_[0-9]+'', ''pg_temp'')';
create function s_c1() returns bigint language sql security definer
  as 'select count(*) from s_t1';
create function s_c2() returns bigint language sql security definer set search_path = public
  as 'select count(*) from s_t1';
create function s_c3() returns bigint language sql security definer set search_path = public, pg_temp
  as 'select count(*) from s_t1';
```

Six functions, three that report the assembled path and three that count the
table, in three variants: no `SET` clause at all, one naming only `public`,
and one naming `public` and `pg_temp`.

```console runnable
$ psql -q -tA -F '|' -c "create temp table s_z (id int)" -c "select s_sch1() as unpinned, s_sch2() as named_public, s_sch3() as pg_temp_last"
{pg_temp,pg_catalog,public}|{pg_temp,pg_catalog,public}|{pg_catalog,public,pg_temp}
```

Read the three carefully. With no clause the assembled path is the temporary
schema, then `pg_catalog`, then `public`. With a clause naming `public` the
assembled path is still the temporary schema, then `pg_catalog`, then
`public`. Only the third one, which names `pg_temp` explicitly and last, moves
it to the end.

So `pg_temp` follows the same rule as `pg_catalog`, with one difference that
reverses its consequence: when it is not named it is searched first, ahead of
everything including `pg_catalog`. A `SET` clause that names `public` and
stops has not pinned the path. It has pinned the tail of the path and left
the front of it to the caller.

```console runnable
$ psql -q -tA -F '|' -c "create temp table s_t1 (id int)" -c "insert into s_t1 values (9)" -c "select s_c1() as unpinned, s_c2() as named_public, s_c3() as pg_temp_last"
1|1|3
```

The counts say the same thing in the form you will meet it. A temporary table
called `s_t1` with one row in it, created by the caller, and the function
with no clause reads it, and the function that names only `public` reads it,
and only the function that names `pg_temp` last reads the real table. A
temporary table is something every role may create, in every database, with
no grant of any kind, so this is the one shadowing route that no amount of
careful schema permissions closes.

That is why the recommended `SET` clause in the documentation names `pg_temp`.
It is not there to make temporary tables available to the body. It is there to
demote them.

## The fix

```console runnable
$ cat b4.sql
create function s_safe() returns bigint
  language plpgsql
  security definer
  set search_path = pg_catalog, pg_temp
as $$
declare
  n bigint;
begin
  select count(*) into n from public.s_t1;
  return n;
end;
$$;

create function s_pin() returns bigint
  language plpgsql
  security definer
  set search_path = public, pg_temp
as $$
declare
  n bigint;
begin
  select count(*) into n from s_t1;
  return n;
end;
$$;
```

Two bodies, two spellings of the same defence. The first names
`pg_catalog, pg_temp` as its path and qualifies every name in the body. The
second names `public, pg_temp` and leaves the body unqualified.

```console runnable
$ psql -tA -F '|' -c "select proname, proconfig from pg_proc where proname in ('s_pin', 's_safe') order by 1"
s_pin|{"search_path=public, pg_temp"}
s_safe|{"search_path=pg_catalog, pg_temp"}
```

The clause is stored in `proconfig`, which is the same column that holds any
other per function setting, as an array of strings of the form the
configuration file uses.

```console runnable
$ psql -q -tA -F '|' -c "set search_path = s_alt, public" -c "select s_safe() as qualified, s_pin() as pinned_path"
3|3
```

With `s_alt` first on the caller's path, both answer three.

```console runnable
$ psql -q -tA -F '|' -c "create temp table s_t1 (id int)" -c "insert into s_t1 values (9)" -c "select s_safe() as qualified, s_pin() as pinned_path"
3|3
```

With a temporary table in the way, both answer three. The two spellings are
equally correct and the choice between them is a style question with one
practical difference: the first cannot be broken by anybody creating anything
anywhere, because every name in it is absolute, while the second is as safe as
the `public` schema's create privilege, which this lesson began by measuring.

If you want one rule to carry away, it is the first form: a path of
`pg_catalog, pg_temp` on the function, and schema qualified names in the body.
It is wordier and it is the version that is still right when somebody grants
create on `public` to make a tutorial work.

```console runnable
$ psql -c "select pg_get_functiondef('s_safe'::regproc)"
             pg_get_functiondef              
---------------------------------------------
 CREATE OR REPLACE FUNCTION public.s_safe() +
  RETURNS bigint                            +
  LANGUAGE plpgsql                          +
  SECURITY DEFINER                          +
  SET search_path TO 'pg_catalog', 'pg_temp'+
 AS $function$                              +
 declare                                    +
   n bigint;                                +
 begin                                      +
   select count(*) into n from public.s_t1; +
   return n;                                +
 end;                                       +
 $function$                                 +
 
(1 row)
```

Printed back, the clause appears as `SET search_path TO` with each element
quoted separately. That is the form to look for when reading somebody else's
dump: a definer function with no `SET search_path` line in its definition has
no pin, and that absence is the thing to notice.

## The empty path

There is a third spelling, and it is the strictest.

```console runnable
$ cat b5.sql
create function s_none() returns bigint
  language plpgsql
  security definer
  set search_path = ''
as $$
declare
  n bigint;
begin
  select count(*) into n from s_t1;
  return n;
end;
$$;

create function s_none2() returns bigint
  language plpgsql
  security definer
  set search_path = ''
as $$
declare
  n bigint;
begin
  select count(*) into n from public.s_t1;
  return n;
end;
$$;
```

Both bodies have an empty path. One qualifies its table and one does not.

```console runnable
$ psql -c "select s_none()"
ERROR:  relation "s_t1" does not exist
LINE 1: select count(*)        from s_t1
                                    ^
QUERY:  select count(*)        from s_t1
CONTEXT:  PL/pgSQL function public.s_none() line 5 at SQL statement
```

The unqualified one cannot find the table at all. The error is the ordinary
missing relation error, with the `LINE` and the caret showing the statement
as the language rewrote it, and a `CONTEXT` line naming the function and the
line number. Note that the statement in the error has lost its `into n` and
gained the spaces where it was, which is how the procedural language reports
the query it actually sent.

```console runnable
$ psql -tAc "select s_none2() as qualified_on_an_empty_path"
3
```

The qualified one works. Three.

```console runnable
$ psql -tA -F '|' -c "select proname, proconfig from pg_proc where proname in ('s_none', 's_none2') order by 1"
s_none|{"search_path=\"\""}
s_none2|{"search_path=\"\""}
```

Both record the same thing: `search_path` set to the empty string, which the
array renders with escaped quotes. An empty path is not a smaller path; it is
no path, so `pg_catalog` is not searched either, and a body on an empty path
must qualify its calls to built in functions as well as its tables. That is
rarely worth the noise, which is why `pg_catalog, pg_temp` is the usual
recommendation rather than `''`. Where the empty path earns its keep is a
body generating dynamic SQL, because then every name in the statement is
something the body wrote on purpose.

## Two bodies that do not need it

Two forms of function resolve their names once, at creation, and are therefore
immune to all of this.

```console runnable
$ cat b15.sql
create function s_atomic() returns bigint
  language sql
  security definer
begin atomic
  select count(*) from s_t1;
end;
```

A standard body, between `begin atomic` and `end`, as the module's first
lesson measured it.

```console runnable
$ psql -q -tA -c "set search_path = s_alt, public" -c "select s_atomic() as a_parsed_body"
3
```

Three, with `s_alt` first on the caller's path, and no `SET` clause anywhere
on the function.

```console runnable
$ psql -c "select pg_get_functiondef('s_atomic'::regproc)"
              pg_get_functiondef              
----------------------------------------------
 CREATE OR REPLACE FUNCTION public.s_atomic()+
  RETURNS bigint                             +
  LANGUAGE sql                               +
  SECURITY DEFINER                           +
 BEGIN ATOMIC                                +
  SELECT count(*) AS count                   +
     FROM s_t1;                              +
 END                                         +
 
(1 row)
```

The reason is visible in the printed definition: the body comes back parsed
and normalised rather than as the text that was typed, because for this form
the parse tree is the storage. The name `s_t1` was resolved to a particular
table at creation time and recorded as a dependency, and nothing a caller does
to a path can change which table that is. Among the several arguments for the
standard body form over the string form, this is the strongest one.

A view does the same thing, and a view is the other way to lend out a read,
which is where the module on [[views]] starts from.

```console runnable
$ psql -tA -F '|' -c "select relname, reloptions from pg_class where relname in ('s_v1', 's_v2') order by 1"
s_v1|
s_v2|{security_invoker=true}
```

Two views over the same table. The second carries the `security_invoker`
option, which has existed since PostgreSQL 15 and is off by default.

```console runnable
$ psql -q -tAc "set role s_r1" -c "select n as through_the_plain_view from s_v1"
3
```

A plain view, read by a role with no privilege on the base table, returns the
count. A view's base tables are checked against the view's owner, which makes
a plain view a definer function with a different syntax, and makes it the
oldest way of lending out a read in the language.

```console runnable
$ psql -q -tAc "set role s_r1" -c "select n from s_v2"
ERROR:  permission denied for table s_t1
```

The same read through the view with `security_invoker` on, refused, because
that option makes the base tables be checked against whoever is selecting.
Setting it is how you write a view that filters rather than one that grants.

```console runnable
$ psql -q -tA -c "set search_path = s_alt, public" -c "select n as the_view_on_a_changed_path from public.s_v2"
3
```

And the view, like the standard body, is immune to the path: three, with
`s_alt` first.

```console runnable
$ psql -tAc "select pg_get_viewdef('s_v2'::regclass, true)"
 SELECT count(*) AS n
   FROM s_t1;
```

The stored definition prints the table unqualified, which is misleading and
worth being clear about. A view's references are stored as object identifiers,
not as text; the unqualified spelling in the printout is the server
reconstructing the definition for display against the current path. The view
is not resolving anything at query time.

## The SET clause in general

`SET` is not a security clause. It sets any configuration parameter for the
duration of the call, and `search_path` is one parameter among the hundreds
the module on [[configuration]] goes through.

```console runnable
$ cat b9.sql
create function s_tz() returns text
  language sql
  security definer
  set timezone = 'UTC'
  set statement_timeout = '3s'
as 'select current_setting(''TimeZone'') || '' / '' || current_setting(''statement_timeout'')';

create function s_fail() returns int
  language plpgsql
  security definer
  set timezone = 'UTC'
as $$
begin
  raise exception 'the body gave up';
end;
$$;
```

```console runnable
$ psql -tA -F '|' -c "select proname, proconfig from pg_proc where proname in ('s_fail', 's_tz') order by 1"
s_fail|{TimeZone=UTC}
s_tz|{TimeZone=UTC,statement_timeout=3s}
```

One function sets two parameters and the other sets one. The array holds them
in the order given, with the names spelled as the server spells them.

```console runnable
$ psql -q -tA -c "show timezone" -c "select s_tz() as inside_the_body" -c "show timezone"
Etc/UTC
UTC / 3s
Etc/UTC
```

The session is on one time zone, the body sees the one its clause named along
with its own statement timeout, and the session is back to its own value after
the call returns. Nothing in the body restored it; the restore is part of
returning.

```console runnable
$ psql -q -tA -c "show timezone" -c "select s_fail()" -c "show timezone"
Etc/UTC
ERROR:  the body gave up
CONTEXT:  PL/pgSQL function s_fail() line 3 at RAISE
Etc/UTC
```

And the restore happens on the way out of a failure too. The error propagated
to the client and the session's time zone is the session's own. That is worth
knowing because the alternative design, a body that runs `set` as its first
statement, does not have this property: a body that fails after setting
something leaves it set for the rest of the transaction.

```console runnable
$ psql -c "set search_path = s_alt, public" -c "alter function s_inv() set search_path from current"
SET
ALTER FUNCTION
```

```console runnable
$ psql -tA -F '|' -c "select proname, proconfig from pg_proc where proname = 's_inv'"
s_inv|{"search_path=s_alt, public"}
```

A `SET` clause can also be written afterwards, and `from current` is the
spelling that captures the session's present value rather than one you type.
Here it recorded the path the session happened to be on, which is a convenient
way to pin a function to the environment it was developed in and a terrible
way to pin one to a path you have thought about.

```console runnable
$ psql -c "alter function s_inv() reset search_path"
ALTER FUNCTION
```

```console runnable
$ psql -tA -F '|' -c "select proname, (proconfig is null)::text as no_set_clause from pg_proc where proname = 's_inv'"
s_inv|true
```

And `reset` removes the clause, returning `proconfig` to null. A function with
no clause is not a function with an empty clause; those are the two different
cases this lesson has now measured separately.

## It can take privileges away too

The clause says the function runs as its owner. Nothing says the owner is
powerful.

```console runnable
$ cat b10.sql
create function s_low() returns bigint
  language sql
  security definer
  set search_path = public, pg_temp
as 'select count(*) from s_t1';

alter function s_low() owner to s_r1;

create function s_innr() returns text
  language sql
  set search_path = public, pg_temp
as 'select current_user::text';

create function s_outer() returns text
  language sql
  security definer
  set search_path = public, pg_temp
as 'select s_innr() || '' / '' || current_user';
```

```console runnable
$ psql -tA -F '|' -c "select proname, prosecdef, proowner::regrole::text as owner from pg_proc where proname in ('s_innr', 's_low', 's_outer') order by 1"
s_innr|f|learner
s_low|t|s_r1
s_outer|t|learner
```

Three functions. `s_low` is a definer function owned by `s_r1`, the role that
owns nothing; the other two are owned by `learner`.

```console runnable
$ psql -c "select s_low()"
ERROR:  permission denied for table s_t1
CONTEXT:  SQL function "s_low" statement 1
```

Called by `learner`, who owns the table and may read it, it is refused,
because the body ran as `s_r1`. This is the mirror image of the whole lesson
so far and it is a real technique: a definer function owned by a deliberately
powerless role is a sandbox, and the usual shape is a body that may read one
table and write one log and nothing else, callable by an application role that
could otherwise read everything.

```console runnable
$ psql -c "grant select on s_t1 to s_r1"
GRANT
```

```console runnable
$ psql -tAc "select s_low() as once_the_owner_may_read"
3
```

```console runnable
$ psql -c "revoke select on s_t1 from s_r1"
REVOKE
```

Grant the owner the read and the same call returns three. The function did not
change; its owner's privileges did. That is the other thing to hold on to
about this clause: it does not freeze a privilege at creation, it names a role,
and the role's privileges are consulted every time.

```console runnable
$ psql -q -tA -F '|' -c "set role s_r1" -c "select s_outer() as through_the_definer, s_innr() as called_directly"
learner / learner|s_r1
```

And privileges inherit down the call stack. Called by `s_r1`, the definer
function reports `learner` for the inner invoker function and `learner` for
itself, while the same inner function called directly reports `s_r1`. An
invoker function called from a definer function runs as the definer's owner,
because by then that is who the caller is. So a definer function is a boundary
you cross once: everything below it, functions, views, triggers and all, runs
with the owner's privileges unless something below it says otherwise.

## Row level security

There is one kind of privilege check that a definer function does not simply
pass, and it is the one most likely to surprise you.

```console runnable
$ psql -tA -F '|' -c "select rolname, rolsuper, rolbypassrls from pg_roles where rolname in ('learner', 's_r1', 's_r2') order by 1"
learner|t|f
s_r1|f|f
s_r2|f|f
```

Two of the three roles are ordinary. `learner` is a superuser, which matters
for the next reading and is called out here so the numbers can be attributed
correctly.

```console runnable
$ cat b11.sql
create function s_rls() returns bigint
  language sql
  security definer
  set search_path = public, pg_temp
as 'select count(*) from s_t2';

create function s_rls2() returns bigint
  language sql
  set search_path = public, pg_temp
as 'select count(*) from s_t2';
```

```console runnable
$ psql -tA -F '|' -c "select relname, relrowsecurity, relforcerowsecurity from pg_class where relname in ('s_t2', 's_t4') order by 1"
s_t2|t|f
s_t4|t|f
```

Two tables with row level security enabled and not forced. Each has a policy
allowing a role to see the rows whose `owner` column matches it, and each has
one row for each of two roles.

```console runnable
$ psql -q -tA -F '|' -c "set role s_r1" -c "select s_rls() as definer, s_rls2() as invoker, count(*) as read_directly from s_t2"
2|1|1
```

Read as `s_r1`: the definer function sees two rows, the invoker function sees
one, and a direct read sees one. The policy is written against `current_user`,
and inside the definer function `current_user` is `learner`, so the policy
let everything through. A definer function does not bypass row level security;
it is evaluated against a different user, which usually amounts to the same
thing.

```console runnable
$ psql -q -tA -F '|' -c "select s_rls() as definer, s_rls2() as invoker, count(*) as read_directly from s_t2"
2|2|2
```

Read as the owner, all three say two, and here the reason is different again:
`learner` is a superuser, and a superuser is not subject to policies at all.
Two different mechanisms producing the same number is exactly how this subject
gets misdiagnosed, which is why the role listing came first.

```console runnable
$ cat b12.sql
create function s_r4() returns bigint
  language sql
  security definer
  set search_path = public, pg_temp
as 'select count(*) from s_t4';

alter function s_r4() owner to s_r2;
```

```console runnable
$ psql -q -tA -F '|' -c "set role s_r1" -c "select s_r4() as definer, count(*) as read_directly from s_t4"
2|1
```

So here is the same experiment with a function owned by a role that is neither
a superuser nor powerful. Read as `s_r1`: the definer function sees two rows
and a direct read sees one. The owner is subject to policies in principle and
got two rows anyway, because a table's owner is exempt from its own policies
by default.

```console runnable
$ psql -c "alter table s_t4 force row level security"
ALTER TABLE
```

```console runnable
$ psql -q -tA -F '|' -c "set role s_r1" -c "select s_r4() as definer, count(*) as read_directly from s_t4"
1|1
```

With the table forced, the definer function sees one row, which is the one row
its owner's own policy allows. `FORCE ROW LEVEL SECURITY` is the clause that
makes a table's owner subject to the table's policies, and it is therefore the
clause that makes a definer function respect them.

```console runnable
$ psql -tA -F '|' -c "select relname, relrowsecurity, relforcerowsecurity from pg_class where relname = 's_t4'"
s_t4|t|t
```

The two booleans are separate columns and both are now true. The practical
rule: if a table has policies and anything reads it through a definer
function, the policies are decoration unless the table is forced, and forcing
it changes what the owner's own maintenance scripts can see.

## A name built at run time

A definer function that builds a statement out of one of its own arguments is
the other half of writing one safely, and the language has a function for it.

```console runnable
$ cat b13.sql
create function s_dyn(col text) returns bigint
  language plpgsql
  security definer
  set search_path = public, pg_temp
as $$
declare
  n bigint;
begin
  execute format('select count(%I) from s_t1', col) into n;
  return n;
end;
$$;
```

The body uses `format` with the `%I` conversion, which is the identifier
conversion, and runs the result with `execute`.

```console runnable
$ psql -tA -F '|' -c "select quote_ident('plain') as plain, quote_ident('two words') as spaced, quote_ident('Mixed') as mixed"
plain|"two words"|"Mixed"
```

`quote_ident` is what `%I` calls. A name that needs no quoting comes back
bare; a name with a space comes back in double quotes; a name with a capital
letter comes back in double quotes too, because an unquoted identifier is
folded to lower case and quoting is the only way to preserve the case. Those
three results are the whole contract: whatever text arrives, what comes out is
one identifier and nothing else.

```console runnable
$ psql -tAc "select s_dyn('qty') as a_real_column"
3
```

Three, for a column that exists.

```console runnable
$ psql -c "select s_dyn('no such col')"
ERROR:  column "no such col" does not exist
LINE 1: select count("no such col") from s_t1
                     ^
QUERY:  select count("no such col") from s_t1
CONTEXT:  PL/pgSQL function s_dyn(text) line 5 at EXECUTE
```

And for an argument that is not a column name at all, the ordinary missing
column error. Read the `QUERY` line, because it is the proof: the three words
arrived as one double quoted identifier, so the statement the server parsed
had one column reference in it, a wrong one. There was never a second
statement for it to become. The alternative, building the statement with `||`,
has no such guarantee, and in a definer function the privileges behind that
guarantee are the owner's.

The rule for a definer function with any text argument: `%I` for anything that
names an object, `%L` for anything that is a value, and `execute ... using`
in preference to either when the thing is a value and the statement will be
run more than once.

## The one clause only a superuser may write

The function listing near the start of this lesson had a `Leakproof?` field,
and it is the one attribute in this area that the server refuses to take on
trust.

```console runnable
$ psql -c "grant create, usage on schema s_alt to s_r1"
GRANT
```

```console runnable
$ psql -c "set role s_r1" -c "create function s_alt.s_lp(n int) returns int language sql leakproof as 'select n'"
SET
ERROR:  only superuser can define a leakproof function
```

A role that may create functions in a schema is refused this one clause, and
the message says exactly why. `LEAKPROOF` is a promise that the function
throws no errors and reveals nothing about its arguments, including through
the text of an error, and the planner relies on it to decide whether a
condition may be evaluated before a row level security policy or a view's own
filter. A false promise there defeats the filtering, so the clause is
superuser only.

```console runnable
$ psql -c "create function s_alt.s_lp2(n int) returns int language sql leakproof as 'select n'"
CREATE FUNCTION
```

```console runnable
$ psql -tA -F '|' -c "select proname, proleakproof from pg_proc where proname like 's#_lp%' escape '#' order by 1"
s_lp2|t
```

Written by a superuser it is accepted and recorded in `proleakproof`. The
practical point for ordinary work is the inverse: your functions are not
leakproof, so a condition using one of them will not be pushed below a policy,
which is correct and occasionally slow. The module on [[query-tuning]] is
where that cost shows up in a plan.

## A trigger that runs as its author

A trigger function is a function, so the clause applies, and the effect is one
of the most common legitimate uses of it.

```console runnable
$ cat b14.sql
create function s_trg() returns trigger
  language plpgsql
  security definer
  set search_path = public, pg_temp
as $$
begin
  new.who := current_user;
  return new;
end;
$$;

create trigger s_tr before insert on s_t3
  for each row execute function s_trg();
```

```console runnable
$ psql -q -tA -F '|' -c "set role s_r1" -c "insert into s_t3 values (1)" -c "select id, who from s_t3"
1|learner
```

The role inserted a row naming only the identifier, and the stored row says
`learner`, because the trigger function ran as its owner. That is how an audit
column gets filled in by something the inserting role cannot write: the role
has `insert` on the table and no privilege at all on the log, and the definer
trigger has both. Note that this pattern needs `current_user` to be the value
you want; if you want the role that connected, the trigger must read
`session_user`, which is the one identity a definer function cannot change.
The module on [[triggers]] takes the rest of this apart.

## The same job in MySQL

MySQL has the same two words and reverses the default.

```console runnable
$ mysql learner -NB -e "select current_user() as cu, user() as u"
learner@localhost	learner@localhost
```

The account the lab connects as, reported two ways, which are the same here
and will differ in a moment.

```console runnable
$ cat m1.sql
create table n_t1 (id int primary key, name varchar(20), qty int);
insert into n_t1 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5);

delimiter $$
create function n_def() returns int deterministic reads sql data
begin
  declare c int;
  select count(*) into c from n_t1;
  return c;
end$$

create function n_inv() returns int deterministic reads sql data sql security invoker
begin
  declare c int;
  select count(*) into c from n_t1;
  return c;
end$$
delimiter ;

create view n_v1 as select count(*) as n from n_t1;
create sql security invoker view n_v2 as select count(*) as n from n_t1;
```

Two functions with the same body. The second says `sql security invoker`; the
first says nothing.

```console runnable
$ mysql learner -t -e "select routine_name, routine_type, security_type, definer from information_schema.routines where routine_schema = 'learner' order by 1"
+--------------+--------------+---------------+-------------------+
| ROUTINE_NAME | ROUTINE_TYPE | SECURITY_TYPE | DEFINER           |
+--------------+--------------+---------------+-------------------+
| n_def        | FUNCTION     | DEFINER       | learner@localhost |
| n_inv        | FUNCTION     | INVOKER       | learner@localhost |
+--------------+--------------+---------------+-------------------+
```

The one that said nothing is a `DEFINER` routine. That is the opposite of
Postgres and it is the single most important line in this section: in MySQL,
every routine anybody writes without thinking about it runs with its author's
privileges. The `DEFINER` column names the account, written as a user and a host, because
a MySQL account is a pair, in the way the module on
[[client-authentication]] describes.

```console runnable
$ mysql learner -t -e "select n_def() as the_default, n_inv() as explicit_invoker"
+-------------+------------------+
| the_default | explicit_invoker |
+-------------+------------------+
|           3 |                3 |
+-------------+------------------+
```

Both answer three, because the account that created them is also the account
calling them.

```console runnable
$ mysql learner -e "create definer = 'nosuch'@'localhost' function n_ghost() returns int deterministic reads sql data return (select count(*) from learner.n_t1)"
```

A routine can name a different definer, and that creation printed nothing,
which means it succeeded. The account named does not exist.

```console runnable
$ mysql learner -t -e "select routine_name, definer, security_type from information_schema.routines where routine_name = 'n_ghost'"
+--------------+------------------+---------------+
| ROUTINE_NAME | DEFINER          | SECURITY_TYPE |
+--------------+------------------+---------------+
| n_ghost      | nosuch@localhost | DEFINER       |
+--------------+------------------+---------------+
```

The catalogue records it without complaint.

```console runnable
$ mysql learner -NB -e "select n_ghost()"
ERROR 1449 (HY000) at line 1: The user specified as a definer ('nosuch'@'localhost') does not exist
```

And the call fails, with error one four four nine naming the account. So the
definer of a MySQL routine is resolved at call time, not at creation, which
means a routine can be created referring to an account that will exist later,
and an account can be dropped out from under a routine that worked yesterday.

```console runnable
$ mysql learner -e "drop function n_ghost"
```

Now the comparison that matters most for this lesson, because it is the thing
MySQL does not have.

```console runnable
$ mysql n_other -t -e "select count(*) as rows_in_this_database from n_t1"
+-----------------------+
| rows_in_this_database |
+-----------------------+
|                     0 |
+-----------------------+
```

A second database with a table of the same name and no rows.

```console runnable
$ mysql n_other -t -e "select learner.n_def() as what_the_routine_counted"
+--------------------------+
| what_the_routine_counted |
+--------------------------+
|                        3 |
+--------------------------+
```

Called from that database, with no qualification anywhere in the routine's
body, the routine counted three rows: the rows in its own schema's table.
MySQL resolves an unqualified name in a routine body against the schema the
routine belongs to, which is fixed when the routine is created and cannot be
influenced by the caller. There is no `search_path`, there is no `SET` clause,
and the entire second half of this lesson has no counterpart here. For this
one question MySQL is simply safer, and the price is that a routine cannot be
written once and pointed at two schemas.

```console runnable
$ mysql learner -t -e "select table_name, security_type, definer from information_schema.views where table_schema = 'learner' order by 1"
+------------+---------------+-------------------+
| TABLE_NAME | SECURITY_TYPE | DEFINER           |
+------------+---------------+-------------------+
| n_v1       | DEFINER       | learner@localhost |
| n_v2       | INVOKER       | learner@localhost |
+------------+---------------+-------------------+
```

Views carry the same pair of words with the same default, `DEFINER` unless you
say otherwise, and the same definer account.

## MySQL's own library

The server ships a schema of helper routines and views, and reading how they
are declared is the best available comment on the default.

```console runnable
$ mysql learner -t -e "select security_type, count(*) as n from information_schema.routines where routine_schema = 'sys' group by security_type order by 1"
+---------------+----+
| SECURITY_TYPE | n  |
+---------------+----+
| INVOKER       | 48 |
+---------------+----+
```

Forty eight routines, every one of them `INVOKER`.

```console runnable
$ mysql learner -t -e "select security_type, count(*) as n from information_schema.views where table_schema = 'sys' group by security_type order by 1"
+---------------+-----+
| SECURITY_TYPE | n   |
+---------------+-----+
| INVOKER       | 100 |
+---------------+-----+
```

One hundred views, every one of them `INVOKER`.

```console runnable
$ mysql learner -NB -e "select definer, count(*) as n from information_schema.routines where routine_schema = 'sys' group by definer order by 1"
mysql.sys@localhost	48
```

All forty eight owned by one account that exists for the purpose. So the
vendor, writing the one library of stored routines that ships with the server,
opts out of the default on every single object. Put that beside the first
reading in this lesson, which found that Postgres ships no definer function at
all, and the two projects are saying the same thing in two different ways: a
routine that runs as its author is a deliberate grant of privilege, and
nothing should get one by accident.

## The same job in SQLite

```console runnable
$ sqlite3 sd.db "create function f1() returns int as 'select 1';" 2>&1; echo "exit $?"
Error: in prepare, near "function": syntax error
  create function f1() returns int as 'select 1';
         ^--- error here
exit 1
```

There is no `create function` statement, as the whole module has found, so
there is no routine for either clause to appear on.

```console runnable
$ sqlite3 sd.db "select count(*) as users_sqlite_knows_about from pragma_function_list where name in ('current_user', 'session_user', 'user');"
0
```

And there is no user. None of the three functions that name one exists,
because a SQLite database is a file and the only access control is the
operating system's permissions on that file, which is the comparison the
module on [[other-engines]] returns to. Whoever can open the file can do
everything, so the question this lesson asks does not have a form here.

What does exist is the other half of the problem, from the other side. A
Postgres definer function is dangerous because its author trusts a name that a
caller controls. A SQLite database is dangerous because the program trusts a
schema that whoever sent the file controls, and views, triggers, generated
columns and index expressions in that schema are code.

```console runnable
$ sqlite3 sd.db "pragma trusted_schema;"
0
```

The pragma that governs it, off by default since version 3.31.

```console runnable
$ sqlite3 sd.db "select count(distinct name) as not_innocuous from pragma_function_list where flags & 2097152 = 0;"
26
```

```console runnable
$ sqlite3 sd.db "select distinct name from pragma_function_list where flags & 2097152 = 0 order by 1 limit 8;"
bm25
dtostr
edit
fts3_tokenizer
fts5
highlight
load_extension
lsmode
```

With it off, a function must be marked innocuous to be usable from the schema,
and twenty six of the functions in this build are not: the full text search
internals, the extension loader, and the shell's own file and directory
helpers among them.

```console runnable
$ sqlite3 sd.db "create view v_le as select load_extension('nosuch') as x;" 2>&1; echo "exit $?"
exit 0
```

A view whose body calls one of them is created without a word.

```console runnable
$ sqlite3 sd.db "select * from v_le;" 2>&1; echo "exit $?"
Error: in prepare, unsafe use of load_extension()
exit 1
```

And refused when it is read, with a message naming the function and the status
of one. So the defence is at use rather than at creation, which is the right
place for it, because the file may have been written by a different program
entirely.

```console runnable
$ sqlite3 sd.db "create view v_ok as select count(*) as n from t1; select * from v_ok;"
3
```

An ordinary view over an ordinary function is unaffected. Three.

```console runnable
$ sqlite3 sd.db "attach 'sd2.db' as other; select (select n from v_ok) as the_view, (select count(*) from other.t1) as the_other_file;"
3|1
```

```console runnable
$ sqlite3 sd.db ".schema v_ok"
CREATE VIEW v_ok as select count(*) as n from t1
/* v_ok(n) */;
```

And a SQLite view is bound to the database that holds it, exactly as a
Postgres standard body is. With a second file attached that has its own table
of the same name, the view still counts the rows in its own file. The `.schema`
output shows the unqualified name along with the comment the shell adds giving
the view's column list, and, as in Postgres, that unqualified spelling is a
display artifact rather than a late resolution.

## What to remember

A `SECURITY DEFINER` function runs with its owner's privileges rather than its
caller's. It is the only way in the language to lend out one specific piece of
access without granting the privilege underneath it.

The server ships no definer function of its own, and MySQL declares every one
of the forty eight routines in its own helper schema `INVOKER` although
`DEFINER` is its default. Both projects treat this clause as something you ask
for on purpose.

A new function may be executed by `PUBLIC`, because its access control list is
null and the default includes everybody. A definer function without a
`revoke execute ... from public` beside it is a privilege granted to every
role that can connect.

Inside a definer function `current_user` is the owner and `session_user` is
still the role that connected. Log the second one; it is the only identity a
definer function cannot change.

An unqualified name in a procedural body resolves against the caller's
`search_path` every time the body runs. That is true of tables, and it is
equally true of functions, operators, types and casts, which is why qualifying
your table names is not the fix.

`pg_catalog` is searched first when the path does not name it, so built ins
cannot be shadowed by accident. The temporary schema is searched first on the
same terms, and every role may create a temporary table with no grant at all,
so a `SET` clause that names `public` and stops has pinned nothing.

The fix is a `SET search_path` clause on the function. Prefer
`pg_catalog, pg_temp` with schema qualified names in the body; a path of
`public, pg_temp` with bare names is equally correct and only as safe as the
create privilege on `public`. A clause naming `public` alone is not a fix, and an
empty path is the strictest form at the cost of qualifying built in calls too.

A `SET` clause holds for the call and is restored on the way out, including out
of a failure. `proconfig` is where it is stored, and a definition printed back
with no `SET search_path` line has no pin.

A standard body between `begin atomic` and `end`, and a view, both resolve
their names at creation and record them as dependencies, so neither can be
redirected by a caller's path. That is the strongest practical argument for
the standard body form.

A definer function can also reduce privileges, if its owner has fewer than its
caller. Privileges inherit down from it, so everything a definer function
calls runs as that owner too.

Row level security is checked against `current_user`, so a definer function is
evaluated against its owner, and a table's owner is exempt from its own
policies unless the table is declared `FORCE ROW LEVEL SECURITY`. Without
that clause, policies on a table read through a definer function are
decoration.

Build any identifier that comes from an argument with `format` and `%I`, never
with concatenation. In a definer function the privileges behind that
distinction are the owner's.

MySQL has the same two words, defaults to `DEFINER`, resolves the definer
account at call time rather than at creation, and resolves unqualified names
in a body against the routine's own schema, so it has no counterpart to the
`search_path` problem at all. SQLite has no routines and no users; its version
of this question is whether the schema in a file it was handed may call
functions that are not marked innocuous, and by default it may not.

```quiz
id: sd-q1
question: A role with no privilege on a table calls a SECURITY DEFINER function that counts it, and gets a number. Which identity changed inside the body, and which did not?
options:
  - text: current_user became the function's owner and session_user is still the role that connected
    correct: true
    explain: The clause swaps the role whose privileges are consulted, which is current_user, and current_role is an exact synonym of it. session_user is the role that opened the connection and a definer function cannot change it, which is why it is the one to log. Called by the owner all three agree, which is how this distinction stays invisible in development.
  - text: Both became the owner, because the function runs as if the owner had connected
    why: Only current_user and its synonym change. The readings show the invoker function reporting the caller and the definer function reporting the owner for current_user, while session_user says the connecting role in both.
  - text: session_user became the owner and current_user stayed the caller, because privileges follow the session
    why: That is the wrong way round. Privileges are checked against current_user, so that is the value the clause has to change for the feature to work at all.
  - text: Neither changed, and the call worked because the grant of execute carried the table privilege with it
    why: A grant of execute carries nothing but permission to call. The invoker function in the same lab has the same grant and the same body and is refused on the table.
```

```quiz
id: sd-q2
question: You create a function and grant nothing. Who may call it?
options:
  - text: Everybody who can connect, because the access control list is null and the default for a function includes PUBLIC
    correct: true
    explain: A null list means nobody has changed the defaults, and the default list for a function holds two entries, the owner and the empty grantee that stands for PUBLIC. A role that was granted nothing calls the fresh function and gets an answer. Combined with the definer clause that is a privilege handed to every role in the cluster, so a revoke of execute from PUBLIC belongs in the same script as the create.
  - text: Only the owner, until an explicit grant of execute is made
    why: That is true of tables and not of functions. The readings show a role with no grant calling a brand new function successfully, and the list materialising with one entry only after the revoke.
  - text: Only roles that already hold a privilege on every object the body touches
    why: Nothing cross checks the body against the caller. The access check happens on the function alone, and for an invoker function the body's own object checks then happen as the caller.
  - text: Everybody, but only for invoker functions, since a definer function is restricted to its owner until granted
    why: The clause has no effect on who may call. The fresh function in the readings is an invoker function and the definer one earlier in the lesson needed its grant revoking just the same.
```

```quiz
id: sd-q3
question: Someone reviews your definer function and says the fix for the search_path problem is to qualify every table name. Why is that not enough?
options:
  - text: The path resolves functions, operators, types and casts as well as tables, so a body with fully qualified table names still picks its function calls at run time
    correct: true
    explain: The lab has two functions of the same name in two schemas, and the body that calls it by its bare name returns one answer on the default path and the other when the caller puts the second schema first. A body that qualifies every table and calls lower unqualified is still letting the caller choose its lower. That is why the fix is one clause on the function rather than discipline inside the body.
  - text: Qualification is enough for tables, and tables are the only thing a definer function can be redirected on
    why: The reading contradicts it directly. The same body returned the public function's answer and then the other schema's answer with nothing changed but the caller's path.
  - text: Qualified names are still resolved through the path, because the schema name itself is looked up on it
    why: A qualified name is absolute. The schema is found by name in the catalogue and the path is not consulted at all.
  - text: It is enough, but only if the body is written in plain SQL rather than the procedural language
    why: The language is not what decides. A string body in either language resolves its names when the statement is prepared, which is at call time.
```

```quiz
id: sd-q4
question: Your search_path does not mention pg_catalog. Where is it searched?
options:
  - text: First, ahead of everything you named, which is why a built in cannot be shadowed by accident
    correct: true
    explain: The absolute value function answers five with a schema first on the path that contains its own abs taking an integer. Name pg_catalog explicitly in the middle of the path and the same call answers nine hundred and ninety nine, so the rule is not that the catalogue wins but that it sits where you put it, and at the front when you put it nowhere. current_schemas with its argument true is the function that shows the assembled path, as against show search_path which shows only what you set.
  - text: Last, after everything you named, so a schema of your own can shadow a built in with no special syntax
    why: That is the behaviour the reading rules out. With the other schema first and pg_catalog unnamed the built in still won.
  - text: Not at all, so every call to a built in function must be qualified unless pg_catalog is named
    why: That is what an empty path does. A path that names other schemas and omits pg_catalog still has pg_catalog prepended.
  - text: Wherever the implicit_catalog_position parameter says, which defaults to the front
    why: There is no such parameter. The position is fixed by the rule about whether the name appears in the path at all.
```

```quiz
id: sd-q5
question: Why does the recommended SET clause name pg_temp, when the point of the clause is to keep the caller's schemas out?
options:
  - text: Because the temporary schema is searched first when it is not named, so naming it last is the only way to demote it
    correct: true
    explain: The clause is not making temporary tables available to the body, it is pushing them behind everything else. The assembled path inside a function with no clause begins with the temporary schema, and so does the path inside one whose clause names only public. Only the clause that names pg_temp explicitly, and last, moves it to the end. Since every role may create a temporary table with no grant of any kind, this is the shadowing route that careful schema permissions do not close.
  - text: Because a procedural body cannot create its own temporary tables unless pg_temp is on its path
    why: Creation does not consult the path. A create temp table statement puts the table in the temporary schema whatever the path says.
  - text: Because pg_temp must be present for the server to clean the temporary schema up at disconnect
    why: Cleanup is not related to the path. The schema is dropped when the session ends regardless.
  - text: Because omitting it makes the clause invalid, and the server refuses a path that has no temporary schema in it
    why: A path of pg_catalog alone, and an empty path, are both accepted. The lab creates functions with each.
```

```quiz
id: sd-q6
question: A definer function carries the clause that sets its path to public and nothing else. A caller creates a temporary table of the same name as the one the body reads. What does the body read?
options:
  - text: The temporary table, because naming public pinned the tail of the path and left the front of it to the caller
    correct: true
    explain: The count comes back as one rather than three, the same as the function with no clause at all. This is the most dangerous of the three spellings because it looks like a fix and is recorded in the catalogue like a fix. Either name pg_temp last, or set the path to pg_catalog and pg_temp and qualify every name in the body, which is the form that cannot be broken by anybody creating anything anywhere.
  - text: Its own table in public, because the clause names public and a clause overrides the implicit entries
    why: A clause replaces the value of the parameter, not the rules for assembling it. The implicit entries are added to whatever the parameter holds.
  - text: Neither, because two candidates make the reference ambiguous and the statement is refused
    why: Path resolution is first match wins and never ambiguous. The first schema on the assembled path that holds the name provides the object.
  - text: Its own table, because a temporary table is only visible to statements the session typed and not to a function body
    why: A function body is running in that session and sees its temporary objects. That is exactly what the count of one proves.
```

```quiz
id: sd-q7
question: Which two things resolve their names once, at creation, and therefore cannot be redirected by a caller's path?
options:
  - text: A standard body between begin atomic and end, and a view
    correct: true
    explain: Both store a parse tree rather than text, so the name becomes an object identifier and a recorded dependency at creation. The lab reads the standard body function and the view with the other schema first on the caller's path and both answer three, with no SET clause on either. Note that both print their definitions back with unqualified names, which is the server reconstructing text for display rather than evidence of a late resolution.
  - text: A function marked immutable, and one marked leakproof
    why: Neither mark affects name resolution. Both are promises about what the body computes and reveals, and a volatile string body and an immutable one resolve their names the same way.
  - text: A function with a SET search_path clause, and one owned by a superuser
    why: The clause pins which path is used and the resolution still happens at call time. Ownership has nothing to do with it.
  - text: A trigger function, and a function called from a trigger
    why: A trigger function is an ordinary function with a particular return type, and its string body resolves its names when its statements are prepared like any other.
```

```quiz
id: sd-q8
question: A table has a row level security policy. A definer function owned by a non superuser reads it and returns more rows than the calling role may see. What makes the function respect the policy?
options:
  - text: Declaring the table FORCE ROW LEVEL SECURITY, because a table's owner is exempt from its own policies by default
    correct: true
    explain: A definer function does not bypass policies, it is evaluated against its own current_user, which is the owner, and the owner is exempt until the table is forced. Forcing it drops the function's answer from two rows to one, which is the one row the owner's own policy allows. The separate reading where the owner is a superuser gives the same number for a different reason, since a superuser is not subject to policies at all, and that is how this gets misdiagnosed.
  - text: Nothing, because row level security is checked against session_user and a definer function cannot change that
    why: Policies are written against current_user in the usual case and are evaluated against whatever the policy expression names. The reading shows the function's answer changing, so something clearly does.
  - text: Granting the function's owner the bypassrls attribute, which makes policies apply to it
    why: That attribute does the opposite. It exempts a role from policies rather than subjecting it to them.
  - text: Rewriting the function as an invoker function, which is the only way a policy is ever applied
    why: That changes who the policy is evaluated against rather than whether it applies, and it also gives up the feature. The invoker twin in the lab is refused outright once the table privilege is gone.
```

```quiz
id: sd-q9
question: What are the two biggest differences between this feature in MySQL and in Postgres?
options:
  - text: DEFINER is the MySQL default rather than something you ask for, and an unqualified name in a MySQL routine body binds to the routine's own schema so there is no search_path problem at all
    correct: true
    explain: A routine created with no security clause comes back from the catalogue as DEFINER, which means every routine written without thinking about it runs with its author's privileges. Against that, a routine called from a second database with a table of the same name still counted the rows in its own schema's table, so the caller cannot redirect it. The definer account is also resolved at call time rather than at creation, which the lab proves by naming an account that does not exist and getting error one four four nine only when the routine is called.
  - text: MySQL has no definer concept for routines, and resolves names against the caller's default database
    why: Both halves are the reverse of the readings. The catalogue has a security type column with DEFINER in it, and the cross database call proved the routine's own schema wins.
  - text: MySQL checks the definer account at creation and refuses an account that does not exist, and has a per routine search path clause of its own
    why: The creation naming a missing account succeeded silently and was recorded, and there is no path clause anywhere in MySQL.
  - text: The defaults are the same in both, and the difference is only that MySQL writes the account as a user and a host pair
    why: The defaults are opposite. Postgres gives a new routine invoker semantics and MySQL gives it definer semantics.
```

```task
id: p-sd-kinds
title: "A definer function and what comes with it for free"
folder: /home/learner/lab/sd-kinds
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sd-kinds
  rm -f /home/learner/lab/sd-kinds/kinds.txt /home/learner/lab/sd-kinds/grants.txt /home/learner/lab/sd-kinds/identity.txt /home/learner/lab/sd-kinds/blocked.txt
goal: |
  Create a definer function and an invoker function over the same
  unreadable table, hand both to a role that owns nothing, and find out what
  the clause changed, who could call it before you said so, and the two
  things the body may not do. Write four files.

  1. `kinds.txt` -- a label line and the catalogue kind of both functions,
     then a label line and the same fact read from the standard view as a
     word, then a label line and the number of definer functions in the two
     system schemas, then a label line and the number of functions there
     carrying a set clause.
  2. `grants.txt` -- a label line and whether a brand new function's access
     control list is null, then a label line and the default list for a
     function owned by your role, then a label line and what a role that was
     granted nothing gets when it calls that function, then a label line and
     the list after revoking execute from everybody, then a label line and
     the refusal the same call now gives.
  3. `identity.txt` -- a label line and the current user and session user as
     each function reports them when the role calls it, then a label line and
     the same pair when the owner calls it, then a label line and the count
     each function returns for the role, the second of which is a refusal,
     then a label line and the refusal the role gets reading the table
     itself.
  4. `blocked.txt` -- a label line and the refusal a definer function gets
     trying to set role, then a label line and the refusal it gets trying to
     set session authorization.
hints:
  - 'Revoke every privilege on the table from everybody before you start, or the two functions will both work and the lesson of the task will be invisible.'
  - 'Give both functions a pinned search path and a qualified table name, so that nothing in this task depends on the path.'
  - 'set role changes the privileges of the session without a new connection, and it survives across several uses of the psql command flag in one call.'
  - 'Capture a refusal by piping the output through grep for the error line, so that the file holds one line rather than the whole message.'
solution: |
  cd /home/learner/lab/sd-kinds
  rm -f kinds.txt grants.txt identity.txt blocked.txt
  psql -q -c "drop function if exists w_def(), w_inv(), w_who(), w_who2(), w_fresh(), w_setrole(), w_sa()" 2>/dev/null
  psql -q -c "drop table if exists w_t1 cascade" 2>/dev/null
  psql -q -c "drop owned by w_r1 cascade" 2>/dev/null
  psql -q -c "drop role if exists w_r1" 2>/dev/null
  psql -q -c "create role w_r1"
  psql -q -c "create table w_t1 (id int, qty int)"
  psql -q -c "insert into w_t1 values (1, 10), (2, 20), (3, 30), (4, 40)"
  psql -q -c "revoke all on table w_t1 from public"
  cat > w1.sql <<'SQ1'
  create function w_def() returns bigint language sql security definer
    set search_path = pg_catalog, pg_temp
    as 'select count(*) from public.w_t1';

  create function w_inv() returns bigint language sql
    set search_path = pg_catalog, pg_temp
    as 'select count(*) from public.w_t1';

  create function w_who() returns text language sql security definer
    set search_path = pg_catalog, pg_temp
    as 'select current_user || '' / '' || session_user';

  create function w_who2() returns text language sql
    set search_path = pg_catalog, pg_temp
    as 'select current_user || '' / '' || session_user';

  create function w_setrole() returns text language plpgsql security definer
    set search_path = pg_catalog, pg_temp
    as 'begin set local role w_r1; return current_user; end';

  create function w_sa() returns text language plpgsql security definer
    set search_path = pg_catalog, pg_temp
    as 'begin set local session_authorization = ''w_r1''; return current_user; end';
  SQ1
  psql -q -f w1.sql
  psql -q -c "grant execute on function w_def(), w_inv(), w_who(), w_who2() to w_r1"
  echo "kind:" > kinds.txt
  psql -tA -F '|' -c "select proname, prosecdef from pg_proc where proname in ('w_def', 'w_inv') order by 1" >> kinds.txt
  echo "security_type:" >> kinds.txt
  psql -tA -F '|' -c "select routine_name, security_type from information_schema.routines where routine_schema = 'public' and routine_name in ('w_def', 'w_inv') order by 1" >> kinds.txt
  echo "definer functions the server ships:" >> kinds.txt
  psql -tAc "select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('pg_catalog', 'information_schema') and p.prosecdef" >> kinds.txt
  echo "set clauses the server ships:" >> kinds.txt
  psql -tAc "select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('pg_catalog', 'information_schema') and p.proconfig is not null" >> kinds.txt
  psql -q -c "create function w_fresh() returns int language sql as 'select 1'"
  echo "acl of a fresh function is null:" > grants.txt
  psql -tAc "select (proacl is null)::text from pg_proc where proname = 'w_fresh'" >> grants.txt
  echo "the default acl:" >> grants.txt
  psql -tAc "select acldefault('f', 'learner'::regrole)::text" >> grants.txt
  echo "a role with no grant calls it:" >> grants.txt
  psql -q -tAc "set role w_r1" -c "select w_fresh()" >> grants.txt
  psql -q -c "revoke execute on function w_fresh() from public"
  echo "the acl after the revoke:" >> grants.txt
  psql -tAc "select proacl::text from pg_proc where proname = 'w_fresh'" >> grants.txt
  echo "the same call now:" >> grants.txt
  psql -q -c "set role w_r1" -c "select w_fresh()" 2>&1 | grep -o "ERROR.*" >> grants.txt
  echo "definer / invoker, called by the role:" > identity.txt
  psql -q -tA -F '|' -c "set role w_r1" -c "select w_who() as definer, w_who2() as invoker" >> identity.txt
  echo "definer / invoker, called by the owner:" >> identity.txt
  psql -q -tA -F '|' -c "select w_who() as definer, w_who2() as invoker" >> identity.txt
  echo "the count through each, called by the role:" >> identity.txt
  psql -q -tAc "set role w_r1" -c "select w_def()" >> identity.txt
  psql -q -c "set role w_r1" -c "select w_inv()" 2>&1 | grep -o "ERROR.*" >> identity.txt
  echo "reading the table directly:" >> identity.txt
  psql -q -c "set role w_r1" -c "select count(*) from w_t1" 2>&1 | grep -o "ERROR.*" >> identity.txt
  echo "set role inside a definer function:" > blocked.txt
  psql -c "select w_setrole()" 2>&1 | grep -o "ERROR.*" >> blocked.txt
  echo "set session_authorization inside one:" >> blocked.txt
  psql -c "select w_sa()" 2>&1 | grep -o "ERROR.*" >> blocked.txt
checks:
  - name: "the kind recorded"
    run: cd /home/learner/lab/sd-kinds && test -s kinds.txt && cat kinds.txt
    expect: |
      kind:
      w_def|t
      w_inv|f
      security_type:
      w_def|DEFINER
      w_inv|INVOKER
      definer functions the server ships:
      0
      set clauses the server ships:
      0
  - name: "who may call it"
    run: cd /home/learner/lab/sd-kinds && test -s grants.txt && cat grants.txt
    expect: |
      acl of a fresh function is null:
      true
      the default acl:
      {=X/learner,learner=X/learner}
      a role with no grant calls it:
      1
      the acl after the revoke:
      {learner=X/learner}
      the same call now:
      ERROR:  permission denied for function w_fresh
  - name: "the two identities"
    run: cd /home/learner/lab/sd-kinds && test -s identity.txt && cat identity.txt
    expect: |
      definer / invoker, called by the role:
      learner / learner|w_r1 / learner
      definer / invoker, called by the owner:
      learner / learner|learner / learner
      the count through each, called by the role:
      4
      ERROR:  permission denied for table w_t1
      reading the table directly:
      ERROR:  permission denied for table w_t1
  - name: "what is blocked"
    run: cd /home/learner/lab/sd-kinds && test -s blocked.txt && cat blocked.txt
    expect: |
      set role inside a definer function:
      ERROR:  cannot set parameter "role" within security-definer function
      set session_authorization inside one:
      ERROR:  cannot set parameter "session_authorization" within security-definer function
```
```task
id: p-sd-path
title: "Where the body gets its names from"
folder: /home/learner/lab/sd-path
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sd-path
  rm -f /home/learner/lab/sd-path/shadow.txt /home/learner/lab/sd-path/paths.txt /home/learner/lab/sd-path/fixed.txt /home/learner/lab/sd-path/empty.txt
goal: |
  Build a table in two schemas and a function in two schemas, then prove
  that a definer function with no set clause reads whichever the caller
  chose, that the clause most people write is not enough, and that two
  spellings of it are. Write four files.

  1. `shadow.txt` -- a label line and the row count of each of the two
     tables, then a label line and what an unpinned definer function returns
     on the default path, then a label line and what the same function
     returns with the second schema first, then a label line and what a
     function calling another function by its bare name returns on each of
     those two paths, then a label line and what the pinned twin of that
     function returns on the second path.
  2. `paths.txt` -- a label line and the assembled path as seen from inside
     three definer functions, one with no clause, one naming only the public
     schema and one naming the temporary schema last, with the temporary
     schema's number masked, then a label line and the count an unpinned
     function and a pinned one return with a temporary table of the same name
     in the way.
  3. `fixed.txt` -- a label line and the stored clause of a function pinned
     to the public schema and of one pinned to the catalogue, then a label
     line and what both return with the second schema first on the caller's
     path, then a label line and what both return with a temporary table of
     the same name.
  4. `empty.txt` -- a label line and the refusal a body with an empty path
     and a bare table name gets, then a label line and what its qualified
     twin returns, then a label line and the stored clause of both.
hints:
  - 'A clause naming only the public schema is the one worth measuring, because the temporary schema is searched ahead of it and that is what the counts will show.'
  - 'Mask the temporary schema number with a regular expression replace inside the function body, or the capture will differ between runs.'
  - 'current_schemas with its argument set to true is the function that shows the assembled path rather than the parameter you set.'
  - 'A temporary table created in one use of the psql command flag is visible to the next use in the same call, which is how to put one in the way.'
solution: |
  cd /home/learner/lab/sd-path
  rm -f shadow.txt paths.txt fixed.txt empty.txt
  psql -q -c "drop function if exists x_bare(), x_pin(), x_qual(), x_none(), x_none2(), x_sch1(), x_sch2(), x_sch3(), x_help(), x_callfn(), x_callpin()" 2>/dev/null
  psql -q -c "drop table if exists x_t1 cascade" 2>/dev/null
  psql -q -c "drop schema if exists x_alt cascade" 2>/dev/null
  psql -q -c "create table x_t1 (id int, qty int)"
  psql -q -c "insert into x_t1 values (1, 10), (2, 20), (3, 30), (4, 40), (5, 50)"
  psql -q -c "create schema x_alt"
  psql -q -c "create table x_alt.x_t1 (id int, qty int)"
  psql -q -c "insert into x_alt.x_t1 values (99, 0)"
  cat > x1.sql <<'SQ1'
  create function x_bare() returns bigint language plpgsql security definer
    as 'declare n bigint; begin select count(*) into n from x_t1; return n; end';

  create function x_pin() returns bigint language plpgsql security definer
    set search_path = public, pg_temp
    as 'declare n bigint; begin select count(*) into n from x_t1; return n; end';

  create function x_qual() returns bigint language plpgsql security definer
    set search_path = pg_catalog, pg_temp
    as 'declare n bigint; begin select count(*) into n from public.x_t1; return n; end';

  create function x_none() returns bigint language plpgsql security definer
    set search_path = ''
    as 'declare n bigint; begin select count(*) into n from x_t1; return n; end';

  create function x_none2() returns bigint language plpgsql security definer
    set search_path = ''
    as 'declare n bigint; begin select count(*) into n from public.x_t1; return n; end';

  create function x_help() returns text language sql
    as 'select ''the public one''::text';

  create function x_alt.x_help() returns text language sql
    as 'select ''the other one''::text';

  create function x_callfn() returns text language plpgsql security definer
    as 'begin return x_help(); end';

  create function x_callpin() returns text language plpgsql security definer
    set search_path = public, pg_temp
    as 'begin return x_help(); end';

  create function x_sch1() returns text language sql security definer
    as 'select regexp_replace(current_schemas(true)::text, ''pg_temp_[0-9]+'', ''pg_temp'')';

  create function x_sch2() returns text language sql security definer set search_path = public
    as 'select regexp_replace(current_schemas(true)::text, ''pg_temp_[0-9]+'', ''pg_temp'')';

  create function x_sch3() returns text language sql security definer set search_path = public, pg_temp
    as 'select regexp_replace(current_schemas(true)::text, ''pg_temp_[0-9]+'', ''pg_temp'')';
  SQ1
  psql -q -f x1.sql
  echo "rows in each table:" > shadow.txt
  psql -q -tA -F '|' -c "select count(*) as in_public from public.x_t1" -c "select count(*) as in_x_alt from x_alt.x_t1" >> shadow.txt
  echo "the unpinned function on the default path:" >> shadow.txt
  psql -q -tAc "select x_bare()" >> shadow.txt
  echo "the same function with x_alt first:" >> shadow.txt
  psql -q -tA -c "set search_path = x_alt, public" -c "select x_bare()" >> shadow.txt
  echo "a shadowed function name, default path then x_alt first:" >> shadow.txt
  psql -q -tAc "select x_callfn()" >> shadow.txt
  psql -q -tA -c "set search_path = x_alt, public" -c "select x_callfn()" >> shadow.txt
  echo "the same call with a pinned path:" >> shadow.txt
  psql -q -tA -c "set search_path = x_alt, public" -c "select x_callpin()" >> shadow.txt
  echo "assembled path with no clause, with public, with pg_temp last:" > paths.txt
  psql -q -tA -F '|' -c "create temp table x_z (id int)" -c "select x_sch1(), x_sch2(), x_sch3()" >> paths.txt
  echo "the count through the unpinned one and the pinned one, with a temp table:" >> paths.txt
  psql -q -tA -F '|' -c "create temp table x_t1 (id int)" -c "insert into x_t1 values (9)" -c "select x_bare() as unpinned, x_pin() as pg_temp_last" >> paths.txt
  echo "the stored clause of each:" > fixed.txt
  psql -tA -F '|' -c "select proname, proconfig from pg_proc where proname in ('x_pin', 'x_qual') order by 1" >> fixed.txt
  echo "both with x_alt first on the caller path:" >> fixed.txt
  psql -q -tA -F '|' -c "set search_path = x_alt, public" -c "select x_qual() as qualified, x_pin() as pinned" >> fixed.txt
  echo "both with a temp table of the same name:" >> fixed.txt
  psql -q -tA -F '|' -c "create temp table x_t1 (id int)" -c "insert into x_t1 values (9)" -c "select x_qual() as qualified, x_pin() as pinned" >> fixed.txt
  echo "an empty path with a bare name:" > empty.txt
  psql -c "select x_none()" 2>&1 | grep -o "ERROR.*" >> empty.txt
  echo "an empty path with a qualified name:" >> empty.txt
  psql -q -tAc "select x_none2()" >> empty.txt
  echo "the stored clause of both:" >> empty.txt
  psql -tA -F '|' -c "select proname, proconfig from pg_proc where proname in ('x_none', 'x_none2') order by 1" >> empty.txt
checks:
  - name: "the shadowing"
    run: cd /home/learner/lab/sd-path && test -s shadow.txt && cat shadow.txt
    expect: |
      rows in each table:
      5
      1
      the unpinned function on the default path:
      5
      the same function with x_alt first:
      1
      a shadowed function name, default path then x_alt first:
      the public one
      the other one
      the same call with a pinned path:
      the public one
  - name: "the assembled paths"
    run: cd /home/learner/lab/sd-path && test -s paths.txt && cat paths.txt
    expect: |
      assembled path with no clause, with public, with pg_temp last:
      {pg_temp,pg_catalog,public}|{pg_temp,pg_catalog,public}|{pg_catalog,public,pg_temp}
      the count through the unpinned one and the pinned one, with a temp table:
      1|5
  - name: "the fix"
    run: cd /home/learner/lab/sd-path && test -s fixed.txt && cat fixed.txt
    expect: |
      the stored clause of each:
      x_pin|{"search_path=public, pg_temp"}
      x_qual|{"search_path=pg_catalog, pg_temp"}
      both with x_alt first on the caller path:
      5|5
      both with a temp table of the same name:
      5|5
  - name: "an empty path"
    run: cd /home/learner/lab/sd-path && test -s empty.txt && cat empty.txt
    expect: |
      an empty path with a bare name:
      ERROR:  relation "x_t1" does not exist
      an empty path with a qualified name:
      5
      the stored clause of both:
      x_none|{"search_path=\"\""}
      x_none2|{"search_path=\"\""}
```
```task
id: p-sd-rls
title: "Policies, views and the other two engines"
folder: /home/learner/lab/sd-rls
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sd-rls
  rm -f /home/learner/lab/sd-rls/rls.txt /home/learner/lab/sd-rls/views.txt /home/learner/lab/sd-rls/mysql.txt /home/learner/lab/sd-rls/sqlite.txt
goal: |
  Put a policy on a table owned by a powerless role, read it three ways,
  and find the clause that makes a definer function respect the policy. Then
  do the same job in the other two engines. Write four files.

  1. `rls.txt` -- a label line and whether either of your two roles is a
     superuser, then a label line and what a definer function, an invoker
     function and a direct read return for the calling role while the table
     is not forced, then a label line and the same three with the table
     forced, then a label line and the row security booleans of the table.
  2. `views.txt` -- a label line and the options of a plain view and of one
     carrying the invoker option, then a label line and what the plain view
     returns for a role with no privilege on the base table, then a label
     line and the refusal the other view gives the same role.
  3. `mysql.txt` -- a label line and the security type of a routine that
     declared nothing beside one that declared invoker, then a label line and
     the row count of a table of the same name in a second database, then a
     label line and what the routine counts when it is called from that
     second database, then a label line and how the server declares the
     routines of its own helper schema.
  4. `sqlite.txt` -- a label line and the error creating a routine gives,
     then a label line and the number of functions naming a user, then a
     label line and the trusted schema pragma, then a label line and the
     refusal reading a view that calls a function which is not innocuous,
     then a label line and the count an ordinary view returns beside the
     count of a table of the same name in an attached file.
hints:
  - 'The owner of the table must be a role that is not a superuser, or the policy will never apply and every number will be the same.'
  - 'A table owner is exempt from its own policies until the table is declared to force row level security, which is the clause the task is about.'
  - 'Put the two views over a table with no policy on it, so that the only thing the two readings differ by is the invoker option.'
  - 'A MySQL routine resolves an unqualified name against its own schema, so calling it from the second database needs the schema name only on the call.'
solution: |
  cd /home/learner/lab/sd-rls
  rm -f rls.txt views.txt mysql.txt sqlite.txt
  psql -q -c "drop function if exists y_def(), y_inv()" 2>/dev/null
  psql -q -c "drop view if exists y_v1, y_v2 cascade" 2>/dev/null
  psql -q -c "drop table if exists y_t1 cascade" 2>/dev/null
  psql -q -c "drop table if exists y_t2 cascade" 2>/dev/null
  psql -q -c "drop owned by y_r1 cascade" 2>/dev/null
  psql -q -c "drop owned by y_r2 cascade" 2>/dev/null
  psql -q -c "drop role if exists y_r1" 2>/dev/null
  psql -q -c "drop role if exists y_r2" 2>/dev/null
  psql -q -c "create role y_r1"
  psql -q -c "create role y_r2"
  psql -q -c "grant create, usage on schema public to y_r2"
  psql -q -c "create table y_t1 (id int, owner name, note text)"
  psql -q -c "insert into y_t1 values (1, 'y_r2', 'one of the owner rows'), (2, 'y_r2', 'another owner row'), (3, 'y_r1', 'a row of theirs')"
  psql -q -c "alter table y_t1 owner to y_r2"
  psql -q -c "create policy p_own on y_t1 using (owner = current_user)"
  psql -q -c "alter table y_t1 enable row level security"
  psql -q -c "grant select on y_t1 to y_r1"
  cat > y1.sql <<'SQ1'
  create function y_def() returns bigint language sql security definer
    set search_path = public, pg_temp
    as 'select count(*) from y_t1';

  create function y_inv() returns bigint language sql
    set search_path = public, pg_temp
    as 'select count(*) from y_t1';
  SQ1
  psql -q -f y1.sql
  psql -q -c "alter function y_def() owner to y_r2"
  psql -q -c "alter function y_inv() owner to y_r2"
  psql -q -c "grant execute on function y_def(), y_inv() to y_r1"
  echo "neither owner nor caller is a superuser:" > rls.txt
  psql -tA -F '|' -c "select rolname, rolsuper from pg_roles where rolname in ('y_r1', 'y_r2') order by 1" >> rls.txt
  echo "definer / invoker / direct, read by y_r1 with the table not forced:" >> rls.txt
  psql -q -tA -F '|' -c "set role y_r1" -c "select y_def() as definer, y_inv() as invoker, count(*) as direct from y_t1" >> rls.txt
  psql -q -c "alter table y_t1 force row level security"
  echo "the same three with the table forced:" >> rls.txt
  psql -q -tA -F '|' -c "set role y_r1" -c "select y_def() as definer, y_inv() as invoker, count(*) as direct from y_t1" >> rls.txt
  echo "the two booleans:" >> rls.txt
  psql -tA -F '|' -c "select relname, relrowsecurity, relforcerowsecurity from pg_class where relname = 'y_t1'" >> rls.txt
  psql -q -c "create table y_t2 (id int, note text)"
  psql -q -c "insert into y_t2 values (1, 'one'), (2, 'two'), (3, 'three'), (4, 'four')"
  psql -q -c "alter table y_t2 owner to y_r2"
  psql -q -c "revoke all on table y_t2 from public"
  psql -q -c "create view y_v1 as select count(*) as n from y_t2"
  psql -q -c "create view y_v2 with (security_invoker = true) as select count(*) as n from y_t2"
  psql -q -c "alter view y_v1 owner to y_r2"
  psql -q -c "alter view y_v2 owner to y_r2"
  psql -q -c "grant select on y_v1, y_v2 to y_r1"
  echo "the options of each view:" > views.txt
  psql -tA -F '|' -c "select relname, coalesce(reloptions::text, 'no options') from pg_class where relname in ('y_v1', 'y_v2') order by 1" >> views.txt
  echo "the plain view read by a role with nothing on the table:" >> views.txt
  psql -q -tAc "set role y_r1" -c "select n from y_v1" >> views.txt
  echo "the security_invoker view read by the same role:" >> views.txt
  psql -q -c "set role y_r1" -c "select n from y_v2" 2>&1 | grep -o "ERROR.*" >> views.txt
  mysql learner -NB -e "drop function if exists q_def; drop function if exists q_inv; drop table if exists q_t1"
  mysql -NB -e "drop database if exists q_other"
  cat > q1.sql <<'SQ2'
  create table q_t1 (id int primary key, qty int);
  insert into q_t1 values (1, 10), (2, 20), (3, 30), (4, 40), (5, 50);

  delimiter $$
  create function q_def() returns int deterministic reads sql data
  begin
    declare c int;
    select count(*) into c from q_t1;
    return c;
  end$$

  create function q_inv() returns int deterministic reads sql data sql security invoker
  begin
    declare c int;
    select count(*) into c from q_t1;
    return c;
  end$$
  delimiter ;
  SQ2
  mysql learner < q1.sql
  mysql -NB -e "create database q_other"
  mysql q_other -NB -e "create table q_t1 (id int primary key, qty int)"
  echo "the security type of a routine that said nothing, and one that said invoker:" > mysql.txt
  mysql learner -NB -e "select routine_name, security_type from information_schema.routines where routine_schema = 'learner' and routine_name like 'q#_%' escape '#' order by 1" >> mysql.txt
  echo "rows in the other database table:" >> mysql.txt
  mysql q_other -NB -e "select count(*) from q_t1" >> mysql.txt
  echo "what the routine counted when called from there:" >> mysql.txt
  mysql q_other -NB -e "select learner.q_def()" >> mysql.txt
  echo "how the server declares its own helper routines:" >> mysql.txt
  mysql learner -NB -e "select security_type, count(*) from information_schema.routines where routine_schema = 'sys' group by security_type order by 1" >> mysql.txt
  rm -f pb.db pb2.db
  sqlite3 pb.db "create table t1 (id int); insert into t1 values (1), (2), (3), (4), (5);"
  sqlite3 pb2.db "create table t1 (id int); insert into t1 values (9);"
  echo "creating a routine:" > sqlite.txt
  sqlite3 pb.db "create function f1() returns int as 'select 1';" 2>&1 | head -1 >> sqlite.txt
  echo "functions naming a user:" >> sqlite.txt
  sqlite3 pb.db "select count(*) from pragma_function_list where name in ('current_user', 'session_user', 'user');" >> sqlite.txt
  echo "trusted_schema:" >> sqlite.txt
  sqlite3 pb.db "pragma trusted_schema;" >> sqlite.txt
  sqlite3 pb.db "create view v_le as select load_extension('nosuch') as x;"
  echo "reading a view that calls a function that is not innocuous:" >> sqlite.txt
  sqlite3 pb.db "select * from v_le;" 2>&1 | head -1 >> sqlite.txt
  sqlite3 pb.db "create view v_ok as select count(*) as n from t1;"
  echo "an ordinary view, and the same name in an attached file:" >> sqlite.txt
  sqlite3 pb.db "attach 'pb2.db' as other; select (select n from v_ok) as the_view, (select count(*) from other.t1) as the_other_file;" >> sqlite.txt
checks:
  - name: "row level security"
    run: cd /home/learner/lab/sd-rls && test -s rls.txt && cat rls.txt
    expect: |
      neither owner nor caller is a superuser:
      y_r1|f
      y_r2|f
      definer / invoker / direct, read by y_r1 with the table not forced:
      3|1|1
      the same three with the table forced:
      2|1|1
      the two booleans:
      y_t1|t|t
  - name: "the two views"
    run: cd /home/learner/lab/sd-rls && test -s views.txt && cat views.txt
    expect: |
      the options of each view:
      y_v1|no options
      y_v2|{security_invoker=true}
      the plain view read by a role with nothing on the table:
      4
      the security_invoker view read by the same role:
      ERROR:  permission denied for table y_t2
  - name: "the same job in MySQL"
    run: cd /home/learner/lab/sd-rls && test -s mysql.txt && cat mysql.txt
    expect: |
      the security type of a routine that said nothing, and one that said invoker:
      q_def	DEFINER
      q_inv	INVOKER
      rows in the other database table:
      0
      what the routine counted when called from there:
      5
      how the server declares its own helper routines:
      INVOKER	48
  - name: "the same job in SQLite"
    run: cd /home/learner/lab/sd-rls && test -s sqlite.txt && cat sqlite.txt
    expect: |
      creating a routine:
      Error: in prepare, near "function": syntax error
      functions naming a user:
      0
      trusted_schema:
      0
      reading a view that calls a function that is not innocuous:
      Error: in prepare, unsafe use of load_extension()
      an ordinary view, and the same name in an attached file:
      5|1
```
