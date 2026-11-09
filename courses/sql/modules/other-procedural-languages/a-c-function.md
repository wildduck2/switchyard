---
id: a-c-function
title: A C function
summary: A function written in C, built against the server headers, declared and called, with the three refusals the server gives before it will run one and the price of a crash measured in a cluster of its own.
minutes: 55
objectives:
  - Find the headers, the library directory and the compiler the server was built with
  - Build a shared library and declare a function in it with CREATE FUNCTION
  - Read what the catalogue records about a C function and what it does not
  - Pass text and nulls in and out, and raise a message and an error from C
  - Watch a crash in a C function take down every session in the cluster
  - Say what the other two engines offer instead
---

The four languages before this one all end in the same place. A body in PL/pgSQL or PL/Python or PL/Perl or PL/Tcl is text in the catalogue, handed at run time to a handler, and the handler is a C function in a shared library. This lesson writes the shared library.

There is no handler for C, because C is what a handler is made of. A C function is compiled against the server's own headers, loaded into the backend process, and called through the same function manager that calls every built in function in the database. It is not a sandbox with the walls removed. It is the inside.

Everything in the lesson is measured, including the crash at the end, which happens in a cluster of its own so that nothing else is in the way.

## The languages a stock database has

```console runnable
$ psql -w -d learner -tA -F '|' -c "select lanname, lanpltrusted, lanplcallfoid::regproc::text as handler, laninline::regproc::text as inline, lanvalidator::regproc::text as validator from pg_language order by oid"
internal|f|-|-|fmgr_internal_validator
c|f|-|-|fmgr_c_validator
sql|t|-|-|fmgr_sql_validator
plpgsql|t|plpgsql_call_handler|plpgsql_inline_handler|plpgsql_validator
```

Four rows, and the two at the top are the two nobody writes a body in by hand. The first is for functions compiled into the server binary itself. The second is the one this lesson is about. Both have a false in the trusted column, both have no call handler and no inline handler, and both have a validator, which is the only one of the three functions the server needs for them.

The handler column being empty is the thing to understand before anything else. A PL language has a handler because the server has to hand the body to somebody who understands it. A C function needs nobody, because the symbol in the library is already a function with the signature the function manager calls.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select l.lanname, count(*) as functions from pg_proc p join pg_language l on l.oid = p.prolang where p.pronamespace = 'pg_catalog'::regnamespace group by l.lanname order by l.lanname"
c|89
internal|3263
sql|50
```

Counted over the catalogue schema alone, which is everything a stock database shipped with. Three thousand two hundred and sixty three functions are compiled into the binary, eighty nine are in shared libraries that come with the server, and fifty are bodies of SQL. Every one of the eighty nine is the same kind of object this lesson is about to create.

## What you build against

```console runnable
$ pg_config --includedir-server
/usr/include/postgresql/18/server
```

The server headers. This is a package of its own in most distributions, and on this machine it is already installed.

```console runnable
$ pg_config --pkglibdir
/usr/lib/postgresql/18/lib
```

The library directory, which is where the server looks for a library when a function says it is in one. This matters more than it looks, and there is a section about it below.

```console runnable
$ pg_config --cc
gcc
```

```console runnable
$ pg_config --pgxs
/usr/lib/postgresql/18/lib/pgxs/src/makefiles/pgxs.mk
```

The compiler the server was built with, and the path to the build system the server ships for extensions. The second one is a makefile fragment, and including it in a makefile of four lines is the whole build.

```console runnable
$ gcc --version | sed -n '1p'
gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0
```

```console runnable
$ for H in postgres.h fmgr.h utils/builtins.h varatt.h; do [ -r "$(pg_config --includedir-server)/$H" ] && echo "$H is readable"; done
postgres.h is readable
fmgr.h is readable
utils/builtins.h is readable
varatt.h is readable
```

```console runnable
$ ls -1 "$(pg_config --includedir-server)" | wc -l
68
```

Sixty eight files in the server include directory, four of which are the ones this lesson uses. The first is the one every file starts with, the second declares the function manager, the third has the macros for variable length values, and the fourth has the string functions.

## The smallest function there is

```console runnable
$ cat add1.c
#include "postgres.h"
#include "fmgr.h"

PG_MODULE_MAGIC;

PG_FUNCTION_INFO_V1(lab_add_one);

Datum
lab_add_one(PG_FUNCTION_ARGS)
{
	int32		n = PG_GETARG_INT32(0);

	PG_RETURN_INT32(n + 1);
}
```

Four things, and all four are required.

The two includes bring in the server's own definitions and the function manager. The magic block is a symbol the server reads before it loads anything else from the library, and it is how the server refuses a library built against a different version of itself. The information macro declares what calling convention the function uses, and the server will not call a function without it.

The function itself takes no visible arguments. It takes a structure the function manager fills in, reads the first argument out of it with a macro that knows the argument is a four byte integer, and returns through a macro that knows the result is one too. There is no place in the C file where the types are written down. The types are in the SQL declaration, and the macros in the body have to agree with them, because nothing checks.

```console runnable
$ gcc -fPIC -shared -o add1.so add1.c -I "$(pg_config --includedir-server)" ; echo "exit $?"
exit 0
```

```console runnable
$ ls -1 add1.so
add1.so
```

Two flags and one include path. The first flag makes the code work when it is loaded at an address the compiler did not choose, and the second makes a shared library rather than a program. There is no warning and no output, which for a compiler is the best possible result.

## The server is not you

The obvious next step is to declare the function against the library that was just built, in the directory it was built in.

```console runnable
$ psql -w -d learner -c "create function lab_add_one(int) returns int as '/home/learner/disc/cf2/add1.so', 'lab_add_one' language c strict" 2>&1 | sed -n '1,2p'
ERROR:  could not access file "/home/learner/disc/cf2/add1.so": Permission denied
```

Which is the single most common first failure, and it has nothing to do with the library.

```console runnable
$ stat -c '%U %G %a %n' /home/learner
learner learner 750 /home/learner
```

The home directory is readable by its owner and nobody else, and the server does not run as its owner. A backend runs as the operating system account the server was started as, and that account cannot get into this directory to look at the file. The error is the server saying so.

There are two ways past it. One is to make the directory readable, which is a bad habit to get into. The other is to put the library where the server already looks.

```console runnable
$ sudo install -m 755 add1.so "$(pg_config --pkglibdir)/add1.so" ; stat -c '%U %G %a %n' "$(pg_config --pkglibdir)/add1.so"
root root 755 /usr/lib/postgresql/18/lib/add1.so
```

Installed as root, owned by root, readable by everybody, in the directory the server was built to load libraries from. Putting a file there needs a privilege the database has nothing to do with, which is the first sign that a C function is not only a database decision.

## Declaring it

```console runnable
$ psql -w -d learner -c "create function lab_add_one(int) returns int as '\$libdir/add1', 'lab_add_one' language c strict"
CREATE FUNCTION
```

Two strings after the word AS, where every other language in the course had one. The first is the library and the second is the symbol inside it. The dollar sign and the word that follow it are not a shell variable, they are a placeholder the server expands to the library directory, and writing it that way means the declaration does not name a path that is going to be different on the next machine.

```console runnable
$ psql -w -d learner -tAc "select lab_add_one(41)"
42
```

A function in C, called from SQL, returning the answer.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, l.lanname, p.prosrc as symbol, p.probin as file, p.proisstrict, p.provolatile from pg_proc p join pg_language l on l.oid = p.prolang where proname = 'lab_add_one'"
lab_add_one|c|lab_add_one|$libdir/add1|t|v
```

The catalogue row, which is the same row the module on [[functions-and-procedures]] read for a SQL body, with the two text columns used differently. For a PL function the source column holds the body. Here it holds the symbol, and the binary column holds the library. The language is c, the function is strict because the declaration said so, and the volatility is the default.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select deptype, refclassid::regclass::text as refers_to, (select lanname from pg_language where oid = refobjid) as which_language from pg_depend where objid = 'lab_add_one(int)'::regprocedure"
n|pg_namespace|
```

```console runnable
$ psql -w -d learner -tAc "select count(*) as extensions_it_belongs_to from pg_depend where objid = 'lab_add_one(int)'::regprocedure and deptype = 'e'"
0
```

One dependency row, and it is on the schema the function is in. There is no row pointing at the language, no row pointing at the library, and no extension. Nothing in the database records that the function needs a file on disk, which means nothing in the database can warn anybody when the file goes away. There is a section below that shows exactly what that looks like.

## Who may write one

```console runnable
$ psql -w -q -d learner -c "create role labdev login password 'labpass'" -c "grant create on schema public to labdev" > /dev/null ; echo "a role that may create objects and is not a superuser"
a role that may create objects and is not a superuser
```

A role that may create objects in the database, and is not a superuser. The lesson on trusted and untrusted languages in this module built the same role to make the same point.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U labdev -d learner -c "create function labdev_ok() returns int language plpgsql as 'begin return 1; end'"
CREATE FUNCTION
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U labdev -d learner -c "create function labdev_c(int) returns int as '\$libdir/add1', 'lab_add_one' language c strict" 2>&1 | sed -n '1p'
ERROR:  permission denied for language c
```

In a trusted language it writes a function without being asked twice. In C it is refused, with the message phrased as a privilege refusal.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select has_language_privilege('labdev', 'c', 'usage') as it_says_usage, (select rolsuper from pg_roles where rolname = 'labdev') as it_is_a_superuser"
t|f
```

The privilege it is refused is one it already has, because the privileges column of the language is at its default and the default for a language is usage to everybody. The refusal is not about the privilege. It is a test of superuser status that happens before the privilege is ever consulted, and the role is not a superuser.

```console runnable
$ psql -w -d learner -c "grant usage on language c to labdev" 2>&1 | sed -n '1,2p'
ERROR:  language "c" is not trusted
DETAIL:  GRANT and REVOKE are not allowed on untrusted languages, because only superusers can use untrusted languages.
```

And the grant that would fix it if it were a privilege cannot be written at all. The detail line is the clearest sentence the server has on the subject. C is an untrusted language, the privileges of an untrusted language are not grantable, and only a superuser may use one.

## The build that scales

The compiler line above is fine for one file. A real module has several, and it has to be built with the same flags the server was built with, or it will load and then misbehave in ways that are very hard to find. The server ships a makefile fragment for exactly this.

```console runnable
$ cat Makefile
MODULES = labc
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
```

Four lines. The first names the module, the second names the program that answers questions about this installation, the third asks it where the fragment is, and the fourth includes it. Everything else comes with the fragment.

```console runnable
$ make 2>&1 | awk '{t = ""; for (i = 1; i <= NF; i++) if ($i == "-o") t = $(i + 1); print $1 " -> " t}'
gcc -> labc.o
gcc -> labc.so
/usr/bin/clang-21 -> labc.bc
```

Three commands, summarised here by the program and the file each one produced, because the full command lines are about a thousand characters each. The first compiles the source to an object file with every flag the server uses, the second links the object file into a shared library, and the third is a second compiler producing a bitcode file.

```console runnable
$ ls -1 labc.bc labc.o labc.so
labc.bc
labc.o
labc.so
```

That third file is for the server's just in time compiler, which can inline a function from a module into a query plan if the bitcode is there. It is not needed to call the function, and a module built with the plain compiler line above simply does not get that optimisation.

```console runnable
$ sudo install -m 755 labc.so "$(pg_config --pkglibdir)/labc.so" ; echo "the module is in the library directory"
the module is in the library directory
```

## Text in and text out

```console runnable
$ sed -n '1,8p' labc.c
#include "postgres.h"
#include "fmgr.h"
#include "varatt.h"
#include "utils/builtins.h"
#include <pwd.h>
#include <unistd.h>

PG_MODULE_MAGIC;
```

The includes of the fuller module. The third one is the one to notice, because the macros for variable length values moved into a header of their own and a file that uses them and does not include it fails to compile with a message about an implicit declaration.

```console runnable
$ sed -n '/^PG_FUNCTION_INFO_V1(lab_shout)/,/^}/p' labc.c
PG_FUNCTION_INFO_V1(lab_shout);

Datum
lab_shout(PG_FUNCTION_ARGS)
{
	text	   *t = PG_GETARG_TEXT_PP(0);
	char	   *s = text_to_cstring(t);
	char	   *p;

	for (p = s; *p; p++)
		*p = pg_toupper((unsigned char) *p);
	PG_RETURN_TEXT_P(cstring_to_text(s));
}
```

A text argument is not a C string. It is a structure with a length in front of the bytes, and it is not terminated by a zero. The macro that reads it hands back a pointer to that structure, the function after it copies the bytes into a freshly allocated C string with a terminator, and the function at the end copies a C string back into a new structure of the first kind.

Neither of those allocations is freed anywhere in the body, and neither leaks. Both come out of the memory the server set aside for this call, and the server throws that memory away when the call is over. A body that calls the C library allocator directly, rather than the server's, leaks until the backend exits.

```console runnable
$ psql -w -d learner -c "create function lab_shout(text) returns text as '\$libdir/labc', 'lab_shout' language c strict"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select lab_shout('hello there')"
HELLO THERE
```

```console runnable
$ sed -n '/^PG_FUNCTION_INFO_V1(lab_varsize)/,/^}/p' labc.c
PG_FUNCTION_INFO_V1(lab_varsize);

Datum
lab_varsize(PG_FUNCTION_ARGS)
{
	text	   *t = PG_GETARG_TEXT_PP(0);
	char		buf[80];

	snprintf(buf, sizeof(buf), "total %d bytes, data %d bytes",
			 (int) VARSIZE_ANY(t), (int) VARSIZE_ANY_EXHDR(t));
	PG_RETURN_TEXT_P(cstring_to_text(buf));
}
```

The same structure, read for its own size rather than its contents.

```console runnable
$ psql -w -q -d learner -c "create function lab_varsize(text) returns text as '\$libdir/labc', 'lab_varsize' language c strict" > /dev/null ; psql -w -d learner -tA -F '|' -c "select lab_varsize('hello') as five_letters, lab_varsize(repeat('x', 200)) as two_hundred"
total 9 bytes, data 5 bytes|total 204 bytes, data 200 bytes
```

Five letters arrive as nine bytes, of which four are the length. Two hundred arrive as two hundred and four. That four byte header is why a text column in a table costs more than the characters in it, and the module on [[json-and-documents]] measures the same header from the other side.

## Null, in both directions

```console runnable
$ sed -n '/^PG_FUNCTION_INFO_V1(lab_nullsafe)/,/^}/p' labc.c
PG_FUNCTION_INFO_V1(lab_nullsafe);

Datum
lab_nullsafe(PG_FUNCTION_ARGS)
{
	if (PG_ARGISNULL(0))
		PG_RETURN_TEXT_P(cstring_to_text("the argument was null"));
	PG_RETURN_TEXT_P(cstring_to_text("the argument had a value"));
}
```

A body can be told whether an argument was null, with a macro that asks the structure the function manager filled in rather than looking at the value, because there is no value to look at.

```console runnable
$ psql -w -q -d learner -c "create function lab_nullsafe(text) returns text as '\$libdir/labc', 'lab_nullsafe' language c" > /dev/null ; psql -w -d learner -tA -F '|' -c "select coalesce(lab_shout(null), 'the function was not called') as strict_with_null, lab_nullsafe(null) as not_strict_with_null, lab_nullsafe('x') as not_strict_with_a_value"
the function was not called|the argument was null|the argument had a value
```

Three calls. The first is the strict function from the section above, given null, and the wrapper proves it returned null without ever being entered. The second and third are this one, which is not strict, so it is called in both cases and can tell them apart.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, proisstrict from pg_proc where proname in ('lab_shout', 'lab_nullsafe') order by proname"
lab_nullsafe|f
lab_shout|t
```

Which is the whole difference, in one column. A strict function is never called with a null argument, so its body can read the argument without checking. A function that is not strict has to check, and a body that reads an argument that is null gets whatever happened to be in the structure, which is the single easiest way to crash a backend from C.

## Messages and errors

```console runnable
$ sed -n '/^PG_FUNCTION_INFO_V1(lab_noisy)/,/^}/p' labc.c
PG_FUNCTION_INFO_V1(lab_noisy);

Datum
lab_noisy(PG_FUNCTION_ARGS)
{
	int32		n = PG_GETARG_INT32(0);

	elog(NOTICE, "a notice from C, the argument was %d", n);
	if (n < 0)
		ereport(ERROR,
				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
				 errmsg("the argument must not be negative"),
				 errdetail("it was %d.", n),
				 errhint("pass something above zero.")));
	PG_RETURN_INT32(n);
}
```

Two ways to say something. The first is a macro that takes a level and a format string and the values to put in it, which is the same format string a C program writes to its output, and the same levels the module on [[functions-and-procedures]] sent from PL/pgSQL. The second is the full form, which takes a condition code and a message and a detail line and a hint.

```console runnable
$ psql -w -d learner -c "create function lab_noisy(int) returns int as '\$libdir/labc', 'lab_noisy' language c strict"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select lab_noisy(7)" 2>&1
NOTICE:  a notice from C, the argument was 7
 lab_noisy 
-----------
         7
(1 row)
```

The notice arrives before the row, at the notice level, exactly as it would from any other language.

```console runnable
$ psql -w -d learner -c "select lab_noisy(-1)" 2>&1 ; echo "exit $?"
NOTICE:  a notice from C, the argument was -1
ERROR:  the argument must not be negative
DETAIL:  it was -1.
HINT:  pass something above zero.
exit 1
```

```console runnable
$ psql -w -d learner -c "\set VERBOSITY sqlstate" -c "select lab_noisy(-1)" 2>&1 | grep "ERROR"
ERROR:  22023
```

And the error carries all four parts. The message, the detail, the hint, and a five character condition code that came from the name in the body rather than from a number. That code is what a client branches on, and the module on [[from-application-code]] uses it for exactly that. A C function that raises errors with codes is indistinguishable from a built in one, because a built in one is written the same way.

## What it is running as

```console runnable
$ sed -n '/^PG_FUNCTION_INFO_V1(lab_whoami)/,/^}/p' labc.c
PG_FUNCTION_INFO_V1(lab_whoami);

Datum
lab_whoami(PG_FUNCTION_ARGS)
{
	struct passwd *pw = getpwuid(geteuid());

	PG_RETURN_TEXT_P(cstring_to_text(pw ? pw->pw_name : "unknown"));
}
```

Two functions that have nothing to do with the database. One asks the operating system which account the process is running as, and the other asks it which directory the process is in.

```console runnable
$ psql -w -q -d learner -c "create function lab_whoami() returns text as '\$libdir/labc', 'lab_whoami' language c strict" -c "create function lab_cwd() returns text as '\$libdir/labc', 'lab_cwd' language c strict" > /dev/null ; psql -w -d learner -tA -F '|' -c "select lab_whoami() as the_account, lab_cwd() as the_directory"
postgres|/var/lib/postgresql/18/main
```

```console runnable
$ id -un
learner
```

```console runnable
$ psql -w -d learner -tAc "show data_directory"
/var/lib/postgresql/18/main
```

The account is the one the server runs as, and the directory is the data directory. The account typing the commands is a different one. There is no separate process, no separate account, and nothing between the body and the machine. A C function can read any file that account can read, write any file it can write, open sockets, and start programs, and the lesson on calling out of the database in this module showed what the third of those costs.

This is the same position an untrusted procedural language is in, with one difference. An untrusted language is still running inside an interpreter that will stop at a bad pointer. C is not.

## What the validator checks

The language has no handler but it does have a validator, and the validator runs when the function is created. What it does is load the library and look for the symbol, which catches three mistakes at the moment somebody is looking at them.

```console runnable
$ psql -w -d learner -c "create function lab_nope(int) returns int as '\$libdir/labc', 'lab_nope' language c strict" 2>&1 | sed -n '1p'
ERROR:  could not find function "lab_nope" in file "/usr/lib/postgresql/18/lib/labc.so"
```

A symbol that is not in the library. The library loaded, the symbol was looked for, and the function was not created.

```console runnable
$ psql -w -d learner -c "create function lab_gone(int) returns int as '\$libdir/gone', 'lab_add_one' language c strict" 2>&1 | sed -n '1p'
ERROR:  could not access file "gone": No such file or directory
```

A library that is not there.

```console runnable
$ cat notlib.so
this file is not a shared library at all
```

```console runnable
$ sudo install -m 755 notlib.so "$(pg_config --pkglibdir)/notlib.so" ; psql -w -d learner -c "create function lab_notlib(int) returns int as '\$libdir/notlib', 'lab_add_one' language c strict" 2>&1 | sed -n '1p'
ERROR:  could not load library "/usr/lib/postgresql/18/lib/notlib.so": /usr/lib/postgresql/18/lib/notlib.so: file too short
```

And a file that is there and is not a library. The loader says what it found rather than what it wanted, which here is a file too short to be an object of any kind.

## The magic block

```console runnable
$ cat nomagic.c
#include "postgres.h"
#include "fmgr.h"

PG_FUNCTION_INFO_V1(lab_nomagic);

Datum
lab_nomagic(PG_FUNCTION_ARGS)
{
	PG_RETURN_INT32(1);
}
```

The same minimal function as the first one in the lesson, with the magic block left out. It compiles without a word, because nothing about it is wrong as C.

```console runnable
$ gcc -fPIC -shared -o nomagic.so nomagic.c -I "$(pg_config --includedir-server)" ; sudo install -m 755 nomagic.so "$(pg_config --pkglibdir)/nomagic.so" ; echo "it compiled and it is installed"
it compiled and it is installed
```

```console runnable
$ psql -w -d learner -c "create function lab_nomagic() returns int as '\$libdir/nomagic', 'lab_nomagic' language c strict" 2>&1 | sed -n '1,2p'
ERROR:  incompatible library "/usr/lib/postgresql/18/lib/nomagic.so": missing magic block
HINT:  Extension libraries are required to use the PG_MODULE_MAGIC macro.
```

The server will not load it. The magic block is a structure the server writes into every library built against it, holding the version and a handful of compile time choices that have to match, and a library without one is a library that was built against something else or against nothing. The hint names the macro that puts it there.

This is the check that stops a library built for one major version of the server from being loaded into the next one, which is the single most common way a C extension breaks across an upgrade.

## The information macro

```console runnable
$ cat nov1.c
#include "postgres.h"
#include "fmgr.h"

PG_MODULE_MAGIC;

Datum		lab_nov1(PG_FUNCTION_ARGS);

Datum
lab_nov1(PG_FUNCTION_ARGS)
{
	PG_RETURN_INT32(1);
}
```

This one has the magic block and is missing the other required piece. The declaration above the body is there only to keep the compiler quiet about a function with no prototype.

```console runnable
$ gcc -fPIC -shared -o nov1.so nov1.c -I "$(pg_config --includedir-server)" ; sudo install -m 755 nov1.so "$(pg_config --pkglibdir)/nov1.so" ; echo "it compiled and it is installed"
it compiled and it is installed
```

```console runnable
$ psql -w -d learner -c "create function lab_nov1() returns int as '\$libdir/nov1', 'lab_nov1' language c strict" 2>&1 | sed -n '1,2p'
ERROR:  could not find function information for function "lab_nov1"
HINT:  SQL-callable functions need an accompanying PG_FUNCTION_INFO_V1(funcname).
```

The library loaded and the symbol was found, and the server still refused. What is missing is the small structure the information macro generates beside the function, which says which calling convention the function uses. Without it the server has a pointer to a function and no idea how to call it, and it says so, naming the macro and the exact spelling it expects.

## The checking that cannot be turned off

The module on [[configuration]] has a setting that turns off the checking of function bodies, and the lesson on trusted and untrusted languages in this module used it to create a PL function whose body is not valid. It does not help here.

```console runnable
$ psql -w -d learner -tAc "show check_function_bodies"
on
```

```console runnable
$ psql -w -d learner -c "set check_function_bodies = off" -c "create function lab_nope(int) returns int as '\$libdir/labc', 'lab_nope' language c strict"
SET
ERROR:  could not find function "lab_nope" in file "/usr/lib/postgresql/18/lib/labc.so"
```

The setting was accepted and the function was still refused. For a C function the symbol lookup is the only check there is, and a declaration that passed it is the only declaration worth having, so the validator does it either way.

That is not the same as saying the function cannot break later.

```console runnable
$ sudo mv "$(pg_config --pkglibdir)/add1.so" "$(pg_config --pkglibdir)/add1.away" ; psql -w -d learner -tAc "select lab_add_one(1)" 2>&1 | sed -n '1p'
ERROR:  could not access file "add1": No such file or directory
```

The library was moved aside, and the error moved from creation time to call time. Nothing was dropped, nothing was altered, and the catalogue row is exactly as it was. The dependency section above explains why there was no warning, because there is nothing in the database that knows the file exists.

```console runnable
$ sudo mv "$(pg_config --pkglibdir)/add1.away" "$(pg_config --pkglibdir)/add1.so" ; psql -w -d learner -tAc "select lab_add_one(1)"
2
```

Moved back, and the same call answers. Which means a C function in a database is a declaration plus a file on a disk, and keeping the two together is somebody's job and not the server's. The module on [[backup-and-restore]] has the same problem from the other end, since a dump holds the declaration and not the library.

## What a crash costs

Every section so far has been about a mistake the server catches. This one is about the mistake it cannot.

```console runnable
$ cat crash1.c
#include "postgres.h"
#include "fmgr.h"

PG_MODULE_MAGIC;

PG_FUNCTION_INFO_V1(lab_crash);

Datum
lab_crash(PG_FUNCTION_ARGS)
{
	volatile int *p = NULL;

	*p = 1;
	PG_RETURN_INT32(0);
}
```

Three lines of body. A pointer that is null, a write through it, and a return that is never reached. The pointer is marked volatile only to stop the compiler from noticing and optimising the whole thing away.

```console runnable
$ gcc -fPIC -shared -o crash1.so crash1.c -I "$(pg_config --includedir-server)" ; sudo install -m 755 crash1.so "$(pg_config --pkglibdir)/crash1.so" ; echo "it compiled with no warning at all"
it compiled with no warning at all
```

No warning. As C this is legal and the compiler has no reason to object.

The next part runs in a cluster of its own, on its own port and its own socket, because what it does would reach every session in whichever cluster it ran in.

```console runnable
$ initdb -D /home/learner/disc/cf2/pgdata -U learner --auth=trust > /dev/null 2>&1 ; echo "a cluster of its own, so nothing else is in the way"
a cluster of its own, so nothing else is in the way
```

```console runnable
$ pg_ctl -D /home/learner/disc/cf2/pgdata -l /home/learner/disc/cf2/lab.log -o "-p 9100 -c log_line_prefix= -c shared_buffers=16MB -c unix_socket_directories=/home/learner/disc/cf2" start
waiting for server to start.... done
server started
```

```console runnable
$ psql -w -h /home/learner/disc/cf2 -p 9100 -d postgres -tAc "select current_setting('port') as the_cluster_i_am_in"
9100
```

```console runnable
$ psql -w -q -h /home/learner/disc/cf2 -p 9100 -d postgres -c "create table kept (id int)" -c "insert into kept values (1)" -c "create function lab_crash() returns int as '\$libdir/crash1', 'lab_crash' language c strict" > /dev/null ; echo "one committed row and one function"
one committed row and one function
```

One committed row, so there is something to lose, and the function declared against the library.

```console runnable
$ psql -w -h /home/learner/disc/cf2 -p 9100 -d postgres -c "select pg_sleep(20)" > held.log 2>&1 < /dev/null & HP=$!
```

```console runnable
$ for P2 in 1 2 3 4 5 6 7 8 9 10; do [ "$(psql -w -h /home/learner/disc/cf2 -p 9100 -d postgres -tAc "select count(*) from pg_stat_activity where backend_type = 'client backend' and pid <> pg_backend_pid()")" = "1" ] && break; sleep 0.3; done ; psql -w -h /home/learner/disc/cf2 -p 9100 -d postgres -tAc "select count(*) as other_sessions_in_this_cluster from pg_stat_activity where backend_type = 'client backend' and pid <> pg_backend_pid()"
1
```

A second session, connected and in the middle of a four second wait, which is there to be an innocent bystander.

```console runnable
$ psql -w -h /home/learner/disc/cf2 -p 9100 -d postgres -c "select lab_crash()" 2>&1 | sed -n '1,4p'
server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
connection to server was lost
```

The session that made the call did not get an error. It lost the connection, because the process on the other end of it stopped existing in the middle of a system call.

```console runnable
$ psql -w -h /home/learner/disc/cf2 -p 9100 -d postgres -tAc "select 1" 2>&1 | sed -n '1p'
psql: error: connection to server on socket "/home/learner/disc/cf2/.s.PGSQL.9100" failed: FATAL:  the database system is in recovery mode
```

And a connection attempted a moment later is refused by the postmaster, which is up and is not accepting anybody while it puts the cluster back together. That window is short, since this cluster has almost nothing to replay, so a second attempt a few seconds afterwards simply connects.

```console runnable
$ wait $HP ; cat held.log
WARNING:  terminating connection because of crash of another server process
DETAIL:  The postmaster has commanded this server process to roll back the current transaction and exit, because another server process exited abnormally and possibly corrupted shared memory.
HINT:  In a moment you should be able to reconnect to the database and repeat your command.
server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
connection to server was lost
```

The bystander was told more. Its transaction was rolled back and its process was told to exit, not because of anything it did, but because another process in the same cluster exited abnormally and may have left the shared memory every process uses in an inconsistent state. The postmaster cannot know whether it did, so it assumes it did.

```console runnable
$ for P3 in 1 2 3 4 5 6 7 8 9 10 11 12; do psql -w -h /home/learner/disc/cf2 -p 9100 -d postgres -tAc "select 1" > /dev/null 2>&1 && break; sleep 0.5; done ; echo "the cluster is answering again"
the cluster is answering again
```

```console runnable
$ grep -E "was terminated by signal|Failed process|terminating any other|reinitializing|not properly shut down|redo starts|ready to accept" lab.log | sed -E 's/\(PID [0-9]+\)/(PID <pid>)/; s/at [0-9A-F]+\/[0-9A-F]+/at <lsn>/'
LOG:  database system is ready to accept connections
LOG:  client backend (PID <pid>) was terminated by signal 11: Segmentation fault
DETAIL:  Failed process was running: select lab_crash()
LOG:  terminating any other active server processes
LOG:  all server processes terminated; reinitializing
LOG:  database system was not properly shut down; automatic recovery in progress
LOG:  redo starts at <lsn>
LOG:  database system is ready to accept connections
```

The log, read from the top. The cluster was ready, then a client backend was terminated by signal eleven with the statement it was running named in the detail line, then every other server process was terminated, then everything was torn down and started again, and the cluster came up as if it had been killed rather than stopped, replayed its write ahead log, and reported itself ready. That is a full crash recovery cycle, and for a cluster with real work in it, it is as long as the recovery takes.

```console runnable
$ psql -w -h /home/learner/disc/cf2 -p 9100 -d postgres -tA -F '|' -c "select (select count(*) from kept) as rows_still_there, (select count(*) from pg_proc where proname = 'lab_crash') as the_function_is_still_declared"
1|1
```

Nothing committed was lost. The row is there and the function is still declared, which is the part that catches people out, because the thing that caused the crash is still in the database waiting for the next call.

```console runnable
$ pg_ctl -D /home/learner/disc/cf2/pgdata -m fast stop
waiting for server to shut down.... done
server stopped
```

```console runnable
$ ps -eo args | grep "[p]ostgres -D /home/learner" | wc -l
0
```

The cluster is stopped and nothing of it is left running.

That is the cost, and it is worth stating plainly. A bad pointer in a C function does not raise an error, does not abort a transaction, and does not affect only the session that called it. It takes down every session in the cluster, discards whatever was uncommitted in all of them, and costs a recovery. There is no setting that changes this, no privilege that contains it, and no way to catch it, because there is nothing left to catch it with. A trusted language cannot do this at all. An untrusted language can only do it by trying very hard. C does it by accident.

## The language, the function and the file

```console runnable
$ psql -w -d learner -c "drop language c" 2>&1 | sed -n '1p'
ERROR:  cannot drop language c because it is required by the database system
```

The language cannot be dropped, because the server needs it for the eighty nine functions it shipped with.

```console runnable
$ psql -w -d learner -c "drop function lab_add_one(int)" ; ls -1 add1.so ; ls -1 "$(pg_config --pkglibdir)/add1.so"
DROP FUNCTION
add1.so
/usr/lib/postgresql/18/lib/add1.so
```

The function can be dropped, and dropping it does nothing to the file. The library is still in the build directory and still in the library directory, which is the same asymmetry as the last section from the other side. The declaration and the file are two separate things, and the database only ever owned one of them.

Packaging the library as an extension is what joins them, and the module on [[extensions]] is about exactly that. An extension is a control file and a script that run the declarations, and the dependency rows it creates are what makes the function belong to something. Most of the modules in the module on [[the-supplied-modules]] are a shared library and a script of declarations, which is to say they are this lesson with a name on it.

## The same question in MySQL

```console runnable
$ mysql learner -e "select @@plugin_dir; select count(*) as loadable_functions from mysql.func; select count(*) as components from mysql.component"
@@plugin_dir
/usr/lib/mysql/plugin/
loadable_functions
0
components
0
```

A directory the server looks in, a table of loadable functions, and a table of components. Both tables are empty, which is the normal state of a stock installation.

```console runnable
$ mysql learner -e "create function lab_add_one returns integer soname 'add1.so'" 2>&1 | sed -n '1p'
ERROR 1126 (HY000) at line 1: Can't open shared library 'add1.so' (errno: 11 /usr/lib/mysql/plugin/add1.so: cannot open shared object file: No such file or directory)
```

A loadable function is declared with the name of a shared object rather than a path, and the server looks for it in that one directory. The error is the dynamic loader failing to find the file, reported with the name it was given.

```console runnable
$ mysql learner -e "create function labm() returns int language c no sql return 1" 2>&1 | sed -n '1p'
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '' at line 1
```

And there is no way to write the body in C instead. The clause exists in the grammar, it parses one value, and anything else is a syntax error, exactly as it was for the other three languages earlier in this module.

```console runnable
$ [ -r /usr/include/mysql/mysql.h ] && echo "the mysql headers are here" || echo "there are no mysql headers on this machine"
there are no mysql headers on this machine
```

There are no headers on this machine to build against either, which is the ordinary state of a machine with a database server on it and no intention of extending it. The mechanism in MySQL is the same shape as this lesson, with a different set of macros and no magic block.

## And in SQLite

```console runnable
$ sqlite3 cf.db "select count(*) as compiled_in_functions from pragma_function_list"
211
```

Two hundred and eleven functions, all of them compiled into the library.

```console runnable
$ sqlite3 cf.db ".load ./add1"
Error: ./add1.so: undefined symbol: sqlite3_add_init
```

The loading mechanism is a command in the shell and a function in SQL, and both do the same thing. The library offered here is the one built for the other server, and the engine loaded it quite happily and then looked for an entry point named after the file. It is a real shared library, it just has nothing SQLite wants in it.

```console runnable
$ sqlite3 cf.db "select load_extension('./add1.so')" 2>&1 | sed -n '1p'
Error: stepping, ./add1.so: undefined symbol: sqlite3_add_init
```

The same from SQL, with the error arriving while the statement runs.

```console runnable
$ [ -r /usr/include/sqlite3ext.h ] && echo "the sqlite headers are here" || echo "there are no sqlite headers on this machine either"
there are no sqlite headers on this machine either
```

And nothing to build a real one against. Which is the whole story for SQLite in one line, because the engine is a library inside somebody's program, and the natural way to add a C function to it is to add the function to that program. There is nowhere in the database file to put a declaration, and the module on [[other-engines]] says the same thing about everything else that lives outside the file.

## Clearing up

```console runnable
$ psql -w -q -d learner -c "drop function lab_shout(text)" -c "drop function lab_varsize(text)" -c "drop function lab_nullsafe(text)" -c "drop function lab_noisy(int)" -c "drop function lab_whoami()" -c "drop function lab_cwd()" -c "drop owned by labdev cascade" -c "drop role labdev" > /dev/null ; echo "every function and the role are gone"
every function and the role are gone
```

```console runnable
$ sudo rm -f "$(pg_config --pkglibdir)/add1.so" "$(pg_config --pkglibdir)/labc.so" "$(pg_config --pkglibdir)/nomagic.so" "$(pg_config --pkglibdir)/nov1.so" "$(pg_config --pkglibdir)/notlib.so" "$(pg_config --pkglibdir)/crash1.so" "$(pg_config --pkglibdir)/add1.away" ; echo "and so are the six libraries"
and so are the six libraries
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'lab#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_roles where rolname = 'labdev') as lab_roles from pg_language"
4|0|0
```

Four languages, no lab functions, no lab roles.

## What to remember

A C function has no handler because C is what a handler is made of. The language row has no call handler and no inline handler, only a validator, and the eighty nine C functions a stock database ships with are the same kind of object as anything you build.

The four required pieces of a source file are the server headers, the function manager header, the magic block and the information macro. The last two are what the server checks before it will call anything.

The declaration names a library and a symbol, in two strings after the word AS, and the library placeholder expands to the directory the server was built to load from.

The server runs as its own operating system account, so a library in a private home directory cannot be read at all. Installing it where the server looks needs root, which is the first sign that a C function is not only a database decision.

The catalogue records the symbol in the source column and the library in the binary column, and records no dependency on the file. Move the file and the function fails at the next call with nothing anywhere having warned you.

A text argument is a length followed by bytes, with a four byte header, and is not a C string. The server's own allocator is freed when the call ends and the C library's is not.

A strict function is never entered with a null argument. A function that is not strict must ask, with the macro that reads the call structure rather than the value.

Messages and errors from C reach the client exactly as they do from any other language, with a condition code that comes from a name rather than a number.

The setting that skips the checking of function bodies does not skip the symbol lookup, because for a C function the symbol lookup is the only check there is.

A bad pointer in a C function crashes the backend, which makes the postmaster terminate every other session in the cluster and run a crash recovery. Committed data survives and the function is still declared afterwards.

The language cannot be dropped and the function can, and dropping the function leaves the file exactly where it was. Joining the two together is what an extension is for.

MySQL has the same mechanism with a different set of macros and one directory to put the object in, and no way to write a routine body in C. SQLite loads a library through a command or a function, looks for an entry point named after the file, and otherwise expects the program holding the library to add its own functions.

```quiz
id: cf-q1
question: Why does the C language row have no call handler?
options:
  - text: Because a symbol in a shared library is already a function the function manager can call
    correct: true
    explain: A PL language needs a handler because the body is text and somebody has to understand it. A C function is compiled against the server headers and reached through the same function manager that reaches every built in function, so there is nothing to hand it to. The only one of the three functions the language needs is the validator, which checks the symbol exists.
  - text: Because C functions are run by the operating system rather than by the server
    why: They run inside the backend process, as part of the statement. There is no separate process anywhere.
  - text: Because the handler for C is compiled into the server and so does not need a catalogue row
    why: The catalogue row would name it if there were one. The column is empty because no handler is involved at all.
  - text: Because a C function is always part of an extension, which supplies its own handler
    why: A C function needs no extension, and an extension supplies declarations rather than a handler.
```

```quiz
id: cf-q2
question: A role that may create objects, and is not a superuser, is refused a C function. What does reading its privileges on the language say?
options:
  - text: That it has usage, because the privileges are at their default and the default is usage to everybody
    correct: true
    explain: The refusal is not about the privilege. It is a test of superuser status that happens before the privilege is consulted, so the privilege function says yes to a role that cannot write a single function. The grant that would fix a real privilege problem cannot even be written, because grants are not allowed on an untrusted language.
  - text: That it has no usage, which is what the refusal was about
    why: It has usage. That is exactly why reading the privilege is not reading the answer.
  - text: That the privileges are unset, which means nobody has usage
    why: A null privileges column means the default, and for a language the default is usage to everybody.
  - text: That it has usage on C but not on the library the function is in
    why: There is no privilege on a library. Libraries are files and the file system decides who reads them.
```

```quiz
id: cf-q3
question: Declaring a function against a library in the builder's own home directory fails with a permission error. Why?
options:
  - text: Because the backend runs as the account the server was started as, and that account cannot get into a private home directory
    correct: true
    explain: A home directory is readable by its owner and nobody else, and the server does not run as its owner. The fix is to install the library where the server already looks, which needs root, and that is the first sign that a C function is not only a database decision.
  - text: Because the server refuses to load a library from outside its own library directory
    why: It will load an absolute path quite happily. The refusal came from the file system, not from a policy.
  - text: Because the library was built by a different compiler than the server
    why: That gives a different error about a magic block, and only after the file is readable.
  - text: Because a C function must always be declared with the library placeholder
    why: The placeholder is a convenience so the declaration does not name a machine specific path. An absolute path works when the server can read it.
```

```quiz
id: cf-q4
question: What are the two strings after the word AS in a C function declaration?
options:
  - text: The library and the symbol inside it
    correct: true
    explain: Every other language in the course puts one string there, which is the body. Here the first names the shared library, written either as an absolute path or with the placeholder that expands to the server library directory, and the second names the symbol the function manager will call.
  - text: The symbol and the library it is in, in that order
    why: The order is the other way round. The library comes first and the symbol second, and the catalogue keeps them in the binary and source columns respectively.
  - text: The source file and the function name
    why: The server never sees the source. It loads a compiled library.
  - text: The library and the calling convention
    why: The calling convention comes from the information macro inside the library, not from the declaration.
```

```quiz
id: cf-q5
question: The library is moved aside after the function is created. What happens, and why was there no warning?
options:
  - text: The next call fails, because the catalogue records no dependency on the file
    correct: true
    explain: The only dependency row a C function has is on its schema. Nothing in the database knows the file exists, so nothing can warn when it goes away, and the declaration stays exactly as it was. Keeping the declaration and the file together is somebody's job and not the server's, which is what packaging the library as an extension is for.
  - text: The function is dropped automatically, because its library is gone
    why: Nothing is dropped. The catalogue row is untouched and the failure arrives at the next call.
  - text: The function keeps working, because the library was loaded into the backend when it was created
    why: A library is loaded per session, so a new session has nothing loaded and goes looking for the file.
  - text: The server refuses to start until the file is back
    why: The server has no list of libraries to check at startup. It looks for one when a function needs it.
```

```quiz
id: cf-q6
question: What does the magic block in a library do?
options:
  - text: It records the version and the compile time choices the library was built with, so the server can refuse a library built against something else
    correct: true
    explain: The server reads it before it loads anything else, and a library without one is refused with a hint naming the macro. This is the check that stops a library built for one major version being loaded into the next, which is the most common way a C extension breaks across an upgrade.
  - text: It tells the server which calling convention the functions use
    why: That is the information macro, which is generated beside each function rather than once per library.
  - text: It registers the library's functions with the server so they can be called
    why: Functions are registered by CREATE FUNCTION. The magic block says nothing about which functions exist.
  - text: It is a checksum the server uses to detect a corrupted library file
    why: There is no checksum. A corrupted file fails in the loader with its own message.
```

```quiz
id: cf-q7
question: A library has the magic block but one function is missing the information macro. When is that caught?
options:
  - text: At creation, when the validator loads the library and cannot find the structure beside the symbol
    correct: true
    explain: The library loads and the symbol is found, and the server still refuses, because without that small structure it has a pointer to a function and no idea how to call it. The hint names the macro and the exact spelling it expects, which is the function name in brackets.
  - text: At the first call, since nothing about the declaration is wrong
    why: The validator runs at creation and looks for the information as well as the symbol, so the function is never created.
  - text: At compile time, because the macro is required by the headers
    why: It compiles without a word. Nothing about the missing macro is wrong as C.
  - text: Never, and the function returns a meaningless value
    why: The server will not call a function whose convention it does not know. It refuses rather than guessing.
```

```quiz
id: cf-q8
question: What does the setting that skips the checking of function bodies do for a C function?
options:
  - text: Nothing, because the symbol lookup is the only check there is and the validator does it either way
    correct: true
    explain: The setting exists so a restore can load a PL body that refers to something not yet created. For a C function there is no body to check, only a library and a symbol, so skipping the lookup would leave a declaration not worth having. Setting it off and creating a function against a symbol that is not there gives the same refusal.
  - text: It allows the function to be created and moves the error to the first call
    why: That is what happens for a PL body. The C function is still refused at creation.
  - text: It skips the magic block check as well
    why: The magic block is read by the loader every time the library is loaded, whatever that setting says.
  - text: It is not allowed to be set when a C function is being created
    why: The setting is accepted. It simply changes nothing here.
```

```quiz
id: cf-q9
question: A C function writes through a null pointer. What does it cost?
options:
  - text: Every session in the cluster is terminated and the cluster runs a crash recovery, while committed data survives
    correct: true
    explain: The calling session loses its connection rather than getting an error, and the postmaster terminates every other backend because the one that died may have left the shared memory in an inconsistent state. The cluster tears itself down, replays its write ahead log and comes back. Nothing committed is lost, and the function that caused it is still declared, waiting for the next call.
  - text: Only the calling session is lost, with the error reported to it as an ordinary failure
    why: The calling session gets no error at all, and it is not the only one lost. Every backend in the cluster is terminated.
  - text: The transaction is aborted and the session carries on, as it would for any other error
    why: There is nothing left to abort the transaction with. The process stopped existing in the middle of a system call.
  - text: The whole cluster is lost, including the committed rows, because shared memory was corrupted
    why: Committed data survives, because it is in the write ahead log. The recovery is what replays it.
```

```task
id: p-cf-basics
title: "The language with no handler, and who may use it"
folder: /home/learner/lab/c-basics
timeout: 300
setup: |
  mkdir -p /home/learner/lab/c-basics
  cd /home/learner/lab/c-basics
  rm -f languages.txt build.txt declared.txt privileges.txt za.so
  psql -w -q -d learner -c "drop function if exists za_add_one(int)" > /dev/null 2>&1 || true
  psql -w -q -d learner -c "drop owned by zadev cascade" -c "drop role zadev" > /dev/null 2>&1 || true
  sudo rm -f "$(pg_config --pkglibdir)/za.so"
  cat > za.c <<'ZA1'
  #include "postgres.h"
  #include "fmgr.h"

  PG_MODULE_MAGIC;

  PG_FUNCTION_INFO_V1(za_add_one);

  Datum
  za_add_one(PG_FUNCTION_ARGS)
  {
  	int32		n = PG_GETARG_INT32(0);

  	PG_RETURN_INT32(n + 1);
  }
  ZA1
goal: |
  A two line C function is already in the folder. Build it, get it in front of
  the server, and find out who is allowed to declare one.

  1. `languages.txt` -- the four languages a stock database has with the three
     functions each one names, and the catalogue functions each one holds
  2. `build.txt` -- the source and the build, the refusal a library in your own
     home directory gives, who owns that directory, and the library installed
     where the server looks
  3. `declared.txt` -- the declaration and the call, what the catalogue kept,
     and what the function depends on
  4. `privileges.txt` -- a role that may create objects refused a C function,
     what its privileges say anyway, the grant that cannot be written, and
     nothing left behind
hints:
  - 'The server reaches a C function through the same function manager it reaches a built in function through, so there is no handler to name.'
  - 'The backend runs as the account the server was started as, which is not the account that owns your home directory.'
  - 'Installing a library where the server looks takes root, and pg_config says where that is.'
  - 'Read the privilege with has_language_privilege before deciding what the refusal was about.'
solution: |
  cd /home/learner/lab/c-basics
  rm -f languages.txt build.txt declared.txt privileges.txt
  echo "the four languages a stock database has:" >> languages.txt
  psql -w -d learner -tA -F '|' -c "select lanname, lanpltrusted, lanplcallfoid::regproc::text as handler, laninline::regproc::text as inline, lanvalidator::regproc::text as validator from pg_language order by oid" >> languages.txt
  echo "the catalogue functions each one holds:" >> languages.txt
  psql -w -d learner -tA -F '|' -c "select l.lanname, count(*) as functions from pg_proc p join pg_language l on l.oid = p.prolang where p.pronamespace = 'pg_catalog'::regnamespace group by l.lanname order by l.lanname" >> languages.txt
  echo "the source:" >> build.txt
  cat za.c >> build.txt
  echo "the build:" >> build.txt
  gcc -fPIC -shared -o za.so za.c -I "$(pg_config --includedir-server)" ; echo "exit $?" >> build.txt
  ls -1 za.so >> build.txt
  echo "declared against the home directory:" >> build.txt
  psql -w -d learner -c "create function za_add_one(int) returns int as '/home/learner/lab/c-basics/za.so', 'za_add_one' language c strict" >> build.txt 2>&1
  echo "who owns that directory:" >> build.txt
  stat -c '%U %G %a %n' /home/learner >> build.txt
  echo "installed where the server looks:" >> build.txt
  sudo install -m 755 za.so "$(pg_config --pkglibdir)/za.so"
  stat -c '%U %G %a %n' "$(pg_config --pkglibdir)/za.so" >> build.txt
  echo "the declaration:" >> declared.txt
  psql -w -d learner -c "create function za_add_one(int) returns int as '\$libdir/za', 'za_add_one' language c strict" >> declared.txt 2>&1
  echo "the call:" >> declared.txt
  psql -w -d learner -tAc "select za_add_one(41) as forty_two" >> declared.txt
  echo "what the catalogue kept:" >> declared.txt
  psql -w -d learner -tA -F '|' -c "select p.proname, l.lanname, p.prosrc as symbol, p.probin as file, p.proisstrict from pg_proc p join pg_language l on l.oid = p.prolang where p.proname = 'za_add_one'" >> declared.txt
  echo "what it depends on:" >> declared.txt
  psql -w -d learner -tA -F '|' -c "select deptype, refclassid::regclass::text as refers_to from pg_depend where objid = 'za_add_one(int)'::regprocedure" >> declared.txt
  echo "and the extensions it belongs to:" >> declared.txt
  psql -w -d learner -tAc "select count(*) as extensions from pg_depend where objid = 'za_add_one(int)'::regprocedure and deptype = 'e'" >> declared.txt
  psql -w -q -d learner -c "create role zadev login password 'labpass'" -c "grant create on schema public to zadev" > /dev/null
  echo "a role that may create objects and is not a superuser:" >> privileges.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U zadev -d learner -c "create function zadev_ok() returns int language plpgsql as 'begin return 1; end'" >> privileges.txt 2>&1
  echo "and the same role asked for a C function:" >> privileges.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U zadev -d learner -c "create function zadev_c(int) returns int as '\$libdir/za', 'za_add_one' language c strict" 2>&1 | sed -n '1p' >> privileges.txt
  echo "what its privileges say anyway:" >> privileges.txt
  psql -w -d learner -tA -F '|' -c "select has_language_privilege('zadev', 'c', 'usage') as it_says_usage, (select rolsuper from pg_roles where rolname = 'zadev') as it_is_a_superuser" >> privileges.txt
  echo "the grant that would fix a privilege problem:" >> privileges.txt
  psql -w -d learner -c "grant usage on language c to zadev" 2>&1 | sed -n '1,2p' >> privileges.txt
  psql -w -q -d learner -c "drop function za_add_one(int)" -c "drop owned by zadev cascade" -c "drop role zadev" > /dev/null
  sudo rm -f "$(pg_config --pkglibdir)/za.so"
  echo "what is left:" >> privileges.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'za%' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_roles where rolname = 'zadev') as lab_roles from pg_language" >> privileges.txt
checks:
  - name: "the four languages and their functions"
    run: cd /home/learner/lab/c-basics && test -s languages.txt && cat languages.txt
    expect: |
      the four languages a stock database has:
      internal|f|-|-|fmgr_internal_validator
      c|f|-|-|fmgr_c_validator
      sql|t|-|-|fmgr_sql_validator
      plpgsql|t|plpgsql_call_handler|plpgsql_inline_handler|plpgsql_validator
      the catalogue functions each one holds:
      c|89
      internal|3263
      sql|50
  - name: "the build, and where the library has to live"
    run: cd /home/learner/lab/c-basics && test -s build.txt && cat build.txt
    expect: |
      the source:
      #include "postgres.h"
      #include "fmgr.h"

      PG_MODULE_MAGIC;

      PG_FUNCTION_INFO_V1(za_add_one);

      Datum
      za_add_one(PG_FUNCTION_ARGS)
      {
      	int32		n = PG_GETARG_INT32(0);

      	PG_RETURN_INT32(n + 1);
      }
      the build:
      exit 0
      za.so
      declared against the home directory:
      ERROR:  could not access file "/home/learner/lab/c-basics/za.so": Permission denied
      who owns that directory:
      learner learner 750 /home/learner
      installed where the server looks:
      root root 755 /usr/lib/postgresql/18/lib/za.so
  - name: "the declaration and what it depends on"
    run: cd /home/learner/lab/c-basics && test -s declared.txt && cat declared.txt
    expect: |
      the declaration:
      CREATE FUNCTION
      the call:
      42
      what the catalogue kept:
      za_add_one|c|za_add_one|$libdir/za|t
      what it depends on:
      n|pg_namespace
      and the extensions it belongs to:
      0
  - name: "who may write one"
    run: cd /home/learner/lab/c-basics && test -s privileges.txt && cat privileges.txt
    expect: |
      a role that may create objects and is not a superuser:
      CREATE FUNCTION
      and the same role asked for a C function:
      ERROR:  permission denied for language c
      what its privileges say anyway:
      t|f
      the grant that would fix a privilege problem:
      ERROR:  language "c" is not trusted
      DETAIL:  GRANT and REVOKE are not allowed on untrusted languages, because only superusers can use untrusted languages.
      what is left:
      4|0|0
```

```task
id: p-cf-values
title: "Values, messages and the four refusals"
folder: /home/learner/lab/c-values
timeout: 300
setup: |
  mkdir -p /home/learner/lab/c-values
  cd /home/learner/lab/c-values
  rm -f text.txt nulls.txt messages.txt refusals.txt zb.so zb.o zb.bc nomagic.so nov1.so
  psql -w -q -d learner -c "drop function if exists zb_shout(text)" -c "drop function if exists zb_varsize(text)" -c "drop function if exists zb_nullsafe(text)" -c "drop function if exists zb_noisy(int)" > /dev/null 2>&1 || true
  sudo rm -f "$(pg_config --pkglibdir)/zb.so" "$(pg_config --pkglibdir)/nomagic.so" "$(pg_config --pkglibdir)/nov1.so" "$(pg_config --pkglibdir)/notlib.so"
  cat > zb.c <<'ZB1'
  #include "postgres.h"
  #include "fmgr.h"
  #include "varatt.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  PG_FUNCTION_INFO_V1(zb_shout);

  Datum
  zb_shout(PG_FUNCTION_ARGS)
  {
  	text	   *t = PG_GETARG_TEXT_PP(0);
  	char	   *s = text_to_cstring(t);
  	char	   *p;

  	for (p = s; *p; p++)
  		*p = pg_toupper((unsigned char) *p);
  	PG_RETURN_TEXT_P(cstring_to_text(s));
  }

  PG_FUNCTION_INFO_V1(zb_varsize);

  Datum
  zb_varsize(PG_FUNCTION_ARGS)
  {
  	text	   *t = PG_GETARG_TEXT_PP(0);
  	char		buf[80];

  	snprintf(buf, sizeof(buf), "total %d bytes, data %d bytes",
  			 (int) VARSIZE_ANY(t), (int) VARSIZE_ANY_EXHDR(t));
  	PG_RETURN_TEXT_P(cstring_to_text(buf));
  }

  PG_FUNCTION_INFO_V1(zb_nullsafe);

  Datum
  zb_nullsafe(PG_FUNCTION_ARGS)
  {
  	if (PG_ARGISNULL(0))
  		PG_RETURN_TEXT_P(cstring_to_text("the argument was null"));
  	PG_RETURN_TEXT_P(cstring_to_text("the argument had a value"));
  }

  PG_FUNCTION_INFO_V1(zb_noisy);

  Datum
  zb_noisy(PG_FUNCTION_ARGS)
  {
  	int32		n = PG_GETARG_INT32(0);

  	elog(NOTICE, "a notice from C, the argument was %d", n);
  	if (n < 0)
  		ereport(ERROR,
  				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
  				 errmsg("the argument must not be negative"),
  				 errdetail("it was %d.", n),
  				 errhint("pass something above zero.")));
  	PG_RETURN_INT32(n);
  }
  ZB1
  cat > Makefile <<'ZB2'
  MODULES = zb
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  ZB2
  cat > nomagic.c <<'ZB3'
  #include "postgres.h"
  #include "fmgr.h"

  PG_FUNCTION_INFO_V1(zb_nomagic);

  Datum
  zb_nomagic(PG_FUNCTION_ARGS)
  {
  	PG_RETURN_INT32(1);
  }
  ZB3
  cat > nov1.c <<'ZB4'
  #include "postgres.h"
  #include "fmgr.h"

  PG_MODULE_MAGIC;

  Datum		zb_nov1(PG_FUNCTION_ARGS);

  Datum
  zb_nov1(PG_FUNCTION_ARGS)
  {
  	PG_RETURN_INT32(1);
  }
  ZB4
  echo "this file is not a shared library at all" > notlib.so
goal: |
  Four bodies and a makefile are already in the folder. Build them the way an
  extension is built, then find the edges of the calling convention.

  1. `text.txt` -- the makefile and the three files it builds, the body that
     takes text and returns it, and what a text argument really is
  2. `nulls.txt` -- a strict function and one that checks for itself, both given
     null, and what the catalogue says about each
  3. `messages.txt` -- a notice and then a row, a value the body refuses with
     its detail and hint, and the same refusal as a code alone
  4. `refusals.txt` -- the four things the validator will not accept, the
     setting that does not help, and nothing left behind
hints:
  - 'A makefile of four lines is enough: name the module, point at pg_config and include the build rules it prints.'
  - 'A text value is not a C string, so ask the varlena macros for the total size and the size without the header.'
  - 'A strict function is not entered at all when an argument is null, so the body that checks is the one that is not strict.'
  - 'Read every hint the server gives: two of the four refusals name the macro that is missing.'
solution: |
  cd /home/learner/lab/c-values
  rm -f text.txt nulls.txt messages.txt refusals.txt
  echo "the makefile:" >> text.txt
  cat Makefile >> text.txt
  echo "what it builds:" >> text.txt
  make 2>&1 | awk '{t = ""; for (i = 1; i <= NF; i++) if ($i == "-o") t = $(i + 1); print $1 " -> " t}' >> text.txt
  ls -1 zb.bc zb.o zb.so >> text.txt
  sudo install -m 755 zb.so "$(pg_config --pkglibdir)/zb.so"
  echo "the body that takes text and returns text:" >> text.txt
  sed -n '/^PG_FUNCTION_INFO_V1(zb_shout)/,/^}/p' zb.c >> text.txt
  psql -w -q -d learner -c "create function zb_shout(text) returns text as '\$libdir/zb', 'zb_shout' language c strict" > /dev/null
  echo "the call:" >> text.txt
  psql -w -d learner -tAc "select zb_shout('hello there')" >> text.txt
  echo "what a text argument really is:" >> text.txt
  psql -w -q -d learner -c "create function zb_varsize(text) returns text as '\$libdir/zb', 'zb_varsize' language c strict" > /dev/null
  psql -w -d learner -tA -F '|' -c "select zb_varsize('hello') as five_letters, zb_varsize(repeat('x', 200)) as two_hundred" >> text.txt
  echo "the body that checks for itself:" >> nulls.txt
  sed -n '/^PG_FUNCTION_INFO_V1(zb_nullsafe)/,/^}/p' zb.c >> nulls.txt
  psql -w -q -d learner -c "create function zb_nullsafe(text) returns text as '\$libdir/zb', 'zb_nullsafe' language c" > /dev/null
  echo "the strict one and the other one, both given null:" >> nulls.txt
  psql -w -d learner -tA -F '|' -c "select coalesce(zb_shout(null), 'the function was not called') as strict_with_null, zb_nullsafe(null) as not_strict_with_null, zb_nullsafe('x') as not_strict_with_a_value" >> nulls.txt
  echo "what the catalogue says about each:" >> nulls.txt
  psql -w -d learner -tA -F '|' -c "select proname, proisstrict from pg_proc where proname in ('zb_shout', 'zb_nullsafe') order by proname" >> nulls.txt
  echo "the body that talks:" >> messages.txt
  sed -n '/^PG_FUNCTION_INFO_V1(zb_noisy)/,/^}/p' zb.c >> messages.txt
  psql -w -q -d learner -c "create function zb_noisy(int) returns int as '\$libdir/zb', 'zb_noisy' language c strict" > /dev/null
  echo "a notice and then a row:" >> messages.txt
  psql -w -d learner -c "select zb_noisy(7)" >> messages.txt 2>&1
  echo "and a value it refuses:" >> messages.txt
  psql -w -d learner -c "select zb_noisy(-1)" >> messages.txt 2>&1
  echo "the same refusal as a code alone:" >> messages.txt
  psql -w -d learner -c "\set VERBOSITY sqlstate" -c "select zb_noisy(-1)" 2>&1 | grep "ERROR" >> messages.txt
  echo "a symbol that is not in the library:" >> refusals.txt
  psql -w -d learner -c "create function zb_nope(int) returns int as '\$libdir/zb', 'zb_nope' language c strict" 2>&1 | sed -n '1p' >> refusals.txt
  echo "a library that is not there:" >> refusals.txt
  psql -w -d learner -c "create function zb_gone(int) returns int as '\$libdir/gone', 'zb_noisy' language c strict" 2>&1 | sed -n '1p' >> refusals.txt
  echo "a file that is not a library:" >> refusals.txt
  sudo install -m 755 notlib.so "$(pg_config --pkglibdir)/notlib.so"
  psql -w -d learner -c "create function zb_notlib(int) returns int as '\$libdir/notlib', 'zb_noisy' language c strict" 2>&1 | sed -n '1p' >> refusals.txt
  echo "a library with no magic block:" >> refusals.txt
  gcc -fPIC -shared -o nomagic.so nomagic.c -I "$(pg_config --includedir-server)" ; echo "exit $?" >> refusals.txt
  sudo install -m 755 nomagic.so "$(pg_config --pkglibdir)/nomagic.so"
  psql -w -d learner -c "create function zb_nomagic() returns int as '\$libdir/nomagic', 'zb_nomagic' language c strict" 2>&1 | sed -n '1,2p' >> refusals.txt
  echo "a function with no information macro:" >> refusals.txt
  gcc -fPIC -shared -o nov1.so nov1.c -I "$(pg_config --includedir-server)" ; echo "exit $?" >> refusals.txt
  sudo install -m 755 nov1.so "$(pg_config --pkglibdir)/nov1.so"
  psql -w -d learner -c "create function zb_nov1() returns int as '\$libdir/nov1', 'zb_nov1' language c strict" 2>&1 | sed -n '1,2p' >> refusals.txt
  echo "the setting that does not help:" >> refusals.txt
  psql -w -d learner -tAc "show check_function_bodies" >> refusals.txt
  psql -w -d learner -c "set check_function_bodies = off" -c "create function zb_nope(int) returns int as '\$libdir/zb', 'zb_nope' language c strict" >> refusals.txt 2>&1
  psql -w -q -d learner -c "drop function zb_shout(text)" -c "drop function zb_varsize(text)" -c "drop function zb_nullsafe(text)" -c "drop function zb_noisy(int)" > /dev/null
  sudo rm -f "$(pg_config --pkglibdir)/zb.so" "$(pg_config --pkglibdir)/nomagic.so" "$(pg_config --pkglibdir)/nov1.so" "$(pg_config --pkglibdir)/notlib.so"
  echo "what is left:" >> refusals.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'zb%' and pronamespace = 'public'::regnamespace) as lab_functions from pg_language" >> refusals.txt
checks:
  - name: "the build and a text argument"
    run: cd /home/learner/lab/c-values && test -s text.txt && cat text.txt
    expect: |
      the makefile:
      MODULES = zb
      PG_CONFIG = pg_config
      PGXS := $(shell $(PG_CONFIG) --pgxs)
      include $(PGXS)
      what it builds:
      gcc -> zb.o
      gcc -> zb.so
      /usr/bin/clang-21 -> zb.bc
      zb.bc
      zb.o
      zb.so
      the body that takes text and returns text:
      PG_FUNCTION_INFO_V1(zb_shout);

      Datum
      zb_shout(PG_FUNCTION_ARGS)
      {
      	text	   *t = PG_GETARG_TEXT_PP(0);
      	char	   *s = text_to_cstring(t);
      	char	   *p;

      	for (p = s; *p; p++)
      		*p = pg_toupper((unsigned char) *p);
      	PG_RETURN_TEXT_P(cstring_to_text(s));
      }
      the call:
      HELLO THERE
      what a text argument really is:
      total 9 bytes, data 5 bytes|total 204 bytes, data 200 bytes
  - name: "null, in both directions"
    run: cd /home/learner/lab/c-values && test -s nulls.txt && cat nulls.txt
    expect: |
      the body that checks for itself:
      PG_FUNCTION_INFO_V1(zb_nullsafe);

      Datum
      zb_nullsafe(PG_FUNCTION_ARGS)
      {
      	if (PG_ARGISNULL(0))
      		PG_RETURN_TEXT_P(cstring_to_text("the argument was null"));
      	PG_RETURN_TEXT_P(cstring_to_text("the argument had a value"));
      }
      the strict one and the other one, both given null:
      the function was not called|the argument was null|the argument had a value
      what the catalogue says about each:
      zb_nullsafe|f
      zb_shout|t
  - name: "a notice, and an error with a code"
    run: cd /home/learner/lab/c-values && test -s messages.txt && cat messages.txt
    expect: |
      the body that talks:
      PG_FUNCTION_INFO_V1(zb_noisy);

      Datum
      zb_noisy(PG_FUNCTION_ARGS)
      {
      	int32		n = PG_GETARG_INT32(0);

      	elog(NOTICE, "a notice from C, the argument was %d", n);
      	if (n < 0)
      		ereport(ERROR,
      				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
      				 errmsg("the argument must not be negative"),
      				 errdetail("it was %d.", n),
      				 errhint("pass something above zero.")));
      	PG_RETURN_INT32(n);
      }
      a notice and then a row:
      NOTICE:  a notice from C, the argument was 7
       zb_noisy 
      ----------
              7
      (1 row)

      and a value it refuses:
      NOTICE:  a notice from C, the argument was -1
      ERROR:  the argument must not be negative
      DETAIL:  it was -1.
      HINT:  pass something above zero.
      the same refusal as a code alone:
      ERROR:  22023
  - name: "the four refusals and the setting"
    run: cd /home/learner/lab/c-values && test -s refusals.txt && cat refusals.txt
    expect: |
      a symbol that is not in the library:
      ERROR:  could not find function "zb_nope" in file "/usr/lib/postgresql/18/lib/zb.so"
      a library that is not there:
      ERROR:  could not access file "gone": No such file or directory
      a file that is not a library:
      ERROR:  could not load library "/usr/lib/postgresql/18/lib/notlib.so": /usr/lib/postgresql/18/lib/notlib.so: file too short
      a library with no magic block:
      exit 0
      ERROR:  incompatible library "/usr/lib/postgresql/18/lib/nomagic.so": missing magic block
      HINT:  Extension libraries are required to use the PG_MODULE_MAGIC macro.
      a function with no information macro:
      exit 0
      ERROR:  could not find function information for function "zb_nov1"
      HINT:  SQL-callable functions need an accompanying PG_FUNCTION_INFO_V1(funcname).
      the setting that does not help:
      on
      SET
      ERROR:  could not find function "zb_nope" in file "/usr/lib/postgresql/18/lib/zb.so"
      what is left:
      4|0
```

```task
id: p-cf-crash
title: "The file, the process and what a crash costs"
folder: /home/learner/lab/c-crash
timeout: 300
setup: |
  mkdir -p /home/learner/lab/c-crash
  cd /home/learner/lab/c-crash
  rm -f moved.txt running.txt crash.txt others.txt zc.so zcrash.so lab.log held.log cc.db
  if [ -f /home/learner/lab/c-crash/pgdata/postmaster.pid ]; then pg_ctl -D /home/learner/lab/c-crash/pgdata -m immediate stop > /dev/null 2>&1 || true; fi
  rm -rf /home/learner/lab/c-crash/pgdata
  psql -w -q -d learner -c "drop function if exists zc_add_one(int)" -c "drop function if exists zc_whoami()" -c "drop function if exists zc_cwd()" > /dev/null 2>&1 || true
  sudo rm -f "$(pg_config --pkglibdir)/zc.so" "$(pg_config --pkglibdir)/zc.away" "$(pg_config --pkglibdir)/zcrash.so"
  cat > zc.c <<'ZC1'
  #include "postgres.h"
  #include "fmgr.h"
  #include "utils/builtins.h"
  #include <pwd.h>
  #include <unistd.h>

  PG_MODULE_MAGIC;

  PG_FUNCTION_INFO_V1(zc_add_one);

  Datum
  zc_add_one(PG_FUNCTION_ARGS)
  {
  	int32		n = PG_GETARG_INT32(0);

  	PG_RETURN_INT32(n + 1);
  }

  PG_FUNCTION_INFO_V1(zc_whoami);

  Datum
  zc_whoami(PG_FUNCTION_ARGS)
  {
  	struct passwd *pw = getpwuid(geteuid());

  	PG_RETURN_TEXT_P(cstring_to_text(pw ? pw->pw_name : "unknown"));
  }

  PG_FUNCTION_INFO_V1(zc_cwd);

  Datum
  zc_cwd(PG_FUNCTION_ARGS)
  {
  	char		buf[1024];

  	if (getcwd(buf, sizeof(buf)) == NULL)
  		PG_RETURN_NULL();
  	PG_RETURN_TEXT_P(cstring_to_text(buf));
  }
  ZC1
  cat > zcrash.c <<'ZC2'
  #include "postgres.h"
  #include "fmgr.h"

  PG_MODULE_MAGIC;

  PG_FUNCTION_INFO_V1(zc_crash);

  Datum
  zc_crash(PG_FUNCTION_ARGS)
  {
  	volatile int *p = NULL;

  	*p = 1;
  	PG_RETURN_INT32(0);
  }
  ZC2
goal: |
  Two bodies are already in the folder. Find out what the database knows about
  the library it was told to load, what account the body runs as, and what one
  bad pointer costs. The crash goes in a cluster of its own.

  1. `moved.txt` -- the call, what the database knows about the file, the
     library moved aside and moved back
  2. `running.txt` -- what the body says the account and the directory are,
     beside who is typing
  3. `crash.txt` -- a cluster of its own with one committed row, the call that
     loses the connection, what a session that was only sitting there was told,
     the log from the signal to the recovery, and what survived
  4. `others.txt` -- the language that cannot be dropped, what MySQL and SQLite
     keep for the same job, and nothing left behind
hints:
  - 'The only dependency row a C function has is on its schema, so nothing in the database knows the file exists.'
  - 'Start the crash cluster on a port of its own with a socket directory you own, or the postmaster cannot create its socket.'
  - 'Hold a second session open with pg_sleep in the background so there is a bystander to be terminated.'
  - 'Mask the backend pid and the log sequence number out of the log lines, since both change every run.'
solution: |
  cd /home/learner/lab/c-crash
  rm -f moved.txt running.txt crash.txt others.txt
  gcc -fPIC -shared -o zc.so zc.c -I "$(pg_config --includedir-server)"
  sudo install -m 755 zc.so "$(pg_config --pkglibdir)/zc.so"
  psql -w -q -d learner -c "create function zc_add_one(int) returns int as '\$libdir/zc', 'zc_add_one' language c strict" > /dev/null
  echo "the call while the library is where it was:" >> moved.txt
  psql -w -d learner -tAc "select zc_add_one(1) as two" >> moved.txt
  echo "what the database knows about that file:" >> moved.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as dependency_rows_naming_the_file from pg_depend where objid = 'zc_add_one(int)'::regprocedure and refclassid <> 'pg_namespace'::regclass" >> moved.txt
  echo "the library moved aside:" >> moved.txt
  sudo mv "$(pg_config --pkglibdir)/zc.so" "$(pg_config --pkglibdir)/zc.away"
  psql -w -d learner -tAc "select zc_add_one(1)" 2>&1 | sed -n '1p' >> moved.txt
  echo "the declaration is still there:" >> moved.txt
  psql -w -d learner -tA -F '|' -c "select prosrc as symbol, probin as file from pg_proc where proname = 'zc_add_one'" >> moved.txt
  echo "and the library moved back:" >> moved.txt
  sudo mv "$(pg_config --pkglibdir)/zc.away" "$(pg_config --pkglibdir)/zc.so"
  psql -w -d learner -tAc "select zc_add_one(1) as two" >> moved.txt
  echo "the two bodies that ask about the process:" >> running.txt
  sed -n '/^PG_FUNCTION_INFO_V1(zc_whoami)/,/^}/p' zc.c >> running.txt
  psql -w -q -d learner -c "create function zc_whoami() returns text as '\$libdir/zc', 'zc_whoami' language c strict" -c "create function zc_cwd() returns text as '\$libdir/zc', 'zc_cwd' language c strict" > /dev/null
  echo "what the function says:" >> running.txt
  psql -w -d learner -tA -F '|' -c "select zc_whoami() as the_account, zc_cwd() as the_directory" >> running.txt
  echo "and who is typing:" >> running.txt
  id -un >> running.txt
  echo "the data directory the server was started with:" >> running.txt
  psql -w -d learner -tAc "show data_directory" >> running.txt
  echo "the body that writes through a null pointer:" >> crash.txt
  cat zcrash.c >> crash.txt
  echo "it compiles:" >> crash.txt
  gcc -fPIC -shared -o zcrash.so zcrash.c -I "$(pg_config --includedir-server)" ; echo "exit $?" >> crash.txt
  sudo install -m 755 zcrash.so "$(pg_config --pkglibdir)/zcrash.so"
  initdb -D /home/learner/lab/c-crash/pgdata -U learner --auth=trust > /dev/null 2>&1 ; echo "a cluster of its own, so nothing else is in the way" >> crash.txt
  pg_ctl -D /home/learner/lab/c-crash/pgdata -l /home/learner/lab/c-crash/lab.log -o "-p 9100 -c log_line_prefix= -c shared_buffers=16MB -c unix_socket_directories=/home/learner/lab/c-crash" start > /dev/null
  psql -w -q -h /home/learner/lab/c-crash -p 9100 -d postgres -c "create table kept (id int)" -c "insert into kept values (1)" -c "create function zc_crash() returns int as '\$libdir/zcrash', 'zc_crash' language c strict" > /dev/null
  echo "one committed row and one function:" >> crash.txt
  psql -w -h /home/learner/lab/c-crash -p 9100 -d postgres -tA -F '|' -c "select (select count(*) from kept) as rows_committed, (select count(*) from pg_proc where proname = 'zc_crash') as functions_declared" >> crash.txt
  psql -w -h /home/learner/lab/c-crash -p 9100 -d postgres -c "select pg_sleep(20)" > held.log 2>&1 < /dev/null & HP=$!
  for P1 in 1 2 3 4 5 6 7 8 9 10; do [ "$(psql -w -h /home/learner/lab/c-crash -p 9100 -d postgres -tAc "select count(*) from pg_stat_activity where backend_type = 'client backend' and pid <> pg_backend_pid()")" = "1" ] && break; sleep 0.3; done
  echo "a second session is sitting in this cluster:" >> crash.txt
  psql -w -h /home/learner/lab/c-crash -p 9100 -d postgres -tAc "select count(*) as other_sessions from pg_stat_activity where backend_type = 'client backend' and pid <> pg_backend_pid()" >> crash.txt
  echo "the call:" >> crash.txt
  psql -w -h /home/learner/lab/c-crash -p 9100 -d postgres -c "select zc_crash()" 2>&1 | sed -n '1,4p' >> crash.txt
  echo "what the session that was only sitting there was told:" >> crash.txt
  wait $HP ; cat held.log >> crash.txt
  for P2 in 1 2 3 4 5 6 7 8 9 10 11 12; do psql -w -h /home/learner/lab/c-crash -p 9100 -d postgres -tAc "select 1" > /dev/null 2>&1 && break; sleep 0.5; done
  echo "what the log says, from the signal to the recovery:" >> crash.txt
  grep -E "was terminated by signal|Failed process|terminating any other|reinitializing|not properly shut down|redo starts|ready to accept" lab.log | sed -E 's/\(PID [0-9]+\)/(PID <pid>)/; s/at [0-9A-F]+\/[0-9A-F]+/at <lsn>/' >> crash.txt
  echo "what survived:" >> crash.txt
  psql -w -h /home/learner/lab/c-crash -p 9100 -d postgres -tA -F '|' -c "select (select count(*) from kept) as rows_still_there, (select count(*) from pg_proc where proname = 'zc_crash') as still_declared" >> crash.txt
  pg_ctl -D /home/learner/lab/c-crash/pgdata -m fast stop > /dev/null
  echo "the lab cluster is stopped:" >> others.txt
  ps -eo args | grep "[p]ostgres -D /home/learner" | wc -l >> others.txt
  echo "the language itself:" >> others.txt
  psql -w -d learner -c "drop language c" 2>&1 | sed -n '1p' >> others.txt
  echo "what MySQL keeps for the same job:" >> others.txt
  mysql learner -e "select @@plugin_dir; select count(*) as loadable_functions from mysql.func" >> others.txt
  echo "a loadable function in MySQL:" >> others.txt
  mysql learner -e "create function zc_add_one returns integer soname 'zc.so'" 2>&1 | sed -n '1p' >> others.txt
  echo "and another language in a routine body:" >> others.txt
  mysql learner -e "create function zcm() returns int language c no sql return 1" 2>&1 | sed -n '1p' >> others.txt
  echo "what SQLite was compiled with:" >> others.txt
  sqlite3 cc.db "select count(*) as compiled_in_functions from pragma_function_list" >> others.txt
  echo "and loading a library into it:" >> others.txt
  sqlite3 cc.db ".load ./zc" >> others.txt 2>&1
  psql -w -q -d learner -c "drop function zc_add_one(int)" -c "drop function zc_whoami()" -c "drop function zc_cwd()" > /dev/null
  sudo rm -f "$(pg_config --pkglibdir)/zc.so" "$(pg_config --pkglibdir)/zcrash.so"
  echo "what is left:" >> others.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'zc%' and pronamespace = 'public'::regnamespace) as lab_functions from pg_language" >> others.txt
checks:
  - name: "the library the catalogue does not know about"
    run: cd /home/learner/lab/c-crash && test -s moved.txt && cat moved.txt
    expect: |
      the call while the library is where it was:
      2
      what the database knows about that file:
      0
      the library moved aside:
      ERROR:  could not access file "zc": No such file or directory
      the declaration is still there:
      zc_add_one|$libdir/zc
      and the library moved back:
      2
  - name: "what it is running as"
    run: cd /home/learner/lab/c-crash && test -s running.txt && cat running.txt
    expect: |
      the two bodies that ask about the process:
      PG_FUNCTION_INFO_V1(zc_whoami);

      Datum
      zc_whoami(PG_FUNCTION_ARGS)
      {
      	struct passwd *pw = getpwuid(geteuid());

      	PG_RETURN_TEXT_P(cstring_to_text(pw ? pw->pw_name : "unknown"));
      }
      what the function says:
      postgres|/var/lib/postgresql/18/main
      and who is typing:
      learner
      the data directory the server was started with:
      /var/lib/postgresql/18/main
  - name: "what a crash costs"
    run: cd /home/learner/lab/c-crash && test -s crash.txt && cat crash.txt
    expect: |
      the body that writes through a null pointer:
      #include "postgres.h"
      #include "fmgr.h"

      PG_MODULE_MAGIC;

      PG_FUNCTION_INFO_V1(zc_crash);

      Datum
      zc_crash(PG_FUNCTION_ARGS)
      {
      	volatile int *p = NULL;

      	*p = 1;
      	PG_RETURN_INT32(0);
      }
      it compiles:
      exit 0
      a cluster of its own, so nothing else is in the way
      one committed row and one function:
      1|1
      a second session is sitting in this cluster:
      1
      the call:
      server closed the connection unexpectedly
      	This probably means the server terminated abnormally
      	before or while processing the request.
      connection to server was lost
      what the session that was only sitting there was told:
      WARNING:  terminating connection because of crash of another server process
      DETAIL:  The postmaster has commanded this server process to roll back the current transaction and exit, because another server process exited abnormally and possibly corrupted shared memory.
      HINT:  In a moment you should be able to reconnect to the database and repeat your command.
      server closed the connection unexpectedly
      	This probably means the server terminated abnormally
      	before or while processing the request.
      connection to server was lost
      what the log says, from the signal to the recovery:
      LOG:  database system is ready to accept connections
      LOG:  client backend (PID <pid>) was terminated by signal 11: Segmentation fault
      DETAIL:  Failed process was running: select zc_crash()
      LOG:  terminating any other active server processes
      LOG:  all server processes terminated; reinitializing
      LOG:  database system was not properly shut down; automatic recovery in progress
      LOG:  redo starts at <lsn>
      LOG:  database system is ready to accept connections
      what survived:
      1|1
  - name: "the language, and the other engines"
    run: cd /home/learner/lab/c-crash && test -s others.txt && cat others.txt
    expect: |
      the lab cluster is stopped:
      0
      the language itself:
      ERROR:  cannot drop language c because it is required by the database system
      what MySQL keeps for the same job:
      @@plugin_dir
      /usr/lib/mysql/plugin/
      loadable_functions
      0
      a loadable function in MySQL:
      ERROR 1126 (HY000) at line 1: Can't open shared library 'zc.so' (errno: 11 /usr/lib/mysql/plugin/zc.so: cannot open shared object file: No such file or directory)
      and another language in a routine body:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '' at line 1
      what SQLite was compiled with:
      211
      and loading a library into it:
      Error: ./zc.so: undefined symbol: cstring_to_text
      what is left:
      4|0
```
