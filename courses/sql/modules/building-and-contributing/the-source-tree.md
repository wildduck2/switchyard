---
id: the-source-tree
title: "The source tree"
objective: "Clone the repository, and name what lives under the source, contrib and documentation directories."
objectives:
  - "Fetch the source release, check it against the published checksum, and say what each top-level directory holds."
  - "Find the C behind any built-in function, and the file behind any catalogue count."
  - "Tell source from build product, and say what has to run before the tree will compile."
  - "Clone one tag shallow, read what git adds, and prove the tarball is that commit's tree."
---
Everything this course has read so far was read from the outside. A catalogue said what
a table was, a view said what a plan was, a log line said what a statement did, and a
protocol trace said what crossed a socket. All of it came from a server that was already
built and already running, and the question of where that server came from never came up.

It comes from a directory. The whole of PostgreSQL - the server, the client library, the
nineteen command-line programs, the manual, the sixty contributed extensions and the two
test suites - is one source tree of about seven and a half thousand files, published twice:
as a signed tarball on the project's FTP site and as a commit in a git repository. This
lesson fetches both, reads the tree well enough to find anything in it, and then proves
that the two are the same bytes.

That last part is worth saying out loud, because it is not true of most projects. Here, the
release tarball is the tagged commit and nothing else, and you will see it in a four-line
reading. What it buys you is the thing this whole module is for: when a manual page is
vague, or a log message is strange, or a function does something you did not expect, there
is one place where the answer is definitive, and you can get to it in a minute.

A release tag is also why the numbers in this lesson reproduce. `REL_18_6` will never
point anywhere else; `master` moves several times a day.

## The lab

No cluster this time. The lab is a folder, a download, and the server already running on
this node - which is the same 18.6 the tarball holds, so every count read out of the tree
can be checked against a live catalogue.

```console runnable
$ rm -rf /home/learner/lab/st; mkdir -p /home/learner/lab/st; cd /home/learner/lab/st && pg_config --version && pg_config --bindir && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz && wc -c < postgresql-18.6.tar.gz
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
/usr/lib/postgresql/18/bin
29598283
```

`pg_config` is the installed server's own account of how it was built, and the first thing
it says is the version: 18.6, packaged by Ubuntu. That is the version to fetch, and the
project keeps one directory per release under `/pub/source`. The archive is 29598283
bytes - call it 28 MiB - which is small enough that the download is not worth timing.

The node has no `bzip2`, so this is the gzip tarball rather than the `.tar.bz2` the
project also publishes. They hold the same tree.

## The checksum the project published

```console runnable
$ cd /home/learner/lab/st && curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz.sha256 && cat postgresql-18.6.tar.gz.sha256 && sha256sum -c postgresql-18.6.tar.gz.sha256
983ee554ec53dbeb9b70797bef9fcf4e67e117e7e48ca1463cc80b3ff8e8ff3f  postgresql-18.6.tar.gz
postgresql-18.6.tar.gz: OK
```

Two readings, and the second one matters more than it looks.

The project publishes a `.sha256` file next to each tarball, in the format
`sha256sum` itself writes: the digest, two spaces, the file name. So `sha256sum -c` can
read it directly and answers `postgresql-18.6.tar.gz: OK`.

What that proves is only that the file arrived intact. It is not a signature: anyone who
could serve you a modified tarball over this connection could serve you a matching
checksum with it. The project also publishes detached GPG signatures (`.asc`) for the
same files, and those are what proves *who* built them - but only if you already have the
packagers' keys, which is a separate problem this node does not have an answer to. The
checksum catches a truncated download. The signature catches a hostile mirror.

## What the archive holds

```console runnable
$ cd /home/learner/lab/st && tar -tzf postgresql-18.6.tar.gz > list.txt; grep -c "" list.txt; sed "s#/.*##" list.txt | sort -u; head -4 list.txt
7944
postgresql-18.6
postgresql-18.6/
postgresql-18.6/.abi-compliance-history
postgresql-18.6/.cirrus.star
postgresql-18.6/.cirrus.tasks.yml
```

Before unpacking anything, `tar -t` lists what is inside. Three readings:

- **7944 entries.** Files and directories together. That is the whole system.
- **One top-level directory**, `postgresql-18.6`, which is the convention a tarball should
  follow and does. Unpacking it cannot scatter files into the folder you are standing in.
- **The first entries are dot files.** `.abi-compliance-history`, `.cirrus.star`,
  `.cirrus.tasks.yml`. The second pair is the project's continuous integration: a
  configuration for Cirrus CI that builds and tests every commit on Linux, FreeBSD, macOS
  and Windows. It is in the tarball because it is in the repository, and it is in the
  repository because the build farm is part of how the project works.

## The top level

```console runnable
$ cd /home/learner/lab/st && tar -xzf postgresql-18.6.tar.gz && ls postgresql-18.6 && du -sm --apparent-size postgresql-18.6 | cut -f1 && du -sm postgresql-18.6 | cut -f1
COPYRIGHT
GNUmakefile.in
HISTORY
Makefile
README.md
aclocal.m4
config
configure
configure.ac
contrib
doc
meson.build
meson_options.txt
src
135
155
```

Fourteen visible entries, and almost all of them are about building rather than about the
database:

- `src` is the system. Everything else at this level is either build machinery, the
  manual, or the contributed modules.
- `configure` and `configure.ac`, `meson.build` and `meson_options.txt` are two complete
  build systems, which is the next section.
- `aclocal.m4` and `config` are autoconf's inputs, `GNUmakefile.in` and `Makefile` are
  what `configure` turns into the real makefiles.
- `COPYRIGHT`, `HISTORY`, `README.md` are the three short files nobody reads twice.

The two sizes are the same tree measured two ways: 135 MB of file content, 155 MB of disk.
The difference is the tail of every small file rounding up to a whole block, and with 7944
entries that adds up to 20 MB of nothing.

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && wc -l COPYRIGHT HISTORY README.md | sed "s/^ *//" && head -5 README.md && test -e INSTALL && echo "INSTALL yes" || echo "INSTALL no"
23 COPYRIGHT
5 HISTORY
21 README.md
49 total
PostgreSQL Database Management System
=====================================

This directory contains the source code distribution of the PostgreSQL
database management system.
INSTALL no
```

`COPYRIGHT` is 23 lines, which is the entire licence - a two-clause permissive licence
with the University of California's name on it. `HISTORY` is five lines and points at the
release notes in the manual. `README.md` is 21 lines and points at the manual too.

There is no `INSTALL` file. Older releases shipped one, generated from the installation
chapter of the manual at release time; 18 does not. The build instructions are in the
manual, and the manual is in this tree.

## Two build systems

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && wc -l configure configure.ac meson.build meson_options.txt | sed "s/^ *//" && grep -m1 "Generated by GNU Autoconf" configure && ls config | wc -l && ls src/makefiles
21038 configure
2562 configure.ac
4047 meson.build
220 meson_options.txt
27867 total
# Generated by GNU Autoconf 2.69 for PostgreSQL 18.6.
19
Makefile
Makefile.cygwin
Makefile.darwin
Makefile.freebsd
Makefile.linux
Makefile.netbsd
Makefile.openbsd
Makefile.solaris
Makefile.win32
meson.build
pgxs.mk
```

This is the first thing that needs explaining, because a tree with two build systems looks
like a mistake and is not.

- `configure.ac` is 2562 lines of autoconf input. `configure` is the 21038-line shell
  script generated from it, and the comment at the top says which autoconf generated it:
  2.69. This matters, because the project pins the version - a `configure` regenerated by
  a different autoconf would differ in thousands of lines of noise.
- `meson.build` is 4047 lines and `meson_options.txt` is 220. Meson arrived in version 16
  as a second, faster way to build the same tree, and it is now the only way to build on
  Windows with MSVC.

Both are checked in, both must be kept working, and a patch that adds a source file has to
add it in both places.

`config` holds 19 autoconf macro files - the project's own `AC_` macros, one per thing
autoconf cannot test by itself. `src/makefiles` holds one makefile fragment per platform,
which is where the parts of the build that genuinely differ by operating system live, plus
`pgxs.mk`: the makefile an out-of-tree extension includes to be built the way contrib is.

## Under src

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && ls src && echo --- && for D in src/*/; do printf "%6s %s\n" "$(find $D -type f | wc -l)" "$D"; done | sort -rn
DEVELOPERS
Makefile
Makefile.global.in
Makefile.shlib
backend
bin
common
fe_utils
include
interfaces
makefiles
meson.build
nls-global.mk
pl
port
template
test
timezone
tools
tutorial
---
  1640 src/test/
  1287 src/backend/
   854 src/include/
   707 src/bin/
   521 src/interfaces/
   291 src/pl/
   117 src/tools/
    76 src/common/
    70 src/port/
    29 src/timezone/
    21 src/fe_utils/
    11 src/makefiles/
    10 src/tutorial/
     8 src/template/
```

Twenty entries, and the file counts order them in a way the names do not.

- **`src/test` is the biggest thing in the tree**, at 1640 files - more than the server.
  That is the single most useful fact in this lesson, and the next two lessons are about it.
- `src/backend` (1287) is the server proper: everything that runs in a backend process.
- `src/include` (854) is every header, laid out to mirror `src/backend`.
- `src/bin` (707) is the command-line programs.
- `src/interfaces` (521) is the client library and the embedded-SQL preprocessor.
- `src/pl` (291) is the four procedural languages.
- `src/common` (76) and `src/port` (70) are the two shared libraries that solve the same
  problem from different directions: `common` is code both the server and the client
  programs need, `port` is code that papers over the differences between operating systems.
- `src/timezone` (29) is a copy of the IANA time zone database and the code to read it.
- `src/template` (8) is one tiny file per platform, read by `configure`.
- `src/DEVELOPERS` and `src/tutorial` are documentation for people working on the tree.

## Under src/backend

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && for D in src/backend/*/; do printf "%5s %s\n" "$(find $D -name "*.c" | wc -l)" "$D"; done | sort -rn
  227 src/backend/utils/
  154 src/backend/access/
   65 src/backend/executor/
   58 src/backend/storage/
   52 src/backend/commands/
   51 src/backend/snowball/
   51 src/backend/optimizer/
   33 src/backend/catalog/
   23 src/backend/replication/
   20 src/backend/parser/
   17 src/backend/libpq/
   16 src/backend/nodes/
   15 src/backend/tsearch/
   15 src/backend/postmaster/
   14 src/backend/backup/
   13 src/backend/regex/
   10 src/backend/port/
    9 src/backend/lib/
    7 src/backend/tcop/
    7 src/backend/statistics/
    7 src/backend/rewrite/
    5 src/backend/jit/
    3 src/backend/partitioning/
    1 src/backend/main/
    1 src/backend/foreign/
    1 src/backend/bootstrap/
    1 src/backend/archive/
    0 src/backend/po/
```

The server's own map, counted in `.c` files, and the order is roughly the order of a
statement's life with two surprises.

- `utils` (227) is the biggest by a long way, because it holds `utils/adt` - the
  implementation of every data type and every built-in function - as well as the memory
  manager, the cache layer and the error reporting.
- `access` (154) is the access methods: heap, the four index types, and the WAL code that
  belongs to each.
- `executor` (65), `optimizer` (51), `parser` (20) are the three stages this course has
  read plans out of, and the parser being the smallest of the three is the first surprise.
- `commands` (52) is one file per DDL statement family.
- `storage` (58) is buffers, locks, shared memory and the file layer.
- `snowball` (51) is the second surprise: it is a vendored copy of the Snowball stemmer
  library, one file per language, and it is in the backend because full text search needs it.
- `catalog`, `replication`, `libpq`, `nodes`, `postmaster`, `tsearch`, `backup`, `regex`
  are the rest of what a server has to be.
- `main` has exactly one file, `main.c`, which is where the process starts. `bootstrap`
  has one too. Four of these directories have a single file, and `po` has none at all -
  it holds translations.

## How big it is

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && for E in c h y l pl pm sql sgml po; do printf "%6s files %8s lines  *.%s\n" "$(find . -name "*.$E" | wc -l)" "$(find . -name "*.$E" -exec cat {} + | wc -l)" "$E"; done
  1489 files  1526578 lines  *.c
   974 files   198009 lines  *.h
    10 files    27013 lines  *.y
    13 files     9171 lines  *.l
   323 files    76444 lines  *.pl
    17 files    10377 lines  *.pm
   806 files   181683 lines  *.sql
   389 files   335972 lines  *.sgml
   466 files   951426 lines  *.po
```

Nine extensions, counted and summed, and the shape of the answer is not what most people
expect.

- **1.5 million lines of C in 1489 files**, plus 198 thousand lines of headers in 974.
  That is the system.
- **951 thousand lines of `.po`** in 466 files - the message catalogues. The translations
  are two thirds the size of the C, and they are why the tree feels bigger than the server
  is.
- **336 thousand lines of SGML** in 389 files: the manual, which is its own chapter below.
- **182 thousand lines of SQL** in 806 files, nearly all of it tests.
- **76 thousand lines of Perl** in 323 `.pl` files plus 17 modules. Perl is not optional
  here: the catalogue headers are generated by it, and every TAP test is written in it.
- **27 thousand lines of `.y` and 9 thousand of `.l`** - ten grammars and thirteen lexers.
  One pair is the SQL grammar; the rest belong to `ecpg`, `plpgsql`, the backup tools and
  the configuration file readers.

## Under src/include

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && for D in src/include/*/; do printf "%5s %s\n" "$(find $D -name "*.h" | wc -l)" "$D"; done | sort -rn | head -12 && ls src/include/*.h | wc -l
   97 src/include/utils/
   92 src/include/access/
   80 src/include/catalog/
   65 src/include/storage/
   60 src/include/executor/
   51 src/include/snowball/
   50 src/include/common/
   45 src/include/port/
   39 src/include/commands/
   27 src/include/optimizer/
   24 src/include/nodes/
   22 src/include/parser/
17
```

The headers mirror the backend directory for directory, with the same six names at the
top of both lists, which is what makes the tree navigable: if you know where the code is
you know where its header is.

`src/include/catalog` is third with 80 headers, which is out of proportion to the 33 C
files in `src/backend/catalog`, and the reason is the next section. Seventeen headers sit
loose at the top of `src/include`, and those are the ones nearly every file in the server
includes - `postgres.h` first of all.

## The catalogue is source

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && ls src/include/catalog/*.dat | sed "s#.*/##" | tr "\n" " " | fold -s -w 76 | sed "s/ *$//" && echo && grep -c "" src/include/catalog/pg_proc.dat && grep -c "^{ oid" src/include/catalog/pg_proc.dat && psql -tAc "select count(*) from pg_proc where oid < 10000"
pg_aggregate.dat pg_am.dat pg_amop.dat pg_amproc.dat pg_authid.dat
pg_cast.dat pg_class.dat pg_collation.dat pg_conversion.dat pg_database.dat
pg_language.dat pg_namespace.dat pg_opclass.dat pg_operator.dat
pg_opfamily.dat pg_proc.dat pg_range.dat pg_tablespace.dat pg_ts_config.dat
pg_ts_config_map.dat pg_ts_dict.dat pg_ts_parser.dat pg_ts_template.dat
pg_type.dat
12550
3397
3397
```

This is the part of the tree that surprises people who have only read the catalogue from
the outside.

Twenty-four `.dat` files hold the *initial contents* of the system catalogues as source
code. `pg_proc.dat` is 12550 lines and holds 3397 entries, one per built-in function, each
a Perl hash literal with the function's name, its argument and return types, its
volatility, its parallel safety and the name of the C function that implements it.

And the server agrees: 3397 rows in `pg_proc` with an OID below 10000, which is the range
reserved for things that were there when the cluster was created. Not approximately -
exactly. Those rows were not inserted by anything at run time; they were compiled into the
template from this file.

So `pg_proc` is not a table that happens to be full. It is a file in this tree, and adding
a built-in function means adding four lines to it.

## What the tree does not hold yet

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && for F in src/include/pg_config.h src/include/catalog/pg_proc_d.h src/backend/parser/gram.c src/backend/parser/scan.c src/include/parser/kwlist.h src/backend/catalog/genbki.pl; do printf "%-42s %s\n" "$F" "$(test -e $F && echo present || echo absent)"; done
src/include/pg_config.h                    absent
src/include/catalog/pg_proc_d.h            absent
src/backend/parser/gram.c                  absent
src/backend/parser/scan.c                  absent
src/include/parser/kwlist.h                present
src/backend/catalog/genbki.pl              present
```

Six paths, and the split between them is the difference between source and build product.

- `pg_config.h` is **absent**. It is generated by `configure` from `pg_config.h.in`, and it
  is the header that records every answer `configure` found on your machine.
- `pg_proc_d.h` is **absent**. The real catalogue headers - the ones with the OID macros in
  them - are generated from the `.dat` files by `genbki.pl`, which is **present**. The
  data is checked in; the C is not.
- `gram.c` and `scan.c` are **absent**: they are bison and flex output.
- `kwlist.h` is **present**, which looks inconsistent and is not. The keyword list is
  hand-maintained source; the perfect hash function over it is generated.

A tree straight out of a tarball will not compile until `configure` has run, and that is
not a defect: it is the line between what the project maintains and what your machine
contributes. The next lesson crosses it.

## The grammar and the keywords

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && wc -l src/backend/parser/gram.y src/backend/parser/scan.l | sed "s/^ *//" && grep -c "^PG_KEYWORD" src/include/parser/kwlist.h && psql -tAc "select count(*) from pg_get_keywords()"
19728 src/backend/parser/gram.y
1487 src/backend/parser/scan.l
21215 total
494
494
```

`gram.y` is 19728 lines - the single biggest file in the tree, and the whole of SQL as this
server accepts it. `scan.l` is 1487 lines and turns characters into tokens.

`kwlist.h` holds 494 `PG_KEYWORD` lines, and `pg_get_keywords()` on the running server
returns 494 rows. The same list, read from a file in the tree and from a function in a
server, and this is the pattern worth internalising: almost everything the catalogue will
tell you about itself has a file here that it came from.

## From a SQL function to the C behind it

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && grep -n "proname => .pg_backend_pid." src/include/catalog/pg_proc.dat && psql -tAc "select prosrc, prolang from pg_proc where proname = 'pg_backend_pid'" && grep -rln "pg_backend_pid(PG_FUNCTION_ARGS)" src/backend && grep -n -A3 "^pg_backend_pid(PG_FUNCTION_ARGS)" src/backend/utils/adt/pgstatfuncs.c | expand -t 4
5704:  proname => 'pg_backend_pid', provolatile => 's', proparallel => 'r',
pg_backend_pid|12
src/backend/utils/adt/pgstatfuncs.c
690:pg_backend_pid(PG_FUNCTION_ARGS)
691-{
692-    PG_RETURN_INT32(MyProcPid);
693-}
```

Three greps, and this is the navigation skill the rest of this module depends on.

Start from a function name. `pg_proc.dat` says what it is: line 5704 names it, marks it
stable and parallel-restricted. The server's own `pg_proc` row says the same from the other
side, and its `prosrc` is the link - for a built-in function `prosrc` is not SQL, it is the
name of the C symbol, and `prolang` 12 is `internal`.

So the C function has the same name as the SQL function, and every one of them is defined
with the `PG_FUNCTION_ARGS` macro. One recursive grep for `pg_backend_pid(PG_FUNCTION_ARGS)`
finds exactly one file, `src/backend/utils/adt/pgstatfuncs.c`, and the function is four
lines long: it returns `MyProcPid`, the global every backend holds its own process id in.

That is the whole method: `prosrc` from the catalogue, then grep for
`<prosrc>(PG_FUNCTION_ARGS)`. It works for all 3397 of them.

## src/bin and the programs on your path

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && ls src/bin | wc -l && ls src/bin | tr "\n" " " | fold -s -w 76 | sed "s/ *$//" && echo && ls "$(pg_config --bindir)" | wc -l
24
Makefile initdb meson.build pg_amcheck pg_archivecleanup pg_basebackup
pg_checksums pg_combinebackup pg_config pg_controldata pg_ctl pg_dump
pg_resetwal pg_rewind pg_test_fsync pg_test_timing pg_upgrade
pg_verifybackup pg_waldump pg_walsummary pgbench pgevent psql scripts
38
```

Twenty-four entries, twenty-one of them a program you have used in this course, and two
readings in the gap between 24 and 38.

The tree has fewer entries than the installed `bindir` has programs, for two reasons that
pull in opposite directions. `src/bin/scripts` is one directory that builds seven small
programs - `createdb`, `dropdb`, `createuser`, `dropuser`, `clusterdb`, `reindexdb`,
`vacuumdb` - because they are all thin wrappers over one SQL statement and share their
code. And `pgevent` is a Windows event-log stub that is never installed here at all.

Note what is *not* under `src/bin`: `postgres` itself, which is `src/backend`, and `ecpg`,
which is `src/interfaces`.

## src/pl

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && ls src/pl && ls src/pl/plpgsql/src/*.control && psql -tAc "select count(*) from pg_available_extensions where name like 'pl%'"
Makefile
meson.build
plperl
plpgsql
plpython
tcl
src/pl/plpgsql/src/plpgsql.control
6
```

Four procedural languages, and the previous lesson met all of them from the inside: the
two Perl variants, PL/pgSQL, PL/Python and PL/Tcl.

`plpgsql` is interesting here for a structural reason: it has a `.control` file, which
means PL/pgSQL is shipped as an extension like any other, even though it is installed in
every new database by default. The server offers six extensions whose name starts with
`pl`, which is the four languages plus the untrusted variants of two of them.

## src/interfaces, and the preprocessor that was not installed

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && ls src/interfaces && find src/interfaces/ecpg -name "*.c" | wc -l && test -e "$(pg_config --bindir)/ecpg" && echo "ecpg installed" || echo "ecpg not installed"
Makefile
ecpg
libpq
libpq-oauth
meson.build
96
ecpg not installed
```

Three directories: `libpq`, which every program in the last six lessons linked;
`libpq-oauth`, which is new in 18 and holds the device-flow code as a separate shared
object so the main library does not have to link an HTTP client; and `ecpg`.

`ecpg` is the embedded-SQL preprocessor from the previous lesson - the one that is not on
this node's path and has no package installed. Its source is right here, 96 C files of it,
and it always was. The absence was a packaging decision, not a missing feature, and this
is the reading that proves it.

## contrib

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && ls contrib | wc -l && ls -d contrib/*/ | wc -l && ls contrib/*/*.control | wc -l && ls contrib | tr "\n" " " | fold -s -w 76 | sed "s/ *$//" && echo
63
59
54
Makefile README amcheck auth_delay auto_explain basebackup_to_shell
basic_archive bloom bool_plperl btree_gin btree_gist citext
contrib-global.mk cube dblink dict_int dict_xsyn earthdistance file_fdw
fuzzystrmatch hstore hstore_plperl hstore_plpython intagg intarray isn
jsonb_plperl jsonb_plpython lo ltree ltree_plpython meson.build oid2name
pageinspect passwordcheck pg_buffercache pg_freespacemap pg_logicalinspect
pg_overexplain pg_prewarm pg_stat_statements pg_surgery pg_trgm
pg_visibility pg_walinspect pgcrypto pgrowlocks pgstattuple postgres_fdw
seg sepgsql spi sslinfo start-scripts tablefunc tcn test_decoding
tsm_system_rows tsm_system_time unaccent uuid-ossp vacuumlo xml2
```

Sixty-three entries, fifty-nine of them directories, and 54 `.control` files among those.
The four non-directories are `Makefile`, `README`, `meson.build` and
`contrib-global.mk`.

The gap between 59 directories and 54 control files is the interesting part, and each
missing one is a different kind of thing: `start-scripts` holds init scripts for five
operating systems and installs no extension at all; `spi` is four example trigger
functions whose point is to be read; `oid2name` and `vacuumlo` are command-line programs
that happen to live in contrib rather than `src/bin`.

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && psql -tAc "select count(*) from pg_available_extensions" && for X in pg_stat_statements pg_trgm hstore postgres_fdw amcheck sepgsql plpgsql; do printf "%-18s tree %-3s server %s\n" "$X" "$(test -d contrib/$X && echo yes || echo no)" "$(psql -tAc "select count(*) from pg_available_extensions where name = '$X'")"; done
60
pg_stat_statements tree yes server 1
pg_trgm            tree yes server 1
hstore             tree yes server 1
postgres_fdw       tree yes server 1
amcheck            tree yes server 1
sepgsql            tree yes server 0
plpgsql            tree no  server 1
```

Checked against the server, which offers 60 extensions.

Five of the six names are in both. `sepgsql` is in the tree and **not** on the server: it
needs SELinux headers at build time and Ubuntu does not build it. And `plpgsql` is the
other direction - available on the server, not in contrib, because it comes from `src/pl`.

So "available extension" and "directory in contrib" are two different lists that overlap
heavily, and the two reasons they differ are what your packager chose to build and what the
server ships outside contrib.

## src/test

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && ls src/test && echo --- && ls src/test/regress/sql | wc -l && ls src/test/regress/expected | wc -l && ls src/test/regress/expected | grep -c "_[0-9]\.out$" && ls src/test/regress/expected | grep "_[0-9]\.out$" | head -4
Makefile
README
authentication
examples
icu
isolation
kerberos
ldap
locale
mb
meson.build
modules
perl
postmaster
recovery
regress
ssl
subscription
---
233
265
31
char_1.out
char_2.out
collate.icu.utf8_1.out
collate.linux.utf8_1.out
```

Eighteen entries, and the names are a map of what can go wrong with a database server:
`regress` is the SQL suite, `isolation` is concurrent behaviour, `recovery` is crash and
replication, `subscription` is logical replication, and `authentication`, `ssl`, `ldap`
and `kerberos` are one suite each for a way of proving who you are.

Inside `regress`: 233 input files, 265 expected-output files. The extra 32 are the
interesting ones. 31 of them match `_<digit>.out`, and those are **variant expected
files**: alternative correct answers for the same test. `char_1.out` is what `char.sql`
produces under a different collation; `collate.linux.utf8_1.out` is what that test produces
on a platform whose locale behaves differently. The runner accepts any of a test's variants.

That is a design decision with consequences the third lesson of this module reads in
detail: the suite compares output textually, so every legitimate difference between
platforms has to be enumerated in advance as another expected file.

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && grep -c "^test:" src/test/regress/parallel_schedule && grep "^test:" src/test/regress/parallel_schedule | tr " " "\n" | grep -vc "^test:$" && head -4 src/test/regress/parallel_schedule && grep -c "^test:" src/test/isolation/isolation_schedule && ls src/test/isolation/specs | wc -l && ls src/test/modules | wc -l
28
231
# ----------
# src/test/regress/parallel_schedule
#
# Most test scripts can be run after running just test_setup and possibly
122
124
48
```

The schedule is what turns 233 files into a run. `parallel_schedule` has 28 `test:` lines
holding 231 test names, which means a line usually names several tests - a group that may
run concurrently because nothing in it collides with anything else in it. The 28 lines are
28 barriers.

The isolation suite is counted the same way: 122 `test:` lines over 124 spec files.
`src/test/modules` holds 48 more directories, each a small extension that exists only so a
test can call into C.

## The TAP tests

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && find . -type d -name t | wc -l && find . -path "*/t/*.pl" | wc -l && ls src/test/recovery/t | wc -l && ls src/test/recovery/t | head -4 && ls src/bin/pg_dump/t
64
262
51
001_stream_rep.pl
002_archiving.pl
003_recovery_targets.pl
004_timeline_switch.pl
001_basic.pl
002_pg_dump.pl
003_pg_dump_with_server.pl
004_pg_dump_parallel.pl
005_pg_dump_filterfile.pl
010_dump_connstr.pl
```

Sixty-four directories called `t`, holding 262 Perl scripts. TAP is the Test Anything
Protocol, and these are the tests that cannot be written in SQL because they are about
things that happen outside a session: starting a server, killing it, promoting a standby,
running `pg_dump` and reading what it wrote.

`src/test/recovery/t` has 51 of them and the numbering is the reading - `001_stream_rep`,
`002_archiving`, `003_recovery_targets`, `004_timeline_switch`. And every command-line
program has its own: `src/bin/pg_dump/t` has six, starting with `001_basic.pl` and running
up to `010_dump_connstr.pl`.

The fourth lesson of this module runs these.

## The manual

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && ls doc/src/sgml/*.sgml | wc -l && ls doc/src/sgml/ref/*.sgml | wc -l && find doc -name "*.sgml" -exec cat {} + | wc -l && grep -cE "^ *&[a-zA-Z0-9_-]+;" doc/src/sgml/postgres.sgml && grep -m3 -E "^ *&[a-zA-Z0-9_-]+;" doc/src/sgml/postgres.sgml | sed "s/^ *//"
170
219
335972
88
&legal;
&intro;
&start;
```

170 SGML files at the top of `doc/src/sgml`, one per chapter, plus 219 more under `ref` -
one per reference page, which is one per SQL statement and one per program. 336 thousand
lines in all.

`postgres.sgml` is the book: 88 entity references, each one pulling in a file, in the order
the chapters appear. `&legal;`, `&intro;`, `&start;` are the first three.

Two things follow. The manual is not generated from the code - it is written by hand,
alongside the code, in the same commit. And a reference page is a file you can grep, which
is often faster than searching the website.

## src/tools

```console runnable
$ cd /home/learner/lab/st/postgresql-18.6 && ls src/tools | wc -l && ls src/tools | tr "\n" " " | fold -s -w 76 | sed "s/ *$//" && echo && wc -l src/tools/pgindent/pgindent | sed "s/^ *//"
38
PerfectHash.pm RELEASE_CHANGES add_commit_links.pl ccsym
check_bison_recursion.pl ci codelines copyright.pl darwin_sysroot editors
find_badmacros find_meson find_static find_typedef gen_export.pl
gen_keywordlist.pl generate_editorconfig.py git-external-diff git_changelog
ifaddrs install_files make_ctags make_etags make_mkid mark_pgdllimport.pl
msvc_gendef.pl perlcheck pg_bsd_indent pgflex pginclude pgindent pgtest
rcgen testint128.c testwrap valgrind.supp version_stamp.pl win32tzlist.pl
449 src/tools/pgindent/pgindent
```

Thirty-eight entries, and this is the project's own toolbox rather than anything that ships.

`pgindent` is 449 lines of Perl and is the one to know: it reformats C to the project's
style, every committer runs it, and a patch that has not been through it gets asked about.
`copyright.pl` updates the year in every file. `git_changelog` and `add_commit_links.pl`
are release-note machinery. `check_bison_recursion.pl` and `find_badmacros` are
correctness checks over the source itself. `valgrind.supp` is the suppression file for
running the test suite under Valgrind.

## The repository

```console runnable
$ cd /home/learner/lab/st && for I in 1 2 3; do git clone -q --depth 1 --branch REL_18_6 https://github.com/postgres/postgres.git pgsrc 2> clone.err && break; rm -rf pgsrc; done; test -d pgsrc/.git && echo "the clone is here" && du -sm pgsrc/.git | cut -f1
the clone is here
33
```

Now the other half. A shallow clone of one tag, with two retries, because a network fetch
is the one step in this lesson that can fail for reasons that have nothing to do with you.

The canonical repository is `git.postgresql.org`; `github.com/postgres/postgres` is the
project's own mirror of it, and it is what this clone uses because it was the reliable one
from this node.

`--depth 1` means one commit's worth of history, and `--branch REL_18_6` means that
commit is the release this lesson has been reading. The result is 33 MB of `.git` against
a tarball of 28 MB, which tells you most of a shallow clone is the same content you already
had.

```console runnable
$ cd /home/learner/lab/st/pgsrc && git rev-parse HEAD && git describe --tags && git log -1 --format="%h  %ad  %s" --date=short && git rev-parse --abbrev-ref HEAD && git for-each-ref --format="%(refname)" && git config --get remote.origin.url
724edf9bde9d356724ad384a2e196edc3c9f80f7
REL_18_6
724edf9  2026-08-11  Stamp 18.6.
HEAD
refs/tags/REL_18_6
https://github.com/postgres/postgres.git
```

Six readings, and three of them are facts you can quote forever.

- `REL_18_6` is commit `724edf9bde9d356724ad384a2e196edc3c9f80f7`. That is what 18.6 *is*.
- `git describe --tags` answers `REL_18_6` with nothing appended, which means HEAD is
  exactly the tag and not some commits past it.
- The commit is titled `Stamp 18.6.` and dated 2026-08-11. Stamping the version number is
  the last commit before a release, every time.
- `git rev-parse --abbrev-ref HEAD` answers `HEAD`, not a branch name: cloning a tag
  leaves you detached, which is correct, because a tag is not a place to commit to.
- There is exactly one ref in the clone, `refs/tags/REL_18_6`. No branches at all.

## What a shallow clone is

```console runnable
$ cd /home/learner/lab/st/pgsrc && cat .git/shallow && git rev-list --count HEAD && git rev-list --objects HEAD | wc -l && git log --oneline -- src/backend/main/main.c | wc -l && git log HEAD~1 2>&1 | head -1
724edf9bde9d356724ad384a2e196edc3c9f80f7
1
7784
1
fatal: ambiguous argument 'HEAD~1': unknown revision or path not in the working tree.
```

`.git/shallow` holds one line, and it is the same SHA as HEAD. That file is the whole
mechanism: it lists the commits whose parents are deliberately missing, so git knows to
stop walking there instead of reporting a corrupt repository.

What follows from it:

- `git rev-list --count HEAD` is 1. One commit.
- 7784 objects are reachable from it. Compare with the 7944 entries in the tarball - close,
  but not the same count, because tar lists every path while git counts distinct objects,
  and two identical files are one blob.
- `git log` for any file answers 1. Not "this file changed once", but "there is one commit
  and this file exists in it". A shallow clone cannot tell you who last touched a line.
- `git log HEAD~1` is a `fatal`, and the message is honest: the revision is *unknown*,
  not missing.

A shallow clone is the right choice for reading the tree and the wrong one for reading the
history, and it is cheap to change your mind.

## Deepening it

```console runnable
$ cd /home/learner/lab/st/pgsrc && git fetch -q --depth 50 origin REL_18_6 && git rev-list --count HEAD && git log --format="%ad" --date=short HEAD | tail -1 && git shortlog -sn --no-merges HEAD < /dev/null | wc -l && git log --oneline -3 HEAD | cat
50
2026-08-06
14
724edf9 Stamp 18.6.
841d0cb Release notes for 18.6.
5f00385 Fix pg_strupper/lower/title/fold() functions to work with C locale
```

One fetch, and the history is 50 commits deep: the same clone, now with the end of the 18
stable branch in it. The oldest of the 50 is five days before the stamp, the 50 commits
were made by 14 different people, and the last three are the shape of a minor release -
the stamp, then the release notes, then the last bug fix that made it in.

That is the whole lesson about minor releases, read from the git log rather than told to
you: a minor release is a branch of bug fixes with a version stamp on the end. The sixth
lesson of this module reads the notes those fixes turned into.

## The tarball and the clone

```console runnable
$ cd /home/learner/lab/st && diff -rq postgresql-18.6 pgsrc 2>/dev/null | sort > d.txt; grep -c "" d.txt; grep -c "^Only in postgresql-18.6" d.txt; grep -c "^Only in pgsrc" d.txt; grep -c "^Files " d.txt; grep "^Only in postgresql-18.6: \|^Only in pgsrc: " d.txt
1
0
1
0
Only in pgsrc: .git
```

A recursive diff of the two trees, 135 MB each, and the answer is one line: the clone has a
`.git` and the tarball does not. No file differs. Nothing is in one and not the other.

This is not how most C projects work. The usual arrangement is that `configure` is
generated at release time and never committed, so a tarball holds files a clone does not.
PostgreSQL commits its generated `configure`, which means the tarball is the tree and the
tree is the tarball.

```console runnable
$ cd /home/learner/lab/st && for F in configure src/backend/parser/gram.y src/include/catalog/pg_proc.dat doc/src/sgml/release-18.sgml; do printf "%-40s %s\n" "$F" "$(git -C pgsrc rev-parse HEAD:$F) $(git -C pgsrc hash-object /home/learner/lab/st/postgresql-18.6/$F)"; done
configure                                6cef1a552e58f9cfeb65b46c2855c934cda11720 6cef1a552e58f9cfeb65b46c2855c934cda11720
src/backend/parser/gram.y                03c80eaaf22a74fa2a4a6b977e394d3bc34ffb46 03c80eaaf22a74fa2a4a6b977e394d3bc34ffb46
src/include/catalog/pg_proc.dat          fb4f7f50350adb41c152982f67732c8b048fe610 fb4f7f50350adb41c152982f67732c8b048fe610
doc/src/sgml/release-18.sgml             7a455bf9c647f85ded97089b53af6b3c05ae9d5b 7a455bf9c647f85ded97089b53af6b3c05ae9d5b
```

And here is the proof that does not depend on `diff` being right. Each line is one file,
twice: the SHA-1 git recorded for it in the tagged commit, and the SHA-1 `git hash-object`
computes from the tarball's copy of the same path. Four files, four pairs, every pair
identical.

A git blob's name is the hash of its contents, so two equal names mean two equal files.
The tarball you downloaded from the FTP site is, byte for byte, the commit the tag points
at.

## The other two engines

```console runnable
$ cd /home/learner/lab/st && apt-get source postgresql-18 2>&1 | tail -1; mysql -N -B -e "select version(), @@version_compile_os, @@version_compile_machine" | tr "\t" "|"; sqlite3 ":memory:" "select sqlite_version(), sqlite_source_id()"
E: You must put some 'deb-src' URIs in your sources.list
8.4.11-0ubuntu0.26.04.1|Linux|aarch64
3.46.1|2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1
```

Three readings on the same question - can you get the source of what is running here - and
three different answers.

`apt-get source postgresql-18` refuses, and the message says why: this image's
`sources.list` has no `deb-src` lines. Debian and Ubuntu publish the source of every
package they build, including the patches they applied on top of the upstream tarball,
but you have to ask for the source repositories to be enabled. This is the honest way to
see what your distribution changed.

MySQL answers 8.4.11 with the operating system and machine it was compiled for, as two
settings. It is open source too, developed in a repository that is published, but the
release and the repository are not the same relationship this project has: the tarball is
built from an internal tree.

SQLite answers with something neither of the others has: `sqlite_source_id()` returns the
date and the full hash of the source check-in the library was built from, as a value you
can select. The engine carries its own provenance. It is also the one of the three whose
repository you cannot clone with git - the project uses Fossil, and the "amalgamation" it
ships for building is a single generated C file of 250 thousand lines.

## The server that is running

```console runnable
$ cd /home/learner/lab/st && psql -tAc "select version()" | fold -s -w 76 | sed "s/ *$//"; pg_config --configure | tr " " "\n" | grep -c .; pg_config --configure | tr " " "\n" | grep -c -- "^.--with"; /home/learner/lab/st/postgresql-18.6/configure --help | grep -c -- "^  --with"; /home/learner/lab/st/postgresql-18.6/configure --help | grep -c -- "^  --enable"
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on
aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1)
15.2.0, 64-bit
98
23
41
10
```

Last reading, and it closes the loop between the tree and the process.

`version()` says more than the number: `aarch64-unknown-linux-gnu`, compiled by gcc 15.2.0,
64-bit. That string is assembled at build time from what `configure` found.

`pg_config --configure` replays the exact command line Ubuntu's build used: 98
space-separated words, 23 of them a `--with` option. The tarball's own
`configure --help` offers 41 `--with` options and 10 `--enable` options, so your packager
turned on about half of what is available, and the half they turned on is why your server
has OpenSSL and ICU and LDAP and PL/Perl.

This is the reading to come back to when something is missing from a server you did not
build. The answer is usually in that line.

## Clearing up

```console runnable
$ cd /home/learner && rm -rf /home/learner/lab/st && ls -d /home/learner/lab/st 2>&1 | sed "s#.*: ##" && ps -eo args | grep -c "[p]ostgres"
No such file or directory
9
```

The tree, the tarball and the clone go together - 300 MB of the node's disk - and the
course cluster's nine processes are untouched, because nothing in this lesson started a
server.

```quiz
id: q-st-diff-one-line
question: A recursive `diff -rq` between the unpacked `postgresql-18.6` tarball and a clone of the `REL_18_6` tag reported exactly one line, naming `.git` as present only in the clone. What does that establish?
options:
  - text: That the release tarball is the tagged commit's tree and nothing more, so a file read in either one is the same file
    correct: true
    explain: No file differed and nothing was in one tree and not the other. The stronger form of the same proof is to compare SHA-1s - `git rev-parse HEAD:<path>` against `git hash-object` run on the tarball's copy of that path - and they match, because a blob's name is the hash of its contents.
  - text: That `diff` skipped the generated files, which differ between a tarball and a clone in every C project
    why: It skipped nothing, and this project is the exception. PostgreSQL commits its autoconf-generated `configure`, so there is no release-time generation step to create a difference.
  - text: That the clone is shallow, so most of the tarball's files were not fetched and could not be compared
    why: A shallow clone is shallow in history, not in content. It has a complete checkout of the one commit it holds, which is why the diff found no missing file.
  - text: That the tarball was repacked from the clone by this lab rather than downloaded
    why: It was downloaded from the project's FTP site and its checksum matched the project's published one. The two arrived by completely different routes and still agree.
```
```quiz
id: q-st-prosrc-to-c
question: You want the C code behind a built-in SQL function and you know its name. What is the shortest reliable route from the name to the file?
options:
  - text: Read `prosrc` out of its `pg_proc` row, then grep the backend for that name followed by the `PG_FUNCTION_ARGS` macro
    correct: true
    explain: For a built-in function `prolang` is `internal` and `prosrc` is not SQL - it is the name of the C symbol. Every such function is defined as `name(PG_FUNCTION_ARGS)`, so one recursive grep finds exactly one file. `pg_backend_pid` resolves to four lines in `src/backend/utils/adt/pgstatfuncs.c` this way.
  - text: Grep `src/backend` for the SQL name in a string literal, since each function registers itself under its name at startup
    why: Nothing registers itself at startup. The name-to-symbol mapping is data in `pg_proc.dat`, compiled into the template database, which is why the catalogue is the place to start.
  - text: Look it up in `src/include/catalog/pg_proc_d.h`, which lists each function beside its C file
    why: That header is generated at build time and is absent from the tree, and it holds OID macros rather than file names. The `.dat` file is the source, and it does not name files either.
  - text: Search the manual's function reference, which names the implementing file for each entry
    why: The manual documents behaviour, not implementation, and names no C files. The catalogue plus one grep is both faster and exact.
```
```quiz
id: q-st-pg-proc-dat
question: The file `pg_proc.dat` in the source tree holds 3397 entries, and the running server reports 3397 rows in `pg_proc` with an OID below 10000. Why are the two numbers exactly equal?
options:
  - text: Because that file is where those rows come from - the built-in functions are source code, compiled into the template database when the cluster is created
    correct: true
    explain: Twenty-four `.dat` files hold the initial contents of the system catalogues as Perl hash literals, and `genbki.pl` turns them into the bootstrap data and the OID macros. Nothing inserts them at run time, and OIDs below 10000 are reserved for exactly this.
  - text: Because `initdb` reads the `.dat` files from the installed share directory when it creates a cluster
    why: The data is compiled in at build time, not read from a file at `initdb` time. A cluster created by this server does not need the source tree present at all.
  - text: Because both numbers are the count of rows in `pg_proc`, read once from the file and once from the server
    why: The file is not a dump of the catalogue - it is the hand-written source of it, and it holds only the built-ins. The server's `pg_proc` also holds every function anyone has created since, which is why the comparison has to bound the OID.
  - text: Coincidence - the counts drift apart between minor releases and happened to agree here
    why: They cannot drift, because one is built from the other. A minor release that adds a built-in function changes both numbers together.
```
```quiz
id: q-st-generated-absent
question: A freshly unpacked tree has `genbki.pl` and `kwlist.h` but no `pg_config.h`, no `pg_proc_d.h`, no `gram.c` and no `scan.c`. What follows?
options:
  - text: That the tree holds source and not build products, so nothing compiles until `configure` has run and the generators have produced those four files
    correct: true
    explain: The header `pg_config.h` records what `configure` found on your machine, `pg_proc_d.h` is `genbki.pl` output, and the other two are bison and flex output. `kwlist.h` is present because the keyword list is hand-maintained - only the perfect hash over it is generated.
  - text: That the tarball is incomplete and a clone of the tag would have those four files
    why: The clone has exactly the same files - the recursive diff between the two trees reports only `.git`. Neither holds build products.
  - text: That this build will use meson, which generates different headers than the makefile build
    why: Both build systems generate the same four files. Which one you use changes where they land, not whether they have to be made.
  - text: That bison and flex are not installed, so their outputs were skipped during unpacking
    why: Unpacking runs no tools at all. The outputs are absent because nobody has built yet, and whether bison and flex are installed is a question `configure` will ask next.
```
```quiz
id: q-st-shallow-file
question: In a clone made with `--depth 1`, `.git/shallow` holds one line and it is the same SHA as HEAD. What is that file doing?
options:
  - text: Listing the commits whose parents are deliberately absent, so git stops walking there instead of reporting a corrupt repository
    correct: true
    explain: It is the whole mechanism of a shallow clone. With it in place `git rev-list --count HEAD` answers 1, and `git log HEAD~1` fails with a `fatal` about an *unknown* revision - which is the honest wording, since the parent is not missing data but a commit this repository was never told about.
  - text: Recording which files were left out of the checkout to save space
    why: Nothing was left out of the checkout. A shallow clone has the complete tree of the commits it holds - it is history that is truncated, not content.
  - text: Naming the commit to fetch next if the clone is ever deepened
    why: A deepening fetch works out what it needs from the remote's refs. The file names the boundary, and `git fetch --depth 50` rewrites it after moving that boundary.
  - text: Holding the tag's SHA so `git describe` can answer without a full history
    why: The command `git describe` reads the refs, and the clone has a real `refs/tags/REL_18_6`. The shallow file would say the same thing in a clone of a branch tip, where no tag is involved at all.
```
```quiz
id: q-st-detached-tag
question: After `git clone --depth 1 --branch REL_18_6`, `git rev-parse --abbrev-ref HEAD` answers `HEAD` and `git for-each-ref` lists one ref, a tag. Why is there no branch?
options:
  - text: Because cloning a tag checks that commit out detached, and a tag is not somewhere you can commit to
    correct: true
    explain: The option `--branch` accepts either a branch or a tag. Given a tag you get the tag's commit checked out with HEAD pointing straight at it, which is why `--abbrev-ref` has no name to give. `git describe --tags` answering `REL_18_6` with nothing appended confirms HEAD is exactly the tag.
  - text: Because `--depth 1` suppresses branch creation, and a full clone of the same tag would create one
    why: The depth and the detachment are independent. A full clone of a tag is just as detached, and a shallow clone of a branch gets a branch.
  - text: Because the remote has no branch containing that tag any more
    why: The tag `REL_18_6` is on the live `REL_18_STABLE` branch. The clone asked for one ref and got one ref, which is the point of naming a tag.
  - text: Because the clone failed partway and left the repository in a detached state
    why: It succeeded, and detached HEAD is not a damaged state. It is the normal result of checking out anything that is not a branch.
```
```quiz
id: q-st-variant-expected
question: The directory `src/test/regress` holds 233 input files and 265 expected-output files, and 31 of the extras are named like `char_1.out` and `collate.linux.utf8_1.out`. What are those 31 files for?
options:
  - text: They are alternative correct answers for the same test, accepted when a platform or a locale legitimately produces different output
    correct: true
    explain: The suite compares output textually, so a difference that is correct on some systems cannot be ignored - it has to be enumerated in advance as another expected file. The runner accepts any of a test's variants, and `char_1.out` is what `char.sql` produces under a different collation.
  - text: They are the outputs of the previous run, kept so a failure can be diffed against it
    why: The run's own output goes under `results/`, and the diff is against `expected/`. Files under `expected/` are checked into the repository.
  - text: They are the second and later parts of tests too large for one file
    why: A test's input is one `.sql` file whatever its size. The numbering pairs each variant with the same base name, not with a continuation.
  - text: They are the expected outputs for the isolation suite, which shares the directory
    why: The isolation suite has its own directory, its own spec files and its own schedule. These 31 sit beside the SQL tests they are variants of.
```
```quiz
id: q-st-sepgsql-plpgsql
question: The tree's `contrib` holds a `sepgsql` directory but the server reports it as unavailable, while `plpgsql` is available and has no contrib directory at all. What do those two facts say?
options:
  - text: That the available-extension list is what your packager built and installed, which is neither more nor less than what contrib holds
    correct: true
    explain: The module `sepgsql` needs SELinux headers at build time and Ubuntu does not build it, so the tree has it and the server does not. `plpgsql` goes the other way - it ships from `src/pl` with a `.control` file of its own, like any extension, and is installed in every new database. Two lists that overlap heavily for two separate reasons.
  - text: That `sepgsql` was removed in this version and `plpgsql` was moved into contrib
    why: Both are in the 18.6 tree exactly where this lesson found them. Nothing moved.
  - text: That the server lists only extensions that are currently created in this database
    why: The view `pg_available_extensions` lists what could be created, from the control files on disk. What is actually created is `pg_extension`.
  - text: That contrib directories without a `.control` file are not extensions, which explains both
    why: It explains neither. `sepgsql` has a control file in the tree, and `plpgsql` has one outside contrib. The five directories with no control file are init scripts, example code and two standalone programs.
```
```quiz
id: q-st-sha-vs-signature
question: The tarball's published `.sha256` file verified with `sha256sum -c`. What has that proved, and what has it not?
options:
  - text: That the download arrived intact, and nothing about who produced it, because whoever could serve a modified tarball could serve a matching checksum with it
    correct: true
    explain: The checksum and the file came down the same connection from the same place, so it catches corruption and truncation and nothing more. The project also publishes a detached GPG signature for each file, and that is what answers the authorship question - but only if you already hold the packagers' keys.
  - text: That the file came from the PostgreSQL project, since only the project can compute a SHA-256 over its own release
    why: Anyone can compute a SHA-256 over anything. A digest binds a file to itself, not to an author.
  - text: Nothing at all, since `sha256sum -c` only checks that the file name in the list exists
    why: It reads the digest from the file and recomputes it over the named file's contents. A one-byte change makes it report a mismatch.
  - text: That the tarball matches the git tag, which is what the digest is computed over
    why: The digest is computed over the archive's bytes, and the archive is not the tag's tree - it is a gzipped tar of it. That the two trees agree is a separate reading, and it took a recursive diff and a blob comparison to establish.
```

## What to remember

- The source tarball and the tagged commit are the **same tree**. A recursive diff of
  `postgresql-18.6` against a clone of `REL_18_6` reports one difference: `.git`.
- The proof that does not rely on `diff`: `git rev-parse HEAD:<path>` and
  `git hash-object <tarball copy of path>` give the same SHA-1, because a blob's name is
  the hash of its contents.
- `src/test` is the largest directory in the tree - 1640 files, more than `src/backend`'s
  1287.
- The system catalogues' initial contents are **source**: 24 `.dat` files, of which
  `pg_proc.dat` holds 3397 function entries, which is exactly the number of `pg_proc` rows
  with an OID below 10000.
- `kwlist.h` holds 494 `PG_KEYWORD` lines and `pg_get_keywords()` returns 494 rows.
- Generated files are **not** in the tree: `pg_config.h`, `pg_proc_d.h`, `gram.c` and
  `scan.c` are all absent, while `genbki.pl` and `kwlist.h` are present. A fresh tree does
  not compile until `configure` has run.
- From a SQL function to its C: read `prosrc` from `pg_proc`, then grep the backend for
  `<prosrc>(PG_FUNCTION_ARGS)`.
- Two build systems are checked in and both must work: `configure.ac` with its generated
  21038-line `configure`, and `meson.build`.
- `--depth 1` writes the commit's SHA into `.git/shallow`; `git log HEAD~1` is then a
  `fatal` about an *unknown* revision, and `git fetch --depth 50` takes it back.
- Cloning a tag detaches HEAD and gives you exactly one ref.
- The published `.sha256` proves the download arrived intact, not who built it. The
  detached GPG signature is the one that answers that.
- `pg_config --configure` replays your packager's build command, which is where to look
  when a feature is missing from a server you did not build.

## Practical tasks

```task
id: p-st-the-archive-and-the-tree
title: "The archive and the tree"
folder: /home/learner/lab/st-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-t1
  cd /home/learner/lab/st-t1
  rm -rf postgresql-18.6
  rm -f archive.txt top.txt srcmap.txt generated.txt list.txt
  if [ ! -s postgresql-18.6.tar.gz ]; then curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz; fi
  if [ ! -s postgresql-18.6.tar.gz.sha256 ]; then curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz.sha256; fi
goal: |
  Fetch the source release, check it against the checksum the project published, unpack it,
  and read the tree well enough to say what is in it and what is not.
  
  Write four files in this folder.
  
  In `archive.txt`: the archive's size in bytes, the published checksum line, what
  `sha256sum -c` answers, how many entries the archive holds, the single directory they all
  sit under, and the first four entries.
  
  In `top.txt`: the top-level listing; the line counts of the three short files and whether
  an `INSTALL` file is among them; then the line counts of the four build-system files, the
  line that says which autoconf generated `configure`, and how many macro files `config`
  holds.
  
  In `srcmap.txt`: every directory under `src` with its file count, biggest first; then the
  eight directories under `src/backend` with the most `.c` files; then, for each of nine
  file extensions, how many files have it and how many lines they hold between them.
  
  In `generated.txt`: six paths with whether each is present or absent; then how many `.dat`
  files `src/include/catalog` holds, how many lines and how many entries `pg_proc.dat` has,
  and how many rows the running server has in `pg_proc` below OID 10000.
hints:
  - 'The published checksum file is in the format `sha256sum` writes, so `sha256sum -c` can read it with no editing at all.'
  - 'Every path in the archive begins with the same directory, so stripping everything after the first slash and sorting unique is the whole proof.'
  - 'A per-directory count is a loop over `src/*/` with `find` inside it, and `sort -rn` puts the biggest first.'
  - 'The built-in functions have OIDs below 10000, which is what makes them comparable with a count of entries in a file.'
solution: |
  cd /home/learner/lab/st-t1
  W=/home/learner/lab/st-t1
  tar -tzf postgresql-18.6.tar.gz > list.txt
  echo "=== the archive" > archive.txt
  echo "bytes $(wc -c < postgresql-18.6.tar.gz)" >> archive.txt
  cat postgresql-18.6.tar.gz.sha256 >> archive.txt
  sha256sum -c postgresql-18.6.tar.gz.sha256 >> archive.txt
  echo "entries $(grep -c '' list.txt)" >> archive.txt
  echo "one top level directory $(sed 's#/.*##' list.txt | sort -u)" >> archive.txt
  echo "--- the first four entries" >> archive.txt
  head -4 list.txt >> archive.txt
  tar -xzf postgresql-18.6.tar.gz
  cd postgresql-18.6
  echo "=== the top level" > $W/top.txt
  ls >> $W/top.txt
  echo "--- the three short files" >> $W/top.txt
  wc -l COPYRIGHT HISTORY README.md | sed 's/^ *//' >> $W/top.txt
  test -e INSTALL && echo "INSTALL present" >> $W/top.txt || echo "INSTALL absent" >> $W/top.txt
  echo "--- two build systems" >> $W/top.txt
  wc -l configure configure.ac meson.build meson_options.txt | sed 's/^ *//' >> $W/top.txt
  grep -m1 "Generated by GNU Autoconf" configure >> $W/top.txt
  echo "autoconf macro files $(ls config | wc -l)" >> $W/top.txt
  echo "=== what is under src" > $W/srcmap.txt
  for D in src/*/; do printf "%6s %s\n" "$(find $D -type f | wc -l)" "$D"; done | sort -rn >> $W/srcmap.txt
  echo "--- the eight biggest under src/backend" >> $W/srcmap.txt
  for D in src/backend/*/; do printf "%5s %s\n" "$(find $D -name '*.c' | wc -l)" "$D"; done | sort -rn | head -8 >> $W/srcmap.txt
  echo "--- by language" >> $W/srcmap.txt
  for E in c h y l pl pm sql sgml po; do printf "%6s files %8s lines  *.%s\n" "$(find . -name "*.$E" | wc -l)" "$(find . -name "*.$E" -exec cat {} + | wc -l)" "$E"; done >> $W/srcmap.txt
  echo "=== source or build product" > $W/generated.txt
  for F in src/include/pg_config.h src/include/catalog/pg_proc_d.h src/backend/parser/gram.c src/backend/parser/scan.c src/include/parser/kwlist.h src/backend/catalog/genbki.pl; do printf "%-42s %s\n" "$F" "$(test -e $F && echo present || echo absent)"; done >> $W/generated.txt
  echo "--- the catalogue is source" >> $W/generated.txt
  echo "dat files $(ls src/include/catalog/*.dat | wc -l)" >> $W/generated.txt
  echo "pg_proc.dat lines $(grep -c '' src/include/catalog/pg_proc.dat)" >> $W/generated.txt
  echo "pg_proc.dat entries $(grep -c '^{ oid' src/include/catalog/pg_proc.dat)" >> $W/generated.txt
  echo "server pg_proc rows below oid 10000 $(psql -tAc 'select count(*) from pg_proc where oid < 10000')" >> $W/generated.txt
  cd $W
checks:
  - name: "the archive and its checksum"
    run: cd /home/learner/lab/st-t1 && test -s archive.txt && cat archive.txt
    expect: |
      === the archive
      bytes 29598283
      983ee554ec53dbeb9b70797bef9fcf4e67e117e7e48ca1463cc80b3ff8e8ff3f  postgresql-18.6.tar.gz
      postgresql-18.6.tar.gz: OK
      entries 7944
      one top level directory postgresql-18.6
      --- the first four entries
      postgresql-18.6/
      postgresql-18.6/.abi-compliance-history
      postgresql-18.6/.cirrus.star
      postgresql-18.6/.cirrus.tasks.yml
  - name: "the top level and the two build systems"
    run: cd /home/learner/lab/st-t1 && test -s top.txt && cat top.txt
    expect: |
      === the top level
      COPYRIGHT
      GNUmakefile.in
      HISTORY
      Makefile
      README.md
      aclocal.m4
      config
      configure
      configure.ac
      contrib
      doc
      meson.build
      meson_options.txt
      src
      --- the three short files
      23 COPYRIGHT
      5 HISTORY
      21 README.md
      49 total
      INSTALL absent
      --- two build systems
      21038 configure
      2562 configure.ac
      4047 meson.build
      220 meson_options.txt
      27867 total
      # Generated by GNU Autoconf 2.69 for PostgreSQL 18.6.
      autoconf macro files 19
  - name: "the map of src"
    run: cd /home/learner/lab/st-t1 && test -s srcmap.txt && cat srcmap.txt
    expect: |
      === what is under src
        1640 src/test/
        1287 src/backend/
         854 src/include/
         707 src/bin/
         521 src/interfaces/
         291 src/pl/
         117 src/tools/
          76 src/common/
          70 src/port/
          29 src/timezone/
          21 src/fe_utils/
          11 src/makefiles/
          10 src/tutorial/
           8 src/template/
      --- the eight biggest under src/backend
        227 src/backend/utils/
        154 src/backend/access/
         65 src/backend/executor/
         58 src/backend/storage/
         52 src/backend/commands/
         51 src/backend/snowball/
         51 src/backend/optimizer/
         33 src/backend/catalog/
      --- by language
        1489 files  1526578 lines  *.c
         974 files   198009 lines  *.h
          10 files    27013 lines  *.y
          13 files     9171 lines  *.l
         323 files    76444 lines  *.pl
          17 files    10377 lines  *.pm
         806 files   181683 lines  *.sql
         389 files   335972 lines  *.sgml
         466 files   951426 lines  *.po
  - name: "source or build product"
    run: cd /home/learner/lab/st-t1 && test -s generated.txt && cat generated.txt
    expect: |
      === source or build product
      src/include/pg_config.h                    absent
      src/include/catalog/pg_proc_d.h            absent
      src/backend/parser/gram.c                  absent
      src/backend/parser/scan.c                  absent
      src/include/parser/kwlist.h                present
      src/backend/catalog/genbki.pl              present
      --- the catalogue is source
      dat files 24
      pg_proc.dat lines 12550
      pg_proc.dat entries 3397
      server pg_proc rows below oid 10000 3397
```

```task
id: p-st-finding-things-in-the-tree
title: "Finding things in the tree"
folder: /home/learner/lab/st-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-t2
  cd /home/learner/lab/st-t2
  rm -f grammar.txt functions.txt programs.txt contrib.txt
  if [ ! -d postgresql-18.6 ]; then curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz && tar -xzf postgresql-18.6.tar.gz && rm -f postgresql-18.6.tar.gz; fi
goal: |
  The tree is already unpacked in this folder. Find four things in it, and check each one
  against the server that is running.
  
  Write four files in this folder.
  
  In `grammar.txt`: the line counts of the grammar and the lexer, the number of keywords in
  `kwlist.h`, the number of rows `pg_get_keywords()` returns, and whether the two agree.
  
  In `functions.txt`: for each of `pg_backend_pid`, `pg_postmaster_start_time`, `pg_typeof`
  and `pg_get_keywords`, the function's name, its `prosrc` as the server reports it, and the
  one file under `src/backend` that defines it; then the whole of the first of those four
  functions.
  
  In `programs.txt`: how many entries `src/bin` holds and how many programs are installed in
  the server's `bindir`, then that listing; then the procedural languages; then the client
  interfaces, how many C files `ecpg` is, and whether `ecpg` is installed.
  
  In `contrib.txt`: how many entries `contrib` holds, how many of them are directories, how
  many control files those directories hold, how many extensions the server says are
  available, and then six names with whether each is in the tree and whether the server has
  it.
hints:
  - 'For a built-in function `prosrc` is the name of the C symbol rather than any SQL, which is what makes the grep that follows it exact.'
  - 'Every such C function is defined as its own name followed by `(PG_FUNCTION_ARGS)` at the start of a line, so one recursive grep finds the file.'
  - 'A function with two overloads has two `pg_proc` rows and would print two values, so pick names that have one each.'
  - 'An extension is announced by a `.control` file, which is why counting those is not the same as counting directories.'
solution: |
  cd /home/learner/lab/st-t2
  W=/home/learner/lab/st-t2
  BIN=$(pg_config --bindir)
  cd postgresql-18.6
  echo "=== the grammar and the keywords" > $W/grammar.txt
  wc -l src/backend/parser/gram.y src/backend/parser/scan.l | sed 's/^ *//' >> $W/grammar.txt
  K=$(grep -c '^PG_KEYWORD' src/include/parser/kwlist.h)
  S=$(psql -tAc 'select count(*) from pg_get_keywords()')
  echo "kwlist.h keywords $K" >> $W/grammar.txt
  echo "server keywords $S" >> $W/grammar.txt
  test "$K" = "$S" && echo "the same list" >> $W/grammar.txt || echo "two different lists" >> $W/grammar.txt
  echo "=== from a SQL function to its C" > $W/functions.txt
  for N in pg_backend_pid pg_postmaster_start_time pg_typeof pg_get_keywords; do printf "%-26s %-26s %s\n" "$N" "$(psql -tAc "select prosrc from pg_proc where proname = '$N'")" "$(grep -rl "$N(PG_FUNCTION_ARGS)" src/backend)"; done >> $W/functions.txt
  echo "--- and one of them whole" >> $W/functions.txt
  grep -n -A3 '^pg_backend_pid(PG_FUNCTION_ARGS)' src/backend/utils/adt/pgstatfuncs.c | expand -t 4 >> $W/functions.txt
  echo "=== the programs and the libraries" > $W/programs.txt
  echo "src/bin entries $(ls src/bin | wc -l)" >> $W/programs.txt
  echo "programs in the bindir $(ls "$BIN" | wc -l)" >> $W/programs.txt
  ls src/bin >> $W/programs.txt
  echo "--- the procedural languages" >> $W/programs.txt
  ls src/pl >> $W/programs.txt
  echo "--- the client interfaces" >> $W/programs.txt
  ls src/interfaces >> $W/programs.txt
  echo "ecpg C files $(find src/interfaces/ecpg -name '*.c' | wc -l)" >> $W/programs.txt
  test -e "$BIN/ecpg" && echo "ecpg installed" >> $W/programs.txt || echo "ecpg not installed" >> $W/programs.txt
  echo "=== contrib against the server" > $W/contrib.txt
  echo "contrib entries $(ls contrib | wc -l)" >> $W/contrib.txt
  echo "contrib directories $(ls -d contrib/*/ | wc -l)" >> $W/contrib.txt
  echo "control files $(ls contrib/*/*.control | wc -l)" >> $W/contrib.txt
  echo "server available extensions $(psql -tAc 'select count(*) from pg_available_extensions')" >> $W/contrib.txt
  for X in pg_stat_statements pg_trgm postgres_fdw amcheck sepgsql plpgsql; do printf "%-18s tree %-3s server %s\n" "$X" "$(test -d contrib/$X && echo yes || echo no)" "$(psql -tAc "select count(*) from pg_available_extensions where name = '$X'")"; done >> $W/contrib.txt
  cd $W
checks:
  - name: "the grammar and the keywords"
    run: cd /home/learner/lab/st-t2 && test -s grammar.txt && cat grammar.txt
    expect: |
      === the grammar and the keywords
      19728 src/backend/parser/gram.y
      1487 src/backend/parser/scan.l
      21215 total
      kwlist.h keywords 494
      server keywords 494
      the same list
  - name: "from a function to its C"
    run: cd /home/learner/lab/st-t2 && test -s functions.txt && cat functions.txt
    expect: |
      === from a SQL function to its C
      pg_backend_pid             pg_backend_pid             src/backend/utils/adt/pgstatfuncs.c
      pg_postmaster_start_time   pg_postmaster_start_time   src/backend/utils/adt/timestamp.c
      pg_typeof                  pg_typeof                  src/backend/utils/adt/misc.c
      pg_get_keywords            pg_get_keywords            src/backend/utils/adt/misc.c
      --- and one of them whole
      690:pg_backend_pid(PG_FUNCTION_ARGS)
      691-{
      692-    PG_RETURN_INT32(MyProcPid);
      693-}
  - name: "the programs and the interfaces"
    run: cd /home/learner/lab/st-t2 && test -s programs.txt && cat programs.txt
    expect: |
      === the programs and the libraries
      src/bin entries 24
      programs in the bindir 38
      Makefile
      initdb
      meson.build
      pg_amcheck
      pg_archivecleanup
      pg_basebackup
      pg_checksums
      pg_combinebackup
      pg_config
      pg_controldata
      pg_ctl
      pg_dump
      pg_resetwal
      pg_rewind
      pg_test_fsync
      pg_test_timing
      pg_upgrade
      pg_verifybackup
      pg_waldump
      pg_walsummary
      pgbench
      pgevent
      psql
      scripts
      --- the procedural languages
      Makefile
      meson.build
      plperl
      plpgsql
      plpython
      tcl
      --- the client interfaces
      Makefile
      ecpg
      libpq
      libpq-oauth
      meson.build
      ecpg C files 96
      ecpg not installed
  - name: "contrib against the server"
    run: cd /home/learner/lab/st-t2 && test -s contrib.txt && cat contrib.txt
    expect: |
      === contrib against the server
      contrib entries 63
      contrib directories 59
      control files 54
      server available extensions 60
      pg_stat_statements tree yes server 1
      pg_trgm            tree yes server 1
      postgres_fdw       tree yes server 1
      amcheck            tree yes server 1
      sepgsql            tree yes server 0
      plpgsql            tree no  server 1
```

```task
id: p-st-the-repository-and-the-tag
title: "The repository, and what a tag is"
folder: /home/learner/lab/st-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-t3
  cd /home/learner/lab/st-t3
  rm -rf pgsrc
  rm -f clone.txt shallow.txt same.txt others.txt d.txt clone.err
  if [ ! -d postgresql-18.6 ]; then curl -sS -O https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz && tar -xzf postgresql-18.6.tar.gz && rm -f postgresql-18.6.tar.gz; fi
goal: |
  The unpacked tarball is already in this folder. Clone the same release from the
  repository, read what git adds, and then prove the two are the same tree.
  
  Write four files in this folder.
  
  In `clone.txt`: whether the clone is there, the commit HEAD points at, what
  `git describe --tags` answers, the commit's short hash and date and subject, what
  `git rev-parse --abbrev-ref HEAD` answers, every ref the clone holds, and the remote it
  came from.
  
  In `shallow.txt`: what `.git/shallow` holds, how many commits and how many objects the
  clone has, how many commits touch `src/backend/main/main.c`, and the first line of what
  `git log HEAD~1` says; then, after deepening the clone to fifty commits, the commit count,
  the date of the oldest, how many people wrote them, and the newest three.
  
  In `same.txt`: how many differences a recursive diff between the unpacked tarball and the
  clone reports, and all of them; then, for four paths, whether the SHA-1 git recorded in the
  tagged commit matches the one `git hash-object` computes from the tarball's copy.
  
  In `others.txt`: what `apt-get source` answers for this server's own package, the other
  server engine's version with the operating system and machine it was built for, and the
  file based engine's version; then how many words this server's `configure` line held, how
  many of them were a `--with` option, and how many `--with` and `--enable` options the
  tarball's `configure --help` offers.
hints:
  - 'A network fetch is the one step here that can fail for reasons that are nothing to do with you, so wrap the clone in a short retry loop.'
  - 'Cloning a tag rather than a branch leaves HEAD detached, which is what makes `--abbrev-ref` interesting to ask.'
  - 'A blob is named by the hash of its contents, so `git rev-parse HEAD:<path>` and `git hash-object <file>` are comparable strings.'
  - 'Deepening is another fetch with a larger `--depth`, against the same ref the clone asked for.'
solution: |
  cd /home/learner/lab/st-t3
  W=/home/learner/lab/st-t3
  for I in 1 2 3; do git clone -q --depth 1 --branch REL_18_6 https://github.com/postgres/postgres.git pgsrc 2> clone.err && break; rm -rf pgsrc; done
  echo "=== the tag and the commit" > clone.txt
  echo "the clone is here $(test -d pgsrc/.git && echo yes || echo no)" >> clone.txt
  echo "HEAD $(git -C pgsrc rev-parse HEAD)" >> clone.txt
  echo "describe $(git -C pgsrc describe --tags)" >> clone.txt
  git -C pgsrc log -1 --format='%h  %ad  %s' --date=short >> clone.txt
  echo "abbrev-ref HEAD $(git -C pgsrc rev-parse --abbrev-ref HEAD)" >> clone.txt
  git -C pgsrc for-each-ref --format='%(refname)' >> clone.txt
  git -C pgsrc config --get remote.origin.url >> clone.txt
  echo "=== what shallow means" > shallow.txt
  echo "shallow boundary $(cat pgsrc/.git/shallow)" >> shallow.txt
  echo "commits $(git -C pgsrc rev-list --count HEAD)" >> shallow.txt
  echo "objects $(git -C pgsrc rev-list --objects HEAD | wc -l)" >> shallow.txt
  echo "commits touching main.c $(git -C pgsrc log --oneline -- src/backend/main/main.c | wc -l)" >> shallow.txt
  git -C pgsrc log HEAD~1 2>&1 | head -1 >> shallow.txt
  echo "--- deepened to fifty" >> shallow.txt
  git -C pgsrc fetch -q --depth 50 origin REL_18_6
  echo "commits $(git -C pgsrc rev-list --count HEAD)" >> shallow.txt
  echo "oldest $(git -C pgsrc log --format='%ad' --date=short HEAD | tail -1)" >> shallow.txt
  echo "authors $(git -C pgsrc shortlog -sn --no-merges HEAD < /dev/null | wc -l)" >> shallow.txt
  git -C pgsrc log --oneline -3 HEAD | cat >> shallow.txt
  echo "=== the tarball and the clone" > same.txt
  diff -rq postgresql-18.6 pgsrc 2>/dev/null | sort > d.txt
  echo "differences $(grep -c '' d.txt)" >> same.txt
  cat d.txt >> same.txt
  echo "--- the same blobs" >> same.txt
  for F in configure src/backend/parser/gram.y src/include/catalog/pg_proc.dat doc/src/sgml/release-18.sgml; do printf "%-40s %s\n" "$F" "$(test "$(git -C pgsrc rev-parse HEAD:$F)" = "$(git -C pgsrc hash-object $W/postgresql-18.6/$F)" && echo identical || echo different)"; done >> same.txt
  echo "=== where the other engines keep theirs" > others.txt
  apt-get source postgresql-18 2>&1 | tail -1 >> others.txt
  mysql -N -B -e 'select version(), @@version_compile_os, @@version_compile_machine' | tr '\t' '|' >> others.txt
  sqlite3 ':memory:' 'select sqlite_version()' >> others.txt
  echo "--- and what this server was built with" >> others.txt
  echo "configure words $(pg_config --configure | tr ' ' '\n' | grep -c .)" >> others.txt
  echo "with options used $(pg_config --configure | tr ' ' '\n' | grep -c -- '^.--with')" >> others.txt
  echo "with options offered $(postgresql-18.6/configure --help | grep -c -- '^  --with')" >> others.txt
  echo "enable options offered $(postgresql-18.6/configure --help | grep -c -- '^  --enable')" >> others.txt
checks:
  - name: "the tag and the commit"
    run: cd /home/learner/lab/st-t3 && test -s clone.txt && cat clone.txt
    expect: |
      === the tag and the commit
      the clone is here yes
      HEAD 724edf9bde9d356724ad384a2e196edc3c9f80f7
      describe REL_18_6
      724edf9  2026-08-11  Stamp 18.6.
      abbrev-ref HEAD HEAD
      refs/tags/REL_18_6
      https://github.com/postgres/postgres.git
  - name: "what shallow means"
    run: cd /home/learner/lab/st-t3 && test -s shallow.txt && cat shallow.txt
    expect: |
      === what shallow means
      shallow boundary 724edf9bde9d356724ad384a2e196edc3c9f80f7
      commits 1
      objects 7784
      commits touching main.c 1
      fatal: ambiguous argument 'HEAD~1': unknown revision or path not in the working tree.
      --- deepened to fifty
      commits 50
      oldest 2026-08-06
      authors 14
      724edf9 Stamp 18.6.
      841d0cb Release notes for 18.6.
      5f00385 Fix pg_strupper/lower/title/fold() functions to work with C locale
  - name: "the tarball and the clone"
    run: cd /home/learner/lab/st-t3 && test -s same.txt && cat same.txt
    expect: |
      === the tarball and the clone
      differences 1
      Only in pgsrc: .git
      --- the same blobs
      configure                                identical
      src/backend/parser/gram.y                identical
      src/include/catalog/pg_proc.dat          identical
      doc/src/sgml/release-18.sgml             identical
  - name: "the other engines, and this build"
    run: cd /home/learner/lab/st-t3 && test -s others.txt && cat others.txt
    expect: |
      === where the other engines keep theirs
      E: You must put some 'deb-src' URIs in your sources.list
      8.4.11-0ubuntu0.26.04.1|Linux|aarch64
      3.46.1
      --- and what this server was built with
      configure words 98
      with options used 23
      with options offered 41
      enable options offered 10
```
