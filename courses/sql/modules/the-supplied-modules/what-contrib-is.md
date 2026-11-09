---
id: what-contrib-is
title: "What contrib is"
summary: "The modules the distribution ships, where their files live, what a control file promises, which of them are not extensions at all, and what installing one costs."
minutes: 42
objectives:
  - "Find the three directories the supplied modules live in and name the package that put every file in them there"
  - "Read the census of all sixty control files and say what the library, trusted, relocatable, schema and requires keys decide"
  - "Tell an extension from a module that is only loaded, and turn one of the second kind on in a session"
  - "Install one module, read what it added to each catalogue, and say what the dump and a later drop will owe it"
---

The module on [[extensions]] was about one statement. This one is about the shelf that statement draws from.

Every extension that module installed came from somewhere, and that somewhere is a directory of files the distribution put on disk when the server was installed. Those files have a name in the Postgres world: contrib. It is a directory in the source tree, `contrib/`, holding about sixty self contained modules that are built and installed alongside the server but are not part of it. The server works with none of them. Nothing in a fresh database uses any of them. They are there because somebody wrote something generally useful, the project agreed it was worth shipping, and the alternative was telling every user to go and find it.

That arrangement is older than the extension mechanism and is the reason the mechanism exists. Before `CREATE EXTENSION` there was a directory of SQL scripts and you ran the right one by hand into the right database with `psql -f`, and nothing recorded that you had. The extension catalogue was added so the server could remember. So contrib is the content and extensions are the packaging, and the two words get used as if they meant the same thing because for most of what is on the shelf they do.

This lesson is the shelf itself: what is on it, how to read a label without installing anything, which items are not extensions at all, and what you take on when you install one. It uses nothing the server has not already got, so every command here runs on any Postgres machine with the server package installed and tells you the truth about that machine rather than about this one.

## The word, and the package that is not installed

The server is installed from packages, so the first question is which ones are here.

```console runnable
$ dpkg -l | awk '/^ii  postgresql/ {print $2}' | sort | tr '\n' ' '; echo
postgresql postgresql-18 postgresql-18-jit postgresql-client-18 postgresql-client-common postgresql-common postgresql-plperl-18 postgresql-plpython3-18 postgresql-pltcl-18 postgresql-server-dev-18 
```

Nine packages, and the names say what each is. `postgresql` is a tiny metapackage that depends on the current major version. `postgresql-18` is the server. `postgresql-client-18` is `psql` and the dump programs. The two `-common` packages are the Debian and Ubuntu machinery that lets several major versions live side by side. `postgresql-server-dev-18` is the headers, which the module on [[extending-sql]] will need. And three packages are procedural languages: `postgresql-plperl-18`, `postgresql-plpython3-18`, `postgresql-pltcl-18`.

What is not in the list is the package most documentation tells you to install.

```console runnable
$ dpkg -l postgresql-contrib 2>&1 | tail -2
+++-==================-============-============-=================================
un  postgresql-contrib <none>       <none>       (no description available)
```

`un` in the first column is dpkg saying it knows the name and nothing else: the package is not installed and never was, no version, no files. On a Debian or Ubuntu machine the supplied modules usually come in a `postgresql-contrib` package of their own, so that a minimal server install does not drag sixty modules onto disk. On this machine that package is a transitional shell with nothing in it, because the modules are inside `postgresql-18` itself. That is a packaging decision which differs between distributions and between versions of the same distribution, and the only way to know which arrangement you are on is to look, which is what the rest of this lesson does. The important part is that the answer to "do I need to install something to get `pgcrypto`" is not the same on every machine, and it is a question about the operating system rather than about the database.

## The three directories

The server itself will tell you where it keeps things. `pg_config` is a program that prints the paths and flags the server was built with, and three of its answers matter here.

```console runnable
$ pg_config --sharedir
/usr/share/postgresql/18
```

```console runnable
$ pg_config --pkglibdir
/usr/lib/postgresql/18/lib
```

```console runnable
$ pg_config --bindir
/usr/lib/postgresql/18/bin
```

The share directory holds architecture independent files: text. The library directory holds compiled shared objects: machine code. The binary directory holds programs. Each of the three has a part of the shelf in it.

```console runnable
$ /bin/ls /usr/share/postgresql/18/extension | wc -l
244
```

```console runnable
$ /bin/ls /usr/share/postgresql/18/extension/*.control | wc -l
60
```

```console runnable
$ /bin/ls /usr/share/postgresql/18/extension/*.sql | wc -l
184
```

Two hundred and forty four files, of which sixty are control files and a hundred and eighty four are SQL scripts. Sixty control files means sixty extensions available on this machine, one file each, because that file is what the server reads to answer the question "what extensions do you have". A hundred and eighty four scripts for sixty extensions is roughly three each, which is the base script plus the upgrade scripts for every version step the module has published.

```console runnable
$ /bin/ls /usr/lib/postgresql/18/lib/*.so | wc -l
91
```

```console runnable
$ /bin/ls /usr/lib/postgresql/18/bin | wc -l
38
```

Ninety one shared objects and thirty eight programs. Both numbers are larger than they first look, and the reason is the same in each case: not everything in those directories is part of an extension. Later sections take the two apart.

## Who put them there

A file on disk is not provenance. The package manager is, and it will answer for any file on the system.

```console runnable
$ dpkg -S /usr/share/postgresql/18/extension/hstore.control
postgresql-18: /usr/share/postgresql/18/extension/hstore.control
```

```console runnable
$ dpkg -S /usr/lib/postgresql/18/lib/hstore.so
postgresql-18: /usr/lib/postgresql/18/lib/hstore.so
```

```console runnable
$ dpkg -S /usr/lib/postgresql/18/bin/oid2name
postgresql-18: /usr/lib/postgresql/18/bin/oid2name
```

```console runnable
$ dpkg -S /usr/lib/postgresql/18/bin/postgres
postgresql-18: /usr/lib/postgresql/18/bin/postgres
```

One package owns the control file, the shared library, a utility program and the server binary itself. That is the strongest provenance statement available on a packaged system, because there is nothing left to decide about `hstore` that was not already decided by the act of running this server: the same build, the same maintainer, the same signature, the same security update stream.

```console runnable
$ dpkg-query -W -f='${Package} ${Version} ${Maintainer}\n' postgresql-18
postgresql-18 18.6-0ubuntu0.26.04.1 Ubuntu Developers <ubuntu-devel-discuss@lists.ubuntu.com>
```

The version and the maintainer are on the package, so a packaged module inherits the distribution's signing, its security updates and its bug tracker. A module downloaded as a tarball and built by hand inherits none of those, which is the real difference between the two and the thing to weigh before installing something that is not on this shelf.

```console runnable
$ dpkg -L postgresql-18 | grep -c '^/usr/share/postgresql/18/extension/'
216
```

```console runnable
$ dpkg -L postgresql-18 | grep -c '^/usr/lib/postgresql/18/lib/'
80
```

```console runnable
$ dpkg -L postgresql-18 | grep -c '^/usr/lib/postgresql/18/bin/'
17
```

```console runnable
$ dpkg -L postgresql-18 | wc -l
413
```

Two hundred and sixteen of the package's paths are in the extension directory, eighty in the library directory and seventeen in the binary directory, out of four hundred and thirteen in total. Compare those with the directory counts above and two of them disagree: the package claims eighty files in a directory holding ninety one shared objects, and seventeen in a directory holding thirty eight programs. The gap is other packages. The three procedural language packages each put a library in the library directory, the client package puts `psql` and the dump programs in the binary directory, and the JIT package puts `llvmjit.so` there. Nothing is wrong; the directories are shared, and the way to find out who owns a particular file is to ask about that file.

## What a control file promises

A control file is the label on the item. The module on [[extensions]] read two of them line by line; this section reads all sixty at once, because the counts are what tell you the shape of the shelf.

```console runnable
$ grep -c '^module_pathname' /usr/share/postgresql/18/extension/*.control | grep -v ':0$' | wc -l
59
```

Fifty nine of the sixty control files have a `module_pathname` key, which names a shared library. One does not, and that one is the only module on this machine whose whole implementation is SQL. Everything else on the shelf is a C module with an SQL surface.

```console runnable
$ grep -c '^trusted' /usr/share/postgresql/18/extension/*.control | grep -v ':0$' | wc -l
25
```

```console runnable
$ grep -c '^relocatable = false' /usr/share/postgresql/18/extension/*.control | grep -v ':0$' | wc -l
7
```

```console runnable
$ grep -c '^schema' /usr/share/postgresql/18/extension/*.control | grep -v ':0$' | wc -l
6
```

```console runnable
$ grep -c '^requires' /usr/share/postgresql/18/extension/*.control | grep -v ':0$' | wc -l
10
```

Twenty five say `trusted`, which is the key that decides whether a role that is not a superuser may run the install script. Seven say they cannot be relocated, which means their objects go in a schema fixed by the script rather than one you choose. Six name a schema outright. Ten name a requirement, so installing one of those installs more than one thing.

Two of them in full, to see how little there is to read.

```console runnable
$ cat /usr/share/postgresql/18/extension/intarray.control
# intarray extension
comment = 'functions, operators, and index support for 1-D arrays of integers'
default_version = '1.5'
module_pathname = '$libdir/_int'
relocatable = true
trusted = true
```

```console runnable
$ cat /usr/share/postgresql/18/extension/tablefunc.control
# tablefunc extension
comment = 'functions that manipulate whole tables, including crosstab'
default_version = '1.0'
module_pathname = '$libdir/tablefunc'
relocatable = true
trusted = true
```

Six lines each and five keys. A comment, which is what the catalogue shows and what `\dx` prints. A default version, which is the version `CREATE EXTENSION` picks when you do not name one. A module path written with a `$libdir` placeholder that the server expands to the library directory, so the file is portable between machines whose directories differ. A relocatable flag. And a trusted flag. There is nothing else in the file, which is why reading one takes ten seconds and is worth doing every time.

The two keys that decide the most, crossed against each other over all sixty:

```console runnable
$ for C in /usr/share/postgresql/18/extension/*.control; do N=$(basename $C .control); if grep -q '^module_pathname' $C; then K=library; else K=sql; fi; if grep -q '^trusted = true' $C; then T=trusted; else T=superuser; fi; echo "$K $T"; done | sort | uniq -c
     34 library superuser
     25 library trusted
      1 sql superuser
```

Thirty four modules ship a library and need a superuser. Twenty five ship a library and are trusted. One is pure SQL and needs a superuser, which is worth a second look, because a module with no C code in it would be the obvious candidate for being trusted. That one is the large object maintenance module, and it is not trusted because what it does is define a trigger function that deletes large objects, which is an operation on data outside any one table.

## The sixty, by what they say they are for

The catalogue view reads those sixty files for you and adds the comment, which is the only human readable description the server has.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select name, default_version, left(comment, 58) from pg_available_extensions order by name"
amcheck|1.5|functions for verifying relation integrity
autoinc|1.0|functions for autoincrementing fields
bloom|1.0|bloom access method - signature file based index
bool_plperl|1.0|transform between bool and plperl
bool_plperlu|1.0|transform between bool and plperlu
btree_gin|1.3|support for indexing common datatypes in GIN
btree_gist|1.8|support for indexing common datatypes in GiST
citext|1.8|data type for case-insensitive character strings
cube|1.5|data type for multidimensional cubes
dblink|1.2|connect to other PostgreSQL databases from within a databa
dict_int|1.0|text search dictionary template for integers
dict_xsyn|1.0|text search dictionary template for extended synonym proce
earthdistance|1.2|calculate great-circle distances on the surface of the Ear
file_fdw|1.0|foreign-data wrapper for flat file access
fuzzystrmatch|1.2|determine similarities and distance between strings
hstore|1.8|data type for storing sets of (key, value) pairs
hstore_plperl|1.0|transform between hstore and plperl
hstore_plperlu|1.0|transform between hstore and plperlu
hstore_plpython3u|1.0|transform between hstore and plpython3u
insert_username|1.0|functions for tracking who changed a table
intagg|1.1|integer aggregator and enumerator (obsolete)
intarray|1.5|functions, operators, and index support for 1-D arrays of 
isn|1.3|data types for international product numbering standards
jsonb_plperl|1.0|transform between jsonb and plperl
jsonb_plperlu|1.0|transform between jsonb and plperlu
jsonb_plpython3u|1.0|transform between jsonb and plpython3u
lo|1.2|Large Object maintenance
ltree|1.3|data type for hierarchical tree-like structures
ltree_plpython3u|1.0|transform between ltree and plpython3u
moddatetime|1.0|functions for tracking last modification time
pageinspect|1.13|inspect the contents of database pages at a low level
pg_buffercache|1.6|examine the shared buffer cache
pg_freespacemap|1.3|examine the free space map (FSM)
pg_logicalinspect|1.0|functions to inspect logical decoding components
pg_prewarm|1.2|prewarm relation data
pg_stat_statements|1.12|track planning and execution statistics of all SQL stateme
pg_surgery|1.0|extension to perform surgery on a damaged relation
pg_trgm|1.6|text similarity measurement and index searching based on t
pg_visibility|1.2|examine the visibility map (VM) and page-level visibility 
pg_walinspect|1.1|functions to inspect contents of PostgreSQL Write-Ahead Lo
pgcrypto|1.4|cryptographic functions
pgrowlocks|1.2|show row-level locking information
pgstattuple|1.5|show tuple-level statistics
plperl|1.0|PL/Perl procedural language
plperlu|1.0|PL/PerlU untrusted procedural language
plpgsql|1.0|PL/pgSQL procedural language
plpython3u|1.0|PL/Python3U untrusted procedural language
pltcl|1.0|PL/Tcl procedural language
pltclu|1.0|PL/TclU untrusted procedural language
postgres_fdw|1.2|foreign-data wrapper for remote PostgreSQL servers
refint|1.0|functions for implementing referential integrity (obsolete
seg|1.4|data type for representing line segments or floating-point
sslinfo|1.2|information about SSL certificates
tablefunc|1.0|functions that manipulate whole tables, including crosstab
tcn|1.0|Triggered change notifications
tsm_system_rows|1.0|TABLESAMPLE method which accepts number of rows as a limit
tsm_system_time|1.0|TABLESAMPLE method which accepts time in milliseconds as a
unaccent|1.1|text search dictionary that removes accents
uuid-ossp|1.1|generate universally unique identifiers (UUIDs)
xml2|1.2|XPath querying and XSLT
```

That is the whole shelf. Read it once and most of it sorts itself into groups. There are index support modules, data types, foreign data wrappers, text search dictionaries, inspection modules, the procedural languages, a handful of trigger function libraries from the days before `plpgsql` shipped with the server, and two modules whose comments say outright that they are obsolete.

The groups by counting the comments:

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_available_extensions where comment like '%index%'"
5
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_available_extensions where comment like '%data type%'"
6
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_available_extensions where comment like '%foreign-data wrapper%'"
2
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_available_extensions where comment like '%procedural language%'"
6
```

Five mention an index, six a data type, two a foreign data wrapper, six a procedural language. Those are the comments rather than the categories, so the counts undercount, but they give the proportions: no one kind of module dominates, and the shelf is a collection rather than a product.

The group this module is named after:

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select name, left(comment, 44) from pg_available_extensions where comment like '%examine%' or comment like '%inspect%' or comment like '%statistics%' order by name"
pageinspect|inspect the contents of database pages at a 
pg_buffercache|examine the shared buffer cache
pg_freespacemap|examine the free space map (FSM)
pg_logicalinspect|functions to inspect logical decoding compon
pg_stat_statements|track planning and execution statistics of a
pg_visibility|examine the visibility map (VM) and page-lev
pg_walinspect|functions to inspect contents of PostgreSQL 
pgstattuple|show tuple-level statistics
```

Eight modules whose business is telling you what the server is doing or what is on its disk. The rest of this module's lessons are mostly these eight, which is why the module exists: they are the only way to see several things the server does, and not one of them is available until somebody installs it.

## One library, several extensions, and libraries that are not extensions at all

The library directory held ninety one shared objects for sixty extensions. Neither direction of that mismatch is an accident.

```console runnable
$ for S in /usr/share/postgresql/18/extension/*.control; do grep -h '^module_pathname' $S | sed 's/.*libdir\///; s/'"'"'//'; done | sort | uniq | wc -l
54
```

Fifty four distinct library names across fifty nine control files that name one, so five extensions share a library with another extension. The integer array module and the obsolete integer aggregator both live in `_int.so`; the hstore transform modules for Perl and Python each point at a library of their own but the hstore type's own library is separate. The useful consequence is that a library is not the unit anything is installed in, so finding the file on disk does not tell you which extension put it there.

The other direction is bigger.

```console runnable
$ for F in /usr/lib/postgresql/18/lib/*.so; do N=$(basename $F .so); if [ -f /usr/share/postgresql/18/extension/$N.control ]; then echo has; else echo none; fi; done | sort | uniq -c
     48 has
     43 none
```

Forty eight of the ninety one shared objects have a control file beside them, so could be the library half of an extension. Forty three do not. Those forty three are the answer to why the directory count was larger than the number of extensions.

```console runnable
$ for F in /usr/lib/postgresql/18/lib/*.so; do N=$(basename $F .so); if [ ! -f /usr/share/postgresql/18/extension/$N.control ]; then echo $N; fi; done | head -24
_int
auth_delay
auto_explain
basebackup_to_shell
basic_archive
cyrillic_and_mic
dict_snowball
euc2004_sjis2004
euc_cn_and_mic
euc_jp_and_sjis
euc_kr_and_mic
euc_tw_and_big5
hstore_plpython3
jsonb_plpython3
latin2_and_win1250
latin_and_mic
libpqwalreceiver
llvmjit
ltree_plpython3
passwordcheck
pg_overexplain
pgoutput
pgxml
plpython3
```

```console runnable
$ for F in /usr/lib/postgresql/18/lib/*.so; do N=$(basename $F .so); if [ ! -f /usr/share/postgresql/18/extension/$N.control ]; then echo $N; fi; done | tail -19
regress
sepgsql
test_decoding
utf8_and_big5
utf8_and_cyrillic
utf8_and_euc2004
utf8_and_euc_cn
utf8_and_euc_jp
utf8_and_euc_kr
utf8_and_euc_tw
utf8_and_gb18030
utf8_and_gbk
utf8_and_iso8859
utf8_and_iso8859_1
utf8_and_johab
utf8_and_sjis
utf8_and_sjis2004
utf8_and_uhc
utf8_and_win
```

Read the two lists and three kinds of thing are in them. Most of the names are encoding conversions: `euc_jp_and_sjis`, `utf8_and_gbk`, twenty three of them. Those are real loadable libraries the server calls when a client asks for a character set it does not store, and they are catalogued, just not as extensions.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_conversion"
128
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(distinct probin) from pg_proc where probin is not null"
26
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select split_part(probin, '/', 2) as lib, count(*) from pg_proc where probin is not null group by 1 order by 2 desc limit 6"
cyrillic_and_mic|20
latin2_and_win1250|6
latin_and_mic|6
euc_tw_and_big5|6
euc_jp_and_sjis|6
utf8_and_cyrillic|4
```

A hundred and twenty eight conversions in the catalogue, implemented by twenty six distinct libraries, with the Cyrillic one holding twenty functions by itself because there are a great many Cyrillic encodings. These are functions with a `probin` column: a row in `pg_proc` that points at a file. Nothing owns them but the server, and the module on [[localization]] is where they get used.

The second kind in those lists is machinery: `libpqwalreceiver` is how a standby connects to its primary, `pgoutput` is the logical replication output plugin the module on [[logical-decoding]] used, `llvmjit` is the just in time compiler, `dict_snowball` holds the stemmers the module on [[text-search]] used. Each is loaded by the server when it needs it and none of them is anything you install.

The third kind is the interesting one, and the next section is about it.

## The modules you turn on rather than install

`auto_explain`, `passwordcheck`, `auth_delay`, `basic_archive`, `basebackup_to_shell`, `pg_overexplain` and `test_decoding` are in that list of forty three, and they are not conversions and not internal machinery. They are modules from the same contrib directory as everything else, and they have no control file because they create nothing. There is no type to define, no function to declare, no operator to register. What they do is hook into the server at load time and change how it behaves. So there is nothing for `CREATE EXTENSION` to do, and the way to use one is to get the library loaded.

Three settings load a library, and which one you can use is the whole question.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select name, context, vartype, setting from pg_settings where name in ('shared_preload_libraries','session_preload_libraries','local_preload_libraries')"
local_preload_libraries|user|string|
session_preload_libraries|superuser|string|
shared_preload_libraries|postmaster|string|
```

The `context` column is the answer. `local_preload_libraries` has context `user`, so any role can set it in their own session. `session_preload_libraries` has context `superuser`, so only a superuser can set it, and it applies to sessions that start after it is set. `shared_preload_libraries` has context `postmaster`, which means it can only be changed in the configuration file followed by a restart, because the libraries it names are loaded into the postmaster before any backend exists. A module that allocates shared memory or registers a background worker can only work that way, which is why some modules say so in their documentation and why ignoring that sentence turns a five minute install into a maintenance window.

All three are empty on this server, which is the default.

For a module that needs none of that there is a fourth way, which is to load it in one session and nowhere else.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_settings where name like 'auto_explain.%'"
0
```

```console runnable
$ psql -w -X -d learner -tAc "load 'auto_explain'" -c "select count(*) from pg_settings where name like 'auto_explain.%'"
LOAD
13
```

Nothing before, thirteen settings after. `LOAD` takes a file name, finds it in the library directory and maps it into this backend, and the module's initialisation function runs and registers its settings. A module that registers settings is announcing its interface, and reading the list is how you find out what it can do without reading its documentation.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "load 'auto_explain'" -c "select name, context, setting from pg_settings where name like 'auto_explain.%' order by name"
LOAD
auto_explain.log_analyze|superuser|off
auto_explain.log_buffers|superuser|off
auto_explain.log_format|superuser|text
auto_explain.log_level|superuser|log
auto_explain.log_min_duration|superuser|-1
auto_explain.log_nested_statements|superuser|off
auto_explain.log_parameter_max_length|superuser|-1
auto_explain.log_settings|superuser|off
auto_explain.log_timing|superuser|on
auto_explain.log_triggers|superuser|off
auto_explain.log_verbose|superuser|off
auto_explain.log_wal|superuser|off
auto_explain.sample_rate|superuser|1
```

Thirteen settings, all with context `superuser`, which means that in a session where the library is loaded only a superuser may change them. The defaults say the module does nothing: `log_min_duration` of minus one means never log, which is the right default for something that would otherwise write a plan for every statement the server runs.

And the settings exist only where the library is loaded.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_settings where name like 'auto_explain.%'"
0
```

Zero again, because this is a different session. That is what makes `LOAD` the right tool for trying a module out and the wrong tool for deploying one: nothing persists, nothing is recorded, and no other session is affected.

## One of them doing its job

Thirteen settings is a promise. The log is where it is kept.

```console runnable
$ SMB=$(sudo grep -a -c 'plan:' /var/log/postgresql/postgresql-18-main.log); echo "plan lines in the log now: $(( SMB - SMB ))"
plan lines in the log now: 0
```

The log has no plan lines in it from before this moment, which is what the subtraction is for: this reading is the difference between a count and itself, so it is zero by construction and the next one can be compared against it honestly. Counting cumulative lines in a log file is a trap, because the number depends on everything that ever ran.

```console runnable
$ psql -w -X -q -d learner -tAc "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "select 1" > /dev/null
```

```console runnable
$ SMA=$(sudo grep -a -c 'plan:' /var/log/postgresql/postgresql-18-main.log); echo "plan lines the query added: $(( SMA - SMB ))"
plan lines the query added: 1
```

One line, from one statement. The session loaded the library, set the threshold to zero so that every statement qualifies, and ran the simplest query there is.

```console runnable
$ sudo grep -a 'plan:' /var/log/postgresql/postgresql-18-main.log | tail -1 | sed -E 's/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] //; s/duration: [0-9.]+ ms/duration: <ms>/'
learner@learner LOG:  duration: <ms>  plan:
```

```console runnable
$ sudo grep -a -A2 'plan:' /var/log/postgresql/postgresql-18-main.log | tail -2 | sed -E 's/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] //'
	Query Text: select 1
	Result  (cost=0.00..0.01 rows=1 width=4)
```

The log line is the module's own, at level `LOG`, with the duration and the word `plan`, and then two tab indented lines carrying the query text and the plan itself. A `Result` node with a cost and a row estimate, which is what the planner produces for a query with no table in it. That is `auto_explain` doing the one thing it is for: putting a plan in the log for a statement nobody ran `EXPLAIN` on. Setting it up properly, with a real threshold and the analyze option and a plan written as JSON, is a lesson of its own later in this module.

```console runnable
$ psql -w -X -q -d learner -tAc "select count(*) from pg_settings where name like 'auto_explain.%'"
0
```

And zero again afterwards, in a new session, so nothing about the server was changed by any of it.

Two refusals worth seeing. The first is what a missing library gives you.

```console runnable
$ psql -w -X -q -d learner -tAc "load 'nosuchmodule'" 2>&1
ERROR:  could not access file "nosuchmodule": No such file or directory
```

The error comes from the dynamic loader and names the file, because `LOAD` takes a file name rather than an extension name and there is no catalogue to consult. Compare that with the message `CREATE EXTENSION` gives for a name it does not have, which can tell you what the server does have because it read sixty control files to find out.

The second is the setting that looks like it should work.

```console runnable
$ psql -w -X -q -d learner -tAc "set session_preload_libraries = 'auto_explain'" -c "select count(*) from pg_settings where name like 'auto_explain.%'" 2>&1
0
```

Setting `session_preload_libraries` in a session does not load the library in that session. The count is still zero. The name of the setting says why: it is read when a session starts, so setting it affects sessions that start later. For the session you are sitting in, `LOAD` is the only thing that acts immediately.

## The programs

The binary directory held thirty eight programs and the package claimed seventeen. Some of the ones the package does own are not part of the server either.

```console runnable
$ /bin/ls /usr/lib/postgresql/18/bin | tr '\n' ' '; echo
clusterdb createdb createuser dropdb dropuser initdb oid2name pg_amcheck pg_archivecleanup pg_basebackup pg_bsd_indent pg_checksums pg_combinebackup pg_config pg_controldata pg_createsubscriber pg_ctl pg_dump pg_dumpall pg_isready pg_receivewal pg_recvlogical pg_resetwal pg_restore pg_rewind pg_test_fsync pg_test_timing pg_upgrade pg_verifybackup pg_waldump pg_walsummary pgbench pgindent postgres psql reindexdb vacuumdb vacuumlo 
```

Most of those are the ones everybody knows: `psql`, `pg_dump`, `pg_restore`, `createdb`, `initdb`, `pg_ctl`, `vacuumdb`. The module on [[the-command-line-programs]] went through them. But eight of these are contrib programs, built from the same directory as the modules and installed in the same place.

```console runnable
$ for P in oid2name vacuumlo pg_test_fsync pg_test_timing pg_archivecleanup pg_amcheck pgbench pg_bsd_indent; do printf '%s %s\n' "$P" "$(command -v /usr/lib/postgresql/18/bin/$P > /dev/null && echo present || echo absent)"; done
oid2name present
vacuumlo present
pg_test_fsync present
pg_test_timing present
pg_archivecleanup present
pg_amcheck present
pgbench present
pg_bsd_indent present
```

```console runnable
$ dpkg -S /usr/lib/postgresql/18/bin/pg_test_fsync
postgresql-18: /usr/lib/postgresql/18/bin/pg_test_fsync
```

```console runnable
$ dpkg -S /usr/lib/postgresql/18/bin/pgbench
postgresql-18: /usr/lib/postgresql/18/bin/pgbench
```

Every one of them is here, and the package that owns them is the same `postgresql-18`. What they do, in one line each:

```console runnable
$ /usr/lib/postgresql/18/bin/pg_test_timing --help | head -3
Usage: pg_test_timing [-d DURATION]
```

```console runnable
$ /usr/lib/postgresql/18/bin/oid2name --help | head -3
oid2name helps examining the file structure used by PostgreSQL.

Usage:
```

```console runnable
$ /usr/lib/postgresql/18/bin/pg_archivecleanup --help | head -3
pg_archivecleanup removes older WAL files from PostgreSQL archives.

Usage:
```

```console runnable
$ /usr/lib/postgresql/18/bin/vacuumlo --help | head -3
vacuumlo removes unreferenced large objects from databases.

Usage:
```

```console runnable
$ /usr/lib/postgresql/18/bin/pg_test_fsync --help | head -3
Usage: pg_test_fsync [-f FILENAME] [-s SECS-PER-TEST]
```

`pg_test_timing` measures how long it takes this machine to read a clock, which matters because `EXPLAIN ANALYZE` reads the clock twice per row. `oid2name` maps the numeric file names in the data directory back to table names. `pg_archivecleanup` deletes WAL files an archive no longer needs and is the usual thing to put in `archive_cleanup_command`. `vacuumlo` deletes large objects nothing refers to, which the server will not do for you. `pg_test_fsync` measures the durability primitives, which is how the setting the module on [[durability-and-recovery]] cared about gets chosen. The remaining three are `pg_amcheck`, which is the command line front end to the amcheck module two lessons from here; `pgbench`, which is the benchmark program; and `pg_bsd_indent`, which is a source code formatter for people writing server code.

There is nothing to install for any of them, and nothing in the database knows they exist. They are programs on the machine, which is why they are easy to miss.

## Installing one, and reading what it did

The database as it stands has one extension.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select e.extname, e.extversion, n.nspname, obj_description(e.oid, 'pg_extension') from pg_extension e join pg_namespace n on n.oid = e.extnamespace order by e.extname"
plpgsql|1.0|pg_catalog|PL/pgSQL procedural language
```

`plpgsql` in `pg_catalog`, which every database gets because the template did. Now one of the sixty.

```console runnable
$ psql -w -q -d learner -c "create extension btree_gin"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select e.extname, e.extversion, n.nspname, left(obj_description(e.oid, 'pg_extension'), 48) from pg_extension e join pg_namespace n on n.oid = e.extnamespace order by e.extname"
btree_gin|1.3|public|support for indexing common datatypes in GIN
plpgsql|1.0|pg_catalog|PL/pgSQL procedural language
```

Two rows. `btree_gin` at version one point three in schema `public`, with the comment straight out of its control file. The module exists because GIN indexes know how to index the inside of a composite value but not how to compare an ordinary scalar, so a GIN index on a text column and an integer column together is impossible without it. The module on [[the-other-index-types]] is where that matters.

What one statement put in the database:

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select c.relname, count(*) from pg_depend d join pg_class c on c.oid = d.classid where d.refclassid = 'pg_extension'::regclass and d.refobjid = (select oid from pg_extension where extname = 'btree_gin') and d.deptype = 'e' group by c.relname order by c.relname"
pg_opclass|29
pg_opfamily|29
pg_proc|87
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_proc where probin like '%btree_gin%'"
87
```

Three catalogues, eighty seven functions, twenty nine operator classes and twenty nine operator families. The `pg_depend` query is the general way to ask: every object an extension's script created gets a dependency row with `deptype` of `e`, pointing back at the extension, and counting those rows by the catalogue they are in tells you the footprint. All eighty seven functions point at the same shared library, which is the pattern the module on [[extensions]] described: the script declares, the library implements.

Twenty nine operator classes is a lot for a module with no type of its own. They are one class per indexable scalar type, which is the entire point of the module.

## The listing a new owner reads

The comment the module shipped describes the module. The comment your database needs describes why you installed it.

```console runnable
$ psql -w -q -d learner -c "comment on extension btree_gin is 'the one this database needs for mixed GIN indexes'"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select extname, left(obj_description(oid, 'pg_extension'), 52) from pg_extension order by extname"
btree_gin|the one this database needs for mixed GIN indexes
plpgsql|PL/pgSQL procedural language
```

`COMMENT ON EXTENSION` replaces the control file's text in `pg_description`, so `\dx` and every catalogue query now show your sentence rather than the author's. Nothing else changes. It costs one statement and it is the only place in the database where the answer to "why is this here" can live, which makes it the cheapest documentation available: the next person to read `\dx` on this database is told, and nobody has to find the ticket.

## What it is good for, and what it is not

A module's name does not tell you its boundaries. A small table does.

```console runnable
$ psql -w -X -d learner -q -c "create table sm_t (id int primary key, tag text not null, n int not null)"
```

```console runnable
$ psql -w -X -d learner -q -c "insert into sm_t select i, 'tag' || (i % 20), i % 7 from generate_series(1, 5000) i"
```

Five thousand rows, a text tag with twenty values and an integer with seven. The first index is the one somebody who has heard of GIN would try.

```console runnable
$ psql -w -X -d learner -q -c "create index sm_t_gin on sm_t using gin (tag gin_trgm_ops)" 2>&1 | head -2
ERROR:  operator class "gin_trgm_ops" does not exist for access method "gin"
```

The operator class does not exist, because `gin_trgm_ops` belongs to `pg_trgm`, a different module on the same shelf. Two modules whose comments both mention GIN indexing are not interchangeable, and the error names the class rather than the module, so the way to read it is as the server saying it has no such class registered for that access method by anybody.

What this module does provide:

```console runnable
$ psql -w -X -d learner -q -c "create index sm_t_gin on sm_t using gin (n)" 2>&1 | head -2
```

```console runnable
$ psql -w -X -d learner -q -c "analyze sm_t"
```

```console runnable
$ psql -w -X -d learner -tAc "explain (costs off) select count(*) from sm_t where n = 3" | head -4
Aggregate
  ->  Bitmap Heap Scan on sm_t
        Recheck Cond: (n = 3)
        ->  Bitmap Index Scan on sm_t_gin
```

An integer column in a GIN index, with the plan reading it as a bitmap index scan and rechecking on the heap. That is the module's whole contribution: a GIN index over a scalar. By itself it is a poor index, since a B-tree would do the same job better. It earns its place when the GIN index covers a composite column as well, so one index can answer a query filtering on both, which is the arrangement the module on [[indexes]] was leading up to.

## What the dump carries

An extension in a database is a line in the dump and a requirement on every machine the dump will be restored to.

```console runnable
$ pg_dump -s -d learner | grep -c '^CREATE EXTENSION'
1
```

```console runnable
$ pg_dump -s -d learner | grep '^CREATE EXTENSION'
CREATE EXTENSION IF NOT EXISTS btree_gin WITH SCHEMA public;
```

One line, and it is the statement rather than the contents. Eighty seven function definitions, twenty nine operator classes and twenty nine operator families are in the database and none of them is in the dump, because the dump records that the extension is installed and leaves the definitions to the install script on the restoring machine. The module on [[backup-and-restore]] is where that matters most: a restore on a machine without `btree_gin` available fails at this line, and the failure is a packaging problem rather than a database one.

```console runnable
$ pg_dump -s -d learner --exclude-extension=btree_gin | grep -c '^CREATE EXTENSION'
0
```

The dump program can leave an extension out, which is occasionally what you want when the target machine has it installed by other means. There is a matching option to select only one extension's statement. Both exist because this line is the join between the database and the operating system, and sometimes the two halves are managed by different people.

## What a drop would take

The index built with one of those twenty nine operator classes is a dependent, and the server will say so.

```console runnable
$ psql -w -X -q -d learner -tAc "drop extension btree_gin" 2>&1
ERROR:  cannot drop extension btree_gin because other objects depend on it
DETAIL:  index sm_t_gin depends on operator class int4_ops for access method gin
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The refusal names the index and the operator class rather than the extension, and the hint offers cascade, which would drop the index. That is narrower than it sounds and no less destructive: the table would survive without its index and nothing would tell the application. The query to run before anybody proposes removing a module is the one that lists its dependents, which for an index support module means every index built with one of its classes.

```console runnable
$ psql -w -X -d learner -q -c "drop index sm_t_gin"
```

```console runnable
$ psql -w -X -d learner -q -c "drop table sm_t"
```

```console runnable
$ psql -w -X -q -d learner -tAc "drop extension btree_gin" 2>&1
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_extension"
1
```

With the index and the table gone the drop succeeds silently and the extension count is back to one. The comment went with it, because the comment was on the extension.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension), (select count(*) from pg_available_extensions)"
1|60
```

One installed, sixty available. Those are the two numbers this lesson started from, and the distance between them is the shelf.

## The same question in MySQL

There is no extension object in MySQL and nothing to install from a shelf. The question becomes what the running server has already loaded.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "select count(*) as loaded, sum(load_option = 'ON') as on_now, sum(plugin_library is not null) as from_a_file from information_schema.plugins"
loaded	on_now	from_a_file
49	6	1
```

Forty nine plugins, six of them on, one of them from a file. Most of the forty nine are the server itself: the information schema tables are plugins, and so are the storage engines, which is an implementation detail showing through a catalogue. The one that came from a file is the only one that was installed rather than built in, and the presence of a library name in its row is what makes it survive a restart, because the server records installed plugins in a table and reloads them at startup.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "select count(*) as components_recorded from mysql.component"
components_recorded
0
```

The newer component interface has a table of its own and it is empty, although the plugin directory is not.

```console runnable
$ sudo /bin/ls /usr/lib/mysql/plugin | wc -l
27
```

```console runnable
$ sudo /bin/ls /usr/lib/mysql/plugin | head -14
adt_null.so
auth_socket.so
component_audit_api_message_emit.so
component_keyring_file.so
component_log_filter_dragnet.so
component_log_sink_json.so
component_log_sink_syseventlog.so
component_mysqlbackup.so
component_query_attributes.so
component_reference_cache.so
component_validate_password.so
connection_control.so
ddl_rewriter.so
group_replication.so
```

Twenty seven files, several of them components the server shipped and did not install: a keyring, a JSON log sink, a password validator. That is the same available and installed distinction, with one difference that matters. The Postgres server can read sixty control files and tell you each module's comment, default version and trusted flag without installing anything. The MySQL server reads nothing until you name a file, so there is no catalogue of what is available and the only way to find out is to look in the directory and know what the names mean.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "select plugin_name, plugin_type from information_schema.plugins where plugin_type in ('AUDIT','DAEMON','FTPARSER') order by plugin_name"
plugin_name	plugin_type
daemon_keyring_proxy_plugin	DAEMON
mysqlx	DAEMON
mysqlx_cache_cleaner	AUDIT
ngram	FTPARSER
sha2_cache_cleaner	AUDIT
```

Five plugins by type, and the types are the vocabulary: an audit plugin sees events, a daemon plugin is a background thread, a full text parser plugin is a tokenizer. `ngram` is the one the module on [[text-search]] used for CJK tokenizing, and it is a plugin rather than an extension, compiled in and always present. There is nothing to install and nothing recorded as a dependency, so nothing refuses a drop and no dump says a schema needs it.

## SQLite at the other end

```console runnable
$ sqlite3 /home/learner/disc/sm1/sm1.db "select count(*) from pragma_function_list; select count(*) from pragma_module_list; select count(*) from pragma_collation_list"
211
19
5
```

Two hundred and eleven functions, nineteen modules and five collations, all compiled into the library and none of them installed.

```console runnable
$ sqlite3 /home/learner/disc/sm1/sm1.db "select name from pragma_module_list where name like 'fts%' or name like 'rtree%' or name like 'geopoly%' order by name"
fts3
fts3tokenize
fts4
fts4aux
fts5
fts5vocab
rtree
rtree_i32
```

The full text search implementations and the spatial index are modules in the SQLite sense, which is a virtual table implementation. Three generations of full text search are present at once because the library keeps the old ones for files written by old versions.

```console runnable
$ sqlite3 /home/learner/disc/sm1/sm1.db "select count(*) from pragma_compile_options"
59
```

```console runnable
$ sqlite3 /home/learner/disc/sm1/sm1.db "select * from pragma_compile_options where compile_options like 'ENABLE_%'"
ENABLE_COLUMN_METADATA
ENABLE_DBPAGE_VTAB
ENABLE_DBSTAT_VTAB
ENABLE_FTS3
ENABLE_FTS3_PARENTHESIS
ENABLE_FTS4
ENABLE_FTS5
ENABLE_LOAD_EXTENSION
ENABLE_MATH_FUNCTIONS
ENABLE_PREUPDATE_HOOK
ENABLE_RTREE
ENABLE_SESSION
ENABLE_STMTVTAB
ENABLE_UNLOCK_NOTIFY
ENABLE_UPDATE_DELETE_LIMIT
```

Fifty nine compile options, fifteen of them switching a feature on. That list is the whole answer to "what does this build have", and it is a property of the library rather than of any file. The one to notice is `ENABLE_LOAD_EXTENSION`, which says this build can load a shared library at run time, so SQLite does have an extension mechanism. What it has no equivalent of is the shelf: no directory of supplied modules, no catalogue of what is available, no version and no dependency, because there is no server to keep any of that for you.

## Clearing up

```console runnable
$ rm -f /home/learner/disc/sm1/sm1.db
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension), (select count(*) from pg_class where relnamespace = 'public'::regnamespace), (select count(*) from pg_settings where name like 'auto_explain.%')"
1|0|0
```

```console runnable
$ test -f /home/learner/disc/sm1/sm1.db && echo present || echo gone
gone
```

One extension, which is the `plpgsql` the database started with, nothing in `public`, no module loaded in this session, and no file.

## What to remember

Contrib is a directory in the Postgres source tree holding about sixty self contained modules that are built and installed with the server and used by none of it, and extensions are the mechanism for installing them into a database.

Whether those modules arrive in a package of their own is a distribution decision: on this machine `postgresql-contrib` is not installed at all because the modules are inside `postgresql-18`, and the only way to know which arrangement you have is to ask the package manager about a file.

`pg_config` prints the three directories: the share directory holds sixty control files and a hundred and eighty four SQL scripts, the library directory holds ninety one shared objects and the binary directory holds thirty eight programs.

A control file is five or six lines and reading one takes ten seconds: a comment, a default version, a library path with a `$libdir` placeholder, a relocatable flag and a trusted flag, with a requires key when the module needs another.

Across all sixty, fifty nine ship a library and one is pure SQL, twenty five are trusted so an ordinary role may install them, seven cannot be relocated, six name their schema outright and ten name a requirement.

Forty three of the ninety one shared objects have no control file: most are encoding conversions, some are internal machinery like the replication output plugin and the JIT compiler, and a handful are real contrib modules that create nothing and work by being loaded.

Those are turned on through `local_preload_libraries`, which any role may set in their own session, `session_preload_libraries`, which a superuser sets for sessions that start later, or `shared_preload_libraries`, which needs a restart and is the only option for a module that allocates shared memory or starts a background worker.

A bare `LOAD` maps the library into the session you are sitting in and its settings appear immediately, which makes it the right way to try a module and the wrong way to deploy one, since nothing persists and no other session sees it.

Eight of the thirty eight programs are contrib too: `pg_test_timing`, `pg_test_fsync`, `oid2name`, `vacuumlo`, `pg_archivecleanup`, `pg_amcheck`, `pgbench` and `pg_bsd_indent`, with nothing to install and nothing in the database that knows they exist.

Counting `pg_depend` rows with `deptype` of `e` by catalogue gives an extension's real footprint, which for `btree_gin` is eighty seven functions and twenty nine operator classes and families, all pointing at one library.

`COMMENT ON EXTENSION` replaces the control file's comment in `pg_description`, which makes it the cheapest place in the database to record why a module is installed.

A dump holds one `CREATE EXTENSION` line per installed extension and none of its definitions, so every module installed becomes a requirement on every machine the database will be restored onto.

A drop is refused by name: the message names the dependent index and operator class rather than the extension, and a cascade would take the index and leave the table.

MySQL has no shelf to read, only plugins the running server has loaded, forty nine of them with one from a file and no catalogue of what is available; SQLite has everything compiled in and the compile options are the only inventory there is.
```quiz
id: sm-q1
question: The package listing for the contrib package shows a first column of un with no version and no files. What does that tell you about this machine?
options:
  - text: That package is not installed and never was, so on this machine the supplied modules are inside the server package itself
    correct: true
    explain: The letters in dpkg's first column are the desired state and the actual state, and un means the package manager knows the name and nothing else. Whether the modules arrive in a package of their own is a distribution decision, so the answer to whether you need to install something to get pgcrypto is a question about the operating system rather than about the database, and the way to settle it is to ask the package manager which package owns a control file.
  - text: The supplied modules are missing from this machine and would have to be built from source
    why: They are all present, as the sixty control files in the share directory show. Only the package of that name is absent.
  - text: The package is installed but its files were removed
    why: That state exists and prints differently. An un row means no files were ever unpacked.
  - text: The package is for a different major version of the server
    why: The version columns are empty, so no version was ever installed. The name carries no major version at all.
```
```quiz
id: sm-q2
question: The package's own file list claims eighty paths under the library directory, but the directory holds ninety one shared objects. What is the gap?
options:
  - text: Files other packages put in the same directory, which is why provenance is a question about a file rather than about a directory
    correct: true
    explain: The three procedural language packages each put a library there, and the JIT package puts one there too. Nothing is wrong and nothing is unowned; the directory is simply shared, and the only reliable way to find out who put a particular file on the machine is to ask the package manager about that path.
  - text: Eleven files the server generated at run time
    why: Shared objects are not generated by a running server. They are installed by packages.
  - text: Eleven modules installed by hand outside the package manager
    why: That would be a real finding, and the way to show it is a file lookup that returns no package. Here the extra files belong to other packages.
  - text: The package list is stale and needs refreshing
    why: A package's file list is written when it is unpacked and does not drift. The count difference has a simpler cause.
```
```quiz
id: sm-q3
question: Forty three of the ninety one shared objects in the library directory have no control file beside them. What are they?
options:
  - text: Encoding conversions, internal server machinery, and contrib modules that create no objects at all so there is nothing for an install statement to do
    correct: true
    explain: Twenty three are character set conversions, catalogued as functions with a file pointer rather than as extensions. Several are machinery the server loads when it needs it, such as the replication output plugin and the just in time compiler. The rest are real contrib modules that work by hooking into the server at load time, which is why they have no script, no catalogue row and no version, and why the way to use one is to get the library loaded.
  - text: Extensions whose control files were deleted
    why: Nothing is missing. These libraries never had a control file because there is nothing for an install script to declare.
  - text: Libraries belonging to the procedural language packages
    why: Those are in the directory too and are a handful of files. Forty three is a much bigger group with three different kinds of thing in it.
  - text: Modules that are available but not yet installed
    why: That describes the other forty eight, the ones with a control file. Availability is exactly what a control file records.
```
```quiz
id: sm-q4
question: Of the three settings that load a shared library, which one can only be changed with a restart, and why does any module need it?
options:
  - text: shared_preload_libraries, because its libraries are loaded into the postmaster before any backend exists, which is the only way a module that allocates shared memory or registers a background worker can work
    correct: true
    explain: Its context column says postmaster, which means the configuration file plus a restart. A module that needs shared memory has to be present when that memory is allocated at startup, and a background worker has to be registered before the postmaster starts forking. Reading the module's documentation for those words before planning the install is the difference between a five minute job and a maintenance window.
  - text: session_preload_libraries, because only a superuser may set it
    why: Its context is superuser, which is about who may set it. It takes effect for sessions that start afterwards, with no restart.
  - text: local_preload_libraries, because an ordinary role must not load code into the server
    why: Its context is user, which makes it the most permissive of the three. It is limited in which libraries it will accept, not in who may set it.
  - text: All three, since loading a library always means restarting the server
    why: Two of them take effect for new sessions, and a bare load statement takes effect immediately in the session you are sitting in.
```
```quiz
id: sm-q5
question: You load a module with a bare load statement, see thirteen new settings appear, and in the next session there are none. What happened?
options:
  - text: The library was mapped into that one backend, so its settings existed only there and nothing about the server was changed
    correct: true
    explain: That is what makes the statement the right tool for trying a module out and the wrong tool for deploying one. Nothing persists, nothing is recorded in any catalogue, and no other session is affected. Deploying the same module means naming it in one of the preload settings, which is a configuration change rather than a statement.
  - text: The settings were reset to their default values when the session ended
    why: They were not reset, they were gone. A setting only exists in a session where the code that registers it has been loaded.
  - text: The module was uninstalled when the connection closed
    why: Nothing was installed. The module has no control file and no catalogue row, so there was nothing to uninstall.
  - text: A superuser is needed to make the settings persist
    why: The settings already had a superuser context. Persistence is a question of the configuration file, not of privilege.
```
```quiz
id: sm-q6
question: You set session_preload_libraries to a module's name and then count that module's settings in the same session. The count is zero. Why?
options:
  - text: That setting is read when a session starts, so it governs sessions that begin later and not the one you are sitting in
    correct: true
    explain: The name of the setting says it. Reading the setting back shows the new value really was accepted, so nothing was refused; the library simply is not loaded in this backend and will not be. For the session you are already in, a bare load statement is the only thing that acts immediately.
  - text: The statement was refused because the setting needs a superuser
    why: Reading the setting back in the same session shows the new value, so it was accepted. This role is a superuser in any case.
  - text: The server needs a configuration reload before the setting applies
    why: A reload matters for a value written into the configuration file. A value set in a session is already in force for sessions that start after it, which is none.
  - text: The library loaded but chose not to register any settings
    why: The same module registers thirteen settings when it really is loaded. Nothing was loaded here.
```
```quiz
id: sm-q7
question: With the integer GIN support module installed, an index using a trigram operator class is refused with a message saying that class does not exist for the GIN access method. What is wrong?
options:
  - text: That operator class belongs to a different module on the same shelf, so two modules whose comments both mention GIN indexing are not interchangeable
    correct: true
    explain: The class named is part of the trigram module, which is a separate item in the same directory and has to be installed separately. The error names the class and the access method rather than any module, so the right way to read it is as the server saying nothing has registered a class of that name for that method, by which it means not this extension and not any other.
  - text: The GIN index type is not available on this server
    why: The same statement with a different operator class builds a GIN index successfully, so the access method is there.
  - text: The module was not really installed
    why: Its catalogue row and its eighty seven functions say otherwise. It registered twenty nine operator classes, none of them that one.
  - text: The column's type cannot go in a GIN index at all
    why: A text column can, with the right operator class from the right module. The refusal is about the class, not the type.
```
```quiz
id: sm-q8
question: A schema only dump of a database with one extension installed holds a single create extension line and not one of its eighty seven function definitions. What follows for a restore?
options:
  - text: The restore runs the extension's install script on the target machine, so the extension must be available there or the restore fails at that line
    correct: true
    explain: The dump records the dependency and leaves the contents to the install script, which keeps the dump small and version independent but makes every extension you install a requirement on every machine the database will ever be restored onto. That is a far longer lived commitment than the install felt like, and it is a packaging problem rather than a database one when it bites.
  - text: The definitions are in the data half of the dump
    why: They are in neither half. The dump deliberately contains no definitions for anything an extension owns.
  - text: The dump is self contained and will restore anywhere
    why: It is not. Restoring where the extension is unavailable fails on the create extension statement.
  - text: The restore will recreate the functions from the catalogue rows in the dump
    why: Those rows are not in the dump either. An extension's objects are excluded along with their definitions.
```
```quiz
id: sm-q9
question: What does a comment statement on an installed extension change, and why is it worth one statement?
options:
  - text: It replaces the control file's comment in the description catalogue, so every listing shows your sentence instead of the author's, which makes it the only place in the database that can say why the module is here
    correct: true
    explain: The comment the module shipped with describes the module, which the next person can read in the documentation anyway. The sentence worth storing is why this database installed it, and the description catalogue is the one place that travels with the database and is printed by the listing a new owner will actually run.
  - text: It edits the module's control file on disk
    why: The control file is a packaged file owned by root. Nothing in SQL writes to it.
  - text: It is visible only to the role that set it
    why: Descriptions are catalogue rows and are visible to everybody who can read the catalogue.
  - text: It records the version the extension was installed at
    why: The version is already a column in the extension catalogue. A comment is free text and replaces nothing but the comment.
```

```task
id: p-sm-shelf
title: "The shelf on disk"
folder: /home/learner/lab/supplied-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/supplied-1
  cd /home/learner/lab/supplied-1
  rm -f packages.txt control.txt libs.txt progs.txt
goal: |
  Take a census of the supplied modules on this machine without installing anything, writing four files in /home/learner/lab/supplied-1. Clear out anything left from an earlier run first.

  1. `packages.txt` -- the installed postgresql package names on one line, the one line the contrib package listing gives, the three directories the server reports, a single bar separated line with the file count in the extension directory and the control file, script, shared object and program counts, the package that owns a control file and a shared library and one program, the server package with its version and maintainer, and a bar separated line with that package path count in each of the three directories and in total.
  2. `control.txt` -- a bar separated line with the number of control files naming a library, saying trusted, refusing relocation, naming a schema and naming a requirement, one control file printed whole, the library against trusted cross tabulation over all sixty, the number of distinct libraries they name, and a bar separated line counting the comments that mention an index, a data type, a foreign data wrapper and a procedural language.
  3. `libs.txt` -- the shared object count, how many have a control file beside them and how many do not, ten of the ones that do not, a bar separated line with the conversion count and the number of distinct libraries the catalogue points at, and the three libraries with the most functions.
  4. `progs.txt` -- the program count, the eight contrib programs each marked present or absent, the package owning two of them, and the first line of what three of them print for help.
hints:
  - 'pg_config prints the three directories: --sharedir needs /extension appended, --pkglibdir and --bindir do not'
  - 'dpkg -S answers for one file, dpkg -L lists a package every file, and dpkg-query -W with a format string prints fields'
  - 'For the cross tabulation loop over the control files, decide library or sql and trusted or superuser for each, and pipe the pairs through sort and uniq -c'
  - 'Compare each shared object name against a control file of the same name in the extension directory with test -f'
solution: |
  cd /home/learner/lab/supplied-1
  rm -f packages.txt control.txt libs.txt progs.txt
  # SOLUTION
  cd /home/learner/lab/supplied-1
  rm -f packages.txt control.txt libs.txt progs.txt
  S=$(pg_config --sharedir)/extension
  L=$(pg_config --pkglibdir)
  B=$(pg_config --bindir)
  echo "the postgresql packages:" > packages.txt
  dpkg -l | awk '/^ii  postgresql/ {print $2}' | sort | tr '\n' ' ' >> packages.txt
  echo >> packages.txt
  echo "the contrib package:" >> packages.txt
  dpkg -l postgresql-contrib 2>&1 | tail -1 >> packages.txt
  echo "the three directories:" >> packages.txt
  echo "$S" >> packages.txt
  echo "$L" >> packages.txt
  echo "$B" >> packages.txt
  echo "what is in each:" >> packages.txt
  echo "$(/bin/ls $S | wc -l)|$(/bin/ls $S/*.control | wc -l)|$(/bin/ls $S/*.sql | wc -l)|$(/bin/ls $L/*.so | wc -l)|$(/bin/ls $B | wc -l)" >> packages.txt
  echo "who owns three of those files:" >> packages.txt
  dpkg -S $S/hstore.control >> packages.txt
  dpkg -S $L/hstore.so >> packages.txt
  dpkg -S $B/oid2name >> packages.txt
  echo "the package itself:" >> packages.txt
  dpkg-query -W -f='${Package} ${Version} ${Maintainer}\n' postgresql-18 >> packages.txt
  echo "its paths in the three directories, and in total:" >> packages.txt
  echo "$(dpkg -L postgresql-18 | grep -c "^$S/")|$(dpkg -L postgresql-18 | grep -c "^$L/")|$(dpkg -L postgresql-18 | grep -c "^$B/")|$(dpkg -L postgresql-18 | wc -l)" >> packages.txt
  echo "the five key counts:" > control.txt
  echo "$(grep -lc '^module_pathname' $S/*.control | wc -l)|$(grep -l '^trusted' $S/*.control | wc -l)|$(grep -l '^relocatable = false' $S/*.control | wc -l)|$(grep -l '^schema' $S/*.control | wc -l)|$(grep -l '^requires' $S/*.control | wc -l)" >> control.txt
  echo "one control file whole:" >> control.txt
  cat $S/intarray.control >> control.txt
  echo "the two flags crossed over all sixty:" >> control.txt
  for C in $S/*.control; do if grep -q '^module_pathname' $C; then K=library; else K=sql; fi; if grep -q '^trusted = true' $C; then T=trusted; else T=superuser; fi; echo "$K $T"; done | sort | uniq -c >> control.txt
  echo "the distinct libraries they name:" >> control.txt
  for C in $S/*.control; do grep -h '^module_pathname' $C | sed 's/.*libdir\///; s/'"'"'//'; done | sort -u | wc -l >> control.txt
  echo "the groups by comment:" >> control.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_available_extensions where comment like '%index%'), (select count(*) from pg_available_extensions where comment like '%data type%'), (select count(*) from pg_available_extensions where comment like '%foreign-data wrapper%'), (select count(*) from pg_available_extensions where comment like '%procedural language%')" >> control.txt
  echo "the shared objects:" > libs.txt
  /bin/ls $L/*.so | wc -l >> libs.txt
  echo "with a control file beside them, and without:" >> libs.txt
  for F in $L/*.so; do N=$(basename $F .so); if [ -f $S/$N.control ]; then echo has; else echo none; fi; done | sort | uniq -c >> libs.txt
  echo "ten of the ones with none:" >> libs.txt
  for F in $L/*.so; do N=$(basename $F .so); if [ ! -f $S/$N.control ]; then echo $N; fi; done | head -10 >> libs.txt
  echo "the conversions and the libraries behind them:" >> libs.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_conversion), (select count(distinct probin) from pg_proc where probin is not null)" >> libs.txt
  echo "the three busiest:" >> libs.txt
  psql -w -X -d learner -tA -F '|' -c "select split_part(probin, '/', 2) as lib, count(*) from pg_proc where probin is not null group by 1 order by 2 desc, 1 limit 3" >> libs.txt
  echo "the programs:" > progs.txt
  /bin/ls $B | wc -l >> progs.txt
  echo "the contrib eight:" >> progs.txt
  for P in oid2name vacuumlo pg_test_fsync pg_test_timing pg_archivecleanup pg_amcheck pgbench pg_bsd_indent; do printf '%s %s\n' "$P" "$(test -x $B/$P && echo present || echo absent)"; done >> progs.txt
  echo "who owns two of them:" >> progs.txt
  dpkg -S $B/pgbench >> progs.txt
  dpkg -S $B/pg_test_fsync >> progs.txt
  echo "what three of them say they do:" >> progs.txt
  $B/oid2name --help | head -1 >> progs.txt
  $B/vacuumlo --help | head -1 >> progs.txt
  $B/pg_archivecleanup --help | head -1 >> progs.txt
checks:
  - name: "the packages and the three directories"
    run: cd /home/learner/lab/supplied-1 && test -s packages.txt && cat packages.txt
    expect: |
      the postgresql packages:
      postgresql postgresql-18 postgresql-18-jit postgresql-client-18 postgresql-client-common postgresql-common postgresql-plperl-18 postgresql-plpython3-18 postgresql-pltcl-18 postgresql-server-dev-18 
      the contrib package:
      un  postgresql-contrib <none>       <none>       (no description available)
      the three directories:
      /usr/share/postgresql/18/extension
      /usr/lib/postgresql/18/lib
      /usr/lib/postgresql/18/bin
      what is in each:
      244|60|184|91|38
      who owns three of those files:
      postgresql-18: /usr/share/postgresql/18/extension/hstore.control
      postgresql-18: /usr/lib/postgresql/18/lib/hstore.so
      postgresql-18: /usr/lib/postgresql/18/bin/oid2name
      the package itself:
      postgresql-18 18.6-0ubuntu0.26.04.1 Ubuntu Developers <ubuntu-devel-discuss@lists.ubuntu.com>
      its paths in the three directories, and in total:
      216|80|17|413
  - name: "the control file census"
    run: cd /home/learner/lab/supplied-1 && test -s control.txt && cat control.txt
    expect: |
      the five key counts:
      59|25|7|6|10
      one control file whole:
      # intarray extension
      comment = 'functions, operators, and index support for 1-D arrays of integers'
      default_version = '1.5'
      module_pathname = '$libdir/_int'
      relocatable = true
      trusted = true
      the two flags crossed over all sixty:
           34 library superuser
           25 library trusted
            1 sql superuser
      the distinct libraries they name:
      54
      the groups by comment:
      5|6|2|6
  - name: "the libraries with and without a control file"
    run: cd /home/learner/lab/supplied-1 && test -s libs.txt && cat libs.txt
    expect: |
      the shared objects:
      91
      with a control file beside them, and without:
           48 has
           43 none
      ten of the ones with none:
      _int
      auth_delay
      auto_explain
      basebackup_to_shell
      basic_archive
      cyrillic_and_mic
      dict_snowball
      euc2004_sjis2004
      euc_cn_and_mic
      euc_jp_and_sjis
      the conversions and the libraries behind them:
      128|26
      the three busiest:
      cyrillic_and_mic|20
      euc_jp_and_sjis|6
      euc_tw_and_big5|6
  - name: "the contrib programs"
    run: cd /home/learner/lab/supplied-1 && test -s progs.txt && cat progs.txt
    expect: |
      the programs:
      38
      the contrib eight:
      oid2name present
      vacuumlo present
      pg_test_fsync present
      pg_test_timing present
      pg_archivecleanup present
      pg_amcheck present
      pgbench present
      pg_bsd_indent present
      who owns two of them:
      postgresql-18: /usr/lib/postgresql/18/bin/pgbench
      postgresql-18: /usr/lib/postgresql/18/bin/pg_test_fsync
      what three of them say they do:
      oid2name helps examining the file structure used by PostgreSQL.
      vacuumlo removes unreferenced large objects from databases.
      pg_archivecleanup removes older WAL files from PostgreSQL archives.
```

```task
id: p-sm-loaded
title: "The modules you load"
folder: /home/learner/lab/supplied-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/supplied-2
  cd /home/learner/lab/supplied-2
  rm -f preload.txt load.txt logged.txt refuse.txt
goal: |
  Work out how a module with no control file is turned on, and prove one of them doing its job, writing four files in /home/learner/lab/supplied-2. Clear out anything left from an earlier run first.

  1. `preload.txt` -- the three settings whose names end in preload_libraries with each one context and value type, and how many of the three are empty on this server.
  2. `load.txt` -- the number of settings whose names start with the plan logging module, before any load, then in a session that loaded the library, then every one of those settings with its context and value, then the count again in a fresh session.
  3. `logged.txt` -- how many plan lines one statement added to the server log, worked out as a difference so the answer does not depend on what ran before, then the line the module wrote with its timestamp and process and duration taken out, then the two lines under it.
  4. `refuse.txt` -- the error for loading a library that is not there, the count in a session that set the session preload setting, the value that setting reads back as in the same session, and a bar separated line with the count and the setting in the next session.
hints:
  - 'A bare load statement takes a file name in quotes and acts on the session you are in; psql will take it in one -c and a query in the next'
  - 'For the log difference capture the count into a shell variable before the statement and again after, and print the subtraction'
  - 'The log is under /var/log/postgresql and needs sudo to read; grep -a keeps it readable when the file holds a null byte'
  - 'Strip the log prefix and the varying duration with one sed -E carrying two substitutions'
solution: |
  cd /home/learner/lab/supplied-2
  rm -f preload.txt load.txt logged.txt refuse.txt
  # SOLUTION
  cd /home/learner/lab/supplied-2
  rm -f preload.txt load.txt logged.txt refuse.txt
  echo "the three settings that load a library:" > preload.txt
  psql -w -X -d learner -tA -F '|' -c "select name, context, vartype from pg_settings where name like '%preload_libraries' order by name" >> preload.txt
  echo "how many of them are empty on this server:" >> preload.txt
  psql -w -X -d learner -tAc "select count(*) from pg_settings where name like '%preload_libraries' and setting = ''" >> preload.txt
  echo "before any load:" > load.txt
  psql -w -X -d learner -tAc "select count(*) from pg_settings where name like 'auto_explain.%'" >> load.txt
  echo "in a session that loaded it:" >> load.txt
  psql -w -X -d learner -tAc "load 'auto_explain'" -c "select count(*) from pg_settings where name like 'auto_explain.%'" >> load.txt
  echo "the settings it registers:" >> load.txt
  psql -w -X -q -d learner -tA -F '|' -c "load 'auto_explain'" -c "select name, context, setting from pg_settings where name like 'auto_explain.%' order by name" >> load.txt
  echo "in the next session:" >> load.txt
  psql -w -X -d learner -tAc "select count(*) from pg_settings where name like 'auto_explain.%'" >> load.txt
  G=/var/log/postgresql/postgresql-18-main.log
  echo "plan lines one statement added:" > logged.txt
  SMB=$(sudo grep -a -c 'plan:' $G)
  psql -w -X -q -d learner -tAc "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "select 1" > /dev/null
  SMA=$(sudo grep -a -c 'plan:' $G)
  echo "$(( SMA - SMB ))" >> logged.txt
  echo "the line it wrote:" >> logged.txt
  sudo grep -a 'plan:' $G | tail -1 | sed -E 's/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] //; s/duration: [0-9.]+ ms/duration: <ms>/' >> logged.txt
  echo "the plan under it:" >> logged.txt
  sudo grep -a -A2 'plan:' $G | tail -2 | sed -E 's/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] //' >> logged.txt
  echo "a library that is not there:" > refuse.txt
  psql -w -X -q -d learner -tAc "load 'nosuchmodule'" >> refuse.txt 2>&1
  echo "the setting that does not load it here:" >> refuse.txt
  psql -w -X -q -d learner -tAc "set session_preload_libraries = 'auto_explain'" -c "select count(*) from pg_settings where name like 'auto_explain.%'" >> refuse.txt 2>&1
  echo "although the setting really was set:" >> refuse.txt
  psql -w -X -q -d learner -tAc "set session_preload_libraries = 'auto_explain'" -c "show session_preload_libraries" >> refuse.txt
  echo "and nothing is loaded in the next session:" >> refuse.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_settings where name like 'auto_explain.%'), (select setting from pg_settings where name = 'session_preload_libraries')" >> refuse.txt
checks:
  - name: "the three preload settings"
    run: cd /home/learner/lab/supplied-2 && test -s preload.txt && cat preload.txt
    expect: |
      the three settings that load a library:
      local_preload_libraries|user|string
      session_preload_libraries|superuser|string
      shared_preload_libraries|postmaster|string
      how many of them are empty on this server:
      3
  - name: "the settings a load registers"
    run: cd /home/learner/lab/supplied-2 && test -s load.txt && cat load.txt
    expect: |
      before any load:
      0
      in a session that loaded it:
      LOAD
      13
      the settings it registers:
      auto_explain.log_analyze|superuser|off
      auto_explain.log_buffers|superuser|off
      auto_explain.log_format|superuser|text
      auto_explain.log_level|superuser|log
      auto_explain.log_min_duration|superuser|-1
      auto_explain.log_nested_statements|superuser|off
      auto_explain.log_parameter_max_length|superuser|-1
      auto_explain.log_settings|superuser|off
      auto_explain.log_timing|superuser|on
      auto_explain.log_triggers|superuser|off
      auto_explain.log_verbose|superuser|off
      auto_explain.log_wal|superuser|off
      auto_explain.sample_rate|superuser|1
      in the next session:
      0
  - name: "the plan it wrote to the log"
    run: cd /home/learner/lab/supplied-2 && test -s logged.txt && cat logged.txt
    expect: |
      plan lines one statement added:
      1
      the line it wrote:
      learner@learner LOG:  duration: <ms>  plan:
      the plan under it:
      	Query Text: select 1
      	Result  (cost=0.00..0.01 rows=1 width=4)
  - name: "the two things that do not load it"
    run: cd /home/learner/lab/supplied-2 && test -s refuse.txt && cat refuse.txt
    expect: |
      a library that is not there:
      ERROR:  could not access file "nosuchmodule": No such file or directory
      the setting that does not load it here:
      0
      although the setting really was set:
      auto_explain
      and nothing is loaded in the next session:
      0|
```

```task
id: p-sm-install
title: "Installing one and reading the bill"
folder: /home/learner/lab/supplied-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/supplied-3
  cd /home/learner/lab/supplied-3
  rm -f install.txt comment.txt use.txt dump.txt
  psql -w -q -d learner -c "drop table if exists sm_t" > /dev/null 2>&1
  psql -w -q -d learner -c "drop extension if exists btree_gin cascade" > /dev/null 2>&1
goal: |
  Install one supplied module, read what it put in the database, use it, and find out what the dump and a later drop will owe it, writing four files in /home/learner/lab/supplied-3. Use the integer GIN support module and a table named sm_t. Clear out anything left from an earlier run first, and leave the database as you found it.

  1. `install.txt` -- the installed extensions with their versions and schemas before, then after installing the module, then what the one statement added counted by catalogue, then a bar separated line with its function count and the number of distinct libraries those functions point at.
  2. `comment.txt` -- the comment the module shipped with, then the comment after you replace it with one saying the one this database needs for mixed GIN indexes, then how many rows in the description catalogue belong to the extension.
  3. `use.txt` -- the first line of the refusal for a GIN index using a trigram operator class, then a bar separated line with one for the index that does work and the number of rows matching n = 3 out of five thousand, then the first four lines of the plan for counting them.
  4. `dump.txt` -- the number of create extension lines in a schema only dump and the line itself, the count again with the extension excluded, the refusal for dropping it while the index exists, and a bar separated line with the extension count, the public relation count and the function count once everything is cleared up.
hints:
  - 'The table is id int primary key, tag text not null, n int not null, filled from generate_series(1, 5000) with i % 20 and i % 7'
  - 'An extension owned object has a pg_depend row with deptype e whose refclassid is pg_extension and refobjid is the extension oid, so group those rows by the catalogue they are in'
  - 'obj_description with pg_extension as the second argument reads an extension comment, and comment on extension replaces it'
  - 'pg_dump -s writes schema only and --exclude-extension leaves one out; grep -c counts the create extension lines'
solution: |
  cd /home/learner/lab/supplied-3
  rm -f install.txt comment.txt use.txt dump.txt
  psql -w -q -d learner -c "drop table if exists sm_t" > /dev/null 2>&1
  psql -w -q -d learner -c "drop extension if exists btree_gin cascade" > /dev/null 2>&1
  # SOLUTION
  cd /home/learner/lab/supplied-3
  rm -f install.txt comment.txt use.txt dump.txt
  echo "before:" > install.txt
  psql -w -X -d learner -tA -F '|' -c "select e.extname, e.extversion, n.nspname from pg_extension e join pg_namespace n on n.oid = e.extnamespace order by 1" >> install.txt
  psql -w -q -d learner -c "create extension btree_gin" > /dev/null
  echo "after:" >> install.txt
  psql -w -X -d learner -tA -F '|' -c "select e.extname, e.extversion, n.nspname from pg_extension e join pg_namespace n on n.oid = e.extnamespace order by 1" >> install.txt
  echo "what one statement added, by catalogue:" >> install.txt
  psql -w -X -d learner -tA -F '|' -c "select c.relname, count(*) from pg_depend d join pg_class c on c.oid = d.classid where d.refclassid = 'pg_extension'::regclass and d.refobjid = (select oid from pg_extension where extname = 'btree_gin') and d.deptype = 'e' group by c.relname order by c.relname" >> install.txt
  echo "its functions, and the libraries they point at:" >> install.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_proc where probin like '%btree_gin%'), (select count(distinct probin) from pg_proc where probin like '%btree_gin%')" >> install.txt
  echo "the comment it shipped with:" > comment.txt
  psql -w -X -d learner -tAc "select obj_description(oid, 'pg_extension') from pg_extension where extname = 'btree_gin'" >> comment.txt
  psql -w -q -d learner -c "comment on extension btree_gin is 'the one this database needs for mixed GIN indexes'" > /dev/null
  echo "the comment this database needs:" >> comment.txt
  psql -w -X -d learner -tAc "select obj_description(oid, 'pg_extension') from pg_extension where extname = 'btree_gin'" >> comment.txt
  echo "how many rows in the description catalogue say so:" >> comment.txt
  psql -w -X -d learner -tAc "select count(*) from pg_description where objoid = (select oid from pg_extension where extname = 'btree_gin')" >> comment.txt
  psql -w -X -d learner -q -c "create table sm_t (id int primary key, tag text not null, n int not null)" > /dev/null
  psql -w -X -d learner -q -c "insert into sm_t select i, 'tag' || (i % 20), i % 7 from generate_series(1, 5000) i" > /dev/null
  echo "a class this module does not have:" > use.txt
  psql -w -X -d learner -q -c "create index sm_t_gin on sm_t using gin (tag gin_trgm_ops)" 2>&1 | head -1 >> use.txt
  echo "the one it does:" >> use.txt
  psql -w -X -d learner -q -c "create index sm_t_gin on sm_t using gin (n)" > /dev/null
  psql -w -X -d learner -q -c "analyze sm_t" > /dev/null
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_index where indexrelid = 'sm_t_gin'::regclass), (select count(*) from sm_t where n = 3)" >> use.txt
  echo "the plan it serves:" >> use.txt
  psql -w -X -d learner -tAc "explain (costs off) select count(*) from sm_t where n = 3" | head -4 >> use.txt
  echo "the dump's extension lines:" > dump.txt
  pg_dump -s -d learner | grep -c '^CREATE EXTENSION' >> dump.txt
  pg_dump -s -d learner | grep '^CREATE EXTENSION' >> dump.txt
  echo "and with the extension left out:" >> dump.txt
  pg_dump -s -d learner --exclude-extension=btree_gin | grep -c '^CREATE EXTENSION' >> dump.txt
  echo "the drop refused:" >> dump.txt
  psql -w -X -q -d learner -tAc "drop extension btree_gin" >> dump.txt 2>&1
  psql -w -X -d learner -q -c "drop index sm_t_gin" > /dev/null
  psql -w -X -d learner -q -c "drop table sm_t" > /dev/null
  psql -w -X -q -d learner -tAc "drop extension btree_gin" >> dump.txt 2>&1
  echo "what is left:" >> dump.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension), (select count(*) from pg_class where relnamespace = 'public'::regnamespace), (select count(*) from pg_proc where probin like '%btree_gin%')" >> dump.txt
checks:
  - name: "what one statement installed"
    run: cd /home/learner/lab/supplied-3 && test -s install.txt && cat install.txt
    expect: |
      before:
      plpgsql|1.0|pg_catalog
      after:
      btree_gin|1.3|public
      plpgsql|1.0|pg_catalog
      what one statement added, by catalogue:
      pg_opclass|29
      pg_opfamily|29
      pg_proc|87
      its functions, and the libraries they point at:
      87|1
  - name: "the comment a new owner reads"
    run: cd /home/learner/lab/supplied-3 && test -s comment.txt && cat comment.txt
    expect: |
      the comment it shipped with:
      support for indexing common datatypes in GIN
      the comment this database needs:
      the one this database needs for mixed GIN indexes
      how many rows in the description catalogue say so:
      1
  - name: "the class it has and the one it does not"
    run: cd /home/learner/lab/supplied-3 && test -s use.txt && cat use.txt
    expect: |
      a class this module does not have:
      ERROR:  operator class "gin_trgm_ops" does not exist for access method "gin"
      the one it does:
      1|714
      the plan it serves:
      Aggregate
        ->  Bitmap Heap Scan on sm_t
              Recheck Cond: (n = 3)
              ->  Bitmap Index Scan on sm_t_gin
  - name: "what the dump and the drop owe it"
    run: cd /home/learner/lab/supplied-3 && test -s dump.txt && cat dump.txt
    expect: |
      the dump's extension lines:
      1
      CREATE EXTENSION IF NOT EXISTS btree_gin WITH SCHEMA public;
      and with the extension left out:
      0
      the drop refused:
      ERROR:  cannot drop extension btree_gin because other objects depend on it
      DETAIL:  index sm_t_gin depends on operator class int4_ops for access method gin
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      what is left:
      1|0|0
```
