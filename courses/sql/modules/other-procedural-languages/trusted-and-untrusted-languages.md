---
id: trusted-and-untrusted-languages
title: "Trusted and untrusted languages"
summary: "What makes a procedural language trusted, who may create a function in one, and what the word costs when it is missing."
minutes: 30
objectives:
  - "Read the language catalogue and say which of its columns decides who may write a function"
  - "Install a trusted language as a non-superuser and watch the untrusted one refuse"
  - "Prove what a trusted language is stopped from doing, and what it is not stopped from doing"
  - "Explain why Python has no trusted form and what that costs the people who want it"
---

Every function in this course so far has been written in SQL or in PL/pgSQL. Those are two of the four languages a new database already has, and the other two are not languages anybody writes in. The server will take a function body in Perl, in Tcl, in Python or in C, and the whole of the difference between them, as far as the server is concerned, is one boolean column.

That column is called trusted, and it decides who is allowed to write a function at all. This lesson is about that one column: where it lives, what sets it, what it stops, what it does not stop, and why one popular language cannot have it.

## The four languages a stock database has

The catalogue is `pg_language`, one row per language, and a database with nothing installed has four rows.

```console runnable
$ psql -w -d learner -c "select oid, lanname, lanispl, lanpltrusted from pg_language order by oid"
  oid  | lanname  | lanispl | lanpltrusted 
-------+----------+---------+--------------
    12 | internal | f       | f
    13 | c        | f       | f
    14 | sql      | f       | t
 13682 | plpgsql  | t       | t
(4 rows)
```

The first two are not procedural languages at all. The row named `internal` is for functions that are compiled into the server binary, which is most of what `pg_proc` holds. The row named `c` is for functions in a shared library that the server loads at run time, which is the subject of the module on [[server-programming-in-c]]. The row named `sql` is for a function whose body is one or more SQL statements. The fourth row is PL/pgSQL, which every one of the trigger functions in the module on [[triggers]] was written in.

The `lanispl` column is the flag that says whether the language is a procedural language in the sense the server means, which is a language whose functions are handed to a call handler. It is false for the first three and true for PL/pgSQL. The word is a little misleading: `sql` is a language a person writes functions in, and its flag is false, because a SQL function body is not executed by a handler but planned and run like any other query.

The `lanpltrusted` column is the one this lesson is about. It is false for `internal` and `c` and true for `sql` and `plpgsql`.

Three more columns name the three functions the server calls for a language.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select lanname, lanplcallfoid::regproc::text as handler, laninline::regproc::text as inline, lanvalidator::regproc::text as validator from pg_language order by oid"
internal|-|-|fmgr_internal_validator
c|-|-|fmgr_c_validator
sql|-|-|fmgr_sql_validator
plpgsql|plpgsql_call_handler|plpgsql_inline_handler|plpgsql_validator
```

The handler is the function the server calls to run a function body in this language. The inline handler is what it calls for a `DO` block. The validator is what it calls when a function in the language is created, to check the body before anybody runs it. The first three rows have no handler and no inline handler, because the server does not need one: an internal function is a C symbol it already has, a C function is a symbol it looks up in a library, and a SQL function is planned. They do each have a validator, and the three validators are the three built in functions that check those three cases.

PL/pgSQL has all three, and they come from the extension that installed it.

The rest of the row is ownership and privileges.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select lanname, pg_get_userbyid(lanowner) as owner, coalesce(lanacl::text, 'null') as acl, obj_description(oid, 'pg_language') as comment from pg_language order by oid"
internal|postgres|null|built-in functions
c|postgres|null|dynamically-loaded C functions
sql|postgres|null|SQL-language functions
plpgsql|postgres|null|PL/pgSQL procedural language
```

The owner of all four is `postgres`, the account that ran `initdb`. The privileges column is null for all four, which does not mean nobody may use them: a null privileges column means the default, and the default for a language is usage granted to everybody. The comment is the one the shipped script set, and it is what `psql` prints in its own listing.

That listing shows one row rather than four.

```console runnable
$ psql -w -d learner -c "\dL"
                      List of languages
  Name   |  Owner   | Trusted |         Description          
---------+----------+---------+------------------------------
 plpgsql | postgres | t       | PL/pgSQL procedural language
(1 row)
```

`\dL` lists procedural languages, which means it filters on the `lanispl` column. The three rows it leaves out are the three a person cannot write a function body in by hand, so for the question what can I write a function in, the catalogue gives four answers and `psql` gives the one useful one. Its third column is the trusted flag under a prettier name.

## What is on the system waiting to be installed

A language is installed from an extension, and the server will tell you which extensions the machine has.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select name, default_version, comment from pg_available_extensions where name ~ '^pl' order by name"
plperl|1.0|PL/Perl procedural language
plperlu|1.0|PL/PerlU untrusted procedural language
plpgsql|1.0|PL/pgSQL procedural language
plpython3u|1.0|PL/Python3U untrusted procedural language
pltcl|1.0|PL/Tcl procedural language
pltclu|1.0|PL/TclU untrusted procedural language
```

Six of them have names beginning with the two letters, and they are three pairs plus one. `plperl` and `plperlu`, `pltcl` and `pltclu`, and `plpython3u` on its own, with `plpgsql` already installed. The comment column holds the word in two of those names: the ones ending in `u` describe themselves as untrusted, and the `u` is a naming convention rather than anything the server enforces.

What the server does enforce is in the control file of each extension, which is a text file on disk.

```console runnable
$ sed -n '1,9p' /usr/share/postgresql/18/extension/plperl.control
# plperl extension
comment = 'PL/Perl procedural language'
default_version = '1.0'
module_pathname = '$libdir/plperl'
relocatable = false
schema = pg_catalog
superuser = true
trusted = true
```

Two of those lines matter here. The line saying `superuser = true` is the ordinary state of an extension that loads a shared library: installing it needs a superuser. The line saying `trusted = true` is the exception to that, and it says this extension may also be installed by somebody who is not a superuser but has the privilege to create objects in the database.

The untrusted one has the first line and not the second.

```console runnable
$ sed -n '1,8p' /usr/share/postgresql/18/extension/plperlu.control
# plperlu extension
comment = 'PL/PerlU untrusted procedural language'
default_version = '1.0'
module_pathname = '$libdir/plperl'
relocatable = false
schema = pg_catalog
superuser = true
```

That is the whole difference between the two files, apart from the comment and the name. They point at the same library in the same directory.

Reading the flag out of all six control files puts the three pairs side by side.

```console runnable
$ for X in plpgsql plperl plperlu pltcl pltclu plpython3u; do printf '%s trusted=true lines: %s\n' "$X" "$(grep -c '^trusted = true' /usr/share/postgresql/18/extension/$X.control)"; done
plpgsql trusted=true lines: 1
plperl trusted=true lines: 1
plperlu trusted=true lines: 0
pltcl trusted=true lines: 1
pltclu trusted=true lines: 0
plpython3u trusted=true lines: 0
```

PL/pgSQL, PL/Perl and PL/Tcl are trusted. The two with a `u` and PL/Python are not. There is no line in a control file that says untrusted; the absence of the trusted line is what says it.

## Installing the trusted one and the untrusted one

The lab has a login role called `pl_app` that owns nothing, and it is going to try both.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "create extension plperl"; echo "exit $?"
ERROR:  permission denied to create extension "plperl"
HINT:  Must have CREATE privilege on current database to create this extension.
exit 1
```

That is the refusal an extension marked `trusted = true` gives to a role with no privileges on the database. The hint names exactly what is missing, and it is a privilege a superuser can grant, which is the point of the flag.

```console runnable
$ psql -w -d learner -c "grant create on database learner to pl_app"
GRANT
```

With that one grant the same statement goes through.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "create extension plperl"; echo "exit $?"
CREATE EXTENSION
exit 0
```

A role that is not a superuser has installed a procedural language. Now the other one.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "create extension plperlu"; echo "exit $?"
ERROR:  permission denied to create extension "plperlu"
HINT:  Must be superuser to create this extension.
exit 1
```

Same role, same privilege, same library on disk, and a different hint. There is no privilege to grant for this one. The only way `plperlu` arrives in the database is by a superuser putting it there.

```console runnable
$ psql -w -d learner -c "create extension plperlu"
CREATE EXTENSION
```

```console runnable
$ psql -w -d learner -c "\dL"
                           List of languages
  Name   |  Owner   | Trusted |              Description               
---------+----------+---------+----------------------------------------
 plperl  | pl_app   | t       | PL/Perl procedural language
 plperlu | learner  | f       | PL/PerlU untrusted procedural language
 plpgsql | postgres | t       | PL/pgSQL procedural language
(3 rows)
```

Three languages now, and the column `psql` calls Trusted has one false in it. The owner column is worth a second look: `plperl` is owned by `pl_app`, because the role that installed it owns it, and `plperlu` is owned by `learner` for the same reason.

## One library, two languages

The catalogue rows for the two look almost the same.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select lanname, lanispl, lanpltrusted, lanplcallfoid::regproc::text as handler, pg_get_userbyid(lanowner) as owner, coalesce(lanacl::text, 'null') as acl from pg_language where lanname like 'plperl%' order by lanname"
plperl|t|t|plperl_call_handler|pl_app|null
plperlu|t|f|plperlu_call_handler|learner|null
```

Both are procedural languages, both were installed by an extension, and the only column that differs apart from the handler name and the owner is `lanpltrusted`. Both have a null privileges column, which as before means the default, which is usage to everybody. Hold on to that, because the next section is about what that default is worth.

The two handlers are two functions, and the functions say where the code is.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, probin, prosrc from pg_proc where proname like 'plperl%' order by proname"
plperl_call_handler|$libdir/plperl|plperl_call_handler
plperl_inline_handler|$libdir/plperl|plperl_inline_handler
plperl_validator|$libdir/plperl|plperl_validator
plperlu_call_handler|$libdir/plperl|plperlu_call_handler
plperlu_inline_handler|$libdir/plperl|plperlu_inline_handler
plperlu_validator|$libdir/plperl|plperlu_validator
```

Six functions, three for each language, and all six are in the same file. The `probin` column is the library, written with the placeholder the server expands to its own library directory, and it is `plperl` for all six. The `prosrc` column is the symbol inside that library, and that is where the two differ: one entry point sets up a restricted interpreter and the other does not. The trusted and the untrusted language are the same code with two doors into it.

The extension owns all four objects.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pg_describe_object(classid, objid, objsubid) as object, deptype from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'plperl') order by 1"
function plperl_call_handler()|e
function plperl_inline_handler(internal)|e
function plperl_validator(oid)|e
language plperl|e
```

Four rows, three functions and the language, all with a dependency type of `e`, which is the type that means this object is part of an extension. That is why the next to last section of this lesson cannot drop the language on its own.

The script that did all of it is on disk and is worth reading in full, because it is six lines of SQL and it answers most of the questions this lesson asks.

```console runnable
$ cat /usr/share/postgresql/18/extension/plperl--1.0.sql
/* src/pl/plperl/plperl--1.0.sql */

CREATE FUNCTION plperl_call_handler() RETURNS language_handler
  LANGUAGE c AS 'MODULE_PATHNAME';

CREATE FUNCTION plperl_inline_handler(internal) RETURNS void
  STRICT LANGUAGE c AS 'MODULE_PATHNAME';

CREATE FUNCTION plperl_validator(oid) RETURNS void
  STRICT LANGUAGE c AS 'MODULE_PATHNAME';

CREATE TRUSTED LANGUAGE plperl
  HANDLER plperl_call_handler
  INLINE plperl_inline_handler
  VALIDATOR plperl_validator;

-- The language object, but not the functions, can be owned by a non-superuser.
ALTER LANGUAGE plperl OWNER TO @extowner@;

COMMENT ON LANGUAGE plperl IS 'PL/Perl procedural language';
```

The three functions are declared in language `c`, pointing at the module, which is the bootstrap: the language that needs no handler is used to declare the handlers for the language that does. Then the language itself is created with the word `TRUSTED` in the statement, which is what sets the column. Then the owner is changed to the role that is installing the extension, with a comment above the line explaining the division: the language object can be owned by a non-superuser, and the three C functions cannot.

The untrusted script is the same file with two things missing.

```console runnable
$ cat /usr/share/postgresql/18/extension/plperlu--1.0.sql
/* src/pl/plperl/plperlu--1.0.sql */

CREATE FUNCTION plperlu_call_handler() RETURNS language_handler
  LANGUAGE c AS 'MODULE_PATHNAME';

CREATE FUNCTION plperlu_inline_handler(internal) RETURNS void
  STRICT LANGUAGE c AS 'MODULE_PATHNAME';

CREATE FUNCTION plperlu_validator(oid) RETURNS void
  STRICT LANGUAGE c AS 'MODULE_PATHNAME';

CREATE LANGUAGE plperlu
  HANDLER plperlu_call_handler
  INLINE plperlu_inline_handler
  VALIDATOR plperlu_validator;

COMMENT ON LANGUAGE plperlu IS 'PL/PerlU untrusted procedural language';
```

No `TRUSTED` in the create statement and no change of owner. A statement is what sets the flag, and there is no second flag anywhere.

## Who may write a function in each

`pl_app` is not a superuser. It can write a function in PL/pgSQL.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "create function pl_app_plpgsql() returns int language plpgsql as 'begin return 1; end'"
CREATE FUNCTION
```

It can write one in SQL.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "create function pl_app_sql() returns int language sql as 'select 2'"
CREATE FUNCTION
```

It can write one in PL/Perl, the language it installed itself.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "create function pl_app_perl() returns int language plperl as 'return 3;'"
CREATE FUNCTION
```

All three work.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "select pl_app_plpgsql(), pl_app_sql(), pl_app_perl()"
 pl_app_plpgsql | pl_app_sql | pl_app_perl 
----------------+------------+-------------
              1 |          2 |           3
(1 row)
```

The catalogue records which language each one is in.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select p.proname, l.lanname from pg_proc p join pg_language l on l.oid = p.prolang where p.proname like 'pl#_app#_%' escape '#' order by 1"
pl_app_perl|plperl
pl_app_plpgsql|plpgsql
pl_app_sql|sql
```

Now the untrusted one.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "create function pl_app_perlu() returns int language plperlu as 'return 4;'"; echo "exit $?"
ERROR:  permission denied for language plperlu
exit 1
```

That is the refusal the whole lesson turns on. It is phrased as a privilege refusal, and it is not one. There is no privilege missing.

The same refusal comes from the `c` language, which is the other row with a false in that column.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "create function pl_app_c() returns int language c as 'nosuch', 'nosuch'"; echo "exit $?"
ERROR:  permission denied for language c
exit 1
```

A role that is not a superuser cannot write a function in `c` either, and the message is the same shape. The two languages a stock database ships with a false in the trusted column are closed to everybody but a superuser, and the two with a true in it are open to everybody.

## The grant that is refused

If the refusal above were about a privilege, granting the privilege would fix it. The server will not even let the statement be written.

```console runnable
$ psql -w -d learner -c "grant usage on language plperlu to pl_app"; echo "exit $?"
ERROR:  language "plperlu" is not trusted
DETAIL:  GRANT and REVOKE are not allowed on untrusted languages, because only superusers can use untrusted languages.
exit 1
```

That is the clearest sentence the server has on the subject, and it is in a detail line on a refused grant. Grant and revoke are not allowed on an untrusted language, because only superusers can use one. The privilege system has nothing to say here, so the server closes the door rather than letting somebody believe they have shut it.

Which means the privileges column of an untrusted language stays at its default forever, and the default is generous.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select lanname, coalesce(lanacl::text, 'null') as acl, has_language_privilege('pl_app', lanname, 'usage') as pl_app_has_usage from pg_language where lanname like 'plperl%' order by lanname"
plperl|null|t
plperlu|null|t
```

Both languages have a null privileges column, and the function that answers the privilege question says `pl_app` has usage on both. It has usage on `plperlu` and it cannot create a function in it. Reading the privilege is not reading the answer: the check the server makes for an untrusted language is a test of superuser status, and it happens before the privilege is ever consulted.

## A block of code with no function

A `DO` block is a function body with no function, and it goes through the same gate.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "do 'elog(NOTICE, qq(a line from perl));' language plperl"
NOTICE:  a line from perl
DO
```

`pl_app` can run a Perl block. The call to `elog` is PL/Perl's way of raising a message, and `qq` is Perl's way of writing a double quoted string without using a double quote, which keeps the statement readable inside a shell.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "do 'elog(NOTICE, qq(a line from perl));' language plperlu"; echo "exit $?"
ERROR:  permission denied for language plperlu
exit 1
```

The same block in the untrusted language, same role, same refusal. There is no way round the gate by leaving out the function.

The superuser has no gate to get round.

```console runnable
$ psql -w -d learner -c "create function pl_super_perlu() returns int language plperlu as 'return 4;'"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select pl_super_perlu()"
4
```

## What trusted means

Everything so far has been about who may write the code. This section is about what the code may do, which is the reason the first question has an answer at all.

The lab wrote one line into a file in a directory the server can read. Here is a function that reads it.

```console runnable
$ cat trusted.sql
create function pl_read_t() returns text language plperl as $x$
  open my $fh, "<", "/tmp/pl-note.txt" or return "cannot open";
  my $line = <$fh>;
  close $fh;
  return $line;
$x$;
```

Four lines of ordinary Perl: open the file, read one line, close it, return it. In the trusted language it does not get as far as being created.

```console runnable
$ psql -w -d learner -c "$(cat trusted.sql)"; echo "exit $?"
ERROR:  'open' trapped by operation mask at line 2.
CONTEXT:  compilation of PL/Perl function "pl_read_t"
exit 1
```

The phrase is Perl's own. PL/Perl runs a trusted function body inside Perl's `Safe` module, which compiles the body with an operation mask that refuses a list of operations, and `open` is on the list. The error arrives from the compilation, which happens when the function is created, so the function never exists.

The same body in the untrusted language is the same file with one word changed.

```console runnable
$ cat untrusted.sql
create function pl_read_u() returns text language plperlu as $x$
  open my $fh, "<", "/tmp/pl-note.txt" or return "cannot open";
  my $line = <$fh>;
  close $fh;
  return $line;
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat untrusted.sql)"; echo "exit $?"
CREATE FUNCTION
exit 0
```

Created without a word. And it does what it says.

```console runnable
$ psql -w -d learner -tAc "select pl_read_u()"
one line of lab text
```

That line came off the disk. A function in an untrusted language can read any file the server's own operating system account can read, which in a default installation includes the whole data directory, every configuration file the server loads, and the password file of any role that has one stored outside the database. It can write files too, and open sockets, and run programs. The word trusted does not mean the language is safe; it means the language has been cut down until the server believes a function body in it cannot reach anything outside the database. The absence of the word means nothing has been cut down.

## Two kinds of trap

Not every refusal arrives when the function is created. A second example of something a trusted body may not do is starting a program.

```console runnable
$ psql -w -d learner -c "create function pl_sys_t() returns int language plperl as 'return system(q(true));'"; echo "exit $?"
ERROR:  'system' trapped by operation mask at line 1.
CONTEXT:  compilation of PL/Perl function "pl_sys_t"
exit 1
```

Trapped at compilation again, so again the function is never created. But the operation mask is a list of Perl operations, and there are things it does not cover.

```console runnable
$ psql -w -d learner -c "create function pl_req_t() returns text language plperl as 'require Cwd; return q(never reached);'"; echo "exit $?"
CREATE FUNCTION
exit 0
```

Loading a module is not a masked operation, so that function was created. The trap is somewhere else.

```console runnable
$ psql -w -d learner -tAc "select pl_req_t()"; echo "exit $?"
ERROR:  Unable to load Cwd.pm into plperl at line 1.
CONTEXT:  PL/Perl function "pl_req_t"
exit 1
```

PL/Perl refuses to load a module into a trusted interpreter, and it refuses at run time, when the function is called. So a trusted language has two kinds of refusal: one at creation, from the operation mask, and one at call time, from the language's own checks, and a function that was accepted is not a function that will run. The second kind is the reason a trusted language cannot be tested by trying to create things.

## What the untrusted function is running as

The untrusted language has no mask and no module check.

```console runnable
$ psql -w -d learner -c "create function pl_cwd_u() returns text language plperlu as 'require Cwd; return Cwd::getcwd();'"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select pl_cwd_u() = current_setting('data_directory') as reads_the_data_directory"
t
```

The function asked Perl for the process's current directory and got the server's data directory, because the function is running inside a server backend, as the operating system account the server runs as, with the server's working directory. There is no separate process, no separate account and no sandbox. That is the whole of the risk in one reading, and it is why installing an untrusted language is a decision about the machine and not about the database.

## A trusted language still reaches every row

It is easy to read all of that as trusted meaning restricted, and then to be surprised. A trusted language has the full run of the database.

```console runnable
$ cat rows.sql
create function pl_rows_t() returns int language plperl as $x$
  my $r = spi_exec_query("select count(*) as n from pl_t1");
  return $r->{rows}[0]{n};
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat rows.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pl_rows_t() as from_perl, (select count(*) from pl_t1) as from_sql"
5|5
```

`spi_exec_query` is PL/Perl's way of running a SQL statement, and it is not masked, because running SQL is what the function is there for. A trusted function runs with the privileges of whoever is calling it, or of its owner if it was created with the clause that says so, exactly like a PL/pgSQL function in the module on [[functions-and-procedures]]. Trusted is about the operating system, not about the data. Nothing about a trusted language stops a function reading or deleting every row the caller may reach.

## Why there is no trusted Python

Perl and Tcl each have two extensions. Python has one.

```console runnable
$ psql -w -d learner -tA -c "select name from pg_available_extensions where name like 'plpython%' order by name"
plpython3u
```

There is no `plpython3`, and never was. The version with a 2 in it is also gone, which is worth seeing because the error for an extension the system does not have is a different error from the refusals above.

```console runnable
$ psql -w -d learner -c "create extension plpython2u"; echo "exit $?"
ERROR:  extension "plpython2u" is not available
HINT:  The extension must first be installed on the system where PostgreSQL is running.
exit 1
```

Not available, with a hint saying the extension has to be installed on the machine first. That is the answer for an extension the server cannot find on disk, and it is what you would get for `plpython3` as well.

Counting the siblings makes the pattern plain.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select a.name, (select count(*) from pg_available_extensions b where b.name = a.name || 'u') as untrusted_sibling from pg_available_extensions a where a.name in ('plperl', 'pltcl', 'plpgsql') order by a.name"
plperl|1
plpgsql|0
pltcl|1
```

Perl and Tcl have an untrusted sibling and PL/pgSQL does not, because PL/pgSQL has no way to reach the operating system in the first place, so there is nothing to take away and no untrusted version to offer. Python is the other extreme. Restricting Python inside one process is not something the language supports: there is no equivalent of Perl's operation mask, the import machinery can be reached in too many ways, and every attempt at a restricted Python interpreter has ended the same way. So PL/Python ships in one form, the unrestricted one, and the consequence is the one the next lesson has to live with: every Python function in a PostgreSQL database was created by a superuser, and anybody who can write one can read any file the server can read.

## The inline handler

A language can be installed and still not be usable in a `DO` block, and the catalogue says which.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select lanname, laninline = 0 as no_inline_handler from pg_language order by oid"
internal|t
c|t
sql|t
plpgsql|f
plperl|f
plperlu|f
```

The three built in rows have no inline handler. The three procedural ones do.

```console runnable
$ psql -w -d learner -c "do 'select 1' language sql"; echo "exit $?"
ERROR:  language "sql" does not support inline code execution
exit 1
```

Which is the error for a language with no inline handler, and `sql` is the surprising one in that list, because a SQL function body is a perfectly good thing to want to run once without naming it. The server has no handler for it, so it says so.

## The validator

The validator is the third function in the language row, and it runs when a function is created.

```console runnable
$ cat bad.sql
create function pl_bad() returns int language plperl as $x$
  return 1 +;
$x$;
```

That body is not Perl. Creating it fails.

```console runnable
$ psql -w -d learner -c "$(cat bad.sql)"; echo "exit $?"
ERROR:  syntax error at line 2, at EOF
Execution of aborted due to compilation errors.
CONTEXT:  compilation of PL/Perl function "pl_bad"
exit 1
```

The message is Perl's compiler complaining, wrapped in a context line naming the function, which is the validator doing its job: the body was compiled at creation so that the error arrives now, when somebody is looking at it, rather than at two in the morning when the function is first called.

The checking can be turned off, and it is worth seeing what that buys.

```console runnable
$ psql -w -d learner -c "set check_function_bodies = off" -c "$(cat bad.sql)" -c "select pl_bad()"; echo "exit $?"
SET
CREATE FUNCTION
ERROR:  syntax error at line 2, at EOF
Execution of aborted due to compilation errors.
CONTEXT:  compilation of PL/Perl function "pl_bad"
exit 1
```

With `check_function_bodies` set to off the create goes through, and the first call produces the same error the create produced before. Nothing was fixed; the error moved. The setting exists so that a restore can load a function whose body refers to something that does not exist yet, and the module on [[backup-and-restore]] is where that matters.

## Who owns a language

The language object has an owner, and the owner can be changed.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select lanname, pg_get_userbyid(lanowner) as owner from pg_language where lanname like 'plperl%' order by lanname"
plperl|pl_app
plperlu|learner
```

```console runnable
$ psql -w -d learner -c "alter language plperlu owner to pl_app"
ALTER LANGUAGE
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select lanname, pg_get_userbyid(lanowner) as owner from pg_language where lanname like 'plperl%' order by lanname"
plperl|pl_app
plperlu|pl_app
```

Both languages now belong to a role that is not a superuser. The owner of a language may drop it and may rename it. The owner of an untrusted language may not write a function in it.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U pl_app -d learner -c "create function pl_app_perlu2() returns int language plperlu as 'return 5;'"; echo "exit $?"
ERROR:  permission denied for language plperlu
exit 1
```

Which is worth saying plainly because it is the last place somebody looks. Ownership of the language is not the test. The test is superuser, every time, for every untrusted language, whoever owns it.

## Dropping one

The language was installed by an extension, so it is held in place by one.

```console runnable
$ psql -w -d learner -c "drop language plperlu"; echo "exit $?"
ERROR:  cannot drop language plperlu because extension plperlu requires it
HINT:  You can drop extension plperlu instead.
exit 1
```

The hint says what to do instead. The extension is the unit, as it was for every object in the module on [[extensions]].

```console runnable
$ psql -w -d learner -c "drop extension plperl"; echo "exit $?"
ERROR:  cannot drop extension plperl because other objects depend on it
DETAIL:  function pl_app_perl() depends on language plperl
function pl_req_t() depends on language plperl
function pl_rows_t() depends on language plperl
function pl_bad() depends on language plperl
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
exit 1
```

Four functions in the database were written in PL/Perl, and the drop names all four. Two of them were written by `pl_app` and two by the superuser, and the dependency does not care.

```console runnable
$ psql -w -d learner -c "drop extension plperl cascade"
NOTICE:  drop cascades to 4 other objects
DETAIL:  drop cascades to function pl_app_perl()
drop cascades to function pl_req_t()
drop cascades to function pl_rows_t()
drop cascades to function pl_bad()
DROP EXTENSION
```

The cascade drops the language, its three C functions and the four functions written in it, and says so. Which is the cost of installing a language and letting people use it: taking it away takes their work with it.

```console runnable
$ psql -w -d learner -tAc "select count(*) from pg_language where lanname like 'plperl%'"
1
```

One Perl language left, the untrusted one.

## The same question in MySQL

MySQL has no procedural language system. A routine body is written in MySQL's own dialect and there is no second choice. What it has instead is a loadable function mechanism, which is C or C plus plus compiled into a shared object and dropped into one directory.

```console runnable
$ mysql learner -e "select @@plugin_dir as plugin_dir; select count(*) as n from mysql.func"
plugin_dir
/usr/lib/mysql/plugin/
n
0
```

The directory is where the server looks, and the table is the register of loadable functions it loads at startup. It is empty, which is the normal state.

A routine created the ordinary way reports its language.

```console runnable
$ mysql learner -e "drop function if exists pl_m1; create function pl_m1() returns int deterministic return 1; select routine_name, external_language, routine_body, is_deterministic from information_schema.routines where routine_schema = 'learner' and routine_name like 'pl#_%' escape '#'"
ROUTINE_NAME	EXTERNAL_LANGUAGE	ROUTINE_BODY	IS_DETERMINISTIC
pl_m1	SQL	SQL	YES
```

The standard view has a column for the external language of a routine, and it says SQL, because that is the only value it can have in MySQL. The body column says the same thing in a different column.

Asking for another language is a syntax error.

```console runnable
$ mysql learner -e "create function pl_m2() returns int language perl deterministic return 1"; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '' at line 1
exit 1
```

The clause exists in the standard and MySQL parses `LANGUAGE SQL` and nothing else, so the parser stops at the word. There is no catalogue to consult and no extension to install: the grammar settles it.

The other mechanism is a different statement.

```console runnable
$ mysql learner -e "create function pl_m3 returns string soname 'nosuch.so'"; echo "exit $?"
ERROR 1126 (HY000) at line 1: Can't open shared library 'nosuch.so' (errno: 11 /usr/lib/mysql/plugin/nosuch.so: cannot open shared object file: No such file or directory)
exit 1
```

That is the loadable function path, and the error is the dynamic loader failing to find the file. A function created that way is a symbol in a shared object, runs inside the server process with no restriction of any kind, and is MySQL's only answer to everything this lesson has been about. There is no trusted form of it, no privilege short of the one that lets a user install it, and no middle ground like PL/Perl.

```console runnable
$ mysql learner -e "select count(*) as n from information_schema.plugins where plugin_type = 'FUNCTION'"
n
0
```

No loadable functions registered as plugins either, which is the modern spelling of the same mechanism.

## And in SQLite

SQLite is a library inside an application, so the question changes shape. Its functions are registered by the application in C, and the ones it has are the ones it was compiled with.

```console runnable
$ sqlite3 pl.db "select count(*) as builtin_functions from pragma_function_list"
211
```

Two hundred and eleven functions, listed through a pragma that can be read as a table. That is the whole set, and SQL cannot add to it.

```console runnable
$ sqlite3 pl.db "create function pl_s1() returns int as 1"; echo "exit $?"
Error: in prepare, near "function": syntax error
  create function pl_s1() returns int as 1
         ^--- error here
exit 1
```

The parser does not know the word in that position. There is no create function statement in SQLite's grammar at all, because there is nowhere to put the body: a function is C code registered through the library's own interface, and an application that wants one writes it in the host language.

There is one loading mechanism, and it is the same shape as MySQL's.

```console runnable
$ sqlite3 pl.db "select load_extension('nosuch.so')"; echo "exit $?"
Error: stepping, nosuch.so.so: cannot open shared object file: No such file or directory
exit 1
```

The engine appended its own suffix and tried to load the file. A SQLite extension is a shared object with a known entry point, loaded by the application or by this one SQL function, and it runs in the application's process with the application's privileges. Every one of the three engines ends in the same place for untrusted code, a shared object loaded into the server process, and only PostgreSQL offers anything between that and no extension language at all.

## Clearing up

The lab leaves nothing behind. The MySQL routine goes first.

```console runnable
$ mysql learner -e "drop function if exists pl_m1"
```

Then the functions, the untrusted language, the role and its grants, and the table.

```console runnable
$ psql -w -d learner -q -c "drop function if exists pl_super_perlu(), pl_read_u(), pl_cwd_u(), pl_bad() cascade" -c "drop extension if exists plperlu cascade" -c "drop owned by pl_app cascade" -c "revoke create on database learner from pl_app" -c "drop role pl_app" -c "drop table pl_t1" 2>/dev/null
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'pl#_%' escape '#') as lab_functions, (select count(*) from pg_roles where rolname = 'pl_app') as lab_roles from pg_language"
4|0|0
```

Four languages, which is the number the database started with, no lab functions and no lab role.

## What to remember

A database has four languages before anybody installs anything, and only two of them are languages a person writes a function body in.

The column that decides who may write a function is `lanpltrusted`, and it is set by the word `TRUSTED` in the statement that created the language, which is in the extension's own script.

A trusted language may be installed by a role that is not a superuser if the extension's control file says `trusted = true` and the role may create objects in the database; an untrusted one needs a superuser, and the two refusals say exactly that.

Only a superuser may create a function in an untrusted language, and that is not a privilege: granting usage on an untrusted language is refused outright, and the privilege functions will tell you the role has usage while the create keeps failing.

Trusted means the body cannot reach the operating system, nothing more; a trusted function still reads and writes every row its caller may reach.

A trusted language refuses some things when the function is created and others when it is called, so a function that was accepted is not a function that will run.

An untrusted function runs inside a server backend as the server's operating system account with the server's working directory, so installing an untrusted language is a decision about the machine.

Python has no trusted form because restricting Python inside one process is not something the language supports, so every PL/Python function in any database was created by a superuser.

A language with no inline handler cannot be used in a `DO` block, and `sql` is one of them.

Dropping the extension that installed a language drops every function written in it, and the refusal lists them first.

MySQL has one language for routines and a shared object for anything else, and SQLite has no create function statement at all.

```quiz
id: tu-q1
question: Which column of pg_language decides whether a role that is not a superuser may create a function in that language?
options:
  - text: lanpltrusted
    correct: true
    explain: A true in that column means the server believes a function body in the language cannot reach anything outside the database, so it checks the usage privilege. A false means it checks for superuser instead.
  - text: lanispl
    why: That column says whether the language is run by a call handler. The sql language has a false in it and is open to everybody.
  - text: lanacl
    why: The privileges column is consulted only for a trusted language. For an untrusted one it cannot even be written to.
  - text: lanplcallfoid
    why: That is the handler function the server calls to run a body. It says nothing about who may write one.
```

```quiz
id: tu-q2
question: A role with no privileges on the database runs create extension plperl and then create extension plperlu. What are the two answers?
options:
  - text: Both are refused, the first saying the role must have create privilege on the database and the second saying it must be a superuser
    correct: true
    explain: The control file of the trusted extension carries a trusted = true line, which makes the missing privilege a grantable one. The untrusted extension has no such line, so there is nothing to grant.
  - text: Both are refused with the same message, because installing a language needs a superuser
    why: The two hints differ, and that difference is the whole point of the trusted line in a control file.
  - text: The first goes through and the second is refused
    why: Only after somebody grants create on the database. With no privileges at all the first is refused too.
  - text: Both go through, because the extensions are on the system
    why: Being on disk is not permission to install. Both statements check the caller first.
```

```quiz
id: tu-q3
question: A superuser runs grant usage on language plperlu to pl_app. What happens?
options:
  - text: The statement is refused, with a detail line saying grant and revoke are not allowed on untrusted languages
    correct: true
    explain: Only a superuser can use an untrusted language, so a privilege on one would be meaningless. The server refuses the statement rather than let somebody believe they have granted something.
  - text: The grant succeeds and pl_app can then create a function in plperlu
    why: There is no privilege that opens an untrusted language. The check the server makes is a test of superuser status.
  - text: The grant succeeds but changes nothing
    why: It does not succeed at all. The statement itself is refused.
  - text: The grant succeeds only if pl_app owns the language
    why: Ownership is not the test either, and the grant is refused whoever the target is.
```

```quiz
id: tu-q4
question: has_language_privilege for a role on plperlu returns true, and the same role cannot create a function in it. Why?
options:
  - text: The privileges column is at its default, which is usage to everybody, and the server tests superuser status before it ever looks at the privilege
    correct: true
    explain: A null privileges column means the default for the object type, and for a language that default is usage granted to public. The untrusted check happens first and does not consult it.
  - text: The function is reporting on the trusted sibling by mistake
    why: It reports on the language it was given. The answer for plperlu really is true.
  - text: The role needs usage and create, and it only has usage
    why: There is no create privilege on a language. Usage is the only one the object has.
  - text: The privilege has been granted but not yet committed
    why: A privilege takes effect in the transaction that granted it. Nothing is pending here.
```

```quiz
id: tu-q5
question: A four line PL/Perl function body opens a file and returns its first line. What does create function report?
options:
  - text: An error saying open is trapped by the operation mask, with a context line naming the compilation of the function
    correct: true
    explain: A trusted PL/Perl body is compiled inside Perl's Safe module with a mask that refuses a list of operations, and the compilation happens when the function is created, so the function never exists.
  - text: Nothing, and the error arrives when the function is called
    why: That is what happens for a module load, which is not a masked operation. An open is caught at compilation.
  - text: Nothing, because the file is readable by the server
    why: Readability is not the question. The trusted language will not compile the operation at all.
  - text: An error saying permission denied for language plperl
    why: That is the refusal for writing a function in a language the caller may not use. Here the caller may use it.
```

```quiz
id: tu-q6
question: What does trusted not protect?
options:
  - text: The data, since a trusted function reads and writes every row its caller may reach
    correct: true
    explain: Trusted is a statement about the operating system. PL/Perl has a function for running SQL and it is not masked, because running SQL is what the function is there for.
  - text: Nothing, since a trusted language is a full sandbox
    why: It is a sandbox against the operating system only. The database is wide open to it.
  - text: The data, because a trusted function always runs as its owner
    why: A function runs as its caller unless it was created with the clause that says otherwise, in either kind of language.
  - text: The server process, because a trusted body can still crash it
    why: A crash in the server process is the risk of a C function, not of a trusted procedural language.
```

```quiz
id: tu-q7
question: Why is there no trusted PL/Python?
options:
  - text: Restricting Python inside one process is not something the language supports, so the extension ships only in its unrestricted form
    correct: true
    explain: There is no equivalent of Perl's operation mask and the import machinery can be reached too many ways, so every attempt at a restricted Python interpreter has failed. The consequence is that every PL/Python function was created by a superuser.
  - text: It exists but is not installed on this machine
    why: The list of available extensions holds one Python entry and its name ends in u. There is no trusted one to install.
  - text: Python 3 removed the restricted execution modules, so the trusted version was dropped
    why: There never was a trusted PL/Python, in either version of the language.
  - text: It is trusted, and the u in the name is only a convention
    why: The u is a convention, but the control file has no trusted line and the catalogue row has a false in it.
```

```quiz
id: tu-q8
question: A DO block with a body in the sql language is refused. What does the message say and why?
options:
  - text: That the language does not support inline code execution, because the sql row has no inline handler
    correct: true
    explain: A DO block is run by the language's inline handler, and the three languages built into the server have none. The catalogue says so in the laninline column.
  - text: That DO requires a procedural language, because sql is not one
    why: The flag that says procedural is a different column, and the message names the missing feature rather than the flag.
  - text: That the body must be a single statement
    why: The number of statements is not the problem. There is nothing to hand the body to.
  - text: Nothing, because a DO block in sql runs the body as a query
    why: The server has no handler for that, so it refuses rather than planning the text.
```

```quiz
id: tu-q9
question: An extension that installed a language is dropped while four functions written in that language exist. What happens?
options:
  - text: The drop is refused and lists all four functions, and a cascade drops the language, its C functions and all four
    correct: true
    explain: Every function in a language depends on the language, and the language is part of the extension, so the ordinary dependency machinery holds the whole chain together and names it in the detail lines.
  - text: The drop goes through and the four functions are left broken
    why: The server does not leave a function pointing at a language that is gone. It refuses or it cascades.
  - text: The language survives the drop because a language cannot belong to an extension
    why: It can, and the dependency rows prove it. Dropping the language on its own is the statement that gets refused.
  - text: Only the functions written by the extension's owner are dropped
    why: The dependency does not record who wrote a function. All four go.
```

```task
id: p-tu-catalogue
title: "The language catalogue and the two ways in"
folder: /home/learner/lab/pl-catalogue
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pl-catalogue
  rm -f /home/learner/lab/pl-catalogue/languages.txt /home/learner/lab/pl-catalogue/control.txt /home/learner/lab/pl-catalogue/installed.txt /home/learner/lab/pl-catalogue/library.txt
goal: |
  Read what a stock database holds, then install a trusted language as a role
  that is not a superuser and watch the untrusted one refuse.

  1. `languages.txt` -- the four rows a stock database has with their two flags,
     the three functions each one names, the owner and privileges and comment of
     each, and what psql lists
  2. `control.txt` -- what is available to install, the two control files side by
     side, and the trusted flag read out of all six
  3. `installed.txt` -- a role with no privileges refused the trusted extension,
     the same role installing it once it may create in the database, the same
     role refused the untrusted one, a superuser installing that, both catalogue
     rows and what psql lists afterwards
  4. `library.txt` -- the six functions behind the two languages with their
     library and symbol, what the trusted extension owns, the word in the shipped
     script that set the flag, the owner line only one of them has, and nothing
     left behind
hints:
  - 'A trusted extension can be installed by a role that may create objects in the database, so one grant is all that stands between the refusal and the install.'
  - 'The control files live beside the scripts under the extension directory, and the only line that differs is the one naming the flag.'
  - 'Both languages point at the same library, so compare the symbol column rather than the file name.'
  - 'Drop both extensions and the role at the end, and prove it with a count of the languages left.'
solution: |
  cd /home/learner/lab/pl-catalogue
  rm -f languages.txt control.txt installed.txt library.txt
  psql -w -q -c "set event_triggers = off" -c "drop extension if exists plperl cascade" -c "drop extension if exists plperlu cascade" 2>/dev/null
  psql -w -q -c "drop owned by va_app cascade" 2>/dev/null
  psql -w -q -c "drop role if exists va_app" 2>/dev/null
  psql -w -q -c "create role va_app login password 'labpass'"
  echo "the languages a stock database has:" > languages.txt
  psql -w -d learner -tA -F '|' -c "select lanname, lanispl, lanpltrusted from pg_language order by oid" >> languages.txt
  echo "the three functions each one names:" >> languages.txt
  psql -w -d learner -tA -F '|' -c "select lanname, lanplcallfoid::regproc::text as handler, laninline::regproc::text as inline, lanvalidator::regproc::text as validator from pg_language order by oid" >> languages.txt
  echo "owner and privileges and comment:" >> languages.txt
  psql -w -d learner -tA -F '|' -c "select lanname, pg_get_userbyid(lanowner) as owner, coalesce(lanacl::text, 'null') as acl, obj_description(oid, 'pg_language') as comment from pg_language order by oid" >> languages.txt
  echo "what psql lists:" >> languages.txt
  psql -w -d learner -c "\dL" >> languages.txt
  echo "what is available to install:" > control.txt
  psql -w -d learner -tA -F '|' -c "select name, default_version, comment from pg_available_extensions where name ~ '^pl' order by name" >> control.txt
  echo "the trusted control file:" >> control.txt
  grep -E '^(comment|module_pathname|superuser|trusted)' /usr/share/postgresql/18/extension/plperl.control >> control.txt
  echo "the untrusted one:" >> control.txt
  grep -E '^(comment|module_pathname|superuser|trusted)' /usr/share/postgresql/18/extension/plperlu.control >> control.txt
  echo "the flag in all six:" >> control.txt
  for X in plpgsql plperl plperlu pltcl pltclu plpython3u; do printf '%s trusted=true lines: %s\n' "$X" "$(grep -c '^trusted = true' /usr/share/postgresql/18/extension/$X.control)"; done >> control.txt
  echo "a role with no privileges installs the trusted one:" > installed.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U va_app -d learner -c "create extension plperl" >> installed.txt 2>&1
  echo "exit $?" >> installed.txt
  echo "with create on the database:" >> installed.txt
  psql -w -q -c "grant create on database learner to va_app"
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U va_app -d learner -c "create extension plperl" >> installed.txt 2>&1
  echo "exit $?" >> installed.txt
  echo "the same role installs the untrusted one:" >> installed.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U va_app -d learner -c "create extension plperlu" >> installed.txt 2>&1
  echo "exit $?" >> installed.txt
  echo "a superuser installs it:" >> installed.txt
  psql -w -d learner -c "create extension plperlu" >> installed.txt 2>&1
  echo "exit $?" >> installed.txt
  echo "the two rows:" >> installed.txt
  psql -w -d learner -tA -F '|' -c "select lanname, lanispl, lanpltrusted, lanplcallfoid::regproc::text as handler, pg_get_userbyid(lanowner) as owner, coalesce(lanacl::text, 'null') as acl from pg_language where lanname like 'plperl%' order by lanname" >> installed.txt
  echo "what psql lists now:" >> installed.txt
  psql -w -d learner -c "\dL" >> installed.txt
  echo "the six functions behind the two languages:" > library.txt
  psql -w -d learner -tA -F '|' -c "select proname, probin, prosrc from pg_proc where proname like 'plperl%' order by proname" >> library.txt
  echo "what the trusted extension owns:" >> library.txt
  psql -w -d learner -tA -F '|' -c "select pg_describe_object(classid, objid, objsubid) as object, deptype from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'plperl') order by 1" >> library.txt
  echo "the word that set the flag:" >> library.txt
  grep -E 'CREATE (TRUSTED )?LANGUAGE' /usr/share/postgresql/18/extension/plperl--1.0.sql /usr/share/postgresql/18/extension/plperlu--1.0.sql >> library.txt
  echo "the owner line the trusted script has:" >> library.txt
  grep -c 'ALTER LANGUAGE' /usr/share/postgresql/18/extension/plperl--1.0.sql /usr/share/postgresql/18/extension/plperlu--1.0.sql >> library.txt
  psql -w -q -c "drop extension plperl cascade" -c "drop extension plperlu cascade" 2>/dev/null
  psql -w -q -c "drop owned by va_app cascade" -c "revoke create on database learner from va_app" -c "drop role va_app" 2>/dev/null
  echo "what is left:" >> library.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_roles where rolname = 'va_app') as lab_roles from pg_language" >> library.txt
checks:
  - name: "the languages a stock database has"
    run: cd /home/learner/lab/pl-catalogue && test -s languages.txt && cat languages.txt
    expect: |
      the languages a stock database has:
      internal|f|f
      c|f|f
      sql|f|t
      plpgsql|t|t
      the three functions each one names:
      internal|-|-|fmgr_internal_validator
      c|-|-|fmgr_c_validator
      sql|-|-|fmgr_sql_validator
      plpgsql|plpgsql_call_handler|plpgsql_inline_handler|plpgsql_validator
      owner and privileges and comment:
      internal|postgres|null|built-in functions
      c|postgres|null|dynamically-loaded C functions
      sql|postgres|null|SQL-language functions
      plpgsql|postgres|null|PL/pgSQL procedural language
      what psql lists:
                            List of languages
        Name   |  Owner   | Trusted |         Description          
      ---------+----------+---------+------------------------------
       plpgsql | postgres | t       | PL/pgSQL procedural language
      (1 row)
  - name: "what the control files say"
    run: cd /home/learner/lab/pl-catalogue && test -s control.txt && cat control.txt
    expect: |
      what is available to install:
      plperl|1.0|PL/Perl procedural language
      plperlu|1.0|PL/PerlU untrusted procedural language
      plpgsql|1.0|PL/pgSQL procedural language
      plpython3u|1.0|PL/Python3U untrusted procedural language
      pltcl|1.0|PL/Tcl procedural language
      pltclu|1.0|PL/TclU untrusted procedural language
      the trusted control file:
      comment = 'PL/Perl procedural language'
      module_pathname = '$libdir/plperl'
      superuser = true
      trusted = true
      the untrusted one:
      comment = 'PL/PerlU untrusted procedural language'
      module_pathname = '$libdir/plperl'
      superuser = true
      the flag in all six:
      plpgsql trusted=true lines: 1
      plperl trusted=true lines: 1
      plperlu trusted=true lines: 0
      pltcl trusted=true lines: 1
      pltclu trusted=true lines: 0
      plpython3u trusted=true lines: 0
  - name: "who could install which"
    run: cd /home/learner/lab/pl-catalogue && test -s installed.txt && cat installed.txt
    expect: |
      a role with no privileges installs the trusted one:
      ERROR:  permission denied to create extension "plperl"
      HINT:  Must have CREATE privilege on current database to create this extension.
      exit 1
      with create on the database:
      CREATE EXTENSION
      exit 0
      the same role installs the untrusted one:
      ERROR:  permission denied to create extension "plperlu"
      HINT:  Must be superuser to create this extension.
      exit 1
      a superuser installs it:
      CREATE EXTENSION
      exit 0
      the two rows:
      plperl|t|t|plperl_call_handler|va_app|null
      plperlu|t|f|plperlu_call_handler|learner|null
      what psql lists now:
                                 List of languages
        Name   |  Owner   | Trusted |              Description               
      ---------+----------+---------+----------------------------------------
       plperl  | va_app   | t       | PL/Perl procedural language
       plperlu | learner  | f       | PL/PerlU untrusted procedural language
       plpgsql | postgres | t       | PL/pgSQL procedural language
      (3 rows)
  - name: "one library and two languages"
    run: cd /home/learner/lab/pl-catalogue && test -s library.txt && cat library.txt
    expect: |
      the six functions behind the two languages:
      plperl_call_handler|$libdir/plperl|plperl_call_handler
      plperl_inline_handler|$libdir/plperl|plperl_inline_handler
      plperl_validator|$libdir/plperl|plperl_validator
      plperlu_call_handler|$libdir/plperl|plperlu_call_handler
      plperlu_inline_handler|$libdir/plperl|plperlu_inline_handler
      plperlu_validator|$libdir/plperl|plperlu_validator
      what the trusted extension owns:
      function plperl_call_handler()|e
      function plperl_inline_handler(internal)|e
      function plperl_validator(oid)|e
      language plperl|e
      the word that set the flag:
      /usr/share/postgresql/18/extension/plperl--1.0.sql:CREATE TRUSTED LANGUAGE plperl
      /usr/share/postgresql/18/extension/plperlu--1.0.sql:CREATE LANGUAGE plperlu
      the owner line the trusted script has:
      /usr/share/postgresql/18/extension/plperl--1.0.sql:1
      /usr/share/postgresql/18/extension/plperlu--1.0.sql:0
      what is left:
      4|0
```

```task
id: p-tu-privileges
title: "Who may write a function, and the grant that is refused"
folder: /home/learner/lab/pl-privileges
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pl-privileges
  rm -f /home/learner/lab/pl-privileges/allowed.txt /home/learner/lab/pl-privileges/refused.txt /home/learner/lab/pl-privileges/grant.txt /home/learner/lab/pl-privileges/inline.txt
goal: |
  Find out what a role that is not a superuser may write, what it may not, and
  why the privilege system has nothing to say about the difference.

  1. `allowed.txt` -- three functions written by a role that is not a superuser,
     the values they return, and the language and trusted flag of each
  2. `refused.txt` -- the same role refused the untrusted language and refused
     the c language, what the closed languages have in common, and the same
     statement by a superuser going through
  3. `grant.txt` -- the refusal a grant of usage on an untrusted language gives,
     what the privilege functions say anyway, and a block of code with no
     function in each of the two languages
  4. `inline.txt` -- which languages have an inline handler, a block in one that
     has none, the body the validator refuses, the same body with the checking
     turned off, and nothing left behind
hints:
  - 'Reach the other role over the loopback with a password, since a local socket connection matches the operating system account instead.'
  - 'The two languages a stock database closes to everybody but a superuser are the two with a false in the trusted column.'
  - 'A privilege function will answer yes for an untrusted language, because the column is at its default and the check the server makes is a different one.'
  - 'Turning off the body checking moves the error to the first call rather than removing it.'
solution: |
  cd /home/learner/lab/pl-privileges
  rm -f allowed.txt refused.txt grant.txt inline.txt bad.sql
  psql -w -q -c "set event_triggers = off" -c "drop extension if exists plperl cascade" -c "drop extension if exists plperlu cascade" 2>/dev/null
  psql -w -q -c "drop owned by vb_app cascade" 2>/dev/null
  psql -w -q -c "drop role if exists vb_app" 2>/dev/null
  psql -w -q -c "create role vb_app login password 'labpass'"
  psql -w -q -c "grant create on schema public to vb_app"
  psql -w -q -c "create extension plperl"
  psql -w -q -c "create extension plperlu"
  cat > bad.sql <<'VBQ'
  create function vb_bad() returns int language plperl as $x$
    return 1 +;
  $x$;
  VBQ
  echo "a role that is not a superuser writes three functions:" > allowed.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U vb_app -d learner -c "create function vb_plpgsql() returns int language plpgsql as 'begin return 1; end'" >> allowed.txt 2>&1
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U vb_app -d learner -c "create function vb_sql() returns int language sql as 'select 2'" >> allowed.txt 2>&1
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U vb_app -d learner -c "create function vb_perl() returns int language plperl as 'return 3;'" >> allowed.txt 2>&1
  echo "exit $?" >> allowed.txt
  echo "and calls them:" >> allowed.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U vb_app -d learner -tA -F '|' -c "select vb_plpgsql(), vb_sql(), vb_perl()" >> allowed.txt
  echo "the language of each:" >> allowed.txt
  psql -w -d learner -tA -F '|' -c "select p.proname, l.lanname, l.lanpltrusted from pg_proc p join pg_language l on l.oid = p.prolang where p.proname like 'vb#_%' escape '#' order by 1" >> allowed.txt
  echo "the same role in the untrusted language:" > refused.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U vb_app -d learner -c "create function vb_perlu() returns int language plperlu as 'return 4;'" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  echo "and in c:" >> refused.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U vb_app -d learner -c "create function vb_c() returns int language c as 'nosuch', 'nosuch'" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  echo "what the two closed languages have in common:" >> refused.txt
  psql -w -d learner -tA -F '|' -c "select lanname, lanpltrusted from pg_language where not lanpltrusted order by oid" >> refused.txt
  echo "the same statement by a superuser:" >> refused.txt
  psql -w -d learner -c "create function vb_super_perlu() returns int language plperlu as 'return 4;'" >> refused.txt 2>&1
  psql -w -d learner -tAc "select vb_super_perlu()" >> refused.txt
  echo "granting usage on the untrusted language:" > grant.txt
  psql -w -d learner -c "grant usage on language plperlu to vb_app" >> grant.txt 2>&1
  echo "exit $?" >> grant.txt
  echo "what the privilege functions say anyway:" >> grant.txt
  psql -w -d learner -tA -F '|' -c "select lanname, coalesce(lanacl::text, 'null') as acl, has_language_privilege('vb_app', lanname, 'usage') as vb_app_has_usage from pg_language where lanname like 'plperl%' order by lanname" >> grant.txt
  echo "a block of code with no function, in the trusted language:" >> grant.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U vb_app -d learner -c "do 'elog(NOTICE, qq(a line from perl));' language plperl" >> grant.txt 2>&1
  echo "exit $?" >> grant.txt
  echo "and in the untrusted one:" >> grant.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U vb_app -d learner -c "do 'elog(NOTICE, qq(a line from perl));' language plperlu" >> grant.txt 2>&1
  echo "exit $?" >> grant.txt
  echo "which languages have an inline handler:" > inline.txt
  psql -w -d learner -tA -F '|' -c "select lanname, laninline = 0 as no_inline_handler from pg_language order by oid" >> inline.txt
  echo "a block in one that has none:" >> inline.txt
  psql -w -d learner -c "do 'select 1' language sql" >> inline.txt 2>&1
  echo "exit $?" >> inline.txt
  echo "the body the validator refuses:" >> inline.txt
  cat bad.sql >> inline.txt
  psql -w -d learner -c "$(cat bad.sql)" >> inline.txt 2>&1
  echo "exit $?" >> inline.txt
  echo "with the checking turned off:" >> inline.txt
  psql -w -d learner -c "set check_function_bodies = off" -c "$(cat bad.sql)" -c "select vb_bad()" >> inline.txt 2>&1
  echo "exit $?" >> inline.txt
  psql -w -q -c "drop function if exists vb_super_perlu(), vb_bad() cascade" -c "drop extension plperl cascade" -c "drop extension plperlu cascade" 2>/dev/null
  psql -w -q -c "drop owned by vb_app cascade" -c "drop role vb_app" 2>/dev/null
  echo "what is left:" >> inline.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'vb#_%' escape '#') as lab_functions, (select count(*) from pg_roles where rolname = 'vb_app') as lab_roles from pg_language" >> inline.txt
checks:
  - name: "what the role may write"
    run: cd /home/learner/lab/pl-privileges && test -s allowed.txt && cat allowed.txt
    expect: |
      a role that is not a superuser writes three functions:
      CREATE FUNCTION
      CREATE FUNCTION
      CREATE FUNCTION
      exit 0
      and calls them:
      1|2|3
      the language of each:
      vb_perl|plperl|t
      vb_plpgsql|plpgsql|t
      vb_sql|sql|t
  - name: "what it may not"
    run: cd /home/learner/lab/pl-privileges && test -s refused.txt && cat refused.txt
    expect: |
      the same role in the untrusted language:
      ERROR:  permission denied for language plperlu
      exit 1
      and in c:
      ERROR:  permission denied for language c
      exit 1
      what the two closed languages have in common:
      internal|f
      c|f
      plperlu|f
      the same statement by a superuser:
      CREATE FUNCTION
      4
  - name: "the grant that cannot be made"
    run: cd /home/learner/lab/pl-privileges && test -s grant.txt && cat grant.txt
    expect: |
      granting usage on the untrusted language:
      ERROR:  language "plperlu" is not trusted
      DETAIL:  GRANT and REVOKE are not allowed on untrusted languages, because only superusers can use untrusted languages.
      exit 1
      what the privilege functions say anyway:
      plperl|null|t
      plperlu|null|t
      a block of code with no function, in the trusted language:
      NOTICE:  a line from perl
      DO
      exit 0
      and in the untrusted one:
      ERROR:  permission denied for language plperlu
      exit 1
  - name: "the inline handler and the validator"
    run: cd /home/learner/lab/pl-privileges && test -s inline.txt && cat inline.txt
    expect: |
      which languages have an inline handler:
      internal|t
      c|t
      sql|t
      plpgsql|f
      plperl|f
      plperlu|f
      a block in one that has none:
      ERROR:  language "sql" does not support inline code execution
      exit 1
      the body the validator refuses:
      create function vb_bad() returns int language plperl as $x$
        return 1 +;
      $x$;
      ERROR:  syntax error at line 2, at EOF
      Execution of aborted due to compilation errors.
      CONTEXT:  compilation of PL/Perl function "vb_bad"
      exit 1
      with the checking turned off:
      SET
      CREATE FUNCTION
      ERROR:  syntax error at line 2, at EOF
      Execution of aborted due to compilation errors.
      CONTEXT:  compilation of PL/Perl function "vb_bad"
      exit 1
      what is left:
      4|0|0
```

```task
id: p-tu-limits
title: "What trusted stops, and what the other engines have"
folder: /home/learner/lab/pl-limits
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pl-limits
  rm -f /home/learner/lab/pl-limits/trapped.txt /home/learner/lab/pl-limits/untrusted.txt /home/learner/lab/pl-limits/reach.txt /home/learner/lab/pl-limits/others.txt
goal: |
  Prove what a trusted language is stopped from doing, what it is not stopped
  from doing, and what MySQL and SQLite offer in place of the whole mechanism.

  1. `trapped.txt` -- a body that reads a file refused in the trusted language,
     a body that starts a program refused the same way, and a body that loads a
     module created and then failing when it is called
  2. `untrusted.txt` -- the same body in the untrusted language with the line it
     reads off the disk, and a function that proves which directory the server
     process is in
  3. `reach.txt` -- a trusted function that counts rows through SQL, the owner of
     the untrusted language changed and still refused a function, the language
     refused on its own, and the extension refused and then dropped with a
     cascade
  4. `others.txt` -- what MySQL keeps for loadable functions and what language a
     routine reports, the refusal another language gives, the one other mechanism
     it has, what SQLite was compiled with and the two refusals it gives, and
     nothing left behind
hints:
  - 'Write the body into a file once and make the untrusted copy with a substitution, so the two differ by one word.'
  - 'Some operations are refused when the function is compiled and others when it is called, so create and then call each one.'
  - 'Running SQL is not a masked operation, because that is what the function is there for.'
  - 'The MySQL clause parses one value and nothing else, and SQLite has no create function statement at all.'
solution: |
  cd /home/learner/lab/pl-limits
  rm -f trapped.txt untrusted.txt reach.txt others.txt trusted.sql untrust.sql rows.sql vc.db
  psql -w -q -c "set event_triggers = off" -c "drop extension if exists plperl cascade" -c "drop extension if exists plperlu cascade" 2>/dev/null
  psql -w -q -c "drop table if exists vc_t1 cascade" 2>/dev/null
  psql -w -q -c "drop owned by vc_app cascade" 2>/dev/null
  psql -w -q -c "drop role if exists vc_app" 2>/dev/null
  psql -w -q -c "create role vc_app login password 'labpass'"
  psql -w -q -c "grant create on schema public to vc_app"
  psql -w -q -c "create extension plperl"
  psql -w -q -c "create extension plperlu"
  psql -w -q -c "create table vc_t1 (id int primary key, note text)"
  psql -w -q -c "insert into vc_t1 select g, 'row ' || g from generate_series(1, 5) g"
  printf 'one line of lab text\n' > /tmp/vc-note.txt
  chmod 644 /tmp/vc-note.txt
  cat > trusted.sql <<'VCA'
  create function vc_read_t() returns text language plperl as $x$
    open my $fh, "<", "/tmp/vc-note.txt" or return "cannot open";
    my $line = <$fh>;
    close $fh;
    return $line;
  $x$;
  VCA
  sed 's/plperl as/plperlu as/; s/vc_read_t/vc_read_u/' trusted.sql > untrust.sql
  cat > rows.sql <<'VCB'
  create function vc_rows_t() returns int language plperl as $x$
    my $r = spi_exec_query("select count(*) as n from vc_t1");
    return $r->{rows}[0]{n};
  $x$;
  VCB
  echo "the body that reads a file:" > trapped.txt
  cat trusted.sql >> trapped.txt
  echo "in the trusted language:" >> trapped.txt
  psql -w -d learner -c "$(cat trusted.sql)" >> trapped.txt 2>&1
  echo "exit $?" >> trapped.txt
  echo "starting a program:" >> trapped.txt
  psql -w -d learner -c "create function vc_sys_t() returns int language plperl as 'return system(q(true));'" >> trapped.txt 2>&1
  echo "exit $?" >> trapped.txt
  echo "loading a module, which is created:" >> trapped.txt
  psql -w -d learner -c "create function vc_req_t() returns text language plperl as 'require Cwd; return q(never reached);'" >> trapped.txt 2>&1
  echo "exit $?" >> trapped.txt
  echo "and then called:" >> trapped.txt
  psql -w -d learner -tAc "select vc_req_t()" >> trapped.txt 2>&1
  echo "exit $?" >> trapped.txt
  echo "the same body in the untrusted language:" > untrusted.txt
  cat untrust.sql >> untrusted.txt
  psql -w -d learner -c "$(cat untrust.sql)" >> untrusted.txt 2>&1
  echo "exit $?" >> untrusted.txt
  echo "what it reads:" >> untrusted.txt
  psql -w -d learner -tAc "select vc_read_u()" >> untrusted.txt
  echo "where the function is running:" >> untrusted.txt
  psql -w -d learner -c "create function vc_cwd_u() returns text language plperlu as 'require Cwd; return Cwd::getcwd();'" >> untrusted.txt 2>&1
  psql -w -d learner -tAc "select vc_cwd_u() = current_setting('data_directory') as reads_the_data_directory" >> untrusted.txt
  echo "what a trusted function may still do:" > reach.txt
  cat rows.sql >> reach.txt
  psql -w -d learner -c "$(cat rows.sql)" >> reach.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select vc_rows_t() as from_perl, (select count(*) from vc_t1) as from_sql" >> reach.txt
  echo "the owner of the untrusted language changed:" >> reach.txt
  psql -w -d learner -c "alter language plperlu owner to vc_app" >> reach.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select lanname, pg_get_userbyid(lanowner) as owner from pg_language where lanname like 'plperl%' order by lanname" >> reach.txt
  echo "the owner writes a function in it:" >> reach.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U vc_app -d learner -c "create function vc_app_perlu() returns int language plperlu as 'return 5;'" >> reach.txt 2>&1
  echo "exit $?" >> reach.txt
  echo "dropping the language on its own:" >> reach.txt
  psql -w -d learner -c "drop language plperlu" >> reach.txt 2>&1
  echo "exit $?" >> reach.txt
  echo "dropping the extension that installed the other one:" >> reach.txt
  psql -w -d learner -c "drop extension plperl" >> reach.txt 2>&1
  echo "exit $?" >> reach.txt
  psql -w -d learner -c "drop extension plperl cascade" >> reach.txt 2>&1
  echo "exit $?" >> reach.txt
  echo "what MySQL offers instead:" > others.txt
  mysql learner -e "select @@plugin_dir as plugin_dir; select count(*) as n from mysql.func" >> others.txt 2>&1
  mysql learner -e "drop function if exists vc_m1; create function vc_m1() returns int deterministic return 1; select routine_name, external_language, routine_body from information_schema.routines where routine_schema = 'learner' and routine_name like 'vc#_%' escape '#'" >> others.txt 2>&1
  echo "asking for another language:" >> others.txt
  mysql learner -e "create function vc_m2() returns int language perl deterministic return 1" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  echo "the one other mechanism it has:" >> others.txt
  mysql learner -e "create function vc_m3 returns string soname 'nosuch.so'" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  mysql learner -e "drop function if exists vc_m1"
  echo "what SQLite has:" >> others.txt
  sqlite3 vc.db "select count(*) as builtin_functions from pragma_function_list" >> others.txt 2>&1
  sqlite3 vc.db "create function vc_s1() returns int as 1" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  sqlite3 vc.db "select load_extension('nosuch.so')" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  psql -w -q -c "drop function if exists vc_read_u(), vc_cwd_u() cascade" -c "drop extension if exists plperlu cascade" -c "drop table vc_t1" 2>/dev/null
  psql -w -q -c "drop owned by vc_app cascade" -c "drop role vc_app" 2>/dev/null
  echo "what is left:" >> others.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'vc#_%' escape '#') as lab_functions, (select count(*) from pg_roles where rolname = 'vc_app') as lab_roles from pg_language" >> others.txt
checks:
  - name: "what the trusted language refuses"
    run: cd /home/learner/lab/pl-limits && test -s trapped.txt && cat trapped.txt
    expect: |
      the body that reads a file:
      create function vc_read_t() returns text language plperl as $x$
        open my $fh, "<", "/tmp/vc-note.txt" or return "cannot open";
        my $line = <$fh>;
        close $fh;
        return $line;
      $x$;
      in the trusted language:
      ERROR:  'open' trapped by operation mask at line 2.
      CONTEXT:  compilation of PL/Perl function "vc_read_t"
      exit 1
      starting a program:
      ERROR:  'system' trapped by operation mask at line 1.
      CONTEXT:  compilation of PL/Perl function "vc_sys_t"
      exit 1
      loading a module, which is created:
      CREATE FUNCTION
      exit 0
      and then called:
      ERROR:  Unable to load Cwd.pm into plperl at line 1.
      CONTEXT:  PL/Perl function "vc_req_t"
      exit 1
  - name: "what the untrusted one does"
    run: cd /home/learner/lab/pl-limits && test -s untrusted.txt && cat untrusted.txt
    expect: |
      the same body in the untrusted language:
      create function vc_read_u() returns text language plperlu as $x$
        open my $fh, "<", "/tmp/vc-note.txt" or return "cannot open";
        my $line = <$fh>;
        close $fh;
        return $line;
      $x$;
      CREATE FUNCTION
      exit 0
      what it reads:
      one line of lab text

      where the function is running:
      CREATE FUNCTION
      t
  - name: "what trusted does not stop"
    run: cd /home/learner/lab/pl-limits && test -s reach.txt && cat reach.txt
    expect: |
      what a trusted function may still do:
      create function vc_rows_t() returns int language plperl as $x$
        my $r = spi_exec_query("select count(*) as n from vc_t1");
        return $r->{rows}[0]{n};
      $x$;
      CREATE FUNCTION
      5|5
      the owner of the untrusted language changed:
      ALTER LANGUAGE
      plperl|learner
      plperlu|vc_app
      the owner writes a function in it:
      ERROR:  permission denied for language plperlu
      exit 1
      dropping the language on its own:
      ERROR:  cannot drop language plperlu because extension plperlu requires it
      HINT:  You can drop extension plperlu instead.
      exit 1
      dropping the extension that installed the other one:
      ERROR:  cannot drop extension plperl because other objects depend on it
      DETAIL:  function vc_req_t() depends on language plperl
      function vc_rows_t() depends on language plperl
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      exit 1
      NOTICE:  drop cascades to 2 other objects
      DETAIL:  drop cascades to function vc_req_t()
      drop cascades to function vc_rows_t()
      DROP EXTENSION
      exit 0
  - name: "what the other engines have"
    run: cd /home/learner/lab/pl-limits && test -s others.txt && cat others.txt
    expect: |
      what MySQL offers instead:
      plugin_dir
      /usr/lib/mysql/plugin/
      n
      0
      ROUTINE_NAME	EXTERNAL_LANGUAGE	ROUTINE_BODY
      vc_m1	SQL	SQL
      asking for another language:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '' at line 1
      exit 1
      the one other mechanism it has:
      ERROR 1126 (HY000) at line 1: Can't open shared library 'nosuch.so' (errno: 11 /usr/lib/mysql/plugin/nosuch.so: cannot open shared object file: No such file or directory)
      exit 1
      what SQLite has:
      211
      Error: in prepare, near "function": syntax error
        create function vc_s1() returns int as 1
               ^--- error here
      exit 1
      Error: stepping, nosuch.so.so: cannot open shared object file: No such file or directory
      exit 1
      what is left:
      4|0|0
```
