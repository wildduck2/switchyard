---
id: trusting-an-extension
title: "Trusting an extension"
summary: "Read an extension's files, catalogue rows and version history before you depend on it, and know what installing one lets its code do."
minutes: 30
objectives:
  - Find the two files an extension is made of and the package they came from
  - Read a control file and the catalogue rows that repeat it, flag by flag
  - Grep an install script for the three things worth knowing before you run it
  - Say what a C function in an extension can do, and what the trusted flag does and does not promise
  - Tell an extension that will not install from one that installs and then does not work
  - Read a version list as a maintenance record, and know what your dump depends on
---

Every other lesson in this module installs an extension and then uses it. This one is about the step before that, which is deciding whether to install it at all.

The statement itself gives you no way to decide. It prints nothing, it takes a name, and by the time it has finished running there are functions and types and operators in your database and a shared library mapped into every backend. What the statement actually did was run a script as the extension's owner, and that script was free to create anything a superuser can create. So the question is not whether the extension works. It is what the code is, where it came from, who maintains it, what it will be allowed to do inside the server process, and what a database that depends on it needs in order to be restored somewhere else.

This lesson answers those questions with the files on disk and the rows in the catalogue, using extensions the server already ships because they are the ones you can read without installing anything. Nothing here is specific to the ones chosen. The same four or five commands tell you the same things about an extension you downloaded this morning.

The lab is the course database and the files the server package put on disk, beside the course MySQL and SQLite.

## The question, and the two places to look

Start with the shape of it. Sixty extensions are available on this machine, one is installed, and between them they ship a hundred and thirty one versions.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as available, (select count(*) from pg_extension) as installed, (select count(*) from pg_available_extension_versions) as versions from pg_available_extensions"
60|1|131
```

Available and installed are different questions, and the earlier lesson on CREATE EXTENSION covered why: available is a directory of files, installed is a row in one database's catalogue. For judging an extension the first number matters more, because the files are what you get to read before you commit to anything.

There are two directories, and the server will tell you where they are.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select name, setting from pg_config where name in ('PKGLIBDIR', 'SHAREDIR', 'VERSION') order by 1"
PKGLIBDIR|/usr/lib/postgresql/18/lib
SHAREDIR|/usr/share/postgresql/18
VERSION|PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The share directory holds the control files and the install scripts, which are text. The library directory holds the shared objects, which are not. Every judgement in this lesson comes from one of those two places, or from the catalogue after an install, and the version line is there because an extension is only ever shipped against a particular server version.

## Where the files came from

An extension you did not write arrived somehow, and on a packaged server the first thing worth knowing is which package put it there. The system package manager answers for any file on disk.

```console runnable
$ dpkg -S /usr/share/postgresql/18/extension/hstore.control
postgresql-18: /usr/share/postgresql/18/extension/hstore.control
```

That is the control file for hstore, and it belongs to `postgresql-18`. So does the library.

```console runnable
$ dpkg -S /usr/lib/postgresql/18/lib/hstore.so
postgresql-18: /usr/lib/postgresql/18/lib/hstore.so
```

And so does this.

```console runnable
$ dpkg -S /usr/lib/postgresql/18/bin/postgres
postgresql-18: /usr/lib/postgresql/18/bin/postgres
```

That third one is the server binary. The same package that installed the server installed the extension's script and the extension's library, which is the strongest provenance you can have: there is nothing to judge here that you have not already judged by running this server at all. An extension from a third party gives a different answer to those three commands, and a file that no package owns at all gives no answer, which is itself the answer.

The package has a version and a maintainer.

```console runnable
$ dpkg-query -W -f '${Package}|${Version}|${Maintainer}\n' postgresql-18 | sed 's/<.*>//'
postgresql-18|18.6-0ubuntu0.26.04.1|Ubuntu Developers 
```

The maintainer's address is cut out of that line, but the point is the field exists. A packaged extension inherits the distribution's security updates, its bug reports and its signing. A tarball you built from source inherits none of them, and whether that matters depends on how you got the tarball.

The files themselves are owned by root and not writable by anybody else.

```console runnable
$ stat -c '%a %U:%G %s %n' /usr/share/postgresql/18/extension/hstore.control /usr/share/postgresql/18/extension/hstore--1.4.sql /usr/lib/postgresql/18/lib/hstore.so
644 root:root 173 /usr/share/postgresql/18/extension/hstore.control
644 root:root 13765 /usr/share/postgresql/18/extension/hstore--1.4.sql
644 root:root 67872 /usr/lib/postgresql/18/lib/hstore.so
```

That is what you want, and it is worth checking rather than assuming, because the server reads the script and loads the library as the operating system user it runs as. A control file or a library that the database account can write is a way to make the server run code of somebody else's choosing the next time anybody installs or reinstalls that extension.

The package puts a lot of files in those two places.

```console runnable
$ dpkg -L postgresql-18 | grep -c "/extension/"
216
```

Two hundred and sixteen paths under the extension directory, which is the sixty control files and the scripts that go with them.

```console runnable
$ dpkg -L postgresql-18 | grep -c "/lib/postgresql/18/lib/"
80
```

Eighty under the library directory. The directory itself holds ninety one shared objects, as a later section shows, so eleven of them came with other packages, the procedural languages and the just in time compilation and development ones. Mixed provenance in one directory is normal and is the reason the per file question is the useful one.

## The control file is the specification

The control file is six lines and it decides everything a later section measures.

```console runnable
$ /bin/cat /usr/share/postgresql/18/extension/hstore.control
# hstore extension
comment = 'data type for storing sets of (key, value) pairs'
default_version = '1.8'
module_pathname = '$libdir/hstore'
relocatable = true
trusted = true
```

A comment that is what every listing shows, a default version, the library the script's functions will be loaded from written with a placeholder the server expands, and two flags. Relocatable says the extension can be moved to another schema after installation. Trusted says somebody who is not a superuser may install it, which is the single most important line in the file and is covered in its own section below.

Another control file adds the key the first one did not have.

```console runnable
$ /bin/cat /usr/share/postgresql/18/extension/earthdistance.control
# earthdistance extension
comment = 'calculate great-circle distances on the surface of the Earth'
default_version = '1.2'
module_pathname = '$libdir/earthdistance'
relocatable = true
requires = 'cube'
```

Requires names another extension that has to be installed first. Reading it before you install anything tells you that this extension is not one thing but two, and that both of them are now in your database and in your dump.

Across all sixty control files there are three hundred and forty seven key lines, which is about six per file.

```console runnable
$ grep -c . /usr/share/postgresql/18/extension/*.control | awk -F: '{s+=$2} END {print s " key lines in " NR " control files"}'
347 key lines in 60 control files
```

Of the sixty, twenty five say they are trusted.

```console runnable
$ grep -l "^trusted" /usr/share/postgresql/18/extension/*.control | wc -l
25
```

So thirty five say nothing, and silence means a superuser. Seven say they cannot be relocated.

```console runnable
$ grep -l "^relocatable = false" /usr/share/postgresql/18/extension/*.control | wc -l
7
```

Six name a schema, and they all name the same one.

```console runnable
$ grep -h "^schema" /usr/share/postgresql/18/extension/*.control | sort | uniq -c
      6 schema = pg_catalog
```

An extension with `schema = pg_catalog` installs into the system catalogue schema, which is on everybody's search path and is not a schema you can drop. Those six are the procedural languages. Ten control files name a required extension.

```console runnable
$ grep -l "^requires" /usr/share/postgresql/18/extension/*.control | wc -l
10
```

Ten out of sixty is worth knowing in advance, because installing one of those ten installs two extensions and your dump will carry both.

## The same facts in the catalogue

Everything in the control files is readable from SQL without opening a file, per version, which is how you ask the question about an extension on a server you only have a connection to.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select name, version, superuser, trusted, relocatable, coalesce(schema, 'anywhere') as schema from pg_available_extension_versions where name in ('hstore', 'dblink', 'plpgsql') and version = (select default_version from pg_available_extensions a where a.name = pg_available_extension_versions.name) order by 1"
dblink|1.2|t|f|t|anywhere
hstore|1.8|t|t|t|anywhere
plpgsql|1.0|t|t|f|pg_catalog
```

Three extensions, three different answers. All three say the superuser column is true, which is not what it looks like: that column says a superuser is allowed to install this version, and it is true for everything. The flag that matters is the next one. Hstore is trusted, so a role with ordinary create privileges can install it. Dblink is not, so only a superuser can. Plpgsql is trusted and also has a schema, so it goes into the catalogue schema and cannot be relocated.

Across every version of everything the server ships, the proportion is the thing to carry away.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as versions, count(*) filter (where trusted) as trusted_versions, count(*) filter (where superuser) as superuser_versions from pg_available_extension_versions"
131|61|131
```

A hundred and thirty one versions, every one of them installable by a superuser, and sixty one of them trusted. Just under half. The default is the safe one, and an extension's author had to decide to mark it trusted, so when you read that flag on something you downloaded, read it as a claim the author is making about their own install script.

## How much code is there

The scripts are the readable half. There are a hundred and eighty four of them.

```console runnable
$ /bin/ls /usr/share/postgresql/18/extension/ | grep -c "\.sql$"
184
```

More scripts than extensions, because each extension ships one base script and then one upgrade script per version step. For five of them, the base script is small enough to read in a sitting.

```console runnable
$ for E in hstore pgcrypto pg_trgm postgres_fdw dblink; do B=$(/bin/ls /usr/share/postgresql/18/extension/$E--*.sql | grep -v -- "--.*--" | head -1); printf '%s|%s|%s lines|%s functions|%s in C\n' $E "$(basename $B)" "$(grep -c . $B)" "$(grep -ci "create function" $B)" "$(grep -ci "language c" $B)"; done
hstore|hstore--1.4.sql|458 lines|57 functions|57 in C
pgcrypto|pgcrypto--1.3.sql|180 lines|36 functions|36 in C
pg_trgm|pg_trgm--1.3.sql|207 lines|25 functions|25 in C
postgres_fdw|postgres_fdw--1.0.sql|14 lines|2 functions|2 in C
dblink|dblink--1.2.sql|189 lines|41 functions|41 in C
```

Four hundred and fifty eight lines is the largest of these, and every function it declares is in C. That is the pattern for a module written in C: the script is a list of declarations and the implementations are in the library, so reading the script tells you the surface of the extension and nothing at all about what the code does. An extension written in SQL or plpgsql is the opposite, and reading the script really does tell you what it does.

The number of scripts per extension is the first maintenance signal in the lesson.

```console runnable
$ for E in hstore pgcrypto pg_trgm postgres_fdw dblink; do printf '%s|%s scripts\n' $E "$(/bin/ls /usr/share/postgresql/18/extension/$E--*.sql | wc -l)"; done
hstore|8 scripts
pgcrypto|5 scripts
pg_trgm|7 scripts
postgres_fdw|3 scripts
dblink|3 scripts
```

Eight scripts for hstore against three for postgres_fdw. The first has changed its catalogue contents seven times since the oldest version anybody can upgrade from, the second twice.

The base script starts with a line that stops you running it by hand.

```console runnable
$ head -3 /usr/share/postgresql/18/extension/hstore--1.4.sql
/* contrib/hstore/hstore--1.4.sql */

-- complain if script is sourced in psql, rather than via CREATE EXTENSION
```

That third line is a comment above a command that makes psql complain, and it is in every extension script the server ships. It is there because these scripts are not meant to be sourced; the server reads them itself, substituting the library path, and running one by hand gives you the objects without the catalogue rows that make them an extension.

## What to grep the script for

You are not going to read four hundred and fifty eight lines of declarations for every extension you consider. There are three things worth grepping for, and the first is the one that changes what the extension can do.

```console runnable
$ grep -li "security definer" /usr/share/postgresql/18/extension/*.sql | sed 's|.*/||'
dblink--1.2.sql
```

Of a hundred and eighty four scripts, exactly one declares a function as security definer. A security definer function runs as the role that owns it rather than the role that called it, which for an extension installed by a superuser means it runs as a superuser. Finding one in an install script is not a reason to refuse the extension, but it is a reason to find out what that function is.

Here it is.

```console runnable
$ grep -i -A3 "CREATE FUNCTION dblink_connect_u (text, text)" /usr/share/postgresql/18/extension/dblink--1.2.sql
CREATE FUNCTION dblink_connect_u (text, text)
RETURNS text
AS 'MODULE_PATHNAME','dblink_connect'
LANGUAGE C STRICT PARALLEL RESTRICTED SECURITY DEFINER;
```

Dblink has two ways to open a connection, and this is the second. It calls the same C function as the first one, so it does the same work. The difference is in the two words at the end of the declaration: this form runs with the owner's rights, which means it can connect using credentials the caller could not use, because the server's own identity is one of those credentials.

The author's answer to that is in the same script.

```console runnable
$ grep -i "REVOKE\|GRANT" /usr/share/postgresql/18/extension/dblink--1.2.sql
-- privileges are revoked from public
REVOKE ALL ON FUNCTION dblink_connect_u (text) FROM public;
REVOKE ALL ON FUNCTION dblink_connect_u (text, text) FROM public;
```

Both forms of the unsafe one have everything revoked from public in the file that created them. So the extension ships with its own dangerous function unavailable to anybody who was not explicitly granted it, and the comment above the two statements says exactly that. That is what a careful install script looks like, and it is the thing to look for whenever you find a security definer declaration.

The reverse grep is worth doing too.

```console runnable
$ grep -hi "grant .* to public" /usr/share/postgresql/18/extension/*.sql | sort | uniq -c | sort -rn
      9 GRANT SELECT ON pg_stat_statements TO PUBLIC;
      1 GRANT SELECT ON pg_stat_statements_info TO PUBLIC;
```

Ten statements that grant something to public, across nine files.

```console runnable
$ grep -li "grant .* to public" /usr/share/postgresql/18/extension/*.sql | wc -l
9
```

All of them are a select on a monitoring view, which is the one thing it is reasonable to let everybody read. A script that grants execute on a function to public is making a decision for you, and a script that does it to a function that writes something is making a bad one.

The last grep is for a habit rather than a hazard.

```console runnable
$ grep -li "revoke" /usr/share/postgresql/18/extension/*.sql | wc -l
22
```

Twenty two of the scripts revoke something. Thirteen set a search path.

```console runnable
$ grep -li "set search_path" /usr/share/postgresql/18/extension/*.sql | wc -l
13
```

An install script that sets its own search path is protecting itself against whatever the installing session had set, which is the same precaution a careful security definer function takes. Seeing it is mildly reassuring. Not seeing it in a script that creates functions with unqualified type names is a thing to look at, because what those names resolve to depends on who was connected when the statement ran.

## What a function in an extension really is

Install one and read a function back out of the catalogue. The statement prints nothing.

```console runnable
$ psql -w -d learner -q -c "create extension hstore"
```

Now ask the server to write the definition of one of its functions.

```console runnable
$ psql -w -d learner -q -tA -c "select pg_get_functiondef('hstore(text,text)'::regprocedure)"
CREATE OR REPLACE FUNCTION public.hstore(text, text)
 RETURNS hstore
 LANGUAGE c
 IMMUTABLE PARALLEL SAFE
AS '$libdir/hstore', $function$hstore_from_text$function$
```

Five lines, and the last one is the whole of it. There is no body. The definition names a library and a symbol inside that library, and that is all a C function in Postgres is: a catalogue row saying that calling this function with these argument types means jumping to that symbol in that shared object.

The same row with its columns picked out says it more plainly.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select prosrc, probin, provolatile, prosecdef, proleakproof, proparallel from pg_proc where oid = 'hstore(text,text)'::regprocedure"
hstore_from_text|$libdir/hstore|i|f|f|s
```

The source is the symbol name, the binary is the library with the placeholder still in it, and then three properties. Immutable, not security definer, not leakproof, parallel safe. Those are declarations the author made, not facts the server checked, which is a general rule worth holding on to: everything in that row is a promise. The module on [[extending-sql]] goes through what each promise lets the planner do, and a wrong one is a wrong answer rather than an error.

Across the whole extension the picture is uniform.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as functions, count(*) filter (where prolang = (select oid from pg_language where lanname = 'c')) as in_c, count(*) filter (where prosecdef) as security_definer, count(*) filter (where proleakproof) as leakproof from pg_proc where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_proc'::regclass)"
60|60|0|0
```

Sixty functions, all sixty in C, none security definer, none leakproof. That is the reading you want for an extension you are about to install: how many functions, how many of them are C, and whether any of them is asking for the owner's rights. The last two zeros are the reassuring part.

All sixty point at one library.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select distinct probin from pg_proc where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_proc'::regclass) and probin is not null"
$libdir/hstore
```

One library per extension is the normal arrangement, and it is why the library and the script have to be installed together and at the same version. The placeholder is expanded against a search path of the server's own.

```console runnable
$ psql -w -d learner -q -tA -c "select current_setting('dynamic_library_path')"
$libdir
```

That default means the server's own library directory and nothing else, so an extension's functions can only be loaded from a directory root owns. Adding a directory to that setting is a way to let the server load code from somewhere else, which is a decision for the module on [[configuration]] rather than this one.

## What you are trusting

The language a function is written in decides what the function is allowed to do, and the server keeps a row per language.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select lanname, lanpltrusted, lanplcallfoid = 0 as no_handler from pg_language order by 1"
c|f|t
internal|f|t
plpgsql|t|f
sql|t|t
```

Four languages. The second column is the one to read. A trusted language is one the server is confident cannot escape the database: plpgsql and sql are trusted, so an ordinary role can write functions in them, and the worst such a function can do is what its author could do anyway. C is not trusted, and neither is internal, and the third column says why that distinction is not a matter of degree: those two have no call handler at all, because there is nothing to interpret. A C function is machine code running inside the server process.

That means a C function is not sandboxed in any way. It runs as the operating system user the server runs as, it shares the server's memory, it can open files and sockets, it can call anything the process can call, and it is not subject to any privilege check once it has been called. This is the thing you are deciding when you install an extension that ships a library. The role system and the grants on the function decide who may call it; they decide nothing about what happens afterwards. The module on [[server-programming-in-c]] is about writing such code, and it is worth reading precisely because it makes clear how little stands between a C function and the rest of the machine.

The trusted flag on the extension does not change any of this. It says an ordinary role may run the install script. The functions that script creates are still C functions, and they still run with the full rights of the server process. A trusted extension is one whose author believes their install script is safe to let a non superuser run, and the server takes their word for it.

It is also worth knowing that your database is already full of such functions.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as c_functions, count(distinct probin) as libraries from pg_proc where prolang = (select oid from pg_language where lanname = 'c') and probin not like '%hstore%'"
89|26
```

Eighty nine C functions pointing at twenty six different libraries, with the extension's own excluded, and every one of them in the system catalogue schema. They are the server's own encoding conversions and its snowball dictionaries, which are implemented exactly like an extension's functions because there is no other way to implement them. The arrangement you are being asked to trust is the one the server already uses for itself.

## What the library links against

The library half is not readable the way the script is, but the dynamic section tells you what it needs, and that is a surprisingly good summary of what the code does.

```console runnable
$ readelf -d /usr/lib/postgresql/18/lib/hstore.so | grep NEEDED | tr -s ' '
 0x0000000000000001 (NEEDED) Shared library: [libc.so.6]
 0x0000000000000001 (NEEDED) Shared library: [ld-linux-aarch64.so.1]
```

Hstore needs the C library and the dynamic loader, which is to say it needs nothing. A module like that does arithmetic on data the server handed it. Another one needs more.

```console runnable
$ readelf -d /usr/lib/postgresql/18/lib/pgcrypto.so | grep NEEDED | tr -s ' '
 0x0000000000000001 (NEEDED) Shared library: [libcrypto.so.3]
 0x0000000000000001 (NEEDED) Shared library: [libz.so.1]
 0x0000000000000001 (NEEDED) Shared library: [libc.so.6]
 0x0000000000000001 (NEEDED) Shared library: [ld-linux-aarch64.so.1]
```

Pgcrypto needs the system cryptographic library and the compression library, which is exactly what you would expect of something that hashes and encrypts and can compress a message. A third needs something more interesting still.

```console runnable
$ readelf -d /usr/lib/postgresql/18/lib/postgres_fdw.so | grep NEEDED | tr -s ' '
 0x0000000000000001 (NEEDED) Shared library: [libpq.so.5]
 0x0000000000000001 (NEEDED) Shared library: [libc.so.6]
 0x0000000000000001 (NEEDED) Shared library: [ld-linux-aarch64.so.1]
```

The foreign data wrapper links against the client library, because the way it reads another database is by being a client of it. Those three readings are a real tool. A library that links against nothing but libc cannot be talking to the network. A library that links against a cryptographic library is doing cryptography. A library that pulls in something you did not expect is worth asking about before you install it.

Two symbols are worth checking by name. The first is how the server knows the library belongs to it.

```console runnable
$ readelf --dyn-syms /usr/lib/postgresql/18/lib/hstore.so | grep -o "Pg_magic_func" | head -1
Pg_magic_func
```

Every loadable Postgres module exports that symbol, and the server calls it at load time to compare the version and a handful of compile time options. A library built against a different major version refuses to load with a message about the magic block rather than crashing the server, which is why an extension upgrade across major versions is a reinstall rather than a copy.

The second is the symbol the catalogue row named.

```console runnable
$ readelf --dyn-syms /usr/lib/postgresql/18/lib/hstore.so | grep -o "hstore_from_text$" | head -1
hstore_from_text
```

If the catalogue says a function lives at a symbol and the library does not export it, the error arrives the first time anybody calls that function, not at install time. A mismatched pair of script and library is therefore a run time failure, which is the practical reason the two halves travel together in one package.

Sizes, for a sense of scale.

```console runnable
$ for L in hstore pgcrypto postgres_fdw dblink pg_trgm; do printf '%s|%s bytes|%s exported functions\n' $L "$(stat -c %s /usr/lib/postgresql/18/lib/$L.so)" "$(readelf --dyn-syms /usr/lib/postgresql/18/lib/$L.so | grep -c 'FUNC    GLOBAL')"; done
hstore|67872 bytes|154 exported functions
pgcrypto|134160 bytes|123 exported functions
postgres_fdw|133408 bytes|66 exported functions
dblink|67872 bytes|83 exported functions
pg_trgm|67904 bytes|73 exported functions
```

Sixty seven to a hundred and thirty four kilobytes, and between sixty six and a hundred and fifty four exported functions. These are small pieces of code. The exported count is higher than the number of SQL functions the extension declares because a module exports its own internal helpers too, which is why the number is useful only as a rough measure of how much is in there.

## An author who closed the hole for you

Install the one extension in the set that ships a security definer function and look at what arrived.

```console runnable
$ psql -w -d learner -q -c "create extension dblink"
```

Four rows for the two names.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select proname, pronargs, prosecdef, has_function_privilege('public', p.oid, 'execute') as public_may_run from pg_proc p where proname in ('dblink_connect', 'dblink_connect_u') and pronamespace = 'public'::regnamespace order by 1, pronargs"
dblink_connect|1|f|t
dblink_connect|2|f|t
dblink_connect_u|1|t|f
dblink_connect_u|2|t|f
```

Two forms each, which is the one argument and two argument spellings. The safe name is not security definer and public may run it. The unsafe name is security definer and public may not, which is the revoke from the install script showing up as a catalogue fact. An ordinary role calling the safe form can only connect somewhere the role could have connected to anyway; the unsafe form would let it borrow the server's own identity, and the author took it away from everybody by default.

The whole extension in one row.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as functions, count(*) filter (where prosecdef) as security_definer, count(*) filter (where not has_function_privilege('public', p.oid, 'execute')) as not_for_public from pg_proc p where p.oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'dblink') and classid = 'pg_proc'::regclass)"
41|2|2
```

Forty one functions, two of them security definer, and exactly those two unavailable to public. That is what a careful extension looks like from the outside, and it is a reading you can take of anything you install: how many functions want the owner's rights, and how many of those are still callable by everybody.

The extension itself has an owner.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select extname, extowner::regrole::text as owner, extnamespace::regnamespace::text as schema, extrelocatable from pg_extension order by 1"
dblink|learner|public|t
hstore|learner|public|t
plpgsql|postgres|pg_catalog|f
```

Two installed by the role that ran the statement and one installed by initdb, with the schema and the relocatable flag beside them. The owner matters because the install script ran as that role and because dropping the extension is their privilege. The module on [[roles-and-security]] covers what else follows from ownership.

Take it back out.

```console runnable
$ psql -w -d learner -q -c "drop extension dblink"
```

## Modules that are not extensions

The library directory holds more than the extensions account for.

```console runnable
$ /bin/ls /usr/lib/postgresql/18/lib/*.so | wc -l
91
```

Ninety one shared objects. Forty three of them have no control file at all.

```console runnable
$ for F in /usr/lib/postgresql/18/lib/*.so; do N=$(basename $F .so); if [ ! -f /usr/share/postgresql/18/extension/$N.control ]; then echo $N; fi; done | wc -l
43
```

Here are the first few.

```console runnable
$ for F in /usr/lib/postgresql/18/lib/*.so; do N=$(basename $F .so); if [ ! -f /usr/share/postgresql/18/extension/$N.control ]; then echo $N; fi; done | head -8
_int
auth_delay
auto_explain
basebackup_to_shell
basic_archive
cyrillic_and_mic
dict_snowball
euc2004_sjis2004
```

Those are loadable modules rather than extensions. Some are the server's own encoding conversions, which have catalogue rows but no extension to own them. Others are modules that do their work by being loaded rather than by creating anything: one adds a delay after a failed authentication, one logs the plan of every slow statement, one is a hook for shipping a base backup somewhere. A module like that has nothing to install, so there is nothing for CREATE EXTENSION to do and no row in the extension catalogue when it is in use.

They are turned on with one of three settings, and which one decides who can do it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select name, coalesce(nullif(setting, ''), 'nothing') as setting, context from pg_settings where name in ('shared_preload_libraries', 'session_preload_libraries', 'local_preload_libraries') order by 1"
local_preload_libraries|nothing|user
session_preload_libraries|nothing|superuser
shared_preload_libraries|nothing|postmaster
```

All three are empty here. The first can be set by any user in their own session, which is why only modules explicitly marked as safe for it may be loaded that way. The second needs a superuser and applies to every new session. The third needs a server restart, because the module is loaded into the postmaster before any backend exists, which is the only way a module that allocates shared memory or registers a background worker can work at all.

That last fact is the reason for the next section, and it is the most common surprise in this whole module.

## One that installs and does not work

Install the statistics module. It is an extension, and the statement succeeds.

```console runnable
$ psql -w -d learner -q -c "create extension pg_stat_statements"
```

Now use it.

```console runnable
$ psql -w -d learner -q -tA -c "select count(*) from pg_stat_statements" 2>&1
ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
```

The extension is installed, its view exists, you have privileges on it, and reading it is an error. Nothing is broken. The extension's SQL half is a view over a function in a library that expects to find a block of shared memory which is only allocated if the library was loaded into the postmaster at startup. It was not, so the function refuses.

The catalogue is perfectly happy about it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as objects from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'pg_stat_statements')"
9
```

Nine objects, created and recorded. Two of them are views.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select relname, relkind, relacl is not null as carries_grants from pg_class where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'pg_stat_statements') and classid = 'pg_class'::regclass) order by 1"
pg_stat_statements|v|t
pg_stat_statements_info|v|t
```

Both carry grants, which is the ten grant statements from the earlier section arriving in the catalogue. Everything about this installation is correct and the extension does not work, and the only fix is a line in the configuration file and a restart. So reading an extension's documentation for the words shared preload libraries before you plan the install is the difference between a maintenance window and a surprise. The module on [[monitoring]] uses this extension properly, with the restart done first.

Take it out.

```console runnable
$ psql -w -d learner -q -c "drop extension pg_stat_statements"
```

## One that will not install at all

The other failure is louder and it happens at install time. It needs a database that is not quite empty, so create a function with a name the extension wants.

```console runnable
$ psql -w -d learner -q -c "create function similarity(text, text) returns float8 language sql immutable return 0.5"
```

A single expression SQL function called similarity, which is a reasonable thing for somebody to have written before they heard of the trigram extension. Now install the extension.

```console runnable
$ psql -w -d learner -q -c "create extension pg_trgm" 2>&1
ERROR:  function "similarity" already exists with same argument types
CONTEXT:  SQL statement "CREATE FUNCTION similarity(text,text)
RETURNS float4
AS '$libdir/pg_trgm'
LANGUAGE C STRICT IMMUTABLE PARALLEL SAFE"
extension script file "pg_trgm--1.3.sql", near line 23
```

Three parts to that message and all three are useful. The error is a name collision. The context is the statement that collided, printed in full, which is the declaration straight out of the install script. And the last line names the script file and the line number inside it. That is the thing to notice: the server tells you which file and where, because the install script is a file on disk you can go and read.

The install was a single transaction, so there is nothing left behind.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname = 'pg_trgm') as installed, (select count(*) from pg_proc where proname = 'show_trgm' and pronamespace = 'public'::regnamespace) as objects_left_behind"
0|0
```

Not installed, and none of the other objects the script would have created exist either. An extension script that fails halfway leaves your database exactly as it was, which is worth knowing because it makes trying an install cheap. The failure is also the clearest possible argument for installing extensions into a schema of their own: a collision like this one can only happen because both things wanted the same name in the same schema.

Move the obstacle and the install works.

```console runnable
$ psql -w -d learner -q -c "drop function similarity(text, text)"
```

```console runnable
$ psql -w -d learner -q -c "create extension pg_trgm"
```

Thirty one functions, all in one schema.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select n.nspname as schema, count(*) as functions from pg_depend d join pg_proc p on p.oid = d.objid join pg_namespace n on n.oid = p.pronamespace where d.refclassid = 'pg_extension'::regclass and d.refobjid = (select oid from pg_extension where extname = 'pg_trgm') and d.classid = 'pg_proc'::regclass group by 1"
public|31
```

That is the schema the extension went into, and every one of those thirty one names is now taken in it. For an extension you are evaluating, that count is the real footprint, and the module on [[the-catalogs]] has the queries for listing it by kind.

## What your backup depends on

This is the consequence people meet last and should have thought about first. Make a table that uses the extension's type and an index that uses its operator class.

```console runnable
$ psql -w -d learner -q -c "create table te_t1 (id int primary key, props hstore, body text)"
```

```console runnable
$ psql -w -d learner -q -c "insert into te_t1 select g, ('a=>' || g)::hstore, 'body ' || g from generate_series(1, 10) g"
```

```console runnable
$ psql -w -d learner -q -c "create index te_i1 on te_t1 using gin (body gin_trgm_ops)"
```

Now dump the schema.

```console runnable
$ pg_dump -s -d learner > te-dump.sql
```

Fifty seven lines.

```console runnable
$ grep -c . te-dump.sql
57
```

The interesting ones.

```console runnable
$ grep -n "CREATE EXTENSION\|^CREATE TABLE\|^CREATE INDEX\|props public\|gin_trgm_ops" te-dump.sql
26:CREATE EXTENSION IF NOT EXISTS hstore WITH SCHEMA public;
40:CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA public;
58:CREATE TABLE public.te_t1 (
60:    props public.hstore,
79:CREATE INDEX te_i1 ON public.te_t1 USING gin (body public.gin_trgm_ops);
```

Two create extension statements, the table, the column with the extension's type, and the index with the extension's operator class. The extension's own definitions are not there.

```console runnable
$ grep -c "CREATE FUNCTION\|CREATE OPERATOR\|CREATE TYPE" te-dump.sql
0
```

Zero. Not one function, operator or type from either extension appears in the dump, which is the whole point of an extension being a unit: the dump records that this database depends on hstore and pg_trgm, and leaves it to the restore to install them. So a dump of a database with extensions is not self contained. Restoring it onto a server where those extensions are not available fails at line twenty six, and no amount of care with the dump itself prevents that. The thing to carry away is that every extension you install becomes a requirement of every machine you will ever restore this database onto, which is a far longer lived commitment than the install felt like. The module on [[backup-and-restore]] covers the restore side.

The dump program can be told about extensions in both directions.

```console runnable
$ pg_dump -s -d learner --extension=hstore | grep "CREATE EXTENSION"
CREATE EXTENSION IF NOT EXISTS hstore WITH SCHEMA public;
```

That form dumps only the named extension's statement, which is how you find out what one extension contributes to a dump. The other direction leaves it out.

```console runnable
$ pg_dump -s -d learner --exclude-extension=hstore | grep -c "CREATE EXTENSION"
1
```

One left, which is the other extension. Excluding one is occasionally what you want when the target server has it installed differently, and it is also a quick way to see how many of them a database has acquired.

## What a drop would take with it

Try to remove the extension while something is using it.

```console runnable
$ psql -w -d learner -q -c "drop extension hstore" 2>&1
ERROR:  cannot drop extension hstore because other objects depend on it
DETAIL:  column props of table te_t1 depends on type hstore
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The refusal names the column rather than the table, which makes the cascade narrower than it sounds but no less destructive: the cascade would drop that column and leave the table standing. One column is using the type here.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as columns_using_the_type from pg_attribute a join pg_class c on c.oid = a.attrelid where a.atttypid = 'hstore'::regtype and c.relkind = 'r'"
1
```

That count is the query to run before anybody proposes removing an extension from a live database. A type used by one column of one table is a morning's work. A type used by forty columns is a project, and the only way to find out is to ask. The same question has to be asked of operator classes, because an index built with one is a dependent too, and of functions, because a view or a default or a check constraint that calls one will hold the extension in place.

## Reading the version list as a maintenance record

Two extensions, two versions installed, and the number of versions the server has ever shipped.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select extname, extversion, (select count(*) from pg_available_extension_versions v where v.name = e.extname) as versions_shipped, (select max(version) from pg_available_extension_versions v where v.name = e.extname) as newest from pg_extension e where extname in ('hstore', 'pg_trgm') order by 1"
hstore|1.8|5|1.8
pg_trgm|1.6|4|1.6
```

Both are at the newest version available, which is what CREATE EXTENSION with no version clause gives you. The counts are the number of installable versions, and the scripts from the earlier section were more numerous than that because the upgrade chain reaches back past the oldest installable version. The function that knows about those paths says it exactly.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select source, target, path from pg_extension_update_paths('hstore') where target = '1.8' and path is not null order by source"
1.1|1.8|1.1--1.2--1.3--1.4--1.5--1.6--1.7--1.8
1.2|1.8|1.2--1.3--1.4--1.5--1.6--1.7--1.8
1.3|1.8|1.3--1.4--1.5--1.6--1.7--1.8
1.4|1.8|1.4--1.5--1.6--1.7--1.8
1.5|1.8|1.5--1.6--1.7--1.8
1.6|1.8|1.6--1.7--1.8
1.7|1.8|1.7--1.8
```

Seven sources, each with the list of scripts the server would run to bring it to the newest. Reading this before an upgrade is the one preparation that matters, because the long paths are the ones where something could change behaviour and because those scripts are the only description of what the upgrade does.

Across everything the server ships, most extensions have never changed their catalogue contents at all.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as never_upgraded from (select name from pg_available_extension_versions group by 1 having count(*) = 1) z"
35
```

Thirty five of sixty, with exactly one version each. The five busiest are the other end of the same scale.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select name, count(*) as versions from pg_available_extension_versions group by 1 order by 2 desc, 1 limit 5"
pageinspect|9
pg_stat_statements|9
btree_gist|7
amcheck|6
citext|5
```

Nine versions for a page inspection module and for the statistics one. That is not a warning; it is the opposite. A module with nine versions has had nine rounds of fixes and additions that somebody wrote an upgrade script for, which is what maintenance looks like. An extension with one version might be finished, or it might have been abandoned in 2013, and the version count alone does not tell you which. What does tell you is the dates on the repository and whether the latest version even has a script for your server's version.

Finally, the ten extensions that drag another one in with them, read from the catalogue rather than the files.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select v.name, v.requires from pg_available_extension_versions v where v.requires is not null and v.version = (select default_version from pg_available_extensions a where a.name = v.name) order by 1"
bool_plperl|{plperl}
bool_plperlu|{plperlu}
earthdistance|{cube}
hstore_plperl|{hstore,plperl}
hstore_plperlu|{hstore,plperlu}
hstore_plpython3u|{hstore,plpython3u}
jsonb_plperl|{plperl}
jsonb_plperlu|{plperlu}
jsonb_plpython3u|{plpython3u}
ltree_plpython3u|{ltree,plpython3u}
```

Every one of them is a bindings extension except the first distance one, which really does need the cube type to do its work. The rest make a type usable from inside a procedural language, which is why each of them requires both the type's extension and the language's. Installing one of those installs three things, and all three go in the dump.

## Taking the Postgres side out

```console runnable
$ psql -w -d learner -q -c "drop table te_t1"
```

```console runnable
$ psql -w -d learner -q -c "drop extension hstore"
```

```console runnable
$ psql -w -d learner -q -c "drop extension pg_trgm"
```

```console runnable
$ rm -f te-dump.sql
```

## The same question in MySQL

MySQL has no extension object, and the question there is not what to install but what is already loaded. Forty nine plugins.

```console runnable
$ mysql learner -tN -e "select count(*) from information_schema.plugins"
+----+
| 49 |
+----+
```

Grouped by what they do.

```console runnable
$ mysql learner -t -e "select plugin_type, count(*) as n from information_schema.plugins group by plugin_type order by n desc"
+--------------------+----+
| plugin_type        | n  |
+--------------------+----+
| INFORMATION SCHEMA | 27 |
| STORAGE ENGINE     | 13 |
| AUTHENTICATION     |  4 |
| AUDIT              |  2 |
| DAEMON             |  2 |
| FTPARSER           |  1 |
+--------------------+----+
```

Most of that is the server itself. Twenty seven of the forty nine are the information schema tables, thirteen are the storage engines, and the rest are authentication methods and audit and daemon hooks and one full text parser. A plugin in MySQL is the unit the server is built out of, not an addition somebody made to it, which is why the count is so high in a server nobody has added anything to.

Only one of the forty nine came from a file.

```console runnable
$ mysql learner -t -e "select plugin_name, plugin_status, plugin_type, load_option, plugin_library from information_schema.plugins where plugin_library is not null"
+-------------+---------------+----------------+-------------+----------------+
| plugin_name | plugin_status | plugin_type    | load_option | plugin_library |
+-------------+---------------+----------------+-------------+----------------+
| auth_socket | ACTIVE        | AUTHENTICATION | ON          | auth_socket.so |
+-------------+---------------+----------------+-------------+----------------+
```

Active, loaded from a library, and switched on. The other forty eight are compiled into the server binary and have no library at all, so there is nothing to judge about their provenance beyond the provenance of the server. The one that did come from a file is recorded in a table.

```console runnable
$ mysql learner -tN -e "select count(*) from mysql.plugin"
+---+
| 1 |
+---+
```

One row, which is the one plugin an install statement put there, and that table is what makes a plugin survive a restart. The newer interface has its own table and nothing in it.

```console runnable
$ mysql learner -tN -e "select count(*) from mysql.component"
+---+
| 0 |
+---+
```

Components are the replacement for plugins, with a cleaner interface and a service registry, and this server has none installed. Which is interesting, because the directory the server loads from is not empty.

```console runnable
$ mysql learner -t -e "select variable_name, variable_value from performance_schema.global_variables where variable_name in ('plugin_dir', 'version') order by variable_name"
+---------------+-------------------------+
| variable_name | variable_value          |
+---------------+-------------------------+
| plugin_dir    | /usr/lib/mysql/plugin/  |
| version       | 8.4.11-0ubuntu0.26.04.1 |
+---------------+-------------------------+
```

```console runnable
$ /bin/ls /usr/lib/mysql/plugin/ | wc -l
27
```

Twenty seven files, and the names say what the newer interface is for.

```console runnable
$ /bin/ls /usr/lib/mysql/plugin/ | head -6
adt_null.so
auth_socket.so
component_audit_api_message_emit.so
component_keyring_file.so
component_log_filter_dragnet.so
component_log_sink_json.so
```

The ones beginning with the newer prefix are components the server shipped and did not install: an audit message emitter, a keyring, two log filters and sinks. So MySQL has the same available and installed distinction Postgres has, with one difference that matters for this lesson: there is no catalogue of what is available. The Postgres server reads sixty control files and can tell you the comment and the default version and the trusted flag for each. The MySQL server reads nothing until you name a file, so finding out what is in that directory means listing it and knowing what the names mean.

The file itself looks like the Postgres one.

```console runnable
$ stat -c '%a %U:%G %s %n' /usr/lib/mysql/plugin/auth_socket.so
644 root:root 68096 /usr/lib/mysql/plugin/auth_socket.so
```

Root owned, not writable by anybody else, and the same size as a small Postgres module. It links against nothing interesting.

```console runnable
$ readelf -d /usr/lib/mysql/plugin/auth_socket.so | grep NEEDED | tr -s ' '
 0x0000000000000001 (NEEDED) Shared library: [libc.so.6]
 0x0000000000000001 (NEEDED) Shared library: [ld-linux-aarch64.so.1]
```

Which is right for a plugin whose job is to ask the operating system who is on the other end of a socket.

The statements that load one take a file name rather than a package name, and the error says so.

```console runnable
$ mysql learner -e "install plugin nosuch soname 'nosuch.so'" 2>&1 | head -1
ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/nosuch.so' (errno: 11 /usr/lib/mysql/plugin/nosuch.so: cannot open shared object file: No such file or directory)
```

The newer interface gives the same error with the prefix filled in.

```console runnable
$ mysql learner -e "install component 'file://component_nosuch'" 2>&1 | head -1
ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/component_nosuch.so' (errno: 11 /usr/lib/mysql/plugin/component_nosuch.so: cannot open shared object file: No such file or directory)
```

Both of those are worth reading side by side with the Postgres message about an extension that is not available. The Postgres error comes from a catalogue lookup and can tell you what the server does have; the MySQL error comes from the dynamic loader and can only tell you that one file is missing. The differences that follow from having no extension object are the ones the module on [[other-engines]] covers in general: a plugin is loaded for the whole server rather than installed in one database, so nothing tells you what a given schema depends on, nothing records a version the server tracks, there is no upgrade path between two versions, and no dependency is recorded against the tables that use what the plugin provides, so nothing refuses a drop.

## SQLite: compiled in, or a file on disk

SQLite is at the other end of the range. Everything is compiled in.

```console runnable
$ sqlite3 :memory: "select sqlite_version() as version, (select count(*) from pragma_function_list) as functions, (select count(*) from pragma_module_list where name not like 'pragma#_%' escape '#') as modules"
3.46.1|211|17
```

Two hundred and eleven functions and seventeen modules, in a library of about a megabyte, with nothing installed because there is nothing to install. The compile options say which of the optional pieces this build has.

```console runnable
$ sqlite3 :memory: "select * from pragma_compile_options where compile_options like '%LOAD_EXTENSION%' or compile_options like '%ENABLE_FTS%' or compile_options like '%ENABLE_RTREE%'"
ENABLE_FTS3
ENABLE_FTS3_PARENTHESIS
ENABLE_FTS4
ENABLE_FTS5
ENABLE_LOAD_EXTENSION
ENABLE_RTREE
```

Full text search in four generations, the spatial index, and the ability to load an extension at run time. That last one is the only part of this lesson that applies here, and whether it is available at all is a property of how the library was compiled rather than anything a user can change.

Loading one is opening a shared library, and the error for a library that is not there is the honest version of what the feature is.

```console runnable
$ sqlite3 :memory: ".load /var/tmp/nosuch" 2>&1 | head -1
Error: /var/tmp/nosuch.so: cannot open shared object file: No such file or directory
```

The function form of the same thing appends the suffix itself, so a path that already has it gets it twice.

```console runnable
$ sqlite3 :memory: "select load_extension('/var/tmp/nosuch.so')" 2>&1 | head -1
Error: stepping, /var/tmp/nosuch.so.so: cannot open shared object file: No such file or directory
```

No catalogue of what is available, no version the engine tracks, no dependency recorded against anything that uses it, and no privilege check, because there is no server and no second user to protect anything from. Judging an extension there is judging a shared library you are about to load into your own process, which is the same judgement you would make about any library your program links against.

## Clearing up

Nothing is left in any of the three.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension) as extensions_left, (select count(*) from pg_proc where proname = 'similarity' and pronamespace = 'public'::regnamespace) as functions_left, (select count(*) from pg_class where relname like 'te#_%' escape '#') as relations_left"
1|0|0
```

```console runnable
$ ls te-dump.sql 2>&1 | sed 's/.*: //'
No such file or directory
```

## What to remember

An extension is two files, a control file and an install script, plus a shared library, and all three were put there by something you can ask the package manager about.

The control file is the specification: a default version, the library path, and the three flags that decide whether an ordinary role may install it, whether it can be moved to another schema, and whether it drags another extension in with it.

Grep the install script for security definer, for grants to public, and for a set search path, in that order; one script in the hundred and eighty four the server ships has the first, and it revokes the function from public in the same file.

A C function in an extension is a catalogue row naming a symbol in a library, with no body and no sandbox, running as the operating system user the server runs as, so installing such an extension is a decision about the machine and not only about the database.

The trusted flag says an ordinary role may run the install script; it says nothing about what the installed code can then do.

What a library links against is a good summary of what it does, and a module that links against nothing but the C library cannot be talking to the network.

An extension can install perfectly and still not work, because its library may need to have been loaded into the postmaster at startup, which is a configuration line and a restart rather than a statement.

An install script runs in one transaction, so a failure leaves nothing behind, and the error names the script file and the line inside it.

A dump records that the database depends on an extension and contains none of its definitions, so every extension you install becomes a requirement of every machine you will ever restore onto.

Before proposing to remove an extension, count the columns using its types and the indexes using its operator classes, because the cascade is narrow and destructive at the same time.
```quiz
id: te-q1
question: You run the package manager's file lookup on an extension's control file, on its shared library and on the server binary, and all three name the same package. What have you learned?
options:
  - text: The extension's script and library arrived with the server itself, so there is nothing to judge that you have not judged by running this server
    correct: true
    explain: Provenance is the cheapest check there is, and that answer is the strongest result it can give. The same package that put the server on the machine put the extension's two files there, which means they inherit the distribution's signing, its security updates and its bug reports. An extension from a third party names a different package, and a file no package owns at all gives no answer, which is itself a finding.
  - text: The extension is installed in every database on the server
    why: Availability is a property of the machine and installation is a row in one database's catalogue. A file lookup says nothing about either.
  - text: The extension is trusted, so an ordinary role may install it
    why: Trusted is a line in the control file and a column in the catalogue. The package the file came from has nothing to do with it.
  - text: The library and the script are guaranteed to be at the same version
    why: It is a good sign and the usual arrangement, but the versions are in the file names and in the control file, and those are what to read.
```
```quiz
id: te-q2
question: An extension's control file says it is trusted. What does that let a role do, and what does it promise about the installed code?
options:
  - text: A role with create privileges may run the install script, and nothing at all is promised about what the installed functions may then do
    correct: true
    explain: Trusted is a claim the author makes about their install script, and the server takes their word for it. The functions that script creates are still C functions in a shared library, running as the operating system user the server runs as with no sandbox of any kind. The flag decides who may install; it decides nothing about what the code can reach afterwards.
  - text: The extension's functions run with the privileges of the role that called them rather than the owner
    why: That is the difference between a plain function and a security definer one, and it is declared per function. The trusted flag is about installation.
  - text: The extension contains no C code, which is why an ordinary role is allowed to install it
    why: Of the server's own trusted extensions, most are C modules. Trusted says nothing about the language.
  - text: The server has verified the install script creates nothing dangerous
    why: Nothing verifies it. The flag is a line in a text file that the extension's author wrote.
```
```quiz
id: te-q3
question: Of the hundred and eighty four install scripts the server ships, exactly one declares a function as security definer. What else is in that same script, and why does it matter?
options:
  - text: Two revoke statements taking that function away from public, so the dangerous form is unavailable to anybody who was not granted it explicitly
    correct: true
    explain: The function is dblink's unsafe connect, which runs as the extension's owner and can therefore borrow the server's own identity. Its author closed the hole in the file that opened it, which is what a careful install script looks like. Finding a security definer declaration is not a reason to refuse an extension; finding one with no accompanying revoke is a reason to ask what it does.
  - text: A grant of execute on that function to public, which is why it is worth reading
    why: The grants to public in the shipped scripts are ten select statements on monitoring views. No script grants execute on a function to public.
  - text: A set search path at the top of the script, which is what makes a security definer function safe
    why: Thirteen scripts do set a search path and it is a good habit, but it is not what protects this function. The revokes are.
  - text: Nothing, because the extension is not trusted and therefore needs a superuser anyway
    why: Needing a superuser to install is not the same as needing one to call. Anybody could have called the function once it existed, which is why it was revoked.
```
```quiz
id: te-q4
question: You ask the server for the definition of a function that came from a C extension and the output has no body, only a library path and a symbol name. What is that telling you about what the function can do?
options:
  - text: It is machine code running inside the server process as the operating system user the server runs as, with no interpreter and no sandbox between it and the machine
    correct: true
    explain: The catalogue row is only a pointer, saying that these argument types mean jumping to that symbol in that shared object. The language catalogue confirms it from the other side, since C has no call handler at all because there is nothing to interpret. Once such a function has been called, no privilege check applies to anything it does; it can open files and sockets and call anything the process can call. That is the decision you make when you install an extension that ships a library.
  - text: The body is stored elsewhere in the catalogue and can be read with a different function
    why: There is no body. The implementation is compiled into the shared object and the catalogue holds only the symbol name.
  - text: The function runs in a restricted interpreter, which is what the parallel safe marking means
    why: Parallel safe is a promise about whether the planner may run it in a worker. It is not a restriction on the code.
  - text: The function will be loaded only when the extension is marked trusted
    why: The library is loaded on first use regardless of the trusted flag, which concerns who may run the install script.
```
```quiz
id: te-q5
question: Three shared libraries from three extensions have different lists of libraries they need, where one needs only the C library and the loader, one adds a cryptographic library and a compression library, and one adds the client library. What does the third one tell you?
options:
  - text: That extension reads another database by being a client of it, which is a thing to know before installing code that opens network connections from inside the server
    correct: true
    explain: The dynamic section is a short, honest summary of what a module does. Nothing but the C library means the code works on data the server handed it and cannot be talking to the network. A cryptographic library means cryptography. The client library means this module makes outbound database connections from inside the server process, on behalf of whoever ran the query, which is exactly why wrappers of that kind are not trusted.
  - text: The extension cannot be installed until the client library is installed separately
    why: It is already there, since the server package depends on it. The reading is about what the code does, not about a missing dependency.
  - text: The extension's functions will run as the client rather than as the server
    why: Everything a C function does happens in the backend process. The client library is how it talks to another server, not a change of identity.
  - text: The extension requires another extension, which is why it needs a second library
    why: Requires is a line in the control file and names extensions, not shared libraries. These two things are unrelated.
```
```quiz
id: te-q6
question: You install an extension, the statement succeeds, nine objects are recorded against it, and reading its view is an error saying it must be loaded via shared preload libraries. What is wrong?
options:
  - text: Nothing is wrong with the installation; the library has to be loaded into the postmaster at startup for the shared memory its function needs to exist, so the fix is a configuration line and a restart
    correct: true
    explain: The SQL half installed perfectly. The C half expects a block of shared memory that is only allocated if the library was loaded before any backend existed, which is what the postmaster level setting does and why it needs a restart. This is the most common surprise in the whole module, and reading an extension's documentation for those words before you plan the install is the difference between a maintenance window and an outage.
  - text: The install was rolled back, so the extension is not really there
    why: The extension and all nine of its objects are recorded. The failure happens when the function runs, not when it is created.
  - text: The role reading the view has not been granted select on it
    why: Both views carry grants from the install script, and a privilege failure says so. This error comes from inside the function.
  - text: The extension needs another extension that is not installed
    why: A missing requirement is refused at install time with a message naming it. This statement succeeded.
```
```quiz
id: te-q7
question: An install fails because one of the functions it declares collides with a function somebody had already created in that schema. What state is the database in afterwards, and what does the error give you?
options:
  - text: Exactly the state it was in before, and the message names the script file and the line number inside it
    correct: true
    explain: The script runs in one transaction, so a failure halfway leaves nothing behind, which makes trying an install cheap. The error has three useful parts, which are the collision, the full statement that collided printed as context, and the file and line it came from, because the install script is a text file on disk you can go and read. It is also the clearest argument for installing an extension into a schema of its own, since the collision could only happen because both things wanted one name in one schema.
  - text: The extension is recorded as installed but incomplete, and has to be dropped before trying again
    why: There is no half installed state. The extension catalogue has no row and none of the script's objects exist.
  - text: The objects created before the failing statement are left behind and have to be dropped by hand
    why: They would be, if the script were not one transaction. It is, so they are rolled back with everything else.
  - text: The error names the extension only, since the script is inside the library
    why: The script is a file beside the control file, and the message names it and the line.
```
```quiz
id: te-q8
question: A schema only dump of a database that uses two extensions is fifty seven lines, and a grep for create function, create operator and create type over it returns zero. What follows for a restore?
options:
  - text: The dump records only that the database depends on those extensions, so the restore fails unless both are available on the target server
    correct: true
    explain: That is what makes an extension a unit, since the dump carries two create extension statements, the table, the column with the extension's type and the index with its operator class, and none of the definitions. A dump of a database with extensions is therefore not self contained, and every extension you install becomes a requirement of every machine you will ever restore that database onto. It is a far longer lived commitment than the install felt like.
  - text: The restore will recreate the extensions from the dump, since their objects are implied by the statements
    why: The create extension statement runs the script on the target server, which means the files have to be there. Nothing is recreated from the dump.
  - text: The extensions were installed in another schema, which is why their objects are missing
    why: They are in the schema the dump qualifies the type and operator class with. Their definitions are left out on purpose, wherever they live.
  - text: The dump needs an option to include extension objects, and the default left them out
    why: There is no such option. The two options the program has select or exclude the create extension statements themselves.
```
```quiz
id: te-q9
question: Dropping an extension is refused and the detail line names a column of a table rather than the table. What would a cascade do, and what is the right query to run first?
options:
  - text: The cascade would drop that column and leave the table standing, so count the columns using the extension's types and the indexes using its operator classes before anybody proposes it
    correct: true
    explain: The dependency is recorded per object, which makes the cascade narrower than the word sounds and no less destructive, since a dropped column takes its data with it and nothing warns you twice. One column of one table is a morning's work and forty columns is a project, and the only way to know is to ask. The same question has to be asked of operator classes, because an index built with one is a dependent too, and of functions, because a view or a default or a check constraint that calls one holds the extension in place.
  - text: The cascade would drop the table, which is why the refusal mentions it
    why: The refusal mentions the column precisely because that is the dependent object. The table is not one.
  - text: The cascade would convert the column to text, keeping the data
    why: Nothing converts anything. A cascade drops dependents.
  - text: The drop can be forced by dropping the index first, since an index is the only real dependent
    why: The index is one kind of dependent and the column is another. Dropping the index changes nothing about the column.
```

```task
id: p-te-files
title: "Read an extension's files before you install it"
folder: /home/learner/lab/te-files
timeout: 300
setup: |
  mkdir -p /home/learner/lab/te-files
  rm -f /home/learner/lab/te-files/one.txt /home/learner/lab/te-files/two.txt /home/learner/lab/te-files/three.txt /home/learner/lab/te-files/four.txt
  psql -w -d learner -q -c "drop extension if exists hstore cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists pg_trgm cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists dblink cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists pg_stat_statements cascade" > /dev/null 2>&1
goal: |
  Work in `/home/learner/lab/te-files`. Nothing has to be installed for any of this. Drop anything an earlier run left behind, then record:

  1. `one.txt` -- the available, installed and version counts; the library directory, the share directory and the server version out of the configuration view; the package that owns the control file, the library and the server binary; the package version and maintainer with the address cut out; the mode, owner and size of the control file and the library; and the number of paths the package lists under the extension directory and under the library directory.
  2. `two.txt` -- the whole control file for hstore and the whole one for earthdistance; the total key lines across all sixty control files; how many say they are trusted; how many say they cannot be relocated; the schema lines with their count; and how many name a required extension.
  3. `three.txt` -- the version, superuser, trusted, relocatable and schema columns for hstore, dblink and plpgsql at their default versions; the version, trusted and superuser totals; the number of install scripts on disk; for five extensions the base script with its line, function and C function counts; the number of scripts each of those five ships; and the first three lines of one base script.
  4. `four.txt` -- every install script that declares a function as security definer; that declaration with the three lines after it; every revoke or grant in the same script; the grants to public across all the scripts with their counts; and the number of scripts that grant something to public, that revoke anything, and that set a search path.
hints:
  - 'The trusted and superuser flags are columns of pg_available_extension_versions, one row per version.'
  - 'pg_config is a view, so select name and setting from it rather than calling it as a function.'
  - 'A base install script has one version in its name, so filter out the ones with two.'
  - 'The maintainer field holds an address in angle brackets, and a sed substitution takes it out.'
solution: |
  cd /home/learner/lab/te-files
  rm -f one.txt two.txt three.txt four.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as available, (select count(*) from pg_extension) as installed, (select count(*) from pg_available_extension_versions) as versions from pg_available_extensions" > one.txt
  psql -w -d learner -q -tA -F '|' -c "select name, setting from pg_config where name in ('PKGLIBDIR', 'SHAREDIR', 'VERSION') order by 1" >> one.txt
  dpkg -S /usr/share/postgresql/18/extension/hstore.control >> one.txt
  dpkg -S /usr/lib/postgresql/18/lib/hstore.so >> one.txt
  dpkg -S /usr/lib/postgresql/18/bin/postgres >> one.txt
  dpkg-query -W -f '${Package}|${Version}|${Maintainer}\n' postgresql-18 | sed 's/<.*>//' >> one.txt
  stat -c '%a %U:%G %s %n' /usr/share/postgresql/18/extension/hstore.control /usr/lib/postgresql/18/lib/hstore.so >> one.txt
  dpkg -L postgresql-18 | grep -c "/extension/" >> one.txt
  dpkg -L postgresql-18 | grep -c "/lib/postgresql/18/lib/" >> one.txt
  /bin/cat /usr/share/postgresql/18/extension/hstore.control > two.txt
  /bin/cat /usr/share/postgresql/18/extension/earthdistance.control >> two.txt
  grep -c . /usr/share/postgresql/18/extension/*.control | awk -F: '{s+=$2} END {print s " key lines in " NR " control files"}' >> two.txt
  grep -l "^trusted" /usr/share/postgresql/18/extension/*.control | wc -l >> two.txt
  grep -l "^relocatable = false" /usr/share/postgresql/18/extension/*.control | wc -l >> two.txt
  grep -h "^schema" /usr/share/postgresql/18/extension/*.control | sort | uniq -c >> two.txt
  grep -l "^requires" /usr/share/postgresql/18/extension/*.control | wc -l >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select name, version, superuser, trusted, relocatable, coalesce(schema, 'anywhere') as schema from pg_available_extension_versions where name in ('hstore', 'dblink', 'plpgsql') and version = (select default_version from pg_available_extensions a where a.name = pg_available_extension_versions.name) order by 1" > three.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as versions, count(*) filter (where trusted) as trusted_versions, count(*) filter (where superuser) as superuser_versions from pg_available_extension_versions" >> three.txt
  /bin/ls /usr/share/postgresql/18/extension/ | grep -c "\.sql$" >> three.txt
  for E in hstore pgcrypto pg_trgm postgres_fdw dblink; do B=$(/bin/ls /usr/share/postgresql/18/extension/$E--*.sql | grep -v -- "--.*--" | head -1); printf '%s|%s|%s lines|%s functions|%s in C\n' $E "$(basename $B)" "$(grep -c . $B)" "$(grep -ci "create function" $B)" "$(grep -ci "language c" $B)"; done >> three.txt
  for E in hstore pgcrypto pg_trgm postgres_fdw dblink; do printf '%s|%s scripts\n' $E "$(/bin/ls /usr/share/postgresql/18/extension/$E--*.sql | wc -l)"; done >> three.txt
  head -3 /usr/share/postgresql/18/extension/hstore--1.4.sql >> three.txt
  grep -li "security definer" /usr/share/postgresql/18/extension/*.sql | sed 's|.*/||' > four.txt
  grep -i -A3 "CREATE FUNCTION dblink_connect_u (text, text)" /usr/share/postgresql/18/extension/dblink--1.2.sql >> four.txt
  grep -i "REVOKE\|GRANT" /usr/share/postgresql/18/extension/dblink--1.2.sql >> four.txt
  grep -hi "grant .* to public" /usr/share/postgresql/18/extension/*.sql | sort | uniq -c | sort -rn >> four.txt
  grep -li "grant .* to public" /usr/share/postgresql/18/extension/*.sql | wc -l >> four.txt
  grep -li "revoke" /usr/share/postgresql/18/extension/*.sql | wc -l >> four.txt
  grep -li "set search_path" /usr/share/postgresql/18/extension/*.sql | wc -l >> four.txt
checks:
  - name: "one.txt holds the counts, the directories and the package the files came from"
    run: cd /home/learner/lab/te-files && test -s one.txt && cat one.txt
    expect: |
      60|1|131
      PKGLIBDIR|/usr/lib/postgresql/18/lib
      SHAREDIR|/usr/share/postgresql/18
      VERSION|PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
      postgresql-18: /usr/share/postgresql/18/extension/hstore.control
      postgresql-18: /usr/lib/postgresql/18/lib/hstore.so
      postgresql-18: /usr/lib/postgresql/18/bin/postgres
      postgresql-18|18.6-0ubuntu0.26.04.1|Ubuntu Developers 
      644 root:root 173 /usr/share/postgresql/18/extension/hstore.control
      644 root:root 67872 /usr/lib/postgresql/18/lib/hstore.so
      216
      80
  - name: "two.txt holds both control files and the flag counts across all sixty"
    run: cd /home/learner/lab/te-files && test -s two.txt && cat two.txt
    expect: |
      # hstore extension
      comment = 'data type for storing sets of (key, value) pairs'
      default_version = '1.8'
      module_pathname = '$libdir/hstore'
      relocatable = true
      trusted = true
      # earthdistance extension
      comment = 'calculate great-circle distances on the surface of the Earth'
      default_version = '1.2'
      module_pathname = '$libdir/earthdistance'
      relocatable = true
      requires = 'cube'
      347 key lines in 60 control files
      25
      7
            6 schema = pg_catalog
      10
  - name: "three.txt holds the catalogue flags and the script measurements"
    run: cd /home/learner/lab/te-files && test -s three.txt && cat three.txt
    expect: |
      dblink|1.2|t|f|t|anywhere
      hstore|1.8|t|t|t|anywhere
      plpgsql|1.0|t|t|f|pg_catalog
      131|61|131
      184
      hstore|hstore--1.4.sql|458 lines|57 functions|57 in C
      pgcrypto|pgcrypto--1.3.sql|180 lines|36 functions|36 in C
      pg_trgm|pg_trgm--1.3.sql|207 lines|25 functions|25 in C
      postgres_fdw|postgres_fdw--1.0.sql|14 lines|2 functions|2 in C
      dblink|dblink--1.2.sql|189 lines|41 functions|41 in C
      hstore|8 scripts
      pgcrypto|5 scripts
      pg_trgm|7 scripts
      postgres_fdw|3 scripts
      dblink|3 scripts
      /* contrib/hstore/hstore--1.4.sql */

      -- complain if script is sourced in psql, rather than via CREATE EXTENSION
  - name: "four.txt holds the security definer declaration and the grant and revoke counts"
    run: cd /home/learner/lab/te-files && test -s four.txt && cat four.txt
    expect: |
      dblink--1.2.sql
      CREATE FUNCTION dblink_connect_u (text, text)
      RETURNS text
      AS 'MODULE_PATHNAME','dblink_connect'
      LANGUAGE C STRICT PARALLEL RESTRICTED SECURITY DEFINER;
      -- privileges are revoked from public
      REVOKE ALL ON FUNCTION dblink_connect_u (text) FROM public;
      REVOKE ALL ON FUNCTION dblink_connect_u (text, text) FROM public;
            9 GRANT SELECT ON pg_stat_statements TO PUBLIC;
            1 GRANT SELECT ON pg_stat_statements_info TO PUBLIC;
      9
      22
      13
```

```task
id: p-te-code
title: "What a C function is, and an install that does not work"
folder: /home/learner/lab/te-code
timeout: 300
setup: |
  mkdir -p /home/learner/lab/te-code
  rm -f /home/learner/lab/te-code/one.txt /home/learner/lab/te-code/two.txt /home/learner/lab/te-code/three.txt /home/learner/lab/te-code/four.txt
  psql -w -d learner -q -c "drop extension if exists hstore cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists pg_trgm cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists dblink cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists pg_stat_statements cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop function if exists similarity(text, text)" > /dev/null 2>&1
goal: |
  Work in `/home/learner/lab/te-code`. Drop anything an earlier run left behind, then record:

  1. `one.txt` -- install hstore, then the definition the server writes for its two argument function of the same name; that function's source, binary, volatility, security definer, leakproof and parallel columns; the extension's function count with how many are in C, security definer and leakproof; the library search path setting; every language with whether it is trusted and whether it has no call handler; and the number of C functions in the database that are not this extension's, with the number of libraries they point at.
  2. `two.txt` -- a label line of your own first, then the libraries hstore, pgcrypto and postgres_fdw each need; the magic block symbol and the symbol the catalogue named, read out of hstore's library; and the size and exported function count of five libraries.
  3. `three.txt` -- install dblink, then both of its connect functions with their argument counts, whether each is security definer and whether public may run it; the same three counts for the whole extension; every installed extension with its owner, schema and relocatable flag; then drop dblink and record the number of shared objects in the library directory, how many of them have no control file, the first eight of those names, and the three preload settings with their contexts.
  4. `four.txt` -- install pg_stat_statements and record what reading its view says, the number of objects it created, and its two views with whether they carry grants; drop it; then create a function called similarity of your own, record what installing pg_trgm says and the count that proves nothing was left behind; drop your function, install pg_trgm properly and record the schema its functions went into with how many there are; then drop both extensions and record the counts that prove nothing is left.
hints:
  - 'pg_get_functiondef takes a regprocedure, so cast the signature with a double colon.'
  - 'An extension owns an object through a pg_depend row whose refclassid is the extension catalogue.'
  - 'readelf -d prints the NEEDED lines, and tr -s squeezes the spacing so the output is stable.'
  - 'A check fails on a file whose first line is indented, so echo a label before the first readelf.'
solution: |
  cd /home/learner/lab/te-code
  rm -f one.txt two.txt three.txt four.txt
  psql -w -d learner -q -c "create extension hstore"
  psql -w -d learner -q -tA -c "select pg_get_functiondef('hstore(text,text)'::regprocedure)" > one.txt
  psql -w -d learner -q -tA -F '|' -c "select prosrc, probin, provolatile, prosecdef, proleakproof, proparallel from pg_proc where oid = 'hstore(text,text)'::regprocedure" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as functions, count(*) filter (where prolang = (select oid from pg_language where lanname = 'c')) as in_c, count(*) filter (where prosecdef) as security_definer, count(*) filter (where proleakproof) as leakproof from pg_proc where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_proc'::regclass)" >> one.txt
  psql -w -d learner -q -tA -c "select current_setting('dynamic_library_path')" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select lanname, lanpltrusted, lanplcallfoid = 0 as no_handler from pg_language order by 1" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as c_functions, count(distinct probin) as libraries from pg_proc where prolang = (select oid from pg_language where lanname = 'c') and probin not like '%hstore%'" >> one.txt
  echo "== what three libraries need" > two.txt
  readelf -d /usr/lib/postgresql/18/lib/hstore.so | grep NEEDED | tr -s ' ' >> two.txt
  readelf -d /usr/lib/postgresql/18/lib/pgcrypto.so | grep NEEDED | tr -s ' ' >> two.txt
  readelf -d /usr/lib/postgresql/18/lib/postgres_fdw.so | grep NEEDED | tr -s ' ' >> two.txt
  readelf --dyn-syms /usr/lib/postgresql/18/lib/hstore.so | grep -o "Pg_magic_func" | head -1 >> two.txt
  readelf --dyn-syms /usr/lib/postgresql/18/lib/hstore.so | grep -o "hstore_from_text$" | head -1 >> two.txt
  for L in hstore pgcrypto postgres_fdw dblink pg_trgm; do printf '%s|%s bytes|%s exported functions\n' $L "$(stat -c %s /usr/lib/postgresql/18/lib/$L.so)" "$(readelf --dyn-syms /usr/lib/postgresql/18/lib/$L.so | grep -c 'FUNC    GLOBAL')"; done >> two.txt
  psql -w -d learner -q -c "create extension dblink"
  psql -w -d learner -q -tA -F '|' -c "select proname, pronargs, prosecdef, has_function_privilege('public', p.oid, 'execute') as public_may_run from pg_proc p where proname in ('dblink_connect', 'dblink_connect_u') and pronamespace = 'public'::regnamespace order by 1, pronargs" > three.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as functions, count(*) filter (where prosecdef) as security_definer, count(*) filter (where not has_function_privilege('public', p.oid, 'execute')) as not_for_public from pg_proc p where p.oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'dblink') and classid = 'pg_proc'::regclass)" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select extname, extowner::regrole::text as owner, extnamespace::regnamespace::text as schema, extrelocatable from pg_extension order by 1" >> three.txt
  psql -w -d learner -q -c "drop extension dblink"
  /bin/ls /usr/lib/postgresql/18/lib/*.so | wc -l >> three.txt
  for F in /usr/lib/postgresql/18/lib/*.so; do N=$(basename $F .so); if [ ! -f /usr/share/postgresql/18/extension/$N.control ]; then echo $N; fi; done | wc -l >> three.txt
  for F in /usr/lib/postgresql/18/lib/*.so; do N=$(basename $F .so); if [ ! -f /usr/share/postgresql/18/extension/$N.control ]; then echo $N; fi; done | head -8 >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select name, coalesce(nullif(setting, ''), 'nothing') as setting, context from pg_settings where name in ('shared_preload_libraries', 'session_preload_libraries', 'local_preload_libraries') order by 1" >> three.txt
  psql -w -d learner -q -c "create extension pg_stat_statements"
  psql -w -d learner -q -tA -c "select count(*) from pg_stat_statements" > four.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select count(*) as objects from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'pg_stat_statements')" >> four.txt
  psql -w -d learner -q -tA -F '|' -c "select relname, relkind, relacl is not null as carries_grants from pg_class where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'pg_stat_statements') and classid = 'pg_class'::regclass) order by 1" >> four.txt
  psql -w -d learner -q -c "drop extension pg_stat_statements"
  psql -w -d learner -q -c "create function similarity(text, text) returns float8 language sql immutable return 0.5"
  psql -w -d learner -q -c "create extension pg_trgm" >> four.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname = 'pg_trgm') as installed, (select count(*) from pg_proc where proname = 'show_trgm' and pronamespace = 'public'::regnamespace) as objects_left_behind" >> four.txt
  psql -w -d learner -q -c "drop function similarity(text, text)"
  psql -w -d learner -q -c "create extension pg_trgm"
  psql -w -d learner -q -tA -F '|' -c "select n.nspname as schema, count(*) as functions from pg_depend d join pg_proc p on p.oid = d.objid join pg_namespace n on n.oid = p.pronamespace where d.refclassid = 'pg_extension'::regclass and d.refobjid = (select oid from pg_extension where extname = 'pg_trgm') and d.classid = 'pg_proc'::regclass group by 1" >> four.txt
  psql -w -d learner -q -c "drop extension hstore"
  psql -w -d learner -q -c "drop extension pg_trgm"
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension) as extensions_left, (select count(*) from pg_proc where proname = 'similarity' and pronamespace = 'public'::regnamespace) as functions_left" >> four.txt
checks:
  - name: "one.txt holds the function definition, the languages and the C function counts"
    run: cd /home/learner/lab/te-code && test -s one.txt && cat one.txt
    expect: |
      CREATE OR REPLACE FUNCTION public.hstore(text, text)
       RETURNS hstore
       LANGUAGE c
       IMMUTABLE PARALLEL SAFE
      AS '$libdir/hstore', $function$hstore_from_text$function$

      hstore_from_text|$libdir/hstore|i|f|f|s
      60|60|0|0
      $libdir
      c|f|t
      internal|f|t
      plpgsql|t|f
      sql|t|t
      89|26
  - name: "two.txt holds what each library needs and the two symbols"
    run: cd /home/learner/lab/te-code && test -s two.txt && cat two.txt
    expect: |
      == what three libraries need
       0x0000000000000001 (NEEDED) Shared library: [libc.so.6]
       0x0000000000000001 (NEEDED) Shared library: [ld-linux-aarch64.so.1]
       0x0000000000000001 (NEEDED) Shared library: [libcrypto.so.3]
       0x0000000000000001 (NEEDED) Shared library: [libz.so.1]
       0x0000000000000001 (NEEDED) Shared library: [libc.so.6]
       0x0000000000000001 (NEEDED) Shared library: [ld-linux-aarch64.so.1]
       0x0000000000000001 (NEEDED) Shared library: [libpq.so.5]
       0x0000000000000001 (NEEDED) Shared library: [libc.so.6]
       0x0000000000000001 (NEEDED) Shared library: [ld-linux-aarch64.so.1]
      Pg_magic_func
      hstore_from_text
      hstore|67872 bytes|154 exported functions
      pgcrypto|134160 bytes|123 exported functions
      postgres_fdw|133408 bytes|66 exported functions
      dblink|67872 bytes|83 exported functions
      pg_trgm|67904 bytes|73 exported functions
  - name: "three.txt holds the two connect functions, the owners and the preload settings"
    run: cd /home/learner/lab/te-code && test -s three.txt && cat three.txt
    expect: |
      dblink_connect|1|f|t
      dblink_connect|2|f|t
      dblink_connect_u|1|t|f
      dblink_connect_u|2|t|f
      41|2|2
      dblink|learner|public|t
      hstore|learner|public|t
      plpgsql|postgres|pg_catalog|f
      91
      43
      _int
      auth_delay
      auto_explain
      basebackup_to_shell
      basic_archive
      cyrillic_and_mic
      dict_snowball
      euc2004_sjis2004
      local_preload_libraries|nothing|user
      session_preload_libraries|nothing|superuser
      shared_preload_libraries|nothing|postmaster
  - name: "four.txt holds the extension that does not work and the one that will not install"
    run: cd /home/learner/lab/te-code && test -s four.txt && cat four.txt
    expect: |
      ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
      9
      pg_stat_statements|v|t
      pg_stat_statements_info|v|t
      ERROR:  function "similarity" already exists with same argument types
      CONTEXT:  SQL statement "CREATE FUNCTION similarity(text,text)
      RETURNS float4
      AS '$libdir/pg_trgm'
      LANGUAGE C STRICT IMMUTABLE PARALLEL SAFE"
      extension script file "pg_trgm--1.3.sql", near line 23
      0|0
      public|31
      1|0
```

```task
id: p-te-depends
title: "What a dump depends on, and the same question elsewhere"
folder: /home/learner/lab/te-depends
timeout: 300
setup: |
  mkdir -p /home/learner/lab/te-depends
  rm -f /home/learner/lab/te-depends/one.txt /home/learner/lab/te-depends/two.txt /home/learner/lab/te-depends/three.txt /home/learner/lab/te-depends/four.txt /home/learner/lab/te-depends/te-dump.sql
  psql -w -d learner -q -c "drop table if exists te_t1" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists hstore cascade" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists pg_trgm cascade" > /dev/null 2>&1
goal: |
  Work in `/home/learner/lab/te-depends`. Drop anything an earlier run left behind, then record:

  1. `one.txt` -- install hstore and pg_trgm, make a table with a column of the extension's type and ten rows in it and an index using the other extension's operator class, dump the schema into a file beside your answers, then record how many create extension statements the dump holds and what they are; the number of create function, operator and type lines belonging to either extension; the column line and the index line; the one statement a dump of only hstore produces; and the number left when hstore is excluded.
  2. `two.txt` -- what dropping hstore says while the column still uses it; the number of columns using the type; both extensions with their installed version, the number of versions shipped and the newest one; every update path to the newest version of hstore with the scripts it would run; the number of extensions the server ships in exactly one version; the five that ship the most; and every extension whose default version requires another.
  3. `three.txt` -- the MySQL plugins grouped by type; the only one that came from a file with its status and load option; the number of rows in the plugin table and in the component table; the plugin directory and the server version; the number of files in that directory and the first six of them; the mode, owner and size of the one plugin library; and what installing a plugin and a component that do not exist say.
  4. `four.txt` -- the SQLite version with its function and module counts; the compile options for loading an extension, for full text search and for the spatial index; what loading a library that is not there says through the dot command and through the function; and then the counts that prove nothing is left in the database and that your dump file is gone.
hints:
  - 'pg_dump writes to standard output, so redirect it into a file in the task folder.'
  - 'A grep count of zero still prints a zero, which is the reading the file wants.'
  - 'pg_extension_update_paths takes the extension name and gives a row per source version.'
  - 'The dot command and the function form of loading a library in SQLite append the suffix differently.'
solution: |
  cd /home/learner/lab/te-depends
  rm -f one.txt two.txt three.txt four.txt te-dump.sql
  psql -w -d learner -q -c "create extension hstore"
  psql -w -d learner -q -c "create extension pg_trgm"
  psql -w -d learner -q -c "create table te_t1 (id int primary key, props hstore, body text)"
  psql -w -d learner -q -c "insert into te_t1 select g, ('a=>' || g)::hstore, 'body ' || g from generate_series(1, 10) g"
  psql -w -d learner -q -c "create index te_i1 on te_t1 using gin (body gin_trgm_ops)"
  pg_dump -s -d learner > te-dump.sql
  grep -c "^CREATE EXTENSION" te-dump.sql > one.txt
  grep "^CREATE EXTENSION" te-dump.sql >> one.txt
  grep -c "^CREATE FUNCTION public.hstore\|^CREATE OPERATOR\|^CREATE TYPE public.hstore" te-dump.sql >> one.txt
  grep "props public\|gin_trgm_ops" te-dump.sql >> one.txt
  pg_dump -s -d learner --extension=hstore | grep "CREATE EXTENSION" >> one.txt
  pg_dump -s -d learner --exclude-extension=hstore | grep -c "CREATE EXTENSION" >> one.txt
  psql -w -d learner -q -c "drop extension hstore" > two.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select count(*) as columns_using_the_type from pg_attribute a join pg_class c on c.oid = a.attrelid where a.atttypid = 'hstore'::regtype and c.relkind = 'r'" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select extname, extversion, (select count(*) from pg_available_extension_versions v where v.name = e.extname) as versions_shipped, (select max(version) from pg_available_extension_versions v where v.name = e.extname) as newest from pg_extension e where extname in ('hstore', 'pg_trgm') order by 1" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select source, target, path from pg_extension_update_paths('hstore') where target = '1.8' and path is not null order by source" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as never_upgraded from (select name from pg_available_extension_versions group by 1 having count(*) = 1) z" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select name, count(*) as versions from pg_available_extension_versions group by 1 order by 2 desc, 1 limit 5" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select v.name, v.requires from pg_available_extension_versions v where v.requires is not null and v.version = (select default_version from pg_available_extensions a where a.name = v.name) order by 1" >> two.txt
  psql -w -d learner -q -c "drop table te_t1"
  psql -w -d learner -q -c "drop extension hstore"
  psql -w -d learner -q -c "drop extension pg_trgm"
  rm -f te-dump.sql
  mysql learner -t -e "select plugin_type, count(*) as n from information_schema.plugins group by plugin_type order by n desc" > three.txt
  mysql learner -t -e "select plugin_name, plugin_status, plugin_type, load_option, plugin_library from information_schema.plugins where plugin_library is not null" >> three.txt
  mysql learner -tN -e "select count(*) from mysql.plugin" >> three.txt
  mysql learner -tN -e "select count(*) from mysql.component" >> three.txt
  mysql learner -t -e "select variable_name, variable_value from performance_schema.global_variables where variable_name in ('plugin_dir', 'version') order by variable_name" >> three.txt
  /bin/ls /usr/lib/mysql/plugin/ | wc -l >> three.txt
  /bin/ls /usr/lib/mysql/plugin/ | head -6 >> three.txt
  stat -c '%a %U:%G %s %n' /usr/lib/mysql/plugin/auth_socket.so >> three.txt
  mysql learner -e "install plugin nosuch soname 'nosuch.so'" 2>&1 | head -1 >> three.txt
  mysql learner -e "install component 'file://component_nosuch'" 2>&1 | head -1 >> three.txt
  sqlite3 :memory: "select sqlite_version() as version, (select count(*) from pragma_function_list) as functions, (select count(*) from pragma_module_list where name not like 'pragma#_%' escape '#') as modules" > four.txt
  sqlite3 :memory: "select * from pragma_compile_options where compile_options like '%LOAD_EXTENSION%' or compile_options like '%ENABLE_FTS%' or compile_options like '%ENABLE_RTREE%'" >> four.txt
  sqlite3 :memory: ".load /var/tmp/nosuch" 2>&1 | head -1 >> four.txt
  sqlite3 :memory: "select load_extension('/var/tmp/nosuch.so')" 2>&1 | head -1 >> four.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension) as extensions_left, (select count(*) from pg_class where relname like 'te#_%' escape '#') as relations_left" >> four.txt
  ls te-dump.sql 2>&1 | sed 's/.*: //' >> four.txt
checks:
  - name: "one.txt holds what the dump records and what it leaves out"
    run: cd /home/learner/lab/te-depends && test -s one.txt && cat one.txt
    expect: |
      2
      CREATE EXTENSION IF NOT EXISTS hstore WITH SCHEMA public;
      CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA public;
      0
          props public.hstore,
      CREATE INDEX te_i1 ON public.te_t1 USING gin (body public.gin_trgm_ops);
      CREATE EXTENSION IF NOT EXISTS hstore WITH SCHEMA public;
      1
  - name: "two.txt holds the drop refusal and the version history"
    run: cd /home/learner/lab/te-depends && test -s two.txt && cat two.txt
    expect: |
      ERROR:  cannot drop extension hstore because other objects depend on it
      DETAIL:  column props of table te_t1 depends on type hstore
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      1
      hstore|1.8|5|1.8
      pg_trgm|1.6|4|1.6
      1.1|1.8|1.1--1.2--1.3--1.4--1.5--1.6--1.7--1.8
      1.2|1.8|1.2--1.3--1.4--1.5--1.6--1.7--1.8
      1.3|1.8|1.3--1.4--1.5--1.6--1.7--1.8
      1.4|1.8|1.4--1.5--1.6--1.7--1.8
      1.5|1.8|1.5--1.6--1.7--1.8
      1.6|1.8|1.6--1.7--1.8
      1.7|1.8|1.7--1.8
      35
      pageinspect|9
      pg_stat_statements|9
      btree_gist|7
      amcheck|6
      citext|5
      bool_plperl|{plperl}
      bool_plperlu|{plperlu}
      earthdistance|{cube}
      hstore_plperl|{hstore,plperl}
      hstore_plperlu|{hstore,plperlu}
      hstore_plpython3u|{hstore,plpython3u}
      jsonb_plperl|{plperl}
      jsonb_plperlu|{plperlu}
      jsonb_plpython3u|{plpython3u}
      ltree_plpython3u|{ltree,plpython3u}
  - name: "three.txt holds the MySQL plugins and both refusals"
    run: cd /home/learner/lab/te-depends && test -s three.txt && cat three.txt
    expect: |
      +--------------------+----+
      | plugin_type        | n  |
      +--------------------+----+
      | INFORMATION SCHEMA | 27 |
      | STORAGE ENGINE     | 13 |
      | AUTHENTICATION     |  4 |
      | AUDIT              |  2 |
      | DAEMON             |  2 |
      | FTPARSER           |  1 |
      +--------------------+----+
      +-------------+---------------+----------------+-------------+----------------+
      | plugin_name | plugin_status | plugin_type    | load_option | plugin_library |
      +-------------+---------------+----------------+-------------+----------------+
      | auth_socket | ACTIVE        | AUTHENTICATION | ON          | auth_socket.so |
      +-------------+---------------+----------------+-------------+----------------+
      +---+
      | 1 |
      +---+
      +---+
      | 0 |
      +---+
      +---------------+-------------------------+
      | variable_name | variable_value          |
      +---------------+-------------------------+
      | plugin_dir    | /usr/lib/mysql/plugin/  |
      | version       | 8.4.11-0ubuntu0.26.04.1 |
      +---------------+-------------------------+
      27
      adt_null.so
      auth_socket.so
      component_audit_api_message_emit.so
      component_keyring_file.so
      component_log_filter_dragnet.so
      component_log_sink_json.so
      644 root:root 68096 /usr/lib/mysql/plugin/auth_socket.so
      ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/nosuch.so' (errno: 11 /usr/lib/mysql/plugin/nosuch.so: cannot open shared object file: No such file or directory)
      ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/component_nosuch.so' (errno: 11 /usr/lib/mysql/plugin/component_nosuch.so: cannot open shared object file: No such file or directory)
  - name: "four.txt holds the SQLite readings and the counts that prove nothing is left"
    run: cd /home/learner/lab/te-depends && test -s four.txt && cat four.txt
    expect: |
      3.46.1|211|17
      ENABLE_FTS3
      ENABLE_FTS3_PARENTHESIS
      ENABLE_FTS4
      ENABLE_FTS5
      ENABLE_LOAD_EXTENSION
      ENABLE_RTREE
      Error: /var/tmp/nosuch.so: cannot open shared object file: No such file or directory
      Error: stepping, /var/tmp/nosuch.so.so: cannot open shared object file: No such file or directory
      1|0
      No such file or directory
```
