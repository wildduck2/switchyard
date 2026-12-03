---
id: building-from-source
title: "Building from source"
summary: "Download the Postgres source, configure it with the flags you choose, compile it, install it into a directory you own, and run a cluster out of it beside the packaged one."
minutes: 55
objectives:
  - "Install the build dependencies and say what each one is for."
  - "Verify a source tarball and read the shape of the tree inside it."
  - "Configure a build into a private prefix and read what configure decided."
  - "Compile, install, and run a cluster from your own build on its own port."
  - "Say what a flag you left out costs you at run time."
---

The last lesson ended with a machine where somebody else had made every decision. The packages chose the paths, the maintainer script chose to create a cluster, and fifty one configure flags chose which libraries the server was built against. This lesson makes those decisions yourself, and the reason to do it once is not that you will ship a hand built server. It is that every one of those fifty one flags is a sentence you can now read, and that the difference between a flag being there and not being there is visible from inside the running server.

The build is also the only way to get a Postgres that does not exist yet. A patch you want to try, a version your distribution does not carry, an extension that needs headers from a specific minor release: all of them start here. Nothing in this lesson touches the packaged server. It stays running on port 5432 the whole time, and at the end we have two servers from the same upstream release, one on each port, giving different answers to the same question.

## What you need

Four programs and a handful of libraries. The compiler first.

```console runnable
$ gcc --version | head -1
gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0
```

```console runnable
$ make --version | head -1
GNU Make 4.4.1
```

Make is the build driver for the autoconf path, and it is a real dependency rather than a formality: the makefiles use GNU extensions, so a BSD make will not do.

```console runnable
$ bison --version | head -1
bison (GNU Bison) 3.8.2
```

```console runnable
$ flex --version
flex 2.6.4
```

Bison and Flex are the parser generator and the lexer generator. Postgres ships the grammar for SQL as a Bison file of about twenty thousand lines, and the tarball does not ship the generated C, so these two are not optional for a build from a release tarball. The versions matter in one direction only: too old fails, newer is fine.

```console runnable
$ perl --version | sed -n 2p
This is perl 5, version 40, subversion 1 (v5.40.1) built for aarch64-linux-gnu-thread-multi
```

Perl is used by the build itself, not only by PL/Perl. The catalog headers are turned into the bootstrap data by Perl scripts, and so are several generated files in the backend, so a machine without Perl cannot build Postgres at all.

Then the libraries. Each one is a dev package, which means the shared library plus the header files, because a build needs to compile against the library and not merely load it.

```console runnable
$ for p in libreadline-dev zlib1g-dev libicu-dev libssl-dev libxml2-dev; do printf '%-16s %s\n' "$p" "$(dpkg-query -f '${db:Status-Status}' -W "$p" 2>/dev/null || echo unknown)"; done
libreadline-dev  installed
zlib1g-dev       installed
libicu-dev       installed
libssl-dev       installed
libxml2-dev      installed
```

Five that are already here. Readline is what gives `psql` its line editing and its history, zlib is what `pg_dump` compresses with, ICU is the collation provider the course has been using for every ordering question, OpenSSL is TLS and also the source of several hash and random functions, and libxml2 is the XML type and the XPath functions.

And five that are not.

```console runnable
$ for p in liblz4-dev libzstd-dev libperl-dev python3-dev tcl-dev llvm-dev; do printf '%-14s %s\n' "$p" "$(dpkg-query -f '${db:Status-Status}' -W "$p" 2>/dev/null || echo unknown)"; done
liblz4-dev     unknown
libzstd-dev    unknown
libperl-dev    not-installed
python3-dev    not-installed
tcl-dev        unknown
llvm-dev       unknown
```

The word `unknown` means dpkg has never heard the name at all, and `not-installed` means it knows the name because something else mentioned it as a dependency. Either way the file is not on the machine. The build below will deliberately ask for one of these and fail, because the failure is worth seeing once and reading properly.

## Getting the source

The project publishes every release as a tarball with a checksum beside it. Both are one `curl` away, and the `-O` option means keep the server's filename, while `-sS` means be quiet but still print errors.

```console runnable
$ curl -sSO https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz
```

```console runnable
$ curl -sSO https://ftp.postgresql.org/pub/source/v18.6/postgresql-18.6.tar.gz.sha256
```

Nothing printed is what success looks like for both. The checksum file is one line.

```console runnable
$ cat postgresql-18.6.tar.gz.sha256
983ee554ec53dbeb9b70797bef9fcf4e67e117e7e48ca1463cc80b3ff8e8ff3f  postgresql-18.6.tar.gz
```

```console runnable
$ du -h postgresql-18.6.tar.gz
29M	postgresql-18.6.tar.gz
```

Twenty nine megabytes of source, and the checksum is in the format `sha256sum` reads, which is why the check is one command with no arguments to get wrong.

```console runnable
$ sha256sum -c postgresql-18.6.tar.gz.sha256
postgresql-18.6.tar.gz: OK
```

`OK` is the whole answer. A tarball that fails this check is not a tarball with a problem in it, it is a file you should delete, and the reason the project publishes the checksum separately is that a mirror can be wrong by accident as easily as on purpose.

```console runnable
$ tar xf postgresql-18.6.tar.gz
```

```console runnable
$ ls postgresql-18.6 | paste -sd' ' - | fold -s -w 92
COPYRIGHT GNUmakefile.in HISTORY Makefile README.md aclocal.m4 config configure 
configure.ac contrib doc meson.build meson_options.txt src
```

Fourteen entries, and six of them are the build system: `configure` is the generated autoconf script, `configure.ac` is its source, `aclocal.m4` holds the macros it uses, `config` is a directory of more of them, and `meson.build` with `meson_options.txt` is the second build system, which Postgres has supported since version 16 and which the last section of this lesson sets up. `GNUmakefile.in` becomes the top level makefile once configure has run, which is why it is not simply `GNUmakefile` yet.

```console runnable
$ du -sh postgresql-18.6
155M	postgresql-18.6
```

```console runnable
$ ls postgresql-18.6/src | paste -sd' ' - | fold -s -w 92
DEVELOPERS Makefile Makefile.global.in Makefile.shlib backend bin common fe_utils include 
interfaces makefiles meson.build nls-global.mk pl port template test timezone tools tutorial
```

The source directory is where everything is. `backend` is the server, `bin` is every client program, `interfaces` is libpq and ECPG, `pl` is the four procedural languages, `include` is the headers, `test` is the regression suites, `timezone` is the time zone database and the compiler for it, `port` is the per platform code, and `template` holds one file per operating system telling configure what that system needs.

```console runnable
$ ls postgresql-18.6/src/backend | paste -sd' ' - | fold -s -w 92
Makefile access archive backup bootstrap catalog commands common.mk executor foreign jit 
lib libpq main meson.build nls.mk nodes optimizer parser partitioning po port postmaster 
regex replication rewrite snowball statistics storage tcop tsearch utils
```

This is the server, one directory per subsystem, and the names are worth knowing because every error message and every function name in this course has come out of one of them. `access` is the index and heap access methods, `catalog` is the system catalogs, `commands` is one file per SQL statement, `executor` is the node types a plan is made of, `optimizer` is the planner, `parser` is the grammar and the analysis that follows it, `storage` is buffers and locks and files, `replication` is the WAL sender and the logical decoding machinery, `tcop` is the main loop that reads a query off the wire, and `utils` is almost everything else including every data type.

```console runnable
$ find postgresql-18.6/src -name '*.c' | wc -l
1327
```

```console runnable
$ find postgresql-18.6/src -name '*.h' | wc -l
948
```

One thousand three hundred and twenty seven files of C to compile, and nine hundred and forty eight headers. The header count being nearly as large as the source count is normal for this codebase, because the catalogs and the node types are defined in headers that are read by both the backend and the build scripts.

```console runnable
$ ls postgresql-18.6/contrib | wc -l
63
```

Sixty three directories in `contrib`, which is the set of extensions the project ships but does not build into the server. On the packaged machine those arrived inside the server package. Here they are a separate `make` away, and the lesson gets to that once there is a server to install them into.

```console runnable
$ wc -l < postgresql-18.6/configure
21038
```

```console runnable
$ wc -l < postgresql-18.6/configure.ac
2562
```

```console runnable
$ wc -l < postgresql-18.6/meson.build
4047
```

The generated `configure` script is twenty one thousand lines, which nobody reads, and the `configure.ac` it was generated from is two and a half thousand, which you can. The meson build file is four thousand lines doing the same job.

## What configure does

Configure answers one question several hundred times: does this machine have the thing the server wants, and if so, how is it spelled here. Its own help is the catalogue of what you can ask for.

```console runnable
$ cd postgresql-18.6
```

```console runnable
$ ./configure --help | grep -c .
169
```

A hundred and sixty nine lines of help, in three groups: `--enable` and `--disable` flags for features that need no library, `--with` and `--without` flags for the optional libraries, and the standard autoconf directory flags at the top.

```console runnable
$ ./configure --help | grep -E -- '--(prefix|with-icu|with-lz4|with-llvm|enable-debug)' | cut -c1-92
  --prefix=PREFIX         install architecture-independent files in PREFIX
an installation prefix other than `/usr/local/pgsql' using `--prefix',
for instance `--prefix=$HOME'.
  --enable-debug          build with debugging symbols (-g)
  --with-llvm             build with LLVM based JIT support
  --with-lz4              build with LZ4 support
```

Those are the five that matter in this lesson. `--prefix` is where the finished thing gets installed and defaults to `/usr/local/pgsql`, which is the one default worth overriding every time. `--enable-debug` keeps the symbols, which costs disk and nothing else. `--with-llvm` and `--with-lz4` are two of the optional libraries, and the help text is one line each because the question really is that simple.

Now the failure. We ask for LZ4, which is one of the packages that is not installed.

```console runnable
$ ./configure --prefix=/home/learner/pg18 --with-lz4 > ../conf-fail.log 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep -c '^checking' ../conf-fail.log
79
```

```console runnable
$ grep -A3 'checking for liblz4' ../conf-fail.log
checking for liblz4... no
configure: error: Package requirements (liblz4) were not met:

Package 'liblz4' not found
```

Seventy nine checks in, and then a sentence that says exactly what is wrong. Postgres looks for LZ4 through `pkg-config`, so the message is pkg-config's: the package named `liblz4` is not there. The fix is `sudo apt-get install liblz4-dev` and a second run. We are not going to install it, because a build with a library missing is the most instructive build available: at the end of this lesson the server will refuse to compress a column in a way the packaged server accepts, and the refusal will point straight back here.

So, the real configuration. A prefix under the learner's home directory, three libraries asked for by name, and debugging symbols.

```console runnable
$ ./configure --prefix=/home/learner/pg18 --with-icu --with-openssl --with-libxml --enable-debug > ../conf.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c '^checking' ../conf.log
337
```

Three hundred and thirty seven checks and an exit code of zero. The tail of the output is the part to read.

```console runnable
$ tail -14 ../conf.log
configure: using compiler=gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0
configure: using CFLAGS=-Wall -Wmissing-prototypes -Wpointer-arith -Wdeclaration-after-statement -Werror=vla -Wendif-labels -Wmissing-format-attribute -Wimplicit-fallthrough=3 -Wcast-function-type -Wshadow=compatible-local -Wformat-security -Wmissing-variable-declarations -fno-strict-aliasing -fwrapv -fexcess-precision=standard -Wno-format-truncation -Wno-stringop-truncation -g -O2
configure: using CPPFLAGS= -D_GNU_SOURCE  -I/usr/include/libxml2
configure: using LDFLAGS=  -Wl,--as-needed
configure: creating ./config.status
config.status: creating GNUmakefile
config.status: creating src/Makefile.global
config.status: creating src/include/pg_config.h
config.status: creating src/interfaces/ecpg/include/ecpg_config.h
config.status: linking src/backend/port/tas/dummy.s to src/backend/port/tas.s
config.status: linking src/backend/port/posix_sema.c to src/backend/port/pg_sema.c
config.status: linking src/backend/port/sysv_shmem.c to src/backend/port/pg_shmem.c
config.status: linking src/include/port/linux.h to src/include/pg_config_os.h
config.status: linking src/makefiles/Makefile.linux to src/Makefile.port
```

Four lines of what configure decided, and then the files it wrote. The compiler line and the three flag lines are the build's whole character: the warning flags Postgres insists on, `-D_GNU_SOURCE` and the libxml include directory in the preprocessor flags because we asked for XML, and `-g -O2` at the end of the C flags, where the `-g` is the `--enable-debug` we passed and the `-O2` is the default optimisation that you get whether you ask or not. Then `config.status` writes five files and links four more, and those four links are the platform choice made concrete: `posix_sema.c` becomes `pg_sema.c` and `sysv_shmem.c` becomes `pg_shmem.c`, which is to say this server will use POSIX semaphores and System V shared memory, and `linux.h` becomes `pg_config_os.h`.

```console runnable
$ grep -c . config.log
8647
```

That is the log of every check, kept whether or not anything failed, and it is the file to read when configure says no and you disagree. Eight thousand lines for three hundred and thirty seven checks, because each one records the program it compiled and the error it got.

```console runnable
$ grep -E '^(CC|CFLAGS|CPPFLAGS|LDFLAGS) ' src/Makefile.global | cut -c1-92
CPPFLAGS =  -D_GNU_SOURCE  -I/usr/include/libxml2
CC = gcc
CFLAGS = -Wall -Wmissing-prototypes -Wpointer-arith -Wdeclaration-after-statement -Werror=vl
LDFLAGS = $(LDFLAGS_INTERNAL)   -Wl,--as-needed
LDFLAGS += $(rpath)
```

`src/Makefile.global` is the answer in the form the makefiles use, and every directory in the tree includes it. The same values, one assignment each.

```console runnable
$ grep -E '^#define (USE_ICU|USE_OPENSSL|USE_LIBXML)' src/include/pg_config.h
#define USE_ICU 1
#define USE_LIBXML 1
#define USE_OPENSSL 1
```

And `src/include/pg_config.h` is the answer in the form the C code uses. Three libraries asked for, three constants defined, and every file in the backend that cares about ICU is wrapped in a test for `USE_ICU`.

```console runnable
$ grep -E 'HAVE_LIBLZ4|HAVE_LIBZSTD|USE_LLVM|ENABLE_NLS' src/include/pg_config.h
/* #undef ENABLE_NLS */
/* #undef HAVE_LIBLZ4 */
/* #undef HAVE_LIBZSTD */
/* #undef USE_LLVM */
```

Which is the other half of the same file, and the shape of it is worth noticing: a library that is absent is not a missing line but a commented out one, so the header always has an entry for every question configure knows how to ask. There are four of them here. No LZ4 because we did not install it, no Zstandard for the same reason, no LLVM because we did not ask, and no national language support because `--enable-nls` is off by default.

## Compiling

There is nothing left to decide, because configure wrote every decision into the makefiles, so the build is one word. Two options are worth adding and neither changes what gets built. The `-s` option is silent, which keeps a thousand compiler command lines out of the output and leaves only the warnings, and `-j3` runs three compiler jobs at once on this four core machine, which leaves one core for everything else.

```console runnable
$ make -s -j3 > ../build.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c . ../build.log
0
```

An exit code of zero and not one line of output. That is what a clean build of a release tarball looks like: the project treats its own warnings seriously enough that a supported compiler on a supported platform produces none, so silent mode has nothing to print. This is the one step in the lesson long enough to notice, a few minutes here, and the thing to do with those minutes is read the rest of the section rather than watch it.

```console runnable
$ du -sh .
402M	.
```

The tree went from a hundred and fifty five megabytes to four hundred, and almost all of the difference is object files.

```console runnable
$ find . -name '*.o' | wc -l
1296
```

```console runnable
$ du -h src/backend/postgres
49M	src/backend/postgres
```

Twelve hundred and ninety six object files, and the one that matters is the server itself at forty nine megabytes, which is large because `--enable-debug` kept the symbols. Strip them and the same binary is a few megabytes. The size is worth knowing only so that the number does not alarm you later.

```console runnable
$ ./src/backend/postgres --version
postgres (PostgreSQL) 18.6
```

The binary runs, out of the build tree, before anything has been installed anywhere. It reports the version and nothing about Ubuntu, which is the first visible difference from the packaged server and not the last.

## Installing into a directory you own

Installing is a separate step from building, and on this machine it needs no privileges at all, because the prefix we chose is a directory the learner owns. That is the whole reason to override `--prefix`: a build into `/usr/local/pgsql` needs `sudo` and puts files where a package manager does not expect them, and a build into your home directory needs neither.

```console runnable
$ make -s install > ../install.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c . ../install.log
0
```

Silent again, and now there is a tree where there was none.

```console runnable
$ ls /home/learner/pg18 | paste -sd' ' -
bin include lib share
```

Four directories, and the names are the standard ones. `bin` is the programs, `lib` is the shared libraries and the loadable modules, `include` is the headers, and `share` is architecture independent read only data. Compare that with the packaged machine from the last lesson, where the same four kinds of thing were spread across `/usr/lib/postgresql/18`, `/usr/share/postgresql/18`, `/etc/postgresql` and `/var/lib/postgresql`. A source install puts all four under one prefix, and there is no fifth directory for configuration because a source install does not generate any.

```console runnable
$ ls /home/learner/pg18/bin | paste -sd' ' - | fold -s -w 92
clusterdb createdb createuser dropdb dropuser ecpg initdb pg_amcheck pg_archivecleanup 
pg_basebackup pg_checksums pg_combinebackup pg_config pg_controldata pg_createsubscriber 
pg_ctl pg_dump pg_dumpall pg_isready pg_receivewal pg_recvlogical pg_resetwal pg_restore 
pg_rewind pg_test_fsync pg_test_timing pg_upgrade pg_verifybackup pg_waldump pg_walsummary 
pgbench postgres psql reindexdb vacuumdb
```

```console runnable
$ ls /home/learner/pg18/bin | wc -l
35
```

```console runnable
$ ls /usr/lib/postgresql/18/bin | wc -l
38
```

Thirty five programs here against thirty eight there, and the difference is worth chasing because it is three different stories, which the end of this lesson takes apart one at a time.

```console runnable
$ find /home/learner/pg18 -type f | wc -l
1655
```

```console runnable
$ du -sh /home/learner/pg18
93M	/home/learner/pg18
```

Sixteen hundred and fifty five files and ninety three megabytes, and more than half of that is binaries carrying their debug symbols, the backend's forty nine megabytes among them.

```console runnable
$ /home/learner/pg18/bin/pg_config --configure
 '--prefix=/home/learner/pg18' '--with-icu' '--with-openssl' '--with-libxml' '--enable-debug'
```

This is the receipt, and it is the single most useful thing a source build leaves behind. `pg_config` prints the exact arguments configure was given, which means that six months from now, when you cannot remember whether this build has ICU, you ask the build instead of your memory. Five flags here. Fifty one on the packaged server, which is what the number in the last lesson was.

```console runnable
$ /home/learner/pg18/bin/pg_config --version
PostgreSQL 18.6
```

```console runnable
$ /home/learner/pg18/bin/pg_config --bindir --libdir --sharedir --includedir-server --pkglibdir
/home/learner/pg18/bin
/home/learner/pg18/lib
/home/learner/pg18/share/postgresql
/home/learner/pg18/include/postgresql/server
/home/learner/pg18/lib/postgresql
```

The five paths worth knowing, and two of them are not where a reader guesses. The data went to `share/postgresql` rather than `share`, and the server headers went to `include/postgresql/server` rather than `include/server`, because the install adds a `postgresql` component to those paths whenever the prefix is not the default. Any script that builds an extension against this server should ask `pg_config` for the directory rather than assume one, and that is exactly what the extension build infrastructure does, as [[extending-sql]] gets into.

```console runnable
$ ls /home/learner/pg18/share | paste -sd' ' -
postgresql
```

```console runnable
$ ls $(/home/learner/pg18/bin/pg_config --sharedir) | paste -sd' ' - | fold -s -w 92
errcodes.txt extension information_schema.sql pg_hba.conf.sample pg_ident.conf.sample 
pg_service.conf.sample postgres.bki postgresql.conf.sample psqlrc.sample 
snowball_create.sql sql_features.txt system_constraints.sql system_functions.sql 
system_views.sql timezone timezonesets tsearch_data
```

Seventeen entries, and all of it is read only data that the server or `initdb` reads and never writes. `postgresql.conf.sample` is the sample configuration, which on the packaged machine `pg_createcluster` copied and edited; here nothing has copied it yet. `postgres.bki` is the bootstrap catalog data that `initdb` replays to create a cluster at all. `system_views.sql` and `system_functions.sql` are the system catalog views written as SQL and also replayed by `initdb`, which is why a view such as the activity view is defined in a file you can read. `information_schema.sql` is the standard's own catalog. `errcodes.txt` lists every error code the server can raise. `timezone` and `timezonesets` are the compiled time zone database and the abbreviation sets, and `tsearch_data` holds the dictionaries that [[text-search]] uses.

```console runnable
$ ls $(/home/learner/pg18/bin/pg_config --sharedir)/extension | paste -sd' ' -
plpgsql--1.0.sql plpgsql.control
```

And the extension directory holds exactly one extension, which is PL/pgSQL, because PL/pgSQL is built into the server rather than shipped in contrib. Everything else that the packaged machine offered is not here yet.

## What the build decided, in two headers

Two numbers make the comparison concrete before we run anything.

```console runnable
$ pg_config --configure | tr ' ' '\n' | grep -c "^'--"
51
```

```console runnable
$ grep -c '^#define' $(/home/learner/pg18/bin/pg_config --includedir-server)/pg_config.h
151
```

```console runnable
$ grep -c '^#define' $(pg_config --includedir-server)/pg_config.h
181
```

Fifty one flags on the packaged build against five here, and a hundred and eighty one defined constants in its server header against a hundred and fifty one in mine. The header is the same file with the same questions in it both times; thirty more of them came back yes over there, because thirty more libraries and system calls were found. A constant that is absent is not a missing line, as the end of the last section showed: it is a comment, so the two files have the same length and different contents.

Three of those constants are the ones people actually look up.

```console runnable
$ grep -E '^#define (BLCKSZ|XLOG_BLCKSZ|RELSEG_SIZE)' $(/home/learner/pg18/bin/pg_config --includedir-server)/pg_config.h
#define BLCKSZ 8192
#define RELSEG_SIZE 131072
#define XLOG_BLCKSZ 8192
```

The page size, the WAL page size, and the number of pages in a segment. Eight kilobytes is the default page, which is why every size in this course has been a multiple of eight kilobytes, and a hundred and thirty one thousand and seventy two pages of eight kilobytes is one gigabyte, which is why a table bigger than a gigabyte is stored as several files. All three are compile time constants, which means changing any of them is a rebuild and a fresh `initdb`, not a setting, and the running server reports them as read only parameters so that a client can find out without reading a header. [[physical-storage]] is where these three stop being trivia.

```console runnable
$ grep -E '^#define (NAMEDATALEN|INDEX_MAX_KEYS|FUNC_MAX_ARGS)' $(/home/learner/pg18/bin/pg_config --includedir-server)/pg_config_manual.h
#define NAMEDATALEN 64
#define FUNC_MAX_ARGS		100
#define INDEX_MAX_KEYS		32
```

And three more from the file next door, which is the one the project keeps for the constants it expects somebody to want to change. Sixty four is why an identifier longer than sixty three characters gets truncated, thirty two is the most columns an index can have, and a hundred is the most arguments a function can take. The file is called manual because nothing in configure sets these; you edit the header and rebuild, and the file's own comments tell you what it costs. That is the difference between a setting and a compile time constant, and the only place the second kind is written down.

## A cluster of your own

The programs are installed and there is still no database, because a source install creates nothing. On the packaged machine the maintainer script called `pg_createcluster`, which called `initdb`. Here we call `initdb` ourselves, which is the program the packaging was wrapping all along.

Two options are not strictly required and are both worth passing. The locale and the encoding are taken from the environment when you leave them out, and an environment with no `LANG` gives a cluster with the C locale and the SQL_ASCII encoding, which is almost never what anybody wants. Saying them out loud makes the result the same on every machine.

```console runnable
$ /home/learner/pg18/bin/initdb -D /home/learner/pg18data --locale=C.UTF-8 --encoding=UTF8 > ../initdb.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sed -n '1,8p' ../initdb.log
The files belonging to this database system will be owned by user "learner".
This user must also own the server process.

The database cluster will be initialized with locale "C.UTF-8".
The default text search configuration will be set to "english".

Data page checksums are enabled.
```

Four facts in the first eight lines. The files belong to the user who ran the program, and that user must also own the server process, which is the rule the packaging implements by running everything as `postgres`. The locale is the one we asked for. The default text search configuration was chosen from that locale. And data page checksums are on, which is the default since version eighteen and which the last lesson's health check depended on; on an older server this line reads differently and turning it on afterwards is a separate program.

```console runnable
$ tail -4 ../initdb.log
Success. You can now start the database server using:

    /home/learner/pg18/bin/pg_ctl -D /home/learner/pg18data -l logfile start
```

The last four lines are the program telling you what to run next, with the full path to `pg_ctl` because `initdb` knows where it was installed. Note what it does not say: nothing about a port, nothing about a service, nothing about starting at boot. Those are the packaging's job, not the server's, and we are the packaging now.

```console runnable
$ du -sh /home/learner/pg18data
39M	/home/learner/pg18data
```

```console runnable
$ ls /home/learner/pg18data | paste -sd' ' - | fold -s -w 92
PG_VERSION base global pg_commit_ts pg_dynshmem pg_hba.conf pg_ident.conf pg_logical 
pg_multixact pg_notify pg_replslot pg_serial pg_snapshots pg_stat pg_stat_tmp pg_subtrans 
pg_tblspc pg_twophase pg_wal pg_xact postgresql.auto.conf postgresql.conf
```

Thirty nine megabytes and twenty two entries, and this is the first time in the course that the directory has been readable, because on the packaged machine it is mode 700 and owned by `postgres`. `PG_VERSION` is a one line file holding the major version, which is how every program decides whether it can read this directory at all. `base` is one subdirectory per database and is where the tables are. `global` holds the catalogs that belong to the cluster rather than to a database, and the control file. `pg_wal` is the write ahead log. `pg_xact`, `pg_multixact`, `pg_commit_ts`, `pg_subtrans` and `pg_serial` are the transaction status directories that [[transaction-internals]] takes apart. `pg_tblspc` holds a symbolic link per tablespace. `pg_replslot` holds one directory per replication slot, which is the thing the last lesson's health check warned about. And `postgresql.conf` with `postgresql.auto.conf` and the two authentication files are here, in the data directory, where a source install puts them, rather than in `/etc`.

Now start it, on a port of its own so that nothing collides with the packaged server, which has been running on 5432 the whole time.

```console runnable
$ /home/learner/pg18/bin/pg_ctl -D /home/learner/pg18data -o "-p 5433" -l ../pg18.log start > ../start.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c 'server started' ../start.log
1
```

The `-o` option passes an option through to the server itself, which is where the port lives. The `-l` option is the server's log file, and giving one is not optional in practice: without it the server writes to the terminal that started it, and `pg_ctl` says so and refuses to be helpful about it. One line saying the server started, and a second server is now running on this machine.

```console runnable
$ /home/learner/pg18/bin/psql -p 5433 -tAc "select version()" postgres
PostgreSQL 18.6 on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
```

```console runnable
$ psql -tAc "select version()" postgres
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
```

The same release, built twice, saying two different things. Both agree on the version and the platform and the compiler, and the packaged one adds its own version string in brackets, which is the Ubuntu package revision. That bracketed part is a patch to the version string that Debian applies, and it is how a bug report tells upstream that the binary did not come from upstream.

```console runnable
$ /home/learner/pg18/bin/psql -p 5433 -tAc "show unix_socket_directories" postgres
/tmp
```

```console runnable
$ psql -tAc "show unix_socket_directories" postgres
/var/run/postgresql
```

The socket directory is the compiled in default on my build and a patched one on theirs. That default is a constant in the headers, and the packaging changes it because `/tmp` is writable by everybody, so a program running as any user could create a socket there with the right name before the real server does. Everything the course has done with a local connection went through the packaged path. A client that wants my server needs the port, and if the socket directory were not the default for both clients it would need the host as well.

```console runnable
$ /home/learner/pg18/bin/psql -p 5433 -tAc "select setting from pg_config() where name = 'CONFIGURE'" postgres | cut -c1-92
 '--prefix=/home/learner/pg18' '--with-icu' '--with-openssl' '--with-libxml' '--enable-debug
```

The receipt from the outside, read from inside. The `pg_config()` function returns the same answers the `pg_config` program prints, which means a connection is enough to find out how the server you are talking to was built, with no shell access at all. On a managed service that is the only way to find out.

```console runnable
$ /home/learner/pg18/bin/psql -p 5433 -tAc "select current_setting('block_size'), current_setting('data_checksums'), current_setting('server_encoding')" postgres
8192|on|UTF8
```

And the three compile time constants again, this time as settings. Eight kilobyte pages, checksums on, UTF8 encoding. The segment size is in there too and the server prints it as one gigabyte rather than as a page count, which is the same number in nicer clothes.

## What the flag we left out costs

Back at the start of the lesson, configure failed because LZ4 was not installed, and we chose not to install it. Here is the bill.

```console runnable
$ /home/learner/pg18/bin/psql -p 5433 -c "set default_toast_compression = 'lz4'" postgres
ERROR:  invalid value for parameter "default_toast_compression": "lz4"
HINT:  Available values: pglz.
```

```console runnable
$ psql -c "set default_toast_compression = 'lz4'" postgres
SET
```

The same statement, two servers, two answers. My build refuses the value and the hint lists everything it will accept, which is one thing, the server's own compressor. The packaged build accepts it, because its fifty one flags included the one for LZ4 and its header has the matching constant defined. The setting decides how a value too wide for a page is compressed before it is pushed out of line, so the consequence of a missing library here is not a crash and not a warning at build time: it is a parameter that exists on both servers and takes two values on one of them and one value on the other.

That is the shape of every missing library. Nothing tells you at the time. The flag was not passed, the header kept a comment instead of a constant, the code that would have called the library was compiled out, and months later a statement that works on one machine fails on another with a message about an invalid value. The receipt is what settles it, which is why `pg_config --configure` is the first thing to run when two servers of the same version disagree.

## The extensions are a second make

The server is installed and running, and the sixty extensions the last lesson found on the packaged machine are not here, because contrib is not built by the main build.

```console runnable
$ /home/learner/pg18/bin/psql -p 5433 -c "create extension pg_trgm" postgres
ERROR:  extension "pg_trgm" is not available
HINT:  The extension must first be installed on the system where PostgreSQL is running.
```

The error is from the extension machinery and it says what is wrong with unusual precision: the extension is not available, and the hint says it has to be installed on the system where the server is running, which means a control file in the share directory rather than anything inside the database. [[extensions]] is the module where that mechanism is taken apart; what matters here is that the fix is a build step.

```console runnable
$ make -s -C contrib install > ../contrib.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c . ../contrib.log
0
```

One `make` with a directory argument, silent, and nothing to say. The contrib build only compiles what its dependencies allow, and skips the rest without complaining, which is the opposite of the main build's behaviour with `--with-lz4` and worth knowing about: a missing library in contrib is a module that quietly does not appear.

```console runnable
$ ls $(/home/learner/pg18/bin/pg_config --sharedir)/extension/*.control | wc -l
45
```

```console runnable
$ ls $(pg_config --sharedir)/extension/*.control | wc -l
60
```

Forty five control files here against sixty there. A control file is what makes an extension available, so these are the two numbers behind the two different answers to the same `create extension`. The fifteen that are missing on my side are the ones whose own dependencies configure never found: nothing that needs Perl or Python or Tcl got built, since we asked for none of the three, and a module whose whole purpose is to bridge one of those languages to a type cannot exist without the language. [[other-procedural-languages]] is where those live, and [[the-supplied-modules]] goes through what the rest of them do.

```console runnable
$ /home/learner/pg18/bin/psql -p 5433 -c "create extension pg_trgm" postgres
CREATE EXTENSION
```

```console runnable
$ /home/learner/pg18/bin/psql -p 5433 -tAc "select extname, extversion from pg_extension order by 1" postgres
pg_trgm|1.6
plpgsql|1.0
```

The same statement that failed four commands ago now succeeds, and the cluster holds two extensions, the one that was built into the server and the one that arrived with contrib. Nothing about the database changed between the failure and the success. A file appeared on disk.

## Two bin directories, three stories

The program count moved while we were not looking.

```console runnable
$ ls /home/learner/pg18/bin | wc -l
37
```

Thirty seven now, where it was thirty five before the contrib build, because two of those sixty three contrib directories build a program rather than an extension. Thirty seven against the packaged thirty eight is close enough to compare properly, and `comm` is the right tool, since it compares two sorted lists and prints what is in one, the other, or both. The two files were written from `ls`, which sorts for us.

```console runnable
$ ls /home/learner/pg18/bin > ../mine.txt; ls /usr/lib/postgresql/18/bin > ../theirs.txt; comm -13 ../mine.txt ../theirs.txt | paste -sd' ' -
pg_bsd_indent pgindent
```

Two programs the packaged machine has and mine does not, and the last lesson already found out where they come from: not the server package and not the client package but the development package, which exists so that somebody writing a patch can run the project's own indenting tools. They are not part of a server install at all, and on a machine without that package they are not there either.

```console runnable
$ comm -23 ../mine.txt ../theirs.txt | paste -sd' ' -
ecpg
```

And one program mine has and the packaged machine does not, which is the preprocessor for embedded SQL in C. It is built by the main build, because it lives in the source tree under the interfaces directory, and the packaging moves it into a development package of its own that is not installed here. Three stories for a difference of three, and none of them is a version mismatch.

```console runnable
$ /home/learner/pg18/bin/pg_ctl -D /home/learner/pg18data stop > ../stop.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c 'server stopped' ../stop.log
1
```

Stopping is the same program with a different verb, and the default is the polite shutdown: finish what is running, write everything out, come back when the data on disk is consistent. The other two modes and what they cost are [[the-server]].

## The other build system

Postgres has had a second, complete build system since version sixteen, and it is the one the project's own developers mostly use now, because it is faster to configure and much faster to build incrementally. The autoconf path is still supported and still what a release tarball is tested with, so neither is going away soon.

```console runnable
$ cd /home/learner/src
```

```console runnable
$ meson --version
1.10.1
```

```console runnable
$ ninja --version
1.13.2
```

Meson is the configuration tool and Ninja is the thing that actually runs the compiler, which is the same split as configure and make with the parts in different places. Neither was in the base image for this course and both came from `apt`.

```console runnable
$ mkdir -p pg-meson && tar xf postgresql-18.6.tar.gz -C pg-meson --strip-components=1
```

```console runnable
$ cd pg-meson
```

A second copy of the same tarball, for one reason: meson insists on a build directory separate from the source directory, and it refuses to configure a tree that autoconf has already configured in place, which the first copy now is. Nothing is wrong with the first tree; it simply belongs to the other build system now.

```console runnable
$ meson setup /home/learner/src/mbuild --prefix=/home/learner/pg18m -Dicu=enabled > ../meson.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sed -n '1,11p' ../meson.log
The Meson build system
Version: 1.10.1
Source dir: /home/learner/src/pg-meson
Build dir: /home/learner/src/mbuild
Build type: native build
Project name: postgresql
Project version: 18.6
C compiler for the host machine: cc (gcc 15.2.0 "cc (Ubuntu 15.2.0-16ubuntu1) 15.2.0")
C linker for the host machine: cc ld.bfd 2.46
Host machine cpu family: aarch64
Host machine cpu: aarch64
```

The first eleven lines are the configuration report: the project and its version read out of `meson.build`, the compiler and the linker it found, and the CPU family. Already a difference in character from configure, which printed three hundred and thirty seven lines of checking and one summary; meson prints the summary as it goes.

```console runnable
$ sed -n '/  External libraries/,/^Found ninja/p' ../meson.log
  External libraries
    bonjour                : NO
    bsd_auth               : NO
    docs                   : NO
    docs_pdf               : NO
    gss                    : NO
    icu                    : YES 78.2
    ldap                   : NO
    libcurl                : NO
    libnuma                : NO
    liburing               : NO
    libxml                 : YES 2.15.2
    libxslt                : NO
    llvm                   : NO
    lz4                    : NO
    nls                    : NO
    openssl                : YES 3.5.5
    pam                    : NO
    plperl                 : NO 5.40.1
    plpython               : NO
    pltcl                  : NO
    readline               : YES 8.3
    selinux                : NO
    systemd                : NO
    uuid                   : NO
    zlib                   : YES 1.3.1
    zstd                   : NO

  User defined options
    icu                    : enabled
    prefix                 : /home/learner/pg18m

Found ninja-1.13.2 at /usr/bin/ninja
```

And this is the part that makes meson worth showing in a lesson about builds. Twenty six entries, mostly optional libraries, each with a yes or a no and the version where it found one, printed as a block. Everything the last section had to dig out of a header is on one screen: five yeses, which are ICU at seventy eight point two, libxml, OpenSSL, readline and zlib, and twenty one noes including LZ4 and LLVM and the three procedural languages. Below it, the options I set by hand, which are the prefix and ICU.

Notice that ICU says enabled under user defined options while LZ4 says nothing there at all, and that difference is the whole feature model. Meson options of this kind have three states. Auto means look for it and carry on either way, which is why LZ4 is a no in the summary and not an error. Enabled means look for it and fail if it is not there, which is what `--with-lz4` did to us under autoconf. Disabled means do not even look.

```console runnable
$ ninja -C /home/learner/src/mbuild -t targets all | wc -l
2542
```

```console runnable
$ meson configure /home/learner/src/mbuild | grep -E '^  (icu|lz4|llvm|ssl|readline|zstd) ' | cut -c1-92
  icu                            enabled                          [enabled, disabled, auto] 
  llvm                           disabled                         [enabled, disabled, auto] 
  lz4                            auto                             [enabled, disabled, auto] 
  readline                       auto                             [enabled, disabled, auto] 
  ssl                            auto                             [auto, none, openssl]     
  zstd                           auto                             [enabled, disabled, auto] 
```

Twenty five hundred and forty two build targets, and then the resolved value of six options. ICU reads enabled because I asked for it. LZ4, readline, SSL and Zstandard read auto, which is their default. LLVM reads disabled, and that one is not my doing: the project's own `meson_options.txt` gives LLVM a default of disabled rather than auto, because probing for LLVM is slow and almost nobody wants the JIT compiler built by accident. [[parallel-query-and-jit]] is where that compiler earns or does not earn its keep.

We are not going to build this tree. One `ninja -C` would do it, the result would be the same server from the same source, and the fifty minutes this lesson is budgeted for do not stretch to two full builds. [[building-and-contributing]] is the module that builds with meson properly and runs the regression suite, which is the step a real build does next and which this lesson deliberately skips.

## The same question, asked of MySQL

MySQL has no `pg_config`, and the answers are in its variables instead.

```console runnable
$ mysql -N -B -e "show variables like 'version_compile%'"
version_compile_machine	aarch64
version_compile_os	Linux
version_compile_zlib	1.3.1
```

Three variables, and the first two are the ones to remember, because they are how a client finds out what the server was built for rather than what it is running on. The third is the zlib version, which is there for historical reasons and is the only library MySQL reports this way.

```console runnable
$ mysql -N -B -e "show variables like 'have_%'"
have_compress	YES
have_dynamic_loading	YES
have_geometry	YES
have_profiling	YES
have_query_cache	NO
have_rtree_keys	YES
have_statement_timeout	YES
have_symlink	DISABLED
```

The `have_` variables are the closest thing MySQL has to a build receipt, and the vocabulary is three words rather than two. YES means compiled in. NO means not compiled in, which is what the query cache says, because the query cache was removed from the server entirely in version eight and the variable survives as a tombstone. DISABLED is the interesting one and means the code is there and the feature is turned off, which is what symbolic links say, and it is off because letting a table point at a file somewhere else is a security problem. A build receipt with a third state for turned off at run time is more honest than Postgres's two state header, and considerably less complete: there is no variable here that tells you whether this server was built with LZ4.

```console runnable
$ mysqld --version
/usr/sbin/mysqld  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
```

The binary says what it is, the version with the Ubuntu revision in it, the platform, and the brackets at the end that are the distribution's own tag. Same information as the Postgres version string, assembled in a different order.

## And of SQLite

SQLite is a library you compile into your program, so its build decisions are the most consequential of the three and the easiest to read.

```console runnable
$ sqlite3 :memory: "pragma compile_options" | wc -l
59
```

```console runnable
$ sqlite3 :memory: "pragma compile_options" | paste -sd' ' - | fold -s -w 92
ALLOW_ROWID_IN_VIEW ATOMIC_INTRINSICS=1 COMPILER=gcc-15.2.0 DEFAULT_AUTOVACUUM 
DEFAULT_CACHE_SIZE=-2000 DEFAULT_FILE_FORMAT=4 DEFAULT_JOURNAL_SIZE_LIMIT=-1 
DEFAULT_MMAP_SIZE=0 DEFAULT_PAGE_SIZE=4096 DEFAULT_PCACHE_INITSZ=20 
DEFAULT_RECURSIVE_TRIGGERS DEFAULT_SECTOR_SIZE=4096 DEFAULT_SYNCHRONOUS=2 
DEFAULT_WAL_AUTOCHECKPOINT=1000 DEFAULT_WAL_SYNCHRONOUS=2 DEFAULT_WORKER_THREADS=0 
DIRECT_OVERFLOW_READ ENABLE_COLUMN_METADATA ENABLE_DBPAGE_VTAB ENABLE_DBSTAT_VTAB 
ENABLE_FTS3 ENABLE_FTS3_PARENTHESIS ENABLE_FTS4 ENABLE_FTS5 ENABLE_LOAD_EXTENSION 
ENABLE_MATH_FUNCTIONS ENABLE_PREUPDATE_HOOK ENABLE_RTREE ENABLE_SESSION ENABLE_STMTVTAB 
ENABLE_UNLOCK_NOTIFY ENABLE_UPDATE_DELETE_LIMIT HAVE_ISNAN LIKE_DOESNT_MATCH_BLOBS 
MALLOC_SOFT_LIMIT=1024 MAX_ATTACHED=10 MAX_COLUMN=2000 MAX_COMPOUND_SELECT=500 
MAX_DEFAULT_PAGE_SIZE=32768 MAX_EXPR_DEPTH=1000 MAX_FUNCTION_ARG=127 MAX_LENGTH=1000000000 
MAX_LIKE_PATTERN_LENGTH=50000 MAX_MMAP_SIZE=0x7fff0000 MAX_PAGE_COUNT=0xfffffffe 
MAX_PAGE_SIZE=65536 MAX_SCHEMA_RETRY=25 MAX_SQL_LENGTH=1000000000 MAX_TRIGGER_DEPTH=1000 
MAX_VARIABLE_NUMBER=250000 MAX_VDBE_OP=250000000 MAX_WORKER_THREADS=8 MUTEX_PTHREADS 
SECURE_DELETE SOUNDEX SYSTEM_MALLOC TEMP_STORE=1 THREADSAFE=1 USE_URI
```

Fifty nine options, and this is the whole configuration of the library in one list. Three kinds of line are in there. The ones with an equals sign are compile time values and they are the defaults everything else in the course has been measuring against: a four kilobyte page, a cache written as minus two thousand, where the minus sign means two thousand kibibytes rather than two thousand pages, a WAL checkpoint every thousand pages, a maximum of ten attached databases, two thousand columns in a table, and a maximum of about four billion pages, which at that page size is a file nobody is going to reach. The ones that begin with ENABLE are features switched on at build time, which is where full text search and the R-tree index and the session extension are, and they are not on by default in a plain build of the library: the distribution turned them on. The ones that begin with OMIT would be features compiled out, and there are none, so nothing has been removed from this library.

```console runnable
$ sqlite3 :memory: "select sqlite_version(), sqlite_source_id()"
3.46.1|2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1
```

The version and the source identifier, which is the date and time the library was checked in plus the hash of the commit, and it is the most precise build identifier any of the three engines offers. Two builds of SQLite with the same version number and different source identifiers are different code.

```console runnable
$ sqlite3 :memory: "select sqlite_compileoption_used('ENABLE_FTS5'), sqlite_compileoption_used('ENABLE_RTREE'), sqlite_compileoption_used('OMIT_LOAD_EXTENSION')"
1|1|0
```

And the same question asked from SQL, which is what you want in a program rather than in a shell. The function returns one when the option is in that list and zero when it is not, so a program that needs full text search can refuse to start on a library that cannot provide it, with a one line check and no parsing. Nothing in Postgres or MySQL is quite this direct.

## The last two readings

```console runnable
$ /home/learner/pg18/bin/postgres --version
postgres (PostgreSQL) 18.6
```

```console runnable
$ /usr/lib/postgresql/18/bin/postgres --version
postgres (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

Two servers, one release, one machine. The difference between them is one bracketed string, five flags against fifty one, and a list of libraries that is the real content of both of those. Everything else is the same source.

## What to remember

A release tarball does not ship the generated parser, so Bison and Flex and Perl are build dependencies of Postgres itself and not only of the optional languages.

Verify the tarball with `sha256sum -c` against the checksum file the project publishes beside it, because a mirror can be wrong by accident as easily as on purpose.

`./configure --help` is the catalogue of every decision you can make, and `--prefix` is the one default worth overriding every single time.

A `--with` flag whose library is missing fails configure immediately with the message from `pkg-config`, and the fix is the dev package plus a second run.

Every decision configure made ends up in three readable places, `src/Makefile.global` for the makefiles, `src/include/pg_config.h` for the C code, and `config.log` for the argument about why a check said no.

A library that is absent is a commented out line in `pg_config.h` rather than a missing one, so the header has an entry for every question configure knows how to ask.

`pg_config --configure` prints the exact flags the build was given, which is the receipt to compare when two servers of the same version disagree, and `pg_config()` gives the same answer to a client with no shell access.

With a non-default prefix the data goes to `share/postgresql` and the server headers to `include/postgresql/server`, so ask `pg_config` for a directory rather than assuming one.

`BLCKSZ`, `XLOG_BLCKSZ` and `RELSEG_SIZE` are compile time constants that the server also reports as read only settings, and `NAMEDATALEN`, `INDEX_MAX_KEYS` and `FUNC_MAX_ARGS` live in `pg_config_manual.h` where changing one means a rebuild.

A source install creates no cluster, so `initdb` is a step you run yourself, and passing the locale and the encoding explicitly is what makes the result the same on every machine.

A source install keeps the configuration and the authentication files inside the data directory, which is why there is no `data_directory` line to set and no `/etc` tree at all.

Give `pg_ctl` a log file with `-l` and pass server options through with `-o`, which is how a second cluster gets a port of its own.

A missing library is silent at build time and loud at run time, which is how a flag you left out becomes an invalid value for a parameter months later.

The contrib modules are a second `make -s -C contrib install`, they install only what their own dependencies allow, and a control file in the share directory is what makes an extension available to `create extension`.

MySQL answers the same question with `version_compile_%` and the `have_%` variables, whose three states of YES, NO and DISABLED distinguish not compiled in from compiled in and turned off.

SQLite answers it with `pragma compile_options`, and `sqlite_compileoption_used` lets a program refuse to start on a library built without the feature it needs.

```quiz
id: bs-q1
question: Why does building Postgres from a release tarball need Bison and Flex?
options:
  - text: The tarball ships the grammar and the lexer as source files and not as the generated C, so both generators run during the build.
    correct: true
  - text: They are only needed for PL/pgSQL, whose parser is generated separately from the main one.
    why: PL/pgSQL does have its own grammar, but the main SQL grammar needs Bison too, so neither can be skipped.
  - text: They are needed only when you build from a git checkout, because a release tarball includes the generated files.
    why: That is true of autoconf's own output, which is why configure is in the tarball, but the parser and lexer are not pre-generated in a Postgres release tarball.
  - text: Bison is the parser generator and Flex is only used by contrib modules such as full text search.
    why: Flex generates the scanner that feeds the main grammar. Both are used by the core build.
explain: Knowing which generated files ship and which do not is what tells you the difference between a build dependency and an optional one, and these two are not optional for any Postgres build.
```

```quiz
id: bs-q2
question: configure stops after seventy nine checks with an error saying the liblz4 package requirements were not met. What happened?
options:
  - text: We asked for LZ4 with a --with flag, pkg-config could not find the library, and configure refuses to continue when a library you asked for by name is missing.
    correct: true
  - text: The source tarball is incomplete, since LZ4 support is part of the server and should not need an external library.
    why: The compression code is in the server, but the LZ4 implementation itself is an external library. The tarball is fine.
  - text: LZ4 was found but is too old, which is what the requirements wording means.
    why: The message above it says liblz4 was not found at all. A version that is too old gives a different message naming the version required.
  - text: Nothing is wrong, configure continued without LZ4 and the exit code of one is a warning.
    why: An exit code of one means configure stopped, and no makefiles were written. A build system that quietly continues is meson with an auto feature, not autoconf with an explicit with flag.
explain: An explicit with flag is a promise that the library is there, so configure treats its absence as your mistake rather than as a decision it may make for you.
```

```quiz
id: bs-q3
question: A statement that sets default_toast_compression to lz4 works on the packaged server and fails on the build from this lesson. Why?
options:
  - text: The build from this lesson was configured without LZ4, so the server was compiled with only its own compressor and reports that as the single available value.
    correct: true
  - text: The parameter needs a restart on the source build, because its context is postmaster there.
    why: The context is the same on both servers and the statement is a plain set. The error is about the value, not about when it can be changed.
  - text: The source build is older, and LZ4 compression arrived in a later minor release.
    why: Both servers are the same release from the same tarball. The difference is the flags, not the version.
  - text: The source cluster was initialised without checksums, and compression needs them.
    why: Checksums are on in both clusters, and the two features have nothing to do with each other.
explain: This is what a missing library costs, and it arrives months after the build as an invalid value for a parameter that exists on both machines.
```

```quiz
id: bs-q4
question: Two servers report the same version and behave differently. What is the first thing to compare?
options:
  - text: pg_config --configure on each one, or the CONFIGURE row of pg_config() over a connection, since that is the list of flags each build was given.
    correct: true
  - text: The postgresql.conf files, since every difference in behaviour comes from a setting.
    why: Worth doing second. A setting cannot explain a parameter that refuses a value outright, which is a compile time difference.
  - text: The output of version(), since it carries the build flags.
    why: It carries the version, the platform, the compiler and the packager's tag, which is useful, but not the flags.
  - text: The installed extensions in each database, since an extension can change how the server behaves.
    why: It can, but a difference in extensions is a consequence of what was built and installed rather than the root of it.
explain: The receipt is the fastest way to turn two servers disagreeing into one concrete difference, and it is readable from a shell or from a connection.
```

```quiz
id: bs-q5
question: You need pages larger than eight kilobytes. What does that take?
options:
  - text: A rebuild with a different BLCKSZ and a fresh initdb, because the page size is a compile time constant and an existing cluster cannot be read with a different one.
    correct: true
  - text: An alter system for block_size and a restart, like any other postmaster parameter.
    why: block_size is a read only parameter. The server reports the constant it was compiled with and will not accept a new value.
  - text: A new tablespace created with the page size you want, since storage parameters belong to the tablespace.
    why: Tablespaces choose where files go, not how big a page is. The page size is one value for the whole build.
  - text: Nothing. The page size adapts to the file system block size at initdb time.
    why: initdb records the compiled in value in the control file. Nothing adapts.
explain: Compile time constants are the layer below settings, and the giveaway is a parameter the server will show you and never let you set.
```

```quiz
id: bs-q6
question: A build with --prefix set to a directory in your home put the sample configuration where?
options:
  - text: Under share/postgresql inside the prefix, because the install adds a postgresql component to the data and header paths when the prefix is not the default.
    correct: true
  - text: Directly under share inside the prefix, since the prefix already names the installation.
    why: That is what the default prefix of /usr/local/pgsql gives, since the prefix itself already says pgsql. With another prefix the component is added.
  - text: In /usr/share/postgresql/18, because samples are shared between installations.
    why: Nothing in a source install writes outside the prefix. That path belongs to the packaged installation.
  - text: In the data directory, next to the real configuration file.
    why: The data directory holds the real configuration, which initdb generated by copying the sample. The sample itself stays in the share tree.
explain: This is why an extension build asks pg_config for the directory instead of assuming one, and why a path copied from a packaged machine will not work against a private build.
```

```quiz
id: bs-q7
question: create extension pg_trgm failed on the fresh source install and succeeded a few commands later. What changed?
options:
  - text: make -C contrib install was run, which put the module's control file and its SQL script into the share directory where the server looks for them.
    correct: true
  - text: The server was restarted, so it picked up the extension that was already installed.
    why: No restart happened, and a control file is read when the create statement runs rather than at startup.
  - text: The extension was created in a different database the second time.
    why: Both statements ran against the same database. Availability is a property of the installation, not of the database.
  - text: shared_preload_libraries was changed to include the module.
    why: Preloading is for modules that need to run code at startup, and pg_trgm is not one of them. It was simply not on disk.
explain: Availability is a file on disk and installation is a row in a catalog, and the error message distinguishes them if you read it carefully.
```

```quiz
id: bs-q8
question: Under meson, what is the difference between an option set to auto and the same option set to enabled?
options:
  - text: auto looks for the library and carries on either way, while enabled looks for it and fails the configuration if it is not there.
    correct: true
  - text: auto detects the library at run time, while enabled links it at build time.
    why: Nothing here is decided at run time. Both are configuration decisions; they differ only in what happens when the library is absent.
  - text: auto means the project decides and enabled means you decide, so the two can produce the same build only by coincidence.
    why: Both are your decision. With the library present, auto and enabled give exactly the same build.
  - text: They are the same, and disabled is the only value that changes anything.
    why: They differ precisely when the library is missing, which is the case worth being explicit about.
explain: An explicit enabled is how you make a build fail rather than quietly ship without a feature, which is the autoconf with flag behaviour expressed as a value.
```

```quiz
id: bs-q9
question: MySQL reports have_query_cache as NO and have_symlink as DISABLED. What is the difference?
options:
  - text: NO means the feature is not in this build at all, while DISABLED means the code is there and the feature is turned off by configuration.
    correct: true
  - text: NO means off by default and DISABLED means off because an administrator turned it off, so both can be switched on.
    why: The query cache was removed from the server in version eight. No setting brings it back.
  - text: DISABLED means the feature failed to initialise at startup and will be retried, while NO is permanent.
    why: Nothing is retried. DISABLED is a reported state, in this case because symbolic links are off for security reasons.
  - text: They mean the same thing, and the two words are an inconsistency in the variable names.
    why: The distinction is deliberate, and it is one thing MySQL's build report says that a Postgres header cannot.
explain: A build report with a third state for compiled in but turned off is more honest than a two state header, and it is worth knowing which engine tells you which.
```

```task
id: bs-flags
title: "What this build was configured with"
goal: |
  The server you are connected to was built by somebody else, and it kept the receipt. Read it. Write four files.

  1. `count.txt` -- one number, how many `--` flags the installed build was configured with.
  2. `libs.txt` -- one line, the four flags out of `--with-icu`, `--with-llvm`, `--with-openssl` and `--with-perl` that the build actually used, without their quotes, in alphabetical order, separated by single spaces.
  3. `header.txt` -- one line with three fields from the server header `pg_config.h`, the value of `BLCKSZ`, the value of `XLOG_BLCKSZ`, and `yes` if `USE_ICU` is defined there.
  4. `manual.txt` -- one line with three numbers from `pg_config_manual.h`, the values of `NAMEDATALEN`, `INDEX_MAX_KEYS` and `FUNC_MAX_ARGS`.
folder: /home/learner/lab/bs-lab/flags
setup: |
  mkdir -p /home/learner/lab/bs-lab/flags
  rm -f /home/learner/lab/bs-lab/flags/count.txt /home/learner/lab/bs-lab/flags/libs.txt /home/learner/lab/bs-lab/flags/header.txt /home/learner/lab/bs-lab/flags/manual.txt
hints:
  - 'pg_config --configure prints the flags on one line, each one in single quotes, so split on spaces and count the ones that start with a dash.'
  - 'pg_config --includedir-server prints the directory both headers are in.'
  - 'A defined constant is a line that starts with a hash define and the name; an undefined one is a comment.'
checks:
  - name: fifty one decisions
    run: cd /home/learner/lab/bs-lab/flags && test -s count.txt && cat count.txt
    expect: |
      51
  - name: four of them by name
    run: cd /home/learner/lab/bs-lab/flags && test -s libs.txt && cat libs.txt
    expect: |
      --with-icu --with-llvm --with-openssl --with-perl
  - name: the page size is a compile-time decision
    run: cd /home/learner/lab/bs-lab/flags && test -s header.txt && cat header.txt
    expect: |
      8192 8192 yes
  - name: and so are these three
    run: cd /home/learner/lab/bs-lab/flags && test -s manual.txt && cat manual.txt
    expect: |
      64 32 100
solution: |
  cd /home/learner/lab/bs-lab/flags
  rm -f count.txt libs.txt header.txt manual.txt
  pg_config --configure | tr ' ' '\n' | grep -c "^'--" > count.txt
  pg_config --configure | tr ' ' '\n' | grep -E "^'--with-(icu|llvm|openssl|perl)'" | tr -d "'" | sort | paste -sd' ' - > libs.txt
  H=$(pg_config --includedir-server)
  awk '/^#define BLCKSZ /{b = $3} /^#define XLOG_BLCKSZ /{x = $3} /^#define USE_ICU /{i = "yes"} END {print b, x, i}' $H/pg_config.h > header.txt
  awk '/^#define NAMEDATALEN /{n = $3} /^#define INDEX_MAX_KEYS/{k = $3} /^#define FUNC_MAX_ARGS/{f = $3} END {print n, k, f}' $H/pg_config_manual.h > manual.txt
```

```task
id: bs-server
title: "What the running server says about itself"
goal: |
  The same facts are readable from inside the server, which is where you will want them when you are holding a connection and not a shell. Write four files.

  1. `cfg.txt` -- one number, how many rows the `pg_config()` function returns.
  2. `ver.txt` -- one line with two fields, the numeric server version, and `yes` if the version string names the compiler.
  3. `block.txt` -- one line with three fields, the `block_size`, `wal_block_size` and `segment_size` settings as the server reports them.
  4. `toast.txt` -- two lines, the current value of `default_toast_compression`, then the list of values the server will accept, taken from the hint it prints when you set the parameter to something that is not one of them.
folder: /home/learner/lab/bs-lab/server
setup: |
  mkdir -p /home/learner/lab/bs-lab/server
  rm -f /home/learner/lab/bs-lab/server/cfg.txt /home/learner/lab/bs-lab/server/ver.txt /home/learner/lab/bs-lab/server/block.txt /home/learner/lab/bs-lab/server/toast.txt
hints:
  - 'pg_config() is an ordinary set-returning function, so count its rows with a count star.'
  - 'The numeric version is a setting, and the hint arrives on standard error, so redirect that into the pipe before you cut the line apart.'
  - 'A failed set prints two lines, the error and the hint, and the hint is the one that lists the values.'
checks:
  - name: the same receipt, twenty three rows of it
    run: cd /home/learner/lab/bs-lab/server && test -s cfg.txt && cat cfg.txt
    expect: |
      23
  - name: the version and the compiler
    run: cd /home/learner/lab/bs-lab/server && test -s ver.txt && cat ver.txt
    expect: |
      180006 yes
  - name: the header constants, in the server's own words
    run: cd /home/learner/lab/bs-lab/server && test -s block.txt && cat block.txt
    expect: |
      8192 8192 1GB
  - name: what a build without a library cannot offer
    run: cd /home/learner/lab/bs-lab/server && test -s toast.txt && cat toast.txt
    expect: |
      pglz
      pglz, lz4.
solution: |
  cd /home/learner/lab/bs-lab/server
  rm -f cfg.txt ver.txt block.txt toast.txt
  psql -tAq -c "select count(*) from pg_config()" postgres > cfg.txt
  psql -tAq -c "select current_setting('server_version_num') || ' ' || case when version() like '%gcc%' then 'yes' else 'no' end" postgres > ver.txt
  psql -tAq -c "select current_setting('block_size') || ' ' || current_setting('wal_block_size') || ' ' || current_setting('segment_size')" postgres > block.txt
  psql -tAq -c "show default_toast_compression" postgres > toast.txt
  psql -tAq -c "set default_toast_compression = 'nope'" postgres 2>&1 | sed -n 's/^HINT:  Available values: //p' >> toast.txt
```

```task
id: bs-others
title: "How the other two answer the same question"
goal: |
  Neither of the other two engines has `pg_config`, and both will still tell you what their build decided. Write four files.

  1. `my.txt` -- one line with two words, MySQL's `version_compile_machine` and `version_compile_os`, in that order.
  2. `have.txt` -- one line with two words, the values of MySQL's `have_dynamic_loading` and `have_query_cache`, in that order.
  3. `sq.txt` -- one line with two fields, how many compile options SQLite reports, and whether `ENABLE_FTS5` is one of them as the one or zero the library returns.
  4. `date.txt` -- one line, the first ten characters of SQLite's source identifier, which is the date the library was checked in.
folder: /home/learner/lab/bs-lab/others
setup: |
  mkdir -p /home/learner/lab/bs-lab/others
  rm -f /home/learner/lab/bs-lab/others/my.txt /home/learner/lab/bs-lab/others/have.txt /home/learner/lab/bs-lab/others/sq.txt /home/learner/lab/bs-lab/others/date.txt
hints:
  - 'A show variables where clause takes a list, and the unaligned batch output of the client is two columns separated by a tab.'
  - 'The compile options are a pragma, one per line, and the two functions about them are sqlite_compileoption_used and sqlite_source_id.'
  - 'An in-memory database is enough for every question here, so no file needs creating.'
checks:
  - name: the machine and the operating system it was built for
    run: cd /home/learner/lab/bs-lab/others && test -s my.txt && cat my.txt
    expect: |
      aarch64 Linux
  - name: one feature compiled in and one compiled out
    run: cd /home/learner/lab/bs-lab/others && test -s have.txt && cat have.txt
    expect: |
      YES NO
  - name: fifty nine options and one of them by name
    run: cd /home/learner/lab/bs-lab/others && test -s sq.txt && cat sq.txt
    expect: |
      59 1
  - name: and the day the library was cut
    run: cd /home/learner/lab/bs-lab/others && test -s date.txt && cat date.txt
    expect: |
      2024-08-13
solution: |
  cd /home/learner/lab/bs-lab/others
  rm -f my.txt have.txt sq.txt date.txt
  mysql -N -B -e "show variables where variable_name in ('version_compile_machine','version_compile_os')" | awk '{printf "%s%s", sep, $2; sep = " "} END {print ""}' > my.txt
  mysql -N -B -e "show variables where variable_name in ('have_dynamic_loading','have_query_cache')" | awk '{printf "%s%s", sep, $2; sep = " "} END {print ""}' > have.txt
  echo "$(sqlite3 :memory: 'pragma compile_options' | wc -l) $(sqlite3 :memory: "select sqlite_compileoption_used('ENABLE_FTS5')")" > sq.txt
  sqlite3 :memory: "select substr(sqlite_source_id(), 1, 10)" > date.txt
```
